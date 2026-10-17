import Foundation
import Testing
@testable import ReplayCore

/// A feed may be a draft. It may not be a draft forever.
@Suite
struct DeferredDraftPolicyTests {
    private let configuration = TuningConfiguration()
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func days(_ count: Double) -> Date {
        start.addingTimeInterval(count * 24 * 60 * 60)
    }

    @Test
    func theLifetimeDefaultsToAWeek() {
        #expect(configuration.deferredDraftLifetime == 7 * 24 * 60 * 60)
    }

    /// The pass that finds deferred assets starts the clock.
    @Test
    func aCompletedPassWithDeferredAssetsStartsTheClock() {
        let state = DeferredDraftPolicy.advance(
            DeferredDraftPolicy.State(),
            deferredAssetCount: 1_556,
            now: start,
            configuration: configuration
        )
        #expect(state.startedAt == start)
        #expect(state.assetCount == 1_556)
        #expect(
            DeferredDraftPolicy.isLive(
                state, now: start, configuration: configuration
            )
        )
    }

    /// THE USER THIS EXISTS FOR: a metered plan and no charger on Wi-Fi, so
    /// `DeferredFetchGate` never clears a pass and the deferred count never
    /// moves. Without an expiry their feed is provisional for the life of the
    /// install — lookahead 0 forever and a wholesale rebuild past their lock
    /// on every pass, i.e. a different feed every launch.
    @Test
    func aDraftThatNeverProgressesExpires() {
        var state = DeferredDraftPolicy.advance(
            DeferredDraftPolicy.State(),
            deferredAssetCount: 1_556,
            now: start,
            configuration: configuration
        )
        // Six days of passes that change nothing.
        for day in 1...6 {
            state = DeferredDraftPolicy.advance(
                state,
                deferredAssetCount: 1_556,
                now: days(Double(day)),
                configuration: configuration
            )
            #expect(
                DeferredDraftPolicy.isLive(
                    state, now: days(Double(day)), configuration: configuration
                )
            )
        }
        #expect(
            !DeferredDraftPolicy.isLive(
                state, now: days(7.5), configuration: configuration
            )
        )
    }

    /// A heal arriving in instalments is never cut off half done.
    @Test
    func anyFallInTheDeferredCountBuysTheFullWindowAgain() {
        var state = DeferredDraftPolicy.advance(
            DeferredDraftPolicy.State(),
            deferredAssetCount: 1_556,
            now: start,
            configuration: configuration
        )
        state = DeferredDraftPolicy.advance(
            state,
            deferredAssetCount: 900,
            now: days(6),
            configuration: configuration
        )
        #expect(state.startedAt == days(6))
        // Day 8 would have been dead on the original clock.
        #expect(
            DeferredDraftPolicy.isLive(
                state, now: days(8), configuration: configuration
            )
        )
    }

    /// AND EXPIRY IS FINAL. A feed that has already finalized — reveal
    /// retired, lock released, append-only like every settled library — must
    /// not go provisional again, because the next pass would then be free to
    /// rebuild posts the reader has read.
    @Test
    func anExpiredDraftIsNeverRestampedByLateProgress() {
        var state = DeferredDraftPolicy.advance(
            DeferredDraftPolicy.State(),
            deferredAssetCount: 1_556,
            now: start,
            configuration: configuration
        )
        #expect(
            !DeferredDraftPolicy.isLive(
                state, now: days(30), configuration: configuration
            )
        )
        state = DeferredDraftPolicy.advance(
            state,
            deferredAssetCount: 400,
            now: days(30),
            configuration: configuration
        )
        #expect(state.startedAt == start)
        #expect(
            !DeferredDraftPolicy.isLive(
                state, now: days(30), configuration: configuration
            )
        )
    }

    /// An emptied queue clears the draft outright, so an install that healed
    /// late is indistinguishable from one that was never deferred.
    @Test
    func anEmptiedQueueClearsTheDraftEvenAfterExpiry() {
        var state = DeferredDraftPolicy.advance(
            DeferredDraftPolicy.State(),
            deferredAssetCount: 1_556,
            now: start,
            configuration: configuration
        )
        state = DeferredDraftPolicy.advance(
            state,
            deferredAssetCount: 0,
            now: days(90),
            configuration: configuration
        )
        #expect(state == DeferredDraftPolicy.State())
    }

    /// A checkpoint written before the field existed decodes to no stamp, and
    /// must read as a live draft rather than an instantly finalized feed.
    @Test
    func aCheckpointFromBeforeTheFieldExistedIsLive() {
        #expect(
            DeferredDraftPolicy.isLive(
                DeferredDraftPolicy.State(startedAt: nil, assetCount: 1_556),
                now: days(400),
                configuration: configuration
            )
        )
    }
}
