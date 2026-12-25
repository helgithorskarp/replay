#if DEBUG
import ReplayCore
import SwiftUI
import UIKit
import XCTest
@testable import Replay

/// What is on the glass, against what was planned. A correct plan can still be
/// drawn wrongly, and only pixels can tell, so these tests host the real page
/// and read them.
final class PagePlacementTests: XCTestCase {
    private static let page = CGSize(width: 440, height: 956)
    private static let portrait = "placement-portrait"
    private static let landscape = "placement-landscape"
    private static let three = (0..<3).map { "placement-three-\($0)" }

    private static let sizes: [String: (width: Int, height: Int)] = [
        portrait: (3024, 4032), landscape: (4032, 3024),
    ].merging(three.map { ($0, (3024, 4032)) }) { first, _ in first }

    @MainActor
    func testTwoRowsAreDrawnInTheirBoxes() async throws {
        try await assertDrawnInItsBoxes([Self.portrait, Self.landscape])
        try await assertDrawnInItsBoxes([Self.landscape, Self.portrait])
    }

    @MainActor
    func testAPictureAloneIsDrawnInItsBox() async throws {
        try await assertDrawnInItsBoxes([Self.portrait])
        try await assertDrawnInItsBoxes([Self.portrait], measured: false)
        try await assertDrawnInItsBoxes([Self.landscape], measured: false)
    }

    @MainActor
    func testEveryPageOfAPostIsDrawnInItsBoxes() async throws {
        try await assertDrawnInItsBoxes(Self.three + [Self.landscape])
    }

    /// The window of a picture that fills the phone shows the part it was
    /// solved for: here the right one, where the face is.
    @MainActor
    func testTheRightPartOfAPictureIsSeen() async throws {
        let id = Self.portrait
        let model = makeModel([id], face: NormalizedRect(x: 0.7, y: 0.3, width: 0.2, height: 0.2))
        let post = try XCTUnwrap(model.posts.first)
        let page = try XCTUnwrap(model.plannedPages(for: post).first)
        let picture = try XCTUnwrap(page.pictures(
            pageWidth: Double(Self.page.width), pageHeight: Double(Self.page.height)
        ).first)
        XCTAssertGreaterThan(picture.crop.x, 0.1)
        PageSnapshot.store(
            .red, as: id, page: Self.page, pixels: CGSize(width: 63, height: 84),
            at: picture, rightHalf: .blue
        )
        let image = try await PageSnapshot.of(
            PageView(page: page).environment(model), size: Self.page
        ) { $0.colour(x: 420, y: 480).blue > 0.8 }
        let seam = (0.5 - picture.crop.x) / picture.crop.width * picture.width
        let row: CGFloat = 480
        XCTAssertGreaterThan(image.colour(x: seam - 12, y: row).red, 0.8)
        XCTAssertGreaterThan(image.colour(x: seam + 12, y: row).blue, 0.8)
    }

    /// Photographs are measured while somebody reads. The page they look at does
    /// not change its size under them; any other is as large as it can be.
    @MainActor
    func testAPageNeverGrowsUnderItsReader() throws {
        let id = Self.portrait
        let model = makeModel([id], measured: false)
        let post = try XCTUnwrap(model.posts.first)
        let before = model.plannedPages(for: post)
        let measured = makeModel([id]).persisted.signals[id]?.framing
        model.restingOn = (post.id, 0)
        model.persisted.signals[id]?.framing = measured
        model.publishPersistedState()
        XCTAssertEqual(model.plannedPages(for: post), before)
        model.restingOn = ("another", 0)
        model.publishPersistedState()
        XCTAssertNotEqual(model.plannedPages(for: post), before)
    }

