import Foundation
import Testing
@testable import ReplayCore

/// The launch position, which had no rule and therefore no test: the feed
/// resumed unconditionally and his complaint was the consequence.
@Suite
struct FeedOpenPolicyTests {
    private let configuration = TuningConfiguration.default
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func opening(
        resume: String? = "post-7",
        inQueue: Bool = true,
        awaySeconds: TimeInterval?,
        opensAtTheTop: Bool = true
    ) -> FeedOpenPolicy.Opening {
        FeedOpenPolicy.opening(
            resumePostID: resume,
            resumePostIsInQueue: inQueue,
            lastActiveAt: awaySeconds.map { now.addingTimeInterval(-$0) },
            now: now,
            opensAtTheTop: opensAtTheTop,
            configuration: configuration
        )
    }

    @Test
    func aColdLaunchAfterTheNightOpensAtTheTop() {
        #expect(opening(awaySeconds: 9 * 60 * 60) == .top)
    }

    @Test
    func aGlanceAwayResumesWhereTheReaderLeft() {
        #expect(
            opening(awaySeconds: 4 * 60) == .resume(postID: "post-7")
        )
    }

    /// The boundary is the knob, not a hand-written number anywhere else.
    @Test
    func theWindowIsTheOnlyClock() {
        let window = configuration.feedResumeWindow
        #expect(opening(awaySeconds: window - 1).isResume)
        #expect(opening(awaySeconds: window + 1) == .top)
    }

    /// A resume target that did not survive the rebuild is not a position.
    @Test
    func aRetiredPostCannotBeResumedTo() {
        #expect(opening(inQueue: false, awaySeconds: 60) == .top)
        #expect(opening(resume: nil, awaySeconds: 60) == .top)
        #expect(opening(resume: "", awaySeconds: 60) == .top)
    }

    /// No stamp is a first launch, or an install whose defaults were wiped.
    @Test
    func anUnknownLastActivationOpensAtTheTop() {
        #expect(opening(awaySeconds: nil) == .top)
    }

    /// A clock that moved backwards is not evidence of a live session.
    @Test
    func aStampFromTheFutureOpensAtTheTop() {
        #expect(opening(awaySeconds: -60) == .top)
    }

    /// `REPLAY_DISABLE=feed.opensAtTheTop` — the behaviour every build before
    /// this one had, kept whole for the ablation.
    @Test
    func theSwitchRestoresResumeAlways() {
        #expect(
            opening(awaySeconds: 9 * 60 * 60, opensAtTheTop: false)
                == .resume(postID: "post-7")
        )
        #expect(
            opening(awaySeconds: nil, opensAtTheTop: false)
                == .resume(postID: "post-7")
        )
        // Even disabled, a post that has left the feed is not a destination.
        #expect(
            opening(inQueue: false, awaySeconds: nil, opensAtTheTop: false)
                == .top
        )
    }
}

/// The other half of "where did my feed go": the epoch retirement, which
/// empties the whole retained queue and, until the App could see it coming,
/// did so without a word in any trace.
@Suite
struct QueueRetirementSignalTests {
    @Test
    func aFeedStateAtTheCurrentEpochIsNotRetired() {
        var state = FeedState()
        state.rulesEpoch = PipelineRules.epoch
        #expect(!PipelineRules.retiresQueue(state))
    }

    @Test
    func aFeedStateFromAnEarlierEpochIsRetired() {
        var state = FeedState()
        state.rulesEpoch = PipelineRules.epoch - 1
        #expect(PipelineRules.retiresQueue(state))
    }

    /// A queue persisted before the epoch was recorded reads as epoch zero,
    /// which is the case the whole mechanism was built for.
    @Test
    func anUnstampedFeedStateIsRetired() {
        let state = FeedState()
        #expect(state.rulesEpoch == nil)
        #expect(PipelineRules.retiresQueue(state) == (PipelineRules.epoch != 0))
    }
}
