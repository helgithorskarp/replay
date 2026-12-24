import Foundation
import Testing

@testable import ReplayCore

/// The overnight pass, tested where a device cannot be asked.
///
/// The failures here are ones a phone never reports: a schedule that postpones
/// itself for ever, a library with work left that reads as settled, and a
/// window spent re-deriving a finished feed.
@Suite("Background pass policy")
struct BackgroundPassPolicyTests {

    // MARK: - fixtures

    /// A large roll interrupted part-way through its first scan.
    private static var midFirstPass: BackgroundPassPolicy.WorkState {
        BackgroundPassPolicy.WorkState(
            unscoredAssetCount: 3_500,
            firstPassComplete: false
        )
    }

    /// Scanned once, and new photographs have arrived since.
    private static var grown: BackgroundPassPolicy.WorkState {
        BackgroundPassPolicy.WorkState(
            unscoredAssetCount: 40,
            firstPassComplete: true
        )
    }

    private static var settled: BackgroundPassPolicy.WorkState {
        BackgroundPassPolicy.WorkState(
            unscoredAssetCount: 0,
            firstPassComplete: true
        )
    }

    // MARK: - what a window is for

    @Test("A window is for scoring, whether or not the first pass is done")
    func unscoredAssetsAreWork() {
        #expect(BackgroundPassPolicy.work(for: Self.midFirstPass) == .scoring)
        #expect(BackgroundPassPolicy.work(for: Self.grown) == .scoring)
    }

    @Test("A settled library asks for nothing")
    func settledLibraryHasNoWork() {
        #expect(BackgroundPassPolicy.work(for: Self.settled) == .none)
    }

    /// Neither shows up in the unscored count: a parked change has not been
    /// read yet, and an iCloud original was seen and skipped.
    @Test("Parked library changes and iCloud originals are scoring work")
    func deferredWorkIsScoringWork() {
        var changed = Self.settled
        changed.hasDeferredLibraryChange = true
        #expect(BackgroundPassPolicy.work(for: changed) == .scoring)
        var evicted = Self.settled
        evicted.hasDeferredFetchWork = true
        #expect(BackgroundPassPolicy.work(for: evicted) == .scoring)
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

    @Test("A library that has grown is not settled")
    func grownLibraryIsNotSettled() {
        let request = BackgroundPassPolicy.request(for: Self.grown)
        #expect(request.reason == .scoringIncomplete)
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
        #expect(!BackgroundPassPolicy.request(for: Self.grown)
            .requiresNetworkConnectivity)
        #expect(!BackgroundPassPolicy.request(for: Self.settled)
            .requiresNetworkConnectivity)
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
    @Test("A day-out request is replaced when scoring turns out to be waiting")
    func urgencyReplacesAPendingRequest() {
        let pendingBeginsIn = BackgroundPassPolicy.settledDelay - 60
        let wanted = BackgroundPassPolicy.request(for: Self.grown)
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
                wanted: BackgroundPassPolicy.request(for: Self.grown)
            )
        )
    }
}
