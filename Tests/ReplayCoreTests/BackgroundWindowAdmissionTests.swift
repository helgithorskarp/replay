import Foundation
import Testing

@testable import ReplayCore

/// THE OVERNIGHT PASS, ON THE PHONE THAT NEEDS IT.
///
/// Two independent reasons a granted window achieved nothing, both of them
/// rules that were right when they were written and wrong after the first-pass
/// hold shipped: a window refused outright, and a window that ran and then
/// told the schedule to stay away for a day.
@Suite("Background window admission")
struct BackgroundWindowAdmissionTests {

    // The owner's interrupted roll: 5,040 assets, 1,768 scored, never once
    // finished, reveal held shut for the whole of every first pass.
    static let interruptedScored = 1_768
    static let interruptedAssets = 5_040

    static var interruptedTarget: Int {
        StreamingRevealPolicy.revealEligibilityTarget(
            plannedAssetCount: interruptedAssets,
            calibrationPlannedCount: 0,
            configuration: TuningConfiguration()
        )
    }

    @Test("a completed index is admitted, as it always was")
    func completedIsAdmitted() {
        #expect(BackgroundPassPolicy.admitsWindow(
            firstPassComplete: true,
            revealIsOpen: false,
            scoredAssetCount: 0,
            revealEligibilityTarget: 1_200
        ))
    }

    @Test("an open feed is admitted, as it was before the hold")
    func openRevealIsAdmitted() {
        #expect(BackgroundPassPolicy.admitsWindow(
            firstPassComplete: false,
            revealIsOpen: true,
            scoredAssetCount: 10,
            revealEligibilityTarget: 1_200
        ))
    }

    @Test("an interrupted first pass with real progress gets its window")
    func interruptedFirstPassIsAdmitted() {
        // The state the hold produces on every large roll: never completed,
        // never opened, and thousands of assets already scored. Before this
        // clause it was refused for ever.
        #expect(BackgroundPassPolicy.admitsWindow(
            firstPassComplete: false,
            revealIsOpen: false,
            scoredAssetCount: Self.interruptedScored,
            revealEligibilityTarget: Self.interruptedTarget
        ))
    }

    @Test("a cold start still belongs in front of the user")
    func coldStartIsRefused() {
        #expect(!BackgroundPassPolicy.admitsWindow(
            firstPassComplete: false,
            revealIsOpen: false,
            scoredAssetCount: 12,
            revealEligibilityTarget: Self.interruptedTarget
        ))
        // And a process that has never held a library refuses by arithmetic
        // rather than by a special case.
        #expect(!BackgroundPassPolicy.admitsWindow(
            firstPassComplete: false,
            revealIsOpen: false,
            scoredAssetCount: 0,
            revealEligibilityTarget: 0
        ))
    }

    // MARK: - the stall brake

    @Test("a thermal stop is not evidence about the library")
    func thermalDoesNotBrake() {
        #expect(BackgroundPassPolicy.sweepProgressVerdict(
            outcome: .thermal, described: 0
        ) == nil)
        #expect(BackgroundPassPolicy.sweepProgressVerdict(
            outcome: .expired, described: 0
        ) == nil)
        #expect(BackgroundPassPolicy.sweepProgressVerdict(
            outcome: .cancelled, described: 0
        ) == nil)
    }

    @Test("a full lap that changed nothing still buys the next attempt a day")
    func stalledStillBrakes() {
        #expect(BackgroundPassPolicy.sweepProgressVerdict(
            outcome: .stalled, described: 0
        ) == false)
        #expect(BackgroundPassPolicy.sweepProgressVerdict(
            outcome: .completed, described: 0
        ) == false)
    }

    @Test("a window that described anything releases the brake, however it ended")
    func bloomingReleasesTheBrake() {
        #expect(BackgroundPassPolicy.sweepProgressVerdict(
            outcome: .completed, described: 3
        ) == true)
        #expect(BackgroundPassPolicy.sweepProgressVerdict(
            outcome: .thermal, described: 1
        ) == true)
    }

    @Test("a hot night no longer costs the next day")
    func thermalNightKeepsTheSchedule() {
        var state = BackgroundPassPolicy.WorkState(
            undescribedPostCount: 400,
            describerIsAvailable: true,
            firstPassComplete: true
        )
        // A window ends on thermal having written nothing. Under the shipped
        // conflation this wrote `false` and the next request dropped to the
        // 24-hour floor.
        if let verdict = BackgroundPassPolicy.sweepProgressVerdict(
            outcome: .thermal, described: 0
        ) {
            state.sweepMadeProgressLastWindow = verdict
        }
        let request = BackgroundPassPolicy.request(for: state)
        #expect(request.reason == .captionBloom)
        #expect(request.earliestBeginDelay == BackgroundPassPolicy.outstandingDelay)
    }
}
