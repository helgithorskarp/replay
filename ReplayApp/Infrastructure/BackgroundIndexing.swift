import BackgroundTasks
import Foundation
import ReplayCore
import UIKit

/// The expiry signal, readable from the system's queue AND from the main
/// actor.
///
/// At file scope because iOS does not say on which queue it calls
/// `BGTask.expirationHandler`, so that closure cannot touch `@MainActor` state,
/// and a type nested inside a `@MainActor` class inherits that isolation.
private final class ExpirationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var expired = false
    var isExpired: Bool { lock.withLock { expired } }
    func set() { lock.withLock { expired = true } }
}

/// The time iOS gives some work, until that has ended or iOS wants the time back. Work that
/// stands in a question to Photos ends when that is answered, and iOS ends an app that does not
/// hand the time back.
final class BackgroundWindow<Value: Sendable>: Sendable {
    private let (ending, end) = AsyncStream.makeStream(of: Value.self)

    init(for work: Task<Value, Never>) {
        Task { [end] in
            end.yield(await work.value)
            end.finish()
        }
    }

    /// - Parameter moment: so long it may still take to end by itself.
    func close(after moment: Duration = .seconds(5)) {
        Task { [end] in
            try? await Task.sleep(for: moment)
            end.finish()
        }
    }

    /// What came of it, or nil when iOS wanted the time back before that.
    func ends() async -> Value? {
        for await value in ending { return value }
        return nil
    }
}

/// The overnight pass: whatever is left of the library, scored while the phone
/// is on its charger.
///
/// A request is outstanding at all times, and an adequate one is left alone
/// (`BackgroundPassPolicy.pendingIsAdequate`). `scheduleNextPass()` runs on
/// every transition to `.active`, so a request dated afresh each time would
/// never become eligible for somebody who opens the app every day.
///
/// iOS decides whether a window is granted, so every window is traced
/// (`bg.submit`, `bg.window.start`, `bg.window.end`) and the device can say
/// what it got and what it did with it.
@MainActor
final class BackgroundIndexing {
    static let shared = BackgroundIndexing()
    static let identifier = "is.replay.app.index-library"

    private weak var appModel: AppModel?
    private var scheduling: Task<Void, Never>?

    /// For the tests. The app has one, `shared`.
    init() {}

    func register(appModel: AppModel) {
        self.appModel = appModel
        // On the main queue. This closure is written in a class of the main actor,
        // and Swift ends the app when it is called anywhere else. `nil` means a
        // queue of the system's own.
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.identifier,
            using: .main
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

    /// Submits a request only when there is not already an adequate one pending,
    /// and traces both outcomes. `BGTaskScheduler` can refuse (too many pending
    /// requests, an identifier missing from the plist, Background App Refresh
    /// off), and without a trace a refusal looks the same as never asking.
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
                // A request left pending is traced too: a `beginsIn` far below zero means
                // iOS has been holding the request and granting no window.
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
        // Scoring and the deferred downloads are long, and with nobody there the
        // network is refused off external power anyway (`AppModel.mayFetch`), so a
        // window granted on battery could not do the work.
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

    /// Trace fields are doubles, so the reason travels as a code. The numbers are
    /// read from existing traces, so they stay as they are, gaps included.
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
        // First, before anything can fail: the request that launched us is used up,
        // and if this process is killed outright no night follows until the app is
        // opened again. The submit after the work can only move it sooner.
        scheduleNextPass()

        guard let appModel else {
            task.setTaskCompleted(success: false)
            return
        }

        // Installed before the first await: `prepareForBackgroundPass` decodes the
        // whole index and asks Photos what is new, and a window that expires during that
        // with no handler gets the process killed rather than asked. Replaced once there
        // is a pass to cancel.
        let expiration = ExpirationFlag()
        let preparing = BackgroundWindow(for: Task { await appModel.prepareForBackgroundPass() })
        task.expirationHandler = { @Sendable in
            expiration.set()
            preparing.close()
        }

        guard await preparing.ends() != false else {
            await FirstOpenTrace.shared.mark("bg.window.skipped")
            task.setTaskCompleted(success: false)
            return
        }
        guard !expiration.isExpired else {
            // The whole grant went on loading the index, or Photos did not say what is new.
            // Traced under its own name: it means the grant is shorter than a cold start.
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
        let work = appModel.nightPass()
        let window = BackgroundWindow(for: work)
        // Re-pointed the moment the task exists, and before this function
        // suspends, so nothing has been scored yet when the handler goes in.
        task.expirationHandler = { @Sendable in
            expiration.set()
            work.cancel()
            window.close()
        }
        _ = await window.ends()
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
        // The submit at the top of this function was made before the pass, so it is
        // made again with what the window found. Awaited, because
        // `setTaskCompleted` hands the process back to the system.
        await scheduleNextPassNow()
        task.setTaskCompleted(success: outcome == .completed)
    }
}
