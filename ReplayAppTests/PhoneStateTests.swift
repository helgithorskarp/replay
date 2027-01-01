#if DEBUG
import os
import ReplayCore
import SwiftUI
import XCTest
@testable import Replay

/// The app on a phone that is hot, saves power, is full or has no Wi-Fi. The words are those
/// of the environment (`PhoneState`), and most of them change while the app is at work.
@MainActor
final class PhoneStateTests: XCTestCase {
    override func setUp() async throws { try await tearDown() }

    override func tearDown() async throws {
        PhoneState.tell()
        DeferredFetchGate.shared.pretended = nil
        PretendPhone.removeLibraryFile()
    }

    /// Photographs of the fullest days. A few days make a few posts: with eight of them a
    /// phone that has to stand still opens the feed instead (`OpeningDoor.stands`).
    private func phone(with count: Int) async throws -> PretendPhone {
        let records = await PhotoLibraryAdapter().fetchMetadata()
            .filter { $0.mediaType == .photo && !$0.isScreenshot }
        try XCTSkipIf(records.count < count, "only over a folder of photographs")
        let days = Dictionary(grouping: records) {
            Calendar.current.startOfDay(for: $0.creationDate)
        }.sorted { ($0.value.count, $0.key) > ($1.value.count, $1.key) }
        let phone = try PretendPhone()
        phone.readsNothing = true
        phone.inLibrary = Set(
            days.flatMap { $0.value.sorted { $0.stableID < $1.stableID } }
                .prefix(count).map(\.stableID)
        )
        phone.writeLibrary()
        return phone
    }

    private func looked(_ phone: PretendPhone) -> Int {
        phone.model.persisted.checkpoint.scoredAssetIDs.count
    }

    private func wait(
        _ seconds: Double, for what: String, line: UInt = #line, until isTrue: () -> Bool
    ) async {
        let end = ContinuousClock.now + .seconds(seconds)
        while !isTrue(), ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(isTrue(), what, line: line)
    }

    /// Photographs looked at in a second.
    private func pace(of phone: PretendPhone, over seconds: Double) async -> Double {
        // What was given to a lane before is still on its way.
        try? await Task.sleep(for: .seconds(1.2))
        let before = looked(phone), began = ContinuousClock.now
        try? await Task.sleep(for: .seconds(seconds))
        return Double(looked(phone) - before) / ((ContinuousClock.now - began) / .seconds(1))
    }

    // MARK: The wait

    func testTheWaitOnAPhoneThatGetsHotStandsStillAndGoesOn() async throws {
        let phone = try await phone(with: 90)
        PhoneState.tell(["REPLAY_PACE": "8", "REPLAY_HEAT": "nominal"])
        await phone.open()
        let model = phone.model
        await wait(30, for: "it looks at photographs") { looked(phone) > 0 }
        let cool = await pace(of: phone, over: 2.5)
        XCTAssertGreaterThan(cool, 5, "four lanes")
        XCTAssertLessThan(cool, 9.5, "and no more than the pace")
        XCTAssertEqual(model.waitLine, .reading)

        PhoneState.tell(["REPLAY_PACE": "8", "REPLAY_HEAT": "serious"])
        let hot = await pace(of: phone, over: 3)
        XCTAssertGreaterThan(hot, 2, "somebody waits, so it goes on")
        XCTAssertLessThan(hot, 5, "with two lanes")
        XCTAssertEqual(model.phase, .indexing)
        XCTAssertEqual(model.waitLine, .warm)

        // By itself, five seconds from now, it is cooler.
        PhoneState.tell(["REPLAY_PACE": "8", "REPLAY_HEAT": "critical,5:fair"])
        await wait(2, for: "it stands still") { model.isCoolingDown }
        let still = looked(phone)
        try await Task.sleep(for: .seconds(2.2))
        XCTAssertEqual(looked(phone), still)
        XCTAssertEqual(model.waitLine, .warm)
        XCTAssertEqual(model.waitLine.text, "Your phone is warm, so this is taking a little longer.")
        await wait(11, for: "and goes on") { looked(phone) > still }
        XCTAssertFalse(model.isCoolingDown)
        XCTAssertNotEqual(model.waitLine, .warm)
        PhoneState.tell()
        let isResting = await phone.rest(within: 60)
        XCTAssertTrue(isResting)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(looked(phone), 90)
        try await phone.end()
    }

