import BackgroundTasks
import Foundation
import ReplayCore
import UIKit

/// The expiry signal, readable from the system's queue AND from the main
/// actor.
///
/// Deliberately at file scope. `BGTask.expirationHandler` is registered with
/// `using: nil`, so it is invoked on a system background queue and cannot
/// touch `@MainActor` state — and a type nested inside a `@MainActor` class
/// inherits that isolation, which would make this unusable from the one
/// context it exists for. The window loop also has to read it synchronously
/// between posts, so an actor is out too.
private final class ExpirationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var expired = false
    var isExpired: Bool { lock.withLock { expired } }
    func set() { lock.withLock { expired = true } }
}

/// The overnight pass.
///
/// ## THIS WAS DEAD CODE AND NOBODY COULD TELL
///
/// `scheduleNextPass()` runs on every transition to `.active`
/// (`ReplayApp.swift`), and it used to cancel the outstanding request and
/// submit a new one with `earliestBeginDate` pushed to +24 h *from that
/// moment*. A user who opens Replay once a day reset the clock for ever and
/// the task never became eligible — so "it finishes later in the background"
/// was false for exactly the users who use the app (`app-weight.md` §5.2.1).
/// The plist wiring was correct the whole time, which is why this looked fine.
/// `BackgroundPassPolicy.pendingIsAdequate` is now where that rule lives, and
/// `openingTheAppNeverPostpones` is the test that keeps it there.
///
/// ## AND THEN IT WAS HALF-DEAD, WHICH IS HARDER TO SEE
///
/// The window ended when SCORING ended. `indexLibrary` arms the caption
/// enhancement worker as a detached task on its way out; this file awaited
/// only `indexLibrary`, called `setTaskCompleted`, and the system suspended
/// the process with the bloom one post in. Worse, the bloom could not have run
/// anyway: `captionPost` gated the describer on `isSceneActive`, which a
/// background pass sets to false by definition.
///
/// That is the whole explanation for the number that matters — three feeds
/// pulled off the owner's phone, 190 posts, **zero model captions**. Not the
/// writer, not the weights, not the prompt. The pass that would have run them
/// has never once been allowed to reach its end on that device.
///
/// So a window now does three things it did not:
///
///   1. **Spends itself on what is actually left.** A fully scored library
///      skips `indexLibrary` entirely — otherwise the metadata fetch, the
///      record index and a full pipeline rerun eat the window before the sweep
///      is armed at the very end of it.
///   2. **Stays open for the bloom**, chunked and thermally gated, checkpointing
///      often enough that an expiry costs one chunk rather than the night.
///   3. **Re-asks with fresh facts** on the way out, so a night that ran out of
///      time is followed by another night rather than by a 24-hour floor.
///
/// ## WHAT NONE OF IT PROMISES
///
/// iOS grants what iOS grants. Background budget, usage history, Low Power
/// Mode, thermal state and the user's own habits all decide whether any of
/// this executes, and no amount of scheduling changes that. Every window is
/// therefore traced — `bg.submit`, `bg.window.start`, `bg.window.end` — so the
/// question "did his phone get a window last night, and what did it do with
/// it" is answerable from the device instead of guessed at. Measure, do not
/// promise.
@MainActor
final class BackgroundIndexing {
    static let shared = BackgroundIndexing()
    static let identifier = "is.replay.app.index-library"

    private weak var appModel: AppModel?
    private var scheduling: Task<Void, Never>?

    /// Whether the last sweep window closed a single stamp.
    ///
    /// In `UserDefaults` rather than the index because it decides a SCHEDULE,
    /// not a feed: a post whose hero cannot be described is stamped
    /// `template / sawDescription: false`, which is deliberately not finished,
    /// so it stays undescribed for ever. Without this, such a library would ask
    /// the system for a charger window every two hours until the phone was
    /// replaced and achieve nothing in any of them. See
    /// `BackgroundPassPolicy.request(for:)`.
    private static let sweepProgressKey = "is.replay.app.bg.sweepMadeProgress"

