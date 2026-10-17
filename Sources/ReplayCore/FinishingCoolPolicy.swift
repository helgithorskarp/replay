import Foundation

/// COOL, THEN WRITE — the finishing stage's right to WAIT for the phone.
///
/// ## The measured failure this exists for (device trace, 2026-08-16)
///
/// The finishing stage — the bounded extra loading the owner asked for by
/// name, where the paywall will sit — started at the hottest moment of the
/// whole first open: immediately after a ~35-minute scoring pass, with the
/// phone at thermal `serious`. `SceneDescriber.admitsInferenceNow()` refuses
/// at `serious`, so every describe the stage attempted was refused before it
/// reached the model. The stage walked all 24 opening posts in about ONE
/// SECOND, wrote nothing, reported `finishing.done` with 24 posts visited,
/// and handed the reader a storefront of template words. The afterglow — the
/// one recovery aimed at exactly this — asked the same question at arm time,
/// got the same answer, and never asked again. The phone reached thermal
/// `nominal` about TWELVE MINUTES AFTER the app had finished and opened.
///
/// Every part of that is a mechanism doing what it was told. The bug is what
/// nothing was told: that a refusal is a *later*, not a *no*. Post-completion
/// the background sweep manages roughly half a describe per minute and stops
/// the moment the app leaves the foreground, so words not won inside the
/// finishing stage are, in practice, not won at all.
///
/// ## The trade this encodes
///
/// The owner's doctrine, verbatim: "we can not show a bad initial feed... he
/// will trade loading time for opening quality." So the finishing stage may
/// spend wall-clock waiting for a phone that is currently refusing — bounded
/// by `finishingCoolCeilingSeconds`, asked again every
/// `finishingCoolRearmSeconds`, and counted separately from the describe
/// budget so the two bounds cannot hide inside each other.
///
/// ## What SUCCESS means here
///
/// Posts visited is not success; the 0816 trace visited twenty-four of them.
/// Success WAS `storefrontWrittenCount >= openingWrittenTarget` — the opening
/// reads MODEL words. That predicate died with the words themselves on
/// 2026-08-21; see the note where it used to live. What survives is the
/// cooling: a refusal is a LATER and not a NO, and the stage may still wait
/// out a hot phone for the evidence the assembly stands on.
///
/// ## The SECOND measured failure (device trace, 2026-08-19)
///
/// The waiting this file bought turned out to have a way of costing nothing
/// AND lying about it. On the owner's live run the pass watchdog mistook a
/// long silent rebuild for a hang, cancelled the pass task, and relaunched.
/// The old pass was seven seconds from finishing and ran to completion
/// anyway — cancellation is cooperative, and it was checked almost nowhere —
/// so the finishing stage below executed on an ALREADY-CANCELLED task.
///
/// On a cancelled task `Task.sleep` does not sleep; it throws immediately.
/// The App's cool seam spelled that `try? await Task.sleep(...)`, so the
/// throw was swallowed, every wait returned in microseconds, and the loop
/// read a corpse as a phone that had cooled and refused again. It burned all
/// seven re-arm attempts inside ONE MILLISECOND — the trace carries seven
/// `finishing.rearm` marks at the same timestamp with `coolSeconds:0` — for
/// both phases, and then reported `stop:cooledOut`: the exact words for
/// "waited fifteen minutes and the phone never came back", written by a stage
/// that waited for nothing at all. Zero of twelve opening captions were
/// written, and the trace said the ceiling was to blame.
///
/// The loop could not tell the difference because nothing ever told it it had
/// been cancelled. So cancellation is now a fact the loop is GIVEN, on the
/// same terms as the clock and the admission oracle: `isCancelled` is
/// injected, asked at every seam where the loop is about to spend something
/// (before a lap, after a lap, and the instant a wait returns), and answered
/// with its own stop cause. `stop:cancelled` and `stop:cooledOut` are
/// different diagnoses with different fixes, and a trace that cannot tell
/// them apart sends the next night's work to the wrong place.
///
/// Cooling is not ablatable on its own any more: it is the describe queue's
/// ONE wait primitive (`DescribeQueueEngine`), and the queue without its wait
/// is the 0816 stage that walked twenty-four posts in a second and wrote
/// nothing. The `reveal.finishingCoolThenWrite` switch retired with the
/// schedulers it modified; `FinishingCoolLoop.run(enabled: false)` remains
/// the tested one-lap shape for callers that need it.
public enum FinishingCoolPolicy {

