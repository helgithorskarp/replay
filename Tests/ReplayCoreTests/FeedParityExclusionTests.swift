import Foundation
import Testing
@testable import ReplayCore

/// Hidden posts and unavailable media are inputs to the pipeline, so ranking picks
/// something else. These pin that the feed stays the same length, not merely that the
/// excluded post is gone.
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

    /// A settled feed is as visible as a streaming one, so the app sets
    /// `retainedQueueIsLocked` there too: late junk, dedupe and cohesion demotions may not
    /// remove a post the reader can see.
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

    /// An update can know better what a picture is. What it condemns leaves the feed that
    /// somebody already has, and everything else keeps its place.
    @Test
    func aFinishedFeedGivesUpAPictureOffAPageAndNothingElse() {
        var (assets, signals) = library(days: 24)
        // In a library without a single camera's name a missing one says nothing.
        for at in assets.indices { assets[at].hasCameraMetadata = true }
        let first = ReplayPipeline.run(input(assets: assets, signals: signals))
        let posts = first.state.queue
        #expect(posts.count > 5)
        let offAPage = Set(posts[posts.count / 2].orderedAssetIDs)
        for at in assets.indices where offAPage.contains(assets[at].stableID) {
            assets[at].coordinate = nil
            assets[at].hasCameraMetadata = false
            assets[at].pixelWidth = 1_200
            assets[at].pixelHeight = 900
        }

        let second = ReplayPipeline.run(input(
            assets: assets, signals: signals, feedState: first.state,
            locked: true, finished: true
        ))
        let had = Set(posts.map(\.id))
        let kept = posts.filter { offAPage.isDisjoint(with: $0.orderedAssetIDs) }.map(\.id)
        #expect(second.state.queue.map(\.id).filter(had.contains) == kept)
        #expect(second.state.queue.allSatisfy { offAPage.isDisjoint(with: $0.orderedAssetIDs) })
    }

    /// Hiding a post costs only that post: the ranker fills the slot.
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

    /// "Hide this post" is about the story, not about one arrangement of it. A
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

    /// Media that went away may not be carried by any post, and losing it must not cascade.
    /// The bound is at most one post, since condemning frames removes content. Each day holds
    /// twelve frames, more than one post's worth, so the ranker has something to re-cut; the
    /// claim is that the feed is re-planned, not filtered afterwards.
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

    /// New persisted fields are optional, so an older container still decodes.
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

    /// With an empty retained queue the returned state is the ranking just produced, opener
    /// guard and music sequencing included, so shipping `output.state.queue` is shipping the
    /// feed the harness scores.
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
