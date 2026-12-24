import Foundation
import Testing

/// NOTHING STANDS BETWEEN A READER AND HIS FIRST FEED EXCEPT HIS OWN PHOTOS.
///
/// The first open once waited on a bundled model: a load to survive, a phone
/// to cool down, a budget of looks to spend. The feed is decided now by what
/// the system's own frameworks read in the pixels and by what the camera wrote
/// beside them, so there is no model to fetch, to fit into memory or to wait
/// for on a hot phone.
///
/// That is a property of what this package is made of, so it is read off the
/// package. A dependency added here is a second thing the first feed can wait
/// for, and this suite makes adding one a decision instead of an accident.
@Suite("First feed critical path")
struct FirstFeedCriticalPathTests {

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // ReplayCoreTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // repo root

    /// Lines of code, with whole-line comments dropped: the paragraphs in this
    /// tree quote the calls they are about.
    private static func codeLines(_ url: URL) throws -> [Substring] {
        try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n")
            .filter { !$0.drop(while: { $0 == " " }).hasPrefix("//") }
    }

    @Test("the package fetches nothing")
    func thePackageHasNoDependencies() throws {
        let manifest = try Self.codeLines(
            Self.root.appendingPathComponent("Package.swift")
        )
        #expect(manifest.contains { $0.contains("name: \"ReplayCore\"") })
        for line in manifest {
            #expect(
                !line.contains(".package(") && !line.contains(".binaryTarget("),
                "the first feed now waits for something fetched: \(line)"
            )
        }
    }

    /// Core is where every decision about the feed is made, and it needs
    /// Foundation and nothing else — not even the frameworks that read pixels,
    /// which hand their readings in from outside.
    @Test("the core imports Foundation and nothing else")
    func theCoreImportsOnlyFoundation() throws {
        let core = Self.root.appendingPathComponent("Sources/ReplayCore")
        let files = try FileManager.default
            .contentsOfDirectory(at: core, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        // A guard on the guard: an empty folder would pass every line below.
        #expect(files.count > 40)
        for file in files {
            for line in try Self.codeLines(file) {
                // An attribute may stand in front: `@preconcurrency import X`.
                let words = line.split(separator: " ")
                guard let at = words.firstIndex(of: "import"),
                      words[..<at].allSatisfy({ $0.hasPrefix("@") })
                else { continue }
                #expect(
                    words[at...] == ["import", "Foundation"],
                    "\(file.lastPathComponent): \(line)"
                )
            }
        }
    }
}