    /// How long the stage waits before asking the phone again.
    ///
    /// THE one re-arm curve. Three ladders used to exist — this one, the
    /// reader-ahead window's hard-coded 120 s × 4, and the afterglow's copy of
    /// this one — and they could disagree. Two minutes because a `serious`
    /// thermal state typically outlives a paused inference by less than that,
    /// and asking more often turns a cooling phone into a phone being polled
    /// by the app that is trying to let it cool.
    public static func rearmIntervalSeconds(
        configuration: TuningConfiguration
    ) -> Double {
        max(1, configuration.finishingCoolRearmSeconds)
    }

    /// The most wall-clock the stage may EVER spend waiting for admission,
    /// across every phase of the finishing stage together.
    ///
    /// One shared ceiling rather than one per phase: the reader is sitting in
    /// front of a single loading screen and does not care which of our phases
    /// is waiting. The 0816 phone needed about twelve minutes to reach
    /// `nominal`, so a fifteen-minute ceiling is the honest size of the
    /// promise — and it is the number the worst-case first-open figure is
    /// quoted from.
    public static func coolCeilingSeconds(
        configuration: TuningConfiguration
    ) -> Double {
        max(0, configuration.finishingCoolCeilingSeconds)
    }

    /// How many times the stage may ask, derived rather than named twice: the
    /// ceiling and the interval already say it, and a third knob that could
    /// disagree with them is a bound nobody can compute from a trace.
    public static func rearmAttemptLimit(
        configuration: TuningConfiguration
    ) -> Int {
        let ceiling = coolCeilingSeconds(configuration: configuration)
        guard ceiling > 0 else { return 0 }
        return max(
            0,
            Int(ceiling / rearmIntervalSeconds(configuration: configuration))
        )
    }

    /// WHAT WINNING MEANS NOW, AND WHY THE PREDICATE IS GONE.
    ///
    /// Success used to be `storefrontWrittenCount >= openingWrittenTarget` —
    /// the opening reads MODEL words — and the whole file above is the story
    /// of a stage that could not reach it on a hot phone. On 2026-08-21 the
    /// owner retired the words: a caption is a place and a date, decided at
    /// ranking time, and the storefront reads finished copy before the
    /// finishing stage begins.
    ///
    /// So there is nothing left to WIN, only work to drain. The stage stops
    /// when the queue has nothing left to describe or when the look budget is
    /// spent, which are `.exhausted` and `.budgetSpent` — the two stops the
    /// engine already reported and the two the trace already carried.
    /// `FinishingCoolLoop.run` keeps its injected `isWon`, because the
    /// cancellation and cooling machinery it guards is unchanged and a later
    /// stage may yet have something to win.
}

/// What one lap of finishing work did, in the only four shapes the loop can
/// act on differently.
public enum FinishingLap: Sendable, Hashable {
    /// Work landed and there may be more of it — re-enter if the opening is
    /// still not won.
    case progressed
    /// Admission turned false partway through. The lap stopped where it
    /// stood; the phone, not the work, is what ran out.
    case refused
    /// The lap reached the end of what it could do and nothing changed.
    /// Re-entering would re-walk the same refusals — this is how the loop
    /// declines to spin against a writer that is answering and being
    /// rejected, which is a different failure with a different fix.
    case exhausted
    /// The lap stopped itself on the wall clock.
    case budgetSpent
}

/// Why the loop stopped, in the words the trace uses.
public enum FinishingCoolStop: String, Sendable, Hashable {
    case won
    case exhausted
    case budgetSpent
    case cooledOut
    /// The pass this stage belongs to was torn down underneath it.
    ///
    /// Kept apart from `cooledOut` because they are opposite diagnoses that
    /// used to print the same word. `cooledOut` means the phone was asked for
    /// fifteen minutes and never admitted — a THERMAL story, whose fix lives
    /// in the ceiling and the admission gate. `cancelled` means nobody was
    /// waiting for this stage's answer any more — a LIFECYCLE story, whose fix
    /// lives in whatever cancelled the pass. The 0819 trace reported the first
    /// and meant the second, and cost a night finding that out.
    case cancelled
    case disabled
}

