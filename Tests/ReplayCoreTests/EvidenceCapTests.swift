import Foundation
import Testing
@testable import ReplayCore

/// The cap on a partial pass is a density, not a ratio. It stops an assembly on partial
/// evidence filling the feed with retellings that lock before late clusters arrive, and
/// library size may not appear in the formula.
struct EvidenceCapTests {
    private let configuration = TuningConfiguration.default

    /// A complete pass keeps the full cap.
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

    /// 1,362 scored assets earn ceil(1362/11) = 124 posts on any library.
    @Test
    func aBigRollIsNotThrottledByItsOwnSize() {
        let cap = RankingPolicy.evidenceCap(
            scoredSignals: 1362,
            evidenceComplete: false,
            configuration: configuration
        )
        #expect(cap >= 100, "scored 1362 earned only \(cap) posts")
    }

    /// At 60% scored (2661 of 4435) the law lands near 240 posts.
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
                scoredSignals: 100_000,
                evidenceComplete: false,
                configuration: configuration
            ) == configuration.maximumFeedPosts
        )
    }
}
