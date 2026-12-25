import Foundation
import Testing

@testable import ReplayCore

/// `RuleSwitches.knownNames` makes a misspelled `REPLAY_DISABLE` fail loudly. A list that
/// drifts from the source refuses a real switch or accepts a dead name, so it is re-derived
/// from the source and compared both ways.
///
/// The count is a budget: adding a switch requires retiring one (TUNING.md, "The rule
/// budget").
@Suite("Rule switch registry")
struct RuleSwitchRegistryTests {
    /// Every `RuleSwitches.isDisabled("...")` literal in `Sources/`. A switch name is a
    /// compile-time constant, so a hand scan for the call and a plain literal is enough.
    static func namesInSources() -> Set<String> {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // ReplayCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // repo root
            .appendingPathComponent("Sources")
        var found: Set<String> = []
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: nil
        ) else {
            Issue.record("could not walk \(root.path)")
            return []
        }
        for case let url as URL in walker where url.pathExtension == "swift" {
            guard let text = try? String(contentsOf: url, encoding: .utf8)
            else { continue }
            var scanner = Substring(text)
            while let call = scanner.range(of: "isDisabled(") {
                var rest = scanner[call.upperBound...]
                rest = rest.drop(while: { $0 == " " || $0 == "\n" || $0 == "\t" })
                if rest.first == "\"",
                   let close = rest.dropFirst().firstIndex(of: "\"") {
                    found.insert(String(rest[rest.index(after: rest.startIndex)..<close]))
                }
                scanner = scanner[call.upperBound...]
            }
        }
        return found
    }

    @Test("the registry is exactly what the tree asks about")
    func registryMatchesTheSources() {
        let asked = Self.namesInSources()
        #expect(
            asked.count > 100,
            """
            the source scan found only \(asked.count) switch names — it has \
            stopped seeing the tree, and every assertion below is passing by \
            blindness
            """
        )
        let missing = asked.subtracting(RuleSwitches.knownNames).sorted()
        let dead = RuleSwitches.knownNames.subtracting(asked).sorted()
        #expect(
            missing.isEmpty,
            """
            these switches exist in Sources/ and are NOT registered, so \
            ablating them would be refused as a typo: \
            \(missing.joined(separator: ", "))
            """
        )
        #expect(
            dead.isEmpty,
            """
            these names are registered and NO rule asks about them — either a \
            rule was deleted and its name outlived it, or the name is misspelt \
            here: \(dead.joined(separator: ", "))
            """
        )
        print("rule switches: \(RuleSwitches.knownNames.count) registered")
    }

    @Test("a misspelling is unknown, and the real name is not")
    func misspellingsAreUnknown() {
        // A knob name or a check label typed where the switch name was meant parses but matches nothing.
        #expect(RuleSwitches.knownNames.contains("rank.occasionClaimSpan"))
        #expect(!RuleSwitches.knownNames.contains("rank.occasionClaimSpanDays"))
        #expect(RuleSwitches.knownNames.contains("verdict.sittingTwinPosts"))
        #expect(!RuleSwitches.knownNames.contains("verdict.sittingTwinPost"))
    }

    @Test("the failure message names the switch you probably meant")
    func suggestionsPointAtTheRealName() {
        #expect(
            RuleSwitches.suggestions(for: "rank.occasionClaimSpanDays")
                .contains("rank.occasionClaimSpan")
        )
        #expect(
            RuleSwitches.suggestions(for: "verdict.sittingTwinPost")
                .contains("verdict.sittingTwinPosts")
        )
        // A namespace that exists still gets help even when nothing shares a
        // prefix — the list is short enough to read.
        #expect(!RuleSwitches.suggestions(for: "gen.nonsenseRule").isEmpty)
        // A namespace that does not exist gets no invented answer.
        #expect(RuleSwitches.suggestions(for: "nonsense.atAll").isEmpty)
    }

    @Test("validation agrees with the environment it was given")
    func validationAgreesWithTheEnvironment() {
        // `REPLAY_DISABLE` is read once per process, so this asserts the invariant: a failure
        // message exists exactly when an unknown name does, which holds under a sweep too.
        let unknown = RuleSwitches.unknownDisabledNames
        #expect(unknown.allSatisfy { !RuleSwitches.knownNames.contains($0) })
        #expect((RuleSwitches.validationFailure() != nil) == !unknown.isEmpty)
        for name in unknown {
            #expect(RuleSwitches.validationFailure()?.contains(name) == true)
        }
    }

    @Test("validation is a REPORT, so nothing in the library can trap on it")
    func validationNeverTraps() {
        // Only the harness acts on it: `replay-diag` exits on `validationFailure()`, while library
        // code just gets `false` for an unknown name.
        #expect(!RuleSwitches.isDisabled("nonsense.atAll"))
        #expect(!RuleSwitches.isDisabled(""))
        #expect(!RuleSwitches.isDisabled("rank.occasionClaimSpanDays"))
    }
}
