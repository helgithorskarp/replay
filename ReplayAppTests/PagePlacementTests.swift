#if DEBUG
import ReplayCore
import SwiftUI
import UIKit
import XCTest
@testable import Replay

/// What is on the glass, against what `photoPlacements` solved.
///
/// The solver was right and tested; the view drew something else. A photograph
/// taller than its cell stretched the stack it lives in, and the stack was then
/// pinned to the cell's top corner, so the picture landed half the overflow too
/// low. Only pixels can tell, so these tests host the real page and read them.
final class PagePlacementTests: XCTestCase {
    private static let page = CGSize(width: 440, height: 956)
    private static let portrait = "placement-portrait"
    private static let landscape = "placement-landscape"

    private static let four = (0..<4).map { "placement-four-\($0)" }

    private static let sizes: [String: (width: Int, height: Int)] = [
        portrait: (3024, 4032), landscape: (4032, 3024),
    ].merging(four.map { ($0, (3024, 4032)) }) { first, _ in first }

    @MainActor
    func testAPortraitAboveALandscapeIsDrawnWhereItWasSolved() async throws {
        try await assertDrawnWhereSolved([Self.portrait, Self.landscape])
    }

    @MainActor
    func testAPortraitUnderALandscapeIsDrawnWhereItWasSolved() async throws {
        try await assertDrawnWhereSolved([Self.landscape, Self.portrait])
    }

    /// Four photographs share the page by offsets from its corner. Drawn from
    /// anywhere else they slide off the page together.
    @MainActor
    func testFourPhotographsAreDrawnWhereTheyWereSolved() async throws {
        let model = makeModel(Self.four)
        let post = try XCTUnwrap(model.posts.first)
        let pages = model.plannedPages(for: post)
        XCTAssertEqual(pages.count, 1)
        let composition = try XCTUnwrap(pages.first?.composition)
        let boxes = composition.rects.map { rect in
            CGRect(
                x: rect.x * Self.page.width, y: rect.y * Self.page.height,
                width: rect.width * Self.page.width,
                height: rect.height * Self.page.height
            )
        }
        for (index, id) in Self.four.enumerated() {
            let crop = composition.crops[index]
            PageSnapshot.store(
                Self.colour(of: id), as: id, page: Self.page,
                pixels: CGSize(width: 63, height: 84),
                alsoAt: CGSize(
                    width: boxes[index].width / crop.width,
                    height: boxes[index].height / crop.height
                )
            )
        }
        func rows(_ snapshot: PageSnapshot, _ index: Int) -> ClosedRange<CGFloat>? {
            snapshot.rows(
                like: Self.colour(of: Self.four[index]), atX: boxes[index].midX
            )
        }
        let image = try await PageSnapshot.of(
            PostTemplate(post: post, selectedIndex: .constant(0), isActive: false)
                .environment(model),
            size: Self.page
        ) { snapshot in Self.four.indices.allSatisfy { rows(snapshot, $0) != nil } }
        for index in Self.four.indices {
            let drawn = try XCTUnwrap(rows(image, index), "photograph \(index)")
            XCTAssertEqual(drawn.lowerBound, boxes[index].minY, accuracy: 1)
            XCTAssertEqual(drawn.upperBound, boxes[index].maxY, accuracy: 1)
        }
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
    private func assertDrawnWhereSolved(
        _ ids: [String], file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let model = makeModel(ids)
        let post = try XCTUnwrap(model.posts.first, file: file, line: line)
        let pages = model.plannedPages(for: post)
        XCTAssertEqual(pages.map(\.shape), [.band], file: file, line: line)

        let solved = PageShape.band.photoPlacements(
            ids.map { id in
                FrameGeometry(
                    width: Self.sizes[id]!.width, height: Self.sizes[id]!.height,
                    isVideo: false
                )
            },
            pageWidth: Double(Self.page.width), pageHeight: Double(Self.page.height)
        )
        let expected = solved.map { placement -> CGRect in
            let top = placement.cellY
                + (placement.cellHeight - placement.drawnHeight) / 2
                + placement.photoOffsetY
            return CGRect(
                x: 0, y: top,
                width: placement.drawnWidth, height: placement.drawnHeight
            )
        }

        let image = try await PageSnapshot.of(
            PostTemplate(post: post, selectedIndex: .constant(0), isActive: false)
                .environment(model),
            size: Self.page
        ) { snapshot in
            ids.allSatisfy { snapshot.rows(like: Self.colour(of: $0)) != nil }
        }
        let drawn = try ids.map { id in
            try XCTUnwrap(
                image.rows(like: Self.colour(of: id)),
                "\(id) is not on the page", file: file, line: line
            )
        }
        for (rows, box) in zip(drawn, expected) {
            XCTAssertEqual(rows.lowerBound, box.minY, accuracy: 1, file: file, line: line)
            XCTAssertEqual(rows.upperBound, box.maxY, accuracy: 1, file: file, line: line)
        }
        XCTAssertEqual(
            drawn[1].lowerBound - drawn[0].upperBound, PageShape.cellGutter,
            accuracy: 1, file: file, line: line
        )
        XCTAssertGreaterThanOrEqual(drawn[0].lowerBound, 0, file: file, line: line)
        XCTAssertLessThanOrEqual(
            drawn[1].upperBound, Self.page.height, file: file, line: line
        )
    }

    private static func colour(of id: String) -> UIColor {
        switch id {
        case portrait, four[0]: UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        case four[1]: UIColor(red: 0, green: 0, blue: 1, alpha: 1)
        case four[2]: UIColor(red: 1, green: 1, blue: 0, alpha: 1)
        case four[3]: UIColor(red: 0, green: 1, blue: 1, alpha: 1)
        default: UIColor(red: 0, green: 1, blue: 0, alpha: 1)
        }
    }

    @MainActor
    private func makeModel(_ ids: [String]) -> AppModel {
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
                assetID: id, aestheticScore: 0.5, textReadLongestSide: 1_024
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
        for id in ids {
            PageSnapshot.store(
                Self.colour(of: id), as: id, page: Self.page,
                pixels: CGSize(
                    width: Self.sizes[id]!.width / 48,
                    height: Self.sizes[id]!.height / 48
                )
            )
        }
        return model
    }
}
#endif
