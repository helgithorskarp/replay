import CoreImage
import Foundation
import ImageIO
import ReplayCore
import UniformTypeIdentifiers

/// A photograph's own file, with everything private taken out of it.
///
/// What stays is a short list: the date it was taken and its time zone, the camera,
/// the exposure, which way up it is. Location, names, captions, keywords, face regions, serial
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
    ///
    /// - Parameter day: when it was taken, as the library has it. Somebody may have put that
    ///   right, and Photos does not write it into the file.
    static func make(from data: Data, taken day: (date: Date, zone: TimeZone)? = nil) -> Copy? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String),
              CGImageSourceGetCount(source) > 0
        else { return nil }
        let date = day.flatMap { correctedDate(of: source, to: $0.date, in: $0.zone) }
        // Even a photograph that looks clean is rewritten: ImageIO does not
        // mention comments or a camera's own blocks, but it leaves them behind.
        // It also leaves the old words of a TIFF, inside the new file.
        // A PNG keeps its old date beside the new one.
        if type != .tiff, type != .png || date == nil, let copy = losslessCopy(of: source, data: data, type: type, date: date) {
            let trimmed = type == .png ? withoutNotes([UInt8](copy)) : copy
            if headroom(of: trimmed) > headroom(of: data) * 0.98 {
                return Copy(data: trimmed, type: type)
            }
        }
        // ImageIO cannot rewrite these, and encoding them again costs colours
        // or movement.
        let plain = type == .gif ? withoutComments([UInt8](data)) : data
        if type == .gif || type == .webP && !hasPreview(data),
           let result = CGImageSourceCreateWithData(plain as CFData, nil), isClean(result),
           CGImageSourceGetCount(result) == CGImageSourceGetCount(source) {
            return Copy(data: plain, type: type)
        }
        // An encoder that cannot write one kind of gain map refuses the whole
        // file. Less bright is better than nothing.
        let maps = [kCGImageAuxiliaryDataTypeHDRGainMap, kCGImageAuxiliaryDataTypeISOGainMap]
        for kinds in [maps, [maps[0]], [maps[1]], []] {
            if let copy = encodedCopy(of: source, type: type, gainMaps: kinds, date: date) {
                return copy
            }
        }
        return nil
    }

    // MARK: What may stay

    private static let taken = "photoshop:DateCreated", takenOffset = "exif:OffsetTimeOriginal"
    /// Photos reads the hour in the zone beside it, or else in that of whoever saves the file.
    private static let dates = [taken, takenOffset, "exif:OffsetTimeDigitized", "exif:OffsetTime"]
    private static let kept = dates + [
        "tiff:Make", "tiff:Model",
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

    /// What to write in place of the file's own date, if somebody put it right in Photos.
    ///
    /// Without a zone in the file Photos took its hour for one of some zone, and nobody knows
    /// which. So a date that any zone explains is left as it is, and so is a file without one.
    private static func correctedDate(
        of source: CGImageSource, to date: Date, in zone: TimeZone
    ) -> [String: String]? {
        let properties = CGImageSourceCopyPropertiesAtIndex(
            source, CGImageSourceGetPrimaryImageIndex(source), nil
        ) as? [CFString: Any]
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = .gmt
        clock.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let words = exif[kCGImagePropertyExifDateTimeOriginal] as? String,
              let hour = clock.date(from: words) else { return nil }
        let original = kCGImagePropertyExifOffsetTimeOriginal
        let own = exif[original].flatMap { HeaderClock.minutes(exif: [original: $0]) }.map { $0 * 60 }
        // How far ahead of Greenwich its clock was, if the library is right.
        let ahead = hour.timeIntervalSince(date), quarter = (ahead / 900).rounded() * 900
        let isExplained = own.map { abs(ahead - Double($0)) < 60 }
            ?? (abs(ahead - quarter) < 60 && (-12 * 3_600...14 * 3_600).contains(quarter))
        guard !isExplained else { return nil }
        // The zone of its place, or that of the phone. Where that was not the one of the
        // file, the file knows better where it was taken.
        var seconds = zone.secondsFromGMT(for: date)
        if let own, zone.secondsFromGMT(for: hour.addingTimeInterval(-Double(own))) != own { seconds = own }
        clock.timeZone = TimeZone(secondsFromGMT: seconds / 60 * 60)
        clock.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let written = clock.string(from: date)
        clock.dateFormat = "xxx"
        return [taken: written, takenOffset: clock.string(from: date)]
    }

    private static func keptMetadata(
        of source: CGImageSource, at index: Int, date: [String: String]?
    ) -> CGMutableImageMetadata {
        let metadata = CGImageMetadataCreateMutable()
        if let original = CGImageSourceCopyMetadataAtIndex(source, index, nil) {
            for path in kept where date == nil || !dates.contains(path) {
                guard let tag = CGImageMetadataCopyTagWithPath(
                    original, nil, path as CFString
                ) else { continue }
                CGImageMetadataSetTagWithPath(metadata, nil, path as CFString, tag)
            }
        }
        for (path, words) in date ?? [:] {
            CGImageMetadataSetValueWithPath(metadata, nil, path as CFString, words as CFString)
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

    /// A GIF as it was, without what nobody sees: comments, text that no viewer
    /// draws, the blocks of a program, and whatever stands behind the end.
    private static func withoutComments(_ bytes: [UInt8]) -> Data {
        guard bytes.count > 13 else { return Data(bytes) }
        func colours(_ flags: UInt8) -> Int { flags < 0x80 ? 0 : 6 << Int(flags & 7) }
        // How often it repeats, and what its colours mean.
        let known = ["NETSCAPE2.0", "ANIMEXTS1.0", "ICCRGBG1012"].map { Array($0.utf8) }
        var at = min(13 + colours(bytes[10]), bytes.count)
        var output = Data(bytes[..<at])
        while at + 10 < bytes.count, bytes[at] == 0x2C || bytes[at] == 0x21 {
            let start = at, isPicture = bytes[at] == 0x2C
            at += isPicture ? 11 + colours(bytes[at + 9]) : 2
            while at < bytes.count, bytes[at] != 0 { at += 1 + Int(bytes[at]) }
            at = min(at + 1, bytes.count)
            if isPicture || bytes[start + 1] == 0xF9 || bytes[start + 1] == 0xFF
                && known.contains(where: bytes[(start + 3)...].starts) {
                output.append(contentsOf: bytes[start..<at])
            }
        }
        return output + [0x3B]
    }

    /// The notes of a WebP stand behind its picture, and a preview in them is a JPEG.
    private static func hasPreview(_ data: Data) -> Bool {
        guard let notes = data.range(of: Data("EXIF".utf8)) else { return false }
        return data[notes.upperBound...].range(of: Data([0xFF, 0xD8, 0xFF])) != nil
    }

    /// Editors leave small previews in a JPEG: in its EXIF, in blocks of their
    /// own, or as a second photograph behind the first. Those can show what was
    /// cropped away and say where. They are overwritten and not cut out, because
    /// a gain map is found by counting bytes.
    ///
    /// A gain map is a second JPEG behind the first, and stays when it says
    /// nothing private. A "motion photo" keeps a whole clip there, with its
    /// sound, and some cameras a second photograph with its location.
    private static func withoutPreviews(_ data: Data) -> Data? {
        var bytes = [UInt8](data)
        guard let first = endOfJPEG(bytes, from: 0) else { return nil }
        var end = first, at = first
        while let next = bytes[at...].firstIndex(where: { $0 != 0 }),
              let nextEnd = endOfJPEG(bytes, from: next) {
            at = nextEnd
            if emptyBlocks(of: &bytes, from: next, hasGainMap: false),
               let map = CGImageSourceCreateWithData(Data(bytes[next..<at]) as CFData, nil), isClean(map) {
                end = at
            } else {
                for index in next..<at { bytes[index] = 0 }
            }
        }
        _ = emptyBlocks(of: &bytes, from: 0, hasGainMap: end > first)
        return Data(bytes[..<end])
    }

    /// Turns every block that the picture does not need into an empty comment of
    /// the same length. Says whether this JPEG is a gain map: the photograph
    /// names its map too, but only the map has the numbers.
    private static func emptyBlocks(
        of bytes: inout [UInt8], from start: Int, hasGainMap: Bool
    ) -> Bool {
        var blocks: [Range<Int>] = [], isGainMap = false
        _ = endOfJPEG(bytes, from: start) { blocks.append($0) }
        for block in blocks {
            let marker = bytes[block.lowerBound + 1], body = Data(bytes[block].dropFirst(4))
            guard (0xE0...0xEF).contains(marker) || marker == 0xFE else { continue }
            func starts(_ word: String) -> Bool { body.starts(with: Data(word.utf8)) }
            let isStandard = starts("urn:iso:std:iso:ts:21496")
            let hasNumbers = isStandard && body.count > 36
                || body.range(of: Data("GainMapMax".utf8)) != nil
                || body.range(of: Data("aux:hdrgainmap".utf8)) != nil
            isGainMap = isGainMap || hasNumbers
            // The two numbers behind twelve others are the size of a preview.
            if marker == 0xE0, starts("JFIF"), body.dropFirst(12).prefix(2).contains(0) { continue }
            if marker == 0xE2, isStandard || starts("ICC_PROFILE") || hasGainMap && starts("MPF") { continue }
            if marker == 0xE1 && hasNumbers && !starts("Exif") || marker == 0xEE && starts("Adobe") { continue }
            bytes[block.lowerBound + 1] = 0xFE
            for index in block.dropFirst(4) { bytes[index] = 0 }
        }
        return isGainMap
    }

    private static func endOfJPEG(
        _ bytes: [UInt8], from start: Int, block: (Range<Int>) -> Void = { _ in }
    ) -> Int? {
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
                let next = at + 2 + Int(bytes[at + 2]) << 8 + Int(bytes[at + 3])
                guard next >= at + 4, next <= bytes.count else { return nil }
                block(at..<next)
                at = next
            }
        }
        return nil
    }

    // MARK: Two ways to write it

    private static func losslessCopy(
        of source: CGImageSource, data: Data, type: UTType, date: [String: String]?
    ) -> Data? {
        // The short list comes from the photograph as it was, all else from this one.
        guard let plain = type == .jpeg ? withoutPreviews(data) : data,
              let picture = CGImageSourceCreateWithData(plain as CFData, nil) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, type.identifier as CFString, 1, nil
        ) else { return nil }
        // Leaving the old XMP in place keeps its city names in a HEIC, so it is
        // excluded, and the short list is written instead of merged.
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: keptMetadata(
                of: source, at: CGImageSourceGetPrimaryImageIndex(source), date: date
            ),
            kCGImageDestinationMergeMetadata: false,
            kCGImageMetadataShouldExcludeXMP: true,
            kCGImageMetadataShouldExcludeGPS: true,
        ]
        guard CGImageDestinationCopyImageSource(
            destination, picture, options as CFDictionary, nil
        ), let copy = CGImageSourceCreateWithData(output as CFData, nil),
           isClean(copy) else { return nil }
        return output as Data
    }

    private static func encodedCopy(
        of source: CGImageSource, type: UTType, gainMaps: [CFString], date: [String: String]?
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
                destination, image, keptMetadata(of: source, at: index, date: date),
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
