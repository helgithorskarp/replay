#if DEBUG
import AVFoundation
import os
import Photos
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

    override func setUp() async throws {
        // Where the reader of another test stopped, a post of this one would come back behind.
        await MainActor.run {
            UserDefaults.standard.removeObject(forKey: AppModel.resumePostIDDefaultsKey)
        }
    }

    override func tearDown() async throws {
        await MainActor.run { DeferredFetchGate.shared.pretended = nil }
    }

    /// An iCloud that has everything but what is in `missing`, and a phone that has
    /// the large picture of nothing but what is in `here`.
    private final class Cloud: Sendable {
        let here: Set<String>
        let missing: Set<String>
        /// Whether their files name a camera. Of the others nothing comes.
        let cameras: [String: Bool]
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let askedForFiles = OSAllocatedUnfairLock(initialState: [String]())
        init(
            here: Set<String> = [], missing: Set<String> = [], cameras: [String: Bool] = [:]
        ) {
            self.here = here
            self.missing = missing
            self.cameras = cameras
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
                copy: { _, _ in VisionAdapter.blankPicture() },
                file: { [self] id, mayFetch in
                    guard mayFetch else { return (nil, nil, nil) }
                    askedForFiles.withLock { $0.append(id) }
                    return (cameras[id], nil, nil)
                }
            )
        }
    }

    /// Posts of one photograph each, all of them judged and none of them read.
    @MainActor
    private func makeModel(
        _ ids: [String], copies: Set<String>, cloud: Cloud,
        mediaType: MediaType = .photo, sent: Set<String> = []
    ) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        model.vision = VisionAdapter(reader: WordReader { _, _ in [] }, isInBackground: { false })
        model.picturesToRead = cloud.pictures
        var state = PersistedReplayState()
        for id in ids {
            state.assets.append(sent.contains(id) ? Self.sent(id) : AssetRecord(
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

    /// As a messenger leaves them: small, without a place, and nobody has looked for the
    /// camera yet.
    private static func sent(_ id: String, _ change: (inout AssetRecord) -> Void = { _ in })
        -> AssetRecord {
        var record = AssetRecord(
            stableID: id, creationDate: .now, mediaType: .photo,
            pixelWidth: 1_200, pixelHeight: 1_600
        )
        change(&record)
        return record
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

    /// The scan behind the reader and the reading ahead of them both open files, each with a
    /// list of its own. What one is told is not lost when the other is done first.
    @MainActor
    func testAClockTheScanHeardOutlivesTheReadingBesideIt() async {
        let model = makeModel(["scanned", "ahead"], copies: [], cloud: Cloud(here: ["scanned", "ahead"]))
        for at in model.persisted.assets.indices { model.persisted.assets[at].hasCameraMetadata = nil }
        model.persisted.feedState.queue = [Self.post(of: "ahead")]
        model.rebuildAssetIndex()
        model.picturesToRead.file = { _, _ in (true, nil, 540) }
        // As the scan leaves it until the feed is told again.
        model.stagedCameraHeaders["scanned"] = true
        model.stagedClocks["scanned"] = 540
        let didRead = await model.readOn(posts: 2, width: { 1 }, passGen: model.passGeneration)
        XCTAssertTrue(didRead)
        model.applyCameraMetadataUpdates(&model.stagedCameraHeaders)
        for id in ["ahead", "scanned"] {
            XCTAssertEqual(model.assetsByStableID[id]?.hasCameraMetadata, true, id)
            XCTAssertEqual(model.assetsByStableID[id]?.headerClock, 540, id)
        }
        XCTAssertTrue(model.stagedClocks.isEmpty)
    }

    /// A post that was told before its file was read keeps its day. What is sent of it says
    /// the same one.
    @MainActor
    func testWhatIsSentSaysTheDayOfTheHeadingAfterItsFileWasRead() async throws {
        let model = makeModel(["a"], copies: [], cloud: Cloud(here: ["a"]))
        var here = Calendar(identifier: .gregorian)
        here.timeZone = .current
        let taken = try XCTUnwrap(here.date(from: DateComponents(year: 2024, month: 3, day: 5, hour: 23)))
        model.persisted.assets[0].creationDate = taken
        model.persisted.assets[0].hasCameraMetadata = nil
        var post = Self.post(of: "a")
        post.captionInputs = CaptionInputs(
            startDate: taken, endDate: taken, season: .spring,
            deviceTimeZoneIdentifier: TimeZone.current.identifier, assetCount: 1
        )
        model.persisted.feedState.queue = [post]
        model.rebuildAssetIndex()
        let heading = post.caption().date
        XCTAssertEqual(model.shareTitle(for: [.photo(assetID: "a")], of: post), heading)
        model.picturesToRead.file = { _, _ in (true, nil, 840) }
        _ = await model.readOn(posts: 1, width: { 1 }, passGen: model.passGeneration)
        XCTAssertEqual(model.assetsByStableID["a"]?.headerClock, 840)
        let read = try XCTUnwrap(model.persisted.feedState.queue.first)
        XCTAssertEqual(read.caption().date, heading)
        XCTAssertEqual(model.shareTitle(for: [.photo(assetID: "a")], of: read), heading)
        XCTAssertEqual(model.shareName(for: [.photo(assetID: "a")], of: read), "Manstu 2024-03-05")
    }

    /// Nobody knows when an old print was taken, only when it was scanned. The post says so,
    /// and what is sent of it does not claim more.
    @MainActor
    func testWhatIsSentOfOldPrintsNamesNoDay() throws {
        let model = makeModel(["a", "b"], copies: [], cloud: Cloud())
        var here = Calendar(identifier: .gregorian)
        here.timeZone = .current
        let scanned = try XCTUnwrap(here.date(from: DateComponents(year: 2024, month: 3, day: 5, hour: 15)))
        for at in 0..<2 { model.persisted.assets[at].creationDate = scanned }
        model.rebuildAssetIndex()
        var post = Self.post(of: "a")
        post.orderedAssetIDs = ["a", "b"]
        post.captionInputs = CaptionInputs(
            startDate: scanned, endDate: scanned, season: .spring,
            deviceTimeZoneIdentifier: TimeZone.current.identifier, assetCount: 2
        )
        let sent: [ShareItem] = [.photo(assetID: "a"), .photo(assetID: "b")]
        XCTAssertEqual(model.shareName(for: sent, of: post), "Manstu 2024-03-05")
        let sitting = #"[{"start":\#(scanned.timeIntervalSinceReferenceDate),"#
            + #""end":\#(scanned.timeIntervalSinceReferenceDate + 3_600),"longSide":2400}]"#
        post.captionInputs?.savedIn = try JSONDecoder().decode([SavingSession].self, from: Data(sitting.utf8))
        XCTAssertEqual(model.shareTitle(for: [sent[0]], of: post), "Saved in March 2024")
        XCTAssertEqual(model.shareTitle(for: sent, of: post), "2 photos, saved in March 2024")
        XCTAssertEqual(model.shareName(for: sent, of: post), "Manstu")
        XCTAssertTrue(ReplayMark.isNamed("Manstu 02.jpg"))
    }

    /// A borrowed camera ran eight hours fast, and the post was told with that put right.
    @MainActor
    func testWhatIsSentOfABorrowedCameraSaysTheDayOfThePost() throws {
        let model = makeModel(["a"], copies: [], cloud: Cloud())
        var here = Calendar(identifier: .gregorian)
        here.timeZone = .current
        let party = try XCTUnwrap(here.date(from: DateComponents(year: 2024, month: 3, day: 9, hour: 20)))
        let recorded = party.addingTimeInterval(8 * 3_600)
        model.persisted.assets[0].creationDate = recorded
        model.rebuildAssetIndex()
        var post = Self.post(of: "a")
        post.captionInputs = CaptionInputs(
            startDate: party, endDate: party, season: .spring,
            deviceTimeZoneIdentifier: TimeZone.current.identifier, assetCount: 1
        )
        XCTAssertEqual(model.shareName(for: [.photo(assetID: "a")], of: post), "Manstu 2024-03-10")
        let moved = #"{"a":{"recorded":\#(recorded.timeIntervalSinceReferenceDate),"#
            + #""told":\#(party.timeIntervalSinceReferenceDate)}}"#
        post.captionInputs?.movedClocks = try JSONDecoder()
            .decode([String: MovedClock].self, from: Data(moved.utf8))
        XCTAssertEqual(model.shareName(for: [.photo(assetID: "a")], of: post), "Manstu 2024-03-09")
        XCTAssertEqual(model.shareTitle(for: [.photo(assetID: "a")], of: post), post.caption().date)
    }

    /// A party that went on past midnight is of the evening on which it began, and so is what is
    /// sent of it.
    @MainActor
    func testWhatIsSentOfANightSaysTheDayOfItsEvening() throws {
        let model = makeModel(["a", "b"], copies: [], cloud: Cloud())
        var here = Calendar(identifier: .gregorian)
        here.timeZone = .current
        let evening = try XCTUnwrap(here.date(from: DateComponents(year: 2024, month: 12, day: 31, hour: 22)))
        let night = evening.addingTimeInterval(3 * 3_600)
        model.persisted.assets[0].creationDate = evening
        model.persisted.assets[1].creationDate = night
        model.rebuildAssetIndex()
        var post = Self.post(of: "a")
        post.orderedAssetIDs = ["a", "b"]
        post.captionInputs = CaptionInputs(
            startDate: evening, endDate: night, season: .winter,
            deviceTimeZoneIdentifier: TimeZone.current.identifier, assetCount: 2
        )
        post.captionInputs?.dayWitness = try JSONDecoder().decode(
            DayWitness.self,
            from: Data(#"{"keepsChristmas":false,"shown":[],"clocks":[],"isOneNight":true}"#.utf8)
        )
        let sent: [ShareItem] = [.photo(assetID: "a"), .photo(assetID: "b")]
        XCTAssertEqual(model.shareTitle(for: [sent[1]], of: post), SpokenDate.day(evening))
        XCTAssertEqual(model.shareTitle(for: sent, of: post), "2 photos, \(SpokenDate.day(evening))")
        XCTAssertEqual(model.shareName(for: [sent[1]], of: post), "Manstu 2024-12-31")
    }

    /// Then and now have a day for each page, and somebody has read those too.
    @MainActor
    func testThenAndNowKeepTheirDaysWhenTheirFilesAreReadLater() async throws {
        let model = makeModel(["then", "now"], copies: [], cloud: Cloud(here: ["then", "now"]))
        var here = Calendar(identifier: .gregorian)
        here.timeZone = .current
        let days = try [2019, 2024].map {
            try XCTUnwrap(here.date(from: DateComponents(year: $0, month: 3, day: 5, hour: 23)))
        }
        for at in 0..<2 {
            model.persisted.assets[at].creationDate = days[at]
            model.persisted.assets[at].hasCameraMetadata = nil
        }
        var post = Self.post(of: "then")
        post.archetype = .thenAndNow
        post.orderedAssetIDs = ["then", "now"]
        post.captionInputs = CaptionInputs(
            startDate: days[0], endDate: days[1], season: .spring, assetCount: 2
        )
        model.persisted.feedState.queue = [post]
        model.rebuildAssetIndex()
        model.pagePlans[post] = post.orderedAssetIDs.map {
            PlannedPage(shape: .full, assetIDs: [$0], composition: PageComposition(
                name: "whole", rects: [NormalizedRect(x: 0, y: 0, width: 1, height: 1)], crops: [.full]
            ))
        }
        func said() -> [String?] {
            model.shareItems(for: post, page: 0, scope: .post, pageSize: CGSize(width: 375, height: 667))
                .map { if case let .post(sent) = $0 { sent.date } else { nil } }
        }
        let read = days.map { SpokenDate.day($0) }
        XCTAssertEqual(said(), read)
        model.picturesToRead.file = { _, _ in (true, nil, 840) }
        _ = await model.readOn(posts: 1, width: { 1 }, passGen: model.passGeneration)
        XCTAssertEqual(model.assetsByStableID["now"]?.headerClock, 840)
        XCTAssertEqual(said(), read)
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

    /// A download may take the better part of a minute, and all lanes wait for one. What was
    /// called off is no download that failed, and what is read here is read to the end.
    @MainActor
    func testNobodyWaitsForADownloadWhenThereIsEnough() async {
        DeferredFetchGate.shared.pretended = Self.home
        let model = makeModel(["a", "b", "c", "here"], copies: ["a", "b", "c"], cloud: Cloud())
        let slow = OSAllocatedUnfairLock(initialState: 0)
        model.picturesToRead = PicturesToRead(
            photograph: { id, _ in
                if id != "here" {
                    slow.withLock { $0 += 1 }
                    do { try await Task.sleep(for: .seconds(20)) } catch { return nil }
                }
                return VisionAdapter.blankPicture().map { .init(image: $0, wasFetched: id != "here") }
            },
            film: { _, _ in nil }, copy: { _, _ in VisionAdapter.blankPicture() },
            file: { _, _ in
                try? await Task.sleep(for: .seconds(20))
                return (nil, nil, nil)
            }
        )
        // It is still being read when nobody waits any more.
        model.vision = VisionAdapter(reader: WordReader { _, _ in
            try await Task.sleep(for: .seconds(1.5))
            return []
        }, isInBackground: { false })
        let start = ContinuousClock.now
        _ = await model.read(
            ["a", "b", "c", "here"], width: { 4 },
            isOutdated: { ContinuousClock.now - start > .seconds(1) },
            passGen: model.passGeneration
        )
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(10))
        XCTAssertGreaterThan(slow.withLock { $0 }, 0)
        XCTAssertNotNil(model.persisted.signals["here"]?.textReadLongestSide)
        for id in ["a", "b", "c"] {
            XCTAssertTrue(model.needsWords(id), id)
            XCTAssertNil(model.persisted.ioFailureReasons[id], id)
            XCTAssertFalse(model.unmeasurableAssetIDs.contains(id), id)
        }
        XCTAssertTrue(model.askedForTheirFile.isEmpty)
        XCTAssertEqual(model.lanesReading, 0)
        XCTAssertTrue(model.mayFetchToRead)
    }

    /// Its words are read, and its file is still coming when nobody waits any more, or Photos has
    /// not said yet what the one on the phone says. That may be that no camera took it, so it is
    /// not among what the feed opens with.
    @MainActor
    func testAPictureWhoseFileWasCalledOffIsNotShownUnasked() async {
        for isHere in [false, true] {
            DeferredFetchGate.shared.pretended = isHere ? Self.underground : Self.home
            let ids = ["a", "b", "c", "d"]
            let model = makeModel(ids, copies: [], cloud: Cloud(), sent: ["d"])
            model.waitIsFinishing = true
            model.picturesToRead = Self.pictures(whoseFilesTake: .seconds(20), areHere: isHere)
            let start = ContinuousClock.now
            _ = await model.read(
                ids, width: { 4 }, isOutdated: { ContinuousClock.now - start > .seconds(2) },
                passGen: model.passGeneration
            )
            XCTAssertLessThan(ContinuousClock.now - start, .seconds(10))
            XCTAssertEqual(model.clearedDepth(of: ids.map(Self.post), isNew: true), 3)
            XCTAssertNil(model.persisted.ioFailureReasons["d"])

            // Behind the feed it is asked again, and answers. The walls welcome it.
            model.waitIsFinishing = false
            model.picturesToRead = Self.pictures(whoseFilesTake: .zero, areHere: isHere)
            await model.readTheRestOfTheFeed(passGen: model.passGeneration)
            XCTAssertEqual(camera(of: "d", in: model), false)
            XCTAssertEqual(model.posts.map(\.id), ids.map { "post-\($0)" })
        }
    }

    /// Whether there is enough to begin with is asked while they are read, and the feed is only
    /// arranged without somebody's papers after that.
    @MainActor
    func testWhatTurnedOutToBeNothingToShowHidesNoneOfThePostsBehindIt() {
        DeferredFetchGate.shared.pretended = Self.home
        let ids = ["a", "papers", "away", "b", "c", "unread", "d"]
        let model = makeModel(ids, copies: ["away"], cloud: Cloud(), sent: ["c"])
        for id in ids where id != "away" && id != "unread" {
            model.persisted.signals[id]?.textReadLongestSide = 1_024
            model.persisted.signals[id]?.framing = PhotoFraming()
        }
        model.persisted.signals["papers"]?.recognizedText = [Self.strip]
        let opening = ids.map(Self.post)
        XCTAssertEqual(model.clearedDepth(of: opening, isNew: true), 1)
        XCTAssertEqual(model.depthInHand(of: opening[...]), 1, "it may still come")
        model.persisted.ioFailureReasons["away"] = AppModel.failedFetchReason
        XCTAssertEqual(model.depthInHand(of: opening[...]), 2, "nobody has heard who took c")
        model.noteFile(of: "c", came: false)
        XCTAssertEqual(model.depthInHand(of: opening[...]), 3)
    }

    /// Everything is on the phone but the files that say who took it. None names a camera.
    private static func pictures(
        whoseFilesTake time: Duration, areHere: Bool = false
    ) -> PicturesToRead {
        PicturesToRead(
            photograph: { _, _ in
                VisionAdapter.blankPicture().map { .init(image: $0, wasFetched: false) }
            },
            film: { _, _ in nil }, copy: { _, _ in VisionAdapter.blankPicture() },
            file: { _, mayFetch in
                guard mayFetch || areHere else { return (nil, nil, nil) }
                do { try await Task.sleep(for: time) } catch { return (nil, nil, nil) }
                return (false, nil, nil)
            }
        )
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

    /// Its page can show a part of a wide clip. The poster shows where people were once, so
    /// its film is asked too, also of a clip that was read before. An upright one is not cut
    /// that way.
    @MainActor
    func testAWideClipIsLookedThroughBeforeItsPageIsLaidOut() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ShareExportTests.makeClip(at: url)
        for (width, isLookedThrough) in [(4_000, true), (2_000, false)] {
            let model = makeModel(["clip"], copies: [], cloud: Cloud(), mediaType: .video)
            model.persisted.assets[0].pixelWidth = width
            model.persisted.assets[0].pixelHeight = 3_000
            model.persisted.signals["clip"]?.textReadLongestSide = 1_024
            model.rebuildAssetIndex()
            let films = OSAllocatedUnfairLock(initialState: 0)
            model.picturesToRead.film = { _, mayFetch in
                XCTAssertFalse(mayFetch, "nothing comes out of iCloud for that")
                films.withLock { $0 += 1 }
                return AVURLAsset(url: url)
            }
            _ = await model.readOn(posts: 1, width: { 1 }, passGen: model.passGeneration)
            XCTAssertEqual(films.withLock { $0 }, isLookedThrough ? 1 : 0, "\(width) wide")
        }
    }

    /// Two people at the two sides, whom the poster does not show, and somebody who comes
    /// near the lens for a moment. All of them are what its page is cut by.
    @MainActor
    func testWhoWasSeenInAWideClipIsNotCutOutOfItsPage() async throws {
        let (model, left, right, near) = try await wideClip()
        model.persisted.signals["clip"]?.textReadLongestSide = 1_024
        let looked = OSAllocatedUnfairLock(initialState: 0)
        // Far behind them on the poster somebody stands who is nobody's reason to cut less.
        let still = PhotoFraming(people: [near, NormalizedRect(x: 0.96, y: 0.4, width: 0.02, height: 0.1)])
        _ = await FramingReader.$pretended.withValue((still, { _ in
            looked.withLock { $0 += 1; return $0 } == 2 ? [left, near, right] : [left, right]
        })) {
            await model.readOn(posts: 1, width: { 1 }, passGen: model.passGeneration)
        }
        XCTAssertEqual(looked.withLock { $0 }, 3)
        let framing = try XCTUnwrap(model.persisted.signals["clip"]?.framing)
        // Everything that shows the still asks only who is on it.
        XCTAssertEqual(framing.people, still.people)
        XCTAssertEqual(framing.peopleInFilm, [left, right, near, left, right])
        let page = try XCTUnwrap(PageComposer.compose([TemplateFrame(
            aspect: 16.0 / 9, framing: framing, isVideo: true, pixelWidth: 3_840
        )], shape: .full, on: .reference))
        XCTAssertLessThanOrEqual(page.crops[0].x, left.x + 1e-9)
        XCTAssertGreaterThanOrEqual(page.crops[0].x + page.crops[0].width, right.x + right.width - 1e-9)
    }

    /// Its poster is on the phone and its film is not. Who else is in it is asked when the
    /// film has come.
    @MainActor
    func testAWideClipIsLookedThroughWhenItsFilmComesLater() async throws {
        DeferredFetchGate.shared.pretended = Self.underground
        let (model, left, right, _) = try await wideClip()
        let film = model.picturesToRead.film
        let looked = OSAllocatedUnfairLock(initialState: 0)
        await FramingReader.$pretended.withValue((PhotoFraming(), { _ in
            looked.withLock { $0 += 1 }
            return [left, right]
        })) {
            model.picturesToRead.film = { _, _ in nil }
            _ = await model.read(["clip"], width: { 1 }, passGen: model.passGeneration)
            XCTAssertEqual(looked.withLock { $0 }, 0)
            XCTAssertTrue(model.needsWords("clip"))
            XCTAssertNotNil(model.persisted.signals["clip"]?.framing)
            XCTAssertNil(model.persisted.signals["clip"]?.framing?.peopleInFilm)
            model.picturesToRead.film = film
            _ = await model.read(["clip"], width: { 1 }, passGen: model.passGeneration)
        }
        XCTAssertEqual(looked.withLock { $0 }, 3)
        XCTAssertEqual(model.persisted.signals["clip"]?.framing?.peopleInFilm?.count, 6)
    }

    /// An earlier version asked its still only, and its page is up. It stays up, the film is
    /// asked behind the reader and nothing else is measured again. One whose film is in
    /// iCloud is asked once until the app is opened again, and keeps its page.
    @MainActor
    func testAWideClipOfAnEarlierVersionIsLookedThroughOnce() async throws {
        for (width, isHere, films) in [(3_840, true, 1), (3_840, false, 1), (1_080, true, 0)] {
            let (model, left, right, near) = try await wideClip()
            let still = PhotoFraming(people: [near], attentionColumns: [0, 9, 0])
            var state = model.persisted
            state.assets[0].pixelWidth = width
            state.signals["clip"]?.textReadLongestSide = 1_024
            state.signals["clip"]?.framing = still
            model.replacePersistedStateForTesting(state)
            let film = model.picturesToRead.film
            let asked = OSAllocatedUnfairLock(initialState: 0)
            model.picturesToRead.film = { id, mayFetch in
                XCTAssertFalse(mayFetch, "nothing comes out of iCloud for that")
                asked.withLock { $0 += 1 }
                return isHere ? await film(id, mayFetch) : nil
            }
            model.picturesToRead.copy = { _, _ in
                XCTFail("its still was measured before")
                return nil
            }
            XCTAssertEqual(model.posts.map(\.orderedAssetIDs), [["clip"]], "it stays up")
            await FramingReader.$pretended.withValue((PhotoFraming(), { _ in [left, right] })) {
                for _ in 0..<2 {
                    await model.readTheRestOfTheFeed(passGen: model.passGeneration)
                }
            }
            XCTAssertEqual(asked.withLock { $0 }, films, "\(width) \(isHere)")
            var expected = still
            if isHere, films > 0 { expected.peopleInFilm = [left, right, left, right, left, right] }
            XCTAssertEqual(model.persisted.signals["clip"]?.framing, expected)
            XCTAssertEqual(model.posts.map(\.orderedAssetIDs), [["clip"]])
        }
    }

    /// Its words were read before and its poster can be measured, but one moment of its film
    /// cannot be looked at. That is not nobody there, so nothing is written down.
    @MainActor
    func testAWideClipWhoseFilmCouldNotBeLookedThroughIsJudgedByItsStill() async throws {
        struct NotNow: Error {}
        for (isAway, canBeDecoded) in [(true, false), (true, true), (false, false), (false, true)] {
            let (model, left, right, _) = try await wideClip()
            model.persisted.signals["clip"]?.textReadLongestSide = 1_024
            let film = model.picturesToRead.film
            if isAway {
                model.vision = VisionAdapter(isInBackground: { true }, refusal: { throw NotNow() })
            }
            if !canBeDecoded {
                model.picturesToRead.film = { _, _ in AVURLAsset(url: URL(filePath: "/nothing.mov")) }
            }
            let looked = OSAllocatedUnfairLock(initialState: 0)
            let pass = Task {
                await FramingReader.$pretended.withValue((PhotoFraming(), { _ in
                    looked.withLock { $0 += 1; return $0 } == 1 ? [left, right] : nil
                })) {
                    _ = await model.read(["clip"], width: { 1 }, passGen: model.passGeneration)
                }
                return Task.isCancelled
            }
            let hasStopped = await pass.value
            // Behind the lock screen it stays unasked, and is measured when the app is back.
            // With the app on screen it is the film's own fault: the pass goes on, and the page
            // is judged by the still.
            XCTAssertEqual(model.persisted.signals["clip"]?.framing == nil, isAway)
            XCTAssertNil(model.persisted.signals["clip"]?.framing?.peopleInFilm)
            XCTAssertEqual(hasStopped, isAway)
            XCTAssertEqual(model.needsFraming("clip"), isAway)
            guard isAway else { continue }
            model.picturesToRead.film = film
            await FramingReader.$pretended.withValue((PhotoFraming(), { _ in [left, right] })) {
                _ = await model.read(["clip"], width: { 1 }, passGen: model.passGeneration)
            }
            XCTAssertEqual(model.persisted.signals["clip"]?.framing?.peopleInFilm?.count, 6)
        }
    }

    @MainActor
    private func wideClip()
        async throws -> (AppModel, left: NormalizedRect, right: NormalizedRect, near: NormalizedRect) {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try await ShareExportTests.makeClip(at: url)
        let model = makeModel(["clip"], copies: [], cloud: Cloud(), mediaType: .video)
        model.persisted.assets[0].pixelWidth = 3_840
        model.persisted.assets[0].pixelHeight = 2_160
        model.rebuildAssetIndex()
        model.picturesToRead.film = { _, _ in AVURLAsset(url: url) }
        return (
            model, NormalizedRect(x: 0.05, y: 0.35, width: 0.1, height: 0.42),
            NormalizedRect(x: 0.8, y: 0.35, width: 0.1, height: 0.42),
            NormalizedRect(x: 0.35, y: 0, width: 0.3, height: 1)
        )
    }

    // MARK: What comes down while nobody looks

    /// The feed was made without them, and what somebody gives the reader is told only when
    /// it is named as new. What is up is named too, for an arrangement around less of it.
    @MainActor
    func testAnArrangementHearsWhichPicturesCameNow() {
        DeferredFetchGate.shared.pretended = Self.home
        let model = makeModel(["waited", "up", "old"], copies: ["waited"], cloud: Cloud())
        model.persisted.feedState.queue = [Self.post(of: "up")]
        XCTAssertEqual(model.makePipelineInput().newAssetIDs, [])
        XCTAssertEqual(model.makePipelineInput().standingAssetIDs, ["up"])
        model.persisted.ioFailureReasons["waited"] = AppModel.deferredFetchReason
        XCTAssertEqual(model.takeBackWhatWaited(), ["waited"])
        XCTAssertEqual(model.makePipelineInput().newAssetIDs, ["waited"])
        XCTAssertEqual(model.makePipelineInput().standingAssetIDs, ["up"])
        for isLimited in [true, false] {
            model.photoAuthorization = isLimited ? .limited : .authorized
            XCTAssertEqual(model.makePipelineInput().wereChosen, isLimited)
        }
    }

    /// They come back to the page they left, and the new memories are the next ones.
    @MainActor
    func testWhatCameFromICloudFollowsThePageTheReaderComesBackTo() {
        let current = ["read-1", "read-2", "place", "old-1", "read-3", "old-2"].map(Self.post)
        let result = ["read-1", "read-2", "place", "read-3", "new-1", "new-2"].map(Self.post)
        func order(place: String?) -> [String] {
            let kept = ["read-1", "read-2", "place", "read-3"].map { "post-\($0)" }
            return AppModel.redrafted(
                result, keeping: Set(kept), place: place, in: current
            ).map { String($0.id.dropFirst(5)) }
        }
        XCTAssertEqual(
            order(place: "post-place"),
            ["read-1", "read-2", "place", "new-1", "new-2", "read-3"]
        )
        // No page to come back to: the feed begins with what nobody has read.
        for nowhere in [nil, "post-gone"] {
            XCTAssertEqual(
                order(place: nowhere),
                ["new-1", "new-2", "read-1", "read-2", "place", "read-3"]
            )
        }
    }

    // MARK: One picture of a post

    /// A finished feed with one post. What is not in `unread` has long been read.
    @MainActor
    private func makePost(
        of ids: [String], unread: Set<String>, cloud: Cloud,
        words: [RecognizedTextLine] = [], sent: Set<String> = []
    ) -> AppModel {
        let model = makeModel(ids, copies: unread, cloud: cloud, sent: sent)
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

    // MARK: Whether a camera took it

    @MainActor
    private func camera(of id: String, in model: AppModel) -> Bool? {
        model.persisted.assets.first { $0.stableID == id }?.hasCameraMetadata
    }

    /// Only what says nothing else about where it came from, and is small.
    func testAFileIsOnlyFetchedWhereItCanTellSomething() {
        func wants(_ change: (inout AssetRecord) -> Void = { _ in }) -> Bool {
            AppModel.wantsItsCamera(Self.sent("a", change))
        }
        XCTAssertTrue(wants())
        XCTAssertFalse(wants { $0.hasCameraMetadata = false }, "it has been read")
        XCTAssertFalse(wants { $0.coordinate = Coordinate(latitude: 1, longitude: 1) })
        XCTAssertTrue(wants { $0.mediaType = .livePhoto }, "a wallpaper that moves is one too")
        XCTAssertFalse(wants {
            ($0.mediaType, $0.pixelWidth, $0.pixelHeight) = (.livePhoto, 2_316, 3_088)
        }, "no screen is that large")
        XCTAssertFalse(wants { $0.mediaType = .video })
        XCTAssertFalse(wants { $0.isScreenshot = true })
        XCTAssertFalse(wants { $0.sourceHints = [.savedFromWeb] })
        XCTAssertFalse(wants { ($0.pixelWidth, $0.pixelHeight) = (3_024, 4_032) })
    }

    @MainActor
    func testItsFileIsFetchedWithThePictureAndRemembered() async {
        DeferredFetchGate.shared.pretended = Self.home
        let cloud = Cloud(cameras: ["sent": true])
        let ids = ["a", "b", "sent", "c", "d"]
        let model = makePost(of: ids, unread: ["sent"], cloud: cloud, sent: ["sent"])
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertEqual(cloud.askedForFiles.withLock { $0 }, ["sent"])
        XCTAssertEqual(camera(of: "sent", in: model), true)
        XCTAssertEqual(model.posts.map(\.orderedAssetIDs), [ids])
    }

    @MainActor
    func testNoFileIsFetchedWithoutWiFi() async {
        DeferredFetchGate.shared.pretended = Self.underground
        let cloud = Cloud(here: ["sent"], cameras: ["sent": false])
        let ids = ["a", "b", "sent", "c", "d"]
        let model = makePost(of: ids, unread: ["sent"], cloud: cloud, sent: ["sent"])
        model.persisted.checkpoint.copies = []
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertEqual(cloud.askedForFiles.withLock { $0 }, [])
        XCTAssertNil(camera(of: "sent", in: model))
        XCTAssertEqual(model.posts.map(\.orderedAssetIDs), [ids])
        XCTAssertEqual(model.unjudged(among: ids), [])
    }

    /// One that says nothing accuses nobody, and several in a row are not worth more of
    /// anybody's time.
    @MainActor
    func testAFileThatDoesNotComeAccusesNobody() async {
        DeferredFetchGate.shared.pretended = Self.home
        let ids = (0..<40).map { "sent-\($0)" }
        let cloud = Cloud()
        let model = makeModel(ids, copies: Set(ids), cloud: cloud, sent: Set(ids))
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertEqual(model.posts.count, 40)
        XCTAssertNil(camera(of: ids[0], in: model))
        let asked = cloud.askedForFiles.withLock { $0.count }
        XCTAssertGreaterThan(asked, 0)
        XCTAssertLessThan(
            asked, FetchesToRead.failedInARow + PicturesToRead.onTheirWay
                + DeviceFeedDefaults.visionScoringWidth
        )
    }

    /// What was on its way out of iCloud when Photos fell silent does not come either. iCloud is
    /// not to blame for that, so neither pictures nor files are given up for it.
    @MainActor
    func testASilenceOfPhotosSaysNothingAboutICloud() async {
        DeferredFetchGate.shared.pretended = Self.home
        let ids = (0..<8).map { "sent-\($0)" }
        for isSilent in [true, false] {
            let model = makeModel(
                ids, copies: Set(ids), cloud: Cloud(missing: Set(ids)), sent: Set(ids)
            )
            model.photosIsSilent = { _ in isSilent }
            model.beginPassForTesting()
            _ = await model.read(ids, width: { 4 }, passGen: model.passGeneration)
            let reason = isSilent ? AppModel.deferredFetchReason : AppModel.failedFetchReason
            XCTAssertEqual(model.persisted.ioFailureReasons[ids[0]], reason)
            XCTAssertEqual(model.fetchesToRead.connectionIsDead, !isSilent)
            XCTAssertEqual(model.filesToRead.connectionIsDead, !isSilent)
            XCTAssertEqual(model.mayFetchItsFile(ids[0]), isSilent)
        }
    }

    /// The feed was arranged before that was known. The walls are asked, and a picture that
    /// they welcome is shown. One that they refuse is seen by nobody until the feed has been
    /// arranged again, as where a camera took nearly everything else.
    @MainActor
    func testAPictureNoCameraTookIsJudgedBeforeItIsShown() async {
        DeferredFetchGate.shared.pretended = Self.home
        let ids = ["a", "b", "sent", "c", "d"]
        func read(among others: Int) async -> (model: AppModel, post: PostSpec) {
            let model = makePost(
                of: ids, unread: ["sent"], cloud: Cloud(cameras: ["sent": false]), sent: ["sent"]
            )
            for id in (0..<others).map({ "own-\($0)" }) {
                model.persisted.assets.append(AssetRecord(
                    stableID: id, creationDate: .now, mediaType: .photo,
                    pixelWidth: 3_000, pixelHeight: 4_000, hasCameraMetadata: true
                ))
                model.persisted.signals[id] = VisionSignals(
                    assetID: id, aestheticScore: 0.5, featureVector: [1]
                )
            }
            let post = model.persisted.feedState.queue[0]
            await model.readTheRestOfTheFeed(passGen: model.passGeneration)
            XCTAssertEqual(camera(of: "sent", in: model), false)
            return (model, post)
        }
        let few = await read(among: 0).model
        XCTAssertEqual(few.posts.map(\.orderedAssetIDs), [ids])
        XCTAssertTrue(few.picturesInDoubt.isEmpty)
        XCTAssertNil(few.persisted.checkpoint.unrankedAssetIDs)

        let (model, post) = await read(among: 30)
        XCTAssertEqual(model.posts.map(\.orderedAssetIDs), [["a", "b", "c", "d"]])
        XCTAssertEqual(model.persisted.checkpoint.unrankedAssetIDs, ["sent"])
        // The next arrangement knows, and may well think nothing of it.
        model.picturesInDoubt.arrangementBegins()
        XCTAssertFalse(model.isCleared(post))
        XCTAssertTrue(model.isCleared(post, isNew: true))
        model.picturesInDoubt.arrangementIsUp()
        XCTAssertTrue(model.isCleared(post))
    }

    /// Somebody saved four views in one go, in a library whose cameras are known. In a post with
    /// their own pictures one of them stays. It is no page by itself, and a finished feed lets
    /// it go and owes it to the next arrangement.
    @MainActor
    func testASavedViewIsNoPageOfAFinishedFeed() async {
        DeferredFetchGate.shared.pretended = Self.home
        for company in [[], ["a", "b"]] {
            let model = makePost(
                of: company + ["sent"], unread: ["sent"], cloud: Cloud(cameras: ["sent": false]),
                sent: ["sent"]
            )
            func add(_ id: String, _ ago: Double, _ width: Int, _ height: Int, signed: Bool) {
                model.persisted.assets.append(AssetRecord(
                    stableID: id, creationDate: .now - ago, mediaType: .photo,
                    pixelWidth: width, pixelHeight: height, hasCameraMetadata: signed
                ))
                model.persisted.signals[id] = VisionSignals(
                    assetID: id, aestheticScore: 0.5, featureVector: [1]
                )
            }
            for day in 2..<242 { add("own-\(day)", Double(day) * 86_400, 3_000, 4_000, signed: true) }
            for (number, id) in ["lake", "hill", "beach"].enumerated() {
                add(id, Double(number + 1) * 60, 1_200, 1_600, signed: false)
            }
            model.rebuildAssetIndex()
            model.persisted.signals["sent"]?.aestheticScore = 0.9
            await model.readTheRestOfTheFeed(passGen: model.passGeneration)
            XCTAssertEqual(camera(of: "sent", in: model), false)
            XCTAssertEqual(
                model.posts.map(\.orderedAssetIDs), company.isEmpty ? [] : [company + ["sent"]]
            )
            XCTAssertTrue(model.feedIsWhole)
            XCTAssertEqual(
                model.persisted.checkpoint.unrankedAssetIDs, company.isEmpty ? ["sent"] : nil
            )
        }
    }

    /// It was read when nobody asked for files. A new feed is not shown before somebody
    /// has, and a page that is up keeps what it shows.
    @MainActor
    func testAPictureReadLongAgoIsAskedAboutForANewFeed() async {
        DeferredFetchGate.shared.pretended = Self.home
        let ids = ["a", "b", "sent", "c", "d"]
        let cloud = Cloud(cameras: ["sent": false])
        let model = makePost(of: ids, unread: [], cloud: cloud, sent: ["sent"])
        XCTAssertEqual(model.unjudged(among: ids), ["sent"])
        let lesson = await model.read(
            [], filesOf: ["sent"], width: { 2 }, passGen: model.passGeneration
        )
        XCTAssertEqual(lesson, .doubted, "the feed is arranged once more")
        XCTAssertEqual(camera(of: "sent", in: model), false)
        XCTAssertEqual(cloud.asked.withLock { $0 }, [], "no picture was needed")
        XCTAssertEqual(model.unjudged(among: ids), [])
        XCTAssertEqual(model.posts.map(\.orderedAssetIDs), [ids])
    }

    /// With thousands of photographs the feed takes long enough to arrange once. Somebody who
    /// waits for it gets it without the picture that turned out to be nobody's, and the next
    /// arrangement decides about that one. One with friends in it is welcome, and stays.
    @MainActor
    func testNobodyWaitsForASecondLongArrangement() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        func made(
            patience: Double, faces: Int = 0
        ) async throws -> (model: AppModel, feed: [PostSpec]) {
            let model = try makeSixteenDays()
            model.persisted.signals["sent"]?.faceRects = (0..<faces).map {
                NormalizedRect(x: 0.1 + 0.2 * Double($0), y: 0.3, width: 0.12, height: 0.16)
            }
            let output = await model.rebuiltFeed(
                readingThrough: 8, passGen: model.passGeneration,
                // It would be the first thing they see.
                placing: { $0.filter(Self.isSent) + $0.filter { !Self.isSent($0) } },
                patience: patience
            )
            return (model, try XCTUnwrap(output).state.queue)
        }
        let quick = try await made(patience: .infinity)
        XCTAssertFalse(
            quick.model.picturesInDoubt.holdsBack("sent", inLatest: true), "arranged again"
        )
        XCTAssertNil(quick.model.persisted.checkpoint.unrankedAssetIDs)

        let slow = try await made(patience: -1)
        XCTAssertGreaterThanOrEqual(slow.feed.count, 11)
        XCTAssertFalse(slow.feed.contains(where: Self.isSent))
        XCTAssertTrue(slow.model.picturesInDoubt.holdsBack("sent", inLatest: true))
        XCTAssertEqual(slow.model.persisted.checkpoint.unrankedAssetIDs, ["sent"])

        let friends = try await made(patience: -1, faces: 4)
        XCTAssertTrue(friends.feed.first.map(Self.isSent) == true, "they see it first")
        XCTAssertFalse(friends.model.picturesInDoubt.isEmpty, "the feed that is up has not heard it")
        friends.model.picturesInDoubt.arrangementIsUp()
        XCTAssertTrue(friends.model.picturesInDoubt.isEmpty)
        XCTAssertNil(friends.model.persisted.checkpoint.unrankedAssetIDs)
    }

    /// An arrangement that knew who took a picture has judged it, and may have let it in for a
    /// reason of its own. It is not judged again because another one is heard of meanwhile.
    @MainActor
    func testWhatAnArrangementHasHeardIsNotAskedAgain() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        for wasHeard in [true, false] {
            let model = try makeSixteenDays()
            let at = try XCTUnwrap(model.persisted.assets.firstIndex { $0.stableID == "own-5" })
            model.persisted.assets[at].pixelWidth = 1_200
            model.persisted.assets[at].pixelHeight = 1_600
            model.persisted.assets[at].hasCameraMetadata = false
            model.rebuildAssetIndex()
            if wasHeard { model.picturesInDoubt.doubt("own-5") }
            let output = await model.rebuiltFeed(
                readingThrough: 20, passGen: model.passGeneration,
                placing: {
                    if !wasHeard { model.picturesInDoubt.doubt("own-5") }
                    return $0.filter { !$0.orderedAssetIDs.contains("own-5") } + [Self.post(of: "own-5")]
                },
                patience: -1
            )
            let told = Set(try XCTUnwrap(output).state.queue.flatMap(\.orderedAssetIDs))
            XCTAssertEqual(told.contains("own-5"), wasHeard)
            XCTAssertFalse(told.contains("sent"))
        }
    }

    private static func isSent(_ post: PostSpec) -> Bool {
        post.orderedAssetIDs.contains("sent")
    }

    /// A photograph a month, all of them read. One was sent, and nobody has asked who took it.
    @MainActor
    private func makeSixteenDays() throws -> AppModel {
        let ids = (0..<16).map { $0 == 3 ? "sent" : "own-\($0)" }
        let model = makeModel(
            ids, copies: [], cloud: Cloud(cameras: ["sent": false]), sent: ["sent"]
        )
        model.musicLibrary = try MusicLibrary.load()
        for (index, id) in ids.enumerated() {
            model.persisted.assets[index].creationDate
                = .now.addingTimeInterval(-(500 + 40 * Double(index)) * 24 * 3_600)
            var signals = VisionSignals(
                assetID: id, aestheticScore: 0.8,
                featureVector: (0..<64).map { $0 == index ? 1 : 0 }
            )
            signals.textReadLongestSide = 1_024
            signals.framing = PhotoFraming()
            signals.sceneLabels = [
                SceneLabel("mountain", confidence: 0.9), SceneLabel("sky", confidence: 0.8),
            ]
            model.persisted.signals[id] = signals
        }
        model.persisted.feedState.queue = []
        model.rebuildAssetIndex()
        return model
    }

    /// A single photograph taken after the feed was made joins the post of its day, but not
    /// under somebody's eyes: when that post is on screen, it comes the next time.
    @MainActor
    func testWhatWouldJoinThePostOnScreenComesTheNextTime() async throws {
        try await waitsUntilTheReaderHasGone(besides: [])
    }

    /// The dinner after it is another story, and is told at once. That does not make what
    /// waits old.
    @MainActor
    func testWhatWaitsForTheReaderStaysNew() async throws {
        try await waitsUntilTheReaderHasGone(besides: (0..<5).map { "dinner-\($0)" })
    }

    @MainActor
    private func waitsUntilTheReaderHasGone(besides dinner: [String]) async throws {
        DeferredFetchGate.shared.pretended = Self.home
        // Ten days of five photographs. The last one was not there yet.
        let ids = (0..<10).flatMap { day in (0..<5).map { "d\(day)-\($0)" } } + dinner
        let late = "d0-4"
        let model = makeModel(ids, copies: [], cloud: Cloud())
        model.musicLibrary = try MusicLibrary.load()
        // The last pass asks how much each picture is worth, which takes the whole print.
        let probes = model.makePipelineInput().configuration
        let worth = try XCTUnwrap(probes.worthinessProbe).weights
        let junk = try XCTUnwrap(probes.junkProbe).weights
        let best = (0..<768).sorted { worth[$0] - junk[$0] > worth[$1] - junk[$1] }
        for (index, id) in ids.enumerated() {
            let (day, shot) = (index / 5, index % 5), isDinner = index >= 50
            model.persisted.assets[index].creationDate = .now.addingTimeInterval(
                -Double(isDinner ? 498 : 500 + 9 * day) * 86_400 + Double(shot) * 600
            )
            // Pictures of one day look related. They are good, and none of them so good that it
            // would be a post without the others.
            var look = [Double](repeating: 0, count: 768)
            look[best[isDinner ? 60 : day]] = 0.74
            look[best[isDinner ? 61 + shot : 10 + index]] = 0.67
            var signals = VisionSignals(assetID: id, aestheticScore: 0.7, featureVector: look)
            signals.textReadLongestSide = 1_024
            signals.framing = PhotoFraming()
            signals.sceneLabels = [SceneLabel("people", confidence: 0.9)]
            model.persisted.signals[id] = signals
        }
        model.persisted.feedState.queue = []
        let library = model.persisted.assets
        let new = Set([late] + dinner)
        model.persisted.assets.removeAll { new.contains($0.stableID) }
        model.rebuildAssetIndex()
        let isMade = await model.remakeFeed(passGen: model.passGeneration)
        XCTAssertTrue(isMade)
        model.persisted.checkpoint.lastCompletedAt = .now
        model.persisted.assets = library
        model.rebuildAssetIndex()
        model.owe(new)
        func day() -> PostSpec? {
            model.persisted.feedState.queue.first { $0.orderedAssetIDs.contains("d0-0") }
        }
        let before = try XCTUnwrap(day())
        let other = try XCTUnwrap(model.persisted.feedState.queue.first { $0.id != before.id })
        func arrange() async {
            await model.catchUp(
                reason: .libraryChange, passGen: model.passGeneration, isOwed: false
            )
        }
        model.didShowPost(id: before.id)
        await arrange()
        XCTAssertEqual(day(), before)
        XCTAssertEqual(model.persisted.checkpoint.unrankedAssetIDs, new)
        XCTAssertEqual(
            model.persisted.feedState.queue.contains { !new.isDisjoint(with: $0.orderedAssetIDs) },
            !dinner.isEmpty
        )
        XCTAssertTrue(model.isBehind, "opened again, it is asked for")
        model.didShowPost(id: other.id, previousID: before.id)
        await arrange()
        XCTAssertEqual(day()?.orderedAssetIDs, before.orderedAssetIDs + [late])
        XCTAssertNil(model.persisted.checkpoint.unrankedAssetIDs)
        XCTAssertFalse(model.isBehind)
    }

    /// A finished feed is made anew, and what its third post shows does not come out of
    /// iCloud. When it comes, a day later, the post is back in its place.
    @MainActor
    func testAPostOfANewFeedWaitsForItsPlace() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let model = try makeSixteenDays()
        model.persisted.signals["own-5"]?.textReadLongestSide = nil
        model.persisted.checkpoint.copies = ["own-5"]
        model.picturesToRead = Cloud(missing: ["own-5"], cameras: ["sent": true]).pictures
        var whole: [String] = []
        let output = await model.rebuiltFeed(
            readingThrough: 8, passGen: model.passGeneration,
            placing: { queue in
                let away = queue.filter { $0.orderedAssetIDs == ["own-5"] }
                let others = queue.filter { $0.orderedAssetIDs != ["own-5"] }
                let placed = Array(others.prefix(2) + away + others.dropFirst(2))
                whole = placed.map(\.id)
                return placed
            },
            patience: -1
        )
        model.apply(try XCTUnwrap(output))
        XCTAssertGreaterThanOrEqual(whole.count, 11)
        let away = whole[2]
        XCTAssertEqual(
            model.persisted.feedState.queue.map(\.id), whole.filter { $0 != away }
        )
        model.picturesToRead = Cloud(cameras: ["sent": true]).pictures
        // iCloud is asked for it again a day later.
        model.persisted.checkpoint.didNotComeAt?["own-5"] = .now.addingTimeInterval(-90_000)
        await model.catchUp(reason: .libraryChange, passGen: model.passGeneration, isOwed: false)
        XCTAssertEqual(model.persisted.feedState.queue.map(\.id), whole)
        XCTAssertNil(model.persisted.checkpoint.shortened)
    }

    /// Somebody came back to a wait: the words were read the last time, and the file has still
    /// not come when nobody waits any more.
    @MainActor
    func testAPictureReadBeforeIsNotShownWhileItsFileIsComing() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let model = try makeSixteenDays()
        model.waitIsFinishing = true
        model.picturesToRead = Self.pictures(whoseFilesTake: .seconds(20))
        let start = ContinuousClock.now
        let output = await model.rebuiltFeed(
            readingThrough: 8, passGen: model.passGeneration,
            // It would be the sixth thing they see.
            placing: { queue in
                let own = queue.filter { !Self.isSent($0) }
                return own.prefix(5) + queue.filter(Self.isSent) + own.dropFirst(5)
            },
            isEnough: { ContinuousClock.now - start > .seconds(2) }
        )
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(15))
        let queue = try XCTUnwrap(output).state.queue
        XCTAssertGreaterThanOrEqual(queue.count, 11)
        XCTAssertTrue(Self.isSent(queue[5]), "it keeps its place")
        XCTAssertEqual(model.clearedDepth(of: queue), 5, "and is asked about first")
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

    /// They were looked at over Wi-Fi, so nothing says that they wait. Then an update makes the
    /// feed anew where there is none: it is made without them, and owes them their posts.
    @MainActor
    func testAFeedMadeAnewWithoutANetworkOwesWhatItLeftOut() async throws {
        let model = try makeSixteenDays()
        let away: Set<String> = ["own-5", "own-6", "own-7"]
        for id in away { model.persisted.signals[id]?.textReadLongestSide = nil }
        model.persisted.checkpoint.copies = away
        model.persisted.checkpoint.lastCompletedAt = .now
        DeferredFetchGate.shared.pretended = Self.underground
        let isMade = await model.remakeFeed(passGen: model.passGeneration)
        XCTAssertTrue(isMade)
        let told = Set(model.persisted.feedState.queue.flatMap(\.orderedAssetIDs))
        XCTAssertGreaterThan(told.count, 5)
        XCTAssertTrue(told.isDisjoint(with: away))
        DeferredFetchGate.shared.pretended = Self.home
        XCTAssertTrue(model.someCanBeRead(over: Self.home), "a pass is worth it")
        XCTAssertEqual(model.takeBackWhatWaited(), away)
        XCTAssertEqual(model.persisted.checkpoint.unrankedAssetIDs, away)
    }

    /// With a network they are photographs like any others, and their posts come in
    /// as those of new ones do.
    @MainActor
    func testWhatWaitedIsTakenBack() {
        DeferredFetchGate.shared.pretended = Self.home
        let model = makeModel(["a", "b", "c"], copies: ["a", "b"], cloud: Cloud())
        model.persisted.ioFailureReasons = [
            "a": AppModel.deferredFetchReason, "never-seen": AppModel.deferredFetchReason,
        ]
        XCTAssertEqual(model.takeBackWhatWaited(), ["a"])
        XCTAssertEqual(
            model.persisted.ioFailureReasons, ["never-seen": AppModel.deferredFetchReason]
        )
    }

    /// It is asked again for its print, and its film is in iCloud today. The poster says less
    /// than what is known.
    @MainActor
    func testAPosterTellsNothingNewOfAClipThatIsKnown() async {
        let model = makeModel(["clip"], copies: [], cloud: Cloud(), mediaType: .video)
        model.persisted.signals["clip"]?.recognizedText = [
            RecognizedTextLine(text: "Harbour Street", confidence: 1)
        ]
        model.persisted.signals["clip"]?.textReadLongestSide = 1_024
        let known = model.persisted.signals["clip"]
        var poster = VisionSignals(assetID: "clip", aestheticScore: 0.1, featureVector: [1])
        poster.isGlance = true
        await model.keep(looked(at: "clip", isCopy: true, seen: poster), cameraMetadataUpdates: [:])
        XCTAssertEqual(model.persisted.signals["clip"], known)
        XCTAssertNil(model.persisted.ioFailureReasons["clip"])
    }

    /// Its file says that no camera took it, and then the Wi-Fi goes. No arrangement has heard
    /// that, so the next one decides about it.
    @MainActor
    func testWhatIsDoubtedAtTheEndIsJudgedTheNextTime() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let model = try makeSixteenDays()
        model.persisted.checkpoint.lastCompletedAt = .now
        model.owe(Set(model.persisted.assets.map(\.stableID)))
        model.picturesToRead.file = { id, mayFetch in
            guard id == "sent", mayFetch else { return (nil, nil, nil) }
            await MainActor.run { DeferredFetchGate.shared.pretended = Self.underground }
            return (false, nil, nil)
        }
        func arrange() async {
            await model.catchUp(
                reason: .libraryChange, passGen: model.passGeneration, isOwed: false
            )
        }
        await arrange()
        XCTAssertTrue(model.picturesInDoubt.holdsBack("sent"))
        XCTAssertEqual(model.persisted.checkpoint.unrankedAssetIDs, ["sent"])
        XCTAssertTrue(model.isBehind)
        await arrange()
        XCTAssertFalse(model.picturesInDoubt.holdsBack("sent"))
        XCTAssertFalse(model.isBehind)
    }

    private func looked(
        at id: String, isCopy: Bool, seen: VisionSignals? = nil
    ) -> AppModel.ScoredAsset {
        AppModel.ScoredAsset(
            sequence: 0, assetID: id,
            signals: seen ?? VisionSignals(assetID: id, aestheticScore: 0.5, featureVector: [1]),
            cropHint: nil, fullFeatureVector: [], plate: nil, failureReason: nil,
            wasCancelled: false, hasCameraMake: nil, origin: nil,
            visionDuration: .zero, isCopy: isCopy
        )
    }

    /// Three posts are on the phone, and their files name a camera. A fourth takes its time to
    /// come out of iCloud. There is enough to begin with as soon as the three were read.
    @MainActor
    func testFilesOnThePhoneAreHeardAtOnce() async {
        for isRead in [false, true] {
            DeferredFetchGate.shared.pretended = Self.home
            let ids = ["a", "b", "c", "away"]
            let model = makeModel(
                ids, copies: ["away"], cloud: Cloud(), sent: isRead ? ["a", "b", "c"] : []
            )
            model.persisted.checkpoint.lastCompletedAt = nil
            model.waitIsFinishing = true
            model.picturesToRead = PicturesToRead(
                photograph: { id, mayFetch in
                    if id == "away" {
                        guard mayFetch else { return nil }
                        do { try await Task.sleep(for: .seconds(12)) } catch { return nil }
                    }
                    return VisionAdapter.blankPicture().map {
                        .init(image: $0, wasFetched: id == "away")
                    }
                },
                film: { _, _ in nil }, copy: { _, _ in VisionAdapter.blankPicture() },
                file: { _, _ in (true, nil, nil) }
            )
            let opening = ids.map(Self.post), start = ContinuousClock.now
            _ = await model.read(
                ids, width: { 4 },
                isOutdated: { model.depthInHand(of: opening[...]) >= 3 },
                passGen: model.passGeneration
            )
            XCTAssertLessThan(ContinuousClock.now - start, .seconds(8), "read before: \(isRead)")
        }
    }

    // MARK: The opening

    func testTheFeedOpensWithWhatIsOnThePhone() {
        let queue = (0..<12).map { Self.post(of: "\($0)") }
        func order(here: Set<Int>) -> [Int] {
            OpeningOnThePhone.placing(queue, opening: 4, among: 8, isHere: { post in
                here.contains { "post-\($0)" == post.id }
            }, hardDays: HardDays(assets: [:], signals: [:])).compactMap { Int($0.id.dropFirst(5)) }
        }
        XCTAssertEqual(order(here: [1, 3, 4, 6, 7]), [1, 3, 4, 6, 0, 2, 5, 7, 8, 9, 10, 11])
        // With too few of them the best of the others stand behind them.
        XCTAssertEqual(order(here: [5]), [5, 0, 1, 2, 3, 4, 6, 7, 8, 9, 10, 11])
        // One far down is no match for the best of the feed.
        XCTAssertEqual(order(here: [9, 10]), Array(0..<12))
        XCTAssertEqual(order(here: Set(0..<12)), Array(0..<12))
    }

    /// They turned back to what they read yesterday, left the app there, and photographs came out
    /// of iCloud. The post the visit opened on still stands behind it.
    @MainActor
    func testWhoTurnedBackToYesterdayFindsTheTopWhereItWas() async throws {
        let keys = [AppModel.openingDefaultsKey, AppModel.resumePostIDDefaultsKey]
        defer { keys.forEach(UserDefaults.standard.removeObject) }
        let model = try makeSixteenDays()
        model.persisted.checkpoint.lastCompletedAt = .now
        DeferredFetchGate.shared.pretended = Self.home
        let isMade = await model.remakeFeed(passGen: model.passGeneration)
        XCTAssertTrue(isMade)
        model.persisted.feedState.queue.prefix(4).forEach { model.didShowPost(id: $0.id) }
        model.beginVisit(lastVisitAt: .now.addingTimeInterval(-30 * 3_600))
        let above = model.postsAboveTheOpening, opening = try XCTUnwrap(model.openingPostID)
        XCTAssertGreaterThan(above, 1)
        let stood = model.persisted.feedState.queue.prefix(above + 1).map(\.id)
        model.didShowPost(id: opening)
        model.didShowPost(id: stood[0], previousID: opening)
        // The pager writes down the page they are on.
        UserDefaults.standard.set(stood[0], forKey: AppModel.resumePostIDDefaultsKey)
        model.setSceneActive(false)
        await model.redraftUnread(passGen: model.passGeneration)
        XCTAssertEqual(model.persisted.feedState.queue.prefix(above + 1).map(\.id), stood)
        XCTAssertEqual(model.openingPostID, opening)
        XCTAssertEqual(model.postsAboveTheOpening, above)
    }

    /// They looked at the first post, turned no page, and put the phone on its charger. What came
    /// out of iCloud meanwhile follows that post, and the feed does not end behind it.
    @MainActor
    func testWhoHasNotTurnedAPageYetIsStillAtTheBeginning() async throws {
        let keys = [AppModel.openingDefaultsKey, AppModel.resumePostIDDefaultsKey]
        keys.forEach(UserDefaults.standard.removeObject)
        let model = try makeSixteenDays()
        model.persisted.checkpoint.lastCompletedAt = .now
        DeferredFetchGate.shared.pretended = Self.home
        let isMade = await model.remakeFeed(passGen: model.passGeneration)
        XCTAssertTrue(isMade)
        // The remake began a visit. Here nobody has opened one yet.
        keys.forEach(UserDefaults.standard.removeObject)
        let first = try XCTUnwrap(model.persisted.feedState.queue.first?.id)
        model.didShowPost(id: first)
        model.setSceneActive(false)
        await model.redraftUnread(passGen: model.passGeneration)
        XCTAssertEqual(model.persisted.feedState.queue.first?.id, first)
        XCTAssertGreaterThan(model.persisted.feedState.queue.count, 4)
    }

    /// The unread posts are arranged once more while nobody looks. Somebody looked in
    /// meanwhile and is away again: the order is theirs, and not that of the time before.
    @MainActor
    func testWhoLookedInMeanwhileKeepsTheirOrder() async throws {
        let model = try makeSixteenDays()
        model.persisted.checkpoint.lastCompletedAt = .now
        DeferredFetchGate.shared.pretended = Self.home
        let isMade = await model.remakeFeed(passGen: model.passGeneration)
        XCTAssertTrue(isMade)
        model.persisted.feedState.queue.prefix(4).forEach { model.didShowPost(id: $0.id) }
        model.setSceneActive(false)
        var isArranging = true
        let arranging = Task {
            await model.redraftUnread(passGen: model.passGeneration)
            isArranging = false
        }
        await Task.yield()
        model.setSceneActive(true)
        model.beginVisit(lastVisitAt: .now.addingTimeInterval(-30 * 3_600))
        let order = model.persisted.feedState.queue.map(\.id)
        model.didShowPost(id: order[0])
        model.setSceneActive(false)
        XCTAssertTrue(isArranging)
        await arranging.value
        XCTAssertEqual(model.persisted.feedState.queue.map(\.id), order)
    }

    /// They chose another year. What they have seen of it is on the phone, and nearly
    /// everything else has to come out of iCloud first. It comes first all the same.
    @MainActor
    func testWhatWasReadIsNotBroughtForwardForBeingOnThePhone() async throws {
        let model = try makeSixteenDays()
        model.persisted.checkpoint.lastCompletedAt = .now
        DeferredFetchGate.shared.pretended = Self.home
        let isMade = await model.remakeFeed(passGen: model.passGeneration)
        XCTAssertTrue(isMade)
        let posts = model.persisted.feedState.queue
        XCTAssertGreaterThan(posts.count, 10)
        // Of a feed that was read by half and more, everything counts as new.
        let read = posts.prefix(posts.count / 2 - 1)
        read.forEach { model.didShowPost(id: $0.id) }
        let away = Set(posts.dropFirst(read.count + 1).flatMap(\.orderedAssetIDs))
        for id in away { model.persisted.signals[id]?.textReadLongestSide = nil }
        model.persisted.checkpoint.copies = away
        let isMadeAgain = await model.remakeFeed(passGen: model.passGeneration)
        XCTAssertTrue(isMadeAgain)
        let known = Set(read.flatMap(\.orderedAssetIDs))
        let places = model.persisted.feedState.queue.indices.filter {
            !known.isDisjoint(with: model.persisted.feedState.queue[$0].orderedAssetIDs)
        }
        XCTAssertEqual(places.count, read.count)
        XCTAssertEqual(places, Array(model.persisted.feedState.queue.indices.suffix(read.count)))
    }

    /// The funeral stands where the ranking put it: behind the first half, or behind twenty.
    /// It is on the phone and nearly everything before it is in iCloud, or the globe has
    /// told most of what was before it, or both.
    func testNoHardDayIsBroughtForward() throws {
        for count in [10, 18, 24, 30, 40] {
            let place = min(20, count / 2)
            let queue = (0..<count).map { Self.post(of: "\($0)") }
            let days = HardDays(assets: [:], signals: ["\(place)": VisionSignals(
                assetID: "\(place)", aestheticScore: 0.9,
                sceneLabels: [SceneLabel("grave", confidence: 0.6)]
            )])
            let globe = Set((4..<10).map(String.init))
            for (told, isAloneHere) in [([], true), (globe, false), (globe, true)] {
                let feed = OpeningOnThePhone.placing(
                    WaitStories.holdingBack(queue, told: told),
                    isHere: { isAloneHere == ($0.id == "post-\(place)") },
                    hardDays: days
                ).map(\.id)
                let now = try XCTUnwrap(feed.firstIndex(of: "post-\(place)"))
                XCTAssertGreaterThanOrEqual(
                    now, place, "\(count) posts, \(told.count) told, alone here: \(isAloneHere)"
                )
                XCTAssertEqual(feed.count, count)
                XCTAssertEqual(Set(feed), Set(queue.map(\.id)))
            }
        }
    }

    // MARK: What is said

    /// Hotel Wi-Fi. Somebody taps "Fetch over Wi-Fi", waits, and nothing has come: the same
    /// button with the same promise would have them tap again and again.
    @MainActor
    func testSomebodyIsToldThatICloudDidNotAnswer() async {
        DeferredFetchGate.shared.pretended = Self.home
        let model = makeWaitingModel()
        let promise = model.whenTheRestJoins
        let offer = model.whatICloudHasForAFeed(most: true, hasWiFi: true)
        func isTold() -> Bool {
            model.whenTheRestJoins.contains("iCloud didn’t answer")
                && model.whatICloudHasForAFeed(most: true, hasWiFi: true).contains("iCloud didn’t answer")
        }
        XCTAssertFalse(isTold())
        model.noteInVain("away")
        XCTAssertTrue(isTold(), model.whenTheRestJoins)
        XCTAssertTrue(model.whenTheRestJoins.hasPrefix("1 photo is only in iCloud"))
        XCTAssertTrue(
            model.whatICloudHasForAFeed(most: true, hasWiFi: false).contains("Connect to Wi‑Fi"),
            "without Wi-Fi that comes first"
        )
        // Another network, and what was said of the last one is over.
        DeferredFetchGate.shared.pretended = Self.underground
        DeferredFetchGate.shared.pretended = Self.home
        XCTAssertEqual(model.whenTheRestJoins, promise)
        XCTAssertEqual(model.whatICloudHasForAFeed(most: true, hasWiFi: true), offer)
    }

    /// Somebody on a hotspot or with Low Data Mode is connected already, and is told what is in
    /// the way, in the words of Settings.
    @MainActor
    func testWhoeverIsConnectedAlreadyIsToldWhatIsInTheWay() {
        for most in [true, false] {
            let says = makeWaitingModel().whatICloudHasForAFeed(most: most, hasWiFi: false)
            XCTAssertTrue(
                says.contains("Connect to Wi‑Fi, not to a hotspot, with Low Data Mode off, and "), says
            )
        }
    }

    /// Of one that is in iCloud Photos says so. Anything else it says is about the file.
    func testOnlyWhatPhotosSaysIsInICloudIsThere() {
        let files = UnopenedFiles()
        let damaged = NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.invalidResource.rawValue)
        let away = NSError(
            domain: PHPhotosErrorDomain, code: PHPhotosError.networkAccessRequired.rawValue
        )
        func note(_ error: NSError, isInICloud: Bool = false) {
            files.note("a", came: false, reason: ShareError(nothingCame: error, isInICloud: isInICloud))
        }
        note(damaged)
        XCTAssertTrue(files.contains("a"))
        note(away)
        XCTAssertFalse(files.contains("a"))
        note(damaged, isInICloud: true)
        XCTAssertFalse(files.contains("a"))
        note(damaged)
        files.note("a", came: true, reason: nil)
        XCTAssertFalse(files.contains("a"))
        files.note("a", came: false, reason: nil)
        XCTAssertFalse(files.contains("a"), "it said nothing at all")
    }

    /// The phone could not open it, and then iCloud had it. So it is not damaged: it is read for
    /// its post like any other, and without Wi-Fi it waits for that.
    @MainActor
    func testOneThatICloudHandedOverIsNotDamaged() {
        let files = UnopenedFiles.shared
        defer { files.note("here", came: true, reason: nil) }
        DeferredFetchGate.shared.pretended = Self.home
        let model = makeWaitingModel()
        model.persisted.signals["here"]?.textReadLongestSide = nil
        files.note("here", came: false, reason: .failed)
        model.noteLooked(at: "here", isCopy: true)
        XCTAssertEqual(model.persisted.ioFailureReasons["here"], AppModel.unopenedReason)
        model.persisted.ioFailureReasons["here"] = nil
        files.note("here", came: true, reason: nil)
        model.noteLooked(at: "here", isCopy: true)
        XCTAssertNil(model.persisted.ioFailureReasons["here"])
        XCTAssertFalse(model.outOfReachAssetIDs.contains("here"))
        DeferredFetchGate.shared.pretended = Self.underground
        model.noteLooked(at: "here", isCopy: true)
        XCTAssertEqual(model.persisted.ioFailureReasons["here"], AppModel.deferredFetchReason)
    }

    /// Some came and a few did not: that is those photographs' fault.
    @MainActor
    func testICloudIsNotBlamedForAFewThatDidNotCome() {
        DeferredFetchGate.shared.pretended = Self.home
        let model = makeWaitingModel()
        let promise = model.whenTheRestJoins
        model.noteFetch(of: "came", came: true)
        for id in ["away", "b", "c"] { model.noteInVain(id) }
        XCTAssertEqual(model.whenTheRestJoins, promise)
        // So many in a row are not.
        model.noteInVain("d")
        XCTAssertTrue(model.whenTheRestJoins.contains("iCloud didn’t answer"), model.whenTheRestJoins)
        // The next try is the last word on them. They still do not come.
        model.picturesNobodyGot.beginPass()
        for id in ["away", "b", "c", "d"] { model.noteInVain(id) }
        XCTAssertEqual(model.whenTheRestJoins, promise)
    }

    @MainActor
    func testWhatIsSaidAboutTheRestIsTrueNow() {
        let model = makeModel((0..<20).map(String.init), copies: [], cloud: Cloud())
        XCTAssertEqual(model.whatIsStillToCome, "Manstu looks through new ones on its own.")

        DeferredFetchGate.shared.pretended = Self.underground
        model.persisted.ioFailureReasons["0"] = AppModel.deferredFetchReason
        XCTAssertEqual(
            model.whenTheRestJoins,
            "1 photo is only in iCloud. Manstu looks through it when you’re on Wi‑Fi."
        )
        XCTAssertEqual(model.whatIsStillToCome, "Manstu looks through new ones on its own.", "nobody misses one")

        var low = Self.home
        low.isSavingPower = true
        DeferredFetchGate.shared.pretended = low
        model.persisted.ioFailureReasons["1"] = AppModel.deferredFetchReason
        XCTAssertEqual(
            model.whenTheRestJoins,
            "2 photos are only in iCloud. Manstu looks through them on Wi‑Fi while your iPhone charges, or when you ask."
        )
        XCTAssertEqual(
            model.whatIsStillToCome, "Manstu still has to look through the rest."
        )
    }

    /// Nothing is fetched for a phone that has no room, until somebody asks.
    @MainActor
    func testAFullPhoneIsNotPromisedThatTheRestComesByItself() {
        DeferredFetchGate.shared.pretended = Self.home
        let model = makeWaitingModel()
        XCTAssertEqual(model.whatIsStillToCome, "Manstu still has to look through the rest.")
        model.storageIsFull = true
        XCTAssertFalse(fetches(model))
        XCTAssertEqual(model.whatIsStillToCome, "The rest is only in iCloud, and you can fetch it in Settings.")
        XCTAssertTrue(model.whenTheRestJoins.hasSuffix("looks through it when you ask."), model.whenTheRestJoins)
    }

    /// The last arrangement reads the whole feed in one go. With all of its pictures in
    /// memory at once, iOS would end the app on an old phone.
    @MainActor
    func testAFetchedPictureIsLetGoOfWhenItWasRead() async {
        DeferredFetchGate.shared.pretended = Self.home
        let ids = (0..<120).map { "away-\($0)" }
        let model = makeModel(ids, copies: Set(ids), cloud: Cloud())
        let pictures = PicturesInMemory()
        model.picturesToRead = PicturesToRead(
            photograph: { _, _ in
                try? await Task.sleep(for: .milliseconds(5))
                return pictures.picture().map { .init(image: $0, wasFetched: true) }
            },
            film: { _, _ in nil }, copy: { _, _ in VisionAdapter.blankPicture() },
            file: { _, _ in (true, nil, nil) }
        )
        _ = await model.read(ids, width: { 4 }, passGen: model.passGeneration)
        let count = pictures.count.withLock { $0 }
        XCTAssertEqual(count.made, 120)
        XCTAssertLessThan(count.most, 30)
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
        // Nobody has looked at that one. This one was judged, and only its words are missing.
        tired.persisted.signals["away"] = VisionSignals(
            assetID: "away", aestheticScore: 0.5, featureVector: [1]
        )
        XCTAssertFalse(fetches(tired), "Settings says that it waits for the charger")
        low.hasExternalPower = true
        DeferredFetchGate.shared.pretended = low
        XCTAssertTrue(fetches(tired))
    }

    /// Nothing that is learned of them can be written down, so every start would download
    /// them again.
    @MainActor
    func testAFullPhoneFetchesNothingByItself() {
        DeferredFetchGate.shared.pretended = Self.home
        let model = makeWaitingModel()
        model.storageIsFull = true
        XCTAssertFalse(fetches(model))
        for (reason, goesOn) in [
            (IndexReason.libraryChange, false), (.background, false), (.manual, true),
            (.fetchWaiting, true),
        ] {
            model.indexingAllowsNetworkFetch = true
            model.passRunningReason = reason
            XCTAssertEqual(model.mayStillFetch(Self.home, isOpen: true), goesOn, "\(reason)")
        }
        XCTAssertEqual(
            model.whenTheRestJoins,
            "1 photo is only in iCloud. Manstu looks through it when you ask."
        )
        model.passRunningReason = nil
        XCTAssertTrue(model.mayFetchToRead, "what a post is about to be shown with")
        // One that was in the middle of it when the room was gone has asked already.
        model.askedICloudAtChange = DeferredFetchGate.shared.changes
        model.storageIsFull = false
        XCTAssertFalse(fetches(model))
        model.photoAuthorization = .authorized
        model.roomCameBack()
        XCTAssertEqual(model.passLaunchInFlight, .libraryChange)
        model.photoAuthorization = .denied
        model.passLaunchInFlight = nil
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

/// Counts the pictures it made that are still in memory.
private final class PicturesInMemory: @unchecked Sendable {
    struct Count { var now = 0, most = 0, made = 0 }
    let count = OSAllocatedUnfairLock(initialState: Count())
    func picture() -> CGImage? {
        let size = 1_024 * 768 * 4
        let bytes = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        memset(bytes, 0x80, size)
        count.withLock { $0.now += 1; $0.made += 1; $0.most = max($0.most, $0.now) }
        guard let provider = CGDataProvider(
            dataInfo: Unmanaged.passRetained(self).toOpaque(), data: bytes, size: size,
            releaseData: { info, data, _ in
                UnsafeMutableRawPointer(mutating: data).deallocate()
                guard let info else { return }
                let me = Unmanaged<PicturesInMemory>.fromOpaque(info).takeRetainedValue()
                me.count.withLock { $0.now -= 1 }
            }
        ) else { return nil }
        return CGImage(
            width: 768, height: 1_024, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 768 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}
#endif
