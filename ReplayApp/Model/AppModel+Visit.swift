import Foundation
import Photos
import ReplayCore

/// Opening the app when there is already a feed.
///
/// The feed that was on disk is on screen at once. Everything else — what was
/// deleted, what is new, what order today's visit reads in — is either decided
/// before the first frame or happens behind it.
extension AppModel {
    /// When the reader last left the app.
    var lastActiveAt: Date? {
        get {
            let stamp = UserDefaults.standard
                .double(forKey: Self.lastActiveAtDefaultsKey)
            return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
        }
        set {
            UserDefaults.standard.set(
                newValue?.timeIntervalSince1970,
                forKey: Self.lastActiveAtDefaultsKey
            )
        }
    }

    /// Whether the feed on disk was ranked by rules this version no longer
    /// uses. It is made again before anybody sees it.
    var savedFeedIsRetired: Bool {
        !persisted.feedState.queue.isEmpty
            && PipelineRules.retiresQueue(persisted.feedState)
    }

    /// A first feed that was still being made when an update changed the rules
    /// begins again with its first chapter, from everything already looked at.
    /// Going on with it would keep the reader on the wait screen until the new
    /// feed is as long as the old one was.
    func beginAgainUnderNewRules() {
        guard persisted.checkpoint.lastCompletedAt == nil,
              PipelineRules.retiresQueue(persisted.feedState)
        else { return }
        persisted.feedState.queue = []
        persisted.feedState.streamingReveal = nil
    }

    /// Everything that happens once access to the library is known.
    func openLibrary() async {
        defer { waitsForItsVisit = false }
        if !persisted.preferences.onboardingComplete {
            persisted.preferences.onboardingComplete = true
            saveSoon()
        }
        let isFinished = persisted.checkpoint.lastCompletedAt != nil
        if isFinished, !savedFeedIsRetired {
            await forgetPhotographsGoneFromTheFeed()
            beginVisitIfDue(lastVisitAt: launchLastActiveAt)
            // No posts under the old rules is not an answer to the new.
            let isMadeAgain = PipelineRules.retiresQueue(persisted.feedState)
                && !persisted.assets.isEmpty
            if isMadeAgain { persisted.checkpoint.hasDeferredLibraryChange = true }
            hasStableFirstFeed = true
            fetchOpeningPage()
            if posts.isEmpty, isMadeAgain || !persisted.feedState.queue.isEmpty {
                // There is a feed, and nobody has read it yet; or there will be
                // one, and until then nobody can say that there is not.
                phase = .indexing
            } else {
                phase = posts.isEmpty || libraryLooksEmpty ? .emptyLibrary : .ready
            }
            markOpenedFromDisk(isFinished: true)
            checkLibrary()
            return
        }
        if !isFinished { forgetRetiredDraft() }
        // A first pass cut short after its gate opened: that feed is up while
        // the rest of it is made behind it.
        let isOpen = !isFinished && persisted.feedState.streamingReveal?.isOpen == true
        if isOpen { await forgetPhotographsGoneFromTheFeed() }
        if isOpen, !posts.isEmpty, !libraryLooksEmpty {
            hasStableFirstFeed = true
            if isNewVisit(since: launchLastActiveAt) {
                forgetCarouselPages()
                launchResumePostID = firstUnreadPostID ?? readablePosts.last?.id
                launchLastActiveAt = .now
                keepTheOpening(launchResumePostID)
            }
            fetchOpeningPage()
            phase = .ready
            markOpenedFromDisk(isFinished: false)
        } else {
            phase = .indexing
        }
        launchIndex(reason: .initial)
    }

    /// A feed that was still being made when the rules changed. It is begun
    /// again from what is known about the photographs, or the new one would
    /// have to outgrow the old one before anybody was let in.
    func forgetRetiredDraft() {
        guard savedFeedIsRetired else { return }
        persisted.feedState.streamingReveal = nil
        revealedSpecsByID.removeAll()
        setQueue([])
        publishPersistedState()
    }

    private func markOpenedFromDisk(isFinished: Bool) {
        let values: [String: Double] = [
            "queue": Double(persisted.feedState.queue.count),
            "published": Double(posts.count),
            "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
            "complete": isFinished ? 1 : 0,
            "visit": Double(visitNumber),
        ]
        Task { await FirstOpenTrace.shared.mark("open.fromdisk", values) }
    }

    /// The app is coming back from the background, before it is drawn.
    func returnToFeed() {
        guard started, stateLoaded else { return }
        lookForSongsAgain()
        let status = photoLibrary.authorizationStatus
        if status != photoAuthorization {
            photoAuthorization = status
            switch status {
            case .authorized, .limited:
                photoLibrary.registerForChangesIfPermitted()
                if phase == .permissionDenied {
                    Task { await openLibrary() }
                    return
                }
            case .denied, .restricted:
                cancelPendingLibraryChange()
                phase = .permissionDenied
                return
            default:
                break
            }
        }
        if phase == .ready {
            let visit = visitNumber
            beginVisitIfDue(lastVisitAt: lastActiveAt)
            if visitNumber != visit { Task { await openOnWhatIsThere() } }
        }
        checkLibrary()
    }

