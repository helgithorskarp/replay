import Foundation
import ReplayCore

/// What the Settings screen reads and asks for.
extension AppModel {
    /// "214 posts from 2,614 photos", and "from 2,511 of 2,614 photos" when nobody
    /// has looked at the others because they are only in iCloud. While the library
    /// is still being read, "10 posts so far, from 937 of 2,614 photos".
    var feedSummary: String {
        // The index is kept for when the photographs come back, and until then
        // there is nothing of it to see.
        guard !libraryLooksEmpty else { return "0 posts from \(librarySays(0))" }
        let posts = Self.counted(posts.count, "post")
        if let read = libraryRead { return "\(posts) so far, from \(read)" }
        let all = librarySays(indexedAssets.count)
        guard deferredAssetCount > 0 else { return "\(posts) from \(all)" }
        return "\(posts) from \(photosLookedAt.formatted()) of \(all)"
    }

    /// "937 of 2,614 photos and videos", and nil once Replay is done with them.
    var libraryRead: String? {
        guard !firstPassComplete, !indexedAssets.isEmpty else { return nil }
        let read = min(scoredAssetCount, indexedAssets.count)
        return "\(read.formatted()) of \(librarySays(indexedAssets.count))"
    }

    var photosLookedAt: Int {
        // Nobody has looked at the ones whose pixels are still in iCloud.
        firstPassComplete ? indexedAssets.count - deferredAssetCount : scoredAssetCount
    }

    /// "2,614 photos and videos", with the noun this library deserves.
    func librarySays(_ count: Int) -> String {
        let kinds = libraryKinds(of: persisted.assets)
        return Self.counted(count, photos: kinds.photos, videos: kinds.videos)
    }

    /// How many are still only in iCloud, in the same words.
    var waitingInICloud: String {
        let waiting = persisted.assets.filter {
            persisted.ioFailureReasons[$0.stableID] == Self.deferredFetchReason
        }
        let kinds = libraryKinds(of: waiting)
        return Self.counted(deferredAssetCount, photos: kinds.photos, videos: kinds.videos)
    }

    private func libraryKinds(of assets: [AssetRecord]) -> (photos: Bool, videos: Bool) {
        (
            assets.contains { $0.mediaType != .video },
            assets.contains { $0.mediaType == .video }
        )
    }

    /// A count out of a library that holds `photos`, `videos` or both.
    nonisolated static func counted(_ count: Int, photos: Bool, videos: Bool) -> String {
        guard photos, videos else { return counted(count, videos ? "video" : "photo") }
        return "\(count.formatted()) \(count == 1 ? "photo or video" : "photos and videos")"
    }

    nonisolated static func counted(_ count: Int, _ noun: String) -> String {
        "\(count.formatted()) \(noun)\(count == 1 ? "" : "s")"
    }

    /// "12 photos", "1 video", "9 photos and videos".
    nonisolated static func counted(photos: Int, videos: Int) -> String {
        if photos > 0, videos > 0 { return "\((photos + videos).formatted()) photos and videos" }
        return videos > 0 ? counted(videos, "video") : counted(photos, "photo")
    }

    /// Photos and videos whose pixels are only in iCloud. They join the feed
    /// on Wi-Fi while the phone charges, or when the reader asks.
    enum FetchAnswer: Equatable {
        case started
        case needsWiFi
    }

    /// Asks for them now. The tap stands in for the charger, never for Wi-Fi,
    /// and the feed on screen stays where it is.
    func fetchWaitingPhotos() async -> FetchAnswer {
        let reading = await DeferredFetchGate.shared.reading()
        guard reading.hasUnmeteredNetwork else { return .needsWiFi }
        launchIndex(reason: .fetchWaiting)
        return .started
    }

    /// What was asked for once and did not come waits like the rest when somebody
    /// asks again. Without it their tap found nothing waiting, asked for nothing,
    /// and only the second one did.
    func waitAgainForWhatDidNotCome() {
        for (id, reason) in persisted.ioFailureReasons
        where reason == Self.failedFetchReason && persisted.signals[id] == nil
            && assetsByStableID[id].map(Self.isTooLongToFetch) != true {
            persisted.ioFailureReasons[id] = Self.deferredFetchReason
        }
    }

    /// One download that fails is that photograph's fault. This many in a row, and
    /// it is the connection: Wi-Fi without internet, or iCloud not answering.
    nonisolated static let failedFetchesInARow = 8

    /// Whether a photograph that was waiting in iCloud came.
    ///
    /// Asking on would take hours and use up every photograph's one try, after
    /// which nobody asks for them again. Those that have not been asked for go on
    /// waiting for the next pass.
    ///
    /// One that did not come the last time either says nothing: a file that is
    /// damaged never comes, and a handful of those would stop every pass before
    /// it reached the others.
    func noteFetch(of id: String, came: Bool) {
        if !came, askedForBefore.contains(id) { return }
        fetchesFailedInARow = came ? 0 : fetchesFailedInARow + 1
        if fetchesFailedInARow >= Self.failedFetchesInARow { indexingAllowsNetworkFetch = false }
    }

    /// Whether a pass may download from the reader's own iCloud. Never the
    /// first one, never on a metered network, and only on a charger unless
    /// somebody asked for it by hand.
    nonisolated static func passMayFetch(
        reason: IndexReason,
        waiting: Int,
        hasFinishedAPass: Bool,
        reading: DeferredFetchGate.Reading
    ) -> Bool {
        guard waiting > 0, hasFinishedAPass, reading.hasUnmeteredNetwork else {
            return false
        }
        return reading.hasExternalPower || reason == .manual || reason == .fetchWaiting
    }

    /// Whether the running pass may go on downloading. Wi-Fi can go away in the
    /// middle of one, and so can the charger, which Settings promises to wait for
    /// unless somebody asked. What was left then waits for the next pass: a permission
    /// that came back halfway would count the photos skipped meanwhile as broken.
    func mayStillFetch(
        _ reading: DeferredFetchGate.Reading = DeferredFetchGate.shared.lastKnownReading
    ) -> Bool {
        let wasAsked = passRunningReason == .manual || passRunningReason == .fetchWaiting
        if !reading.hasUnmeteredNetwork || !(reading.hasExternalPower || wasAsked) {
            indexingAllowsNetworkFetch = false
        }
        return indexingAllowsNetworkFetch
    }

    /// Why the feed could not be opened, in words. The system's own sentence
    /// names a file nobody has heard of.
    nonisolated static func failureReason(_ error: any Error) -> String {
        if isOutOfRoom(error) {
            return "Your iPhone is out of storage. Free up some space, then try again."
        }
        return "What Replay saved can’t be read right now."
    }

    /// The failure screen's button: the launch again, from the beginning.
    func retryAfterFailure() async {
        guard case .failed = phase else { return }
        started = false
        returnToLaunch()
        await start()
    }
}
