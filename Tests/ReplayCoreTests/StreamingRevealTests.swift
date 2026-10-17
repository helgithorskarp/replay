import Foundation
import Testing
@testable import ReplayCore

/// The one invariant StreamingReveal exists to enforce: nothing the reader
/// has looked at ever moves.
///
/// It had no tests at all, and it was false in every configuration the
/// parity research measured. These pin the two mechanisms that broke it and
/// the guarantee the pipeline now owes.
@Suite
struct StreamingRevealTests {
    private func openState(
        locked: [String],
        seenDepth: Int
    ) -> StreamingRevealState {
        var state = StreamingRevealState()
        state.isOpen = true
        state.revealedPostIDs = locked
        state.seenDepth = seenDepth
        return state
    }

    /// The lock only ever grew by appending `assembly[lock.count..<target]`
    /// with a dedup FILTER on the appended slice. A duplicate id in that
    /// window made the lock shorter than the positions it had consumed, and
    /// the next call re-read a position it had already taken — the lock and
    /// the feed drifted apart by one more slot each time.
    @Test
    func lockStopsAtARepeatedIDInsteadOfSilentlyShortening() {
        var configuration = TuningConfiguration()
        configuration.streamingRevealLookahead = 6
        let state = openState(locked: ["a", "b"], seenDepth: 2)
        // The assembly repeats "a" at position 3.
        let advanced = StreamingRevealPolicy.recordSeen(
            state: state,
            depth: 2,
            assembledQueueIDs: ["a", "b", "c", "a", "d", "e"],
            scoredAssetCount: 100,
            plannedAssetCount: 100,
            configuration: configuration
        )
        // The lock is a prefix or it is nothing: it takes c and stops.
        #expect(advanced.revealedPostIDs == ["a", "b", "c"])
        #expect(
            Array(["a", "b", "c", "a", "d", "e"].prefix(
                advanced.revealedPostIDs.count))
                == advanced.revealedPostIDs
        )
    }

    /// The violation counter broke out of its loop at the first disagreement,
    /// so an assembly that shifted a hundred and seventy locked posts by one
    /// reported "1". The pass-level number this produced was 7.
    @Test
    func everyMovedPostIsCounted() {
        let configuration = TuningConfiguration()
        let state = openState(locked: ["a", "b", "c", "d"], seenDepth: 4)
        let advanced = StreamingRevealPolicy.advance(
            state: state,
            // "a" is still there; b, c, d all shifted one to the right.
            assembledQueueIDs: ["a", "x", "b", "c", "d"],
            calibrationComplete: true,
            scoredAssetCount: 100,
            plannedAssetCount: 100,
            configuration: configuration
        )
        #expect(advanced.violationCount == 1)
        #expect(advanced.movedPostCount == 3)
    }

    /// A locked post the assembly no longer carries at all leaves quietly —
    /// that is the one legitimate exit, and it must not be counted as a move.
    @Test
    func aDroppedLockedPostLeavesWithoutAViolation() {
        let configuration = TuningConfiguration()
        let state = openState(locked: ["a", "b", "c"], seenDepth: 3)
        let advanced = StreamingRevealPolicy.advance(
            state: state,
            assembledQueueIDs: ["a", "c", "d"],
            calibrationComplete: true,
            scoredAssetCount: 100,
            plannedAssetCount: 100,
            configuration: configuration
        )
        #expect(advanced.revealedPostIDs.prefix(2) == ["a", "c"])
        #expect(advanced.violationCount == 0)
        #expect(advanced.movedPostCount == 0)
    }

    /// THE MITIGATION THE LOCAL-FIRST INDEX RESTS ON.
    ///
    /// While the library is known incomplete — a third of the roll still in
    /// iCloud, waiting for a Wi-Fi + charger pass — opening the feed must not
    /// freeze twelve posts nobody has looked at. Measured on the owner's roll
    /// (`recon/local-first-price.md` §3), those twelve posts are 32 to 82
    /// swipes deep and in every degraded cell they begin with a five-to-eleven
    /// page run of one recurring subject. Frozen at open, that opening is
    /// permanent for every user; unfrozen, it lasts one session.
    @Test
    func anIncompleteLibraryLocksNothingTheReaderHasNotReached() {
        let configuration = TuningConfiguration()
        #expect(configuration.streamingRevealIncompleteLibraryLookahead == 0)
        var state = StreamingRevealState()
        let assembly = (0..<20).map { "p\($0)" }
        // Two qualifying assemblies open the gate (stabilityRuns = 2).
        for _ in 0..<2 {
            state = StreamingRevealPolicy.advance(
                state: state,
                assembledQueueIDs: assembly,
                calibrationComplete: true,
                scoredAssetCount: 100,
            plannedAssetCount: 100,
                configuration: configuration,
                libraryIsComplete: false
            )
        }
        #expect(state.isOpen)
        // The feed is open and shows its full depth; nothing is frozen.
        #expect(state.revealedPostIDs.isEmpty)

        // The reader reaches post 0. That, and only that, locks.
        state = StreamingRevealPolicy.recordSeen(
            state: state,
            depth: 1,
            assembledQueueIDs: assembly,
            scoredAssetCount: 100,
            plannedAssetCount: 100,
            configuration: configuration,
            libraryIsComplete: false
        )
        #expect(state.revealedPostIDs == ["p0"])

        // A later assembly may rewrite everything past the thumb, and the one
        // post the reader actually saw still comes back first.
        let rebuilt = ["p0"] + (100..<118).map { "q\($0)" }
        let advanced = StreamingRevealPolicy.advance(
            state: state,
            assembledQueueIDs: rebuilt,
            calibrationComplete: true,
            scoredAssetCount: 100,
            plannedAssetCount: 100,
            configuration: configuration,
            libraryIsComplete: false
        )
        #expect(advanced.revealedPostIDs == ["p0"])
        #expect(advanced.violationCount == 0)
    }

    /// The complete-library default is untouched: twelve posts of margin, and
    /// they land the moment the gate opens. This is the behaviour every
    /// shipped feed has had, and the incomplete-library case must not change
    /// it — a fully scored library has to produce the same feed it always did.
    @Test
    func aCompleteLibraryStillLocksItsFullLookaheadAtOpen() {
        let configuration = TuningConfiguration()
        #expect(configuration.streamingRevealLookahead == 12)
        var state = StreamingRevealState()
        let assembly = (0..<20).map { "p\($0)" }
        for _ in 0..<2 {
            state = StreamingRevealPolicy.advance(
                state: state,
                assembledQueueIDs: assembly,
                calibrationComplete: true,
                scoredAssetCount: 100,
            plannedAssetCount: 100,
                configuration: configuration
            )
        }
        #expect(state.isOpen)
        #expect(state.revealedPostIDs.count == 12)
        #expect(state.seenDepth == 0)
    }

    /// A zero margin has to mean zero. The lock target was floored at
    /// `max(1, lookahead)`, which quietly turned "lock nothing" into "freeze
    /// the opening post before anyone has seen it" — the exact post the whole
    /// mitigation is about.
    @Test
    func aZeroLookaheadIsNotSilentlyRaisedToOne() {
        var configuration = TuningConfiguration()
        configuration.streamingRevealIncompleteLibraryLookahead = 0
        #expect(
            StreamingRevealPolicy.lookahead(
                configuration: configuration, libraryIsComplete: false
            ) == 0
        )
        #expect(
            StreamingRevealPolicy.lookahead(
                configuration: configuration, libraryIsComplete: true
            ) == 12
        )
    }

    /// THE DEFECT THE LOOKAHEAD-0 MITIGATION DID NOT CLOSE.
    ///
    /// `FeedView`'s pager activates the visible post on `onAppear`, before a
    /// thumb has moved. That reached `recordSeen(depth: 1)`, and at lookahead
    /// 0 it locked exactly one post — the opener — permanently, because
    /// `seenDepth` never falls. So launching the app on a local-only feed
    /// promised position 0 away to an assembly built without a quarter of the
    /// roll, and the deferred pass that exists to rewrite that opening could
    /// not touch it. Someone who opened the app once and put the phone down
    /// had frozen the worst version of their feed.
    @Test
    func launchingTheAppDoesNotLockTheOpenerWhileTheLibraryIsIncomplete() {
        let configuration = TuningConfiguration()
        let assembly = (0..<20).map { "p\($0)" }
        var state = StreamingRevealState()
        state.isOpen = true

        // The app opens. Nothing has been read.
        let activated = StreamingRevealPolicy.recordActivated(
            state: state,
            depth: 1,
            assembledQueueIDs: assembly,
            scoredAssetCount: 100,
            plannedAssetCount: 100,
            configuration: configuration,
            libraryIsComplete: false
        )
        #expect(activated.revealedPostIDs.isEmpty)
        #expect(activated.seenDepth == 0)

        // The deferred pass is therefore free to rewrite position 0.
        let rebuilt = (100..<120).map { "q\($0)" }
        let rebuiltState = StreamingRevealPolicy.advance(
            state: activated,
            assembledQueueIDs: rebuilt,
            calibrationComplete: true,
            scoredAssetCount: 100,
            plannedAssetCount: 100,
            configuration: configuration,
            libraryIsComplete: false
        )
        #expect(rebuiltState.revealedPostIDs.isEmpty)
        #expect(rebuiltState.violationCount == 0)

        // The reader's FIRST ACTUAL PAGE TURN starts the lock, and it locks
        // the post they turned away from at the same moment — so nothing
        // they have read ever moves.
        let turned = StreamingRevealPolicy.recordSeen(
            state: rebuiltState,
            depth: 2,
            assembledQueueIDs: rebuilt,
            scoredAssetCount: 100,
            plannedAssetCount: 100,
            configuration: configuration,
            libraryIsComplete: false
        )
        #expect(turned.revealedPostIDs == ["q100", "q101"])
    }

    /// Two reruns two minutes apart swapped the post he was READING (0809
    /// device). Once a reader exists — one real page turn — a rebuild's
    /// automatic re-activation of the visible post locks through it, clamped
    /// to one past the turns, so the post under his eyes never moves and
    /// posts nobody has read are never promised away.
    @Test
    func anActivationAfterTheFirstTurnLocksThePostUnderTheReadersEyes() {
        let configuration = TuningConfiguration()
        let assembly = (0..<20).map { "p\($0)" }
        var state = StreamingRevealState()
        state.isOpen = true
        // A real page turn: the reader is two posts in.
        state = StreamingRevealPolicy.recordSeen(
            state: state,
            depth: 2,
            assembledQueueIDs: assembly,
            scoredAssetCount: 100,
            plannedAssetCount: 100,
            configuration: configuration,
            libraryIsComplete: false
        )
        #expect(state.seenDepth == 2)
        // A rebuild reconciles the pager onto the next post: it is under the
        // reader's eyes and must lock, page turn or not.
        let reconciled = StreamingRevealPolicy.recordActivated(
            state: state,
            depth: 3,
            assembledQueueIDs: assembly,
            scoredAssetCount: 100,
            plannedAssetCount: 100,
            configuration: configuration,
            libraryIsComplete: false
        )
        #expect(reconciled.seenDepth == 3)
        #expect(reconciled.revealedPostIDs.count >= 3)
        // A reconciliation that lands the pager DEEPER cannot promise away
        // posts nobody has read: the claim is clamped to one past the turns.
        let jumped = StreamingRevealPolicy.recordActivated(
            state: state,
            depth: 9,
            assembledQueueIDs: assembly,
            scoredAssetCount: 100,
            plannedAssetCount: 100,
            configuration: configuration,
            libraryIsComplete: false
        )
        #expect(jumped.seenDepth == 3)
    }

    /// A settled library is untouched: with a real lookahead margin the
    /// opener is frozen at open anyway, and nothing is going to rewrite the
    /// feed under the reader. `recordActivated` must be `recordSeen` verbatim
    /// there or this becomes a behaviour change for every shipped feed.
    @Test
    func aCompleteLibraryTreatsAnAutomaticActivationAsARead() {
        let configuration = TuningConfiguration()
        let assembly = (0..<20).map { "p\($0)" }
        var state = StreamingRevealState()
        state.isOpen = true
        let activated = StreamingRevealPolicy.recordActivated(
            state: state,
            depth: 1,
            assembledQueueIDs: assembly,
            scoredAssetCount: 100,
            plannedAssetCount: 100,
            configuration: configuration,
            libraryIsComplete: true
        )
        let read = StreamingRevealPolicy.recordSeen(
            state: state,
            depth: 1,
            assembledQueueIDs: assembly,
            scoredAssetCount: 100,
            plannedAssetCount: 100,
            configuration: configuration,
            libraryIsComplete: true
        )
        #expect(activated == read)
        #expect(activated.revealedPostIDs.count == 13)
    }

    /// The whole point of the bounded window: the wait stops growing with the
    /// camera roll. A fraction of the roll cannot do this and a constant can.
    @Test
    func theRevealTargetIsConstantOnceTheRollIsBigEnough() {
        let configuration = TuningConfiguration()
        let targets = [5_000, 15_000, 25_000].map {
            StreamingRevealPolicy.revealTargetAssets(
                plannedAssetCount: $0, configuration: configuration
            )
        }
        #expect(targets == [1_200, 1_200, 1_200])
        // ...and it is never LATER than the gate it replaces, at any size.
        for planned in [200, 1_000, 1_412, 5_000, 25_000] {
            let bounded = StreamingRevealPolicy.revealTargetAssets(
                plannedAssetCount: planned, configuration: configuration
            )
            var wholeRoll = configuration
            wholeRoll.streamingRevealWindowAssets = 0
            let fraction = StreamingRevealPolicy.revealTargetAssets(
                plannedAssetCount: planned, configuration: wholeRoll
            )
            #expect(bounded <= fraction)
        }
        // A roll small enough that 85% of it is inside the window is
        // untouched — this only ever opens sooner, never later.
        #expect(
            StreamingRevealPolicy.revealTargetAssets(
                plannedAssetCount: 1_000, configuration: configuration
            ) == 850
        )
    }

    /// THE PARITY BUG, AS AN ASSERTION.
    ///
    /// `AppModel` used to derive the pass's eligibility target itself, from
    /// `passPlannedCount × streamingRevealMinimumScoredFraction`. Under a
    /// bounded window those two numbers diverge by an order of magnitude, and
    /// everything the App hangs off its copy — the confirmation cadence that
    /// lands the gate's two consecutive assemblies, the loading bar's
    /// denominator — was therefore aimed at a number the gate never reaches.
    /// One function now answers the question for both.
    @Test
    func theAppsEligibilityTargetIsCoresRevealTarget() {
        let configuration = TuningConfiguration()
        for planned in [200, 1_000, 4_978, 15_000, 25_000] {
            let target = StreamingRevealPolicy.revealEligibilityTarget(
                plannedAssetCount: planned,
                calibrationPlannedCount: min(1_000, planned),
                configuration: configuration
            )
            // Never below what the gate itself waits for...
            #expect(target >= StreamingRevealPolicy.revealTargetAssets(
                plannedAssetCount: planned, configuration: configuration
            ))
            // ...and never the whole-roll fraction it replaced, which is the
            // number that made the cadence dead on a large roll.
            if planned >= 15_000 {
                #expect(target < Int(Double(planned) * 0.85))
            }
        }
        // On his roll and on a 15k one it is the calibration sample, then the
        // window — a constant, which is the property the App needs.
        #expect(StreamingRevealPolicy.revealEligibilityTarget(
            plannedAssetCount: 4_978, calibrationPlannedCount: 1_000,
            configuration: configuration
        ) == 1_200)
        #expect(StreamingRevealPolicy.revealEligibilityTarget(
            plannedAssetCount: 15_000, calibrationPlannedCount: 1_000,
            configuration: configuration
        ) == 1_200)
    }

    /// The cap is what makes the early open safe, so it has to bind exactly
    /// where the early open creates exposure and nowhere else.
    @Test
    func publishedDepthTracksTheIndexAndLiftsWhenTheOldGateWouldHaveOpened() {
        let configuration = TuningConfiguration()
        func depth(scored: Int, planned: Int = 5_000, assembled: Int = 400) -> Int {
            StreamingRevealPolicy.publishedDepth(
                assembledCount: assembled,
                scoredAssetCount: scored,
                plannedAssetCount: planned,
                configuration: configuration
            )
        }
        // At the open, a bounded feed rather than the whole assembly.
        #expect(depth(scored: 1_200) == 24)
        // It grows with what the index knows.
        #expect(depth(scored: 2_400) == 48)
        // At the point the old whole-roll gate would have opened, the cap has
        // nothing left to compensate for and lifts completely.
        #expect(depth(scored: 4_250) == 400)
        #expect(depth(scored: 5_000) == 400)
        // Never below the minimum that makes a feed worth opening at all.
        // A LOWER BOUND, not an equality: publication also carries a
        // reader-aware floor now, and at `seenDepth` 0 that floor is the
        // margin. This assertion used to pin the evidence term's exact value
        // at a scored count the gate can never open at — 20 — which made it a
        // statement about the formula rather than about the property in the
        // comment above it.
        #expect(depth(scored: 20) >= configuration.streamingRevealMinimumPosts)
    }

    /// THE READER CANNOT REACH THE BOTTOM OF WHAT IS ALREADY BUILT.
    ///
    /// He reported hitting the end of the feed at about 38 posts, scrolling
    /// slowly. The device index pulled off his phone the next night held 83
    /// assembled posts, had revealed 34, and had scored 1,768 assets —
    /// `floor(1_768 × 0.02)` is 35. The evidence cap was a function of scored
    /// assets and nothing else, so a thumb faster than a Vision pass met a wall
    /// with 48 finished posts sitting behind it.
    @Test
    func publicationKeepsAMarginAheadOfTheReader() {
        var configuration = TuningConfiguration()
        // ON BY DEFAULT AT 24. The night-one refusal measured the margin in
        // the complete-library regime (lookahead 12), where publication drags
        // the lock; the phone's regime (lookahead 0) measures byte-identical
        // to margin 0, and `publicationCapActive` now suppresses the lookahead
        // wherever the cap binds — so the measured cost mechanism is gone in
        // every configuration. See the knob's doc for both sweeps.
        #expect(TuningConfiguration().streamingRevealReaderMargin == 24)
        // His morning state, replayed at the shipped default: 83 assembled,
        // 1,768 scored, reader at 34. The evidence cap alone said 35 — the
        // wall he reported to the post. The default now answers 58: his
        // position plus 24 of runway, still bounded by what is built.
        #expect(
            StreamingRevealPolicy.publishedDepth(
                assembledCount: 83,
                scoredAssetCount: 1_768,
                plannedAssetCount: 5_040,
                seenDepth: 34,
                configuration: configuration
            ) == 58
        )
        // And with the margin explicitly zeroed, publication is exactly the
        // pre-margin arithmetic — the ablation the sweeps compare against.
        var margin0 = configuration
        margin0.streamingRevealReaderMargin = 0
        #expect(
            StreamingRevealPolicy.publishedDepth(
                assembledCount: 83,
                scoredAssetCount: 1_768,
                plannedAssetCount: 5_040,
                seenDepth: 34,
                configuration: margin0
            ) == 35
        )

        // Turned on, it does what it says.
        let margin = 24
        configuration.streamingRevealReaderMargin = margin
        func depth(scored: Int, seen: Int, assembled: Int = 83) -> Int {
            StreamingRevealPolicy.publishedDepth(
                assembledCount: assembled,
                scoredAssetCount: scored,
                plannedAssetCount: 5_040,
                seenDepth: seen,
                configuration: configuration
            )
        }
        // At the top of the feed the evidence term alone governs: the floor
        // does not exist until the reader does.
        #expect(depth(scored: 1_768, seen: 0) == 35)
        // Once they are reading, the margin is always in front of them.
        for seen in [10, 20, 34, 40, 58] {
            #expect(depth(scored: 1_768, seen: seen) >= seen + margin)
        }
        // And it never invents posts that were not built.
        #expect(depth(scored: 1_768, seen: 80) == 83)
        #expect(depth(scored: 1_768, seen: 200) == 83)
        // Turned off, publication is the assembly — the shipped behaviour
        // before this change, for ablation.
        var uncapped = configuration
        uncapped.streamingPublishedPostsPerScoredAsset = 0
        #expect(
            StreamingRevealPolicy.publishedDepth(
                assembledCount: 400,
                scoredAssetCount: 1_200,
                plannedAssetCount: 5_000,
                configuration: uncapped
            ) == 400
        )
    }

    /// THE DEADLOCK, AS AN ASSERTION.
    ///
    /// The cap's own release is `scored >= 0.85 × planned`, and `scored`
    /// counts only assets that were successfully scored. A user who is never
    /// on Wi-Fi and power keeps a fifth of their roll deferred for ever, so
    /// that release can never arrive and a mechanism that only claims to
    /// DELAY posts would withhold them permanently. The pass being over is
    /// the escape hatch — the same one the open decision already has.
    @Test
    func aPassThatCanNeverFinishScoringStillPublishesTheWholeFeed() {
        let configuration = TuningConfiguration()
        // 15,000 planned; 3,000 will never be fetched, so `scored` tops out at
        // 12,000 and the 12,750 release is unreachable.
        let stuck = StreamingRevealPolicy.publishedDepth(
            assembledCount: 327,
            scoredAssetCount: 12_000,
            plannedAssetCount: 15_000,
            configuration: configuration
        )
        #expect(stuck == 240)
        #expect(stuck < 327)
        // The pass has attempted every asset. There is no more evidence
        // coming, so withholding depth buys nothing.
        let released = StreamingRevealPolicy.publishedDepth(
            assembledCount: 327,
            scoredAssetCount: 12_000,
            plannedAssetCount: 15_000,
            visionPassComplete: true,
            configuration: configuration
        )
        #expect(released == 327)
        // The worst case the judge named: almost nothing scored, pass over.
        // Twelve posts for ever is the failure; the whole feed is the fix.
        #expect(
            StreamingRevealPolicy.publishedDepth(
                assembledCount: 327,
                scoredAssetCount: 90,
                plannedAssetCount: 15_000,
                visionPassComplete: true,
                configuration: configuration
            ) == 327
        )
        // And the hatch reaches the lock, not just the view: a reader on a
        // finished-but-incomplete pass can lock the feed they can see.
        var open = StreamingRevealState()
        open.isOpen = true
        let assembly = (0..<327).map { "post-\($0)" }
        let locked = StreamingRevealPolicy.recordSeen(
            state: open,
            depth: assembly.count,
            assembledQueueIDs: assembly,
            scoredAssetCount: 12_000,
            plannedAssetCount: 15_000,
            visionPassComplete: true,
            configuration: configuration
        )
        #expect(locked.seenDepth == 327)
    }

    /// The failure the cap exists to prevent, in one assertion: a reader who
    /// swipes to the tail of a feed opened off a thin index must not be able
    /// to freeze the whole thing. The lock is permanent, so this is the only
    /// place the damage can be stopped.
    @Test
    func aFastReaderCannotLockMoreFeedThanTheIndexHasEarned() {
        let configuration = TuningConfiguration()
        let assembly = (0..<400).map { "post-\($0)" }
        var state = StreamingRevealState()
        state.isOpen = true
        // They claim to have read every post the assembly holds.
        let advanced = StreamingRevealPolicy.recordSeen(
            state: state,
            depth: assembly.count,
            assembledQueueIDs: assembly,
            scoredAssetCount: 1_200,
            plannedAssetCount: 5_000,
            configuration: configuration
        )
        #expect(advanced.seenDepth == 24)
        #expect(advanced.revealedPostIDs.count == 24)
        #expect(advanced.revealedPostIDs == Array(assembly.prefix(24)))
        // Later, with the roll scored, the same reader locks freely.
        let later = StreamingRevealPolicy.recordSeen(
            state: advanced,
            depth: assembly.count,
            assembledQueueIDs: assembly,
            scoredAssetCount: 5_000,
            plannedAssetCount: 5_000,
            configuration: configuration
        )
        #expect(later.revealedPostIDs.count == assembly.count)
    }

    /// The gate must still refuse to open before the calibration is pinned —
    /// that is what makes the frontloaded era-stratified sample the thing the
    /// window is measured over.
    @Test
    func theGateStaysClosedUntilCalibrationIsComplete() {
        var configuration = TuningConfiguration()
        configuration.streamingRevealStabilityRuns = 1
        let assembly = (0..<80).map { "post-\($0)" }
        let closed = StreamingRevealPolicy.advance(
            state: StreamingRevealState(),
            assembledQueueIDs: assembly,
            calibrationComplete: false,
            scoredAssetCount: 5_000,
            plannedAssetCount: 5_000,
            configuration: configuration
        )
        #expect(!closed.isOpen)
        // And it stays closed below the window, however warm the pipeline is.
        let early = StreamingRevealPolicy.advance(
            state: StreamingRevealState(),
            assembledQueueIDs: assembly,
            calibrationComplete: true,
            scoredAssetCount: 900,
            plannedAssetCount: 15_000,
            configuration: configuration
        )
        #expect(!early.isOpen)
        let open = StreamingRevealPolicy.advance(
            state: StreamingRevealState(),
            assembledQueueIDs: assembly,
            calibrationComplete: true,
            scoredAssetCount: 1_200,
            plannedAssetCount: 15_000,
            configuration: configuration
        )
        #expect(open.isOpen)
    }

    @Test
    func pinningRestoresTheLockedPrefixAndKeepsTheTail() {
        let posts = ["a", "b", "c", "d"].map { streamingRevealPost(id: $0) }
        let state = openState(locked: ["c", "a"], seenDepth: 2)
        let pinned = StreamingRevealPolicy.pinned(
            assembled: posts, state: state
        )
        #expect(pinned.map(\.id) == ["c", "a", "b", "d"])
    }

    @Test
    func pinningIsANoOpWhenTheLockIsAlreadyThePrefix() {
        let posts = ["a", "b", "c"].map { streamingRevealPost(id: $0) }
        let state = openState(locked: ["a", "b"], seenDepth: 2)
        let pinned = StreamingRevealPolicy.pinned(
            assembled: posts, state: state
        )
        #expect(pinned.map(\.id) == ["a", "b", "c"])
    }

    /// The pipeline's half of the promise, on a real assembly.
    ///
    /// A locked retained queue must come out of the next rerun as an ordered
    /// prefix of the new feed. Before this, discretionary repairs evicted
    /// locked posts for adjacency, cooldown and hero-share reasons and the
    /// candidate generator rebuilt the same post id sixty positions further
    /// down — measured at 2 to 5 posts per rerun on the owner's roll.
    @Test
    func aLockedRetainedQueueSurvivesTheNextAssemblyInOrder() {
        let start = streamingRevealDate(2024, 2, 1)
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for day in 0..<26 {
            for shot in 0..<5 {
                let id = "lock-\(day)-\(shot)"
                assets.append(AssetRecord(
                    stableID: id,
                    creationDate: start.addingTimeInterval(
                        Double(day) * 6 * 86_400 + Double(shot) * 240
                    ),
                    coordinate: Coordinate(
                        latitude: 64.14 + Double(day) / 40,
                        longitude: -21.94 + Double(shot) / 40
                    ),
                    timeZoneIdentifier: "Atlantic/Reykjavik"
                ))
                signals[id] = VisionSignals(
                    assetID: id,
                    aestheticScore: 0.5 + Double((day * 5 + shot) % 17) / 40,
                    faceRects: shot % 2 == 0
                        ? [NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.26)]
                        : [],
                    sceneLabels: [SceneLabel("outdoor", confidence: 0.8)],
                    featureVector: [
                        Double(day) / 26, Double(shot) / 5, 0.3
                    ]
                )
            }
        }
        let base = ReplayPipelineInput(
            assets: assets,
            signals: [:],
            referenceDate: streamingRevealDate(2026, 1, 1),
            deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt,
            namedPlaces: [:],
            musicTracks: [streamingRevealTrack()],
            seed: DeviceFeedDefaults.feedSeed
        )

        // Half the roll scored: the feed the reader opens.
        var partial = base
        partial.signals = signals.filter {
            (Int($0.key.split(separator: "-")[1]) ?? 0) < 13
        }
        let first = ReplayPipeline.run(partial)
        let locked = first.state.queue
        #expect(locked.count >= 4)

        // The rest arrives, and the reader has looked at all of it.
        var second = base
        second.signals = signals
        second.feedState.queue = locked
        // The lock is being tested under a STABLE rules generation; a state
        // carried across an epoch bump retires by design (stream.rulesEpoch)
        // and is its own scenario.
        second.feedState.rulesEpoch = PipelineRules.epoch
        // ...and the reveal says so. The repair waiver is scoped to what the
        // reader has been shown (rank.lockIsTheSeenPrefix), so a test about
        // a fully-read feed has to be a fully-read feed: an open reveal
        // holding every locked id is exactly the state the app hands Core
        // after a reader has walked to the bottom.
        second.feedState.streamingReveal = openState(
            locked: locked.map(\.id), seenDepth: locked.count
        )
        second.retainedQueueIsLocked = true
        second.visionScoringComplete = true
        let rerun = ReplayPipeline.run(second)

        let lockedIDs = locked.map(\.id)
        let survivors = lockedIDs.filter { id in
            rerun.state.queue.contains { $0.id == id }
        }
        // Nothing here loses its media, so nothing may leave.
        #expect(survivors.count == lockedIDs.count)
        #expect(Array(rerun.state.queue.prefix(survivors.count).map(\.id)) == survivors)
        // And a post that DID leave may never come back somewhere else.
        let positions = Dictionary(
            rerun.state.queue.enumerated().map { ($1.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for (index, id) in survivors.enumerated() {
            #expect(positions[id] == index)
        }

        // And the eviction itself, pinned directly. The queue compresses
        // whenever a post loses its media, so two locked posts that were
        // legally separated become neighbours — and the retained-queue repair
        // then threw one of them out for adjacency, telling-limit or recipe
        // reasons. It is not a repair when the reader has already read it.
        var withRepeat = second
        var repeated = locked[1]
        repeated.id = locked[1].id + ":second-telling"
        withRepeat.feedState.queue = [locked[0], locked[1], repeated]
            + locked.dropFirst(2)
        withRepeat.feedState.streamingReveal = openState(
            locked: withRepeat.feedState.queue.map(\.id),
            seenDepth: withRepeat.feedState.queue.count
        )
        let protected = ReplayPipeline.run(withRepeat)
        #expect(protected.state.queue.prefix(3).map(\.id)
            == [locked[0].id, locked[1].id, repeated.id])

        // Turned off, the same input loses it — which is what shipped.
        var unprotected = withRepeat
        unprotected.configuration.streamingLockIsAPromise = false
        let repaired = ReplayPipeline.run(unprotected)
        #expect(!repaired.state.queue.contains { $0.id == repeated.id })
    }

    /// THE FEED RE-MINTED ITSELF ON EVERY PASS, AND NOTHING COULD SEE IT.
    ///
    /// The run retires a retained queue whole when the state it was handed
    /// was minted under older rules, and stamps the current generation on
    /// the state it returns — once per generation, by design. But the App is
    /// what carries that state to disk, and its carry copied the queue, the
    /// telling history and the shown positions by hand and never
    /// `rulesEpoch`. So the stamp never survived a single pass: every rerun
    /// read nil, retired the queue the reader was reading, and re-minted it.
    /// Every protection the retirement has is downstream of the emptying —
    /// the locked ids were being held against an empty array — and a
    /// re-minted post carries a new content-derived id, so the reveal then
    /// pruned the reader's whole locked prefix as condemned media without a
    /// word. The bug was invisible from both ends.
    ///
    /// THE GAP THIS TEST DOES NOT CLOSE: the defect lived in
    /// `AppModel.apply()`, and `ReplayApp` is not a package target — nothing
    /// in this suite can run the App. So the carry itself moved into Core
    /// (`FeedState.carryingPipelineResult`) and this drives two passes
    /// across it the way a device pass does. It holds exactly as long as the
    /// App keeps calling that function instead of listing fields by hand
    /// again; a second hand-written copy anywhere would be invisible here.
    /// The control at the bottom is that hand-written copy, kept as proof
    /// this test fails against the code that shipped.
    @Test
    func theCarriedEpochStopsTheFeedRetiringItselfOnEveryRun() {
        let start = streamingRevealDate(2024, 2, 1)
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for day in 0..<26 {
            for shot in 0..<5 {
                let id = "epoch-\(day)-\(shot)"
                assets.append(AssetRecord(
                    stableID: id,
                    creationDate: start.addingTimeInterval(
                        Double(day) * 6 * 86_400 + Double(shot) * 240
                    ),
                    coordinate: Coordinate(
                        latitude: 64.14 + Double(day) / 40,
                        longitude: -21.94 + Double(shot) / 40
                    ),
                    timeZoneIdentifier: "Atlantic/Reykjavik"
                ))
                signals[id] = VisionSignals(
                    assetID: id,
                    aestheticScore: 0.5 + Double((day * 5 + shot) % 17) / 40,
                    faceRects: shot % 2 == 0
                        ? [NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.26)]
                        : [],
                    sceneLabels: [SceneLabel("outdoor", confidence: 0.8)],
                    featureVector: [
                        Double(day) / 26, Double(shot) / 5, 0.3
                    ]
                )
            }
        }
        let base = ReplayPipelineInput(
            assets: assets,
            signals: [:],
            referenceDate: streamingRevealDate(2026, 1, 1),
            deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt,
            namedPlaces: [:],
            musicTracks: [streamingRevealTrack()],
            seed: DeviceFeedDefaults.feedSeed
        )

        // PASS ONE: half the roll scored, the feed the reader opens. It
        // arrives with no epoch at all, the way a first install does, so this
        // one retirement is the real one.
        var partial = base
        partial.signals = signals.filter {
            (Int($0.key.split(separator: "-")[1]) ?? 0) < 13
        }
        let first = ReplayPipeline.run(partial)
        let locked = first.state.queue
        #expect(locked.count >= 4)
        #expect(first.state.rulesEpoch == PipelineRules.epoch)

        // What the App puts on disk between passes: the reader's own state,
        // with the fields the mint owns carried onto it — and a reader who
        // walked the whole feed. The seen marks matter now: the repair
        // waiver is scoped to what was actually shown, and with the reveal
        // retired (this is the settled-feed path) the banked `wasSeen`
        // tellings are the only evidence there is that anyone read this.
        let persisted = RefreshEngine.markSeen(
            throughDepth: first.state.queue.count,
            in: FeedState().carryingPipelineResult(first.state)
        )
        #expect(persisted.rulesEpoch == PipelineRules.epoch)
        #expect(persisted.streamingReveal == nil)

        // PASS TWO: the rest of the roll arrives. The rules have not moved,
        // so the retained queue must not be retired — nothing about a bigger
        // pile of evidence makes the reader's feed the wrong generation.
        var second = base
        second.signals = signals
        second.feedState = persisted
        second.retainedQueueIsLocked = true
        second.visionScoringComplete = true
        let rerun = ReplayPipeline.run(second)

        let lockedIDs = locked.map(\.id)
        let survivors = lockedIDs.filter { id in
            rerun.state.queue.contains { $0.id == id }
        }
        // Nothing here loses its media, so nothing may leave.
        #expect(survivors.count == lockedIDs.count)
        #expect(Array(rerun.state.queue.prefix(survivors.count).map(\.id)) == survivors)

        // THE CONTROL — the carry exactly as the App wrote it by hand, three
        // fields and no epoch. Same evidence, same lock, and the reader's
        // prefix is gone: a queue re-derived from scratch under the fuller
        // roll agrees with the one the reader was reading about nothing.
        var handCopied = FeedState()
        handCopied.queue = first.state.queue
        handCopied.tellingHistory = first.state.tellingHistory
        handCopied.lastShownPositions = first.state.lastShownPositions
        var unstamped = second
        unstamped.feedState = handCopied
        let retired = ReplayPipeline.run(unstamped)
        #expect(retired.state.queue.prefix(lockedIDs.count).map(\.id) != lockedIDs)
    }

    // MARK: - The waiver is the reader's (rank.lockIsTheSeenPrefix)

    /// THE WAIVER STOPS WHERE THE READER STOPPED.
    ///
    /// `repairRetainedQueue` waives the telling limit, recipe dedup, the
    /// per-asset cap, the hero fraction, adjacency and cooldown for every id
    /// it is handed a protection for. The one argument that buys that waiver
    /// — it is not a repair when the reader has already read it — reaches
    /// the read prefix and no further, but the app locks the WHOLE queue on
    /// every settled pass, so the waiver ran across hundreds of posts nobody
    /// had scrolled to. It went unnoticed while the epoch stamp was failing
    /// to reach disk and the retained queue was retired on every run; the
    /// day the carry landed, the waiver went live at full width.
    ///
    /// So: the same impossible post — one recipe told twice — placed once
    /// inside the prefix the reader walked and once at the bottom of the
    /// queue they never reached. The first is theirs and stays. The second
    /// is nobody's and the guards take it.
    @Test
    func theRepairWaiverCoversTheSeenPrefixAndNotTheUnreadTail() {
        let (base, locked) = seenScopeFeed()
        #expect(locked.count >= 6)

        var readAgain = locked[1]
        readAgain.id = locked[1].id + ":second-telling"
        var unreadAgain = locked[1]
        unreadAgain.id = locked[1].id + ":deep-second-telling"

        var rerun = base
        rerun.feedState.queue = [locked[0], locked[1], readAgain]
            + locked.dropFirst(2) + [unreadAgain]
        rerun.feedState.rulesEpoch = PipelineRules.epoch
        rerun.retainedQueueIsLocked = true
        rerun.visionScoringComplete = true
        // Three posts read, then the phone went in a pocket.
        rerun.feedState.streamingReveal = openState(
            locked: [locked[0].id, locked[1].id, readAgain.id],
            seenDepth: 3
        )
        let output = ReplayPipeline.run(rerun)
        let ids = output.state.queue.map(\.id)
        #expect(Array(ids.prefix(3)) == [locked[0].id, locked[1].id, readAgain.id])
        #expect(!ids.contains(unreadAgain.id))

        // AND THE SAME QUEUE READ TO THE BOTTOM KEEPS BOTH. Nothing about
        // the deep post changed except who had seen it, which is the whole
        // claim — and it is also the shape the disabled switch restores.
        var readWhole = rerun
        readWhole.feedState.streamingReveal = openState(
            locked: rerun.feedState.queue.map(\.id),
            seenDepth: rerun.feedState.queue.count
        )
        let wholeIDs = ReplayPipeline.run(readWhole).state.queue.map(\.id)
        #expect(wholeIDs.contains(unreadAgain.id))
    }

    /// The switch, both sides. `RuleSwitches` reads `REPLAY_DISABLE` once per
    /// process, so the disabled branch is exercised through the function the
    /// run calls rather than through an environment this suite cannot set —
    /// and `REPLAY_DISABLE=rank.lockIsTheSeenPrefix` must put the waiver back
    /// across the entire retained queue, exactly as it behaved before.
    @Test
    func theSeenScopeIsAblatableBackToTheWholeQueue() {
        #expect(RuleSwitches.isDisabled("rank.lockIsTheSeenPrefix") == false)
        let posts = ["a", "b", "c"].map { streamingRevealPost(id: $0) }
        var state = FeedState()
        state.queue = posts
        state.streamingReveal = openState(locked: ["a"], seenDepth: 1)
        let lockedIDs = Set(posts.map(\.id))
        #expect(
            ReplayPipeline.repairProtectedIDs(
                lockedInputIDs: lockedIDs, feedState: state, scopeToSeen: true
            ) == ["a"]
        )
        #expect(
            ReplayPipeline.repairProtectedIDs(
                lockedInputIDs: lockedIDs, feedState: state, scopeToSeen: false
            ) == lockedIDs
        )
        // An unlocked run protects nothing either way.
        #expect(
            ReplayPipeline.repairProtectedIDs(
                lockedInputIDs: [], feedState: state, scopeToSeen: false
            ).isEmpty
        )
    }

    /// The two lives of a feed, and the evidence each one leaves.
    ///
    /// While the reveal is alive it is the record. Once it retires — the
    /// settled feed the app still locks — the only durable trace of a
    /// reader's thumb is the banked telling: `wasSeen`, written by
    /// `markSeen` on a page turn and by nothing else. `lastShownPositions`
    /// is not evidence and must not be read as any: the run rewrites the
    /// whole map from queue POSITIONS, so every asset in the queue has an
    /// entry before anyone opens the app.
    @Test
    func seenEvidenceComesFromTheRevealThenFromTheBankedTellings() {
        let posts = ["a", "b", "c"].map { streamingRevealPost(id: $0) }
        var state = FeedState()
        state.queue = posts
        for (position, post) in posts.enumerated() {
            for assetID in post.orderedAssetIDs {
                state.lastShownPositions[assetID] = position
            }
        }

        // Settled feed, nothing banked as reached: the positions alone say
        // nothing, and neither does a telling ranking merely recorded.
        #expect(ReplayPipeline.seenPostIDs(in: state).isEmpty)
        state = RefreshEngine.record(posts[2], in: state, wasSeen: false)
        #expect(ReplayPipeline.seenPostIDs(in: state).isEmpty)

        // The reader turns two pages.
        state = RefreshEngine.markSeen(throughDepth: 2, in: state)
        #expect(ReplayPipeline.seenPostIDs(in: state) == ["a", "b"])

        // With a reveal alive, the reveal answers — including its lookahead
        // margin, which is exactly what `pinned` puts back in front.
        state.streamingReveal = openState(locked: ["a", "b", "c"], seenDepth: 1)
        #expect(ReplayPipeline.seenPostIDs(in: state) == ["a", "b", "c"])
    }

    // MARK: - The reveal learns quality (reveal.momentQuality)

    /// A moment census of `total` moments of `size` frames each, whose plan
    /// order has the SHAPE the real one has and not a tidy one:
    ///
    ///   1. one moment scored whole straight away — the chunked emission's
    ///      opening, and the transient that reads 1.000 complete;
    ///   2. one frame of every other moment — the stratified calibration
    ///      sample fanning out across the roll, which is what drives the
    ///      share down to a few percent while thousands of assets are spent;
    ///   3. the remaining frames, moment by moment, which is what climbs.
    ///
    /// A fixture that finished each moment before starting the next would
    /// score 1.000 from its first asset and could not fail this gate however
    /// it was written.
    private func momentLibrary(
        moments total: Int,
        size: Int,
        alreadyScored: Set<String> = []
    ) -> (census: RevealMomentCensus, order: [String]) {
        var groups: [[String]] = []
        for moment in 0..<total {
            groups.append((0..<size).map { "m\(moment)-f\($0)" })
        }
        var order: [String] = []
        func plan(_ id: String) {
            if !alreadyScored.contains(id) { order.append(id) }
        }
        for id in groups[0] { plan(id) }
        for moment in 1..<total { plan(groups[moment][0]) }
        for moment in 1..<total {
            for frame in 1..<size { plan(groups[moment][frame]) }
        }
        return (
            RevealMomentCensus(
                moments: groups,
                plannedOrder: order,
                alreadyScoredAssetIDs: alreadyScored
            ),
            order
        )
    }

    /// Scores `count` assets by touching one frame of every moment in turn —
    /// the stratified calibration sample's own shape, and the reason the
    /// window term opens the owner's feed at 3.8% complete.
    private func oneFrameEach(_ census: RevealMomentCensus, count: Int) -> Set<String> {
        Set(census.moments.prefix(count).compactMap(\.first))
    }

    /// THE TERM ITSELF. Scoring that has started a hundred occasions and
    /// finished none is not a feed, however many assets it adds up to.
    @Test
    func theGateRefusesAFeedOfMomentsNobodyFinished() {
        var configuration = TuningConfiguration()
        configuration.streamingRevealCompleteMomentShare = 0.35
        // Out of the window term's way: this test is about the other term.
        configuration.streamingRevealWindowAssets = 40
        let library = momentLibrary(moments: 100, size: 4)
        let assembly = (0..<40).map { "p\($0)" }
        // 100 moments touched, none whole: 100 assets scored, share 0.
        let started = oneFrameEach(library.census, count: 100)
        #expect(library.census.completeShareOfTouched(scoredAssetIDs: started) == 0)
        var state = StreamingRevealState()
        for _ in 0..<4 {
            state = StreamingRevealPolicy.advance(
                state: state,
                assembledQueueIDs: assembly,
                calibrationComplete: true,
                scoredAssetCount: started.count,
                plannedAssetCount: library.order.count,
                scoredAssetIDs: started,
                momentCensus: library.census,
                configuration: configuration
            )
        }
        #expect(!state.isOpen)
        #expect(state.eligibleStreak == 0)

        // The same asset count, spent finishing moments instead of starting
        // them: 25 whole moments out of 25 touched.
        let finished = Set(library.census.moments.prefix(25).flatMap { $0 })
        #expect(finished.count == started.count)
        #expect(library.census.completeShareOfTouched(scoredAssetIDs: finished) == 1)
        var openState = StreamingRevealState()
        for _ in 0..<2 {
            openState = StreamingRevealPolicy.advance(
                state: openState,
                assembledQueueIDs: assembly,
                calibrationComplete: true,
                scoredAssetCount: finished.count,
                plannedAssetCount: library.order.count,
                scoredAssetIDs: finished,
                momentCensus: library.census,
                configuration: configuration
            )
        }
        #expect(openState.isOpen)
    }

    /// The bar is a share, so it is met by the same scoring that meets it on a
    /// roll a hundred times the size — and it is met EXACTLY at the bar, not
    /// somewhere above it.
    @Test
    func theBarIsWhereTheConfigurationSaysItIs() {
        var configuration = TuningConfiguration()
        configuration.streamingRevealCompleteMomentShare = 0.35
        configuration.streamingRevealWindowAssets = 40
        let library = momentLibrary(moments: 100, size: 4)
        let assembly = (0..<40).map { "p\($0)" }
        func opens(complete: Int, touched: Int) -> Bool {
            var scored = Set(library.census.moments.prefix(complete).flatMap { $0 })
            for index in complete..<touched {
                scored.insert(library.census.moments[index][0])
            }
            var state = StreamingRevealState()
            for _ in 0..<2 {
                state = StreamingRevealPolicy.advance(
                    state: state,
                    assembledQueueIDs: assembly,
                    calibrationComplete: true,
                    scoredAssetCount: scored.count,
                    plannedAssetCount: library.order.count,
                    scoredAssetIDs: scored,
                    momentCensus: library.census,
                    configuration: configuration
                )
            }
            return state.isOpen
        }
        #expect(!opens(complete: 34, touched: 100))
        #expect(opens(complete: 35, touched: 100))
    }

    /// EVERY ESCAPE THE TERM SHIPS WITH. Each of these is a way the gate can
    /// stop waiting for completeness, and each exists because the alternative
    /// is a feed that never opens: no more evidence is coming, no census was
    /// built, nothing has been touched, or the bar is switched off.
    @Test
    func theCompletenessTermHasEveryEscapeItNeeds() {
        var configuration = TuningConfiguration()
        configuration.streamingRevealCompleteMomentShare = 0.35
        let library = momentLibrary(moments: 100, size: 4)
        let started = oneFrameEach(library.census, count: 100)

        // The pass has attempted everything: waiting buys nothing.
        #expect(StreamingRevealPolicy.momentQualityCleared(
            census: library.census, scoredAssetIDs: started,
            visionPassComplete: true, configuration: configuration
        ))
        // No census: the gate the caller had before this term existed.
        #expect(StreamingRevealPolicy.momentQualityCleared(
            census: nil, scoredAssetIDs: started,
            visionPassComplete: false, configuration: configuration
        ))
        // Nothing touched is no score, not a failing one.
        #expect(StreamingRevealPolicy.momentQualityCleared(
            census: library.census, scoredAssetIDs: [],
            visionPassComplete: false, configuration: configuration
        ))
        // Switched off.
        var off = configuration
        off.streamingRevealCompleteMomentShare = 0
        #expect(StreamingRevealPolicy.momentQualityCleared(
            census: library.census, scoredAssetIDs: started,
            visionPassComplete: false, configuration: off
        ))
        // And with the bar on, the same evidence is refused.
        #expect(!StreamingRevealPolicy.momentQualityCleared(
            census: library.census, scoredAssetIDs: started,
            visionPassComplete: false, configuration: configuration
        ))
    }

    /// THE LOADING BAR'S DENOMINATOR IS THE GATE'S OWN NUMBER.
    ///
    /// `revealEligibilityTarget` is what the bar fills toward and what arms
    /// the confirmation cadence. A completeness term the target did not know
    /// about would leave the bar at 100% for the whole of the extra wait —
    /// the defect the bounded window shipped once already.
    @Test
    func theEligibilityTargetKnowsAboutTheCompletenessBar() {
        var configuration = TuningConfiguration()
        configuration.streamingRevealCompleteMomentShare = 0.35
        configuration.streamingRevealWindowAssets = 40
        // 100 moments of 4 in the real plan shape: one whole moment (4), one
        // frame of each of the other 99 (103 scored, 1 of 100 whole), then
        // three frames per moment to finish them. A 0.35 bar therefore needs
        // 34 more finished moments — 103 + 34x3 = 205 assets.
        let library = momentLibrary(moments: 100, size: 4)
        let target = StreamingRevealPolicy.revealEligibilityTarget(
            plannedAssetCount: library.order.count,
            calibrationPlannedCount: 0,
            configuration: configuration,
            momentCensus: library.census
        )
        #expect(target == 205)
        // Never earlier than the terms that were already there.
        #expect(target >= StreamingRevealPolicy.revealTargetAssets(
            plannedAssetCount: library.order.count,
            configuration: configuration
        ))
        // And the projection is honest about the gate: at one asset short of
        // it the gate is still refusing.
        let short = Set(library.order.prefix(target - 1))
        #expect(!StreamingRevealPolicy.momentQualityCleared(
            census: library.census, scoredAssetIDs: short,
            visionPassComplete: false, configuration: configuration
        ))
        let met = Set(library.order.prefix(target))
        #expect(StreamingRevealPolicy.momentQualityCleared(
            census: library.census, scoredAssetIDs: met,
            visionPassComplete: false, configuration: configuration
        ))
        // Without a census the target is exactly what it always was.
        #expect(StreamingRevealPolicy.revealEligibilityTarget(
            plannedAssetCount: library.order.count,
            calibrationPlannedCount: 0,
            configuration: configuration
        ) == 40)
    }

    /// The share opens a pass at 1.0 — the first moment touched is also the
    /// first finished — and collapses as the stratified sample fans out. A
    /// projection that reported that transient would name an eligibility point
    /// of five assets on a roll that opens at three and a half thousand.
    @Test
    func theProjectionIgnoresTheOpeningTransient() {
        let library = momentLibrary(moments: 100, size: 4)
        #expect(library.census.projectedEligibleScoredCount(bar: 0.35) == 4)
        #expect(library.census.projectedEligibleScoredCount(
            bar: 0.35, notBefore: 40
        ) == 205)
    }

    /// A moment already finished by an EARLIER pass is finished. The census
    /// carries those assets by name, because a resumed pass otherwise reads
    /// its own history as untouched and projects an eligibility point behind
    /// it.
    @Test
    func earlierPassesCountTowardCompleteness() {
        var configuration = TuningConfiguration()
        configuration.streamingRevealCompleteMomentShare = 0.35
        // The first 50 moments were finished before this pass started.
        let done = Set((0..<50).flatMap { moment in
            (0..<4).map { "m\(moment)-f\($0)" }
        })
        let library = momentLibrary(moments: 100, size: 4, alreadyScored: done)
        #expect(library.order.count == 200)
        #expect(library.census.alreadyScoredCount == 200)
        // Nothing new scored at all: 50 of 50 touched moments are whole.
        #expect(library.census.completeShareOfTouched(scoredAssetIDs: done) == 1)
        #expect(library.census.projectedEligibleScoredCount(bar: 0.35) == 200)
    }

    /// THE CENSUS IS THE PLAN'S OWN MOMENT PARTITION.
    ///
    /// Derived from the plan and the clusters it was drawn over, split at the
    /// gap the plan measured, including the frontloaded calibration members
    /// the requests no longer list, excluding the orphan tail and the
    /// one-frame moments that are complete the instant they are touched.
    @Test
    func theCensusIsDerivedFromThePlansOwnMoments() {
        let gap: TimeInterval = 3 * 60 * 60
        let base = streamingRevealDate(2024, 6, 1)
        func asset(_ id: String, _ offset: TimeInterval) -> AssetRecord {
            AssetRecord(stableID: id, creationDate: base.addingTimeInterval(offset))
        }
        // One cluster, two afternoons a day apart, plus a lone frame between
        // them; one orphan; one already-scored frame that belongs to the
        // morning and is therefore missing from the request.
        let assets = [
            asset("a1", 0), asset("a2", 600), asset("a3", 1_200),
            asset("b1", 86_400), asset("b2", 86_400 + 900),
            asset("lone", 43_200),
            asset("orphan", 200_000)
        ]
        let cluster = ClusterCandidate(
            id: "c1",
            assetIDs: ["a1", "a2", "a3", "lone", "b1", "b2"],
            lens: .day,
            confidence: 0.9,
            features: ClusterFeatures(),
            cohesionScore: 0.9
        )
        let plan = VisionPromisePlan(
            requests: [
                VisionPromiseRequest(
                    clusterID: "c1", lens: .day, promiseScore: 1,
                    components: [:],
                    // "a2" rode the calibration frontload, so the request does
                    // not list it — the census must still know it is there.
                    assetIDs: ["a1", "a3", "lone", "b1", "b2"]
                ),
                VisionPromiseRequest(
                    clusterID: "vision:orphan-assets", lens: .hero,
                    promiseScore: 0, components: [:], assetIDs: ["orphan"]
                )
            ],
            orderedAssetIDs: ["a2", "a1", "a3", "lone", "b1", "b2", "orphan"],
            deferredClusterIDs: []
        )
        let census = RevealMomentCensus.from(
            plan: plan, clusters: [cluster], assets: assets,
            momentGap: gap, alreadyScoredAssetIDs: []
        )
        // Two moments: the first afternoon (with its frontloaded member) and
        // the next day. The lone frame and the orphan are not moments.
        #expect(census.moments.count == 2)
        #expect(census.moments.contains(["a1", "a2", "a3"]))
        #expect(census.moments.contains(["b1", "b2"]))
        #expect(!census.moments.contains { $0.contains("orphan") })
        #expect(!census.moments.contains { $0.contains("lone") })
        // Touched-not-whole is the state the gate exists to refuse.
        #expect(census.completeShareOfTouched(scoredAssetIDs: ["a1"]) == 0)
        #expect(census.completeShareOfTouched(
            scoredAssetIDs: ["a1", "a2", "a3"]
        ) == 1)
        #expect(census.completeShareOfTouched(
            scoredAssetIDs: ["a1", "a2", "a3", "b1"]
        ) == 0.5)
        #expect(census.completeShareOfTouched(scoredAssetIDs: ["orphan"]) == nil)
    }

    /// A frame the plan will never reach cannot be counted against the pass.
    /// A budget-truncated plan leaves some, and a moment that CANNOT complete
    /// would hold the bar down for ever.
    @Test
    func momentsExcludeFramesThisPassWillNeverAttempt() {
        let base = streamingRevealDate(2024, 6, 1)
        let assets = (0..<4).map {
            AssetRecord(
                stableID: "a\($0)",
                creationDate: base.addingTimeInterval(Double($0) * 60)
            )
        }
        let cluster = ClusterCandidate(
            id: "c1", assetIDs: ["a0", "a1", "a2", "a3"], lens: .day,
            confidence: 0.9, features: ClusterFeatures(), cohesionScore: 0.9
        )
        // The budget cut a2 and a3 out of the plan entirely.
        let plan = VisionPromisePlan(
            requests: [VisionPromiseRequest(
                clusterID: "c1", lens: .day, promiseScore: 1,
                components: [:], assetIDs: ["a0", "a1"]
            )],
            orderedAssetIDs: ["a0", "a1"],
            deferredClusterIDs: ["c1"]
        )
        let census = RevealMomentCensus.from(
            plan: plan, clusters: [cluster], assets: assets,
            momentGap: 3 * 60 * 60, alreadyScoredAssetIDs: []
        )
        #expect(census.moments == [["a0", "a1"]])
        #expect(census.completeShareOfTouched(
            scoredAssetIDs: ["a0", "a1"]
        ) == 1)
    }
}

