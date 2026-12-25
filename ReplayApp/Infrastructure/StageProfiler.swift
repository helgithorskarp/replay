import Darwin
import Foundation

struct StageTotal: Codable, Hashable, Identifiable, Sendable {
    var id: String { stage }
    var stage: String
    var calls: Int = 0
    var totalMilliseconds: Double = 0
    var itemCount: Int = 0
    var meanMilliseconds: Double { calls == 0 ? 0 : totalMilliseconds / Double(calls) }
}

struct StageTiming: Codable, Hashable, Identifiable, Sendable {
    var id: String { "\(stage)-\(startedAt.timeIntervalSince1970)" }
    var stage: String
    var startedAt: Date
    var durationMilliseconds: Double
    var itemCount: Int
}

actor StageProfiler {
    static let shared = StageProfiler()

    private var timings: [StageTiming] = []
    /// Running totals per stage for the whole pass. The rolling window below holds
    /// only the last 300 samples, which a large library overwrites long before the
    /// end; totals cost two doubles a stage.
    /// stage and survive the whole run.
    private var totals: [String: StageTotal] = [:]

    private func accumulate(
        _ stage: String,
        milliseconds: Double,
        itemCount: Int
    ) {
        var total = totals[stage] ?? StageTotal(stage: stage)
        total.calls += 1
        total.totalMilliseconds += milliseconds
        total.itemCount += itemCount
        totals[stage] = total
    }

    func measure<T: Sendable>(
        _ stage: String,
        itemCount: Int = 0,
        operation: @Sendable () async throws -> T
    ) async rethrows -> T {
        let start = ContinuousClock.now
        let wallStart = Date()
        let value = try await operation()
        let elapsed = start.duration(to: .now)
        timings.append(
            StageTiming(
                stage: stage,
                startedAt: wallStart,
                durationMilliseconds: Double(elapsed.components.seconds) * 1_000
                    + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000,
                itemCount: itemCount
            )
        )
        accumulate(
            stage,
            milliseconds: Double(elapsed.components.seconds) * 1_000
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000,
            itemCount: itemCount
        )
        if timings.count > 300 {
            timings.removeFirst(timings.count - 300)
        }
        return value
    }

    func record(_ stage: String, duration: Duration, itemCount: Int) {
        timings.append(
            StageTiming(
                stage: stage,
                startedAt: Date(),
                durationMilliseconds: Double(duration.components.seconds) * 1_000
                    + Double(duration.components.attoseconds) / 1_000_000_000_000_000,
                itemCount: itemCount
            )
        )
        accumulate(
            stage,
            milliseconds: Double(duration.components.seconds) * 1_000
                + Double(duration.components.attoseconds) / 1_000_000_000_000_000,
            itemCount: itemCount
        )
        if timings.count > 300 {
            timings.removeFirst(timings.count - 300)
        }
    }

    func snapshot() -> [StageTiming] {
        timings
    }

    func totalsSnapshot() -> [StageTotal] {
        totals.values.sorted { $0.totalMilliseconds > $1.totalMilliseconds }
    }
}

// MARK: - First-open trace

