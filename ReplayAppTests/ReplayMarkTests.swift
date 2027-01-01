import AVFoundation
import ImageIO
import Photos
import UniformTypeIdentifiers
import XCTest
@testable import Replay
import ReplayCore

final class ReplayMarkTests: XCTestCase {
    func testAPageWrittenWithTheMarkIsRecognised() throws {
        XCTAssertTrue(ReplayMark.isPresent(in: try head(ReplayMark.properties)))
        XCTAssertFalse(ReplayMark.isPresent(in: try head([:])))
        // What a page said before the app was called Manstu.
        XCTAssertTrue(ReplayMark.isPresent(in: try head(named("Replay"))))
        XCTAssertFalse(ReplayMark.isPresent(in: try head(named("Replay 2"))))
        XCTAssertFalse(ReplayMark.isPresent(in: try head(named("26.0"))))
    }

    func testTheNameOfASharedFile() {
        for name in ["Manstu.jpg", "Manstu 03.jpg", "manstu 12.JPEG", "Manstu (1).jpg",
                     "Manstu.mov", "Manstu 2025-07-04.jpg", "Manstu 2025-07-04 03.mp4",
                     // Shared before the app had this name.
                     "Replay.jpg", "Replay 03.jpg", "replay 12.JPEG", "Replay (1).jpg",
                     "Replay.mov", "Replay 02.mp4", "Replay 2025-07-04.jpg",
                     "Replay 2025-07-04 03.jpg", "Replay 2025-07-04 (1).mov"] {
            XCTAssertTrue(ReplayMark.isNamed(name), name)
        }
        for name in ["IMG_0001.JPG", "Manstu party.jpg", "My Manstu.jpg", "Manstu.png",
                     "Manstu Replay.jpg", "Replay party.jpg", ""] {
            XCTAssertFalse(ReplayMark.isNamed(name), name)
        }
    }

    /// Where nobody opens the file, as with one that lies in iCloud, Photos still knows the
    /// name and the size. Both together say that it is a page, and never the name alone.
    func testAPageIsKnownWithoutOpeningItsFile() {
        func isDrawn(_ name: String, _ width: Int, _ height: Int, isPlaced: Bool = false) -> Bool {
            ReplayMark.isDrawn(named: name, width: width, height: height, isPlaced: isPlaced)
        }
        // A page of several photographs, in the sizes its shape can give it.
        for height in [1_728, 4_608, 6_675, 7_812] {
            XCTAssertTrue(isDrawn("Manstu 2025-07-04.jpg", 3_072, height), "\(height)")
        }
        XCTAssertTrue(isDrawn("Manstu 2025-07-04.jpg", 2_309, 10_394), "a narrow column")
        XCTAssertTrue(isDrawn("Replay 2025-07-04 (1).jpg", 3_072, 6_675), "before the new name")
        // A post and the earth.
        XCTAssertTrue(isDrawn("Manstu 2025-07-04 03.jpg", 1_080, 1_920))
        XCTAssertTrue(isDrawn("Manstu.jpg", 1_080, 1_920))
        // Photographs that were shared have the name as well, and are somebody's own.
        for (width, height) in [(4_032, 3_024), (3_024, 4_032), (5_712, 4_284), (4_000, 6_000),
                                (6_000, 4_000), (2_048, 1_536), (1_920, 1_080), (3_072, 9_000)] {
            XCTAssertFalse(isDrawn("Manstu 2025-07-04.jpg", width, height), "\(width) x \(height)")
        }
        // One taken upright by a phone whose pictures are as wide as a page: a shared
        // photograph ends in jpeg, a drawn page in jpg.
        XCTAssertFalse(isDrawn("Manstu 2025-07-04.jpeg", 3_072, 4_080))
        XCTAssertFalse(isDrawn("IMG_0001.JPG", 3_072, 6_675))
        XCTAssertFalse(isDrawn("", 1_080, 1_920))
        XCTAssertFalse(isDrawn("Manstu 2025-07-04.jpg", 3_072, 6_675, isPlaced: true), "no drawn page has a place")
    }

