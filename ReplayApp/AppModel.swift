@preconcurrency import AVFoundation
import Foundation
import Observation
import Photos
import ReplayCore
import SwiftUI
import UIKit

enum AppPhase: Equatable {
    case restoring
    case needsPermission
    case permissionDenied
    case indexing
    case ready
    case emptyLibrary
    case failed(String)
}

enum IndexReason: String, Sendable {
    case initial
    case libraryChange
    case background
    case manual
    case exclusionsChanged
    /// The reader asked for the photos that are waiting in iCloud.
    case fetchWaiting
}

/// Collapses a burst of PhotoKit change notifications into one relaunch.
///
/// PhotoKit says that something changed, not what, and much of the churn is
/// the app's own fetching. Each arrival re-arms one timer: the burst is
/// serviced after `quietWindow` of quiet, or `maxDefer` after its first
/// arrival, so that constant churn cannot hold back a real new photo.
/// Time is a monotonic `Double` (`ProcessInfo.systemUptime`), which keeps the
/// decision a pure function.
struct LibraryChangeCoalescer {
    let quietWindow: Double
    let maxDefer: Double
    private var burstStart: Double?

    /// Written out because the private `burstStart` would make the memberwise
    /// initializer private too.
    init(quietWindow: Double, maxDefer: Double) {
        self.quietWindow = quietWindow
        self.maxDefer = maxDefer
    }

    /// Records an arrival and returns how long the (single, re-armed) timer
    /// should now wait before servicing the burst.
    mutating func secondsToWait(arrivalAt now: Double) -> Double {
        let start = burstStart ?? now
        burstStart = start
        return max(0, min(now + quietWindow, start + maxDefer) - now)
    }

    /// The burst was relaunched, so the ceiling starts again at the next arrival.
    /// Without this every later change would be serviced at once.
    mutating func serviced() {
        burstStart = nil
    }
}

@MainActor
@Observable
final class AppModel {
    var phase: AppPhase = .restoring {
        // Cold launch is a race between the scene going active, authorization
        // loading and the state being read. Asking for a pass again whenever `phase`
        // reaches a workable value covers every order; `ensurePassAlive` is
        // idempotent.
        didSet {
            if phase == .indexing, oldValue != .indexing { beginWait() }
            if phase == .ready || phase == .indexing { ensurePassAlive() }
            if phase == .permissionDenied { playback.transitionMusic(to: nil) }
            // Nobody is on a post behind the empty page. One whose photographs are gone would
            // wait there for its page to be turned, and come back with the next ones.
            if phase == .emptyLibrary { onScreenPostID = nil }
        }
    }
    /// A night made the feed in a process that nobody had opened. It is drawn once the
    /// visit has put it in its order, or the first page and its song would change by
    /// themselves.
    var waitsForItsVisit = false
    var showsTheFeed: Bool {
        !waitsForItsVisit && (phase == .ready || phase == .emptyLibrary)
    }
    var photoAuthorization: PHAuthorizationStatus = .notDetermined
    private(set) var isIndexing = false
    /// How much of the first chapter has been looked at, for the wait screen;
    /// nil whenever nobody is waiting.
    var indexingProgress: Double?
    /// The one line under the number on the wait screen. See `AppModel+Wait`.
    var waitLine: WaitLine = .reading
    @ObservationIgnored var waitEstimate = WaitEstimate()
    @ObservationIgnored var waitIsFinishing = false
    /// The line has said so, and does not take it back.
    @ObservationIgnored var waitSaidFinishing = false
    /// Seconds somebody has waited for their first feed, also when the pass was broken off.
    @ObservationIgnored var waitedForTheFirst = 0.0
    /// What the latest arrangement of a first feed asked of a phone as quick as this one.
    @ObservationIgnored var openingRules = OpeningDoor.standard
    /// Those that `Photos since` leaves out, of the photographs that were looked at and of
    /// those that had their turn. Counted once for every first chapter.
    @ObservationIgnored var leftOut = (looked: 0, tried: 0)
    /// How many of a few photographs were looked at before the app was let see all of them
    /// (`beginAgainWithAll`). Nobody has waited for these.
    @ObservationIgnored var knownFromTheFew = 0
    /// What the first posts of the latest arrangement show.
    @ObservationIgnored var openingPhotographs: [String] = []
    /// Which of the reader's own songs each post plays. Never saved.
    @ObservationIgnored var dealtSongs: [String: String] = [:]
    /// The scan waits for a dangerously hot phone to cool.
    @ObservationIgnored var isCoolingDown = false
    @ObservationIgnored var waitResumedUntil: ContinuousClock.Instant?
    /// How long the last rebuild took on this phone.
    @ObservationIgnored var rebuildSeconds = 5.0
    /// The stories the globe may tell while the first feed is being made.
    @ObservationIgnored var waitStories: [PostSpec] = []
    /// What the sketches so far think of their photographs.
    @ObservationIgnored var sketchWorth: [String: Double] = [:]
    /// The feed is in place behind the earth, which is on its way to the first
    /// post. See `AppModel.arrive`.
    var isArriving = false
    /// Every photograph of the page it opens on is on the glass.
    var isFirstPageDrawn = false
    /// Whether the wait screen is up.
    var isWaiting: Bool { phase == .indexing || isArriving }
    @ObservationIgnored var photographsOnTheGlobe: Set<String> = []
    /// Photographs of the posts the feed is about to open with.
    @ObservationIgnored var photographsKeptOffTheGlobe: Set<String> = []
    /// The globe's first stories are being read.
    @ObservationIgnored var isReadingStories = false
    @ObservationIgnored var drawnPhotographs: Set<String> = []
    /// The share being prepared, if any. See `AppModel+Share`.
    var sharing: ActiveShare? {
        didSet {
            guard (oldValue == nil) != (sharing == nil) else { return }
            UIApplication.shared.isIdleTimerDisabled = needsScreen
        }
    }
    #if DEBUG
    var presentedError: String?
    var inspectorPresented = false
    #endif
    /// Where the app wants the pager to go. Never a read: the reader's own
    /// turns, VoiceOver's among them, happen in the pager.
    private(set) var requestedVisiblePostID: String?
    /// The loved posts while they are open, as they were when they were opened.
    /// A heart taken away in there leaves the post where it is until the reader
    /// comes back: they are looking at it.
    var lovedShelf: [PostSpec]? { didSet { playback.lovedIsOpen(lovedShelf != nil) } }
    /// The story that can still be brought back with Undo.
    var justHidden: JustHidden?
    /// The hearts taken away a moment ago, the last one at the end.
    @ObservationIgnored var heartsTakenAway: [HeartTakenAway] = []
    /// A song is heard over a photograph, and not for long (`ReplayWindow`).
    @ObservationIgnored var isListenedTo = false

    /// Owned by `PlaybackController`, which knows what is audible.
    var isMuted: Bool {
        get { playback.isMuted }
        set { setMuted(newValue) }
    }

    @ObservationIgnored let photoLibrary: PhotoLibraryAdapter
    @ObservationIgnored let playback: PlaybackController
    /// Videos longer than this are scored only from bytes already on the phone;
    /// indexing never downloads them. A longer recording could outweigh all the
    /// other fetches of a pass.
    nonisolated static let videoNetworkFetchMaximumDuration: TimeInterval = 600

    /// Recorded against an asset the first pass could not read locally. It is not
    /// a failure: the pixels are in iCloud and the app has chosen not to fetch
    /// them yet. `local-bytes-unavailable-offline` means a fetch was allowed and
    /// failed, and is retried a few at a time on any pass. A deferred asset is
    /// retried only by a pass that may use the network (`DeferredFetchGate`).
    nonisolated static let deferredFetchReason = "deferred-until-wifi-and-power"
    /// It was asked for over Wi-Fi and did not come.
    nonisolated static let failedFetchReason = "local-bytes-unavailable-offline"
    /// It is on the phone and does not open, or Photos said nothing about it
    /// (`UnopenedFiles`). No Wi-Fi helps with that.
    nonisolated static let unopenedReason = "could-not-be-opened"
    /// The photograph is on the phone and looking at it went wrong.
    nonisolated static let failedLookReason = "could-not-be-looked-at"
    /// It is on the phone, and nobody could read the words in it.
    nonisolated static let failedReadingReason = "could-not-be-read"

    /// Whether this pass may fetch pixels from iCloud. Never on a first pass: the
    /// first feed is built from what is already on the phone. See
    /// `DeferredFetchGate`.
    @ObservationIgnored var indexingAllowsNetworkFetch = false
    /// Downloads of this pass that failed one after the other. See `noteFetch`.
    @ObservationIgnored var fetchesFailedInARow = 0
    /// Those that were asked for in an earlier pass and did not come.
    @ObservationIgnored var askedForBefore: Set<String> = []
    /// Which change of the network or the battery had come when the last pass began, if
    /// that pass could ask iCloud. See `fetchWhatWaits`.
    @ObservationIgnored var askedICloudAtChange: Int?
    /// For the tests: a test is always on screen.
    @ObservationIgnored var isInBackground: () -> Bool = {
        UIApplication.shared.applicationState == .background
    }
    /// How long a clip that is only in iCloud may take to come and be read. Less than the
    /// two minutes of silence after which a pass counts as hung (`ensurePassAlive`).
    @ObservationIgnored var patienceWithAFilm = Duration.seconds(100)
    /// When the app came back from being away. See `wasJustAsleep`.
    @ObservationIgnored var wokeUpAt: ContinuousClock.Instant?
    /// See `tellHowPicturesCame`.
    @ObservationIgnored var receivedWhenTold = DeferredFetchGate.receivedOverWiFi
    /// Photographs have come or gone since the running pass read the library.
    @ObservationIgnored var libraryHasNews = false
    /// See `mayFetchToRead`.
    @ObservationIgnored var fetchesToRead = FetchesToRead()
    /// See `isAwaited`.
    @ObservationIgnored var picturesNobodyGot = PicturesNobodyGot()
    /// The same for the files that say whether a camera took a picture, and which this
    /// pass has asked for. See `mayFetchItsFile`.
    @ObservationIgnored var filesToRead = FetchesToRead()
    @ObservationIgnored var askedForTheirFile: Set<String> = []
    /// Only the tests put in another one.
    @ObservationIgnored var vision = VisionAdapter()
    /// And here another photo library.
    @ObservationIgnored lazy var picturesToRead = photoLibrary.picturesToRead
    @ObservationIgnored let exporter = ExportService()
    @ObservationIgnored var shareTask: Task<Void, Never>?
    /// The earth behind the last pages of the feed.
    @ObservationIgnored let feedEarth = FeedEarth()
    /// Nil while `UnlockSwitch` is off: nothing asks the App Store anything.
    @ObservationIgnored let purchases = UnlockSwitch.makeStore()
    #if DEBUG
    /// A test gives it a folder of its own, and can end the app and open it again.
    @ObservationIgnored var persistence = AppPersistence.shared
    /// A state made up by a test. Tests run inside the installed app, whose
    /// one file is the reader's real feed, so this is never written.
    @ObservationIgnored var holdsTestState = false
    #else
    @ObservationIgnored let persistence = AppPersistence.shared
    #endif
    @ObservationIgnored var musicLibrary: MusicLibrary?
    /// What `posts` is derived from lives in here, but for `picturesInDoubt` and
    /// `unmeasurableAssetIDs`, so these three let go of it. A `didSet` that never reads
    /// `oldValue` is modified in place (SE-0268), so nested writes cost no copy.
    @ObservationIgnored var persisted = PersistedReplayState() {
        didSet {
            cachedPosts = nil
            indexNeedsSaving = true
        }
    }
    /// Whether anything but the reader's part changed since the index was last
    /// written. See `savePersisted`.
    @ObservationIgnored var indexNeedsSaving = false
    @ObservationIgnored var indexIsBeingSaved = false
    /// How long the last save of the index took. See `saveSoon`.
    @ObservationIgnored var lastSaveSeconds = 0.0
    @ObservationIgnored var pendingReaderSave: Task<Void, Never>?
    @ObservationIgnored var started = false
    /// Whether `persisted` has been read off disk. Separate from `started`
    /// because a background pass loads state without starting the UI.
    @ObservationIgnored var stateLoaded = false
    @ObservationIgnored var pendingIndexReason: IndexReason?
    /// A pass whose task exists but has not entered `indexLibrary` yet — the
    /// window `isIndexing` cannot see, and the one two launches in the same
    /// turn both fall into. See `PassLaunchGate`.
    @ObservationIgnored var passLaunchInFlight: IndexReason?
    /// What the pass that is running was asked for, and whether it has looked
    /// at the library yet. Together they answer "is this launch a request the
    /// running pass is already serving?" — see `PassLaunchGate`.
    @ObservationIgnored var passRunningReason: IndexReason?
    @ObservationIgnored var passHasReadTheLibrary = false
    /// 20 s is longer than the gaps inside a burst of the app's own changes,
    /// and 90 s is longer than such a burst, so a real one is not held long.
    @ObservationIgnored var libraryChangeCoalescer =
        LibraryChangeCoalescer(quietWindow: 20, maxDefer: 90)
    /// The one armed timer for the current burst of library changes. Exactly
    /// one exists at a time — every arrival cancels and re-arms it.
    @ObservationIgnored var libraryChangeTask: Task<Void, Never>?
    /// See `takeOutWhatWentWhileReading`.
    @ObservationIgnored var goneWhileReading: Set<String> = []
    /// Those of them that were recovered since the last arrangement of this pass began.
    @ObservationIgnored var backWhileReading: Set<String> = []
    #if DEBUG
    @ObservationIgnored var inspectorTapCount = 0
    #endif
    /// O(1) lookups for per-render asset metadata.
    @ObservationIgnored var assetsByStableID: [String: AssetRecord] = [:]
    /// Moves when a photograph's own file told something its record did not know.
    @ObservationIgnored private var timesFilesWereHeard = 0
    /// True once the reader has been let into the feed. From then on the visible
    /// queue is append-only: reruns may add posts and hard exclusions may remove
    /// them, but there are no more provisional wholesale rebuilds.
    @ObservationIgnored var hasStableFirstFeed = false
    @ObservationIgnored var pendingSaveTask: Task<Void, Never>?
    /// The one refill owed to everything the reader hid. See `AppModel+Hidden`.
    @ObservationIgnored var refillTask: Task<Void, Never>?
    @ObservationIgnored var refillIsOwed = false
    /// New pictures that this pass told in the post on screen. Nothing changes under
    /// somebody's eyes, so they wait for the next pass (`AppModel+CatchUp`).
    @ObservationIgnored var heldBack: Set<String> = []
    /// Whether the index on disk says so already. See `writeDownWhatIsOwed`.
    @ObservationIgnored var isOwedOnDisk = false
    /// How many refills have run. Read by the tests.
    @ObservationIgnored var refillCount = 0
    /// The running indexing pass, retained so that Start Over can cancel it and
    /// wait for it to unwind before wiping state; otherwise it would go on writing
    /// and saving the wiped state.
    @ObservationIgnored var indexTask: Task<Void, Never>?
    /// Full feature prints keyed by asset ID, kept out of the observable JSON
    /// state. The pipeline uses them in place of the compact 64-d vectors wherever
    /// they exist.
    @ObservationIgnored var fullEmbeddings: [String: FeaturePrint] = [:]
    /// The vectors' file was there and did not open this launch, which is not
    /// the same as holding nothing. See `ScanStateGuard.vectorsToReadAgain`.
    @ObservationIgnored var embeddingsCouldNotBeRead = false
    /// The small grey picture of each photo, for "is this the same shot".
    @ObservationIgnored var plates: [String: GreyPlate] = [:]
    @ObservationIgnored var printsInMemory = PrintsInMemory()
    /// True once the current pass has attempted Vision on every planned
    /// asset, letting Core's streaming-readiness gate stand down so
    /// permanently unscorable media stops holding real stories back.
    @ObservationIgnored var visionPassAttemptedAll = false
    /// The pinned calibration sample (see CalibrationPopulation): chosen
    /// once per pass from the full metadata, and frozen. The thresholds are
    /// measured over it as soon as all of it has been looked at, and no
    /// longer change with what is looked at after that.
    @ObservationIgnored var calibrationSampleIDs: [String] = []
    /// The sample members the plan actually schedules (metadata-prefiltered
    /// members never score and must not hold calibration readiness hostage).
    @ObservationIgnored var calibrationPlannedIDs: Set<String> = []

    /// The photographs of every journey the last arrangement knew of. Nil before the first.
    @ObservationIgnored var knownJourneys: [[String]]?

