import Foundation
import Testing
@testable import ReplayCore

/// The feed, a shared page and what is fetched ahead are all made of
/// `PlannedPage.pictures`.
@Suite("Page pictures")
struct PagePicturesTests {
    @Test("Every picture keeps the box and the window of the composition")
    func composition() throws {
        let frames = [1.5, 0.8].map { TemplateFrame(aspect: $0) }
        var page = PlannedPage(
            shape: .band, assetIDs: ["a", "b"], firstFrameIndex: 0, fill: 1
        )
        page.composition = PageComposer.compose(
            frames, shape: .band, pageAspect: PageShape.referencePageAspect
        )
        let composition = try #require(page.composition)
        let pictures = page.pictures(pageWidth: 375, pageHeight: 667)
        #expect(pictures.map(\.assetID) == ["a", "b"])
        for (index, picture) in pictures.enumerated() {
            let rect = composition.rects[index]
            #expect(abs(picture.x - rect.x * 375) < 1e-9)
            #expect(abs(picture.y - rect.y * 667) < 1e-9)
            #expect(abs(picture.width - rect.width * 375) < 1e-9)
            #expect(abs(picture.height - rect.height * 667) < 1e-9)
            #expect(picture.crop == composition.crops[index])
        }
    }

    @Test("A picture nobody could measure has the page to itself")
    func unmeasured() {
        let page = PlannedPage(shape: .full, assetIDs: ["a"], firstFrameIndex: 0, fill: 1)
        #expect(page.pictures(pageWidth: 440, pageHeight: 956) == [
            PagePicture(assetID: "a", x: 0, y: 0, width: 440, height: 956),
        ])
    }

    @Test("One clip moves on a page")
    func clip() {
        let page = PlannedPage(shape: .band, assetIDs: ["a", "b"], firstFrameIndex: 0, fill: 1)
        #expect(page.clip { $0 == "b" } == "b")
        #expect(page.clip { _ in false } == nil)
    }
}