/// Wall-clock and device state of a first open, recorded on the device itself,
/// because timings from a Mac do not predict a phone. Ships in Release: a
/// debug build measures something nobody runs.
///
/// One NDJSON line per milestone, appended to `first-open-v1.ndjson` beside the
/// index, where `devicectl` can copy it off. A save never removes it, since the
/// interrupted runs matter; a torn last line is skipped by the reader.
///
/// Each line carries `up` (monotonic uptime, whose differences are the elapsed
/// time), `wall` (to join separate launches) and `cpu` (process seconds over
/// all threads: `Δcpu / Δup` far below 1 means waiting on I/O), plus thermal
/// state, low power mode and memory footprint.
/// process's physical footprint.
actor FirstOpenTrace {
    static let shared = FirstOpenTrace()

    private var handle: FileHandle?
    private var didFail = false
    private let url: URL = {
        let root = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        )[0].appending(path: "Replay")
        return root.appending(path: "first-open-v1.ndjson")
    }()

    /// Records one milestone, with the clocks and device state attached. `text`
    /// is for values that are identities rather than numbers, such as a post.
    ///
    /// Never throws: an instrument must not break what it measures, and the first
    /// write failure turns it off for the process.
    /// write failure disables it for the process.
    func mark(
        _ event: String,
        _ fields: [String: Double] = [:],
        text: [String: String] = [:]
    ) {
        guard !didFail else { return }
        var line: [String: Any] = [
            "e": event,
            "wall": Date().timeIntervalSince1970,
            "up": ProcessInfo.processInfo.systemUptime,
            "cpu": Self.processCPUSeconds(),
            "therm": Double(ProcessInfo.processInfo.thermalState.rawValue),
            "lowpwr": ProcessInfo.processInfo.isLowPowerModeEnabled ? 1.0 : 0.0,
            "mem": Self.footprintMegabytes(),
        ]
        for (key, value) in fields { line[key] = value }
        for (key, value) in text { line[key] = value }
        guard let data = try? JSONSerialization.data(
            withJSONObject: line, options: [.sortedKeys]
        ) else { return }
        write(data + Data("\n".utf8))
    }

    /// Folds every `StageProfiler` total onto one line, so the totals are kept
    /// after the process ends.
    func markStageTotals(_ event: String, totals: [StageTotal]) {
        guard !didFail, !totals.isEmpty else { return }
        var line: [String: Any] = [
            "e": event,
            "wall": Date().timeIntervalSince1970,
            "up": ProcessInfo.processInfo.systemUptime,
            "cpu": Self.processCPUSeconds(),
        ]
        var stages: [String: [String: Double]] = [:]
        for total in totals {
            stages[total.stage] = [
                "ms": total.totalMilliseconds,
                "calls": Double(total.calls),
                "items": Double(total.itemCount),
            ]
        }
        line["stages"] = stages
        guard let data = try? JSONSerialization.data(
            withJSONObject: line, options: [.sortedKeys]
        ) else { return }
        write(data + Data("\n".utf8))
    }

    /// Above this the file is started again. It is far more than years of use
    /// writes, and keeps an append-only file from growing without end.
    private static let sizeCapBytes = 4 * 1_024 * 1_024

    private func write(_ data: Data) {
        do {
            if handle == nil {
                let size = (try? FileManager.default
                    .attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
                if let size, size > Self.sizeCapBytes {
                    try? FileManager.default.removeItem(at: url)
                }
                let directory = url.deletingLastPathComponent()
                if !FileManager.default.fileExists(atPath: directory.path) {
                    try FileManager.default.createDirectory(
                        at: directory, withIntermediateDirectories: true
                    )
                }
                if !FileManager.default.fileExists(atPath: url.path) {
                    // The same protection class as the index, so a background pass before the
                    // first unlock can still write.
                    FileManager.default.createFile(
                        atPath: url.path,
                        contents: nil,
                        attributes: [
                            .protectionKey:
                                FileProtectionType.completeUntilFirstUserAuthentication
                        ]
                    )
                }
                leaveOutOfBackup(url)
                handle = try FileHandle(forWritingTo: url)
                try handle?.seekToEnd()
            }
            try handle?.write(contentsOf: data)
            // Per line: a buffered trace of a run ended by a force-quit or memory
            // pressure would be blank.
            try handle?.synchronize()
        } catch {
            didFail = true
            handle = nil
        }
    }

    /// Closes and deletes the file. The next mark starts a new one.
    func erase() {
        try? handle?.close()
        handle = nil
        didFail = false
        try? FileManager.default.removeItem(at: url)
    }

    /// Process CPU seconds across all threads. `CLOCK_PROCESS_CPUTIME_ID` needs
    /// no entitlement and is available on iOS.
    private static func processCPUSeconds() -> Double {
        var spec = timespec()
        guard clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &spec) == 0 else { return 0 }
        return Double(spec.tv_sec) + Double(spec.tv_nsec) / 1_000_000_000
    }

    /// Physical footprint in MB — the number Xcode's memory gauge shows, and
    /// the one jetsam judges a suspended app by.
    private static func footprintMegabytes() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / 1_048_576
    }
}
