import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Replay
import ReplayCore

/// What a file says about who made it, listened to piece by piece as Photos hands it over.
final class FileHeadTests: XCTestCase {
    // MARK: - Photographs

    /// What the reader answers when it gets these pieces, nil if it is still listening.
    private func heard(_ file: Data, pieces: Int = 32 * 1024, upTo end: Int? = nil)
        -> (answer: StillHeader?, hasAnswered: Bool, read: Int) {
        let box = Box()
        let reader = HeadReader { box.answers.append($0) }
        let end = min(end ?? file.count, file.count)
        var at = 0
        while at < end {
            let next = min(at + pieces, end)
            let isEnough = reader.append(file.subdata(in: at..<next))
            at = next
            if isEnough { break }
        }
        if at == file.count, box.answers.isEmpty { reader.complete(error: nil) }
        XCTAssertLessThanOrEqual(box.answers.count, 1)
        return (box.answers.first ?? nil, !box.answers.isEmpty, at)
    }

    private final class Box: @unchecked Sendable { var answers: [StillHeader?] = [] }

    func testAPhotographWithALongHeadIsHeardToTheEnd() throws {
        let plain = try picture(.jpeg, maker: "Maker", exposure: 0.01)
        for head in [60_000, 1_000_000, 3_000_000] {
            let file = try lengthened(plain, by: head)
            for cut in [4, 32, 64, 256].map({ $0 * 1_024 }) {
                let heard = heard(file, pieces: 4 * 1_024, upTo: cut)
                XCTAssertTrue(
                    heard.answer?.hasMake == true || !heard.hasAnswered && cut < head + 20_000,
                    "\(head) cut at \(cut): \(String(describing: heard.answer))"
                )
            }
            let whole = heard(file)
            XCTAssertEqual(whole.answer?.hasMake, true, "\(head)")
            XCTAssertEqual(whole.answer?.isScanned, false)
            // And no further than it has to.
            XCTAssertLessThan(whole.read, max(HeadReader.usual, head * 5 / 2), "\(head)")
        }
    }

    func testAPhotographWithoutAMakerSaysSoAtOnce() throws {
        let plain = try picture(.jpeg, maker: nil)
        XCTAssertEqual(heard(plain).answer, StillHeader())
        XCTAssertEqual(heard(plain).read, 32 * 1_024)
        let long = try lengthened(plain, by: 1_000_000)
        XCTAssertEqual(heard(long).answer, StillHeader())
        // Whoever never gets to the end of its head knows nothing.
        let endless = heard(try lengthened(plain, by: 5_000_000))
        XCTAssertTrue(endless.hasAnswered)
        XCTAssertNil(endless.answer)
        XCTAssertLessThanOrEqual(endless.read, HeadReader.longest)
    }

    /// The same of a file that comes in one piece.
    func testAWholeFileSaysWhatItsPiecesSay() throws {
        for maker in [nil, "Maker"] {
            let plain = try picture(.jpeg, maker: maker, exposure: maker.map { _ in 0.01 })
            let scan = try picture(.tiff, maker: maker)
            for file in [plain, try lengthened(plain, by: 1_000_000), scan] {
                XCTAssertEqual(HeadReader.header(of: file)?.hasMake, maker != nil)
                XCTAssertEqual(HeadReader.header(of: file), heard(file).answer)
            }
        }
        XCTAssertEqual(HeadReader.header(of: Data("no picture".utf8)), StillHeader())
        XCTAssertNil(HeadReader.header(of: Data(count: HeadReader.usual)))
    }

    func testAPhonesPhotographIsReadNoFurtherThanBefore() throws {
        for type in [UTType.jpeg, .heic] {
            let heard = heard(try picture(type, maker: "Maker", exposure: 0.01))
            XCTAssertEqual(heard.answer?.hasMake, true)
            XCTAssertEqual(heard.read, 32 * 1_024)
        }
    }