/// WHAT ONE RE-ARM IS ACTUALLY WAITING FOR.
///
/// The 0821 device trace, at thermal NOMINAL: `finishing.rearmed attempt=2
/// waited=120s therm=0`, then attempt 3, the same. Four minutes of a cool
/// phone doing nothing while a reader waited for a feed. The interval is a
/// THERMAL back-off — it exists because heat leaves on its own — and it was
/// being spent on a refusal that had nothing to do with heat.
public enum CoolWaitPlan: Equatable, Sendable {
    /// The phone admits. A wait would be pure theatre.
    case noWait
    /// Heat. Sleep the back-off, in slices, asking at every boundary — the
    /// phone can cool half way through and the reader should have those
    /// seconds back.
    case sleepInSlices(seconds: Double)
    /// Memory. The weights are already back (the queue evicts before it
    /// cools); one slice is the eviction landing, and then the question is
    /// worth asking again. Sleeping longer frees nothing.
    case yieldOneSlice
}

extension FinishingCoolPolicy {

    /// The wait a refusal has actually earned.
    ///
    /// No new number: the thermal branch spends the same `rearmIntervalSeconds`
    /// it always has, and the memory branch spends the caller's existing
    /// heartbeat slice. What changes is that the two refusals stop being the
    /// same wait.
    public static func coolWaitPlan(
        refusal: DescribeRefusal?,
        intervalSeconds: Double
    ) -> CoolWaitPlan {
        switch refusal {
        case .none: .noWait
        case .thermal: .sleepInSlices(seconds: max(0, intervalSeconds))
        case .memory: .yieldOneSlice
        }
    }
}

/// What one sliced wait cost and why it ended.
public struct CoolWaitReport: Equatable, Sendable {
    /// How the wait ended.
    public enum End: String, Sendable, Hashable {
        /// The phone said yes part way through, and the rest was given back.
        case admitted
        /// The whole interval was spent and the phone still refuses.
        case interval
        /// The pass was torn down under the wait.
        case cancelled
    }

    public var waitedSeconds: Double
    public var slices: Int
    public var end: End

    public init(waitedSeconds: Double = 0, slices: Int = 0, end: End = .interval) {
        self.waitedSeconds = waitedSeconds
        self.slices = slices
        self.end = end
    }
}

/// One finishing phase's accounting, for the trace and the tests.
public struct FinishingCoolOutcome: Sendable, Hashable {
    public var laps: Int
    public var rearms: Int
    /// Seconds spent WAITING for admission, including any carried in from an
    /// earlier phase — this is the number the shared ceiling is spent from.
    public var coolSecondsTotal: Double
    /// Seconds spent doing work, excluding every wait. The describe budget is
    /// spent from this, so cooling can never silently eat a phase's work.
    public var workSeconds: Double
    public var stop: FinishingCoolStop

    public init(
        laps: Int = 0,
        rearms: Int = 0,
        coolSecondsTotal: Double = 0,
        workSeconds: Double = 0,
        stop: FinishingCoolStop = .exhausted
    ) {
        self.laps = laps
        self.rearms = rearms
        self.coolSecondsTotal = coolSecondsTotal
        self.workSeconds = workSeconds
        self.stop = stop
    }
}

/// THE FINISHING STAGE'S CONTROL LOOP, with every device dependency injected.
///
/// The loop lives in the package and not in `AppModel` for one reason: the
/// thing that was wrong on 0816 was *sequencing* — refuse, walk anyway,
/// report success — and sequencing is exactly what a device build cannot be
/// asked about twice a night. Here it is driven by a fake clock and a
/// scripted admission oracle, and the App supplies four closures.
///
/// The App keeps everything the loop must not know: what a lap of describing
/// is, what `admitsInferenceNow` reads, how a wait is spelled, and where the
/// trace file lives.
public enum FinishingCoolLoop {

