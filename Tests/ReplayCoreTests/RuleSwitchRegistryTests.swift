import Foundation
import Testing

@testable import ReplayCore

/// THE REGISTRY IS A TRANSCRIPTION, AND THIS IS WHAT KEEPS IT ONE.
///
/// `RuleSwitches.knownNames` exists so a misspelled `REPLAY_DISABLE` fails
/// loudly in the harness instead of silently ablating nothing. A registry that
/// drifts from the tree turns that guarantee inside out: a real switch missing
/// from the list makes a legitimate ablation refuse to start, and a retired
/// switch left in the list keeps accepting a name no rule answers to any more.
/// Both failures are invisible until a sweep is already running, so the check
/// re-derives the list from the SOURCE and compares in both directions.
///
/// It also prints the count, because the count is now a budget. From
/// 2026-08-20 adding switch N+1 requires retiring one (TUNING.md, "The rule
/// budget"), and a number nobody can see is a budget nobody keeps.
@Suite("Rule switch registry")
struct RuleSwitchRegistryTests {
    /// Every `RuleSwitches.isDisabled("…")` literal in `Sources/`.
    ///
    /// A hand scan rather than a regex: the call is always
    /// `isDisabled(` + optional whitespace/newlines + a plain string literal,
    /// because the argument is a compile-time constant by construction (a
    /// switch name computed at runtime could never appear in this registry,
    /// and `M2Captions` is the only site that wraps the literal onto its own
    /// line). Anything else is not a switch this test can vouch for, and the
    /// scan says so by finding nothing rather than by guessing.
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
        // The two shapes that actually happened: the KNOB's name typed where
        // the switch's was meant, and the CHECK LABEL typed where the switch's
        // was meant. Both parse, both match nothing.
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
        // `REPLAY_DISABLE` is read once per process and cannot be changed from
        // inside one, so this asserts the INVARIANT rather than a fixture: a
        // failure message exists exactly when an unknown name does. Run
        // normally the set is empty and there is no message; run under an
        // ablation sweep the same assertion still holds, which is the point —
        // a test that only passes with a clean environment is a test the sweep
        // would have to skip.
        let unknown = RuleSwitches.unknownDisabledNames
        #expect(unknown.allSatisfy { !RuleSwitches.knownNames.contains($0) })
        #expect((RuleSwitches.validationFailure() != nil) == !unknown.isEmpty)
        for name in unknown {
            #expect(RuleSwitches.validationFailure()?.contains(name) == true)
        }
    }

    @Test("validation is a REPORT, so nothing in the library can trap on it")
    func validationNeverTraps() {
        // The loudness is the harness's to act on: `validationFailure()`
        // returns a message and `replay-diag` exits on it. Library code —
        // which is what the phone runs — asks `isDisabled` and gets the same
        // `false` it always got for a name no rule answers to. A phone that
        // refused to build a feed because a diagnostics variable was
        // misspelt would be a worse bug than the one this closes, and nothing
        // on the phone sets the variable at all.
        #expect(!RuleSwitches.isDisabled("nonsense.atAll"))
        #expect(!RuleSwitches.isDisabled(""))
        #expect(!RuleSwitches.isDisabled("rank.occasionClaimSpanDays"))
    }
}
