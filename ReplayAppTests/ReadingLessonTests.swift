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

    /// Photographs whose words have been read.
    @MainActor
    private func makeModel(
        _ ids: [String], madeByReplay: Set<String> = [],
        isMeasured: Bool = true, isInTheFeed: Bool = false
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
