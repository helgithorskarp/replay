import Foundation
import Network
import Observation
import UIKit

/// The one place that knows whether photographs may come down from the reader's own
/// iCloud now.
///
/// It never happens on a network that is expensive or constrained. Behind a finished
/// feed it takes a phone that can spare it as well (`AppModel.mayFetch`): a thousand
/// photographs are hundreds of megabytes and many minutes of work, and PhotoKit has no
/// flag for either condition.
///
/// It only refuses. `NWPathMonitor` reports an interface the system already
/// knows about and nothing here connects anywhere, which is why
/// `Tools/audit-offline.sh` allows the `Network` import in this file alone.
@MainActor
final class DeferredFetchGate {
    static let shared = DeferredFetchGate()

    struct Reading: Equatable, Sendable {
        /// Wi-Fi or a cable, and Low Data Mode is off.
        var hasUnmeteredNetwork: Bool
        var hasExternalPower: Bool
        /// More than a fifth is left. False when the phone does not say.
        var hasEnoughBattery = false
        var isSavingPower = false
        var isHot = false
        /// Mobile data or somebody's hotspot, or Low Data Mode is on.
        var hasMeteredNetwork = false

        var isConnected: Bool { hasUnmeteredNetwork || hasMeteredNetwork }

        /// Off the charger, while somebody is using it.
        var canSpareIt: Bool { hasEnoughBattery && !isSavingPower && !isHot }
    }

    /// Called when a reading says something else than the last one.
    var onChange: (@MainActor () -> Void)?
    /// Goes up with every change.
    private(set) var changes = 0
    /// Goes up only when the network does, and not with the charger or the heat.
    private(set) var connections = 0
    private var lastTold: Reading?

    /// When iCloud was asked for something, as far as it matters for asking again.
    struct Moment: Equatable, Sendable { var change: Int, connection: Int }
    var now: Moment { Moment(change: changes, connection: connections) }

    /// Counts how often a network came where there was none, or Wi-Fi where there was only
    /// mobile data. A page that had to do without its photograph asks once more then.
    @MainActor @Observable
    final class Returns { fileprivate(set) var count = 0 }
    let returns = Returns()
    /// Called when that count goes up.
    var onReturn: (@MainActor () -> Void)?

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "is.replay.app.path-monitor")
    private var started = false
    private var pathIsUnmetered: Bool?
    private var pathIsMetered = false
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    #if DEBUG
    /// What a test, or the simulator, says instead: a simulator has the network of the
    /// Mac and no battery.
    var pretended: Reading? {
        get { PhoneState.reading(over: given) }
        set { given = newValue; tellIfItChanged() }
    }
    private var given: Reading?
    #endif

    private init() {}

    /// Begins watching the path and the battery. Idempotent, and cheap enough
    /// to call from app start — the first deferred pass must not be refused
    /// merely because nothing had looked at the interface yet.
    func start() {
        guard !started else { return }
        started = true
        UIDevice.current.isBatteryMonitoringEnabled = true
        for name in [
            UIDevice.batteryStateDidChangeNotification,
            UIDevice.batteryLevelDidChangeNotification,
            .NSProcessInfoPowerStateDidChange,
            ProcessInfo.thermalStateDidChangeNotification,
        ] {
            NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.tellIfItChanged() }
            }
        }
        monitor.pathUpdateHandler = { [weak self] path in
            let isThere = path.status == .satisfied
            let unmetered = isThere && !path.isExpensive && !path.isConstrained
            Task { @MainActor [weak self] in
                self?.recordPath(isUnmetered: unmetered, isMetered: isThere && !unmetered)
            }
        }
        monitor.start(queue: queue)
    }

    private func recordPath(isUnmetered: Bool, isMetered: Bool) {
        pathIsUnmetered = isUnmetered
        pathIsMetered = isMetered
        let resuming = waiters
        waiters.removeAll()
        for waiter in resuming.values { waiter.resume() }
        tellIfItChanged()
    }

    private func tellIfItChanged() {
        let reading = lastKnownReading
        guard reading != lastTold else { return }
        let isBack = reading.isConnected && lastTold?.isConnected != true
            || reading.hasUnmeteredNetwork && lastTold?.hasUnmeteredNetwork != true
        if reading.hasUnmeteredNetwork != lastTold?.hasUnmeteredNetwork
            || reading.hasMeteredNetwork != lastTold?.hasMeteredNetwork { connections += 1 }
        lastTold = reading
        changes += 1
        onChange?()
        guard isBack else { return }
        returns.count += 1
        onReturn?()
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
            hasExternalPower: Self.isOnExternalPower,
            hasEnoughBattery: UIDevice.current.batteryLevel > 0.2,
            isSavingPower: PhoneState.isSavingPower,
            isHot: PhoneState.isHot,
            hasMeteredNetwork: pathIsMetered
        )
    }

    /// The bytes that came in over Wi-Fi since the phone was started, whoever asked for
    /// them, or nil. PhotoKit does not say what a photograph weighed that it fetched.
    nonisolated static var receivedOverWiFi: UInt32? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        for interface in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let known = interface?.pointee, String(cString: known.ifa_name) == "en0",
                  known.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  let numbers = known.ifa_data?.assumingMemoryBound(to: if_data.self)
            else { continue }
            return numbers.pointee.ifi_ibytes
        }
        return nil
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
