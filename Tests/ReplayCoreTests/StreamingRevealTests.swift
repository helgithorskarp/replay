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
            publishedDepth: 100,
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
            publishedDepth: 100,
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
            publishedDepth: 100,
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
        // The feed is open, and this test is about what the lookahead adds to
        // it, so nothing is promised at the opening.
        state = StreamingRevealPolicy.open(
            state, assembledQueueIDs: assembly,
            publishedDepth: assembly.count, promisedPosts: 0
        )
        state = StreamingRevealPolicy.advance(
            state: state,
            assembledQueueIDs: assembly,
            publishedDepth: 100,
            configuration: configuration,
            libraryIsComplete: false
        )
        #expect(state.isOpen)
        // The feed is open and shows its full depth; nothing is frozen.
        #expect(state.revealedPostIDs.isEmpty)

        // The reader reaches post 0. That, and only that, locks.
        state = StreamingRevealPolicy.recordSeen(
            state: state,
            depth: 1,
            assembledQueueIDs: assembly,
            publishedDepth: 100,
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
            publishedDepth: 100,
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
        state.isOpen = true
        state = StreamingRevealPolicy.advance(
            state: state,
            assembledQueueIDs: assembly,
            publishedDepth: 100,
            configuration: configuration
        )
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
            publishedDepth: 100,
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
            publishedDepth: 100,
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
            publishedDepth: 100,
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
            publishedDepth: 100,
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
            publishedDepth: 100,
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
            publishedDepth: 100,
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
            publishedDepth: 100,
            configuration: configuration,
            libraryIsComplete: true
        )
        let read = StreamingRevealPolicy.recordSeen(
            state: state,
            depth: 1,
            assembledQueueIDs: assembly,
            publishedDepth: 100,
            configuration: configuration,
            libraryIsComplete: true
        )
        #expect(activated == read)
        #expect(activated.revealedPostIDs.count == 13)
    }

    // MARK: - The opening

    /// The promise of a first open: whatever the rest of the scan turns up,
    /// the posts the feed opened with are kept, read or not. Everything past
    /// them stays free to get better.
    @Test
    func theFeedOpensOnPostsItPromisesToKeep() {
        let assembly = (0..<40).map { "p\($0)" }
        let state = StreamingRevealPolicy.open(
            StreamingRevealState(), assembledQueueIDs: assembly, publishedDepth: 31
        )
        #expect(state.isOpen)
        #expect(state.seenDepth == 0)
        #expect(state.revealedPostIDs == Array(assembly.prefix(DeviceFeedDefaults.openingPosts)))
    }

    /// A roll with six posts in it opens on six.
    @Test
    func aSmallRollOpensOnEverythingItHas() {
        let assembly = (0..<6).map { "p\($0)" }
        let state = StreamingRevealPolicy.open(
            StreamingRevealState(), assembledQueueIDs: assembly, publishedDepth: 6
        )
        #expect(state.revealedPostIDs == assembly)
    }

    /// A post whose photographs have not been read is never promised.
    @Test
    func nothingUnreadIsLocked() {
        let assembly = (0..<40).map { "p\($0)" }
        var state = StreamingRevealPolicy.open(
            StreamingRevealState(), assembledQueueIDs: assembly, publishedDepth: 9
        )
        #expect(state.revealedPostIDs.count == 9)
        state = StreamingRevealPolicy.recordSeen(
            state: state, depth: 30, assembledQueueIDs: assembly,
            publishedDepth: 9, configuration: TuningConfiguration()
        )
        #expect(state.seenDepth == 9)
        #expect(state.revealedPostIDs.count == 9)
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

    /// The reader went on to `b` while a rebuild was running that had only been
    /// asked to keep `a`. It told b's photographs again in another post.
    @Test
    func aPostReachedDuringARebuildIsStillThereAfterIt() {
        var retold = streamingRevealPost(id: "retold")
        let reached = streamingRevealPost(id: "b")
        retold.orderedAssetIDs = reached.orderedAssetIDs
        let rebuilt = [streamingRevealPost(id: "a"), retold, streamingRevealPost(id: "c")]
        let kept = StreamingRevealPolicy.keeping(
            reached: [reached], in: rebuilt,
            state: openState(locked: ["a", "b"], seenDepth: 2)
        )
        #expect(kept.map(\.id) == ["a", "b", "c"])
        #expect(kept[1] == reached)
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
        let persisted = TellingHistory.markSeen(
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
        state = TellingHistory.record(posts[2], in: state, wasSeen: false)
        #expect(ReplayPipeline.seenPostIDs(in: state).isEmpty)

        // The reader turns two pages.
        state = TellingHistory.markSeen(throughDepth: 2, in: state)
        #expect(ReplayPipeline.seenPostIDs(in: state) == ["a", "b"])

        // With a reveal alive, the reveal answers — including its lookahead
        // margin, which is exactly what `pinned` puts back in front.
        state.streamingReveal = openState(locked: ["a", "b", "c"], seenDepth: 1)
        #expect(ReplayPipeline.seenPostIDs(in: state) == ["a", "b", "c"])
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
