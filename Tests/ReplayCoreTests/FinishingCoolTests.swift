import Foundation
import Testing
@testable import ReplayCore

/// THE FINISHING STAGE MUST WIN THE WORDS, NOT WALK PAST THE REFUSALS.
///
/// Pinned against the 2026-08-16 device trace, which is the only run of this
/// stage anybody has measured: it began at thermal `serious` behind a
/// ~35-minute scan, walked all 24 opening posts in about one second because
/// every describe was refused before it reached the model, wrote nothing, and
/// reported `finishing.done` with twenty-four posts visited. The phone reached
/// `nominal` roughly twelve minutes after the app had already opened.
///
/// The failure is sequencing — refuse, walk anyway, report success — so
/// sequencing is what these tests own: a fake clock, a scripted admission
/// oracle, and a lap closure that answers the way a device would.
@Suite
struct FinishingCoolTests {

    /// A clock the test moves by hand. Nothing here sleeps: the loop's only
    /// notion of time is `now`, and the wait is whatever the `cool` closure
    /// says it cost.
    private final class Clock {
        var seconds: Double = 0
        func advance(_ by: Double) { seconds += by }
    }

    // MARK: - 1. The 0816 walk, replayed

    /// THE REGRESSION, IN ONE TEST. A phone refusing at the top of the stage
    /// used to produce an instant walk over every post and a `done` line that
    /// read like success. Now the stage waits, and the moment the phone
    /// admits, the lap runs and the opening is won.
    @Test
    func aRefusingPhoneIsWaitedForRatherThanWalkedPast() async {
        let configuration = TuningConfiguration()
        let clock = Clock()
        // Thermal `serious` for the first four asks — about eight minutes,
        // the shape of the 0816 cool — then the phone comes back.
        var asks = 0
        var written = 0
        var laps = 0

        let outcome = await FinishingCoolLoop.run(
            enabled: true,
            budgetSeconds: 420.0,
            configuration: configuration,
            now: { clock.seconds },
            admits: {
                asks += 1
                return asks > 4
            },
            // The loop's `isWon` is injected, and stays: what counts as won
            // is the caller's business. `FinishingCoolPolicy.openingIsWon`
            // retired on 0821 with the words it counted, so the condition is
            // stated here — twelve of the opening's posts finished.
            isWon: { written >= 12 },
            lap: {
                laps += 1
                clock.advance(90)
                written = 12
                return .progressed
            },
            cool: { _ in
                clock.advance(
                    FinishingCoolPolicy.rearmIntervalSeconds(
                        configuration: configuration
                    )
                )
            }
        )

        #expect(outcome.stop == .won)
        #expect(laps == 1)
        #expect(outcome.rearms == 4)
        // Four rearms of two minutes, and NOT charged to the describe budget:
        // waiting for a phone is not work done on it.
        #expect(outcome.coolSecondsTotal == 480)
        #expect(outcome.workSeconds == 90)
    }

