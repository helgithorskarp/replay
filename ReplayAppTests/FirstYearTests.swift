#if DEBUG
import os
import Photos
import ReplayCore
import XCTest
@testable import Replay

/// How far back the feed goes. The reader chooses a year, and the feed is made anew
/// without anything being forgotten.
final class FirstYearTests: XCTestCase {
    private static func day(_ year: Int, _ month: Int = 6) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: 15))!
    }

    /// The first moment of it.
    private static func start(_ year: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year))!
    }

    /// A finished feed with a post of one photograph for each of these days.
    @MainActor
    private func makeModel(_ days: [Date]) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        for (index, day) in days.enumerated() {
            let id = "photo-\(index)"
            state.assets.append(AssetRecord(stableID: id, creationDate: day))
            state.signals[id] = VisionSignals(assetID: id, aestheticScore: 0.5, featureVector: [1])
            state.checkpoint.scoredAssetIDs.insert(id)
            state.feedState.queue.append(PostSpec(
                id: "post-\(index)", archetype: .heroShot, orderedAssetIDs: [id], cropRects: [:],
                headline: "", subhead: "", trackID: "track", seed: 1,
                provenance: PostProvenance(
                    lens: .hero, clusterID: "\(index)", candidateID: "\(index)"
                ),
                cohesionScore: 1
            ))
        }
        state.checkpoint.lastCompletedAt = .now
        state.feedState.rulesEpoch = PipelineRules.epoch
        model.replacePersistedStateForTesting(state)
        model.phase = .ready
        addTeardownBlock { @MainActor in
            model.pendingSaveTask?.cancel()
            model.pendingReaderSave?.cancel()
        }
        return model
    }

    /// Chooses a year, and calls the pass off that this began before it runs.
    @MainActor
    @discardableResult
    private func begin(_ model: AppModel, with year: Date?) -> IndexReason? {
        model.begin(with: year)
        defer { model.passLaunchInFlight = nil }
        return model.passLaunchInFlight
    }

    @MainActor
    func testTheYearsOfferedAreTheLibrarysOwn() {
        let model = makeModel([
            Date(timeIntervalSince1970: 0), Self.day(2019), Self.day(2021), Self.day(2021, 9),
            Self.day(2024),
        ])
        // The first is the beginning, and one without a date belongs to no year.
        XCTAssertEqual(model.yearsToBeginWith, [Self.start(2024), Self.start(2021)])
        XCTAssertNil(model.firstYear)
        XCTAssertEqual(makeModel([Self.day(2024), Self.day(2024, 9)]).yearsToBeginWith, [])
    }

    @MainActor
    func testAYearLeavesOutWhatWasTakenBefore() {
        let model = makeModel([Self.day(2019), Self.day(2020), Self.day(2021), Self.day(2022)])
        model.persisted.ioFailureReasons = [
            "photo-0": AppModel.deferredFetchReason, "photo-2": AppModel.deferredFetchReason,
        ]
        begin(model, with: Self.start(2021))
        XCTAssertEqual(model.firstYear, Self.start(2021))
        XCTAssertEqual(model.library.map(\.stableID), ["photo-2", "photo-3"])
        XCTAssertEqual(model.deferredAssetCount, 1, "nobody waits for the other")
        XCTAssertEqual(model.makePipelineInput().feedState.excludedDateRanges.count, 1)
        XCTAssertTrue(model.feedSummary.hasSuffix("from 1 of 2 photos since 2021"), model.feedSummary)

        // All that was ever learned is still there, and so is the way back.
        XCTAssertEqual(model.persisted.signals.count, 4)
        XCTAssertEqual(model.persisted.checkpoint.scoredAssetIDs.count, 4)
        XCTAssertEqual(model.yearsToBeginWith, [2022, 2021, 2020].map(Self.start))
        begin(model, with: nil)
        XCTAssertNil(model.firstYear)
        XCTAssertEqual(model.library.count, 4)
        XCTAssertEqual(model.deferredAssetCount, 2)
    }

    /// The feed is made anew. What the reader did to the old one is theirs.
    @MainActor
    func testAnotherYearIsAnotherFeedForTheSameReader() {
        let model = makeModel([Self.day(2019), Self.day(2021)])
        let first = model.persisted.feedState.queue[0]
        model.persisted.feedState.readerChoices.love(first, at: .now)
        model.persisted.feedState.likedPostIDs = ["post-0"]
        model.persisted.preferences.hiddenPostIDs = ["post-1"]

        XCTAssertNil(begin(model, with: nil), "that is what they have")
        XCTAssertEqual(model.phase, .ready)
        XCTAssertFalse(model.savedFeedIsRetired)

        XCTAssertEqual(begin(model, with: Self.start(2021)), .exclusionsChanged)
        XCTAssertEqual(model.phase, .indexing)
        XCTAssertTrue(model.savedFeedIsRetired)
        XCTAssertEqual(model.lovedPosts.map(\.id), ["post-0"], "from before that year")
        XCTAssertEqual(model.persisted.preferences.hiddenPostIDs, ["post-1"])
    }

    /// A first feed that is still being made is begun again with its first chapter.
    @MainActor
    func testAFirstFeedBeginsAgain() {
        let model = makeModel([Self.day(2019), Self.day(2021)])
        model.persisted.checkpoint.lastCompletedAt = nil
        var reveal = StreamingRevealState()
        reveal.isOpen = true
        model.persisted.feedState.streamingReveal = reveal
        begin(model, with: Self.start(2021))
        XCTAssertTrue(model.isMakingFirstChapter)
        XCTAssertEqual(model.persisted.feedState.queue, [])
    }

    /// An arrangement takes a second or two, and the reader may choose meanwhile.
    @MainActor
    func testAnArrangementOfOtherYearsIsNotShown() {
        let model = makeModel([Self.day(2019), Self.day(2021)])
        let output = ReplayPipeline.run(model.makePipelineInput())
        begin(model, with: Self.start(2021))
        model.apply(output)
        XCTAssertTrue(model.savedFeedIsRetired)
        XCTAssertEqual(model.phase, .indexing)
    }

    @MainActor
    func testWhatRunsIsCalledOffForIt() async {
        let model = makeModel([Self.day(2019), Self.day(2021)])
        model.photoAuthorization = .denied
        let night = model.nightPass()
        XCTAssertEqual(model.indexTask, night, "or nobody could call it off")
        await night.value
    }

    /// Photos does not answer, and the pass is given up. There is still a feed to be made,
    /// and whoever comes back must not stay on the wait.
    @MainActor
    func testAFeedIsStillOwedWhenThePhotoLibraryNeverAnswered() async throws {
        let model = makeModel([Self.day(2019), Self.day(2021)])
        model.persistence = AppPersistence(root: FileManager.default.temporaryDirectory
            .appending(path: "year-\(UUID().uuidString)"))
        model.photoAuthorization = .authorized
        AppModel.libraryAnswersWithin = .milliseconds(100)
        defer { AppModel.libraryAnswersWithin = .seconds(60) }
        // The pass stands still before it has the list of the library.
        let isSilent = OSAllocatedUnfairLock(initialState: true)
        model.embeddingLoad = Task {
            while isSilent.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(10)) }
        }
        model.begin(with: Self.start(2021))
        XCTAssertNotNil(model.passWatchdogTask, "or nobody notices")
        XCTAssertFalse(
            model.persisted.checkpoint.hasDeferredLibraryChange,
            "a pass that finds it there arranges everything twice"
        )
        for _ in 0..<100 where !model.isIndexing { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(model.isIndexing)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(model.passHasReadTheLibrary)
        XCTAssertTrue(model.isBehind, "opened again, it is asked for")

        let passes = model.passesEnteredThisProcess
        model.lastPassHeartbeat = .now - .seconds(130)
        model.ensurePassAlive()
        isSilent.withLock { $0 = false }
        for _ in 0..<500 where model.passesEnteredThisProcess == passes {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertGreaterThan(model.passesEnteredThisProcess, passes, "a wait that nobody ends")
        model.passGeneration &+= 1
        model.passWatchdogTask?.cancel()
        model.indexTask?.cancel()
    }

    /// Killed right after the choice: the index still has the old feed.
    @MainActor
    func testTheChoiceSurvivesAKill() {
        let model = makeModel([Self.day(2019), Self.day(2021)])
        var saved = model.persisted
        begin(model, with: Self.start(2021))
        let choice = ReaderPart(of: model.persisted)
        choice.restore(into: &saved, indexSurvived: true)
        XCTAssertTrue(PipelineRules.retiresQueue(saved.feedState))

        // And a feed that was made for it is not made twice.
        model.persisted.feedState.rulesEpoch = PipelineRules.epoch
        saved = model.persisted
        ReaderPart(of: saved).restore(into: &saved, indexSurvived: true)
        XCTAssertFalse(PipelineRules.retiresQueue(saved.feedState))
    }

    /// Chosen at home, and read on the other side of the world.
    func testTheYearIsTheSameInEveryTimeZone() throws {
        for chosen in [-12, 0, 14] {
            var home = Calendar(identifier: .gregorian)
            home.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: chosen * 3_600))
            let start = try XCTUnwrap(home.date(from: DateComponents(year: 2023)))
            for read in [-12, 0, 14] {
                var there = home
                there.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: read * 3_600))
                let year = AppModel.year(after: AppModel.everything(before: start), calendar: there)
                XCTAssertEqual(try there.component(.year, from: XCTUnwrap(year)), 2023)
            }
        }
    }

    /// It can only be shown again once its year is. Until then it stays where it can be found.
    @MainActor
    func testAHiddenPostFromBeforeTheYearStaysHidden() throws {
        let model = makeModel([Self.day(2019), Self.day(2021), Self.day(2021, 7)])
        let old = model.persisted.feedState.queue[0]
        model.hide(post: old)
        model.neverShowMedia(in: model.persisted.feedState.queue[0])
        begin(model, with: Self.start(2021))
        let item = try XCTUnwrap(model.hiddenItems.first { $0.id == "story:post-0" })
        model.showAgain(item)
        XCTAssertEqual(model.hiddenItems.count, 2)
        model.showAllHiddenAgain()
        XCTAssertEqual(model.hiddenItems.map(\.id), ["story:post-0"])
        XCTAssertEqual(model.persisted.preferences.hiddenPostIDs, ["post-0"])
        XCTAssertEqual(Set(model.persisted.feedState.queue.map(\.id)), ["post-1", "post-2"])

        begin(model, with: nil)
        model.showAgain(try XCTUnwrap(model.hiddenItems.first))
        XCTAssertTrue(model.hiddenItems.isEmpty)
        XCTAssertTrue(model.persisted.feedState.queue.contains { $0.id == "post-0" })
        model.refillTask?.cancel()
    }

    /// A post that runs over several years, and one of them is chosen. What is from then on can be
    /// shown again, and what is from before comes with its years.
    @MainActor
    func testAHiddenPostThatRunsOverTheYearCanBeShownAgain() throws {
        for (isNever, all) in [(false, false), (false, true), (true, false), (true, true)] {
            let model = makeModel([Self.day(2019), Self.day(2021), Self.day(2021, 9), Self.day(2022)])
            var long = model.persisted.feedState.queue[0]
            (long.id, long.archetype) = ("long", .photoDump)
            long.orderedAssetIDs = ["photo-0", "photo-1", "photo-2"]
            model.persisted.feedState.queue = [long, model.persisted.feedState.queue[3]]
            model.publishPersistedState()
            if isNever { model.neverShowMedia(in: long) } else { model.hide(post: long) }
            begin(model, with: Self.start(2021))
            let item = try XCTUnwrap(model.hiddenItems.first)
            XCTAssertFalse(item.isFromBefore, "two of the three are from then on")
            if all { model.showAllHiddenAgain() } else { model.showAgain(item) }
            model.refillTask?.cancel()
            XCTAssertTrue(model.hiddenItems.isEmpty)
            XCTAssertTrue(model.persisted.feedState.hiddenAssetIDs.isEmpty)
            let back = model.persisted.feedState.queue.first { $0.id == "long" }
            XCTAssertEqual(back?.orderedAssetIDs, ["photo-1", "photo-2"])
        }
    }

    /// The feed begins with a year, and somebody puts the date of a scan right in Photos, which
    /// is long before it. The scan leaves its post, and nothing else does.
    @MainActor
    func testAPictureThatIsFromBeforeTheYearNowLeavesItsPost() async {
        let model = makeModel((1...9).map { Self.day(2021, $0) })
        let one = model.persisted.feedState.queue[8]
        func post(_ id: String, _ numbers: [Int]) -> PostSpec {
            var post = one
            (post.id, post.archetype, post.trackID) = (id, .photoDump, "song of \(id)")
            post.orderedAssetIDs = numbers.map { "photo-\($0)" }
            let inputs = said(numbers)
            (post.captionInputs, post.headline) = (inputs, heading(inputs))
            return post
        }
        func said(_ numbers: [Int]) -> CaptionInputs {
            CaptionInputs(
                startDate: Self.day(2021, numbers.first! + 1), endDate: Self.day(2021, numbers.last! + 1),
                season: .spring, deviceTimeZoneIdentifier: TimeZone.current.identifier,
                assetCount: numbers.count
            )
        }
        func heading(_ inputs: CaptionInputs) -> String {
            TimePlaceCaption.write(inputs: inputs).copy.headline
        }
        model.persisted.feedState.queue = [
            post("long", [0, 1, 2, 3]), post("two", [4, 5]), post("scans", [6, 7]), one,
        ]
        model.persisted.feedState.excludedDateRanges = [AppModel.everything(before: Self.start(2020))]
        model.toggleLike(model.persisted.feedState.queue[0])
        model.publishPersistedState()
        var list = model.persisted.assets
        for at in [1, 4, 6, 7] { list[at].creationDate = Self.day(1985, at) }
        await model.reconcile(with: list)
        let queue = model.persisted.feedState.queue
        XCTAssertEqual(queue.map(\.id), ["long", "two", "post-8"])
        XCTAssertEqual(queue.map(\.orderedAssetIDs), [
            ["photo-0", "photo-2", "photo-3"], ["photo-5"], ["photo-8"],
        ])
        XCTAssertEqual(queue[0].trackID, "song of long")
        XCTAssertTrue(model.isLiked(queue[0]))
        // The one with the heart says its own days, though the whole of it is kept with the heart.
        for (post, numbers) in [(queue[0], [0, 2, 3]), (queue[1], [5])] {
            XCTAssertEqual(post.captionInputs?.startDate, said(numbers).startDate, post.id)
            XCTAssertEqual(post.captionInputs?.endDate, said(numbers).endDate, post.id)
            XCTAssertEqual(post.headline, heading(said(numbers)), post.id)
        }

        // Another year is another feed. What is left of the old one is as it was.
        let late = makeModel([Self.day(2019), Self.day(2021), Self.day(2022)])
        var over = late.persisted.feedState.queue[0]
        (over.id, over.archetype, over.orderedAssetIDs) = ("over", .photoDump, ["photo-0", "photo-1"])
        late.persisted.feedState.queue = [over, late.persisted.feedState.queue[2]]
        begin(late, with: Self.start(2021))
        late.applyCropHintsAndHardFilters()
        XCTAssertEqual(late.persisted.feedState.queue.map(\.id), ["post-2"])
    }

    /// The posts of that year are there, one tap away in Settings. One from before it is not.
    @MainActor
    func testHiddenPostsOfTheYearAreTheReason() {
        let model = makeModel([Self.day(2019), Self.day(2021)])
        model.hide(post: model.persisted.feedState.queue[0])
        begin(model, with: Self.start(2021))
        let last = model.persisted.feedState.queue[0]
        model.persisted.feedState.queue = []
        XCTAssertEqual(model.emptyFeed, .nothingSince)
        model.persisted.feedState.queue = [last]
        model.hide(post: last)
        model.refillTask?.cancel()
        XCTAssertEqual(model.emptyFeed, .allHidden)
    }

    @MainActor
    func testNoPostSinceThenHasAWayBack() {
        let model = makeModel([Self.day(2019), Self.day(2021)])
        model.persisted.feedState.queue = []
        model.persisted.preferences.hiddenPostIDs = ["post-0"]
        model.persisted.ioFailureReasons = ["photo-0": AppModel.deferredFetchReason]
        begin(model, with: Self.start(2021))
        XCTAssertEqual(model.emptyFeed, .nothingSince)
        model.persisted.ioFailureReasons["photo-1"] = AppModel.deferredFetchReason
        model.persisted.signals["photo-1"] = nil
        XCTAssertEqual(model.emptyFeed, .inICloud(most: true))
    }
}
#endif