    /// A last-ditch stop, so a lap closure that always answers `.progressed`
    /// against a clock that never moves cannot hang a first open. Nothing in
    /// the App can reach it — a real lap costs seconds and the budget is the
    /// real bound — and a test that trips it has found a bug in the caller.
    public static let lapCeiling = 64

    /// ONE WAIT, ASKING ALL THE WAY THROUGH IT.
    ///
    /// The App's `describeCoolWait` already sliced its sleep — for the
    /// watchdog's sake, so a chosen wait could beat and not look like a hang —
    /// and then threw the slices away: it never asked the phone between them,
    /// so a phone that cooled after twenty seconds was still asleep at a
    /// hundred and twenty. Every slice boundary is a free question, and the
    /// answer is worth minutes of somebody's first open.
    ///
    /// Every dependency is injected for the reason the loop above states: the
    /// defect is a SEQUENCE, and a sequence has to be drivable from a Mac.
    /// `sleep` answers false when the wait was interrupted — a cancelled
    /// task's sleep returns instantly, and pricing that as time cooled is the
    /// 0819 lie this file exists to refuse.
    ///
    /// - Returns: what the wait actually cost, priced from the injected clock
    ///   rather than from the interval it intended to spend.
    public static func sliceWait(
        plan: CoolWaitPlan,
        sliceSeconds: Double,
        isolation: isolated (any Actor)? = #isolation,
        now: () -> Double,
        sleep: (Double) async -> Bool,
        admits: () -> Bool,
        beat: () -> Void = {}
    ) async -> CoolWaitReport {
        let slice = max(0.000_001, sliceSeconds)
        let total: Double = switch plan {
        case .noWait: 0
        case .yieldOneSlice: slice
        case .sleepInSlices(let seconds): seconds
        }
        let began = now()
        var report = CoolWaitReport()
        guard total > 0 else {
            report.end = .admitted
            return report
        }
        var remaining = total
        while remaining > 0 {
            let step = min(remaining, slice)
            guard await sleep(step) else {
                report.waitedSeconds = max(0, now() - began)
                report.end = .cancelled
                return report
            }
            remaining -= step
            report.slices += 1
            // A wait the pass CHOSE is not a hang.
            beat()
            // THE FREE QUESTION. Asked after every slice including the last,
            // so the report can say whether the phone came back at all.
            if admits() {
                report.waitedSeconds = max(0, now() - began)
                report.end = .admitted
                return report
            }
        }
        report.waitedSeconds = max(0, now() - began)
        report.end = .interval
        return report
    }

