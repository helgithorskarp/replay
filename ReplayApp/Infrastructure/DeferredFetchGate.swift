import Foundation
import Network
import UIKit

/// The one place in the app that is allowed to say "yes, download the user's
/// photos from their iCloud now".
///
/// WHY THIS EXISTS. Indexing used to fetch every asset with the network on,
/// unconditionally, at `.highQualityFormat` — which for an iCloud-evicted
/// asset means PhotoKit downloads the FULL-RESOLUTION MASTER in order to hand
/// back a 512 px thumbnail. Measured on the owner's roll: 12.93 MB down per
/// asset to use 48 KB. 262:1. At 15,000 assets on "Optimize iPhone Storage"
/// that is 48.5 GB and 3.2 hours on a loading screen, on whatever connection
/// the phone happened to be holding — a metered plan included, because
/// `PHImageRequestOptions` has no cellular flag and nothing in the app ever
/// looked at the path. (`Tools/loop/work/run-0806/recon/app-weight.md` §1.4,
/// §1.6, §1.7.)
///
/// So the first indexing pass no longer touches the network at all, and the
/// assets it could not read locally are deferred to a pass that runs only
/// when BOTH of these hold:
///
///   - the phone is on a network that is neither *expensive* (cellular,
///     personal hotspot) nor *constrained* (Low Data Mode), and
///   - the phone is on external power.
///
/// The vision-model download already refuses expensive and constrained links
/// (`ModelStore.swift`) — this is that same policy, applied at last to the
/// thing that actually moves the gigabytes.
/// PhotoKit offers no equivalent flag, so the check has to happen before the
/// request rather than inside it, which is exactly what this type is.
///
/// It only ever REFUSES. Nothing here starts a transfer, opens a connection,
/// or resolves a host; `NWPathMonitor` reports the state of an interface the
/// system already knows about. That is why `Tools/audit-offline.sh`
/// allowlists this file by name and asserts that it is the only `Network`
/// import in the app.
@MainActor
final class DeferredFetchGate {
    static let shared = DeferredFetchGate()

    struct Reading: Equatable, Sendable {
        var hasUnmeteredNetwork: Bool
        var hasExternalPower: Bool

        var isSatisfied: Bool { hasUnmeteredNetwork && hasExternalPower }

        /// For the debug inspector and the index log: which half said no.
        var refusalReason: String? {
            switch (hasUnmeteredNetwork, hasExternalPower) {
            case (true, true): nil
            case (false, true): "waiting for Wi-Fi"
            case (true, false): "waiting for a charger"
            case (false, false): "waiting for Wi-Fi and a charger"
            }
        }
    }

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "is.replay.app.path-monitor")
    private var started = false
    private var pathIsUnmetered: Bool?
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]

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
    /// comes first. Both paths resume the SAME continuation exactly once —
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
    /// callback. An unknown path reads as metered: the failure this whole
    /// change exists to prevent is spending someone's data plan by accident,
    /// and "we have not heard from the network yet" is not consent.
    func reading(timeout: Duration = .milliseconds(1_500)) async -> Reading {
        start()
        if pathIsUnmetered == nil {
            await waitForFirstPath(timeout: timeout)
        }
        return Reading(
            hasUnmeteredNetwork: pathIsUnmetered ?? false,
            hasExternalPower: Self.isOnExternalPower
        )
    }

    /// Non-blocking read, for display. Never used to authorize a fetch.
    var lastKnownReading: Reading {
        Reading(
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
