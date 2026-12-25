import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A photograph's own file, with everything private taken out of it.
///
/// What stays is a short list: the date it was taken, the camera, the exposure,
/// which way up it is. Location, names, captions, keywords, face regions, serial
/// numbers and the camera's private notes are not on it, so a field nobody has
/// heard of yet is dropped as well.
enum SharedPhotoFile {
    struct Copy {
        let data: Data
        let type: UTType
    }

    /// Without recompressing whenever the format allows it. The pixels are only
    /// encoded again when ImageIO cannot rewrite the file in place, or when
    /// doing so would lose the brightness of an HDR photograph.
    static func make(from data: Data) -> Copy? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String),
              CGImageSourceGetCount(source) > 0
        else { return nil }
        // Even a photograph that looks clean is rewritten: ImageIO does not
        // mention comments or a camera's own blocks, but it leaves them behind.
        // It also leaves the old words of a TIFF, inside the new file.
        if type != .tiff, let copy = losslessCopy(of: source, type: type) {
            let trimmed = withoutExtras(copy, type: type)
            if headroom(of: trimmed) > headroom(of: data) * 0.98 {
                return Copy(data: trimmed, type: type)
            }
        }
        // ImageIO cannot rewrite these, and encoding them again costs colours
        // or movement.
        if type == .gif || type == .webP, isClean(source) {
            return Copy(data: data, type: type)
        }
        // An encoder that cannot write one kind of gain map refuses the whole
        // file. Less bright is better than nothing.
        let maps = [kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap]
        for kinds in [maps, [maps[0]], [maps[1]], []] {
            if let copy = encodedCopy(of: source, type: type, gainMaps: kinds) {
                return copy
            }
        }
        return nil
    }

    // MARK: What may stay

    private static let kept = [
        "photoshop:DateCreated", "tiff:Make", "tiff:Model",
        "exif:ExposureTime", "exif:FNumber", "exif:ISOSpeedRatings",
        "exif:FocalLength", "exif:FocalLenIn35mmFilm", "exifEX:LensModel",
    ]
    /// How the file is built, which says nothing about whoever took it.
    private static let technical: Set<String> = [
        "tiff:Orientation", "tiff:TileLength", "tiff:TileWidth",
        "tiff:Compression", "tiff:PhotometricInterpretation",
        "tiff:ResolutionUnit", "tiff:XResolution", "tiff:YResolution",
        "exif:ColorSpace", "exif:ComponentsConfiguration", "exif:ExifVersion",
        "exif:FlashPixVersion", "exif:PixelXDimension",
        "exif:PixelYDimension", "exif:SceneCaptureType",
        // ImageIO's second spellings of the sensitivity and the time.
        "exifEX:PhotographicSensitivity", "exif:SubsecTimeOriginal",
        "iio:hasXMP", "iio:hasIIM", "photoshop:DateTimeOriginal",
    ]
    private static let technicalPrefixes = [
        "hdrgm:", "HDRGainMap:", "HDRToneMap:", "apdi:",
    ]

    static func isClean(_ source: CGImageSource) -> Bool {
        (0..<CGImageSourceGetCount(source)).allSatisfy { index in
            let properties = CGImageSourceCopyPropertiesAtIndex(
                source, index, nil
            ) as? [String: Any] ?? [:]
            let hasPrivateGroup = properties.contains { group, fields in
                if group == kCGImagePropertyIPTCDictionary as String {
                    // The date again, in the older of the two notations.
                    let names = (fields as? [String: Any] ?? [:]).keys
                    return !Set(names).isSubset(of: ["DateCreated", "TimeCreated"])
                }
                return group == kCGImagePropertyGPSDictionary as String
                    || group.hasPrefix("{Maker")
            }
            guard !hasPrivateGroup else { return false }
            guard let metadata = CGImageSourceCopyMetadataAtIndex(
                source, index, nil
            ) else { return true }
            var clean = true
            CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { path, _ in
                let path = path as String
                clean = kept.contains(path) || technical.contains(path)
                    || technicalPrefixes.contains(where: path.hasPrefix)
                return clean
            }
            return clean
        }
    }

    private static func keptMetadata(
        of source: CGImageSource, at index: Int
    ) -> CGMutableImageMetadata {
        let metadata = CGImageMetadataCreateMutable()
        if let original = CGImageSourceCopyMetadataAtIndex(source, index, nil) {
            for path in kept {
                guard let tag = CGImageMetadataCopyTagWithPath(
                    original, nil, path as CFString
                ) else { continue }
                CGImageMetadataSetTagWithPath(metadata, nil, path as CFString, tag)
            }
        }
        // Always there: ImageIO reads an empty set as "change nothing".
        CGImageMetadataSetValueWithPath(
            metadata, nil, "tiff:Orientation" as CFString,
            "\(orientation(of: source, at: index))" as CFString
        )
        return metadata
    }

    private static func orientation(of source: CGImageSource, at index: Int) -> Int {
        let properties = CGImageSourceCopyPropertiesAtIndex(
            source, index, nil
        ) as? [CFString: Any]
        return properties?[kCGImagePropertyOrientation] as? Int ?? 1
    }

    /// What ImageIO copies along without a word: notes inside a PNG, and
    /// whatever is stuck on behind a JPEG.
    private static func withoutExtras(_ data: Data, type: UTType) -> Data {
        switch type {
        case .png: withoutNotes([UInt8](data))
        case .jpeg: withoutTrailer([UInt8](data))
        default: data
        }
    }

    /// Everything a PNG needs to be drawn, and its EXIF, which is clean by now.
    private static let pngParts: Set<String> = [
        "IHDR", "PLTE", "IDAT", "IEND", "acTL", "fcTL", "fdAT", "tRNS", "eXIf",
        "cHRM", "gAMA", "iCCP", "sBIT", "sRGB", "cICP", "mDCV", "cLLI", "pHYs",
    ]

    private static func withoutNotes(_ bytes: [UInt8]) -> Data {
        var output = Data(bytes.prefix(8))
        var at = 8
        while at + 12 <= bytes.count {
            let length = bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            let end = at + 12 + length
            guard end <= bytes.count else { break }
            let kind = String(decoding: bytes[at + 4..<at + 8], as: UTF8.self)
            if pngParts.contains(kind) {
                output.append(contentsOf: bytes[at..<end])
            }
            if kind == "IEND" { break }
            at = end
        }
        return output
    }

    /// A gain map is a second JPEG right behind the first, and stays when it
    /// says nothing private. A "motion photo" keeps a whole clip there, with
    /// its sound, and some cameras a second photograph with its location.
    private static func withoutTrailer(_ bytes: [UInt8]) -> Data {
        guard var end = endOfJPEG(bytes, from: 0) else { return Data(bytes) }
        while let next = bytes[end...].firstIndex(where: { $0 != 0 }),
              let nextEnd = endOfJPEG(bytes, from: next),
              let source = CGImageSourceCreateWithData(
                  Data(bytes[next..<nextEnd]) as CFData, nil
              ), isClean(source) {
            end = nextEnd
        }
        return Data(bytes[..<end])
    }

    private static func endOfJPEG(_ bytes: [UInt8], from start: Int) -> Int? {
        guard start + 3 < bytes.count,
              bytes[start] == 0xFF, bytes[start + 1] == 0xD8 else { return nil }
        var at = start + 2
        while at + 1 < bytes.count {
            // Between blocks is the picture itself, where FF never stands alone.
            guard bytes[at] == 0xFF else { at += 1; continue }
            switch bytes[at + 1] {
            case 0xD9: return at + 2
            case 0xFF: at += 1
            case 0x00, 0x01, 0xD0...0xD7: at += 2
            default:
                guard at + 3 < bytes.count else { return nil }
                at += 2 + Int(bytes[at + 2]) << 8 + Int(bytes[at + 3])
            }
        }
        return nil
    }

    // MARK: Two ways to write it

    private static func losslessCopy(
        of source: CGImageSource, type: UTType
    ) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, type.identifier as CFString, 1, nil
        ) else { return nil }
        // Leaving the old XMP in place keeps its city names in a HEIC, so it is
        // excluded, and the short list is written instead of merged.
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: keptMetadata(
                of: source, at: CGImageSourceGetPrimaryImageIndex(source)
            ),
            kCGImageDestinationMergeMetadata: false,
            kCGImageMetadataShouldExcludeXMP: true,
            kCGImageMetadataShouldExcludeGPS: true,
        ]
        guard CGImageDestinationCopyImageSource(
            destination, source, options as CFDictionary, nil
        ), let copy = CGImageSourceCreateWithData(output as CFData, nil),
           isClean(copy) else { return nil }
        return output as Data
    }

    private static func encodedCopy(
        of source: CGImageSource, type: UTType, gainMaps: [CFString]
    ) -> Copy? {
        // Only these come out as they went in. Everything else, raw files
        // included, becomes a HEIC that every iPhone app can open.
        let keepsType = [.heic, .jpeg, .png, .gif, .tiff].contains(type)
        let outputType = keepsType ? type : .heic
        let animated = type == .gif && CGImageSourceGetCount(source) > 1
        let primary = CGImageSourceGetPrimaryImageIndex(source)
        let indices = animated
            ? Array(0..<CGImageSourceGetCount(source)) : [primary]

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, outputType.identifier as CFString, indices.count, nil
        ) else { return nil }
        if animated {
            CGImageDestinationSetProperties(destination, [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFLoopCount: 0,
                ],
            ] as CFDictionary)
        }
        for index in indices {
            guard var image = CGImageSourceCreateImageAtIndex(source, index, [
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary) else { return nil }
            if type == .jpeg, !gainMaps.isEmpty { image = drawn(image) }
            let properties = CGImageSourceCopyPropertiesAtIndex(
                source, index, nil
            ) as? [CFString: Any] ?? [:]
            var options: [CFString: Any] = [
                kCGImageDestinationLossyCompressionQuality: 0.95,
                kCGImagePropertyOrientation: orientation(of: source, at: index),
            ]
            if animated,
               let gif = properties[kCGImagePropertyGIFDictionary]
                   as? [CFString: Any] {
                options[kCGImagePropertyGIFDictionary] = gif
            }
            if CGImageSourceCopyAuxiliaryDataInfoAtIndex(
                source, index, kCGImageAuxiliaryDataTypeHDRGainMap
            ) != nil, let brightness = gainMapBrightness(in: properties) {
                options[kCGImagePropertyMakerAppleDictionary] = brightness
            }
            CGImageDestinationAddImageAndMetadata(
                destination, image, keptMetadata(of: source, at: index),
                options as CFDictionary
            )
            guard !animated else { continue }
            for kind in gainMaps {
                guard let map = CGImageSourceCopyAuxiliaryDataInfoAtIndex(
                    source, index, kind
                ) else { continue }
                CGImageDestinationAddAuxiliaryDataInfo(destination, kind, map)
            }
        }
        guard CGImageDestinationFinalize(destination) else { return nil }
        return Copy(data: output as Data, type: outputType)
    }

    /// Handed a JPEG as it was decoded, together with its gain map, ImageIO can
    /// write the photograph grey and too narrow. Drawn once, it stays itself.
    private static func drawn(_ image: CGImage) -> CGImage {
        guard let space = image.colorSpace, let context = CGContext(
            data: nil, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return image }
        context.draw(image, in: CGRect(
            x: 0, y: 0, width: image.width, height: image.height
        ))
        return context.makeImage() ?? image
    }

    // MARK: HDR

    /// Two numbers in the camera's private notes say how bright an iPhone's own
    /// gain map gets. They are the only notes that travel, and only when the
    /// photograph would turn dull without them.
    private static func gainMapBrightness(
        in properties: [CFString: Any]
    ) -> [String: Any]? {
        guard let notes = properties[kCGImagePropertyMakerAppleDictionary]
            as? [String: Any] else { return nil }
        let brightness = notes.filter { ["33", "48"].contains($0.key) }
        return brightness.isEmpty ? nil : brightness
    }

    private static func headroom(of data: Data) -> Float {
        CIImage(data: data, options: [.expandToHDR: true])?.contentHeadroom ?? 1
    }
}
