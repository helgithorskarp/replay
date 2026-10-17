import Foundation
import Testing

@testable import ReplayCore

/// The overnight pass, tested where a device cannot be asked.
///
/// Every failure in this suite is one that has actually shipped on the owner's
/// phone, or one the 0814 evidence says is shipping right now: a schedule that
/// postponed itself for ever, a window spent re-deriving a finished feed, a
/// bloom that no schedule ever asked for, and an expiry that took the night's
/// work with it.
@Suite("Background pass policy")
struct BackgroundPassPolicyTests {

    // MARK: - fixtures

    /// The state his phone was in on the evening of 0814: the pass had never
    /// completed, 190 posts existed, none of them had been looked at.
    private static var midFirstPass: BackgroundPassPolicy.WorkState {
        BackgroundPassPolicy.WorkState(
            unscoredAssetCount: 3_500,
            undescribedPostCount: 190,
            describerIsAvailable: true,
            firstPassComplete: false
        )
    }

    /// The state the fix is trying to reach: everything scored, nothing
    /// bloomed. This is the night that has to work.
    private static var scoredButBlind: BackgroundPassPolicy.WorkState {
        BackgroundPassPolicy.WorkState(
            unscoredAssetCount: 0,
            undescribedPostCount: 190,
            describerIsAvailable: true,
            firstPassComplete: true
        )
    }

    private static var settled: BackgroundPassPolicy.WorkState {
        BackgroundPassPolicy.WorkState(
            unscoredAssetCount: 0,
            undescribedPostCount: 0,
            describerIsAvailable: true,
            firstPassComplete: true
        )
    }

    // MARK: - what a window is for

    @Test("A fully scored, wholly unbloomed library gives its window to the sweep")
    func scoredLibraryGivesWholeWindowToSweep() {
        #expect(BackgroundPassPolicy.work(for: Self.scoredButBlind) == .sweep)
    }

    @Test("Mid first pass, scoring goes first and the bloom takes what is left")
    func midFirstPassScoresThenSweeps() {
        #expect(BackgroundPassPolicy.work(for: Self.midFirstPass) == .scoringThenSweep)
    }

    @Test("No describer means no sweep, however many posts are blind")
    func noDescriberMeansNoSweep() {
        var state = Self.scoredButBlind
        state.describerIsAvailable = false
        #expect(BackgroundPassPolicy.work(for: state) == .none)
        state.unscoredAssetCount = 40
        #expect(BackgroundPassPolicy.work(for: state) == .scoring)
    }

    @Test("A settled library asks for nothing")
    func settledLibraryHasNoWork() {
        #expect(BackgroundPassPolicy.work(for: Self.settled) == .none)
    }

    @Test("Parked library changes are scoring work")
    func deferredLibraryChangeIsScoringWork() {
        var state = Self.settled
        state.hasDeferredLibraryChange = true
        #expect(BackgroundPassPolicy.work(for: state) == .scoring)
    }

    // MARK: - the schedule ladder

    @Test("An unfinished first pass asks for minutes, not a day")
    func firstPassAsksForMinutes() {
        let request = BackgroundPassPolicy.request(for: Self.midFirstPass)
        #expect(request.reason == .firstPassUnfinished)
        #expect(request.earliestBeginDelay == BackgroundPassPolicy.unfinishedDelay)
        #expect(request.requiresExternalPower)
        #expect(!request.requiresNetworkConnectivity)
    }

    /// THE 0814 DEFECT, STATED. A phone that has scored its whole roll and
    /// bloomed none of it used to be indistinguishable from a settled one, so
    /// it was told to look again tomorrow. Three feeds, zero model captions.
    @Test("A blind-but-scored library is not settled")
    func blindLibraryIsNotSettled() {
        let request = BackgroundPassPolicy.request(for: Self.scoredButBlind)
        #expect(request.reason == .captionBloom)
        #expect(request.earliestBeginDelay == BackgroundPassPolicy.outstandingDelay)
        #expect(request.earliestBeginDelay < BackgroundPassPolicy.settledDelay)
    }

    @Test("A settled library is content to wait a day")
    func settledLibraryWaitsADay() {
        let request = BackgroundPassPolicy.request(for: Self.settled)
        #expect(request.reason == .settled)
        #expect(request.earliestBeginDelay == BackgroundPassPolicy.settledDelay)
    }

