import Foundation
import Testing

/// Nobody can try a hot phone or one that saves power on a simulator when a file asks iOS
/// by itself. `PhoneState` asks, and can be told something else.
@Suite("Only one file asks how the phone is")
struct PhoneStateSourceTests {
    private static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Not the names of the notifications, which only say that somebody may ask again.
    private static func asks(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespaces)
        return !line.hasPrefix("//")
            && line.contains(/\b(thermalState|isLowPowerModeEnabled)\b/.wordBoundaryKind(.simple))
    }

    @Test("What the search finds", arguments: [
        ("guard ProcessInfo.processInfo.thermalState == .critical else { return }", true),
        ("let saves = process.isLowPowerModeEnabled", true),
        ("ProcessInfo.thermalStateDidChangeNotification,", false),
        ("/// Goes by `thermalState`.", false),
        ("isHot: PhoneState.isHot,", false),
    ])
    func search(line: String, finds: Bool) {
        #expect(Self.asks(line) == finds)
    }

    @Test("Heat and Low Power Mode are asked for in PhoneState alone")
    func sources() throws {
        var askers: Set<String> = [], read = 0
        for folder in ["ReplayApp", "Sources/ReplayCore"] {
            let files = try #require(FileManager.default.enumerator(
                at: Self.root.appending(path: folder), includingPropertiesForKeys: nil
            ))
            for case let file as URL in files where file.pathExtension == "swift" {
                read += 1
                let text = try String(contentsOf: file, encoding: .utf8)
                guard text.contains("thermalState") || text.contains("isLowPowerModeEnabled")
                else { continue }
                if text.split(separator: "\n")
                    .contains(where: { Self.asks(String($0)) }) {
                    askers.insert(file.lastPathComponent)
                }
            }
        }
        #expect(read > 150, "the folders are where they were")
        #expect(askers.sorted() == ["PhoneState.swift"])
    }

    /// Each of these can change while the app runs. Whoever reads the word itself, and not
    /// what it says now, is told `none,60:wifi` and goes by neither.
    @Test("What a test build is told is read in PhoneState alone")
    func words() throws {
        let word = #/environment\["REPLAY_(HEAT|LOW_POWER|NETWORK|POWER|DISK_FULL|PACE)"\]/#
        var readers: Set<String> = [], read = 0
        for folder in ["ReplayApp", "Tools/simmirror"] {
            let files = try #require(FileManager.default.enumerator(
                at: Self.root.appending(path: folder), includingPropertiesForKeys: nil
            ))
            for case let file as URL in files where file.pathExtension == "swift" {
                read += 1
                if try String(contentsOf: file, encoding: .utf8).contains(word) {
                    readers.insert(file.lastPathComponent)
                }
            }
        }
        #expect(read > 80, "the folders are where they were")
        #expect(readers.sorted() == [])
    }
}
