import Foundation
import Testing

@testable import ReplayCore

/// `0x52_45_50_4C_41_59` is a retired ranking seed. A shared constant only holds if no
/// one retypes the literal: the app, the diagnostics and the simulators must all draw
/// the same feed. It may be declared once, and every other site says
/// `DeviceFeedDefaults.feedSeed`, or `SyntheticLibraryGenerator.defaultSeed` when it
/// means which synthetic library. Comments are stripped before the scan.
@Suite("Retired seed scan")
struct RetiredSeedScanTests {
    /// The retired seed, with the underscores taken out, in the two spellings
    /// a Swift literal can wear.
    static let retiredHex = "0x5245504c4159"
    static let retiredDecimal = "90457653395801"

    /// `SyntheticLibraryGenerator.defaultSeed` happens to share the value but chooses which
    /// synthetic library exists, not which posts ship.
    static let allowedFiles: Set<String> = ["SyntheticLibraryGenerator.swift"]

    /// This file carries the value in string literals, so the scan must skip it.
    static let scannerFile = "RetiredSeedScanTests.swift"

    /// Every Swift file in the tree that anything actually builds.
    static func swiftFiles() -> [URL] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // ReplayCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // repo root
        var found: [URL] = []
        for directory in ["Sources", "ReplayApp", "Tests"] {
            let base = root.appendingPathComponent(directory)
            guard let walker = FileManager.default.enumerator(
                at: base, includingPropertiesForKeys: nil
            ) else {
                Issue.record("could not walk \(base.path)")
                continue
            }
            for case let url as URL in walker where url.pathExtension == "swift" {
                found.append(url)
            }
        }
        return found
    }

    /// Source with comments removed and underscores collapsed, so
    /// `0x52_45_50_4C_41_59`, `0x5245_504C_4159` and `90_457_653_395_801` all
    /// read as one string.
    ///
    /// The `//` that opens a comment is found by walking the line rather than
    /// by searching for it: `"https://…"` carries the same two characters
    /// inside a string literal, and treating that as a comment would blind the
    /// scan to everything after it on the line.
    static func code(of text: String) -> String {
        var out = ""
        var inBlockComment = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var kept = ""
            var inString = false
            var escaped = false
            var index = line.startIndex
            while index < line.endIndex {
                let character = line[index]
                let next = line.index(after: index)
                if inBlockComment {
                    if character == "*", next < line.endIndex, line[next] == "/" {
                        inBlockComment = false
                        index = line.index(after: next)
                        continue
                    }
                    index = next
                    continue
                }
                if inString {
                    kept.append(character)
                    if escaped { escaped = false } else if character == "\\" {
                        escaped = true
                    } else if character == "\"" {
                        inString = false
                    }
                    index = next
                    continue
                }
                if character == "\"" {
                    inString = true
                    kept.append(character)
                    index = next
                    continue
                }
                if character == "/", next < line.endIndex {
                    if line[next] == "/" { break }
                    if line[next] == "*" {
                        inBlockComment = true
                        index = line.index(after: next)
                        continue
                    }
                }
                kept.append(character)
                index = next
            }
            out += kept + "\n"
        }
        return out.replacingOccurrences(of: "_", with: "").lowercased()
    }

    @Test("the retired ranking seed is not typed anywhere it could be used")
    func retiredSeedAppearsOnlyWhereItIsDeclared() throws {
        let files = Self.swiftFiles()
        #expect(
            files.count > 100,
            """
            the source scan found only \(files.count) Swift files — it has \
            stopped seeing the tree, and this test is passing by blindness
            """
        )
        var offenders: [String] = []
        var declarations: [String] = []
        for url in files where url.lastPathComponent != Self.scannerFile {
            guard let text = try? String(contentsOf: url, encoding: .utf8)
            else { continue }
            let source = Self.code(of: text)
            guard source.contains(Self.retiredHex)
                    || source.contains(Self.retiredDecimal) else { continue }
            if Self.allowedFiles.contains(url.lastPathComponent) {
                declarations.append(url.lastPathComponent)
            } else {
                offenders.append(url.lastPathComponent)
            }
        }
        #expect(
            offenders.isEmpty,
            """
            the retired ranking seed 0x52_45_50_4C_41_59 is typed as CODE in \
            \(offenders.sorted().joined(separator: ", ")). Ranking's seed is \
            DeviceFeedDefaults.feedSeed; a synthetic corpus seed is \
            SyntheticLibraryGenerator.defaultSeed. See DeviceFeedDefaults for \
            what the last divergence cost.
            """
        )
        // If the legitimate declaration disappears the scan is vacuously green.
        #expect(
            declarations.sorted() == Self.allowedFiles.sorted(),
            """
            expected the corpus seed to be declared in \
            \(Self.allowedFiles.sorted()), found \(declarations.sorted())
            """
        )
    }

    /// The seed the pipeline actually ranks with, asserted by value so a
    /// change to it is a deliberate edit to a test and not a silent drift.
    @Test("the feed seed is the measured one")
    func feedSeedIsTheMeasuredValue() {
        #expect(DeviceFeedDefaults.feedSeed == 42)
        #expect(DeviceFeedDefaults.feedSeed != SyntheticLibraryGenerator.defaultSeed)
    }
}
