import Foundation
import Testing

@testable import ReplayCore

/// THE HOLD'S CONSEQUENCES, COUNTED.
///
/// Both defects these tests cover were shipped, were felt by the owner, and
/// were invisible to every test in this repository, because the two mechanisms
/// that got them wrong lived in `AppModel` where nothing on this Mac can reach
/// them. The numbers below are his own 0819 device trace: a 15,451-asset
/// library, a plan of 15,4xx, an eligibility target of 3,221, an 11.7-minute
/// scan, and 253 `rerun.start` marks in one session.
@Suite("First-pass hold")
struct FirstPassHoldTests {

    // The owner's roll, as the pass saw it.
    static let plannedAssets = 15_451
    static let eligibilityTarget = 3_221

    // MARK: - the loading bar

    /// One pass, one bar, sampled at every asset — the reader's whole
    /// experience of the wait as a sequence of published percentages.
    static func barSteps(
        planned: Int,
        eligibility: Int,
        holdIsActive: Bool,
        bloomAllowance: Int = 0
    ) -> [Int] {
        let denominator = FirstPassRevealHold.barDenominator(
            plannedAssetCount: planned,
            eligibilityTarget: eligibility,
            confirmationAssets: FirstPassRevealHold.confirmationCadenceApplies(
                holdIsActive: holdIsActive
            ) ? 144 : 0,
            bloomAllowanceAssets: bloomAllowance,
            holdIsActive: holdIsActive
        )
        return (0...planned).map { scored in
            // `AppModel.publishRevealProgress`, verbatim.
            Int(min(0.99, Double(scored) / Double(max(1, denominator))) * 100)
        }
    }

    /// The longest run of assets the bar spends without changing, as a share
    /// of the pass. This is the number the reader feels.
    static func longestDwellShare(_ steps: [Int]) -> Double {
        var longest = 1
        var run = 1
        for index in 1..<steps.count {
            if steps[index] == steps[index - 1] {
                run += 1
                longest = max(longest, run)
            } else {
                run = 1
            }
        }
        return Double(longest) / Double(steps.count)
    }

    @Test("the bar reached 99% a fifth of the way in and stopped")
    func shippedBarStalls() {
        let steps = Self.barSteps(
            planned: Self.plannedAssets,
            eligibility: Self.eligibilityTarget,
            holdIsActive: false
        )
        let firstFull = steps.firstIndex(of: 99) ?? steps.count
        let reachedAt = Double(firstFull) / Double(steps.count)
        // Measured, not asserted loosely: the bar tops out at 21.5% of the
        // scan and the remaining 78% is spent pinned.
        #expect(reachedAt < 0.25)
        #expect(Self.longestDwellShare(steps) > 0.7)
    }

