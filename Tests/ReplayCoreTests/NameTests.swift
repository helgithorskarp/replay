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
    ]

    private static func text(_ path: String) throws -> String {
        try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    /// The old name in what is left of a line without the pieces that may stay.
    /// "\\n" is a line break in a sentence, not a letter before the next word.
    private static func saysTheFirstName(_ line: String) -> Bool {
        kept.reduce(line) { $0.replacing($1, with: "") }
            .replacing("\\n", with: " ")
            .contains(/\bReplay\b/.wordBoundaryKind(.simple))
    }

    @Test("What the search finds", arguments: [
        ("\"Replay needs your photos\"", true),
        ("\"Everything stays here.\\nReplay turns it into posts.\"", true),
        ("\"Replay’s own songs\"", true),
        ("base.appending(path: \"Replay\", directoryHint: .isDirectory); say(\"Replay\")", true),
        ("base.appending(path: \"Replay\", directoryHint: .isDirectory)", false),
        ("ReplayMark.software", false),
        ("\"Manstu needs your photos\"", false),
    ])
    func search(line: String, finds: Bool) {
        #expect(Self.saysTheFirstName(line) == finds)
    }

    @Test("No sentence of the app says the first name")
    func sentences() throws {
        var read = 0
        for folder in ["ReplayApp", "Sources/ReplayCore", "Music"] {
            let files = try #require(FileManager.default.enumerator(
                at: Self.root.appending(path: folder), includingPropertiesForKeys: nil
            ))
            for case let file as URL in files
            where ["swift", "md", "json", "plist", "strings", "xcstrings"].contains(file.pathExtension) {
                let isCode = file.pathExtension == "swift"
                read += 1
                for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
                    let line = line.trimmingCharacters(in: .whitespaces)
                    guard !(isCode && line.hasPrefix("//")), Self.saysTheFirstName(line) else { continue }
                    Issue.record("\(file.lastPathComponent): \(line)")
                }
            }
        }
        #expect(read > 200, "the folders are where they were")
    }

    /// Quotes are what gets pasted into App Store Connect.
    @Test("No text for the App Store says the first name")
    func store() throws {
        let quotes = try Self.text("docs/app-store.md").split(separator: "\n").filter { $0.hasPrefix(">") }
        #expect(quotes.count > 20)
        #expect(quotes.filter { Self.saysTheFirstName(String($0)) } == [])
        let project = try Self.text("Replay.xcodeproj/project.pbxproj").split(separator: "\n")
        #expect(project.filter { $0.contains("INFOPLIST_KEY_") && $0.contains("Replay") } == [])
    }

    @Test("The icon, the pages and a shared file say the same")
    func oneName() throws {
        let wordmark = try Self.text("ReplayApp/UI/Wordmark.swift")
        let name = try #require(wordmark.firstMatch(of: /static let name = "(\w+)"/)).1
        let info = try #require(PropertyListSerialization.propertyList(
            from: Data(Self.text("ReplayApp/Configuration/Info.plist").utf8), format: nil
        ) as? [String: Any])
        #expect(info["CFBundleDisplayName"] as? String == String(name))
        #expect(info["CFBundleName"] as? String == String(name))
        let mark = try Self.text("ReplayApp/Media/ReplayMark.swift")
        #expect(mark.contains("(?:\(name)|Replay)"), "a shared page is known by its name")
    }
}