    @Test("The deferred queue is the only thing that asks for the network")
    func onlyDeferredFetchAsksForNetwork() {
        var state = Self.settled
        state.hasDeferredFetchWork = true
        let request = BackgroundPassPolicy.request(for: state)
        #expect(request.reason == .deferredFetch)
        #expect(request.requiresNetworkConnectivity)
        #expect(!BackgroundPassPolicy.request(for: Self.scoredButBlind)
            .requiresNetworkConnectivity)
        #expect(!BackgroundPassPolicy.request(for: Self.settled)
            .requiresNetworkConnectivity)
    }

    /// A post whose hero cannot be described stays unbloomed for ever. Without
    /// the brake this state asks the system for a charger window every two
    /// hours, achieves nothing in each, and spends the app's whole background
    /// budget proving it.
    @Test("A sweep that bloomed nothing last night buys the next attempt a day")
    func stalledSweepBacksOff() {
        var state = Self.scoredButBlind
        state.sweepMadeProgressLastWindow = false
        let request = BackgroundPassPolicy.request(for: state)
        #expect(request.reason == .sweepStalled)
        #expect(request.earliestBeginDelay == BackgroundPassPolicy.settledDelay)
    }

    @Test("A stalled sweep never holds back real scoring work")
    func stallBrakeDoesNotDelayScoring() {
        var state = Self.scoredButBlind
        state.sweepMadeProgressLastWindow = false
        state.unscoredAssetCount = 900
        let request = BackgroundPassPolicy.request(for: state)
        #expect(request.reason == .scoringIncomplete)
        #expect(request.earliestBeginDelay == BackgroundPassPolicy.outstandingDelay)
    }

    // MARK: - the postponement invariant

    /// THE BUG THAT MADE THE WHOLE FEATURE DEAD CODE. `scheduleNextPass()`
    /// runs on every transition to `.active`. If each of those replaced the
    /// pending request with a fresh one dated from that moment, a user who
    /// opens Replay once a day never reaches the floor — which is precisely
    /// what shipped, and it looked fine because the plist was correct.
    ///
    /// Simulated here: the request is submitted, then the app is opened once
    /// an hour for a day. The pending request must survive every one of them.
    @Test("Opening the app cannot postpone an outstanding request")
    func openingTheAppNeverPostpones() {
        let state = Self.settled
        let wanted = BackgroundPassPolicy.request(for: state)
        var pendingBeginsIn = wanted.earliestBeginDelay
        for _ in 0..<24 {
            pendingBeginsIn -= 60 * 60
            let stillWanted = BackgroundPassPolicy.request(for: state)
            #expect(
                BackgroundPassPolicy.pendingIsAdequate(
                    pendingBeginsIn: pendingBeginsIn,
                    pendingRequiresNetwork: wanted.requiresNetworkConnectivity,
                    wanted: stillWanted
                ),
                "a pending request \(pendingBeginsIn)s out was replaced"
            )
        }
        #expect(pendingBeginsIn <= 0)
    }

    /// The one direction replacement is allowed: the state got MORE urgent.
    @Test("A day-out request is replaced when the bloom turns out to be waiting")
    func urgencyReplacesAPendingRequest() {
        let pendingBeginsIn = BackgroundPassPolicy.settledDelay - 60
        let wanted = BackgroundPassPolicy.request(for: Self.scoredButBlind)
        #expect(
            !BackgroundPassPolicy.pendingIsAdequate(
                pendingBeginsIn: pendingBeginsIn,
                pendingRequiresNetwork: false,
                wanted: wanted
            )
        )
    }

    /// Both directions. A pending request that still demands connectivity for
    /// a queue that has since drained is strictly harder for the system to
    /// satisfy than the one we now want, so it has to go too.
    @Test("A mismatched network requirement is replaced either way")
    func networkRequirementMismatchIsReplaced() {
        let needsNetwork = BackgroundPassPolicy.request(
            for: {
                var state = Self.settled
                state.hasDeferredFetchWork = true
                return state
            }()
        )
        #expect(
            !BackgroundPassPolicy.pendingIsAdequate(
                pendingBeginsIn: 60,
                pendingRequiresNetwork: false,
                wanted: needsNetwork
            )
        )
        #expect(
            !BackgroundPassPolicy.pendingIsAdequate(
                pendingBeginsIn: 60,
                pendingRequiresNetwork: true,
                wanted: BackgroundPassPolicy.request(for: Self.settled)
            )
        )
    }

    @Test("An already-eligible request is always adequate")
    func eligibleRequestIsAdequate() {
        #expect(
            BackgroundPassPolicy.pendingIsAdequate(
                pendingBeginsIn: -3_600,
                pendingRequiresNetwork: false,
                wanted: BackgroundPassPolicy.request(for: Self.scoredButBlind)
            )
        )
    }
}

/// Chunking and checkpointing inside one granted window.
@Suite("Background window controller")
struct BackgroundWindowControllerTests {

    @Test("Expiry outranks everything, including work still outstanding")
    func expiryOutranksEverything() {
        var controller = BackgroundWindowController(phase: .sweep)
        let decision = controller.next(
            .init(
                expired: true,
                cancelled: true,
                thermal: .critical,
                remainingItems: 120,
                completedItems: 3
            )
        )
        #expect(decision == .finish(.expired))
    }

    @Test("Cancellation outranks heat and work")
    func cancellationOutranksHeat() {
        var controller = BackgroundWindowController(phase: .sweep)
        let decision = controller.next(
            .init(cancelled: true, thermal: .critical, remainingItems: 10)
        )
        #expect(decision == .finish(.cancelled))
    }