    /// Whether a finger is moving a page of the feed, or of the loved posts over it, or one is
    /// still on its way. What works behind the reader makes room for that.
    @ObservationIgnored var movesAPage: [FeedPagerView.Kind: () -> Bool] = [:]
    /// How many readable photographs make a first chapter. Grows only when a
    /// roll is so full of things nobody would post that the first ones do not
    /// make a feed. See `AppModel+FirstChapter`.
    @ObservationIgnored var chapterFrames = DeviceFeedDefaults.chapterFrames
    @ObservationIgnored var picturesInDoubt = PicturesInDoubt() { didSet { cachedPosts = nil } }
    /// Asked for before there was a page. See `AppModel+Reopen`.
    @ObservationIgnored var fetchedForThePage: Set<ReadyKey> = []
    /// Whether a photograph has been drawn since the launch. For the trace.
    @ObservationIgnored var hasDrawnOne = false
    /// See `makeReady`. Once a launch.
    @ObservationIgnored var readying: Task<Void, Never>?
    /// Lanes that are reading words at the moment, which looking does without.
    @ObservationIgnored var lanesReading = 0
    /// Whether photographs are being looked at, so reading leaves lanes to that.
    @ObservationIgnored var isLookingAtChapter = false
    /// Photographs known to have been read and to be nobody's papers, so the
    /// question is not asked again on every page turn.
    @ObservationIgnored var clearedAssetIDs: Set<String> = []
    /// Pictures Vision could not measure since the app was opened, and wide clips whose film
    /// could not be asked. Nobody asks again before the next time it is opened.
    @ObservationIgnored var unmeasurableAssetIDs: Set<String> = [] { didSet { cachedPosts = nil } }
    /// See `keepShowingWhatWasNeverMeasured`.
    @ObservationIgnored var shownUnmeasuredAssetIDs: Set<String> = []
    /// Spec copies of every revealed post, so a late assembly upset can pin
    /// the shown posts in place instead of yanking them.
    @ObservationIgnored var revealedSpecsByID: [String: PostSpec] = [:]
    /// Whether the feed is on screen. Scheduled and change-driven passes are
    /// only allowed to run while it is not.
    @ObservationIgnored var isSceneActive = true
    /// When the app was last left; nil while somebody is looking at it.
    @ObservationIgnored var leftAt: ContinuousClock.Instant?

    // `persisted` stays ignored so thousands of per-asset Vision writes do not
    // invalidate SwiftUI. View-facing projections explicitly read this token,
    // which is advanced only when a coherent state is ready to publish.
    var persistedStateRevision: UInt64 = 0
    private(set) var stageTimings: [StageTiming] = []
    private(set) var stageTotals: [StageTotal] = []

    /// True when a snapshot could not be written for lack of room. Without saying
    /// so, the pass would carry on and the next launch would rescan from the last
    /// write that worked. Cleared by the first save that succeeds. See
    /// `savePersisted`.
    var storageIsFull = false

    init(photoLibrary: PhotoLibraryAdapter) {
        self.photoLibrary = photoLibrary
        playback = PlaybackController(photoLibrary: photoLibrary)
        // Read once, at launch. Both values are rewritten while the app runs, and
        // what matters is what was true when the process started.
        launchResumePostID = UserDefaults.standard
            .string(forKey: Self.resumePostIDDefaultsKey)
        let stamp = UserDefaults.standard
            .double(forKey: Self.lastActiveAtDefaultsKey)
        launchLastActiveAt = stamp > 0
            ? Date(timeIntervalSince1970: stamp)
            : nil
        goBackToThePage(of: launchResumePostID)
    }

    /// Written by `FeedView` through `@AppStorage`; read here, once, at launch.
    static let resumePostIDDefaultsKey = "replay.resumePostID"
    /// When the app last left the foreground. See `FeedOpenPolicy`.
    static let lastActiveAtDefaultsKey = "replay.lastActiveAt"

    @ObservationIgnored var launchResumePostID: String?
    @ObservationIgnored var launchLastActiveAt: Date?

    // MARK: Coming back — see `AppModel+Visit` and `AppModel+CatchUp`

    /// Goes up when the feed is arranged for a new visit. The pager is made
    /// again on it, so a new visit always begins at the first page.
    var visitNumber = 0
    /// A fetch came back with nothing although the index holds photographs:
    /// the selection was emptied, or access went away. The index is kept.
    var libraryLooksEmpty = false
    /// New photographs are being read. Said only where somebody may be waiting
    /// for them: on an empty screen, and at the end of a feed they picked for.
    var isLookingAtPhotos = false
    /// The post on screen, and whether the reader has gone past the last one
    /// to the card behind it.
    @ObservationIgnored var onScreenPostID: String?
    @ObservationIgnored var readerIsAtTheEnd = false
    @ObservationIgnored var visitIsOpen = false
    /// How many posts the feed had when it was last ranked. What is missing
    /// since then was hidden or deleted, and may be replaced.
    @ObservationIgnored var feedLength: Int?
    @ObservationIgnored var libraryCheck: Task<Void, Never>?
    @ObservationIgnored var embeddingLoad: Task<Void, Never>?
    /// Rebuilds that hold on to the prints. See `letGoOfPrints`.
    @ObservationIgnored var rebuildsRunning = 0

    /// Where the feed opens on this launch, decided against the clock as it
    /// stood when the process started. See `FeedOpenPolicy`.
    func launchOpening(in postIDs: [String]) -> FeedOpenPolicy.Opening {
        guard visitNumber == 0 else { return .top }
        return FeedOpenPolicy.opening(
            resumePostID: launchResumePostID,
            resumePostIsInQueue: launchResumePostID
                .map(postIDs.contains) ?? false,
            lastActiveAt: launchLastActiveAt,
            now: Date(),
            opensAtTheTop: !RuleSwitches.isDisabled("feed.opensAtTheTop"),
            configuration: Self.pipelineConfiguration
        )
    }

    /// One trace line per open: the page the reader actually landed on.
    func markFeedOpen(postID: String?, index: Int, resumed: Bool) {
        let depth = posts.count
        Task {
            await FirstOpenTrace.shared.mark(
                "feed.open",
                [
                    "index": Double(index),
                    "resumed": resumed ? 1 : 0,
                    "posts": Double(depth),
                ],
                text: ["post": postID ?? ""]
            )
        }
    }

    /// The published prefix of the queue, cached. One `FeedView` body pass asks
    /// for `posts` several times and each read would copy the prefix. Whatever it
    /// depends on drops this when it changes (see `persisted`).
    @ObservationIgnored var cachedPosts: [PostSpec]?

    /// Reads with no mutation between them return the same buffer, which makes
    /// `applySnapshot`'s "did anything change?" comparison O(1).
    var posts: [PostSpec] {
        _ = persistedStateRevision
        if let cachedPosts { return cachedPosts }
        let computed = computedPosts
        cachedPosts = computed
        return computed
    }

    /// What a reader can reach: nothing until the first chapter is ready, then
    /// every post up to the first one that holds a photograph nobody has read
    /// (`ReadBeforeShow`). The rest of the queue is still being read, and the
    /// foot of the feed says so.
    var computedPosts: [PostSpec] {
        guard persisted.checkpoint.lastCompletedAt != nil
            || persisted.feedState.streamingReveal?.isOpen == true
        else { return [] }
        // A finished feed has nothing on its way that a post could be waiting
        // behind, so one that cannot be shown does not hide the ones after it.
        if persisted.checkpoint.lastCompletedAt != nil {
            let held = heldDeletedPostID
            return persisted.feedState.queue.filter { $0.id == held || isCleared($0) }
        }
        return Array(persisted.feedState.queue.prefix(clearedDepth))
    }

    /// Whether every post there is can be reached. After an update that made
    /// the feed again, most of it is still being read when it opens.
    var feedIsWhole: Bool {
        firstPassComplete && posts.count == persisted.feedState.queue.count
    }

    /// True once a complete pass exists; the feed footer uses it to tell "more
    /// stories on the way" from "all caught up". Deferred assets are left out on
    /// purpose: they may be days away, and the footer's spinner must not run that
    /// long.
    var firstPassComplete: Bool {
        _ = persistedStateRevision
        return persisted.checkpoint.lastCompletedAt != nil
    }

    /// Assets whose pixels are in iCloud, waiting for a pass that may use the
    /// network, or asked for in vain.
    var deferredAssetCount: Int {
        _ = persistedStateRevision
        return persisted.ioFailureReasons.keys.count(where: isOnlyInICloud)
    }

    /// Whether Settings says of it that it is only in iCloud.
    func isOnlyInICloud(_ id: String) -> Bool {
        (persisted.ioFailureReasons[id] == Self.deferredFetchReason || didNotCome(id))
            && !isLeftOut(id) && !persisted.feedState.hiddenAssetIDs.contains(id)
    }

    /// Whether the background scheduler should be asking for network
    /// connectivity. Read by `BackgroundIndexing` on every foreground.
    var hasDeferredFetchWork: Bool { awaitedAssetCount > 0 }

    /// All that a pass would ask iCloud for. What is never to be shown is looked at once, for
    /// its other takes, and is in no number anybody reads.
    var awaitedAssetCount: Int {
        persisted.ioFailureReasons.count {
            isAwaited($0.key) && !isLeftOut($0.key)
                && (persisted.signals[$0.key] == nil
                    || !persisted.feedState.hiddenAssetIDs.contains($0.key))
        }
    }

    /// No pass has ever finished, so everything past the reader's lock is
    /// still a draft.
    ///
    /// Photographs waiting in iCloud do not make a finished feed a draft
    /// again. The pass that fetches them slips their posts in like any others
    /// (`catchUp`), and while nobody is looking it may rank what is unread
    /// once more (`redraftUnread`).
    var feedIsProvisional: Bool {
        persisted.checkpoint.lastCompletedAt == nil
    }

    /// The checkpoint's view of the draft, in the shape the policy speaks.
    var deferredDraftState: DeferredDraftPolicy.State {
        DeferredDraftPolicy.State(
            startedAt: persisted.checkpoint.deferredDraftStartedAt,
            assetCount: persisted.checkpoint.deferredDraftAssetCount
        )
    }

    /// Whether the deferred heal is still plausibly on its way — the rule
    /// lives in `DeferredDraftPolicy`, where it can be tested.
    var deferredDraftIsLive: Bool {
        DeferredDraftPolicy.isLive(
            deferredDraftState,
            now: .now,
            configuration: Self.pipelineConfiguration
        )
    }

    /// Stamps the deferred draft's clock. Called at the end of every completed
    /// pass, which is the only place `deferredAssetCount` can have changed.
    func noteDeferredDraftProgress() {
        let next = DeferredDraftPolicy.advance(
            deferredDraftState,
            deferredAssetCount: deferredAssetCount,
            now: .now,
            configuration: Self.pipelineConfiguration
        )
        persisted.checkpoint.deferredDraftStartedAt = next.startedAt
        persisted.checkpoint.deferredDraftAssetCount = next.assetCount
    }

    var excludedDateRanges: [DateRange] {
        _ = persistedStateRevision
        return persisted.feedState.excludedDateRanges
    }

    var indexedAssets: [AssetRecord] {
        _ = persistedStateRevision
        return persisted.assets
    }

    var visionSignals: [String: VisionSignals] {
        _ = persistedStateRevision
        return persisted.signals
    }

    var sessions: [Session] {
        _ = persistedStateRevision
        return persisted.sessions
    }

    var clusters: [ClusterCandidate] {
        _ = persistedStateRevision
        return persisted.clusters
    }

    var assetDecisions: [AssetDecision] {
        _ = persistedStateRevision
        return persisted.decisions
    }

    var rankingExplanations: [RankingBreakdown] {
        _ = persistedStateRevision
        return persisted.rankingExplanations
    }

    var tellingHistory: [String: [TellingRecord]] {
        _ = persistedStateRevision
        return persisted.feedState.tellingHistory
    }

    var scoredAssetCount: Int {
        _ = persistedStateRevision
        return persisted.checkpoint.scoredAssetIDs.count
    }

    /// The state of the streamed reveal, for the debug inspector.
    var streamingRevealState: StreamingRevealState? {
        _ = persistedStateRevision
        return persisted.feedState.streamingReveal
    }

    /// How many posts of the current assembly are published to the reader.
    /// Equal to the queue's own depth once the pass completes.
    var publishedPostDepth: Int {
        _ = persistedStateRevision
        return posts.count
    }

    /// Back to the black launch screen, for a launch that is tried again.
    /// Here because only this file may move `phase`.
    func returnToLaunch() {
        phase = .restoring
    }

    /// Reads the index off disk. Separate from `start()` because a background pass
    /// can be the first thing that runs in a process, and `indexLibrary` on an
    /// unloaded `persisted` would rescore the whole library and save over the real
    /// index.
    ///
    /// Idempotent; touches neither `phase`, permissions nor the pass scheduler.
    func loadPersistedStateIfNeeded() async throws {
        guard !stateLoaded else { return }
        let state = try await persistence.load()
        // The launch and a background window can both be waiting here. The first
        // one through may have moved on already.
        guard !stateLoaded else { return }
        persisted = state
        picturesNobodyGot = PicturesNobodyGot(
            askedAt: state.checkpoint.nobodyGotAt, putOffAt: state.checkpoint.didNotComeAt
        )
        picturesInDoubt = Self.doubts(in: state)
        indexNeedsSaving = false
        feedLength = persisted.feedState.queue.count
        // Tens of megabytes that only grouping reads. The feed does not wait
        // for them; everything that ranks waits for this task.
        rebuildAssetIndex()
        // The post they were at keeps what was deleted until the page is turned, and the app was
        // ended before that. The others of it stay.
        let feed = persisted.feedState.queue.map(\.id)
        trimDeletedPhotographs()
        goOnBehindWhatWent(from: feed)
        restampCaptionsAsTimeAndPlace()
        adoptEarlierHearts()
        adoptEarlierHiddenStories()
        leaveOutWhatWasHidden()
        beginAgainUnderNewRules()
        loadPrintsForThePages()
        keepShowingWhatWasNeverMeasured()
        stateLoaded = true
    }

    /// What was in doubt when the app was ended, of the pictures in the feed.
    private static func doubts(in state: PersistedReplayState) -> PicturesInDoubt {
        PicturesInDoubt(open: state.checkpoint.inDoubt?.intersection(
            state.feedState.queue.flatMap(\.orderedAssetIDs)
        ) ?? [])
    }

    /// Derives every queued post's words again from the fact sheet it carries, so
    /// a saved queue gets new wording without a pipeline pass; the feed opens on
    /// it while the pass runs behind. Stamped, so it runs once per version.
    ///
    /// `captionNamesNothing` is rewritten too, because ranking reads it.
    func restampCaptionsAsTimeAndPlace() {
        let restampVersion = 1
        guard persisted.checkpoint.timePlaceRestampVersion != restampVersion
        else { return }
        persisted.checkpoint.timePlaceRestampVersion = restampVersion
        var restamped = 0
        for index in persisted.feedState.queue.indices {
            // A post without `captionInputs` keeps its words until it is replaced.
            guard let inputs = persisted.feedState.queue[index].captionInputs
            else { continue }
            let caption = TimePlaceCaption.write(inputs: inputs)
            guard persisted.feedState.queue[index].headline
                != caption.copy.headline
                || persisted.feedState.queue[index].subhead
                    != caption.copy.subhead else { continue }
            persisted.feedState.queue[index].headline = caption.copy.headline
            persisted.feedState.queue[index].subhead = caption.copy.subhead
            persisted.feedState.queue[index].captionFamily = caption.copy.family
            persisted.feedState.queue[index].captionNamesNothing =
                caption.namesNothing
            restamped += 1
        }
        if restamped > 0 {
            let count = restamped
            Task {
                await FirstOpenTrace.shared.mark(
                    "captions.restamped", ["count": Double(count)]
                )
            }
        }
    }

    /// Prepares the model for a `BGProcessingTask` pass in a process
    /// nobody may have looked at. Returns false when this window must be
    /// skipped rather than risk indexing against state that was never read.
    func prepareForBackgroundPass() async -> Bool {
        do {
            try await loadPersistedStateIfNeeded()
        } catch {
            return false
        }
        // A `BGProcessingTask` runs by definition while the app is not in
        // front of anybody. Without this the "nothing recomputes while the
        // user is looking at the feed" guard reads the launch default of
        // `true` and defers the pass to a next launch that will do the same.
        // Who opened the app while the state was being read is looking at it.
        isSceneActive = visitIsOpen
        if musicLibrary == nil { musicLibrary = try? MusicLibrary.load() }
        // `indexLibrary` gates on this, and in a process the UI never touched
        // nothing has read it — an unset `.notDetermined` would make every
        // background pass a silent no-op.
        photoAuthorization = photoLibrary.authorizationStatus
        switch photoAuthorization {
        case .authorized, .limited:
            break
        default:
            return false
        }
        // Only where there is a library to open, or nothing would take it back.
        if !started { waitsForItsVisit = true }
        // See `BackgroundPassPolicy.admitsWindow`.
        guard BackgroundPassPolicy.admitsWindow(
            firstPassComplete: persisted.checkpoint.lastCompletedAt != nil,
            revealIsOpen: persisted.feedState.streamingReveal?.isOpen == true,
            scoredAssetCount: persisted.checkpoint.scoredAssetIDs.count
        ) else { return false }
        if !persisted.feedState.queue.isEmpty { hasStableFirstFeed = true }
        // Photographs taken today are what most nights are for, and the index
        // on disk has never heard of them.
        if persisted.checkpoint.lastCompletedAt != nil,
           await libraryDiffers() {
            persisted.checkpoint.hasDeferredLibraryChange = true
        }
        return true
    }

