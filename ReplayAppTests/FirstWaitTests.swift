#if DEBUG
import os
import Photos
import ReplayCore
import SwiftUI
import XCTest
@testable import Replay

/// Somebody waits for their first feed, or for another one, and does what people do
/// meanwhile: they look at another app and come back, or choose another year.
@MainActor
final class FirstWaitTests: XCTestCase {
    private struct NotNow: Error {}

    /// Whatever a test that was stopped half way has left.
    override func setUp() async throws { try await tearDown() }

    override func tearDown() async throws {
        PhoneState.tell()
        DeferredFetchGate.shared.pretended = nil
        PretendPhone.removeLibraryFile()
        WaitMemory.forget()
        UserDefaults.standard.removeObject(forKey: AppModel.resumePostIDDefaultsKey)
    }

    // MARK: Away and back

    /// How often iOS has said no to somebody who looks.
    private let refusals = OSAllocatedUnfairLock(initialState: 0)

    private func waitToBeRefused(more already: Int = 0) async {
        await until(20, "a look is refused") { refusals.withLock { $0 } > already }
    }

    /// A phone that looks at photographs. While `isRefused`, iOS keeps the readers from it.
    ///
    /// - Parameter all: more than one chapter, so that days have photographs no plan names.
    private func waitingPhone(
        isRefused: OSAllocatedUnfairLock<Bool>, all: Bool = false
    ) async throws -> PretendPhone {
        let records = await PhotoLibraryAdapter().fetchMetadata().filter { !$0.isScreenshot }
        let photographs = records.filter { $0.mediaType == .photo }
        try XCTSkipIf(
            photographs.count < 600 || all && records.count < 1_200, "only over a folder"
        )
        let phone = try PretendPhone()
        phone.inLibrary = Set((all ? records[...] : photographs.prefix(600)).map(\.stableID))
        phone.writeLibrary()
        PhoneState.tell(["REPLAY_PACE": "30"])
        let refusals = refusals
        phone.vision = VisionAdapter(
            reader: WordReader { _, _ in
                if isRefused.withLock({ $0 }) { throw NotNow() }
                return []
            },
            isInBackground: { isRefused.withLock { $0 } },
            refusal: {
                guard isRefused.withLock({ $0 }) else { return }
                refusals.withLock { $0 += 1 }
                throw NotNow()
            }
        )
        await phone.open()
        await until(30, "it looks at photographs") { self.looked(phone) > 0 }
        return phone
    }

    private func looked(_ phone: PretendPhone) -> Int {
        phone.model.persisted.checkpoint.scoredAssetIDs.count
    }

