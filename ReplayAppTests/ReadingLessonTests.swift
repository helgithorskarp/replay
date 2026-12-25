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
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        for id in ["photograph", "page", "late"] {
            state.assets.append(AssetRecord(
                stableID: id, creationDate: .now, mediaType: .photo,
                pixelWidth: 3_000, pixelHeight: 4_000,
                sourceHints: id == "page" ? [.madeByReplay] : []
            ))
            var signals = VisionSignals(
                assetID: id, aestheticScore: 0.5, featureVector: [1]
            )
            signals.textReadLongestSide = 1_024
            state.signals[id] = signals
        }
        model.replacePersistedStateForTesting(state)
        addTeardownBlock { @MainActor in model.pendingSaveTask?.cancel() }
        model.stagedOrigins["late"] = .madeByReplay

        XCTAssertTrue(model.isCleared(post(of: "photograph")))
        XCTAssertFalse(model.isCleared(post(of: "page")))
        XCTAssertFalse(model.isCleared(post(of: "late")))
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
