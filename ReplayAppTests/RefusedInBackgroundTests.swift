import CoreGraphics
import ReplayCore
import XCTest
@testable import Replay

/// iOS can keep Vision from working while the app is not on screen.
final class RefusedInBackgroundTests: XCTestCase {
    private struct NotNow: Error {}

    private func vision(inBackground: Bool) -> VisionAdapter {
        VisionAdapter(
            reader: WordReader { _, _ in throw NotNow() },
            isInBackground: { inBackground },
            refusal: { NotNow() }
        )
    }

    private let record = AssetRecord(
        stableID: "photograph", creationDate: .now, mediaType: .photo,
        pixelWidth: 3_000, pixelHeight: 4_000, sourceHints: []
    )

    private func look(with vision: VisionAdapter) async -> AppModel.ScoredAsset {
        await AppModel.scoreAsset(
            sequence: 0, record: record,
            prefetched: Task { VisionAdapter.blankPicture() },
            photoLibrary: PhotoLibraryAdapter(), vision: vision,
            allowNetworkFetch: false, probeProvenance: false
        )
    }

    func testAPhotographNobodyMayLookAtNowIsNotWrittenDown() async {
        let refused = await look(with: vision(inBackground: true))
        XCTAssertTrue(refused.wasCancelled)
        XCTAssertNil(refused.failureReason)

        // On screen it is the photograph's own fault, and the pass goes on.
        let broken = await look(with: vision(inBackground: false))
        XCTAssertFalse(broken.wasCancelled)
        XCTAssertNotNil(broken.failureReason)
    }

    func testAPhotographInICloudIsStillOneInTheBackground() async {
        let away = await AppModel.scoreAsset(
            sequence: 0, record: record, prefetched: Task { nil },
            photoLibrary: PhotoLibraryAdapter(), vision: vision(inBackground: true),
            allowNetworkFetch: false, probeProvenance: false
        )
        XCTAssertFalse(away.wasCancelled)
        XCTAssertNotNil(away.failureReason)
    }
}