    /// - Returns: after how many seconds.
    @discardableResult
    private func until(
        _ seconds: Double, _ what: String, line: UInt = #line, _ isTrue: () -> Bool
    ) async -> Double {
        let began = ContinuousClock.now
        while !isTrue(), ContinuousClock.now - began < .seconds(seconds) {
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(isTrue(), what, line: line)
        return (ContinuousClock.now - began) / .seconds(1)
    }

    private func leave(_ phone: PretendPhone) { phone.model.setSceneActive(false) }
    private func comeBack(to phone: PretendPhone) {
        phone.model.setSceneActive(true)
        phone.model.ensurePassAlive()
    }

    /// The refusal ends the pass from inside. Whoever is back before it has ended waited for
    /// the watchdog, half a minute.
    func testAPassThatWasRefusedGoesOnForWhoeverIsBackAlready() async throws {
        let phone = try await waitingPhone(isRefused: .init(initialState: false))
        let model = phone.model
        let passes = model.passesEnteredThisProcess
        // As the reading of words does it when iOS says no.
        model.indexTask?.cancel()
        await until(15, "another pass") { model.passesEnteredThisProcess > passes }
        let before = looked(phone)
        await until(15, "and it goes on") { looked(phone) > before || model.phase == .ready }
        try await phone.end()
    }

    /// One that is over when somebody comes back is begun again by coming back, and one that
    /// nobody waits for stays ended.
    func testAPassThatWasRefusedStaysEndedUntilSomebodyIsBack() async throws {
        let phone = try await waitingPhone(isRefused: .init(initialState: false))
        let model = phone.model
        leave(phone)
        model.indexTask?.cancel()
        await until(15, "it ends") { !model.isIndexing }
        let passes = model.passesEnteredThisProcess
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertEqual(model.passesEnteredThisProcess, passes)
        comeBack(to: phone)
        let before = looked(phone)
        await until(15, "it goes on") { looked(phone) > before || model.phase == .ready }
        try await phone.end()
    }

    /// The arrangement that is being made cannot be stopped, and takes seconds of a large
    /// library. The photographs are looked at again beside it.
    func testLookingGoesOnBesideTheArrangementThatWasBeingMade() async throws {
        let isRefused = OSAllocatedUnfairLock(initialState: false)
        let phone = try await waitingPhone(isRefused: isRefused)
        let model = phone.model
        // No arrangement is ready before this says so.
        let isHeld = OSAllocatedUnfairLock(initialState: true)
        model.embeddingLoad = Task {
            while isHeld.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(10)) }
        }
        await until(30, "it arranges") { model.rebuildsRunning > 0 }
        let passes = model.passesEnteredThisProcess
        leave(phone)
        isRefused.withLock { $0 = true }
        await waitToBeRefused()
        try await Task.sleep(for: .milliseconds(300))
        isRefused.withLock { $0 = false }
        comeBack(to: phone)
        let before = looked(phone)
        await until(10, "it goes on") { looked(phone) > before + 1 }
        XCTAssertGreaterThan(model.rebuildsRunning, 0, "beside it")
        XCTAssertEqual(model.passesEnteredThisProcess, passes)
        isHeld.withLock { $0 = false }
        await until(60, "a feed") { phone.look(); return model.phase == .ready }
        try await phone.end()
    }

    /// The next pass would come to the same arrangement, and nobody would ever see the end of it.
    func testALongArrangementIsNotTakenForAHang() async throws {
        let phone = try await waitingPhone(isRefused: .init(initialState: false))
        let model = phone.model
        let isHeld = OSAllocatedUnfairLock(initialState: true)
        model.embeddingLoad = Task {
            while isHeld.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(10)) }
        }
        await until(30, "it arranges") { model.rebuildsRunning > 0 }
        func isGivenUpAfterFiveMinutes() -> Bool {
            let pass = model.passGeneration
            model.lastPassHeartbeat = .now - .seconds(300)
            model.ensurePassAlive()
            return model.passGeneration != pass
        }
        XCTAssertFalse(isGivenUpAfterFiveMinutes())
        isHeld.withLock { $0 = false }
        await until(60, "the pass goes on") { model.rebuildsRunning == 0 && model.isIndexing }
        XCTAssertTrue(isGivenUpAfterFiveMinutes(), "nothing else may be silent for so long")
        await until(60, "a feed") { phone.look(); return model.phase == .ready }
        try await phone.end()
    }

    /// While Photos answers nobody, a new pass would ask the same and wait as well.
    func testAPassThatWaitsForPhotosIsNotGivenUp() async throws {
        let isRefused = OSAllocatedUnfairLock(initialState: false)
        let phone = try await waitingPhone(isRefused: isRefused)
        let model = phone.model
        await until(30, "it looks") { model.isIndexing && model.rebuildsRunning == 0 }
        func isGivenUpAfterFiveMinutes() -> Bool {
            let pass = model.passGeneration
            model.lastPassHeartbeat = .now - .seconds(300)
            model.ensurePassAlive()
            return model.passGeneration != pass
        }
        model.photosIsSilent = { _ in true }
        model.updateWaitLine()
        XCTAssertEqual(model.waitLine, .photosIsBusy)
        XCTAssertFalse(isGivenUpAfterFiveMinutes())
        // It answers others. This one hangs.
        model.photosIsSilent = { _ in false }
        model.updateWaitLine()
        XCTAssertNotEqual(model.waitLine, .photosIsBusy)
        XCTAssertTrue(isGivenUpAfterFiveMinutes())
        await until(60, "a feed") { phone.look(); return model.phase == .ready }
        try await phone.end()
    }

    /// The rest of the opening's days goes in front, and no plan names those photographs. The
    /// feed waits for them, so one that was thrown away and forgotten cost the whole chapter.
    func testNothingThatWasInALaneIsForgotten() async throws {
        let isRefused = OSAllocatedUnfairLock(initialState: false)
        let phone = try await waitingPhone(isRefused: isRefused, all: true)
        let model = phone.model
        let plan = Set(await model.chapterPlan(
            limit: DeviceFeedDefaults.chapterFrames,
            framesPerOccasion: OpeningScanPlan.framesAtFirst
        ).frames).union(model.persisted.checkpoint.scoredAssetIDs)
        await until(60, "a first arrangement") { !model.openingPhotographs.isEmpty }
        let isHeld = OSAllocatedUnfairLock(initialState: true)
        model.embeddingLoad = Task {
            while isHeld.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(10)) }
        }
        await until(60, "a further one is made, and the rest of its days is in the lanes") {
            model.rebuildsRunning > 0
                && model.persisted.checkpoint.scoredAssetIDs.contains { !plan.contains($0) }
        }
        XCTAssertEqual(model.phase, .indexing)
        let passes = model.passesEnteredThisProcess
        leave(phone)
        isRefused.withLock { $0 = true }
        await waitToBeRefused()
        try await Task.sleep(for: .milliseconds(300))
        isRefused.withLock { $0 = false }
        comeBack(to: phone)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(model.passesEnteredThisProcess, passes, "the same pass")
        isHeld.withLock { $0 = false }
        let took = await until(60, "a feed") { phone.look(); return model.phase == .ready }
        print("LANES open \(took) s after the return, \(looked(phone)) looked at")
        XCTAssertLessThan(looked(phone), 700, "as many as without leaving, not the chapter")
        try await phone.end()
    }

    /// Too hot to look at another photograph just after the return. The feed opens with what
    /// there is, and what stands in the lanes does not keep the rest from the reader.
    func testAPhoneThatIsTooHotAfterTheReturnGoesOnBehindTheReader() async throws {
        let isRefused = OSAllocatedUnfairLock(initialState: false)
        let phone = try await waitingPhone(isRefused: isRefused, all: true)
        let model = phone.model
        let isHeld = OSAllocatedUnfairLock(initialState: true)
        model.embeddingLoad = Task {
            while isHeld.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(10)) }
        }
        await until(30, "it arranges") { model.rebuildsRunning > 0 }
        leave(phone)
        isRefused.withLock { $0 = true }
        await waitToBeRefused()
        try await Task.sleep(for: .milliseconds(300))
        isRefused.withLock { $0 = false }
        PhoneState.tell(["REPLAY_PACE": "30", "REPLAY_HEAT": "critical"])
        comeBack(to: phone)
        try await Task.sleep(for: .seconds(1))
        isHeld.withLock { $0 = false }
        await until(60, "a feed") { phone.look(); return model.phase == .ready }
        let opened = model.posts.count
        await until(15, "nobody looks at the chapter any more") { !model.isLookingAtChapter }
        await until(20, "and there are more posts") {
            phone.look()
            return model.posts.count > opened
        }
        print("HOT opened with \(opened), then \(model.posts.count)")
        try await phone.end()
    }

    /// Whoever starts over has called the pass off for good.
    func testStartingOverBeginsNothingAgain() async throws {
        let phone = try await waitingPhone(isRefused: .init(initialState: false))
        let model = phone.model
        await model.startOverFromScratch()
        let passes = model.passesEnteredThisProcess
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(model.isIndexing)
        XCTAssertEqual(model.passesEnteredThisProcess, passes)
        XCTAssertEqual(model.phase, .needsPermission)
        try await phone.end()
    }

    /// Away at any moment, for any time: it goes on, no photograph is lost, and what was
    /// waited so far is not waited for again.
    func testWheneverSomebodyComesBackTheWaitGoesOn() async throws {
        let isRefused = OSAllocatedUnfairLock(initialState: false)
        let phone = try await waitingPhone(isRefused: isRefused)
        let model = phone.model
        for milliseconds in [0, 5, 20, 40, 60, 90, 150, 300, 600, 30, 10] where model.phase == .indexing {
            leave(phone)
            let already = refusals.withLock { $0 }
            isRefused.withLock { $0 = true }
            try await Task.sleep(for: .milliseconds(milliseconds))
            // Every other time for as long as it takes to be refused.
            if milliseconds >= 60, PretendPhone.libraryFolder != nil {
                await waitToBeRefused(more: already)
            }
            isRefused.withLock { $0 = false }
            comeBack(to: phone)
            let before = looked(phone)
            let took = await until(20, "after \(milliseconds) ms") {
                looked(phone) > before || model.phase != .indexing
            }
            print("BACK after \(milliseconds) ms: goes on after \(took) s, \(looked(phone)) looked at, "
                + "\(refusals.withLock { $0 }) refused")
            // A busy Mac stands still for seconds. A wait that does not go on stands for ever.
            XCTAssertLessThan(took, 15, "after \(milliseconds) ms")
        }
        PhoneState.tell()
        await until(90, "a feed") { phone.look(); return model.phase == .ready }
        let lost = model.persisted.ioFailureReasons.map { id, reason in
            "\(reason) \(model.assetsByStableID[id]?.mediaType.rawValue ?? "gone") "
                + "\(model.persisted.signals[id] == nil ? "unseen" : "seen")"
        }
        XCTAssertEqual(lost, [])
        try await phone.end()
    }

    func testAWaitThatWasBrokenOffHasNotBeenForNothing() async throws {
        let isRefused = OSAllocatedUnfairLock(initialState: false)
        let phone = try await waitingPhone(isRefused: isRefused)
        let model = phone.model
        try await Task.sleep(for: .seconds(1.5))
        guard model.phase == .indexing else { throw XCTSkip("too quick for this") }
        model.indexTask?.cancel()
        await until(15, "it has ended") { model.waitedForTheFirst > 0 }
        XCTAssertGreaterThan(model.waitedForTheFirst, 1)
        model.beginWait()
        XCTAssertEqual(model.waitedForTheFirst, 0, "and another wait is another one")
        try await phone.end()
    }

    // MARK: The line

    /// The next wait can be the real one, and its line stood nearly full from the first moment.
    func testALineOfAWaitWithoutAFeedIsForgotten() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        // The app that runs the tests may wait for a first feed of its own, with a line that
        // goes to the same place.
        let own = scene.windows.map { (window: $0, root: $0.rootViewController) }
        own.forEach { $0.window.rootViewController = UIViewController() }
        defer { own.forEach { $0.window.rootViewController = $0.root } }
        for end in [AppPhase.emptyLibrary, .permissionDenied] {
            WaitMemory.forget()
            WaitMemory.line = 0.8
            WaitMemory.counted = 40
            let model = AppModel(photoLibrary: PhotoLibraryAdapter())
            model.phase = .indexing
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(
                rootView: OpeningView(opening: Opening()).environment(model)
            )
            window.isHidden = false
            defer { window.isHidden = true; model.passWatchdogTask?.cancel() }
            try await Task.sleep(for: .seconds(0.5))
            XCTAssertEqual(WaitMemory.line, 0.8, "one that was broken off goes on from there")
            model.phase = end
            try await Task.sleep(for: .seconds(0.5))
            XCTAssertEqual(WaitMemory.line, end == .emptyLibrary ? 0 : 0.8)
            XCTAssertEqual(WaitMemory.counted, end == .emptyLibrary ? 0 : 40)
        }
    }

    // MARK: A first feed tells its days

    /// The photographs that were opened to be read.
    private let opened = OSAllocatedUnfairLock(initialState: Set<String>())

    /// One person at noon, and in the evening somewhere else: every day is two posts until they
    /// are told as one. All of it was looked at and none of it was read. The `late` days are
    /// better ones, and cannot be looked at yet.
    private func newPhone(
        days: Int, late: Int = 0, broken: Set<String> = [], hidden: Set<String> = []
    ) throws -> AppModel {
        let noon = Date(timeIntervalSince1970: 1_700_049_600)
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        let opened = opened
        opened.withLock { $0 = [] }
        model.vision = VisionAdapter(reader: WordReader { _, _ in [] }, isInBackground: { false })
        model.picturesToRead = PicturesToRead(
            photograph: { id, _ in
                guard !broken.contains(id) else { return nil }
                opened.withLock { _ = $0.insert(id) }
                return VisionAdapter.blankPicture().map { .init(image: $0, wasFetched: false) }
            },
            film: { _, _ in nil }, copy: { _, _ in VisionAdapter.blankPicture() }
        )
        model.musicLibrary = try MusicLibrary.load()
        var state = PersistedReplayState()
        for at in 0..<2 * (days + late) {
            let day = at / 2, isEvening = at % 2 == 1, id = "\(day)-\(isEvening ? "evening" : "noon")"
            state.assets.append(AssetRecord(
                stableID: id,
                creationDate: noon.addingTimeInterval(Double(day) * 9 * 86_400 + (isEvening ? 25_800 : 0)),
                coordinate: Coordinate(latitude: 10 + Double(day) / 4 + (isEvening ? 0.09 : 0), longitude: 20),
                timeZoneIdentifier: "UTC", pixelWidth: 3_000, pixelHeight: 4_000, hasCameraMetadata: true
            ))
            if day < days {
                state.signals[id] = Self.look(id, at)
                state.checkpoint.scoredAssetIDs.insert(id)
            } else {
                state.ioFailureReasons[id] = AppModel.failedFetchReason
            }
        }
        state.feedState.hiddenAssetIDs = hidden
        model.replacePersistedStateForTesting(state)
        model.shownUnmeasuredAssetIDs = []
        model.phase = .indexing
        model.isSceneActive = true
        addTeardownBlock { @MainActor in
            model.passGeneration &+= 1
            model.indexTask?.cancel()
            model.pendingSaveTask?.cancel()
            model.pendingReaderSave?.cancel()
            model.passWatchdogTask?.cancel()
        }
        return model
    }

    /// Two pictures of a day show the same person, and those of two days do not.
    private static func look(_ id: String, _ at: Int, score: Double = 0.8) -> VisionSignals {
        let turned = at % 2 == 1 ? 2 * asin(0.35) : 0
        return VisionSignals(
            assetID: id, aestheticScore: score,
            faceRects: at % 2 == 0 ? [NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.26)] : [],
            sceneLabels: [SceneLabel("outdoor", confidence: 0.8)],
            featureVector: (0..<128).map { $0 == at - at % 2 ? cos(turned) : $0 == at - at % 2 + 1 ? sin(turned) : 0 }
        )
    }

    /// Every evening is a small picture without a place, and its file says that no camera took
    /// it. Where that is heard before the feed is arranged, nobody reads one of them for
    /// nothing. Where it is heard so many milliseconds after the arrangement has begun, none of
    /// them is among the first posts all the same.
    ///
    /// All of it was looked at before, as when somebody comes back to a wait.
    func testWhoTookTheSmallPicturesIsHeardBesideTheLooking() async throws {
        for late in [nil, 0, 30, 90] as [Int?] {
            let (model, sent) = try phoneWithSentPictures()
            let begun = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
            model.picturesToRead.file = { id, _ in
                while let late, !Task.isCancelled {
                    if let at = begun.withLock({ $0 }), .now >= at + .milliseconds(late) { break }
                    try? await Task.sleep(for: .milliseconds(2))
                }
                return (sent.contains(id) ? false : nil, nil, nil)
            }
            // An arrangement begins when the prints are there.
            model.embeddingLoad = Task { @MainActor in
                for _ in 0..<(late == nil ? 400 : 1) where sent.contains(where: {
                    model.assetsByStableID[$0]?.hasCameraMetadata == nil
                }) { try? await Task.sleep(for: .milliseconds(5)) }
                begun.withLock { $0 = .now }
            }
            _ = await model.makeFirstChapter(passGen: model.passGeneration)
            XCTAssertEqual(model.phase, .ready)
            XCTAssertGreaterThanOrEqual(model.posts.count, 5)
            let told = Set(model.posts.flatMap(\.orderedAssetIDs))
            XCTAssertTrue(sent.isDisjoint(with: told), "\(late ?? -1)")
            if late == nil {
                XCTAssertTrue(opened.withLock { $0 }.isDisjoint(with: sent))
            }
        }
    }

    /// Photos says nothing about the first two files. Nobody waits for them, and when the feed
    /// opens they are called off.
    func testAFileThatSaysNothingHoldsUpNobody() async throws {
        let (model, sent) = try phoneWithSentPictures()
        let asked = OSAllocatedUnfairLock(initialState: (begun: 0, calledOff: 0))
        model.picturesToRead.file = { id, _ in
            let number = asked.withLock { $0.begun += 1; return $0.begun }
            // Whoever reads the first posts asks later, and is answered.
            guard number <= 2 else { return (sent.contains(id) ? false : nil, nil, nil) }
            try? await Task.sleep(for: .seconds(60))
            if Task.isCancelled { asked.withLock { $0.calledOff += 1 } }
            return (nil, nil, nil)
        }
        model.embeddingLoad = Task { @MainActor in
            for _ in 0..<400 where asked.withLock({ $0.begun }) < 2 {
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        let began = ContinuousClock.now
        _ = await model.makeFirstChapter(passGen: model.passGeneration)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertLessThan(ContinuousClock.now - began, .seconds(30))
        XCTAssertTrue(sent.isDisjoint(with: model.posts.flatMap(\.orderedAssetIDs)))
        for _ in 0..<100 where asked.withLock({ $0.calledOff }) < 2 {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(asked.withLock { $0.calledOff }, 2)
    }

    /// Every evening of these twenty days is a small picture without a place, and nobody has
    /// asked its file who took it.
    private func phoneWithSentPictures() throws -> (AppModel, Set<String>) {
        let model = try newPhone(days: 20)
        for at in model.persisted.assets.indices
        where model.persisted.assets[at].stableID.hasSuffix("evening") {
            model.persisted.assets[at].coordinate = nil
            model.persisted.assets[at].pixelWidth = 1_200
            model.persisted.assets[at].pixelHeight = 1_600
            model.persisted.assets[at].hasCameraMetadata = nil
        }
        model.rebuildAssetIndex()
        return (model, Set(model.assetsByStableID.keys.filter { $0.hasSuffix("evening") }))
    }

    /// Each day stands in one post, and so the feed opens when fewer of them are read. The
    /// others keep their places and their pictures when the rest of the library is known.
    func testAFirstFeedOpensOnWholeDaysAndKeepsThem() async throws {
        let model = try newPhone(days: 20, late: 20)
        _ = await model.makeFirstChapter(passGen: model.passGeneration)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.posts.count, 5)
        XCTAssertTrue(
            model.posts.allSatisfy { $0.orderedAssetIDs.count == 2 }, "\(model.posts.map(\.orderedAssetIDs))"
        )
        XCTAssertEqual(
            opened.withLock { $0 }, Set(model.posts.flatMap(\.orderedAssetIDs)),
            "nobody waited for the words of another"
        )
        let promised = Array(model.persisted.feedState.queue.prefix(DeviceFeedDefaults.openingPosts))
        XCTAssertEqual(model.persisted.feedState.streamingReveal?.revealedPostIDs.count, 5)

        // The better days are looked at, and the feed is arranged again.
        for at in 40..<80 {
            let id = model.persisted.assets[at].stableID
            model.persisted.ioFailureReasons[id] = nil
            model.persisted.signals[id] = Self.look(id, at, score: 0.98)
            model.persisted.checkpoint.scoredAssetIDs.insert(id)
        }
        model.beginPassForTesting()
        let made = await model.rebuiltFeed(readingThrough: 7, passGen: model.passGeneration)
        model.apply(try XCTUnwrap(made))
        let queue = model.persisted.feedState.queue
        XCTAssertGreaterThan(queue.count, 30)
        XCTAssertEqual(queue.prefix(8).map(\.id), promised.map(\.id))
        XCTAssertEqual(queue.prefix(8).map(\.orderedAssetIDs), promised.map(\.orderedAssetIDs))
        XCTAssertGreaterThanOrEqual(model.posts.count, 7)
        XCTAssertTrue(model.posts.allSatisfy { model.isCleared($0) })
        XCTAssertEqual(
            model.persisted.feedState.streamingReveal?.revealedPostIDs,
            promised.prefix(model.posts.count).map(\.id), "and they are promised as they are read"
        )
    }

    /// Without Wi-Fi the app finds a hundred pictures on the phone among five thousand. It
    /// opens on them after the best days had their turn, and not when the last one was tried.
    func testAFirstFeedOpensOnTheFewThatAreOnThePhone() async throws {
        let model = try newPhone(days: 50)
        let noon = try XCTUnwrap(model.persisted.assets.first).creationDate
        for at in 1...4_800 {
            model.persisted.assets.append(AssetRecord(
                stableID: "in iCloud \(at)", creationDate: noon.addingTimeInterval(-Double(at) * 36_000),
                timeZoneIdentifier: "UTC", pixelWidth: 3_000, pixelHeight: 4_000, hasCameraMetadata: true
            ))
        }
        model.persisted.assets.sort { $0.creationDate < $1.creationDate }
        model.rebuildAssetIndex()
        model.beginPassForTesting()
        model.waitedForTheFirst = OpeningDoor.standard.patienceWithFew
        _ = await model.makeFirstChapter(passGen: model.passGeneration)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertGreaterThanOrEqual(model.posts.count, 5)
        let tried = model.persisted.checkpoint.scoredAssetIDs.count
        XCTAssertLessThan(tried, 2_000, "the rest is looked at behind the open feed")
        XCTAssertGreaterThanOrEqual(tried, DeviceFeedDefaults.chapterFrames)
    }

    /// One picture of a post nobody had read by then cannot be opened. It is not shown, and the
    /// post stands where it stood.
    func testWhatCannotBeReadLeavesAPostOfTheOpening() async throws {
        let all = try newPhone(days: 20)
        _ = await all.makeFirstChapter(passGen: all.passGeneration)
        let queue = all.persisted.feedState.queue
        let early = try XCTUnwrap(queue[1].orderedAssetIDs.dropFirst().first)
        let late = try XCTUnwrap(queue[5].orderedAssetIDs.dropFirst().first)
        for (broken, place) in [(early, 1), (late, 5)] {
            let model = try newPhone(days: 20, broken: [broken])
            _ = await model.makeFirstChapter(passGen: model.passGeneration)
            XCTAssertGreaterThanOrEqual(model.posts.count, 5, "it opens all the same")
            model.beginPassForTesting()
            let made = await model.rebuiltFeed(readingThrough: 7, passGen: model.passGeneration)
            model.apply(try XCTUnwrap(made))
            XCTAssertGreaterThanOrEqual(model.posts.count, 6)
            XCTAssertFalse(model.posts.contains { $0.orderedAssetIDs.contains(broken) })
            XCTAssertTrue(model.posts.contains { $0.orderedAssetIDs == [queue[place].orderedAssetIDs[0]] })
            XCTAssertTrue(model.posts.allSatisfy { model.isCleared($0) })
        }
    }

    /// Three days, or photographs picked by hand: everything there is to tell is told, and what
    /// was put away stays away.
    func testAVerySmallLibraryOpensOnAllOfIt() async throws {
        for access in [PHAuthorizationStatus.authorized, .limited] {
            for days in 1...3 {
                let model = try newPhone(days: days + 1, hidden: ["0-noon", "0-evening"])
                // With access, only a pass that is under way keeps the photographs of this phone out.
                model.beginPassForTesting()
                model.photoAuthorization = access
                _ = await model.makeFirstChapter(passGen: model.passGeneration)
                XCTAssertEqual(model.phase, .ready)
                let shown = model.posts.flatMap(\.orderedAssetIDs)
                XCTAssertEqual(Set(shown), Set((1...days).flatMap { ["\($0)-noon", "\($0)-evening"] }))
                XCTAssertEqual(shown.count, 2 * days)
                XCTAssertEqual(model.posts.count, days)
            }
        }
    }

    /// A phone that is hot or saves power opens on the same posts.
    func testATiredPhoneOpensOnWholeDaysToo() async throws {
        for state in [["REPLAY_HEAT": "critical"], ["REPLAY_LOW_POWER": "1"]] {
            PhoneState.tell(state)
            let model = try newPhone(days: 20)
            _ = await model.makeFirstChapter(passGen: model.passGeneration)
            XCTAssertEqual(model.phase, .ready, "\(state)")
            XCTAssertEqual(model.posts.count, 5, "\(state)")
            XCTAssertTrue(model.posts.allSatisfy { $0.orderedAssetIDs.count == 2 })
        }
    }

    /// One that looks slowly opens on what its days were cut into. The rest would have to be
    /// read first, and there that takes seconds.
    func testASlowPhoneOpensOnThePiecesOfItsDays() async throws {
        for isSlow in [false, true] {
            let model = try newPhone(days: 20)
            model.openingRules.tellsItsDays = !isSlow
            let queue = await model.runPipeline(asWholeFeed: true).state.queue
            let whole = queue.filter { $0.orderedAssetIDs.count == 2 }.count
            XCTAssertEqual(whole, isSlow ? 0 : DeviceFeedDefaults.openingPosts)
            XCTAssertEqual(queue.count, 40 - whole)
            model.persisted.feedState.queue = queue
            model.openFeed()
            let coming = model.persisted.feedState.streamingReveal?.comingPostIDs
            XCTAssertEqual(coming?.isEmpty, isSlow, "a post told whole that nobody read is kept")
        }
    }

    // MARK: Another year, another feed

    private static func read(_ id: String, at date: Date, look index: Int, isRead: Bool) -> VisionSignals {
        var signals = VisionSignals(
            assetID: id, aestheticScore: 0.8,
            featureVector: (0..<64).map { $0 == index ? 1 : 0 }
        )
        if isRead { signals.textReadLongestSide = 1_024 }
        signals.framing = PhotoFraming()
        signals.sceneLabels = [
            SceneLabel("mountain", confidence: 0.9), SceneLabel("sky", confidence: 0.8),
        ]
        return signals
    }

    /// A photograph every forty days, the latest first.
    private func makeModel(_ count: Int, away: Set<Int> = []) throws -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        model.vision = VisionAdapter(reader: WordReader { _, _ in [] }, isInBackground: { false })
        model.musicLibrary = try MusicLibrary.load()
        var state = PersistedReplayState()
        for index in 0..<count {
            let id = "own-\(index)"
            let date = Date.now.addingTimeInterval(-(500 + 40 * Double(index)) * 86_400)
            state.assets.append(AssetRecord(
                stableID: id, creationDate: date, mediaType: .photo,
                pixelWidth: 3_000, pixelHeight: 4_000, hasCameraMetadata: true
            ))
            state.signals[id] = Self.read(
                id, at: date, look: index % 64, isRead: !away.contains(index)
            )
            state.checkpoint.scoredAssetIDs.insert(id)
        }
        state.checkpoint.copies = Set(away.map { "own-\($0)" })
        state.checkpoint.lastCompletedAt = .now
        model.replacePersistedStateForTesting(state)
        model.shownUnmeasuredAssetIDs = []
        addTeardownBlock { @MainActor in
            model.passGeneration &+= 1
            model.pendingSaveTask?.cancel()
            model.pendingReaderSave?.cancel()
            model.passWatchdogTask?.cancel()
        }
        return model
    }

    /// Slow Wi-Fi. The feed opens on what is on the phone, and the others come in behind.
    private func remake(here: Set<Int>, isInFront: Bool = true) async throws -> (AppModel, Double) {
        DeferredFetchGate.shared.pretended = .init(
            hasUnmeteredNetwork: true, hasExternalPower: false, hasEnoughBattery: true
        )
        let model = try makeModel(16, away: Set(0..<16).subtracting(here))
        model.picturesToRead = PicturesToRead(
            photograph: { id, _ in
                do { try await Task.sleep(for: .seconds(20)) } catch { return nil }
                return VisionAdapter.blankPicture().map { .init(image: $0, wasFetched: true) }
            },
            film: { _, _ in nil }, copy: { _, _ in VisionAdapter.blankPicture() }
        )
        model.phase = .indexing
        model.isSceneActive = isInFront
        let began = ContinuousClock.now
        let isMade = await model.remakeFeed(passGen: model.passGeneration)
        XCTAssertTrue(isMade)
        XCTAssertNotEqual(model.phase, .indexing)
        return (model, (ContinuousClock.now - began) / .seconds(1))
    }

    func testAFeedMadeAnewOpensOnWhatIsOnThePhone() async throws {
        let (model, took) = try await remake(here: Set(stride(from: 1, to: 16, by: 2)))
        XCTAssertLessThan(took, 7, "enough of the first sixteen are here")
        XCTAssertEqual(model.posts.count, DeviceFeedDefaults.openingPosts)
        XCTAssertFalse(model.feedIsWhole, "and the others are read behind them")
        XCTAssertGreaterThan(model.persisted.feedState.queue.count, model.posts.count)
    }

    func testAFeedMadeAnewDoesNotWaitForAllOfICloud() async throws {
        let (model, took) = try await remake(here: [3, 6, 9, 12])
        XCTAssertGreaterThan(took, 7, "there is a moment for them")
        XCTAssertLessThan(took, 14)
        XCTAssertEqual(model.posts.count, 4)
        // Nothing is given up: the others keep their places and are read next.
        XCTAssertGreaterThan(model.persisted.feedState.queue.count, 8)
        XCTAssertFalse(model.feedIsWhole)
    }

    /// Nobody waits at night, so there is time for the best posts wherever they lie.
    func testANightWaitsForICloud() async throws {
        let (model, took) = try await remake(here: [3, 6, 9, 12], isInFront: false)
        XCTAssertGreaterThan(took, 18)
        XCTAssertGreaterThanOrEqual(model.posts.count, DeviceFeedDefaults.openingPosts)
    }

    /// Everything is on the phone and read: the opening is the one there always was.
    func testAFeedMadeAnewOfWhatIsHereKeepsItsOrder() async throws {
        let model = try makeModel(16)
        let isMade = await model.remakeFeed(passGen: model.passGeneration)
        XCTAssertTrue(isMade)
        let queue = model.persisted.feedState.queue
        let other = try makeModel(16)
        let output = await other.rebuiltFeed(
            readingThrough: 8, passGen: other.passGeneration,
            placing: { other.inVisitOrder($0, lastVisitAt: other.lastActiveAt) }
        )
        XCTAssertGreaterThan(queue.count, 8)
        XCTAssertEqual(
            queue.map(\.orderedAssetIDs), output?.state.queue.map(\.orderedAssetIDs)
        )
    }

    /// The app was closed at the second post and is open again when the year is chosen.
    func testAnotherYearOpensAtTheFirstPostOfItsFeed() throws {
        let model = try makeModel(12)
        model.persisted.checkpoint.lastCompletedAt = nil
        var reveal = StreamingRevealState()
        reveal.isOpen = true
        model.persisted.feedState.streamingReveal = reveal
        model.persisted.feedState.rulesEpoch = PipelineRules.epoch
        model.persisted.feedState.queue = (0..<6).map { index in
            PostSpec(
                id: "post-\(index)", archetype: .heroShot, orderedAssetIDs: ["own-\(index)"],
                cropRects: [:], headline: "", subhead: "", trackID: "track", seed: 1,
                provenance: PostProvenance(
                    lens: .hero, clusterID: "\(index)", candidateID: "\(index)"
                ),
                cohesionScore: 1
            )
        }
        model.phase = .ready
        model.launchResumePostID = "post-1"
        model.launchLastActiveAt = .now
        UserDefaults.standard.set("post-1", forKey: AppModel.resumePostIDDefaultsKey)
        let ids = ["post-0", "post-1", "post-2"]
        XCTAssertEqual(model.launchOpening(in: ids).postID, "post-1")
        let year = try XCTUnwrap(model.yearsToBeginWith.first)
        model.begin(with: year)
        model.passLaunchInFlight = nil
        model.indexTask?.cancel()
        XCTAssertNil(model.launchOpening(in: ids).postID)
        XCTAssertNil(UserDefaults.standard.string(forKey: AppModel.resumePostIDDefaultsKey))
    }

    /// Nine hundred photographs before the year are looked at, and twenty since then. The
    /// line stood at its end with the first one, and the choice was made out of twenty.
    func testPhotographsBeforeTheYearAreNoWorkDone() async throws {
        let model = try makeModel(40)
        for index in 40..<940 {
            let id = "old-\(index)"
            model.persisted.assets.append(AssetRecord(
                stableID: id, creationDate: Date(timeIntervalSince1970: 1_000_000_000),
                mediaType: .photo, pixelWidth: 3_000, pixelHeight: 4_000
            ))
            model.persisted.signals[id] = VisionSignals(
                assetID: id, aestheticScore: 0.5, featureVector: [1]
            )
            model.persisted.checkpoint.scoredAssetIDs.insert(id)
        }
        // Twenty more are still to be looked at.
        for index in 0..<20 {
            model.persisted.signals["own-\(index)"] = nil
            model.persisted.checkpoint.scoredAssetIDs.remove("own-\(index)")
        }
        model.persisted.checkpoint.lastCompletedAt = nil
        model.persisted.feedState.excludedDateRanges = [
            AppModel.everything(before: Date(timeIntervalSince1970: 1_100_000_000)),
        ]
        model.rebuildAssetIndex()
        model.phase = .indexing
        PhoneState.tell(["REPLAY_PACE": "8"])
        let making = Task { await model.makeFirstChapter(passGen: model.passGeneration) }
        await until(10, "the line moves") { model.indexingProgress != nil }
        XCTAssertLessThan(model.indexingProgress ?? 1, 0.9)
        XCTAssertLessThanOrEqual(model.offeredAndLookedAt, 40)
        making.cancel()
        _ = await making.value
    }
}
#endif