    /// The app was asleep while they tidied up in Photos, and a new visit begins with the feed
    /// as it was. Nobody has seen its first page yet, so it need not stay when that is gone.
    private func openOnWhatIsThere() async {
        let visit = visitNumber
        await takeOutWhatWentWhileReading()
        guard visit == visitNumber, phase == .ready, let id = onScreenPostID, id == openingPostID
        else { return }
        let feed = persisted.feedState.queue.drop { $0.id != id }, next = feed.dropFirst().first?.id
        guard let page = feed.first?.orderedAssetIDs.first, isGone(page) else { return }
        trimDeletedPhotographs(holding: nil)
        publishPersistedState()
        saveSoon()
        if persisted.feedState.queue.allSatisfy({ $0.id != id }) { openVisit(on: next) }
    }

    /// Six hours away and this is a new visit; less, and the reader is exactly
    /// where they were.
    func beginVisitIfDue(lastVisitAt: Date?, now: Date = .now) {
        guard isNewVisit(since: lastVisitAt, now: now) else { return }
        if !feedIsProvisional {
            beginVisit(lastVisitAt: lastVisitAt, now: now)
        } else if firstUnreadPostID != nil {
            openVisit()
        }
    }

    private func isNewVisit(since lastVisitAt: Date?, now: Date = .now) -> Bool {
        FeedOpenPolicy.isNewVisit(
            lastActiveAt: lastVisitAt, now: now, configuration: Self.pipelineConfiguration
        )
    }

    /// Where a new visit begins in a feed that is still being made. Nobody may give
    /// that one another order. No visit begins with a hard day, also here.
    private var firstUnreadPostID: String? {
        let posts = readablePosts
        let readAt = VisitOrder.readDates(
            queue: posts, tellingHistory: persisted.feedState.tellingHistory,
            since: persisted.feedState.readThroughAt
        )
        let unread = posts.filter { readAt[$0.id] == nil }
        guard !unread.isEmpty else { return nil }
        let hardDays = HardDays(assets: assetsByStableID, signals: persisted.signals)
        return (unread.first { !hardDays.isHard($0) } ?? unread.first)?.id
    }

    /// A finger has begun to uncover this post. No rebuild takes it away from now on.
    func readerTurns(to id: String) {
        guard feedIsProvisional, let index = posts.firstIndex(where: { $0.id == id })
        else { return }
        lockRevealThroughSeenPost(at: index)
    }

    /// Every post opens on its first page again.
    func forgetCarouselPages() {
        carouselPages = [:]
        carouselPageOrder = []
    }

    /// Puts a finished feed in the order of a new visit.
    func beginVisit(lastVisitAt: Date?, now: Date = .now) {
        guard !persisted.feedState.queue.isEmpty else { return }
        let visit = VisitOrder.visit(
            queue: persisted.feedState.queue,
            assets: assetsByStableID,
            signals: persisted.signals,
            tellingHistory: persisted.feedState.tellingHistory,
            readThroughAt: persisted.feedState.readThroughAt,
            lastVisitAt: lastVisitAt,
            longestPause: Self.pipelineConfiguration.feedResumeWindow,
            now: now,
            deviceTimeZone: .current
        )
        setQueue(visit.posts)
        persisted.checkpoint.metInPart?.visitBeganAt = now
        openVisit(on: visit.opensOn)
    }

    func inVisitOrder(
        _ queue: [PostSpec], lastVisitAt: Date?, now: Date = .now
    ) -> [PostSpec] {
        VisitOrder.arrange(
            queue: queue,
            assets: assetsByStableID,
            signals: persisted.signals,
            tellingHistory: persisted.feedState.tellingHistory,
            readThroughAt: persisted.feedState.readThroughAt,
            lastVisitAt: lastVisitAt,
            now: now,
            deviceTimeZone: .current
        )
    }

    /// Starts the feed as it stands: at this post, at the first unread one of a feed that is
    /// still being made, or at its beginning.
    func openVisit(on id: String? = nil) {
        visitNumber += 1
        lovedShelf = nil
        // Nobody has turned the page, but they are no longer at it.
        let leftID = onScreenPostID
        onScreenPostID = nil
        letGoOfDeletedPost(leftID)
        readerIsAtTheEnd = false
        forgetCarouselPages()
        publishPersistedState()
        keepTheOpening(feedIsProvisional ? firstUnreadPostID : id)
        saveSoon()
    }

    /// The post this visit opened on, and after it those that stood above it then.
    static let openingDefaultsKey = "replay.opening"