    /// Runs one finishing phase to a decision.
    ///
    /// - Parameters:
    ///   - enabled: `FinishingCoolPolicy.isEnabled()` at the call site. When
    ///     false this performs EXACTLY ONE lap and returns — the shipped
    ///     behaviour, kept as one branch rather than a second copy of the
    ///     stage.
    ///   - budgetSeconds: the phase's own work budget. Waiting is not spent
    ///     from it.
    ///   - coolAlreadySpentSeconds: cooling spent by earlier phases of the
    ///     same finishing stage. The ceiling is shared, so it is carried.
    ///   - now: monotonic seconds. Injected so a test owns time.
    ///   - isCancelled: whether the pass this stage belongs to still exists.
    ///     `Task.isCancelled` in the App, a scripted oracle in the tests —
    ///     injected rather than read directly for the same reason the clock
    ///     is: the 0819 failure was a SEQUENCE (cancel, wait for nothing,
    ///     re-arm, call it cooling), and a sequence has to be reproducible on
    ///     a desk. Defaulted, so every existing call site keeps the behaviour
    ///     it was written against.
    ///   - admits: the admission seam —
    ///     `SceneDescriber.admitsInferenceNow()` in the App.
    ///   - isWon: `storefrontWrittenCount >= target`, re-asked between laps
    ///     because the lap is what changes it.
    ///   - lap: one pass of the phase's work.
    ///   - cool: waits one rearm interval and marks the trace. Given the
    ///     attempt number, one-based.
    public static func run(
        enabled: Bool,
        budgetSeconds: Double,
        coolAlreadySpentSeconds: Double = 0,
        configuration: TuningConfiguration,
        isolation: isolated (any Actor)? = #isolation,
        now: () -> Double,
        isCancelled: () -> Bool = { Task.isCancelled },
        admits: () -> Bool,
        isWon: () -> Bool,
        lap: () async -> FinishingLap,
        cool: (Int) async -> Void
    ) async -> FinishingCoolOutcome {
        var outcome = FinishingCoolOutcome(
            coolSecondsTotal: max(0, coolAlreadySpentSeconds)
        )
        guard enabled else {
            // The shipped stage: one walk, no questions asked of the phone,
            // no second look. Whatever it wrote is what the reader gets.
            outcome.laps = 1
            let startedAt = now()
            _ = await lap()
            outcome.workSeconds = max(0, now() - startedAt)
            outcome.stop = .disabled
            return outcome
        }
        let ceiling = FinishingCoolPolicy.coolCeilingSeconds(
            configuration: configuration
        )
        let attemptLimit = FinishingCoolPolicy.rearmAttemptLimit(
            configuration: configuration
        )
        let startedAt = now()
        var coolSpentHere = 0.0
        while true {
            // NOBODY IS WAITING FOR THIS ANSWER — asked FIRST, before the
            // stage can spend a re-arm, a describe or a minute of the
            // reader's evening on it.
            //
            // This is the seam the 0819 run went through: the watchdog had
            // already cancelled the pass by the time the finishing stage
            // began, so the loop's very first question should have been the
            // last one it asked. Instead it asked the phone, was refused,
            // and spent the whole re-arm allowance on waits that returned
            // instantly.
            if isCancelled() {
                outcome.stop = .cancelled
                break
            }
            if isWon() {
                outcome.stop = .won
                break
            }
            outcome.workSeconds = max(0, now() - startedAt - coolSpentHere)
            if outcome.workSeconds >= max(0, budgetSeconds) {
                outcome.stop = .budgetSpent
                break
            }
            if outcome.laps >= lapCeiling {
                outcome.stop = .exhausted
                break
            }
            // ADMISSION BEFORE THE WORK, NOT INSIDE IT. `ModelResidency`
            // evicts before it checks headroom, so a load asked for on a
            // phone that will refuse it also drops the weights that were
            // already resident — asking here is what keeps a refusal from
            // costing more than the work it declined.
            if !admits() {
                guard outcome.coolSecondsTotal < ceiling,
                      outcome.rearms < attemptLimit
                else {
                    outcome.stop = .cooledOut
                    break
                }
                outcome.rearms += 1
                let before = now()
                await cool(outcome.rearms)
                // A WAIT THAT DID NOT HAPPEN IS NOT A WAIT.
                //
                // `Task.sleep` on a cancelled task returns instantly by
                // throwing, so a cool that costs nothing is the loudest
                // signal there is that the pass is gone. Asked here rather
                // than only at the top of the loop so the accounting stops at
                // the attempt that was actually interrupted: ONE re-arm spent
                // and honestly marked, not the whole allowance burned against
                // a phone nobody is waiting on. The seconds are deliberately
                // not added — `coolSecondsTotal` is the number the ceiling is
                // spent from, and a wait that did not occur may not spend it.
                if isCancelled() {
                    outcome.stop = .cancelled
                    break
                }
                let waited = max(0, now() - before)
                coolSpentHere += waited
                outcome.coolSecondsTotal += waited
                continue
            }
            outcome.laps += 1
            let result = await lap()
            // The lap's own cancellation check answers `.exhausted`, which
            // means "there is no more work here" — true of a torn-down pass
            // only in the sense that a corpse has no appetite. Re-asked here
            // so the phase reports WHY it has nothing left to do.
            if isCancelled() {
                outcome.stop = .cancelled
                break
            }
            outcome.workSeconds = max(0, now() - startedAt - coolSpentHere)
            switch result {
            case .progressed, .refused:
                // `.refused` goes back to the top so the SAME cooling
                // machinery handles it — a refusal mid-walk is not a
                // different event from a refusal before one.
                continue
            case .exhausted:
                outcome.stop = isWon() ? .won : .exhausted
                return outcome
            case .budgetSpent:
                outcome.stop = .budgetSpent
                return outcome
            }
        }
        return outcome
    }
}
