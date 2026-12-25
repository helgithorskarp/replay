import Foundation
import ReplayCore

/// What the Settings screen reads and asks for.
extension AppModel {
    /// "214 posts from 2,614 photos". While the library is still being read it
    /// counts only what has been read, so the sentence is true at any moment.
    var feedSummary: String {
        // Nobody has looked at the ones whose pixels are still in iCloud.
        let photos = firstPassComplete
            ? indexedAssets.count - deferredAssetCount : scoredAssetCount
        // Stops at the first photograph, so a large library costs nothing here.
        let hasPhotos = persisted.assets.contains { $0.mediaType != .video }
        return Self.feedSummary(
            posts: posts.count, photos: photos,
            onlyClips: !persisted.assets.isEmpty && !hasPhotos
        )
    }

    static func feedSummary(posts: Int, photos: Int, onlyClips: Bool = false) -> String {
        "\(counted(posts, "post")) from \(counted(photos, onlyClips ? "video" : "photo"))"
    }

    static func counted(_ count: Int, _ noun: String) -> String {
        "\(count.formatted()) \(noun)\(count == 1 ? "" : "s")"
    }

    /// "12 photos", "1 video", "9 photos and videos".
    static func counted(photos: Int, videos: Int) -> String {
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

    /// Looks in the Music folder again, so a song that was just added plays
    /// without closing the app. Returns how many there are.
    @discardableResult
    func refreshPersonalSongs() -> Int {
        if let fresh = try? MusicLibrary.load() { musicLibrary = fresh }
        return personalMusicCount
    }

    /// Why the feed could not be opened, in words. The system's own sentence
    /// names a file nobody has heard of.
    nonisolated static func failureReason(_ error: any Error) -> String {
        if isOutOfRoom(error) {
            return "This iPhone is out of storage. Free some space, then try again."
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
