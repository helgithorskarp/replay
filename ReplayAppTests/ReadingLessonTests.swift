import ReplayCore
import XCTest
@testable import Replay

final class ReadingLessonTests: XCTestCase {
    func testAPictureThatNamesNoCameraIsJudgedBeforeItIsShown() {
        typealias Lesson = AppModel.Lesson
        for round in 0..<4 {
            XCTAssertTrue(Lesson.refused.isWorthArranging(inRound: round))
            XCTAssertTrue(Lesson.doubted.isWorthArranging(inRound: round))
            XCTAssertFalse(Lesson.nothing.isWorthArranging(inRound: round))
        }
        XCTAssertTrue(Lesson.learned.isWorthArranging(inRound: 0))
        XCTAssertFalse(Lesson.learned.isWorthArranging(inRound: 1))
        XCTAssertEqual(max(Lesson.doubted, .learned), .doubted)
    }

    /// The words and the origin of a photograph arrive together, and either
    /// one can keep it out.
    @MainActor
    func testAPageReplayMadeIsNotCleared() {
        let model = makeModel(["photograph", "page", "late"], madeByReplay: ["page"])
        model.stagedOrigins["late"] = .madeByReplay

        XCTAssertTrue(model.isCleared(post(of: "photograph")))
        XCTAssertFalse(model.isCleared(post(of: "page")))
        XCTAssertFalse(model.isCleared(post(of: "late")))
    }

    /// A sunrise that says good morning may be one that went round. The next arrangement
    /// has to hear it before anybody sees the picture. The weather that an app stamps on
    /// somebody's own picture holds nothing up.
    @MainActor
    func testASentenceOnAPictureWithoutACameraIsHeardFirst() async {
        let model = makeModel(["greeting", "weather", "signed"])
        model.assetsByStableID["greeting"]?.hasCameraMetadata = false
        model.assetsByStableID["weather"]?.hasCameraMetadata = false
        model.assetsByStableID["signed"]?.hasCameraMetadata = true
        func read(_ id: String, _ words: String...) async -> AppModel.Lesson {
            var headers: [String: Bool] = [:]
            return await model.keep(AppModel.ReadPhotograph(
                assetID: id,
                asked: .init(
                    words: true, rest: false, framing: false, still: nil, labels: [],
                    header: false, smile: false
                ),
                words: (words.map { RecognizedTextLine(text: $0, confidence: 1) }, 1_024),
                whole: nil, framing: nil, expression: nil, hasCameraMake: nil, origin: nil,
                clock: nil, wasRefused: false
            ), headers: &headers)
        }
        let greeting = await read("greeting", "Have a lovely morning")
        let weather = await read("weather", "27°", "Weston Bay")
        let signed = await read("signed", "Have a lovely morning")
        XCTAssertEqual([greeting, weather, signed], [.doubted, .learned, .learned])
        XCTAssertFalse(model.isCleared(post(of: "greeting")))
        XCTAssertTrue(model.isCleared(post(of: "weather")))
        XCTAssertTrue(model.isCleared(post(of: "signed")))
        model.picturesInDoubt.arrangementBegins()
        XCTAssertTrue(model.isCleared(post(of: "greeting"), isNew: true))
    }

    /// The name in a print is the scanner's. The day it stands under may be wrong, so it is
    /// arranged again first, and nothing keeps it out.
    @MainActor
    func testAPrintItsScannerSignedIsArrangedAgainAndShown() async {
        let model = makeModel(["print"])
        XCTAssertTrue(model.isCleared(post(of: "print")))
        var headers: [String: Bool] = [:]
        let lesson = await model.keep(AppModel.ReadPhotograph(
            assetID: "print",
            asked: .init(
                words: true, rest: false, framing: false, still: nil, labels: [],
                header: true, smile: false
            ),
            words: ([], 1_024), whole: nil, framing: nil, expression: nil,
            hasCameraMake: true, origin: .scanned, clock: nil, wasRefused: false
        ), headers: &headers)
        XCTAssertEqual(lesson, .doubted)
        model.picturesInDoubt.arrangementBegins()
        XCTAssertTrue(model.isCleared(post(of: "print"), isNew: true))
        // And it stays known when Photos gives its list anew.
        let list = model.persisted.assets
        model.applyCameraMetadataUpdates(&headers)
        for _ in 0..<2 {
            XCTAssertEqual(model.assetsByStableID["print"]?.sourceHints, [.scanned])
            XCTAssertEqual(model.assetsByStableID["print"]?.hasCameraMetadata, true)
            await model.reconcile(with: list)
        }
    }

