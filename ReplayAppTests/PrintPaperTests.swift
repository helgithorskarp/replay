#if DEBUG
import ReplayCore
import UIKit
import XCTest
@testable import Replay

/// A scanned print has paper around it. The picture inside is what the app shows.
final class PrintPaperTests: XCTestCase {
    private static let paper = UIColor(red: 0.97, green: 0.95, blue: 0.9, alpha: 1)

    /// A picture with something in it up to its edges, as the phone reads it.
    private func drawn(
        _ size: CGSize = CGSize(width: 1_024, height: 768), _ draw: (CGContext, CGRect) -> Void
    ) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        (format.scale, format.opaque) = (1, true)
        return try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image {
            draw($0.cgContext, CGRect(origin: .zero, size: size))
        }.cgImage)
    }

    private func fill(_ context: CGContext, _ color: UIColor, _ rect: CGRect) {
        color.setFill()
        context.fill(rect)
    }

    /// Many colours, none of them like paper.
    private func photograph(_ context: CGContext, _ rect: CGRect) {
        context.saveGState()
        context.clip(to: rect)
        for x in stride(from: rect.minX, to: rect.maxX, by: 40) {
            for y in stride(from: rect.minY, to: rect.maxY, by: 40) {
                let part = (x * 7 + y * 13).truncatingRemainder(dividingBy: 100) / 100
                fill(context, UIColor(red: 0.2 + 0.4 * part, green: 0.3, blue: 0.6 - 0.4 * part, alpha: 1),
                     CGRect(x: x, y: y, width: 40, height: 40))
            }
        }
        context.restoreGState()
    }

    private func print(_ rim: UIEdgeInsets, noise: Int = 0) throws -> CGImage {
        try drawn { context, all in
            fill(context, Self.paper, all)
            if noise > 0 {
                var dice = SystemDice(state: 7)
                for x in 0..<Int(all.width) {
                    for y in 0..<Int(all.height) where x < 90 || y < 90 || x > 930 || y > 680 {
                        let off = CGFloat(Int(dice.next() % UInt64(2 * noise + 1)) - noise) / 255
                        fill(context, UIColor(red: 0.95 + off, green: 0.93 + off, blue: 0.88 + off, alpha: 1),
                             CGRect(x: x, y: y, width: 1, height: 1))
                    }
                }
            }
            photograph(context, all.inset(by: rim))
        }
    }

    private struct SystemDice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 33
        }
    }

    func testThePaperIsFoundToAPixelOrTwo() throws {
        for rim in [
            UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8),
            UIEdgeInsets(top: 23, left: 23, bottom: 23, right: 23),
            UIEdgeInsets(top: 30, left: 31, bottom: 32, right: 30),
            UIEdgeInsets(top: 50, left: 70, bottom: 50, right: 70),
        ] {
            for noise in [0, 8] {
                let found = try XCTUnwrap(FramingReader.inside(print(rim, noise: noise)), "\(rim) \(noise)")
                for (measured, drawn) in [
                    (found.x * 1_024, rim.left), (found.y * 768, rim.top),
                    ((1 - found.x - found.width) * 1_024, rim.right),
                    ((1 - found.y - found.height) * 768, rim.bottom),
                ] {
                    // None of it stays, and next to nothing of the picture goes with it.
                    XCTAssertGreaterThanOrEqual(measured, drawn - 0.01, "\(rim) \(noise)")
                    XCTAssertLessThanOrEqual(measured, drawn + 3, "\(rim) \(noise)")
                }
            }
        }
    }

    func testWhatIsNoPaperStays() throws {
        let all = CGRect(x: 0, y: 0, width: 1_024, height: 768)
        let pictures: [(String, CGImage)] = [
            ("nothing around it", try drawn { self.photograph($0, $1) }),
            ("a white sky and sand", try drawn {
                self.fill($0, .white, $1)
                self.fill($0, .brown, CGRect(x: 0, y: 500, width: 1_024, height: 268))
                self.photograph($0, CGRect(x: 300, y: 200, width: 300, height: 400))
            }),
            ("a night with a lamp", try drawn {
                self.fill($0, UIColor(white: 0.03, alpha: 1), $1)
                self.fill($0, .yellow, CGRect(x: 500, y: 300, width: 40, height: 40))
            }),
            ("a white wall", try drawn {
                self.fill($0, UIColor(white: 0.93, alpha: 1), $1)
                self.photograph($0, CGRect(x: 400, y: 300, width: 200, height: 200))
            }),
            ("bars above and below", try drawn {
                self.fill($0, .white, $1)
                self.photograph($0, $1.insetBy(dx: 0, dy: 40))
            }),
            ("a screen", try drawn {
                self.fill($0, .white, $1)
                self.fill($0, .black, CGRect(x: 40, y: 20, width: 120, height: 20))
                self.fill($0, .black, CGRect(x: 860, y: 20, width: 120, height: 20))
                for line in 0..<14 {
                    self.fill($0, .darkGray, CGRect(x: 40, y: 80 + line * 45, width: 500 + line * 20, height: 16))
                }
            }),
            ("sides of two colours", try drawn {
                self.fill($0, .white, $1)
                self.fill($0, .orange, CGRect(x: 0, y: 0, width: 1_024, height: 30))
                self.photograph($0, $1.insetBy(dx: 30, dy: 30))
            }),
            ("an eighth on every side", try print(
                UIEdgeInsets(top: 92, left: 123, bottom: 92, right: 123)
            )),
        ]
        for (name, image) in pictures {
            XCTAssertEqual(CGRect(x: 0, y: 0, width: image.width, height: image.height), all, name)
            XCTAssertNil(FramingReader.inside(image), name)
        }
    }

    /// What is sent is wider than most phones, and shows more at the sides to fill it: of
    /// the picture, never of its paper.
    func testWhatIsSentShowsNoPaper() {
        let inside = NormalizedRect(x: 0.03, y: 0.04, width: 0.94, height: 0.92)
        let framing = PhotoFraming(inside: .init(rect: inside, meanLinearRGB: [0.1, 0.1, 0.1]))
        let phone = PageSize(width: 440, height: 956)
        /// One that stands there with all of its height, or whole.
        func post(_ count: Int, across: Double) -> SharedPost {
            let crop = NormalizedRect(
                x: 0.5 - across * inside.width / 2, y: inside.y,
                width: across * inside.width, height: inside.height
            )
            let height = count == 1 ? 956 : 318.0
            let pictures = (0..<count).map {
                PagePicture(
                    assetID: "\($0)", x: 0, y: Double($0) * 319, width: 440, height: height, crop: crop
                )
            }
            return SharedPost(
                page: SharedPage(pictures: pictures, mount: PlateColor(red: 0, green: 0, blue: 0)),
                frames: Dictionary(uniqueKeysWithValues: pictures.map {
                    ($0.assetID, TemplateFrame(aspect: $0.drawnWidth / $0.drawnHeight, framing: framing))
                }), place: nil, date: "1961"
            ).laidOut(from: phone)
        }
        for (count, across) in [(1, 0.6), (1, 0.95), (1, 1), (3, 0.9), (3, 1)] {
            for crop in post(count, across: across).page.pictures.map(\.crop) {
                let name = "\(count) pictures, \(across) of each: \(crop)"
                XCTAssertGreaterThanOrEqual(crop.x, inside.x - 1e-9, name)
                XCTAssertGreaterThanOrEqual(crop.y, inside.y - 1e-9, name)
                XCTAssertLessThanOrEqual(crop.x + crop.width, 0.97 + 1e-9, name)
                XCTAssertLessThanOrEqual(crop.y + crop.height, 0.96 + 1e-9, name)
            }
        }
    }

    /// Only the paper is gone: there is nothing more of the picture to see by holding it.
    @MainActor func testAWholePrintIsNotWorthHolding() {
        func picture(_ crop: NormalizedRect) -> PagePicture {
            PagePicture(assetID: "a", x: 0, y: 0, width: 440, height: 330, crop: crop)
        }
        XCTAssertFalse(FeedLesson.hidesPartOfItself([
            picture(NormalizedRect(x: 0.04, y: 0.05, width: 0.92, height: 0.9)),
        ]))
        XCTAssertTrue(FeedLesson.hidesPartOfItself([
            picture(NormalizedRect(x: 0.2, y: 0.05, width: 0.5, height: 0.9)),
        ]))
    }
}
#endif