    /// Writes down where this visit opens: at this post, or at the beginning.
    private func keepTheOpening(_ id: String?) {
        let ids = readablePosts.map(\.id)
        let place = id.flatMap { ids.firstIndex(of: $0) ?? firstToShow(behind: $0, of: ids) } ?? 0
        // The place kept from last time belongs to the order it was kept in.
        UserDefaults.standard.set(
            ids.dropFirst(place).first, forKey: Self.resumePostIDDefaultsKey
        )
        UserDefaults.standard.set(
            place > 0 ? [ids[place]] + ids.prefix(place) : nil, forKey: Self.openingDefaultsKey
        )
    }

    /// One with a picture that is still to be read cannot be shown, and the next that can opens
    /// the visit in its place. What stands above it they have read yesterday.
    private func firstToShow(behind id: String, of ids: [String]) -> Int? {
        let hardDays = HardDays(assets: assetsByStableID, signals: persisted.signals)
        let next = persisted.feedState.queue.drop { $0.id != id }.filter { ids.contains($0.id) }
        return (next.first { !hardDays.isHard($0) } ?? next.first).flatMap { ids.firstIndex(of: $0.id) }
    }

    /// How many posts stand above the one this visit opened on. Those of yesterday can leave, or
    /// be told whole further down. When the opening itself is hidden, or told anew under
    /// another name, the top is the first post that did not stand above it.
    var postsAboveTheOpening: Int {
        let posts = readablePosts
        guard let kept = UserDefaults.standard.stringArray(forKey: Self.openingDefaultsKey),
              let opening = kept.first else { return 0 }
        let above = Set(kept.dropFirst())
        return posts.firstIndex { $0.id == opening }
            ?? posts.firstIndex { !above.contains($0.id) } ?? 0
    }

    /// The post this visit opened on, or the one that stands there now.
    var openingPostID: String? {
        readablePosts.dropFirst(postsAboveTheOpening).first?.id
    }

    /// Whether it takes more than a swipe or two from there back to this post.
    func isFarFromTheOpening(_ postID: String) -> Bool {
        let ids = readablePosts.map(\.id)
        guard let here = ids.firstIndex(of: postID) else { return false }
        return abs(here - postsAboveTheOpening) > 2
    }

    /// The one way the feed gets a new order.
    func setQueue(_ queue: [PostSpec]) {
        persisted.feedState.queue = queue
        persisted.feedState.lastShownPositions = [:]
        for (position, post) in queue.enumerated() {
            for assetID in post.orderedAssetIDs {
                persisted.feedState.lastShownPositions[assetID] = position
            }
        }
    }
}

// MARK: - No feed

/// Why a finished look at the library left nothing to show.
enum EmptyFeed: Equatable {
    /// A few photographs were just added, and are being read.
    case looking
    /// Limited access, and no photograph in it.
    case nothingChosen
    /// Limited access, and no story in what it holds.
    case tooFewChosen(Int)
    case noPhotos
    /// There were stories, and the reader has hidden them all.
    case allHidden
    case nothingUsable(Int)
    /// Nothing since the year the reader chose, and there may be something before it.
    case nothingSince
    /// Photographs that could not be read here yet, and whether those are most
    /// of the library.
    case inICloud(most: Bool)
}

extension AppModel {
    /// Photographs are being read, and whoever stands behind the last post waits for theirs: they
    /// have just picked some, or every post went with its photographs.
    var isWaitedForAtTheEnd: Bool {
        isLookingAtPhotos && (photoAuthorization == .limited || postsWithPhotographs == 0)
    }

    var emptyFeed: EmptyFeed {
        _ = persistedStateRevision
        if isLookingAtPhotos { return .looking }
        let count = libraryLooksEmpty ? 0 : persisted.assets.count
        let isLimited = photoAuthorization == .limited
        if count == 0 { return isLimited ? .nothingChosen : .noPhotos }
        // Before iCloud: these posts are there already, one tap away. Only while
        // Settings still has some of them to show again. One from before the year that was
        // chosen cannot be.
        if hiddenItems.contains(where: { !$0.isFromBefore }) { return .allHidden }
        // A download that failed is still a photograph nobody has looked at. One that
        // is on the phone and could not be looked at waits for nothing in iCloud.
        // One that was judged by its small copy waits there to be read. A clip that is too
        // long to download is not waited for, and one that was deleted is nowhere.
        let unread = persisted.ioFailureReasons.lazy.filter {
            !self.isLeftOut($0.key)
                && self.assetsByStableID[$0.key].map(Self.isTooLongToFetch) == false
        }.count {
            persisted.signals[$0.key] == nil
                ? ![Self.failedLookReason, Self.failedReadingReason, Self.unopenedReason].contains($0.value)
                : $0.value == Self.deferredFetchReason || $0.value == Self.failedFetchReason
        }
        if unread > 0 { return .inICloud(most: unread * 2 >= librarySize) }
        if firstYear != nil { return .nothingSince }
        return isLimited ? .tooFewChosen(count) : .nothingUsable(count)
    }
}
