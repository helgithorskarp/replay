import Foundation
import Testing
@testable import ReplayCore

/// `StreamingReveal`'s one invariant: nothing the reader has looked at ever moves.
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

    /// The pace is that of the page turns, and not of the wait for a post that is not there.
    @Test
    func thePaceIsHowLongAPostIsLookedAt() {
        let start = ContinuousClock.now, ids = (0..<20).map(String.init)
        func turned(_ times: [Double], published: (Int) -> Int = { _ in 20 }) -> StreamingRevealState {
            times.enumerated().reduce(openState(locked: [], seenDepth: 0)) { state, turn in
                StreamingRevealPolicy.recordSeen(
                    state: state, depth: turn.offset + 1, assembledQueueIDs: ids,
                    publishedDepth: published(turn.offset + 1), configuration: TuningConfiguration(),
                    libraryIsComplete: false, at: start + .seconds(turn.element)
                )
            }
        }
        #expect(turned([0, 1]).pace.seconds(at: start + .seconds(1)) == nil)
        #expect(turned([0, 1, 2]).pace.seconds(at: start + .seconds(2)) == 1)
        // One that is looked at for long is one, and as long as it is they are in no hurry.
        #expect(turned([0, 1, 2, 12, 13, 14]).pace.seconds(at: start + .seconds(14)) == 1)
        #expect(turned([0, 1, 2, 3]).pace.seconds(at: start + .seconds(33)) == 30)
        // They stand at the loading page, and look at none.
        #expect(turned([0, 1, 2, 3]).pace.seconds(at: start + .seconds(33), isWaiting: true) == 1)
        // The fourth was not there for twenty seconds.
        let waited = turned([0, 1, 2, 22], published: { $0 == 3 ? 3 : 20 })
        #expect(waited.pace.seconds(at: start + .seconds(22)) == 1)
        // Behind the last one they wait. Who stays on it rests, though there is no next one.
        let last = turned([0, 1, 2], published: { max(3, $0) })
        #expect(last.pace.seconds(at: start + .seconds(60), isWaiting: true) == 1)
        #expect(last.pace.seconds(at: start + .seconds(60)) == 58)
        // A turn to a page they know is none.
        var state = turned([0, 1, 2])
        state = StreamingRevealPolicy.recordSeen(
            state: state, depth: 1, assembledQueueIDs: ids, publishedDepth: 20,
            configuration: TuningConfiguration(), libraryIsComplete: false, at: start + .seconds(3)
        )
        #expect(state.pace.seconds(at: start + .seconds(3)) == 1)
    }

    /// It is of this visit: it is not in the file, and does not make one state another.
    @Test
    func thePaceIsNotWrittenDown() throws {
        var state = openState(locked: ["a"], seenDepth: 1)
        let slow = state
        for second in 0..<4 { state.pace.turn(at: .now + .seconds(second), hasMore: true) }
        #expect(state.pace.seconds() != nil)
        #expect(state == slow)
        #expect(state.hashValue == slow.hashValue)
        let file = try JSONEncoder().encode(state)
        #expect(!String(decoding: file, as: UTF8.self).contains("pace"))
        let back = try JSONDecoder().decode(StreamingRevealState.self, from: file)
        #expect(back == state)
        #expect(back.pace.seconds() == nil)
    }

    /// A post that waits for a photograph lets the next one go first, and nothing else moves.
    @Test
    func aPostThatWaitsLetsTheNextOnePass() {
        func post(_ id: String, day: Int) -> PostSpec {
            let start = Date(timeIntervalSince1970: 1_600_041_600 + Double(day) * 86_400 + 36_000)
            var post = PostSpec.sample(id: id, assetIDs: [id])
            post.captionInputs = CaptionInputs(
                startDate: start, endDate: start, season: .summer, assetCount: 1
            )
            post.captionInputs?.deviceTimeZoneIdentifier = "GMT"
            return post
        }
        func order(_ days: [Int], at place: Int, ready: Set<Int>) -> [String] {
            StreamingRevealPolicy.passing(
                days.enumerated().map { post("\($0)", day: $1) }, at: place, window: 2
            ) { ready.contains(Int($0.id)!) }.map(\.id)
        }
        #expect(order([1, 2, 3, 4, 5, 6], at: 3, ready: [0, 1, 2, 5]) == ["0", "1", "2", "5", "3", "4"])
        #expect(order([1, 2, 3, 4, 5, 6], at: 3, ready: [0, 1, 2]) == ["0", "1", "2", "3", "4", "5"])
        // Not beside its own day, if another can go.
        #expect(order([1, 2, 3, 4, 3, 6], at: 3, ready: [0, 1, 2, 4, 5]) == ["0", "1", "2", "5", "3", "4"])
        #expect(order([1, 2, 3, 4, 3], at: 3, ready: [0, 1, 2, 4]) == ["0", "1", "2", "3", "4"])
        // In the first half, and before the twentieth, nobody meets what may be a hard day.
        #expect(order([1, 2, 3, 4, 5, 6], at: 1, ready: [0, 3]) == ["0", "1", "2", "3", "4", "5"])
        #expect(order([1, 2, 3, 4, 5, 6], at: 1, ready: [0, 2, 3]) == ["0", "2", "1", "3", "4", "5"])
        #expect(order([1, 2, 3], at: 3, ready: [0, 1, 2]) == ["0", "1", "2"])
        let long = Array(0..<60)
        #expect(order(long, at: 18, ready: [20]) == long.map(String.init))
        #expect(order(long, at: 20, ready: [22]).prefix(23).suffix(3) == ["22", "20", "21"])
        #expect(order(long, at: 20, ready: [29]) == long.map(String.init), "that one is far away")
    }

    /// A duplicate id in the appended window is filtered out; the lock must not then drift
    /// from the positions it has consumed.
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
        // The lock is a prefix, so it takes c and stops.
        #expect(advanced.revealedPostIDs == ["a", "b", "c"])
        #expect(
            Array(["a", "b", "c", "a", "d", "e"].prefix(
                advanced.revealedPostIDs.count))
                == advanced.revealedPostIDs
        )
    }

    /// The violation counter counts every shifted post, not only the first disagreement.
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

    /// A locked post the assembly no longer carries leaves without counting as a move.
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

    /// While the library is known incomplete (part of it still in iCloud), opening the
    /// feed must not freeze posts nobody has looked at. A partial library's opening can be
    /// a long run of one subject; frozen at open it is permanent, unfrozen it lasts one session.
    @Test
    func anIncompleteLibraryLocksNothingTheReaderHasNotReached() {
        let configuration = TuningConfiguration()
        #expect(configuration.streamingRevealIncompleteLibraryLookahead == 0)
        var state = StreamingRevealState()
        let assembly = (0..<20).map { "p\($0)" }
        // The feed is open and nothing is promised at the opening.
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

    /// A complete library keeps twelve posts of margin, applied the moment the gate opens.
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

    /// A zero margin locks nothing. A floor of one would freeze the opening post before
    /// anyone has seen it.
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

    /// `FeedView`'s pager activates the visible post on `onAppear`, before any gesture.
    /// At lookahead 0 that must not lock the opener: `seenDepth` never falls, so the
    /// position would be promised to an assembly built without part of the library.
    @Test
    func launchingTheAppDoesNotLockTheOpenerWhileTheLibraryIsIncomplete() {
        let configuration = TuningConfiguration()
        let assembly = (0..<20).map { "p\($0)" }
        var state = StreamingRevealState()
        state.isOpen = true

        // The app opens and nothing has been read.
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

        // The deferred pass may still rewrite position 0.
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

        // The first page turn starts the lock and locks the post turned away from too.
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

    /// After one real page turn, a rebuild's re-activation of the visible post locks
    /// through it, clamped to one past the turns, so the post being read never moves and
    /// unread posts are not promised.
    @Test
    func anActivationAfterTheFirstTurnLocksThePostUnderTheReadersEyes() {
        let configuration = TuningConfiguration()
        let assembly = (0..<20).map { "p\($0)" }
        var state = StreamingRevealState()
        state.isOpen = true
        // A page turn: the reader is two posts in.
        state = StreamingRevealPolicy.recordSeen(
            state: state,
            depth: 2,
            assembledQueueIDs: assembly,
            publishedDepth: 100,
            configuration: configuration,
            libraryIsComplete: false
        )
        #expect(state.seenDepth == 2)
        // A rebuild moves the pager to the next post, which is on screen and must lock.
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
        // A reconciliation that lands deeper is clamped to one past the turns.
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

    /// With a real lookahead margin the opener is frozen at open, so `recordActivated`
    /// must behave exactly as `recordSeen`.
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

    /// On a first open, the posts the feed opened with are kept, read or not. Everything
    /// past them stays free to improve.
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

    /// A library with six posts opens on six.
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
            StreamingRevealState(), assembledQueueIDs: assembly, publishedDepth: 5
        )
        #expect(state.revealedPostIDs.count == 5)
        state = StreamingRevealPolicy.recordSeen(
            state: state, depth: 30, assembledQueueIDs: assembly,
            publishedDepth: 5, configuration: TuningConfiguration()
        )
        #expect(state.seenDepth == 5)
        #expect(state.revealedPostIDs.count == 5)
    }

    /// The feed opens before the last posts of its opening are read. The next arrangement keeps
    /// those too, and nobody is promised a picture that was not read.
    @Test
    func whatNobodyHadReadOfTheOpeningIsKept() throws {
        let assembly = (0..<40).map { "p\($0)" }, promised = DeviceFeedDefaults.openingPosts
        func advanced(_ state: StreamingRevealState, _ queue: [String], read: Int) -> StreamingRevealState {
            StreamingRevealPolicy.advance(
                state: state, assembledQueueIDs: queue, publishedDepth: read,
                configuration: TuningConfiguration(), libraryIsComplete: false
            )
        }
        let opened = StreamingRevealPolicy.open(
            StreamingRevealState(), assembledQueueIDs: assembly, publishedDepth: 5
        )
        #expect(opened.revealedPostIDs == Array(assembly.prefix(5)))
        #expect(opened.keptPostIDs == Array(assembly.prefix(promised)))
        // It is written down while the app is away.
        #expect(try JSONDecoder().decode(
            StreamingRevealState.self, from: JSONEncoder().encode(opened)
        ) == opened)
        // One of them turned out to be nothing to show. The others are promised as they are read.
        let left = assembly.filter { $0 != "p5" }
        #expect(advanced(opened, left, read: 5).keptPostIDs == Array(left.prefix(promised - 1)))
        #expect(advanced(opened, assembly, read: 7).revealedPostIDs == Array(assembly.prefix(7)))
        let all = advanced(opened, assembly, read: 40)
        #expect(all.revealedPostIDs == Array(assembly.prefix(promised)))
        #expect(all.comingPostIDs.isEmpty && all.violationCount == 0)
        #expect(StreamingRevealPolicy.afterQueueRetirement(opened)?.keptPostIDs == [])
    }

    /// A quick reader meets a later post before the rest of the opening has been read. It is
    /// theirs from then on, and the next arrangement keeps the opening behind it.
    @Test
    func aPostThatWasReadyFirstStandsBeforeTheRestOfTheOpening() {
        let assembly = (0..<40).map { "p\($0)" }, promised = DeviceFeedDefaults.openingPosts
        let opened = StreamingRevealPolicy.open(
            StreamingRevealState(), assembledQueueIDs: assembly, publishedDepth: 5
        )
        let early = assembly[promised + 1]
        let passed = assembly.prefix(5) + [early] + assembly.dropFirst(5).filter { $0 != early }
        let met = StreamingRevealPolicy.recordSeen(
            state: opened, depth: 6, assembledQueueIDs: Array(passed),
            publishedDepth: 6, configuration: TuningConfiguration(), libraryIsComplete: false
        )
        #expect(met.revealedPostIDs == Array(passed.prefix(6)))
        #expect(met.keptPostIDs == Array(passed.prefix(promised + 1)))
        #expect(met.violationCount == 0)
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

    /// The reader went on to `b` while a rebuild asked only to keep `a` was running, and
    /// it told b's photographs again in another post.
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

    /// A locked retained queue must come out of the next rerun as an ordered prefix of the
    /// new feed: discretionary repairs may not evict locked posts and let the generator
    /// rebuild them further down.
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
        // The lock is tested under one rules epoch; state carried across an epoch bump
        // retires by design (`stream.rulesEpoch`).
        second.feedState.rulesEpoch = PipelineRules.epoch
        // The repair waiver covers only what the reader has been shown
        // (`rank.lockIsTheSeenPrefix`), so a test of a fully read feed needs an open reveal
        // holding every locked id.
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
        // And a post that did leave may never come back somewhere else.
        let positions = Dictionary(
            rerun.state.queue.enumerated().map { ($1.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for (index, id) in survivors.enumerated() {
            #expect(positions[id] == index)
        }

        // The eviction pinned directly: when the queue compresses because a post lost its
        // media, two locked posts can become neighbours, and repair must not throw out one
        // the reader has read for adjacency, telling-limit or recipe reasons.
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

        // Turned off, the same input loses it.
        var unprotected = withRepeat
        unprotected.configuration.streamingLockIsAPromise = false
        let repaired = ReplayPipeline.run(unprotected)
        #expect(!repaired.state.queue.contains { $0.id == repeated.id })
    }

    /// The run retires a retained queue whole when its state was minted under older rules,
    /// and stamps the current `rulesEpoch` on the result. The app's carry to disk must keep
    /// that stamp, or every rerun retires the queue being read and prunes the locked prefix.
    ///
    /// The carry lives in Core (`FeedState.carryingPipelineResult`) because `ReplayApp` is
    /// not a package target; this drives two passes across it. It holds only while the app
    /// calls that function rather than copying fields by hand. The control at the bottom is
    /// such a hand copy, proof that the test fails without the stamp.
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

        // Pass one: half the library scored, with no epoch, as on a first install.
        var partial = base
        partial.signals = signals.filter {
            (Int($0.key.split(separator: "-")[1]) ?? 0) < 13
        }
        let first = ReplayPipeline.run(partial)
        let locked = first.state.queue
        #expect(locked.count >= 4)
        #expect(first.state.rulesEpoch == PipelineRules.epoch)

        // What the app persists between passes, for a reader who walked the whole feed. With
        // the reveal retired, the banked `wasSeen` tellings are the only evidence of reading.
        let persisted = TellingHistory.markSeen(
            throughDepth: first.state.queue.count,
            in: FeedState().carryingPipelineResult(first.state)
        )
        #expect(persisted.rulesEpoch == PipelineRules.epoch)
        #expect(persisted.streamingReveal == nil)

        // Pass two: the rest of the library arrives under the same rules, so the retained
        // queue is not retired.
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

        // Control: a hand copy of three fields without the epoch loses the reader's prefix.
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

    /// The reader came to a post while the feed was arranged again without it. What the new one
    /// tells of that day goes behind the next ones.
    @Test
    func aRebuildDoesNotTellADayAgainRightBehindIt() {
        func post(_ id: String, day: Int, days: Int = 1) -> PostSpec {
            let start = Date(timeIntervalSince1970: 1_600_041_600 + Double(day) * 86_400 + 36_000)
            var post = PostSpec.sample(id: id, assetIDs: [id])
            post.captionInputs = CaptionInputs(
                startDate: start, endDate: start.addingTimeInterval(Double(days - 1) * 86_400), season: .summer,
                assetCount: 1
            )
            post.captionInputs?.deviceTimeZoneIdentifier = "GMT"
            return post
        }
        func order(_ queue: [PostSpec], behind fixed: Int, window: Int = 2) -> [String] {
            StreamingRevealPolicy.spaced(queue, behind: fixed, window: window).map(\.id)
        }
        let queue = [
            post("a", day: 1), post("b", day: 2), post("b again", day: 2), post("c", day: 3), post("a again", day: 1),
            post("d", day: 4),
        ]
        #expect(order(queue, behind: 2) == ["a", "b", "c", "a again", "b again", "d"])
        // What was reached stays where it is, and nothing is said of a feed nobody reads yet.
        #expect(order(queue, behind: 3).prefix(3) == ["a", "b", "b again"])
        #expect(order(queue, behind: 0) == queue.map(\.id))
        // Where there is nothing else it comes all the same.
        #expect(order([post("a", day: 1), post("a again", day: 1)], behind: 1) == ["a", "a again"])
        // A week holds many days.
        let week = [post("a", day: 1), post("week", day: 0, days: 7), post("b", day: 2)]
        #expect(order(week, behind: 1) == ["a", "week", "b"])
    }

    /// `repairRetainedQueue` waives the telling limit, recipe dedup, per-asset cap, hero
    /// fraction, adjacency and cooldown for protected ids, because nothing the reader has
    /// read is repaired. The app locks the whole queue on settled passes, so the waiver
    /// has to stop at the read prefix.
    ///
    /// The same repeated recipe is placed inside the read prefix, where it stays, and at
    /// the unread bottom, where the guards take it.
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
        // Three posts read, then the reader stopped.
        rerun.feedState.streamingReveal = openState(
            locked: [locked[0].id, locked[1].id, readAgain.id],
            seenDepth: 3
        )
        let output = ReplayPipeline.run(rerun)
        let ids = output.state.queue.map(\.id)
        #expect(Array(ids.prefix(3)) == [locked[0].id, locked[1].id, readAgain.id])
        #expect(!ids.contains(unreadAgain.id))

        // The same queue read to the bottom keeps both. This is also what the disabled switch
        // restores.
        var readWhole = rerun
        readWhole.feedState.streamingReveal = openState(
            locked: rerun.feedState.queue.map(\.id),
            seenDepth: rerun.feedState.queue.count
        )
        let wholeIDs = ReplayPipeline.run(readWhole).state.queue.map(\.id)
        #expect(wholeIDs.contains(unreadAgain.id))
    }

    /// The last rebuild of a scan takes long, and somebody reads on meanwhile. What joined
    /// the posts they came to since goes out again; what lies ahead of them keeps it.
    @Test
    func whatWasReachedMeanwhileStaysAsItWasSeen() {
        let shown = ["a", "b", "c", "d"].map { streamingRevealPost(id: $0) }
        let rebuilt = shown.map { post in
            var post = post
            post.orderedAssetIDs.insert("new-\(post.id)", at: 1)
            return post
        }
        func unchanged(_ state: StreamingRevealState) -> [String] {
            let after = StreamingRevealPolicy.withoutCompany(
                forReached: shown, in: rebuilt, state: state
            )
            #expect(after.map(\.id) == rebuilt.map(\.id))
            return zip(after, shown).filter { $0 == $1 }.map(\.1.id)
        }
        #expect(unchanged(openState(locked: ["a", "b", "c", "d"], seenDepth: 3)) == ["a", "b", "c"])
        #expect(unchanged(openState(locked: ["a", "b", "c", "d"], seenDepth: 0)) == ["a"])
        #expect(unchanged(StreamingRevealState()).isEmpty)
        // One that lost a picture because it may not be shown is not brought back.
        var refused = shown[0]
        refused.orderedAssetIDs = ["other"]
        #expect(StreamingRevealPolicy.withoutCompany(
            forReached: shown, in: [refused], state: openState(locked: ["a"], seenDepth: 1)
        ) == [refused])
    }

    /// `RuleSwitches` reads `REPLAY_DISABLE` once per process, so the disabled branch is
    /// exercised through the function the run calls. `rank.lockIsTheSeenPrefix` off puts
    /// the waiver back across the whole retained queue.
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

    /// While the reveal is alive it is the record of reading. Once it retires, the only
    /// durable trace is the banked telling's `wasSeen`, written by `markSeen` on a page
    /// turn. `lastShownPositions` is not evidence: the run rewrites it from queue positions.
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

        // Settled feed with nothing banked as reached: positions and ranking's own tellings
        // say nothing.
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

/// A half-scored library and the feed it minted: 26 days, five frames each.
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
