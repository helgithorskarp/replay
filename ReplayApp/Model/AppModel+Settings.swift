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
        let posts = Self.counted(postsWithPhotographs, "post")
        if let read = libraryRead { return "\(posts) so far, from \(read)" }
        let since = firstYearName.map { " since \($0)" } ?? ""
        let all = librarySays(librarySize) + since
        guard deferredAssetCount > 0 else { return "\(posts) from \(all)" }
        return "\(posts) from \(photosLookedAt.said()) of \(all)"
    }

    /// The one on screen stays until it is left, also when its photographs were taken away.
    var postsWithPhotographs: Int {
        posts.count { $0.orderedAssetIDs.contains { assetsByStableID[$0] != nil } }
    }

    /// "937 of 2,614 photos and videos", and nil once Replay is done with them.
    var libraryRead: String? {
        guard !firstPassComplete, !indexedAssets.isEmpty else { return nil }
        return "\(photosLookedAt.said()) of \(librarySays(librarySize))"
    }

    var photosLookedAt: Int {
        var looked = librarySize
        if !firstPassComplete {
            looked = excludedDateRanges.isEmpty ? min(scoredAssetCount, looked)
                : library.count { persisted.checkpoint.scoredAssetIDs.contains($0.stableID) }
        }
        // Nobody has looked at the ones whose pixels are still in iCloud.
        return max(0, looked - deferredAssetCount)
    }

    /// "2,614 photos and videos", with the noun this library deserves.
    func librarySays(_ count: Int) -> String {
        let kinds = libraryKinds(of: library)
        return Self.counted(count, photos: kinds.photos, videos: kinds.videos)
    }

    /// How many are still only in iCloud, in the same words.
    var waitingInICloud: String {
        let waiting = library.filter { isOnlyInICloud($0.stableID) }
        let kinds = libraryKinds(of: waiting)
        return Self.counted(deferredAssetCount, photos: kinds.photos, videos: kinds.videos)
    }

    private static let iCloudIsSilent = "iCloud didn’t answer. Check your Wi‑Fi, or try again later."

    /// "1,109 photos are only in iCloud", and when that will change.
    var whenTheRestJoins: String {
        let isOne = deferredAssetCount == 1
        let found = "\(waitingInICloud) \(isOne ? "is" : "are") only in iCloud"
        if iCloudDidNotAnswer { return "\(found), and \(Self.iCloudIsSilent)" }
        if wereAllAskedForInVain {
            return "\(found) and couldn’t be downloaded. Manstu tries again later."
        }
        let when = joinByThemselves
            ? "when you’re on Wi‑Fi"
            : storageIsFull ? "when you ask" : "on Wi‑Fi while your iPhone charges, or when you ask"
        return "\(found). Manstu looks through \(isOne ? "it" : "them") \(when)."
    }

    /// Under the title of the page without a post, while photographs are in iCloud.
    func whatICloudHasForAFeed(most: Bool, hasWiFi: Bool) -> String {
        let found = most ? "" : "There is no post to show from the ones already here. "
        // Films of more than ten minutes are not among them, so it is never all the rest.
        let them = most ? "them" : "more of them"
        if hasWiFi, iCloudDidNotAnswer { return found + Self.iCloudIsSilent }
        return found + (hasWiFi
            ? "Manstu can fetch \(them) over Wi‑Fi to build your feed. This can take a while."
            : "Connect to Wi‑Fi, not to a hotspot, with Low Data Mode off, "
                + "and Manstu can fetch \(them) to build your feed.")
    }

    /// The last line of the feed. One photograph in ten is worth a word there; fewer
    /// are missed by nobody. On a full phone none of them comes on its own.
    var whatIsStillToCome: String {
        guard manyAreStillToCome else {
            return manyArePutIn ? "Manstu still has to make posts from the rest."
                : "Manstu looks through new ones on its own."
        }
        return storageIsFull
            ? "The rest is only in iCloud, and you can fetch it in Settings."
            : "Manstu still has to look through the rest."
    }

    private var manyAreStillToCome: Bool {
        deferredAssetCount > 0 && deferredAssetCount * 10 >= librarySize
    }

    /// They are no longer only in iCloud, and the feed has not got their posts yet.
    private var manyArePutIn: Bool {
        let owed = persisted.checkpoint.unrankedAssetIDs?.count ?? 0
        return owed > 0 && owed * 10 >= librarySize
    }

    /// On the page behind the last post while the rest is looked at. While the phone is too
    /// hot for that, or Photos answers nobody, nothing moves there, and the page says why.
    func whileTheRestIsLookedAt(isStandingStill: Bool, photosIsBusy: Bool = false) -> String {
        let read = libraryRead.map { "\($0) read.\n" } ?? ""
        guard !isStandingStill else {
            return read + "Your phone is too warm right now. Manstu goes on by itself when it has cooled."
        }
        return read + (photosIsBusy ? "Photos is busy, so this is taking a little longer."
            : "New posts appear here by themselves.")
    }

    /// Above it. Once it has seen them all, somebody would wonder what it is still looking for.
    var whatIsDoneBehindTheLastPost: String {
        visionPassAttemptedAll || unscoredAssetCount == 0
            ? "Putting the last posts together" : "Still looking for more posts"
    }

    /// Under the title of the last page. Who gets there after a few posts wonders what
    /// became of the other photographs.
    var whatIsBehindTheFeed: String {
        let isShort = posts.count < 8
        let whatStaysOut = "Screenshots, saved pictures and near repeats stay out."
        guard photoAuthorization == .limited else {
            return "\(feedSummary).\n" + (isShort && !manyAreStillToCome && !manyArePutIn
                ? "\(whatStaysOut) Your feed grows with your photos." : whatIsStillToCome)
        }
        let picked = "\(feedSummary)\(firstYear == nil ? " you picked" : "").\n"
        // Nobody turned those down, so nobody has to pick others.
        guard !manyAreStillToCome, !manyArePutIn else { return picked + whatIsStillToCome }
        let more = "Add more photos and Manstu will look for more posts."
        return isShort ? "\(picked)\(whatStaysOut) \(more)" : more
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
        return "\(count.said()) \(count == 1 ? "photo or video" : "photos and videos")"
    }

    nonisolated static func counted(_ count: Int, _ noun: String) -> String {
        "\(count.said()) \(noun)\(count == 1 ? "" : "s")"
    }

    /// "12 photos", "1 video", "9 photos and videos".
    nonisolated static func counted(photos: Int, videos: Int) -> String {
        if photos > 0, videos > 0 { return "\((photos + videos).said()) photos and videos" }
        return videos > 0 ? counted(videos, "video") : counted(photos, "photo")
    }

    /// What comes of asking for photos and videos that are only in iCloud.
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

    /// Why the feed could not be opened, in words. The system's own sentence
    /// names a file nobody has heard of.
    nonisolated static func failureReason(_ error: any Error) -> String {
        if isOutOfRoom(error) {
            return "Your iPhone is out of storage. Free up some space, then try again."
        }
        return "What Manstu saved can’t be read right now."
    }

    /// The failure screen's button: the launch again, from the beginning.
    func retryAfterFailure() async {
        guard case .failed = phase else { return }
        started = false
        returnToLaunch()
        await start()
    }
}

extension Int {
    /// A count as every sentence of the app says it.
    func said(in locale: Locale = .current) -> String {
        formatted(.number.locale(locale.withEnglishDigits))
    }
}

extension Double {
    /// "34%", for a part of 1.
    var saidAsPercent: String {
        formatted(.percent.precision(.fractionLength(0)).locale(Locale.current.withEnglishDigits))
    }
}

private extension Locale {
    /// The sentences are English, and so are their years and days, whatever digits the
    /// phone writes elsewhere. What stands between the thousands stays the region's.
    var withEnglishDigits: Locale {
        var parts = Locale.Components(locale: self)
        parts.numberingSystem = .init("latn")
        return Locale(components: parts)
    }
}