    /// Saves files to Photos under the name they are shared with, and asks the
    /// app where each came from. The files stay in that library, so it only
    /// runs when asked to, in a simulator that lets the app in:
    /// `xcrun simctl privacy <device> grant photos is.replay.app`, then
    /// `TEST_RUNNER_REPLAY_SAVES_PICTURES=1 xcodebuild test ...`.
    @MainActor
    func testWhatComesBackFromPhotos() async throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["REPLAY_SAVES_PICTURES"] == "1",
            "adds pictures to the library"
        )
        // Without it the save below waits for somebody to answer a dialog.
        try XCTSkipUnless(
            PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
            "needs access to the simulator's photos"
        )
        let folder = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = PhotoLibraryAdapter()

        func origin(
            of name: String, _ kind: PHAssetResourceType = .photo
        ) async throws -> SourceHint? {
            let saved = SavedID()
            let file = folder.appending(path: name)
            try await PHPhotoLibrary.shared().performChanges { @Sendable in
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: kind, fileURL: file, options: nil)
                saved.value = request.placeholderForCreatedAsset?.localIdentifier
            }
            let id = try XCTUnwrap(saved.value)
            return await library.provenanceProbe(assetID: id).origin
        }
        func write(_ name: String, _ properties: [CFString: Any]) throws {
            try jpeg(properties, side: 1_200).write(to: folder.appending(path: name))
        }

        try write("IMG_1.jpg", ReplayMark.properties)
        let page = try await origin(of: "IMG_1.jpg")
        XCTAssertEqual(page, .madeByReplay, "the mark")

        try write("Manstu 02.jpg", [:])
        let bare = try await origin(of: "Manstu 02.jpg")
        XCTAssertEqual(bare, .madeByReplay, "the name, where the mark was dropped")

        try write("Manstu.jpg", [kCGImagePropertyTIFFDictionary: [
            kCGImagePropertyTIFFMake: "Maker", kCGImagePropertyTIFFOrientation: 1,
        ] as [CFString: Any]])
        let photograph = try await origin(of: "Manstu.jpg")
        XCTAssertNil(photograph, "a shared photograph is still a photograph")

        try write("IMG_2.jpg", [:])
        let friends = try await origin(of: "IMG_2.jpg")
        XCTAssertNil(friends, "a photograph somebody sent")

        try await Self.writeClip(to: folder.appending(path: "Replay.mov"))
        let clip = try await origin(of: "Replay.mov", .video)
        XCTAssertEqual(clip, .madeByReplay, "a rendered clip has only its name")
        #else
        throw XCTSkip("adds pictures to the library")
        #endif
    }

    private final class SavedID: @unchecked Sendable { var value: String? }

    private func named(_ software: String) -> [CFString: Any] {
        [kCGImagePropertyTIFFDictionary: [
            kCGImagePropertyTIFFSoftware: software, kCGImagePropertyTIFFOrientation: 1,
        ] as [CFString: Any]]
    }

    /// The properties a small JPEG written with `extra` is read back with.
    private func head(_ extra: [CFString: Any]) throws -> [CFString: Any] {
        let source = try XCTUnwrap(
            CGImageSourceCreateWithData(jpeg(extra, side: 64) as CFData, nil)
        )
        return try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )
    }

    private func jpeg(_ extra: [CFString: Any], side: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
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
        return data as Data
    }

    /// One second of nothing, from no camera.
    private static func writeClip(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 320, AVVideoHeightKey: 240,
        ])
        let frames = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input, sourcePixelBufferAttributes: nil
        )
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, nil, &made)
        let frame = try XCTUnwrap(made)
        for step in 0..<2 {
            while !input.isReadyForMoreMediaData { await Task.yield() }
            frames.append(frame, withPresentationTime: CMTime(value: Int64(step), timescale: 2))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }
}
