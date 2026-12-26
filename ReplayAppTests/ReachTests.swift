#if DEBUG
import AVFoundation
import os
import ReplayCore
import XCTest
@testable import Replay

/// Photographs that are only in iCloud, from the look at their small copy to the
/// page they are on.
final class ReachTests: XCTestCase {
    private static let home = DeferredFetchGate.Reading(
        hasUnmeteredNetwork: true, hasExternalPower: false, hasEnoughBattery: true
    )
    private static let underground = DeferredFetchGate.Reading(
        hasUnmeteredNetwork: false, hasExternalPower: false, hasEnoughBattery: true
    )

    override func tearDown() async throws {
        await MainActor.run { DeferredFetchGate.shared.pretended = nil }
    }

    /// An iCloud that has everything but what is in `missing`, and a phone that has
    /// the large picture of nothing but what is in `here`.
    private final class Cloud: Sendable {
        let here: Set<String>
        let missing: Set<String>
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        init(here: Set<String> = [], missing: Set<String> = []) {
            self.here = here
            self.missing = missing
        }

        var pictures: PicturesToRead {
            PicturesToRead(
                photograph: { [self] id, mayFetch in
                    guard let picture = VisionAdapter.blankPicture() else { return nil }
                    if here.contains(id) { return .init(image: picture, wasFetched: false) }
                    guard mayFetch else { return nil }
                    asked.withLock { $0.append(id) }
                    return missing.contains(id) ? nil : .init(image: picture, wasFetched: true)
                },
                film: { [self] id, mayFetch in
                    if mayFetch { asked.withLock { $0.append(id) } }
                    return nil
                },
                copy: { _, _ in VisionAdapter.blankPicture() }
            )
        }
    }

