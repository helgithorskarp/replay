#if DEBUG
@preconcurrency import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Replay

/// Ten kinds of files a camera roll holds, sent through what the share button does, and
/// each compared with the photograph it came from: its size, its colours, its
/// brightness, and that nobody can tell from it where it was taken.
///
/// The files are drawn here, the way iPhones build them. The pictures are read back with
/// Core Image and Image I/O and never with the code that wrote them.
final class SharedFilesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws { folder = try ShareFolder.make() }
    override func tearDown() { folder.map(ShareFolder.remove) }

    private struct Kind {
        let name: String
        let files: [(String, Data)]
    }

    func testTenKindsArriveAsTheyAreAndFromNowhere() async throws {
        var wrong: [String] = [], numbers: [String] = [], files = 0
        for kind in try Self.kinds() {
            var worst = 0.0
            if kind.files.isEmpty { wrong.append("\(kind.name): could not be made here") }
            for (which, original) in kind.files {
                files += 1
                let name = "\(kind.name), \(which)"
                do {
                    let sent = try await ExportService().export(
                        [.photo(assetID: "a")], from: Roll(photo: original),
                        named: "\(files)", into: folder
                    )
                    let copy = try Data(contentsOf: try XCTUnwrap(sent.first))
                    let (faults, away) = try Self.compare(copy, with: original)
                    worst = max(worst, away)
                    wrong += faults.map { "\(name): \($0)" }
                } catch {
                    wrong.append("\(name): nothing was sent (\(error))")
                }
            }
            numbers.append("\(kind.files.count) \(kind.name) \(String(format: "%.1f", worst))")
        }
        files += 1
        wrong += try await clipFaults().map { "clip: \($0)" }
        numbers.append("clip")
        XCTAssertEqual(numbers.count, 10)
        Self.tell(
            wrong, "\(numbers.count) kinds, \(files) files, colours off by at most (of 255): "
                + numbers.joined(separator: ", ")
        )
        for fault in wrong { XCTFail(fault) }
    }

    /// The one line a machine reads.
    private static func tell(_ wrong: [String], _ counted: String) {
        let what = wrong.isEmpty ? "" : "\(wrong.count) faults: \(wrong.prefix(4).joined(separator: "; ")). "
        let line = "MACHINE A23 \(wrong.isEmpty ? "green" : "red") | \(what)\(counted)\n"
        print(line)
        guard let out = ProcessInfo.processInfo.environment["PLAYER_OUT"], !out.isEmpty else { return }
        try? Data(line.utf8).write(to: URL(filePath: out + "/files.log"))
    }

    // MARK: Compared by numbers

    /// What differs, and how far the colours are off on average.
    private static func compare(_ copy: Data, with original: Data) throws -> ([String], Double) {
        var faults: [String] = []
        let was = try picture(original), sent = try picture(copy)
        if was.size != sent.size {
            faults.append(
                "\(Int(sent.size.width)) by \(Int(sent.size.height)) and was "
                    + "\(Int(was.size.width)) by \(Int(was.size.height))"
            )
        }
        let away = zip(was.pixels, sent.pixels).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) }
            / Double(max(1, was.pixels.count))
        if away > 3 { faults.append(String(format: "colours off by %.0f of 255", away)) }
        let worst = worstPatch(was, sent)
        if worst > 24 { faults.append(String(format: "a part of it is off by %.0f of 255", worst)) }
        // How bright a raw file may be shown is a guess of whoever develops it.
        let isRaw = CGImageSourceCreateWithData(original as CFData, nil).flatMap(CGImageSourceGetType)
            .flatMap { UTType($0 as String) }?.conforms(to: .rawImage) == true
        let bright = headroom(original), after = headroom(copy)
        if !isRaw, bright > 1.05, after < bright * 0.95 {
            faults.append(String(format: "brightness %.1f and was %.1f", after, bright))
        }
        return (faults + places(in: copy), away)
    }

    private struct Picture {
        /// Upright, in the pixels of the file.
        let size: CGSize
        /// 96 by 96, red, green, blue, in sRGB, however large and wide the file is.
        let pixels: [UInt8]
        static let side = 96
    }

    private static func picture(_ data: Data) throws -> Picture {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil), "no picture")
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        // The pixels themselves, and not what the file says of them.
        let whole = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, index, nil), "no pixels")
        let turned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        let size = turned
            ? CGSize(width: whole.height, height: whole.width)
            : CGSize(width: whole.width, height: whole.height)
        let small = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(source, index, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1_200,
        ] as CFDictionary), "no thumbnail")
        let side = Picture.side
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
            context?.interpolationQuality = .high
            context?.draw(small, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return Picture(size: size, pixels: bytes.enumerated().filter { $0.offset % 4 != 3 }.map(\.element))
    }

    /// The worst of 64 fields: a corner that is missing is little on average.
    private static func worstPatch(_ a: Picture, _ b: Picture) -> Double {
        let side = Picture.side, patch = side / 8
        var worst = 0.0
        for top in stride(from: 0, to: side, by: patch) {
            for left in stride(from: 0, to: side, by: patch) {
                var sum = 0.0
                for y in top..<top + patch {
                    for x in left..<left + patch {
                        for c in 0..<3 {
                            let at = (y * side + x) * 3 + c
                            sum += abs(Double(a.pixels[at]) - Double(b.pixels[at]))
                        }
                    }
                }
                worst = max(worst, sum / Double(patch * patch * 3))
            }
        }
        return worst
    }

    private static func headroom(_ data: Data) -> Double {
        Double(CIImage(data: data, options: [.expandToHDR: true])?.contentHeadroom ?? 1)
    }

    /// Everything Image I/O can read out of any picture in the file, and every byte.
    private static func places(in data: Data) -> [String] {
        var found: Set<String> = []
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            for index in 0..<max(1, CGImageSourceGetCount(source)) {
                let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any] ?? [:]
                if properties[kCGImagePropertyGPSDictionary as String] != nil { found.insert("a place in the file") }
                guard let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil) else { continue }
                CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { path, _ in
                    let path = (path as String).lowercased()
                    if ["gps", "city", "location", "country"].contains(where: path.contains) {
                        found.insert("a place in \(path)")
                    }
                    return true
                }
            }
        }
        for word in words where data.range(of: Data(word.utf8)) != nil { found.insert("\(word) in the bytes") }
        // Degrees and minutes as a camera writes them, both ways round.
        for number in [degrees, degrees.turnedRound] where data.range(of: Data(number)) != nil {
            found.insert("the degrees in the bytes")
        }
        return found.sorted()
    }

    private static let words = ["NOWHERETOWN", "SOMEBODY", "CONTENTID"]
    /// 57 degrees and 34 minutes, each over one.
    private static let degrees: [UInt8] = [0, 0, 0, 57, 0, 0, 0, 1, 0, 0, 0, 34, 0, 0, 0, 1]

    // MARK: The clip

    private func clipFaults() async throws -> [String] {
        let original = folder.appending(path: "original.mov")
        try await ShareExportTests.makeClip(at: original)
        let files = try await ExportService().export(
            [.clip(assetID: "a")], from: Roll(clip: original), named: "clip", into: folder
        )
        let was = AVURLAsset(url: original), sent = AVURLAsset(url: try XCTUnwrap(files.first))
        var faults: [String] = []
        let bytes = try Data(contentsOf: sent.url)
        for word in ["+10.5000", "+020.2500"] where bytes.range(of: Data(word.utf8)) != nil {
            faults.append("a place in the bytes")
        }
        for (one, name) in [(AVMediaType.video, "picture"), (.audio, "sound")] {
            let a = try await was.loadTracks(withMediaType: one).count
            let b = try await sent.loadTracks(withMediaType: one).count
            if a != b { faults.append("\(b) times \(name) and had \(a)") }
        }
        let long = try await was.load(.duration).seconds, now = try await sent.load(.duration).seconds
        if abs(long - now) > 0.1 { faults.append("\(now) s and was \(long) s") }
        for second in [0.2, 1.0, 1.8] {
            let a = try await Self.frame(of: was, at: second), b = try await Self.frame(of: sent, at: second)
            if a.size != b.size { faults.append("\(b.size) and was \(a.size)") }
            if Self.worstPatch(a, b) > 12 { faults.append("other colours after \(second) s") }
        }
        return faults
    }

    private static func frame(of asset: AVAsset, at second: Double) async throws -> Picture {
        let reader = AVAssetImageGenerator(asset: asset)
        reader.appliesPreferredTrackTransform = true
        reader.requestedTimeToleranceBefore = .zero
        reader.requestedTimeToleranceAfter = .zero
        let image = try await reader.image(at: CMTime(seconds: second, preferredTimescale: 600)).image
        let data = NSMutableData()
        let file = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(file))
        return try picture(data as Data)
    }

    // MARK: Nine kinds of photographs

    private static func kinds() throws -> [Kind] {
        let camera = CGSize(width: 4_032, height: 3_024), front = CGSize(width: 3_088, height: 2_316)
        var maps: [(String, Data)] = []
        for (size, turn) in [(camera, 6), (camera, 1), (front, 6), (CGSize(width: 2_013, height: 1_509), 1)] {
            for isApple in [true, false] {
                guard let file = try withBrightness(size, turn: turn, isApple: isApple) else { continue }
                maps.append(("\(Int(size.width)) wide, turned \(turn), \(isApple ? "Apple" : "ISO") map", file))
            }
        }
        var raw = [("the JPEG", try file(.jpeg, camera, turn: 6, notes: ["17": "CONTENTID"]))]
        // Whoever has only the raw file of a photograph sends that one.
        let negative = negative()
        if let source = CGImageSourceCreateWithData(negative as CFData, nil),
           CGImageSourceCreateImageAtIndex(source, 0, nil) != nil { raw.append(("the raw file", negative)) }
        return [
            Kind(name: "HEIC", files: [
                ("upright", try file(.heic, camera, turn: 6)), ("lying", try file(.heic, camera)),
            ]),
            Kind(name: "JPEG", files: [
                ("upright", try file(.jpeg, camera, turn: 6)), ("on its head", try file(.jpeg, camera, turn: 3)),
            ]),
            Kind(name: "JPEG with a brightness map", files: maps),
            Kind(name: "PNG", files: [("of a screen", try file(.png, CGSize(width: 1_179, height: 2_556)))]),
            Kind(name: "RAW with JPEG", files: raw),
            Kind(name: "Live Photo", files: [
                ("its still", try file(.heic, camera, turn: 6, notes: ["17": "CONTENTID"])),
            ]),
            // Photos writes an edited one anew, upright, and keeps all that was said of it.
            Kind(name: "edited", files: [("cropped", try file(.jpeg, CGSize(width: 2_731, height: 1_987)))]),
            Kind(name: "portrait", files: [("with its cut-out", try file(.heic, front, turn: 6, hasMatte: true))]),
            Kind(name: "panorama", files: [("lying", try file(.heic, CGSize(width: 9_016, height: 1_804)))]),
        ]
    }

    /// No field of it is like its neighbour, and none is grey.
    private static func drawing(_ size: CGSize) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3)),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        for row in 0..<6 {
            for column in 0..<8 {
                context.setFillColor(CGColor(
                    red: CGFloat(column) / 7, green: 0.15 + 0.7 * CGFloat((row * 5 + column * 3) % 7) / 6,
                    blue: CGFloat(row) / 5, alpha: 1
                ))
                context.fill(CGRect(
                    x: size.width * CGFloat(column) / 8, y: size.height * CGFloat(row) / 6,
                    width: size.width / 8 + 1, height: size.height / 6 + 1
                ))
            }
        }
        return try XCTUnwrap(context.makeImage())
    }

    private static func told(turn: Int, notes: [String: Any]) -> [String: Any] {
        [
            "Orientation": turn,
            "{GPS}": ["Latitude": 57.5700943, "LatitudeRef": "N", "Longitude": 20.25, "LongitudeRef": "E"],
            "{Exif}": ["DateTimeOriginal": "2001:02:03 04:05:06", "UserComment": "SOMEBODY"],
            "{TIFF}": ["Make": "Apple", "Model": "iPhone", "Orientation": turn, "Artist": "SOMEBODY"],
            "{IPTC}": ["City": "NOWHERETOWN", "Byline": ["SOMEBODY"]],
            "{MakerApple}": notes,
        ]
    }

    private static func file(
        _ type: UTType, _ size: CGSize, turn: Int = 1, notes: [String: Any] = [:], hasMatte: Bool = false
    ) throws -> Data {
        let output = NSMutableData()
        let file = try XCTUnwrap(CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, try drawing(size), told(turn: turn, notes: notes) as CFDictionary)
        if hasMatte {
            let width = 768, height = 576
            CGImageDestinationAddAuxiliaryDataInfo(file, kCGImageAuxiliaryDataTypePortraitEffectsMatte, [
                kCGImageAuxiliaryDataInfoData: Data((0..<width * height).map { UInt8($0 % width / 4) }),
                kCGImageAuxiliaryDataInfoDataDescription: [
                    "Width": width, "Height": height, "BytesPerRow": width,
                    "PixelFormat": kCVPixelFormatType_OneComponent8,
                ] as [String: Any],
            ] as CFDictionary)
        }
        guard CGImageDestinationFinalize(file) else { throw ShareError.failed }
        return output as Data
    }

    /// Nil where this system cannot write such a map: a simulator only reads ISO's.
    private static func withBrightness(_ size: CGSize, turn: Int, isApple: Bool) throws -> Data? {
        let base = CIImage(cgImage: try drawing(size))
            .settingProperties(told(turn: turn, notes: ["33": 1.01, "48": 0.009]))
        let sun = CGRect(x: size.width * 0.6, y: size.height * 0.6, width: size.width / 5, height: size.height / 5)
        let options: [CIImageRepresentationOption: Any]
        if isApple {
            let half = CGAffineTransform(scaleX: 0.5, y: 0.5)
            options = [.hdrGainMapImage: CIImage(color: .white).cropped(to: sun.applying(half).integral)
                .composited(over: CIImage(color: .black).cropped(
                    to: CGRect(origin: .zero, size: size).applying(half).integral
                ))]
        } else {
            let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3))
            let light = try XCTUnwrap(CIColor(red: 3, green: 2.5, blue: 2, colorSpace: space))
            options = [.hdrImage: CIImage(color: light).cropped(to: sun).composited(over: base)]
        }
        let data = CIContext().jpegRepresentation(
            of: base, colorSpace: try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3)), options: options
        )
        return data.flatMap { headroom($0) > 1.5 ? $0 : nil }
    }

    /// A small digital negative: sixteen bits of red, green and blue for every pixel, and
    /// where it was taken.
    private static func negative() -> Data {
        let width = 640, height = 480
        func bytes(_ value: Int, _ count: Int) -> [UInt8] {
            (0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        }
        func ratios(_ values: [(Int, Int)]) -> [UInt8] {
            values.flatMap { bytes($0.0, 4) + bytes($0.1, 4) }
        }
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height * 6)
        for y in 0..<height {
            for x in 0..<width {
                pixels += bytes(x * 40_000 / width, 2)
                pixels += bytes(9_000 + (x / 80 + y / 80) % 5 * 6_000, 2)
                pixels += bytes(y * 40_000 / height, 2)
            }
        }
        struct Tag {
            let id: Int, kind: Int, count: Int
            var value: [UInt8]
        }
        let make = Array("Apple\0".utf8), model = Array("iPhone\0\0".utf8)
        let matrix = [(6, 10), (-2, 10), (-1, 10), (-5, 10), (13, 10), (2, 10), (-1, 10), (2, 10), (6, 10)]
        var main = [
            Tag(id: 254, kind: 4, count: 1, value: bytes(0, 4)),
            Tag(id: 256, kind: 4, count: 1, value: bytes(width, 4)),
            Tag(id: 257, kind: 4, count: 1, value: bytes(height, 4)),
            Tag(id: 258, kind: 3, count: 3, value: bytes(16, 2) + bytes(16, 2) + bytes(16, 2)),
            Tag(id: 259, kind: 3, count: 1, value: bytes(1, 2)),
            Tag(id: 262, kind: 3, count: 1, value: bytes(34_892, 2)),
            Tag(id: 271, kind: 2, count: make.count, value: make),
            Tag(id: 272, kind: 2, count: model.count, value: model),
            Tag(id: 273, kind: 4, count: 1, value: []),
            Tag(id: 274, kind: 3, count: 1, value: bytes(1, 2)),
            Tag(id: 277, kind: 3, count: 1, value: bytes(3, 2)),
            Tag(id: 278, kind: 4, count: 1, value: bytes(height, 4)),
            Tag(id: 279, kind: 4, count: 1, value: bytes(pixels.count, 4)),
            Tag(id: 284, kind: 3, count: 1, value: bytes(1, 2)),
            Tag(id: 34_853, kind: 4, count: 1, value: []),
            Tag(id: 50_706, kind: 1, count: 4, value: [1, 4, 0, 0]),
            Tag(id: 50_707, kind: 1, count: 4, value: [1, 1, 0, 0]),
            Tag(id: 50_708, kind: 2, count: model.count, value: model),
            Tag(id: 50_717, kind: 4, count: 1, value: bytes(65_535, 4)),
            Tag(id: 50_721, kind: 10, count: 9, value: ratios(matrix)),
            Tag(id: 50_728, kind: 5, count: 3, value: ratios([(1, 1), (1, 1), (1, 1)])),
            Tag(id: 50_778, kind: 3, count: 1, value: bytes(21, 2)),
        ]
        let place = [
            Tag(id: 1, kind: 2, count: 2, value: [78, 0]),
            Tag(id: 2, kind: 5, count: 3, value: ratios([(57, 1), (34, 1), (1_234, 100)])),
            Tag(id: 3, kind: 2, count: 2, value: [69, 0]),
            Tag(id: 4, kind: 5, count: 3, value: ratios([(20, 1), (15, 1), (0, 1)])),
        ]
        func size(_ tags: [Tag]) -> Int { 2 + tags.count * 12 + 4 }
        let placeAt = 8 + size(main), restAt = placeAt + size(place)
        let long = (main + place).map(\.value.count).filter { $0 > 4 }.reduce(0, +)
        for index in main.indices {
            if main[index].id == 273 { main[index].value = bytes(restAt + long, 4) }
            if main[index].id == 34_853 { main[index].value = bytes(placeAt, 4) }
        }
        var rest: [UInt8] = []
        func table(_ tags: [Tag]) -> [UInt8] {
            var table = bytes(tags.count, 2)
            for tag in tags {
                table += bytes(tag.id, 2) + bytes(tag.kind, 2) + bytes(tag.count, 4)
                if tag.value.count <= 4 {
                    table += tag.value + [UInt8](repeating: 0, count: 4 - tag.value.count)
                } else {
                    table += bytes(restAt + rest.count, 4)
                    rest += tag.value
                }
            }
            return table + bytes(0, 4)
        }
        let first = table(main), second = table(place)
        return Data([0x49, 0x49, 42, 0] + bytes(8, 4) + first + second + rest + pixels)
    }
}

private extension [UInt8] {
    /// Every number of four bytes, from the other end.
    var turnedRound: [UInt8] {
        stride(from: 0, to: count, by: 4).flatMap { self[$0..<$0 + 4].reversed() }
    }
}

/// A camera roll with one thing in it.
private struct Roll: ShareSource {
    var photo: Data?
    var clip: URL?

    func sharedPhoto(assetID: String, progress: @escaping ShareSource.Progress) async throws -> Data {
        guard let photo else { throw ShareError.gone }
        return photo
    }

    func sharedClip(assetID: String, progress: @escaping ShareSource.Progress) async throws -> SharedClip {
        guard let clip else { throw ShareError.gone }
        return SharedClip(asset: AVURLAsset(url: clip))
    }

    func sharedPicture(
        assetID: String, longestSide: Double, progress: @escaping ShareSource.Progress
    ) async throws -> CGImage { throw ShareError.gone }
}
#endif
