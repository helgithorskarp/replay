import Foundation
import Testing

@testable import ReplayCore

/// The overnight pass. A phone never reports these failures: a schedule that postpones
/// itself for ever, remaining work that reads as settled, and a window spent
/// re-deriving a finished feed.
@Suite("Background pass policy")
struct BackgroundPassPolicyTests {

    // MARK: - fixtures

    /// A large library interrupted part-way through its first scan.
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

    /// `scheduleNextPass()` runs on every transition to `.active`. If each replaced the
    /// pending request with one dated from that moment, someone who opens the app daily
    /// would never reach the floor. Here the app is opened hourly for a day.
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

    /// The one direction replacement is allowed: the state got more urgent.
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

    /// A pending request with a stricter network requirement than needed is replaced too.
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