    /// Posts of one photograph each, all of them judged and none of them read.
    @MainActor
    private func makeModel(
        _ ids: [String], copies: Set<String>, cloud: Cloud,
        mediaType: MediaType = .photo
    ) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        model.vision = VisionAdapter(reader: WordReader { _, _ in [] }, isInBackground: { false })
        model.picturesToRead = cloud.pictures
        var state = PersistedReplayState()
        for id in ids {
            state.assets.append(AssetRecord(
                stableID: id, creationDate: .now, mediaType: mediaType,
                pixelWidth: 3_000, pixelHeight: 4_000, hasCameraMetadata: true
            ))
            state.signals[id] = VisionSignals(
                assetID: id, aestheticScore: 0.5, featureVector: [1]
            )
            state.checkpoint.scoredAssetIDs.insert(id)
        }
        state.checkpoint.copies = copies
        state.checkpoint.lastCompletedAt = .now
        state.feedState.rulesEpoch = PipelineRules.epoch
        state.feedState.queue = ids.map(Self.post)
        model.replacePersistedStateForTesting(state)
        // It was made anew and is still being read, so nothing was on show.
        model.shownUnmeasuredAssetIDs = []
        addTeardownBlock { @MainActor in model.pendingSaveTask?.cancel() }
        return model
    }

    private static func post(of id: String) -> PostSpec {
        PostSpec(
            id: "post-\(id)", archetype: .montage, orderedAssetIDs: [id],
            cropRects: [:], headline: "Kitchen", subhead: "May 2, 2024",
            trackID: "track", seed: 1,
            provenance: PostProvenance(
                lens: .outing, clusterID: "cluster", candidateID: "candidate"
            ),
            cohesionScore: 1
        )
    }

    // MARK: Before a post is shown

    func testWordsAreOnlyReadOffAPictureThatIsLargeEnough() {
        // The copy of a photograph that is in iCloud.
        XCTAssertFalse(ReadablePicture.isEnough(480, of: 4_032, wanted: 1_024))
        XCTAssertTrue(ReadablePicture.isEnough(1_024, of: 4_032, wanted: 1_024))
        // The library rounds.
        XCTAssertTrue(ReadablePicture.isEnough(1_000, of: 4_032, wanted: 1_024))
        // One that was never larger is read as it is.
        XCTAssertTrue(ReadablePicture.isEnough(400, of: 400, wanted: 1_024))
    }

    @MainActor
    func testWithoutANetworkAPostStepsAsideAndItsPhotographWaits() async {
        DeferredFetchGate.shared.pretended = Self.underground
        let cloud = Cloud(here: ["b"])
        let model = makeModel(["a", "b", "c"], copies: ["a", "c"], cloud: cloud)
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertEqual(model.posts.map(\.id), ["post-b"])
        XCTAssertTrue(model.feedIsWhole, "nothing is on its way that somebody could wait for")
        XCTAssertEqual(model.deferredAssetCount, 2)
        XCTAssertNotNil(model.persisted.signals["a"], "what was seen in it is still true")
        XCTAssertEqual(cloud.asked.withLock { $0 }, [])
    }

    @MainActor
    func testOverWiFiThePictureIsFetchedAndReadBeforeItsPostIsShown() async {
        DeferredFetchGate.shared.pretended = Self.home
        let cloud = Cloud(here: ["b"])
        let model = makeModel(["a", "b", "c"], copies: ["a", "c"], cloud: cloud)
        XCTAssertTrue(model.posts.isEmpty)
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertEqual(model.posts.map(\.id), ["post-a", "post-b", "post-c"])
        XCTAssertEqual(model.deferredAssetCount, 0)
        XCTAssertEqual(cloud.asked.withLock { $0.sorted() }, ["a", "c"])
        XCTAssertNotNil(model.persisted.signals["a"]?.textReadLongestSide)
    }

    @MainActor
    func testAPictureThatDoesNotComeCostsItsPostAndNoOther() async {
        DeferredFetchGate.shared.pretended = Self.home
        let cloud = Cloud(missing: ["b"])
        let model = makeModel(["a", "b", "c"], copies: ["a", "b", "c"], cloud: cloud)
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertEqual(model.posts.map(\.id), ["post-a", "post-c"])
        XCTAssertNotNil(model.persisted.signals["b"])
        XCTAssertEqual(model.persisted.ioFailureReasons["b"], AppModel.failedFetchReason)
        XCTAssertTrue(model.outOfReachAssetIDs.contains("b"), "no other post is made of it")
    }

    /// Wi-Fi without internet. Every question takes seconds, and none of the
    /// photographs has done anything wrong.
    @MainActor
    func testADeadConnectionIsAskedAFewTimesOnly() async {
        DeferredFetchGate.shared.pretended = Self.home
        let ids = (0..<40).map { "away-\($0)" }
        let cloud = Cloud(missing: Set(ids))
        let model = makeModel(ids, copies: Set(ids), cloud: cloud)
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertLessThan(
            cloud.asked.withLock { $0.count },
            FetchesToRead.failedInARow + PicturesToRead.onTheirWay
                + DeviceFeedDefaults.visionScoringWidth
        )
        XCTAssertTrue(model.posts.isEmpty)
        XCTAssertEqual(model.deferredAssetCount, 40)
        XCTAssertEqual(model.emptyFeed, .inICloud(most: true))
    }

    /// Off its poster it was judged, and off its film it is read.
    @MainActor
    func testAClipWhoseFilmIsInICloudIsNotForgotten() async {
        DeferredFetchGate.shared.pretended = Self.underground
        let cloud = Cloud()
        let model = makeModel(["clip"], copies: ["clip"], cloud: cloud, mediaType: .video)
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertTrue(model.posts.isEmpty)
        XCTAssertNotNil(model.persisted.signals["clip"])
        XCTAssertEqual(model.deferredAssetCount, 1)
    }

    // MARK: One picture of a post

    /// A finished feed with one post. What is not in `unread` has long been read.
    @MainActor
    private func makePost(
        of ids: [String], unread: Set<String>, cloud: Cloud,
        words: [RecognizedTextLine] = []
    ) -> AppModel {
        let model = makeModel(ids, copies: unread, cloud: cloud)
        model.vision = VisionAdapter(
            reader: WordReader { _, _ in words }, isInBackground: { false }
        )
        for id in ids where !unread.contains(id) {
            model.persisted.signals[id]?.textReadLongestSide = 1_024
            model.persisted.signals[id]?.framing = PhotoFraming()
        }
        var post = Self.post(of: ids[0])
        post.orderedAssetIDs = ids
        model.persisted.feedState.queue = [post]
        return model
    }

    private static let strip = RecognizedTextLine(
        text: "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<", confidence: 0.9
    )

    /// One of its pictures is only in iCloud and does not come. The others are here.
    @MainActor
    func testAPostKeepsThePicturesThatCanBeShown() async {
        for ids in [["a", "b", "c", "d", "away"], ["away", "a", "b", "c", "d"]] {
            for network in [Self.home, Self.underground] {
                DeferredFetchGate.shared.pretended = network
                let model = makePost(of: ids, unread: ["away"], cloud: Cloud(missing: ["away"]))
                XCTAssertTrue(model.posts.isEmpty, "nobody has read all of it")
                await model.readTheRestOfTheFeed(passGen: model.passGeneration)
                XCTAssertEqual(model.posts.map(\.orderedAssetIDs), [["a", "b", "c", "d"]])
                XCTAssertTrue(model.outOfReachAssetIDs.contains("away"), "it can come back")
            }
        }
    }

    @MainActor
    func testAPostOfWhichNothingCanBeShownLeaves() async {
        DeferredFetchGate.shared.pretended = Self.home
        let ids = ["a", "b", "c", "d"]
        let model = makePost(of: ids, unread: Set(ids), cloud: Cloud(missing: Set(ids)))
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertEqual(model.persisted.feedState.queue, [])
    }

    /// Nobody's papers are ever shown, and the evening they were photographed on is.
    @MainActor
    func testPapersGoAndThePostStays() async {
        DeferredFetchGate.shared.pretended = Self.home
        let model = makePost(
            of: ["a", "b", "papers", "c", "d"], unread: ["papers"], cloud: Cloud(),
            words: [Self.strip]
        )
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertNotNil(model.persisted.signals["papers"]?.textReadLongestSide)
        XCTAssertEqual(model.posts.map(\.orderedAssetIDs), [["a", "b", "c", "d"]])
    }

    /// A new arrangement: a post that has just been made of them, one the reader has, to
    /// which something was added, and a small one that is nothing without the addition.
    @MainActor
    func testWhatJoinsAPostNeverTakesItAway() {
        let ids = ["a", "b", "c", "d", "e", "f"]
        let model = makePost(of: ids + ["away"], unread: ["away"], cloud: Cloud())
        func post(_ id: String, _ ids: [String]) -> PostSpec {
            var post = Self.post(of: id)
            post.orderedAssetIDs = ids
            return post
        }
        let long = post("long", ["a", "b", "c"]), pair = post("pair", ["d", "e"])
        let arranged = [
            post("new", ["a", "b", "away", "c", "d"]), post("long", ["away", "a", "b", "c"]),
            post("pair", ["d", "away", "e"]), post("lost", ["f", "away"]),
            post("later", ["f", "away"]),
        ]
        let shown = model.withoutWhatCannotBeShown(
            arranged, through: 4, had: ["post-long": long, "post-pair": pair]
        )
        XCTAssertEqual(shown, [post("new", ["a", "b", "c", "d"]), long, pair, arranged[4]])
    }

    /// The app was closed right after it found out, and the feed on disk still has it.
    @MainActor
    func testAPictureNobodyCouldReadDoesNotTakeItsPostAlongAfterAKill() {
        let model = makePost(of: ["a", "b", "broken", "c"], unread: ["broken"], cloud: Cloud())
        model.persisted.signals["broken"] = nil
        model.persisted.ioFailureReasons["broken"] = AppModel.failedReadingReason
        model.enforceHardExclusions()
        XCTAssertEqual(model.persisted.feedState.queue.map(\.orderedAssetIDs), [["a", "b", "c"]])
    }

    // MARK: What a feed is made of

    @MainActor
    func testNoPostIsMadeOfWhatCouldNotBeShown() {
        let model = makeModel(["a", "b", "c"], copies: ["a", "b"], cloud: Cloud())
        model.persisted.signals["b"]?.textReadLongestSide = 1_024
        DeferredFetchGate.shared.pretended = Self.underground
        XCTAssertEqual(model.outOfReachAssetIDs, ["a"], "the words of b are known")
        DeferredFetchGate.shared.pretended = Self.home
        XCTAssertEqual(model.outOfReachAssetIDs, [])
    }

    @MainActor
    func testACopyThatIsLookedAtWithoutANetworkWaits() async {
        let model = makeModel([], copies: [], cloud: Cloud())
        DeferredFetchGate.shared.pretended = Self.underground
        await model.keep(looked(at: "a", isCopy: true), cameraMetadataUpdates: [:])
        XCTAssertNotNil(model.persisted.signals["a"])
        XCTAssertEqual(model.persisted.ioFailureReasons["a"], AppModel.deferredFetchReason)

        DeferredFetchGate.shared.pretended = Self.home
        await model.keep(looked(at: "b", isCopy: true), cameraMetadataUpdates: [:])
        XCTAssertNil(model.persisted.ioFailureReasons["b"], "its words can be fetched")
        XCTAssertEqual(model.persisted.checkpoint.copies, ["a", "b"])

        await model.keep(looked(at: "a", isCopy: false), cameraMetadataUpdates: [:])
        XCTAssertNil(model.persisted.ioFailureReasons["a"])
        XCTAssertEqual(model.persisted.checkpoint.copies, ["b"])
    }

    /// With a network they are photographs like any others, and their posts come in
    /// as those of new ones do.
    @MainActor
    func testWhatWaitedIsTakenBack() {
        let model = makeModel(["a", "b", "c"], copies: ["a", "b"], cloud: Cloud())
        model.persisted.ioFailureReasons = [
            "a": AppModel.deferredFetchReason, "never-seen": AppModel.deferredFetchReason,
        ]
        XCTAssertEqual(model.takeBackWhatWaited(), ["a"])
        XCTAssertEqual(
            model.persisted.ioFailureReasons, ["never-seen": AppModel.deferredFetchReason]
        )
    }

    private func looked(at id: String, isCopy: Bool) -> AppModel.ScoredAsset {
        AppModel.ScoredAsset(
            sequence: 0, assetID: id,
            signals: VisionSignals(assetID: id, aestheticScore: 0.5, featureVector: [1]),
            cropHint: nil, fullFeatureVector: [], plate: nil, failureReason: nil,
            wasCancelled: false, hasCameraMake: nil, origin: nil,
            visionDuration: .zero, isCopy: isCopy
        )
    }

    // MARK: The opening

    func testTheFeedOpensWithWhatIsOnThePhone() {
        let queue = (0..<12).map { Self.post(of: "\($0)") }
        func order(here: Set<Int>) -> [Int] {
            OpeningOnThePhone.placing(queue, opening: 4, among: 8) { post in
                here.contains { "post-\($0)" == post.id }
            }.compactMap { Int($0.id.dropFirst(5)) }
        }
        XCTAssertEqual(order(here: [1, 3, 4, 6, 7]), [1, 3, 4, 6, 0, 2, 5, 7, 8, 9, 10, 11])
        // With too few of them the best of the others stand behind them.
        XCTAssertEqual(order(here: [5]), [5, 0, 1, 2, 3, 4, 6, 7, 8, 9, 10, 11])
        // One far down is no match for the best of the feed.
        XCTAssertEqual(order(here: [9, 10]), Array(0..<12))
        XCTAssertEqual(order(here: Set(0..<12)), Array(0..<12))
    }

    // MARK: What is said

    @MainActor
    func testWhatIsSaidAboutTheRestIsTrueNow() {
        let model = makeModel((0..<20).map(String.init), copies: [], cloud: Cloud())
        XCTAssertEqual(model.whatIsStillToCome, "New ones join on their own.")

        DeferredFetchGate.shared.pretended = Self.underground
        model.persisted.ioFailureReasons["0"] = AppModel.deferredFetchReason
        XCTAssertEqual(
            model.whenTheRestJoins,
            "1 photo is only in iCloud. It joins your feed by itself when you’re on Wi‑Fi."
        )
        XCTAssertEqual(model.whatIsStillToCome, "New ones join on their own.", "nobody misses one")

        var low = Self.home
        low.isSavingPower = true
        DeferredFetchGate.shared.pretended = low
        model.persisted.ioFailureReasons["1"] = AppModel.deferredFetchReason
        XCTAssertEqual(
            model.whenTheRestJoins,
            "2 photos are only in iCloud. They join your feed on Wi‑Fi while your iPhone charges, or when you ask."
        )
        XCTAssertEqual(
            model.whatIsStillToCome, "The rest are still in iCloud and join on their own."
        )
    }

    /// Those with no picture on the phone were asked for and are done with, but nobody
    /// has read them.
    @MainActor
    func testWhatWaitsIsNotCountedAsReadWhileTheFeedIsMade() {
        let model = makeModel(["a", "b", "c"], copies: [], cloud: Cloud())
        model.persisted.checkpoint.lastCompletedAt = nil
        model.persisted.ioFailureReasons["c"] = AppModel.deferredFetchReason
        model.publishPersistedState()
        XCTAssertEqual(model.libraryRead, "2 of 3 photos")
    }

    // MARK: The rest comes by itself

    /// A finished feed of one photograph, and one that nobody has looked at.
    @MainActor
    private func makeWaitingModel() -> AppModel {
        let model = makeModel(["here"], copies: [], cloud: Cloud())
        model.persisted.ioFailureReasons["away"] = AppModel.deferredFetchReason
        return model
    }

    /// Whether a pass begins. It is called off before it does anything.
    @MainActor
    private func fetches(_ model: AppModel) -> Bool {
        model.photoAuthorization = .authorized
        model.fetchWhatWaits()
        defer {
            model.photoAuthorization = .denied
            model.passLaunchInFlight = nil
        }
        return model.passLaunchInFlight == .libraryChange
    }

    @MainActor
    func testWhatWaitsIsFetchedOnceForEveryChange() {
        DeferredFetchGate.shared.pretended = Self.home
        let model = makeWaitingModel()
        XCTAssertTrue(fetches(model))

        model.askedICloudAtChange = DeferredFetchGate.shared.changes
        XCTAssertFalse(fetches(model), "that pass has asked, and asking again changes nothing")
        DeferredFetchGate.shared.pretended = Self.underground
        XCTAssertFalse(fetches(model), "there is no network")
        DeferredFetchGate.shared.pretended = Self.home
        XCTAssertTrue(fetches(model), "it has come back")
    }

    @MainActor
    func testNothingIsFetchedByItselfThatNobodyWaitsFor() {
        DeferredFetchGate.shared.pretended = Self.home
        XCTAssertFalse(fetches(makeModel(["here"], copies: [], cloud: Cloud())), "nothing waits")

        let unfinished = makeWaitingModel()
        unfinished.persisted.checkpoint.lastCompletedAt = nil
        XCTAssertFalse(fetches(unfinished), "the first feed comes first")

        var low = Self.home
        low.hasEnoughBattery = false
        DeferredFetchGate.shared.pretended = low
        let tired = makeWaitingModel()
        XCTAssertFalse(fetches(tired))
        // Nobody has looked at that one. This one was judged, and only its words are
        // missing, which is a single picture.
        tired.persisted.signals["away"] = VisionSignals(
            assetID: "away", aestheticScore: 0.5, featureVector: [1]
        )
        XCTAssertTrue(fetches(tired))
    }

    /// A phone that kept nothing has a finished feed without a post. When the photographs
    /// come it is a first feed, and whoever has one keeps it.
    @MainActor
    func testALibraryThatWasAllInICloudBeginsAgain() {
        let ids = (0..<AppModel.worthAWaitScreen).map { "away-\($0)" }
        let empty = makeModel([], copies: [], cloud: Cloud())
        let reader = makeWaitingModel()
        for model in [empty, reader] {
            for id in ids {
                model.persisted.checkpoint.scoredAssetIDs.insert(id)
                model.persisted.ioFailureReasons[id] = AppModel.deferredFetchReason
            }
            model.beginAgainIfNothingWasHere()
        }
        XCTAssertTrue(empty.isMakingFirstChapter)
        XCTAssertEqual(empty.deferredAssetCount, 0)
        XCTAssertEqual(empty.persisted.checkpoint.scoredAssetIDs, [])
        XCTAssertFalse(reader.isMakingFirstChapter)
    }

    @MainActor
    func testTheGateSaysWhenSomethingChanges() {
        let gate = DeferredFetchGate.shared
        let before = gate.onChange
        defer { gate.onChange = before }
        gate.pretended = Self.home
        var told = 0
        gate.onChange = { told += 1 }
        gate.pretended = Self.home
        XCTAssertEqual(told, 0)
        gate.pretended = Self.underground
        XCTAssertEqual(told, 1)
        XCTAssertFalse(gate.lastKnownReading.hasUnmeteredNetwork)
    }

    /// The app was asleep in another app's shadow, and every answer is late.
    @MainActor
    func testNobodyIsBlamedForAnAnswerThatCameWhileTheAppWasAsleep() {
        let model = makeWaitingModel()
        model.setSceneActive(true)
        XCTAssertFalse(model.wasJustAsleep)
        model.setSceneActive(false)
        XCTAssertTrue(model.wasJustAsleep)
        model.setSceneActive(true)
        XCTAssertFalse(model.wasJustAsleep, "a glance at Control Center")
        model.setSceneActive(false)
        model.leftAt = .now - .seconds(300)
        model.setSceneActive(true)
        XCTAssertTrue(model.wasJustAsleep)
        model.wokeUpAt = .now - .seconds(90)
        XCTAssertFalse(model.wasJustAsleep)
    }

    func testWhatTheFeedTellsOfComesFirst() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        func day(_ number: Int, hour: Int = 12) -> Date {
            Date(timeIntervalSince1970: Double(number * 86_400 + hour * 3_600))
        }
        func photograph(_ id: String, _ number: Int, hour: Int = 12) -> AssetRecord {
            AssetRecord(stableID: id, creationDate: day(number, hour: hour), pixelWidth: 1, pixelHeight: 1)
        }
        let pending = [
            photograph("new", 900), photograph("older", 880),
            photograph("trip-between", 102), photograph("trip-morning", 100, hour: 1),
            photograph("birthday", 465), photograph("between-birthdays", 300),
            photograph("oldest", 10), photograph("taken-just-now", 901),
        ]
        let order = FetchOrder.sorted(
            pending, waiting: Set(pending.map(\.stableID)).subtracting(["taken-just-now"]),
            // A trip with a day nobody took anything on, and the same party in two years.
            told: [[day(100), day(103)], [day(465), day(830)]], calendar: calendar
        )
        XCTAssertEqual(order.map(\.stableID), [
            "taken-just-now",
            "birthday", "trip-between", "trip-morning",
            "new", "older", "between-birthdays", "oldest",
        ])
        XCTAssertEqual(
            FetchOrder.sorted(pending, waiting: [], told: [], calendar: calendar).first?.stableID,
            "taken-just-now", "with nothing in iCloud it is simply the newest first"
        )
    }
}
#endif
