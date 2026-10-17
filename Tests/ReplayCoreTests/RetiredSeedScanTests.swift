import Foundation
import Testing

@testable import ReplayCore

/// A RETIRED CONSTANT THAT STILL COMPILES IS NOT RETIRED.
///
/// `0x52_45_50_4C_41_59` is the ranking seed `AppModel` used before
/// `DeviceFeedDefaults` existed. Its retirement is the most expensive lesson
/// this project has on record: while the App seeded with it and `replay-diag`
/// seeded with `42`, the loop and the phone drew 1,225 candidates and 158
/// posts against 1,206 and 156, at must 337/360 against 334/360 — so every
/// number quoted for months was true of a pipeline nobody shipped. The fix was
/// a shared constant, and the fix did not hold: on 2026-08-20 the literal was
/// still being RETYPED in `replay-stream-sim` (main.swift:201) and still
/// arriving at `ReplayPipelineInput.seed` from four test fixtures and from
/// `replay-eval`, which handed its SYNTHETIC-CORPUS seed straight through as
/// the ranking seed.
///
/// A comment is not a mechanism. This is the mechanism: the literal may exist
/// in exactly one declaration, and every other site has to say
/// `DeviceFeedDefaults.feedSeed` — or, when it genuinely means "which
/// synthetic library", `SyntheticLibraryGenerator.defaultSeed`.
///
/// PROSE IS EXEMPT, deliberately. `DeviceFeedDefaults` and `AppModel` both
/// quote the retired value in the paragraphs that explain what it cost, and a
/// check that forced those paragraphs to launder the number would be a check
/// against the one habit that keeps this codebase honest. Comments are
/// stripped before the scan; the ban is on USING the seed, not on remembering
/// it.
@Suite("Retired seed scan")
struct RetiredSeedScanTests {
    /// The retired seed, with the underscores taken out, in the two spellings
    /// a Swift literal can wear.
    static let retiredHex = "0x5245504c4159"
    static let retiredDecimal = "90457653395801"

    /// The one file allowed to declare it, and why.
    ///
    /// `SyntheticLibraryGenerator.defaultSeed` is a different constant that
    /// happens to share the value: it decides WHICH SYNTHETIC LIBRARY EXISTS,
    /// never which posts ship. Conflating the two is precisely the fork this
    /// test exists to prevent, so the corpus seed keeps the literal and the
    /// feed seed keeps its own name.
    static let allowedFiles: Set<String> = ["SyntheticLibraryGenerator.swift"]

    /// A scanner has to be allowed to name what it bans. This file carries the
    /// needle in a string literal and the message in a multi-line one, and the
    /// stripper below deliberately keeps string contents — so it would
    /// otherwise convict itself, which is the least useful failure a test can
    /// have.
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
        // The other direction: if the one legitimate declaration disappears,
        // the scan above is vacuously green and this test has stopped
        // protecting anything.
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
