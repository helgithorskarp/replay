import Foundation
import Testing
@testable import ReplayCore

/// The feed, a shared page and what is fetched ahead are all made of
/// `PlannedPage.pictures`.
@Suite("Page pictures")
struct PagePicturesTests {
    @Test("Every picture keeps the box and the window of the composition", arguments: phones)
    func composition(phone: PageSize) throws {
        let composition = try #require(PageComposer.compose(
            [.made(1.5), .made(1.2)], shape: .band, on: phone
        ))
        let page = PlannedPage(
            shape: .band, assetIDs: ["a", "b"], firstFrameIndex: 0, composition: composition
        )
        let pictures = page.pictures(on: phone)
        #expect(pictures.map(\.assetID) == ["a", "b"])
        for (index, picture) in pictures.enumerated() {
            let rect = composition.rects[index]
            #expect(abs(picture.x - rect.x * phone.width) < 1e-9)
            #expect(abs(picture.y - rect.y * phone.height) < 1e-9)
            #expect(abs(picture.width - rect.width * phone.width) < 1e-9)
            #expect(abs(picture.height - rect.height * phone.height) < 1e-9)
            #expect(picture.crop == composition.crops[index])
            // Drawn whole behind its box, in its own proportions.
            #expect(abs(picture.drawnWidth / picture.drawnHeight - [1.5, 1.2][index]) < 1e-6)
        }
    }

    @Test("A picture nobody can measure has the page to itself")
    func unmeasured() {
        let page = PlannedPage(
            shape: .full, assetIDs: ["a"], firstFrameIndex: 0, composition: .unknown
        )
        #expect(page.pictures(on: .reference) == [
            PagePicture(assetID: "a", x: 0, y: 0, width: 440, height: 956),
        ])
    }

    @Test("One clip moves on a page")
    func clip() {
        let page = PlannedPage(
            shape: .band, assetIDs: ["a", "b"], firstFrameIndex: 0, composition: .unknown
        )
        #expect(page.clip { $0 == "b" } == "b")
        #expect(page.clip { _ in false } == nil)
    }
}