    // MARK: - background work

    /// Assets the checkpoint has never scored, counted against the last known
    /// library. Asking PhotoKit for the current one is a full fetch, which is
    /// too much to pay for a schedule.
    var unscoredAssetCount: Int {
        max(0, persisted.assets.count - persisted.checkpoint.scoredAssetIDs.count
            - (persisted.checkpoint.neverLookedAt ?? 0))
    }

    /// What the background schedule needs to know about unfinished work.
    var backgroundWorkState: BackgroundPassPolicy.WorkState {
        BackgroundPassPolicy.WorkState(
            unscoredAssetCount: unscoredAssetCount,
            firstPassComplete: persisted.checkpoint.lastCompletedAt != nil,
            // What only waits for the reader to turn the page needs no night.
            hasDeferredLibraryChange: persisted.checkpoint.hasDeferredLibraryChange
                || persisted.checkpoint.unrankedAssetIDs.map { $0 != heldBack } ?? false,
            hasDeferredFetchWork: hasDeferredFetchWork
        )
    }

    func start() async {
        guard !started else { return }
        started = true
        ShareFolder.removeAll()
        // Watch the interface and the battery from launch, so the first pass
        // that wants the network is not refused merely because nothing had
        // asked the system about the path yet.
        DeferredFetchGate.shared.start()
        DeferredFetchGate.shared.onChange = { [weak self] in self?.fetchWhatWaits() }
        DeferredFetchGate.shared.onReturn = { [weak self] in self?.askAgainForThePage() }
        // Not awaited: what was bought is remembered, and the feed must not wait
        // for the App Store's records to be read.
        if let purchases { Task { await purchases.start() } }
        fetchLastPage()

        do {
            try await loadPersistedStateIfNeeded()
            // Times the state load, which is paid on every launch before the feed can
            // open from disk.
            await FirstOpenTrace.shared.mark("state.loaded", [
                "assets": Double(persisted.assets.count),
                "signals": Double(persisted.signals.count),
                "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                "queue": Double(persisted.feedState.queue.count),
                "open": persisted.feedState.streamingReveal?.isOpen == true ? 1 : 0,
            ])
            restoreSound()
            // Without it the feed is silent, which is no reason to have no feed.
            if musicLibrary == nil { musicLibrary = try? MusicLibrary.load() }
            // The hearts from before their songs were kept.
            keepSongs(of: persisted.feedState.readerChoices.loved.map(\.post))
            publishPersistedState()
            // Asked again now that the state is loaded: the `.active` handler can ask
            // before it is, and would schedule as if no first pass were unfinished.
            BackgroundIndexing.shared.scheduleNextPass()
            // The same for the pass itself: `ensurePassAlive()` on `.active` can run
            // before the state is loaded and decline.
            ensurePassAlive()
        } catch {
            phase = .failed(Self.failureReason(error))
            return
        }

        photoLibrary.observeChanges { [weak self] status in
            guard let self else { return }
            self.photoAuthorization = status
            switch status {
            case .authorized, .limited:
                // After Start Over the app waits on the intro with authorization still
                // granted; a library change must not index past it. The reader's tap is the
                // trigger.
                guard self.phase != .needsPermission else { return }
                // Access given back in Settings while the app was alive.
                guard self.phase != .permissionDenied else {
                    Task { await self.openLibrary() }
                    return
                }
                // Authorization is the other late-arriving fact the
                // pass-starter needs — see the `phase` didSet. Idempotent.
                self.ensurePassAlive()
                self.fetchAheadAgain()
                self.noteLibraryChange()
            case .denied, .restricted:
                self.cancelPendingLibraryChange()
                self.phase = .permissionDenied
            case .notDetermined:
                self.cancelPendingLibraryChange()
                self.phase = .needsPermission
            @unknown default:
                self.cancelPendingLibraryChange()
                self.phase = .permissionDenied
            }
        }

        photoAuthorization = photoLibrary.authorizationStatus
        switch photoAuthorization {
        case .notDetermined:
            phase = .needsPermission
            makeReady(after: .milliseconds(500))
        case .denied, .restricted:
            phase = .permissionDenied
        case .authorized, .limited:
            let begins = Task { await self.beginAgainWithAll() }
            if await Self.answer(within: .seconds(4), { await begins.value }) == nil {
                // Photos takes long to say what there is now. Nobody is shown the feed of the
                // few only to have it taken away, so the page that waits is up.
                phase = .indexing
                let isSilent = photosIsSilent
                // No pass is at work that would say what the page waits for.
                let tells = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(2))
                        self?.updateWaitLine()
                    }
                }
                _ = await Self.answer(
                    within: LibraryPulse.longest, unless: { isSilent(.zero) }
                ) { await begins.value }
                tells.cancel()
            }
            await openLibrary()
        @unknown default:
            phase = .permissionDenied
        }
    }

    func requestPhotoPermission() async {
        await FirstOpenTrace.shared.mark("welcome.tapped")
        let status = await photoLibrary.requestAuthorization()
        photoAuthorization = status
        await FirstOpenTrace.shared.mark("access.answered", [
            "status": Double(status.rawValue),
        ])
        switch status {
        case .authorized, .limited:
            // Granting access is the whole of onboarding. Hiding date ranges lives in
            // Settings.
            persisted.preferences.onboardingComplete = true
            // A cancelled limited-access chooser still resolves to `.limited`. With no
            // asset visible, go straight to the screen that offers the chooser again
            // instead of indexing an empty selection. Only `.limited` is checked: an empty
            // library under full access is a different state. While Photos does not say how
            // many there are, somebody would look at a page without a word.
            let library = photoLibrary
            if status == .limited,
               await Self.answer(within: .seconds(2), { await library.visibleAssetCount }) == 0 {
                phase = .emptyLibrary
                await persistNow()
                return
            }
            phase = .indexing
            await persistNow()
            launchIndex(reason: .initial)
        case .denied, .restricted:
            phase = .permissionDenied
        case .notDetermined:
            phase = .needsPermission
        @unknown default:
            phase = .permissionDenied
        }
    }

    /// Writes state at once instead of on the debounce, for facts whose loss would
    /// show: losing `onboardingComplete` sends the reader back to onboarding.
    func persistNow() async {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        await savePersisted()
    }

    func indexLibrary(reason: IndexReason) async {
        guard photoAuthorization == .authorized || photoAuthorization == .limited else { return }
        // Set here, before every save below, as well as at the grant: the change
        // observer starts indexing as soon as access is granted, and a save holding a
        // copy of the state from before the flag was set could land last.
        persisted.preferences.onboardingComplete = true
        if reason == .fetchWaiting { persisted.checkpoint.isAskedToFetch = true }
        guard !isIndexing else {
            retainPendingIndexReason(reason)
            return
        }
        isIndexing = true
        passesEnteredThisProcess += 1
        passRunningReason = reason
        passHasReadTheLibrary = false
        passGeneration &+= 1
        let passGen = passGeneration
        notePassHeartbeat()
        // Every pass reads the vectors, and one of the arms below would take
        // a sidecar that is still loading for one that was never written.
        await loadPrints()
        visionPassAttemptedAll = false
        // Read before the line below clears it: the empty-fetch guard restores it.
        let priorDeferredLibraryChange = persisted.checkpoint.hasDeferredLibraryChange
        // What a catch-up owes stays owed until its posts are in.
        if persisted.checkpoint.lastCompletedAt == nil {
            persisted.checkpoint.hasDeferredLibraryChange = false
        }
        fetchesFailedInARow = 0
        fetchesToRead = FetchesToRead()
        filesToRead = FetchesToRead()
        picturesNobodyGot.beginPass()
        askedForTheirFile = []
        persisted.checkpoint.didNotComeAt = persisted.checkpoint.didNotComeAt?
            .filter { persisted.ioFailureReasons[$0.key] != nil }
        askedForBefore = Set(persisted.ioFailureReasons.filter {
            $0.value == Self.failedFetchReason
        }.keys).union(persisted.checkpoint.didNotComeAt?.keys.map(\.self) ?? [])
        waitAgainForWhatDidNotCome(atOnce: reason == .manual || reason == .fetchWaiting)
        // Whether this pass may use the network is decided once, here, and can only be
        // taken back later (`mayStillFetch`). A `.background` window is checked too,
        // because conditions can change after the scheduler admitted it.
        //
        // Pictures to read words off are another matter (`mayFetchToRead`). They go by
        // what was heard last, so every pass waits here until something was.
        let reading = await DeferredFetchGate.shared.reading()
        picturesNobodyGot.noteFirstConnection(DeferredFetchGate.shared.now)
        indexingAllowsNetworkFetch = Self.passMayFetch(
            reason: whoAsks ?? reason,
            waiting: awaitedAssetCount,
            hasFinishedAPass: persisted.checkpoint.lastCompletedAt != nil,
            isOpen: isOpen, isFull: storageIsFull,
            reading: reading
        )
        let asksICloud = indexingAllowsNetworkFetch
            || persisted.checkpoint.lastCompletedAt != nil && someCanBeRead(over: reading)
        askedICloudAtChange = asksICloud ? DeferredFetchGate.shared.changes : nil
        if indexingAllowsNetworkFetch { beginAgainIfNothingWasHere() }
        // A finished feed stays up, whatever asked for this pass. New work is read
        // behind it and slipped in (`catchUp`); only an unfinished feed goes on being
        // built here.
        let isCatchUp = persisted.checkpoint.lastCompletedAt != nil
        if !isCatchUp, posts.isEmpty || !hasStableFirstFeed {
            phase = .indexing
        }
        defer {
            // A pass the watchdog abandoned must not unwind state its replacement now
            // owns: it would set `isIndexing = false` under a live pass. Only the current
            // generation cleans up.
            if passGen == passGeneration {
                isIndexing = false
                passRunningReason = nil
                passHasReadTheLibrary = false
                if let pendingIndexReason {
                    self.pendingIndexReason = nil
                    launchIndex(reason: pendingIndexReason)
                } else if isStillWaitedFor {
                    launchIndex(reason: .initial)
                } else if !Task.isCancelled {
                    fetchWhatWaits()
                }
                letGoOfPrints()
            }
        }

        makeReady()
        let metadataStart = ContinuousClock.now
        let assets = await photoLibrary.fetchMetadata()
        await StageProfiler.shared.record(
            "app.metadata",
            duration: metadataStart.duration(to: .now),
            itemCount: assets.count
        )
        await FirstOpenTrace.shared.mark("metadata.done", [
            "assets": Double(assets.count),
        ])
        if Task.isCancelled || passGen != passGeneration { return }
        // Up to here an identical launch is the same request; a change that arrives
        // after this is one the pass will not see. See `PassLaunchGate`.
        passHasReadTheLibrary = true
        notePassHeartbeat()

        // An empty fetch must not destroy an existing index. Permission revoked while
        // the app was alive, an emptied limited selection or a Photos database that is
        // briefly unavailable all return nothing, and reconciling against that would
        // delete every asset, signal and post.
        if assets.isEmpty, !persisted.assets.isEmpty {
            persisted.checkpoint.hasDeferredLibraryChange = priorDeferredLibraryChange
            // With full access an empty answer is asked twice.
            if photoAuthorization == .authorized {
                try? await Task.sleep(for: .seconds(2))
                if await photoLibrary.visibleAssetCount > 0 {
                    retainPendingIndexReason(reason)
                    return
                }
            }
            // Whoever empties a selection has deleted nothing, however long it stays empty.
            let seesAll = photoAuthorization == .authorized
            let since = seesAll ? persisted.checkpoint.emptySince ?? .now : .now
            if Date.now.timeIntervalSince(since) < 86_400 {
                persisted.checkpoint.emptySince = seesAll ? since : nil
                libraryLooksEmpty = true
                // Nothing can be shown until something is picked again, and the
                // index is still here for when it is.
                phase = .emptyLibrary
                saveSoon()
                return
            }
            // A day later it was not for a moment. The notes go like those of any deleted
            // photograph, and behind the empty page no post is still on screen.
            onScreenPostID = nil
        }
        persisted.checkpoint.emptySince = nil
        libraryLooksEmpty = false
        // A first feed is made by a pass that began as one. This one may have begun while the
        // library was being listed for that feed (`start`).
        if await beginAgainWithAll(assets) || isCatchUp && persisted.checkpoint.lastCompletedAt == nil {
            return retainPendingIndexReason(.initial)
        }

        // Deferred assets go back into the plan together, and only on a pass that may
        // use the network; a local-only pass could not read them. They leave
        // `scoredAssetIDs` but keep their `ioFailureReasons` entry until they are
        // scored, so a cancelled pass still knows what it owes.
        //
        // Each arm below that can grow the plan reports its name and count through
        // `noteMigrationRescore`.
        if indexingAllowsNetworkFetch {
            var released = 0
            for (assetID, failure) in persisted.ioFailureReasons
            where failure == Self.deferredFetchReason
                && (persisted.signals[assetID] == nil
                    || fullEmbeddings[assetID] == nil) {
                if persisted.checkpoint.scoredAssetIDs.remove(assetID) != nil {
                    released += 1
                }
            }
            noteMigrationRescore(.deferredRelease, count: released)
        }
        noteMigrationRescore(.deferredRelease, count: askAgainOnThePhone())
        // The other failures are genuine I/O failures, probably transient, and are
        // retried below. What did not come out of iCloud waits (`isAwaited`).
        let retryableFailureIDs = persisted.ioFailureReasons.filter {
            $0.value != Self.deferredFetchReason
                && ($0.value != Self.failedFetchReason || !isStillToBeRead($0.key))
        }.keys
        if reason == .manual || reason == .fetchWaiting {
            // A user-requested check is the explicit locality retry boundary.
            // Generic PhotoKit change callbacks must not immediately repeat
            // thousands of known-offline requests.
            let retried = persisted.checkpoint.scoredAssetIDs
                .intersection(retryableFailureIDs).count
            persisted.checkpoint.scoredAssetIDs.subtract(Set(retryableFailureIDs))
            for assetID in retryableFailureIDs {
                persisted.ioFailureReasons.removeValue(forKey: assetID)
            }
            noteMigrationRescore(.ioRetryManual, count: retried)
        } else if !retryableFailureIDs.isEmpty {
            // Offline failures are retried a bounded batch per pass: a download that
            // failed once heals without a manual rebuild, and many evicted originals
            // cannot flood the network on every library change. Any of them can be in
            // it, or two dozen files that never open would keep the others waiting.
            var retried = 0
            // One that is on the phone asks nothing of the network, and what went
            // wrong with it may have been the moment. So may one that no reader
            // answered about, and one that Photos could not open.
            let onThePhone = retryableFailureIDs.filter {
                [Self.failedLookReason, Self.unopenedReason].contains(persisted.ioFailureReasons[$0])
                    || persisted.ioFailureReasons[$0] == Self.failedReadingReason
                    && persisted.signals[$0] != nil
            }
            for assetID in retryableFailureIDs.shuffled().prefix(24)
                + onThePhone.shuffled().prefix(240) {
                persisted.ioFailureReasons.removeValue(forKey: assetID)
                if persisted.signals[assetID] != nil {
                    if isCatchUp, needsWords(assetID) { owe([assetID]) }
                } else if persisted.checkpoint.scoredAssetIDs.remove(assetID) != nil {
                    retried += 1
                }
            }
            noteMigrationRescore(.ioRetryTrickle, count: retried)
        }
        await reconcile(with: assets)
        libraryHasNews = false
        // Scored photos with no stored vector are read again once, so that grouping
        // and dedupe have real feature prints. A failure lands in `ioFailureReasons`,
        // so this cannot loop, and a file that would not open asks for nothing.
        let missingVectorIDs = await Task.detached { [
            signals = persisted.signals, failed = persisted.ioFailureReasons,
            fullEmbeddings, embeddingsCouldNotBeRead
        ] in
            ScanStateGuard.vectorsToReadAgain(
                scored: signals.keys,
                hasVector: { fullEmbeddings[$0] != nil },
                // Or Vision looked and had no print to give, and will not next time.
                hasFailed: {
                    failed[$0] != nil || signals[$0]?.featureVector.isEmpty == true
                },
                sidecarCouldNotBeRead: embeddingsCouldNotBeRead
            )
        }.value
        if !missingVectorIDs.isEmpty {
            let rescored = persisted.checkpoint.scoredAssetIDs
                .intersection(missingVectorIDs).count
            persisted.checkpoint.scoredAssetIDs.subtract(missingVectorIDs)
            noteMigrationRescore(.missingEmbedding, count: rescored)
        }
        if embeddingsCouldNotBeRead {
            await FirstOpenTrace.shared.mark("migration.refused", [
                "cause": Double(PlanGrowthCause.missingEmbedding.rawValue),
            ])
        }
        publishPersistedState()
        persisted.checkpoint.metadataComplete = true

        if isCatchUp {
            await catchUp(
                reason: reason, passGen: passGen,
                isOwed: priorDeferredLibraryChange
            )
            return
        }

        guard !assets.isEmpty else {
            phase = .emptyLibrary
            await savePersisted()
            return
        }

        // The sample every pinned threshold is measured over, drawn from metadata alone.
        await drawCalibrationSample()

        if isMakingFirstChapter,
           let stop = await makeFirstChapter(passGen: passGen) {
            await leave(stop, passGen: passGen)
            return
        }
        if let stop = await lookAtTheRest(passGen: passGen) {
            await leave(stop, passGen: passGen)
            return
        }
        visionPassAttemptedAll = true

        // The later stages also ask between steps whether the pass was abandoned: a
        // cancelled pass that ran on would stamp `lastCompletedAt` for a feed its
        // replacement is rebuilding.
        if await passShouldLeave(passGen: passGen, at: "cameraHeaders") { return }
        var headers = stagedCameraHeaders
        await backfillCameraHeaders(into: &headers)
        stagedCameraHeaders = headers
        applyCameraMetadataUpdates(&stagedCameraHeaders)
        // The feed that is up was arranged before anybody knew.
        await askTheWalls(about: strangersInTheFeed, passGen: passGen)

        if await passShouldLeave(passGen: passGen, at: "finalRebuild") { return }
        // The whole feed is read before any of it takes the old one's place. Until
        // then somebody has to have enough of the old one.
        _ = await readOn(
            posts: 8, width: { scoringWidth }, isUrgent: true, passGen: passGen
        )
        // This one knows of them.
        backWhileReading.removeAll()
        guard let output = await rebuiltFeed(readingThrough: .max, passGen: passGen)
        else {
            _ = await passShouldLeave(passGen: passGen, at: "finalRebuild")
            return
        }
        apply(output)
        persisted.checkpoint.toldWithTheirSong = nil
        // The last check before the completion stamp, which tells the rest of the app
        // that the first pass is over.
        if await passShouldLeave(passGen: passGen, at: "completion") { return }
        rememberWhatWasLeftOut()
        noteWhatWasMetInPart()
        completePass()
        await FirstOpenTrace.shared.mark("pass.complete", [
            "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
            "assets": Double(persisted.assets.count),
            "queue": Double(persisted.feedState.queue.count),
        ])
        await FirstOpenTrace.shared.markStageTotals(
            "stage.totals.complete",
            totals: await StageProfiler.shared.totalsSnapshot()
        )
        await tellHowPicturesCame()
        // Behind the reader: the index is tens of megabytes on a large roll.
        // A process killed before this lands resumes from the journal with
        // everything scored, and only the tail to repeat.
        await savePersisted()
        await refreshTimings()
    }

    private func drawCalibrationSample() async {
        let records = library
        let exclusions = MetadataExclusions(feedState: persisted.feedState)
        let configuration = Self.pipelineConfiguration
        (calibrationSampleIDs, calibrationPlannedIDs) = await Task.detached {
            let sample = Self.calibrationSample(of: records)
            let readable = MetadataPrefilter.run(
                assets: records, exclusions: exclusions, configuration: configuration
            ).includedAssets.map(\.stableID)
            return (sample, Set(readable).intersection(sample))
        }.value
    }

    /// Stamps the finished pass and shows its feed.
    ///
    /// Synchronous on purpose. The last rebuild is already applied when this
    /// runs, so nothing is left that a reader should wait for, and with no
    /// `await` in here nothing can be put between them and the feed.
    func completePass() {
        persisted.checkpoint.lastCompletedAt = .now
        oweAgain(backWhileReading)
        backWhileReading.removeAll()
        persisted.checkpoint.walls = PipelineRules.walls
        persisted.checkpoint.neverLookedAt =
            persisted.assets.count - persisted.checkpoint.scoredAssetIDs.count
        noteDeferredDraftProgress()
        // The queue is the finished feed, so the streaming bookkeeping retires.
        persisted.feedState.streamingReveal = nil
        revealedSpecsByID.removeAll()
        // The stamp is what `posts` and `firstPassComplete` read, and
        // `persisted` is not observed. Without this a reader already in the
        // feed keeps the old depth and the "still building" footer.
        publishPersistedState()
        // Access can be withdrawn while a pass runs, and that screen stays.
        guard phase != .permissionDenied else { return }
        arrive()
    }

    /// The first pass has ended before it was finished, because iOS refused the work behind
    /// another app, and somebody is back already. Whoever comes later begins it again
    /// themselves (`ensurePassAlive`), and Start Over has let go of the task it called off.
    private var isStillWaitedFor: Bool {
        isSceneActive && indexTask != nil && persisted.checkpoint.lastCompletedAt == nil
            && (phase == .indexing || phase == .ready)
    }

    func setSceneActive(_ active: Bool) {
        isSceneActive = active
        if active {
            visitIsOpen = true
            let away = leftAt.map { ContinuousClock.now - $0 } ?? .zero
            leftAt = nil
            if away > .seconds(5) { wokeUpAt = .now }
            // A pass that slept while the app was away has not been silent,
            // and the watchdog must not take it for a hung one.
            // One that worked on meanwhile gets no credit into the future.
            if let heartbeat = lastPassHeartbeat {
                lastPassHeartbeat = min(.now, heartbeat + away)
            }
            noteWaitReturned(after: away)
            // A pass behind a finished feed can give up during a glance at Control
            // Center, and nothing else begins it again. It may still be on its way out,
            // so the next one is asked for whether or not one runs.
            if phase == .indexing { checkLibrary() }
        } else {
            // The way back passes through `.inactive` too, and that is not
            // leaving again.
            if leftAt == nil { leftAt = .now }
            waitEstimate.interrupted()
        }
        // A new visit is measured from when the last one ended, so stamp on the way
        // out. `.inactive` counts too, so a Control Center swipe leaves the same mark
        // as a real exit. Who only waited for the feed was not in it: what is new since
        // the last visit still is.
        if !active, visitIsOpen {
            visitIsOpen = false
            if phase != .indexing { lastActiveAt = .now }
        }
    }

    /// A PhotoKit change arrived. These come in bursts, so it does not relaunch at
    /// once; see `LibraryChangeCoalescer`.
    func noteLibraryChange() {
        guard !RuleSwitches.isDisabled("app.libraryChangeDebounce") else {
            launchIndex(reason: .libraryChange)
            return
        }
        // Somebody who has just taken their first photograph, or got the deleted
        // ones back, is looking at a page that says there are none.
        let wait = min(phase == .emptyLibrary ? 1 : .infinity, libraryChangeCoalescer
            .secondsToWait(arrivalAt: ProcessInfo.processInfo.systemUptime))
        libraryChangeTask?.cancel()
        libraryChangeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.libraryChangeTask = nil
            self.libraryChangeCoalescer.serviced()
            // Checked again here because Start Over can return the app to the intro while
            // the timer runs.
            guard self.phase != .needsPermission,
                  self.photoAuthorization == .authorized
                    || self.photoAuthorization == .limited
            else { return }
            // Most of these are not photographs: an album edited, a favourite
            // marked, a download of our own. A finished feed asks what changed.
            if self.persisted.checkpoint.lastCompletedAt != nil {
                self.checkLibrary()
            } else {
                self.launchIndex(reason: .libraryChange)
                await self.takeOutWhatWentWhileReading()
            }
        }
    }

    /// Drops an armed burst on the floor — permission loss and Start Over.
    /// `serviced()` too, so the next arrival gets a full window rather than
    /// inheriting a ceiling that is already spent.
    func cancelPendingLibraryChange() {
        libraryChangeTask?.cancel()
        libraryChangeTask = nil
        libraryChangeCoalescer.serviced()
    }

    /// Spawns an indexing pass and retains its handle, so Start Over can
    /// cancel a live pass instead of racing it.
    func launchIndex(reason: IndexReason) {
        // The whole pass needs this priority, not only the pipeline inside it:
        // awaiting a detached task raises it to the awaiting task's priority. A reader
        // with a finished feed should not be slowed.
        let priority: TaskPriority = phase == .ready ? .utility : .userInitiated
        // `isIndexing` cannot see a task that was created but has not yet entered
        // `indexLibrary`, so two launches in the same turn would both make one.
        // `indexTask` would then point at the duplicate, and Start Over and the
        // watchdog would cancel the wrong task. `PassLaunchGate` covers that window;
        // a higher reason can still be raised into the launch in flight.
        let decision = PassLaunchGate.decide(
            passIsRunning: isIndexing,
            runningPriority: passRunningReason.map(indexPriority),
            runningPassHasReadTheLibrary: passHasReadTheLibrary,
            inFlightPriority: passLaunchInFlight.map(indexPriority),
            incomingPriority: indexPriority(reason)
        )
        // 0 a pass, 1 queued behind a running one, 2 folded into a launch that
        // has not started yet, 3 dropped as a duplicate, 4 already served by
        // the pass that is running.
        let coalesced: Double = switch decision {
        case .start: 0
        case .queueBehindRunningPass: 1
        case .raiseInFlight: 2
        case .alreadyInFlight: 3
        case .alreadyServedByRunningPass: 4
        }
        Task {
            await FirstOpenTrace.shared.mark("index.launch", [
                "reason": Double(
                    ["initial": 0, "libraryChange": 1, "background": 2,
                     "manual": 3, "exclusionsChanged": 4,
                     "fetchWaiting": 5][reason.rawValue] ?? 9
                ),
                "coalesced": coalesced,
            ])
        }
        switch decision {
        case .alreadyInFlight, .alreadyServedByRunningPass:
            return
        case .raiseInFlight:
            // The task already made will read this on its way in.
            passLaunchInFlight = reason
            return
        case .queueBehindRunningPass:
            // A launch into a running pass must not replace `indexTask`: Start Over needs
            // that handle to cancel the running pass. The call still goes through
            // `indexLibrary`, whose guards decide whether to defer it or keep its reason.
            Task(priority: priority) { await indexLibrary(reason: reason) }
        case .start:
            passLaunchInFlight = reason
            indexTask = Task(priority: priority) { [weak self] in
                guard let self else { return }
                // Cleared on the far side of the hop, since the flag covers the time between
                // the task existing and the pass entering. A higher reason may have been
                // raised into it meanwhile.
                let carried = self.passLaunchInFlight ?? reason
                self.passLaunchInFlight = nil
                await self.indexLibrary(reason: carried)
            }
        }
    }

    /// The pass of a night, which has to know when it is over. Kept like every other, so
    /// that whoever opens the app meanwhile can call it off.
    ///
    /// One that was left half way is still in memory and only stood still. iOS would take
    /// the night back while it runs, so it ends, and this one goes on from where it was.
    func nightPass() -> Task<Void, Never> {
        let standing = isIndexing ? abandonPass() : nil
        let patience: Duration = .seconds(passDrainCeilingSeconds)
        let pass = Task { [weak self] in
            if let standing {
                _ = await Self.answer(within: patience) {
                    await standing.value
                }
            }
            guard let self, !Task.isCancelled else { return }
            await self.indexLibrary(reason: .background)
        }
        if passLaunchInFlight == nil { indexTask = pass }
        return pass
    }

    /// Ends the running pass. Cancellation is only a request: it may keep running and
    /// writing shared state, so the generation is bumped to stop it touching anything. It
    /// will not clean up after itself, so its claims are released here; a stale one would
    /// have the gate drop its replacement as a duplicate.
    ///
    /// - Returns: what the replacement has to wait for.
    private func abandonPass() -> Task<Void, Never>? {
        passGeneration &+= 1
        let abandoned = indexTask
        indexTask = nil
        abandoned?.cancel()
        isIndexing = false
        passRunningReason = nil
        passHasReadTheLibrary = false
        return abandoned
    }

    /// Called on every `.active` transition and every 30 s while an unfinished
    /// first index is frontmost. A dead pass is relaunched; one with a stale
    /// heartbeat is abandoned and replaced. Cheap, idempotent, and inert once the
    /// first pass has completed.
    func ensurePassAlive() {
        // A refusal is traced with its cause. Bits: 1 = pass already complete,
        // 2 = no photo authorization, 4 = phase not indexing or ready,
        // 8 = an abandoned pass is still unwinding.
        var declined = 0.0
        // A catch-up behind a finished feed can hang like any other pass.
        if persisted.checkpoint.lastCompletedAt != nil, !isIndexing {
            declined += 1
        }
        if !(photoAuthorization == .authorized || photoAuthorization == .limited) {
            declined += 2
        }
        if !(phase == .indexing || phase == .ready) { declined += 4 }
        // While an abandoned pass is being drained, the handoff owns the relaunch;
        // this function must not start one beside it. The claim expires after
        // `passDrainCeilingSeconds`, because a hung pass may never return. After that
        // the ordinary relaunch below takes over, and the late handoff stands down.
        if passHandoffTask != nil,
           let startedAt = passHandoffStartedAt,
           ContinuousClock.now - startedAt < .seconds(passDrainCeilingSeconds) {
            declined += 8
        }
        guard declined == 0 else {
            let cause = declined
            Task { await FirstOpenTrace.shared.mark("ensure.declined", ["cause": cause]) }
            return
        }
        if !isIndexing {
            // The ordinary starter, not the hang detector (that is the arm below): no pass
            // is running and one should be. The trace carries how many passes this process
            // has run and whether Start Over wiped the state, which tells an expected start
            // from a suspicious one.
            let passes = Double(passesEnteredThisProcess)
            let wiped = timesWiped > 0 ? 1.0 : 0.0
            Task {
                await FirstOpenTrace.shared.mark(
                    "pass.ensure-launch",
                    ["cause": 1, "passes": passes, "wiped": wiped]
                )
            }
            launchIndex(reason: .initial)
        } else if let heartbeat = lastPassHeartbeat, rebuildsRunning == 0,
                  ContinuousClock.Instant.now - heartbeat > .seconds(120),
                  !photosIsSilent(.seconds(30)) {
            // Every long stage calls `notePassHeartbeat`, so two minutes of silence is a
            // hang. Only an arrangement says nothing for as long as it takes, which for tens
            // of thousands of photographs can be more on an older phone. It waits for nobody,
            // so it cannot hang, and begun again it would take as long again. While Photos
            // answers nobody, a new pass would ask the same and wait as well.
            // The replacement is launched only after `await`ing the old pass, as
            // `startOverFromScratch` does. If that never returns, the ordinary relaunch can
            // take over, and the cause-8 check above holds it off until then.
            let abandoned = abandonPass()
            let abandonedAt = ContinuousClock.now
            passHandoffStartedAt = abandonedAt
            passHandoffTask = Task { [weak self] in
                await FirstOpenTrace.shared.mark(
                    "pass.watchdog-relaunch",
                    ["cause": 2]
                )
                // The generation bump condemns the old pass even without a handle to await.
                if let abandoned { await abandoned.value }
                guard let self else { return }
                // Only the handoff still on duty clears the claim: Start Over or a later
                // handoff may have taken it over.
                if self.passHandoffStartedAt == abandonedAt {
                    self.passHandoffTask = nil
                    self.passHandoffStartedAt = nil
                }
                // Whether to relaunch can only be decided after the drain. Not if the old pass
                // completed on its way out, if something else started a pass meanwhile, or if
                // Start Over cancelled this handoff.
                let completed = self.persisted.checkpoint.lastCompletedAt != nil
                let superseded = self.isIndexing
                let relaunches = !superseded && !Task.isCancelled
                    && (!completed
                        || self.persisted.checkpoint.hasDeferredLibraryChange)
                let drained = abandonedAt.duration(to: .now)
                await FirstOpenTrace.shared.mark("pass.handoff", [
                    // How long a cancelled pass takes to stop shows whether the checks in
                    // `passShouldLeave` are placed well.
                    "drainMs": Double(drained.components.seconds) * 1_000
                        + Double(drained.components.attoseconds) / 1e15,
                    "relaunched": relaunches ? 1 : 0,
                    "completed": completed ? 1 : 0,
                    "superseded": superseded ? 1 : 0,
                ])
                guard relaunches else { return }
                self.launchIndex(reason: .initial)
            }
        }
        startPassWatchdogIfNeeded()
    }

    /// Whether this pass has been abandoned: its task was cancelled (Start Over or
    /// the watchdog), or the generation moved on. For stages outside the scoring
    /// loop, which asks the same at every commit.
    ///
    /// Scored work is saved on the way out, but only by the current generation: an
    /// abandoned pass must not write over its replacement's snapshot.
    func passShouldLeave(passGen: Int, at stage: String) async -> Bool {
        guard Task.isCancelled || passGen != passGeneration else { return false }
        await FirstOpenTrace.shared.mark(
            "pass.abandoned",
            [
                "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                "zombie": passGen != passGeneration ? 1 : 0,
            ],
            text: ["stage": stage]
        )
        if passGen == passGeneration {
            await savePersisted()
        }
        return true
    }

    func startPassWatchdogIfNeeded() {
        guard passWatchdogTask == nil else { return }
        passWatchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                if self.persisted.checkpoint.lastCompletedAt != nil,
                   !self.isIndexing {
                    self.passWatchdogTask = nil
                    return
                }
                guard self.isSceneActive else { continue }
                // Nobody else says it while Photos answers nothing.
                if self.phase == .indexing { self.updateWaitLine() }
                self.ensurePassAlive()
            }
        }
    }

    /// The factory reset behind Settings → Start Over: cancel any running
    /// pass, wait for it to fully unwind, delete every file and every default
    /// this app has written, drop every in-memory cache, and land on the intro
    /// screen exactly as a fresh install would. Two things stay, and Settings
    /// says so: songs the reader added, which are their files, and a purchase.
    func startOverFromScratch() async {
        // Traced before the drain, with what is about to be discarded, so that the
        // line is written even if the process dies during the wipe.
        await FirstOpenTrace.shared.mark("state.startover", [
            "assets": Double(persisted.assets.count),
            "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
            "signals": Double(persisted.signals.count),
            "queue": Double(persisted.feedState.queue.count),
            "complete": persisted.checkpoint.lastCompletedAt != nil ? 1 : 0,
            "indexing": isIndexing ? 1 : 0,
        ])
        timesWiped += 1
        // The first posts are the same ones again, and they open on their first page.
        forgetCarouselPages()
        // Nil first: the indexing pass's defer relaunches a pending reason
        // on unwind, which would resurrect indexing mid-wipe.
        pendingIndexReason = nil
        // A launch not yet entered is drained through `indexTask` below; its claim
        // left behind would turn the intro's own grant into a dropped duplicate.
        passLaunchInFlight = nil
        passRunningReason = nil
        passHasReadTheLibrary = false
        // A pending library-change burst would fire mid-wipe and relaunch.
        cancelPendingLibraryChange()
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        refillTask?.cancel()
        refillIsOwed = false
        justHidden = nil
        heartsTakenAway = []
        dealtSongs = [:]
        lovedShelf = nil
        pendingReaderSave?.cancel()
        pendingReaderSave = nil
        restingOn = nil
        // A watchdog handoff is a relaunch that has not happened yet, and it has no
        // `indexTask` for the loop below to find. It is cancelled, not awaited: the
        // pass it waits for may never return, and the generation bump already stops
        // that pass touching anything.
        passHandoffTask?.cancel()
        passHandoffTask = nil
        passHandoffStartedAt = nil
        // A cancelled pass saves its checkpoint on the way out (that save
        // predates the wipe below, so it is deleted with everything else).
        // The defer can still relaunch once; drain until no task remains.
        while let task = indexTask {
            indexTask = nil
            task.cancel()
            // One that stands in a question to Photos ends when that is answered, and no
            // sooner. The next generation stops it touching anything then.
            _ = await Self.answer(within: .seconds(passDrainCeilingSeconds)) { await task.value }
            // The pass's defer may have relaunched into `indexTask`; the
            // loop drains whatever it finds until none remains.
            pendingIndexReason = nil
        }
        await embeddingLoad?.value
        embeddingLoad = nil
        libraryCheck?.cancel()
        libraryCheck = nil
        libraryLooksEmpty = false
        onScreenPostID = nil
        readerIsAtTheEnd = false
        // Whatever was started beside the pass (the globe's stories) reads this
        // before it writes anything down. So does a pass that still stands in a question
        // to Photos, and it will not say that it has ended.
        passGeneration &+= 1
        isIndexing = false
        playback.stop()
        photoLibrary.stopFetchingAhead()
        photoLibrary.setSiblingFallbacks([:])

        await FirstOpenTrace.shared.erase()
        persisted = await persistence.wipeAllState()
        ShareFolder.removeAll()
        DisplayImageCache.shared.purge()
        if let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
        // A purchase is not a setting. It survives.
        purchases?.remember()
        launchResumePostID = nil
        launchLastActiveAt = nil
        rebuildAssetIndex()
        cancelShare()
        playback.restore(isMuted: false)
        fullEmbeddings.removeAll()
        embeddingsCouldNotBeRead = false
        plates.removeAll()
        printsInMemory.forget()
        goneWhileReading.removeAll()
        backWhileReading.removeAll()
        askedICloudAtChange = nil
        hasStableFirstFeed = false
        visionPassAttemptedAll = false
        calibrationSampleIDs = []
        calibrationPlannedIDs = []
        revealedSpecsByID.removeAll()
        clearedAssetIDs = []
        shownUnmeasuredAssetIDs = []
        stagedCameraHeaders = [:]
        stagedOrigins = [:]
        stagedClocks = [:]
        isArriving = false
        clearVisiblePostRequest()
        publishPersistedState()

        // Authorization itself cannot be un-granted programmatically, so the
        // intro's "Choose photos" proceeds straight through on tap — which
        // is the point: the full first-launch flow, replayed at will.
        phase = .needsPermission
        await FirstOpenTrace.shared.mark("state.wiped")
    }

    /// The reader knows how the feed moves, so the hint is retired.
    private func noteAPageWasTurned() {
        guard !UserDefaults.standard.bool(forKey: FeedLesson.hasTurnedAPageKey)
        else { return }
        UserDefaults.standard.set(true, forKey: FeedLesson.hasTurnedAPageKey)
    }

    /// Why a post became the visible one. The lock follows the reader, so a turn
    /// of the page and an automatic appearance are kept apart.
    enum PostActivation {
        /// The reader moved the page. This counts as a read.
        case readerTurn
        /// The feed put the post on screen by itself (the pager's `onAppear`, or a
        /// rebuilt queue reconciling the visible post).
        case automatic
    }

    /// The reader reached the page behind the last post.
    func didReachFeedTail() {
        noteAPageWasTurned()
        readerIsAtTheEnd = true
        guard !firstPassComplete else { return }
        Task { await FirstOpenTrace.shared.mark("reader.tail", [
            "posts": Double(posts.count),
        ]) }
    }

    /// - Parameter hasRested: it has stood in front of the reader for a moment, which
    ///   is a read however it came there.
    func didShowPost(
        id: String,
        previousID: String? = nil,
        activation: PostActivation = .readerTurn,
        hasRested: Bool = false
    ) {
        if activation == .readerTurn { noteAPageWasTurned() }
        cancelShare(unlessShowing: id)
        // `posts` is not a stored array, and this runs on every page turn.
        let posts = self.posts
        guard let index = posts.firstIndex(where: { $0.id == id })
        else { return }
        // A page turn writes the small file. It changes nothing in the index.
        let indexNeededSaving = indexNeedsSaving
        for assetID in posts[index].orderedAssetIDs {
            persisted.feedState.lastShownPositions[assetID] = index
        }
        let leftID = onScreenPostID
        onScreenPostID = id
        readerIsAtTheEnd = false
        if leftID != id { keepThePage(of: id) }
        // While the feed is still being built, a page that put itself on screen locks
        // nothing until the reader has moved. In a finished feed the page on screen is
        // being read, unless this is a background launch.
        let isReaderRead = (activation == .readerTurn || hasRested || !feedIsProvisional)
            && UIApplication.shared.applicationState != .background
        if isReaderRead {
            // Also here and not only on the way out: an app that is stopped
            // where it stands never gets to say when it was left.
            lastActiveAt = .now
            // This page and the one they turned away from, and not the ones above it.
            // The next visit begins with what has not been read, and a page somebody
            // jumped past has not.
            persisted.feedState = TellingHistory.markSeen(
                postIDs: [id, leftID ?? id], at: .now, in: persisted.feedState
            )
        }
        lockRevealThroughSeenPost(at: index, activation: activation)
        // The page it was left on, which for a post not yet visited is its
        // first. The page under the reader is the only one whose clip may play.
        // With the loved posts open over it, the feed asks for nothing.
        if lovedShelf == nil {
            keepReady(postID: id, page: carouselPage(for: id))
            // Nothing is heard of a feed that nobody has seen yet. See `land`.
            if !isArriving {
                playback.transitionMusic(to: song(for: posts[index], in: posts)?.url)
            }
        }
        indexNeedsSaving = indexNeededSaving
        saveReaderSoon()
        if leftID != id { letGoOfDeletedPost(leftID) }
    }

    // MARK: - Where the reader was inside a post

    /// The carousel page of each recently seen post. A recycled pager cell drops its
    /// SwiftUI state, so the position is kept here. Bounded at fifty, oldest first.
    /// Observed by the share button at the foot, which stands above every page.
    var carouselPages: [String: Int] = [:]
    @ObservationIgnored var carouselPageOrder: [String] = []
    static let carouselPageMemory = 50

    func carouselPage(for postID: String) -> Int {
        carouselPages[postID] ?? 0
    }

    func recordCarouselPage(_ index: Int, for postID: String) {
        cancelShare(unlessShowing: postID, page: index)
        guard index >= 0 else { return }
        defer { if postID == onScreenPostID { keepThePage(of: postID) } }
        // Page 0 is the default, so it is only recorded for a post that already has a
        // remembered page.
        guard index != 0 || carouselPages[postID] != nil else { return }
        guard carouselPages.updateValue(index, forKey: postID) == nil else {
            return
        }
        carouselPageOrder.append(postID)
        guard carouselPageOrder.count > Self.carouselPageMemory else { return }
        let evicted = carouselPageOrder.removeFirst()
        carouselPages.removeValue(forKey: evicted)
    }

    /// "Back to the top", from the wordmark and the closing card: to where this visit opened.
    func requestBackToTop() {
        requestVisiblePost(openingPostID)
    }

    func requestVisiblePost(_ id: String?) {
        requestedVisiblePostID = id
    }

    /// Consumed by the pager once it has moved.
    func clearVisiblePostRequest() {
        requestedVisiblePostID = nil
    }

    /// A revealed post the reader removed must leave the reveal bookkeeping too,
    /// or restoring the pinned posts would bring it back.
    func pruneRevealAfterRemoval() {
        guard var reveal = persisted.feedState.streamingReveal else { return }
        let liveIDs = Set(persisted.feedState.queue.map(\.id))
        reveal.revealedPostIDs.removeAll { !liveIDs.contains($0) }
        persisted.feedState.streamingReveal = reveal
        revealedSpecsByID = revealedSpecsByID.filter { liveIDs.contains($0.key) }
    }

    func localMediaBecameUnavailable(assetID: String) {
        // A deleted one is not out of reach, and no later pass can get it.
        guard persisted.ioFailureReasons[assetID] == nil, !isGone(assetID) else { return }
        // Only record the failure for a later pass to retry. Removing the post would
        // let one iCloud hiccup change the feed under the reader; the frame shows its
        // placeholder instead.
        persisted.ioFailureReasons[assetID] = "local-bytes-became-unavailable-offline"
        saveSoon()
    }

    /// Goes into the reader's own small file; the index has nothing to save.
    func persistPreferences() {
        let indexNeededSaving = indexNeedsSaving
        persisted.preferences.isMuted = isMuted
        indexNeedsSaving = indexNeededSaving
        saveReaderSoon()
    }

    #if DEBUG
    func versionTapped() {
        inspectorTapCount += 1
        if inspectorTapCount >= 5 {
            inspectorTapCount = 0
            inspectorPresented = true
        }
    }
    #endif

    func presentLimitedLibraryPicker() {
        guard let controller = Self.topViewController() else { return }
        photoLibrary.presentLimitedLibraryPicker(from: controller) { [weak self] in
            self?.selectionMayHaveChanged()
        }
    }

    func assetRecord(for id: String) -> AssetRecord? {
        _ = persistedStateRevision
        return assetsByStableID[id]
    }

    func refreshTimings() async {
        stageTimings = await StageProfiler.shared.snapshot()
        stageTotals = await StageProfiler.shared.totalsSnapshot()
    }

    #if DEBUG
    func exportIndexSnapshot() async {
        do {
            let snapshot = anonymizedSnapshot()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let url = FileManager.default.temporaryDirectory
                .appending(path: "Replay-Index-\(Int(Date().timeIntervalSince1970)).json")
            try encoder.encode(snapshot).write(to: url, options: [.atomic, .completeFileProtection])
            ShareSheet.present([url]) { ShareFolder.remove(url) }
        } catch {
            presentedError = error.localizedDescription
        }
    }
    #endif

    /// EXIF head-reads attempted per pass. Local reads of a few kilobytes,
    /// a few milliseconds each when they succeed and a fast refusal when the
    /// original is in iCloud.
    static let cameraHeaderBackfillBudget = 800

    /// Reads `hasCameraMetadata` for assets that do not have it yet, a slice per
    /// pass. The starting point rotates, because an original that is only in iCloud
    /// fails every time and would otherwise keep the pass on the same first assets.
    /// An unreadable file stays `nil`, never `false`: `nil` proves nothing, while
    /// `false` counts against a photograph.
    func backfillCameraHeaders(into updates: inout [String: Bool]) async {
        retireStaleVideoCameraHeaders()
        let nameless = FilmMaker.nameless.withLock { $0 }
        let unresolved = persisted.assets.filter { record in
            record.hasCameraMetadata == nil
                && updates[record.stableID] == nil
                && !nameless.contains(record.stableID)
                && persisted.checkpoint.scoredAssetIDs.contains(record.stableID)
        }
        guard !unresolved.isEmpty else {
            // Said only when it is news: every change here writes the index.
            if persisted.checkpoint.cameraHeaderCursor != 0 {
                persisted.checkpoint.cameraHeaderCursor = 0
            }
            return
        }
        // The cursor indexes this pass's unresolved list, which shrinks, so resumption
        // is approximate. What matters is that consecutive passes start in different
        // places.
        var index = (persisted.checkpoint.cameraHeaderCursor ?? 0) % unresolved.count
        var attempts = 0, unheard = 0
        // Where Photos says nothing about one after the other, the next pass asks for the rest.
        while attempts < Self.cameraHeaderBackfillBudget,
              attempts < unresolved.count, unheard < 3 {
            if Task.isCancelled || oldReadingsShouldYield { break }
            let record = unresolved[index]
            index = (index + 1) % unresolved.count
            attempts += 1
            // One heartbeat per header read, so the watchdog does not take this long loop
            // for a hang.
            notePassHeartbeat()
            // Everything the file says, not the camera alone: once the header
            // counts as read, nobody opens it again to ask who made it.
            let probe = await photoLibrary.provenanceProbe(assetID: record.stableID, isNeeded: true)
            unheard = UnopenedFiles.shared.isFileUnheard(record.stableID) ? unheard + 1 : 0
            if let hasMake = probe.hasMake {
                updates[record.stableID] = hasMake
            }
            if let origin = probe.origin { stagedOrigins[record.stableID] = origin }
            if let clock = probe.clock { stagedClocks[record.stableID] = clock }
        }
        persisted.checkpoint.cameraHeaderCursor = index
    }

    /// The version of the camera-header reader whose stored verdicts are trusted.
    /// Bump it when the reader fixes a wrong answer, not when it only gets faster.
    ///
    /// 2: videos are read from the original file; a transcode or render carries no
    /// camera make. Not raised when the fields of other phones were learnt: such a film
    /// loses little by an old "no", and every clip somebody was sent would count as
    /// unread until its file has been opened again.
    static let cameraHeaderReaderVersion = 2

    /// Clears the video verdicts of an older reader back to `nil`, once: the version
    /// stamp is saved with the clear. `nil` convicts nothing, and the backfill reads
    /// the originals again.
    func retireStaleVideoCameraHeaders() {
        guard persisted.checkpoint.cameraHeaderReaderVersion
                != Self.cameraHeaderReaderVersion
        else { return }
        var cleared = 0
        for index in persisted.assets.indices
        where persisted.assets[index].mediaType == .video
            && persisted.assets[index].hasCameraMetadata != nil {
            persisted.assets[index].hasCameraMetadata = nil
            cleared += 1
        }
        persisted.checkpoint.cameraHeaderReaderVersion =
            Self.cameraHeaderReaderVersion
        guard cleared > 0 else { return }
        // Start the rotation again, since the unresolved list has changed.
        persisted.checkpoint.cameraHeaderCursor = 0
        rebuildAssetIndex()
    }

    /// The result of looking at one asset, computed off the main actor. Nothing
    /// sees it until the scoring loop commits it, which is what makes running
    /// several workers safe: `VisionAdapter` is an actor with no mutable state,
    /// PhotoKit's image manager is thread-safe, and the EXIF read has its own lock.
    struct ScoredAsset: Sendable {
        /// Dispatch order — which is plan order — and the key the fold
        /// commits by.
        let sequence: Int
        let assetID: String
        /// nil when the read failed; `failureReason` says why.
        let signals: VisionSignals?
        let cropHint: CropHint?
        let fullFeatureVector: [Float]
        let plate: GreyPlate?
        var failureReason: String?
        /// Vision came back cancelled rather than failed.
        let wasCancelled: Bool
        let hasCameraMake: Bool?
        let origin: SourceHint?
        var clock: Int?
        /// What this asset cost its own worker, for the fold to record.
        let visionDuration: Duration
        /// Only a small copy of it is on the phone, or of a clip its poster.
        var isCopy = false
        /// It has just come out of iCloud.
        var wasFetched = false
    }

    /// Whether looking at this photograph should also find out if a camera
    /// wrote it.
    static func headerIsUnread(_ record: AssetRecord) -> Bool {
        record.hasCameraMetadata == nil
    }

    /// A clip this long is never downloaded. It says nothing about the connection,
    /// and nobody may be told that it is waiting for one.
    nonisolated static func isTooLongToFetch(_ record: AssetRecord) -> Bool {
        record.mediaType == .video && record.duration > videoNetworkFetchMaximumDuration
    }

    nonisolated static func scoreAsset(
        sequence: Int,
        record: AssetRecord,
        prefetched: Task<PictureLadder.Found?, Never>?,
        photoLibrary: PhotoLibraryAdapter,
        vision: VisionAdapter,
        allowNetworkFetch: Bool,
        probeProvenance: Bool,
        readsHeader: Bool = true,
        glancesAtClips: Bool = false,
        leavesCopies: Bool = false
    ) async -> ScoredAsset {
        let assetID = record.stableID
        var hasCameraMake: Bool?
        var origin: SourceHint?
        var clock: Int?
        if probeProvenance {
            let probe = await photoLibrary.provenanceProbe(
                assetID: assetID, readingHeader: readsHeader
            )
            hasCameraMake = probe.hasMake
            origin = probe.origin
            clock = probe.clock
        }
        func outcome(
            signals: VisionSignals? = nil,
            cropHint: CropHint? = nil,
            fullFeatureVector: [Float] = [],
            plate: GreyPlate? = nil,
            failureReason: String? = nil,
            wasCancelled: Bool = false,
            visionDuration: Duration,
            isCopy: Bool = false,
            wasFetched: Bool = false
        ) -> ScoredAsset {
            ScoredAsset(
                sequence: sequence,
                assetID: assetID,
                signals: signals,
                cropHint: cropHint,
                fullFeatureVector: fullFeatureVector,
                plate: plate,
                failureReason: failureReason,
                wasCancelled: wasCancelled,
                hasCameraMake: hasCameraMake,
                origin: origin,
                clock: clock,
                visionDuration: visionDuration,
                isCopy: isCopy,
                wasFetched: wasFetched
            )
        }
        let visionStart = ContinuousClock.now
        do {
            let analysis: VisionAnalysis
            let isCopy: Bool
            var wasFetched = false
            if record.mediaType == .video {
                // No film is downloaded to be judged: its poster will do, and one film can
                // outweigh a hundred photographs. One that is too long will never be
                // downloaded, so no post is made of it. A clip holds one lane of the
                // group, and its frames stay serial in `scoreVideo` because they share one
                // `AVAssetImageGenerator`.
                // One that Photos was silent about may lie on the phone. Judged by its poster it
                // would count as known.
                if let film = await photoLibrary.localAVAsset(assetID: assetID) {
                    analysis = try await vision.scoreVideo(
                        assetID: assetID, asset: film, isGlance: glancesAtClips
                    )
                    isCopy = false
                } else if !isTooLongToFetch(record), !leavesCopies,
                          !UnopenedFiles.shared.isUnheard(assetID),
                          let poster = await photoLibrary.pictureToJudge(
                    assetID: assetID, allowNetwork: allowNetworkFetch
                ) {
                    analysis = try await vision.scorePoster(
                        assetID: assetID, image: poster.picture
                    )
                    isCopy = true
                    wasFetched = poster.way == .network
                } else {
                    throw LocalMediaError.notAvailable
                }
            } else {
                // Time this worker waits for pixels. Near zero means the pass is bound by
                // compute; a large share means it is bound by downloads.
                let fetchWaitStart = ContinuousClock.now
                let fetched: PictureLadder.Found?
                if let prefetched {
                    fetched = await hear(prefetched)
                } else {
                    fetched = await photoLibrary.pictureToJudge(
                        assetID: assetID, allowNetwork: allowNetworkFetch
                    )
                }
                await StageProfiler.shared.record(
                    "fetch.wait",
                    duration: fetchWaitStart.duration(to: .now),
                    itemCount: 1
                )
                guard let fetched, !(leavesCopies && fetched.isCopy)
                else { throw LocalMediaError.notAvailable }
                analysis = try await vision.scoreImage(
                    assetID: assetID, image: fetched.picture
                )
                isCopy = fetched.isCopy
                wasFetched = fetched.way == .network
            }
            return outcome(
                signals: analysis.signals,
                cropHint: analysis.cropHint,
                fullFeatureVector: analysis.fullFeatureVector,
                plate: analysis.plate,
                visionDuration: visionStart.duration(to: .now),
                isCopy: isCopy, wasFetched: wasFetched
            )
        } catch is CancellationError {
            return outcome(
                wasCancelled: true,
                visionDuration: visionStart.duration(to: .now)
            )
        } catch LocalMediaError.notAvailable {
            let reason = allowNetworkFetch || isTooLongToFetch(record)
                ? failedFetchReason : deferredFetchReason
            return outcome(
                failureReason: UnopenedFiles.shared.contains(assetID)
                    || UnopenedFiles.shared.isPartUnheard(assetID) ? unopenedReason : reason,
                visionDuration: visionStart.duration(to: .now)
            )
        } catch {
            // No answer is not an answer: written down, it would say that this
            // photograph cannot be looked at. The pass stops here, and goes on when
            // the app is opened.
            if await vision.isRefusal(error) {
                return outcome(
                    wasCancelled: true,
                    visionDuration: visionStart.duration(to: .now)
                )
            }
            // Its pixels were there, so it does not wait for Wi-Fi.
            return outcome(
                failureReason: failedLookReason,
                visionDuration: visionStart.duration(to: .now)
            )
        }
    }

    /// How much of the roll has its camera header read. Diagnostic.
    var cameraHeaderCoverage: (known: Int, total: Int) {
        _ = persistedStateRevision
        let known = persisted.assets.reduce(into: 0) {
            if $1.hasCameraMetadata != nil { $0 += 1 }
        }
        return (known, persisted.assets.count)
    }

    /// How many photographs have been read for words, which only the ones in
    /// the feed are.
    var readPhotographCount: Int {
        _ = persistedStateRevision
        return persisted.signals.values.count { $0.textReadLongestSide != nil }
    }

    func applyCameraMetadataUpdates(_ updates: inout [String: Bool]) {
        guard !updates.isEmpty || !stagedOrigins.isEmpty else { return }
        let news = Set(updates.keys).union(stagedOrigins.keys).union(stagedClocks.keys)
        for (id, at) in places(of: news) {
            // Whichever list the file was heard for: whoever is done first applies what all
            // were told.
            note((updates[id], stagedOrigins[id], stagedClocks[id]), of: id, at: at)
        }
        updates.removeAll()
        stagedOrigins.removeAll()
        stagedClocks.removeAll()
    }

    /// What one file has said, for whoever cannot wait until the others are heard too.
    func note(_ said: FileOrigin, of id: String) {
        guard said.hasMake != nil || said.origin != nil || said.clock != nil else { return }
        for (id, at) in places(of: [id]) { note(said, of: id, at: at) }
    }

    private func note(_ said: FileOrigin, of id: String, at place: Int) {
        timesFilesWereHeard += 1
        if let header = said.hasMake { persisted.assets[place].hasCameraMetadata = header }
        if let origin = said.origin { persisted.assets[place].sourceHints.insert(origin) }
        persisted.assets[place].hear(clock: said.clock)
        assetsByStableID[id] = persisted.assets[place]
    }

    /// Where the photographs stand in the list that a file has said something about. This runs
    /// under the reader's thumb, and building the list and its index again takes longer the more
    /// there are.
    ///
    /// Two posts are read at a time, and sixty thousand records were walked for the one or
    /// two of them. The library gives its list by date, so a few are looked up by theirs.
    /// For many, or in a list that is in no order, one walk is quicker.
    private func places(of news: Set<String>) -> [(id: String, at: Int)] {
        if news.count * 16 < persisted.assets.count {
            // One that has left the library since is in neither the list nor its index.
            let known = news.filter { assetsByStableID[$0] != nil }
            let places = known.compactMap { id in placeByDate(of: id).map { (id, $0) } }
            if places.count == known.count { return places }
        }
        return persisted.assets.indices.compactMap { at in
            let id = persisted.assets[at].stableID
            return news.contains(id) ? (id, at) : nil
        }
    }

    private func placeByDate(of id: String) -> Int? {
        guard let date = assetsByStableID[id]?.creationDate else { return nil }
        var low = 0, high = persisted.assets.count
        while low < high {
            let middle = (low + high) / 2
            if persisted.assets[middle].creationDate < date { low = middle + 1 } else { high = middle }
        }
        return persisted.assets[low...].prefix { $0.creationDate == date }
            .firstIndex { $0.stableID == id }
    }

    func reconcile(with assets: [AssetRecord]) async {
        let away = goneWhileReading
        goneWhileReading.removeAll()
        // Beside the thread that also scrolls: with a hundred thousand photographs a
        // finger felt it at every return to the app.
        let known = assetsByStableID, told = timesFilesWereHeard
        let wipes = timesWiped
        var (records, index, news, gone) = await Task.detached(priority: .userInitiated) { [
            signals = persisted.signals, hints = persisted.cropHints,
            failed = persisted.ioFailureReasons,
            looked = persisted.checkpoint.scoredAssetIDs
        ] in
            let (records, index, news) = Self.keeping(known, in: assets)
            var gone: Set<String> = []
            func check(_ ids: some Sequence<String>) {
                for id in ids where !index.keys.contains(id) { gone.insert(id) }
            }
            check(signals.keys)
            check(hints.keys)
            check(failed.keys)
            check(looked)
            return (records, index, news, gone)
        }.value
        let heirs = await heirs(of: gone, among: records), keptOut = await keptOut(with: gone)
        // Start over must not be handed back what it has just cleared.
        guard wipes == timesWiped else { return }
        if told != timesFilesWereHeard {
            (records, index, news) = Self.keeping(assetsByStableID, in: assets)
        }
        handOn(heirs, putAway: keptOut)
        let before = (persisted.assets, assetsByStableID)
        persisted.assets = records
        assetsByStableID = index
        // Letting go of the old list takes as long as making the new one.
        Task.detached { withExtendedLifetime((before, known)) {} }
        // One at a time: nearly always none are gone, and a filter would build
        // every table again to say so.
        for id in gone {
            persisted.signals.removeValue(forKey: id)
            persisted.cropHints.removeValue(forKey: id)
            persisted.ioFailureReasons.removeValue(forKey: id)
            persisted.checkpoint.scoredAssetIDs.remove(id)
        }
        // Somebody who gives a photograph a heart in Photos wants to see it, and it comes in
        // as if it were new, also when an earlier feed has shown it. What they hid stays away.
        // A feed that is still being made asks for hearts by itself.
        if persisted.checkpoint.lastCompletedAt != nil, !news.marked.isEmpty {
            var marked = news.marked
            marked.subtract(persisted.feedState.queue.lazy.flatMap(\.orderedAssetIDs))
            marked.subtract(persisted.feedState.hiddenAssetIDs)
            marked.subtract(persisted.feedState.readerChoices.hidden.flatMap(\.all))
            if !marked.isEmpty {
                owe(marked)
                persisted.feedState.tellingHistory = VisitOrder.wantedBack(
                    marked, in: persisted.feedState.tellingHistory
                )
            }
        }
        if !news.cropped.isEmpty {
            persisted.checkpoint.changedAssetIDs =
                news.cropped.union(persisted.checkpoint.changedAssetIDs ?? [])
        }
        if persisted.checkpoint.lastCompletedAt != nil {
            noteReturned(news.arrived)
            oweAgain(away.filter { index[$0] != nil && !news.arrived.contains($0) })
        }
        // Before anything is arranged with them, or something hidden would be shown.
        persisted.feedState.recognise(in: records, by: index, before: before.1)
        // Never-show choices outlive limited-library visibility. If access is
        // later broadened, a previously hidden identifier must stay hidden.
        trimDeletedPhotographs()
        enforceHardExclusions()
        await tellAgain(newDay: news.newDay, newPlace: news.newPlace, before: before.1)
        // Whoever goes from all photographs to a few picks the ones that are to be told, and
        // the app may know them already. What stands in no post is arranged once more. Of those
        // few, one that they leave out later only goes, and nothing comes for it.
        let hadChosen = persisted.checkpoint.libraryFingerprint == Self.chosenLibrary
        // A list that lacks some of them and holds nothing else may be only a part of what
        // there is.
        let isAPart = hadChosen && !gone.isEmpty
            && records.allSatisfy { before.1[$0.stableID] != nil }
        persisted.checkpoint.libraryFingerprint =
            photoAuthorization == .limited || isAPart ? Self.chosenLibrary : ""
        if photoAuthorization == .limited, !hadChosen, !gone.isEmpty,
           persisted.checkpoint.lastCompletedAt != nil {
            owe(persisted.checkpoint.scoredAssetIDs.subtracting(
                persisted.feedState.queue.lazy.flatMap(\.orderedAssetIDs)
            ))
        }
    }

    /// The library as it was listed last held only what somebody had picked for the app.
    static let chosenLibrary = "chosen"

    /// The list as the library gives it now, with what was earned by reading a
    /// file: whether a camera made it, that it came off the web, that Replay made it.
    /// PhotoKit's metadata knows none of that, so a fresh fetch must not erase it. And
    /// what somebody has done to them in Photos since.
    nonisolated private static func keeping(
        _ known: [String: AssetRecord], in assets: [AssetRecord]
    ) -> ([AssetRecord], [String: AssetRecord], NewsFromPhotos) {
        var records = assets
        var index: [String: AssetRecord] = [:]
        var news = NewsFromPhotos()
        index.reserveCapacity(records.count)
        for at in records.indices {
            let id = records[at].stableID
            if let earlier = known[id] {
                news.compare(records[at], with: earlier)
                if records[at].hasCameraMetadata == nil {
                    records[at].hasCameraMetadata = earlier.hasCameraMetadata
                }
                records[at].hear(clock: earlier.headerClock)
                for origin in [SourceHint.savedFromWeb, .madeByReplay, .scanned]
                where earlier.sourceHints.contains(origin) {
                    records[at].sourceHints.insert(origin)
                }
            } else if !known.isEmpty {
                news.arrived.insert(id)
            }
            index[id] = records[at]
        }
        return (records, index, news)
    }

    /// `asWholeFeed` arranges what has been looked at as if that were the whole
    /// library, which to a first chapter it is. `libraryIsRead` is false while
    /// a catch-up still has photographs to read, so a moment is not told from
    /// half of its pictures. `around` ranks against these posts instead of the
    /// feed that is up. `near` leaves the rest of the library out (`Surroundings`),
    /// `madeOf` what was looked at since. `isStoryByStory`: see `ReplayPipelineInput`.
    func runPipeline(
        asWholeFeed: Bool = false,
        libraryIsRead: Bool = true,
        around base: [PostSpec]? = nil,
        near part: Set<String>? = nil,
        madeOf known: Set<String>? = nil,
        isStoryByStory: Bool = false,
        tellingWhole days: ToldWhole? = nil
    ) async -> ReplayPipelineOutput {
        rebuildsRunning += 1
        defer { rebuildsRunning -= 1 }
        await loadPrints()
        await prepareForPipeline()
        var given = await makePipelineInputAside()
        if asWholeFeed {
            given.visionScoringComplete = true
            given.isFirstChapter = true
            given.opensInPieces = !openingRules.tellsItsDays
        }
        if !libraryIsRead { given.visionScoringComplete = false }
        if isStoryByStory {
            given.visionScoringComplete = true
            given.isStoryByStory = true
        }
        if let base { given.feedState.queue = base }
        if let days { given.tellWhole(days) }
        let whole = given
        let input = part == nil && known == nil ? whole : await Task.detached(
            priority: .userInitiated
        ) {
            var given = whole
            if let part {
                given.assets = given.assets.filter { part.contains($0.stableID) }
                given.signals = given.signals.filter { part.contains($0.key) }
            }
            if let known {
                given.signals = given.signals.filter { known.contains($0.key) }
            }
            return given
        }.value
        // The pipeline empties the retained queue when the rules epoch changes, so
        // that is traced. Read from the input, because the streaming path substitutes a
        // ranking base, and asked through `PipelineRules.retiresQueue`, the same test
        // Core applies.
        if PipelineRules.retiresQueue(input.feedState),
           !input.feedState.queue.isEmpty {
            await FirstOpenTrace.shared.mark("queue.retired", [
                "retired": Double(input.feedState.queue.count),
                "was": Double(input.feedState.rulesEpoch ?? 0),
                "now": Double(PipelineRules.epoch),
                "seen": Double(
                    persisted.feedState.streamingReveal?.seenDepth ?? 0
                ),
            ])
            // The reader goes back to the top of the replacement feed. A carried-over
            // reading depth would publish the new queue deep at once and unlock the
            // incomplete-library lock. See `afterQueueRetirement`.
            persisted.feedState.streamingReveal =
                StreamingRevealPolicy.afterQueueRetirement(
                    persisted.feedState.streamingReveal
                )
        }
        let start = ContinuousClock.now
        // While the reader waits on the loading screen the pass gets `.userInitiated`.
        // Once the feed is up it runs behind a scrolling reader, so it yields.
        // `launchIndex` gives the whole pass the same priority, or awaiting this task
        // would raise it again.
        let readerHasTheirFeed = phase == .ready
        let priority: TaskPriority = readerHasTheirFeed ? .utility : .userInitiated
        // The detached rebuild is one long `await`, which looks like a hang to the
        // watchdog, so it reports progress per stage. The closure is made on the main
        // actor and is all the detached task holds of the model.
        let beat: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.notePassHeartbeat() }
        }
        notePassHeartbeat()
        let output = await Task.detached(priority: priority) {
            ReplayPipeline.run(input) { _ in beat() }
        }.value
        notePassHeartbeat()
        if part == nil {
            knownJourneys = output.lensClusters.filter { $0.lens == .trip }.map(\.assetIDs)
        }
        let took = start.duration(to: .now)
        rebuildSeconds = Double(took.components.seconds)
            + Double(took.components.attoseconds) / 1e18
        await StageProfiler.shared.record(
            "app.core-pipeline",
            duration: took,
            itemCount: input.assets.count
        )
        return output
    }

    /// Settles what is in doubt. That no camera took a picture is not enough to leave it out:
    /// most of them are welcome, such as one that a friend took on the same evening. What a
    /// feed made now would leave out for what it is waits for the next arrangement, and no post
    /// shows it.
    ///
    /// - Parameters:
    ///   - news: these as well, which nobody has doubted yet. They leave the posts that nobody
    ///     was promised at once, or their words would be read first, for nothing.
    ///   - new: the posts of an arrangement that is not up yet, if it is about those.
    func askTheWalls(
        about news: Set<String> = [], in new: [PostSpec] = [], passGen: Int
    ) async {
        let isNew = !new.isEmpty
        guard !picturesInDoubt.open(inLatest: isNew).union(news).isEmpty, !Task.isCancelled,
              passGen == passGeneration else { return }
        let (asked, refused) = await whatTheWallsRefuse {
            (picturesInDoubt.open(inLatest: isNew).union(news),
             isNew ? new : persisted.feedState.queue)
        }
        guard passGen == passGeneration else { return }
        let welcome = picturesInDoubt.open(inLatest: isNew).intersection(asked).subtracting(refused)
        picturesInDoubt.settle(asked, refused: refused, inLatest: isNew)
        // Of a new feed it is written down when that is up.
        guard !isNew else { return }
        for id in welcome { await writeDown(id) }
        let promised = promisedPostIDs
        guard !news.isEmpty, !refused.isEmpty else { return }
        cut(Set(persisted.feedState.queue.map(\.id)).subtracting(promised), refused.contains)
        publishPersistedState()
    }

    /// What a feed made now would leave out of posts for what it is (`ReplayPipeline.refused`).
    ///
    /// - Parameter question: some pictures and the posts of a feed. Asked when everything is there
    ///   to answer it, and what comes to light after that is a matter for the next time.
    /// - Returns: those of the pictures that the posts hold, and all that would leave them.
    func whatTheWallsRefuse(
        _ question: () -> (pictures: Set<String>, feed: [PostSpec])
    ) async -> (asked: Set<String>, refused: Set<String>) {
        rebuildsRunning += 1
        defer { rebuildsRunning -= 1 }
        await loadPrints()
        await prepareForPipeline()
        let (pictures, feed) = question()
        let asked = pictures.intersection(feed.flatMap(\.orderedAssetIDs))
        let input = await makePipelineInputAside()
        notePassHeartbeat()
        let refused = await Task.detached(priority: phase == .ready ? .utility : .userInitiated) {
            ReplayPipeline.refused(in: input, about: asked, of: feed)
        }.value
        return (asked, refused)
    }

    /// What is in doubt in these posts is settled before it would be left out of them.
    ///
    /// - Parameter isNew: they are of the latest arrangement. What it was made with it has
    ///   judged, and it knows more than is asked here.
    func settleDoubts(in posts: [PostSpec], isNew: Bool = false, passGen: Int) async {
        guard posts.contains(where: {
            $0.orderedAssetIDs.contains { picturesInDoubt.isOpen($0, inLatest: isNew) }
        }) else { return }
        await askTheWalls(in: isNew ? posts : [], passGen: passGen)
    }

    /// Those of which a file said that no camera took them, in posts nobody was promised.
    var strangersInTheFeed: Set<String> {
        let promised = promisedPostIDs
        return Set(persisted.feedState.queue.lazy.filter { !promised.contains($0.id) }
            .flatMap(\.orderedAssetIDs).filter { id in
                guard let origin = self.assetsByStableID[id]?.provenance else { return false }
                return origin.headerProvenAbsent || origin.statesAcquisition
            })
    }

    /// What every rebuild asks for once per launch, worked out off the main thread
    /// so that a very large library does not stall the reader.
    private func prepareForPipeline() async {
        let records = calibrationSampleIDs.isEmpty && calibrationReady ? library : []
        let sample = await Task.detached {
            _ = Self.placeNames
            return Self.calibrationSample(of: records)
        }.value
        if calibrationSampleIDs.isEmpty { calibrationSampleIDs = sample }
    }

    nonisolated private static func calibrationSample(
        of assets: [AssetRecord]
    ) -> [String] {
        CalibrationSampler.sample(
            assets: assets,
            size: DeviceFeedDefaults.calibrationSampleSize,
            seed: DeviceFeedDefaults.calibrationSampleSeed
        ).map(\.stableID)
    }

    nonisolated static let pipelineConfiguration: TuningConfiguration =
        TunedProfile.configuration(
            probe: bundledHead("JunkProbe.weights"),
            interest: bundledHead("InterestHead.weights")
        )

    nonisolated private static func bundledHead(_ name: String) -> JunkProbe? {
        TunedProfile.probe(at: Bundle.main.url(forResource: name, withExtension: "json"))
    }

    /// `makePipelineInput`, without what takes longer the more photographs there are. In a
    /// large library nearly all in iCloud that was a tenth of a second under a thumb.
    ///
    /// While a scan goes on the arrangement gets tables of its own, or the next photograph
    /// would copy them all on this thread.
    func makePipelineInputAside() async -> ReplayPipelineInput {
        let handed = HandedOver(makePipelineInput(leavingOut: []))
        let waiting = HandedOver(notToBeShown), copies = passRunningReason != nil
        return await Task.detached(priority: .userInitiated) {
            var input = handed.take()
            input.unavailableAssetIDs = waiting.take().ids
            if copies {
                input.assets.becomeOwn()
                input.signals.becomeOwn()
                input.fullEmbeddings.becomeOwn()
                input.plates.becomeOwn()
            }
            return input
        }.value
    }

    /// What says of which photographs no post is made: `unavailableAssetIDs` and
    /// `outOfReachAssetIDs`, to be asked on any thread.
    private var notToBeShown: NotToBeShown {
        NotToBeShown(
            reasons: persisted.ioFailureReasons, signals: persisted.signals,
            copies: mayFetchToRead ? [] : persisted.checkpoint.copies ?? [],
            gone: goneWhileReading
        )
    }

    private struct NotToBeShown: Sendable {
        let reasons: [String: String]
        let signals: [String: VisionSignals]
        /// Known by their small copy, where nothing larger can be fetched.
        let copies: Set<String>
        let gone: Set<String>

        var ids: Set<String> {
            var ids = gone
            for (id, reason) in reasons {
                guard let signal = signals[id] else {
                    ids.insert(id)
                    continue
                }
                if AppModel.reasonsOfThoseAway.contains(reason),
                   ReadBeforeShow.isOwed(signal) { ids.insert(id) }
            }
            for id in copies {
                if let signal = signals[id], ReadBeforeShow.isOwed(signal) { ids.insert(id) }
            }
            return ids
        }
    }

    /// - Parameter leftOut: photographs no post is made of. Nil asks for them here and now.
    func makePipelineInput(leavingOut leftOut: Set<String>? = nil) -> ReplayPipelineInput {
        // Once posts are revealed they are the retained queue, and every assembly
        // ranks around them. Only what lies beyond the lock stays provisional.
        let streamingFirstPass = isIndexing && feedIsProvisional
        let feedState = feedStateForRanking
        let rankingBase: FeedState
        if streamingFirstPass,
           let reveal = feedState.streamingReveal,
           !reveal.keptPostIDs.isEmpty {
            var base = feedState
            var byID: [String: PostSpec] = [:]
            for post in feedState.queue { byID[post.id] = post }
            base.queue = reveal.revealedPostIDs.compactMap {
                byID[$0] ?? revealedSpecsByID[$0]
            } + reveal.keptPostIDs.dropFirst(reveal.revealedPostIDs.count).compactMap { byID[$0] }
            base.lastShownPositions = [:]
            for (position, post) in base.queue.enumerated() {
                for assetID in post.orderedAssetIDs {
                    base.lastShownPositions[assetID] = position
                }
            }
            rankingBase = base
        } else {
            rankingBase = StreamingRankingPolicy.rankingBase(
                from: feedState,
                isProvisionalIndex: streamingFirstPass
            )
        }
        // Core has to know these exclusions before it ranks, so that a hidden post is
        // replaced rather than leaving a gap. Hidden posts travel in
        // `feedStateForRanking`.
        var input = ReplayPipelineInput(
            assets: persisted.assets,
            signals: persisted.signals,
            fullEmbeddings: fullEmbeddings,
            plates: plates,
            referenceDate: .now,
            deviceTimeZone: .current,
            namedPlaces: persisted.preferences.namedPlaces,
            musicTracks: wantedTracks,
            feedState: rankingBase,
            configuration: Self.pipelineConfiguration,
            // Shared with the diagnostic tool so both draw the same feed.
            seed: DeviceFeedDefaults.feedSeed,
            // Attempted-everything is what matters: assets that can never
            // score (offline originals, corrupt media) must not hold their
            // clusters out of the feed forever.
            visionScoringComplete: visionPassAttemptedAll
                || persisted.checkpoint.lastCompletedAt != nil,
            calibration: currentCalibration(),
            calibrationFrontloadAssetIDs: calibrationSampleIDs,
            // The queue is locked whenever the reader can see it: once the streaming reveal
            // has opened, or once the feed is finished. A locked queue is spared Core's
            // discretionary repairs, including the opening prefix repair, but condemned
            // media is still removed.
            retainedQueueIsLocked: !feedIsProvisional
                || (streamingFirstPass
                    && persisted.feedState.streamingReveal?.isOpen == true),
            retainedQueueIsFinished: !feedIsProvisional,
            unavailableAssetIDs: leftOut ?? notToBeShown.ids,
            placeNames: Self.placeNames,
            page: devicePage
        )
        input.newAssetIDs = persisted.checkpoint.unrankedAssetIDs ?? []
        // An arrangement around fewer of the posts (`redraftUnread`) tells the others again.
        input.standingAssetIDs = Set(persisted.feedState.queue.flatMap(\.orderedAssetIDs))
        input.wereChosen = photoAuthorization == .limited
        return input
    }

    /// The bundled offline gazetteer (GeoNames extract, CC BY 4.0 — see the
    /// attribution in Settings). Loaded once per process; nil only if the
    /// bundle is broken, and the pipeline then simply names no places.
    nonisolated static let placeNames: PlaceNameResolver? = {
        guard let url = Bundle.main.url(
            forResource: "ReplayGazetteer", withExtension: "bin"
        ) else { return nil }
        // Without the lands it still names towns.
        let lands = Bundle.main.url(forResource: "Lands", withExtension: "txt")
            .flatMap { try? Lands(contentsOf: $0) }
        return try? PlaceNameResolver(contentsOf: url, lands: lands)
    }()

    /// True once every plannable calibration-sample member has been
    /// attempted: from then on the pinned thresholds are available. A
    /// completed index is trivially ready: everything scorable was attempted.
    var calibrationReady: Bool {
        if persisted.checkpoint.lastCompletedAt != nil { return true }
        return !calibrationPlannedIDs.isEmpty
            && calibrationPlannedIDs.allSatisfy {
                persisted.checkpoint.scoredAssetIDs.contains($0)
                    || persisted.ioFailureReasons[$0] != nil
            }
    }

    /// The pinned statistical population, once the sample is done. Nil until
    /// then: what is arranged before goes by what is known. The sampler is
    /// deterministic, so a relaunch on a completed index rebuilds the exact
    /// same population.
    func currentCalibration() -> CalibrationPopulation? {
        guard calibrationReady else { return nil }
        if calibrationSampleIDs.isEmpty {
            calibrationSampleIDs = Self.calibrationSample(of: library)
        }
        let sampleAssets = calibrationSampleIDs.compactMap { assetsByStableID[$0] }
        guard !sampleAssets.isEmpty else { return nil }
        return CalibrationPopulation(
            assets: sampleAssets, allSignals: persisted.signals
        )
    }

    /// Bumped only when the queue's list of ids changes, so the trace can tell a
    /// rebuilt queue from one that only got deeper.
    @ObservationIgnored private(set) var queueGeneration = 0

    /// `placing` decides where this run's posts go in a feed somebody is
    /// holding. It is given the run's queue and the feed as it is now.
    func apply(
        _ output: ReplayPipelineOutput,
        placing: ((_ result: [PostSpec], _ current: [PostSpec]) -> [PostSpec])?
            = nil
    ) {
        // Made of other years than the reader has chosen meanwhile.
        guard output.state.excludedDateRanges == persisted.feedState.excludedDateRanges
        else { return }
        let current = persisted.feedState.queue
        let queueBefore = current.map(\.id)
        defer {
            if persisted.feedState.queue.map(\.id) != queueBefore {
                queueGeneration &+= 1
            }
        }
        // The queue is Core's, whole; the app does not rank again. The reader's lock
        // travels in `retainedQueueIsLocked`, hidden posts and unavailable media are
        // applied before ranking, and `applyCropHintsAndHardFilters()` below enforces
        // every hard exclusion again, including what was hidden while this pass ran.
        //
        // Copied field by field: likes, hidden assets, excluded ranges and the reveal
        // cursor are live reader state that this output may be older than. The field
        // list is `FeedState.carryingPipelineResult`.
        persisted.feedState = persisted.feedState
            .carryingPipelineResult(output.state, reading: heldDeletedPostID)
        picturesInDoubt.arrangementIsUp()
        #if DEBUG
        // For the inspector. A release build has nobody to show them to.
        persisted.sessions = output.sessions
        persisted.clusters = output.cohesiveClusters
        persisted.rankingExplanations = output.ranking
        persisted.decisions = mergedDecisions(output.decisions)
        #endif
        applyCropHintsAndHardFilters()
        if let placing {
            setQueue(placing(persisted.feedState.queue, current))
            // A post leaves when one of its pictures is out of reach.
            let away = outOfReachAssetIDs
            writeDownWhatWasCut(from: current, to: persisted.feedState.queue) {
                !away.isDisjoint(with: $0.orderedAssetIDs)
            }
        }
        takeSongsOfTheFew()
        feedLength = persisted.feedState.queue.count
        advanceStreamingReveal()
        publishPersistedState()

        var siblings: [String: [String]] = [:]
        for decision in output.decisions {
            if case let .deduped(keptSiblingID) = decision.disposition {
                siblings[keptSiblingID, default: []].append(decision.assetID)
            }
        }
        photoLibrary.setSiblingFallbacks(siblings)
        // A feed that was already open is shown at once. A first chapter opens
        // through `openFeed`, once its photographs are ready to be drawn.
        if phase != .ready {
            if firstFeedGateSatisfied {
                arrive()
            } else if persisted.checkpoint.lastCompletedAt == nil
                        || !persisted.feedState.queue.isEmpty {
                // Behind a finished feed there are posts, and a pass reads them:
                // the one that runs, or the one `rerankCurrentIndex` asks for.
                phase = .indexing
            }
            // A refill that finds nothing, because every post is hidden, has nobody who
            // would end a wait: the page that says so stays.
        }

        for (stage, seconds) in output.stageTimings {
            Task {
                await StageProfiler.shared.record(
                    "core.\(stage)",
                    duration: .seconds(seconds),
                    itemCount: 0
                )
            }
        }
    }

    /// Freezes everything the reader has reached, plus the lookahead. Done on the
    /// page turn, because a reader can pass many posts between two reruns.
    func lockRevealThroughSeenPost(
        at index: Int,
        activation: PostActivation = .readerTurn
    ) {
        guard feedIsProvisional,
              let reveal = persisted.feedState.streamingReveal, reveal.isOpen
        else { return }
        let queueIDs = persisted.feedState.queue.map(\.id)
        let publishedDepth = clearedDepth
        let libraryIsComplete = libraryIsSettled
        let advanced: StreamingRevealState
        switch activation {
        case .readerTurn:
            advanced = StreamingRevealPolicy.recordSeen(
                state: reveal,
                depth: index + 1,
                assembledQueueIDs: queueIDs,
                publishedDepth: publishedDepth,
                configuration: Self.pipelineConfiguration,
                libraryIsComplete: libraryIsComplete
            )
        case .automatic:
            advanced = StreamingRevealPolicy.recordActivated(
                state: reveal,
                depth: index + 1,
                assembledQueueIDs: queueIDs,
                publishedDepth: publishedDepth,
                configuration: Self.pipelineConfiguration,
                libraryIsComplete: libraryIsComplete
            )
        }
        guard advanced != reveal else { return }
        persisted.feedState.streamingReveal = advanced
        rememberLockedPosts(advanced)
    }

    /// Nothing is still being looked at, and nothing is waiting in iCloud.
    var libraryIsSettled: Bool {
        persisted.checkpoint.lastCompletedAt != nil && deferredAssetCount == 0
    }

    /// Keeps a copy of every promised post, so a rebuild that loses one cannot
    /// take it from the reader.
    func rememberLockedPosts(_ reveal: StreamingRevealState) {
        for id in reveal.revealedPostIDs where revealedSpecsByID[id] == nil {
            revealedSpecsByID[id] = persisted.feedState.queue.first { $0.id == id }
        }
    }

    /// Folds a rebuild into what the reader has been promised.
    ///
    /// Everything past the promise is free to change, because nobody has
    /// looked at it. If a rebuild disagrees with a promised position anyway,
    /// the promised posts are put back in front and the violation is counted.
    func advanceStreamingReveal() {
        guard feedIsProvisional, isIndexing,
              var reveal = persisted.feedState.streamingReveal
        else { return }
        reveal = StreamingRevealPolicy.advance(
            state: reveal,
            assembledQueueIDs: persisted.feedState.queue.map(\.id),
            publishedDepth: clearedDepth,
            configuration: Self.pipelineConfiguration,
            libraryIsComplete: libraryIsSettled
        )
        if !reveal.revealedPostIDs.isEmpty {
            // Put the shown posts back in front, in their shown order, using the same
            // function as the stream simulator. A safeguard: Core does not evict locked
            // posts for shape.
            let pinnedQueue = StreamingRevealPolicy.pinned(
                assembled: persisted.feedState.queue,
                state: reveal,
                fallback: revealedSpecsByID
            )
            if pinnedQueue.map(\.id) != persisted.feedState.queue.map(\.id) {
                persisted.feedState.queue = pinnedQueue
                persisted.feedState.lastShownPositions = [:]
                for (position, post) in persisted.feedState.queue.enumerated() {
                    for assetID in post.orderedAssetIDs {
                        persisted.feedState.lastShownPositions[assetID] = position
                    }
                }
            }
            rememberLockedPosts(reveal)
        }
        persisted.feedState.streamingReveal = reveal
    }

    func mergedDecisions(_ decisions: [AssetDecision]) -> [AssetDecision] {
        // Merged defensively, so a snapshot with several decisions per asset cannot
        // trap. Per-cluster detail stays on `ClusterCandidate.assetCohesion`.
        var byID: [String: AssetDecision] = [:]
        for decision in decisions {
            guard let current = byID[decision.assetID] else {
                byID[decision.assetID] = decision
                continue
            }
            let newPriority = decisionPriority(decision.disposition)
            let currentPriority = decisionPriority(current.disposition)
            if newPriority > currentPriority
                || (newPriority == currentPriority
                    && decisionSortKey(decision.disposition)
                        < decisionSortKey(current.disposition)) {
                byID[decision.assetID] = decision
            }
        }
        for (id, reason) in persisted.ioFailureReasons {
            byID[id] = AssetDecision(assetID: id, disposition: .excluded(rule: reason))
        }
        return persisted.assets.map {
            byID[$0.stableID] ?? AssetDecision(
                assetID: $0.stableID,
                disposition: persisted.signals[$0.stableID] == nil
                    ? .pendingVision : .available
            )
        }
    }

    func decisionPriority(_ disposition: AssetDisposition) -> Int {
        switch disposition {
        case .excluded:
            5
        case .junk:
            4
        case .deduped:
            3
        case .cohesionDemoted:
            2
        case .available:
            1
        case .pendingVision:
            0
        }
    }

    func decisionSortKey(_ disposition: AssetDisposition) -> String {
        switch disposition {
        case .pendingVision:
            "pending-vision"
        case .available:
            "available"
        case let .junk(reason):
            "junk:\(reason.rawValue)"
        case let .deduped(keptSiblingID):
            "deduped:\(keptSiblingID)"
        case let .cohesionDemoted(clusterID, featureDistance, labelOverlap):
            "cohesion:\(clusterID):\(featureDistance):\(labelOverlap)"
        case let .excluded(rule):
            "excluded:\(rule)"
        }
    }

    func applyCropHintsAndHardFilters() {
        let assetsByID = assetsByStableID
        let hiddenAssets = persisted.feedState.hiddenAssetIDs
        let unavailableAssets = unavailableAssetIDs
        let heldPostID = heldDeletedPostID
        let ranges = persisted.feedState.excludedDateRanges
        // Where another year was chosen this feed goes, and a new one is made.
        let goesOn = !ranges.isEmpty && !PipelineRules.retiresQueue(persisted.feedState)
        let hiddenPosts = persisted.preferences.hiddenPostIDs
        // A pass that began before a story was hidden can bring it back under another
        // id, and an app that was ended before the feed was written has an older one, where
        // a part of the story can be a post of its own. Asked by photograph first: there
        // can be thousands of posts and hundreds of hidden ones.
        let choices = persisted.feedState.readerChoices
        let hiddenStories = choices.hidden.filter(\.isStory)
        let hiddenPhotographs = Set(hiddenStories.flatMap(\.all))
        func isHidden(_ post: PostSpec) -> Bool {
            if hiddenPosts.contains(post.id) { return true }
            guard !hiddenPhotographs.isEmpty,
                  post.orderedAssetIDs.allSatisfy(hiddenPhotographs.contains) else { return false }
            return hiddenStories.contains { $0.post.tellsTheSameStory(as: post) }
                || post.id != heldPostID && !choices.hasAHeart(post, without: wasDeleted)
        }
        persisted.feedState.queue = StreamingRevealPolicy.withoutWhatWasHidden(
            in: persisted.feedState.queue, postIDs: hiddenPosts, assetIDs: hiddenAssets,
            choices: persisted.feedState.readerChoices
        ).compactMap { told in
            // Somebody put a date right, and that one is from before the year the feed begins
            // with. The others stay, however few they are.
            let whole = !goesOn ? told : choices.stillTold(told.telling(
                only: { !isLeftOut($0) }, assets: assetsByID, deviceTimeZone: .current
            ), of: told)
            // Nobody could read it, or it was deleted while the pass ran, and that is no
            // reason to take the others away. The post on screen waits until it is left.
            guard let whole, !isHidden(whole),
                  let source = without(whole, {
                      unavailableAssets.contains($0)
                          && (whole.id != heldPostID || !goneWhileReading.contains($0))
                  }),
                  !isHidden(source),
                  source.orderedAssetIDs.allSatisfy({ id in
                      guard !hiddenAssets.contains(id) else { return false }
                      guard let asset = assetsByID[id],
                            !goneWhileReading.contains(id)
                      else { return source.id == heldPostID }
                      return !ranges.contains(where: { $0.contains(asset.creationDate) })
                  })
            else { return nil }

            var post = source
            for id in post.orderedAssetIDs {
                if let hint = persisted.cropHints[id] {
                    if let rect = hint.preferredRect {
                        post.cropRects[id] = rect
                    } else {
                        post.cropRects.removeValue(forKey: id)
                    }
                }
            }
            return post
        }
    }

    func enforceHardExclusions() {
        let before = persisted.feedState.queue.count
        applyCropHintsAndHardFilters()
        if persisted.feedState.queue.count < before { pruneRevealAfterRemoval() }
    }

    func rerankCurrentIndex() async {
        guard !persisted.assets.isEmpty, !isIndexing else { return }
        // What this may add takes the place of a post somebody put away, so it
        // arrives the way every new post does.
        let startingIDs = Set(persisted.feedState.queue.map(\.id))
        let wipes = timesWiped
        // Once the new posts are in, because their pages ask too.
        defer { letGoOfPrints() }
        let output = await runPipeline()
        // Start over must not be handed back what it has just cleared.
        guard wipes == timesWiped else { return }
        apply(output, placing: slippingIn(startingIDs: startingIDs))
        await savePersisted()
        // What came in has to be read before it can be shown, and until then
        // the end of the feed says that more is on the way.
        if !feedIsWhole { checkLibrary() }
    }

    /// Reports an arm of `indexLibrary` that turned scored assets back into pending
    /// work, with its cause and count, so a restarted progress bar can be explained.
    func noteMigrationRescore(_ cause: PlanGrowthCause, count: Int) {
        guard count > 0 else { return }
        let code = Double(cause.rawValue)
        let total = Double(count)
        Task {
            await FirstOpenTrace.shared.mark(
                "migration.rescore", ["cause": code, "count": total]
            )
        }
    }

    /// Where files say they came from, awaiting the next batched record
    /// rewrite together with the camera headers below.
    @ObservationIgnored var stagedOrigins: [String: SourceHint] = [:]
    /// The clocks that came with them. Only a file that answered about its camera has one.
    @ObservationIgnored var stagedClocks: [String: Int] = [:]
    /// Camera headers read since the records were last rewritten.
    @ObservationIgnored var stagedCameraHeaders: [String: Bool] = [:]

    /// A pass can die without saying so: a killed background task, or a PhotoKit
    /// continuation that never returns, leaves `isIndexing` set and the feed frozen.
    /// The generation makes abandonment safe (a thawed pass exits at its next
    /// boundary), the heartbeat makes a hang visible, and `ensurePassAlive` notices.
    @ObservationIgnored var passGeneration = 0
    /// How many passes have entered `indexLibrary` in this process, for the trace.
    @ObservationIgnored var passesEnteredThisProcess = 0
    /// How often Start Over has emptied the index in this process. It explains a
    /// whole-roll re-plan in the trace, and tells work begun earlier to stop.
    @ObservationIgnored var timesWiped = 0
    @ObservationIgnored var lastPassHeartbeat: ContinuousClock.Instant?
    /// Whether Photos has answered nobody for so long, though somebody waits.
    @ObservationIgnored var photosIsSilent: @Sendable (Duration) -> Bool = LibraryPulse.isSilent
    @ObservationIgnored var passWatchdogTask: Task<Void, Never>?
    /// The watchdog's relaunch in progress: the abandoned pass has been cancelled
    /// and is being awaited, and no replacement may start until it has left. See
    /// `ensurePassAlive`.
    @ObservationIgnored var passHandoffTask: Task<Void, Never>?
    /// When that drain began: the claim's expiry, and its identity for the handoff
    /// that made it.
    @ObservationIgnored var passHandoffStartedAt: ContinuousClock.Instant?

    /// How long a cancelled pass is given to stop before the watchdog relaunches
    /// over it. A healthy drain is one stage long. Waiting forever would leave a
    /// session with no pass at all.
    @ObservationIgnored var passDrainCeilingSeconds: Double = 45

    /// Called by every long stage of a pass when it makes progress: an asset
    /// committed, a Core stage finished, a frame read. It means the pass got
    /// somewhere, not only that it is alive; a timer would hide a wedged pass.
    /// Cheap enough to call once per scored asset.
    func notePassHeartbeat() {
        lastPassHeartbeat = .now
    }

    /// - Parameter pageGeometryChanged: whether the queue moved. Pass `false` when
    ///   only the published depth did. Rebuilding the page plan is paid inside a
    ///   `body` while the reader scrolls, and a deeper prefix does not change it.
    func publishPersistedState(pageGeometryChanged: Bool = true) {
        persistedStateRevision &+= 1
        // The page plan is a projection of the queue, so it is dropped here. The
        // page somebody is looking at stays as it is: a photograph measured in
        // this moment may be drawn larger the next time they meet it.
        if pageGeometryChanged {
            pagePlans = pagePlans.filter { $0.key.id == restingOn?.postID }
        }
    }

    // MARK: - The page plan

    /// The pages of every post somebody has looked at; see `plannedPages`.
    @ObservationIgnored var pagePlans: [PostSpec: [PlannedPage]] = [:]

    /// Where the reader rests: the one input to what is kept ready. Observed for `listening`.
    var restingOn: (postID: String, page: Int)?

    /// The page as this phone draws it, in points; the reference page until the
    /// first frame of the app has been laid out.
    private(set) var devicePage = PageSize.reference
    /// How many pixels a point is, once the page has been measured. What is
    /// fetched ahead of the reader is fetched at this size.
    @ObservationIgnored private(set) var devicePixels: CGFloat?

    /// The app stands on the glass for the first time, or on another one.
    func pageMeasured(_ size: CGSize, pixels: CGFloat) {
        let page = PageSize(size)
        guard page != devicePage || pixels != devicePixels else { return }
        if page != devicePage {
            pagePlans = [:]
            devicePage = page
        }
        devicePixels = pixels
        // The first post arrives before the page has been measured.
        if let restingOn { keepReady(postID: restingOn.postID, page: restingOn.page) }
    }

    func rebuildAssetIndex() {
        assetsByStableID = Dictionary(
            uniqueKeysWithValues: persisted.assets.map { ($0.stableID, $0) }
        )
    }

    /// Whether there is a feed worth showing instead of the loading screen: a
    /// finished one, or the first chapter of one that is still growing.
    var firstFeedGateSatisfied: Bool {
        guard !posts.isEmpty else { return false }
        return persisted.checkpoint.lastCompletedAt != nil
            || persisted.feedState.streamingReveal?.isOpen == true
    }

    #if DEBUG
    /// Test-only seam for verifying that ignored persistence mutations are
    /// published through `persistedStateRevision`.
    func replacePersistedStateForTesting(_ state: PersistedReplayState) {
        holdsTestState = true
        persisted = state
        picturesNobodyGot = PicturesNobodyGot(
            askedAt: state.checkpoint.nobodyGotAt, putOffAt: state.checkpoint.didNotComeAt
        )
        picturesInDoubt = Self.doubts(in: state)
        clearedAssetIDs = []
        rebuildAssetIndex()
        keepShowingWhatWasNeverMeasured()
        publishPersistedState()
    }

    /// The first pass is at work, so the feed the reader holds is not arranged under them.
    func beginPassForTesting() {
        (isIndexing, passRunningReason) = (true, .initial)
    }

    /// The end of a pass, without the scan in front of it.
    func completePassForTesting() {
        completePass()
    }

    #endif

    func retainPendingIndexReason(_ reason: IndexReason) {
        guard let pendingIndexReason else {
            self.pendingIndexReason = reason
            return
        }
        if indexPriority(reason) > indexPriority(pendingIndexReason) {
            self.pendingIndexReason = reason
        }
    }

    func indexPriority(_ reason: IndexReason) -> Int {
        switch reason {
        case .manual:
            6
        case .exclusionsChanged:
            5
        case .initial:
            4
        case .fetchWaiting:
            3
        case .libraryChange:
            2
        case .background:
            1
        }
    }

    static func topViewController(
        from root: UIViewController? = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
    ) -> UIViewController? {
        if let navigation = root as? UINavigationController {
            return topViewController(from: navigation.visibleViewController)
        }
        if let tab = root as? UITabBarController {
            return topViewController(from: tab.selectedViewController)
        }
        if let presented = root?.presentedViewController {
            return topViewController(from: presented)
        }
        return root
    }
}

private enum LocalMediaError: Error {
    case notAvailable
}

private extension Collection {
    subscript(appSafe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

extension AssetRecord {
    /// The clock its file names, unless its place has named one, which is surer.
    mutating func hear(clock: Int?) {
        if timeZoneIdentifier == nil, let clock { headerClock = clock }
    }
}
