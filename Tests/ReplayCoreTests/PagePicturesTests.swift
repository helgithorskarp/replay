import Foundation
import Testing
@testable import ReplayCore

/// A shared page is drawn from `PlannedPage.pictures`, so these hold it to the
/// geometry the feed draws from.
@Suite("Page pictures")
struct PagePicturesTests {
    private let width = 440.0
    private let height = 956.0

    private func frame(_ width: Int, _ height: Int) -> FrameGeometry {
        FrameGeometry(width: width, height: height, isVideo: false)
    }

    @Test("A stack is full width, in order, with one seam between pictures")
    func stack() throws {
        let page = PlannedPage(
            shape: .band, assetIDs: ["a", "b"], firstFrameIndex: 0, fill: 1
        )
        let pictures = page.pictures(
            frames: [frame(4032, 3024), frame(4000, 2000)],
            pageWidth: width, pageHeight: height
        )
        #expect(pictures.map(\.assetID) == ["a", "b"])
        let (top, bottom) = (try #require(pictures.first), try #require(pictures.last))
        #expect(top.x == 0 && bottom.x == 0)
        #expect(abs(top.width - width) < 1e-6 && abs(bottom.width - width) < 1e-6)
        #expect(abs(top.height - width * 0.75) < 1e-6)
        #expect(abs(bottom.height - width * 0.5) < 1e-6)
        #expect(abs(bottom.y - (top.y + top.height) - PageShape.cellGutter) < 1e-6)
        #expect(pictures.allSatisfy { $0.crop == .full })
    }

    @Test("A composed page keeps every box and window of its composition")
    func composition() {
        let rects = [
            NormalizedRect(x: 0, y: 0.2, width: 0.48, height: 0.3),
            NormalizedRect(x: 0.52, y: 0.2, width: 0.48, height: 0.3),
        ]
        let crop = NormalizedRect(x: 0.05, y: 0, width: 0.9, height: 1)
        let round = SlotCorners(
            topLeading: 0.01, topTrailing: 0.02, bottomLeading: 0.03, bottomTrailing: 0
        )
        let page = PlannedPage(
            shape: .tiles, assetIDs: ["a", "b"], firstFrameIndex: 0, fill: 1,
            composition: PageComposition(
                templateName: "t", plateStyle: .head, plateColor: .neutral,
                rects: rects, crops: [crop, .full],
                corners: [round, .square],
                fill: 1, keep: 1, silhouette: "s"
            )
        )
        let pictures = page.pictures(
            frames: [frame(3024, 4032), frame(3024, 4032)],
            pageWidth: width, pageHeight: height
        )
        #expect(pictures.count == 2)
        for (picture, rect) in zip(pictures, rects) {
            #expect(abs(picture.x - rect.x * width) < 1e-9)
            #expect(abs(picture.y - rect.y * height) < 1e-9)
            #expect(abs(picture.width - rect.width * width) < 1e-9)
            #expect(abs(picture.height - rect.height * height) < 1e-9)
        }
        #expect(pictures.map(\.crop) == [crop, .full])
        let corners = pictures[0].corners
        #expect(abs(corners.topLeading - 4.4) < 1e-9)
        #expect(abs(corners.topTrailing - 8.8) < 1e-9)
        #expect(abs(corners.bottomLeading - 13.2) < 1e-9)
        #expect(corners.bottomTrailing == 0 && pictures[1].corners == .square)
    }

    @Test("A page that cannot be measured has no pictures")
    func unmeasured() {
        let page = PlannedPage(
            shape: .band, assetIDs: ["a", "b"], firstFrameIndex: 0, fill: 1
        )
        #expect(page.pictures(
            frames: [frame(4032, 3024)], pageWidth: width, pageHeight: height
        ).isEmpty)
    }
}
