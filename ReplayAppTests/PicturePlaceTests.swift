#if DEBUG
import CoreGraphics
import ReplayCore
import XCTest
@testable import Replay

/// Where a picture is drawn, for every box and every phone.
final class PicturePlaceTests: XCTestCase {
    private static let phones: [(page: CGSize, scale: CGFloat)] = [
        (CGSize(width: 375, height: 667), 2), (CGSize(width: 375, height: 812), 3),
        (CGSize(width: 402, height: 874), 3), (CGSize(width: 440, height: 956), 3),
    ]

    /// A portrait that fills the phone, with a window left of its middle.
    private func filling(_ page: CGSize) -> PagePicture {
        let share = page.width / page.height / 0.75
        return PagePicture(
            assetID: "a", x: 0, y: 0, width: page.width, height: page.height,
            crop: NormalizedRect(x: 0.1, y: 0, width: share, height: 1)
        )
    }

    func testTheWindowLiesInItsBoxAndTheRestAroundIt() {
        for (page, scale) in Self.phones {
            let place = PicturePlace(
                picture: filling(page), page: page,
                pixels: CGSize(width: 768, height: 1_024), scale: scale
            )
            XCTAssertEqual(place.window, CGRect(origin: .zero, size: page))
            XCTAssertEqual(place.whole.width / place.whole.height, 0.75, accuracy: 1e-6)
            XCTAssertEqual(place.whole.minX, -0.1 * place.whole.width, accuracy: 1e-6)
            XCTAssertTrue(place.whole.insetBy(dx: -0.01, dy: -0.01).contains(place.window))
        }
    }

    /// A hold shows all of it, undistorted, on the page, where it was.
    func testAHeldPictureIsWholeAndStaysOnThePage() {
        for (page, scale) in Self.phones {
            let boxes = [
                filling(page),
                PagePicture(
                    assetID: "a", x: 0, y: page.height * 0.12,
                    width: page.width, height: page.height * 0.7,
                    crop: NormalizedRect(x: 0.05, y: 0, width: 0.9, height: 1)
                ),
            ]
            for picture in boxes {
                let aspect = picture.drawnWidth / picture.drawnHeight
                let place = PicturePlace(
                    picture: picture, page: page, pixels: CGSize(width: aspect * 900, height: 900),
                    isWhole: true, scale: scale
                )
                XCTAssertEqual(place.window, place.whole)
                XCTAssertEqual(place.whole.width / place.whole.height, aspect, accuracy: 1e-6)
                XCTAssertTrue(CGRect(origin: .zero, size: page)
                    .insetBy(dx: -0.01, dy: -0.01).contains(place.whole))
                XCTAssertEqual(
                    place.whole.midY, picture.y + picture.height / 2, accuracy: 1
                )
            }
        }
    }

    /// The window was solved for one picture. Another one of the same moment, or
    /// one of other proportions than the library said, is not cut by it.
    func testAnotherPictureIsDrawnWholeInTheBox() {
        let (page, scale) = Self.phones[3]
        let picture = filling(page)
        for place in [
            PicturePlace(
                picture: picture, page: page, pixels: CGSize(width: 768, height: 1_024),
                isSibling: true, scale: scale
            ),
            PicturePlace(
                picture: picture, page: page, pixels: CGSize(width: 1_024, height: 768),
                scale: scale
            ),
        ] {
            XCTAssertEqual(place.window, place.whole)
            XCTAssertEqual(place.whole.width, page.width, accuracy: 1e-6)
            XCTAssertEqual(place.whole.midY, page.height / 2, accuracy: 0.5)
        }
    }

    /// Two neighbours end and begin on whole pixels, or the line between them is
    /// a blur.
    func testTheLineBetweenTwoPicturesIsWholePixels() {
        for (page, scale) in Self.phones {
            let half = (page.width - 2) * 0.47
            let left = PicturePlace(
                picture: PagePicture(assetID: "a", x: 0, y: 401.3, width: half, height: 200.2),
                page: page, scale: scale
            )
            let right = PicturePlace(
                picture: PagePicture(
                    assetID: "b", x: half + 2, y: 401.3,
                    width: page.width - 2 - half, height: 200.2
                ),
                page: page, scale: scale
            )
            for edge in [left.window.maxX, right.window.minX, left.window.minY, left.window.maxY] {
                XCTAssertEqual((edge * scale).rounded(), edge * scale, accuracy: 1e-6)
            }
            XCTAssertEqual(right.window.minX - left.window.maxX, 2, accuracy: 1e-6)
            XCTAssertEqual(right.window.maxX, page.width, accuracy: 1e-6)
        }
    }
}
#endif
