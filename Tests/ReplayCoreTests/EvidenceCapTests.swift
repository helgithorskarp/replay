import Foundation
import Testing
@testable import ReplayCore

/// THE FEED CAP IS A DENSITY, NOT A RATIO. The old cap scaled with
/// scored/library, so a 13.6k roll grew one post per ~34 scored assets while
/// the 4.4k roll grew one per ~11 — he scrolled to the bottom of his full-roll
/// feed and sat on a spinner (device trace: queue == cap to the digit at every
/// stop). The cap's real job — a partial-evidence assembly must not fill the
/// whole feed with retellings that lock before late must clusters arrive —
/// survives as the same density the 4.4k roll was measured to have. Roll size
/// may never appear in the formula.
struct EvidenceCapTests {
    private let configuration = TuningConfiguration.default

    /// A complete pass keeps the full cap, bit-identical to before.
    @Test
    func aCompletePassKeepsTheFullCap() {
        #expect(
            RankingPolicy.evidenceCap(
                scoredSignals: 700,
                evidenceComplete: true,
                configuration: configuration
            ) == configuration.maximumFeedPosts
        )
    }

    /// His full-roll trace, scored 1362: the old ratio pinned the queue at 40.
    /// The density law gives the same evidence the same posts it earns on any
    /// roll — ceil(1362/11) = 124.
    @Test
    func aBigRollIsNotThrottledByItsOwnSize() {
        let cap = RankingPolicy.evidenceCap(
            scoredSignals: 1362,
            evidenceComplete: false,
            configuration: configuration
        )
        #expect(cap >= 100, "scored 1362 earned only \(cap) posts")
    }

    /// The density must reproduce the measured-good 4.4k behaviour: at 60%
    /// scored (2661 of 4435) the old formula allowed 240; the density law
    /// must land within a few posts of that.
    @Test
    func theSmallRollBehaviourIsPreserved() {
        let cap = RankingPolicy.evidenceCap(
            scoredSignals: 2661,
            evidenceComplete: false,
            configuration: configuration
        )
        #expect((235...250).contains(cap), "4.4k density drifted: \(cap)")
    }

    /// Thin evidence keeps the reveal floor.
    @Test
    func thinEvidenceKeepsTheRevealFloor() {
        #expect(
            RankingPolicy.evidenceCap(
                scoredSignals: 50,
                evidenceComplete: false,
                configuration: configuration
            ) == configuration.streamingRevealMinimumPosts
        )
    }

    /// A partial pass never exceeds the feed maximum, however much evidence.
    @Test
    func thePartialCapNeverExceedsTheFeedMaximum() {
        #expect(
            RankingPolicy.evidenceCap(
                scoredSignals: 10_000,
                evidenceComplete: false,
                configuration: configuration
            ) == configuration.maximumFeedPosts
        )
    }
}
