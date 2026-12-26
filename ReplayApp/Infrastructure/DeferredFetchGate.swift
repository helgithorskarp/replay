import Foundation
import Network
import UIKit

/// The one place that may say "download the user's photos from their iCloud
/// now".
///
/// The first indexing pass reads only what is on the phone. What is left over
/// is fetched only on a network that is neither expensive nor constrained, and
/// on external power: a small thumbnail of an evicted photo costs a download
/// of the full master, and PhotoKit has no flag for either condition.
///
/// It only refuses. `NWPathMonitor` reports an interface the system already
/// knows about and nothing here connects anywhere, which is why
/// `Tools/audit-offline.sh` allows the `Network` import in this file alone.
@MainActor
final class DeferredFetchGate {
    static let shared = DeferredFetchGate()

    struct Reading: Equatable, Sendable {
        var hasUnmeteredNetwork: Bool
        var hasExternalPower: Bool
    }

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "is.replay.app.path-monitor")
    private var started = false
    private var pathIsUnmetered: Bool?
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    #if DEBUG
    /// What a test, or the simulator, says instead: a simulator has the network of the
    /// Mac and no battery.
    var pretended: Reading?
    #endif

    private init() {}

    /// Begins watching the path and the battery. Idempotent, and cheap enough
    /// to call from app start — the first deferred pass must not be refused
    /// merely because nothing had looked at the interface yet.
    func start() {
        guard !started else { return }
        started = true
        UIDevice.current.isBatteryMonitoringEnabled = true
        monitor.pathUpdateHandler = { [weak self] path in
            let unmetered = path.status == .satisfied
                && !path.isExpensive
                && !path.isConstrained
            Task { @MainActor [weak self] in
                self?.recordPath(isUnmetered: unmetered)
            }
        }
        monitor.start(queue: queue)
    }

    private func recordPath(isUnmetered: Bool) {
        pathIsUnmetered = isUnmetered
        let resuming = waiters
        waiters.removeAll()
        for waiter in resuming.values { waiter.resume() }
    }

    /// Suspends until the monitor's first callback or `timeout`, whichever
    /// comes first. Both paths resume the same continuation exactly once;
    /// a task group would have had to await a child that nothing resumes.
    private func waitForFirstPath(timeout: Duration) async {
        let id = UUID()
        let timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            self?.resumeWaiter(id)
        }
        await withCheckedContinuation { continuation in
            waiters[id] = continuation
        }
        timeoutTask.cancel()
    }

    private func resumeWaiter(_ id: UUID) {
        guard let continuation = waiters.removeValue(forKey: id) else { return }
        continuation.resume()
    }

    /// The current reading, waiting up to `timeout` for the monitor's first
    /// callback. An unknown path reads as metered: not yet having heard from the
    /// network is not permission to use it.
    func reading(timeout: Duration = .milliseconds(1_500)) async -> Reading {
        start()
        #if DEBUG
        if let pretended { return pretended }
        #endif
        if pathIsUnmetered == nil {
            await waitForFirstPath(timeout: timeout)
        }
        return lastKnownReading
    }

    /// The same without waiting. Before the first callback it says there is no Wi-Fi,
    /// so whoever goes by it asks `reading` once first.
    var lastKnownReading: Reading {
        #if DEBUG
        if let pretended { return pretended }
        #endif
        return Reading(
            hasUnmeteredNetwork: pathIsUnmetered ?? false,
            hasExternalPower: Self.isOnExternalPower
        )
    }

    private static var isOnExternalPower: Bool {
        // `.full` is a charged phone still on the cable; `.unknown` is what a
        // simulator reports, and it is treated as unplugged for the same
        // reason an unknown path is treated as metered.
        switch UIDevice.current.batteryState {
        case .charging, .full: true
        case .unplugged, .unknown: false
        @unknown default: false
        }
    }
}