    /// How quick it is it knows from its own looks, before it arranges anything.
    func testAPhoneThatLooksSlowlyIsKnownInTime() async throws {
        for pace in [8.0, 40] {
            let phone = try await phone(with: 60)
            PhoneState.tell(["REPLAY_PACE": "\(pace)", "REPLAY_HEAT": "nominal"])
            await phone.open()
            let isResting = await phone.rest(within: 60)
            XCTAssertTrue(isResting)
            XCTAssertEqual(looked(phone), 60)
            XCTAssertEqual(phone.model.openingRules.tellsItsDays, pace > 13)
            try await phone.end()
        }
    }

    /// It has enough to open a feed with, and nobody knows how long it stays hot.
    func testAPhoneTooHotToGoOnOpensWithWhatItHas() async throws {
        let phone = try await phone(with: 700)
        PhoneState.tell(["REPLAY_PACE": "40", "REPLAY_HEAT": "nominal,7:critical"])
        await phone.open()
        await wait(60, for: "a feed") { phone.look(); return phone.model.phase == .ready }
        XCTAssertLessThan(looked(phone), 700)
        XCTAssertGreaterThanOrEqual(phone.posts.count, 3)
        // Those that were in a lane when the feed opened are still written down.
        try await Task.sleep(for: .seconds(1.5))
        await wait(10, for: "it stands still behind the feed") { phone.model.isCoolingDown }
        let still = looked(phone)
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(looked(phone), still)
        // Behind the last post it says so, and promises no posts meanwhile.
        let lastPage = { phone.model.whileTheRestIsLookedAt(isStandingStill: phone.model.isCoolingDown) }
        XCTAssertTrue(lastPage().hasSuffix(
            "Your phone is too warm right now. Manstu goes on by itself when it has cooled."
        ), lastPage())
        PhoneState.tell(["REPLAY_PACE": "40", "REPLAY_HEAT": "fair"])
        await wait(12, for: "and goes on") { looked(phone) > still }
        XCTAssertTrue(lastPage().hasSuffix("New posts appear here by themselves."), lastPage())
        let whilePhotosIsSilent = phone.model.whileTheRestIsLookedAt(
            isStandingStill: false, photosIsBusy: true
        )
        XCTAssertTrue(whilePhotosIsSilent.hasSuffix(
            "Photos is busy, so this is taking a little longer."
        ), whilePhotosIsSilent)
        try await phone.end()
    }

    /// Five photographs looked at in a second, and one read in five seconds. The feed
    /// opens on the first posts of its opening, and the others are read behind them.
    func testASlowReaderKeepsNobodyWaitingForTheWholeOpening() async throws {
        try await openOverASlowReader(papers: 0)
    }

    /// Somebody's papers are among the first of them. The posts behind those count.
    func testPapersAmongTheFirstDoNotMakeASlowReaderLonger() async throws {
        try await openOverASlowReader(papers: 4)
    }