    /// `SceneDescriber.admitsInferenceNow()` already refuses at `.serious`, so
    /// a sweep that keeps walking there is a loop that fetches heroes and
    /// describes nothing. Scoring at `.serious` is merely slow.
    @Test("The sweep yields to heat sooner than scoring does")
    func thermalCeilingDiffersByPhase() {
        var sweep = BackgroundWindowController(phase: .sweep)
        let sweepAtSerious = sweep.next(
            .init(thermal: .serious, remainingItems: 10)
        )
        #expect(sweepAtSerious == .finish(.thermal))

        var scoring = BackgroundWindowController(phase: .scoring)
        let scoringAtSerious = scoring.next(
            .init(thermal: .serious, remainingItems: 10)
        )
        #expect(scoringAtSerious == .proceed)
        let scoringAtCritical = scoring.next(
            .init(thermal: .critical, remainingItems: 10)
        )
        #expect(scoringAtCritical == .finish(.thermal))
    }

    @Test("A fair phone is fine for both")
    func fairIsFineForBoth() {
        var sweep = BackgroundWindowController(phase: .sweep)
        let sweepDecision = sweep.next(.init(thermal: .fair, remainingItems: 10))
        #expect(sweepDecision == .proceed)
        var scoring = BackgroundWindowController(phase: .scoring)
        let scoringDecision = scoring.next(
            .init(thermal: .fair, remainingItems: 10)
        )
        #expect(scoringDecision == .proceed)
    }

    @Test("Nothing left to do finishes the window")
    func nothingLeftFinishes() {
        var controller = BackgroundWindowController(phase: .sweep)
        let decision = controller.next(
            .init(remainingItems: 0, completedItems: 190)
        )
        #expect(decision == .finish(.completed))
    }

    /// A window taken back must lose at most one chunk, never the night.
    @Test("A checkpoint falls due every eight items")
    func checkpointsEveryEightItems() {
        var controller = BackgroundWindowController(phase: .sweep)
        var checkpoints = 0
        for completed in 0..<24 {
            let decision = controller.next(
                .init(
                    elapsedSeconds: Double(completed),
                    remainingItems: 24 - completed,
                    completedItems: completed
                )
            )
            if decision == .checkpointAndProceed { checkpoints += 1 }
        }
        // Items 8 and 16 — the tail of 7 is still owed a checkpoint, and gets
        // one from `.finish`, which always implies one.
        #expect(checkpoints == 2)
    }

    @Test("A slow chunk still checkpoints on the clock")
    func checkpointsOnTheClock() {
        var controller = BackgroundWindowController(phase: .sweep)
        // One item, taking minutes — an iCloud hero coming down over a slow
        // link. Eight-item chunking would never fire.
        let decisions = [10.0, 50, 60, 96].map { seconds in
            controller.next(.init(elapsedSeconds: seconds, remainingItems: 5))
        }
        #expect(decisions == [
            .proceed, .checkpointAndProceed, .proceed, .checkpointAndProceed,
        ])
    }

    @Test("The clock is measured from the last checkpoint, not the window")
    func clockRestartsAtEachCheckpoint() {
        var controller = BackgroundWindowController(phase: .scoring)
        let decisions = [45.0, 46, 89, 90].map { seconds in
            controller.next(.init(elapsedSeconds: seconds, remainingItems: 100))
        }
        #expect(decisions == [
            .checkpointAndProceed, .proceed, .proceed, .checkpointAndProceed,
        ])
    }

    // MARK: - laps

    @Test("A first lap is always worth arming")
    func firstLapIsArmed() {
        var controller = BackgroundWindowController(phase: .sweep)
        let armed = controller.shouldArmAnotherLap(completedItems: 0)
        #expect(armed)
    }

    /// The sweep's worker finishes a lap and exits rather than spinning, so a
    /// window that still has posts left has to arm it again. But a lap that
    /// bloomed nothing means every post left is one nothing can describe right
    /// now, and arming again walks the same queue to the same conclusion.
    @Test("A lap that bloomed nothing ends the window")
    func stalledLapEndsTheWindow() {
        var controller = BackgroundWindowController(phase: .sweep)
        let first = controller.shouldArmAnotherLap(completedItems: 0)
        let second = controller.shouldArmAnotherLap(completedItems: 12)
        let third = controller.shouldArmAnotherLap(completedItems: 12)
        #expect(first)
        #expect(second)
        #expect(!third)
    }

    @Test("Laps are capped even when every one of them makes progress")
    func lapsAreCapped() {
        var controller = BackgroundWindowController(phase: .sweep)
        var armed = 0
        var completed = 0
        while controller.shouldArmAnotherLap(completedItems: completed) {
            armed += 1
            completed += 5
            if armed > 20 { break }
        }
        #expect(armed == 4)
    }
}