    private var sweepMadeProgressLastWindow: Bool {
        get {
            // Absent means "never tried", which must read as progress or a
            // fresh install would start out braked.
            UserDefaults.standard.object(forKey: Self.sweepProgressKey)
                as? Bool ?? true
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.sweepProgressKey) }
    }

    private init() {}

    func register(appModel: AppModel) {
        self.appModel = appModel
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.identifier,
            using: nil
        ) { task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor [weak self] in
                await self?.handle(processingTask)
            }
        }
    }

    func scheduleNextPass() {
        scheduling?.cancel()
        scheduling = Task { @MainActor [weak self] in
            await self?.submitIfNeeded()
        }
    }

    /// The same thing, awaited. `setTaskCompleted` hands the process straight
    /// back to the system, so a schedule fired off into a detached task on the
    /// way out is a schedule that may never be submitted at all.
    private func scheduleNextPassNow() async {
        scheduling?.cancel()
        scheduling = nil
        await submitIfNeeded()
    }

    /// Submits a request only when there is not already an adequate one
    /// pending, and traces both outcomes.
    ///
    /// The submit failure is the reason this is traced at all. It used to be
    /// swallowed into a `#if DEBUG print`, which means that in the build the
    /// owner actually runs, "the app asked and was refused" and "the app never
    /// asked" produce byte-identical evidence: nothing. `BGTaskScheduler`
    /// refuses for reasons that are entirely plausible here — too many
    /// pending requests, the identifier missing from the plist in some build
    /// variant, Background App Refresh switched off by the user — and every
    /// one of them looks like "the pass just doesn't finish".
    private func submitIfNeeded() async {
        guard let appModel else { return }
        let state = await appModel.backgroundWorkState(
            sweepMadeProgressLastWindow: sweepMadeProgressLastWindow
        )
        let wanted = BackgroundPassPolicy.request(for: state)

        let pending = await BGTaskScheduler.shared.pendingTaskRequests()
        if let existing = pending.first(where: { $0.identifier == Self.identifier }) {
            let existingRequiresNetwork = (existing as? BGProcessingTaskRequest)?
                .requiresNetworkConnectivity ?? false
            let beginsIn = (existing.earliestBeginDate ?? .distantFuture)
                .timeIntervalSinceNow
            if BackgroundPassPolicy.pendingIsAdequate(
                pendingBeginsIn: beginsIn,
                pendingRequiresNetwork: existingRequiresNetwork,
                wanted: wanted
            ) {
                // THE OTHER HALF OF THE ANSWER, and the half that was missing.
                //
                // Leaving a pending request alone used to log nothing, so a
                // launch on a phone that has been waiting three days for a
                // window produced exactly the same evidence as a launch on a
                // phone that never asked. `beginsIn` going deeply negative
                // here is the readable form of "iOS has been sitting on our
                // request since then and has granted nothing" — which is a
                // fact about the system, not a bug to fix in this file, and
                // the only way anyone will ever know it is true.
                await FirstOpenTrace.shared.mark("bg.pending", [
                    "beginsIn": beginsIn,
                    "net": existingRequiresNetwork ? 1 : 0,
                    "reason": Double(Self.reasonCode(wanted.reason)),
                    "unscored": Double(state.unscoredAssetCount),
                    "undescribed": Double(state.undescribedPostCount),
                ])
                return
            }
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
        }

        let request = BGProcessingTaskRequest(identifier: Self.identifier)
        // Kept true, deliberately. The deferred pass is a download-and-decode
        // marathon, the sweep is hours of neural engine, and `DeferredFetchGate`
        // refuses the network off external power anyway — so a window granted
        // on battery would be spent discovering it cannot do the work, on
        // someone's battery. Apple's own posture for this workload is the
        // same: processing tasks are "scheduled overnight when device
        // charges".
        request.requiresExternalPower = wanted.requiresExternalPower
        request.requiresNetworkConnectivity = wanted.requiresNetworkConnectivity
        request.earliestBeginDate = .now.addingTimeInterval(wanted.earliestBeginDelay)
        var submitted = true
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            submitted = false
        }
        await FirstOpenTrace.shared.mark("bg.submit", [
            "ok": submitted ? 1 : 0,
            "floor": wanted.earliestBeginDelay,
            "net": wanted.requiresNetworkConnectivity ? 1 : 0,
            "reason": Double(Self.reasonCode(wanted.reason)),
            "unscored": Double(state.unscoredAssetCount),
            "undescribed": Double(state.undescribedPostCount),
            "describer": state.describerIsAvailable ? 1 : 0,
        ])
    }

    /// Trace fields are doubles, so the reason travels as a code. Kept beside
    /// the enum it encodes rather than in a reader on the Mac, which is how
    /// the last two of these drifted.
    ///
    /// 0 firstPassUnfinished · 1 scoringIncomplete · 2 deferredFetch ·
    /// 3 captionBloom · 4 settled · 5 sweepStalled
    private static func reasonCode(_ reason: BackgroundPassPolicy.Request.Reason) -> Int {
        switch reason {
        case .firstPassUnfinished: 0
        case .scoringIncomplete: 1
        case .deferredFetch: 2
        case .captionBloom: 3
        case .settled: 4
        case .sweepStalled: 5
        }
    }

    /// 0 completed · 1 expired · 2 thermal · 3 stalled · 4 cancelled
    private static func outcomeCode(_ outcome: BackgroundWindowOutcome) -> Int {
        switch outcome {
        case .completed: 0
        case .expired: 1
        case .thermal: 2
        case .stalled: 3
        case .cancelled: 4
        }
    }

    private func handle(_ task: BGProcessingTask) async {
        // FIRST, AND BEFORE ANYTHING CAN FAIL. The request that launched us is
        // consumed; if this process is killed outright — no expiry, no unwind
        // — an app with no pending request has no more nights until the owner
        // next opens it. The end-of-window submit below refines this one with
        // facts that only exist after the work; it can never postpone it,
        // because `pendingIsAdequate` only ever replaces a pending request
        // with a SOONER one.
        scheduleNextPass()

        guard let appModel else {
            task.setTaskCompleted(success: false)
            return
        }

        // INSTALLED BEFORE THE FIRST AWAIT, not before the first asset.
        // `prepareForBackgroundPass` decodes the whole index — 13 MB on his
        // phone — and a window expiring inside that decode with no handler
        // installed is a process the system kills rather than asks. The
        // handler is re-pointed at each phase's task below; the flag it sets
        // is what every loop actually reads.
        let expiration = ExpirationFlag()
        task.expirationHandler = { expiration.set() }

        guard await appModel.prepareForBackgroundPass() else {
            await FirstOpenTrace.shared.mark("bg.window.skipped")
            task.setTaskCompleted(success: false)
            return
        }
        guard !expiration.isExpired else {
            // A window whose whole grant was spent loading the index. Traced
            // under its own name because it is a different diagnosis from a
            // window that worked and ran out: it says the grant is shorter
            // than this app's cold start, which no amount of chunking fixes.
            await FirstOpenTrace.shared.mark("bg.window.expiredInPrepare")
            task.setTaskCompleted(success: false)
            return
        }

        let state = await appModel.backgroundWorkState(
            sweepMadeProgressLastWindow: sweepMadeProgressLastWindow
        )
        let plan = BackgroundPassPolicy.work(for: state)
        await FirstOpenTrace.shared.mark("bg.window.start", [
            "unscored": Double(state.unscoredAssetCount),
            "undescribed": Double(state.undescribedPostCount),
            "describer": state.describerIsAvailable ? 1 : 0,
            "plan": Double(Self.planCode(plan)),
        ])

        guard plan != .none else {
            await FirstOpenTrace.shared.mark("bg.window.end", [
                "outcome": Double(Self.outcomeCode(.completed)),
                "plan": Double(Self.planCode(plan)),
            ])
            await scheduleNextPassNow()
            task.setTaskCompleted(success: true)
            return
        }

        appModel.beginBackgroundWindow()
        let openedAt = ContinuousClock.now
        let completedBefore = appModel.lastPassCompletedAt

        var scoringWasCancelled = false
        if plan == .scoring || plan == .scoringThenSweep {
            let work = Task { @MainActor [weak appModel] in
                await appModel?.indexLibrary(reason: .background)
            }
            // Re-pointed the moment the task exists, and before this function
            // suspends — so nothing has been scored yet when the handler goes
            // in. Installing it after the work could make progress is how the
            // checkpoint that survives an expiry became "whatever the journal
            // happened to have written".
            task.expirationHandler = {
                expiration.set()
                work.cancel()
            }
            await work.value
            scoringWasCancelled = work.isCancelled
            // Scoring's own checkpoint, before the sweep starts spending the
            // rest of the window. `indexLibrary` saves at its interruption
            // points, but a pass that ended at a demotion boundary or an early
            // return has not necessarily just written.
            await appModel.checkpointNow()
        }

        var sweep: BackgroundSweepReport?
        // THE SWEEP IS ENTERED ONLY WHEN SCORING IS GENUINELY DONE.
        //
        // "Done" is the checkpoint's completion stamp moving, not a count of
        // unscored assets reaching zero. Those are not the same thing on a
        // phone running Optimize Storage: assets whose pixels never come home
        // are re-opened for retry at the head of every pass, so a library that
        // completes perfectly well can carry a non-zero unscored count for
        // ever — and gating on it would mean the bloom never runs on exactly
        // the roll that needs it. A `.sweep` plan skipped indexing entirely
        // and is done by construction.
        let afterScoring = await appModel.backgroundWorkState(
            sweepMadeProgressLastWindow: sweepMadeProgressLastWindow
        )
        let scoringFinished = plan == .sweep
            || (appModel.lastPassCompletedAt != completedBefore
                && appModel.lastPassCompletedAt != nil)
        if !expiration.isExpired,
           !scoringWasCancelled,
           scoringFinished,
           afterScoring.sweepHasWork {
            let sweepTask = Task { @MainActor [weak appModel] in
                await appModel?.sweepDescriptionsInBackgroundWindow(
                    isExpired: { expiration.isExpired }
                )
            }
            // Re-pointed at the sweep, so an expiry during it is
            // answered by the same mechanism that answers one during scoring.
            task.expirationHandler = {
                expiration.set()
                sweepTask.cancel()
            }
            sweep = await sweepTask.value
            // ONLY A WINDOW THAT PROVED SOMETHING MAY MOVE THE BRAKE.
            //
            // This was `sweep.outcome != .cancelled` and `described > 0`, which
            // reads three completely different endings as the same verdict. A
            // `.thermal` stop is the phone being hot; an `.expired` one is the
            // system taking its window back after ninety seconds. Neither says
            // anything whatsoever about whether this library CAN be described
            // — and both were being recorded as "a full lap changed nothing",
            // which drops the schedule to the 24-hour settled floor. One hot
            // night bought a day of silence on a phone with thousands of posts
            // still waiting for words. `sweepProgressVerdict` returns nil for
            // the endings that are not evidence, meaning "leave the brake
            // where the last real verdict left it".
            if let sweep,
               let verdict = BackgroundPassPolicy.sweepProgressVerdict(
                   outcome: sweep.outcome,
                   described: sweep.described
               ) {
                sweepMadeProgressLastWindow = verdict
            }
        }

        appModel.closeBackgroundWindow()
        await appModel.checkpointNow()

        let elapsed = openedAt.duration(to: .now)
        let outcome: BackgroundWindowOutcome = expiration.isExpired
            ? .expired
            : (sweep?.outcome ?? (scoringWasCancelled ? .cancelled : .completed))
        await FirstOpenTrace.shared.mark("bg.window.end", [
            "outcome": Double(Self.outcomeCode(outcome)),
            "plan": Double(Self.planCode(plan)),
            "seconds": Double(elapsed.components.seconds),
            "described": Double(sweep?.described ?? 0),
            "laps": Double(sweep?.laps ?? 0),
            "unscored": Double(appModel.unscoredAssetCount),
            "undescribed": Double(appModel.undescribedPostCount),
        ])
        // WITH THE FACTS THE WINDOW PRODUCED. The submit at the top of this
        // function was made blind — before the pass, before the sweep — and on
        // a night that finished scoring it asked for the wrong thing. This one
        // knows whether the sweep is now the outstanding work, and awaiting it
        // matters: `setTaskCompleted` hands the process back to the system.
        await scheduleNextPassNow()
        task.setTaskCompleted(success: outcome == .completed)
    }

    /// 0 none · 1 scoring · 2 sweep · 3 scoringThenSweep
    private static func planCode(_ work: BackgroundPassPolicy.Work) -> Int {
        switch work {
        case .none: 0
        case .scoring: 1
        case .sweep: 2
        case .scoringThenSweep: 3
        }
    }
}