    /// - Parameter papers: so many of the first questions once only words are missing.
    private func openOverASlowReader(papers: Int) async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["REPLAY_SLOW_READER"] != nil, "takes minutes"
        )
        let phone = try await phone(with: 700)
        PhoneState.tell(["REPLAY_PACE": "5"])
        await phone.open()
        let model = phone.model
        // One picture at a time, first come, first served, and each is asked about twice.
        let line = OSAllocatedUnfairLock(initialState: [UUID]())
        let patience = WordReader.Patience(afterwards: .seconds(60))
        let asked = OSAllocatedUnfairLock(initialState: 0)
        model.vision = VisionAdapter(reader: WordReader(patience: patience) { [weak model] _, _ in
            let turn = UUID()
            line.withLock { $0.append(turn) }
            defer { line.withLock { $0.removeAll { $0 == turn } } }
            while line.withLock({ $0.first != turn }) { try await Task.sleep(for: .milliseconds(20)) }
            try await Task.sleep(for: .seconds(2.4))
            guard await model?.waitIsFinishing == true, asked.withLock({ $0 += 1; return $0 <= papers })
            else { return [] }
            return [RecognizedTextLine(
                text: "P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<", confidence: 0.9
            )]
        })
        let began = ContinuousClock.now
        await wait(200, for: "a feed") { model.phase == .ready }
        let took = (ContinuousClock.now - began) / .seconds(1)
        let first = model.posts.map(\.id), queue = model.persisted.feedState.queue.map(\.id)
        print("SLOW READER, \(papers) papers: opened after \(took) s on \(first.count) posts of \(queue.count)")
        // The clock ends it at 90 seconds. Behind papers other posts move up, and the first
        // three of those are read as well. The whole opening takes two and a half minutes.
        XCTAssertLessThan(took, papers == 0 ? 100 : 155)
        XCTAssertTrue((3..<DeviceFeedDefaults.openingPosts).contains(first.count))
        XCTAssertEqual(first, Array(queue.prefix(first.count)))
        phone.look()
        await wait(60, for: "the others are read behind it") { model.posts.count > first.count }
        XCTAssertEqual(Array(model.posts.map(\.id).prefix(first.count)), first)
        PhoneState.tell()
        try await phone.end()
    }

    /// The same work with the screen on for twice as long would save nothing.
    func testAPhoneThatSavesPowerUsesEveryLaneWhileSomebodyWaits() async throws {
        let phone = try await phone(with: 60)
        PhoneState.tell(["REPLAY_PACE": "8", "REPLAY_LOW_POWER": "1"])
        await phone.open()
        let model = phone.model
        await wait(30, for: "it looks at photographs") { looked(phone) > 0 }
        let saving = await pace(of: phone, over: 2.5)
        XCTAssertGreaterThan(saving, 5)
        XCTAssertEqual(model.waitLine, .reading)
        PhoneState.tell(["REPLAY_LOW_POWER": "1"])
        let isResting = await phone.rest(within: 60)
        XCTAssertTrue(isResting)
        // Behind the feed nobody waits for it.
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.scoringWidth, 1)
        PhoneState.tell(["REPLAY_HEAT": "serious"])
        XCTAssertEqual(model.scoringWidth, 1)
        PhoneState.tell(["REPLAY_HEAT": "fair", "REPLAY_LOW_POWER": "0"])
        XCTAssertEqual(model.scoringWidth, DeviceFeedDefaults.visionScoringWidthSettled)
        try await phone.end()
    }

    // MARK: Behind the reader

    /// All lanes read a library nobody knows yet, while the page rests. A finger on it, a phone
    /// that is no longer cool and a feed that is finished leave two.
    func testAllLanesReadANewLibraryWhileThePageRests() {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        PhoneState.tell(["REPLAY_HEAT": "nominal", "REPLAY_LOW_POWER": "0"])
        model.phase = .ready
        XCTAssertEqual(model.scoringWidth, DeviceFeedDefaults.visionScoringWidth)
        var isMoving = true
        model.movesAPage[.feed] = { isMoving }
        model.movesAPage[.loved] = { false }
        XCTAssertEqual(model.scoringWidth, DeviceFeedDefaults.visionScoringWidthSettled)
        isMoving = false
        XCTAssertEqual(model.scoringWidth, DeviceFeedDefaults.visionScoringWidth)
        PhoneState.tell(["REPLAY_HEAT": "fair", "REPLAY_LOW_POWER": "0"])
        XCTAssertEqual(model.scoringWidth, DeviceFeedDefaults.visionScoringWidthSettled)
        PhoneState.tell(["REPLAY_HEAT": "nominal", "REPLAY_LOW_POWER": "0"])
        model.persisted.checkpoint.lastCompletedAt = .now
        XCTAssertEqual(model.scoringWidth, DeviceFeedDefaults.visionScoringWidthSettled)
    }

    /// One that nobody can get is as good as known: its day is told without it, and the feed is
    /// not arranged again and again because of it.
    func testAPhotographNobodyCanGetHoldsNoDayBack() async throws {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        model.musicLibrary = try MusicLibrary.load()
        var state = PersistedReplayState()
        // Two days of six. The last of the first is in iCloud, and at the last of the second
        // nobody has looked yet.
        let noon = Calendar.current.startOfDay(for: .now).addingTimeInterval(-500 * 86_400 + 43_200)
        state.assets = (0..<12).map {
            AssetRecord(
                stableID: "\($0)", creationDate: noon
                    .addingTimeInterval(Double($0 / 6) * 9 * 86_400 + Double($0 % 6) * 1_200),
                pixelWidth: 3_000, pixelHeight: 4_000, hasCameraMetadata: true
            )
        }
        for at in 0..<12 where at % 6 < 5 {
            var signals = VisionSignals(
                assetID: "\(at)", aestheticScore: 0.7 + Double(at % 6) / 20,
                faceRects: [NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.26)],
                sceneLabels: [SceneLabel("people", confidence: 0.8)],
                featureVector: (0..<96).map { $0 == at ? 1 : 0 }
            )
            (signals.textReadLongestSide, signals.framing) = (1_024, PhotoFraming())
            state.signals["\(at)"] = signals
        }
        state.checkpoint.scoredAssetIDs = Set((0..<11).map(String.init))
        state.ioFailureReasons["5"] = "could-not-be-looked-at"
        model.replacePersistedStateForTesting(state)
        let plan = StoryPlan(assets: state.assets, trips: [], deviceTimeZone: .current)
        let made = await model.rebuiltFeed(
            readingThrough: 8, storyByStory: plan, passGen: model.passGeneration
        )
        let queue = try XCTUnwrap(made).state.queue
        XCTAssertEqual(Set(queue.flatMap(\.orderedAssetIDs)), ["0", "1", "2", "3", "4"])

        func post(_ ids: String...) -> PostSpec {
            PostSpec(
                id: ids[0], archetype: .photoDump, orderedAssetIDs: ids, cropRects: [:], headline: "",
                subhead: "", trackID: "track", seed: 1,
                provenance: PostProvenance(lens: .day, clusterID: ids[0], candidateID: ids[0]), cohesionScore: 1
            )
        }
        let others = (0..<30).map { post("other-\($0)") }, known = state.checkpoint.scoredAssetIDs
        let scan = AppModel.BehindTheReader(plan: plan, knownAtRebuild: known)
        scan.looked = PassRerunSchedule.worthAnother
        XCTAssertFalse(scan.wantsARebuild(ahead: ([post("0", "1"), post("6", "7")] + others)[...], known: known))
        XCTAssertTrue(scan.wantsARebuild(ahead: ([post("6", "7")] + others)[...], known: known.union(["11"])))
        XCTAssertFalse(scan.wantsARebuild(ahead: ([post("0", "1")] + others)[...], known: known.union(["11"])))
        XCTAssertTrue(scan.wantsARebuild(ahead: others[..<4], known: known), "it runs out")
    }

    // MARK: The end of what is ready

    /// "New posts appear here by themselves", and a phone that locks itself ends the work. One
    /// that is too hot to look at anything goes dark, or it would never cool.
    func testThePhoneStaysAwakeBehindTheLastPostWhileItLooks() async throws {
        let phone = try await phone(with: 700)
        PhoneState.tell(["REPLAY_PACE": "40", "REPLAY_HEAT": "nominal,7:critical"])
        await phone.open()
        let model = phone.model
        await wait(60, for: "a feed") { phone.look(); return model.phase == .ready }
        XCTAssertTrue(model.isIndexing)
        XCTAssertFalse(model.needsScreen, "somebody reads")
        phone.swipe(by: 1_000)
        XCTAssertTrue(phone.isAtTheEnd)
        // The heat holds the pass where it is for the rest of this test.
        await wait(20, for: "it stands still") { model.isCoolingDown }
        XCTAssertTrue(model.isIndexing)
        XCTAssertFalse(model.needsScreen, "it cools")
        model.isCoolingDown = false
        XCTAssertTrue(model.needsScreen)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: LoadingMorePageView().environment(model)
        )
        window.isHidden = false
        defer { window.isHidden = true }
        let screen = UIApplication.shared
        // It is hot all the while, and the pass says so again at any of its steps.
        func holds(_ what: String) async {
            await wait(5, for: what) {
                model.isCoolingDown = false
                return screen.isIdleTimerDisabled
            }
        }
        await holds("the page holds the screen")
        model.setSceneActive(false)
        XCTAssertFalse(model.needsScreen, "nobody is there")
        await wait(5, for: "and lets go of it") { !screen.isIdleTimerDisabled }
        model.setSceneActive(true)
        await holds("and takes it again")
        model.isCoolingDown = true
        await wait(5, for: "a hot phone goes dark") { !screen.isIdleTimerDisabled }
        await holds("and stays awake once it looks again")

        // Another page, and the page goes.
        phone.swipe(by: -1)
        XCTAssertFalse(model.needsScreen)
        phone.swipe(by: 1_000)
        model.isCoolingDown = false
        XCTAssertTrue(model.needsScreen)
        window.rootViewController = UIViewController()
        await wait(5, for: "without the page nothing holds it") { !screen.isIdleTimerDisabled }

        PhoneState.tell()
        let isResting = await phone.rest(within: 60)
        XCTAssertTrue(isResting)
        phone.swipe(by: 1_000)
        XCTAssertFalse(model.needsScreen, "everything was looked at")
        try await phone.end()
    }

    // MARK: iCloud

    func testNothingComesOutOfICloudWhileThePhoneCannotSpareItAndThenItDoes() async throws {
        let phone = try await phone(with: 30)
        let good = ["REPLAY_NETWORK": "wifi", "REPLAY_POWER": "battery"]
        PhoneState.tell(good)
        await phone.open()
        let isResting = await phone.rest(within: 60)
        XCTAssertTrue(isResting)
        let model = phone.model
        for (state, course) in [
            ("REPLAY_HEAT", "serious,3:fair"), ("REPLAY_LOW_POWER", "1,3:0"),
            ("REPLAY_NETWORK", "mobile,3:wifi"), ("REPLAY_NETWORK", "none,3:wifi"),
            ("REPLAY_POWER", "low,3:charging"),
        ] {
            let shown = Set(model.persisted.feedState.queue.flatMap(\.orderedAssetIDs))
            let away = try XCTUnwrap(phone.inLibrary.subtracting(shown).min() ?? shown.min())
            PhoneState.tell(good.merging([state: course]) { $1 })
            model.persisted.signals[away] = nil
            model.persisted.ioFailureReasons[away] = AppModel.deferredFetchReason
            XCTAssertEqual(model.deferredAssetCount, 1)
            model.fetchWhatWaits()
            try await Task.sleep(for: .seconds(2))
            XCTAssertNil(model.passLaunchInFlight, "\(state)=\(course)")
            XCTAssertFalse(model.isIndexing, "\(state)=\(course)")
            XCTAssertEqual(model.deferredAssetCount, 1, "\(state)=\(course)")
            // Nobody touches anything.
            await wait(20, for: "\(state)=\(course): it comes by itself") {
                model.deferredAssetCount == 0 && model.persisted.signals[away] != nil
            }
            let isResting = await phone.rest(within: 60)
            XCTAssertTrue(isResting)
        }
        try await phone.end()
    }

    // MARK: The earth

    /// The earth of a page, and the window it is in.
    private func earth() throws -> (GlobeModel, UIWindow) {
        let globe = GlobeModel()
        globe.show(LibrarySurvey(records: (0..<20).map {
            AssetRecord(
                stableID: "\($0)", creationDate: .now.addingTimeInterval(Double($0) * 86_400),
                coordinate: Coordinate(latitude: 40, longitude: -38), mediaType: .photo
            )
        }))
        globe.faceTheLights()
        globe.globeAlpha = 1
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: GlobeStage(model: globe, shown: true, resting: false, still: false)
        )
        window.isHidden = false
        return (globe, window)
    }

    /// Whoever waits for a hot phone to cool down does not have it draw an earth meanwhile.
    func testTheEarthStandsStillWhileThePhoneIsHot() async throws {
        PhoneState.tell(["REPLAY_LOW_POWER": "0", "REPLAY_HEAT": "fair"])
        let (globe, window) = try earth()
        defer { window.isHidden = true }
        await wait(20, for: "it is drawn and moves") { globe.spinLongitude != 0 && !globe.still }
        for heat in ["serious", "critical"] {
            PhoneState.tell(["REPLAY_LOW_POWER": "0", "REPLAY_HEAT": heat])
            await wait(4, for: "it is \(heat)") { globe.still }
            try await Task.sleep(for: .seconds(0.3))
            let before = globe.spinLongitude
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(globe.spinLongitude, before)
            PhoneState.tell(["REPLAY_LOW_POWER": "0", "REPLAY_HEAT": "fair"])
            await wait(4, for: "it has cooled down") { !globe.still && globe.spinLongitude != before }
        }
    }

    /// Settings lies over the last page, and whoever reads there does not see the earth.
    func testTheEarthRestsUnderASheet() async throws {
        PhoneState.tell(["REPLAY_LOW_POWER": "0", "REPLAY_HEAT": "nominal"])
        let (globe, window) = try earth()
        defer { window.isHidden = true }
        await wait(20, for: "it is drawn and moves") { globe.spinLongitude != 0 }
        let page = try XCTUnwrap(window.rootViewController)
        let sheet = UIHostingController(rootView: Text(verbatim: "Settings"))
        page.present(sheet, animated: false)
        await wait(4, for: "it lies over the page") { sheet.view.window != nil }
        try await Task.sleep(for: .seconds(0.5))
        let before = globe.spinLongitude
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(globe.spinLongitude, before)
        page.dismiss(animated: false)
        await wait(4, for: "it goes on") { globe.spinLongitude != before }
    }

    func testTheEarthMovesByItselfOnlyWhileNobodySavesPower() async throws {
        let globe = GlobeModel()
        globe.show(LibrarySurvey(records: (0..<20).map {
            AssetRecord(
                stableID: "\($0)", creationDate: .now.addingTimeInterval(Double($0) * 86_400),
                coordinate: Coordinate(latitude: 40, longitude: -38), mediaType: .photo
            )
        }))
        globe.faceTheLights()
        globe.globeAlpha = 1
        PhoneState.tell(["REPLAY_LOW_POWER": "0"])
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: GlobeStage(model: globe, shown: true, resting: false, still: false)
        )
        window.isHidden = false
        defer { window.isHidden = true }
        func turned(in seconds: Double) async -> Double {
            let before = globe.spinLongitude
            try? await Task.sleep(for: .seconds(seconds))
            return abs(globe.spinLongitude - before)
        }
        await wait(20, for: "it is drawn and moves") { globe.spinLongitude != 0 && !globe.still }
        let moving = await turned(in: 2)
        XCTAssertGreaterThan(moving, 0.5)

        // Nothing is asked again before the phone says that it has changed.
        PhoneState.tell(["REPLAY_LOW_POWER": "0,1:1,6:0"])
        await wait(4, for: "it saves power") { globe.still }
        try await Task.sleep(for: .seconds(0.3))
        let saving = await turned(in: 2)
        XCTAssertEqual(saving, 0)
        await wait(6, for: "it does not any more") { !globe.still }
        let again = await turned(in: 2)
        XCTAssertGreaterThan(again, 0.5)
    }

    /// Fewer flights: a photograph stands 3.6 seconds instead of 2.2.
    func testAPhotographStandsLongerOnAPhoneThatIsHotOrSavesPower() async throws {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        for id in 0..<12 {
            state.assets.append(AssetRecord(
                stableID: "\(id)", creationDate: .now.addingTimeInterval(Double(id) * 86_400),
                coordinate: Coordinate(latitude: 40, longitude: -38), mediaType: .photo
            ))
            var signals = VisionSignals(
                assetID: "\(id)", aestheticScore: 0.5,
                sceneLabels: [SceneLabel("beach", confidence: 0.9)]
            )
            signals.textReadLongestSide = 1_024
            signals.framing = PhotoFraming()
            state.signals["\(id)"] = signals
        }
        model.replacePersistedStateForTesting(state)
        model.phase = .indexing
        model.waitStories = state.assets.map {
            PostSpec(
                id: "post-\($0.stableID)", archetype: .montage, orderedAssetIDs: [$0.stableID],
                cropRects: [:], headline: "Northport", subhead: "A day", trackID: "track", seed: 1,
                provenance: PostProvenance(lens: .outing, clusterID: "c", candidateID: "c"),
                cohesionScore: 1
            )
        }
        for record in state.assets { model.photographWasDrawn(record.stableID) }
        let opening = Opening()
        opening.start(for: model, calm: false)
        defer {
            model.phase = .ready
            opening.stop()
        }
        /// How long the next photograph is open.
        func stand() async -> Double {
            await wait(20, for: "none is open") { !opening.shown.contains(where: \.isOpen) }
            await wait(20, for: "one opens") { opening.shown.contains(where: \.isOpen) }
            let opened = ContinuousClock.now
            await wait(10, for: "and closes") { !opening.shown.contains(where: \.isOpen) }
            return (ContinuousClock.now - opened) / .seconds(1) - IrisMove.opening
        }
        for (words, seconds) in [
            (["REPLAY_HEAT": "nominal"], 2.2), (["REPLAY_HEAT": "serious"], 3.6),
            (["REPLAY_LOW_POWER": "1", "REPLAY_HEAT": "nominal"], 3.6),
        ] {
            PhoneState.tell(words)
            let stood = await stand()
            XCTAssertEqual(stood, seconds, accuracy: 0.6, "\(words)")
        }
    }

    // MARK: No room

    func testAPhoneIsFullAndThenHasRoomAgain() async throws {
        let phone = try await phone(with: 20)
        await phone.open()
        let isResting = await phone.rest(within: 60)
        XCTAssertTrue(isResting)
        let model = phone.model, here = phone.folder.appending(path: "anything")
        PhoneState.tell(["REPLAY_DISK_FULL": "1,2:0"])
        model.indexNeedsSaving = true
        await model.checkpointNow()
        XCTAssertTrue(model.storageIsFull)
        XCTAssertThrowsError(try requireRoomForTheReader(besides: 1, at: here)) {
            XCTAssertTrue(AppModel.isOutOfRoom($0))
        }
        try await Task.sleep(for: .seconds(2.1))
        await model.checkpointNow()
        XCTAssertFalse(model.storageIsFull)
        XCTAssertNoThrow(try requireRoomForTheReader(besides: 1, at: here))
        // A pass was stopped because its journal had no room. That the index still fits is
        // no reason to begin it again: it would be stopped at the same place.
        PhoneState.tell(["REPLAY_DISK_FULL": "nearly"])
        model.storageIsFull = true
        model.indexNeedsSaving = true
        await model.checkpointNow()
        XCTAssertFalse(model.indexNeedsSaving)
        XCTAssertTrue(model.storageIsFull)
        PhoneState.tell(["REPLAY_DISK_FULL": "0"])
        await model.checkpointNow()
        XCTAssertFalse(model.storageIsFull)
        try await phone.end()
    }

    // MARK: The words

    /// The simulator's library goes by the same words, unless its script overrules them.
    func testTheNetworkIsLeftToTheSimulatorsLibrary() {
        let gate = DeferredFetchGate.shared
        gate.pretended = .init(hasUnmeteredNetwork: false, hasExternalPower: false)
        PhoneState.tell(["REPLAY_NETWORK": "wifi", "REPLAY_HEAT": "serious"])
        XCTAssertFalse(gate.lastKnownReading.hasUnmeteredNetwork)
        XCTAssertTrue(gate.lastKnownReading.isHot, "what it does not know comes from here")
        PhoneState.tell(["REPLAY_NETWORK": "wifi,900:none"])
        XCTAssertFalse(gate.lastKnownReading.hasUnmeteredNetwork, "also when it changes")
        PhoneState.tell()
        XCTAssertEqual(
            gate.lastKnownReading, .init(hasUnmeteredNetwork: false, hasExternalPower: false)
        )
    }

    /// Without this a page that is stuck without a network would look fine. Wants photographs
    /// that are in iCloud: `REPLAY_KIND=icloud`.
    func testICloudAnswersOnlyWhileThereIsANetwork() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["REPLAY_KIND"] == "icloud",
            "only over photographs that are in iCloud"
        )
        let library = PhotoLibraryAdapter()
        func comes(_ record: AssetRecord) async -> Bool {
            await library.readablePicture(
                assetID: record.stableID, longestSide: 512, allowNetwork: true
            ) != nil
        }
        let away = await library.fetchMetadata().filter { $0.mediaType == .photo }
        try XCTSkipIf(away.count < 4, "only over a folder of photographs")
        PhoneState.tell(["REPLAY_NETWORK": "none,2:wifi"])
        let offline = await comes(away[0])
        XCTAssertFalse(offline)
        try await Task.sleep(for: .seconds(2.1))
        let online = await comes(away[0])
        XCTAssertTrue(online)
        // What has come stays, so each is asked for once.
        PhoneState.tell(["REPLAY_NETWORK": "2:none"])
        let before = await comes(away[1])
        XCTAssertTrue(before, "nothing is said of the first two seconds")
        try await Task.sleep(for: .seconds(2.1))
        let after = await comes(away[2])
        XCTAssertFalse(after)
        PhoneState.tell(["REPLAY_NETWORK": "mobile"])
        let mobile = await comes(away[3])
        XCTAssertTrue(mobile, "somebody who turns to the page gets it")
    }

    func testWhatNobodyIsToldIsThePhonesOwn() {
        PhoneState.tell(["REPLAY_HEAT": "lukewarm"])
        XCTAssertEqual(PhoneState.heat, ProcessInfo.processInfo.thermalState)
        PhoneState.tell(["REPLAY_HEAT": "900:critical"])
        XCTAssertEqual(PhoneState.heat, ProcessInfo.processInfo.thermalState, "not yet")
        PhoneState.tell()
        XCTAssertEqual(PhoneState.isSavingPower, ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
}
#endif
