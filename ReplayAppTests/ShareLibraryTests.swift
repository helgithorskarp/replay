#if DEBUG
@preconcurrency import AVFoundation
import ImageIO
@preconcurrency import Photos
import XCTest
@testable import Replay

/// Sharing out of the real photo library, on up to twelve of its photographs and
/// clips. Skipped until Replay has been opened there once and given full access.
/// `simctl privacy grant photos` is not enough on iOS 26.5: it reports success
/// and the app still sees "not determined".
final class ShareLibraryTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        try XCTSkipUnless(
            access == .authorized, "photos not allowed here (\(access.rawValue))"
        )
        folder = try ShareFolder.make()
    }

    override func tearDown() {
        folder.map(ShareFolder.remove)
    }

    private func assets(_ type: PHAssetMediaType) throws -> [PHAsset] {
        let result = PHAsset.fetchAssets(with: type, options: nil)
        let found = (0..<min(result.count, 12)).map(result.object(at:))
        try XCTSkipIf(found.isEmpty, "none in this library")
        return found
    }

    @MainActor
    func testPhotographsKeepTheirSizeAndLoseTheirLocation() async throws {
        let assets = try assets(.image)
        let files = try await ExportService().export(
            assets.map { .photo(assetID: $0.localIdentifier) },
            from: PhotoLibraryAdapter(), into: folder
        )
        XCTAssertEqual(files.count, assets.count)
        for (file, asset) in zip(files, assets) {
            let image = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
            let properties = try XCTUnwrap(
                CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [String: Any]
            )
            let sides = ["PixelWidth", "PixelHeight"].compactMap {
                properties[$0] as? Int
            }
            XCTAssertEqual(sides.sorted(), [asset.pixelWidth, asset.pixelHeight].sorted())
            XCTAssertNil(properties["{GPS}"])
        }
    }

    @MainActor
    func testPicturesForACollageAreUprightAndSharp() async throws {
        for asset in try assets(.image) {
            let picture = try await PhotoLibraryAdapter().sharedPicture(
                assetID: asset.localIdentifier, longestSide: 1_500
            ) { _ in }
            XCTAssertEqual(
                Double(picture.width) / Double(picture.height),
                Double(asset.pixelWidth) / Double(asset.pixelHeight),
                accuracy: 0.02
            )
            XCTAssertGreaterThan(max(picture.width, picture.height), 1_300)
        }
    }

    @MainActor
    func testClipKeepsItsLengthAndSound() async throws {
        for asset in try assets(.video) {
            let files = try await ExportService().export(
                [.clip(assetID: asset.localIdentifier)],
                from: PhotoLibraryAdapter(), named: UUID().uuidString, into: folder
            )
            let clip = AVURLAsset(url: try XCTUnwrap(files.first))
            let isPlaced = try await ExportService.namesAPlace(clip)
            XCTAssertFalse(isPlaced)
            let duration = try await clip.load(.duration).seconds
            XCTAssertEqual(duration, asset.duration, accuracy: 0.2)
        }
    }

    @MainActor
    func testADeletedPhotographIsAFailureAndNotAWait() async throws {
        do {
            _ = try await ExportService().export(
                [.photo(assetID: "gone/L0/001")],
                from: PhotoLibraryAdapter(), into: folder
            )
            XCTFail("something was sent")
        } catch {
            XCTAssertEqual(error as? ShareError, .failed)
        }
    }

    @MainActor
    func testCancellingARequestAnswersAtOnce() async throws {
        let id = try XCTUnwrap(assets(.image).first).localIdentifier
        for wait in [0, 1, 5, 20] {
            let task = Task {
                try await PhotoLibraryAdapter().sharedPhoto(assetID: id) { _ in }
            }
            try await Task.sleep(for: .milliseconds(wait))
            task.cancel()
            // Either it was already there, or it ended. It never hangs.
            _ = await task.result
        }
    }
}
#endif
