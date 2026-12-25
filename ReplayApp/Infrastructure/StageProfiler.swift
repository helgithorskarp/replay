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
    /// Running totals per stage, kept for the whole pass. The rolling window
    /// below holds only the last 300 samples, and an index of five thousand
    /// assets records three fetch counters and ten core stages apiece — so
    /// the window is overwritten within about a hundred assets and every
    /// question worth asking of a full pass ("was this download-bound or
    /// decode-bound?") was unanswerable from it. Totals cost two doubles a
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

/// THE NUMBER NOBODY HAS EVER MEASURED.
///
/// The owner was told to expect a ~2.5 minute first open and his phone took
/// ~18. The 2.5 came from Mac harness CPU and was presented as phone
/// wall-clock. Every wait figure this project has ever published has the same
/// provenance, and the standing law that came out of it — *Mac numbers are not
/// phone numbers* — has no instrument behind it: nothing has ever recorded
/// first-open wall-clock **on the device**.
///
/// This is that instrument. It ships in Release, because a measurement that
/// only exists in DEBUG measures a build nobody runs.
///
/// ## WHAT IT WRITES, AND WHY THERE
///
/// NDJSON, one line per milestone, appended to
/// `Library/Application Support/Replay/first-open-v1.ndjson` — beside
/// `index-v1.json`, in the app data container, which is exactly what
/// `xcrun devicectl device copy from` can reach without a jailbreak or a
/// Mac-side profiler attached at the moment of interest. A first open takes
/// twenty minutes; nobody is holding a cable for it.
///
/// **Append-only, and never removed by a save.** The vision journal is deleted
/// on every successful `save()`; this is not, because the interesting runs are
/// the ones that were interrupted. A force-quit can at worst truncate the last
/// line, and the reader drops unparsable lines the same way the journal replay
/// does.
///
/// ## THE THREE CLOCKS, AND WHY IT KEEPS ALL OF THEM
///
/// - `up` — `systemUptime`, monotonic. **Differences in `up` ARE the wall-clock
///   answer**, and unlike a `Date` they survive an NTP step or the user
///   changing the clock mid-pass.
/// - `wall` — absolute, so lines from separate launches can be joined into one
///   story.
/// - `cpu` — process CPU seconds across every thread. **`Δcpu / Δup` is the
///   whole diagnosis in one ratio**: much greater than 1 means real
///   parallelism, about 1 means a single core pinned, far below 1 means the
///   phone was waiting on I/O and no amount of faster code will help.
///
/// Plus the three terms that silently invalidate a measurement and have never
/// been recorded on this device: thermal state, low-power mode, and the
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

    /// Records one milestone. Every argument beyond the name is optional
    /// context; the clocks and the device state are always attached.
    ///
    /// `text` exists because the scroll questions are about IDENTITY, not
    /// magnitude: "which post did the feed open on" cannot be written as a
    /// number, and encoding one as a hash would make the line unreadable
    /// against the queue it is about.
    ///
    /// Never throws and never blocks a caller on failure: an instrument that
    /// can break the thing it measures is worse than no instrument. The first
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

    /// Folds every `StageProfiler` total onto one line. These counters already
    /// exist and are already recorded on device — they have simply never been
    /// persisted, so nobody has read one off a phone. This is what makes the
    /// instrument small: the expensive part was already there.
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

    /// Above this the file is started again. A full pass over a 5,000-photo
    /// roll writes roughly 90 lines and a resumed launch about four, so this is
    /// years of use — but "append for ever, delete never" is not a property to
    /// leave in an app, and a diagnostic file is not precious enough to keep
    /// past the point where it is a liability on someone's phone.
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
                    // The same protection class the index uses. Without it a
                    // background pass that runs after a reboot and before the
                    // first unlock cannot write, which is precisely the pass
                    // worth measuring.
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
            // Per line. The runs that matter are the ones that end in a
            // force-quit or a jetsam, and a buffered trace of those is a blank
            // file.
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