    /// The pages are planned for the screen they are drawn on, status bar and
    /// home indicator included. Planned for less, a pair that fits is split
    /// over two swipes, and every collage is solved for the wrong proportions.
    @MainActor
    func testTheFeedPlansForTheWholeScreen() async throws {
        let model = makeModel([Self.portrait, Self.landscape])
        model.completePassForTesting()
        let screen = try XCTUnwrap(PageSnapshot.scene).screen.bounds.size
        _ = try await PageSnapshot.of(
            FeedView().environment(model), size: screen, wholeScreen: false
        ) { _ in
            model.devicePageAspect != PageShape.referencePageAspect
        }
        XCTAssertEqual(
            model.devicePageAspect, Double(screen.width / screen.height),
            accuracy: 1e-6
        )
        // A screen without a notch is too short for this pair on one page.
        guard screen.height > screen.width * 2 else { return }
        let post = try XCTUnwrap(model.posts.first)
        XCTAssertEqual(model.plannedPages(for: post).map(\.shape), [.band])
    }

    @MainActor
    private func assertDrawnInItsBoxes(
        _ ids: [String], measured: Bool = true,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let model = makeModel(ids, measured: measured)
        let post = try XCTUnwrap(model.posts.first, file: file, line: line)
        let pages = model.plannedPages(for: post)
        XCTAssertEqual(pages.flatMap(\.assetIDs), ids, file: file, line: line)
        for page in pages {
            let pictures = page.pictures(
                pageWidth: Double(Self.page.width), pageHeight: Double(Self.page.height)
            )
            for picture in pictures {
                PageSnapshot.store(
                    Self.colour(of: picture.assetID), as: picture.assetID, page: Self.page,
                    pixels: CGSize(
                        width: Self.sizes[picture.assetID]!.width / 48,
                        height: Self.sizes[picture.assetID]!.height / 48
                    ),
                    at: picture
                )
            }
            func rows(_ snapshot: PageSnapshot, _ picture: PagePicture) -> ClosedRange<CGFloat>? {
                snapshot.rows(
                    like: Self.colour(of: picture.assetID),
                    atX: picture.x + picture.width / 2
                )
            }
            let image = try await PageSnapshot.of(
                PageView(page: page).environment(model), size: Self.page
            ) { snapshot in pictures.allSatisfy { rows(snapshot, $0) != nil } }
            for picture in pictures {
                let drawn = try XCTUnwrap(
                    rows(image, picture), "\(picture.assetID) is not on the page",
                    file: file, line: line
                )
                XCTAssertEqual(drawn.lowerBound, picture.y, accuracy: 1, file: file, line: line)
                XCTAssertEqual(
                    drawn.upperBound, picture.y + picture.height, accuracy: 1,
                    file: file, line: line
                )
            }
        }
    }

    private static func colour(of id: String) -> UIColor {
        switch id {
        case portrait, three[0]: UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        case three[1]: UIColor(red: 0, green: 0, blue: 1, alpha: 1)
        case three[2]: UIColor(red: 1, green: 1, blue: 0, alpha: 1)
        default: UIColor(red: 0, green: 1, blue: 0, alpha: 1)
        }
    }

    @MainActor
    private func makeModel(
        _ ids: [String], measured: Bool = true, face: NormalizedRect? = nil
    ) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        state.assets = ids.enumerated().map { index, id in
            AssetRecord(
                stableID: id,
                creationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 60),
                mediaType: .photo,
                pixelWidth: Self.sizes[id]!.width, pixelHeight: Self.sizes[id]!.height
            )
        }
        // Nothing is shown before its words have been read.
        for id in ids {
            state.signals[id] = VisionSignals(
                assetID: id, aestheticScore: 0.5, textReadLongestSide: 1_024,
                framing: measured ? PhotoFraming(
                    faces: face.map { [$0] } ?? [],
                    // Black, so that no shade is asked for and every colour is
                    // read as it is.
                    light: [UInt8](
                        repeating: 0, count: PhotoFraming.lightColumns * PhotoFraming.lightRows
                    )
                ) : nil
            )
        }
        state.feedState.queue = [PostSpec(
            id: "placement-post", archetype: .photoDump, orderedAssetIDs: ids,
            cropRects: [:], headline: "Kitchen", subhead: "May 2, 2024",
            trackID: "track", seed: 1,
            provenance: PostProvenance(
                lens: .hero, clusterID: "cluster", candidateID: "candidate"
            ),
            cohesionScore: 1
        )]
        model.replacePersistedStateForTesting(state)
        return model
    }
}
#endif