/// A half-scored roll and the feed it minted: the state a reader is handed
/// when the pass pauses. Same shape as the lock and epoch fixtures above —
/// 26 days, five frames each, half the roll judged.
private func seenScopeFeed() -> (ReplayPipelineInput, [PostSpec]) {
    let start = streamingRevealDate(2024, 2, 1)
    var assets: [AssetRecord] = []
    var signals: [String: VisionSignals] = [:]
    for day in 0..<26 {
        for shot in 0..<5 {
            let id = "seen-\(day)-\(shot)"
            assets.append(AssetRecord(
                stableID: id,
                creationDate: start.addingTimeInterval(
                    Double(day) * 6 * 86_400 + Double(shot) * 240
                ),
                coordinate: Coordinate(
                    latitude: 64.14 + Double(day) / 40,
                    longitude: -21.94 + Double(shot) / 40
                ),
                timeZoneIdentifier: "Atlantic/Reykjavik"
            ))
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: 0.5 + Double((day * 5 + shot) % 17) / 40,
                faceRects: shot % 2 == 0
                    ? [NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.26)]
                    : [],
                sceneLabels: [SceneLabel("outdoor", confidence: 0.8)],
                featureVector: [Double(day) / 26, Double(shot) / 5, 0.3]
            )
        }
    }
    var base = ReplayPipelineInput(
        assets: assets,
        signals: [:],
        referenceDate: streamingRevealDate(2026, 1, 1),
        deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt,
        namedPlaces: [:],
        musicTracks: [streamingRevealTrack()],
        seed: DeviceFeedDefaults.feedSeed
    )
    var partial = base
    partial.signals = signals.filter {
        (Int($0.key.split(separator: "-")[1]) ?? 0) < 13
    }
    let minted = ReplayPipeline.run(partial).state.queue
    base.signals = signals
    return (base, minted)
}

private func streamingRevealPost(id: String) -> PostSpec {
    PostSpec(
        id: id,
        archetype: .heroShot,
        orderedAssetIDs: ["asset-\(id)"],
        cropRects: [:],
        headline: id,
        subhead: id,
        trackID: "t",
        seed: 1,
        provenance: PostProvenance(
            lens: .day, clusterID: "cluster-\(id)", candidateID: "candidate-\(id)"
        ),
        cohesionScore: 1
    )
}

private func streamingRevealDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = 12
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
    return calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
}

private func streamingRevealTrack() -> MusicTrack {
    MusicTrack(
        id: "t",
        filename: "t.m4a",
        moodTags: ["chill"],
        bpm: 90,
        energy: 0.5,
        valence: 0.5,
        loopable: true,
        license: "CC0"
    )
}