    func testAScanWithItsDirectoryBehindThePixels() throws {
        for maker in [nil, "Maker"] {
            let file = try picture(.tiff, maker: maker)
            XCTAssertGreaterThan(file.count, HeadReader.usual)
            XCTAssertFalse(heard(file, upTo: HeadReader.usual).hasAnswered)
            let whole = try XCTUnwrap(heard(file).answer)
            XCTAssertEqual(whole.hasMake, maker != nil)
            XCTAssertEqual(whole.isScanned, maker != nil)
        }
        let camera = try picture(.tiff, maker: "Maker", exposure: 0.01)
        XCTAssertEqual(heard(camera).answer?.isScanned, false)
        // Photos stopped in the middle, so nothing is known.
        let box = Box()
        let reader = HeadReader { box.answers.append($0) }
        _ = reader.append(camera.prefix(300_000))
        reader.complete(error: CocoaError(.fileReadUnknown))
        XCTAssertEqual(box.answers.count, 1)
        XCTAssertNil(box.answers[0])
    }

    /// 42 MB of pixels, and a directory that names a maker behind them.
    func testALargeScanTakesNoRoomInMemory() throws {
        func number(_ value: Int, _ bytes: Int) -> Data {
            Data((0..<bytes).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
        }
        let (width, height) = (4_000, 3_500)
        let pixels = width * height * 3
        let piece = Data(repeating: 90, count: 64 * 1_024)
        let end = 8 + pixels
        // Tag, kind, how many, and the value or where it is.
        let maker = Data("Scanner\0".utf8)
        let bits = end + 2 + 11 * 12 + 4 + maker.count
        let entries = [
            (0x100, 4, 1, width), (0x101, 4, 1, height), (0x102, 3, 3, bits), (0x103, 3, 1, 1),
            (0x106, 3, 1, 2), (0x10F, 2, maker.count, bits - maker.count), (0x111, 4, 1, 8),
            (0x112, 3, 1, 1), (0x115, 3, 1, 3), (0x116, 4, 1, height), (0x117, 4, 1, pixels),
        ]
        var tail = number(entries.count, 2)
        for (tag, kind, count, value) in entries {
            tail += number(tag, 2) + number(kind, 2) + number(count, 4) + number(value, 4)
        }
        tail += number(0, 4) + maker + number(8, 2) + number(8, 2) + number(8, 2)

        var scanned = StillHeader()
        (scanned.hasMake, scanned.isScanned) = (true, true)
        // What the rest of the app takes meanwhile is counted too, but not every time.
        let taken = (0..<4).map { _ in
            let box = Box()
            let reader = HeadReader { box.answers.append($0) }
            let before = footprint()
            XCTAssertFalse(reader.append(Data("II*\0".utf8) + number(end, 4)))
            var left = pixels, most = before
            while left > 0 {
                guard !reader.append(piece.prefix(left)) else { break }
                left -= min(left, piece.count)
                most = max(most, footprint())
            }
            XCTAssertEqual(left, 0, "gave up")
            XCTAssertFalse(reader.append(tail))
            reader.complete(error: nil)
            most = max(most, footprint())
            XCTAssertEqual(box.answers, [scanned])
            return most - before
        }
        XCTAssertLessThan(try XCTUnwrap(taken.min()), 8 * 1_024 * 1_024)
    }

    /// A larger one is not laid aside at all.
    func testAnEndlessScanIsLeftAlone() {
        let box = Box()
        let reader = HeadReader { box.answers.append($0) }
        XCTAssertTrue(reader.append(Data([0x4D, 0x4D, 0, 42, 0x10, 0, 0, 0]) + Data(count: 9_000)))
        XCTAssertEqual(box.answers, [nil])
    }

    func testWhatTellsAScanFromAPhotograph() throws {
        func isScan(_ exif: [CFString: Any], maker: String? = "Maker") throws -> Bool? {
            heard(try picture(.jpeg, maker: maker, exif: exif)).answer?.isScanned
        }
        let (taken, stored) = (kCGImagePropertyExifDateTimeOriginal, kCGImagePropertyExifDateTimeDigitized)
        let source = kCGImagePropertyExifFileSource
        let (day, year) = ("2026:03:07 13:00:00", "1971:06:01 12:00:00")
        XCTAssertEqual(try isScan([:]), true)
        XCTAssertEqual(try isScan([stored: day]), true)
        // Some machines write the field and leave it blank.
        XCTAssertEqual(try isScan([taken: "    :  :     :  :  "]), true)
        XCTAssertEqual(try isScan([:], maker: nil), false)
        XCTAssertEqual(try isScan([taken: day]), false)
        for shot: [CFString: Any] in [
            [kCGImagePropertyExifExposureTime: 0.01], [kCGImagePropertyExifFNumber: 2.8],
            [kCGImagePropertyExifISOSpeedRatings: [200]], [kCGImagePropertyExifFocalLength: 5.1],
        ] {
            XCTAssertEqual(try isScan(shot), false, "\(shot)")
        }
        // The file says what it is, and somebody may have written when it was taken.
        for kind in [1, 2] {
            XCTAssertEqual(try isScan([source: kind, taken: day, stored: day]), true)
            XCTAssertEqual(try isScan([source: kind, taken: year, stored: day]), false)
        }
        XCTAssertEqual(try isScan([source: 3, taken: day, stored: day]), false)
    }

    // MARK: - Films

    func testWhoRecordedAFilm() async throws {
        func named(_ keys: [String]) async throws -> Bool? {
            let place = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
            defer { try? FileManager.default.removeItem(at: place) }
            try await film(keys, at: place)
            return await FilmMaker.isNamed(in: AVURLAsset(url: place))
        }
        for keys in [
            ["com.apple.quicktime.make", "com.apple.quicktime.model"],
            ["com.android.version", "com.android.manufacturer", "com.android.model"],
            ["com.android.version", "com.android.model"],
        ] {
            let isNamed = try await named(keys)
            XCTAssertEqual(isNamed, true, "\(keys)")
        }
        let android = try await named(["com.android.version"])
        XCTAssertNil(android)
        for keys in [[], ["com.apple.quicktime.software"]] {
            let isNamed = try await named(keys)
            XCTAssertEqual(isNamed, false, "\(keys)")
        }
    }

    // MARK: - Made here

    private func picture(
        _ type: UTType, maker: String?, exposure: Double? = nil, exif: [CFString: Any] = [:]
    ) throws -> Data {
        // Noise, so that the pixels take room.
        var noise = SystemRandomNumberGenerator()
        let (width, height) = (640, 480)
        let bytes = Data((0..<width * height * 4 / 8).flatMap { _ in
            withUnsafeBytes(of: noise.next()) { Array($0) }
        })
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        let image = try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        var exif = exif
        exif[kCGImagePropertyExifExposureTime] = exposure ?? exif[kCGImagePropertyExifExposureTime]
        var tiff: [CFString: Any] = [kCGImagePropertyTIFFOrientation: 1]
        tiff[kCGImagePropertyTIFFMake] = maker
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            data, type.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, [
            kCGImagePropertyTIFFDictionary: tiff, kCGImagePropertyExifDictionary: exif,
            kCGImageDestinationLossyCompressionQuality: 0.9,
        ] as [CFString: Any] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// The same JPEG with so much more between its Exif block and its size, where editors and
    /// portraits keep what they know.
    private func lengthened(_ file: Data, by length: Int) throws -> Data {
        var at = 2
        while file[at + 1] == 0xE0 || file[at + 1] == 0xE1 {
            at += 2 + Int(file[at + 2]) << 8 + Int(file[at + 3])
        }
        var more = Data()
        while more.count < length {
            let size = min(65_000, length - more.count)
            let name = Data("http://ns.adobe.com/xmp/extension/\0".utf8)
            more += Data([0xFF, 0xE1, UInt8((size + 2) >> 8), UInt8((size + 2) & 0xFF)])
            more += size > name.count ? name + Data(repeating: 0x41, count: size - name.count)
                : Data(repeating: 0x41, count: size)
        }
        return file.prefix(at) + more + file.suffix(from: at)
    }

    private func film(_ keys: [String], at place: URL) async throws {
        let writer = try AVAssetWriter(outputURL: place, fileType: .mov)
        writer.metadata = keys.map { key in
            let item = AVMutableMetadataItem()
            item.keySpace = .quickTimeMetadata
            item.key = key as NSString
            item.value = "Something" as NSString
            return item
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
        ])
        let frames = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input, sourcePixelBufferAttributes: nil
        )
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var frame: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &frame)
        XCTAssertTrue(frames.append(try XCTUnwrap(frame), withPresentationTime: .zero))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    /// What iOS counts when it decides which app to end.
    private func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return Int(info.phys_footprint)
    }
}
