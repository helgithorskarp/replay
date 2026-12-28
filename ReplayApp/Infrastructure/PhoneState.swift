import Foundation
import ReplayCore
import UIKit
import os

/// How warm the phone is, and whether its owner saves power. The only place that asks
/// iOS, because a simulator is never hot: a test build can be told something else.
enum PhoneState {
    static var heat: ProcessInfo.ThermalState {
        #if DEBUG
        if let word = told("REPLAY_HEAT"),
           let step = ["nominal", "fair", "serious", "critical"].firstIndex(of: word),
           let heat = ProcessInfo.ThermalState(rawValue: step) { return heat }
        #endif
        return ProcessInfo.processInfo.thermalState
    }

    /// Hot enough that the system is already holding the phone back.
    static var isHot: Bool { heat == .serious || heat == .critical }

    static var isSavingPower: Bool {
        #if DEBUG
        if let word = told("REPLAY_LOW_POWER") { return word == "1" }
        #endif
        return ProcessInfo.processInfo.isLowPowerModeEnabled
    }
}

#if DEBUG
/// What a test build is told, by the environment or by a test (`tell`):
/// `REPLAY_HEAT=nominal|fair|serious|critical`, `REPLAY_LOW_POWER=1`, `REPLAY_DISK_FULL=1`,
/// `REPLAY_NETWORK=wifi|mobile|none`, `REPLAY_POWER=charging|battery|low`, and
/// `REPLAY_PACE`, the photographs that all lanes together look at in a second, at most.
///
/// Each can change while the app runs: `nominal,40:serious,95:fair` is hot from the
/// fortieth second to the ninety-fifth.
extension PhoneState {
    private struct Script: Sendable {
        var courses: [String: [(at: TimeInterval, word: String)]] = [:]
        let began = ProcessInfo.processInfo.systemUptime

        init(_ words: [String: String]) {
            for (name, course) in words where name.hasPrefix("REPLAY_") {
                for step in course.split(separator: ",") {
                    let parts = step.split(separator: ":").map(String.init)
                    let at = parts.count > 1 ? Double(parts[0]) ?? 0 : 0
                    courses[name, default: []].append((at, parts.last ?? ""))
                    guard let signal = PhoneState.signals[name] else { continue }
                    DispatchQueue.global().asyncAfter(deadline: .now() + at) {
                        NotificationCenter.default.post(name: signal, object: nil)
                    }
                }
            }
        }
    }

    /// What iOS sends, on no thread in particular. Of a network it says nothing here.
    private static let signals = [
        "REPLAY_HEAT": ProcessInfo.thermalStateDidChangeNotification,
        "REPLAY_LOW_POWER": .NSProcessInfoPowerStateDidChange,
        "REPLAY_POWER": UIDevice.batteryStateDidChangeNotification,
        "REPLAY_NETWORK": UIDevice.batteryStateDidChangeNotification,
    ]
    private static let script = OSAllocatedUnfairLock(
        initialState: Script(ProcessInfo.processInfo.environment)
    )

    /// From now on, in the words of the environment. Without any it is the phone's own.
    static func tell(_ words: [String: String] = [:]) {
        script.withLock { $0 = Script(words) }
        for signal in signals.values { NotificationCenter.default.post(name: signal, object: nil) }
    }

    static func told(_ name: String) -> String? {
        script.withLock { script in
            let spent = ProcessInfo.processInfo.systemUptime - script.began
            return script.courses[name]?.last { $0.at <= spent }?.word
        }
    }

    /// - Parameter given: by a test, or by the simulator's library. That one knows a network
    ///   that stays the same, and may have changed it by its script.
    static func reading(over given: DeferredFetchGate.Reading?) -> DeferredFetchGate.Reading? {
        let changes = script.withLock { $0.courses["REPLAY_NETWORK"]?.count ?? 0 } > 1
        let network = given == nil || changes ? told("REPLAY_NETWORK") : nil
        let power = told("REPLAY_POWER")
        guard given != nil || network != nil || power != nil else { return nil }
        var reading = given ?? .init(hasUnmeteredNetwork: true, hasExternalPower: false)
        if let network { reading.hasUnmeteredNetwork = network == "wifi" }
        if given == nil || power != nil {
            reading.hasExternalPower = power == "charging"
            reading.hasEnoughBattery = power != "low"
        }
        if told("REPLAY_HEAT") != nil { reading.isHot = isHot }
        if told("REPLAY_LOW_POWER") != nil { reading.isSavingPower = isSavingPower }
        return reading
    }

    /// A photograph is in its lane for as long as a phone of that pace needs for it.
    static func holdALane() async {
        guard let pace = told("REPLAY_PACE").flatMap(Double.init), pace > 0 else { return }
        try? await Task.sleep(for: .seconds(Double(DeviceFeedDefaults.visionScoringWidth) / pace))
    }
}
#endif
