import Foundation
import Testing

/// The app is called Manstu. The code and what it has stored on phones keep the
/// first name, Replay, so that one is easily written into a sentence again.
@Suite("The name people read")
struct NameTests {
    private static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// Nobody reads these: folders and files on phones, a salt, and the name in
    /// pages that were shared before.
    private static let kept = [
        #""Replay-Index-"#, #"appending(path: "Replay", directoryHint"#,
        #"[0].appending(path: "Replay")"#, #""Replay.snapshot.v1|""#,
        #"hasPrefix("Replay-")"#, #"[software, "Replay"]"#, "(?:Manstu|Replay)",
        "not valid Replay JSON",
    ]

    @Test("No sentence says the first name")
    func sentences() throws {
        var read = 0
        for folder in ["ReplayApp", "Sources/ReplayCore"] {
            let files = try #require(FileManager.default.enumerator(
                at: Self.root.appending(path: folder), includingPropertiesForKeys: nil
            ))
            for case let file as URL in files
            where ["swift", "md", "json", "plist"].contains(file.pathExtension) {
                let isCode = file.pathExtension == "swift"
                read += 1
                for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
                    let line = line.trimmingCharacters(in: .whitespaces)
                    guard line.contains(/\bReplay\b/), !(isCode && line.hasPrefix("//")),
                          !Self.kept.contains(where: line.contains) else { continue }
                    Issue.record("\(file.lastPathComponent): \(line)")
                }
            }
        }
        #expect(read > 200, "the folders are where they were")
    }

    @Test("The icon, the pages and a shared file say the same")
    func oneName() throws {
        func text(_ path: String) throws -> String {
            try String(contentsOf: Self.root.appending(path: path), encoding: .utf8)
        }
        let wordmark = try text("ReplayApp/UI/Wordmark.swift")
        let name = try #require(wordmark.firstMatch(of: /static let name = "(\w+)"/)).1
        let info = try #require(PropertyListSerialization.propertyList(
            from: Data(text("ReplayApp/Configuration/Info.plist").utf8), format: nil
        ) as? [String: Any])
        #expect(info["CFBundleDisplayName"] as? String == String(name))
        #expect(info["CFBundleName"] as? String == String(name))
        let mark = try text("ReplayApp/Media/ReplayMark.swift")
        #expect(mark.contains("(?:\(name)|Replay)"), "a shared page is known by its name")
    }
}
