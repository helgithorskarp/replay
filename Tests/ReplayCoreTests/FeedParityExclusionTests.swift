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

        // Unless one of them turns out to be somebody's papers. Then that picture goes,
        // and the rest of its post stays.
        var read = signals
        let paper = shown[2].orderedAssetIDs[0]
        read[paper]?.recognizedText = [RecognizedTextLine(
            text: "P<UTOEXAMPLE<<SAMPLE<<<<<<<<<<<<<<<<", confidence: 0.9
        )]
        let third = ReplayPipeline.run(input(
            assets: assets, signals: read, feedState: state,
            locked: true, finished: true
        ))
        let left = shown.compactMap { $0.keepingOnly { $0 != paper } }
        #expect(left.count == shown.count && left != shown)
        #expect(third.state.queue.prefix(left.count).map(\.id) == left.map(\.id))
        #expect(third.state.queue.prefix(left.count).map(\.orderedAssetIDs)
            == left.map(\.orderedAssetIDs))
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

    /// Other rules, or another year in Settings, make the feed anew. What stood in the old
    /// one is as welcome in the new one as anything else, and the plain posts it ended
    /// before stay out of the new one too.
    @Test
    func aFeedMadeAnewIsTheOneSomebodyElseWouldGet() {
        let (assets, signals) = library(days: 24)
        func made(_ state: FeedState, again: Bool) -> ReplayPipelineOutput {
            ReplayPipeline.run(input(
                assets: assets, signals: signals, feedState: state,
                locked: again, finished: again
            ))
        }
        func pictures(_ output: ReplayPipelineOutput) -> [[String]] {
            output.state.queue.map(\.orderedAssetIDs)
        }
        let first = made(FeedState(), again: false)
        #expect(first.state.queue.count > 5)
        // They read some of it before the update came.
        var old = TellingHistory.markSeen(throughDepth: 4, in: first.state)
        old.rulesEpoch = PipelineRules.epoch - 1
        #expect(pictures(made(old, again: true)) == pictures(first))

        // From some year on, and back to all of them.
        let years = [DateRange(start: .distantPast, end: assets[30].creationDate)]
        old.excludedDateRanges = years
        old.rulesEpoch = nil
        let since = made(old, again: true)
        #expect(pictures(since) == pictures(made(FeedState(excludedDateRanges: years), again: false)))
        #expect(since.state.queue.count > 5)
        var back = since.state
        back.excludedDateRanges = []
        back.rulesEpoch = nil
        #expect(pictures(made(back, again: true)) == pictures(first))

        // What they put away stays away, as from a feed that never held it.
        let victim = first.state.queue[1]
        var choices = ReaderChoices()
        choices.hide(HiddenChoice(post: victim, hiddenAt: .distantPast, isStory: true))
        choices.love(first.state.queue[2], at: .distantPast)
        old.excludedDateRanges = []
        old.hiddenPostIDs = [victim.id]
        old.readerChoices = choices
        #expect(pictures(made(old, again: true)) == pictures(made(
            FeedState(hiddenPostIDs: [victim.id], readerChoices: choices), again: false
        )))
    }

    /// Of a very large library only some occasions are told, and those already told wait
    /// for the others. In a feed made anew nothing has been told, whatever was read in the
    /// old one, or the very posts somebody has read could not come back.
    @Test
    func whatWasReadComesBackIntoAFeedMadeAnew() {
        let (assets, signals) = library(days: 24)
        func made(_ state: FeedState, again: Bool) -> ReplayPipelineOutput {
            var given = input(
                assets: assets, signals: signals, feedState: state,
                locked: again, finished: again
            )
            given.configuration.postGenerationMaximumClusters = 12
            given.configuration.postGenerationClusterCeiling = 12
            return ReplayPipeline.run(given)
        }
        func pictures(_ output: ReplayPipelineOutput) -> [[String]] {
            output.state.queue.map(\.orderedAssetIDs)
        }
        let first = made(FeedState(), again: false)
        #expect(first.state.queue.count > 5)
        #expect(first.generationClusterIDs.count < first.cohesiveClusters.count)
        for depth in [first.state.queue.count / 3, first.state.queue.count] {
            var old = TellingHistory.markSeen(throughDepth: depth, in: first.state)
            old.rulesEpoch = PipelineRules.epoch - 1
            let again = made(old, again: true)
            #expect(pictures(again) == pictures(first))
            // It is still known what they have read: a visit begins with the rest.
            #expect(VisitOrder.readDates(
                queue: again.state.queue, tellingHistory: again.state.tellingHistory
            ).count >= depth)

            // One that is still being made is made in several goes, and only the first of
            // them finds the old rules.
            var draft = again.state
            draft.queue = []
            #expect(pictures(made(draft, again: false)) == pictures(first))

            // From some year on, and back to all of them.
            let years = [DateRange(start: .distantPast, end: assets[30].creationDate)]
            old.excludedDateRanges = years
            old.rulesEpoch = nil
            let since = made(old, again: true)
            #expect(pictures(since) == pictures(made(FeedState(excludedDateRanges: years), again: false)))
            var back = TellingHistory.markSeen(throughDepth: depth, in: since.state)
            back.excludedDateRanges = []
            back.rulesEpoch = nil
            #expect(pictures(made(back, again: true)) == pictures(first))
        }
    }

    /// A feed has a length, and whoever has all of it goes on taking photographs. Each new
    /// day finds its place behind it, and nothing old does.
    @Test
    func aFullFeedTakesInEveryNewDay() {
        let (assets, signals) = library(days: 24)
        func made(
            days: Int, around state: FeedState = FeedState(), limit: Int = 400, finished: Bool
        ) -> FeedState {
            var given = input(
                assets: Array(assets.prefix(days * 4)), signals: signals, feedState: state,
                locked: finished, finished: finished
            )
            given.configuration.maximumFeedPosts = limit
            return ReplayPipeline.run(given).state
        }
        // Full before everything that is worth it was told.
        let limit = made(days: 20, finished: false).queue.count - 4
        var state = made(days: 20, limit: limit, finished: false)
        #expect(state.queue.count == limit)
        #expect(made(days: 20, around: state, limit: limit, finished: true).queue == state.queue)
        for day in 21...24 {
            let next = made(days: day, around: state, limit: limit, finished: true)
            #expect(Array(next.queue.prefix(state.queue.count)) == state.queue)
            let new = next.queue.dropFirst(state.queue.count)
            #expect(!new.isEmpty)
            #expect(new.allSatisfy { $0.orderedAssetIDs.contains { $0.hasPrefix("fpx-\(day - 1)-") } })
            state = next
        }
        // Made anew it is a first feed again.
        state.rulesEpoch = nil
        #expect(made(days: 24, around: state, limit: limit, finished: true).queue.count <= limit)
    }

    /// Of a very large library only a part is arranged again for a new photograph. There
    /// the pictures of an old small camera stand among today's large ones.
    @Test
    func anOldSmallPictureStaysInTheFeedWhenAPartIsArranged() {
        var (assets, signals) = library(days: 24)
        for at in assets.indices {
            assets[at].pixelWidth = at < 48 ? 320 : 4_032
            assets[at].pixelHeight = at < 48 ? 240 : 3_024
        }
        var state = ReplayPipeline.run(input(assets: assets, signals: signals)).state
        let old = Set(assets.prefix(48).map(\.stableID))
        func isOld(_ post: PostSpec) -> Bool { !old.isDisjoint(with: post.orderedAssetIDs) }
        // Of those years the feed shows a single day.
        let day = state.queue.first(where: isOld)
        #expect(day != nil)
        state.queue.removeAll { isOld($0) && $0.id != day?.id }
        #expect(state.queue.count > 5)
        let shown = Set(state.queue.flatMap(\.orderedAssetIDs))
        let next = ReplayPipeline.run(input(
            assets: assets.filter { shown.contains($0.stableID) || !old.contains($0.stableID) },
            signals: signals, feedState: state, locked: true, finished: true
        ))
        #expect(Array(next.state.queue.prefix(state.queue.count)) == state.queue)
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
