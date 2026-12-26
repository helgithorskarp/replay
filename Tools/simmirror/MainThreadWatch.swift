// SIMULATOR MIRROR ONLY — see `simmirror.py`.
import Foundation
import MachO

/// `REPLAY_WATCH=1` writes to `Documents/watch.txt` how long the main thread was
/// busy at a stretch, what it was busy with (addresses for `atos`), and how much
/// memory the app has. A finger is answered only between two such stretches.
enum MainThreadWatch {
    static func begin() {
        guard ProcessInfo.processInfo.environment["REPLAY_WATCH"] != nil else { return }
        _ = running
    }

    nonisolated(unsafe) private static var answered = DispatchTime.now()
    nonisolated(unsafe) private static var main = mach_port_t()

    private static let running: Void = {
        let url = URL.documentsDirectory.appending(path: "watch.txt")
        try? Data().write(to: url)
        guard let file = try? FileHandle(forWritingTo: url) else { return }
        @Sendable func say(_ line: String) { try? file.write(contentsOf: Data((line + "\n").utf8)) }
        main = mach_thread_self()
        say("load \(String(UInt(bitPattern: _dyld_get_image_header(0)), radix: 16))")
        Thread.detachNewThread {
            let start = DispatchTime.now()
            func since(_ then: DispatchTime) -> Double {
                Double(DispatchTime.now().uptimeNanoseconds - then.uptimeNanoseconds) / 1e6
            }
            var told = 0.0, most = 0
            while true {
                let asked = DispatchTime.now()
                let semaphore = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { semaphore.signal() }
                var stacks: [String] = []
                while semaphore.wait(timeout: .now() + .milliseconds(25)) == .timedOut {
                    if stacks.count < 40 { stacks.append(stack()) }
                }
                let took = since(asked)
                let memory = footprint()
                most = max(most, memory)
                if took > 40 {
                    say(String(format: "busy %.0f ms at %.2f s, %d MB",
                               took, since(start) / 1_000, memory >> 20))
                    for stack in stacks { say("  " + stack) }
                }
                if since(start) - told > 500 {
                    told = since(start)
                    say(String(format: "memory %.2f s %d MB, most %d MB",
                               told / 1_000, memory >> 20, most >> 20))
                    most = memory
                }
                usleep(4_000)
            }
        }
    }()

    private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size
        )
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    /// Where the main thread is, innermost first. Nothing may be allocated while it
    /// stands still: it may hold the lock.
    private static func stack() -> String {
        var frames = [UInt](repeating: 0, count: 60)
        var found = 0
        frames.withUnsafeMutableBufferPointer { frames in
            guard thread_suspend(main) == KERN_SUCCESS else { return }
            defer { thread_resume(main) }
            var state = arm_thread_state64_t()
            var count = mach_msg_type_number_t(
                MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<UInt32>.size
            )
            let result = withUnsafeMutablePointer(to: &state) {
                $0.withMemoryRebound(to: natural_t.self, capacity: Int(count)) {
                    thread_get_state(main, ARM_THREAD_STATE64, $0, &count)
                }
            }
            guard result == KERN_SUCCESS else { return }
            frames[0] = UInt(state.__pc)
            frames[1] = UInt(state.__lr)
            found = 2
            var frame = UInt(state.__fp)
            while found < 60, frame != 0, frame % 8 == 0 {
                guard let at = UnsafePointer<UInt>(bitPattern: frame) else { break }
                let back = at[1] & 0x0000_007F_FFFF_FFFF
                guard back != 0 else { break }
                frames[found] = back
                found += 1
                guard at[0] > frame else { break }
                frame = at[0]
            }
        }
        return frames.prefix(found).map { String($0, radix: 16) }.joined(separator: " ")
    }
}