    /// The stage may not wait forever in front of a loading screen. Once the
    /// ceiling is spent the reader gets the feed the templates can give, which
    /// is exactly today's outcome — arrived at deliberately instead of by
    /// accident.
    @Test
    func theWaitIsBoundedByTheCeilingKnobAndThenGivesUp() async {
        let configuration = TuningConfiguration()
        let clock = Clock()
        var laps = 0

        let outcome = await FinishingCoolLoop.run(
            enabled: true,
            budgetSeconds: 420.0,
            configuration: configuration,
            now: { clock.seconds },
            admits: { false },
            isWon: { false },
            lap: {
                laps += 1
                return .progressed
            },
            cool: { _ in clock.advance(120) }
        )

        #expect(outcome.stop == .cooledOut)
        #expect(laps == 0)
        #expect(
            outcome.rearms
                == FinishingCoolPolicy.rearmAttemptLimit(
                    configuration: configuration
                )
        )
        #expect(
            outcome.coolSecondsTotal
                <= FinishingCoolPolicy.coolCeilingSeconds(
                    configuration: configuration
                )
        )
        // Fifteen minutes at two-minute asks: the bound the loading-screen
        // contract is quoted from.
        #expect(outcome.rearms == 7)
        #expect(outcome.coolSecondsTotal == 840)
    }

    /// Cooling spent by the member walk is not available again to the caption
    /// phase. One reader, one loading screen, one ceiling.
    @Test
    func theCoolingCeilingIsSharedAcrossThePhases() async {
        let configuration = TuningConfiguration()
        let clock = Clock()

        let outcome = await FinishingCoolLoop.run(
            enabled: true,
            budgetSeconds: 240.0,
            coolAlreadySpentSeconds: 780,
            configuration: configuration,
            now: { clock.seconds },
            admits: { false },
            isWon: { false },
            lap: { .progressed },
            cool: { _ in clock.advance(120) }
        )

        #expect(outcome.stop == .cooledOut)
        // 780 already spent leaves room for exactly one more ask before the
        // 900-second ceiling.
        #expect(outcome.rearms == 1)
        #expect(outcome.coolSecondsTotal == 900)
    }

    // MARK: - 2. Success is words, not posts visited

    /// A lap that visits everything and writes nothing is not a finished
    /// stage. The loop re-enters while the budget lasts, and reports what the
    /// opening actually reads.
    @Test
    func aLapThatWritesNothingReEntersUntilTheOpeningIsWon() async {
        let configuration = TuningConfiguration()
        let clock = Clock()
        var written = 0

        let outcome = await FinishingCoolLoop.run(
            enabled: true,
            budgetSeconds: 240.0,
            configuration: configuration,
            now: { clock.seconds },
            admits: { true },
            // The loop's `isWon` is injected, and stays: what counts as won
            // is the caller's business. `FinishingCoolPolicy.openingIsWon`
            // retired on 0821 with the words it counted, so the condition is
            // stated here — twelve of the opening's posts finished.
            isWon: { written >= 12 },
            lap: {
                clock.advance(60)
                written += 4
                return .progressed
            },
            cool: { _ in clock.advance(120) }
        )

        #expect(outcome.stop == .won)
        #expect(outcome.laps == 3)
        #expect(written == 12)
        #expect(outcome.rearms == 0)
    }

    /// AND IT MUST NOT SPIN. A writer that answers and is rejected — the
    /// `describeAndWrite` failure measured on 0819, where four of five
    /// composite prompts came back empty — is a different defect with a
    /// different fix, and looping on it would burn a first open to no
    /// purpose. A lap that reports itself exhausted ends the phase even
    /// though the opening was never won.
    @Test
    func anExhaustedLapEndsThePhaseRatherThanSpinning() async {
        let configuration = TuningConfiguration()
        let clock = Clock()
        var laps = 0

        let outcome = await FinishingCoolLoop.run(
            enabled: true,
            budgetSeconds: 240.0,
            configuration: configuration,
            now: { clock.seconds },
            admits: { true },
            isWon: { false },
            lap: {
                laps += 1
                clock.advance(5)
                return .exhausted
            },
            cool: { _ in clock.advance(120) }
        )

        #expect(outcome.stop == .exhausted)
        #expect(laps == 1)
    }

    /// A refusal in the MIDDLE of a walk is the same event as a refusal
    /// before one: the stage stops working, waits, and resumes — it does not
    /// keep walking posts it cannot describe, which is the second half of the
    /// 0816 shape.
    @Test
    func aRefusalMidWalkCoolsAndResumesTheWalk() async {
        let configuration = TuningConfiguration()
        let clock = Clock()
        var lapResults: [FinishingLap] = [.refused, .progressed, .exhausted]
        var admitsAfterCool = true
        var seen: [FinishingLap] = []

        let outcome = await FinishingCoolLoop.run(
            enabled: true,
            budgetSeconds: 420.0,
            configuration: configuration,
            now: { clock.seconds },
            admits: { admitsAfterCool },
            isWon: { false },
            lap: {
                let next = lapResults.removeFirst()
                seen.append(next)
                clock.advance(30)
                // The phone that refused mid-walk is still refusing when the
                // loop asks at the top.
                if next == .refused { admitsAfterCool = false }
                return next
            },
            cool: { _ in
                clock.advance(120)
                admitsAfterCool = true
            }
        )

        #expect(seen == [.refused, .progressed, .exhausted])
        #expect(outcome.rearms == 1)
        #expect(outcome.stop == .exhausted)
        #expect(outcome.coolSecondsTotal == 120)
        // Ninety seconds of walking, and the two-minute wait charged to the
        // cooling ceiling instead of the describe budget.
        #expect(outcome.workSeconds == 90)
    }

    /// The work budget is the work budget: laps stop when it is gone, and the
    /// wait never subsidises them.
    @Test
    func theWorkBudgetStopsTheLapsWithoutCountingTheWait() async {
        let configuration = TuningConfiguration()
        let clock = Clock()
        var laps = 0
        // One refusal, between the two laps, so the wait sits inside the
        // window the budget is measured over.
        var refusedOnce = false

        let outcome = await FinishingCoolLoop.run(
            enabled: true,
            budgetSeconds: 200,
            configuration: configuration,
            now: { clock.seconds },
            admits: {
                guard laps == 1, !refusedOnce else { return true }
                refusedOnce = true
                return false
            },
            isWon: { false },
            lap: {
                laps += 1
                clock.advance(100)
                return .progressed
            },
            cool: { _ in clock.advance(120) }
        )

        #expect(outcome.stop == .budgetSpent)
        #expect(laps == 2)
        #expect(outcome.workSeconds == 200)
        #expect(outcome.rearms == 1)
    }

    // MARK: - 3. The ablation

    /// `REPLAY_DISABLE=reveal.finishingCoolThenWrite` restores the shipped
    /// stage EXACTLY: one lap, the phone never asked, nothing waited for,
    /// nothing retried. The switch is the whole of the difference.
    @Test
    func theAblationIsOneLapAndNoQuestions() async {
        let configuration = TuningConfiguration()
        let clock = Clock()
        var laps = 0
        var asks = 0

        let outcome = await FinishingCoolLoop.run(
            enabled: false,
            budgetSeconds: 420.0,
            configuration: configuration,
            now: { clock.seconds },
            admits: {
                asks += 1
                return false
            },
            isWon: { false },
            lap: {
                laps += 1
                clock.advance(1)
                return .refused
            },
            cool: { _ in clock.advance(120) }
        )

        #expect(outcome.stop == .disabled)
        #expect(laps == 1)
        #expect(asks == 0)
        #expect(outcome.rearms == 0)
        #expect(outcome.coolSecondsTotal == 0)
    }

    // MARK: - 4. The knobs, and the promise the loading screen makes

    @Test
    func theKnobsAgreeOnTheBoundTheLoadingScreenPromises() {
        let configuration = TuningConfiguration()

        #expect(
            FinishingCoolPolicy.rearmIntervalSeconds(
                configuration: configuration
            ) == 120
        )
        #expect(
            FinishingCoolPolicy.coolCeilingSeconds(
                configuration: configuration
            ) == 900
        )
        // The stage's WORK is bounded in looks now, not wall-seconds; the
        // wall bound that remains is the shared cooling ceiling above, plus
        // the look budget at the measured per-look cost the stage totals
        // carry. The budget used to be SPLIT — a words share and an evidence
        // share — so a slow member walk could not starve the copy. There is
        // no copy to starve, so the stage spends all of it on evidence.
        #expect(configuration.revealFinishingLookBudget == 96)
        #expect(
            FinishingCoolPolicy.evidenceLookBudget(
                configuration: configuration
            ) == 96
        )
    }

    /// THE WIN CONDITION RETIRED WITH THE WORDS. `openingWrittenTarget` /
    /// `openingIsWon` measured "how much of the storefront reads MODEL
    /// words", and after 0821 no post reads model words — the caption is a
    /// place and a date, final at the mint. The stage stops on `.exhausted`
    /// or `.budgetSpent`, both of which the engine already reported and the
    /// trace already carried, so nothing about the cooling above changed.

    /// A zero ceiling is a stage that never waits — the knob-level ablation,
    /// distinct from the rule switch, and the one a device build can be
    /// handed without a rebuild.
    @Test
    func aZeroCeilingNeverWaits() async {
        let configuration = TuningConfiguration(finishingCoolCeilingSeconds: 0)
        let clock = Clock()
        var laps = 0

        let outcome = await FinishingCoolLoop.run(
            enabled: true,
            budgetSeconds: 420,
            configuration: configuration,
            now: { clock.seconds },
            admits: { false },
            isWon: { false },
            lap: {
                laps += 1
                return .progressed
            },
            cool: { _ in clock.advance(120) }
        )

        #expect(outcome.stop == .cooledOut)
        #expect(outcome.rearms == 0)
        #expect(laps == 0)
        #expect(clock.seconds == 0)
    }

    // MARK: - 5. Cancellation is not cooling

    /// THE 0819 REGRESSION, IN ONE TEST.
    ///
    /// The watchdog cancelled the pass while the finishing stage was about to
    /// run. `Task.sleep` on a cancelled task throws instead of sleeping and
    /// the App spelled the wait `try?`, so every cool returned in
    /// microseconds having waited for nothing — and the loop, which could only
    /// see "asked, refused, waited, asked again", spent the entire re-arm
    /// allowance inside one millisecond and signed it `cooledOut`. Seven
    /// `finishing.rearm` marks at the same timestamp, `coolSeconds:0`, zero of
    /// twelve opening captions written, and a trace that blamed the phone.
    ///
    /// The clock deliberately does not move in the `cool` below. That is the
    /// whole fact of the bug: a wait that costs no time did not happen.
    @Test
    func aCancelledWaitStopsTheStageInsteadOfBurningTheAllowance() async {
        let configuration = TuningConfiguration()
        let clock = Clock()
        var cancelled = false
        var coolCalls = 0
        var laps = 0

        let outcome = await FinishingCoolLoop.run(
            enabled: true,
            budgetSeconds: 420.0,
            configuration: configuration,
            now: { clock.seconds },
            isCancelled: { cancelled },
            admits: { false },
            isWon: { false },
            lap: {
                laps += 1
                return .progressed
            },
            cool: { _ in
                coolCalls += 1
                cancelled = true
            }
        )

        #expect(outcome.stop == .cancelled)
        // Exactly the one re-arm that was in flight when the pass died —
        // announced honestly, then stopped. It used to be all seven.
        #expect(coolCalls == 1)
        #expect(outcome.rearms == 1)
        // A wait that did not happen may not spend the shared ceiling.
        #expect(outcome.coolSecondsTotal == 0)
        #expect(clock.seconds == 0)
        #expect(laps == 0)
    }

    /// A stage handed a pass that is ALREADY dead spends nothing at all — it
    /// does not ask the phone, does not announce a re-arm, does not walk a
    /// post. This is the order the 0819 device trace actually ran in: the
    /// cancellation landed before the finishing stage began.
    @Test
    func aStageHandedACancelledPassSpendsNothing() async {
        let configuration = TuningConfiguration()
        let clock = Clock()
        var asks = 0
        var coolCalls = 0
        var laps = 0

        let outcome = await FinishingCoolLoop.run(
            enabled: true,
            budgetSeconds: 420.0,
            configuration: configuration,
            now: { clock.seconds },
            isCancelled: { true },
            admits: {
                asks += 1
                return true
            },
            isWon: { false },
            lap: {
                laps += 1
                return .progressed
            },
            cool: { _ in
                coolCalls += 1
                clock.advance(120)
            }
        )

        #expect(outcome.stop == .cancelled)
        #expect(asks == 0)
        #expect(coolCalls == 0)
        #expect(laps == 0)
        #expect(outcome.rearms == 0)
        #expect(outcome.coolSecondsTotal == 0)
    }

    /// A lap torn down mid-walk reports WHY it has nothing left to do.
    ///
    /// The App's lap answers `.exhausted` when it notices cancellation, which
    /// is true in the letter — there is no more work — and useless in the
    /// diagnosis, because `exhausted` is also what a writer that answers and
    /// is rejected looks like, and those two want opposite fixes.
    @Test
    func aLapTornDownMidWalkStopsAsCancelledNotExhausted() async {
        let configuration = TuningConfiguration()
        let clock = Clock()
        var cancelled = false
        var laps = 0

        let outcome = await FinishingCoolLoop.run(
            enabled: true,
            budgetSeconds: 420.0,
            configuration: configuration,
            now: { clock.seconds },
            isCancelled: { cancelled },
            admits: { true },
            isWon: { false },
            lap: {
                laps += 1
                clock.advance(30)
                cancelled = true
                return .exhausted
            },
            cool: { _ in clock.advance(120) }
        )

        #expect(outcome.stop == .cancelled)
        #expect(laps == 1)
    }

    /// AND THE THERMAL STORY STILL TELLS ITSELF. The whole point of the new
    /// stop cause is that it is a DIFFERENT word from `cooledOut`, so the run
    /// that genuinely asks a hot phone fifteen times and never gets in must
    /// still say so — same attempts, same ceiling, same verdict as before the
    /// cancellation seam existed.
    @Test
    func aLivePassThatNeverCoolsStillReportsCooledOut() async {
        let configuration = TuningConfiguration()
        let clock = Clock()

        let outcome = await FinishingCoolLoop.run(
            enabled: true,
            budgetSeconds: 420.0,
            configuration: configuration,
            now: { clock.seconds },
            isCancelled: { false },
            admits: { false },
            isWon: { false },
            lap: { .progressed },
            cool: { _ in clock.advance(120) }
        )

        #expect(outcome.stop == .cooledOut)
        #expect(outcome.rearms == 7)
        #expect(outcome.coolSecondsTotal == 840)
    }

    /// The ablation does not learn about cancellation either. Whatever
    /// `REPLAY_DISABLE=reveal.finishingCoolThenWrite` did before this fix, it
    /// does now: exactly one lap, no questions of any kind. A bug fix inside a
    /// switched-off branch would be a second behaviour hiding behind one
    /// switch.
    @Test
    func theAblationIgnoresCancellationJustAsItIgnoresEverythingElse() async {
        let configuration = TuningConfiguration()
        let clock = Clock()
        var laps = 0

        let outcome = await FinishingCoolLoop.run(
            enabled: false,
            budgetSeconds: 420.0,
            configuration: configuration,
            now: { clock.seconds },
            isCancelled: { true },
            admits: { false },
            isWon: { false },
            lap: {
                laps += 1
                clock.advance(1)
                return .refused
            },
            cool: { _ in clock.advance(120) }
        )

        #expect(outcome.stop == .disabled)
        #expect(laps == 1)
        #expect(outcome.rearms == 0)
    }

    // MARK: - 6. A wait is over when the phone says so

    /// THE THEATRE, IN ONE TEST. His 0821 trace: `finishing.rearmed attempt=2
    /// waited=120s therm=0`, and again at attempt 3. The slices were already
    /// there — the watchdog needed them — and nothing between them ever asked
    /// the phone, so a device that came back after twenty seconds slept the
    /// other hundred in front of a reader waiting for his feed.
    @Test
    func aWaitEndsTheMomentThePhoneComesBack() async {
        let clock = Clock()
        var asks = 0

        let report = await FinishingCoolLoop.sliceWait(
            plan: .sleepInSlices(seconds: 120),
            sliceSeconds: 20,
            now: { clock.seconds },
            sleep: { seconds in
                clock.advance(seconds)
                return true
            },
            // Cool on the second boundary: forty seconds in.
            admits: {
                asks += 1
                return asks >= 2
            }
        )

        #expect(report.end == .admitted)
        #expect(report.slices == 2)
        // PRICED FROM THE CLOCK, NOT FROM THE INTERVAL IT INTENDED.
        #expect(report.waitedSeconds == 40)
    }

    /// AND A PHONE THAT NEVER COMES BACK STILL SPENDS EXACTLY THE BACK-OFF.
    /// The early return is a floor under nothing: heat is a real wait and the
    /// curve is unchanged for it.
    @Test
    func aPhoneThatStaysHotSpendsTheWholeInterval() async {
        let clock = Clock()

        let report = await FinishingCoolLoop.sliceWait(
            plan: .sleepInSlices(seconds: 120),
            sliceSeconds: 20,
            now: { clock.seconds },
            sleep: { seconds in
                clock.advance(seconds)
                return true
            },
            admits: { false }
        )

        #expect(report.end == .interval)
        #expect(report.slices == 6)
        #expect(report.waitedSeconds == 120)
    }

    /// A MEMORY FLOOR IS NOT A COOL-DOWN. Sleeping frees no memory; the
    /// eviction the queue performs before it cools does, and it lands in
    /// milliseconds. The refusal is worth one slice and another question —
    /// spending a thermal back-off on it is two minutes of nothing.
    @Test
    func aMemoryRefusalYieldsOneSliceInsteadOfCooling() async {
        let plan = FinishingCoolPolicy.coolWaitPlan(
            refusal: .memory, intervalSeconds: 120
        )
        #expect(plan == .yieldOneSlice)

        let clock = Clock()
        let report = await FinishingCoolLoop.sliceWait(
            plan: plan,
            sliceSeconds: 20,
            now: { clock.seconds },
            sleep: { seconds in
                clock.advance(seconds)
                return true
            },
            admits: { false }
        )

        #expect(report.slices == 1)
        #expect(report.waitedSeconds == 20)
        #expect(clock.seconds == 20)
    }

    /// THE OTHER TWO PLANS, STATED. Heat spends the curve; a phone that
    /// admits waits for nothing at all — the case that arises when the phone
    /// comes back between the engine's question and this one.
    @Test
    func theWaitAPhoneHasEarnedFollowsTheRefusal() async {
        #expect(
            FinishingCoolPolicy.coolWaitPlan(
                refusal: .thermal, intervalSeconds: 120
            ) == .sleepInSlices(seconds: 120)
        )
        #expect(
            FinishingCoolPolicy.coolWaitPlan(
                refusal: nil, intervalSeconds: 120
            ) == .noWait
        )

        let clock = Clock()
        let report = await FinishingCoolLoop.sliceWait(
            plan: .noWait,
            sliceSeconds: 20,
            now: { clock.seconds },
            sleep: { _ in
                Issue.record("a phone that admits must not be slept on")
                return true
            },
            admits: { true }
        )
        #expect(report.end == .admitted)
        #expect(report.waitedSeconds == 0)
        #expect(clock.seconds == 0)
    }

    /// THE 0819 BRANCH SURVIVES THE REPAIR. A cancelled task's sleep returns
    /// instantly, and a wait that did not happen may not be priced as one —
    /// the lie that made a torn-down pass look like a cooling phone.
    @Test
    func aCancelledSliceIsNotPricedAsCooling() async {
        let clock = Clock()
        var slept = 0

        let report = await FinishingCoolLoop.sliceWait(
            plan: .sleepInSlices(seconds: 120),
            sliceSeconds: 20,
            now: { clock.seconds },
            sleep: { seconds in
                slept += 1
                // The first slice lands; the pass is torn down inside the
                // second, whose sleep returns instantly.
                guard slept < 2 else { return false }
                clock.advance(seconds)
                return true
            },
            admits: { false }
        )

        #expect(report.end == .cancelled)
        #expect(report.waitedSeconds == 20)
    }

    /// AND THE TWO REFUSALS KEEP THEIR CODES. The trace writes the raw value.
    @Test
    func everyRefusalKeepsItsCode() {
        #expect(DescribeRefusal.thermal.rawValue == 0)
        #expect(DescribeRefusal.memory.rawValue == 1)
        #expect(DescribeRefusal.allCases.count == 2)
        // The reading itself: heat outranks memory, and a phone with neither
        // problem refuses nothing.
        #expect(
            DescribeAdmission.refusal(
                thermal: .serious, availableMemoryBytes: nil
            ) == .thermal
        )
        #expect(
            DescribeAdmission.refusal(
                thermal: .nominal, availableMemoryBytes: 1
            ) == .memory
        )
        #expect(
            DescribeAdmission.refusal(
                thermal: .nominal, availableMemoryBytes: nil
            ) == nil
        )
    }
}
