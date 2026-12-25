import Foundation
import Testing

/// Nothing stands between a reader and the first feed except their own photos.
///
/// The feed is decided by what the system frameworks read and what the camera wrote, so
/// there is no model to fetch, fit or wait for. That is a property of the package's
/// dependencies, so it is read off the package and adding one is a decision.
@Suite("First feed critical path")
struct FirstFeedCriticalPathTests {

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // ReplayCoreTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // repo root

    /// Lines of code with whole-line comments dropped, since comments quote the calls.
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

    /// Core is where every feed decision is made and imports only Foundation; pixel readings
    /// are handed in.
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