    /// A page is cut by what may not be lost of its photographs, so it waits until
    /// that is known. One that was on show before anybody measured it stays.
    @MainActor
    func testAPhotographIsMeasuredBeforeItIsShown() {
        let model = makeModel(["new"], isMeasured: false)
        XCTAssertFalse(model.isCleared(post(of: "new")))
        model.persisted.signals["new"]?.framing = PhotoFraming()
        XCTAssertTrue(model.isCleared(post(of: "new")))

        let saved = makeModel(["old"], isMeasured: false, isInTheFeed: true)
        XCTAssertTrue(saved.isCleared(post(of: "old")))
        XCTAssertTrue(saved.needsFraming("old"))
    }

    /// An earlier version did not ask where a horse stands. The feed that is up stays, and
    /// the picture is asked about that once.
    @MainActor
    func testAnAnimalNobodyFoundIsAskedAboutOnceAndItsPostStays() async {
        let horse = [SceneLabel("animal", confidence: 0.6)]
        let model = makeModel(["horse", "house"], isInTheFeed: true, labels: ["horse": horse])
        XCTAssertTrue(model.isCleared(post(of: "horse")))
        XCTAssertTrue(model.needsFraming("horse"))
        XCTAssertFalse(model.needsFraming("house"))

        let box = ReplayCore.NormalizedRect(x: 0.1, y: 0.2, width: 0.7, height: 0.6)
        model.persisted.signals["horse"]?.framing?.inFront = [box]
        XCTAssertFalse(model.needsFraming("horse"))
        model.persisted.signals["horse"]?.framing?.inFront = []
        XCTAssertFalse(model.needsFraming("horse"), "nothing in front is an answer")

        // What was measured before is not measured again, and does not get lost.
        let known = PhotoFraming(peopleInFilm: [box])
        let withoutPicture = await AppModel.measure(nil, known: known, labels: horse)
        XCTAssertEqual(withoutPicture, known)
    }

    /// A clip is chosen by one moment of it. When the rest is looked at behind the
    /// reader and turns out to be somebody's screen, it does not get in.
    @MainActor
    func testAClipThatTurnsOutToBeAScreenIsHeldBack() async {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        for id in ["screen", "party"] {
            state.assets.append(AssetRecord(
                stableID: id, creationDate: .now, mediaType: .video,
                pixelWidth: 1_080, pixelHeight: 1_920
            ))
            var glance = VisionSignals(assetID: id, aestheticScore: 0.5, featureVector: [1])
            glance.isGlance = true
            state.signals[id] = glance
        }
        model.replacePersistedStateForTesting(state)
        addTeardownBlock { @MainActor in model.pendingSaveTask?.cancel() }

        for id in ["screen", "party"] {
            let label = SceneLabel(id == "screen" ? "screenshot" : "people", confidence: 0.9)
            let whole = VisionSignals(
                assetID: id, aestheticScore: 0.5, featureVector: [1],
                videoFrames: (0..<4).map {
                    VideoFrameSignal(
                        time: Double($0), aestheticScore: 0.5, isUtility: false,
                        sceneLabels: [label]
                    )
                }
            )
            await model.keep(AppModel.ScoredAsset(
                sequence: 0, assetID: id, signals: whole, cropHint: nil,
                fullFeatureVector: [], plate: nil, failureReason: nil,
                wasCancelled: false, hasCameraMake: nil, origin: nil,
                visionDuration: .zero
            ), cameraMetadataUpdates: [:])
            // Its words are read later, just before it is shown.
            model.persisted.signals[id]?.textReadLongestSide = 1_024
            model.unmeasurableAssetIDs.insert(id)
        }
        XCTAssertTrue(model.isCleared(post(of: "party")))
        XCTAssertFalse(model.isCleared(post(of: "screen")))
        model.picturesInDoubt.arrangementBegins()
        XCTAssertFalse(model.isCleared(post(of: "screen")), "the old feed still holds it")
        XCTAssertTrue(model.isCleared(post(of: "screen"), isNew: true))
    }

    /// Photographs whose words have been read.
    @MainActor
    private func makeModel(
        _ ids: [String], madeByReplay: Set<String> = [],
        isMeasured: Bool = true, isInTheFeed: Bool = false, labels: [String: [SceneLabel]] = [:]
    ) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        for id in ids {
            state.assets.append(AssetRecord(
                stableID: id, creationDate: .now, mediaType: .photo,
                pixelWidth: 3_000, pixelHeight: 4_000,
                sourceHints: madeByReplay.contains(id) ? [.madeByReplay] : []
            ))
            var signals = VisionSignals(
                assetID: id, aestheticScore: 0.5, featureVector: [1]
            )
            signals.textReadLongestSide = 1_024
            if isMeasured { signals.framing = PhotoFraming() }
            signals.sceneLabels = labels[id] ?? []
            state.signals[id] = signals
        }
        if isInTheFeed { state.feedState.queue = ids.map(post(of:)) }
        model.replacePersistedStateForTesting(state)
        addTeardownBlock { @MainActor in model.pendingSaveTask?.cancel() }
        return model
    }

    private func post(of id: String) -> PostSpec {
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
}
