@preconcurrency import AVFoundation
import CoreImage
import CryptoKit
import Foundation
import Observation
import Photos
import ReplayCore
import ReplayVLM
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
}

struct ShareItem: Identifiable, Sendable {
    let id = UUID()
    let url: URL
}

/// What one background window's caption bloom achieved.
///
/// `modelCaptionsGained` is the number this project has never once been able
/// to quote from the owner's phone. Three feeds have been pulled off it and
/// every one of them read zero — not because the writer failed, but because
/// the sweep was never reachable from the only pass that runs to the end. It
/// is reported here, and written to the trace, so the next answer comes off
/// the device instead of out of a harness.
struct BackgroundSweepReport: Sendable {
    var outcome: BackgroundWindowOutcome
    /// Posts whose frames all got their sentence during this window.
    var described: Int
    /// Still owed evidence when the window ended.
    var remaining: Int
    /// Walks of the queue the window armed.
    var laps: Int
}

/// Collapses a STORM of PhotoKit change notifications into one relaunch.
///
/// PhotoKit does not tell us what changed, only that something did — and a
/// great deal of what changes is our own doing. Every scoring batch fetches
/// images, the fetches touch iCloud, the library cache mutates, and the
/// observer fires again. His 0813 trace (`scratchpad/phone/trace-fresh.ndjson`)
/// has 31 `index.launch reason=libraryChange` marks across five uptimes, and
/// they are not spread out: eight of them land in 7.57 seconds
/// (61896.58 -> 61904.15) with the app going inactive, and a nine-mark burst
/// runs 55.22 seconds straight through a live pass while `asset.progress`
/// ticks every 64 assets. None of that is a photo he took.
///
/// So an arrival does not launch. It arms a single timer, and every later
/// arrival re-arms it; the burst is serviced ONCE, when the library has been
/// quiet for `quietWindow` — or at `maxDefer` past the burst's first arrival,
/// whichever comes first. The ceiling is not decoration: the machine churn
/// above never goes quiet for the whole length of a pass, so without it a real
/// photo taken during indexing would wait for the pass to end.
///
/// BOTH NUMBERS COME FROM THE TRACE, not from taste. Sorted, all 29
/// inter-arrival gaps run 0.002 — two arrivals at the same instant, which no
/// hand produces — then 0.30, 0.30, 0.31 x4, 0.32, 0.48, 0.49, 0.88, 1.22,
/// 2.91, 4.04, 4.72, 5.28, 7.89, 11.48, 14.51, 14.63, 17.72, 19.95 — one
/// continuous machine-generated population — and then jump to 31.70, 48.30,
/// 96.74, 181.29, 954.90, and hours. `quietWindow` = 20 s sits above the whole
/// population and below every genuine quiet period observed; at 10 s the
/// 55.22 s burst shatters into four relaunches. `maxDefer` = 90 s clears that
/// longest burst span with 34.8 s of headroom, so no observed burst is split
/// by the ceiling (at 50 s it is), while bounding a real change's delay to
/// well under two minutes — invisible beside a pass measured in tens of
/// minutes, and cheap against the 15 s replan each spurious relaunch costs
/// (`index.launch` 61801.37 -> `plan.ready` 61816.74, 13,628 assets).
///
/// Time is a plain monotonic `Double` — `ProcessInfo.systemUptime`, the very
/// clock the trace's `up` field records — so the decision is a pure function
/// that can be replayed against his own arrivals rather than argued about.
struct LibraryChangeCoalescer {
    let quietWindow: Double
    let maxDefer: Double
    private var burstStart: Double?

    /// Spelled out because `burstStart` is private, which would otherwise make
    /// the memberwise initializer private too — and this type only earns its
    /// keep if it can be constructed and replayed outside the app.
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

    /// The burst was relaunched; the ceiling clock starts again at the next
    /// arrival. Without this a long-lived app would service every later
    /// change instantly, because the first burst's ceiling is long past.
    mutating func serviced() {
        burstStart = nil
    }
}

@MainActor
@Observable
final class AppModel {
    private(set) var phase: AppPhase = .restoring {
        // THE PASS-STARTER FIRES WHEN ITS FACTS ARRIVE, IN ANY ORDER. Cold
        // launch is a race between the scene going active, authorization
        // loading, and the 13 MB state decode setting this phase — and
        // `ensurePassAlive` used to be asked only on the first of those, when
        // the other two did not exist yet. The 0814 night trace shows the
        // price (seventy open-phone minutes, zero scored), and 0815's
        // `ensure.declined cause=6` marks name the exact missing facts.
        // Asking again whenever phase lands on a workable value closes the
        // race for every ordering; `ensurePassAlive` is idempotent.
        didSet {
            if phase == .ready || phase == .indexing { ensurePassAlive() }
        }
    }
    private(set) var photoAuthorization: PHAuthorizationStatus = .notDetermined
    private(set) var isIndexing = false
    private(set) var indexingStatus = "Reading photo metadata"
    /// Fractional first-index progress for the loading screen; nil once the
    /// first complete pass has finished.
    private(set) var indexingProgress: Double?
    /// How many already-scored assets this pass put back into the plan for a
    /// MAINTENANCE reason — a migration arm, not a new library.
    ///
    /// The loading screen owes the reader the difference. The bar's
    /// denominator has been honest since 0819, but a phone that has shown a
    /// feed for a week and is suddenly counting to 2,564 again is not having
    /// its library read for the first time, and saying so is the whole of the
    /// repair (`ReplayRootView.phaseWord`). Zero on a first pass, always:
    /// there is nothing to upgrade.
    private(set) var libraryUpgradeAssetCount = 0
    private(set) var exportingPostID: String?
    var presentedError: String?
    var shareItem: ShareItem?
    var inspectorPresented = false
    var requestedVisiblePostID: String?
    /// WHOSE PAGE TURN `requestedVisiblePostID` IS.
    ///
    /// The pager cannot tell an assignment from a swipe, and it has to: the
    /// reveal lock follows the READER. Every request the app makes of itself
    /// is `.automatic` — except VoiceOver's, which is a thumb by another name
    /// and was classified with the machinery's own moves for its whole life
    /// (see `accessibilityPage`).
    private(set) var requestedVisibleActivation: PostActivation = .automatic

    var isMuted = false
    var hashtagsEnabled = false
    var exportWatermarkEnabled = true

    /// What he is called, as he types it — comma-separated for a name spelled
    /// more than one way.
    ///
    /// Empty by default and the feature is simply off until he fills it in:
    /// nothing is read from Contacts or from the Photos "Me" person, because
    /// asking for a new permission to improve caption wording is not a trade
    /// this app makes on someone's behalf. The offline harness has had this
    /// as `REPLAY_OWNER_NAME` since the register was built; the app passed
    /// nothing, so every caption in that register was dead code on device.
    var ownerNameEntry = ""

