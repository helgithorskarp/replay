import BackgroundTasks
import Foundation
import ReplayCore
import UIKit

/// The expiry signal, readable from the system's queue AND from the main
/// actor.
///
/// At file scope because `BGTask.expirationHandler` is registered with
/// `using: nil`: it is invoked on a system background queue and cannot touch
/// `@MainActor` state, and a type nested inside a `@MainActor` class inherits
/// that isolation.
private final class ExpirationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var expired = false
    var isExpired: Bool { lock.withLock { expired } }
    func set() { lock.withLock { expired = true } }
}

/// The overnight pass: whatever is left of the library, scored while the phone
/// is on its charger.
///
/// A request is outstanding at all times, and an adequate one is left alone
/// (`BackgroundPassPolicy.pendingIsAdequate`). `scheduleNextPass()` runs on
/// every transition to `.active`, so a request dated afresh each time would
/// never become eligible for somebody who opens the app every day.
///
/// iOS decides whether a window is granted: background budget, usage history,
/// Low Power Mode and thermal state all count, and no amount of scheduling
/// changes that. So every window is traced — `bg.submit`, `bg.window.start`,
/// `bg.window.end` — and "did this phone get a window last night, and what did
/// it do with it" is answered by the device instead of guessed at.
@MainActor
final class BackgroundIndexing {
    static let shared = BackgroundIndexing()
    static let identifier = "is.replay.app.index-library"

    private weak var appModel: AppModel?
    private var scheduling: Task<Void, Never>?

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
        let state = appModel.backgroundWorkState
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
                    "reason": Self.reasonCode(wanted.reason),
                    "unscored": Double(state.unscoredAssetCount),
                ])
                return
            }
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
        }

        let request = BGProcessingTaskRequest(identifier: Self.identifier)
        // Kept true, deliberately. Scoring is hours of neural engine, the
        // deferred pass is a download-and-decode marathon, and `DeferredFetchGate`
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
            "reason": Self.reasonCode(wanted.reason),
            "unscored": Double(state.unscoredAssetCount),
        ])
    }

    /// Trace fields are doubles, so the reason travels as a code. The numbers
    /// are a contract with every trace already taken, gaps included.
    ///
    /// 0 firstPassUnfinished · 1 scoringIncomplete · 2 deferredFetch · 4 settled
    private static func reasonCode(
        _ reason: BackgroundPassPolicy.Request.Reason
    ) -> Double {
        switch reason {
        case .firstPassUnfinished: 0
        case .scoringIncomplete: 1
        case .deferredFetch: 2
        default: 4
        }
    }

    /// 0 completed · 1 expired · 4 cancelled
    private static func outcomeCode(_ outcome: BackgroundWindowOutcome) -> Double {
        switch outcome {
        case .completed: 0
        case .expired: 1
        default: 4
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
        // installed is a process the system kills rather than asks. It is
        // re-pointed at the pass itself once there is one to cancel.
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

        let state = appModel.backgroundWorkState
        let plan = BackgroundPassPolicy.work(for: state)
        // 0 nothing to do · 1 scoring
        let planCode: Double = plan == .none ? 0 : 1
        await FirstOpenTrace.shared.mark("bg.window.start", [
            "unscored": Double(state.unscoredAssetCount),
            "plan": planCode,
        ])

        guard plan != .none else {
            await FirstOpenTrace.shared.mark("bg.window.end", [
                "outcome": Self.outcomeCode(.completed),
                "plan": planCode,
            ])
            await scheduleNextPassNow()
            task.setTaskCompleted(success: true)
            return
        }

        let openedAt = ContinuousClock.now
        let work = Task { @MainActor [weak appModel] in
            await appModel?.indexLibrary(reason: .background)
        }
        // Re-pointed the moment the task exists, and before this function
        // suspends, so nothing has been scored yet when the handler goes in.
        task.expirationHandler = {
            expiration.set()
            work.cancel()
        }
        await work.value
        // `indexLibrary` saves at its interruption points, but a pass that
        // ended at a demotion boundary or an early return has not necessarily
        // just written.
        await appModel.checkpointNow()

        let elapsed = openedAt.duration(to: .now)
        let outcome: BackgroundWindowOutcome = expiration.isExpired
            ? .expired
            : (work.isCancelled ? .cancelled : .completed)
        await FirstOpenTrace.shared.mark("bg.window.end", [
            "outcome": Self.outcomeCode(outcome),
            "plan": planCode,
            "seconds": Double(elapsed.components.seconds),
            "unscored": Double(appModel.unscoredAssetCount),
        ])
        // WITH THE FACTS THE WINDOW PRODUCED: the submit at the top of this
        // function was made before the pass. Awaited, because
        // `setTaskCompleted` hands the process back to the system.
        await scheduleNextPassNow()
        task.setTaskCompleted(success: outcome == .completed)
    }
}
