import Foundation
import Testing

@testable import ReplayCore

/// NOTHING THE MODEL DOES MAY STAND BETWEEN A READER AND HIS FIRST FEED —
/// except one bounded drain, and the reader is paying for that one on purpose.
///
/// Wave C retired the caption writer on 2026-08-21: a caption is a place and a
/// date, decided at ranking time from the post's own fact sheet, so no look at
/// a photograph can change a word he reads. What is left of the describer is
/// EVIDENCE — a banked sentence per frame that the editor's twin and outlier
/// arms and the junk walls read — and evidence is worth waiting a bounded
/// moment for, because it is what the assembly stands on.
///
/// The tail of the same trace carried 532 `app.caption.reject` events: a
/// writer being asked, refusing, and being asked again, all of it on the path
/// to a first open. This suite is the mechanism that keeps it gone. It is
/// deliberately two tests of two different kinds — one over the SHAPE of the
/// App's critical path (a scan, because the property is "there is only one
/// door") and one over the BEHAVIOUR of the door itself (the engine, driven).
@Suite("First feed critical path")
struct FirstFeedCriticalPathTests {

    // MARK: - the shape

    static func appModelSource() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // ReplayCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // repo root
        let url = root
            .appendingPathComponent("ReplayApp")
            .appendingPathComponent("AppModel.swift")
        return stripComments(try String(contentsOf: url, encoding: .utf8))
    }

    /// Comments out, string literals kept. Every claim below is about CODE,
    /// and this file's own paragraphs quote the calls they are about — a scan
    /// that read them would convict the explanation instead of the mechanism.
    static func stripComments(_ text: String) -> String {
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
                    if escaped {
                        escaped = false
                    } else if character == "\\" {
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
        return out
    }

    /// The body of one function, by brace matching from its signature.
    static func body(of signature: String, in source: String) throws -> String {
        guard let start = source.range(of: signature) else {
            throw CriticalPathFailure.noSuchFunction(signature)
        }
        guard let open = source[start.upperBound...].firstIndex(of: "{") else {
            throw CriticalPathFailure.noSuchFunction(signature)
        }
        var depth = 0
        var index = open
        while index < source.endIndex {
            let character = source[index]
            if character == "{" { depth += 1 }
            if character == "}" {
                depth -= 1
                if depth == 0 {
                    return String(source[source.index(after: open)..<index])
                }
            }
            index = source.index(after: index)
        }
        throw CriticalPathFailure.noSuchFunction(signature)
    }

    enum CriticalPathFailure: Error {
        case noSuchFunction(String)
    }

    /// THE PASS HAS ONE DESCRIBE DOOR, AND IT IS THE EVIDENCE DRAIN.
    ///
    /// `indexLibrary` is the whole of the first open: metadata, plan, scan,
    /// backfills, the last rebuild, the completion stamp, the finishing stage.
    /// Exactly one line in it may await the describer, and its budget must be
    /// the one Core owns and counts in LOOKS — a wall-second budget measured
    /// on one phone is a different number on every other phone, which is why
    /// the stage stopped having one.
    @Test
    func thePassAwaitsTheDescriberExactlyOnce() throws {
        let source = try Self.appModelSource()
        let pass = try Self.body(of: "func indexLibrary(reason: IndexReason)", in: source)
        let drains = pass.components(separatedBy: "await drainDescribeQueue(").count - 1
        #expect(
            drains == 1,
            """
            `indexLibrary` awaits the describe queue \(drains) times. The first \
            feed may block on exactly one drain — the bounded evidence top-up \
            the assembly stands on. Anything else on this path is a reader \
            waiting for words that were decided at the mint.
            """
        )
        #expect(
            pass.contains("FinishingCoolPolicy.evidenceLookBudget"),
            """
            the pass's one drain no longer spends `evidenceLookBudget`. The \
            budget is denominated in looks and owned by Core precisely so it \
            cannot drift into a wall-clock number measured on one phone.
            """
        )
        // The worker is KICKED, never awaited: front-loading runs beside the
        // scan on its own task and yields to the scoring lanes. An `await` on
        // it here would put a 2.9 GB model load in front of the loading bar.
        #expect(
            !pass.contains("await runDescribeWorker"),
            "the pass awaits the describe worker — the front-load must never block the scan"
        )
        #expect(
            !pass.contains("await drainDescribeWorker"),
            "the pass waits for the describe worker to unwind — that wait belongs to the background window"
        )
    }

    /// AND THE WORK IT DOES IS EVIDENCE, BECAUSE THAT IS ALL THERE IS.
    ///
    /// The kind that wrote copy is gone. A scan rather than a comment: a
    /// second kind reappearing is exactly how the caption loop would come
    /// back, and it would come back on the critical path.
    @Test
    func theOnlyDescribeWorkLeftIsEvidence() {
        #expect(DescribeTarget.Kind.allCases == [.sentence])
    }

    // MARK: - the behaviour

    /// A PHONE THAT CANNOT DESCRIBE DELAYS NOBODY. No weights, a load refusal
    /// cached, a 4 GB device, the simulator: the drain returns having spent
    /// nothing — no fetch, no wait, no load. This is the never-fails contract,
    /// and on the first-open path it is the difference between a feed and a
    /// loading screen.
    @Test
    func aPhoneWithNoDescriberSpendsNothingOnTheFirstFeed() async {
        var looks = 0
        var waits = 0

        let outcome = await DescribeQueueEngine.drain(
            lookBudget: FinishingCoolPolicy.evidenceLookBudget(
                configuration: TuningConfiguration()
            ),
            configuration: TuningConfiguration(),
            isCancelled: { false },
            admits: { true },
            describerOnFloor: { true },
            nextTargets: { _ in
                Issue.record("a floor-tier phone must not even plan targets")
                return []
            },
            execute: { _ in
                looks += 1
                return .banked
            },
            cool: { _ in waits += 1 },
            releaseWeights: {}
        )

        #expect(outcome.stop == .exhausted)
        #expect(looks == 0)
        #expect(waits == 0)
        #expect(outcome.weightLoads == 0)
    }

    /// AND THE DRAIN THAT DOES RUN IS BOUNDED IN BOTH CURRENCIES.
    ///
    /// Looks, because the budget is work; and re-arms, because a phone that
    /// keeps refusing must hand the reader his feed rather than the ceiling.
    /// Given an endless supply of targets and a phone that always says yes,
    /// the drain stops at the budget — the number the first open is priced in.
    @Test
    func theEvidenceDrainStopsAtItsBudget() async {
        let configuration = TuningConfiguration()
        let budget = FinishingCoolPolicy.evidenceLookBudget(
            configuration: configuration
        )
        #expect(budget > 0)
        var looks = 0
        var served = 0

        let outcome = await DescribeQueueEngine.drain(
            lookBudget: budget,
            configuration: configuration,
            isCancelled: { false },
            admits: { true },
            describerOnFloor: { false },
            nextTargets: { limit in
                (0..<max(0, limit)).map { index in
                    served += 1
                    return DescribeTarget(
                        kind: .sentence,
                        postID: "post-\(served)",
                        assetID: "asset-\(index)-\(served)"
                    )
                }
            },
            execute: { _ in
                looks += 1
                return .banked
            },
            cool: { _ in
                Issue.record("an admitting phone must never be waited on")
            },
            releaseWeights: {}
        )

        #expect(looks == budget)
        #expect(outcome.looks == budget)
        #expect(outcome.stop == .budgetSpent)
    }

    /// A REFUSING PHONE IS BOUNDED TOO, and by the knobs the loading screen's
    /// promise is derived from. This is the shape the first feed inherits when
    /// the phone is hot: a handful of asks, then the reader gets his feed.
    @Test
    func aRefusingPhoneCannotHoldTheFirstFeedPastTheCeiling() async {
        let configuration = TuningConfiguration()
        var rearms = 0

        let outcome = await DescribeQueueEngine.drain(
            lookBudget: FinishingCoolPolicy.evidenceLookBudget(
                configuration: configuration
            ),
            configuration: configuration,
            isCancelled: { false },
            admits: { false },
            describerOnFloor: { false },
            nextTargets: { _ in
                [
                    DescribeTarget(
                        kind: .sentence, postID: "post", assetID: "asset"
                    )
                ]
            },
            execute: { _ in .banked },
            cool: { _ in rearms += 1 },
            releaseWeights: {}
        )

        #expect(outcome.stop == .cooledOut)
        #expect(
            rearms <= FinishingCoolPolicy.rearmAttemptLimit(
                configuration: configuration
            )
        )
        #expect(outcome.looks == 0)
    }
}