    @Test("under the hold the bar climbs for the whole pass")
    func heldBarIsMonotonicAndLandsAtTheEnd() {
        let steps = Self.barSteps(
            planned: Self.plannedAssets,
            eligibility: Self.eligibilityTarget,
            holdIsActive: true
        )
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 <= $1 })
        let firstFull = steps.firstIndex(of: 99) ?? steps.count
        #expect(Double(firstFull) / Double(steps.count) > 0.98)
        // The acceptance bar: no single percentage may own more than 5% of
        // the wait.
        #expect(Self.longestDwellShare(steps) <= 0.05)
    }

    @Test("the bloom's reserved band still rides on top of the plan")
    func bloomAllowanceSurvivesTheHold() {
        let plain = FirstPassRevealHold.barDenominator(
            plannedAssetCount: 300,
            eligibilityTarget: 255,
            confirmationAssets: 0,
            bloomAllowanceAssets: 0,
            holdIsActive: true
        )
        let reserved = FirstPassRevealHold.barDenominator(
            plannedAssetCount: 300,
            eligibilityTarget: 255,
            confirmationAssets: 0,
            bloomAllowanceAssets: 40,
            holdIsActive: true
        )
        #expect(plain == 300)
        #expect(reserved == 340)
    }

    @Test("ablating the hold restores the shipped denominator exactly")
    func ablationParity() {
        // The one configuration where the streamed first pass comes back: the
        // bar must go back to counting toward the gate, because under an
        // ablation the gate is once again what the reader is waiting for.
        let streamed = FirstPassRevealHold.barDenominator(
            plannedAssetCount: Self.plannedAssets,
            eligibilityTarget: Self.eligibilityTarget,
            confirmationAssets: 144,
            bloomAllowanceAssets: 408,
            holdIsActive: false
        )
        #expect(streamed == min(Self.plannedAssets, 3_221 + 144) + 408)
    }

    // MARK: - the rerun schedule

    /// Every rerun one pass performs, as the asset counts it fires at.
    static func rerunPoints(
        assets: Int,
        eligibility: Int,
        awaitingIsPossible: Bool
    ) -> [Int] {
        var points: [Int] = []
        var nextRerunAt = 4
        var scored = 0
        for completed in 1...assets {
            scored = completed
            // `AppModel`'s own terms, in the state a first pass is in: no
            // stable feed, no reader (nobody is in a feed to outrun it), and
            // the gate eligible from `eligibility` onward.
            let awaiting = awaitingIsPossible
                && completed > 240
                && scored >= eligibility
            let inputs = PassRerunSchedule.Inputs(
                completed: completed,
                nextRerunAt: nextRerunAt,
                hasStableFirstFeed: false,
                revealWithinReach: scored + 240 >= eligibility,
                readerPressure: false,
                awaitingFirstReveal: awaiting
            )
            guard PassRerunSchedule.shouldRerun(inputs) else { continue }
            points.append(completed)
            nextRerunAt = PassRerunSchedule.advanced(
                nextRerunAt: nextRerunAt,
                completed: completed
            )
        }
        return points
    }

    @Test("the shipped schedule reruns the whole library 250-odd times")
    func shippedScheduleBurns() {
        let points = Self.rerunPoints(
            assets: 13_632,
            eligibility: Self.eligibilityTarget,
            awaitingIsPossible: true
        )
        // 251 here against 253 counted in his own trace — the two extra are
        // the reader-pressure forcings this simulation has no reader for. Same
        // schedule, same place.
        #expect(points.count > 240)
        // And the fingerprint that identified it in the trace: a long middle
        // stepping by exactly 48, because a flag that could not become false
        // had replaced the geometric schedule outright.
        let middle = points.filter { (4_000...12_000).contains($0) }
        let steps = zip(middle, middle.dropFirst()).map { $1 - $0 }
        #expect(middle.count > 150)
        // Never further apart than 48, and 48 almost everywhere: the geometric
        // appointments still land, but they land INSIDE a cadence that has
        // taken the schedule over.
        #expect(steps.allSatisfy { $0 <= 48 })
        #expect(steps.filter { $0 == 48 }.count > steps.count * 8 / 10)
    }

    @Test("with the gate held, the geometric schedule takes over")
    func heldScheduleIsGeometric() {
        let points = Self.rerunPoints(
            assets: 13_632,
            eligibility: Self.eligibilityTarget,
            awaitingIsPossible: false
        )
        // 43 against 251: the fifteen opening rebuilds, then a geometric tail
        // whose step is capped at 400 assets. The cap is the floor on this
        // number — past ~2,400 scored, every rerun is the cap firing — and it
        // is a shipped rule with its own measurement behind it, so it stands.
        #expect(points.count < 60)
        let tail = points.filter { $0 > 240 }
        #expect(zip(tail, tail.dropFirst()).allSatisfy { $1 - $0 >= 48 })
        #expect(zip(tail, tail.dropFirst()).allSatisfy { $1 - $0 <= 400 })
        // Nothing is starved: the queue is never frozen for more than 400
        // assets of scoring, which is the bound the cap was chosen for, and
        // the pass still reruns near its end.
        #expect((points.last ?? 0) > 13_000)
    }

    @Test("a reader who outruns the feed still forces a rerun")
    func readerPressureOutranksEveryBackoff() {
        #expect(PassRerunSchedule.shouldRerun(
            PassRerunSchedule.Inputs(
                completed: 5_001,
                nextRerunAt: 9_000,
                hasStableFirstFeed: true,
                readerPressure: true
            )
        ))
    }

    // MARK: - the hold itself

    @Test("the hold is one definition, read by everything downstream")
    func holdIsActiveOnlyOnAnUnfinishedFirstPass() {
        #expect(FirstPassRevealHold.isActive(firstPassComplete: false))
        #expect(!FirstPassRevealHold.isActive(firstPassComplete: true))
        #expect(!FirstPassRevealHold.confirmationCadenceApplies(
            holdIsActive: true
        ))
    }

    // MARK: - the reader's depth across a queue retirement

    @Test("an epoch retirement puts the reader back at the top")
    func retirementResetsTheReader() {
        var state = StreamingRevealState()
        state.isOpen = true
        state.seenDepth = 190
        state.revealedPostIDs = (0..<214).map { "post:\($0)" }
        state.eligibleStreak = 3
        let after = StreamingRevealPolicy.afterQueueRetirement(state)
        #expect(after?.seenDepth == 0)
        #expect(after?.revealedPostIDs.isEmpty == true)
        #expect(after?.eligibleStreak == 0)
        // The feed does NOT close under the reader.
        #expect(after?.isOpen == true)
        // And the evaporation is counted where evaporations are counted.
        #expect(after?.prunedPostCount == 214)
    }

    @Test("a retired queue no longer publishes itself two hundred posts deep")
    func retirementRestoresThePublicationCap() {
        let configuration = TuningConfiguration()
        var stale = StreamingRevealState()
        stale.isOpen = true
        stale.seenDepth = 190
        let staleDepth = StreamingRevealPolicy.publishedDepth(
            assembledCount: 40,
            scoredAssetCount: 400,
            plannedAssetCount: 15_000,
            visionPassComplete: false,
            seenDepth: stale.seenDepth,
            configuration: configuration
        )
        let fresh = StreamingRevealPolicy.afterQueueRetirement(stale)
        let freshDepth = StreamingRevealPolicy.publishedDepth(
            assembledCount: 40,
            scoredAssetCount: 400,
            plannedAssetCount: 15_000,
            visionPassComplete: false,
            seenDepth: fresh?.seenDepth ?? 0,
            configuration: configuration
        )
        #expect(freshDepth < staleDepth)
    }
}
