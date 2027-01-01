#if DEBUG
import AVFoundation
import os
import ReplayCore
import XCTest
@testable import Replay

/// A pass that has to wait, is left alone or hears nothing: it loses no photograph by it.
@MainActor
final class PassTests: XCTestCase {
    private struct NotNow: Error {}

    private static let home = DeferredFetchGate.Reading(
        hasUnmeteredNetwork: true, hasExternalPower: false, hasEnoughBattery: true
    )
    private static let underground = DeferredFetchGate.Reading(
        hasUnmeteredNetwork: false, hasExternalPower: false, hasEnoughBattery: true
    )

    override func setUp() async throws { try await tearDown() }

    override func tearDown() async throws {
        DeferredFetchGate.shared.pretended = nil
        PretendPhone.removeLibraryFile()
        // Where the reader of a feed that was made anew is.
        UserDefaults.standard.removeObject(forKey: AppModel.resumePostIDDefaultsKey)
    }

    // MARK: A phone

    /// Everything is judged. What is in `read` was read and measured as well.
    private func makeModel(
        _ records: [AssetRecord], posts: [[String]], read: Set<String> = [],
        copies: Set<String> = []
    ) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        model.vision = VisionAdapter(reader: WordReader { _, _ in [] }, isInBackground: { false })
        model.picturesToRead = Self.pictures()
        var state = PersistedReplayState()
        state.assets = records
        for id in Set(posts.joined()) {
            state.signals[id] = VisionSignals(
                assetID: id, aestheticScore: 0.5, featureVector: [1]
            )
            state.checkpoint.scoredAssetIDs.insert(id)
        }
        for id in read {
            state.signals[id]?.textReadLongestSide = 1_024
            state.signals[id]?.framing = PhotoFraming()
        }
        state.checkpoint.copies = copies
        state.checkpoint.lastCompletedAt = .now
        state.checkpoint.walls = PipelineRules.walls
        state.feedState.rulesEpoch = PipelineRules.epoch
        state.feedState.queue = posts.map(Self.post)
        model.replacePersistedStateForTesting(state)
        model.shownUnmeasuredAssetIDs = []
        addTeardownBlock { @MainActor in
            model.passGeneration &+= 1
            model.indexTask?.cancel()
            model.pendingSaveTask?.cancel()
            model.passWatchdogTask?.cancel()
        }
        return model
    }

    private static func post(of ids: [String]) -> PostSpec {
        PostSpec(
            id: "post-\(ids[0])", archetype: .montage, orderedAssetIDs: ids,
            cropRects: [:], headline: "Kitchen", subhead: "May 2, 2024",
            trackID: "track", seed: 1,
            provenance: PostProvenance(
                lens: .outing, clusterID: "cluster", candidateID: "candidate"
            ),
            cohesionScore: 1
        )
    }

    private static func photograph(_ id: String, minute: Int = 0) -> AssetRecord {
        AssetRecord(
            stableID: id, creationDate: .now.addingTimeInterval(Double(minute - 600) * 60),
            mediaType: .photo, pixelWidth: 3_000, pixelHeight: 4_000, hasCameraMetadata: true
        )
    }

    /// Everything but `away` is on the phone. That comes over Wi-Fi.
    private static func pictures(
        away: Set<String> = [], film: AVAsset? = nil
    ) -> PicturesToRead {
        nonisolated(unsafe) let film = film
        return PicturesToRead(
            photograph: { id, mayFetch in
                guard !away.contains(id) || mayFetch else { return nil }
                return VisionAdapter.blankPicture().map {
                    .init(image: $0, wasFetched: away.contains(id))
                }
            },
            film: { _, mayFetch in mayFetch ? film : nil },
            copy: { _, _ in VisionAdapter.blankPicture() }
        )
    }

    /// Whether `work` ends by itself within so many seconds.
    private func ends(
        within seconds: Double, _ work: @escaping @MainActor () async -> Void
    ) async -> Bool {
        let isDone = OSAllocatedUnfairLock(initialState: false)
        let task = Task { @MainActor in
            await work()
            isDone.withLock { $0 = true }
        }
        let start = ContinuousClock.now
        while !isDone.withLock({ $0 }), ContinuousClock.now - start < .seconds(seconds) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        task.cancel()
        return isDone.withLock { $0 }
    }

    // MARK: Refused behind another app

    /// iOS refuses the reading ahead of the reader while the library is looked at beside it.
    /// Without anybody who reads on, the feed would stay as short as it is until the end.
    func testAScanEndsWhenTheReadingBesideItWasRefused() async {
        let clip = AssetRecord(
            stableID: "clip", creationDate: .now, mediaType: .video, duration: 5
        )
        let others = (0..<4_000).map { Self.photograph("other-\($0)", minute: -$0) }
        let model = makeModel([clip] + others, posts: [["clip"]])
        model.persisted.checkpoint.lastCompletedAt = nil
        var reveal = StreamingRevealState()
        reveal.isOpen = true
        model.persisted.feedState.streamingReveal = reveal
        model.vision = VisionAdapter(
            reader: WordReader { _, _ in throw NotNow() }, isInBackground: { true },
            refusal: { throw NotNow() }
        )
        // A clip, because a photograph always has words in the simulator.
        model.picturesToRead.film = { _, _ in AVURLAsset(url: URL(filePath: "/nothing.mov")) }
        let stop = await model.lookAtTheRest(passGen: model.passGeneration)
        XCTAssertEqual(stop, .atBoundary)
        XCTAssertFalse(Task.isCancelled)
        XCTAssertNotNil(model.persisted.signals["clip"], "it is asked again")
        XCTAssertLessThan(model.persisted.checkpoint.scoredAssetIDs.count, 4_001)
        XCTAssertGreaterThan(model.persisted.checkpoint.scoredAssetIDs.count, 1, "and that is kept")
    }

    /// The day of a post that stands in front of the reader is looked at to its end, then that
    /// of the next one. What somebody has read of a day stays as it is, so half of one is no use.
    func testBehindTheReaderEachDayIsLookedAtToItsEnd() async {
        let noon = Calendar.current.startOfDay(for: .now).addingTimeInterval(43_200), each = 12
        let library = (0..<60 * each).map { at in
            AssetRecord(
                stableID: "\(at / each)-\(at % each)", creationDate: noon.addingTimeInterval(
                    Double(at % each) * 600 - Double(1 + at / each) * 5 * 86_400
                ),
                pixelWidth: 3_000, pixelHeight: 4_000, hasCameraMetadata: true
            )
        }
        // The feed has opened on two photographs of each of these days. The first is read.
        let told = [44, 31, 4, 52, 17, 40, 9, 26, 58]
        let model = makeModel(library, posts: told.map { ["\($0)-2", "\($0)-7"] })
        model.persisted.checkpoint.lastCompletedAt = nil
        var reveal = StreamingRevealState()
        (reveal.isOpen, reveal.seenDepth) = (true, 2)
        model.persisted.feedState.streamingReveal = reveal
        PhoneState.tell(["REPLAY_PACE": "200", "REPLAY_HEAT": "nominal"])
        defer { PhoneState.tell() }
        let pass = Task { _ = await model.lookAtTheRest(passGen: model.passGeneration) }
        let start = ContinuousClock.now, before = model.persisted.checkpoint.scoredAssetIDs.count
        while model.persisted.checkpoint.scoredAssetIDs.count < before + 45,
              ContinuousClock.now - start < .seconds(20) {
            try? await Task.sleep(for: .milliseconds(5))
        }
        model.passGeneration &+= 1
        pass.cancel()
        await pass.value
        let looked = Dictionary(grouping: model.persisted.checkpoint.scoredAssetIDs) {
            Int($0.prefix { $0 != "-" }) ?? -1
        }.mapValues(\.count)
        XCTAssertEqual(Set(looked.keys), Set(told), "no other day")
        XCTAssertEqual(told[1...4].map { looked[$0] }, Array(repeating: each, count: 4), "\(looked)")
        XCTAssertEqual(told[6...].map { looked[$0] }, [2, 2, 2], "\(looked)")
    }

    /// The feed that grows behind the reader. Days of twelve photographs, five days apart, and
    /// one journey of three days. The feed has opened on two photographs of each of thirty days,
    /// the second day of the journey is the tenth of them, and the reader is on the first post.
    /// Two more days have no post: all of one was looked at, and nine photographs of the other.
    private func growing(knowing journeys: [[String]]?) throws -> (
        model: AppModel, told: [String], days: [String: [String]]
    ) {
        let each = 12, home = Coordinate(latitude: 10, longitude: 10)
        let june = DateComponents(calendar: .current, year: 2022, month: 6, day: 1, hour: 11).date!
        var library: [AssetRecord] = [], days: [String: [String]] = [:]
        func day(_ name: String, _ number: Int, at place: Coordinate) {
            days[name] = (0..<each).map { "\(name)-\($0)" }
            library += (0..<each).map {
                AssetRecord(
                    stableID: "\(name)-\($0)",
                    creationDate: june.addingTimeInterval(Double(number) * 86_400 + Double($0) * 900),
                    coordinate: place, pixelWidth: 3_000, pixelHeight: 4_000, hasCameraMetadata: true
                )
            }
        }
        for number in 0..<60 { day("day\(number)", number * 5, at: home) }
        for number in 0..<3 {
            day("away\(number)", 151 + number, at: Coordinate(latitude: 14, longitude: 14))
        }
        var told = (0..<29).map { "day\($0 * 23 % 58)" }
        told.insert("away1", at: 9)
        let model = makeModel(library, posts: told.map { ["\($0)-2", "\($0)-7"] })
        model.musicLibrary = try MusicLibrary.load()
        // Each is of an occasion of its own, or a rebuild takes them for one that is told again.
        for (at, name) in told.enumerated() {
            model.persisted.feedState.queue[at].provenance = PostProvenance(
                lens: .day, clusterID: "day:\(name)", candidateID: name, eventIDs: [name]
            )
        }
        let looked = model.persisted.checkpoint.scoredAssetIDs.sorted()
            + days["day58"]! + days["day59"]!.prefix(9)
        for (at, id) in looked.enumerated() {
            var signals = VisionSignals(
                assetID: id, aestheticScore: 0.8,
                faceRects: [NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.26)],
                sceneLabels: [SceneLabel("people", confidence: 0.8)],
                featureVector: (0..<96).map { $0 == at ? 1 : 0 }
            )
            (signals.textReadLongestSide, signals.framing) = (1_024, PhotoFraming())
            model.persisted.signals[id] = signals
            model.persisted.checkpoint.scoredAssetIDs.insert(id)
        }
        model.persisted.checkpoint.lastCompletedAt = nil
        var reveal = StreamingRevealState()
        (reveal.isOpen, reveal.seenDepth) = (true, 1)
        reveal.revealedPostIDs = model.persisted.feedState.queue.map(\.id)
        model.persisted.feedState.streamingReveal = reveal
        model.knownJourneys = journeys
        model.beginPassForTesting()
        return (model, told, days)
    }

    /// Looks at the rest until so many were looked at, and says after how many of them the feed
    /// was arranged again each time.
    private func lookBehindTheReader(
        _ model: AppModel, at count: Int, slowlyFrom news: Int = 90
    ) async throws -> [Int] {
        let before = model.persisted.checkpoint.scoredAssetIDs.count, began = Date.now
        defer { PhoneState.tell() }
        let pass = Task { _ = await model.lookAtTheRest(passGen: model.passGeneration) }
        let start = ContinuousClock.now, posts = model.persisted.feedState.queue.count
        var isSlow: Bool?
        while model.persisted.checkpoint.scoredAssetIDs.count < before + count,
              ContinuousClock.now - start < .seconds(60) {
            // However busy this Mac is, not much is looked at while the feed is arranged, nor
            // from the end of the ninth day on until the new one is up.
            let looked = model.persisted.checkpoint.scoredAssetIDs.count - before
            let waits = model.rebuildsRunning > 0
                || looked >= news && model.persisted.feedState.queue.count == posts
            if isSlow != waits {
                isSlow = waits
                PhoneState.tell([
                    "REPLAY_PACE": waits ? "10" : "100", "REPLAY_HEAT": "nominal", "REPLAY_LOW_POWER": "0",
                ])
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        let looked = model.persisted.checkpoint.scoredAssetIDs.count - before
        model.passGeneration &+= 1
        pass.cancel()
        await pass.value
        XCTAssertGreaterThanOrEqual(looked, count)
        XCTAssertLessThan(looked, PassRerunSchedule.first, "by then it is arranged again in any case")
        let trace = try Data(contentsOf: .applicationSupportDirectory.appending(path: "Replay/first-open-v1.ndjson"))
        return trace.split(separator: UInt8(ascii: "\n")).compactMap {
            guard let line = try? JSONSerialization.jsonObject(with: $0) as? [String: Any],
                  line["e"] as? String == "rerun.start", let wall = line["wall"] as? Double,
                  wall >= began.timeIntervalSince1970, let scored = line["scored"] as? Double,
                  // The app the tests run in reads a library of its own and writes here too.
                  (before...before + looked).contains(Int(scored))
            else { return nil }
            return Int(scored) - before
        }
    }

    /// The app was ended in the middle, so nobody knows of the journey before the feed has been
    /// arranged again. From then on its days are looked at together. And the feed is made of
    /// days that are known to their end.
    func testTheFirstRebuildBehindTheReaderKnowsTheJourneysAndTellsWholeDays() async throws {
        let (model, told, days) = try growing(knowing: nil)
        let rebuilds = try await lookBehindTheReader(model, at: 200)
        XCTAssertEqual(rebuilds.count, 1, "\(rebuilds)")
        let looked = model.persisted.checkpoint.scoredAssetIDs
        func isKnown(_ day: String) -> Bool { days[day]!.allSatisfy(looked.contains) }
        XCTAssertEqual(["away0", "away1", "away2"].filter(isKnown), ["away0", "away1", "away2"])
        XCTAssertFalse(told.allSatisfy(isKnown), "the journey did not wait for all the others")
        let shown = Set(model.persisted.feedState.queue.flatMap(\.orderedAssetIDs))
        XCTAssertFalse(shown.isDisjoint(with: days["day58"]!), "a day that is known has a post now")
        XCTAssertTrue(shown.isDisjoint(with: days["day59"]!), "and one that is only begun has none")
    }

    /// The feed is arranged again when the next posts can be told better, and not after every
    /// sixty photographs because they could be before.
    func testWhatTheFeedWasArrangedWithIsNoNews() async throws {
        let (model, told, days) = try growing(knowing: [])
        let rebuilds = try await lookBehindTheReader(model, at: 260)
        XCTAssertEqual(rebuilds.count, 1, "\(rebuilds)")
        // The day of the first post and those of the next eight, ten photographs each.
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(rebuilds.first), 90)
        let looked = model.persisted.checkpoint.scoredAssetIDs
        XCTAssertTrue(told[..<9].flatMap { days[$0]! }.allSatisfy(looked.contains))
    }

    /// Somebody turns to the next post while the feed is arranged without it, and the new feed
    /// tells more of that day. That does not come right behind the post they are on.
    func testWhatARebuildTellsOfADayTheyJustSawKeepsItsDistance() async throws {
        let window = AppModel.pipelineConfiguration.occasionSpacingPositions
        let names = ["first", "next", "next again"] + (0...window).map { "other\($0)" }
        let noon = Calendar.current.startOfDay(for: .now).addingTimeInterval(43_200)
        let library = names.enumerated().map { at, name in
            var record = Self.photograph(name)
            record.creationDate = noon.addingTimeInterval(name == "next again" ? -23 * 3_600 : -Double(at) * 86_400)
            return record
        }
        let model = makeModel(library, posts: [["first"], ["next"]], read: ["first", "next"])
        model.musicLibrary = try MusicLibrary.load()
        func post(_ name: String) -> PostSpec {
            var post = Self.post(of: [name])
            let date = library.first { $0.stableID == name }!.creationDate
            post.captionInputs = CaptionInputs(startDate: date, endDate: date, season: .summer, assetCount: 1)
            return post
        }
        for name in names {
            var signals = VisionSignals(assetID: name, aestheticScore: 0.8, featureVector: [1])
            (signals.textReadLongestSide, signals.framing) = (1_024, PhotoFraming())
            model.persisted.signals[name] = signals
            model.persisted.checkpoint.scoredAssetIDs.insert(name)
        }
        model.persisted.checkpoint.lastCompletedAt = nil
        model.persisted.feedState.queue = ["first", "next"].map(post)
        var reveal = StreamingRevealState()
        (reveal.isOpen, reveal.seenDepth, reveal.revealedPostIDs) = (true, 1, ["post-first"])
        model.persisted.feedState.streamingReveal = reveal
        let made = await model.rebuiltFeed(
            readingThrough: names.count, passGen: model.passGeneration,
            placing: { _ in
                (reveal.seenDepth, reveal.revealedPostIDs) = (2, ["post-first", "post-next"])
                model.persisted.feedState.streamingReveal = reveal
                return names.filter { $0 != "next" }.map(post)
            }
        )
        let queue = try XCTUnwrap(made).state.queue.flatMap(\.orderedAssetIDs)
        XCTAssertEqual(queue.prefix(2), ["first", "next"])
        XCTAssertEqual(Set(queue), Set(names))
        let again = try XCTUnwrap(queue.firstIndex(of: "next again"))
        XCTAssertGreaterThan(again - 1, window, "\(queue)")
    }

    /// The first feed is ready while the app is behind another one, and what was still on its
    /// way is called off. The pass took that for a refusal and ended before the feed opened.
    func testWhatWasCalledOffBehindAnotherAppWasRefusedByNobody() async {
        let clip = AssetRecord(
            stableID: "clip", creationDate: .now, mediaType: .video, duration: 5
        )
        let model = makeModel([clip], posts: [["clip"]])
        model.persisted.checkpoint.lastCompletedAt = nil
        model.waitIsFinishing = true
        model.vision = VisionAdapter(reader: WordReader { _, _ in [] }, isInBackground: { true })
        let isAsked = OSAllocatedUnfairLock(initialState: false)
        model.picturesToRead.film = { _, _ in
            isAsked.withLock { $0 = true }
            try? await Task.sleep(for: .seconds(60))
            return nil
        }
        let pass = Task {
            _ = await model.read(
                ["clip"], width: { 1_024 }, isOutdated: { isAsked.withLock { $0 } },
                passGen: model.passGeneration
            )
            return Task.isCancelled
        }
        let wasStopped = await pass.value
        XCTAssertTrue(isAsked.withLock { $0 })
        XCTAssertFalse(wasStopped)
        XCTAssertTrue(model.needsWords("clip"), "it is asked again")
    }

    /// One moment of a clip did for the opening, and nobody answered about its words. The clip
    /// left its post, and the whole of it is looked at with its story all the same.
    func testAClipOfTheOpeningNobodyCouldReadIsLookedAtBehindTheReader() async throws {
        let clip = AssetRecord(stableID: "clip", creationDate: .now, mediaType: .video, duration: 5)
        let others = (0..<30).map { Self.photograph("other-\($0)", minute: -$0) }
        let model = makeModel([clip, Self.photograph("first")] + others, posts: [["first"], ["clip"]], read: ["first"])
        model.musicLibrary = try MusicLibrary.load()
        model.persisted.checkpoint.lastCompletedAt = nil
        model.persisted.signals["clip"]?.isGlance = true
        var reveal = StreamingRevealState()
        (reveal.isOpen, reveal.seenDepth, reveal.revealedPostIDs) = (true, 1, ["post-first"])
        model.persisted.feedState.streamingReveal = reveal
        let url = try await clipOnDisk()
        model.picturesToRead.film = { _, _ in AVURLAsset(url: url) }
        model.vision = VisionAdapter(reader: WordReader(patience: .init(
            first: .milliseconds(100), afterwards: .milliseconds(100), again: .seconds(600),
            altogether: .milliseconds(200)
        )) { _, _ in
            await Task.detached { try? await Task.sleep(for: .seconds(600)) }.value
            return []
        }, isInBackground: { false })
        _ = await model.readOn(posts: 2, width: { 1 }, passGen: model.passGeneration)
        XCTAssertEqual(model.persisted.feedState.queue.map(\.orderedAssetIDs), [["first"]], "its post has left")
        XCTAssertEqual(model.persisted.ioFailureReasons["clip"], AppModel.failedReadingReason)
        XCTAssertTrue(model.persisted.checkpoint.scoredAssetIDs.contains("clip"))
        model.vision = VisionAdapter(reader: WordReader { _, _ in [] }, isInBackground: { false })
        let stop = await model.lookAtTheRest(passGen: model.passGeneration)
        XCTAssertNil(stop)
        XCTAssertTrue(others.allSatisfy { model.persisted.checkpoint.scoredAssetIDs.contains($0.stableID) })
        XCTAssertTrue(model.persisted.checkpoint.scoredAssetIDs.contains("clip"), "nobody looked at it again")
    }

    // MARK: Nobody reads

    /// Neither reader has answered for longer than anybody waits. That is no verdict on the
    /// picture that was asked about.
    func testASilentReaderSaysNothingAboutAPicture() async throws {
        let clip = AssetRecord(
            stableID: "clip", creationDate: .now, mediaType: .video, duration: 5
        )
        let model = makeModel([clip], posts: [["clip"]])
        let reader = WordReader(patience: .init(
            first: .milliseconds(100), afterwards: .milliseconds(100), again: .seconds(600),
            altogether: .milliseconds(200)
        )) { _, _ in
            await Task.detached { try? await Task.sleep(for: .seconds(600)) }.value
            return []
        }
        model.vision = VisionAdapter(reader: reader, isInBackground: { false })
        let url = try await clipOnDisk()
        model.picturesToRead.film = { _, _ in AVURLAsset(url: url) }
        _ = await model.read(["clip"], width: { 1 }, passGen: model.passGeneration)
        XCTAssertNotNil(model.persisted.signals["clip"])
        XCTAssertTrue(model.needsWords("clip"), "it is still to be read")
        XCTAssertEqual(model.persisted.ioFailureReasons["clip"], AppModel.failedReadingReason)
    }

    /// Both readers were given up, and read again. Of the clips that come first some are not
    /// asked about, and those are still to be read.
    func testAClipNobodyWasAskedAboutIsStillToBeRead() async throws {
        let url = try await clipOnDisk()
        let ids = (0..<8).map { "clip-\($0)" }
        let model = makeModel(
            ids.map {
                AssetRecord(stableID: $0, creationDate: .now, mediaType: .video, duration: 5)
            },
            posts: ids.map { [$0] }
        )
        let isStill = OSAllocatedUnfairLock(initialState: true)
        let reader = WordReader(patience: .init(
            first: .seconds(1), afterwards: .seconds(1), again: .milliseconds(500),
            altogether: .milliseconds(200)
        )) { _, _ in
            let time = Duration.milliseconds(isStill.withLock { $0 } ? 600_000 : 500)
            await Task.detached { try? await Task.sleep(for: time) }.value
            return [RecognizedTextLine(text: "Harbour Street", confidence: 1)]
        }
        model.vision = VisionAdapter(reader: reader, isInBackground: { false })
        model.picturesToRead.film = { _, _ in AVURLAsset(url: url) }
        _ = try? await reader.words(in: XCTUnwrap(VisionAdapter.blankPicture()))
        isStill.withLock { $0 = false }
        try await Task.sleep(for: .milliseconds(600))
        _ = await model.read(ids, width: { 4 }, passGen: model.passGeneration)
        for id in ids {
            let signal = try XCTUnwrap(model.persisted.signals[id], id)
            XCTAssertNotEqual(
                signal.recognizedText?.first?.text == "Harbour Street", model.needsWords(id), id
            )
        }
    }

    private func clipOnDisk() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try await ShareExportTests.makeClip(at: url)
        return url
    }

    // MARK: A film that comes slowly

    /// Its pictures take longer than a pass may be silent. The pass goes on without it, and
    /// asks again another time.
    func testAFilmThatTakesTooLongHoldsUpNobody() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let url = try await clipOnDisk()
        let clip = AssetRecord(
            stableID: "clip", creationDate: .now, mediaType: .video, duration: 5
        )
        let model = makeModel(
            [clip, Self.photograph("a")], posts: [["clip"], ["a"]], copies: ["clip"]
        )
        model.picturesToRead = Self.pictures(film: AVURLAsset(url: url))
        let decoded = OSAllocatedUnfairLock(initialState: 0)
        model.vision = VisionAdapter(
            reader: WordReader { _, _ in [] }, isInBackground: { false },
            decode: { generator, time in
                decoded.withLock { $0 += 1 }
                await Task.detached { try? await Task.sleep(for: .seconds(20)) }.value
                return try await generator.image(at: time)
            }
        )
        model.patienceWithAFilm = .seconds(1)
        let start = ContinuousClock.now
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(15))
        XCTAssertEqual(model.posts.map(\.id), ["post-a"])
        XCTAssertNotNil(model.persisted.signals["clip"], "it was judged, and that is still true")
        XCTAssertEqual(model.persisted.ioFailureReasons["clip"], AppModel.failedFetchReason)
        XCTAssertEqual(decoded.withLock { $0 }, 1, "it is not asked twice")
        XCTAssertEqual(model.lanesReading, 0)
    }

    // MARK: Nothing left to read

    /// The post on the glass keeps a deleted photograph until the page is turned. Nobody can
    /// read or measure that one.
    func testReadingOnEndsWhenAPhotographOfThePostOnScreenIsGone() async {
        let model = makeModel(
            [Self.photograph("a"), Self.photograph("b")], posts: [["a", "b"]], read: ["a", "b"]
        )
        XCTAssertEqual(model.clearedDepth, 1)
        model.onScreenPostID = "post-a"
        model.persisted.assets.removeAll { $0.stableID == "a" }
        model.persisted.signals["a"] = nil
        model.rebuildAssetIndex()
        model.trimDeletedPhotographs()
        XCTAssertEqual(model.persisted.feedState.queue.first?.orderedAssetIDs, ["a", "b"])
        model.setSceneActive(false)
        let hasEnded = await ends(within: 5) {
            await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        }
        XCTAssertTrue(hasEnded)
    }

    // MARK: The heat

    /// Reading costs more than all the looking does together. On a phone that is dangerously
    /// hot it stands still too, but for the posts the reader is about to get to.
    func testAPhoneTooHotReadsOnlyWhatComesNext() async throws {
        defer { PhoneState.tell() }
        let ids = (0..<24).map { "p\($0)" }
        func model() -> AppModel {
            makeModel(
                ids.enumerated().map { Self.photograph($1, minute: $0 * 5) }, posts: ids.map { [$0] }
            )
        }
        func standsStill(_ phone: AppModel) async throws -> Int {
            _ = await ends(within: 10) {
                while phone.isShortOfPosts || phone.lanesReading > 0 {
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
            let ready = phone.clearedDepth
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(phone.clearedDepth, ready, "it stands still")
            let heartbeat = try XCTUnwrap(phone.lastPassHeartbeat)
            XCTAssertLessThan(heartbeat.duration(to: .now), .seconds(0.9), "on purpose")
            return ready
        }
        PhoneState.tell(["REPLAY_HEAT": "critical"])
        let phone = model()
        let reading = Task { await phone.readTheRestOfTheFeed(passGen: phone.passGeneration) }
        let first = try await standsStill(phone)
        XCTAssertTrue((9...12).contains(first), "\(first) posts ahead of somebody who begins")
        // Somebody turns the pages, and never comes to an end that is only the heat's.
        var reveal = StreamingRevealState()
        reveal.isOpen = true
        reveal.seenDepth = first - 2
        phone.persisted.feedState.streamingReveal = reveal
        let second = try await standsStill(phone)
        XCTAssertTrue((first + 7...first + 10).contains(second), "\(first), then \(second)")
        PhoneState.tell(["REPLAY_HEAT": "fair"])
        await reading.value
        XCTAssertEqual(phone.clearedDepth, ids.count)
        XCTAssertEqual(phone.posts.count, ids.count)

        // A pass that is called off meanwhile ends.
        PhoneState.tell(["REPLAY_HEAT": "critical"])
        let other = model()
        let called = Task { await other.readTheRestOfTheFeed(passGen: other.passGeneration) }
        _ = try await standsStill(other)
        called.cancel()
        let hasEnded = await ends(within: 2) { await called.value }
        XCTAssertTrue(hasEnded)

        // A feed that was made anew is a finished one, and nobody counts how far somebody is. It
        // goes by the page they are on, and by the one behind the last post.
        let anew = model()
        let going = Task { await anew.readTheRestOfTheFeed(passGen: anew.passGeneration) }
        defer { going.cancel() }
        let few = try await standsStill(anew)
        XCTAssertTrue((9...12).contains(few), "\(few) posts ahead of somebody who begins")
        anew.didShowPost(id: try XCTUnwrap(anew.posts.last?.id))
        let more = try await standsStill(anew)
        XCTAssertGreaterThanOrEqual(more, few + 6, "\(few), then \(more)")
        for _ in 0..<4 where anew.posts.count < ids.count {
            let known = anew.posts.count
            anew.didReachFeedTail()
            let hasCome = await ends(within: 10) {
                while anew.posts.count == known { try? await Task.sleep(for: .milliseconds(20)) }
            }
            XCTAssertTrue(hasCome, "nobody waits behind the last of \(known) for the phone to cool down")
        }
        XCTAssertEqual(anew.posts.count, ids.count)
    }

    // MARK: Somebody in a hurry

    /// Whoever goes to the next post as soon as they have stood on this one for so long and the
    /// views have been told that there is one.
    @MainActor
    private final class Thumb {
        private(set) var reached: [String] = []
        /// What the feed has taken from in front of them, or put there.
        private(set) var moved = 0
        private var told: UInt64?
        private var shown: [String] = []
        private var task: Task<Void, Never>?

        init(on model: AppModel, every gap: Double) {
            task = Task { [weak self] in
                var turned = ContinuousClock.now
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(20))
                    guard let self else { return }
                    if told != model.persistedStateRevision {
                        told = model.persistedStateRevision
                        shown = model.posts.map(\.id)
                        if !shown.starts(with: reached) { moved += 1 }
                    }
                    guard ContinuousClock.now - turned > .seconds(gap) else { continue }
                    // Without a next one they turn to the loading page.
                    guard let next = shown.dropFirst(reached.count).first else {
                        model.readerIsAtTheEnd = true
                        continue
                    }
                    model.readerIsAtTheEnd = false
                    model.readerTurns(to: next)
                    reached.append(next)
                    turned = .now
                }
            }
        }

        func stop() { task?.cancel() }
    }

    /// Waits until it is so, and says whether it became so.
    private func until(within seconds: Double = 60, _ isTrue: () -> Bool) async -> Bool {
        let start = ContinuousClock.now
        while !isTrue(), ContinuousClock.now - start < .seconds(seconds) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        return isTrue()
    }

    /// A feed that is still being made: a post for each of `told`, of which the first eight have
    /// been read. The picture of one that is `slow` comes when the test lets it, and of one
    /// that is `gone` never.
    private func growingFeed(
        _ told: [String], besides others: [String] = [], slow: Set<String> = [], gone: Set<String> = []
    ) throws -> (model: AppModel, comes: OSAllocatedUnfairLock<Bool>) {
        let all = told + others
        let model = makeModel(
            all.enumerated().map { Self.photograph($1, minute: -$0 * 3_000) },
            posts: all.map { [$0] }, read: Set(told.prefix(8))
        )
        model.musicLibrary = try MusicLibrary.load()
        model.persisted.feedState.queue.removeLast(others.count)
        let comes = OSAllocatedUnfairLock(initialState: false)
        model.picturesToRead.photograph = { id, _ in
            while slow.contains(id), !comes.withLock({ $0 }) {
                guard (try? await Task.sleep(for: .milliseconds(20))) != nil else { return nil }
            }
            return gone.contains(id)
                ? nil : VisionAdapter.blankPicture().map { .init(image: $0, wasFetched: false) }
        }
        model.persisted.checkpoint.lastCompletedAt = nil
        var reveal = StreamingRevealState()
        reveal.isOpen = true
        model.persisted.feedState.streamingReveal = reveal
        model.beginPassForTesting()
        PhoneState.tell(["REPLAY_HEAT": "nominal", "REPLAY_LOW_POWER": "0"])
        addTeardownBlock { @MainActor in PhoneState.tell() }
        return (model, comes)
    }

    /// Somebody has turned to one post after the other, a fifth of a second each, and to the last
    /// of them so long `ago`. The feed had so many `published` then.
    private func turned(
        _ model: AppModel, to last: Int, published: Int, ago: Double = 0
    ) throws {
        for depth in 1...last {
            model.persisted.feedState.streamingReveal = StreamingRevealPolicy.recordSeen(
                state: try XCTUnwrap(model.persisted.feedState.streamingReveal), depth: depth,
                assembledQueueIDs: model.persisted.feedState.queue.map(\.id),
                publishedDepth: published, configuration: AppModel.pipelineConfiguration,
                libraryIsComplete: false, at: .now - .seconds(ago + 0.2 * Double(last - depth))
            )
        }
    }

    private func seen(_ model: AppModel) -> Int {
        model.persisted.feedState.streamingReveal?.seenDepth ?? 0
    }

    /// What somebody was promised, then `new`, then what is left of the old feed.
    private func arranged(_ model: AppModel, with new: [String]) -> [PostSpec] {
        let promised = model.persisted.feedState.streamingReveal?.revealedPostIDs ?? []
        let old = model.persisted.feedState.queue
        return old.filter { promised.contains($0.id) } + new.map { Self.post(of: [$0]) }
            + old.filter { !promised.contains($0.id) }
    }

    /// The feed is arranged anew and waits for its pictures. Whoever has read what there was gets
    /// the next posts of the old one meanwhile, and keeps each where they met it.
    func testPostsComeOutWhileTheFeedIsArrangedAnew() async throws {
        let old = (0..<24).map { "old\($0)" }, new = (0..<5).map { "new\($0)" }
        let (model, comes) = try growingFeed(old, besides: new, slow: Set(new))
        let thumb = Thumb(on: model, every: 0.3)
        let hasBegun = await until { seen(model) == 5 }
        XCTAssertTrue(hasBegun)
        let making = Task {
            await model.rebuiltFeed(
                readingThrough: model.posts.count + 2, passGen: model.passGeneration,
                placing: { _ in self.arranged(model, with: new) }
            )
        }
        let goesOn = await until(within: 30) { seen(model) >= 14 }
        XCTAssertTrue(goesOn, "they stand still after \(seen(model)) posts")
        comes.withLock { $0 = true }
        let made = await making.value
        thumb.stop()
        model.apply(try XCTUnwrap(made))
        let queue = model.persisted.feedState.queue.map(\.id)
        XCTAssertEqual(Array(queue.prefix(thumb.reached.count)), thumb.reached)
        XCTAssertEqual(thumb.moved, 0)
        XCTAssertEqual(queue.dropFirst(thumb.reached.count).prefix(5), new.map { "post-\($0)" }[...])
        XCTAssertEqual(Set(queue).count, queue.count)
    }

    /// A picture that does not come out of iCloud holds back its own post, and not the ones
    /// behind it.
    func testAPictureThatDoesNotComeHoldsBackOnlyItsOwnPost() async throws {
        let (model, comes) = try growingFeed((0..<14).map { "old\($0)" }, slow: ["old8"])
        let thumb = Thumb(on: model, every: 0.2)
        let hasRead = await until { seen(model) == 8 }
        XCTAssertTrue(hasRead)
        let reading = Task {
            await model.readOn(posts: 2, width: { 4 }, isUrgent: true, passGen: model.passGeneration)
        }
        let goesOn = await until(within: 30) { seen(model) >= 11 }
        XCTAssertTrue(goesOn, "they stand still after \(seen(model)) posts")
        XCTAssertFalse(thumb.reached.contains("post-old8"))
        comes.withLock { $0 = true }
        _ = await reading.value
        let isThere = await until { thumb.reached.contains("post-old8") }
        XCTAssertTrue(isThere, "it comes when it has been read")
        XCTAssertEqual(thumb.moved, 0)
        thumb.stop()
    }

    /// Four pictures wait for iCloud, one in every lane there is. What is on the phone is read
    /// beside them.
    func testPicturesThatWaitForICloudLeaveALaneForThePhone() async throws {
        let away = Set((8..<12).map { "old\($0)" })
        let (model, comes) = try growingFeed((0..<40).map { "old\($0)" }, slow: away)
        model.persisted.checkpoint.copies = away
        DeferredFetchGate.shared.pretended = Self.home
        let thumb = Thumb(on: model, every: 0.2)
        let hasRead = await until { seen(model) == 8 }
        XCTAssertTrue(hasRead)
        let reading = Task {
            await model.readOn(posts: 4, width: { 4 }, isUrgent: true, passGen: model.passGeneration)
        }
        let goesOn = await until(within: 30) { seen(model) >= 14 }
        XCTAssertTrue(goesOn, "they stand still after \(seen(model)) posts")
        XCTAssertTrue(thumb.reached.allSatisfy { !away.contains(String($0.dropFirst(5))) })
        comes.withLock { $0 = true }
        _ = await reading.value
        let areThere = await until { away.isSubset(of: thumb.reached.map { String($0.dropFirst(5)) }) }
        XCTAssertTrue(areThere, "they come when they have been read")
        XCTAssertEqual(thumb.moved, 0)
        thumb.stop()
    }

    /// Reading takes a post out, and somebody is through with nearly all they have. What may not
    /// be shown is left out, and the feed is not arranged once more before they get it. Of two
    /// that no camera took the one with their friends in it stays.
    func testAFeedSomebodyIsShortOfIsArrangedOnce() async throws {
        for wasRead in [false, true] { try await arrangeOnce(where: wasRead) }
    }

    /// - Parameter wasRead: the two were read before, and only their files are heard now.
    private func arrangeOnce(where wasRead: Bool) async throws {
        let old = (0..<24).map { "old\($0)" }, new = (0..<5).map { "new\($0)" }
        let (model, _) = try growingFeed(old, besides: new, gone: ["new1"])
        DeferredFetchGate.shared.pretended = Self.home
        for at in model.persisted.assets.indices
        where ["new2", "new3"].contains(model.persisted.assets[at].stableID) {
            model.persisted.assets[at].pixelWidth = 1_200
            model.persisted.assets[at].pixelHeight = 1_600
            model.persisted.assets[at].hasCameraMetadata = nil
        }
        model.rebuildAssetIndex()
        for id in ["new2", "new3"] where wasRead {
            model.persisted.signals[id]?.textReadLongestSide = 1_024
            model.persisted.signals[id]?.framing = PhotoFraming()
        }
        XCTAssertEqual(model.unjudged(among: new).count, wasRead ? 2 : 0)
        model.persisted.signals["new3"]?.faceRects = (0..<4).map {
            NormalizedRect(x: 0.1 + 0.2 * Double($0), y: 0.3, width: 0.12, height: 0.16)
        }
        model.picturesToRead.file = { _, _ in (false, nil, nil) }
        let plan = StoryPlan(assets: model.persisted.assets, trips: [], deviceTimeZone: .current)
        let thumb = Thumb(on: model, every: 0.3)
        let hasBegun = await until { seen(model) == 6 }
        XCTAssertTrue(hasBegun)
        var times = 0
        let made = await model.rebuiltFeed(
            readingThrough: model.posts.count + 2, storyByStory: plan, passGen: model.passGeneration,
            placing: { _ in
                times += 1
                return self.arranged(model, with: new)
            }
        )
        thumb.stop()
        XCTAssertEqual(times, 1)
        let queue = try XCTUnwrap(made).state.queue.flatMap(\.orderedAssetIDs)
        XCTAssertEqual(queue.filter(new.contains), ["new0", "new3", "new4"])
        XCTAssertGreaterThanOrEqual(
            model.clearedDepth(of: try XCTUnwrap(made).state.queue, isNew: true), model.posts.count
        )
    }

    /// A friend sent the picture of the next post, which is heard while the feed is arranged anew.
    /// Whoever turns to that post keeps it, also where the new feed does not tell it, and it is no
    /// reason to throw the new feed away. Whoever does not gets it with the new one.
    func testWhatIsHeardWhileAFeedIsArrangedHoldsUpNobody() async throws {
        for isTurnedTo in [true, false] {
            let old = (0..<24).map { "old\($0)" }, new = (0..<5).map { "new\($0)" }
            let (model, comes) = try growingFeed(old, besides: new, slow: Set(new))
            DeferredFetchGate.shared.pretended = Self.home
            let at = try XCTUnwrap(model.persisted.assets.firstIndex { $0.stableID == "old8" })
            model.persisted.assets[at].pixelWidth = 1_200
            model.persisted.assets[at].pixelHeight = 1_600
            model.persisted.assets[at].hasCameraMetadata = nil
            model.rebuildAssetIndex()
            model.persisted.signals["old8"]?.faceRects = (0..<4).map {
                NormalizedRect(x: 0.1 + 0.2 * Double($0), y: 0.3, width: 0.12, height: 0.16)
            }
            model.picturesToRead.file = { _, _ in (false, nil, nil) }
            let plan = StoryPlan(assets: model.persisted.assets, trips: [], deviceTimeZone: .current)
            let thumb = Thumb(on: model, every: 0.3)
            let hasBegun = await until { seen(model) == 8 }
            XCTAssertTrue(hasBegun)
            if !isTurnedTo { thumb.stop() }
            // An arrangement begins when the prints are there, and so does the question to the walls.
            model.embeddingLoad = Task { @MainActor in
                for _ in 0..<1_000 where !model.picturesInDoubt.isOpen("old8") {
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }
            let making = Task {
                await model.rebuiltFeed(
                    readingThrough: model.posts.count + 2, storyByStory: plan, passGen: model.passGeneration,
                    placing: { _ in
                        self.arranged(model, with: new).filter { !isTurnedTo || $0.id != "post-old8" }
                    }
                )
            }
            let isThere = await until(within: 20) {
                isTurnedTo ? thumb.reached.contains("post-old8") : model.posts.contains { $0.id == "post-old8" }
            }
            XCTAssertTrue(isThere)
            comes.withLock { $0 = true }
            let made = await making.value
            thumb.stop()
            XCTAssertEqual(thumb.reached.contains("post-old8"), isTurnedTo)
            let queue = try XCTUnwrap(made).state.queue
            XCTAssertTrue(queue.contains { $0.orderedAssetIDs == ["old8"] }, "\(isTurnedTo)")
            XCTAssertGreaterThanOrEqual(model.clearedDepth(of: queue, isNew: true), model.posts.count)
        }
    }

    /// They came to the end of the old feed while the new one was arranged. What they met stands in
    /// front of it, so it is up as soon as the next few posts have been read, and not after twenty.
    func testANewFeedIsUpAsSoonAsTheNextFewPostsAreRead() async throws {
        let old = (0..<24).map { "old\($0)" }, new = (0..<30).map { "new\($0)" }
        let (model, _) = try growingFeed(old, besides: new)
        let plan = StoryPlan(assets: model.persisted.assets, trips: [], deviceTimeZone: .current)
        _ = await model.readOn(posts: 14, width: { 4 }, isUrgent: true, passGen: model.passGeneration)
        XCTAssertGreaterThanOrEqual(model.posts.count, 22)
        for post in model.posts.prefix(6) { model.readerTurns(to: post.id) }
        var met: [String] = []
        let output = await model.rebuiltFeed(
            readingThrough: model.posts.count + 2, storyByStory: plan, passGen: model.passGeneration,
            placing: { _ in
                // It was arranged for somebody who had met six.
                let queue = self.arranged(model, with: new)
                met = model.posts.map(\.id)
                for id in met.dropFirst(6) { model.readerTurns(to: id) }
                return queue
            }
        )
        let queue = try XCTUnwrap(output).state.queue
        XCTAssertLessThan(new.filter { !model.needsWords($0) }.count, 10)
        XCTAssertEqual(Array(queue.prefix(met.count).map(\.id)), met)
        XCTAssertGreaterThanOrEqual(model.clearedDepth(of: queue, isNew: true), met.count + 2)
    }

    /// The next post was ready when they turned to the last one they have, and is held back since.
    /// They stand at the loading page and do not rest on a picture, so they are still in a hurry.
    func testWhoeverStandsAtTheLoadingPageIsStillInAHurry() async throws {
        let old = (0..<24).map { "old\($0)" }, new = (0..<5).map { "new\($0)" }
        let (model, comes) = try growingFeed(old, besides: new, slow: Set(new))
        for depth in 1...8 {
            model.persisted.feedState.streamingReveal = StreamingRevealPolicy.recordSeen(
                state: try XCTUnwrap(model.persisted.feedState.streamingReveal), depth: depth,
                assembledQueueIDs: model.persisted.feedState.queue.map(\.id), publishedDepth: 9,
                configuration: AppModel.pipelineConfiguration, libraryIsComplete: false,
                at: .now - .seconds(6 + 0.3 * Double(8 - depth))
            )
        }
        XCTAssertEqual(model.posts.count, 8)
        model.readerIsAtTheEnd = true
        let making = Task {
            await model.rebuiltFeed(
                readingThrough: model.posts.count + 2, passGen: model.passGeneration,
                placing: { _ in self.arranged(model, with: new) }
            )
        }
        let goesOn = await until(within: 30) { model.posts.count >= 10 }
        XCTAssertTrue(goesOn, "they stand still after \(model.posts.count) posts")
        comes.withLock { $0 = true }
        _ = await making.value
    }

    /// A rebuild reads, and ten posts in a row hold a photograph that cannot be shown. It is left out
    /// of them, as it is at any other time, and nobody waits behind it until the rebuild is up.
    func testWhatCannotBeShownHoldsNobodyUpWhileARebuildReads() async throws {
        let old = (0..<24).map { "old\($0)" }, gone = Set(old[8..<18])
        let (model, comes) = try growingFeed(old, besides: ["new"], slow: ["new"], gone: gone)
        let thumb = Thumb(on: model, every: 0.2)
        let hasRead = await until { seen(model) == 8 }
        XCTAssertTrue(hasRead)
        let reading = Task { await model.read(["new"], width: { 4 }, passGen: model.passGeneration) }
        let goesOn = await until(within: 30) { seen(model) >= 12 }
        XCTAssertTrue(goesOn, "they stand still after \(seen(model)) posts")
        XCTAssertTrue(gone.isDisjoint(with: thumb.reached.map { String($0.dropFirst(5)) }))
        XCTAssertEqual(thumb.moved, 0)
        comes.withLock { $0 = true }
        _ = await reading.value
        thumb.stop()
    }

    /// Somebody in a hurry always wants more. What a rebuild asks itself takes turns with that, or it
    /// would not be up before they have read everything the old feed holds.
    func testARebuildIsNotKeptWaitingByWhoeverGoesOnMeanwhile() async throws {
        let old = (0..<24).map { "old\($0)" }, new = (0..<5).map { "new\($0)" }
        let (model, _) = try growingFeed(old, besides: new)
        for depth in 1...8 {
            model.persisted.feedState.streamingReveal = StreamingRevealPolicy.recordSeen(
                state: try XCTUnwrap(model.persisted.feedState.streamingReveal), depth: depth,
                assembledQueueIDs: model.persisted.feedState.queue.map(\.id), publishedDepth: 8,
                configuration: AppModel.pipelineConfiguration, libraryIsComplete: false,
                at: .now - .seconds(0.2 * Double(8 - depth))
            )
        }
        model.readerIsAtTheEnd = true
        let asked = OSAllocatedUnfairLock(initialState: [String]()), photograph = model.picturesToRead.photograph
        model.picturesToRead.photograph = { id, mayFetch in
            asked.withLock { $0.append(id) }
            return await photograph(id, mayFetch)
        }
        _ = await model.read(new, width: { 1 }, passGen: model.passGeneration)
        let order = asked.withLock { $0 }
        XCTAssertEqual(order.first, "old8", "and they do not wait for the rebuild")
        XCTAssertEqual(order.prefix(10).filter(new.contains), new)
        XCTAssertGreaterThanOrEqual(model.posts.count, 11)
    }

    /// A picture of the old feed is still on its way out of iCloud when the new feed is done. Who
    /// waits for that one does not wait for the picture, which stays unread and has not failed.
    func testAPictureOfTheOldFeedDoesNotHoldUpTheNewOne() async throws {
        let old = (0..<24).map { "old\($0)" }, new = (0..<3).map { "new\($0)" }
        for (isArranged, isInICloud) in [(false, false), (false, true), (true, false), (true, true)] {
            let (model, _) = try growingFeed(old, besides: new, slow: ["old8"])
            if isInICloud { model.persisted.checkpoint.copies = ["old8"] }
            DeferredFetchGate.shared.pretended = Self.home
            try turned(model, to: 8, published: 8)
            model.readerIsAtTheEnd = true
            let isDone = await ends(within: 20) {
                if isArranged {
                    _ = await model.rebuiltFeed(
                        readingThrough: model.posts.count + new.count, passGen: model.passGeneration,
                        placing: { _ in self.arranged(model, with: new) }
                    )
                } else {
                    _ = await model.read(new, width: { 4 }, passGen: model.passGeneration)
                }
            }
            XCTAssertTrue(isDone, "arranged \(isArranged), in iCloud \(isInICloud)")
            XCTAssertEqual(new.filter(model.needsWords), [])
            XCTAssertTrue(model.needsWords("old8"))
            XCTAssertNil(model.persisted.ioFailureReasons["old8"])
        }
    }

    /// One that is on the phone is there in a moment, and nobody reads it twice.
    func testWhatIsNearlyReadForTheReaderIsReadToItsEnd() async throws {
        for isArranged in [false, true] {
            let (model, _) = try growingFeed((0..<24).map { "old\($0)" }, besides: ["new"])
            try turned(model, to: 8, published: 8)
            model.readerIsAtTheEnd = true
            let photograph = model.picturesToRead.photograph
            let times = OSAllocatedUnfairLock(initialState: 0)
            model.picturesToRead.photograph = { id, mayFetch in
                if id == "old8" {
                    times.withLock { $0 += 1 }
                    // Longer than it takes to arrange so few.
                    try? await Task.sleep(for: .milliseconds(600))
                }
                return await photograph(id, mayFetch)
            }
            if isArranged {
                _ = await model.rebuiltFeed(
                    readingThrough: model.posts.count + 1, passGen: model.passGeneration,
                    placing: { _ in self.arranged(model, with: ["new"]) }
                )
            } else {
                _ = await model.read(["new"], width: { 2 }, passGen: model.passGeneration)
            }
            XCTAssertFalse(model.needsWords("new"), "arranged \(isArranged)")
            XCTAssertFalse(model.needsWords("old8"), "arranged \(isArranged)")
            XCTAssertEqual(times.withLock { $0 }, 1, "arranged \(isArranged)")
        }
    }

    /// Somebody turned quickly to the last post there was, and rests on it. They are in no hurry
    /// as long as they stay, and are in one behind it.
    func testWhoeverRestsOnTheLastPostIsInNoHurry() async throws {
        let (model, _) = try growingFeed((0..<24).map { "old\($0)" })
        try turned(model, to: 8, published: 8, ago: 600)
        XCTAssertNil(model.hurry, "there is no next one yet")
        model.readerIsAtTheEnd = true
        XCTAssertNotNil(model.hurry, "they wait behind it")
        _ = await model.readOn(
            posts: 6, width: { 4 }, isUrgent: true, passGen: model.passGeneration
        )
        XCTAssertGreaterThan(model.posts.count, 10)
        XCTAssertNotNil(model.hurry, "these are ready, and it is another step to the screen")
        model.readerIsAtTheEnd = false
        XCTAssertNil(model.hurry, "the next one came while they looked at it")
    }

    /// Somebody waits at the loading page, and several posts are ready one right after the other.
    /// All of them are put out, and not only the first.
    func testAllThatIsReadyComesToWhoeverWaitsAtTheLoadingPage() async throws {
        let (model, _) = try growingFeed((0..<24).map { "old\($0)" })
        try turned(model, to: 8, published: 8, ago: 20)
        model.readerIsAtTheEnd = true
        // What the screen has, which hears of it only when it is told.
        var told = model.persistedStateRevision, shown = model.posts.count
        let screen = Task {
            while !Task.isCancelled {
                if told != model.persistedStateRevision {
                    (told, shown) = (model.persistedStateRevision, model.posts.count)
                }
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
        _ = await model.read(
            (8..<14).map { "old\($0)" }, width: { 4 }, passGen: model.passGeneration
        )
        let isShown = await until(within: 2) { shown == model.posts.count }
        screen.cancel()
        XCTAssertGreaterThanOrEqual(model.posts.count, 14)
        XCTAssertTrue(isShown, "\(model.posts.count) are ready, and \(shown) are on the screen")
    }

    /// Somebody reads on while the feed is arranged anew, and it tells what they meet meanwhile
    /// again: the same days, or some of the same pictures. Those posts make room for the ones
    /// they have met. So the next few are others, and unless these are read the whole feed is
    /// thrown away.
    func testANewFeedThatTellsAgainWhatTheyMetMeanwhileIsTaken() async throws {
        for (tellsTheDays, rests) in [(true, false), (false, false), (true, true), (false, true)] {
            let old = (0..<24).map { "old\($0)" }, new = (0..<40).map { "new\($0)" }
            let (model, _) = try growingFeed(old, besides: new)
            let plan = StoryPlan(assets: model.persisted.assets, trips: [], deviceTimeZone: .current)
            func told(_ post: PostSpec, day: Int) -> PostSpec {
                let noon = Date(timeIntervalSince1970: 1_600_041_600 + Double(day) * 86_400)
                var post = post
                post.captionInputs = CaptionInputs(
                    startDate: noon, endDate: noon, season: .summer, assetCount: 1
                )
                return post
            }
            if tellsTheDays {
                model.setQueue(model.persisted.feedState.queue.enumerated().map { told($1, day: $0) })
            }
            // They are on the sixth of eight, and on the twelfth of sixteen when it is arranged.
            try turned(model, to: 6, published: 8)
            let made = await model.rebuiltFeed(
                readingThrough: model.posts.count + 2, storyByStory: plan,
                passGen: model.passGeneration,
                placing: { _ in
                    let had = model.persisted.feedState.queue
                    // The first eighteen are about the six they turn to meanwhile.
                    let again = new.enumerated().map { at, id in
                        tellsTheDays ? told(Self.post(of: [id]), day: at < 18 ? 6 + at % 6 : at + 90)
                            : Self.post(of: at < 18 ? [id, "old\(6 + at % 6)"] : [id])
                    }
                    let shown = Set(again.flatMap(\.orderedAssetIDs))
                    for id in old[8..<16] {
                        model.persisted.signals[id]?.textReadLongestSide = 1_024
                        model.persisted.signals[id]?.framing = PhotoFraming()
                    }
                    model.publishPersistedState()
                    try? self.turned(model, to: 12, published: 16, ago: rests ? 8 : 0)
                    return Array(had.prefix(6)) + again
                        + had.dropFirst(6).filter { shown.isDisjoint(with: $0.orderedAssetIDs) }
                }
            )
            let queue = try XCTUnwrap(made).state.queue
            XCTAssertEqual(queue.prefix(12).map(\.id), old.prefix(12).map { "post-\($0)" })
            // As `lengthenFeed` asks.
            let depth = model.clearedDepth(of: queue, isNew: true)
            XCTAssertGreaterThanOrEqual(
                depth, rests ? model.posts.count : 14, "days \(tellsTheDays), rests \(rests)"
            )
        }
    }

    /// A whole row of pictures that nobody can read stands behind what they have met. Each is
    /// asked for once, and the next posts are there all the same.
    func testARowOfPicturesNobodyCanReadDoesNotCostTheNewFeed() async throws {
        let old = (0..<24).map { "old\($0)" }, new = (0..<30).map { "new\($0)" }
        let gone = Set(new.prefix(18))
        let (model, _) = try growingFeed(old, besides: new, gone: gone)
        let plan = StoryPlan(assets: model.persisted.assets, trips: [], deviceTimeZone: .current)
        try turned(model, to: 7, published: 8)
        let asked = OSAllocatedUnfairLock(initialState: [String]()), photograph = model.picturesToRead.photograph
        model.picturesToRead.photograph = { id, mayFetch in
            asked.withLock { $0.append(id) }
            return await photograph(id, mayFetch)
        }
        let made = await model.rebuiltFeed(
            readingThrough: model.posts.count + 2, storyByStory: plan, passGen: model.passGeneration,
            placing: { _ in self.arranged(model, with: new) }
        )
        let vain = asked.withLock { $0 }.filter(gone.contains)
        XCTAssertEqual(vain.count, Set(vain).count, "\(vain)")
        let queue = try XCTUnwrap(made).state.queue
        XCTAssertGreaterThanOrEqual(model.clearedDepth(of: queue, isNew: true), 9)
        XCTAssertEqual(queue.dropFirst(7).first?.id, "post-new18")
    }

    /// Whoever takes their time is given nothing ahead of a rebuild, and gets the same feed as
    /// ever. So does everybody on a phone that is hot or saves power.
    func testWhoeverTakesTheirTimeIsGivenNothingAhead() async throws {
        let old = (0..<24).map { "old\($0)" }, new = (0..<5).map { "new\($0)" }
        // The last one turned quickly to a post behind which there was none, ten minutes ago.
        for (pace, heat, saves, isGiven, ago) in [
            (6.0, "nominal", "0", false, 0.0), (1.0, "serious", "0", false, 0), (1.0, "nominal", "1", false, 0),
            (1.0, "nominal", "0", true, 0), (0.2, "nominal", "0", false, 600),
        ] {
            let (model, comes) = try growingFeed(old, besides: new, slow: Set(new))
            PhoneState.tell(["REPLAY_HEAT": heat, "REPLAY_LOW_POWER": saves])
            for depth in 1...5 {
                model.persisted.feedState.streamingReveal = StreamingRevealPolicy.recordSeen(
                    state: try XCTUnwrap(model.persisted.feedState.streamingReveal), depth: depth,
                    assembledQueueIDs: model.persisted.feedState.queue.map(\.id),
                    publishedDepth: ago > 0 ? 5 : 8,
                    configuration: AppModel.pipelineConfiguration, libraryIsComplete: false,
                    at: .now - .seconds(ago + pace * Double(5 - depth))
                )
            }
            var times = 0, arrangement: [String] = []
            let making = Task {
                await model.rebuiltFeed(
                    readingThrough: model.posts.count + 2, passGen: model.passGeneration,
                    placing: { _ in
                        times += 1
                        let queue = self.arranged(model, with: new)
                        arrangement = queue.map(\.id)
                        return queue
                    }
                )
            }
            let isMore = await until(within: isGiven ? 30 : 2) { model.posts.count > 8 }
            XCTAssertEqual(isMore, isGiven, "\(pace) seconds a post, \(heat), \(saves), \(ago)")
            comes.withLock { $0 = true }
            let made = await making.value
            model.apply(try XCTUnwrap(made))
            if !isGiven {
                XCTAssertEqual(model.persisted.feedState.queue.map(\.id), arrangement)
                XCTAssertEqual(times, 1)
            }
        }
    }

    /// Whoever is through with sixteen posts before a rebuild is there gets it sooner.
    func testAFeedSomebodyIsInAHurryWithIsArrangedAgainSooner() async throws {
        let (model, _, _) = try growing(knowing: [])
        let thumb = Thumb(on: model, every: 1.2)
        let hasBegun = await until { seen(model) == 3 }
        XCTAssertTrue(hasBegun)
        let rebuilds = try await lookBehindTheReader(
            model, at: 120, slowlyFrom: PassRerunSchedule.worthAnother
        )
        thumb.stop()
        let first = try XCTUnwrap(rebuilds.first)
        XCTAssertGreaterThanOrEqual(first, PassRerunSchedule.worthAnother)
        XCTAssertLessThan(first, 90, "as for anybody else")
        XCTAssertEqual(thumb.moved, 0)
    }

    // MARK: The clocks

    /// iOS stops the app for longer than anybody waits for a picture. The library answers a
    /// moment after it wakes up, and that is in time.
    nonisolated func testNobodyIsLateBecauseTheAppWasStopped() async throws {
        var helper: pid_t = 0
        let script = "sleep 1; kill -STOP \(getpid()); sleep 5; kill -CONT \(getpid())"
        var words: [UnsafeMutablePointer<CChar>?] = [strdup("sh"), strdup("-c"), strdup(script), nil]
        defer { words.forEach { free($0) } }
        guard posix_spawn(&helper, "/bin/sh", nil, nil, &words, nil) == 0 else {
            throw XCTSkip("nobody can stop the app here")
        }
        let began = ContinuousClock.now
        // Ten seconds, of which five are slept away, and the answer needs two of the others.
        let heard = await LibraryRequest<Int>.ask(patience: .seconds(4)) { hear in
            let answer = Task.detached {
                for _ in 0..<20 { try? await Task.sleep(for: .milliseconds(100)) }
                hear(.init(value: 7, isLast: true))
            }
            return { answer.cancel() }
        }
        try XCTSkipIf(ContinuousClock.now - began < .seconds(5), "the app was not stopped")
        XCTAssertEqual(heard.value, 7)
        XCTAssertFalse(heard.gaveUp)
    }

    // MARK: The night

    /// A finished feed over photographs of the library, nobody has read one of them, and
    /// iCloud does not say a word.
    private func standingPass() async throws -> (AppModel, Task<Void, Never>, [String]) {
        let phone = try PretendPhone()
        let library = await PhotoLibraryAdapter().fetchMetadata().filter { $0.mediaType == .photo }
        try XCTSkipIf(library.count < 3, "there is no library here")
        let records = Array(library.prefix(3)), ids = records.map(\.stableID)
        phone.inLibrary = Set(ids)
        phone.writeLibrary()
        let model = makeModel(records, posts: ids.map { [$0] })
        model.persistence = AppPersistence(root: phone.folder)
        model.photoAuthorization = .authorized
        model.picturesToRead.photograph = { _, _ in
            try? await Task.sleep(for: .seconds(600))
            return nil
        }
        let standing = Task { await model.indexLibrary(reason: .libraryChange) }
        model.indexTask = standing
        for _ in 0..<500 where model.lanesReading == 0 {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(model.isIndexing)
        return (model, standing, ids)
    }

    /// The app was left in the middle of a pass, and that pass is still in memory when iOS
    /// gives it the night.
    func testANightBeginsWhereAPassStoodStill() async throws {
        let (model, standing, ids) = try await standingPass()
        model.isSceneActive = false
        model.picturesToRead = Self.pictures()
        let night = model.nightPass()
        XCTAssertEqual(model.indexTask, night, "whoever opens the app can call it off")
        let hasEnded = await ends(within: 40) {
            await night.value
            await standing.value
        }
        XCTAssertTrue(hasEnded)
        XCTAssertEqual(model.passesEnteredThisProcess, 2)
        XCTAssertFalse(model.isIndexing)
        XCTAssertNil(model.pendingIndexReason)
        for id in ids { XCTAssertFalse(model.needsWords(id), id) }
    }

    func testTheEndOfTheNightEndsItsPass() async throws {
        let (model, standing, _) = try await standingPass()
        model.isSceneActive = false
        let night = model.nightPass()
        for _ in 0..<250 where model.passesEnteredThisProcess < 2 || model.lanesReading == 0 {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(model.passesEnteredThisProcess, 2)
        let hasEnded = await ends(within: 20) {
            night.cancel()
            await night.value
            await standing.value
        }
        XCTAssertTrue(hasEnded)
        XCTAssertFalse(model.isIndexing)
    }

    // MARK: Only away

    /// A feed that is being read behind its first posts, and the Wi-Fi goes.
    private func shortenedPost(
        papers: Set<String> = []
    ) async -> (AppModel, whole: [String]) {
        let ids = ["a", "away-1", "b", "c", "away-2", "d"]
        let away: Set = ["away-1", "away-2"]
        DeferredFetchGate.shared.pretended = Self.underground
        let model = makeModel(
            ids.enumerated().map { Self.photograph($1, minute: $0 * 5) }
                + [Self.photograph("before", minute: -4_000)],
            posts: [["before"], ids], read: Set(ids + ["before"]).subtracting(away), copies: away
        )
        model.picturesToRead = Self.pictures(away: away)
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertEqual(model.posts.map(\.orderedAssetIDs), [["before"], ["a", "b", "c", "d"]])
        return (model, ids)
    }

    func testWhatWasOnlyAwayComesBackToItsPost() async {
        let (model, ids) = await shortenedPost()
        let before = model.persisted.feedState.queue
        // Without a network nothing changes.
        await model.catchUp(reason: .libraryChange, passGen: model.passGeneration, isOwed: false)
        XCTAssertEqual(model.persisted.feedState.queue, before)

        DeferredFetchGate.shared.pretended = Self.home
        await model.catchUp(reason: .libraryChange, passGen: model.passGeneration, isOwed: false)
        XCTAssertEqual(model.posts.map(\.orderedAssetIDs), [["before"], ids])
        XCTAssertEqual(model.posts.last?.id, "post-a")
    }

    func testAPostSomebodyHasSeenIsNotChanged() async {
        let (model, _) = await shortenedPost()
        let post = model.persisted.feedState.queue[1]
        model.persisted.feedState.tellingHistory["cluster"] = [TellingRecord(
            seed: post.seed, openingAssetID: "a", headline: post.headline,
            assetIDs: Set(post.orderedAssetIDs), wasSeen: true, seenAt: .now
        )]
        DeferredFetchGate.shared.pretended = Self.home
        await model.catchUp(reason: .libraryChange, passGen: model.passGeneration, isOwed: false)
        let now = model.persisted.feedState.queue.first { $0.id == post.id }
        XCTAssertEqual(now?.orderedAssetIDs, post.orderedAssetIDs)
    }

    /// One of the two that were away was hidden meanwhile.
    func testWhatWasHiddenMeanwhileStaysOut() async {
        let (model, _) = await shortenedPost()
        model.persisted.feedState.hiddenAssetIDs.insert("away-2")
        DeferredFetchGate.shared.pretended = Self.home
        await model.catchUp(reason: .libraryChange, passGen: model.passGeneration, isOwed: false)
        XCTAssertEqual(model.posts.last?.orderedAssetIDs, ["a", "away-1", "b", "c", "d"])
    }

    // MARK: Another app for a moment

    /// Off the charger only a phone in somebody's hand may download. A look at another app
    /// does not end that for the rest of the pass.
    func testADownloadGoesOnAfterALookAtAnotherApp() async {
        DeferredFetchGate.shared.pretended = Self.home
        let records = (0..<7).map { Self.photograph("away-\($0)") }
        let model = makeModel(records, posts: [])
        let isAway = OSAllocatedUnfairLock(initialState: false)
        model.isInBackground = { isAway.withLock { $0 } }
        model.indexingAllowsNetworkFetch = true
        model.askedICloudAtChange = DeferredFetchGate.shared.changes
        model.isSceneActive = true
        var looked: [Int] = []
        let stop = await model.look(
            at: LookLine(records.map(\.stableID)), readsHeaders: false,
            passGen: model.passGeneration
        ) { count in
            looked.append(count)
            if count == 1 {
                isAway.withLock { $0 = true }
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    isAway.withLock { $0 = false }
                }
            }
            return nil
        }
        XCTAssertNil(stop)
        XCTAssertEqual(looked, Array(1...7))
        XCTAssertTrue(model.indexingAllowsNetworkFetch)
        XCTAssertGreaterThan(
            model.persisted.ioFailureReasons.values.count { $0 == AppModel.failedFetchReason }, 1,
            "the others were asked for after it"
        )
        XCTAssertNil(model.askedICloudAtChange, "and what was on its way meanwhile is asked again")
    }

    /// Wi-Fi goes while they are away, and then it is over.
    func testAPassDoesNotWaitForAPhoneThatMayNotFetch() async {
        DeferredFetchGate.shared.pretended = Self.home
        let records = (0..<7).map { Self.photograph("away-\($0)") }
        let model = makeModel(records, posts: [])
        model.isInBackground = { true }
        model.indexingAllowsNetworkFetch = true
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            DeferredFetchGate.shared.pretended = Self.underground
        }
        let hasEnded = await ends(within: 20) {
            _ = await model.look(
                at: LookLine(records.map(\.stableID)), readsHeaders: false,
                passGen: model.passGeneration
            ) { _ in nil }
        }
        XCTAssertTrue(hasEnded)
        XCTAssertFalse(model.indexingAllowsNetworkFetch)
    }

    /// The charger is pulled out in the night, and nobody comes to the front.
    func testANightDoesNotWaitForSomebody() {
        var charging = Self.home
        charging.hasExternalPower = true
        DeferredFetchGate.shared.pretended = charging
        for (reason, goesOn) in [(IndexReason.background, false), (.libraryChange, true)] {
            let model = makeModel([], posts: [])
            model.isInBackground = { true }
            model.passRunningReason = reason
            model.indexingAllowsNetworkFetch = true
            XCTAssertTrue(model.mayStillFetch(charging))
            XCTAssertFalse(model.mayStillFetch(Self.home))
            XCTAssertEqual(model.indexingAllowsNetworkFetch, goesOn)
        }
    }

    // MARK: A phone that cannot spare it

    /// Settings says that they wait for the charger, or until somebody asks.
    func testATiredPhoneTakesNothingBackByItself() {
        for spoil: (inout DeferredFetchGate.Reading) -> Void in [
            { $0.hasEnoughBattery = false }, { $0.isSavingPower = true }, { $0.isHot = true },
        ] {
            var tired = Self.home
            spoil(&tired)
            DeferredFetchGate.shared.pretended = tired
            func back(_ reason: IndexReason?, isFinished: Bool = true) -> Bool {
                let model = makeModel([Self.photograph("a")], posts: [["a"]], copies: ["a"])
                model.persisted.ioFailureReasons["a"] = AppModel.deferredFetchReason
                model.passRunningReason = reason
                if !isFinished { model.persisted.checkpoint.lastCompletedAt = nil }
                XCTAssertEqual(
                    model.someCanBeRead(over: DeferredFetchGate.shared.lastKnownReading),
                    model.takeBackWhatWaited().contains("a")
                )
                return model.persisted.ioFailureReasons["a"] == nil
            }
            XCTAssertFalse(back(nil))
            XCTAssertFalse(back(.libraryChange))
            XCTAssertTrue(back(.fetchWaiting), "somebody asked")
            XCTAssertTrue(back(.manual))
            XCTAssertTrue(back(.exclusionsChanged), "a year was chosen, and that is a feed made anew")
            XCTAssertTrue(back(.initial, isFinished: false), "the first feed")
            tired.hasExternalPower = true
            DeferredFetchGate.shared.pretended = tired
            XCTAssertTrue(back(.libraryChange), "the charger makes up for it")
        }
    }

    /// A post is never shorter because the phone is tired: what it is shown with is fetched.
    /// What the feed has left out goes on waiting.
    func testATiredPhoneFetchesOnlyWhatAPostIsShownWith() async {
        let ids = ["a", "away", "b", "c", "d"]
        for spoil: (inout DeferredFetchGate.Reading) -> Void in [
            { _ in }, { $0.hasEnoughBattery = false }, { $0.isSavingPower = true },
            { $0.isHot = true },
        ] {
            var reading = Self.home
            spoil(&reading)
            DeferredFetchGate.shared.pretended = reading
            let model = makeModel(
                ids.enumerated().map { Self.photograph($1, minute: $0 * 5) }
                    + [Self.photograph("left-out", minute: -9_000)],
                posts: [ids], read: Set(ids).subtracting(["away"]), copies: ["away", "left-out"]
            )
            model.persisted.signals["left-out"] = VisionSignals(
                assetID: "left-out", aestheticScore: 0.5, featureVector: [1]
            )
            model.persisted.checkpoint.scoredAssetIDs.insert("left-out")
            model.persisted.ioFailureReasons["left-out"] = AppModel.deferredFetchReason
            let fetched = OSAllocatedUnfairLock(initialState: [String]())
            let pictures = Self.pictures(away: ["away", "left-out"])
            model.picturesToRead.photograph = { id, mayFetch in
                if mayFetch { fetched.withLock { $0.append(id) } }
                return await pictures.photograph(id, mayFetch)
            }
            await model.catchUp(
                reason: .libraryChange, passGen: model.passGeneration, isOwed: false
            )
            XCTAssertEqual(fetched.withLock { $0 }.count { $0 == "away" }, 1)
            XCTAssertEqual(
                model.persisted.feedState.queue.first { $0.id == "post-a" }?.orderedAssetIDs, ids
            )
            guard reading != Self.home else { continue }
            XCTAssertFalse(fetched.withLock { $0.contains("left-out") })
            XCTAssertEqual(
                model.persisted.ioFailureReasons["left-out"], AppModel.deferredFetchReason
            )
        }
    }

    // MARK: The app was closed in between

    /// What was on disk, opened again.
    private func reopened(
        _ model: AppModel, away: Set<String> = [], film: URL? = nil,
        change: (inout PersistedReplayState) -> Void = { _ in }
    ) async throws -> AppModel {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try await AppPersistence(root: root).save(model.persisted)
        var state = try await AppPersistence(root: root).load()
        change(&state)
        let next = makeModel([], posts: [])
        next.replacePersistedStateForTesting(state)
        next.picturesToRead = Self.pictures(away: away)
        if let film { next.picturesToRead.film = { _, _ in AVURLAsset(url: film) } }
        return next
    }

    private func catchUp(_ model: AppModel, times: Int = 1) async {
        for _ in 0..<times {
            await model.catchUp(
                reason: .libraryChange, passGen: model.passGeneration, isOwed: false
            )
        }
    }

    private func queue(_ model: AppModel) -> [[String]] {
        model.persisted.feedState.queue.map(\.orderedAssetIDs)
    }

    func testAPostIsWholeAgainAfterTheAppWasClosed() async throws {
        let (model, ids) = await shortenedPost()
        let next = try await reopened(model, away: ["away-1", "away-2"])
        XCTAssertEqual(queue(next), [["before"], ["a", "b", "c", "d"]])
        DeferredFetchGate.shared.pretended = Self.home
        await catchUp(next)
        XCTAssertEqual(queue(next), [["before"], ids])
        XCTAssertNil(next.persisted.checkpoint.shortened, "there is nothing left to give back")
        XCTAssertEqual(next.deferredAssetCount, 0)
    }

    /// One of the two comes. The walls are asked before it goes back, whatever has happened since
    /// it was read: a feed went up that had judged it, or the app was ended. Where a camera took
    /// everything else they refuse what was sent, and always a photograph of a screen. What has
    /// stood in the post all along stays there, and the post is on show.
    func testWhatWasCutGoesBackOnlyWhenItIsWelcome() async throws {
        enum Kind { case sent, fromAFriend, aScreen, besideOneThatWasSent }
        let kinds: [Kind] = [.sent, .fromAFriend, .aScreen, .besideOneThatWasSent]
        for (kind, isReopened) in kinds.flatMap({ [($0, false), ($0, true)] }) {
            var (model, _) = await shortenedPost()
            for at in model.persisted.assets.indices {
                let id = model.persisted.assets[at].stableID
                if id == (kind == .besideOneThatWasSent ? "b" : "away-1"), kind != .aScreen {
                    model.persisted.assets[at].pixelWidth = 1_200
                    model.persisted.assets[at].pixelHeight = 1_600
                    model.persisted.assets[at].hasCameraMetadata = id == "b" ? false : nil
                }
            }
            if kind == .fromAFriend {
                model.persisted.signals["away-1"]?.faceRects = (0..<4).map {
                    NormalizedRect(x: 0.1 + 0.2 * Double($0), y: 0.3, width: 0.15, height: 0.15)
                }
            }
            if kind == .aScreen {
                model.persisted.signals["away-1"]?.isUtility = true
                model.persisted.signals["away-1"]?.sceneLabels = [
                    SceneLabel("monitor", confidence: 0.9)
                ]
            }
            model.rebuildAssetIndex()
            let isWelcome = kind == .fromAFriend || kind == .besideOneThatWasSent
            DeferredFetchGate.shared.pretended = Self.home
            let pictures = Self.pictures(away: ["away-1"])
            func connect(_ model: AppModel) {
                model.picturesToRead.file = { id, _ in (id == "away-1" ? false : nil, nil, nil) }
                // The other one stays in iCloud.
                model.picturesToRead.photograph = { id, mayFetch in
                    id == "away-2" ? nil : await pictures.photograph(id, mayFetch)
                }
            }
            connect(model)
            model.takeBackWhatWaited()
            _ = await model.read(["away-1"], width: { 1 }, passGen: model.passGeneration)
            XCTAssertFalse(model.needsWords("away-1"), "read")
            XCTAssertEqual(queue(model), [["before"], ["a", "b", "c", "d"]])
            model.picturesInDoubt.arrangementBegins()
            model.picturesInDoubt.arrangementIsUp()
            XCTAssertTrue(model.picturesInDoubt.isEmpty)
            model.persisted.checkpoint.unrankedAssetIDs = nil
            if isReopened {
                model = try await reopened(model)
                connect(model)
            }
            let post = isWelcome ? ["a", "away-1", "b", "c", "d"] : ["a", "b", "c", "d"]
            for _ in 0..<2 {
                await model.putBackWhatWasCut(passGen: model.passGeneration)
                XCTAssertEqual(queue(model), [["before"], post], "\(kind) \(isReopened)")
                XCTAssertEqual(model.posts.map(\.orderedAssetIDs), [["before"], post], "\(kind)")
            }
            XCTAssertEqual(
                model.persisted.checkpoint.shortened?.map(\.whole.orderedAssetIDs),
                [isWelcome ? ["a", "away-1", "b", "c", "away-2", "d"] : ["a", "b", "c", "away-2", "d"]]
            )
            XCTAssertEqual(
                model.persisted.checkpoint.unrankedAssetIDs, isWelcome ? nil : ["away-1"]
            )
        }
    }

    /// Two pictures are read beside an arrangement, and the file of the first says that no camera
    /// took it. The next arrangement begins before the second has been read, and has to know it:
    /// what comes to light before an arrangement is not in doubt in that one.
    func testAnArrangementKnowsWhatWasJustRead() async throws {
        let ids = ["sent", "slow"]
        var records = ids.enumerated().map { Self.photograph($1, minute: $0 * 5) }
        records[0].hasCameraMetadata = nil
        DeferredFetchGate.shared.pretended = Self.home
        let model = makeModel(records, posts: [ids], read: [])
        let isHeld = OSAllocatedUnfairLock(initialState: true)
        let pictures = Self.pictures(away: [])
        model.picturesToRead.photograph = { id, mayFetch in
            while id == "slow", isHeld.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(5)) }
            return await pictures.photograph(id, mayFetch)
        }
        model.picturesToRead.file = { id, _ in (id != "sent", nil, nil) }
        let reading = Task { await model.read(ids, width: { 2 }, passGen: model.passGeneration) }
        let isHeard = await until { model.picturesInDoubt.isOpen("sent") }
        XCTAssertTrue(isHeard)
        model.picturesInDoubt.arrangementBegins()
        let input = model.makePipelineInput()
        XCTAssertEqual(input.assets.first { $0.stableID == "sent" }?.hasCameraMetadata, false)
        isHeld.withLock { $0 = false }
        _ = await reading.value
        XCTAssertEqual(model.assetsByStableID["sent"]?.hasCameraMetadata, false)
    }

    /// Low Power Mode is no reason to leave it short.
    func testAPostIsWholeAgainOnATiredPhone() async throws {
        let (model, ids) = await shortenedPost()
        let next = try await reopened(model, away: ["away-1", "away-2"])
        var tired = Self.home
        tired.isSavingPower = true
        DeferredFetchGate.shared.pretended = tired
        await catchUp(next)
        XCTAssertEqual(queue(next), [["before"], ids])
        XCTAssertEqual(next.deferredAssetCount, 0)
    }

    /// Only one of the two comes. The other is asked for again a day later.
    func testWhatDidNotComeIsAskedForInTheNextPass() async throws {
        let (model, ids) = await shortenedPost()
        DeferredFetchGate.shared.pretended = Self.home
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let pictures = Self.pictures(away: ["away-1", "away-2"])
        model.picturesToRead.photograph = { id, mayFetch in
            guard id == "away-2" else { return await pictures.photograph(id, mayFetch) }
            if mayFetch { asked.withLock { $0 += 1 } }
            return nil
        }
        await catchUp(model)
        XCTAssertEqual(queue(model).last, ["a", "away-1", "b", "c", "d"])
        XCTAssertEqual(asked.withLock { $0 }, 1)
        await catchUp(model)
        XCTAssertEqual(asked.withLock { $0 }, 1, "not twice on one day")
        let next = try await reopened(model, away: ["away-1", "away-2"]) {
            $0.checkpoint.didNotComeAt?["away-2"] = .now.addingTimeInterval(-90_000)
        }
        await catchUp(next)
        XCTAssertEqual(queue(next).last, ids)
    }

    /// Neither reader answers. In front, and with Control Center over the app.
    func testAPostIsWholeAgainWhenTheReaderAnswers() async throws {
        let url = try await clipOnDisk()
        let clip = AssetRecord(
            stableID: "clip", creationDate: .now.addingTimeInterval(-35_700), mediaType: .video,
            duration: 5
        )
        let ids = ["a", "clip", "b", "c", "d"], others = ["a", "b", "c", "d"]
        for isInFront in [true, false] {
            for isClosed in [true, false] {
                var model = makeModel(
                    others.enumerated().map { Self.photograph($1, minute: $0 * 5) } + [clip],
                    posts: [ids], read: Set(others)
                )
                let reader = WordReader(patience: .init(
                    first: .milliseconds(100), afterwards: .milliseconds(100),
                    again: .seconds(600), altogether: .milliseconds(200)
                )) { _, _ in
                    await Task.detached { try? await Task.sleep(for: .seconds(600)) }.value
                    return []
                }
                model.vision = VisionAdapter(reader: reader, isInBackground: { false })
                model.picturesToRead.film = { _, _ in AVURLAsset(url: url) }
                model.isSceneActive = isInFront
                await model.readTheRestOfTheFeed(passGen: model.passGeneration)
                XCTAssertEqual(queue(model), [others])
                if isClosed { model = try await reopened(model, film: url) }
                model.vision = VisionAdapter(
                    reader: WordReader { _, _ in [] }, isInBackground: { false }
                )
                model.isSceneActive = true
                await catchUp(model)
                XCTAssertEqual(queue(model), [ids], "in front \(isInFront), closed \(isClosed)")
                XCTAssertFalse(model.needsWords("clip"))
            }
        }
    }

    // MARK: A post that left altogether

    /// So many posts of two, and one of each is away. Without a network all of them leave.
    private func postsThatLeft(_ count: Int) async -> (AppModel, whole: [[String]]) {
        let pairs = (0..<count).map { ["here-\($0)", "away-\($0)"] }
        let whole = [["before"]] + pairs + [["later"]]
        let away = Set(pairs.map { $0[1] })
        DeferredFetchGate.shared.pretended = Self.underground
        let model = makeModel(
            whole.enumerated().flatMap { day, ids in
                ids.enumerated().map { Self.photograph($1, minute: -day * 3_000 + $0 * 5) }
            },
            posts: whole, read: Set(whole.joined()).subtracting(away), copies: away
        )
        model.picturesToRead = Self.pictures(away: away)
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertEqual(queue(model), [["before"], ["later"]])
        return (model, whole)
    }

    private func awayPictures(_ whole: [[String]]) -> Set<String> {
        Set(whole.joined().filter { $0.hasPrefix("away") })
    }

    func testAPostThatLeftComesBackToItsPlace() async throws {
        let (model, whole) = await postsThatLeft(1)
        let next = try await reopened(model, away: awayPictures(whole))
        DeferredFetchGate.shared.pretended = Self.home
        await catchUp(next)
        XCTAssertEqual(queue(next), whole)
    }

    /// They are read eight at a time, and come back in the order they had.
    func testManyThatLeftComeBackInTheirOrder() async throws {
        let (model, whole) = await postsThatLeft(20)
        let next = try await reopened(model, away: awayPictures(whole))
        DeferredFetchGate.shared.pretended = Self.home
        await catchUp(next)
        XCTAssertEqual(queue(next), whole)
    }

    /// The reader is past its place, and so it is the next post nobody has seen.
    func testAPostThatLeftComesBackAheadOfTheReader() async throws {
        let (model, whole) = await postsThatLeft(1)
        let next = try await reopened(model, away: awayPictures(whole)) {
            for id in ["before", "later"] {
                $0.feedState.tellingHistory[id] = [TellingRecord(
                    seed: 99, openingAssetID: id, headline: "Kitchen", assetIDs: [id],
                    wasSeen: true, seenAt: .now
                )]
            }
        }
        next.onScreenPostID = "post-later"
        DeferredFetchGate.shared.pretended = Self.home
        await catchUp(next)
        XCTAssertEqual(queue(next), [["before"], ["later"], ["here-0", "away-0"]])
    }

    // MARK: What does not come back

    func testWhatASeenPostHasLostIsOwedToTheFeed() async throws {
        let (model, _) = await shortenedPost()
        let next = try await reopened(model, away: ["away-1", "away-2"])
        next.onScreenPostID = "post-a"
        DeferredFetchGate.shared.pretended = Self.home
        next.takeBackWhatWaited()
        next.persisted.checkpoint.unrankedAssetIDs = nil
        await next.putBackWhatWasCut(passGen: next.passGeneration)
        XCTAssertEqual(queue(next).last, ["a", "b", "c", "d"])
        XCTAssertNil(next.persisted.checkpoint.shortened)
        XCTAssertEqual(next.persisted.checkpoint.unrankedAssetIDs, ["away-1", "away-2"])
    }

    func testAPostThatWasHiddenMeanwhileStaysHidden() async throws {
        for hide: (AppModel, PostSpec) -> Void in [
            { $0.hide(post: $1, undoLifetime: .zero) }, { $0.neverShowMedia(in: $1) },
        ] {
            let (model, _) = await shortenedPost()
            hide(model, model.persisted.feedState.queue[1])
            model.refillTask?.cancel()
            let next = try await reopened(model, away: ["away-1", "away-2"])
            DeferredFetchGate.shared.pretended = Self.home
            await catchUp(next, times: 2)
            XCTAssertFalse(next.persisted.feedState.queue.contains { $0.id == "post-a" })
            XCTAssertTrue(Set(["a", "b", "c", "d"]).isDisjoint(with: queue(next).joined()))
            XCTAssertNil(next.persisted.checkpoint.shortened)
        }
    }

    /// One post is hidden without a network, while others have still to be read.
    func testAPostNobodyHasReadSurvivesTheHidingOfAnother() async throws {
        let ids = ["a", "away", "b", "c", "d"]
        DeferredFetchGate.shared.pretended = Self.underground
        let model = makeModel(
            ids.enumerated().map { Self.photograph($1, minute: $0 * 5) }
                + [Self.photograph("before", minute: -4_000)],
            posts: [["before"], ids], read: ["before", "a", "b", "c", "d"], copies: ["away"]
        )
        await model.rerankCurrentIndex()
        model.libraryCheck?.cancel()
        let next = try await reopened(model, away: ["away"])
        DeferredFetchGate.shared.pretended = Self.home
        await catchUp(next)
        XCTAssertEqual(
            next.persisted.feedState.queue.first { $0.id == "post-a" }?.orderedAssetIDs, ids
        )
    }

    /// Of the version before, and with something in it that nobody can read.
    func testAnIndexOpensWithoutTheListAndWithRubbishInIt() async throws {
        let (model, _) = await shortenedPost()
        for rubbish: Any? in [nil, 7, "x", [["whole": 1]], ["a": []] as [String: [Int]]] {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            try await AppPersistence(root: root).save(model.persisted)
            let file = root.appending(path: "index-v1.json")
            var index = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
            )
            var checkpoint = try XCTUnwrap(index["checkpoint"] as? [String: Any])
            XCTAssertNotNil(checkpoint["shortened"])
            checkpoint["shortened"] = rubbish
            index["checkpoint"] = checkpoint
            try JSONSerialization.data(withJSONObject: index).write(to: file)
            let state = try await AppPersistence(root: root).load()
            XCTAssertNil(state.checkpoint.shortened)
            XCTAssertEqual(
                state.checkpoint.scoredAssetIDs, model.persisted.checkpoint.scoredAssetIDs
            )
            XCTAssertNotNil(state.checkpoint.lastCompletedAt)
            XCTAssertEqual(state.feedState.queue, model.persisted.feedState.queue)
        }
    }

    /// So many days of so many photographs, a while apart, each day of its own kind, and
    /// nothing arranged yet.
    private func days(_ count: Int, of each: Int) throws -> (AppModel, [[AssetRecord]]) {
        let size = 160
        var all: [[AssetRecord]] = [], signals: [String: VisionSignals] = [:]
        for day in 0..<count {
            var records: [AssetRecord] = []
            for n in 0..<each {
                let id = "d\(day)-\(n)"
                var record = AssetRecord(
                    stableID: id,
                    creationDate: .now.addingTimeInterval(
                        -(500 + 9 * Double(day)) * 86_400 + Double(n) * 1_500
                    ),
                    mediaType: .photo, pixelWidth: 3_000, pixelHeight: 4_000,
                    hasCameraMetadata: true
                )
                record.coordinate = Coordinate(latitude: 40 + Double(day) / 3, longitude: 10)
                records.append(record)
                var vector = [Float](repeating: 0, count: size)
                vector[day] = 0.87
                vector[count + (day * each + n) % (size - count)] = 0.5
                var signal = VisionSignals(
                    assetID: id, aestheticScore: 0.8, featureVector: vector.map { .init($0) }
                )
                signal.textReadLongestSide = 1_024
                signal.framing = PhotoFraming()
                signal.sceneLabels = [
                    SceneLabel("mountain", confidence: 0.9), SceneLabel("sky", confidence: 0.8),
                ]
                signals[id] = signal
            }
            all.append(records)
        }
        let model = makeModel([], posts: [])
        model.musicLibrary = try MusicLibrary.load()
        for record in all.joined() {
            model.persisted.assets.append(record)
            model.persisted.signals[record.stableID] = signals[record.stableID]
            model.persisted.checkpoint.scoredAssetIDs.insert(record.stableID)
        }
        model.rebuildAssetIndex()
        return (model, all)
    }

    /// While its post was short an arrangement found a picture in it that is not theirs.
    func testWhatAnArrangementRefusedStaysOutOfAPostMadeWhole() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, all) = try days(18, of: 5)
        let made = await model.rebuiltFeed(readingThrough: .max, passGen: model.passGeneration)
        model.apply(try XCTUnwrap(made))
        let saved = Set(all.prefix(6).map { $0[1].stableID })
        func holding() -> Int {
            model.persisted.feedState.queue.count { !saved.isDisjoint(with: $0.orderedAssetIDs) }
        }
        XCTAssertEqual(holding(), 6)
        let away = Set(model.persisted.feedState.queue.compactMap(\.orderedAssetIDs.last))
            .subtracting(saved)
        for id in away {
            model.persisted.signals[id]?.textReadLongestSide = nil
            model.clearedAssetIDs.remove(id)
        }
        model.persisted.checkpoint.copies = away
        model.picturesToRead = Self.pictures(away: away)
        DeferredFetchGate.shared.pretended = Self.underground
        await model.readTheRestOfTheFeed(passGen: model.passGeneration)
        XCTAssertEqual(model.persisted.checkpoint.shortened?.count, away.count)
        // Their files say now that no camera took them, and they have the size of a page.
        for at in model.persisted.assets.indices
        where saved.contains(model.persisted.assets[at].stableID) {
            model.persisted.assets[at].hasCameraMetadata = false
            model.persisted.assets[at].coordinate = nil
            model.persisted.assets[at].pixelWidth = 900
            model.persisted.assets[at].pixelHeight = 1_200
        }
        model.rebuildAssetIndex()
        model.owe(saved)
        await catchUp(model)
        XCTAssertEqual(holding(), 0)
        let whole = (model.persisted.checkpoint.shortened ?? []).flatMap(\.whole.orderedAssetIDs)
        XCTAssertFalse(whole.isEmpty)
        XCTAssertTrue(saved.isDisjoint(with: whole), "they would come back with the others")
        DeferredFetchGate.shared.pretended = Self.home
        await catchUp(model)
        XCTAssertEqual(holding(), 0)
        XCTAssertTrue(away.isSubset(of: model.persisted.feedState.queue.flatMap(\.orderedAssetIDs)))
    }

    /// Whoever leaves the house while a picture is on its way has not lost it.
    func testAPictureOnItsWayWhenTheWiFiGoesIsAskedForAgain() {
        let model = makeModel([Self.photograph("away")], posts: [])
        DeferredFetchGate.shared.pretended = Self.underground
        model.letItWait("away", wasAsked: true)
        XCTAssertEqual(model.persisted.ioFailureReasons["away"], AppModel.deferredFetchReason)
        DeferredFetchGate.shared.pretended = Self.home
        model.letItWait("away", wasAsked: true)
        XCTAssertEqual(model.persisted.ioFailureReasons["away"], AppModel.failedFetchReason)
    }

    /// An update makes the feed anew, and the Wi-Fi goes while its first posts are read, or
    /// before anything came for the post it will open on.
    func testAFeedMadeAnewLosesNothingWhenTheWiFiGoes() async throws {
        func made(until last: Int) async throws -> AppModel {
            DeferredFetchGate.shared.pretended = Self.home
            let (model, all) = try days(18, of: 4)
            let away = Set(all.map { $0[3].stableID })
            for id in away { model.persisted.signals[id]?.textReadLongestSide = nil }
            model.persisted.checkpoint.copies = away
            let count = OSAllocatedUnfairLock(initialState: 0)
            let pictures = Self.pictures(away: away)
            model.picturesToRead.photograph = { id, mayFetch in
                if away.contains(id), count.withLock({ $0 += 1; return $0 }) > last {
                    await MainActor.run { DeferredFetchGate.shared.pretended = Self.underground }
                    return nil
                }
                return await pictures.photograph(id, mayFetch)
            }
            await model.catchUp(
                reason: .exclusionsChanged, passGen: model.passGeneration, isOwed: false
            )
            return model
        }
        let whole = try await made(until: .max).persisted.feedState.queue
        XCTAssertEqual(whole.count, 18)
        for last in [0, 6] {
            let model = try await made(until: last)
            model.picturesToRead = Self.pictures(away: model.persisted.checkpoint.copies ?? [])
            DeferredFetchGate.shared.pretended = Self.home
            for _ in 0..<3 {
                model.fetchesToRead = FetchesToRead()
                await catchUp(model)
            }
            XCTAssertEqual(
                Set(queue(model).map(Set.init)), Set(whole.map { Set($0.orderedAssetIDs) }),
                "\(last) came"
            )
        }
    }

    /// The first feed is arranged before anybody has asked who took its pictures. One out of a
    /// chat leaves it before anybody can turn to it, and does not stand in the finished one. So
    /// does one that had been read when the app was ended. One that a friend took among theirs
    /// stays where it is, also while the rest of the library is looked at, and so do all where no
    /// file names a camera.
    func testWhatNoCameraTookLeavesTheFirstFeedUnseen() async throws {
        enum Library: CaseIterable {
            case withAChat, smallWithAChat, askedBefore, readBefore, withAFriends, withoutCameras
        }
        let library = PhotoLibraryAdapter()
        PretendPhone.removeLibraryFile()
        let photographs = await library.fetchMetadata().filter {
            $0.mediaType == .photo && !$0.isScreenshot
        }
        var own = photographs.filter {
            $0.coordinate != nil && max($0.pixelWidth, $0.pixelHeight) >= 2_400
        }.sorted { $0.creationDate < $1.creationDate }
        for at in own.indices { own[at].hasCameraMetadata = true }
        let days = own.reduce(into: [[AssetRecord]]()) { days, next in
            if let last = days.last?.last, next.creationDate < last.creationDate + 1_800 {
                days[days.count - 1].append(next)
            } else { days.append([next]) }
        }
        var fromAChat: AssetRecord?
        for photograph in photographs.reversed()
        where fromAChat == nil && AppModel.wantsItsCamera(photograph) {
            let says = await library.provenanceProbe(assetID: photograph.stableID)
            if says.hasMake == false, says.origin == nil { fromAChat = photograph }
        }
        guard var other = fromAChat, let longest = days.max(by: { $0.count < $1.count }),
              longest.count >= 12, own.count >= 80
        else { throw XCTSkip("there is no library here") }

        for kind in Library.allCases {
            let isAChats = ![.withAFriends, .withoutCameras].contains(kind)
            // The app was ended after it had heard of it, and had taken it out of no post.
            other.hasCameraMetadata = [.askedBefore, .readBefore].contains(kind) ? false : nil
            var records = isAChats ? Array(own.suffix(11)) : Array(longest.prefix(12))
            if isAChats { records.insert(other, at: 7) }
            // Of the eight the feed opened with, the first four have been read. The others are
            // read while the rest is looked at, and this is the last of them. In a small
            // library its file is asked before.
            let ids = records.map(\.stableID), last = ids[7], phone = try PretendPhone()
            let rest = own.filter { !ids.contains($0.stableID) }
                .prefix(kind == .smallWithAChat ? 0 : 60)
            phone.inLibrary = Set(ids).union(rest.map(\.stableID))
            switch kind {
            case .withAFriends: phone.sent = [last]
            case .withoutCameras: phone.sent = phone.inLibrary
            default: break
            }
            records += rest
            for at in records.indices where phone.sent.contains(records[at].stableID) {
                records[at].hasCameraMetadata = nil
            }
            phone.writeLibrary()
            let model = makeModel(
                records, posts: ids.map { [$0] },
                read: Set(ids.prefix(4) + (kind == .readBefore ? [last] : []))
            )
            model.persistence = AppPersistence(root: phone.folder)
            model.photoAuthorization = .authorized
            for id in ids { model.persisted.signals[id]?.featureVector = [] }
            if kind == .withAFriends {
                model.persisted.signals[last]?.faceRects = [.init(x: 0.3, y: 0.3, width: 0.3, height: 0.3)]
            }
            model.picturesToRead.file = { id, _ in
                (kind != .withoutCameras && id != last, nil, nil)
            }
            var reveal = StreamingRevealState()
            (reveal.isOpen, reveal.seenDepth) = (true, 1)
            reveal.revealedPostIDs = ids.prefix(4).map { "post-\($0)" }
            reveal.comingPostIDs = ids.dropFirst(4).prefix(4).map { "post-\($0)" }
            model.persisted.feedState.streamingReveal = reveal
            model.persisted.checkpoint.lastCompletedAt = nil
            var met: Set<String> = []
            let eyes = Task {
                while !Task.isCancelled {
                    met.formUnion(model.posts.flatMap(\.orderedAssetIDs))
                    try? await Task.sleep(for: .milliseconds(2))
                }
            }
            await model.indexLibrary(reason: .initial)
            eyes.cancel()
            XCTAssertNotNil(model.persisted.checkpoint.lastCompletedAt)
            XCTAssertEqual(model.assetsByStableID[last]?.hasCameraMetadata, false)
            XCTAssertTrue(met.isSuperset(of: ids.prefix(8).filter { $0 != last }), "\(kind): the others can be read")
            XCTAssertEqual(met.contains(last), !isAChats, "\(kind)")
            XCTAssertEqual(
                model.posts.contains { $0.orderedAssetIDs.contains(last) }, !isAChats, "\(kind)"
            )
        }
    }

    // MARK: Nothing learned

    /// A finished feed over the first photographs of the simulator's library.
    ///
    /// - Parameter lastWasSent: the last is one whose file nobody has asked who took it.
    private func libraryModel(
        _ count: Int, lastWasSent: Bool = false, read: Bool = true,
        known: (inout [AssetRecord]) -> Void = { _ in }
    ) async throws -> (AppModel, PretendPhone, [String]) {
        let phone = try PretendPhone()
        PretendPhone.removeLibraryFile()
        // No post is made of a screenshot, or of what was saved from a web page.
        var records = await PhotoLibraryAdapter().fetchMetadata().filter {
            $0.mediaType == .photo && !$0.isScreenshot && $0.sourceHints.isEmpty
        }
        try XCTSkipIf(records.count < count, "there is no library here")
        if lastWasSent {
            for at in records.indices { records[at].hasCameraMetadata = nil }
            let sent = try XCTUnwrap(records.lastIndex(where: AppModel.wantsItsCamera))
            records.append(records[sent])
            records.remove(at: sent)
        }
        records = records.suffix(count)
        let ids = records.map(\.stableID)
        phone.inLibrary = Set(ids)
        phone.writeLibrary()
        for at in records.indices.dropLast(lastWasSent ? 1 : 0) {
            records[at].hasCameraMetadata = true
        }
        known(&records)
        let model = makeModel(records, posts: ids.map { [$0] }, read: read ? Set(ids) : [])
        model.persistence = AppPersistence(root: phone.folder)
        model.photoAuthorization = .authorized
        // Looked at, and without a print. Else each of them would be looked at again for it.
        for id in ids { model.persisted.signals[id]?.featureVector = [] }
        return (model, phone, ids)
    }

    /// Whoever reads while their library is looked at for the first time meets posts that know
    /// a part of their day. Which those are is written down when it is over.
    func testTheFirstPassWritesDownWhatWasMet() async throws {
        let (model, _, ids) = try await libraryModel(24)
        var reveal = StreamingRevealState()
        reveal.isOpen = true
        reveal.revealedPostIDs = model.persisted.feedState.queue.map(\.id)
        reveal.seenDepth = 3
        model.persisted.checkpoint.lastCompletedAt = nil
        model.persisted.feedState.streamingReveal = reveal
        await model.indexLibrary(reason: .initial)
        XCTAssertNotNil(model.persisted.checkpoint.lastCompletedAt)
        XCTAssertNil(model.persisted.feedState.streamingReveal)
        let met = try XCTUnwrap(model.persisted.checkpoint.metInPart)
        XCTAssertEqual(met.postIDs, Set(ids.prefix(3).map { "post-\($0)" }))
        XCTAssertNil(met.visitBeganAt, "this is still that visit")
        XCTAssertNil(model.owedWhole)
    }

    /// Somebody deletes the photographs of a post by mistake while their library is looked at for
    /// the first time, and recovers them before that is over. The next arrangement may tell
    /// them, and where none follows they are owed to the next pass.
    func testWhatWasRecoveredDuringTheFirstPassIsNotForgotten() async throws {
        for isOver in [false, true] {
            let (model, phone, ids) = try await libraryModel(6)
            let queue = model.persisted.feedState.queue
            model.didShowPost(id: queue[1].id, previousID: queue[0].id)
            model.didShowPost(id: queue[2].id, previousID: queue[1].id)
            model.persisted.checkpoint.lastCompletedAt = nil
            phone.inLibrary.remove(ids[1])
            phone.writeLibrary()
            await model.takeOutWhatWentWhileReading()
            XCTAssertEqual(model.unavailableAssetIDs, [ids[1]])
            XCTAssertFalse(model.persisted.feedState.queue.contains { $0.id == queue[1].id })
            phone.inLibrary.insert(ids[1])
            phone.writeLibrary()
            await model.takeOutWhatWentWhileReading()
            XCTAssertTrue(model.unavailableAssetIDs.isEmpty)
            guard isOver else {
                await model.indexLibrary(reason: .initial)
                XCTAssertNotNil(model.persisted.checkpoint.lastCompletedAt)
                XCTAssertNil(model.persisted.checkpoint.unrankedAssetIDs, "it was told or not by now")
                continue
            }
            model.completePassForTesting()
            XCTAssertEqual(model.persisted.checkpoint.unrankedAssetIDs, [ids[1]])
            await model.reconcile(with: model.persisted.assets)
            // They have read that post, and it comes in behind the rest.
            let left = model.persisted.feedState.queue
            model.feedLength = left.count
            XCTAssertEqual(
                model.slippingIn(startingIDs: Set(left.map(\.id)), newAssetIDs: [ids[1]])(
                    left + [queue[1]], left
                ).map(\.id),
                left.map(\.id) + [queue[1].id]
            )
        }
    }

    /// The same, and the app hears of it only with the list of the next pass.
    func testWhatIsThereAgainInTheNextListIsOwed() async throws {
        let (model, _, ids) = try await libraryModel(4)
        model.takeOut([ids[1]])
        await model.reconcile(with: model.persisted.assets)
        XCTAssertTrue(model.unavailableAssetIDs.isEmpty)
        XCTAssertEqual(model.persisted.checkpoint.unrankedAssetIDs, [ids[1]])
    }

    private static let film = AssetRecord(
        stableID: "film", creationDate: .now.addingTimeInterval(-90_000), mediaType: .video,
        duration: 3_600
    )

    /// A film of an hour that is only in iCloud says nothing new, and neither does the same
    /// one the next night.
    func testWhereNothingWasLearnedNothingIsArranged() async throws {
        let (model, _, ids) = try await libraryModel(4)
        model.musicLibrary = try MusicLibrary.load()
        model.persisted.assets.append(Self.film)
        model.rebuildAssetIndex()
        // Every arrangement writes down how long it took.
        model.rebuildSeconds = -1
        await catchUp(model)
        XCTAssertEqual(model.persisted.ioFailureReasons["film"], AppModel.failedFetchReason)
        XCTAssertEqual(model.rebuildSeconds, -1)

        // With a photograph beside it there is something to arrange.
        model.persisted.signals[ids[0]] = nil
        model.persisted.checkpoint.scoredAssetIDs.subtract([ids[0], "film"])
        await catchUp(model)
        XCTAssertNotNil(model.persisted.signals[ids[0]])
        XCTAssertNotEqual(model.rebuildSeconds, -1)

        // And so there is where an earlier pass still owes somebody a post.
        model.rebuildSeconds = -1
        model.owe([ids[1]])
        await catchUp(model)
        XCTAssertNotEqual(model.rebuildSeconds, -1)
    }

    /// Nobody will ever look at a recording of the screen, and the night has no work for it.
    func testWhatIsNeverLookedAtIsNoUnfinishedWork() async {
        var recording = Self.film
        recording.stableID = "recording"
        recording.sourceHints = [.screenRecording]
        let model = makeModel([Self.photograph("a"), recording], posts: [["a"]], read: ["a"])
        await catchUp(model)
        XCTAssertEqual(
            BackgroundPassPolicy.request(for: model.backgroundWorkState).reason, .settled
        )
        // One that has come since is another matter.
        model.persisted.assets.append(Self.photograph("new"))
        XCTAssertEqual(
            BackgroundPassPolicy.request(for: model.backgroundWorkState).reason, .scoringIncomplete
        )
    }

    /// iCloud was asked over this Wi-Fi and gave nothing out. Photos says that something has
    /// changed, and none of it is a photograph.
    func testANoticeFromPhotosAsksICloudForNothingTwice() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(4)
        model.persisted.signals[ids[3]] = nil
        model.persisted.ioFailureReasons[ids[3]] = AppModel.deferredFetchReason
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        model.persisted.feedState.queue.removeLast()
        model.askedICloudAtChange = DeferredFetchGate.shared.changes
        model.checkLibrary()
        await model.libraryCheck?.value
        XCTAssertNil(model.indexTask)
        // Another network is asked.
        model.askedICloudAtChange = DeferredFetchGate.shared.changes - 1
        model.checkLibrary()
        await model.libraryCheck?.value
        XCTAssertNotNil(model.indexTask)
        await model.indexTask?.value
    }

    // MARK: Changed in Photos

    private static let street = RecognizedTextLine(text: "Harbour Street", confidence: 1)

    /// It was cropped, so what was read on it and where its people stand is another matter
    /// now. Its post stays where it is.
    func testAPictureCroppedInPhotosIsReadAgain() async throws {
        let (model, _, ids) = try await libraryModel(4) { $0[1].pixelWidth += 300 }
        for id in ids { model.persisted.signals[id]?.recognizedText = [Self.street] }
        let differs = await model.libraryDiffers()
        XCTAssertTrue(differs)
        await model.indexLibrary(reason: .libraryChange)
        XCTAssertNil(model.persisted.signals[ids[1]]?.recognizedText)
        XCTAssertNotNil(model.persisted.signals[ids[1]]?.textReadLongestSide)
        XCTAssertNotNil(model.persisted.signals[ids[0]]?.recognizedText, "nobody touched it")
        XCTAssertEqual(model.posts.map(\.id), ids.map { "post-\($0)" })
        let stillDiffers = await model.libraryDiffers()
        XCTAssertFalse(stillDiffers)
    }

    /// Whoever puts a date or a place right in Photos finds the post saying it, with its heart
    /// and where it was.
    func testAPostSaysTheDayAndThePlaceItWasGivenInPhotos() async throws {
        let far = Coordinate(latitude: -48.9, longitude: -123.4)
        let (model, _, ids) = try await libraryModel(4) {
            $0[1].creationDate -= 9 * 86_400
            $0[1].coordinate = far
        }
        let wrong = try XCTUnwrap(model.assetsByStableID[ids[1]]?.creationDate)
        for at in model.persisted.feedState.queue.indices {
            model.persisted.feedState.queue[at].captionInputs = CaptionInputs(
                startDate: wrong, endDate: wrong, season: .spring,
                deviceTimeZoneIdentifier: TimeZone.current.identifier, placeName: "Far Harbour",
                assetCount: 1
            )
        }
        model.toggleLike(model.posts[1])
        let differs = await model.libraryDiffers()
        XCTAssertTrue(differs)
        await model.indexLibrary(reason: .libraryChange)
        XCTAssertEqual(model.posts.map(\.id), ids.map { "post-\($0)" })
        let post = model.posts[1], right = try XCTUnwrap(model.assetsByStableID[ids[1]])
        let told = try XCTUnwrap(post.captionInputs)
        XCTAssertEqual(told.startDate, right.creationDate)
        XCTAssertNotEqual(told.placeName, "Far Harbour")
        XCTAssertNotEqual(post.headline, "Kitchen")
        XCTAssertEqual(post.trackID, "track")
        XCTAssertTrue(model.isLiked(post))
        XCTAssertEqual(
            model.persisted.feedState.readerChoices.loved.first?.post.captionInputs, told
        )
        XCTAssertEqual(model.posts[0].headline, "Kitchen", "nobody touched that one")
        let stillDiffers = await model.libraryDiffers()
        XCTAssertFalse(stillDiffers)
    }

    /// A pass takes minutes, and the photograph is deleted meanwhile.
    func testAPhotographDeletedDuringACatchUpLeavesAtOnce() async throws {
        let (model, standing, ids) = try await standingPass()
        let phone = try PretendPhone()
        phone.inLibrary = Set(ids.dropFirst())
        phone.writeLibrary()
        model.checkLibrary()
        await model.libraryCheck?.value
        for _ in 0..<100 where model.persisted.feedState.queue.count == ids.count {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(queue(model), ids.dropFirst().map { [$0] })
        XCTAssertTrue(model.isIndexing, "nobody waited for the pass")
        model.passGeneration &+= 1
        standing.cancel()
    }

    // MARK: Owed

    /// They were looked at, and the app was ended before they had a post.
    func testWhatWasLookedAtBeforeTheAppWasEndedIsOwedItsPost() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let disk = AppPersistence(root: root)
        try await disk.save(
            makeModel([Self.photograph("a")], posts: [["a"]], read: ["a"]).persisted
        )
        let new = Set((0..<8).map { "new-\($0)" })
        for id in new.sorted() {
            try await disk.appendVisionCheckpoint(
                assetID: id,
                signal: VisionSignals(assetID: id, aestheticScore: 0.5, featureVector: [1]),
                cropHint: nil, failureReason: nil, hasCameraMake: nil, origin: nil, clock: nil
            )
        }
        let next = AppModel(photoLibrary: PhotoLibraryAdapter())
        next.persistence = AppPersistence(root: root)
        try await next.loadPersistedStateIfNeeded()
        XCTAssertEqual(next.persisted.checkpoint.unrankedAssetIDs, new)
        XCTAssertTrue(next.isBehind)
    }

    /// The file of a picture said that no camera took it, and the app was ended before anybody
    /// was asked what that means. Of two that were read the one with friends in it is shown by
    /// the next launch, and the other is owed to the next arrangement. So it is when the app was
    /// left and its state saved, and when it was killed.
    func testADoubtOutlivesTheApp() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let own = (0..<30).map { Self.photograph("own\($0)", minute: -$0 * 3_000) }
        let sent = ["chat", "friends"].enumerated().map { number, id in
            var picture = Self.photograph(id, minute: -100_000 - number * 3_000)
            (picture.pixelWidth, picture.pixelHeight) = (1_200, 1_600)
            picture.hasCameraMetadata = nil
            return picture
        }
        for (wasSaved, wasAsked) in [(true, false), (false, false), (false, true)] {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            addTeardownBlock { try? FileManager.default.removeItem(at: root) }
            let model = makeModel(
                own + sent, posts: (own + sent).map { [$0.stableID] },
                read: Set(own.dropLast(2).map(\.stableID))
            )
            model.persisted.signals["friends"]?.faceRects = (0..<4).map {
                NormalizedRect(x: 0.1 + 0.2 * Double($0), y: 0.3, width: 0.12, height: 0.16)
            }
            model.persistence = AppPersistence(root: root)
            (model.holdsTestState, model.stateLoaded) = (false, true)
            let isSaved = await model.savePersisted()
            XCTAssertTrue(isSaved)
            model.picturesToRead.file = { _, _ in (false, nil, nil) }
            // Four at a time are written to the journal.
            _ = await model.read(
                ["chat", "friends", "own28", "own29"], width: { 1 }, passGen: model.passGeneration
            )
            XCTAssertEqual(model.picturesInDoubt.open, ["chat", "friends"])
            XCTAssertEqual(model.posts.count, own.count, "nobody sees them before they are settled")
            if wasSaved {
                let isSaved = await model.savePersisted()
                XCTAssertTrue(isSaved)
            }
            if wasAsked {
                await model.askTheWalls(passGen: model.passGeneration)
                for id in ["own0", "own1", "own2"] { await model.writeDown(id) }
            }

            let next = AppModel(photoLibrary: PhotoLibraryAdapter())
            next.persistence = AppPersistence(root: root)
            next.picturesToRead = Self.pictures()
            try await next.loadPersistedStateIfNeeded()
            XCTAssertEqual(next.picturesInDoubt.open, wasAsked ? ["chat"] : ["chat", "friends"])
            XCTAssertTrue(next.isBehind)
            next.photoAuthorization = .authorized
            next.beginPassForTesting()
            await next.readTheRestOfTheFeed(passGen: next.passGeneration)
            XCTAssertEqual(Set(next.posts.flatMap(\.orderedAssetIDs)), Set(own.map(\.stableID) + ["friends"]))
            XCTAssertEqual(next.persisted.checkpoint.unrankedAssetIDs, ["chat"])
            XCTAssertTrue(next.feedIsWhole)
        }
    }

    /// The same for those that had waited in iCloud and came.
    func testWhatCameBeforeTheAppWasEndedIsOwedItsPost() async throws {
        let (model, all) = try days(40, of: 4)
        let away = Set(all.map { $0[3].stableID })
        for id in away {
            model.persisted.signals[id]?.textReadLongestSide = nil
            model.persisted.ioFailureReasons[id] = AppModel.deferredFetchReason
        }
        model.persisted.checkpoint.copies = away
        DeferredFetchGate.shared.pretended = Self.underground
        let made = await model.rebuiltFeed(readingThrough: .max, passGen: model.passGeneration)
        model.apply(try XCTUnwrap(made))
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let killed = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock {
            for folder in [root, killed] { try? FileManager.default.removeItem(at: folder) }
        }
        model.persistence = AppPersistence(root: root)
        model.holdsTestState = false
        model.stateLoaded = true
        let isSaved = await model.savePersisted()
        XCTAssertTrue(isSaved)
        let pictures = Self.pictures(away: away)
        let told = Set(queue(model).joined())
        model.picturesToRead.photograph = { id, mayFetch in
            // What the disk holds when some have come that are in no post. Four at a time are
            // written to the journal.
            let came = await MainActor.run {
                away.subtracting(told).count { !model.needsWords($0) }
            }
            if came >= 6 { try? FileManager.default.copyItem(at: root, to: killed) }
            return await pictures.photograph(id, mayFetch)
        }
        DeferredFetchGate.shared.pretended = Self.home
        await catchUp(model)
        let state = try await AppPersistence(root: killed).load()
        let came = away.subtracting(told).filter {
            state.signals[$0]?.textReadLongestSide != nil
        }
        XCTAssertFalse(came.isEmpty)
        XCTAssertTrue(came.isSubset(of: state.checkpoint.unrankedAssetIDs ?? []))
    }

    // MARK: Asked in vain

    /// Behind a pass another may begin by itself, and one that was asked for meanwhile waits
    /// for it. In the middle of a pass nothing counts as waiting in iCloud.
    private func ended(_ model: AppModel) async {
        let start = ContinuousClock.now
        repeat {
            await model.indexTask?.value
            try? await Task.sleep(for: .milliseconds(5))
        } while (model.isIndexing || model.passLaunchInFlight != nil || model.pendingIndexReason != nil)
            && ContinuousClock.now - start < .seconds(30)
    }

    /// Eight originals beside each other are broken in iCloud. Those behind them come all the
    /// same, and the broken ones are not asked for again on the same day.
    func testBrokenOriginalsKeepNobodyElseWaiting() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(16, read: false)
        // With their prints, or whoever waits would be looked at again for them.
        for id in ids { try? await model.persistence.appendEmbedding(assetID: id, vector: [1, 0]) }
        model.persisted.checkpoint.copies = Set(ids)
        let broken = Set(ids[4..<12])
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let pictures = Self.pictures(away: Set(ids))
        model.picturesToRead.photograph = { id, mayFetch in
            if mayFetch { asked.withLock { $0.append(id) } }
            return broken.contains(id) ? nil : await pictures.photograph(id, mayFetch)
        }
        func pass() async {
            await model.indexLibrary(reason: .libraryChange)
            await ended(model)
        }
        var passes = 0
        while passes < 8, passes == 0 || model.hasDeferredFetchWork {
            passes += 1
            await pass()
        }
        XCTAssertEqual(
            Set(model.posts.flatMap(\.orderedAssetIDs)), Set(ids).subtracting(broken)
        )
        let before = asked.withLock { $0 }
        XCTAssertTrue(broken.isSubset(of: before))
        await pass()
        XCTAssertEqual(asked.withLock { $0 }, before)
        XCTAssertEqual(model.deferredAssetCount, 8, "Settings says that they are missing")
        XCTAssertFalse(model.hasDeferredFetchWork, "nobody asks for them today")
    }

    // MARK: On the phone, and no picture of it

    /// Files of a test's own, in place of those of the library (`FolderPhotoLibrary`).
    private func damage(
        _ ids: [String], away: [String] = [], unheard: [String] = [],
        unheardAtFirst: [String] = [], previews: Double? = nil
    ) throws {
        let folder = URL.documentsDirectory.appending(path: "test-library")
        try? FileManager.default.removeItem(at: folder)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: folder)
            for id in ids { UnopenedFiles.shared.note(id, came: true, reason: nil) }
        }
        let frames = folder.appending(path: "frames")
        try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        for id in ids {
            let name = try XCTUnwrap(id.split(separator: "/").first)
            try Data("no picture".utf8).write(to: frames.appending(path: "\(name).jpg"))
        }
        var script: [String: Any] = [
            "ids": away, "unheard": unheard, "unheardAtFirst": unheardAtFirst,
        ]
        script["previews"] = previews
        try JSONSerialization.data(withJSONObject: script)
            .write(to: folder.appending(path: "away.json"))
    }

    private func forgetTheLook(at ids: [String], in model: AppModel) {
        for id in ids {
            model.persisted.signals[id] = nil
            model.persisted.checkpoint.scoredAssetIDs.remove(id)
            model.persisted.feedState.queue.removeAll { $0.orderedAssetIDs.contains(id) }
        }
    }

    /// Somebody without iCloud has a file that no longer opens. It waits for no Wi-Fi, and
    /// nobody is told that it is in iCloud. The one beside it is.
    func testADamagedFileIsNotCalledAPhotographInICloud() async throws {
        for network in [Self.underground, Self.home] {
            DeferredFetchGate.shared.pretended = network
            let (model, phone, ids) = try await libraryModel(6)
            model.isSceneActive = true
            try damage([ids[4]], away: [ids[5]])
            phone.iCloud = "fails"
            phone.writeLibrary()
            forgetTheLook(at: [ids[4], ids[5]], in: model)
            await model.indexLibrary(reason: .libraryChange)
            await ended(model)
            XCTAssertNil(model.persisted.signals[ids[4]])
            XCTAssertNotNil(model.persisted.ioFailureReasons[ids[4]])
            XCTAssertFalse(model.isOnlyInICloud(ids[4]))
            XCTAssertTrue(model.isOnlyInICloud(ids[5]))
            XCTAssertTrue(model.whenTheRestJoins.hasPrefix("1 photo is only in iCloud"), model.whenTheRestJoins)
        }
    }

    /// The same where it is all there is: the page without a post offers no download.
    func testAFeedOfDamagedFilesWaitsForNothingInICloud() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(2)
        model.isSceneActive = true
        try damage(ids)
        forgetTheLook(at: ids, in: model)
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertEqual(model.emptyFeed, .nothingUsable(2))
        XCTAssertFalse(model.hasDeferredFetchWork)
    }

    /// Photos said nothing about one that lies on the phone. Nobody says that it is in iCloud,
    /// and the next pass looks at it again, without any Wi-Fi.
    func testAPhotographPhotosWasSilentAboutIsLookedAtAgain() async throws {
        DeferredFetchGate.shared.pretended = Self.underground
        let (model, _, ids) = try await libraryModel(6)
        model.isSceneActive = true
        try damage([], unheard: [ids[4]])
        forgetTheLook(at: [ids[4]], in: model)
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertNil(model.persisted.signals[ids[4]])
        XCTAssertNotNil(model.persisted.ioFailureReasons[ids[4]])
        XCTAssertFalse(model.isOnlyInICloud(ids[4]))
        try damage([])
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertNotNil(model.persisted.signals[ids[4]])
        XCTAssertNil(model.persisted.ioFailureReasons[ids[4]])
    }

    /// The same while its words are read. It is no copy either, and four of them do not mean
    /// that iCloud is out of reach.
    func testSilenceWhileReadingSaysNothingAboutICloud() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(8, read: false)
        model.isSceneActive = true
        let silent = Set(ids.prefix(6))
        addTeardownBlock { silent.forEach { UnopenedFiles.shared.note($0, isUnheard: false) } }
        let pictures = model.picturesToRead
        model.picturesToRead.photograph = { id, mayFetch in
            UnopenedFiles.shared.note(id, isUnheard: silent.contains(id))
            return silent.contains(id) ? nil : await pictures.photograph(id, mayFetch)
        }
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        let unread = silent.filter { model.persisted.signals[$0]?.textReadLongestSide == nil }
        XCTAssertEqual(unread, silent)
        XCTAssertEqual(silent.filter(model.isCopy), [])
        XCTAssertEqual(silent.filter(model.isOnlyInICloud), [])
        XCTAssertTrue(model.mayFetchToRead)
    }

    /// Photos hands out the pictures and does not say what their files say. One that somebody
    /// may have saved is not shown before that is known, and the next pass asks again.
    func testOneNobodyIsToldAboutIsNotShown() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(8, lastWasSent: true, read: false)
        model.isSceneActive = true
        let sent = try XCTUnwrap(ids.last), isSilent = OSAllocatedUnfairLock(initialState: true)
        addTeardownBlock { UnopenedFiles.shared.note(sent, nil, isUnheard: false) }
        model.picturesToRead.file = { id, _ in
            let isUnheard = id == sent && isSilent.withLock { $0 }
            UnopenedFiles.shared.note(id, nil, isUnheard: isUnheard)
            return (isUnheard ? nil : true, nil, nil)
        }
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertEqual(model.persisted.ioFailureReasons[sent], AppModel.unopenedReason)
        XCTAssertNil(model.persisted.signals[sent]?.textReadLongestSide)
        XCTAssertFalse(model.isOnlyInICloud(sent))
        XCTAssertFalse(model.posts.contains { $0.orderedAssetIDs.contains(sent) })
        XCTAssertFalse(model.isBehind, "each return would arrange the feed again")

        isSilent.withLock { $0 = false }
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertNil(model.persisted.ioFailureReasons[sent])
        XCTAssertNotNil(model.assetsByStableID[sent]?.hasCameraMetadata)
    }

    /// Who took a picture is asked of one after the other. Where Photos says nothing about three
    /// of them, the next pass goes on behind those.
    func testTheCamerasAreLeftForLaterWhilePhotosIsSilentAboutFiles() async throws {
        let (model, _, ids) = try await libraryModel(8) { records in
            for at in records.indices { records[at].hasCameraMetadata = nil }
        }
        defer { for id in ids { UnopenedFiles.shared.note(id, nil, isUnheard: false) } }
        var headers: [String: Bool] = [:]
        for id in ids { UnopenedFiles.shared.note(id, nil, isUnheard: true) }
        await model.backfillCameraHeaders(into: &headers)
        XCTAssertEqual(model.persisted.checkpoint.cameraHeaderCursor, 3)
        // One that says nothing stops nobody.
        for id in ids.dropLast() { UnopenedFiles.shared.note(id, nil, isUnheard: false) }
        await model.backfillCameraHeaders(into: &headers)
        XCTAssertEqual(model.persisted.checkpoint.cameraHeaderCursor, 3, "all eight were asked about")
    }

    /// A look at a photograph Photos says nothing about is let go of with its pass.
    func testALookThatIsCalledOffWaitsForNobody() async {
        let silent = Task<PictureLadder.Found?, Never> {
            try? await Task.sleep(for: .seconds(15))
            return nil
        }
        let look = Task {
            await AppModel.scoreAsset(
                sequence: 0, record: AssetRecord(stableID: "a", creationDate: .now),
                prefetched: silent, photoLibrary: PhotoLibraryAdapter(), vision: VisionAdapter(),
                allowNetworkFetch: false, probeProvenance: false
            )
        }
        look.cancel()
        let start = ContinuousClock.now
        _ = await look.value
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(5))
    }

    /// A pass that stands in a question to Photos ends when that is answered. Whoever starts over
    /// does not wait for it.
    func testStartingOverDoesNotWaitForPhotos() async throws {
        let (model, _, _) = try await libraryModel(3)
        model.passDrainCeilingSeconds = 0.3
        model.indexTask = Task {
            await withCheckedContinuation { answer in
                DispatchQueue.global().asyncAfter(deadline: .now() + 6) { answer.resume() }
            }
        }
        let start = ContinuousClock.now
        await model.startOverFromScratch()
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(4))
        XCTAssertTrue(model.persisted.feedState.queue.isEmpty)
    }

    /// Nor does the first feed that they ask for then.
    func testTheFeedAfterStartingOverDoesNotWaitForTheOldPass() async throws {
        let (model, phone, _) = try await libraryModel(3)
        model.passDrainCeilingSeconds = 0.3
        phone.listing = 15
        phone.writeLibrary()
        model.launchIndex(reason: .libraryChange)
        for _ in 0..<300 where !model.isIndexing { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(model.isIndexing)
        await model.startOverFromScratch()
        phone.listing = nil
        phone.writeLibrary()
        let begun = model.passesEnteredThisProcess
        model.launchIndex(reason: .initial)
        for _ in 0..<300 where model.passesEnteredThisProcess == begun {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(model.passesEnteredThisProcess, begun + 1)
        model.indexTask?.cancel()
        await model.indexTask?.value
    }

    /// Photos hands out the picture in front of a film and says nothing about the film. What
    /// happens in it cannot be seen there, so it is looked at again.
    func testAFilmPhotosWasSilentAboutIsNotJudgedByItsFirstPicture() async throws {
        DeferredFetchGate.shared.pretended = Self.underground
        PretendPhone.removeLibraryFile()
        let film = await PhotoLibraryAdapter().fetchMetadata()
            .first { $0.mediaType == .video && $0.duration < 20 }
        let (model, phone, ids) = try await libraryModel(4)
        guard let film else { throw XCTSkip("there is no film here") }
        phone.inLibrary = Set(ids + [film.stableID])
        phone.writeLibrary()
        model.isSceneActive = true
        try damage([], unheard: [film.stableID], previews: 480)
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertNil(model.persisted.signals[film.stableID])
        XCTAssertEqual(model.persisted.ioFailureReasons[film.stableID], AppModel.unopenedReason)
        XCTAssertFalse(model.isOnlyInICloud(film.stableID))
        try damage([])
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertNotNil(model.persisted.signals[film.stableID])
    }

    /// The same of one in front of which a small copy came. Nobody knows that it is in iCloud.
    func testWhereOnlyASmallCopyCameNobodySaysItIsInICloud() async throws {
        let (model, _, ids) = try await libraryModel(2)
        defer { UnopenedFiles.shared.note(ids[0], isUnheard: false) }
        UnopenedFiles.shared.note(ids[0], isUnheard: true)
        for id in ids { model.noteLooked(at: id, isCopy: true) }
        XCTAssertEqual(ids.filter(model.isCopy), [ids[1]])
    }

    /// Photos handed out nothing while the first feed was made, and nothing can be shown. It may
    /// be there now, and nobody is told that there is nothing to show before it was asked again.
    func testALibraryPhotosWasSilentAboutIsLookedAtOnceMore() async throws {
        DeferredFetchGate.shared.pretended = Self.underground
        let (model, _, ids) = try await libraryModel(6)
        addTeardownBlock { ids.forEach { UnopenedFiles.shared.note($0, isUnheard: false) } }
        forgetTheLook(at: ids, in: model)
        model.persisted.checkpoint.lastCompletedAt = nil
        for id in ids {
            UnopenedFiles.shared.note(id, isUnheard: true)
            model.persisted.checkpoint.scoredAssetIDs.insert(id)
            model.persisted.ioFailureReasons[id] = AppModel.unopenedReason
        }
        let stop = await model.lookAtTheRest(passGen: model.passGeneration)
        XCTAssertNil(stop)
        XCTAssertEqual(ids.filter { model.persisted.signals[$0] == nil }, [])
        XCTAssertTrue(model.persisted.ioFailureReasons.isEmpty)
    }

    /// Photos answers nobody while the rest is looked at, for longer than anybody waits. Those it
    /// was asked for then are asked for once more at the end. One that is silent by itself is not.
    func testWhatWasGivenUpInASilenceIsAskedForAtTheEnd() async throws {
        DeferredFetchGate.shared.pretended = Self.underground
        for isSilent in [true, false] {
            let (model, _, ids) = try await libraryModel(isSilent ? 6 : 8)
            let silent = ids[1]
            addTeardownBlock { UnopenedFiles.shared.note(silent, isUnheard: false) }
            try damage([], unheardAtFirst: [silent])
            forgetTheLook(at: [silent], in: model)
            model.persisted.checkpoint.lastCompletedAt = nil
            var waiting: Int?
            if isSilent {
                waiting = LibraryPulse.pictures.asks()
                for _ in 0..<300 where !LibraryPulse.pictures.isSilent {
                    try await Task.sleep(for: .milliseconds(20))
                }
            }
            let stop = await model.lookAtTheRest(passGen: model.passGeneration)
            if let waiting {
                LibraryPulse.pictures.ends(waiting)
                LibraryPulse.pictures.hears()
            }
            XCTAssertNil(stop)
            XCTAssertEqual(model.persisted.signals[silent] != nil, isSilent)
            XCTAssertEqual(model.persisted.ioFailureReasons[silent] == nil, isSilent)
        }
    }

    /// Some were waiting for iCloud because Photos was silent about their small copies. When the
    /// rest is looked at they are there again, and the others go on waiting.
    func testWhatPhotosWasSilentAboutIsPutBackForTheRest() async throws {
        DeferredFetchGate.shared.pretended = Self.underground
        let (model, _, ids) = try await libraryModel(3)
        defer { UnopenedFiles.shared.note(ids[0], .small, isUnheard: false) }
        UnopenedFiles.shared.note(ids[0], .small, isUnheard: true)
        forgetTheLook(at: Array(ids.prefix(2)), in: model)
        for id in ids.prefix(2) {
            model.persisted.checkpoint.scoredAssetIDs.insert(id)
            model.persisted.ioFailureReasons[id] = AppModel.unopenedReason
        }
        model.putBackWhatNobodyLookedAt()
        XCTAssertFalse(model.persisted.checkpoint.scoredAssetIDs.contains(ids[0]))
        XCTAssertTrue(model.persisted.checkpoint.scoredAssetIDs.contains(ids[1]))
    }

    /// An earlier version wrote it down as waiting in iCloud. And one that can be opened again
    /// is looked at.
    func testWhatWasWronglySaidOfADamagedFileIsPutRight() async throws {
        DeferredFetchGate.shared.pretended = Self.underground
        let (model, _, ids) = try await libraryModel(6)
        model.isSceneActive = true
        model.picturesToRead = model.photoLibrary.picturesToRead
        try damage([ids[5]])
        forgetTheLook(at: [ids[5]], in: model)
        model.persisted.checkpoint.scoredAssetIDs.insert(ids[5])
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        model.persisted.ioFailureReasons[ids[5]] = AppModel.deferredFetchReason
        XCTAssertEqual(model.deferredAssetCount, 1)
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertNotNil(model.persisted.ioFailureReasons[ids[5]])
        XCTAssertEqual(model.deferredAssetCount, 0)

        try damage([])
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertNil(model.persisted.ioFailureReasons[ids[5]])
        XCTAssertNotNil(model.persisted.signals[ids[5]])
    }

    /// Photos says nothing about four of them, neither that they are in iCloud nor that they are
    /// damaged. They wait, and the next visit with Wi-Fi asks again, though the library is as it
    /// was.
    func testWhatPhotosSaysNothingAboutIsAskedForAtTheNextVisit() async throws {
        DeferredFetchGate.shared.pretended = Self.underground
        let (model, _, ids) = try await libraryModel(10)
        model.isSceneActive = true
        let four = Array(ids.suffix(4))
        try damage([], away: four)
        forgetTheLook(at: four, in: model)
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertEqual(four.count { model.persisted.signals[$0] == nil }, 4)

        try damage([])
        DeferredFetchGate.shared.pretended = Self.home
        model.checkLibrary()
        await model.libraryCheck?.value
        await ended(model)
        XCTAssertEqual(four.count { model.persisted.signals[$0] == nil }, 0)
    }

    /// Photos could not open four of them, and for three that was the moment. Nothing new is in the
    /// library, so the next start of the app asks by itself, and not again each time somebody comes
    /// back.
    func testWhatPhotosCouldNotOpenIsAskedForOnceAtEveryStart() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(10)
        model.isSceneActive = true
        let four = Array(ids.suffix(4))
        try damage(four)
        forgetTheLook(at: four, in: model)
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertEqual(
            four.map { model.persisted.ioFailureReasons[$0] },
            Array(repeating: AppModel.unopenedReason, count: 4)
        )
        XCTAssertFalse(model.isBehind, "they were asked for since the app was started")

        // It is started again.
        for id in four { UnopenedFiles.shared.note(id, came: true, reason: nil) }
        try damage([four[0]])
        XCTAssertTrue(model.isBehind)
        model.checkLibrary()
        await model.libraryCheck?.value
        await ended(model)
        XCTAssertEqual(four.filter { model.persisted.signals[$0] == nil }, [four[0]])
        XCTAssertEqual(model.persisted.ioFailureReasons[four[0]], AppModel.unopenedReason)
        XCTAssertFalse(model.isBehind)
    }

    // MARK: Everything deleted

    /// An empty library may only be out of reach, so nothing goes at once. A day later the
    /// notes do, and the heart stays.
    func testTheNotesGoWhenEveryPhotographWasDeleted() async throws {
        let (model, phone, ids) = try await libraryModel(6)
        model.isSceneActive = true
        model.phase = .ready
        model.onScreenPostID = "post-\(ids[0])"
        model.persisted.feedState.readerChoices.love(Self.post(of: [ids[1]]), at: .now)
        phone.inLibrary = []
        phone.writeLibrary()
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertEqual(model.phase, .emptyLibrary)
        XCTAssertEqual(model.persisted.signals.count, 6)
        let since = try XCTUnwrap(model.persisted.checkpoint.emptySince)

        // It was only away.
        phone.inLibrary = Set(ids)
        phone.writeLibrary()
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertNil(model.persisted.checkpoint.emptySince)
        XCTAssertEqual(model.persisted.signals.count, 6)
        XCTAssertEqual(model.posts.count, 6)

        phone.inLibrary = []
        phone.writeLibrary()
        model.persisted.checkpoint.emptySince = since.addingTimeInterval(-90_000)
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertTrue(model.persisted.assets.isEmpty)
        XCTAssertTrue(model.persisted.signals.isEmpty)
        XCTAssertTrue(model.persisted.checkpoint.scoredAssetIDs.isEmpty)
        XCTAssertEqual(model.phase, .emptyLibrary)
        XCTAssertEqual(model.emptyFeed, .noPhotos)
        XCTAssertEqual(model.persisted.feedState.readerChoices.loved.count, 1)

        // They come back after all, and are photographs like any others.
        phone.inLibrary = Set(ids)
        phone.writeLibrary()
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertEqual(model.persisted.signals.count, 6)
        XCTAssertNil(model.persisted.checkpoint.emptySince)
    }

    /// The empty page stands in front of the feed, so nobody is on a post any more. When only
    /// other photographs come, the one they were on goes with the rest, and not one page later.
    func testNoPostWaitsBehindTheEmptyPage() async throws {
        let (model, phone, ids) = try await libraryModel(8)
        let first = Array(ids.prefix(6)), others = Array(ids.suffix(2))
        model.isSceneActive = true
        func list(_ present: [String]) async {
            phone.inLibrary = Set(present)
            phone.writeLibrary()
            await model.indexLibrary(reason: .libraryChange)
            await ended(model)
        }
        await list(first)
        model.phase = .ready
        model.onScreenPostID = "post-\(first[2])"
        await list([])
        XCTAssertEqual(model.phase, .emptyLibrary)
        XCTAssertNil(model.onScreenPostID)
        await list(others)
        XCTAssertEqual(Set(model.persisted.assets.map(\.stableID)), Set(others))
        XCTAssertTrue(model.posts.flatMap(\.orderedAssetIDs).allSatisfy(others.contains))
    }

    /// Everything the feed shows was deleted in Photos, and other photographs are there. The app
    /// does not open on a page that has lost its picture. With nothing there at all nobody knows
    /// whether the library could be read, and the feed is kept.
    func testAFeedThatIsGoneIsNotOpened() async throws {
        for areThereOthers in [false, true] {
            let (model, phone, ids) = try await libraryModel(8)
            let first = Set(ids.prefix(6))
            model.persisted.assets.removeAll { !first.contains($0.stableID) }
            model.persisted.feedState.queue.removeAll { !first.contains($0.orderedAssetIDs[0]) }
            XCTAssertEqual(model.persisted.feedState.queue.count, 6)
            phone.inLibrary = areThereOthers ? Set(ids.suffix(2)) : []
            phone.writeLibrary()
            await model.forgetPhotographsGoneFromTheFeed()
            XCTAssertEqual(model.persisted.feedState.queue.count, areThereOthers ? 0 : 6)
            XCTAssertFalse(model.libraryLooksEmpty, "they see everything")
        }
    }

    /// A page may still ask for the picture of a photograph that was deleted. It does not come, and
    /// that says nothing about iCloud.
    func testADeletedPhotographIsNotSaidToBeInICloud() async throws {
        let (model, _, ids) = try await libraryModel(2)
        model.isSceneActive = true
        model.persisted.feedState.queue = []
        model.localMediaBecameUnavailable(assetID: "gone")
        XCTAssertNil(model.persisted.ioFailureReasons["gone"])
        XCTAssertEqual(model.emptyFeed, .nothingUsable(2))
        // Written down by an earlier version.
        model.persisted.ioFailureReasons["gone"] = AppModel.deferredFetchReason
        XCTAssertEqual(model.emptyFeed, .nothingUsable(2))
        // One that is there and did not come is.
        model.localMediaBecameUnavailable(assetID: ids[0])
        XCTAssertNotNil(model.persisted.ioFailureReasons[ids[0]])
    }

    /// Whoever lets the app see some photographs and takes them all out again has deleted none.
    /// Nothing goes, however long it stays so, and no day is counted towards it.
    func testAnEmptiedSelectionKeepsTheFeedForAsLongAsItStaysEmpty() async throws {
        let (model, phone, ids) = try await libraryModel(6)
        model.isSceneActive = true
        phone.access = "limited"
        phone.inLibrary = []
        phone.writeLibrary()
        model.photoAuthorization = .limited
        for _ in 0..<2 {
            await model.indexLibrary(reason: .libraryChange)
            await ended(model)
            XCTAssertEqual(model.phase, .emptyLibrary)
            XCTAssertEqual(model.persisted.signals.count, 6)
            XCTAssertEqual(model.persisted.feedState.queue.count, 6)
            XCTAssertNil(model.persisted.checkpoint.emptySince)
            // It was found empty a day ago, when the app still saw everything.
            model.persisted.checkpoint.emptySince = .now.addingTimeInterval(-90_000)
        }

        phone.inLibrary = Set(ids)
        phone.writeLibrary()
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertEqual(model.persisted.signals.count, 6)
        XCTAssertEqual(model.posts.count, 6)
    }

    /// The app was ended while the library was away. That it was is forgotten at the next look,
    /// or a second time weeks later would count as the same one.
    func testAnEmptyLibraryIsForgottenWhenItIsBack() async throws {
        let (model, _, _) = try await libraryModel(6)
        for at in model.persisted.assets.indices { model.persisted.assets[at].isFavorite = false }
        model.persisted.assets = await model.photoLibrary.fetchMetadata()
        model.persisted.checkpoint.emptySince = .now.addingTimeInterval(-90_000)
        model.checkLibrary()
        await model.libraryCheck?.value
        await ended(model)
        XCTAssertNil(model.persisted.checkpoint.emptySince)
    }

    /// The tap on "Fetch over Wi-Fi" is a wish. Another pass comes first, or the app is opened
    /// again, and it still holds on a phone that would fetch nothing by itself.
    func testAWishToFetchHoldsUntilItIsDone() async throws {
        DeferredFetchGate.shared.pretended = Self.underground
        let (model, _, ids) = try await libraryModel(4)
        func wait(_ id: String, in model: AppModel) {
            model.persisted.signals[id] = nil
            model.persisted.ioFailureReasons[id] = AppModel.deferredFetchReason
            model.persisted.feedState.queue.removeAll { $0.orderedAssetIDs == [id] }
        }
        wait(ids[3], in: model)
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        model.picturesToRead = Self.pictures(away: [ids[3]])
        var tired = Self.home
        tired.isSavingPower = true
        XCTAssertFalse(model.someMayBeFetched(tired))
        await model.indexLibrary(reason: .fetchWaiting)
        XCTAssertNil(model.persisted.signals[ids[3]], "there is no Wi-Fi yet")
        XCTAssertTrue(model.someMayBeFetched(tired))
        let next = try await reopened(model, away: [ids[3]])
        XCTAssertTrue(next.someMayBeFetched(tired))
        next.photoAuthorization = .authorized
        DeferredFetchGate.shared.pretended = tired
        await next.indexLibrary(reason: .libraryChange)
        XCTAssertNil(next.persisted.ioFailureReasons[ids[3]])
        XCTAssertNotNil(next.persisted.signals[ids[3]])
        // It is done, and what waits from now on is another matter.
        XCTAssertNil(next.persisted.checkpoint.isAskedToFetch)
        wait(ids[2], in: next)
        XCTAssertFalse(next.someMayBeFetched(tired))
    }

    /// Its original has come to the phone meanwhile, because somebody opened it in Photos.
    func testAnOriginalThatIsHereNeedsNoWiFi() async throws {
        DeferredFetchGate.shared.pretended = Self.underground
        let (model, all) = try days(6, of: 4)
        let waits = [all[0][3].stableID, all[1][3].stableID]
        for id in waits {
            model.persisted.signals[id]?.textReadLongestSide = nil
            model.persisted.ioFailureReasons[id] = AppModel.deferredFetchReason
        }
        model.persisted.checkpoint.copies = Set(waits)
        model.picturesToRead = Self.pictures(away: [waits[1]])
        await catchUp(model)
        XCTAssertFalse(model.needsWords(waits[0]))
        XCTAssertFalse(model.isCopy(waits[0]))
        XCTAssertNil(model.persisted.ioFailureReasons[waits[0]])
        XCTAssertTrue(queue(model).joined().contains(waits[0]))
        XCTAssertEqual(model.persisted.ioFailureReasons[waits[1]], AppModel.deferredFetchReason)
    }

    /// Whoever leaves the house pays for nothing that was begun at home, and all of it waits.
    func testNothingComesDownAfterTheWiFiHasGone() async {
        DeferredFetchGate.shared.pretended = Self.home
        let clip = AssetRecord(
            stableID: "clip", creationDate: .now, mediaType: .video, duration: 5
        )
        let ids = ["a", "b", "c", "clip"]
        let model = makeModel(
            ids.dropLast().map { Self.photograph($0) } + [clip], posts: ids.map { [$0] },
            copies: Set(ids)
        )
        let stopped = OSAllocatedUnfairLock(initialState: 0)
        @Sendable func comes() async {
            do { try await Task.sleep(for: .seconds(30)) } catch { stopped.withLock { $0 += 1 } }
        }
        model.picturesToRead.photograph = { _, mayFetch in
            if mayFetch { await comes() }
            return nil
        }
        model.picturesToRead.film = { _, mayFetch in
            if mayFetch { await comes() }
            return nil
        }
        Task {
            try? await Task.sleep(for: .seconds(1))
            DeferredFetchGate.shared.pretended = Self.underground
        }
        let start = ContinuousClock.now
        _ = await model.read(ids, width: { 2 }, passGen: model.passGeneration)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(10))
        XCTAssertGreaterThanOrEqual(stopped.withLock { $0 }, 3)
        for id in ids {
            XCTAssertEqual(model.persisted.ioFailureReasons[id], AppModel.deferredFetchReason, id)
        }
        XCTAssertFalse(Task.isCancelled)
    }

    // MARK: While something else goes on

    /// A date that was put right by two minutes says nothing about where the journey went.
    func testAJourneyKeepsItsTownsWhenADateIsPutRight() async throws {
        let model = makeModel(
            [Self.photograph("a"), Self.photograph("b", minute: 60)], posts: [["a", "b"]],
            read: ["a", "b"]
        )
        for (at, latitude) in [-48.9, -46.9].enumerated() {
            model.persisted.assets[at].coordinate = Coordinate(latitude: latitude, longitude: -123.4)
        }
        var inputs = CaptionInputs(
            startDate: model.persisted.assets[0].creationDate,
            endDate: model.persisted.assets[1].creationDate, season: .spring,
            deviceTimeZoneIdentifier: TimeZone.current.identifier, assetCount: 2
        )
        inputs.route = ["Far Harbour", "Near Harbour"]
        model.persisted.feedState.queue[0].captionInputs = inputs
        model.persisted.feedState.queue[0].headline = "Far Harbour to Near Harbour"
        model.rebuildAssetIndex()
        model.persisted.assets[0].creationDate += 120
        model.rebuildAssetIndex()
        await model.tellAgain(newDay: ["a"], newPlace: [])
        let post = model.persisted.feedState.queue[0]
        XCTAssertEqual(post.headline, "Far Harbour to Near Harbour")
        XCTAssertEqual(
            post.captionInputs?.startDate, model.persisted.assets[0].creationDate
        )
        // It went the other way round, and nobody says what is no longer true.
        let before = model.assetsByStableID
        model.persisted.assets[0].creationDate += 7_200
        model.rebuildAssetIndex()
        await model.tellAgain(newDay: ["a"], newPlace: [], before: before)
        XCTAssertFalse(model.persisted.feedState.queue[0].headline.contains("Harbour"))
    }

    /// Somebody moves a picture a little within a park, or at home, where they have few pictures.
    /// The heading says what it says after every arrangement: the park, and not their town.
    func testAPlaceThatWasPutRightIsSaidAsInEveryPost() async throws {
        let park = [Coordinate(latitude: 44.6, longitude: -110.5), Coordinate(latitude: 44.75, longitude: -110.3)]
        let town = Coordinate(latitude: 51.0632, longitude: -1.308)
        // At home once a month, which makes it the home of a small library.
        let records = (0..<10).map { at in
            var record = Self.photograph("home-\(at)", minute: -at * 43_200)
            record.coordinate = town
            return record
        } + park.enumerated().map { at, spot in
            var record = Self.photograph("park-\(at)", minute: at * 60 - 20_000)
            record.coordinate = spot
            return record
        }
        let model = makeModel(
            records, posts: [["park-0", "park-1"], ["home-0"]], read: ["park-0", "park-1", "home-0"]
        )
        for at in 0..<2 {
            let members = model.persisted.feedState.queue[at].orderedAssetIDs
                .compactMap { model.assetsByStableID[$0] }
            var inputs = CaptionInputs(
                startDate: members[0].creationDate, endDate: members.last!.creationDate, season: .spring,
                deviceTimeZoneIdentifier: TimeZone.current.identifier, assetCount: members.count
            )
            inputs.venueName = at == 0 ? "Yellowstone" : nil
            model.persisted.feedState.queue[at].captionInputs = inputs
        }
        model.persisted.feedState.readerChoices.love(model.persisted.feedState.queue[0], at: .now)
        for at in model.persisted.assets.indices where ["park-1", "home-0"].contains(model.persisted.assets[at].stableID) {
            model.persisted.assets[at].coordinate?.latitude += 0.002
        }
        model.rebuildAssetIndex()
        // Without the last word the town is there, or this would prove nothing.
        let namer = try PlaceNamer(
            resolver: XCTUnwrap(AppModel.placeNames), assets: model.persisted.assets, signals: [:],
            placeIdentity: .build(assets: model.persisted.assets, deviceTimeZone: .current),
            deviceTimeZone: .current
        )
        XCTAssertNotNil(namer.name(for: [try XCTUnwrap(model.assetsByStableID["home-0"])]).town)
        await model.tellAgain(newDay: [], newPlace: ["park-1", "home-0"])
        let posts = model.persisted.feedState.queue
        XCTAssertEqual(posts[0].headline, "Yellowstone")
        XCTAssertEqual(model.persisted.feedState.readerChoices.loved.first?.post.headline, "Yellowstone")
        XCTAssertNil(posts[1].captionInputs?.placeName, "nobody is told where they live")
        XCTAssertEqual(posts[1].caption().place, nil)
    }

    /// Somebody hides a post because it says the wrong day, puts that right in Photos, and has it
    /// shown again. It says the right one, and so does what Undo gives back, and a post that waits
    /// for a picture from iCloud.
    func testAHiddenPostSaysWhatWasPutRightMeanwhile() async throws {
        let ids = ["a", "b", "c", "d"]
        let model = makeModel(
            ids.enumerated().map { Self.photograph($1, minute: $0 * 5) }, posts: ids.map { [$0] },
            read: Set(ids)
        )
        model.photoAuthorization = .authorized
        let wrong = Calendar.current.startOfDay(for: .now.addingTimeInterval(-90 * 86_400)) + 43_200
        for at in ids.indices {
            model.persisted.assets[at].creationDate = wrong
            model.persisted.feedState.queue[at].captionInputs = CaptionInputs(
                startDate: wrong, endDate: wrong, season: .spring,
                deviceTimeZoneIdentifier: TimeZone.current.identifier, assetCount: 1
            )
        }
        model.rebuildAssetIndex()
        model.publishPersistedState()
        let queue = model.persisted.feedState.queue
        model.neverShowMedia(in: queue[1])
        model.hide(post: queue[0])
        model.hide(post: queue[2], undoLifetime: .seconds(600))
        model.refillTask?.cancel()
        model.persisted.checkpoint.shortened = [ShortenedPost(whole: queue[3], after: nil)]
        var list = model.persisted.assets
        for at in list.indices { list[at].creationDate = wrong - 400 * 86_400 }
        await model.reconcile(with: list)

        let right = list[0].creationDate
        let hidden = model.persisted.feedState.readerChoices.hidden
        XCTAssertEqual(Set(hidden.map(\.id)), ["post-a", "post-b", "post-c"])
        XCTAssertEqual(hidden.map { $0.post.captionInputs?.startDate }, [right, right, right])
        XCTAssertEqual(model.persisted.feedState.queue.map(\.id), ["post-d"], "they stay hidden")
        XCTAssertEqual(model.persisted.checkpoint.shortened?.first?.whole.captionInputs?.startDate, right)
        model.undoHide()
        for item in model.hiddenItems { model.showAgain(item) }
        model.refillTask?.cancel()
        let back = model.persisted.feedState.queue
        XCTAssertEqual(Set(back.map(\.id)), Set(queue.map(\.id)))
        for post in back { XCTAssertEqual(post.captionInputs?.startDate, right, post.id) }
    }

    /// A post waits for a picture that nobody has read yet, and the date of that one is put right
    /// in Photos. The post says the day of what it shows, and the whole of it is told for later.
    func testAPostThatWaitsForAPictureSaysTheDayOfWhatItShows() async throws {
        let ids = ["a", "b", "c"]
        let model = makeModel(
            ids.enumerated().map { Self.photograph($1, minute: $0 * 5) }, posts: [ids], read: ["a", "c"]
        )
        model.photoAuthorization = .authorized
        let day = Calendar.current.startOfDay(for: .now.addingTimeInterval(-90 * 86_400)) + 43_200
        for at in ids.indices { model.persisted.assets[at].creationDate = day + Double(at * 300) }
        model.rebuildAssetIndex()
        let inputs = CaptionInputs(
            startDate: day, endDate: day + 600, season: .spring,
            deviceTimeZoneIdentifier: TimeZone.current.identifier, assetCount: 3
        )
        let heading = TimePlaceCaption.write(inputs: inputs).copy.headline
        model.persisted.feedState.queue[0].captionInputs = inputs
        model.persisted.feedState.queue[0].headline = heading
        model.persisted.checkpoint.shortened = [
            ShortenedPost(whole: model.persisted.feedState.queue[0], after: nil),
        ]
        model.persisted.feedState.queue[0].orderedAssetIDs = ["a", "c"]
        model.publishPersistedState()
        var list = model.persisted.assets
        list[1].creationDate = day - 400 * 86_400
        await model.reconcile(with: list)
        let post = try XCTUnwrap(model.persisted.feedState.queue.first)
        XCTAssertEqual(post.orderedAssetIDs, ["a", "c"])
        XCTAssertEqual(post.captionInputs?.startDate, day)
        XCTAssertEqual(post.headline, heading)
        let whole = try XCTUnwrap(model.persisted.checkpoint.shortened?.first?.whole)
        XCTAssertEqual(whole.orderedAssetIDs, ids)
        XCTAssertEqual(whole.captionInputs?.startDate, list[1].creationDate)
    }

    /// Cropped on another device, so the new picture is only in iCloud. It is read when there
    /// is Wi-Fi, and until then its post is what it was.
    func testACropThatIsOnlyInICloudIsReadWhenThereIsWiFi() async throws {
        DeferredFetchGate.shared.pretended = Self.underground
        let (model, _, ids) = try await libraryModel(4) { $0[1].pixelWidth += 300 }
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        model.picturesToRead = Self.pictures(away: [ids[1]])
        await model.indexLibrary(reason: .libraryChange)
        await model.indexTask?.value
        model.indexTask = nil
        XCTAssertEqual(model.persisted.checkpoint.changedAssetIDs, [ids[1]])
        XCTAssertEqual(model.posts.map(\.id), ids.map { "post-\($0)" })
        DeferredFetchGate.shared.pretended = Self.home
        model.fetchWhatWaits()
        model.checkLibrary()
        await model.libraryCheck?.value
        XCTAssertNotNil(model.indexTask)
        await model.indexTask?.value
        XCTAssertNil(model.persisted.checkpoint.changedAssetIDs)
        XCTAssertEqual(model.deferredAssetCount, 0)
        XCTAssertEqual(model.posts.map(\.id), ids.map { "post-\($0)" })
    }

    /// iCloud does not give the cropped picture out. It is asked again another day, and the post
    /// stays what it was.
    func testACropThatDoesNotComeIsAskedForOnceADay() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(4) { $0[1].pixelWidth += 300 }
        model.persisted.signals[ids[1]]?.recognizedText = [Self.street]
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let pictures = Self.pictures(away: [ids[1]])
        model.picturesToRead.photograph = { id, mayFetch in
            guard id == ids[1] else { return await pictures.photograph(id, mayFetch) }
            if mayFetch { asked.withLock { $0 += 1 } }
            return nil
        }
        for _ in 0..<3 {
            await model.indexLibrary(reason: .libraryChange)
            await model.indexTask?.value
        }
        XCTAssertEqual(asked.withLock { $0 }, 1)
        XCTAssertFalse(model.hasDeferredFetchWork)
        // Nothing else came either, so perhaps it was the Wi-Fi. Over the next one it is asked
        // for once more, and then not before tomorrow.
        for _ in 0..<3 {
            DeferredFetchGate.shared.pretended = Self.underground
            DeferredFetchGate.shared.pretended = Self.home
            await model.indexLibrary(reason: .libraryChange)
            await model.indexTask?.value
        }
        XCTAssertEqual(asked.withLock { $0 }, 2)
        XCTAssertFalse(model.hasDeferredFetchWork)
        XCTAssertEqual(model.persisted.checkpoint.changedAssetIDs, [ids[1]])
        XCTAssertEqual(model.persisted.signals[ids[1]]?.recognizedText, [Self.street])
        XCTAssertEqual(model.posts.map(\.id), ids.map { "post-\($0)" })
        model.picturesToRead = pictures
        model.persisted.checkpoint.didNotComeAt?[ids[1]] = .now.addingTimeInterval(-90_000)
        XCTAssertTrue(model.hasDeferredFetchWork)
        await model.indexLibrary(reason: .libraryChange)
        await model.indexTask?.value
        XCTAssertNil(model.persisted.checkpoint.changedAssetIDs)
        XCTAssertNil(model.persisted.signals[ids[1]]?.recognizedText)
    }

    /// The app is ended while the cropped picture is on its way, and opened without Wi-Fi.
    func testACropOnItsWayTakesNoPostAway() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, phone, ids) = try await libraryModel(4) { $0[1].pixelWidth += 300 }
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        let killed = phone.folder.appending(path: "killed")
        let pictures = Self.pictures(away: [ids[1]])
        model.picturesToRead = pictures
        model.picturesToRead.photograph = { id, mayFetch in
            if id == ids[1], mayFetch {
                try? await AppPersistence(root: killed).save(await MainActor.run { model.persisted })
            }
            return await pictures.photograph(id, mayFetch)
        }
        await model.indexLibrary(reason: .libraryChange)
        let state = try await AppPersistence(root: killed).load()
        XCTAssertEqual(state.checkpoint.changedAssetIDs, [ids[1]])
        DeferredFetchGate.shared.pretended = Self.underground
        let next = makeModel([], posts: [])
        next.replacePersistedStateForTesting(state)
        next.picturesToRead = pictures
        next.photoAuthorization = .authorized
        XCTAssertEqual(next.posts.map(\.id), ids.map { "post-\($0)" })
        await next.indexLibrary(reason: .libraryChange)
        XCTAssertEqual(next.posts.map(\.id), ids.map { "post-\($0)" })
    }

    /// New photographs beside one that comes out of iCloud. The app is ended when all of them
    /// were looked at.
    func testNewPhotographsBesideOneThatCameAreOwedTheirPosts() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, phone, ids) = try await libraryModel(16)
        let new = Set(ids.suffix(12)), waits = ids[0]
        model.persisted.assets.removeAll { new.contains($0.stableID) }
        for id in new {
            model.persisted.signals[id] = nil
            model.persisted.checkpoint.scoredAssetIDs.remove(id)
        }
        model.persisted.feedState.queue.removeAll { !new.isDisjoint(with: $0.orderedAssetIDs) }
        model.persisted.signals[waits]?.textReadLongestSide = nil
        model.persisted.checkpoint.copies = [waits]
        model.persisted.ioFailureReasons[waits] = AppModel.deferredFetchReason
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        model.rebuildAssetIndex()
        model.holdsTestState = false
        model.stateLoaded = true
        model.indexNeedsSaving = true
        let isSaved = await model.savePersisted()
        XCTAssertTrue(isSaved)
        let killed = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: killed) }
        let folder = phone.folder
        model.musicLibrary = try MusicLibrary.load()
        model.picturesToRead = Self.pictures(away: [waits])
        let watch = Task { @MainActor in
            while new.contains(where: { model.persisted.signals[$0] == nil }) {
                try? await Task.sleep(for: .milliseconds(1))
            }
            try? FileManager.default.copyItem(at: folder, to: killed)
        }
        await model.indexLibrary(reason: .libraryChange)
        await model.indexTask?.value
        await watch.value
        let next = AppModel(photoLibrary: PhotoLibraryAdapter())
        next.persistence = AppPersistence(root: killed)
        try await next.loadPersistedStateIfNeeded()
        let looked = new.filter { next.persisted.signals[$0] != nil }
        XCTAssertFalse(looked.isEmpty)
        XCTAssertTrue(looked.isSubset(of: next.persisted.checkpoint.unrankedAssetIDs ?? []))
        XCTAssertTrue(next.isBehind)
    }

    /// Its film has come to the phone, and it is read while the Wi-Fi goes.
    func testAClipOnThePhoneIsReadThoughTheWiFiGoes() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let url = try await clipOnDisk()
        let clip = AssetRecord(
            stableID: "clip", creationDate: .now, mediaType: .video, duration: 5
        )
        let model = makeModel(
            [Self.photograph("a"), clip], posts: [["a"], ["clip"]], copies: ["clip"]
        )
        model.picturesToRead.film = { _, _ in AVURLAsset(url: url) }
        model.vision = VisionAdapter(
            reader: WordReader { _, _ in
                await MainActor.run { DeferredFetchGate.shared.pretended = Self.underground }
                try? await Task.sleep(for: .milliseconds(600))
                return []
            }, isInBackground: { false }
        )
        _ = await model.read(["a", "clip"], width: { 2 }, passGen: model.passGeneration)
        XCTAssertNotNil(model.persisted.signals["clip"])
        XCTAssertFalse(model.needsWords("clip"))
        XCTAssertNil(model.persisted.ioFailureReasons["clip"])
    }

    /// Hundreds wait in iCloud, and somebody has just taken a photograph.
    func testANewPhotographDoesNotWaitForThoseInICloud() async throws {
        DeferredFetchGate.shared.pretended = Self.underground
        let (model, _, ids) = try await libraryModel(4)
        let new = ids[3]
        model.musicLibrary = try MusicLibrary.load()
        model.persisted.signals[new] = nil
        model.persisted.checkpoint.scoredAssetIDs.remove(new)
        model.persisted.feedState.queue.removeLast()
        for at in 0..<400 {
            let id = "away-\(at)"
            model.persisted.assets.append(Self.photograph(id, minute: -at))
            model.persisted.checkpoint.scoredAssetIDs.insert(id)
            model.persisted.ioFailureReasons[id] = AppModel.deferredFetchReason
        }
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        model.rebuildAssetIndex()
        let early = OSAllocatedUnfairLock(initialState: 0)
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let pictures = Self.pictures()
        // Every arrangement writes down how long it took.
        model.rebuildSeconds = -1
        model.picturesToRead.photograph = { id, mayFetch in
            guard id.hasPrefix("away") else { return await pictures.photograph(id, mayFetch) }
            asked.withLock { $0 += 1 }
            if await MainActor.run(body: { model.rebuildSeconds == -1 }) { early.withLock { $0 += 1 } }
            return nil
        }
        await catchUp(model)
        XCTAssertNotNil(model.persisted.signals[new])
        XCTAssertEqual(early.withLock { $0 }, 0)
        XCTAssertEqual(asked.withLock { $0 }, 200, "and they are asked about all the same")
    }

    // MARK: Whose fault it was

    func testWhoseFaultItWasThatAPictureDidNotCome() {
        var nobody = PicturesNobodyGot()
        let now = Date.now, tomorrow = now.addingTimeInterval(90_000)
        XCTAssertFalse(nobody.noteFailure(of: "a", over: 1, at: now))
        XCTAssertFalse(nobody.noteFailure(of: "a", over: 1, at: now.addingTimeInterval(60)))
        XCTAssertTrue(nobody.isInDoubt("a", over: 1, at: now))
        XCTAssertFalse(nobody.isInDoubt("a", over: 2, at: now), "it is asked for again there")
        XCTAssertFalse(nobody.isInDoubt("a", over: 1, at: tomorrow))
        XCTAssertTrue(nobody.noteFailure(of: "a", over: 2, at: now))
        XCTAssertFalse(nobody.noteFailure(of: "b", over: 2, at: now))
        XCTAssertTrue(nobody.noteFailure(of: "b", over: 2, at: tomorrow))
        XCTAssertFalse(nobody.noteFailure(of: "c", over: 3, at: now))
        // In the next pass others come, over the third connection of the day.
        nobody.beginPass()
        XCTAssertFalse(nobody.noteFailure(of: "d", over: 2, at: now))
        XCTAssertFalse(nobody.noteFailure(of: "e", over: 3, at: now))
        let answer = nobody.noteAnswer(over: 3)
        XCTAssertEqual(answer.atFault, ["e"])
        XCTAssertTrue(answer.again, "c and d were asked for when nothing came")
        XCTAssertFalse(nobody.isInDoubt("c", over: 3, at: now))
        XCTAssertTrue(nobody.noteFailure(of: "f", over: 3, at: now))
        XCTAssertFalse(nobody.noteAnswer(over: 3).again)
        nobody.beginPass()
        XCTAssertFalse(nobody.noteFailure(of: "c", over: 2, at: now))
        // The next program counts its connections anew, and its first is no other one.
        var next = PicturesNobodyGot(askedAt: nobody.askedAt)
        XCTAssertEqual(next.askedAt, ["c": now])
        XCTAssertTrue(next.isInDoubt("c", over: 0, at: now))
        next.noteFirstConnection(7)
        next.noteFirstConnection(8)
        XCTAssertTrue(next.isInDoubt("c", over: 7, at: now))
        XCTAssertFalse(next.isInDoubt("c", over: 7, at: tomorrow))
        XCTAssertFalse(next.isInDoubt("c", over: 8, at: now))
        XCTAssertTrue(next.noteFailure(of: "c", over: 8, at: now))
        XCTAssertNil(next.askedAt)
        // The charger comes: it is asked for again, and nobody is blamed.
        let charged = PicturesNobodyGot.Moment(change: 5, connection: 4)
        XCTAssertFalse(nobody.noteFailure(of: "g", over: 4, at: now))
        XCTAssertFalse(nobody.isInDoubt("g", over: charged, at: now))
        XCTAssertFalse(nobody.noteFailure(of: "g", over: charged, at: now))
        XCTAssertTrue(nobody.isInDoubt("g", over: charged, at: now), "once for every change")
        XCTAssertFalse(nobody.isInDoubt("g", over: charged, at: tomorrow))
        XCTAssertEqual(nobody.noteAnswer(over: charged).atFault, ["g"])
    }

    /// Wi-Fi without internet, and an hour later one that works. All of them are asked for again,
    /// and what is not in the feed then was refused for what it shows.
    func testADeadWiFiCostsNobodyTheirDay() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(8, read: false)
        model.persisted.checkpoint.copies = Set(ids)
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        let isDead = OSAllocatedUnfairLock(initialState: true)
        let pictures = Self.pictures(away: Set(ids))
        model.picturesToRead.photograph = { id, mayFetch in
            isDead.withLock { $0 } ? nil : await pictures.photograph(id, mayFetch)
        }
        await model.indexLibrary(reason: .libraryChange)
        await model.indexTask?.value
        XCTAssertTrue(model.posts.isEmpty)
        XCTAssertEqual(model.deferredAssetCount, ids.count, "Settings says so")

        isDead.withLock { $0 = false }
        DeferredFetchGate.shared.pretended = Self.underground
        DeferredFetchGate.shared.pretended = Self.home
        await model.indexLibrary(reason: .libraryChange)
        await model.indexTask?.value
        XCTAssertEqual(model.deferredAssetCount, 0)
        let told = Set(model.posts.flatMap(\.orderedAssetIDs))
        XCTAssertFalse(told.isEmpty)
        for id in ids {
            XCTAssertFalse(model.needsWords(id), "read: \(id)")
            let isPaper = model.persisted.signals[id]?.isUtility == true
            XCTAssertTrue(told.contains(id) || isPaper || model.wasRefused(id), id)
        }
    }

    /// Wi-Fi without internet. The charger is plugged in and the phone gets hot, and that is the
    /// same Wi-Fi. Nobody is put off for a day, and over the next one all of them come.
    func testAChargerIsNoOtherConnection() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(3, read: false)
        model.persisted.checkpoint.copies = Set(ids)
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        model.picturesToRead.photograph = { _, _ in nil }
        await model.indexLibrary(reason: .libraryChange)
        await model.indexTask?.value
        XCTAssertEqual(model.picturesNobodyGot.ids, Set(ids))
        for (power, isHot) in [(true, false), (true, true), (false, false)] {
            var reading = Self.home
            (reading.hasExternalPower, reading.isHot) = (power, isHot)
            DeferredFetchGate.shared.pretended = reading
            await model.indexLibrary(reason: .libraryChange)
            await model.indexTask?.value
        }
        XCTAssertNil(model.persisted.checkpoint.didNotComeAt)
        XCTAssertEqual(model.picturesNobodyGot.ids, Set(ids))
        DeferredFetchGate.shared.pretended = Self.underground
        DeferredFetchGate.shared.pretended = Self.home
        XCTAssertTrue(ids.allSatisfy(model.isAwaited))
    }

    /// Hotel Wi-Fi, and somebody taps "Fetch over Wi-Fi" there. Nothing comes, and they are told,
    /// until it does.
    func testATapThatBringsNothingSaysThatICloudDidNotAnswer() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(6, read: false)
        // With their prints, or they would be looked at again for them.
        for id in ids { try? await model.persistence.appendEmbedding(assetID: id, vector: [1, 0]) }
        model.persisted.checkpoint.copies = Set(ids)
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        let isDead = OSAllocatedUnfairLock(initialState: true)
        let pictures = Self.pictures(away: Set(ids))
        model.picturesToRead.photograph = { id, mayFetch in
            isDead.withLock { $0 } ? nil : await pictures.photograph(id, mayFetch)
        }
        XCTAssertFalse(model.whenTheRestJoins.contains("iCloud didn’t answer"))
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertEqual(model.deferredAssetCount, ids.count)
        for _ in 0..<2 {
            let answer = await model.fetchWaitingPhotos()
            XCTAssertEqual(answer, .started)
            await ended(model)
            XCTAssertEqual(model.deferredAssetCount, ids.count)
            XCTAssertTrue(model.whenTheRestJoins.contains("iCloud didn’t answer"), model.whenTheRestJoins)
        }
        isDead.withLock { $0 = false }
        _ = await model.fetchWaitingPhotos()
        await ended(model)
        XCTAssertEqual(model.deferredAssetCount, 0)
        XCTAssertFalse(model.whenTheRestJoins.contains("iCloud didn’t answer"))
    }

    /// `count` originals in iCloud, with their prints, or they would be looked at again for them.
    /// Those in `broken` never come.
    private func awayModel(
        _ count: Int, broken: @escaping ([String]) -> Set<String>
    ) async throws -> (AppModel, [String]) {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(count, read: false)
        for id in ids { try? await model.persistence.appendEmbedding(assetID: id, vector: [1, 0]) }
        model.persisted.checkpoint.copies = Set(ids)
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        let never = broken(ids)
        let pictures = Self.pictures(away: Set(ids))
        model.picturesToRead.photograph = { id, mayFetch in
            never.contains(id) ? nil : await pictures.photograph(id, mayFetch)
        }
        return (model, ids)
    }

    private func saysThatICloudIsSilent(_ model: AppModel) -> Bool {
        model.whenTheRestJoins.contains("iCloud didn’t answer")
    }

    /// The others came over this Wi-Fi, and these never do. However often somebody taps, that is
    /// not the fault of their Wi-Fi.
    func testBrokenOriginalsAreNotTheFaultOfTheWiFi() async throws {
        for (count, places) in [(6, [2]), (16, [1, 5, 9, 13])] {
            let (model, ids) = try await awayModel(count) { ids in Set(places.map { ids[$0] }) }
            for tap in 1...3 {
                _ = await model.fetchWaitingPhotos()
                await ended(model)
                XCTAssertEqual(model.deferredAssetCount, places.count, "\(ids.count), tap \(tap)")
                XCTAssertTrue(
                    model.whenTheRestJoins.hasSuffix(
                        "only in iCloud and couldn’t be downloaded. Manstu tries again later."
                    ), "\(count), tap \(tap): \(model.whenTheRestJoins)"
                )
            }
        }
    }

    /// They deleted a post they had read, recovered it, and open the app on the train. Its
    /// pictures are in iCloud. It is still known that they came back when there is a network.
    func testWhatWasRecoveredIsStillKnownWhenThereIsANetwork() async throws {
        let (model, ids) = try await awayModel(4) { _ in [] }
        // Of this one there is not even a small copy.
        model.persisted.signals[ids[2]] = nil
        model.persisted.ioFailureReasons[ids[2]] = AppModel.deferredFetchReason
        model.persisted.checkpoint.returnedAssetIDs = Set(ids[1...2])
        DeferredFetchGate.shared.pretended = Self.underground
        await catchUp(model)
        XCTAssertEqual(model.persisted.checkpoint.returnedAssetIDs, Set(ids[1...2]))
        model.persisted.ioFailureReasons[ids[2]] = nil
        DeferredFetchGate.shared.pretended = Self.home
        await catchUp(model)
        XCTAssertNil(model.persisted.checkpoint.returnedAssetIDs)
    }

    /// Two files of one picture, and the one the feed shows is merged away or deleted. Asked
    /// before the first frame, and while the library is read for the first time. Where both went
    /// the post goes.
    func testThePostGoesOnInTheFileThatIsStillThere() async throws {
        for isFinished in [true, false] {
            for bothWent in [false, true] {
                let (model, phone, ids) = try await libraryModel(4) {
                    $0[1].creationDate = $0[0].creationDate
                }
                for id in ids.prefix(2) {
                    model.persisted.signals[id]?.featureVector = (0..<64).map { $0 == 0 ? 1 : 0 }
                }
                model.persisted.feedState.queue.remove(at: 1)
                if !isFinished { model.persisted.checkpoint.lastCompletedAt = nil }
                phone.inLibrary.subtract(ids.prefix(bothWent ? 2 : 1))
                phone.writeLibrary()
                if isFinished {
                    await model.forgetPhotographsGoneFromTheFeed()
                } else {
                    await model.takeOutWhatWentWhileReading()
                }
                XCTAssertEqual(queue(model), (bothWent ? [] : [[ids[1]]]) + [[ids[2]], [ids[3]]])
            }
        }
    }

    /// The first feed is open while the rest of it is made, and iOS ends the app. Before they are
    /// back some of its photographs were deleted, or are no longer among those they picked.
    func testAFeedThatIsStillMadeOpensWithoutWhatWent() async throws {
        for isAll in [false, true] {
            let (model, phone, ids) = try await libraryModel(6)
            let last = model.persisted.feedState.queue.removeLast()
            XCTAssertEqual(last.orderedAssetIDs, [ids[5]])
            var reveal = StreamingRevealState()
            reveal.isOpen = true
            reveal.revealedPostIDs = model.persisted.feedState.queue.map(\.id)
            model.persisted.checkpoint.lastCompletedAt = nil
            model.persisted.feedState.streamingReveal = reveal
            phone.inLibrary.subtract(ids.prefix(isAll ? 5 : 1))
            phone.writeLibrary()
            await model.openLibrary()
            XCTAssertEqual(model.phase, isAll ? .indexing : .ready)
            XCTAssertEqual(queue(model), isAll ? [] : ids[1...4].map { [$0] })
            await ended(model)
        }
    }

    /// A new photograph is reason for a pass that asks iCloud for nothing. It has learned nothing
    /// about it either.
    func testAPassThatAsksNobodyLeavesWhatWasSaidOfICloud() async throws {
        let (model, ids) = try await awayModel(6) { Set($0) }
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        _ = await model.fetchWaitingPhotos()
        await ended(model)
        XCTAssertTrue(saysThatICloudIsSilent(model), model.whenTheRestJoins)
        for _ in 0..<2 {
            await model.indexLibrary(reason: .libraryChange)
            await ended(model)
            XCTAssertNil(model.askedICloudAtChange, "nobody was asked")
            XCTAssertEqual(model.deferredAssetCount, ids.count)
            XCTAssertTrue(saysThatICloudIsSilent(model), model.whenTheRestJoins)
        }
        // Without Wi-Fi it is Wi-Fi that they wait for, and the next one is as silent.
        DeferredFetchGate.shared.pretended = Self.underground
        XCTAssertFalse(saysThatICloudIsSilent(model), model.whenTheRestJoins)
        DeferredFetchGate.shared.pretended = Self.home
        XCTAssertFalse(saysThatICloudIsSilent(model), "nobody has asked over this one")
        await model.indexLibrary(reason: .libraryChange)
        await ended(model)
        XCTAssertTrue(saysThatICloudIsSilent(model), model.whenTheRestJoins)
    }

    /// The Wi-Fi of the hotel goes and comes back, and iCloud is as silent as before. However
    /// many are waiting and however often somebody taps, they are told.
    func testTheSameSilenceOverAWiFiThatCameBack() async throws {
        for count in [1, 6, 12] {
            let (model, _) = try await awayModel(count) { Set($0) }
            for tap in 1...4 {
                if tap == 3 {
                    DeferredFetchGate.shared.pretended = Self.underground
                    DeferredFetchGate.shared.pretended = Self.home
                }
                _ = await model.fetchWaitingPhotos()
                await ended(model)
                XCTAssertEqual(model.deferredAssetCount, count)
                XCTAssertTrue(
                    saysThatICloudIsSilent(model), "\(count), tap \(tap): \(model.whenTheRestJoins)"
                )
            }
        }
    }

    /// Five came over this Wi-Fi a moment ago. One that does not come after them may be broken,
    /// whether somebody asks for it or a pass that began by itself.
    func testOneThatDoesNotComeAfterOthersIsNotTheFaultOfTheWiFi() async throws {
        let never = OSAllocatedUnfairLock(initialState: Set<String>())
        let (model, ids) = try await awayModel(6) { _ in [] }
        let pictures = model.picturesToRead.photograph
        model.picturesToRead.photograph = { id, mayFetch in
            never.withLock { $0.contains(id) } ? nil : await pictures(id, mayFetch)
        }
        _ = await model.fetchWaitingPhotos()
        await ended(model)
        XCTAssertEqual(model.deferredAssetCount, 0)
        let late = ids[5]
        never.withLock { _ = $0.insert(late) }
        model.persisted.signals[late] = VisionSignals(assetID: late, aestheticScore: 0.5, featureVector: [1])
        model.persisted.checkpoint.copies?.insert(late)
        model.clearedAssetIDs.remove(late)
        model.persisted.ioFailureReasons[late] = AppModel.deferredFetchReason
        for reason in [IndexReason.libraryChange, .libraryChange, .fetchWaiting] {
            await model.indexLibrary(reason: reason)
            await ended(model)
            XCTAssertEqual(
                model.whenTheRestJoins,
                "1 photo is only in iCloud and couldn’t be downloaded. Manstu tries again later."
            )
        }
        // Without Wi-Fi it is Wi-Fi that it waits for.
        DeferredFetchGate.shared.pretended = Self.underground
        XCTAssertTrue(model.whenTheRestJoins.contains("looks through it"), model.whenTheRestJoins)
    }

    /// What an earlier program put off may be broken, so nobody is told to check their Wi-Fi for it.
    func testWhatWasPutOffBeforeSaysNothingOfICloud() {
        let here = DeferredFetchGate.Moment(change: 1, connection: 1)
        var nobody = PicturesNobodyGot(askedAt: ["asked": .now], putOffAt: ["broken": .now])
        XCTAssertTrue(nobody.silentOnes(over: here).isEmpty, "nobody has asked yet")
        _ = nobody.noteFailure(of: "broken", over: here)
        XCTAssertTrue(nobody.silentOnes(over: here).isEmpty)
        _ = nobody.noteFailure(of: "asked", over: here)
        XCTAssertEqual(nobody.silentOnes(over: here), ["asked"])
        XCTAssertTrue(nobody.silentOnes(over: .init(change: 2, connection: 2)).isEmpty)
        XCTAssertEqual(nobody.silentOnes(over: .init(change: 2, connection: 1)), ["asked"], "only the charger")
    }

    /// It did not come, and then somebody opened it in Photos. What still waits was never asked
    /// for. And what an earlier program heard of iCloud is nothing to say on a train.
    func testOnlyWhatStillWaitsSpeaksOfICloud() {
        DeferredFetchGate.shared.pretended = Self.home
        let model = makeModel(["a", "b"].map { Self.photograph($0) }, posts: [["a"], ["b"]])
        model.persisted.ioFailureReasons["b"] = AppModel.deferredFetchReason
        model.letItWait("a", wasAsked: true)
        XCTAssertTrue(saysThatICloudIsSilent(model), model.whenTheRestJoins)
        model.persisted.ioFailureReasons["a"] = nil
        XCTAssertFalse(saysThatICloudIsSilent(model), model.whenTheRestJoins)

        model.persisted.ioFailureReasons["a"] = AppModel.failedFetchReason
        DeferredFetchGate.shared.pretended = Self.underground
        model.picturesNobodyGot = PicturesNobodyGot(askedAt: ["a": .now])
        model.picturesNobodyGot.noteFirstConnection(DeferredFetchGate.shared.now)
        XCTAssertFalse(saysThatICloudIsSilent(model), model.whenTheRestJoins)
    }

    /// A film is large, and that one does not come in time says nothing about iCloud. The poster
    /// of a clip nobody has looked at is as small as a photograph.
    func testAFilmThatDoesNotComeIsNotTheFaultOfTheWiFi() {
        DeferredFetchGate.shared.pretended = Self.home
        let clip = AssetRecord(
            stableID: "clip", creationDate: .now, mediaType: .video,
            duration: 90, pixelWidth: 1_920, pixelHeight: 1_080
        )
        let model = makeModel([clip], posts: [["clip"]], copies: ["clip"])
        model.askedICloudAtChange = DeferredFetchGate.shared.changes
        model.letItWait("clip", wasAsked: true)
        XCTAssertFalse(model.fetchesToRead.connectionIsDead)
        XCTAssertTrue(model.whenTheRestJoins.hasPrefix("1 video is only in iCloud"))
        XCTAssertFalse(saysThatICloudIsSilent(model), model.whenTheRestJoins)

        let unseen = makeModel([clip], posts: [])
        unseen.askedICloudAtChange = DeferredFetchGate.shared.changes
        unseen.persisted.ioFailureReasons["clip"] = AppModel.failedFetchReason
        unseen.noteFetch(of: "clip", came: false)
        unseen.noteInVain("clip")
        XCTAssertTrue(saysThatICloudIsSilent(unseen), unseen.whenTheRestJoins)
    }

    /// The same Wi-Fi, and its internet is back, which nobody can see. Plugging in the charger is
    /// reason enough to ask again, and all of them come.
    func testTheChargerBringsWhatTheSameWiFiDidNot() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(3, read: false)
        model.persisted.checkpoint.copies = Set(ids)
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        let isDead = OSAllocatedUnfairLock(initialState: true)
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let pictures = Self.pictures(away: Set(ids))
        model.picturesToRead.photograph = { id, mayFetch in
            if mayFetch { asked.withLock { $0 += 1 } }
            return isDead.withLock { $0 } ? nil : await pictures.photograph(id, mayFetch)
        }
        for _ in 0..<2 {
            await model.indexLibrary(reason: .libraryChange)
            await model.indexTask?.value
        }
        XCTAssertEqual(model.picturesNobodyGot.ids, Set(ids))
        XCTAssertEqual(asked.withLock { $0 }, 3, "once, while nothing has changed")
        isDead.withLock { $0 = false }
        var charging = Self.home
        charging.hasExternalPower = true
        DeferredFetchGate.shared.pretended = charging
        await model.indexLibrary(reason: .libraryChange)
        await model.indexTask?.value
        XCTAssertEqual(asked.withLock { $0 }, 6)
        XCTAssertTrue(model.picturesNobodyGot.ids.isEmpty)
        XCTAssertFalse(model.posts.isEmpty)
    }

    /// Two files are damaged and the others come. The two are not asked for again before tomorrow.
    func testADamagedFileBesideOthersThatComeWaitsForTomorrow() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(8, read: false)
        model.persisted.checkpoint.copies = Set(ids)
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        let damaged = Set(ids.prefix(2))
        let asked = OSAllocatedUnfairLock(initialState: [String: Int]())
        let pictures = Self.pictures(away: Set(ids))
        model.picturesToRead.photograph = { id, mayFetch in
            if mayFetch { asked.withLock { $0[id, default: 0] += 1 } }
            return damaged.contains(id) ? nil : await pictures.photograph(id, mayFetch)
        }
        for _ in 0..<4 {
            await model.indexLibrary(reason: .libraryChange)
            await model.indexTask?.value
            DeferredFetchGate.shared.pretended = Self.underground
            DeferredFetchGate.shared.pretended = Self.home
        }
        let times = asked.withLock { $0 }
        for id in ids {
            XCTAssertLessThanOrEqual(times[id] ?? 0, 1, id)
        }
        XCTAssertFalse(model.hasDeferredFetchWork)
        XCTAssertEqual(Set(model.persisted.checkpoint.didNotComeAt?.keys.map(\.self) ?? []), damaged)
        XCTAssertTrue(Set(ids).subtracting(damaged)
            .isSubset(of: model.posts.flatMap(\.orderedAssetIDs)))
    }

    /// Five were cropped on another device, and one was taken a minute ago.
    func testANewPhotographDoesNotWaitForACrop() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, _, ids) = try await libraryModel(6) { all in
            for at in 0..<5 { all[at].pixelWidth += 300 }
        }
        let new = ids[5], crops = Set(ids[0..<5])
        model.persisted.signals[new] = nil
        model.persisted.checkpoint.scoredAssetIDs.remove(new)
        model.persisted.assets.removeAll { $0.stableID == new }
        model.persisted.feedState.queue.removeLast()
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        model.rebuildAssetIndex()
        let pictures = Self.pictures(away: crops)
        let before = OSAllocatedUnfairLock(initialState: 0)
        model.picturesToRead.photograph = { id, mayFetch in
            if crops.contains(id), mayFetch,
               await MainActor.run(body: { model.persisted.signals[new] == nil }) {
                before.withLock { $0 += 1 }
            }
            return await pictures.photograph(id, mayFetch)
        }
        await model.indexLibrary(reason: .libraryChange)
        await model.indexTask?.value
        XCTAssertNotNil(model.persisted.signals[new])
        XCTAssertEqual(before.withLock { $0 }, 0, "asked for before the new one was looked at")
        XCTAssertNil(model.persisted.checkpoint.changedAssetIDs)
    }

    func testSettingsCallsFilmsFilms() {
        let films = (0..<3).map {
            AssetRecord(stableID: "film-\($0)", creationDate: .now, mediaType: .video, duration: 20)
        }
        let model = makeModel([Self.photograph("a")] + films, posts: [["a"]], read: ["a"])
        for film in films {
            model.persisted.ioFailureReasons[film.stableID] = AppModel.failedFetchReason
            model.persisted.checkpoint.scoredAssetIDs.insert(film.stableID)
        }
        XCTAssertEqual(model.waitingInICloud, "3 videos")
    }

    /// Nothing that is learned can be written down there, so nobody is asked twice.
    func testAFullPhoneIsNotFilledAtEveryStart() {
        DeferredFetchGate.shared.pretended = Self.home
        let model = makeModel(
            [Self.photograph("a"), Self.photograph("b")], posts: [["a"]], read: ["a"]
        )
        model.persisted.ioFailureReasons["b"] = AppModel.deferredFetchReason
        model.persisted.checkpoint.scoredAssetIDs.insert("b")
        model.persisted.checkpoint.isAskedToFetch = true
        model.storageIsFull = true
        model.photoAuthorization = .authorized
        model.fetchWhatWaits()
        XCTAssertNil(model.passLaunchInFlight)
        // The pass that their tap began goes on, and a new photograph's pass fetches nothing.
        model.passRunningReason = .fetchWaiting
        XCTAssertEqual(model.whoAsks, .fetchWaiting)
        model.passRunningReason = .libraryChange
        XCTAssertEqual(model.whoAsks, .libraryChange)
        model.storageIsFull = false
        XCTAssertEqual(model.whoAsks, .fetchWaiting, "their wish holds until it is done")
        model.passRunningReason = nil
    }

    /// What nobody has ever looked at lies in iCloud, and a pass that something else began may not
    /// fetch it onto a full phone. So it does not go through all of that either.
    func testAPassOnAFullPhoneLeavesWhatItMayNotFetch() async throws {
        for isFull in [true, false] {
            DeferredFetchGate.shared.pretended = Self.home
            let (model, _, ids) = try await libraryModel(4)
            model.persisted.signals[ids[1]] = nil
            model.persisted.feedState.queue.remove(at: 1)
            model.picturesToRead = Self.pictures(away: [ids[1]])
            model.persisted.ioFailureReasons[ids[1]] = AppModel.deferredFetchReason
            model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
            // The index still fits there, and what a pass learns does not.
            PhoneState.tell(["REPLAY_DISK_FULL": isFull ? "nearly" : "0"])
            defer { PhoneState.tell() }
            model.storageIsFull = isFull
            let pass = Task { await model.indexLibrary(reason: .libraryChange) }
            var wasInLine = false
            let hasEnded = OSAllocatedUnfairLock(initialState: false)
            Task { await pass.value; hasEnded.withLock { $0 = true } }
            while !hasEnded.withLock({ $0 }) {
                if !model.persisted.checkpoint.scoredAssetIDs.contains(ids[1]) { wasInLine = true }
                await Task.yield()
            }
            await model.indexTask?.value
            XCTAssertEqual(model.storageIsFull, isFull)
            XCTAssertEqual(wasInLine, !isFull)
        }
    }

    // MARK: Asked once a day, and answered by iCloud only

    /// One photograph is all that waits, and it never comes. The app is opened five times on one
    /// day, each time as a new program, over the same Wi-Fi.
    func testWhatNeverComesIsAskedForOnceADayHoweverOftenTheAppIsOpened() async throws {
        DeferredFetchGate.shared.pretended = Self.home
        let (first, phone, ids) = try await libraryModel(2)
        first.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        first.persisted.checkpoint.copies = [ids[1]]
        first.persisted.signals[ids[1]]?.textReadLongestSide = nil
        let asked = OSAllocatedUnfairLock(initialState: 0)
        /// The app is opened, and everything it begins by itself is done.
        func open(_ model: AppModel) async {
            model.persistence = AppPersistence(root: phone.folder)
            model.photoAuthorization = .authorized
            // With their prints, or whoever waits would be looked at again for them.
            for id in ids {
                try? await model.persistence.appendEmbedding(assetID: id, vector: [1, 0])
            }
            model.picturesToRead.photograph = { id, mayFetch in
                guard id == ids[1] else {
                    return VisionAdapter.blankPicture().map { .init(image: $0, wasFetched: false) }
                }
                if mayFetch { asked.withLock { $0 += 1 } }
                return nil
            }
            model.checkLibrary()
            await model.libraryCheck?.value
            await model.indexTask?.value
        }
        var model = first
        await open(model)
        XCTAssertEqual(asked.withLock { $0 }, 1)
        for _ in 0..<4 {
            model = try await reopened(model)
            XCTAssertFalse(model.hasDeferredFetchWork, "no night is asked for it either")
            await open(model)
            XCTAssertEqual(model.passesEnteredThisProcess, 0)
        }
        XCTAssertEqual(asked.withLock { $0 }, 1)
        XCTAssertEqual(model.deferredAssetCount, 1, "Settings says that it is in iCloud")
        // Over the next Wi-Fi once more, and then not before tomorrow.
        for _ in 0..<2 {
            DeferredFetchGate.shared.pretended = Self.underground
            DeferredFetchGate.shared.pretended = Self.home
            await open(model)
            XCTAssertEqual(asked.withLock { $0 }, 2)
            model = try await reopened(model)
        }
        model = try await reopened(model) {
            $0.checkpoint.didNotComeAt?[ids[1]] = .now.addingTimeInterval(-90_000)
        }
        await open(model)
        XCTAssertEqual(asked.withLock { $0 }, 3)
    }

    /// Three photographs wait beside one that was cropped, and iCloud is silent. The crop is
    /// looked at on the phone, and that is no answer of iCloud. An hour later the Wi-Fi works.
    func testWhatIsOnThePhoneDoesNotSayThatICloudAnswers() async throws {
        for isCropped in [false, true] {
            DeferredFetchGate.shared.pretended = Self.underground
            let (model, _, ids) = try await libraryModel(6) {
                if isCropped { $0[1].pixelWidth += 300 }
            }
            let away = Set(ids[1...4])
            model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
            model.persisted.checkpoint.copies = away
            for id in ids[2...4] { model.persisted.signals[id]?.textReadLongestSide = nil }
            model.picturesToRead.photograph = { id, _ in
                away.contains(id) ? nil
                    : VisionAdapter.blankPicture().map { .init(image: $0, wasFetched: false) }
            }
            await model.indexLibrary(reason: .libraryChange)
            await model.indexTask?.value
            DeferredFetchGate.shared.pretended = Self.home
            await model.indexLibrary(reason: .libraryChange)
            await model.indexTask?.value
            XCTAssertNil(model.persisted.checkpoint.didNotComeAt, "cropped: \(isCropped)")

            DeferredFetchGate.shared.pretended = Self.underground
            DeferredFetchGate.shared.pretended = Self.home
            model.picturesToRead = Self.pictures(away: away)
            await model.indexLibrary(reason: .libraryChange)
            await model.indexTask?.value
            XCTAssertEqual(ids.filter(model.needsWords), [], "cropped: \(isCropped)")
        }
    }

    /// Somebody was sent a picture, and nobody has read who took it. Three others wait while iCloud
    /// is silent. Its file lies on the phone and answers, which says nothing about iCloud. Where
    /// the file did come out of iCloud, the three are at fault themselves.
    func testAFileOnThePhoneDoesNotSayThatICloudAnswers() async throws {
        for isHere in [true, false] {
            DeferredFetchGate.shared.pretended = Self.home
            let (model, _, ids) = try await libraryModel(5, lastWasSent: true)
            let away = Set(ids[1...3]), sent = ids[4]
            XCTAssertTrue(AppModel.wantsItsCamera(try XCTUnwrap(model.assetsByStableID[sent])))
            model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
            model.persisted.checkpoint.copies = away
            for id in away.union([sent]) { model.persisted.signals[id]?.textReadLongestSide = nil }
            model.picturesToRead.photograph = { id, _ in
                away.contains(id) ? nil
                    : VisionAdapter.blankPicture().map { .init(image: $0, wasFetched: false) }
            }
            model.picturesToRead.file = { id, mayFetch in
                (id == sent && (isHere || mayFetch) ? true : nil, nil, nil)
            }
            await model.indexLibrary(reason: .libraryChange)
            await model.indexTask?.value
            XCTAssertEqual(model.assetsByStableID[sent]?.hasCameraMetadata, true)
            XCTAssertEqual(
                Set(model.persisted.checkpoint.didNotComeAt?.keys.map(\.self) ?? []),
                isHere ? [] : away, "on the phone: \(isHere)"
            )
            guard isHere else { continue }

            DeferredFetchGate.shared.pretended = Self.underground
            DeferredFetchGate.shared.pretended = Self.home
            model.picturesToRead = Self.pictures(away: away)
            await model.indexLibrary(reason: .libraryChange)
            await model.indexTask?.value
            XCTAssertEqual(ids.filter(model.needsWords), [])
        }
    }

    /// The Wi-Fi was dead, and none of three came. The app is ended, and opened again as a new
    /// program. One of them is asked for, and when it comes the others are as well. Another
    /// pass may have to be made first.
    func testANewStartFindsOutWhetherICloudAnswersAgain() async throws {
        for (answers, isBehind) in [(true, false), (true, true), (false, false), (false, true)] {
            let name = "answers: \(answers), behind: \(isBehind)"
            DeferredFetchGate.shared.pretended = Self.home
            let (model, phone, ids) = try await libraryModel(4)
            let away = Set(ids[1...3])
            model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
            model.persisted.checkpoint.copies = away
            for id in away { model.persisted.signals[id]?.textReadLongestSide = nil }
            let asked = OSAllocatedUnfairLock(initialState: [String]())
            @MainActor func open(_ model: AppModel, answers: Bool) async {
                model.persistence = AppPersistence(root: phone.folder)
                model.photoAuthorization = .authorized
                for id in ids {
                    try? await model.persistence.appendEmbedding(assetID: id, vector: [1, 0])
                }
                let pictures = Self.pictures(away: away)
                model.picturesToRead.photograph = { id, mayFetch in
                    if away.contains(id), mayFetch { asked.withLock { $0.append(id) } }
                    return away.contains(id) && !answers ? nil
                        : await pictures.photograph(id, mayFetch)
                }
                model.checkLibrary()
                await model.libraryCheck?.value
                await model.indexTask?.value
            }
            await open(model, answers: false)
            XCTAssertEqual(asked.withLock { Set($0) }, away, name)
            asked.withLock { $0 = [] }

            let next = try await reopened(model, away: away) {
                $0.checkpoint.hasDeferredLibraryChange = isBehind
            }
            await open(next, answers: answers)
            let start = ContinuousClock.now
            while answers ? next.isIndexing || ids.contains(where: next.needsWords)
                : asked.withLock({ $0.isEmpty }), ContinuousClock.now - start < .seconds(5) {
                try await Task.sleep(for: .milliseconds(20))
            }
            if answers {
                XCTAssertEqual(ids.filter(next.needsWords), [], name)
                XCTAssertNil(next.persisted.checkpoint.nobodyGotAt, name)
                continue
            }
            // Once for all of them, however often somebody comes back to it.
            await open(next, answers: false)
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(asked.withLock { $0.count }, 1, name)
            XCTAssertEqual(next.passesEnteredThisProcess, isBehind ? 1 : 0, name)
            XCTAssertEqual(
                Set(next.persisted.checkpoint.nobodyGotAt?.keys.map(\.self) ?? []), away, name
            )
            XCTAssertNil(next.persisted.checkpoint.didNotComeAt, name)
        }
    }

    /// The cropped picture comes out of iCloud and is somebody's passport. The other three of its
    /// post stay up, also when that is the page in front, which changes when it is turned.
    func testACropThatMayNotBeShownTakesOnlyItselfAway() async throws {
        for isInFront in [false, true] {
            DeferredFetchGate.shared.pretended = Self.home
            let (model, _, ids) = try await libraryModel(5) { $0[1].pixelWidth += 300 }
            model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
            let post = Self.post(of: Array(ids[0...3])), other = Self.post(of: [ids[4]])
            model.persisted.feedState.queue = [post, other]
            model.isSceneActive = isInFront
            if isInFront { model.onScreenPostID = post.id }
            model.picturesToRead = Self.pictures(away: [ids[1]])
            model.vision = VisionAdapter(reader: WordReader { _, _ in
                ["PASSPORT", "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<",
                 "L898902C36UTO7408122F1204159ZE184226B<<<<<10"].map {
                    RecognizedTextLine(text: $0, confidence: 1)
                }
            }, isInBackground: { false })
            await model.indexLibrary(reason: .libraryChange)
            await model.indexTask?.value
            XCTAssertTrue(model.wasRefused(ids[1]))
            if isInFront {
                XCTAssertEqual(model.posts.first?.orderedAssetIDs, post.orderedAssetIDs)
                model.didShowPost(id: other.id, previousID: post.id)
            }
            let left = [[ids[0], ids[2], ids[3]], [ids[4]]]
            XCTAssertEqual(model.posts.map(\.orderedAssetIDs), left, "in front: \(isInFront)")
            XCTAssertEqual(queue(model), left, "in front: \(isInFront)")
        }
    }

    /// Three did not come, and the app is opened again.
    @MainActor
    private func openedAgain(
        away: (Set<String>, _ newest: String) -> Set<String>,
        _ photograph: @escaping @Sendable (_ id: String, _ mayFetch: Bool, _ isAway: Bool) async -> ReadablePicture?
    ) async throws -> (model: AppModel, ids: [String]) {
        DeferredFetchGate.shared.pretended = Self.home
        let (model, phone, ids) = try await libraryModel(4)
        let gone = Set(ids[1...3])
        model.persisted.checkpoint.waysOfAsking = AppModel.waysOfAsking
        model.persisted.checkpoint.copies = gone
        for id in gone { model.persisted.signals[id]?.textReadLongestSide = nil }
        for id in ids { try? await model.persistence.appendEmbedding(assetID: id, vector: [1, 0]) }
        model.picturesToRead.photograph = { id, _ in
            gone.contains(id) ? nil
                : VisionAdapter.blankPicture().map { .init(image: $0, wasFetched: false) }
        }
        await model.indexLibrary(reason: .libraryChange)
        await model.indexTask?.value
        let newest = try XCTUnwrap(gone.compactMap { model.assetsByStableID[$0] }
            .max { ($0.creationDate, $0.stableID) < ($1.creationDate, $1.stableID) }?.stableID)
        let still = away(gone, newest)
        let next = try await reopened(model, away: still)
        next.persistence = AppPersistence(root: phone.folder)
        next.photoAuthorization = .authorized
        for id in ids { try? await next.persistence.appendEmbedding(assetID: id, vector: [1, 0]) }
        next.picturesToRead.photograph = { await photograph($0, $1, still.contains($0)) }
        next.checkLibrary()
        await next.libraryCheck?.value
        return (next, ids)
    }

    /// The newest has come to the phone by itself meanwhile, which says nothing about iCloud: the
    /// next one is asked for. And where all of them have come, they are read.
    func testOneThatCameByItselfSaysNothingAboutICloud() async throws {
        for allHaveCome in [false, true] {
            let (next, ids) = try await openedAgain(away: { allHaveCome ? [] : $0.subtracting([$1]) }) { _, mayFetch, isAway in
                guard mayFetch || !isAway else { return nil }
                return VisionAdapter.blankPicture().map { .init(image: $0, wasFetched: isAway) }
            }
            let start = ContinuousClock.now
            while next.isIndexing || !next.persisted.ioFailureReasons.isEmpty,
                  ContinuousClock.now - start < .seconds(10) {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(next.persisted.ioFailureReasons, [:], "all have come: \(allHaveCome)")
            // Those that are here are read when a post is made of them.
            if !allHaveCome { XCTAssertEqual(ids.filter(next.needsWords), []) }
        }
    }

    /// The one that is asked for is on its way when they leave the house.
    func testWhatIsAskedForAtTheStartEndsWithTheWiFi() async throws {
        let news = OSAllocatedUnfairLock(initialState: "never asked for")
        _ = try await openedAgain(away: { away, _ in away }) { _, mayFetch, isAway in
            guard isAway, mayFetch else { return nil }
            news.withLock { $0 = "on its way" }
            do { try await Task.sleep(for: .seconds(20)) } catch {
                news.withLock { $0 = "broken off" }
                return nil
            }
            news.withLock { $0 = "came without Wi-Fi" }
            return VisionAdapter.blankPicture().map { .init(image: $0, wasFetched: true) }
        }
        func hears(_ words: String) async throws {
            let start = ContinuousClock.now
            while news.withLock({ $0 }) != words, ContinuousClock.now - start < .seconds(10) {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(news.withLock { $0 }, words)
        }
        try await hears("on its way")
        DeferredFetchGate.shared.pretended = Self.underground
        try await hears("broken off")
    }
}
#endif

/// Another connection, which is a change as well.
extension DeferredFetchGate.Moment: @retroactive ExpressibleByIntegerLiteral {
    public init(integerLiteral value: Int) { self.init(change: value, connection: value) }
}
