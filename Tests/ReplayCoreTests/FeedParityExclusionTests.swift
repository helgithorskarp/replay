import Foundation
import Testing
@testable import ReplayCore

/// The behaviour that had to SURVIVE deleting `AppModel.apply()`'s second
/// ranking pass.
///
/// That pass was a duplicate of `ReplayPipeline.run`'s own ranking, and it was
/// load-bearing for exactly one thing: it filtered the prepared posts by the
/// App's hidden-post and unavailable-media sets *before* ranking them, so a
/// dismissed post was REPLACED rather than leaving a hole. Everything else it
/// did was duplicated or worse — it ranked over the compact 64-d prints rather
/// than the sidecar's 768-d ones, and it discarded `OpenerGuard` and
/// `FeedCaptionVariety` along with the rest of Core's post-ranking work.
///
/// So the two sets moved into the pipeline input. These tests pin the part
/// that is easy to get wrong and impossible to see in coverage: not that the
/// excluded post is gone (any post-hoc filter does that) but that the feed is
/// the SAME LENGTH afterwards, because the ranker was told in time to pick
/// something else.
@Suite
struct FeedParityExclusionTests {
    /// A library with enough independent days that ranking has real
    /// alternatives to backfill with.
    private func library(
        days: Int = 40,
        framesPerDay: Int = 4
    ) -> ([AssetRecord], [String: VisionSignals]) {
        let start = fpxDate(2023, 1, 1)
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for day in 0..<days {
            for frame in 0..<framesPerDay {
                let id = "fpx-\(day)-\(frame)"
                assets.append(
                    AssetRecord(
                        stableID: id,
                        creationDate: start.addingTimeInterval(
                            Double(day) * 5 * 86_400 + Double(frame) * 600
                        ),
                        coordinate: Coordinate(latitude: 64.14, longitude: -21.94),
                        timeZoneIdentifier: "Atlantic/Reykjavik"
                    )
                )
                signals[id] = VisionSignals(
                    assetID: id,
                    aestheticScore: 0.5 + Double((day * 4 + frame) % 30) / 60,
                    faceRects: frame == 0
                        ? [NormalizedRect(x: 0.4, y: 0.3, width: 0.2, height: 0.2)]
                        : [],
                    sceneLabels: [SceneLabel("city", confidence: 0.8)],
                    featureVector: [Double(day) / 40, Double(frame) / 4]
                )
            }
        }
        return (assets, signals)
    }

    private func input(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        feedState: FeedState = FeedState(),
        unavailable: Set<String> = [],
        locked: Bool = false,
        finished: Bool = false
    ) -> ReplayPipelineInput {
        ReplayPipelineInput(
            assets: assets,
            signals: signals,
            referenceDate: fpxDate(2026, 1, 1),
            deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt,
            namedPlaces: [:],
            musicTracks: [fpxTrack()],
            feedState: feedState,
            seed: DeviceFeedDefaults.feedSeed,
            visionScoringComplete: true,
            retainedQueueIsLocked: locked,
            retainedQueueIsFinished: finished,
            unavailableAssetIDs: unavailable
        )
    }

    /// THE PROMISE THE APP USED TO KEEP BY ITSELF.
    ///
    /// `apply()` had a branch that ignored Core's repaired queue and kept
    /// `persisted.feedState.queue` verbatim whenever the reader could see it,
    /// so that late junk, dedupe and cohesion demotions could not yank a post
    /// out from under them. Shipping Core's queue means that promise has to be
    /// made to Core instead — which is what `retainedQueueIsLocked` says. It
    /// was only ever set for the streaming reveal before; a settled feed is
    /// just as visible, so the App now sets it there too. This pins the
    /// behaviour that swap depends on.
    @Test
    func aLockedRetainedQueueSurvivesARerunAsAnOrderedPrefix() {
        let (assets, signals) = library()
        let first = ReplayPipeline.run(input(assets: assets, signals: signals))
        #expect(first.state.queue.count > 5)
        let shown = first.state.queue.map(\.id)

        let second = ReplayPipeline.run(
            input(assets: assets, signals: signals, feedState: first.state, locked: true)
        )
        #expect(Array(second.state.queue.map(\.id).prefix(shown.count)) == shown)
    }

