import Foundation
import Testing

@testable import ReplayCore

/// THE OVERNIGHT PASS, ON THE PHONE THAT NEEDS IT.
///
/// The first-pass hold keeps the reveal shut until a pass completes, so a rule
/// that admits a window only once a feed has been shown refuses every window on
/// the large rolls that cannot finish in one sitting. An interrupted pass with
/// real progress has to be let in.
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
}
