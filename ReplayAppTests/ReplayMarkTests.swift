import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Replay

final class ReplayMarkTests: XCTestCase {
    func testAPageWrittenWithTheMarkIsRecognised() throws {
        XCTAssertTrue(ReplayMark.isPresent(in: try head(ReplayMark.properties)))
        XCTAssertFalse(ReplayMark.isPresent(in: try head([:])))
        XCTAssertFalse(ReplayMark.isPresent(in: try head([
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFSoftware: "26.0", kCGImagePropertyTIFFOrientation: 1,
            ] as [CFString: Any],
        ])))
    }

    func testTheNameOfASharedFile() {
        for name in ["Replay.jpg", "Replay 03.jpg", "replay 12.JPEG", "Replay (1).jpg",
                     "Replay.mov", "Replay 02.mp4", "Replay 2025-07-04.jpg",
                     "Replay 2025-07-04 03.jpg", "Replay 2025-07-04 (1).mov"] {
            XCTAssertTrue(ReplayMark.isNamed(name), name)
        }
        for name in ["IMG_0001.JPG", "Replay party.jpg", "My Replay.jpg", "Replay.png", ""] {
            XCTAssertFalse(ReplayMark.isNamed(name), name)
        }
    }

    /// The properties a small JPEG written with `extra` is read back with.
    private func head(_ extra: [CFString: Any]) throws -> [CFString: Any] {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(
            destination, try XCTUnwrap(context.makeImage()), extra as CFDictionary
        )
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data, nil))
        return try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )
    }
}