    /// A finished feed is read in the order the visit gave it, which is not
    /// the order it was ranked in, and part of it has never been read. New
    /// photographs may add to it and may take nothing out of it, wherever its
    /// posts stand.
    @Test
    func aFinishedFeedInAnyOrderLosesNothingToNewPhotographs() {
        let (assets, signals) = library(days: 24)
        let known = Set(assets.prefix(assets.count - 24).map(\.stableID))
        let first = ReplayPipeline.run(input(
            assets: assets.filter { known.contains($0.stableID) },
            signals: signals.filter { known.contains($0.key) }
        ))
        #expect(first.state.queue.count > 5)
        var state = first.state
        state.queue = state.queue.sorted { $0.id > $1.id }
        let shown = state.queue

        let second = ReplayPipeline.run(input(
            assets: assets, signals: signals, feedState: state,
            locked: true, finished: true
        ))
        #expect(Array(second.state.queue.prefix(shown.count)) == shown)
        #expect(second.state.queue.count > shown.count)
        for post in second.state.queue.dropFirst(shown.count) {
            #expect(!known.isSuperset(of: post.orderedAssetIDs))
        }

        // Unless one of them turns out to be somebody's papers.
        var read = signals
        let paper = shown[2].orderedAssetIDs[0]
        read[paper]?.recognizedText = [RecognizedTextLine(
            text: "P<UTOEXAMPLE<<SAMPLE<<<<<<<<<<<<<<<<", confidence: 0.9
        )]
        let third = ReplayPipeline.run(input(
            assets: assets, signals: read, feedState: state,
            locked: true, finished: true
        ))
        let left = shown.filter { !$0.orderedAssetIDs.contains(paper) }
        #expect(left.count < shown.count)
        #expect(Array(third.state.queue.prefix(left.count)) == left)
        #expect(!third.state.queue.contains {
            $0.orderedAssetIDs.contains(paper)
        })
    }

    /// THE ONE THE SECOND RANKING PASS USED TO BUY. Hiding a post must cost
    /// the reader that post and nothing else: the feed keeps its length,
    /// because the ranker filled the slot.
    @Test
    func hidingAPostBackfillsItsSlotRatherThanLeavingAHole() {
        let (assets, signals) = library()
        let baseline = ReplayPipeline.run(input(assets: assets, signals: signals))
        #expect(baseline.state.queue.count > 5)
        let victim = baseline.state.queue[2]

        var state = FeedState()
        state.hiddenPostIDs = [victim.id]
        let after = ReplayPipeline.run(
            input(assets: assets, signals: signals, feedState: state)
        )

        #expect(!after.state.queue.contains { $0.id == victim.id })
        // The slot was refilled, not dropped.
        #expect(after.state.queue.count == baseline.state.queue.count)
    }

    /// "Hide this story" is about the story, not about one arrangement of it. A
    /// day holds enough photographs for several tellings, and none of them may
    /// walk into the slot the reader just emptied.
    @Test
    func noOtherTellingOfAHiddenStoryTakesItsPlace() {
        let (assets, signals) = library(framesPerDay: 12)
        let baseline = ReplayPipeline.run(input(assets: assets, signals: signals))
        for victim in baseline.state.queue.prefix(4) {
            var state = FeedState()
            state.hiddenPostIDs = [victim.id]
            state.readerChoices.hide(HiddenChoice(
                post: victim, hiddenAt: .distantPast, isStory: true
            ))
            let after = ReplayPipeline.run(
                input(assets: assets, signals: signals, feedState: state)
            )
            let hidden = Set(victim.orderedAssetIDs)
            #expect(!after.state.queue.isEmpty)
            for post in after.state.queue {
                #expect(
                    post.orderedAssetIDs.count(where: hidden.contains) * 2
                        < post.orderedAssetIDs.count
                )
            }
        }
    }

    /// Media that went away has to behave the same way: no post may carry it,
    /// and losing it must not cascade into a shorter feed.
    ///
    /// The bound is "at most one post", not "exactly as many": unlike hiding a
    /// post, condemning its frames genuinely removes content, so if those
    /// frames were the only thing a day held there is nothing left to tell.
    /// The day has to hold MORE than one post's worth for the ranker to have
    /// something to re-cut, and the real claim is checked directly below — the
    /// feed is RE-PLANNED, not post-filtered.
    ///
    /// Six a day was that number until 0821, when the day began pooling its
    /// own loose frames into its telling (wave G, G0) and one post came to
    /// hold the whole six — leaving nothing behind, so the re-plan had nothing
    /// to prove itself on. Twelve restores the fixture's premise; the claim is
    /// unchanged.
    @Test
    func unavailableMediaIsBarredAndItsSlotBackfilled() {
        let (assets, signals) = library(framesPerDay: 12)
        let baseline = ReplayPipeline.run(input(assets: assets, signals: signals))
        let victim = baseline.state.queue[3]
        let gone = Set(victim.orderedAssetIDs)

        let after = ReplayPipeline.run(
            input(assets: assets, signals: signals, unavailable: gone)
        )

        for post in after.state.queue {
            #expect(post.orderedAssetIDs.allSatisfy { !gone.contains($0) })
        }
        #expect(after.state.queue.count >= baseline.state.queue.count - 1)

        // Re-planned rather than post-filtered: a post-hoc delete could only
        // ever yield a subset of the baseline's recipes.
        func recipes(_ output: ReplayPipelineOutput) -> Set<String> {
            Set(output.state.queue.map { $0.orderedAssetIDs.sorted().joined(separator: ",") })
        }
        #expect(!recipes(after).subtracting(recipes(baseline)).isEmpty)
    }

    /// A hidden post already sitting in the retained queue leaves it, even
    /// though the retained queue is otherwise a promise.
    @Test
    func hiddenPostLeavesTheRetainedQueue() {
        let (assets, signals) = library()
        let first = ReplayPipeline.run(input(assets: assets, signals: signals))
        let victim = first.state.queue[1]

        var state = first.state
        state.hiddenPostIDs = [victim.id]
        let after = ReplayPipeline.run(
            input(assets: assets, signals: signals, feedState: state)
        )
        #expect(!after.state.queue.contains { $0.id == victim.id })
    }

    /// `nil` and "no posts hidden" must be the same run. Anything else would
    /// mean a state persisted before the field existed decodes into a
    /// different feed than the same state written today.
    @Test
    func nilHiddenPostIDsIsTheSameAsEmpty() {
        let (assets, signals) = library()
        var empty = FeedState()
        empty.hiddenPostIDs = []
        let withNil = ReplayPipeline.run(input(assets: assets, signals: signals))
        let withEmpty = ReplayPipeline.run(
            input(assets: assets, signals: signals, feedState: empty)
        )
        #expect(withNil.state.queue.map(\.id) == withEmpty.state.queue.map(\.id))
    }

    /// THE LAW: new persisted fields are Optional, so a container written by
    /// the shipped build still decodes.
    @Test
    func feedStateDecodesWithoutHiddenPostIDs() throws {
        let legacy = """
        {"queue":[],"tellingHistory":{},"likedPostIDs":[],"hiddenAssetIDs":[],
         "excludedDateRanges":[],"lastShownPositions":{}}
        """
        let decoded = try JSONDecoder().decode(
            FeedState.self, from: Data(legacy.utf8)
        )
        #expect(decoded.hiddenPostIDs == nil)
        #expect((decoded.hiddenPostIDs ?? []).isEmpty)
    }

    /// The invariant `AppModel.apply()` now rests on: with an empty retained
    /// queue, the state the pipeline returns IS the ranking it just produced —
    /// opener guard, caption variety and music sequencing included. If these
    /// two ever diverge, shipping `output.state.queue` stops meaning shipping
    /// the feed the harness scores.
    @Test
    func shippedQueueIsExactlyTheRankedFeedOnAColdStart() {
        let (assets, signals) = library()
        let output = ReplayPipeline.run(input(assets: assets, signals: signals))
        #expect(output.state.queue.map(\.id) == output.rankingResult.posts.map(\.id))
        #expect(
            output.state.queue.map(\.headline)
                == output.rankingResult.posts.map(\.headline)
        )
    }
}

private func fpxTrack() -> MusicTrack {
    MusicTrack(
        id: "fpx-track",
        filename: "fpx-track.m4a",
        moodTags: ["warm", "night"],
        bpm: 105,
        energy: 0.6,
        valence: 0.6,
        loopable: true,
        license: "generated"
    )
}

private func fpxDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}