    /// The parsed form the pipeline takes. Same parsing as replay-diag's
    /// `REPLAY_OWNER_NAME`, so a Mac generation and the phone speak from the
    /// same list.
    var ownerNames: [String] {
        ownerNameEntry
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    @ObservationIgnored let photoLibrary: PhotoLibraryAdapter
    @ObservationIgnored let playback: PlaybackController
    /// Videos longer than this are scored only from bytes already on the
    /// phone — indexing never downloads them. Ten minutes comfortably covers
    /// every held recording that has ever shipped (the feed's trims are 4s
    /// and the duration knee is 45s); past it sit screen-capture-scale
    /// whales (53- and 52-minute videos on the measured roll).
    nonisolated static let videoNetworkFetchMaximumDuration: TimeInterval = 600

    /// Recorded against an asset the first pass could not read from local
    /// bytes. It is NOT a failure — it is a receipt: the pixels are in the
    /// user's iCloud and this app has decided not to spend their battery and
    /// their data plan on them while they are waiting to see a feed.
    ///
    /// Distinct from `local-bytes-unavailable-offline`, which means "we were
    /// allowed to fetch and the fetch did not work". The two heal
    /// differently: an offline failure is retried a bounded 24 per pass on
    /// any later pass, because it is probably transient; a deferred asset is
    /// retried only by a pass that has actually earned the network
    /// (`DeferredFetchGate`), because retrying it locally can only fail
    /// again and a thousand of them would be a thousand pointless requests.
    nonisolated static let deferredFetchReason = "deferred-until-wifi-and-power"

    /// Whether THIS pass is allowed to pull pixels from the user's iCloud.
    ///
    /// False for every first pass, always. The first feed is built from what
    /// is already on the phone; see `DeferredFetchGate` for the price this
    /// avoids and `Tools/loop/work/run-0806/recon/local-first-price.md` for
    /// the price it pays.
    @ObservationIgnored private var indexingAllowsNetworkFetch = false
    @ObservationIgnored private let vision = VisionAdapter()
    @ObservationIgnored private let exporter = ExportService()
    @ObservationIgnored private let persistence = AppPersistence.shared
    @ObservationIgnored private var musicLibrary: MusicLibrary?
    /// THE INVALIDATION FOR `posts`, in one line and in the only place that
    /// cannot be forgotten.
    ///
    /// Everything `posts` derives from lives in here, and a whitelist of the
    /// fourteen sites that write to it would be a stale feed one missed edit
    /// later — the sentence bank writes into it from the describe worker
    /// without publishing, and a whitelist would miss that. A `didSet` that
    /// never touches
    /// `oldValue` is modified in place (SE-0268), so nested writes —
    /// `persisted.signals[id] = …` in the scoring loop, a caption written into
    /// one post — cost this assignment and no copy. Measured before it was
    /// relied on.
    @ObservationIgnored private var persisted = PersistedReplayState() {
        didSet { cachedPosts = nil }
    }
    @ObservationIgnored private var started = false
    /// Whether `persisted` has been read off disk. Separate from `started`
    /// because a background pass loads state without starting the UI.
    @ObservationIgnored private var stateLoaded = false
    @ObservationIgnored private var pendingIndexReason: IndexReason?
    /// A pass whose task EXISTS but has not entered `indexLibrary` yet — the
    /// window `isIndexing` cannot see, and the one two launches in the same
    /// turn both fall into. See `PassLaunchGate`.
    @ObservationIgnored private var passLaunchInFlight: IndexReason?
    /// What the pass that is running was asked for, and whether it has looked
    /// at the library yet. Together they answer "is this launch a request the
    /// running pass is already serving?" — see `PassLaunchGate`.
    @ObservationIgnored private var passRunningReason: IndexReason?
    @ObservationIgnored private var passHasReadTheLibrary = false
    /// See `LibraryChangeCoalescer` for where 20 and 90 come from.
    @ObservationIgnored private var libraryChangeCoalescer =
        LibraryChangeCoalescer(quietWindow: 20, maxDefer: 90)
    /// The one armed timer for the current burst of library changes. Exactly
    /// one exists at a time — every arrival cancels and re-arms it.
    @ObservationIgnored private var libraryChangeTask: Task<Void, Never>?
    @ObservationIgnored private var inspectorTapCount = 0
    @ObservationIgnored private var latestPipelineOutput: ReplayPipelineOutput?
    /// O(1) lookups for per-render asset metadata. `assetRecord(for:)` was a
    /// linear scan over the whole library, called several times per visible
    /// post per body evaluation.
    @ObservationIgnored private var assetsByStableID: [String: AssetRecord] = [:]
    /// True once the user has been let into the feed. From that point the
    /// visible queue is append-only: reruns may add posts and hard exclusions
    /// may remove them, but provisional wholesale rebuilds stop.
    @ObservationIgnored private var hasStableFirstFeed = false
    /// THE NEXT PASS IS THIS PASS, CONTINUED — set only by the reveal
    /// demotion (`indexing.demoteAfterReveal`) and consumed by the pass it
    /// launches. A `Task`'s priority cannot be lowered once it exists, so the
    /// only way to hand the phone back to a reader who has just been let into
    /// the feed is to end the `.userInitiated` pass at a commit boundary and
    /// re-enter `launchIndex` with `phase == .ready`, which picks `.utility`.
    /// The relaunched pass must not behave like a NEW pass in the one place
    /// that would show: see the `phase` guard in `indexLibrary`.
    @ObservationIgnored private var passDemotionRelaunch = false
    @ObservationIgnored private var pendingSaveTask: Task<Void, Never>?
    /// The running indexing pass, retained so Start Over can cancel it and
    /// WAIT for it to unwind before wiping state — a fire-and-forget pass
    /// kept mutating (and re-saving) the freshly wiped state.
    @ObservationIgnored private var indexTask: Task<Void, Never>?
    /// P5 sidecar cache: full-fidelity feature prints keyed by assetID. Kept
    /// out of the observable JSON state; the pipeline substitutes these over
    /// the compact 64-d vectors wherever they exist.
    @ObservationIgnored private var fullEmbeddings: [String: [Float]] = [:]
    /// Whether the embedding sidecar FILE was there when this process read it.
    /// The one fact that tells a v4 migration from a read that failed — see
    /// `ScanStateGuard.embeddingRescoreIsMigration`.
    @ObservationIgnored private var embeddingSidecarExists = false
    /// True once the current pass has attempted Vision on every planned
    /// asset, letting Core's streaming-readiness gate stand down so
    /// permanently unscorable media stops holding real stories back.
    @ObservationIgnored private var visionPassAttemptedAll = false
    /// The pinned calibration sample (see CalibrationPopulation): chosen
    /// once per pass from the full metadata, scored ahead of everything via
    /// the plan's frontload, and frozen for every rerun including the final
    /// one — so no statistical threshold can drift between assemblies.
    @ObservationIgnored private var calibrationSampleIDs: [String] = []
    /// The sample members the plan actually schedules (metadata-prefiltered
    /// members never score and must not hold calibration readiness hostage).
    @ObservationIgnored private var calibrationPlannedIDs: Set<String> = []
    /// How many assets this pass set out to score, for honest fractions.
    @ObservationIgnored private var passPlannedCount = 0
    /// The moments this pass set out to score, for the reveal's completeness
    /// term. Built once, from the same plan that fixes the scoring order —
    /// the plan does not change mid-pass, so neither does this, and each
    /// rerun's check is set arithmetic over it (see `RevealMomentCensus`).
    /// `nil` before the pass reaches its plan, which is the state where the
    /// term stands down and the window term is doing the waiting anyway.
    @ObservationIgnored private var revealMomentCensus: RevealMomentCensus?
    /// Spec copies of every revealed post, so a late assembly upset can pin
    /// the shown posts in place instead of yanking them.
    @ObservationIgnored private var revealedSpecsByID: [String: PostSpec] = [:]
    /// Whether the feed is on screen. Scheduled and change-driven passes are
    /// only allowed to run while it is not.
    @ObservationIgnored private var isSceneActive = true

    /// The last moment the reader turned a page. Describer inference defers
    /// while this is fresh: GPU inference racing a live scroll is the recipe
    /// in all three MLX crash logs pulled off the owner's phone (0807–0808),
    /// and captions tolerate lateness by design.
    @ObservationIgnored private var lastReaderTurnAt = Date.distantPast
    /// The moment the reader last ran out of feed — settled on the loading
    /// card, or turned to within a few posts of the tail. The one moment the
    /// system most needs urgency is the one settle() used to throw away: the
    /// full-roll trace shows him parked on the spinner while the next rerun
    /// sat 19 minutes out. Read by the scoring loop's rerun scheduler.
    @ObservationIgnored private var readerStarvedAt = Date.distantPast
    @ObservationIgnored private var lastRerunStartedAt = Date.distantPast

    // `persisted` stays ignored so thousands of per-asset Vision writes do not
    // invalidate SwiftUI. View-facing projections explicitly read this token,
    // which is advanced only when a coherent state is ready to publish.
    private var persistedStateRevision: UInt64 = 0
    private(set) var stageTimings: [StageTiming] = []
    private(set) var stageTotals: [StageTotal] = []

    /// True exactly while the pre-reveal finishing stage runs — the stretch
    /// between "the bar finished" and the feed, which used to pass in
    /// silence ("it just gave me no clues"). The loading screen turns its
    /// phase word bright and runs the light along the horizon.
    ///
    /// It was named for the captions it used to write. The stage now banks
    /// the opening's evidence and rebuilds the feed on it; the words were
    /// decided when the posts were.
    private(set) var openingIsFinishing = false

    /// Readiness of the downloadable vision model, surfaced in Settings.
    ///
    /// The download is never automatic. It is over a gigabyte, and starting it
    /// silently on someone's cellular connection to improve caption wording is
    /// not a trade the app gets to make on their behalf.
    private(set) var visionModelState: ModelStore.State = .absent

    /// How many frames this session has bought a sentence for. The three
    /// counters beside it — upgraded, kept-template, rejected — measured a
    /// writer that no longer exists.
    private(set) var captionsDescribed = 0

    /// True when the weights ship in the app, so Settings offers no download
    /// and no delete — there is nothing for the user to manage.
    private(set) var visionModelIsBundled = false

    /// True when this build shipped an EMPTY weights folder.
    ///
    /// The app behaves exactly as it does with no bundle at all (it offers the
    /// download), and this is here so the *reason* is legible on the device:
    /// the build was made without `Tools/loop/fetch-weights.sh`.
    private(set) var visionModelBundleIncomplete = false

    /// Why the describer is not speaking, when it is not.
    ///
    /// `visionModelState` answers "are the weights on disk", which for eleven
    /// days was read as "will the model produce words". On an install whose
    /// bundle is truncated or short a shard those two answers disagree
    /// permanently: the state says `.ready`, every load throws, and nothing in
    /// the app knows. See `DescriberAvailability`.
    private(set) var describerAvailability: DescriberAvailability = .noWeights

    /// True when a snapshot could not be written for want of room.
    ///
    /// The state this app has never been able to name. A full disk turned
    /// every `try? await persistence.save(…)` into a silent loss of the entire
    /// scoring checkpoint — the pass carrying on as though it had landed, the
    /// next launch re-scanning the library from the last write that worked,
    /// for ever. Cleared by the first save that succeeds, because room comes
    /// back. See `savePersisted`.
    private(set) var storageIsFull = false

    // MARK: - the describe queue

    /// THE ONE SCHEDULER'S APP-SIDE STATE.
    ///
    /// Eight independent describe schedulers lived in this file — the loading
    /// screen's showcase, the storefront bloom, the opening afterglow, the
    /// reader-ahead window, the finishing walk, the opening-caption phase,
    /// the enhancement sweep, and the background window's lap arming — with
    /// three disagreeing re-arm ladders, two thermal vocabularies, and five
    /// weight-eviction sites. The 0819 live trace convicted the shape whole:
    /// thermal NOMINAL at scan start with two successful ~6 s describes,
    /// thermal SERIOUS at scan end with 0 of 12 opening captions written.
    /// The cool window existed at the start of the scan and every scheduler
    /// was aimed at the end of it.
    ///
    /// What replaced them: ONE worker (`runDescribeWorker`), single-flight,
    /// kicked from every place that used to arm a scheduler of its own. Its
    /// order is `DescribeScheduler.plan` (likely-to-be-seen first), its
    /// admission is `DescribeAdmission` (one thermal+memory vocabulary), its
    /// waits are the cancellation-honest `FinishingCoolLoop` core, its
    /// budgets are counted in LOOKS, and it is the only owner of the model's
    /// residency. Sentences it banks persist per asset with a version stamp
    /// (`DescribeBank`) and are never bought twice.
    @ObservationIgnored private var describeWorkerTask: Task<Void, Never>?
    /// A kick is owed. Consumed by the worker's loop; set by every kick, so
    /// a kick during a drain buys exactly one more drain, never a stack.
    @ObservationIgnored private var describeWorkPending = false
    /// The newest assembly, for caption inputs. Newest-wins, exactly as the
    /// retired enhancement sweep held it.
    @ObservationIgnored private var pendingDescribeAssembly: ReplayPipelineOutput?
    /// True while a drain is executing looks. `scoringWidth()` narrows the
    /// scan to two lanes on it — the same structural narrowing the storefront
    /// bloom's arm flag bought, now owned by the only thing that can load
    /// weights.
    @ObservationIgnored private var describerHoldsHardware = false
    /// The residency mirror: whether the last drain left the weights warm.
    /// Handed to the engine so its load accounting matches `ModelResidency`
    /// — a bite that kept the weights is not billed a second load by the
    /// bite after it. Cleared wherever something outside the queue evicts.
    @ObservationIgnored private var describeWeightsResident = false

    /// FRONT-LOADING'S BITE, in looks. During the scan the worker banks
    /// opening sentences in whatever cool minutes the scan has — his trace
    /// shows the coolest minutes are the FIRST ones — but it yields to
    /// scoring: one bite per kick, kicked every 64 scored assets, so the
    /// model spends at most ~2 looks (~12-18 s of GPU) per commit window and
    /// the lanes narrow only for that stretch. The 0812 bar is the law here:
    /// scan throughput and the loading screen must not degrade.
    nonisolated private static let scanBiteLooks = 2
    /// A post-reveal drain's budget per arming. Work-denominated: enough to
    /// walk a whole feed's words and evidence once, cheap to re-arm.
    nonisolated private static let drainLookBudget = 400
    // MARK: - the two reveal blooms

    /// WHETHER THE PHONE WILL ACCEPT AN INFERENCE RIGHT NOW — as one seam.
    ///
    /// The RULE lives in Core (`DescribeAdmission`, one thermal+memory
    /// vocabulary); `FastVLMSceneDescriber.admitsInferenceNow()` is the
    /// reading of this process's own thermal state and jetsam headroom. The
    /// App asks through a closure so the queue's sequencing can be driven
    /// against a scripted phone — no test can make a Mac run hot, and the
    /// 0816 defect was entirely about what this app does when the answer is
    /// NO.
    @ObservationIgnored
    var inferenceAdmission: () -> Bool = {
        FastVLMSceneDescriber.admitsInferenceNow()
    }

    /// The same seam, keeping the reason. A refusal is not one event: heat
    /// leaves on its own and is worth waiting out, and a memory floor is
    /// cleared by giving memory back — which the queue has already done by the
    /// time it cools. Spending a thermal back-off on a memory refusal is four
    /// minutes of a cool phone doing nothing, which is what the 0821 trace
    /// caught it doing.
    @ObservationIgnored
    var inferenceRefusal: () -> DescribeRefusal? = {
        FastVLMSceneDescriber.inferenceRefusalNow()
    }

    /// The loading bar's denominator for this pass. See `FirstPassRevealHold`.
    @ObservationIgnored private var revealBarDenominator = 1

    /// The last whole percent actually published to the loading screen.
    /// `@ObservationIgnored` on purpose: it exists to SUPPRESS observation, so
    /// it must not itself be observed. -1 so the first commit always publishes.
    @ObservationIgnored private var lastPublishedProgressStep = -1

    func refreshVisionModelState() async {
        visionModelIsBundled = await SceneDescriptionService.shared.isBundled()
        visionModelBundleIncomplete = await SceneDescriptionService.shared
            .hasIncompleteBundle()
        visionModelState = await SceneDescriptionService.shared.state()
        // The second question, which used to be assumed from the first: not
        // "are the weights there" but "will asking produce anything". They
        // disagree for the whole life of an install whose bundle will not
        // load, and the disagreement was invisible.
        let availability = await SceneDescriptionService.shared.availability()
        if availability != describerAvailability {
            describerAvailability = availability
            if case .weightsWillNotLoad(let reason) = availability {
                await FirstOpenTrace.shared.mark(
                    "describer.degraded",
                    text: ["reason": reason]
                )
            }
        }
    }

    /// True once this launch has already tried, so a rebuild does not kick off
    /// a second attempt while the first is still running.
    private var didStartVisionModelDownload = false

    /// Starts the download by itself, once, as early as the app can honestly
    /// start it.
    ///
    /// Automatic because a caption model the user has to go and find in
    /// Settings is one most people will never turn on, and the feature is only
    /// worth having if it is simply how the app behaves. Kept honest by the
    /// transfer being Wi-Fi only and deletable — see `ModelStore`.
    ///
    /// IT USED TO BE CALLED AFTER THE PASS THAT NEEDED IT. One call site, at
    /// the very end of `indexLibrary`, with the comment "not at launch — the
    /// index is the thing the user is waiting on". Reasonable, and fatal: the
    /// describer is consumed by `describeSilentPosts`, which runs BEFORE that
    /// line, so the first feed could never carry a description. On the owner's
    /// phone on 2026-08-06 the pass finished at 17:55 and the weights landed
    /// at 18:07 — twelve minutes into an empty room, and nothing was waiting
    /// for them.
    ///
    /// So it is armed at the top of the pass instead, and on every launch that
    /// skips the pass. The bandwidth argument survives intact: indexing reads
    /// the local photo library, the transfer refuses cellular and expensive
    /// networks (`ModelStore`), and on a first index measured in tens of
    /// minutes a Wi-Fi transfer finishes long before the pass does. With the
    /// weights bundled this is a no-op — it resolves `.ready` and returns —
    /// and it must stay correct for the build that ships without them.
    func startVisionModelDownloadIfNeeded() {
        guard !didStartVisionModelDownload else { return }
        didStartVisionModelDownload = true
        Task { [weak self] in
            guard let self else { return }
            await self.refreshVisionModelState()
            guard case .absent = self.visionModelState else { return }
            self.downloadVisionModel()
        }
    }

    /// Hands the weights back the moment the system says it is short.
    ///
    /// The load-time headroom check stops us starting when memory is already
    /// tight; this covers the other direction, where something else on the
    /// device becomes hungry while the model is resident.
    func releaseVisionModelUnderPressure() {
        // The queue's residency mirror goes cold with the weights, or its
        // next drain would skip the load it is about to cause.
        describeWeightsResident = false
        Task { await SceneDescriptionService.shared.releaseMemory() }
    }

    func downloadVisionModel() {
        Task { [weak self] in
            guard let self else { return }
            self.visionModelState = .downloading(fractionCompleted: 0)
            do {
                try await SceneDescriptionService.shared.prepare { fraction in
                    Task { @MainActor [weak self] in
                        self?.visionModelState = .downloading(fractionCompleted: fraction)
                    }
                }
            } catch {
                // `prepare` already recorded the failure; re-read rather than
                // inventing a state here so Settings and the store agree.
            }
            await self.refreshVisionModelState()
            // THE MODEL ARRIVING IS AN EVENT. This used to end here: the
            // weights landed and the app did not notice, so a feed captioned
            // blind stayed captioned blind until something else happened to
            // run a whole pipeline pass. Now the arrival re-arms the one
            // worker that describes and re-captions, and it costs nothing on
            // the far more common path where the download failed or the
            // feed is already finished — the worker walks the queue, finds
            // every post stamped finished, and stops.
            if case .ready = self.visionModelState {
                self.kickDescribeWorker()
            }
        }
    }

    func deleteVisionModel() {
        Task { [weak self] in
            guard let self else { return }
            try? await SceneDescriptionService.shared.deleteDownloadedModel()
            await self.refreshVisionModelState()
        }
    }

    init(photoLibrary: PhotoLibraryAdapter) {
        self.photoLibrary = photoLibrary
        playback = PlaybackController(photoLibrary: photoLibrary)
        // READ ONCE, AT THE TOP OF THE PROCESS, and never again. Both values
        // are rewritten while the app runs — the resume target on every
        // reader-driven settle, the stamp on every trip to the home screen —
        // so asking for them when the feed happens to appear would answer a
        // question about this session instead of the one that matters: what
        // was true at the moment the process started.
        launchResumePostID = UserDefaults.standard
            .string(forKey: Self.resumePostIDDefaultsKey)
        let stamp = UserDefaults.standard
            .double(forKey: Self.lastActiveAtDefaultsKey)
        launchLastActiveAt = stamp > 0
            ? Date(timeIntervalSince1970: stamp)
            : nil
    }

    /// Written by `FeedView` through `@AppStorage`; read here, once, at launch.
    static let resumePostIDDefaultsKey = "replay.resumePostID"
    /// When the app last left the foreground. See `FeedOpenPolicy`.
    static let lastActiveAtDefaultsKey = "replay.lastActiveAt"

    @ObservationIgnored private let launchResumePostID: String?
    @ObservationIgnored private let launchLastActiveAt: Date?

    /// Where the feed opens on THIS launch, decided against the clock as it
    /// stood when the process started. See `FeedOpenPolicy`.
    func launchOpening(in postIDs: [String]) -> FeedOpenPolicy.Opening {
        FeedOpenPolicy.opening(
            resumePostID: launchResumePostID,
            resumePostIsInQueue: launchResumePostID
                .map(postIDs.contains) ?? false,
            lastActiveAt: launchLastActiveAt,
            now: Date(),
            opensAtTheTop: !RuleSwitches.isDisabled("feed.opensAtTheTop"),
            configuration: Self.pipelineConfiguration
        )
    }

    /// WHERE THE READER ACTUALLY LANDED, in the trace.
    ///
    /// The scroll defects were reported against a trace that could not see the
    /// feed at all: not one offset, anchor, epoch or retirement event exists in
    /// it, so "it opened somewhere I did not leave it" and "it opened at the
    /// top and that is correct" are the same silence. One line per open, with
    /// the page's own id, closes that.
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

    /// The published prefix, held rather than rebuilt.
    ///
    /// `posts` IS NOT A STORED ARRAY and never was: every read ran
    /// `publishedDepth` and then copied that prefix out of the queue. One
    /// `FeedView` body pass asks for it several times over (the pager, the
    /// pinned chrome resolving the visible post, `onAppear`), `didShowPost`
    /// asks twice more per page turn, and the body runs on every page turn
    /// whether or not anything was republished. Nothing can mutate the model
    /// between two reads inside one turn of the main actor, so the second read
    /// is arithmetic and an allocation for an answer already in hand.
    ///
    /// Everything the answer depends on is either inside `persisted` — whose
    /// `didSet` drops this — or one of the two pass counters below, which are
    /// in the key.
    @ObservationIgnored private var cachedPosts: [PostSpec]?
    @ObservationIgnored private var cachedPostsKey: PostsCacheKey?

    private struct PostsCacheKey: Equatable {
        let plannedAssetCount: Int
        let visionPassComplete: Bool
    }

    /// A second consequence, and the one the pager reads: two reads that were
    /// not separated by a mutation return the SAME array — the same buffer, not
    /// merely an equal one. `Array.==` is O(1) on identical buffers, which is
    /// what lets `applySnapshot` ask "did anything change?" without walking the
    /// whole feed field by field.
    var posts: [PostSpec] {
        _ = persistedStateRevision
        let key = PostsCacheKey(
            plannedAssetCount: revealPlannedAssetCount,
            visionPassComplete: revealVisionPassComplete
        )
        if let cachedPosts, cachedPostsKey == key { return cachedPosts }
        let computed = computedPosts
        cachedPosts = computed
        cachedPostsKey = key
        return computed
    }

    private var computedPosts: [PostSpec] {
        // Mid-first-pass the feed shows its FULL current depth once the gate
        // has opened. Only the part the reader has actually reached is
        // locked (StreamingRevealPolicy); everything past it is free to be
        // reranked by later assemblies, which nobody can perceive because
        // nobody has looked at it yet. Before the gate opens there is no
        // feed — the loading screen is up.
        if persisted.checkpoint.lastCompletedAt == nil,
           persisted.feedState.streamingReveal?.isOpen != true {
            return []
        }
        // ...and it shows only as much of that depth as the index has earned.
        // The gate now opens on a bounded window of assets instead of a
        // fraction of the whole roll, so it opens while a large library is
        // still mostly unscored; publishing the assembly's full depth there
        // would let a reader who swipes to the tail freeze a whole feed built
        // off a quarter of their photographs. The withheld posts are not lost,
        // they are still being made — the feed's footer says exactly that.
        //
        // `visionPassComplete` is what stops this being a trap: once the pass
        // has attempted every asset the cap lifts whether or not the scored
        // count ever reached its fraction, which it cannot for a reader whose
        // originals are stuck in iCloud.
        return Array(persisted.feedState.queue.prefix(
            StreamingRevealPolicy.publishedDepth(
                assembledCount: persisted.feedState.queue.count,
                scoredAssetCount: persisted.checkpoint.scoredAssetIDs.count,
                plannedAssetCount: revealPlannedAssetCount,
                visionPassComplete: revealVisionPassComplete,
                seenDepth: persisted.feedState.streamingReveal?.seenDepth ?? 0,
                configuration: Self.pipelineConfiguration
            )
        ))
    }

    /// How many assets this pass set out to score.
    ///
    /// `passPlannedCount` is in-memory state that only `runIndexing` fills in,
    /// so it is ZERO for the first seconds after a relaunch — and a relaunch
    /// in the middle of a streamed first pass lands the reader straight back
    /// in an already-open feed. Falling back to the library's own size keeps
    /// the published-depth cap switched on across that window; without it the
    /// whole assembly is publishable for exactly as long as it takes the pass
    /// to restart, which is the one moment a reader is holding the phone.
    private var revealPlannedAssetCount: Int {
        passPlannedCount > 0 ? passPlannedCount : persisted.assets.count
    }

    /// The published-depth cap's escape hatch, and deliberately the SAME
    /// expression `apply()` already uses for `evidenceFraction`: the pass has
    /// attempted everything, or a complete pass exists on disk.
    ///
    /// It says "no more evidence is coming", not "every asset succeeded" —
    /// which is the distinction the cap's own release condition gets wrong,
    /// because deferred and corrupt assets never enter `scoredAssetIDs`.
    private var revealVisionPassComplete: Bool {
        visionPassAttemptedAll || persisted.checkpoint.lastCompletedAt != nil
    }

    /// True once a complete pass exists — the feed footer distinguishes
    /// "more stories on the way" from "you're all caught up" with this.
    ///
    /// Deliberately NOT `&& deferredAssetCount == 0`. Deferred assets do mean
    /// more stories are coming, but they arrive on a charger over Wi-Fi and
    /// may be days away; the "still building" tail shows a spinner, and a
    /// spinner that can run for days is a worse lie than the one it fixes.
    var firstPassComplete: Bool {
        _ = persistedStateRevision
        return persisted.checkpoint.lastCompletedAt != nil
    }

    /// Assets whose pixels are in iCloud, waiting for a Wi-Fi + charger pass.
    var deferredAssetCount: Int {
        _ = persistedStateRevision
        return persisted.ioFailureReasons.reduce(into: 0) {
            if $1.value == Self.deferredFetchReason { $0 += 1 }
        }
    }

    /// Whether the background scheduler should be asking for network
    /// connectivity. Read by `BackgroundIndexing` on every foreground.
    var hasDeferredFetchWork: Bool {
        persisted.ioFailureReasons.contains { $0.value == Self.deferredFetchReason }
    }

    /// THE LIBRARY IS KNOWN INCOMPLETE, so the assembly past the reader's
    /// lock is still a draft.
    ///
    /// This is the hinge of the whole local-first change, and it is the part
    /// the price report did not reach. Its mitigation — lookahead 0 so the
    /// opening is not frozen at open — is necessary and is NOT sufficient:
    /// once `lastCompletedAt` is set, `apply(_:)` kept the visible queue
    /// verbatim and every later pass could only APPEND to it
    /// (`StreamingRankingPolicy.rankingBase(isProvisionalIndex: false)`
    /// returns the state untouched). A deferred pass that can only append
    /// cannot rewrite an opening built from three quarters of the roll, so
    /// lookahead 0 alone would have bought nothing at all.
    ///
    /// So a pass that finished with assets still deferred completes the
    /// PASS without finalising the FEED: the reader gets a feed now, their
    /// read prefix is locked as always, and the pass that brings the missing
    /// quarter home is free to rebuild everything they have not reached.
    /// Once nothing is deferred this is false and every behaviour below is
    /// exactly what shipped before.
    ///
    /// AND IT HAS A DEADLINE. `deferredAssetCount > 0` alone is not a
    /// condition that necessarily ends: the queue is released only by a pass
    /// `DeferredFetchGate` has cleared, so a phone on a metered plan that is
    /// never plugged in on Wi-Fi holds it open for the life of the install —
    /// permanent lookahead 0 with no settled margin ahead of the thumb, and a
    /// wholesale rebuild of everything past the lock on every index pass, i.e.
    /// a different feed every launch, forever. `deferredDraftIsLive` is what
    /// stops "waiting" from turning into "never".
    private var feedIsProvisional: Bool {
        persisted.checkpoint.lastCompletedAt == nil
            || (deferredAssetCount > 0 && deferredDraftIsLive)
    }

    /// The checkpoint's view of the draft, in the shape the policy speaks.
    private var deferredDraftState: DeferredDraftPolicy.State {
        DeferredDraftPolicy.State(
            startedAt: persisted.checkpoint.deferredDraftStartedAt,
            assetCount: persisted.checkpoint.deferredDraftAssetCount
        )
    }

    /// Whether the deferred heal is still plausibly on its way — the rule
    /// lives in `DeferredDraftPolicy`, where it can be tested.
    private var deferredDraftIsLive: Bool {
        DeferredDraftPolicy.isLive(
            deferredDraftState,
            now: .now,
            configuration: Self.pipelineConfiguration
        )
    }

    /// Stamps the deferred draft's clock. Called at the end of every completed
    /// pass, which is the only place `deferredAssetCount` can have changed.
    private func noteDeferredDraftProgress() {
        let next = DeferredDraftPolicy.advance(
            deferredDraftState,
            deferredAssetCount: deferredAssetCount,
            now: .now,
            configuration: Self.pipelineConfiguration
        )
        persisted.checkpoint.deferredDraftStartedAt = next.startedAt
        persisted.checkpoint.deferredDraftAssetCount = next.assetCount
    }

    /// The empty feed that means "your photos are in iCloud", not "you have
    /// no photos". A phone in the first hours after a restore has no local
    /// renditions at all, and a local-only pass there produces zero posts;
    /// showing the ordinary "no stories yet" card would be a lie.
    var emptyFeedIsAwaitingDownload: Bool {
        _ = persistedStateRevision
        return posts.isEmpty && deferredAssetCount > 0
    }

    /// The full assembled queue, for the LOADING SCREEN only. Mid-first-pass
    /// `posts` is the revealed prefix — empty until the gate opens — but the
    /// showcase and the story counter should show the feed FORMING, which is
    /// the whole point of that screen.
    var formingPosts: [PostSpec] {
        _ = persistedStateRevision
        return persisted.feedState.queue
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

    /// The streamed reveal's own state, for the Debug Inspector. The
    /// invariant it enforces — nothing you have looked at ever moves — was
    /// only ever readable in a simulator; on the phone it was invisible.
    var streamingRevealState: StreamingRevealState? {
        _ = persistedStateRevision
        return persisted.feedState.streamingReveal
    }

    /// How many assets must be scored before the feed opens, for THIS pass.
    /// A count, not a fraction: the gate is a bounded window now, so that the
    /// wait stops growing with the camera roll. Core owns the arithmetic.
    ///
    /// Reports the gate's WHOLE eligibility point, not the window alone. The
    /// window is one of three terms and since the completeness bar it is
    /// routinely not the binding one — an inspector showing 1,200 beside a
    /// feed that opens at 3,700 would be describing a gate that does not
    /// exist.
    var revealTargetAssetCount: Int {
        _ = persistedStateRevision
        return StreamingRevealPolicy.revealEligibilityTarget(
            plannedAssetCount: revealPlannedAssetCount,
            calibrationPlannedCount: calibrationPlannedIDs.count,
            configuration: Self.pipelineConfiguration,
            momentCensus: revealMomentCensus
        )
    }

    /// How many posts of the current assembly are published to the reader.
    /// Equal to the queue's own depth once the pass completes.
    var publishedPostDepth: Int {
        _ = persistedStateRevision
        return posts.count
    }

    var versionDescription: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    /// Reads the index off disk. Split out of `start()` because a background
    /// pass can now genuinely be the first thing that runs in a process — the
    /// scheduling deadlock that made `BGProcessingTask` unreachable is fixed
    /// — and `indexLibrary` on an unloaded `persisted` would reconcile the
    /// whole library against an empty checkpoint and re-score every asset,
    /// then save that over the real index.
    ///
    /// Idempotent, and does not touch `phase`, permissions, or the pass
    /// scheduler; `start()` still owns all of that.
    private func loadPersistedStateIfNeeded() async throws {
        guard !stateLoaded else { return }
        persisted = try await persistence.load()
        let sidecar = await persistence.loadEmbeddings()
        fullEmbeddings = sidecar.vectors
        embeddingSidecarExists = sidecar.fileExists
        rebuildAssetIndex()
        restampCaptionsAsTimeAndPlace()
        stateLoaded = true
    }

    /// EVERY QUEUED POST'S WORDS, RE-DERIVED FROM ITS OWN FACT SHEET.
    ///
    /// The 0821 ruling retired model and template captions: a caption is a
    /// place name and a date rung, and every post carries the sheet those are
    /// derived from (`PostSpec.captionInputs`, persisted since 0814). So a
    /// queue already on a phone does not need a pipeline pass to speak the new
    /// law — it needs one walk, no describer, no model, no pixels, and it is
    /// finished before the loading screen draws.
    ///
    /// It matters that it happens at all. The epoch bump retires the queue on
    /// the next full pass, but the reader meets the OLD queue first: the feed
    /// opens on the persisted posts while the pass runs behind them, and
    /// without this his opening screenfuls would read "the baby, seen here"
    /// for another half hour. The opening experience is a first-class target
    /// ("we can not show a bad initial feed"), and the words are the cheapest
    /// part of it to fix.
    ///
    /// Modelled on `reopenDeadFamilyCaptions`, which it replaces whole — that
    /// pass hunted the fingerprints of four dead sentence families so the
    /// writer could have another go at them, and every sentence it was hunting
    /// is now gone by construction. Same one-shot stamp so it runs once per
    /// version rather than on every launch forever.
    ///
    /// `captionNamesNothing` is deliberately rewritten too. It is a ranking
    /// input, and leaving a stale one beside fresh words would mean the
    /// opening guard reasoning about a headline nobody has.
    private func restampCaptionsAsTimeAndPlace() {
        let restampVersion = 1
        guard persisted.checkpoint.timePlaceRestampVersion != restampVersion
        else { return }
        persisted.checkpoint.timePlaceRestampVersion = restampVersion
        var restamped = 0
        for index in persisted.feedState.queue.indices {
            // A post minted before `captionInputs` existed has no sheet to
            // read. It keeps the words it has until the epoch retires it,
            // which is the honest answer — inventing a date from the spec
            // alone would be a second derivation of a fact that already has
            // one home.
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

    /// Prepares the model for a `BGProcessingTask` pass in a process the user
    /// may never have looked at. Returns false when this window must be
    /// skipped rather than risk indexing against state that was never read.
    func prepareForBackgroundPass() async -> Bool {
        do {
            try await loadPersistedStateIfNeeded()
        } catch {
            return false
        }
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
        // A `BGProcessingTask` runs by definition while the app is not in
        // front of anybody. Without this the "nothing recomputes while the
        // user is looking at the feed" guard reads the launch default of
        // `true` and defers the pass to a next launch that will do the same.
        isSceneActive = false
        // Nothing to catch up on unless the user has already been shown a feed:
        // a first index belongs in front of them, where the loading screen
        // explains it.
        //
        // "Already been shown a feed" is the real intent, and it is not the
        // same as "a pass completed". A roll large enough to be interrupted
        // never completes a pass, so this refused every background window on
        // exactly the phones with the most work left — his had scored 1,768 of
        // 5,040 and had never finished once. Once the reveal has opened, the
        // loading screen is no longer explaining anything, and the rest of the
        // roll is work that should stop being the user's wait.
        //
        // THEN THE HOLD MADE THAT WIDENING INTO THE ORIGINAL BUG AGAIN. The
        // reveal cannot open during a first pass any more, so an interrupted
        // first pass fails both clauses by construction and is refused for
        // ever — the exact phone this file was written for. The third clause
        // is what the other two were always reaching for, and it is derived
        // rather than picked: a pass that has scored past the reveal's own
        // eligibility target is no longer a cold start being explained by a
        // loading screen. See `BackgroundPassPolicy.admitsWindow`.
        guard BackgroundPassPolicy.admitsWindow(
            firstPassComplete: persisted.checkpoint.lastCompletedAt != nil,
            revealIsOpen: persisted.feedState.streamingReveal?.isOpen == true,
            scoredAssetCount: persisted.checkpoint.scoredAssetIDs.count,
            // Asked of the LAST KNOWN library, because this process may never
            // have touched PhotoKit: the plan the pass was drawn against is
            // the assets the snapshot carries, and a cold process that has
            // never held a library answers 0, which refuses by arithmetic.
            revealEligibilityTarget: StreamingRevealPolicy.revealEligibilityTarget(
                plannedAssetCount: persisted.assets.count,
                calibrationPlannedCount: 0,
                configuration: Self.pipelineConfiguration
            )
        ) else { return false }
        if !persisted.feedState.queue.isEmpty { hasStableFirstFeed = true }
        return true
    }

    // MARK: - the background window

    /// TRUE WHILE A GRANTED `BGProcessingTask` WINDOW IS OURS TO SPEND.
    ///
    /// This flag is the difference between a describer sweep that happens and
    /// one that has never happened. `prepareForBackgroundPass` sets
    /// `isSceneActive = false` — correctly, because a background pass runs
    /// while nobody is looking — and the describe worker refuses to hand a
    /// photograph to the model unless the scene is active, because the GPU
    /// is not ours to hold in an app the system is suspending. Both rules are
    /// right, and together they made the sweep unreachable from the only pass
    /// that ever gets to run to the end.
    ///
    /// A background window is the one state where both hold at once: nobody is
    /// looking, AND the system has explicitly granted us the phone. So the
    /// describer gate asks `mayDescribeOffScreen` rather than `isSceneActive`,
    /// and this flag is also the BRAKE — dropping it makes the enhancement
    /// worker's next post return immediately, which is how expiry and thermal
    /// stops unwind a sweep in someone else's loop without cancelling it.
    @ObservationIgnored private var backgroundWindowIsOpen = false

    /// Whether the describer may look at a photograph right now: the reader is
    /// in front of the app, or the system has granted us a window.
    var mayDescribeOffScreen: Bool { isSceneActive || backgroundWindowIsOpen }

    func beginBackgroundWindow() {
        backgroundWindowIsOpen = true
    }

    /// Closes the window AND applies the brake. Idempotent.
    func closeBackgroundWindow() {
        backgroundWindowIsOpen = false
    }

    /// Assets the checkpoint has never scored. Conservative by construction —
    /// the library fetch is the only place the real plan is known, and asking
    /// PhotoKit for it is exactly the cost a `.sweep`-only window exists to
    /// avoid paying.
    var unscoredAssetCount: Int {
        max(0, persisted.assets.count - persisted.checkpoint.scoredAssetIDs.count)
    }

    /// Posts still holding a frame the describer has never looked at.
    ///
    /// THIS USED TO COUNT UNBLOOMED CAPTIONS — posts whose words were written
    /// by something that had not seen the photograph — and it was the unit the
    /// whole background window is denominated in. The words no longer wait on
    /// anything, so the sweep's remaining job is the EVIDENCE: a sentence per
    /// frame, which the editor's twin and outlier arms and the junk walls
    /// read. Same shape of question, and the same schedule answers it.
    ///
    /// Counted over the queue rather than over the whole roll, because the
    /// queue is what the sweep walks and what the reader will actually meet.
    var undescribedPostCount: Int {
        let shapes = SavedContentProvenance.CameraShapes(assets: persisted.assets)
        return persisted.feedState.queue.reduce(into: 0) { count, post in
            if post.orderedAssetIDs.contains(where: {
                assetNeedsBankedSentence($0, shapes: shapes)
            }) { count += 1 }
        }
    }

    /// Everything the schedule and the window dispatcher need. Async only
    /// because describer readiness is an actor read; it never downloads.
    func backgroundWorkState(
        sweepMadeProgressLastWindow: Bool
    ) async -> BackgroundPassPolicy.WorkState {
        BackgroundPassPolicy.WorkState(
            unscoredAssetCount: unscoredAssetCount,
            undescribedPostCount: undescribedPostCount,
            // The INSTALL's answer, not the moment's: `isReady()` carries the
            // thermal-admission arm now (so the caption path stops paying
            // hero fetches a hot phone will refuse), and a schedule asked at
            // a hot moment about a cool night would under-ask. Availability
            // is the question a schedule means.
            describerIsAvailable: await SceneDescriptionService.shared
                .availability() == .available,
            firstPassComplete: persisted.checkpoint.lastCompletedAt != nil,
            hasDeferredLibraryChange: persisted.checkpoint.hasDeferredLibraryChange,
            hasDeferredFetchWork: hasDeferredFetchWork,
            sweepMadeProgressLastWindow: sweepMadeProgressLastWindow
        )
    }

    /// When the last full pass finished, or nil if none ever has. The window
    /// dispatcher compares this across the pass it runs: "scoring completed
    /// inside this window" is a fact about the checkpoint, and asking instead
    /// whether any assets remain unscored gets a phone whose iCloud-evicted
    /// assets never come home permanently wrong.
    var lastPassCompletedAt: Date? {
        persisted.checkpoint.lastCompletedAt
    }

    /// RUNS THE DESCRIBER SWEEP INSIDE A GRANTED WINDOW, AND STAYS IN THE
    /// WINDOW UNTIL IT IS DONE OR TAKEN BACK.
    ///
    /// The bug this replaces is structural, not a typo: `indexLibrary` arms
    /// the enhancement worker as a detached `Task` on its way out and returns.
    /// `BackgroundIndexing` awaited only `indexLibrary`, called
    /// `setTaskCompleted`, and the system suspended the process with the
    /// worker one post in. Every charger night since the sweep existed has
    /// ended that way.
    ///
    /// This is a SUPERVISOR, not a second walker. The enhancement worker keeps
    /// its single-flight loop and its newest-wins queue exactly as it is —
    /// two walkers over one queue is how the same post gets described twice
    /// while the indexer waits for the neural engine. What this adds is the
    /// three things a walker in someone's pocket needs and a foreground one
    /// does not: a checkpoint cadence, a thermal ceiling, and an answer to
    /// "the lap ended and there is still work".
    ///
    /// ## HONEST LIMITS
    ///
    /// It cannot make the window longer. iOS decides that, and on a phone with
    /// a poor background budget the window may be minutes. What it can
    /// guarantee is that a window taken back loses at most one chunk — eight
    /// posts or forty-five seconds — and that the next night resumes rather
    /// than restarts, because every closed stamp is on disk.
    func sweepDescriptionsInBackgroundWindow(
        isExpired: @escaping @Sendable () -> Bool
    ) async -> BackgroundSweepReport {
        let describedAtStart = persisted.feedState.queue.count
            - undescribedPostCount
        func report(_ outcome: BackgroundWindowOutcome, laps: Int) -> BackgroundSweepReport {
            BackgroundSweepReport(
                outcome: outcome,
                described: max(
                    0,
                    (persisted.feedState.queue.count - undescribedPostCount)
                        - describedAtStart
                ),
                remaining: undescribedPostCount,
                laps: laps
            )
        }
        guard backgroundWindowIsOpen else { return report(.cancelled, laps: 0) }

        var controller = BackgroundWindowController(phase: .sweep)
        let openedAt = ContinuousClock.now
        var laps = 0

        while true {
            let completed = max(
                0,
                (persisted.feedState.queue.count - undescribedPostCount)
                    - describedAtStart
            )
            let elapsed = openedAt.duration(to: .now)
            let conditions = BackgroundWindowController.Conditions(
                expired: isExpired(),
                cancelled: Task.isCancelled,
                thermal: ThermalLevel(
                    processInfoRawValue: ProcessInfo.processInfo.thermalState.rawValue
                ),
                elapsedSeconds: Double(elapsed.components.seconds),
                remainingItems: undescribedPostCount,
                completedItems: completed
            )
            switch controller.next(conditions) {
            case .proceed:
                break
            case .checkpointAndProceed:
                // NOT `saveSoon`. The debounce is right for a foreground app
                // that will still be alive in four seconds; a background
                // window can be taken back between the schedule and the fire,
                // and the whole point of a chunk is that it is on disk before
                // the next one starts.
                await checkpointNow()
                await FirstOpenTrace.shared.mark("bg.sweep.checkpoint", [
                    "described": Double(completed),
                    "remaining": Double(undescribedPostCount),
                ])
            case .finish(let outcome):
                // The brake, then the drain. Dropping the flag makes the
                // worker's next post return at the describer gate, so its own
                // loop unwinds in milliseconds and releases the weights on the
                // way out — which is what we want a suspending process to do,
                // and what cancelling the task from outside would skip.
                closeBackgroundWindow()
                await drainDescribeWorker()
                // AND THE WEIGHTS GO BACK BEFORE THE PROCESS DOES.
                //
                // The worker releases them at the bottom of its own loop, but
                // an expiry does not wait for a loop to reach its bottom — and
                // a suspended app holding 3.1 GB is the first thing jetsam
                // reclaims, taking the checkpoint below with it. This is the
                // same precaution `ReplayApp.swift` takes on a real exit, for
                // the same measured reason.
                describeWeightsResident = false
                await SceneDescriptionService.shared.releaseMemory()
                await checkpointNow()
                return report(outcome, laps: laps)
            }

            // THE LAP ENDED AND THERE IS STILL WORK. The worker finishes one
            // walk of the queue and exits rather than spinning — correct for
            // a foreground app, where the next scroll or the next pass re-arms
            // it, and useless in a window where nothing else will.
            if describeWorkerTask == nil {
                guard controller.shouldArmAnotherLap(completedItems: completed)
                else {
                    closeBackgroundWindow()
                    await checkpointNow()
                    return report(.stalled, laps: laps)
                }
                laps += 1
                await FirstOpenTrace.shared.mark("bg.sweep.lap", [
                    "lap": Double(laps),
                    "remaining": Double(undescribedPostCount),
                    "described": Double(completed),
                ])
                kickDescribeWorker()
            }
            // Cancellation lands on this sleep, so an expiry is answered in
            // microseconds rather than at the next poll; the interval only
            // bounds how often the conditions are re-read on a quiet window.
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// Waits for the enhancement worker's loop to unwind after the brake, with
    /// a ceiling. The ceiling is not defensive: one post can be mid-inference
    /// when the brake goes on, and `withGPULifeline` holds an assertion across
    /// exactly that — so a few seconds is the honest wait, and hanging the
    /// window on a worker that somehow never returns is worse than losing it.
    private func drainDescribeWorker() async {
        for _ in 0..<40 {
            if describeWorkerTask == nil { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func start() async {
        guard !started else { return }
        started = true
        await exporter.cleanupStaleArtifacts()
        // Watch the interface and the battery from launch, so the first pass
        // that wants the network is not refused merely because nothing had
        // asked the system about the path yet.
        DeferredFetchGate.shared.start()

        do {
            try await loadPersistedStateIfNeeded()
            // Prices the 13 MB decode, which on his phone was paid on EVERY
            // launch before the feed was allowed to open from disk.
            await FirstOpenTrace.shared.mark("state.loaded", [
                "assets": Double(persisted.assets.count),
                "signals": Double(persisted.signals.count),
                "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                "queue": Double(persisted.feedState.queue.count),
                "open": persisted.feedState.streamingReveal?.isOpen == true ? 1 : 0,
            ])
            isMuted = persisted.preferences.isMuted
            hashtagsEnabled = persisted.preferences.hashtagsEnabled
            exportWatermarkEnabled = persisted.preferences.exportWatermarkEnabled
            ownerNameEntry = (persisted.preferences.ownerNames ?? [])
                .joined(separator: ", ")
            playback.setMuted(isMuted)
            if musicLibrary == nil { musicLibrary = try MusicLibrary.load() }
            publishPersistedState()
            // NOW that the checkpoint is real. The scene-phase handler calls
            // `scheduleNextPass()` on `.active`, which reads `firstPassComplete`
            // — and at cold launch that read happens while `persisted` is still
            // the default empty state, because this load is an await on a 13 MB
            // file. It therefore reported "the first pass is finished" for a
            // phone that had never finished one, and asked the scheduler to
            // wait a day. Asking again here costs one pending-request query.
            BackgroundIndexing.shared.scheduleNextPass()
            // AND THE PASS ITSELF GETS THE SAME COURTESY. The scene-phase
            // handler calls `ensurePassAlive()` on `.active` — which at cold
            // launch runs BEFORE this load finishes, reads a phase that does
            // not exist yet, and declines. Nothing re-asked afterwards: his
            // phone sat open for seventy minutes on 0814 night scoring
            // nothing, and the 0815 morning trace reproduced it — foreground
            // at t+39.4s, state.loaded at t+40s, no index.launch ever. The
            // scheduler line above was added for exactly this race; the pass
            // needed the identical repair.
            ensurePassAlive()
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }

        photoLibrary.observeChanges { [weak self] status in
            guard let self else { return }
            self.photoAuthorization = status
            switch status {
            case .authorized, .limited:
                // After Start Over the app is parked on the intro with
                // authorization still granted; a library-change event must
                // not index past it — the user's tap is the trigger.
                guard self.phase != .needsPermission else { return }
                // Authorization is the other late-arriving fact the
                // pass-starter needs — see the `phase` didSet. Idempotent.
                self.ensurePassAlive()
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
        case .denied, .restricted:
            phase = .permissionDenied
        case .authorized, .limited:
            // Access already granted means onboarding is finished, including
            // for anyone upgrading from the build where the exclusions screen
            // was a required step and could fail to record its completion.
            if !persisted.preferences.onboardingComplete {
                persisted.preferences.onboardingComplete = true
                saveSoon()
            }
            // A FEED THAT EXISTS IS SHOWN. THE LOADING SCREEN IS FOR NOT
            // HAVING ONE.
            //
            // This used to require `lastCompletedAt != nil` — a pass that
            // walked every asset in the library — and that field is written in
            // exactly one place, after the whole loop. On a roll big enough to
            // be interrupted it is therefore never written, and the fast path
            // becomes unreachable FOREVER.
            //
            // What that meant on his phone, measured from the index pulled off
            // it on 2026-08-08: a fully assembled 83-post queue, a reveal
            // persisted OPEN, 34 posts already revealed and his scroll position
            // recorded — all decoded into memory, all discarded, and the
            // full-screen loading view put up over the top of it. Every single
            // launch. The eighteen minutes he reported was not a first-run
            // cost; it was the cost of opening the app.
            //
            // An open reveal is exactly the right predicate, and it is stronger
            // than the one it replaces: it means the streaming gate already
            // decided this feed was good enough to show a human, and the lock
            // invariant has been protecting it ever since (`violationCount: 0`,
            // `movedPostCount: 0` on his device). A true first launch has no
            // open reveal, so it still gets the loading screen, correctly.
            let indexIsComplete = persisted.checkpoint.lastCompletedAt != nil
            let revealSurvived =
                persisted.feedState.streamingReveal?.isOpen == true
            if !posts.isEmpty,
               indexIsComplete || revealSurvived,
               !persisted.checkpoint.hasDeferredLibraryChange {
                hasStableFirstFeed = true
                phase = .ready
                // NOT "no work at all", which is what this used to be and is
                // the third of the three reasons the describer never reached
                // his phone. A launch that skips the pass is exactly the
                // launch on which the model finally exists and the feed was
                // written without it — the app owes those posts a second
                // look, and until now it returned here and forgot.
                //
                // Both calls are cheap and idempotent. The download resolves
                // `.ready` and returns when the weights are already there,
                // and re-arms an interrupted transfer when they are not. The
                // worker walks the queue reading a persisted stamp, and on
                // every launch after the backfill has finished it does
                // nothing at all. Neither touches the feed's order.
                purgeDegenerateDescriptions()
                startVisionModelDownloadIfNeeded()
                kickDescribeWorker()
                Task {
                    await FirstOpenTrace.shared.mark("open.fromdisk", [
                        "queue": Double(persisted.feedState.queue.count),
                        "published": Double(posts.count),
                        "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                        "complete": indexIsComplete ? 1 : 0,
                    ])
                }
                // An unfinished index still has to finish — but BEHIND the
                // feed, not in front of it. `hasStableFirstFeed` is already
                // true, so the pass runs on the coarse geometric cadence and
                // `apply(_:)` appends to a feed the reader is holding rather
                // than rebuilding one they are waiting for. The tail card
                // already tells them more is on the way.
                if !indexIsComplete {
                    launchIndex(reason: .initial)
                }
                return
            }
            phase = .indexing
            launchIndex(reason: .initial)
        @unknown default:
            phase = .permissionDenied
        }
    }

    func requestPhotoPermission() async {
        let status = await photoLibrary.requestAuthorization()
        photoAuthorization = status
        switch status {
        case .authorized, .limited:
            // Granting access is the whole of onboarding. Hiding date ranges is
            // a rarely-wanted privacy control that used to block the first run
            // and reappear whenever this flag failed to persist; it now lives
            // in Settings, where it can be found when it is actually wanted.
            persisted.preferences.onboardingComplete = true
            // BACKING OUT OF THE CHOOSER IS NOT A GRANT OF ANYTHING.
            //
            // A cancelled limited-access chooser still resolves to `.limited`,
            // so this path could not previously tell "chose some photos" from
            // "pressed Cancel". It started a full indexing pass over an empty
            // selection: the reader watched a black screen reading
            // `READING PHOTO METADATA · 0 STORIES`, then landed on an empty
            // feed, with — until this run — no control on either screen.
            //
            // Asking the Photos index for a count costs nothing and skips both
            // screens, landing straight on the one that offers the chooser
            // back. Only `.limited` is checked: an EMPTY LIBRARY under full
            // authorization is a real, different state, and it has its own
            // copy on the same screen.
            if status == .limited, photoLibrary.visibleAssetCount == 0 {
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

    /// Writes state immediately instead of on the debounce. Used for the few
    /// facts whose loss is user-visible — losing `onboardingComplete` sent the
    /// user back to onboarding on the next launch.
    private func persistNow() async {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        await savePersisted()
    }

    func addExcludedRange(start: Date, end: Date) {
        let calendar = Calendar.current
        let lower = calendar.startOfDay(for: min(start, end))
        let upperStart = calendar.startOfDay(for: max(start, end))
        let upper = calendar.date(byAdding: DateComponents(day: 1, nanosecond: -1), to: upperStart)
            ?? max(start, end)
        persisted.feedState.excludedDateRanges.append(DateRange(start: lower, end: upper))
        enforceHardExclusions()
        publishPersistedState()
        saveSoon()
    }

    func removeExcludedRange(at index: Int) {
        guard persisted.feedState.excludedDateRanges.indices.contains(index) else { return }
        persisted.feedState.excludedDateRanges.remove(at: index)
        publishPersistedState()
        saveSoon()
        if persisted.preferences.onboardingComplete {
            launchIndex(reason: .exclusionsChanged)
        }
    }

    func indexLibrary(reason: IndexReason) async {
        guard photoAuthorization == .authorized || photoAuthorization == .limited else { return }
        // Authorization is the whole of onboarding, and this runs before every
        // save below. Setting it here rather than only at the grant closes a
        // race: the change observer starts indexing the moment access is
        // granted, and its saves captured a copy of the state made before the
        // grant handler recorded the flag, so the stale write could land last
        // and send the user back through onboarding on the next launch.
        persisted.preferences.onboardingComplete = true
        // Nothing RECOMPUTES while the user is actually looking at the feed.
        // Library changes are recorded and picked up the next time Replay is
        // launched or the user explicitly asks for an update; scheduled passes
        // still run while the app is not on screen.
        //
        // FINISHING THE FIRST PASS IS NOT RECOMPUTING. Opening the feed from
        // disk means `hasStableFirstFeed` is now true on a launch where the
        // index has NEVER completed, and without the `lastCompletedAt` term
        // this guard swallowed the very pass `start()` had just launched to
        // continue it — and set `hasDeferredLibraryChange` on the way out,
        // which then failed the fast path's own precondition and sent the next
        // launch back to the loading screen. The fix would have worked exactly
        // once and then undone itself.
        //
        // So the guard now asks what it always meant: is there a FINISHED index
        // that this pass would be redoing? If there is not, the work is the
        // reader's own feed being completed behind them, it runs at `.utility`
        // (see `runPipeline`), and it appends rather than rebuilds.
        if isSceneActive, hasStableFirstFeed,
           persisted.checkpoint.lastCompletedAt != nil,
           reason != .manual, reason != .exclusionsChanged {
            persisted.checkpoint.hasDeferredLibraryChange = true
            saveSoon()
            return
        }
        guard !isIndexing else {
            retainPendingIndexReason(reason)
            return
        }
        isIndexing = true
        passesEnteredThisProcess += 1
        passRunningReason = reason
        passHasReadTheLibrary = false
        // Read and cleared HERE, past both early returns above: a flag left
        // standing by a pass that never ran would suppress the loading screen
        // on some unrelated launch weeks later.
        let isDemotionRelaunch = passDemotionRelaunch
        passDemotionRelaunch = false
        passGeneration &+= 1
        let passGen = passGeneration
        notePassHeartbeat()
        visionPassAttemptedAll = false
        // Captured BEFORE the clear on the next line, which is the whole point:
        // reading it afterwards returns the `false` this line just wrote, and
        // the restore in the empty-fetch guard below becomes a no-op that looks
        // correct. It was one, until this moved.
        let priorDeferredLibraryChange = persisted.checkpoint.hasDeferredLibraryChange
        persisted.checkpoint.hasDeferredLibraryChange = false
        // WHETHER THIS PASS MAY TOUCH THE NETWORK — decided once, here, and
        // never again inside the loop.
        //
        // Three conditions, all of them required:
        //   1. a complete pass already exists. A FIRST index is local-only,
        //      always, on every phone. That is the whole change: the user is
        //      sitting on a loading screen and nothing they are waiting for
        //      is worth 48.5 GB of their iCloud (app-weight §9.1).
        //   2. there is deferred work to do. Otherwise the flag is moot.
        //   3. the phone is on an unmetered network, AND either it is on
        //      external power or the user asked for this pass by hand.
        //
        // A tap waives the CHARGER, never the Wi-Fi. Asking for a pass is
        // consent to spend time and battery; it is not consent to spend a
        // metered data plan, which at 12.93 MB an asset exhausts a 5 GB
        // month in about 390 photographs with nothing on screen to say so
        // (app-weight §1.7). That warning is a product decision with a UI
        // attached, and until it exists the app simply does not do it.
        //
        // `reason == .background` arrives from a `BGProcessingTask` that
        // already required external power; the gate is asked anyway, because
        // the scheduler's precondition and the state at the moment of the
        // fetch are not the same thing.
        if deferredAssetCount > 0, persisted.checkpoint.lastCompletedAt != nil {
            let reading = await DeferredFetchGate.shared.reading()
            indexingAllowsNetworkFetch = reading.hasUnmeteredNetwork
                && (reading.hasExternalPower || reason == .manual)
        } else {
            indexingAllowsNetworkFetch = false
        }
        // A manual or exclusions-driven rebuild returns to the loading screen:
        // the user asked for a new feed, so they get a fully formed one again
        // instead of watching it mutate.
        // What a refused pass has to be able to put back. A pass that returns
        // without doing anything must not leave the feed demolished on its way
        // out — see the empty-fetch guard below.
        let priorCompletedAt = persisted.checkpoint.lastCompletedAt
        let priorHasStableFirstFeed = hasStableFirstFeed
        let priorReveal = persisted.feedState.streamingReveal
        if reason == .manual || reason == .exclusionsChanged {
            hasStableFirstFeed = false
            persisted.checkpoint.lastCompletedAt = nil
            // AND THE REVEAL, otherwise the promise above is no longer kept.
            //
            // `firstFeedGateSatisfied` now accepts an open reveal as well as a
            // completed pass, so clearing only those two left the OLD reveal
            // open — and `apply(_:)` would put the reader straight back on
            // `.ready` looking at the previous feed reordering itself under
            // them, which is exactly the "watching it mutate" this comment
            // promises they will not have to do. A rebuild asked for by hand
            // starts from nothing, including the gate.
            persisted.feedState.streamingReveal = nil
            revealedSpecsByID.removeAll()
        }
        // A DEMOTION RELAUNCH MUST NOT PUT THE READER BACK ON THE LOADING
        // SCREEN. At the reveal `hasStableFirstFeed` is still false — the gate
        // opened, but the full-pass feed does not exist yet — so this line
        // would read the continued pass as "no feed" and flip `phase` back to
        // `.indexing` under a thumb that is already scrolling. The relaunched
        // pass's first rerun sets `hasStableFirstFeed` itself (see `apply`),
        // and this suppression lasts only until then.
        //
        // The flag is not trusted on its own. A pass the watchdog abandoned
        // could leave it standing, and a stale flag here would hide the
        // loading screen on some unrelated launch — the one visible thing
        // this whole change is not allowed to do. So the suppression also
        // demands the state that made it correct: an OPEN reveal with posts
        // behind it, which is a reader who is already in the feed and for
        // whom `.indexing` would be a regression however we got here.
        let readerIsAlreadyIn = !posts.isEmpty
            && persisted.feedState.streamingReveal?.isOpen == true
        if !(isDemotionRelaunch && readerIsAlreadyIn),
           posts.isEmpty || !hasStableFirstFeed {
            phase = .indexing
        }
        // BEFORE THE PASS, NOT AFTER IT. `describeSilentPosts` — the only
        // consumer — runs inside this function; starting the transfer on the
        // way out guaranteed the first feed was written blind. See
        // `startVisionModelDownloadIfNeeded`.
        startVisionModelDownloadIfNeeded()
        defer {
            // A pass the watchdog abandoned must not unwind the state its
            // REPLACEMENT now owns: the zombie's thaw would set
            // `isIndexing = false` under a live pass and re-enter through the
            // pending reason. Only the generation's current owner cleans up.
            if passGen == passGeneration {
                isIndexing = false
                passRunningReason = nil
                passHasReadTheLibrary = false
                if let pendingIndexReason {
                    self.pendingIndexReason = nil
                    launchIndex(reason: pendingIndexReason)
                } else if isSceneActive,
                          persisted.feedState.streamingReveal?.isOpen == true {
                    // The pass held the weights; now that it is done they are
                    // free, and every post he has not reached yet is owed the
                    // caption it would have had. Requests raised during the
                    // yield were recorded, not served — this is where they get
                    // served, against the newest assembly and with the whole
                    // neural engine rather than a slice of it.
                    //
                    // `isSceneActive` is load-bearing, not defensive. A pass
                    // ends for four reasons and one of them is the reader
                    // leaving: without this guard, backgrounding the app would
                    // end the pass, reach here, and load 3.1 GB of weights into
                    // a process that is suspending — which is precisely the
                    // state `ReplayApp.swift` evicts for, and the fastest way
                    // to be jettisoned that this file could contain. The
                    // foreground path re-arms it anyway (`setSceneActive`).
                    kickDescribeWorker()
                }
            }
        }

        let metadataStart = ContinuousClock.now
        indexingStatus = "Reading photo metadata"
        let assets = await photoLibrary.fetchMetadata()
        await StageProfiler.shared.record(
            "app.metadata",
            duration: metadataStart.duration(to: .now),
            itemCount: assets.count
        )
        await FirstOpenTrace.shared.mark("metadata.done", [
            "assets": Double(assets.count),
        ])
        // THE PASS HAS NOW FIXED ITS PICTURE OF THE ROLL. Before this line an
        // identical launch is the same request; after it, an arriving change
        // is one this pass will never see. See `PassLaunchGate`.
        passHasReadTheLibrary = true
        notePassHeartbeat()
        if Task.isCancelled || passGen != passGeneration { return }

        // AN EMPTY FETCH IS A LIE MORE OFTEN THAN IT IS A FACT, AND IT USED TO
        // COST THE WHOLE INDEX.
        //
        // The `assets.isEmpty` guard sat AFTER `reconcile(with:)`, so a fetch
        // that came back with nothing first reconciled the entire persisted
        // index against an empty library — deleting every asset, every signal
        // and the whole feed — and only then reported an empty library. The
        // ways to get an empty fetch are all recoverable and none of them mean
        // "this person has no photographs": permission revoked in iOS Settings
        // while the app was alive, a limited selection the user just emptied,
        // or the Photos database being briefly unavailable after a restore.
        //
        // A library that genuinely became empty is still reported as empty —
        // the guard below at the old site still runs on a first index. What is
        // refused here is DESTROYING a feed that already exists on the word of
        // a single fetch.
        if assets.isEmpty, !persisted.assets.isEmpty {
            // PUT BACK WHAT THIS PASS TOOK DOWN ON ITS WAY IN. A `.manual`
            // rebuild has already cleared `lastCompletedAt`, `hasStableFirstFeed`
            // and the reveal by this point, and `indexLibrary` has already
            // cleared `hasDeferredLibraryChange` on the assumption that the pass
            // about to run would fold that change in. Returning here without
            // restoring them refuses to destroy the index and then destroys the
            // reader's route back to it anyway: the next launch finds no
            // completed pass, no open reveal, and no record that photos are
            // waiting.
            persisted.checkpoint.lastCompletedAt = priorCompletedAt
            persisted.checkpoint.hasDeferredLibraryChange = priorDeferredLibraryChange
            persisted.feedState.streamingReveal = priorReveal
            hasStableFirstFeed = priorHasStableFirstFeed
            isIndexing = false
            indexingStatus = ""
            phase = posts.isEmpty ? .emptyLibrary : .ready
            saveSoon()
            return
        }

        // THE DEFERRED QUEUE. Assets whose pixels are in iCloud are released
        // back into the plan in one go, and only by a pass that has earned
        // the network. Retrying them on a local-only pass cannot succeed —
        // nothing about the asset changed — so a bounded trickle would be a
        // thousand pointless PhotoKit requests a pass, forever.
        //
        // NOTE WHAT IS NOT CLEARED HERE. Releasing an asset means taking it
        // out of `scoredAssetIDs` so the plan schedules it again; the
        // `ioFailureReasons` entry STAYS until the asset is actually scored,
        // where the success path already removes it. Clearing the whole map
        // up front looks tidier and is wrong twice over: `deferredAssetCount`
        // would hit zero at the first line of the pass, so `feedIsProvisional`
        // would go false and this pass — the one that exists to rebuild the
        // opening — would be handed an append-only feed; and a pass cancelled
        // half way would have forgotten which assets it still owes.
        // EVERY ARM BELOW CAN GROW THE PLAN, AND UNTIL 0821 EVERY ONE OF THEM
        // DID IT IN SILENCE.
        //
        // The trace could show a checkpoint loading 2,564 scored assets and a
        // plan pending 2,564 four seconds later, and nothing whatsoever in
        // between — so the only way to answer "which subtraction was that?"
        // was to read this function and guess. `noteMigrationRescore` gives
        // each arm its name and its count on the way past, and tells the
        // loading screen when the wait it is drawing is maintenance rather
        // than a new library.
        let scoredBeforeMigrations = persisted.checkpoint.scoredAssetIDs.count
        if indexingAllowsNetworkFetch {
            var released = 0
            for (assetID, failure) in persisted.ioFailureReasons
            where failure == Self.deferredFetchReason
                && persisted.signals[assetID] == nil {
                if persisted.checkpoint.scoredAssetIDs.remove(assetID) != nil {
                    released += 1
                }
            }
            noteMigrationRescore(.deferredRelease, count: released)
        }
        // Everything that is NOT deferred: genuine I/O failures, which are
        // probably transient and are retried on the old schedule.
        let retryableFailureIDs = persisted.ioFailureReasons
            .filter { $0.value != Self.deferredFetchReason }
            .keys
        if reason == .manual {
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
            // Offline failures heal on their own, a bounded batch per pass:
            // a favorite concert video whose iCloud download flaked once must
            // not need a manual rebuild to ever be seen again, while a
            // library with thousands of evicted originals still cannot stampede
            // the network every PhotoKit change callback.
            var retried = 0
            for assetID in retryableFailureIDs.sorted().prefix(24) {
                persisted.ioFailureReasons.removeValue(forKey: assetID)
                if persisted.signals[assetID] == nil,
                   persisted.checkpoint.scoredAssetIDs.remove(assetID) != nil {
                    retried += 1
                }
            }
            noteMigrationRescore(.ioRetryTrickle, count: retried)
        }
        reconcile(with: assets)
        // VisionSignals gained text geometry in the quality-ranking update.
        // Legacy checkpoints decode successfully (the fields are optional),
        // then enter this one-time rescore path so old "completed" assets do
        // not bypass the new screen/document/meme policy forever.
        let legacyVisionAssetIDs = Set(
            persisted.signals.compactMap { entry in
                entry.value.textRegionCount == nil
                    || entry.value.textRegionCoverage == nil
                    ? entry.key : nil
            }
        )
        if !legacyVisionAssetIDs.isEmpty {
            let rescored = persisted.checkpoint.scoredAssetIDs
                .intersection(legacyVisionAssetIDs).count
            persisted.checkpoint.scoredAssetIDs.subtract(
                legacyVisionAssetIDs
            )
            for assetID in legacyVisionAssetIDs {
                persisted.signals.removeValue(forKey: assetID)
            }
            noteMigrationRescore(.legacyVisionGeometry, count: rescored)
        }
        // v4 migration: signals scored before the embedding sidecar carry
        // only the 64-d compact vector. Rescore those once so segmentation,
        // cohesion, and dedupe get real feature prints. A failure lands in
        // ioFailureReasons and removes the signal, so this cannot loop.
        //
        // AND IT IS THE ARM WITH THE SHARPEST EDGE IN THIS FUNCTION. Per
        // asset, "scored before the sidecar existed" and "the sidecar did not
        // read this launch" are the same observation — no vector — so a single
        // unreadable file would subtract the WHOLE ROLL from the checkpoint,
        // on every launch, for ever: a phone that rescans 2,564 assets each
        // time it is opened and is never told why. The discriminator is a fact
        // about the file rather than a fraction of the roll, so it holds on a
        // 300-asset library and a 15,000-asset one alike
        // (`ScanStateGuard.embeddingRescoreIsMigration`).
        let missingEmbeddingAssetIDs = Set(
            persisted.signals.keys.filter {
                fullEmbeddings[$0] == nil
                    && persisted.ioFailureReasons[$0] == nil
            }
        )
        let sidecarIsAMigration = ScanStateGuard.embeddingRescoreIsMigration(
            sidecarExists: embeddingSidecarExists,
            loadedVectorCount: fullEmbeddings.count
        )
        if !missingEmbeddingAssetIDs.isEmpty, sidecarIsAMigration {
            let rescored = persisted.checkpoint.scoredAssetIDs
                .intersection(missingEmbeddingAssetIDs).count
            persisted.checkpoint.scoredAssetIDs.subtract(missingEmbeddingAssetIDs)
            noteMigrationRescore(.missingEmbedding, count: rescored)
        } else if !missingEmbeddingAssetIDs.isEmpty {
            // The refusal is louder than the migration: it means this launch
            // is running on a sidecar it could not read, and the vectors the
            // pipeline gets are the compact ones until a launch reads it.
            await FirstOpenTrace.shared.mark("migration.refused", [
                "cause": Double(PlanGrowthCause.missingEmbedding.rawValue),
                "count": Double(missingEmbeddingAssetIDs.count),
                "loaded": Double(fullEmbeddings.count),
            ])
        }
        // What the arms above cost, as one number the loading screen can
        // speak: work that is maintenance on a library that already has a
        // feed, not the first sight of a new one.
        libraryUpgradeAssetCount = persisted.checkpoint.lastCompletedAt != nil
            ? max(0, scoredBeforeMigrations
                - persisted.checkpoint.scoredAssetIDs.count)
            : 0
        publishPersistedState()
        persisted.checkpoint.libraryFingerprint = libraryFingerprint(assets)
        persisted.checkpoint.metadataComplete = true

        // The calibration sample is drawn from the full metadata before any
        // scoring: its members ride the front of the Vision plan, and every
        // pinned statistical threshold is computed from them once they are
        // done (see CalibrationPopulation). Their camera-make headers are
        // read up front too — local EXIF head-reads, milliseconds each — so
        // the sample's junk verdicts are complete from their first rerun.
        calibrationSampleIDs = CalibrationSampler.sample(
            assets: persisted.assets, size: 1_000, seed: 42
        ).map(\.stableID)
        // THE CALIBRATION CAMERA SWEEP IS GONE — 56-67 measured seconds of
        // serial header reads before the progress bar could move, and every
        // one of them redundant: the sample rides the FRONT of the scoring
        // plan, the per-asset loop performs the identical read at each
        // member's scoring moment, and `CalibrationPopulation` is only ever
        // constructed after every plannable member has been attempted — so
        // the population sees post-apply records either way, byte-identical.
        // The one genuine gap the sweep papered over (force-quit between a
        // member's scoring and the next rerun save) is closed properly now:
        // provenance rides the per-asset journal and replays with the signal.
        // Measured basis and the full argument: deepfix/R2-dead-time.md §3.

        var output = await runPipeline()
        // THE REVEAL'S QUALITY TERM, BUILT ONCE PER PASS — and built BEFORE the
        // first `apply`, because `apply` folds its assembly into the reveal
        // gate and a fold with no census is a fold the completeness term
        // cannot judge. Two of those in a row would open the feed on exactly
        // the evidence the term exists to refuse; the two-assembly streak
        // makes that unreachable, and building it here makes it moot.
        //
        // From the same plan that fixes `priority` below, over the clusters it
        // was drawn on, with the moment gap the plan itself measured — no
        // second definition of "moment" and no second scan of the library.
        // Every rerun then asks it one question over the scored set.
        revealMomentCensus = RevealMomentCensus.from(
            plan: output.promisePlan,
            clusters: output.lensClusters,
            assets: persisted.assets,
            momentGap: output.promiseMomentGap,
            alreadyScoredAssetIDs: persisted.checkpoint.scoredAssetIDs
        )
        apply(output)
        await savePersisted()
        guard !assets.isEmpty else {
            phase = .emptyLibrary
            return
        }

        let recordsByID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        let priority = output.promisePlan.orderedAssetIDs
        let pendingAtStart = priority.reduce(into: 0) {
            if !persisted.checkpoint.scoredAssetIDs.contains($1) { $0 += 1 }
        }
        // Calibration readiness tracks only the sample members the plan can
        // actually score; metadata-prefiltered members stay denominator-only.
        let prioritySet = Set(priority)
        calibrationPlannedIDs = Set(calibrationSampleIDs.filter {
            prioritySet.contains($0)
                || persisted.checkpoint.scoredAssetIDs.contains($0)
        })
        passPlannedCount = persisted.checkpoint.scoredAssetIDs.count + pendingAtStart
        var scoredThisPass = 0
        // The next geometric rerun point (see the schedule note below).
        var nextRerunAt = 288
        // The published depth the feed has already been told about. Seeded from
        // the current one so a relaunch mid-pass does not republish what is
        // already on screen.
        lastPublishedDepth = posts.count
        // EXIF-head verdicts earned this pass, applied in one sweep before
        // each pipeline rerun (mutating the records array per asset would be
        // an O(n) search inside the per-asset loop).
        var cameraMetadataUpdates: [String: Bool] = [:]
        // Media fetches (which may download from the user's iCloud) run ahead
        // of Vision instead of alternating with it. A three-deep window keeps
        // memory bounded to a few 512 px images while the network and the
        // neural engine work at the same time — on an Optimize-Storage
        // library the fetch is the dominant cost, so serial fetch→score
        // roughly doubled the total indexing time.
        let pendingIDs = priority.filter {
            !persisted.checkpoint.scoredAssetIDs.contains($0)
                && recordsByID[$0] != nil
        }
        var prefetched: [String: Task<(String, CGImage)?, Never>] = [:]
        // FOUR LANES WHILE THE LOADING SCREEN OWNS THE PHONE, TWO ONCE THE
        // READER DOES — the same argument `runPipeline` already makes for QoS.
        // Before the gate opens every core is the user's, because they are
        // sitting in front of a bar watching it; after it the scroll owns the
        // main thread and the thermal budget, and an indexer racing to idle
        // under a thumb drops frames.
        //
        // Read at each dispatch rather than captured once, so the pass narrows
        // itself the instant the gate opens — which matters most for the
        // at-open describe pass, which loads half a gigabyte of weights and
        // must not do it beside four scoring lanes.
        //
        // AND NARROW WHILE THE STOREFRONT BLOOM HOLDS THE WEIGHTS. This is
        // tradeoff (a) enforced structurally rather than hoped for: the
        // 3.3-3.7 GB / thermal-`serious` / jettisoned-on-background
        // measurement was the 4B resident beside FOUR lanes. The bloom arms
        // this flag BEFORE it asks for a container, so the width is already
        // two by the time a weight is loaded, and the flag drops the moment
        // the window closes.
        @MainActor func scoringWidth() -> Int {
            phase == .indexing
                && persisted.feedState.streamingReveal?.isOpen != true
                && !describerHoldsHardware
                ? DeviceFeedDefaults.visionScoringWidth
                : DeviceFeedDefaults.visionScoringWidthSettled
        }
        // Eight in flight keeps the neural engine fed while the previous
        // images decode. It used to be eight FULL-RESOLUTION ICLOUD MASTERS
        // in flight — the same depth, over the network, on whatever
        // connection the phone was holding.
        //
        // WIDTH + 8 now, because the window has four consumers rather than
        // one; eight deep behind four lanes is two assets of lead each.
        //
        // THIS IS ALSO THE MEMORY BUDGET, and it is the only place decoded
        // pixels accumulate. At most `width + prefetch` 512 px CGImages exist
        // at once — 4 + 12 = 16 while indexing, 2 + 10 = 12 after — at 1-3 MB
        // decoded each, so under 50 MB of image data against a measured
        // whole-process peak of 993 MB, 536 MB of which was the describer this
        // pass now evicts. Results waiting in the reorder buffer hold signals
        // and a feature vector, never pixels, so a stalled fold cannot grow it.
        @MainActor func prefetchDepth() -> Int { scoringWidth() + 8 }
        let allowNetworkFetch = indexingAllowsNetworkFetch
        @MainActor func ensurePrefetch(from index: Int) {
            let depth = prefetchDepth()
            for ahead in index..<min(index + depth, pendingIDs.count) {
                let id = pendingIDs[ahead]
                guard prefetched[id] == nil,
                      recordsByID[id]?.mediaType != .video else { continue }
                let library = photoLibrary
                prefetched[id] = Task.detached(priority: .utility) {
                    await library.localCGImage(
                        assetID: id,
                        allowNetwork: allowNetworkFetch
                    )
                }
            }
        }
        // The loading bar measures progress toward the REVEAL, not the full
        // pass: it fills to 100% as the feed opens, and everything after
        // arrives silently behind the footer. The estimate is the reveal
        // gate's own arithmetic — calibration done and the minimum scored
        // fraction reached — plus the two confirmation assemblies the
        // dense post-eligibility cadence below guarantees.
        //
        // CORE OWNS THIS NUMBER. It used to be recomputed here from
        // `passPlannedCount × streamingRevealMinimumScoredFraction`, a second
        // copy of an arithmetic that has since moved: under a bounded reveal
        // window the gate opens at ~1,200 assets while this copy still says
        // 12,750 on a 15k roll, so `awaitingFirstReveal` below was false for
        // the entire pre-reveal period — the 48-asset confirmation cadence
        // that exists to land the gate's two consecutive assemblies promptly
        // never fired — and the loading bar counted toward a denominator an
        // order of magnitude too large, so it read 9% at the moment the feed
        // opened.
        // The census rides in because the gate reads it: the bar's own
        // eligibility point is projected from the plan's order, so the
        // denominator below still names the moment the feed can open. Without
        // it the loading bar would fill to 100% at the window and then sit
        // there for the whole of the completeness wait.
        let eligibilityTarget = StreamingRevealPolicy.revealEligibilityTarget(
            plannedAssetCount: passPlannedCount,
            calibrationPlannedCount: calibrationPlannedIDs.count,
            configuration: Self.pipelineConfiguration,
            momentCensus: revealMomentCensus
        )
        // THE DENOMINATOR IS WHATEVER THE READER IS ACTUALLY WAITING FOR.
        //
        // Under the first-pass hold that is the WHOLE PASS, not the gate's
        // eligibility point: the feed opens at completion, so counting toward
        // eligibility meant the bar reached 100% roughly a fifth of the way in
        // and sat there for the remaining three quarters of an 11.7-minute
        // scan. See `FirstPassRevealHold.barDenominator` for the measurement
        // and for why the confirmation term goes to zero with it.
        //
        // The storefront bloom's reserved band is gone with the bloom itself:
        // the queue banks the opening's sentences all through the scan, so
        // there is no block of end-of-scan caption work left to reserve room
        // for — the finishing stage is assembly plus top-up.
        let holdIsActive = FirstPassRevealHold.isActive(
            firstPassComplete: persisted.checkpoint.lastCompletedAt != nil
        )
        let revealTarget = FirstPassRevealHold.barDenominator(
            plannedAssetCount: passPlannedCount,
            eligibilityTarget: eligibilityTarget,
            confirmationAssets: FirstPassRevealHold.confirmationCadenceApplies(
                holdIsActive: holdIsActive
            ) ? 144 : 0,
            bloomAllowanceAssets: 0,
            holdIsActive: holdIsActive
        )
        revealBarDenominator = revealTarget
        await FirstOpenTrace.shared.mark("plan.ready", [
            "planned": Double(passPlannedCount),
            "pending": Double(pendingIDs.count),
            "eligibility": Double(eligibilityTarget),
            "calibPlanned": Double(calibrationPlannedIDs.count),
            // The two numbers that would have named the 99% stall in one
            // line: whether the gate is welded shut for this pass, and what
            // the bar is therefore counting toward.
            "hold": holdIsActive ? 1 : 0,
            "barTarget": Double(revealTarget),
        ])
        // WHETHER THE SECOND, HIGH-RESOLUTION TEXT READ RIDES INSIDE THE LOOP.
        //
        // On a first pass it does not, and that single guard is 40% of the
        // per-asset cost. Measured on his own originals: the 2048 px re-read
        // costs 275 ms on the 66% of stills that pay it, against 14.5 ms for
        // the entire six-request Vision battery. Measured on the gate library,
        // deferring every one of them moves NOTHING that ships — membership
        // identical, ORDER identical, junk exactly 23, in both the
        // calibration-only and the all-512 worlds
        // (deepfix/R3-ocr-deferral.md §3.2). No junk wall has ever read the
        // recognised strings: every text-driven conviction reads text
        // GEOMETRY, which comes out of the 512 px batch and is untouched here.
        //
        // The one real consumer is caption copy, and caption copy heals:
        // `backfillTextReads` below and the background passes re-read the
        // frames, and every post the reader has not yet reached is
        // re-captioned from the upgraded text at the next rerun. The one place
        // it cannot heal — the opening posts, whose words freeze the moment a
        // reader meets them — buys its fidelity back explicitly; see
        // `upgradeOpeningTextReads`.
        //
        // On a COMPLETED index the read still rides inline. Those passes score
        // a handful of new photographs at a time, so the cost is invisible and
        // the index converges to the same bytes the Mac gate library models.
        let upgradeTextInline = persisted.checkpoint.lastCompletedAt != nil

        // THE PASS RUNS WIDE AND COMMITS NARROW.
        //
        // Everything from pixels to verdicts — the fetch, the Vision battery,
        // the text upgrade, the provenance probe — is a pure function of one
        // asset, so `scoringWidth()` of them run at once off the main actor.
        // Everything that TOUCHES STATE runs here, on the main actor, strictly
        // in the order the plan asked for it, out of a reorder buffer. At every
        // commit the persisted state is what the serial loop would have left
        // after the same asset: the same `scoredAssetIDs` insertion order, the
        // same journal record order (so crash-replay still reconstructs a
        // serial prefix), the same signals at every rerun boundary, and
        // therefore the same assemblies, the same gate opening at the same
        // scored count, the same published prefix at every revision.
        //
        // Order preservation is by construction; it was also proved, four ways,
        // on his own 4,978 originals before a line of this was written
        // (deepfix/R1-parallel-scoring.md §4.4): one SHA-256 over every
        // JSON-encoded signal and every embedding bit, identical at widths 1,
        // 2, 4 and 6; the emitted snapshot and embeddings sidecar
        // byte-identical w1 vs w4; and `postdiff` on the feeds built from them
        // identical in membership AND order.
        //
        // Head-of-line honesty: one slow asset — a twelve-frame video — stalls
        // the COMMITS, not the workers. The buffer absorbs it and the fold
        // catches up in a burst.
        var buffer = PlanOrderBuffer<ScoredAsset>()
        var dispatchedCount = 0
        var planCursor = 0
        enum PassInterruption { case atBoundary, workerCancelled, demoteAfterReveal }
        var interruption: PassInterruption?
        /// What the interruption threw away: lanes in flight plus results the
        /// buffer was holding. Traced, because it is the whole per-event price
        /// of the reveal demotion and a claim about that price should be read
        /// off the device rather than reasoned about.
        var abandonedAtInterruption = 0

        await withTaskGroup(of: ScoredAsset.self) { group in
            var inFlight = 0

            /// Hands the next scorable asset to a worker. False once the plan
            /// is exhausted.
            @MainActor func dispatchNext() -> Bool {
                while planCursor < pendingIDs.count {
                    let planIndex = planCursor
                    planCursor += 1
                    let assetID = pendingIDs[planIndex]
                    // The serial loop's own guard, at the same point in the
                    // same order: an asset already scored is skipped without
                    // being counted, and skipping it here means no result ever
                    // reaches the fold — precisely the nothing `continue` did.
                    guard !persisted.checkpoint.scoredAssetIDs.contains(assetID),
                          let record = recordsByID[assetID]
                    else { continue }
                    ensurePrefetch(from: planIndex)
                    // The buffer keys on DISPATCH order, not plan position:
                    // the guard above puts holes in plan positions, and a hole
                    // is a cursor the fold could never cross.
                    let sequence = dispatchedCount
                    dispatchedCount += 1
                    // PROVENANCE RESOLVES BEFORE THE SIGNALS EXIST — the
                    // invariant that makes deferring the metadata-pass sniff
                    // safe. Junk verdicts, the probe, dedupe and both describer
                    // gates all key off `signals[id]` being present; with the
                    // read completing strictly before the signal write, no
                    // consumer anywhere can observe an asset that has
                    // pixels-derived signals but unknown provenance. The worker
                    // makes the one `assetResources` round-trip that yields
                    // both facts and carries them home; the fold below writes
                    // them BEFORE it writes the signal, which is where the
                    // invariant actually lives now.
                    let probeProvenance =
                        assetsByStableID[assetID]?.hasCameraMetadata == nil
                        && cameraMetadataUpdates[assetID] == nil
                    let pixels = record.mediaType == .video
                        ? nil
                        : prefetched.removeValue(forKey: assetID)
                    let library = photoLibrary
                    let scorer = vision
                    let network = allowNetworkFetch
                    let inlineUpgrade = upgradeTextInline
                    group.addTask {
                        await AppModel.scoreAsset(
                            sequence: sequence,
                            record: record,
                            prefetched: pixels,
                            photoLibrary: library,
                            vision: scorer,
                            allowNetworkFetch: network,
                            probeProvenance: probeProvenance,
                            upgradeTextInline: inlineUpgrade
                        )
                    }
                    inFlight += 1
                    return true
                }
                return false
            }

            /// Commits one worker's result: everything the serial loop did
            /// between reading an asset's pixels and reaching the next asset.
            /// Non-nil means the pass stops here.
            @MainActor func commit(_ result: ScoredAsset) async -> PassInterruption? {
                if Task.isCancelled || passGen != passGeneration {
                    return .atBoundary
                }
                let assetID = result.assetID
                guard !persisted.checkpoint.scoredAssetIDs.contains(assetID)
                else { return nil }

                scoredThisPass += 1
                if result.probedProvenance {
                    if let hasMake = result.hasCameraMake {
                        cameraMetadataUpdates[assetID] = hasMake
                    }
                    if let savedFromWeb = result.savedFromWeb {
                        stagedSavedFromWeb[assetID] = savedFromWeb
                    }
                }
                // ONE OBSERVATION PER VISIBLE STEP, NOT ONE PER ASSET.
                //
                // These are `@Observable` stored properties, so every write
                // notifies the registrar whether or not the value changed —
                // and this runs once per scored asset, 13,634 times. The whole
                // of `IndexingView.body` reads `indexingProgress`, so the
                // entire loading screen — GeometryReader, globe or
                // constellation branch, showcase image, scrims, horizon,
                // chrome, readout — was being re-evaluated about five times a
                // second for the length of the pass. `HorizonLine` is
                // `Equatable` on `progress`, so it failed `==` every single
                // time and rebuilt a 64-segment `Path` up to four times per
                // evaluation, each carrying a 0.7 s trim animation that was
                // therefore never allowed to finish — a permanently in-flight
                // animation re-tessellating three stroked copies of that path
                // on the main thread, next to a `@MainActor` Metal globe
                // sharing the same run loop.
                //
                // The bar shows whole percent. Writing it at a finer grain
                // than it can display is pure invalidation, so only a real
                // step is published: ~100 notifications where there were
                // 13,634, and the horizon's animation is allowed to run to
                // completion between them.
                if persisted.checkpoint.lastCompletedAt == nil {
                    publishRevealProgress(
                        scoredAssetCount:
                            persisted.checkpoint.scoredAssetIDs.count + 1
                    )
                } else {
                    let passFraction = Double(scoredThisPass) / Double(max(1, pendingAtStart))
                    let step = Int(passFraction * 100)
                    if step != lastPublishedProgressStep {
                        lastPublishedProgressStep = step
                        indexingStatus = "Loading your feed · \(step)%"
                    }
                }
                // Vision came back cancelled. The serial loop saved and
                // returned from exactly here, having counted the asset and
                // written nothing; so does this.
                if result.wasCancelled { return .workerCancelled }
                if let signals = result.signals {
                    persisted.signals[assetID] = signals
                    // 512 px is what Vision scores from and it is not a
                    // reading resolution. Where the original was on the phone
                    // AND this pass reads text inline, the worker already read
                    // it again off a real rendition; where it is evicted — or
                    // this is a first pass, which defers every one of them —
                    // the 512 px read stands and the frame is owed a re-read
                    // (see `backfillTextReads`).
                    if let longestSide = result.textReadLongestSide {
                        persisted.signals[assetID]?.recognizedText =
                            (result.recognizedText?.isEmpty ?? true)
                                ? nil : result.recognizedText
                        persisted.signals[assetID]?.textReadLongestSide = longestSide
                    }
                    persisted.cropHints[assetID] = result.cropHint
                    persisted.ioFailureReasons.removeValue(forKey: assetID)
                    if !result.fullFeatureVector.isEmpty {
                        fullEmbeddings[assetID] = result.fullFeatureVector
                        try? await persistence.appendEmbedding(
                            assetID: assetID,
                            vector: result.fullFeatureVector
                        )
                    }
                } else {
                    persisted.signals.removeValue(forKey: assetID)
                    persisted.cropHints.removeValue(forKey: assetID)
                    fullEmbeddings.removeValue(forKey: assetID)
                    // WHY it could not be read decides HOW it heals — the
                    // worker decided it, on the same two facts the serial loop
                    // used. On a pass that was allowed the network and still
                    // came back empty, something went wrong and a bounded
                    // retry is right. On a local-only pass, nothing went wrong
                    // at all: the pixels are in iCloud and this asset is
                    // simply owed a trip to the deferred queue.
                    persisted.ioFailureReasons[assetID] =
                        result.failureReason ?? Self.deferredFetchReason
                }
                persisted.checkpoint.scoredAssetIDs.insert(assetID)
                notePassHeartbeat()
                try? await persistence.appendVisionCheckpoint(
                    assetID: assetID,
                    signal: persisted.signals[assetID],
                    cropHint: persisted.cropHints[assetID],
                    failureReason: persisted.ioFailureReasons[assetID],
                    hasCameraMake: cameraMetadataUpdates[assetID],
                    savedFromWeb: stagedSavedFromWeb[assetID]
                )
                // WORKER-seconds, not wall-clock. Recorded here so the totals
                // stay in plan order, but measured inside the worker — so
                // `app.vision` legitimately exceeds the elapsed time of the
                // pass now, and the ratio between them is the width the phone
                // actually achieved. That ratio is what the device trace should
                // be read for.
                await StageProfiler.shared.record(
                    "app.vision",
                    duration: result.visionDuration,
                    itemCount: 1
                )
                // Every 64 assets: about twenty lines before the gate opens, which
                // is enough to see the RATE and whether it decays as the phone
                // heats up — the term no Mac measurement can contain.
                if scoredThisPass.isMultiple(of: 64) {
                    await FirstOpenTrace.shared.mark("asset.progress", [
                        "completed": Double(scoredThisPass),
                        "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                        "planned": Double(passPlannedCount),
                    ])
                    // FRONT-LOADING. The queue banks the opening's sentences
                    // from minute zero, in whatever cool minutes the scan
                    // has — the 0819 trace shows the coolest minutes are the
                    // FIRST ones, and the old design threw them away. One
                    // bounded bite per commit window, yielding to scoring:
                    // the 0812 bar (scan throughput, loading-screen UI) is
                    // the law the bite size answers to.
                    kickDescribeWorker()
                }

                // Stream the first usable feed aggressively, then progressively
                // amortize full Core reruns and atomic snapshots. Per-asset Vision
                // progress is already protected by the append-only journal. Once
                // the user is inside the feed, only the coarse stride remains:
                // every rerun there is a visible append, not a rebuild.
                let completed = scoredThisPass

                // PUBLISH BETWEEN RERUNS, NOT ONLY AT THEM.
                //
                // `posts` is `queue.prefix(publishedDepth(...))` and
                // `publishedDepth` grows continuously with `scoredAssetIDs.count` —
                // but the feed only re-reads it when `persistedStateRevision`
                // changes, and on the indexing path that happens only inside
                // `apply(_:)`. So the screen sampled a continuously-growing number
                // about six times across the whole pass, and he sat at the same
                // bottom for hundreds of assets of work with posts already built
                // and waiting in the queue behind it.
                //
                // Nothing is assembled here and the array is not touched, so this
                // cannot move a locked post and cannot shorten the feed: the cap is
                // monotone in `scoredAssetCount`. It only lets the reader see depth
                // the policy had already granted them.
                if persisted.feedState.streamingReveal?.isOpen == true {
                    let depth = StreamingRevealPolicy.publishedDepth(
                        assembledCount: persisted.feedState.queue.count,
                        scoredAssetCount: persisted.checkpoint.scoredAssetIDs.count,
                        plannedAssetCount: revealPlannedAssetCount,
                        visionPassComplete: revealVisionPassComplete,
                        seenDepth: persisted.feedState.streamingReveal?.seenDepth ?? 0,
                        configuration: Self.pipelineConfiguration
                    )
                    if depth > lastPublishedDepth {
                        lastPublishedDepth = depth
                        // A DEEPER PREFIX IS NOT A DIFFERENT PAGE. Nothing is
                        // assembled here and the queue is not touched — this
                        // publish exists only so the screen re-reads a cap that
                        // grew — so every page already planned is planned
                        // correctly, and throwing the whole-feed plan away to
                        // rebuild it identically is a cost paid inside `body`
                        // while he is scrolling. The sibling site on the page
                        // turn (`didShowPost`) has said this since the runway
                        // was added; this one, which fires several times a
                        // second through the whole first pass, had not.
                        // `plannedPages` rebuilds on its own when it is asked
                        // for a post the plan does not know, which is exactly
                        // what a deeper prefix produces.
                        publishPersistedState(pageGeometryChanged: false)
                        // Posts published between reruns used to reach the screen
                        // wearing template copy until the NEXT rerun re-armed the
                        // writer; margin 24 makes that window a screenful deep.
                        kickDescribeWorker()
                    }
                }
                // Rerun points grow GEOMETRICALLY past the opening cadence. The
                // pipeline is O(n²), so evenly spaced reruns spend most of their
                // total cost near the end where each pass is dearest; a ×1.3
                // schedule covers the same ground for roughly a third of the
                // redundant CPU, and the final full rerun after the loop is
                // unchanged — the finished feed is identical.
                // Once the reveal gate is eligible but hasn't opened, reruns
                // tighten to every 48 assets: the gate needs two consecutive
                // assemblies, and on the geometric schedule those could sit
                // hundreds of assets apart — the user would wait at a full bar.
                //
                // AND IT ONLY MEANS ANYTHING IF THE GATE CAN OPEN.
                //
                // Every term below was written for a pass that reveals
                // mid-scan. Under the hold the gate opens at COMPLETION, so
                // "eligible but not yet open" — once true — stayed true for
                // the entire rest of the pass, and the 48-asset cadence it
                // guards became the schedule. Counted in his own 0819 trace:
                // 253 `rerun.start` marks in the full-roll session, stepping
                // by 48 from asset 3,552 to 13,632, each one a full-library
                // pipeline run and a 34 MB atomic rewrite of the index,
                // against the ~18 the geometric schedule asks for. It is not
                // a slow scan with a bug in it; it IS the bug in the scan.
                let awaitingFirstReveal = FirstPassRevealHold
                    .confirmationCadenceApplies(holdIsActive: holdIsActive)
                    && completed > 240
                    && persisted.checkpoint.lastCompletedAt == nil
                    && persisted.feedState.streamingReveal?.isOpen != true
                    && calibrationReady
                    && persisted.checkpoint.scoredAssetIDs.count >= eligibilityTarget
                // THE OPENING CADENCE ONLY PAYS WHEN THE GATE CAN ACTUALLY OPEN.
                //
                // Fifteen wholesale rebuilds fire below `completed = 240` — at 4, 8,
                // 12, 16, 20, 24, then every 24 up to 240. Each re-runs every
                // pipeline stage over the WHOLE library from scratch (a provisional
                // index discards the retained queue outright) and is followed by an
                // atomic rewrite of the entire index, which is 34 MB on his roll.
                // On a first pass the reveal gate cannot open below
                // `eligibilityTarget` — 1,200 scored — so all fifteen are rebuilds
                // whose result is thrown away, paid for out of the eighteen-minute
                // wait he actually complained about.
                //
                // They are NOT dead in general, and that is why this is a condition
                // rather than a deletion: on a RELAUNCH mid-pass `scoredThisPass`
                // restarts at 0 while `scoredAssetIDs.count` is already high, and
                // then this same dense cadence is exactly what re-opens his feed in
                // seconds instead of minutes. The arithmetic, not the schedule,
                // decides.
                //
                // When the gate is out of reach the cadence thins to every 96
                // rather than stopping: the loading screen's story counter is fed
                // by these reruns, and a counter frozen for four minutes reads as a
                // hang. The progress hairline is per-asset and unaffected.
                let revealWithinReach =
                    persisted.checkpoint.scoredAssetIDs.count + 240
                        >= eligibilityTarget
                // The reader outrunning the feed overrides every backoff:
                // one forced rerun per starvation event (the flag is a
                // timestamp compared against the last rerun start, so a
                // parked thumb cannot spin the scheduler).
                let readerPressure = readerStarvedAt > lastRerunStartedAt
                // Armed by the reveal below, read at this function's single
                // exit — so the asset that opened the gate is COMMITTED (its
                // signals, its checkpoint line, its embedding) before the pass
                // stands down. Ending the pass before that commit would make
                // the reveal cost an asset every time.
                var demoteAfterReveal = false
                // CORE OWNS THIS SCHEDULE NOW, for the same reason it owns the
                // eligibility target: every branch below costs a full-library
                // pipeline run and a 34 MB atomic rewrite, and while the
                // expression lived here nothing on the Mac could count how
                // many of them a 15,000-asset pass actually performs. The
                // 0819 trace could — 253 of them — which is a late and
                // expensive place to learn it.
                let shouldRerun = PassRerunSchedule.shouldRerun(
                    PassRerunSchedule.Inputs(
                        completed: completed,
                        nextRerunAt: nextRerunAt,
                        hasStableFirstFeed: hasStableFirstFeed,
                        revealWithinReach: revealWithinReach,
                        readerPressure: readerPressure,
                        awaitingFirstReveal: awaitingFirstReveal
                    )
                )
                if shouldRerun {
                    nextRerunAt = PassRerunSchedule.advanced(
                        nextRerunAt: nextRerunAt,
                        completed: completed
                    )
                    lastRerunStartedAt = .now
                    notePassHeartbeat()
                    await FirstOpenTrace.shared.mark("rerun.start", [
                        "completed": Double(completed),
                        "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                    ])
                    applyCameraMetadataUpdates(&cameraMetadataUpdates)
                    // THE OPENING BUYS ITS TEXT BACK, BEFORE THE ASSEMBLY THAT
                    // WILL SPEAK IT. This is the rerun that can open the gate,
                    // and the words are minted by the PIPELINE — the text gate
                    // reads at post generation — so a full-resolution read that
                    // lands afterwards cannot reach this assembly's captions.
                    // Bounded to the queue's own opening; see
                    // `upgradeOpeningTextReads`.
                    if awaitingFirstReveal {
                        await upgradeOpeningTextReads(count: 8)
                    }
                    output = await runPipeline()
                    apply(output)
                    await savePersisted()
                    notePassHeartbeat()
                    // The refusal reason the last trace could only guess at:
                    // whether the gate stayed shut for calibration, evidence, or
                    // confirmation is now one line per rerun.
                    await FirstOpenTrace.shared.mark("rerun.done", [
                        "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                        "queue": Double(persisted.feedState.queue.count),
                        // See `queueGeneration`: did this rerun rebuild the
                        // feed, or only deepen it?
                        "gen": Double(queueGeneration),
                        "published": Double(posts.count),
                        "open": persisted.feedState.streamingReveal?.isOpen == true ? 1 : 0,
                        "calibReady": calibrationReady ? 1 : 0,
                        "eligibility": Double(eligibilityTarget),
                        "streak": Double(persisted.feedState.streamingReveal?.eligibleStreak ?? 0),
                    ])
                    // The reveal gate opened mid-pass: the bar completes, the
                    // opening gets its captions, and the user lands in the
                    // feed. Indexing continues behind it; the footer says so.
                    if phase == .indexing,
                       persisted.feedState.streamingReveal?.isOpen == true {
                        indexingProgress = 1.0
                        // THE HEADLINE NUMBER. `up` here minus `up` at `launch`
                        // is first-open wall-clock on the device — the figure this
                        // project has quoted for months and never once measured.
                        await FirstOpenTrace.shared.mark("reveal.open", [
                            "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                            "planned": Double(revealPlannedAssetCount),
                            "queue": Double(persisted.feedState.queue.count),
                            "published": Double(posts.count),
                        ])
                        await FirstOpenTrace.shared.markStageTotals(
                            "stage.totals.reveal",
                            totals: await StageProfiler.shared.totalsSnapshot()
                        )
                        // Heroes that changed between the last awaiting rerun
                        // and this one: their full-resolution text lands on
                        // disk now, so the next rerun's assembly and the
                        // queue behind the reader both read it. Free when
                        // nothing changed — an already-upgraded frame is a
                        // no-op.
                        await upgradeOpeningTextReads(count: 8)
                        phase = .ready
                        await FirstOpenTrace.shared.mark("phase.ready")
                        indexingProgress = nil
                        // The reader is in; the queue writes BEHIND them —
                        // reader-ahead first, opening next, backlog last, all
                        // one worker with one admission gate. This is the
                        // whole of what the storefront bloom, the afterglow
                        // and the reader-ahead window used to be.
                        kickDescribeWorker(from: output)
                        // AND THE PHONE GOES BACK TO THE READER.
                        //
                        // `launchIndex` gives the WHOLE pass one priority, and
                        // awaiting a detached task escalates it to the awaiting
                        // task's — so the `.utility` choice `runPipeline` makes
                        // for a reader who has their feed is inert while the
                        // pass around it is `.userInitiated`. A `Task`'s
                        // priority cannot be lowered after the fact, so the
                        // only lever is to END this pass at the next commit
                        // boundary and let the defer's `pendingIndexReason`
                        // re-enter `launchIndex`, which now sees
                        // `phase == .ready` and asks for `.utility`. Same
                        // reason, same checkpoint, same remaining plan — a
                        // continuation, not a restart.
                        //
                        // Not while cancelled or backgrounded: relaunching into
                        // a suspending process is how this file gets jettisoned
                        // (see the `isSceneActive` guard in the defer).
                        if !RuleSwitches.isDisabled("indexing.demoteAfterReveal"),
                           !Task.isCancelled, passGen == passGeneration,
                           isSceneActive {
                            demoteAfterReveal = true
                        }
                    } else if phase == .ready,
                              persisted.feedState.streamingReveal?.isOpen == true {
                        // Later reruns during the same streamed pass: newly
                        // revealed posts get the same treatment. Posts he has
                        // already reached are protected by `reachedPostIDs` — a
                        // better caption is never worth words changing under a
                        // thumb.
                        kickDescribeWorker(from: output)
                    }
                }
                return demoteAfterReveal ? .demoteAfterReveal : nil
            }

            // Fill the lanes, then keep them full: one completion in, one
            // dispatch out, with everything the buffer can release committed
            // in between. The buffer bound is what stops a stalled head — a
            // twelve-frame video, a rerun that runs the whole pipeline — from
            // letting the plan run ahead of the fold into memory.
            while inFlight < scoringWidth(), dispatchNext() {}
            while inFlight > 0 {
                guard let finished = await group.next() else { break }
                inFlight -= 1
                buffer.insert(finished, at: finished.sequence)
                while let ready = buffer.nextReady() {
                    if let stop = await commit(ready) {
                        interruption = stop
                        break
                    }
                }
                if interruption != nil {
                    // Commit nothing further, and stop the lanes. The assets
                    // thrown away here are simply not in `scoredAssetIDs`,
                    // which is the same state the serial loop left when it
                    // returned mid-iteration: the next pass scores them again.
                    abandonedAtInterruption = inFlight + buffer.count
                    buffer.abandon()
                    group.cancelAll()
                    break
                }
                while inFlight < scoringWidth(),
                      buffer.count < 2 * scoringWidth(),
                      dispatchNext() {}
            }
        }

        switch interruption {
        case .atBoundary:
            prefetched.values.forEach { $0.cancel() }
            await FirstOpenTrace.shared.mark("pass.cancelled", [
                "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                "abandoned": passGen != passGeneration ? 1 : 0,
            ])
            // A zombie must not write the snapshot over its replacement's.
            if passGen == passGeneration {
                await savePersisted()
            }
            return
        case .workerCancelled:
            await savePersisted()
            return
        case .demoteAfterReveal:
            // The pass is not over — it is changing gear. Everything scored so
            // far is in the checkpoint, so the relaunch resumes from exactly
            // here; the prefetches belong to a plan cursor that is about to be
            // rebuilt, so they are cancelled like any other early return.
            prefetched.values.forEach { $0.cancel() }
            await savePersisted()
            // The defer below is what actually relaunches, and only for the
            // generation's current owner — the same route a library change
            // already takes. `retainPendingIndexReason` so a HIGHER reason
            // raised while this pass ran (a manual rebuild) still wins.
            retainPendingIndexReason(reason)
            passDemotionRelaunch = true
            await FirstOpenTrace.shared.mark("pass.demote", [
                "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                "planned": Double(passPlannedCount),
                "abandoned": Double(abandonedAtInterruption),
            ])
            return
        case nil:
            break
        }

        // THE TAIL IS A PASS TOO, and until 0819 it was the part of the pass
        // that could not be stopped. Everything above this line asks whether
        // it has been abandoned — the scoring loop asks at every commit, the
        // interruption switch above is built from the answers — and then the
        // tail ran two multi-minute backfills and a full rebuild without
        // asking once. A pass cancelled anywhere in here went on to stamp
        // `lastCompletedAt` and run the finishing stage on behalf of a feed
        // its replacement was already rebuilding.
        //
        // Between stages only, which is all cooperative cancellation needs to
        // be: a backfill loop already breaks on `Task.isCancelled` at each
        // frame, so the longest a cancelled pass now runs is one Core rebuild
        // — bounded, harmless, and paid for once.
        if await passShouldLeave(passGen: passGen, at: "cameraHeaders") { return }
        await backfillCameraHeaders(into: &cameraMetadataUpdates)
        applyCameraMetadataUpdates(&cameraMetadataUpdates)
        if await passShouldLeave(passGen: passGen, at: "textReads") { return }
        await backfillTextReads()

        if await passShouldLeave(passGen: passGen, at: "finalRebuild") { return }
        visionPassAttemptedAll = true
        output = await runPipeline()
        apply(output)
        // The last door before the completion stamp, which is the one write
        // in this function a zombie must never make: `lastCompletedAt` is how
        // every other mechanism in the app decides the first pass is over.
        if await passShouldLeave(passGen: passGen, at: "completion") { return }
        // Read BEFORE the stamp: this is the transition the bloom hangs off,
        // and after the next line every pass looks like a completed one.
        let isFirstCompletion = persisted.checkpoint.lastCompletedAt == nil
        persisted.checkpoint.lastCompletedAt = .now
        // The upgrade this pass was carrying is paid for.
        libraryUpgradeAssetCount = 0
        await FirstOpenTrace.shared.mark("pass.complete", [
            "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
            "assets": Double(persisted.assets.count),
            "queue": Double(persisted.feedState.queue.count),
        ])
        await FirstOpenTrace.shared.markStageTotals(
            "stage.totals.complete",
            totals: await StageProfiler.shared.totalsSnapshot()
        )
        await flushDescribeTally("describe.tally.complete")
        // Stamp the draft's clock BEFORE anything reads `feedIsProvisional`
        // below: this pass is the only place the deferred count can have
        // moved, and whether it moved is what decides if the draft is still
        // live or has simply been waiting for a network that is not coming.
        noteDeferredDraftProgress()
        // THE FINISHING STAGE — the "bit longer" loading he asked for by
        // name, where the paywall will sit. ASSEMBLY PLUS TOP-UP now, not a
        // thermal sprint: the queue has been banking the opening's sentences
        // since minute zero of the scan (see the front-loading kick in the
        // commit path), so by this line most of the evidence already exists.
        // What is left: top up whatever the scan's cool minutes did not
        // cover, run the pipeline ONCE more so the editor, the walls and the
        // caption laws judge the opening with evidence, then win the words.
        // Every wait in here is the queue's own cancellation-honest cooling,
        // and every budget is counted in looks, not wall-seconds.
        if isFirstCompletion,
           !RuleSwitches.isDisabled("reveal.holdForFinishing"),
           !persisted.feedState.queue.isEmpty {
            // THE STAGE HAS ONE PHASE NOW. It used to have two — bank the
            // evidence, rebuild, then WIN THE WORDS with whatever cooling
            // budget was left — and the second one is what the whole
            // apparatus was built around. The words are decided at ranking
            // time from the fact sheet, so the stage's only remaining job is
            // the evidence the assembly stands on.
            indexingStatus = "Finishing your feed"
            openingIsFinishing = true
            // 1. TOP-UP THE BANK: opening heroes and members still owed a
            // sentence.
            let evidence = await drainDescribeQueue(
                lookBudget: FinishingCoolPolicy.evidenceLookBudget(
                    configuration: Self.pipelineConfiguration
                ),
                keepResidentOnBudgetSpent: false,
                coolingCeilingSeconds: nil,
                openingOnly: true
            )
            // 2. THE ASSEMBLY: the judgment the sentences feed. One rebuild —
            // the editor trims, the verdict convicts, the walls read
            // witnesses — so the queue the reveal publishes is the one those
            // rules approved.
            output = await runPipeline()
            apply(output)
            openingIsFinishing = false
            await FirstOpenTrace.shared.mark(
                "finishing.done",
                [
                    "looks": Double(evidence.looks),
                    "banked": Double(evidence.banked),
                    "queue": Double(persisted.feedState.queue.count),
                    "laps": Double(evidence.laps),
                    "rearms": Double(evidence.rearms),
                    "loads": Double(evidence.weightLoads),
                ],
                text: ["stop": evidence.stop.rawValue]
            )
            await flushDescribeTally("describe.tally.finishing")
        }
        // The pass is complete: the queue IS the full-pass feed, everything
        // is revealed, and the streaming bookkeeping retires.
        //
        // UNLESS ASSETS ARE STILL DEFERRED AND THE DRAFT IS STILL LIVE. Then
        // the pass is over but the library is not, and retiring the reveal
        // here would hand the deferred pass an append-only feed — see
        // `feedIsProvisional`. The lock stays alive, holding exactly what the
        // reader has read, and everything past their thumb stays a draft
        // until the missing quarter comes home — or until the draft times
        // out, after which this feed is simply the feed.
        if !feedIsProvisional {
            persisted.feedState.streamingReveal = nil
            revealedSpecsByID.removeAll()
        } else if persisted.feedState.streamingReveal?.isOpen != true {
            // A pass that never streamed (it finished before the gate could
            // open, or this is a later pass) still needs the lock alive, and
            // an open lock with seenDepth 0 locks nothing.
            var reveal = persisted.feedState.streamingReveal
                ?? StreamingRevealState()
            reveal.isOpen = true
            persisted.feedState.streamingReveal = reveal
        }
        await savePersisted()
        indexingProgress = nil
        if posts.isEmpty {
            phase = .emptyLibrary
        } else {
            // A LATER completion can still land in front of a waiting reader:
            // a small roll never streams, so the loading screen is up right
            // here. The first completion's words were won in the finishing
            // stage above; a later completion tops up whatever posts are new,
            // WITHOUT cooling — the reader is waiting, the stamps on
            // everything they have met are final, and a mostly-finished queue
            // makes this drain a no-op.
            // A LATER completion used to stop here and write the words for
            // whatever posts were new. There are none to write; the words
            // arrived with the posts.
            hasStableFirstFeed = true
            phase = .ready
        }
        await refreshTimings()
        // The same single worker the streamed path arms, so a pass that
        // revealed early does not end up with two sweeps walking the same
        // queue. (The weights are now fetched at the TOP of this function —
        // see `startVisionModelDownloadIfNeeded`.)
        kickDescribeWorker(from: output)
    }

    func checkpointNow() async {
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        await savePersisted()
    }

    /// THE ONE DOOR THE INDEX GOES OUT THROUGH.
    ///
    /// There were twelve, and all twelve were `try? await persistence.save(…)`
    /// — an expression whose entire meaning is "if this fails, say nothing and
    /// keep going". For an encoding error that is defensible; the state is
    /// re-derivable and the next save is seconds away. For a full disk it is
    /// the worst possible behaviour: the pass keeps scoring against a
    /// checkpoint that is never landing, the trace records a healthy run, and
    /// the next launch resumes from whatever the last successful write
    /// happened to be — so the user re-scans their whole library on every
    /// launch, for ever, and is never told why. Nothing anywhere in this app
    /// could name that state.
    ///
    /// One funnel, so the failure has somewhere to be recorded and the
    /// recovery has somewhere to be noticed. The `try?` semantics are
    /// preserved deliberately — a save that fails must not take a scoring pass
    /// down with it — but "swallowed" is now "swallowed and counted".
    @discardableResult
    func savePersisted() async -> Bool {
        do {
            try await persistence.save(persisted)
            if storageIsFull {
                storageIsFull = false
                await FirstOpenTrace.shared.mark("save.recovered")
            }
            return true
        } catch {
            let outOfRoom = Self.isOutOfRoom(error)
            if outOfRoom != storageIsFull { storageIsFull = outOfRoom }
            await FirstOpenTrace.shared.mark(
                "save.failed",
                ["full": outOfRoom ? 1 : 0],
                text: ["error": String(describing: error)]
            )
            return false
        }
    }

    /// Whether a save failed for want of room, from either side of the write.
    ///
    /// `insufficientStorage` is the floor refusing before it commits — the
    /// path that keeps the last good index intact. `NSFileWriteOutOfSpace` is
    /// the volume refusing mid-write, which is still possible: the floor asks
    /// the disk a moment before it writes, and a photo import or a system
    /// download can take the room in between.
    private static func isOutOfRoom(_ error: Error) -> Bool {
        if case PersistenceError.insufficientStorage = error { return true }
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain
            && nsError.code == NSFileWriteOutOfSpaceError
    }

    func setSceneActive(_ active: Bool) {
        let wasActive = isSceneActive
        isSceneActive = active
        // THE CLOCK BEHIND `FeedOpenPolicy`, stamped on the way out rather than
        // on the way in: what the next launch needs to know is when this
        // session ENDED. Written on `.inactive` as well as `.background`, so a
        // control-centre swipe leaves the same mark a real exit does — both are
        // the last moment the reader was looking at the feed.
        if !active {
            UserDefaults.standard.set(
                Date().timeIntervalSince1970,
                forKey: Self.lastActiveAtDefaultsKey
            )
        }
        // Returning to the foreground restarts the sweep the departure broke.
        // `describeSilentPosts` bails when the scene goes inactive (the GPU is
        // not ours to hold in the background) and the worker then finishes —
        // and nothing else re-armed it until the next launch, so one trip to
        // the home screen used to cost the whole session its descriptions.
        // Cheap when there is nothing left to do: the worker walks the queue,
        // finds every stamp finished, and stops.
        if active, !wasActive, phase == .ready {
            kickDescribeWorker()
        }
    }

    /// Blocks until the reader has left the pager alone for a beat. Deferral
    /// only — nothing is cancelled, the sweep just waits out the thumb.
    private func waitForReaderIdle() async {
        while !Task.isCancelled {
            let quiet = Date().timeIntervalSince(lastReaderTurnAt)
            if quiet >= 1.2 { return }
            try? await Task.sleep(nanoseconds: UInt64(max(0.2, 1.3 - quiet) * 1_000_000_000))
        }
    }

    /// Holds a background-task assertion across one describer evaluation. An
    /// in-flight Metal command buffer killed because the app left the
    /// foreground fails the buffer, and MLX turns a failed buffer into an
    /// uncatchable C++ throw on Metal's completion thread — the other half of
    /// the mid-scroll crash family. The assertion buys the seconds one
    /// evaluation needs to land whole.
    private func withGPULifeline<T: Sendable>(_ body: () async -> T) async -> T {
        let application = UIApplication.shared
        var token = UIBackgroundTaskIdentifier.invalid
        token = application.beginBackgroundTask(withName: "replay.describe") {
            if token != .invalid {
                application.endBackgroundTask(token)
                token = .invalid
            }
        }
        defer {
            if token != .invalid {
                application.endBackgroundTask(token)
                token = .invalid
            }
        }
        return await body()
    }

    /// True when new photos arrived while the feed was frozen. Settings offers
    /// the explicit rebuild; nothing happens without the user asking.
    var hasPendingLibraryChanges: Bool {
        _ = persistedStateRevision
        return persisted.checkpoint.hasDeferredLibraryChange
    }

    func rebuildFeedNow() {
        launchIndex(reason: .manual)
    }

    /// A PhotoKit change arrived. See `LibraryChangeCoalescer` for why this
    /// does not simply relaunch: on his 0813 trace eight of these land in
    /// 7.57 seconds and none of them is a photo he took.
    private func noteLibraryChange() {
        guard !RuleSwitches.isDisabled("app.libraryChangeDebounce") else {
            launchIndex(reason: .libraryChange)
            return
        }
        let wait = libraryChangeCoalescer.secondsToWait(
            arrivalAt: ProcessInfo.processInfo.systemUptime
        )
        libraryChangeTask?.cancel()
        libraryChangeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.libraryChangeTask = nil
            self.libraryChangeCoalescer.serviced()
            // Re-checked HERE, not only on arrival: the burst outlives the
            // notification that started it, and Start Over can land the app
            // back on the intro inside the window. Indexing past the intro is
            // the one thing that guard has always been for.
            guard self.phase != .needsPermission,
                  self.photoAuthorization == .authorized
                    || self.photoAuthorization == .limited
            else { return }
            self.launchIndex(reason: .libraryChange)
        }
    }

    /// Drops an armed burst on the floor — permission loss and Start Over.
    /// `serviced()` too, so the next arrival gets a full window rather than
    /// inheriting a ceiling that is already spent.
    private func cancelPendingLibraryChange() {
        libraryChangeTask?.cancel()
        libraryChangeTask = nil
        libraryChangeCoalescer.serviced()
    }

    /// Spawns an indexing pass and retains its handle, so Start Over can
    /// cancel a live pass instead of racing it.
    private func launchIndex(reason: IndexReason) {
        // The PASS's own priority, not just the pipeline stage inside it.
        // `await Task.detached(...).value` escalates the detached task to the
        // awaiting task's priority, so a `.utility` pipeline awaited from a
        // `.userInitiated` pass runs at `.userInitiated` regardless. The reader
        // holding a finished feed is the case that has to yield.
        let priority: TaskPriority = phase == .ready ? .utility : .userInitiated
        // ONE LAUNCH PER TURN. `isIndexing` cannot see a pass that has been
        // CREATED and has not yet entered `indexLibrary` — the flag is set by
        // the pass itself, one actor hop later — so two calls in the same
        // synchronous turn both read `false` and both make a task. That is
        // not a rare interleaving: the intro's grant sets `phase = .indexing`,
        // whose `didSet` starts a pass, and then starts one itself (see
        // `requestPhotoPermission`); a cold launch races `start()` against the
        // scene going active. Both shapes are in the owner's 0821 trace, 0.03
        // seconds apart.
        //
        // The duplicate is not harmless. The second task to enter meets the
        // `!isIndexing` guard and returns — but `indexTask` points at THAT
        // one, so Start Over's drain and the watchdog's handoff both cancel a
        // task that has already finished and never touch the pass that is
        // actually running. The two mechanisms this file has for stopping a
        // pass are defeated by an ordinary double tap.
        //
        // `PassLaunchGate` (Core) states it over the window the flag cannot
        // see; the reason can still be RAISED into the in-flight launch, so a
        // manual rebuild arriving a hop after an initial one is carried by the
        // task already made rather than by a second one.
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
                     "manual": 3, "exclusionsChanged": 4][reason.rawValue] ?? 9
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
            // A LAUNCH INTO A LIVE PASS MUST NOT TAKE THE LIVE PASS'S HANDLE.
            // `indexTask` exists so Start Over can cancel a live pass instead
            // of racing it (see its declaration) — but every launch overwrote
            // it, and a launch arriving while a pass runs is one that
            // `indexLibrary` turns straight back at a guard. After any burst
            // the handle pointed at that no-op, so Start Over cancelled
            // nothing, its drain loop finished immediately, and the pass it
            // existed to stop went on mutating and re-saving the state being
            // wiped.
            //
            // The call still goes through `indexLibrary` unchanged: which
            // guard turns it back is not this function's business, and the
            // choice between "defer and flag" and "retain the reason" belongs
            // to the conditions there. Only the handle is withheld.
            Task(priority: priority) { await indexLibrary(reason: reason) }
        case .start:
            passLaunchInFlight = reason
            indexTask = Task(priority: priority) { [weak self] in
                guard let self else { return }
                // Cleared HERE, on the far side of the hop, because the whole
                // point of the flag is the window between the task existing
                // and the pass entering. Read rather than assumed: a
                // higher-priority reason may have been raised into it while
                // this task waited for its first resumption.
                let carried = self.passLaunchInFlight ?? reason
                self.passLaunchInFlight = nil
                await self.indexLibrary(reason: carried)
            }
        }
    }

    /// R7-1's noticer. Called on every `.active` transition and every 30 s
    /// while the app is frontmost with an unfinished first index: if the pass
    /// is dead, relaunch it; if its heartbeat is stale past any legitimate
    /// single await, abandon it (generation bump — the zombie exits at its
    /// next boundary) and relaunch. Cheap, idempotent, and inert once the
    /// first pass has completed.
    func ensurePassAlive() {
        // A refusal here names itself. This guard declined silently through
        // an entire open-phone night; the trace could show that nothing
        // happened but not WHY. Cause bits: 1 = pass already complete,
        // 2 = no photo authorization, 4 = phase not indexing/ready,
        // 8 = an abandoned pass is still unwinding (see the cause-2 branch).
        var declined = 0.0
        if persisted.checkpoint.lastCompletedAt != nil { declined += 1 }
        if !(photoAuthorization == .authorized || photoAuthorization == .limited) {
            declined += 2
        }
        if !(phase == .indexing || phase == .ready) { declined += 4 }
        // THE HANDOFF OWNS THE RELAUNCH — FOR A BOUNDED WHILE.
        //
        // Without this bit the fix below would build the race it exists to
        // remove: the handoff clears `isIndexing` so a replacement CAN start,
        // and this function runs every thirty seconds, so a drain outliving
        // one tick would be met by the `!isIndexing` branch launching a pass
        // beside the one the handoff is about to launch.
        //
        // And the ceiling is not decoration. The pass being drained is the one
        // just declared hung, and `Task.value` on a non-throwing task waits as
        // long as the task takes — so a pass that genuinely never returns
        // would hold this bit forever and leave the session with NO pass at
        // all, which is a worse failure than the race. Past the ceiling the
        // handoff loses its claim and the ordinary `!isIndexing` relaunch
        // below takes over: exactly the behaviour that shipped before this
        // change, arrived at deliberately and only after a real attempt to
        // hand over cleanly. The handoff notices it was superseded and stands
        // down.
        if passHandoffTask != nil,
           let startedAt = passHandoffStartedAt,
           ContinuousClock.now - startedAt < .seconds(Self.passDrainCeilingSeconds) {
            declined += 8
        }
        guard declined == 0 else {
            let cause = declined
            Task { await FirstOpenTrace.shared.mark("ensure.declined", ["cause": cause]) }
            return
        }
        if !isIndexing {
            // THIS ARM IS NOT THE WATCHDOG, AND CALLING IT ONE COST A NIGHT.
            //
            // It fired under the name `pass.watchdog-relaunch` with cause 1
            // for its whole life, and cause 1 means only "no pass is running
            // and one should be" — the ordinary starter, reached from the
            // scene going active, from `phase`'s `didSet`, from a PhotoKit
            // callback. The hang detector is the OTHER arm, below, and it has
            // never been able to fire without a two-minute silence.
            //
            // Read as a watchdog it was a hang detector firing 0.1 seconds
            // into a process, which is impossible, so the 0821 forensics went
            // looking for a stale heartbeat that does not exist. What had
            // actually happened was a Start Over: the owner wiped his index,
            // the intro's grant set `phase = .indexing`, and this line
            // faithfully started the pass the wipe had asked for. The trace
            // recorded the starter and not the wipe, so the only visible
            // event was a "watchdog" re-planning a scored roll.
            //
            // So the two arms now have two names, and this one carries the
            // facts that tell an ordinary start from a suspicious one: how
            // many passes this process has already run, and whether the state
            // was wiped under it.
            let passes = Double(passesEnteredThisProcess)
            let wiped = wipedThisProcess ? 1.0 : 0.0
            Task {
                await FirstOpenTrace.shared.mark(
                    "pass.ensure-launch",
                    ["cause": 1, "passes": passes, "wiped": wiped]
                )
            }
            launchIndex(reason: .initial)
        } else if let heartbeat = lastPassHeartbeat,
                  ContinuousClock.Instant.now - heartbeat > .seconds(120) {
            // The slowest legitimate single await (a 12-frame video score, a
            // full-format metadata load) is far under a minute, and every
            // stage that can outlast one now beats through it — the two
            // backfills per frame read, the rebuild per Core stage, a chosen
            // wait per slice (see `notePassHeartbeat`). The measured worst
            // silence on the owner's healthy 2,614-asset run was 22 seconds.
            // Two minutes is still a hang.
            //
            // CANCEL, THEN WAIT. THEN ASK AGAIN.
            //
            // The 0819 relaunch did the first of those three and none of the
            // others, and every part of the damage came from what it skipped.
            // Cancellation in Swift is a request, not a stop: the abandoned
            // pass kept running, finished seven seconds later, and spent those
            // seconds writing shared state that its replacement — already
            // launched, already rebuilding the same feed — was writing too.
            // Then its finishing stage executed on a cancelled task and burned
            // the entire opening-caption allowance on sleeps that returned
            // instantly (see `FinishingCoolPolicy`).
            //
            // So the replacement is not launched from here at all. The
            // generation bump makes the old pass a zombie whose `defer` will
            // decline to touch anything; its handle is taken so nothing else
            // can drain it; and the relaunch happens on the far side of
            // `await`ing it dead. One pass at a time is the whole point of
            // `indexTask`, and this was the one caller that did not honour it
            // — `startOverFromScratch` has drained correctly all along.
            passGeneration &+= 1
            let abandoned = indexTask
            indexTask = nil
            abandoned?.cancel()
            // Cleared here, as it always was, so the ceiling in the decline
            // above has an ordinary relaunch to fall through to if this
            // handoff never comes back. The bit-8 claim is what keeps that
            // door shut while the drain is honestly in progress.
            isIndexing = false
            // The abandoned pass's `defer` declines to clean up (it is a
            // zombie now), so its claim on "what is being served" is released
            // here or never — and a stale claim would have the gate drop the
            // replacement as a duplicate of a pass nobody is running.
            passRunningReason = nil
            passHasReadTheLibrary = false
            let abandonedAt = ContinuousClock.now
            passHandoffStartedAt = abandonedAt
            passHandoffTask = Task { [weak self] in
                await FirstOpenTrace.shared.mark(
                    "pass.watchdog-relaunch",
                    ["cause": 2]
                )
                // Nil only if a live pass somehow never took the handle. The
                // generation bump still condemns it, so the wait is skipped
                // rather than the abandonment.
                if let abandoned { await abandoned.value }
                guard let self else { return }
                // Only if this handoff is still the one on duty. A Start Over
                // clears the claim out from under a drain it does not want the
                // result of, and must not have a later handoff's claim cleared
                // by this one arriving late.
                if self.passHandoffStartedAt == abandonedAt {
                    self.passHandoffTask = nil
                    self.passHandoffStartedAt = nil
                }
                // THREE WAYS THE RELAUNCH IS NO LONGER OURS TO MAKE, all of
                // them things that can only be known now and not two minutes
                // ago — which is the entire argument for asking again on this
                // side of the drain instead of launching before it.
                //
                // `completed`: the corpse finished on its way out, which is
                // exactly what happened on 0819 seven seconds after it was
                // declared hung. Relaunching over a completed first pass
                // rebuilds a feed the reader is already holding.
                // `superseded`: something started a pass while we waited —
                // the decline's ceiling giving up on us, a library change, a
                // rebuild the reader asked for by hand.
                // `Task.isCancelled`: Start Over is wiping everything, and a
                // relaunch after the wipe is the one thing it exists to stop.
                let completed = self.persisted.checkpoint.lastCompletedAt != nil
                let superseded = self.isIndexing
                let relaunches = !completed && !superseded && !Task.isCancelled
                let drained = abandonedAt.duration(to: .now)
                await FirstOpenTrace.shared.mark("pass.handoff", [
                    // How long a cancelled pass actually takes to stop, which
                    // is the number that says whether the cooperative checks
                    // in `passShouldLeave` are placed where they need to be.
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

    /// Whether this pass has been abandoned and should stop where it stands.
    ///
    /// The two ways a pass dies, asked as one question: the task was cancelled
    /// (Start Over, or the watchdog's handoff), or the generation moved on
    /// underneath it (the watchdog's abandonment, which is what makes a zombie
    /// safe to leave running). The scoring loop asks both at every commit and
    /// turns the answer into a `PassInterruption`; this is the same question
    /// for the stages that have no loop to ask it in.
    ///
    /// Whatever was scored is saved on the way out — none of it is wrong, and
    /// the next pass resumes from it — but only by the generation's current
    /// owner. A zombie writing its snapshot over its replacement's is the
    /// failure `.atBoundary` above already guards against, and there is no
    /// reason for a second exit to learn it the hard way.
    private func passShouldLeave(passGen: Int, at stage: String) async -> Bool {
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

    private func startPassWatchdogIfNeeded() {
        guard passWatchdogTask == nil else { return }
        passWatchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                if self.persisted.checkpoint.lastCompletedAt != nil {
                    self.passWatchdogTask = nil
                    return
                }
                if self.isSceneActive { self.ensurePassAlive() }
            }
        }
    }

    /// The factory reset behind Settings → Start Over: cancel any running
    /// pass, wait for it to fully unwind, delete every persisted file, drop
    /// every in-memory cache, and land on the intro screen exactly as a
    /// fresh install would. Nothing survives — that is the feature.
    func startOverFromScratch() async {
        // THE LOUDEST THING THIS APP CAN DO, AND IT DID IT IN SILENCE.
        //
        // Start Over cancels the running pass, deletes the index and empties
        // the queue — and until 0821 it wrote nothing to the trace, so every
        // launch it happened in read as an unexplained catastrophe: a
        // checkpoint that loaded 2,564 scored, a pass that stopped mid-tail
        // for no stated reason, and a "watchdog" re-planning the whole roll
        // seconds later. Three launches of the owner's real trace were read
        // that way for a night. What it cost was not the rescan — he asked
        // for that — it was the night spent hunting a hang detector that had
        // never fired.
        //
        // Marked BEFORE the drain, with what is about to be discarded, so the
        // line lands even if the process dies inside the wipe.
        await FirstOpenTrace.shared.mark("state.startover", [
            "assets": Double(persisted.assets.count),
            "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
            "signals": Double(persisted.signals.count),
            "queue": Double(persisted.feedState.queue.count),
            "complete": persisted.checkpoint.lastCompletedAt != nil ? 1 : 0,
            "indexing": isIndexing ? 1 : 0,
        ])
        wipedThisProcess = true
        // Nil FIRST: the indexing pass's defer relaunches a pending reason
        // on unwind, which would resurrect indexing mid-wipe.
        pendingIndexReason = nil
        // A launch that has been made and has not entered the pass yet is
        // held in `indexTask` and drained below; the claim it left behind
        // would otherwise turn the intro's own grant into a dropped duplicate.
        passLaunchInFlight = nil
        passRunningReason = nil
        passHasReadTheLibrary = false
        // Same reasoning, one step earlier in the chain: a coalesced burst
        // armed seconds before the tap would fire mid-wipe and relaunch. The
        // wipe itself moves photos out from under PhotoKit's observer, so
        // there is always one armed.
        cancelPendingLibraryChange()
        // Nothing about the pass being wiped may describe the pass that
        // replaces it — least of all "the reader is already in the feed".
        passDemotionRelaunch = false
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        // A WATCHDOG HANDOFF IS A RELAUNCH THAT HAS NOT HAPPENED YET, and it
        // holds no handle the drain below can find — `indexTask` is nil for
        // the whole of a handoff, by construction, so the loop that follows
        // would sail straight past it and the wipe would be followed by the
        // pass it was waiting to start.
        //
        // Cancelled and released rather than awaited. Awaiting it would mean
        // Start Over inheriting the drain's wait on a pass already suspected
        // of never returning, and there is nothing in that wait Start Over
        // wants: the generation bump has already made the old pass unable to
        // touch anything, and the handoff's `Task.isCancelled` check is what
        // stops the relaunch. The claim is cleared here so the next legitimate
        // pass is not held off by a handoff nobody is waiting for any more.
        passHandoffTask?.cancel()
        passHandoffTask = nil
        passHandoffStartedAt = nil
        // A cancelled pass saves its checkpoint on the way out (that save
        // predates the wipe below, so it is deleted with everything else).
        // The defer can still relaunch once; drain until no task remains.
        while let task = indexTask {
            indexTask = nil
            task.cancel()
            await task.value
            // The pass's defer may have relaunched into `indexTask`; the
            // loop drains whatever it finds until none remains.
            pendingIndexReason = nil
        }
        // The background caption worker holds an assembly of the feed being
        // wiped; left running it would describe and re-caption posts that no
        // longer exist.
        pendingDescribeAssembly = nil
        describeWorkPending = false
        describeWorkerTask?.cancel()
        describeWorkerTask = nil
        playback.pause()
        photoLibrary.stopAllCaching()
        photoLibrary.setSiblingFallbacks([:])

        persisted = await persistence.wipeAllState()
        rebuildAssetIndex()
        isMuted = false
        hashtagsEnabled = false
        exportWatermarkEnabled = true
        playback.setMuted(false)
        fullEmbeddings.removeAll()
        latestPipelineOutput = nil
        hasStableFirstFeed = false
        visionPassAttemptedAll = false
        calibrationSampleIDs = []
        calibrationPlannedIDs = []
        passPlannedCount = 0
        revealedSpecsByID.removeAll()
        // The "already captioned" lock lives on the posts now
        // (`PostSpec.captionStamp`), and Start Over discards the queue, so
        // there is nothing to clear here beyond what the reader has reached.
        reachedPostIDs.removeAll()
        indexingProgress = nil
        indexingStatus = "Reading photo metadata"
        clearVisiblePostRequest()
        publishPersistedState()

        // Authorization itself cannot be un-granted programmatically, so the
        // intro's "Choose photos" proceeds straight through on tap — which
        // is the point: the full first-launch flow, replayed at will.
        phase = .needsPermission
        await FirstOpenTrace.shared.mark("state.wiped")
    }

    /// Why a post became the visible one. The lock follows the READER, and
    /// these two are not the same event.
    enum PostActivation {
        /// A thumb moved. This is a read.
        case readerTurn
        /// The feed put the post on screen by itself: the pager's `onAppear`,
        /// or a rebuilt queue reconciling the visible post. Nobody has done
        /// anything yet.
        case automatic
    }

    /// The reader settled on the loading card itself: the feed has run out
    /// under his thumb. settle() used to drop this event on the floor (the
    /// card is not a post page), which silenced the starvation signal at the
    /// exact moment it mattered. It now demands a rerun and marks the trace.
    func didReachFeedTail() {
        lastReaderTurnAt = Date()
        guard !firstPassComplete else { return }
        readerStarvedAt = Date()
        Task { await FirstOpenTrace.shared.mark("reader.tail", [
            "posts": Double(posts.count),
        ]) }
    }

    func didShowPost(
        id: String,
        previousID: String? = nil,
        activation: PostActivation = .readerTurn
    ) {
        // `posts` IS NOT A STORED ARRAY. Every read of it runs
        // `StreamingRevealPolicy.publishedDepth` and then copies that prefix
        // out of the queue, and this function — which runs on every page turn,
        // under his thumb — read it a dozen times. Two locals, because the
        // published depth is not constant across the body: everything before
        // `lockRevealThroughSeenPost` sees the depth the turn arrived with,
        // and the lock can GROW it.
        let postsOnArrival = posts
        guard let index = postsOnArrival.firstIndex(where: { $0.id == id })
        else { return }
        lastReaderTurnAt = Date()
        // Within a handful of posts of the tail, the reader is about to
        // starve — that is rerun pressure NOW, not at the next scheduled
        // backoff point.
        if activation == .readerTurn, index + 6 >= postsOnArrival.count,
           !firstPassComplete {
            readerStarvedAt = Date()
        }
        for assetID in postsOnArrival[index].orderedAssetIDs {
            persisted.feedState.lastShownPositions[assetID] = index
        }
        // OPENING THE APP IS NOT READING IT. While the feed is still a draft
        // — a local-only pass with a quarter of the roll waiting in iCloud —
        // the automatic activation of the visible post banks nothing and
        // locks nothing. It used to do both, on `onAppear`, before a thumb
        // had moved: `markSeen(throughDepth: 1)` spent the opening occasion
        // and `recordSeen(depth: 1)` pinned `queue[0]` forever, so a user who
        // launched the app once and put the phone down had promised position
        // 0 away to a feed built without the missing quarter. The reader's
        // first actual page turn starts both.
        //
        // A settled library is unaffected: nothing is going to rewrite the
        // feed under them, so there is nothing to protect them from.
        let isReaderRead = activation == .readerTurn || !feedIsProvisional
        if isReaderRead {
            // The one place the app can honestly say a telling was told. Runs
            // on every page turn, not only during the streamed first pass: a
            // post can still leave the queue afterwards (hard filters,
            // unavailable media), and an occasion the reader has already been
            // shown should not come back around as if it were new.
            persisted.feedState = RefreshEngine.markSeen(
                throughDepth: index + 1,
                in: persisted.feedState
            )
        }
        lockRevealThroughSeenPost(at: index, activation: activation)
        // RE-READ, deliberately. The lock above can advance
        // `streamingReveal.seenDepth`, which is an input to
        // `publishedDepth` — so the feed the rest of this turn works against
        // is a different (never shorter) array than the one it arrived with,
        // and `depthNow` below exists precisely to notice that.
        let posts = self.posts
        // THE RUNWAY RE-ARMS ON THE PAGE TURN ITSELF. The reader-margin floor
        // grows with `seenDepth`, and while the indexing loop runs it
        // republishes within ~half a second anyway — but with the pass paused
        // (backgrounded and resumed, or finished-for-the-session) the loop is
        // not there to notice, and the reader would walk to the end of a
        // frozen floor exactly as he did this morning. One revision bump when
        // the floor actually moved, and the caption worker re-arms so nothing
        // newly published reaches the screen wearing template copy.
        let depthNow = posts.count
        if depthNow > lastPublishedDepth {
            lastPublishedDepth = depthNow
            publishPersistedState(pageGeometryChanged: false)
            kickDescribeWorker()
        }
        // THE MODEL FOLLOWS THE THUMB. The queue's first priority class is
        // the posts inside the margin ahead of it, so a page turn near
        // unwritten words is a kick — and only then, because this runs on
        // every swipe, under the thumb, and a `false` here must cost nothing.
        if readerIsNearUndescribedPosts(at: index) {
            kickDescribeWorker()
        }
        let previousIndex = previousID.flatMap { previous in
            posts.firstIndex(where: { $0.id == previous })
        }
        let direction: ScrollDirection
        if let previousIndex {
            direction = index > previousIndex ? .forward : .backward
        } else {
            direction = .stationary
        }
        let openingIDs = posts.compactMap(\.orderedAssetIDs.first)
        photoLibrary.updateCachingWindow(
            orderedAssetIDs: openingIDs,
            currentIndex: index,
            // A fixed, display-ready pixel envelope keeps the cache independent
            // of deprecated global screen state and covers current large iPhones.
            targetSize: CGSize(width: 1_320, height: 2_868),
            direction: direction
        )

        // Only the opening page's clip may become active here. A video deeper
        // in the carousel is prepared silently as "next" and is promoted by
        // prepareSequenceMedia when its page actually scrolls on screen —
        // never before (audio used to leak in early).
        let openingID = posts[index].orderedAssetIDs.first
        let currentVideo = openingID.flatMap {
            assetRecord(for: $0)?.mediaType == .video ? $0 : nil
        }
        let nextVideo = posts[index].orderedAssetIDs.dropFirst().first {
            assetRecord(for: $0)?.mediaType == .video
        } ?? posts[appSafe: index + 1]?.orderedAssetIDs.first {
            assetRecord(for: $0)?.mediaType == .video
        }
        var trims = posts[index].videoTrims
        if let nextPost = posts[appSafe: index + 1] {
            trims.merge(nextPost.videoTrims) { current, _ in current }
        }
        playback.prepareVideos(
            currentAssetID: currentVideo,
            nextAssetID: nextVideo,
            trims: trims
        )
        playback.transitionMusic(to: playbackMusicURL(for: posts[index]))
        // Page swipes only move scroll-position bookkeeping; a long debounce
        // keeps full-state snapshots off the paging path entirely.
        saveSoon(afterSeconds: 8)
    }

    // MARK: - Where the reader was inside a post

    /// THE CAROUSEL POSITION THE VIEW CANNOT KEEP.
    ///
    /// `PagerPageCell.prepareForReuse` drops the hosting configuration, which
    /// destroys the entire SwiftUI tree and every `@State` inside it. That is
    /// deliberate and stays — a recycled cell still drawing the previous post's
    /// photograph is a worse defect, and it is what the reuse policy was
    /// written for — but roughly three cells are ever alive, so a reader who
    /// swipes four posts on and four back finds every carousel wound back to
    /// its first page. The frame they had chosen inside a nine-photograph
    /// story is gone, and so is the clip they had paged to.
    ///
    /// So the position lives out here, where reuse cannot reach it. Bounded at
    /// fifty and evicted oldest-first, because this is a convenience for the
    /// reader's own neighbourhood and not a history of their session: the
    /// entries that fall off are the posts furthest behind the thumb.
    ///
    /// `@ObservationIgnored` on purpose — it is read imperatively when a page
    /// appears, and a view that redrew because some other post's carousel moved
    /// would be a new cost for no reason.
    @ObservationIgnored private var carouselPages: [String: Int] = [:]
    @ObservationIgnored private var carouselPageOrder: [String] = []
    private static let carouselPageMemory = 50

    func carouselPage(for postID: String) -> Int {
        carouselPages[postID] ?? 0
    }

    func recordCarouselPage(_ index: Int, for postID: String) {
        guard index >= 0 else { return }
        // Page 0 is what an unremembered post already returns, so recording it
        // for the first time would spend a slot to say nothing. Recording it
        // for a post that HAS a memory is a real move and overwrites.
        guard index != 0 || carouselPages[postID] != nil else { return }
        guard carouselPages.updateValue(index, forKey: postID) == nil else {
            return
        }
        carouselPageOrder.append(postID)
        guard carouselPageOrder.count > Self.carouselPageMemory else { return }
        let evicted = carouselPageOrder.removeFirst()
        carouselPages.removeValue(forKey: evicted)
    }

    func prepareSequenceMedia(post: PostSpec, mediaIndex: Int) {
        guard post.orderedAssetIDs.indices.contains(mediaIndex) else { return }
        let postIndex = posts.firstIndex(where: { $0.id == post.id })
        let previousOpeningID = postIndex.flatMap { index in
            posts[appSafe: index - 1]?.orderedAssetIDs.first
        }
        let nextOpeningID = postIndex.flatMap { index in
            posts[appSafe: index + 1]?.orderedAssetIDs.first
        }
        var cachingSequence: [String] = []
        if let previousOpeningID {
            cachingSequence.append(previousOpeningID)
        }
        let currentOffset = cachingSequence.count
        cachingSequence.append(contentsOf: post.orderedAssetIDs)
        if let nextOpeningID {
            cachingSequence.append(nextOpeningID)
        }
        photoLibrary.updateCachingWindow(
            orderedAssetIDs: cachingSequence,
            currentIndex: currentOffset + mediaIndex,
            targetSize: CGSize(width: 1_320, height: 2_868),
            direction: .stationary
        )

        let currentID = post.orderedAssetIDs[mediaIndex]
        let currentVideo = assetRecord(for: currentID)?.mediaType == .video
            ? currentID
            : nil
        let nextVideo = post.orderedAssetIDs.dropFirst(mediaIndex + 1).first {
            assetRecord(for: $0)?.mediaType == .video
        }
        playback.prepareVideos(
            currentAssetID: currentVideo,
            nextAssetID: nextVideo,
            trims: post.videoTrims
        )
    }

    /// A VOICEOVER PAGE TURN IS A PAGE TURN.
    ///
    /// It arrives here instead of through the pan recogniser, and for its whole
    /// life that difference was the whole difference: the request went out
    /// through the same channel the app's own moves use, the pager classified
    /// it `.automatic`, and so a reader who navigates the feed entirely by
    /// rotor never banked a telling, never advanced `seenDepth`, and never
    /// locked a single post. Their feed was free to be rebuilt underneath them
    /// forever — the one promise this product makes, withheld from exactly the
    /// readers who cannot check it by eye.
    func accessibilityPage(from id: String, edge: Edge) {
        guard let index = posts.firstIndex(where: { $0.id == id }) else { return }
        let destination: Int
        switch edge {
        case .bottom, .trailing:
            destination = min(posts.count - 1, index + 1)
        case .top, .leading:
            destination = max(0, index - 1)
        }
        requestedVisibleActivation = .readerTurn
        requestedVisiblePostID = posts[destination].id
    }

    /// "Back to the top", from the closing card. A tap, but not a READ: it is
    /// the reader leaving the end of the feed, not arriving at post 0, and
    /// banking the opening occasion for it would spend a telling nobody asked
    /// to be told.
    func requestBackToTop() {
        requestedVisibleActivation = .automatic
        requestedVisiblePostID = posts.first?.id
    }

    /// Consumed by the pager once it has moved. The activation is cleared with
    /// the request so a later automatic move cannot inherit a reader's turn.
    func clearVisiblePostRequest() {
        requestedVisiblePostID = nil
        requestedVisibleActivation = .automatic
    }

    func toggleLike(_ post: PostSpec) {
        if persisted.feedState.likedPostIDs.contains(post.id) {
            persisted.feedState.likedPostIDs.remove(post.id)
        } else {
            persisted.feedState.likedPostIDs.insert(post.id)
        }
        // A HEART IS NOT A PAGE. `FeedPagePlanner.plan` reads orderedAssetIDs,
        // layout, archetype, frame geometry and mediaType — a like is none of
        // them — so rebuilding the whole-feed plan here recomputed something
        // byte-identical, on the main actor, in response to a double tap. The
        // rerank below still publishes properly if it moves the queue.
        publishPersistedState(pageGeometryChanged: false)
        saveSoon()
        Task { await rerankCurrentIndex() }
    }

    func isLiked(_ post: PostSpec) -> Bool {
        _ = persistedStateRevision
        return persisted.feedState.likedPostIDs.contains(post.id)
    }

    func hide(post: PostSpec) {
        persisted.preferences.hiddenPostIDs.insert(post.id)
        persisted.feedState.queue.removeAll { $0.id == post.id }
        pruneRevealAfterRemoval()
        publishPersistedState()
        saveSoon()
        Task { await rerankCurrentIndex() }
    }

    /// A revealed post the user explicitly removed must leave the reveal
    /// bookkeeping too, or the pin-restore path would resurrect it.
    private func pruneRevealAfterRemoval() {
        guard var reveal = persisted.feedState.streamingReveal else { return }
        let liveIDs = Set(persisted.feedState.queue.map(\.id))
        reveal.revealedPostIDs.removeAll { !liveIDs.contains($0) }
        persisted.feedState.streamingReveal = reveal
        revealedSpecsByID = revealedSpecsByID.filter { liveIDs.contains($0.key) }
    }

    func neverShowMedia(in post: PostSpec) {
        persisted.feedState.hiddenAssetIDs.formUnion(post.orderedAssetIDs)
        persisted.feedState.queue.removeAll {
            !$0.orderedAssetIDs.allSatisfy { !persisted.feedState.hiddenAssetIDs.contains($0) }
        }
        pruneRevealAfterRemoval()
        publishPersistedState()
        saveSoon()
        Task { await rerankCurrentIndex() }
    }

    func localMediaBecameUnavailable(assetID: String) {
        guard persisted.ioFailureReasons[assetID] == nil else { return }
        // Record the failure for the next indexing pass to retry — and do
        // nothing else. This used to strip the asset's signals and tear its
        // post out of the live queue, which meant one transient iCloud
        // hiccup mid-scroll banished a memory from every future feed AND
        // mutated the feed under the user's thumb. A failed frame shows its
        // ambient placeholder for the rest of the session; the retry pass
        // heals it.
        persisted.ioFailureReasons[assetID] = "local-bytes-became-unavailable-offline"
        saveSoon()
    }

    func refresh(_ post: PostSpec) {
        // A refresh replaces the post's spec (new seed, possibly new id) —
        // legal on a settled feed, but mid-first-pass it would fight the
        // reveal gate's stability bookkeeping for no benefit.
        guard !isIndexing else {
            presentedError = "Your feed is still being built — try again in a moment."
            return
        }
        Task {
            let input = makePipelineInput()
            let output = await Task.detached(priority: .userInitiated) {
                ReplayPipeline.run(input)
            }.value
            let attempt = UInt64(
                (persisted.feedState.tellingHistory[post.provenance.clusterID]?.count ?? 0) + 1
            )
            let seed = post.seed &+ attempt &* 0x9E37_79B9
            do {
                guard let refreshed = try await Task.detached(priority: .userInitiated, operation: {
                    try ReplayPipeline.refresh(
                        postID: post.id,
                        output: output,
                        input: input,
                        seed: seed
                    )
                }).value else {
                    presentedError = "This story has no sufficiently different telling yet."
                    return
                }
                // `refreshed.state` descends from `input.feedState`, which
                // `makePipelineInput()` loaded with `hiddenPostIDs` so Core
                // could exclude before ranking. That field is an INPUT the App
                // hands down on every pass; the truth lives in
                // `persisted.preferences.hiddenPostIDs`. Persisting it here
                // would create a second, stale copy that nothing refreshes —
                // the exact drift that made `apply()`'s second ranking pass
                // wrong for years, reappearing in the one path that assigns
                // the whole state instead of field by field. Clear it on the
                // way out; `makePipelineInput()` refills it from preferences.
                var refreshedState = refreshed.state
                refreshedState.hiddenPostIDs = nil
                persisted.feedState = refreshedState
                applyCropHintsAndHardFilters()
                publishPersistedState()
                await savePersisted()
                didShowPost(id: refreshed.post.id)
            } catch {
                presentedError = error.localizedDescription
            }
        }
    }

    func toggleMuted() {
        setMuted(!isMuted)
    }

    func setMuted(_ value: Bool) {
        isMuted = value
        playback.setMuted(value)
        persistPreferences()
    }

    func persistPreferences() {
        recordPreferences()
        saveSoon()
    }

    /// The in-memory half of `persistPreferences`, with no disk write.
    ///
    /// Typing a name used to call `persistPreferences` on every change, and
    /// `saveSoon` is an atomic rewrite of the whole index — 13 MB on his phone,
    /// once per pause in typing. Moving the trigger to `onSubmit`/`onDisappear`
    /// alone fixed the writes and introduced a worse bug: neither fires when
    /// the app is terminated or jetsammed with the sheet open, so a name typed
    /// and not submitted was simply lost.
    ///
    /// So the two costs are separated instead. Every keystroke lands the value
    /// in `persisted`, which is what `checkpointNow()` on backgrounding writes;
    /// the expensive part is left to the moments that genuinely mean "done".
    func recordPreferences() {
        persisted.preferences.isMuted = isMuted
        persisted.preferences.hashtagsEnabled = hashtagsEnabled
        persisted.preferences.exportWatermarkEnabled = exportWatermarkEnabled
        let names = ownerNames
        persisted.preferences.ownerNames = names.isEmpty ? nil : names
    }

    func exportAndShare(_ post: PostSpec) async {
        guard exportingPostID == nil else { return }
        exportingPostID = post.id
        defer { exportingPostID = nil }
        do {
            var images: [String: CGImage] = [:]
            var videos: [String: VideoExportAsset] = [:]
            for id in post.orderedAssetIDs {
                if let local = await photoLibrary.localCGImage(
                    assetID: id,
                    longestSide: 1_920
                ) {
                    images[id] = local.image
                }
                if assetRecord(for: id)?.mediaType == .video,
                   let asset = await photoLibrary.localAVAsset(assetID: id) {
                    videos[id] = VideoExportAsset(asset: asset)
                }
            }
            let artifact = try await exporter.export(
                spec: post,
                images: images,
                videoAssets: videos,
                // THE SAME SUBJECT GEOMETRY THE FEED CROPS BY. Until this
                // existed the export passed `faceRects: []` into the crop
                // solver, so the one rule that refuses — a window that would
                // cut through somebody's head — could never fire on a file
                // the reader shares.
                subjects: Dictionary(
                    uniqueKeysWithValues: post.orderedAssetIDs.compactMap { id in
                        templateFrame(for: id)?.hint.map { (id, $0) }
                    }
                ),
                trackURL: musicLibrary?.url(for: post.trackID),
                watermark: exportWatermarkEnabled,
                copyAtTop: copyShouldMoveToTop(for: post)
            )
            shareItem = ShareItem(url: artifact.url)
        } catch {
            presentedError = error.localizedDescription
        }
    }

    func versionTapped() {
        inspectorTapCount += 1
        if inspectorTapCount >= 5 {
            inspectorTapCount = 0
            inspectorPresented = true
        }
    }

    func presentLimitedLibraryPicker() {
        guard let controller = Self.topViewController() else { return }
        photoLibrary.presentLimitedLibraryPicker(from: controller)
    }

    func assetRecord(for id: String) -> AssetRecord? {
        _ = persistedStateRevision
        return assetsByStableID[id]
    }

    func accessibilityLabel(forAssetID id: String) -> String {
        guard let asset = assetRecord(for: id) else { return "Photo" }
        let media = asset.mediaType == .video ? "Video" : "Photo"
        return "\(media) from \(asset.creationDate.formatted(date: .long, time: .omitted))"
    }

    func musicLabel(forTrackID id: String) -> String {
        musicLibrary?.tracks.first { $0.id == id }?.attribution
            ?? id.replacingOccurrences(of: "-", with: " ").capitalized
    }

    /// Feed playback prefers songs the user dropped into Documents/Music.
    /// `PostSpec.trackID` and every export keep the licensed bundled track, so
    /// personal files never enter recipes, persistence, or shared artifacts.
    func playbackMusicURL(for post: PostSpec) -> URL? {
        if let personal = musicLibrary?.personalTrack(
            forTrackID: post.trackID,
            seed: post.seed
        ) {
            return personal.url
        }
        return musicLibrary?.url(for: post.trackID)
    }

    func playbackMusicLabel(for post: PostSpec) -> String {
        if let personal = musicLibrary?.personalTrack(
            forTrackID: post.trackID,
            seed: post.seed
        ) {
            return personal.displayName
        }
        return musicLabel(forTrackID: post.trackID)
    }

    var personalMusicCount: Int {
        musicLibrary?.personalTracks.count ?? 0
    }

    var bundledMusicCount: Int {
        musicLibrary?.tracks.count ?? 0
    }

    func copyShouldMoveToTop(for post: PostSpec) -> Bool {
        let faces = post.orderedAssetIDs.flatMap {
            persisted.signals[$0]?.faceRects ?? []
        }
        let bottomOverlap = faces.reduce(0.0) { partial, face in
            partial
                + max(0, min(0.38, face.y + face.height) - max(0, face.y))
                    * face.width
        }
        let topOverlap = faces.reduce(0.0) { partial, face in
            partial
                + max(0, min(1, face.y + face.height) - max(0.64, face.y))
                    * face.width
        }
        // When neither zone is perfect, use the one that obscures the least
        // total face area across the complete recipe.
        return bottomOverlap > topOverlap
    }

    func refreshTimings() async {
        stageTimings = await StageProfiler.shared.snapshot()
        stageTotals = await StageProfiler.shared.totalsSnapshot()
    }

    func exportIndexSnapshot() async {
        do {
            let snapshot = anonymizedSnapshot()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let url = FileManager.default.temporaryDirectory
                .appending(path: "Replay-Index-\(Int(Date().timeIntervalSince1970)).json")
            try encoder.encode(snapshot).write(to: url, options: [.atomic, .completeFileProtection])
            shareItem = ShareItem(url: url)
        } catch {
            presentedError = error.localizedDescription
        }
    }

    /// EXIF head-reads attempted per pass. Local reads of a few kilobytes,
    /// a few milliseconds each when they succeed and a fast refusal when the
    /// original is in iCloud.
    private static let cameraHeaderBackfillBudget = 800

    /// Earn `hasCameraMetadata` for the assets that still have no verdict —
    /// a slice per pass, ROTATING.
    ///
    /// THE ROTATION IS THE FIX. This walked `persisted.assets` from the front
    /// every pass and stopped after 800 attempts, and an asset whose original
    /// lives in iCloud fails the read every time — so on a library where most
    /// originals are evicted, every pass re-attempted the same first 800
    /// unreadable assets and nothing past them was ever tried. His phone came
    /// back with a verdict on 1,211 of 5,004 assets (24%) after a COMPLETED
    /// pass, skewed 821 false / 390 true, because the only assets it could
    /// answer for were the small local files. Nulling the field costs the feed
    /// 30 covered clusters and 7 junk frames (measured offline against the
    /// same library), so this is the largest single input divergence between
    /// what the harness scores and what he holds.
    ///
    /// Rotating means the whole roll is attempted over a handful of passes,
    /// and — because an original that comes home from iCloud becomes readable
    /// — it also re-attempts, which is exactly the opportunistic upgrade the
    /// field needs. Unreadable stays `nil`, never `false`: nil corroborates
    /// nothing, false condemns, and condemning every evicted photograph is
    /// how a junk wall eats somebody's memories.
    private func backfillCameraHeaders(into updates: inout [String: Bool]) async {
        retireStaleVideoCameraHeaders()
        let unresolved = persisted.assets.filter { record in
            record.hasCameraMetadata == nil
                && updates[record.stableID] == nil
                && persisted.checkpoint.scoredAssetIDs.contains(record.stableID)
        }
        guard !unresolved.isEmpty else {
            persisted.checkpoint.cameraHeaderCursor = 0
            return
        }
        // The cursor indexes this pass's unresolved list, which shrinks as
        // assets earn a verdict, so resumption is approximate — deliberately.
        // The property that matters is that consecutive passes start in
        // different places, and a slice that resolves 800 of several thousand
        // shifts the list by far less than it advances.
        var index = (persisted.checkpoint.cameraHeaderCursor ?? 0) % unresolved.count
        var attempts = 0
        while attempts < Self.cameraHeaderBackfillBudget,
              attempts < unresolved.count {
            if Task.isCancelled { break }
            let record = unresolved[index]
            index = (index + 1) % unresolved.count
            attempts += 1
            // EIGHT HUNDRED HEADER READS IS NOT ONE AWAIT. Silent, this loop
            // was a third of the two-minute blind spot the 0819 watchdog
            // mistook for a hang — see `notePassHeartbeat`. One beat per
            // header read, which is the unit of progress the budget is
            // counted in.
            notePassHeartbeat()
            if let hasMake = await photoLibrary.hasCameraMake(
                assetID: record.stableID
            ) {
                updates[record.stableID] = hasMake
            }
        }
        persisted.checkpoint.cameraHeaderCursor = index
    }

    /// The version of the camera-header reader whose stored verdicts are
    /// trusted. Bump it when the reader learns to answer something it used to
    /// answer WRONGLY — not when it merely gets faster or reads more.
    ///
    /// 2: `videoHasCameraMake` stopped reading the make off whatever PhotoKit
    ///    felt like handing back. It used to go through `localAVAsset`, which
    ///    asks for `.fastFormat` of `.current` — a transcode, or an
    ///    `AVComposition` assembled from a render — and neither can carry the
    ///    QuickTime `mdta` make. It then recorded a confident `false`.
    static let cameraHeaderReaderVersion = 2

    /// Give the fixed reader one chance at the videos the broken one condemned.
    ///
    /// ONLY VIDEOS, ONLY ONCE, AND ONLY BACK TO `nil`. Videos because that is
    /// where the reader was wrong and the still path was never in question;
    /// once because the stamp is persisted with the clear, so a launch loop
    /// cannot keep re-nulling a roll; and back to `nil` rather than to a guess
    /// because `nil` is the value that convicts nothing — the wall keeps its
    /// conservative reading and `CameraHeaderPrior` fills the probe feature
    /// from provenance while the backfill works its way round to re-reading
    /// the original for real.
    ///
    /// The cost of being wrong here is bounded and self-healing: an asset put
    /// back to `nil` is exactly an asset the app has not looked at yet, which
    /// is the state 76% of his roll is in already.
    private func retireStaleVideoCameraHeaders() {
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
        // Those records are unresolved again, so start the rotation at the
        // front rather than resuming into a list that has changed under it.
        persisted.checkpoint.cameraHeaderCursor = 0
        rebuildAssetIndex()
    }

    /// The longest side asked of a local original when reading its text.
    /// 2048 is the resolution every OCR caption this project has reported was
    /// measured at.
    nonisolated static let textReadLongestSide: CGFloat = 2048
    /// Below this, a second decode is not an upgrade worth having: the
    /// scoring pass already read at 512.
    nonisolated private static let textReadMinimumUpgrade: Double = 1024
    /// Frames re-read per pass, when their original was not local the first
    /// time. Each is a local fetch plus one recognition request.
    private static let textReadBackfillBudget = 400

    /// Read the text off a real rendition of the original, when the original
    /// is on the phone.
    ///
    /// Measured over his 4,978 originals: the identical Vision read at 512 px
    /// (the device's scoring resolution) keeps 52% of the lines the 2048 px
    /// read finds and 25% of them verbatim, and 306 frames go from having
    /// text to having none. Regenerating with the 512 px read changes the copy
    /// on 28 of 150 posts built from identical frames — 'Summer Session,
    /// documented' becomes 'kept, deliberately'. Coverage does not move; the
    /// captions that make a page feel like it knows what it is a picture of
    /// do.
    ///
    /// Only frames that showed some text at 512 pay for this. A frame with no
    /// text geometry and no reading has nothing to upgrade, and a second
    /// decode of every photograph in the library is a budget nobody agreed to.
    /// The honest limit of that rule is that a frame whose text was too small
    /// to see AT ALL at 512 is never revisited — the cost of finding those is
    /// the whole library, twice.
    private func upgradeTextRead(for assetID: String, record: AssetRecord) async {
        guard let signal = persisted.signals[assetID] else { return }
        guard let upgrade = await Self.upgradedTextRead(
            signal: signal,
            record: record,
            photoLibrary: photoLibrary,
            vision: vision
        ) else { return }
        persisted.signals[assetID]?.recognizedText =
            upgrade.lines.isEmpty ? nil : upgrade.lines
        persisted.signals[assetID]?.textReadLongestSide = upgrade.longestSide
    }

    /// The same read, as a pure function of one analysis — the form the
    /// scoring workers use.
    ///
    /// It used to read the signal back out of `persisted.signals` two lines
    /// after writing it there: a main-actor round trip for a value the caller
    /// was already holding. Every guard depends only on the fresh signal and
    /// the asset record, so a worker can evaluate all of them where the pixels
    /// already are and hand the fold nothing but the answer. Exactly one
    /// implementation, so the backfill and the loop can never disagree about
    /// what an upgrade is.
    private nonisolated static func upgradedTextRead(
        signal: VisionSignals,
        record: AssetRecord,
        photoLibrary: PhotoLibraryAdapter,
        vision: VisionAdapter
    ) async -> (lines: [RecognizedTextLine], longestSide: Double)? {
        // One definition, in ReplayCore, for all three places that ask this —
        // and its documentation carries the measurement that says why the
        // reading half of the union cannot be dropped.
        guard signal.hasTextEvidence else { return nil }
        let originalLongSide = Double(max(record.pixelWidth, record.pixelHeight))
        let alreadyRead = signal.textReadLongestSide ?? 0
        // Nothing to gain: either the frame was already read at the best
        // resolution it has, or its original is not much bigger than the
        // derivative Vision scored.
        guard alreadyRead < textReadMinimumUpgrade,
              originalLongSide >= textReadMinimumUpgrade
        else { return nil }
        guard let image = await photoLibrary.localHighResolutionCGImage(
            assetID: record.stableID,
            longestSide: textReadLongestSide
        ) else { return nil }
        let deliveredLongSide = Double(max(image.width, image.height))
        // PhotoKit can hand back a smaller local rendition than it was asked
        // for. A read is only an upgrade if the pixels actually arrived; if
        // they did not, the field stays where it is and the frame is picked
        // up again by `backfillTextReads` on a later pass.
        guard deliveredLongSide > max(alreadyRead, textReadMinimumUpgrade - 1)
        else { return nil }
        let start = ContinuousClock.now
        let lines = await vision.recognizeText(in: image)
        await StageProfiler.shared.record(
            "app.text-read",
            duration: start.duration(to: .now),
            itemCount: 1
        )
        return (lines, deliveredLongSide)
    }

    /// The opening posts' hero frames, read at full resolution before the
    /// words that will be frozen on them are written.
    ///
    /// Deferring the second read costs the shipped feed nothing — membership,
    /// order and junk all measured identical (R3 §3.2) — but it can cost
    /// CAPTION COPY, and there is exactly one place that copy cannot heal. A
    /// post the reader reaches during the first pass freezes its words forever
    /// (`reachedPostIDs`), so a marquee sign only legible at 2048 px would be
    /// lost on precisely the posts that matter most. Everything they do not
    /// reach heals: the backfill re-reads it and the next rerun re-captions it.
    ///
    /// So the opening buys its fidelity back, bounded: at most `count` reads,
    /// hero frames only, about three seconds, paid inside a wait the user is
    /// already sitting in.
    ///
    /// THE QUEUE, NOT `posts` — before the gate opens the published prefix is
    /// empty, and this has to run BEFORE the assembly that speaks these words:
    /// the text gate reads at post generation, so a read landing afterwards
    /// reaches the next rerun's captions, not this one's. Repeats are free —
    /// an already-upgraded frame fails the `textReadLongestSide` guard and
    /// costs nothing.
    private func upgradeOpeningTextReads(count: Int) async {
        // Only when the loop deferred. On a completed index every one of these
        // was read inline at its scoring moment.
        guard persisted.checkpoint.lastCompletedAt == nil else { return }
        var heroes: Set<String> = []
        for post in persisted.feedState.queue.prefix(count) {
            if Task.isCancelled { return }
            guard let heroID = post.orderedAssetIDs.first,
                  heroes.insert(heroID).inserted,
                  let record = assetRecord(for: heroID)
            else { continue }
            // The same read as `backfillTextReads`, on the same clock, inside
            // a rerun rather than the tail — and it beats for the same reason.
            notePassHeartbeat()
            await upgradeTextRead(for: heroID, record: record)
        }
    }

    /// One asset's worth of pixels-to-verdicts work, computed off the main
    /// actor and carried home for the fold to commit.
    ///
    /// Nothing in here can be observed by anything else in the app until the
    /// fold writes it, which is what makes four of them at once safe:
    /// `VisionAdapter` is an actor with no mutable state at all, PhotoKit's
    /// image manager is documented thread-safe and already `nonisolated`, and
    /// the EXIF head-read carries its own lock discipline.
    private struct ScoredAsset: Sendable {
        /// Dispatch order — which is plan order — and the key the fold
        /// commits by.
        let sequence: Int
        let assetID: String
        /// nil when the read failed; `failureReason` says why.
        let signals: VisionSignals?
        let cropHint: CropHint?
        let fullFeatureVector: [Float]
        /// The high-resolution re-read, when this worker made one. A nil
        /// `textReadLongestSide` means "no upgrade landed", which is a
        /// different thing from "upgraded and found no words" — that is a
        /// non-nil side with empty lines.
        let recognizedText: [RecognizedTextLine]?
        let textReadLongestSide: Double?
        let failureReason: String?
        /// Vision came back cancelled rather than failed.
        let wasCancelled: Bool
        let probedProvenance: Bool
        let hasCameraMake: Bool?
        let savedFromWeb: Bool?
        /// What this asset cost its own worker, for the fold to record.
        let visionDuration: Duration
    }

    private nonisolated static func scoreAsset(
        sequence: Int,
        record: AssetRecord,
        prefetched: Task<(String, CGImage)?, Never>?,
        photoLibrary: PhotoLibraryAdapter,
        vision: VisionAdapter,
        allowNetworkFetch: Bool,
        probeProvenance: Bool,
        upgradeTextInline: Bool
    ) async -> ScoredAsset {
        let assetID = record.stableID
        var hasCameraMake: Bool?
        var savedFromWeb: Bool?
        if probeProvenance {
            let probe = await photoLibrary.provenanceProbe(assetID: assetID)
            hasCameraMake = probe.hasMake
            savedFromWeb = probe.savedFromWeb
        }
        func outcome(
            signals: VisionSignals? = nil,
            cropHint: CropHint? = nil,
            fullFeatureVector: [Float] = [],
            recognizedText: [RecognizedTextLine]? = nil,
            textReadLongestSide: Double? = nil,
            failureReason: String? = nil,
            wasCancelled: Bool = false,
            visionDuration: Duration
        ) -> ScoredAsset {
            ScoredAsset(
                sequence: sequence,
                assetID: assetID,
                signals: signals,
                cropHint: cropHint,
                fullFeatureVector: fullFeatureVector,
                recognizedText: recognizedText,
                textReadLongestSide: textReadLongestSide,
                failureReason: failureReason,
                wasCancelled: wasCancelled,
                probedProvenance: probeProvenance,
                hasCameraMake: hasCameraMake,
                savedFromWeb: savedFromWeb,
                visionDuration: visionDuration
            )
        }
        let visionStart = ContinuousClock.now
        do {
            let analysis: VisionAnalysis
            if record.mediaType == .video {
                // A long evicted video is the most expensive object an index
                // can touch — one 53-minute recording can outweigh every photo
                // fetch of the pass combined. Past the cap, score it only if
                // the bytes are already on the phone; otherwise it lands in
                // ioFailureReasons and heals through the existing bounded
                // retry path (or a manual rebuild) instead of stalling this
                // pass on a download. Feed playback is untouched — trims are
                // 4s regardless.
                //
                // The duration cap is the SECOND gate, not the first: a
                // local-only pass downloads no clip of any length. Video is
                // 7.9% of this roll's assets and 69% of its fetchable bytes
                // (44.20 GB of 64.35), and clips are not prefetched. Measured
                // separately (F2, local-first-price §5), refusing video ALONE
                // costs 21 must points to save 69% of the bytes, against 10
                // points to save 100% here — so the video lever does not ship
                // as its own knob. It ships as this pass being local, and the
                // clip comes home with everything else.
                //
                // A clip holds ONE LANE of the group, and its twelve frames
                // stay serial inside `scoreVideo` — they share a single
                // `AVAssetImageGenerator`, and that is correct.
                let allowNetwork = allowNetworkFetch
                    && record.duration <= videoNetworkFetchMaximumDuration
                guard let asset = await photoLibrary.localAVAsset(
                    assetID: assetID, allowNetwork: allowNetwork
                ) else {
                    throw LocalMediaError.notAvailable
                }
                analysis = try await vision.scoreVideo(assetID: assetID, asset: asset)
            } else {
                // How long this worker actually STALLS on pixels, as opposed
                // to what a fetch costs in isolation — the prefetcher hides
                // fetch latency only while it stays ahead, and this counter is
                // the truth about whether it does. fetch.wait ≈ 0 means the
                // pass is compute-bound; fetch.wait dominating app.vision means
                // the pass is a download with scoring attached.
                let fetchWaitStart = ContinuousClock.now
                let fetched: (String, CGImage)?
                if let prefetched {
                    fetched = await prefetched.value
                } else {
                    fetched = await photoLibrary.localCGImage(
                        assetID: assetID,
                        allowNetwork: allowNetworkFetch
                    )
                }
                await StageProfiler.shared.record(
                    "fetch.wait",
                    duration: fetchWaitStart.duration(to: .now),
                    itemCount: 1
                )
                guard let local = fetched else {
                    throw LocalMediaError.notAvailable
                }
                analysis = try await vision.scoreImage(assetID: assetID, image: local.1)
            }
            var recognizedText: [RecognizedTextLine]?
            var textReadLongestSide: Double?
            if upgradeTextInline,
               record.mediaType != .video,
               let upgrade = await upgradedTextRead(
                   signal: analysis.signals,
                   record: record,
                   photoLibrary: photoLibrary,
                   vision: vision
               ) {
                recognizedText = upgrade.lines
                textReadLongestSide = upgrade.longestSide
            }
            return outcome(
                signals: analysis.signals,
                cropHint: analysis.cropHint,
                fullFeatureVector: analysis.fullFeatureVector,
                recognizedText: recognizedText,
                textReadLongestSide: textReadLongestSide,
                visionDuration: visionStart.duration(to: .now)
            )
        } catch is CancellationError {
            return outcome(
                wasCancelled: true,
                visionDuration: visionStart.duration(to: .now)
            )
        } catch {
            return outcome(
                failureReason: allowNetworkFetch
                    ? "local-bytes-unavailable-offline"
                    : deferredFetchReason,
                visionDuration: visionStart.duration(to: .now)
            )
        }
    }

    /// Frames whose original was in iCloud when they were scored, re-read
    /// once it is not.
    ///
    /// Same rotation as the camera headers and for the same reason: an
    /// evicted original refuses every time it is asked, so a pass that always
    /// starts at the front of the roll would spend its whole budget on the
    /// same refusals.
    private func backfillTextReads() async {
        let pending = persisted.assets.filter { record in
            guard record.mediaType != .video,
                  persisted.checkpoint.scoredAssetIDs.contains(record.stableID),
                  let signal = persisted.signals[record.stableID]
            else { return false }
            return signal.hasTextEvidence
                && (signal.textReadLongestSide ?? 0) < Self.textReadMinimumUpgrade
                && Double(max(record.pixelWidth, record.pixelHeight))
                    >= Self.textReadMinimumUpgrade
        }
        guard !pending.isEmpty else {
            persisted.checkpoint.textReadCursor = 0
            return
        }
        var index = (persisted.checkpoint.textReadCursor ?? 0) % pending.count
        var attempts = 0
        while attempts < Self.textReadBackfillBudget, attempts < pending.count {
            if Task.isCancelled { break }
            let record = pending[index]
            index = (index + 1) % pending.count
            attempts += 1
            // THE LONGEST SILENT STAGE IN THE WHOLE PASS, until this line.
            // Four hundred full-resolution reads at the ~400 ms each the 0819
            // device trace measured is up to two and a half minutes — past the
            // watchdog's two-minute bar on its own, from a loop that was doing
            // exactly what it was asked to. See `notePassHeartbeat`.
            notePassHeartbeat()
            await upgradeTextRead(for: record.stableID, record: record)
        }
        persisted.checkpoint.textReadCursor = index
    }

    /// How much of the roll has an answer for the two facts the device has to
    /// earn for itself. Diagnostic — the failure this reports was invisible
    /// for the whole life of the project.
    var cameraHeaderCoverage: (known: Int, total: Int) {
        _ = persistedStateRevision
        let known = persisted.assets.reduce(into: 0) {
            if $1.hasCameraMetadata != nil { $0 += 1 }
        }
        return (known, persisted.assets.count)
    }

    var highResolutionTextCoverage: (read: Int, total: Int) {
        _ = persistedStateRevision
        var read = 0
        var total = 0
        for signal in persisted.signals.values {
            guard signal.hasTextEvidence else { continue }
            total += 1
            if (signal.textReadLongestSide ?? 0) >= Self.textReadMinimumUpgrade {
                read += 1
            }
        }
        return (read, total)
    }

    private func applyCameraMetadataUpdates(_ updates: inout [String: Bool]) {
        guard !updates.isEmpty || !stagedSavedFromWeb.isEmpty else { return }
        persisted.assets = persisted.assets.map { record in
            let header = updates[record.stableID]
            let web = stagedSavedFromWeb[record.stableID]
            guard header != nil || web == true else { return record }
            var record = record
            if let header { record.hasCameraMetadata = header }
            if web == true { record.sourceHints.insert(.savedFromWeb) }
            return record
        }
        rebuildAssetIndex()
        updates.removeAll()
        stagedSavedFromWeb.removeAll()
    }

    private func reconcile(with assets: [AssetRecord]) {
        let currentIDs = Set(assets.map(\.stableID))
        // `hasCameraMetadata` is earned per asset by reading the original's
        // EXIF head — PhotoKit's metadata fetch cannot know it, so a fresh
        // fetch must not erase what previous passes determined.
        let knownCameraMetadata: [String: Bool] = persisted.assets
            .reduce(into: [:]) { partial, record in
                if let value = record.hasCameraMetadata {
                    partial[record.stableID] = value
                }
            }
        // Same rule for the saved-from-web hint, which is now EARNED at the
        // scoring moment rather than sniffed by the metadata fetch — so a
        // fresh fetch knows nothing about it and must not erase what previous
        // passes determined.
        let knownSavedFromWeb: Set<String> = persisted.assets
            .reduce(into: []) { partial, record in
                if record.sourceHints.contains(.savedFromWeb) {
                    partial.insert(record.stableID)
                }
            }
        persisted.assets = assets.map { record in
            let carriesHeader = record.hasCameraMetadata == nil
                && knownCameraMetadata[record.stableID] != nil
            let carriesWeb = knownSavedFromWeb.contains(record.stableID)
                && !record.sourceHints.contains(.savedFromWeb)
            guard carriesHeader || carriesWeb else { return record }
            var record = record
            if carriesHeader {
                record.hasCameraMetadata = knownCameraMetadata[record.stableID]
            }
            if carriesWeb { record.sourceHints.insert(.savedFromWeb) }
            return record
        }
        rebuildAssetIndex()
        persisted.signals = persisted.signals.filter { currentIDs.contains($0.key) }
        persisted.cropHints = persisted.cropHints.filter { currentIDs.contains($0.key) }
        persisted.ioFailureReasons = persisted.ioFailureReasons.filter { currentIDs.contains($0.key) }
        persisted.checkpoint.scoredAssetIDs.formIntersection(currentIDs)
        // Never-show choices outlive limited-library visibility. If access is
        // later broadened, a previously hidden identifier must stay hidden.
        persisted.feedState.queue.removeAll {
            !$0.orderedAssetIDs.allSatisfy(currentIDs.contains)
        }
        enforceHardExclusions()
    }

    private func runPipeline() async -> ReplayPipelineOutput {
        let input = makePipelineInput()
        // THE QUEUE VANISHING IS AN EVENT, and until now it was an invisible
        // one. An epoch bump empties the whole retained queue inside
        // `ReplayPipeline.run` (see the note at `PipelineRules.epoch`) — the
        // reader's position, the posts they had read, the feed they closed the
        // app on, all gone in one assignment — and the trace recorded nothing
        // whatsoever, so a launch that landed somewhere unexpected could not be
        // told from one that opened correctly on a feed that no longer existed.
        //
        // Read from the INPUT rather than from `persisted`: the streaming path
        // substitutes a ranking base, and the epoch travels with it. And asked
        // through `PipelineRules.retiresQueue`, which is the same function Core
        // is about to act on — a second hand-written copy of the condition
        // would be a trace that lies the first time the rule moves.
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
            // AND THE READER GOES BACK TO THE TOP OF THE FEED THAT REPLACED
            // THEIRS. Everything about the old queue is discarded inside
            // `ReplayPipeline.run` except this, which went on reporting a
            // reader 190 posts deep into posts that no longer exist — and two
            // mechanisms believed it: the publication cap (floor
            // `seenDepth + margin`, so a fresh queue was published two hundred
            // posts deep the instant its first post was minted) and the
            // incomplete-library lock (which refuses to freeze anything until
            // a thumb has moved, and a carried-over depth walked straight
            // through that door). See `afterQueueRetirement`.
            persisted.feedState.streamingReveal =
                StreamingRevealPolicy.afterQueueRetirement(
                    persisted.feedState.streamingReveal
                )
        }
        let start = ContinuousClock.now
        // WHOSE TIME IS THIS? The answer changed this run.
        //
        // `.userInitiated` is right when the reader is on the loading screen:
        // the pass IS what they are waiting for, and every core should be on
        // it. It is wrong once the feed is up. Opening the feed from disk means
        // an unfinished pass now runs BEHIND a reader who is scrolling, and a
        // high-QoS pipeline over the whole library is exactly the kind of
        // contention that shows up as an occasionally rough scroll — the
        // defect he reported. Nothing is waiting on this work any more; the
        // footer already says more is on the way.
        // NOTE: this only bites because `launchIndex` gives the whole pass the
        // same priority. Awaiting a detached task escalates it to the awaiting
        // task's priority, so lowering this one alone would have been inert.
        let readerHasTheirFeed = phase == .ready
        let priority: TaskPriority = readerHasTheirFeed ? .utility : .userInitiated
        // A REBUILD IS NOT A HELD BREATH. The pass hands its work to a
        // detached task and awaits it, which to the watchdog looks exactly
        // like a pass that has stopped: one `await`, no beats, for however
        // long ten Core stages take over the whole library. Built once here
        // rather than at the call sites because all thirty-eight rebuilds of
        // a first pass come through this function.
        //
        // Made on the actor that owns the heartbeat and handed over as a
        // `@Sendable` function, so the detached run never holds the model —
        // it holds one closure whose only power is to say "still moving".
        let beat: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.notePassHeartbeat() }
        }
        notePassHeartbeat()
        let output = await Task.detached(priority: priority) {
            ReplayPipeline.run(input) { _ in beat() }
        }.value
        notePassHeartbeat()
        await StageProfiler.shared.record(
            "app.core-pipeline",
            duration: start.duration(to: .now),
            itemCount: input.assets.count
        )
        return output
    }

    /// The configuration every pipeline run uses: the tuned p8 profile with
    /// the learned junk probe from the bundle. Loaded once — the weights are
    /// 16 KB of JSON, but decoding them per rerun would still be waste — and
    /// a missing or corrupt resource degrades to the hand-written walls, the
    /// exact pre-probe behaviour.
    private static let pipelineConfiguration: TuningConfiguration =
        TunedProfile.configuration(
            probe: TunedProfile.probe(
                at: Bundle.main.url(
                    forResource: "JunkProbe.weights",
                    withExtension: "json"
                )
            )
        )

    private func makePipelineInput() -> ReplayPipelineInput {
        // Provisional wholesale rebuilds are free only while nobody is
        // watching. Once posts are locked (revealed), they are the retained
        // queue: every assembly ranks around them instead of rebuilding
        // them. Everything beyond the lock stays provisional to the end.
        //
        // `feedIsProvisional` rather than "no complete pass yet": a pass that
        // finished with a quarter of the roll still in iCloud has not settled
        // anything, and the pass that brings that quarter home has to be able
        // to rebuild what nobody has read. `hasStableFirstFeed` is implied by
        // `lastCompletedAt != nil` at every site that sets it, so dropping it
        // here changes nothing while the library is complete.
        let streamingFirstPass = isIndexing && feedIsProvisional
        let rankingBase: FeedState
        if streamingFirstPass,
           let reveal = persisted.feedState.streamingReveal,
           !reveal.revealedPostIDs.isEmpty {
            var base = persisted.feedState
            var byID: [String: PostSpec] = [:]
            for post in persisted.feedState.queue { byID[post.id] = post }
            base.queue = reveal.revealedPostIDs.compactMap {
                byID[$0] ?? revealedSpecsByID[$0]
            }
            base.lastShownPositions = [:]
            for (position, post) in base.queue.enumerated() {
                for assetID in post.orderedAssetIDs {
                    base.lastShownPositions[assetID] = position
                }
            }
            rankingBase = base
        } else {
            rankingBase = StreamingRankingPolicy.rankingBase(
                from: persisted.feedState,
                isProvisionalIndex: streamingFirstPass
            )
        }
        // Core cannot see the two App-only exclusions, and it has to see them
        // BEFORE it ranks or "hide this post" stops meaning "show me a
        // different one" and starts meaning "leave a gap". Handing them over
        // is what makes `apply()` able to ship Core's queue verbatim.
        var pipelineFeedState = rankingBase
        pipelineFeedState.hiddenPostIDs = persisted.preferences.hiddenPostIDs
        return ReplayPipelineInput(
            assets: persisted.assets,
            signals: persisted.signals,
            fullEmbeddings: fullEmbeddings,
            referenceDate: .now,
            deviceTimeZone: .current,
            namedPlaces: persisted.preferences.namedPlaces,
            // Empty until he types it in Settings. The register it enables —
            // his own name read off a certificate, a bib, a name badge —
            // could never fire on device before this line existed.
            ownerNames: ownerNames,
            musicTracks: musicLibrary?.tracks ?? [],
            feedState: pipelineFeedState,
            configuration: Self.pipelineConfiguration,
            // Was `0x52_45_50_4C_41_59` here and `42` in replay-diag: the loop
            // and the phone drew different feeds from the same pipeline. See
            // `DeviceFeedDefaults.feedSeed` for why the shared value is 42 and
            // why the App is the side that moved.
            seed: DeviceFeedDefaults.feedSeed,
            // Attempted-everything is what matters: assets that can never
            // score (offline originals, corrupt media) must not hold their
            // clusters out of the feed forever.
            visionScoringComplete: visionPassAttemptedAll
                || persisted.checkpoint.lastCompletedAt != nil,
            calibration: currentCalibration(),
            calibrationFrontloadAssetIDs: calibrationSampleIDs,
            // THE QUEUE IS LOCKED WHENEVER THE READER CAN SEE IT.
            //
            // Two ways that happens: the streaming reveal has opened, or the
            // feed has settled and the whole queue is on screen. The second
            // used to be expressed by `apply()` keeping `persisted.feedState.
            // queue` verbatim and ignoring Core's repaired copy — which is
            // the same promise, made in the wrong place, and it is the reason
            // the App could not simply ship Core's queue. Said here instead,
            // `lockIsAPromise` protects exactly those posts from the
            // discretionary repairs and stands `repairOpeningPrefix` down,
            // while condemned media still removes them.
            retainedQueueIsLocked: !feedIsProvisional
                || (streamingFirstPass
                    && persisted.feedState.streamingReveal?.isOpen == true),
            unavailableAssetIDs: Set(persisted.ioFailureReasons.keys),
            placeNames: Self.placeNames,
            pageAspect: devicePageAspect
        )
    }

    /// The bundled offline gazetteer (GeoNames extract, CC BY 4.0 — see the
    /// attribution in Settings). Loaded once per process; nil only if the
    /// bundle is broken, and the pipeline then simply names no places.
    static let placeNames: PlaceNameResolver? = {
        guard let url = Bundle.main.url(
            forResource: "ReplayGazetteer", withExtension: "bin"
        ) else { return nil }
        return try? PlaceNameResolver(contentsOf: url)
    }()

    /// True once every plannable calibration-sample member has been
    /// attempted — the moment the pinned thresholds become available and the
    /// reveal gate may consider opening. A completed index is trivially
    /// ready: everything scorable was attempted.
    private var calibrationReady: Bool {
        if persisted.checkpoint.lastCompletedAt != nil { return true }
        return !calibrationPlannedIDs.isEmpty
            && calibrationPlannedIDs.allSatisfy {
                persisted.checkpoint.scoredAssetIDs.contains($0)
                    || persisted.ioFailureReasons[$0] != nil
            }
    }

    /// The pinned statistical population, once the sample is done. nil until
    /// then — and nothing is revealed until then either, so no drifting
    /// threshold is ever user-visible. The sampler is deterministic, so a
    /// relaunch on a completed index rebuilds the exact same population.
    private func currentCalibration() -> CalibrationPopulation? {
        guard calibrationReady else { return nil }
        if calibrationSampleIDs.isEmpty {
            calibrationSampleIDs = CalibrationSampler.sample(
                assets: persisted.assets,
                size: DeviceFeedDefaults.calibrationSampleSize,
                seed: DeviceFeedDefaults.calibrationSampleSeed
            ).map(\.stableID)
        }
        let sampleAssets = calibrationSampleIDs.compactMap { assetsByStableID[$0] }
        guard !sampleAssets.isEmpty else { return nil }
        return CalibrationPopulation(
            assets: sampleAssets, allSignals: persisted.signals
        )
    }

    /// How many times the QUEUE ITSELF has been a different list of posts.
    ///
    /// `rerun.done` already reports how deep the queue is; it has never said
    /// whether this rerun rebuilt it or merely deepened it, and those are the
    /// two hypotheses every "the feed moved under me" report has to choose
    /// between. One counter, bumped only when the id list actually differs, is
    /// the cheapest honest answer: a generation that never moves across a
    /// session exonerates the assembly and points at the pager.
    @ObservationIgnored private(set) var queueGeneration = 0

    private func apply(_ output: ReplayPipelineOutput) {
        latestPipelineOutput = output
        let queueBefore = persisted.feedState.queue.map(\.id)
        defer {
            if persisted.feedState.queue.map(\.id) != queueBefore {
                queueGeneration &+= 1
            }
        }
        // THE PHONE SHIPS THE PIPELINE'S FEED.
        //
        // This function used to rank `output.preparedPosts` a second time and
        // ship *that* — a duplicate of `ReplayPipeline.run`'s own ranking that
        // predates this repository's first commit and was then maintained by
        // hand while Core moved. By the time anyone measured it, it had
        // drifted four ways: it ranked over `persisted.signals`, whose
        // `featureVector` is the compact 64-d print rather than the sidecar's
        // 768-d one, so every cohesion, split and stray distance was computed
        // at 8% of the resolution Core uses; over an unprefiltered population
        // with no camera-header prior; against a raw `.now` that the
        // start-of-day determinism fix never reached; and with `ownerNames`
        // dropped on the floor.
        //
        // Measured on the gate library and on a phone-shaped one: 21 of 144
        // posts the loop scored never reached the reader and 20 it had never
        // scored did; of the 123 shared, 19 sat in the same slot. And both
        // passes Core runs AFTER ranking were unreachable from here, because
        // `preparedPosts` is captured BEFORE it — the opener guard (first ten
        // pages of a fresh install: one distinct post instead of five) and
        // `FeedCaptionVariety` (18 same-skeleton headlines within 15 slots
        // instead of 0). Coverage was flat throughout, which is exactly why
        // this survived so long: no gate in this repository could see any of
        // it.
        //
        // So the queue is Core's now, whole. Everything that made the second
        // pass look load-bearing has moved to something actually responsible
        // for it: the reader's lock and the visible-queue promise travel in
        // `retainedQueueIsLocked`; hidden posts and unavailable media travel
        // in the input and are applied BEFORE ranking, so a dismissed post is
        // still *replaced* rather than leaving a hole; and
        // `applyCropHintsAndHardFilters()` below still re-enforces every hard
        // exclusion across the whole queue — which is also what catches
        // anything the reader hid or excluded while this pass was running.
        //
        // Field by field rather than `persisted.feedState = output.state`:
        // likes, hidden assets, excluded ranges and the reveal cursor are live
        // reader state that this pass may be older than. The field list is
        // Core's — see `FeedState.carryingPipelineResult`, which owns it
        // because the copy written out by hand here missed `rulesEpoch` for
        // its whole life and silently re-minted the feed on every pass.
        persisted.feedState = persisted.feedState
            .carryingPipelineResult(output.state)
        persisted.sessions = output.sessions
        persisted.clusters = output.cohesiveClusters
        persisted.rankingExplanations = output.ranking
        persisted.decisions = mergedDecisions(output.decisions)
        applyCropHintsAndHardFilters()
        let revealJustOpened = advanceStreamingReveal()
        publishPersistedState()

        var siblings: [String: [String]] = [:]
        for decision in output.decisions {
            if case let .deduped(keptSiblingID) = decision.disposition {
                siblings[keptSiblingID, default: []].append(decision.assetID)
            }
        }
        photoLibrary.setSiblingFallbacks(siblings)
        if phase != .ready {
            // THE LOOP OWNS THE FIRST TRANSITION. When THIS apply is the one
            // that just opened the reveal, the indexing loop still has work to
            // do before a reader may enter: the `reveal.open` trace mark, the
            // opening describe pass and the opening captions — and only then
            // `.ready`. Flipping here skipped all of it on every streamed
            // first open (measured 2026-08-08: no `reveal.open` in the device
            // trace, the reader landed on un-captioned opening posts), because
            // the loop's post-open block keys on `phase == .indexing`. An
            // ALREADY-open reveal — the resume-from-disk path this gate was
            // widened for — still satisfies it immediately: there the reveal
            // was open before this pass began, so `revealJustOpened` is false.
            if firstFeedGateSatisfied && !revealJustOpened {
                hasStableFirstFeed = true
                phase = .ready
            } else {
                phase = .indexing
            }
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

    /// Freezes everything the reader has now reached, plus the lookahead.
    ///
    /// This runs on the page turn rather than waiting for the next Core
    /// rerun, because a reader can swipe through a dozen posts between two
    /// reruns and a post that was read but not yet locked is exactly the
    /// post the next assembly is free to move out from under them.
    private func lockRevealThroughSeenPost(
        at index: Int,
        activation: PostActivation = .readerTurn
    ) {
        guard feedIsProvisional,
              let reveal = persisted.feedState.streamingReveal, reveal.isOpen
        else { return }
        let queueIDs = persisted.feedState.queue.map(\.id)
        let libraryIsComplete = deferredAssetCount == 0
        let advanced: StreamingRevealState
        switch activation {
        case .readerTurn:
            advanced = StreamingRevealPolicy.recordSeen(
                state: reveal,
                depth: index + 1,
                assembledQueueIDs: queueIDs,
                scoredAssetCount: persisted.checkpoint.scoredAssetIDs.count,
                plannedAssetCount: revealPlannedAssetCount,
                visionPassComplete: revealVisionPassComplete,
                configuration: Self.pipelineConfiguration,
                libraryIsComplete: libraryIsComplete
            )
        case .automatic:
            advanced = StreamingRevealPolicy.recordActivated(
                state: reveal,
                depth: index + 1,
                assembledQueueIDs: queueIDs,
                scoredAssetCount: persisted.checkpoint.scoredAssetIDs.count,
                plannedAssetCount: revealPlannedAssetCount,
                visionPassComplete: revealVisionPassComplete,
                configuration: Self.pipelineConfiguration,
                libraryIsComplete: libraryIsComplete
            )
        }
        guard advanced != reveal else { return }
        persisted.feedState.streamingReveal = advanced
        for id in advanced.revealedPostIDs where revealedSpecsByID[id] == nil {
            revealedSpecsByID[id] = persisted.feedState.queue.first { $0.id == id }
        }
    }

    /// Folds the fresh assembly into the reveal gate during the first pass.
    ///
    /// Assemblies stay provisional to the end; the user sees only the
    /// revealed prefix (`posts`), which extends when StreamingRevealPolicy
    /// certifies stability. If an assembly ever disagrees with a revealed
    /// position anyway, the shown posts are pinned back in front — the user
    /// never watches their feed reorder — and the violation is counted.
    /// Returns whether THIS call transitioned the reveal from closed to open —
    /// the one moment `apply(_:)` must leave the phase alone so the indexing
    /// loop can run its post-open block (trace mark, opening describe pass,
    /// opening captions) before the reader is let in.
    @discardableResult
    private func advanceStreamingReveal() -> Bool {
        guard feedIsProvisional, isIndexing else { return false }
        // THE FINISHING HOLD. His doctrine, stated three times in one
        // morning and finally verbatim: "we can not show a bad initial
        // feed... I just want on my phone where I can just generate a feed
        // and boom, it's what the users actually get." A mid-scan reveal is
        // by construction the feed at its worst — walls half-armed, editor
        // blind, captions template — so on the FIRST pass the gate simply
        // does not open mid-scan: the loading screen runs the scan to
        // completion, the finishing stage below describes and re-judges the
        // opening, and the first feed anyone meets is the reviewed one. The
        // paywall will live in exactly this stretch. Every later pass still
        // streams (the reader is already in a feed).
        // Ablate with REPLAY_DISABLE=reveal.holdForFinishing to restore the
        // streamed first pass.
        //
        // ASKED THROUGH `FirstPassRevealHold`, WHICH IS THE POINT. This guard
        // is one of four places that has to know the hold is on — the others
        // are the loading bar's denominator, the scoring loop's confirmation
        // cadence, and the door the opening captions go through — and the
        // three that did not consult it spent 0819 pricing a reveal that could
        // not happen. One definition, so they cannot disagree again.
        if FirstPassRevealHold.isActive(
            firstPassComplete: persisted.checkpoint.lastCompletedAt != nil
        ) {
            return false
        }
        let wasOpen = persisted.feedState.streamingReveal?.isOpen == true
        var reveal = persisted.feedState.streamingReveal ?? StreamingRevealState()
        reveal = StreamingRevealPolicy.advance(
            state: reveal,
            assembledQueueIDs: persisted.feedState.queue.map(\.id),
            calibrationComplete: calibrationReady,
            scoredAssetCount: persisted.checkpoint.scoredAssetIDs.count,
            plannedAssetCount: revealPlannedAssetCount,
            visionPassComplete: revealVisionPassComplete,
            scoredAssetIDs: persisted.checkpoint.scoredAssetIDs,
            momentCensus: revealMomentCensus,
            configuration: Self.pipelineConfiguration,
            libraryIsComplete: deferredAssetCount == 0
        )
        if !reveal.revealedPostIDs.isEmpty {
            // Pin the shown posts back in front, in their shown order — the
            // same implementation the stream simulator gates on, so the
            // simulator's verdict is a verdict on what ships. Since Core
            // stopped evicting locked posts for shape, this is a no-op on
            // every assembly measured; it stays because the promise should
            // not depend on one layer being right.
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
            for id in reveal.revealedPostIDs where revealedSpecsByID[id] == nil {
                revealedSpecsByID[id] = persisted.feedState.queue
                    .first { $0.id == id }
            }
        }
        persisted.feedState.streamingReveal = reveal
        return reveal.isOpen && !wasOpen
    }

    private func mergedDecisions(_ decisions: [AssetDecision]) -> [AssetDecision] {
        // Current Core output is canonical, but merge defensively so a snapshot
        // from an older build with event-like cohesion decisions cannot trap.
        // Per-cluster detail remains on ClusterCandidate.assetCohesion.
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

    private func decisionPriority(_ disposition: AssetDisposition) -> Int {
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

    private func decisionSortKey(_ disposition: AssetDisposition) -> String {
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

    private func applyCropHintsAndHardFilters() {
        let assetsByID = assetsByStableID
        let hiddenAssets = persisted.feedState.hiddenAssetIDs
        let unavailableAssets = Set(persisted.ioFailureReasons.keys)
        let ranges = persisted.feedState.excludedDateRanges
        let hiddenPosts = persisted.preferences.hiddenPostIDs
        persisted.feedState.queue = persisted.feedState.queue.compactMap { source in
            guard !hiddenPosts.contains(source.id),
                  source.orderedAssetIDs.allSatisfy({ id in
                      guard !hiddenAssets.contains(id),
                            !unavailableAssets.contains(id),
                            let asset = assetsByID[id]
                      else { return false }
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
            if !hashtagsEnabled {
                post.hashtags = nil
            }
            return post
        }
    }

    private func enforceHardExclusions() {
        applyCropHintsAndHardFilters()
    }

    private func rerankCurrentIndex() async {
        guard !persisted.assets.isEmpty, !isIndexing else { return }
        let output = await runPipeline()
        apply(output)
        await savePersisted()
    }

    /// Posts the user has actually looked at.
    ///
    /// Captioning the opening run before the gate fixes the first screenfuls,
    /// but the background pass is still walking the rest of the feed while the
    /// user scrolls, and it will eventually reach a post they have already
    /// read. Rewriting it there is the same defect one post further down, so
    /// once a post has been seen its copy is final — a better caption is not
    /// worth the words changing under someone mid-read.
    @ObservationIgnored private var reachedPostIDs: Set<String> = []

    /// The post under his thumb right now — the last one the feed reported as
    /// visible. The only post the bloom below refuses to touch.
    @ObservationIgnored private var lastReachedPostID: String?

    func markPostReached(_ id: String) {
        reachedPostIDs.insert(id)
        lastReachedPostID = id
    }

    /// THE READER'S WORDS NEVER CHANGE, and now they cannot.
    ///
    /// `reachedPostIDs` froze a post's words the moment he looked at it, and
    /// the blind-reveal bloom released that freeze once at the first
    /// completion so the 4B could still speak about the posts he had already
    /// scrolled past. Both existed because the words on screen during the
    /// first pass were placeholders. They are not: a caption is decided when
    /// the post is minted and is a fact about the occasion, so nothing can
    /// rewrite it and there is no freeze left to release. The set survives as
    /// what it always also was — the record of what he has actually read.

    // MARK: - the describe queue's worker

    /// Asks for the worker. Cheap and idempotent — every site that used to
    /// arm a scheduler of its own calls this instead: the page turn, the
    /// scan's commit path, the reveal, the pass tail, the weights arriving,
    /// the scene returning, the background window's laps.
    private func kickDescribeWorker(from output: ReplayPipelineOutput? = nil) {
        if let output { pendingDescribeAssembly = output }
        describeWorkPending = true
        guard describeWorkerTask == nil else { return }
        // The reader is in front of the app, or the system granted a window.
        // A suspending process loading 2.9 GB is the fastest way to be
        // jettisoned that this file could contain.
        guard mayDescribeOffScreen else { return }
        describeWorkerTask = Task { [weak self] in
            await self?.runDescribeWorker()
        }
    }

    private func takeDescribeWork() -> Bool {
        defer { describeWorkPending = false }
        return describeWorkPending
    }

    /// The single-flight worker: consume a kick, drain, repeat. During the
    /// scan a "drain" is one bounded BITE that yields straight back to the
    /// scoring lanes; afterwards it is a walk of everything the feed still
    /// owes, reader-ahead first.
    private func runDescribeWorker() async {
        defer { describeWorkerTask = nil }
        while !Task.isCancelled, mayDescribeOffScreen, takeDescribeWork() {
            // THE FLOOR TIER. No weights, a cached load refusal, the
            // simulator: the queue idles at the cost of one actor read, and
            // nothing downstream ever blocks on it. The model is a bonus
            // layer; this return is the never-fails contract.
            guard await SceneDescriptionService.shared.availability()
                == .available else { return }
            let scanIsRunning = isIndexing
                && persisted.checkpoint.lastCompletedAt == nil
            let outcome = await drainDescribeQueue(
                lookBudget: scanIsRunning
                    ? Self.scanBiteLooks : Self.drainLookBudget,
                keepResidentOnBudgetSpent: scanIsRunning,
                // Mid-scan a refusal yields back to scoring instead of
                // cooling in place — the next commit window re-kicks, which
                // IS the back-off. Post-scan the full curve applies.
                coolingCeilingSeconds: scanIsRunning ? 0 : nil,
                openingOnly: false
            )
            // A worker that cooled out or was cancelled must not spin on a
            // pending flag somebody set while it waited.
            if outcome.stop == .cooledOut || outcome.stop == .cancelled {
                return
            }
        }
    }

    /// One drain of the queue: plan targets, execute them under admission,
    /// cool when refused, account honestly. The engine (Core) owns the
    /// sequencing and the residency lifetime; this owns what the brain must
    /// not know — pixels, writers, provenance, the trace.
    private func drainDescribeQueue(
        lookBudget: Int,
        keepResidentOnBudgetSpent: Bool,
        coolingCeilingSeconds: Double?,
        openingOnly: Bool
    ) async -> DescribeDrainOutcome {
        var configuration = Self.pipelineConfiguration
        if let coolingCeilingSeconds {
            configuration.finishingCoolCeilingSeconds = coolingCeilingSeconds
        }
        let shapes = SavedContentProvenance.CameraShapes(
            assets: persisted.assets
        )
        // One attempt per target per drain: a frame in iCloud or a writer
        // that keeps declining is consumed, not re-planned, or the drain
        // spends its whole budget proving one refusal.
        var attempted: Set<DescribeTarget> = []
        // The lanes narrow while the queue holds the hardware — the same
        // structural width-2 the storefront bloom bought, from the one owner
        // left.
        describerHoldsHardware = true
        defer { describerHoldsHardware = false }
        let outcome = await DescribeQueueEngine.drain(
            lookBudget: lookBudget,
            configuration: configuration,
            keepResidentOnBudgetSpent: keepResidentOnBudgetSpent,
            weightsAlreadyResident: describeWeightsResident,
            isCancelled: { Task.isCancelled },
            admits: { self.inferenceAdmission() },
            describerOnFloor: {
                await SceneDescriptionService.shared.availability()
                    != .available
            },
            nextTargets: { limit in
                self.describeTargets(
                    limit: limit,
                    openingOnly: openingOnly,
                    excluding: attempted,
                    shapes: shapes
                )
            },
            execute: { target in
                attempted.insert(target)
                return await self.executeDescribeTarget(
                    target, shapes: shapes
                )
            },
            cool: { attempt in
                await self.describeCoolWait(attempt: attempt)
            },
            releaseWeights: {
                await SceneDescriptionService.shared.releaseMemory()
            }
        )
        describeWeightsResident = outcome.weightsLeftResident
        await flushDescribeTally("describe.tally.queue")
        return outcome
    }

    /// The queue's view of the feed, handed to the ONE priority function.
    private func describeTargets(
        limit: Int,
        openingOnly: Bool,
        excluding attempted: Set<DescribeTarget>,
        shapes: SavedContentProvenance.CameraShapes
    ) -> [DescribeTarget] {
        let queue = persisted.feedState.queue
        guard !queue.isEmpty else { return [] }
        let openingReach = max(
            Self.pipelineConfiguration.revealFinishingDepthPosts,
            2 * Self.pipelineConfiguration.streamingRevealMinimumPosts
        )
        let source = openingOnly ? Array(queue.prefix(openingReach)) : queue
        let planned = DescribeScheduler.plan(
            posts: source.map {
                DescribeScheduler.Post(id: $0.id, assetIDs: $0.orderedAssetIDs)
            },
            needsSentence: { assetID in
                self.assetNeedsBankedSentence(assetID, shapes: shapes)
            },
            openingReach: openingReach,
            limit: limit + attempted.count
        )
        return Array(
            planned.lazy.filter { !attempted.contains($0) }.prefix(limit)
        )
    }

    /// The bank's question plus the walls that guard it: provenance decides
    /// whether a frame may EVER be described, the version stamp decides
    /// whether it still needs to be.
    private func assetNeedsBankedSentence(
        _ assetID: String,
        shapes: SavedContentProvenance.CameraShapes
    ) -> Bool {
        guard let record = assetsByStableID[assetID],
              stagedSavedFromWeb[assetID] != true,
              SavedContentProvenance.mayDescribe(record, shapes: shapes),
              let signal = persisted.signals[assetID]
        else { return false }
        return DescribeBank.needsLook(
            sentence: signal.sceneDescription,
            bankedVersion: persisted.checkpoint.sentenceVersions?[assetID]
        )
    }

    private func executeDescribeTarget(
        _ target: DescribeTarget,
        shapes: SavedContentProvenance.CameraShapes
    ) async -> DescribeLookOutcome {
        switch target.kind {
        case .sentence:
            return await describeFrameForBank(
                assetID: target.assetID, shapes: shapes
            )
        }
    }

    /// One sentence-only look, banked. Heroes during the scan, members
    /// always — this is the evidence the editor's twin and outlier arms
    /// read, and the sentences the finishing assembly stands on.
    private func describeFrameForBank(
        assetID: String,
        shapes: SavedContentProvenance.CameraShapes
    ) async -> DescribeLookOutcome {
        guard assetNeedsBankedSentence(assetID, shapes: shapes)
        else { return .skipped }
        guard await SceneDescriptionService.shared.isReady() else {
            return .skipped
        }
        guard let delivered = await photoLibrary.localCGImage(
            assetID: assetID,
            longestSide: 1024
        ) else { return .skipped }
        await waitForReaderIdle()
        guard mayDescribeOffScreen, !Task.isCancelled else { return .skipped }
        let startedAt = ContinuousClock.now
        let looked = await withGPULifeline({
            await SceneDescriptionService.shared
                .describeReportingIfReady(
                    image: CIImage(cgImage: delivered.image)
                )
        })
        if let report = looked?.report {
            await recordDescribe(report, from: .memberSweep)
        }
        guard let described = looked?.description else { return .declined }
        await StageProfiler.shared.record(
            "app.describe",
            duration: startedAt.duration(to: .now),
            itemCount: 1
        )
        bankSentence(described, for: delivered.deliveredAssetID)
        if delivered.deliveredAssetID != assetID {
            bankSentence(described, for: assetID)
        }
        saveSoon(afterSeconds: 8)
        return .banked
    }

    /// THE BANK'S ONE WRITE. The sentence into the signal, the version stamp
    /// into the checkpoint — bought once, kept forever, re-bought only when
    /// `DescribeBank.sentenceVersion` moves.
    private func bankSentence(_ sentence: String, for assetID: String) {
        guard persisted.signals[assetID] != nil else { return }
        persisted.signals[assetID]?.sceneDescription = sentence
        var versions = persisted.checkpoint.sentenceVersions ?? [:]
        versions[assetID] = DescribeBank.sentenceVersion
        persisted.checkpoint.sentenceVersions = versions
    }

    /// The page-turn pre-check, O(margin): is there anything ahead of the
    /// thumb worth waking the worker for? This runs on every swipe, under
    /// the thumb, and a `false` must cost nothing.
    ///
    /// It used to ask whether the posts ahead had UNWRITTEN WORDS, because
    /// the describer wrote copy two swipes before the reader arrived. Words
    /// are final at the mint now, so the question is the bank's: does
    /// anything just ahead still owe a sentence the editor and the walls
    /// would want?
    private func readerIsNearUndescribedPosts(at index: Int) -> Bool {
        let published = posts
        let margin = Self.pipelineConfiguration.streamingRevealReaderMargin
        guard margin > 0, index + 1 < published.count else { return false }
        let last = min(published.count, index + 1 + margin)
        let shapes = SavedContentProvenance.CameraShapes(assets: persisted.assets)
        return published[(index + 1)..<last].contains { post in
            post.orderedAssetIDs.contains {
                assetNeedsBankedSentence($0, shapes: shapes)
            }
        }
    }

    /// Waits one re-arm interval — the ONE back-off curve
    /// (`FinishingCoolPolicy`), replacing the three ladders that used to
    /// disagree — and says so on the trace. Cancellation-honest: a wait that
    /// did not happen is not a wait (the 0819 lesson), and the sleep is
    /// sliced so the pass watchdog never mistakes a chosen wait for a hang.
    ///
    /// AND IT ASKS ALL THE WAY THROUGH, which is the 0821 lesson. The slices
    /// were already here, for the watchdog's sake, and every boundary between
    /// them was a free question this function never asked: a phone that came
    /// back after twenty seconds was still asleep at a hundred and twenty. The
    /// trace has it twice on one launch — `waited=120s therm=0`, a cool phone
    /// spending two minutes in front of a reader waiting for his feed.
    ///
    /// The refusal that produced those two lines was not heat at all. It was
    /// the memory floor, and no amount of sleeping frees memory: what does is
    /// the eviction the queue performs BEFORE it cools
    /// (`DescribeQueueEngine.drain`), which lands in milliseconds. So a memory
    /// refusal costs one slice and another question, and the thermal back-off
    /// is spent on heat, which is the only thing it was ever about.
    private func describeCoolWait(attempt: Int) async {
        let interval = FinishingCoolPolicy.rearmIntervalSeconds(
            configuration: Self.pipelineConfiguration
        )
        let refusal = inferenceRefusal()
        let plan = FinishingCoolPolicy.coolWaitPlan(
            refusal: refusal, intervalSeconds: interval
        )
        // WHAT THIS WAIT INTENDS TO SPEND, not what the curve says in the
        // abstract: a memory refusal that reads `waitSeconds: 120` and returns
        // in twenty is the same kind of lie the waited/cancelled pair was
        // added to kill.
        let intent: Double = switch plan {
        case .noWait: 0
        case .yieldOneSlice: Self.passHeartbeatSliceSeconds
        case .sleepInSlices(let seconds): seconds
        }
        // -1 where the phone admits and there is nothing to wait for.
        let cause = Double(refusal?.rawValue ?? -1)
        await FirstOpenTrace.shared.mark(
            "finishing.rearm",
            ["attempt": Double(attempt), "waitSeconds": intent, "cause": cause],
            text: ["phase": "queue"]
        )
        let waitingInsideThePass = isIndexing
        // Restored rather than reassigned on the way out: this function does
        // not know which stage it is waiting inside, and until 0821 it put
        // "Writing your captions" back on a screen where nothing writes.
        let statusBeforeTheWait = indexingStatus
        if waitingInsideThePass, plan != .noWait {
            indexingStatus = "Letting your phone cool down"
        }
        let began = ContinuousClock.now
        let report = await FinishingCoolLoop.sliceWait(
            plan: plan,
            sliceSeconds: Self.passHeartbeatSliceSeconds,
            now: { Self.secondsSinceLaunch() },
            sleep: { seconds in
                do {
                    try await Task.sleep(for: .seconds(seconds))
                    return true
                } catch {
                    // A cancelled task's sleep throws instantly. The wait did
                    // not happen, so it is not priced as one.
                    return false
                }
            },
            admits: { [weak self] in self?.inferenceAdmission() ?? true },
            beat: { [weak self] in
                guard let self, waitingInsideThePass else { return }
                self.notePassHeartbeat()
            }
        )
        await FirstOpenTrace.shared.mark(
            "finishing.rearmed",
            [
                "attempt": Double(attempt),
                "waitSeconds": intent,
                // Priced from the clock, as it always was — the loop's own
                // accounting spends the ceiling from this number.
                "waitedSeconds": Self.wholeSeconds(since: began),
                "cancelled": report.end == .cancelled ? 1 : 0,
                "admitted": report.end == .admitted ? 1 : 0,
                "slices": Double(report.slices),
                "cause": cause,
            ],
            text: ["phase": "queue"]
        )
        if waitingInsideThePass, plan != .noWait {
            indexingStatus = statusBeforeTheWait
        }
    }

    /// A monotonic second count for the Core wait primitive. `ContinuousClock`
    /// is not a `Double`, and the primitive's clock is injected so a test can
    /// own it.
    private static func secondsSinceLaunch() -> Double {
        ProcessInfo.processInfo.systemUptime
    }

    /// ONE ARM GREW THE PLAN, AND HERE IS ITS NAME AND ITS PRICE.
    ///
    /// Silence was the whole defect: five subtractions in `indexLibrary` can
    /// turn scored assets back into pending work, and the only visible
    /// consequence is a progress bar that starts again from a number the
    /// reader has already watched go by. A count with a cause makes the next
    /// pull answerable in one line instead of a night.
    private func noteMigrationRescore(_ cause: PlanGrowthCause, count: Int) {
        guard count > 0 else { return }
        let code = Double(cause.rawValue)
        let total = Double(count)
        Task {
            await FirstOpenTrace.shared.mark(
                "migration.rescore", ["cause": code, "count": total]
            )
        }
    }

    /// Whole seconds since an instant, in the units the trace reports waits
    /// in.
    private static func wholeSeconds(since instant: ContinuousClock.Instant) -> Double {
        Double(instant.duration(to: .now).components.seconds)
    }

    // MARK: - the storefront's numbers

    /// The loading bar. The denominator is the pass plan
    /// (`FirstPassRevealHold.barDenominator`); the numerator is scored
    /// assets. The bloom's asset-equivalent credit went with the bloom — the
    /// queue banks sentences all through the scan, so there is no block of
    /// end-of-scan caption work left for the bar to account for.
    private func publishRevealProgress(scoredAssetCount: Int) {
        let credited = Double(scoredAssetCount)
        let fraction = min(0.99, credited / Double(max(1, revealBarDenominator)))
        let step = Int(fraction * 100)
        guard step != lastPublishedProgressStep else { return }
        lastPublishedProgressStep = step
        indexingStatus = "Loading your feed · \(step)%"
        indexingProgress = fraction
    }

    /// R7-1 — THE PASS CAN DIE WITHOUT A DEATH CERTIFICATE, so something has
    /// to notice. A charger-window BG pass killed by the user opening the app
    /// is never relaunched; a PhotoKit continuation with no timeout can hang a
    /// foreground pass forever. Both leave `isIndexing` lying and the feed
    /// frozen at whatever the cap last published — measured on his phone
    /// 2026-08-08: frozen at 38 posts for the process lifetime. The generation
    /// makes abandonment safe (a thawed zombie exits at its next loop boundary
    /// instead of interleaving with its replacement); the heartbeat makes a
    /// hang detectable; `ensurePassAlive` is the noticer.
    /// Saved-from-web verdicts earned at scoring moments, awaiting the next
    /// batched record rewrite (same rhythm as `cameraMetadataUpdates`). A
    /// property rather than a loop local because the describer gates must be
    /// able to consult it during the between-reruns window — the record
    /// itself only learns the hint at the batch apply.
    @ObservationIgnored private var stagedSavedFromWeb: [String: Bool] = [:]

    @ObservationIgnored private var passGeneration = 0
    /// How many passes have actually ENTERED `indexLibrary` in this process.
    /// Not a diagnostic ornament: it is the difference between "the starter
    /// began the first pass" and "the starter began the ninth", and the trace
    /// could not tell those apart at all before 0821.
    @ObservationIgnored private var passesEnteredThisProcess = 0
    /// Whether Start Over has emptied the index under this process. The single
    /// fact that makes a whole-roll re-plan legible instead of alarming.
    @ObservationIgnored private var wipedThisProcess = false
    /// The published depth the feed has last been told about. A property and
    /// not a loop local because TWO things extend the floor now: scoring
    /// progress (the indexing loop) and the reader's own page turns (the
    /// margin publishes ahead of the thumb) — and the page-turn path must
    /// work while the loop is paused, which is exactly the backgrounded-and-
    /// resumed state his morning froze in.
    @ObservationIgnored private var lastPublishedDepth = 0
    @ObservationIgnored private var lastPassHeartbeat: ContinuousClock.Instant?
    @ObservationIgnored private var passWatchdogTask: Task<Void, Never>?
    /// A watchdog relaunch in progress: the abandoned pass has been cancelled
    /// and is being WAITED FOR, and no replacement may start until it has
    /// actually left. See `ensurePassAlive`'s cause-2 branch.
    @ObservationIgnored private var passHandoffTask: Task<Void, Never>?
    /// When that drain began — the claim's expiry, and its identity.
    ///
    /// Both, from one value, because both questions are about the same
    /// instant: `ensurePassAlive` asks whether the claim is still young enough
    /// to honour, and the handoff asks on the way out whether the claim it is
    /// about to clear is still its own.
    @ObservationIgnored private var passHandoffStartedAt: ContinuousClock.Instant?

    /// How long a cancelled pass is given to actually stop before the watchdog
    /// gives up on a clean handover and relaunches over the top of it.
    ///
    /// A cancelled pass leaves at its next stage boundary (`passShouldLeave`),
    /// so a healthy drain is one stage long — a frame read, or at worst one
    /// Core rebuild. Forty-five seconds is comfortably past that on any roll
    /// and still bounded, which is the whole requirement: the pass being
    /// waited on is the one just declared hung, and the failure mode of
    /// waiting forever (a session with no pass at all) is worse than the
    /// failure mode of giving up (the racy relaunch that shipped before this).
    nonisolated private static let passDrainCeilingSeconds: Double = 45

    /// THE BEAT. One line, and every long stage of the first pass owes it one.
    ///
    /// A method rather than the bare assignment it replaces, for a reason the
    /// 2026-08-19 trace paid for: the watchdog's bar is "no beat for two
    /// minutes", and answering "which stages can be silent longer than that?"
    /// meant grepping for an anonymous assignment to a private var and then
    /// reading every `await` in a 7,000-line file to see which ones it did not
    /// cover. It missed three. Named, the beat is greppable, and the question
    /// "does this stage beat?" has an answer you can see from the call site.
    ///
    /// What it means, so it is not sprinkled where it does not belong: THIS
    /// PASS GOT SOMEWHERE. Not "this pass is alive" — a timer could say that,
    /// and a timer would keep a genuinely wedged pass looking healthy forever.
    /// Every caller is at a boundary the pass only reaches by making progress:
    /// an asset committed, a re-arm survived, a Core stage finished, one more
    /// frame read. The one exception is documented where it is taken (the
    /// storefront hold, which is a wait the pass CHOSE and whose length it
    /// knows in advance).
    ///
    /// Cheap by construction — a timestamp write, no allocation, no actor hop
    /// — because the tightest caller runs once per scored asset.
    private func notePassHeartbeat() {
        lastPassHeartbeat = .now
    }

    /// How finely a wait the pass CHOSE is cut, so that sitting through it
    /// cannot be mistaken for a hang.
    ///
    /// Comfortably inside the watchdog's two-minute bar with room for a
    /// scheduler that is busy elsewhere, and coarse enough that the longest
    /// such wait — the 150-second storefront hold — costs seven timestamp
    /// writes rather than a poll.
    nonisolated private static let passHeartbeatSliceSeconds: Double = 20

    /// One launch-time pass over the index for descriptions written before
    /// the degeneration guard existed. A repetition loop that already
    /// persisted ("Sheepaepaep…", 0809 — captioned "sheep poop") is erased,
    /// and the posts it captioned are un-finished so the enhancement worker
    /// re-opens them: a caption written from a loop is not finished,
    /// whatever its stamp says. Idempotent and free once the index is clean.
    private func purgeDegenerateDescriptions() {
        var poisoned: Set<String> = []
        for (id, signal) in persisted.signals {
            if let sentence = signal.sceneDescription,
               SceneDescriptionReader.looksDegenerate(sentence) {
                persisted.signals[id]?.sceneDescription = nil
                // The bank stamp goes with the sentence: a poisoned sentence
                // never happened, so the asset is owed a fresh look.
                persisted.checkpoint.sentenceVersions?.removeValue(forKey: id)
                poisoned.insert(id)
            }
        }
        guard !poisoned.isEmpty else { return }
        // The posts those sentences fed used to be un-finished here as well,
        // so the caption worker would re-open them. No caption ever read a
        // sentence again after 0821 — the words come from the calendar and
        // the gazetteer — so erasing the sentence and its bank stamp is the
        // whole repair, and the frame is simply owed a saner look.
        saveSoon(afterSeconds: 8)
    }

    /// Which caller paid for a look. A sweep that never describes a member
    /// frame and a loading screen that describes nothing but the showcase are
    /// two different bugs, and the outcome alone cannot tell them apart.
    private enum DescribeCaller: Double {
        case captionWriter = 0
        case memberSweep = 1
        case loadingShowcase = 2
    }

    /// Every look, counted; the first two of each kind, described.
    ///
    /// THE BUDGET IS THE POINT. A line per look is thirteen thousand lines on
    /// his roll and the trace is the one file that has to survive a jetsam to
    /// be read — so the rule is: the first two of every outcome class get a
    /// full line (duration, characters, tokens, whether the token ceiling cut
    /// it off), everything after that is a counter, and the counters are
    /// flushed onto the coarse milestones the pass already writes. One pull,
    /// and the phone names the cause.
    @ObservationIgnored private var describeOutcomeCounts: [Double: Int] = [:]
    @ObservationIgnored private var describeOutcomeMilliseconds: [Double: Double] = [:]

    private func recordDescribe(
        _ report: DescribeReport,
        from caller: DescribeCaller
    ) async {
        let key = report.outcome.rawValue
        let seen = (describeOutcomeCounts[key] ?? 0) + 1
        describeOutcomeCounts[key] = seen
        describeOutcomeMilliseconds[key, default: 0] += report.milliseconds
        guard seen <= 2 else { return }
        await FirstOpenTrace.shared.mark("app.describe", [
            "out": key,
            "who": caller.rawValue,
            "ms": report.milliseconds.rounded(),
            "chars": Double(report.characters),
            "tokens": Double(report.tokens),
            "ceiling": report.hitTokenCeiling ? 1 : 0,
        ])
    }

    /// `n<outcome>` looks and `ms<outcome>` milliseconds, one line. Cheap
    /// enough to hang off every milestone that already writes a line.
    private func flushDescribeTally(_ event: String) async {
        guard !describeOutcomeCounts.isEmpty else { return }
        var fields: [String: Double] = [:]
        for (outcome, count) in describeOutcomeCounts {
            fields["n\(Int(outcome))"] = Double(count)
            fields["ms\(Int(outcome))"] =
                (describeOutcomeMilliseconds[outcome] ?? 0).rounded()
        }
        await FirstOpenTrace.shared.mark(event, fields)
    }

    /// - Parameter pageGeometryChanged: whether the QUEUE moved. Pass `false`
    ///   for a change that rewrites only WORDS.
    ///
    ///   The page plan is a projection of the queue — which posts, in what
    ///   order, holding which photographs. A caption is none of those. The
    ///   caption backfill publishes once per captioned post, so on his feed
    ///   that was up to 83 full rebuilds of the whole-feed plan, each one paid
    ///   inside a `body` while he was scrolling, in exactly the window where he
    ///   reported the scrolling being rough. Nothing about the drawn geometry
    ///   differed between any two of them.
    private func publishPersistedState(pageGeometryChanged: Bool = true) {
        persistedStateRevision &+= 1
        // The page plan is a projection of the queue, so it dies with the
        // revision that produced it rather than being invalidated at each of
        // the seven places the queue can move.
        if pageGeometryChanged { feedPagePlan = nil }
    }

    // MARK: - The page plan

    /// Every page of the feed, keyed by post, with the template each one is
    /// drawn as.
    ///
    /// It is computed for the WHOLE feed at once and cached, and that is a
    /// requirement rather than an optimisation: the template library's
    /// anti-repetition ledger crosses post boundaries — "no two consecutive
    /// multi-photograph pages anywhere in the feed share a silhouette" is a
    /// claim about the feed, not about a post — so a view that asked for one
    /// post's pages in isolation could not answer it.
    @ObservationIgnored private var feedPagePlan: [String: [PlannedPage]]?

    /// THE PROPORTIONS OF THE PAGE THIS READER'S PHONE DRAWS, width over
    /// height in points. The reference page until the feed measures itself;
    /// see `PageComposition.fitted(toPageAspect:frames:)` for what depends on
    /// it. Setting it throws the plan away, because the plan is a projection
    /// of the page as much as of the queue.
    var devicePageAspect: Double = PageShape.referencePageAspect {
        didSet {
            guard abs(devicePageAspect - oldValue) > 1e-9 else { return }
            feedPagePlan = nil
        }
    }

    /// The pages of one post, in the shapes the packer chose and the templates
    /// the library chose.
    func plannedPages(for post: PostSpec) -> [PlannedPage] {
        _ = persistedStateRevision
        if let cached = feedPagePlan?[post.id] { return cached }
        // A PUBLISHED POST THE PLAN HAS NEVER HEARD OF MEANS THE FEED GREW.
        //
        // This used to fall straight through to the one-post fallback below,
        // which is a fresh anti-repetition ledger — correct for a preview,
        // wrong for a post that has neighbours, and permanently wrong, because
        // nothing would ever plan it in company again. That was survivable
        // while every depth change threw the plan away; now that a deeper
        // prefix keeps it (see the publish in the indexing loop), the growth
        // has to be planned here instead. The composer is a left-to-right fold
        // over `posts`, so replanning a longer prefix reproduces the existing
        // pages exactly and adds the new ones with the ledger they belong to.
        if feedPagePlan == nil || posts.contains(where: { $0.id == post.id }) {
            rebuildFeedPagePlan()
            if let cached = feedPagePlan?[post.id] { return cached }
        }
        // A post the reader can see that is not in the published queue — a
        // preview, a test harness — still has to draw. It gets the same
        // packing and a fresh ledger, which is exactly one post's worth of
        // anti-repetition and honest about it.
        var composer = FeedPageComposer()
        composer.beginPost()
        return pagePlan(for: post, composer: &composer)
    }

    private func rebuildFeedPagePlan() {
        var composer = FeedPageComposer()
        var plan: [String: [PlannedPage]] = [:]
        for post in posts {
            composer.beginPost()
            plan[post.id] = pagePlan(for: post, composer: &composer)
        }
        feedPagePlan = plan
    }

    private func pagePlan(
        for post: PostSpec, composer: inout FeedPageComposer
    ) -> [PlannedPage] {
        var assetsForPost: [String: AssetRecord] = [:]
        for id in post.orderedAssetIDs {
            if let record = assetsByStableID[id] { assetsForPost[id] = record }
        }
        return FeedPagePlanner.plan(
            posts: [post],
            assetsByID: assetsForPost,
            templateFrame: templateFrame(for:),
            pageAspect: devicePageAspect,
            composer: &composer,
            // THE 768-d PRINT, never `persisted.signals[id].featureVector`.
            // The packer refuses to put two frames of one continuous take on
            // one page and the bar it uses (`sameMomentPageDistance`) was
            // fitted in the device's own embedding space; the compact 64-d
            // fallback is a different geometry, at 8% of the resolution, and
            // reading it here would apply a bar that means nothing in it. A
            // frame with no print carries no opinion, which is the same
            // answer this call gave before the argument existed.
            vector: { [fullEmbeddings] id in
                fullEmbeddings[id].map { $0.map(Double.init) }
            }
        ).first ?? []
    }

    /// What one photograph brings to the template solver: its shape, the crop
    /// hints the device already computed for it, and the colour it averages to.
    ///
    /// The hints have been persisted for every asset since long before this and
    /// had never been drawn — `ExportService` took the parameter and discarded
    /// it, and every display path was aspect-fit. This is the read that puts
    /// them on screen.
    private func templateFrame(for id: String) -> TemplateFrame? {
        guard let record = assetsByStableID[id] else { return nil }
        return TemplateFrame(
            aspect: Double(max(1, record.pixelWidth))
                / Double(max(1, record.pixelHeight)),
            // The boxes live on the SIGNAL, not on the hint — the hint has
            // only ever carried their centre — so they are read here and
            // handed across. Empty for any frame scored before they were
            // persisted, which is "never asked", not "no subject".
            hint: persisted.cropHints[id].map {
                TemplateCropHint(
                    $0, salientRects: persisted.signals[id]?.salientRects ?? []
                )
            },
            meanLinearRGB: persisted.signals[id]?.meanLinearRGB
        )
    }

    private func rebuildAssetIndex() {
        assetsByStableID = Dictionary(
            uniqueKeysWithValues: persisted.assets.map { ($0.stableID, $0) }
        )
    }

    /// FIELD-TESTED AND ROLLED BACK (2026-08-03): opening the feed at ~20
    /// posts from the partial index. The index walks the roll
    /// chronologically, so the mid-index feed is an honest portrait of
    /// whatever ERA is scored so far — on the real roll that meant 52 of
    /// the first 107 posts were the 2022 dog. Pinned-once-shown then locks
    /// that skew in. Streaming needs era-spread scoring and subject pacing
    /// BEFORE it needs a gate change — the ground-up redesign owns that;
    /// until then the feed waits for the complete pass, which cannot skew.
    /// Whether there is a feed worth showing instead of the loading screen.
    ///
    /// An OPEN REVEAL counts, not only a completed pass. The streaming gate
    /// opening is the moment the app decided this assembly was fit for a human
    /// to read; requiring `lastCompletedAt` on top of that meant a pass that
    /// was interrupted — which is every pass on a large roll — could never
    /// leave `.indexing`, however much finished feed it was sitting on. See
    /// the same predicate in `start()`.
    private var firstFeedGateSatisfied: Bool {
        guard !posts.isEmpty else { return false }
        return persisted.checkpoint.lastCompletedAt != nil
            || persisted.feedState.streamingReveal?.isOpen == true
    }

    #if DEBUG
    /// Test-only seam for verifying that ignored persistence mutations are
    /// published through `persistedStateRevision`.
    func replacePersistedStateForTesting(_ state: PersistedReplayState) {
        persisted = state
        rebuildAssetIndex()
        publishPersistedState()
    }

    /// The queue's decision surface, for the app-target tests. Values rather
    /// than behaviour: arming the real worker would load 2.9 GB of weights,
    /// which is precisely what these rules exist to schedule.
    var describeQueueForTesting: (
        workPending: Bool,
        workerIsArmed: Bool,
        holdsHardware: Bool,
        frozen: Set<String>,
        barDenominator: Int
    ) {
        (
            describeWorkPending,
            describeWorkerTask != nil,
            describerHoldsHardware,
            reachedPostIDs,
            revealBarDenominator
        )
    }

    /// The ONE priority function's answer against the model's live state,
    /// without a worker, without weights.
    func describeTargetsForTesting(
        limit: Int,
        openingOnly: Bool = false
    ) -> [DescribeTarget] {
        describeTargets(
            limit: limit,
            openingOnly: openingOnly,
            excluding: [],
            shapes: SavedContentProvenance.CameraShapes(
                assets: persisted.assets
            )
        )
    }

    /// The page-turn pre-check, without the worker it would kick.
    func readerIsNearUndescribedPostsForTesting(at index: Int) -> Bool {
        readerIsNearUndescribedPosts(at: index)
    }

    /// How many posts one full drain of the queue could reach.
    var describeSweepReachForTesting: Int {
        posts.count
    }

    func markPassCompletedForTesting() {
        persisted.checkpoint.lastCompletedAt = .now
    }

    #endif

    private func retainPendingIndexReason(_ reason: IndexReason) {
        guard let pendingIndexReason else {
            self.pendingIndexReason = reason
            return
        }
        if indexPriority(reason) > indexPriority(pendingIndexReason) {
            self.pendingIndexReason = reason
        }
    }

    private func indexPriority(_ reason: IndexReason) -> Int {
        switch reason {
        case .manual:
            5
        case .exclusionsChanged:
            4
        case .initial:
            3
        case .libraryChange:
            2
        case .background:
            1
        }
    }

    /// Coalesces full-state snapshots. The state is a single JSON document
    /// covering every asset and signal, so per-swipe saves were a steady CPU
    /// tax; scroll-position bookkeeping tolerates seconds of latency because
    /// scene-phase changes and the Vision loop still checkpoint directly.
    private func saveSoon(afterSeconds delay: Double = 0.5) {
        pendingSaveTask?.cancel()
        pendingSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.pendingSaveTask = nil
            await self.savePersisted()
        }
    }

    private func libraryFingerprint(_ assets: [AssetRecord]) -> String {
        var hasher = SHA256()
        for asset in assets.sorted(by: { $0.stableID < $1.stableID }) {
            hasher.update(data: Data(asset.stableID.utf8))
            var milliseconds = Int64(asset.creationDate.timeIntervalSince1970 * 1_000).bigEndian
            withUnsafeBytes(of: &milliseconds) { hasher.update(bufferPointer: $0) }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func anonymizedSnapshot() -> IndexSnapshot {
        let hashedAssets = persisted.assets.map { asset -> AssetRecord in
            var value = asset
            value.stableID = hashIdentifier(asset.stableID)
            value.burstID = asset.burstID.map(hashIdentifier)
            if let coordinate = asset.coordinate {
                let grid = 0.2
                value.coordinate = Coordinate(
                    latitude: (coordinate.latitude / grid).rounded() * grid,
                    longitude: (coordinate.longitude / grid).rounded() * grid
                )
            }
            return value
        }
        let hashedSignals = Dictionary(uniqueKeysWithValues: persisted.signals.values.map { signal in
            var value = signal
            value.assetID = hashIdentifier(signal.assetID)
            return (value.assetID, value)
        })
        let hashedDecisions = persisted.decisions.map { decision -> AssetDecision in
            let id = hashIdentifier(decision.assetID)
            let disposition: AssetDisposition
            switch decision.disposition {
            case .pendingVision:
                disposition = .pendingVision
            case .available:
                disposition = .available
            case let .junk(reason):
                disposition = .junk(reason: reason)
            case let .deduped(keptSiblingID):
                disposition = .deduped(keptSiblingID: hashIdentifier(keptSiblingID))
            case let .cohesionDemoted(clusterID, featureDistance, labelOverlap):
                disposition = .cohesionDemoted(
                    clusterID: hashIdentifier(clusterID),
                    featureDistance: featureDistance,
                    labelOverlap: labelOverlap
                )
            case let .excluded(rule):
                disposition = .excluded(rule: rule)
            }
            return AssetDecision(assetID: id, disposition: disposition)
        }
        return IndexSnapshot(
            assets: hashedAssets,
            signals: hashedSignals,
            decisions: hashedDecisions
        )
    }

    private func hashIdentifier(_ value: String) -> String {
        SHA256.hash(data: Data(("Replay.snapshot.v1|" + value).utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static func topViewController(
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
