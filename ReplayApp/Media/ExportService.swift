@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Photos
import ReplayCore
import SwiftUI
import UniformTypeIdentifiers

/// One thing that leaves the app. Each becomes one file.
enum ShareItem: Sendable, Equatable {
    /// The photograph's own file, full size.
    case photo(assetID: String)
    /// The whole clip, at its own speed, with its own sound.
    case clip(assetID: String)
    /// Several photographs as one picture, laid out as on screen.
    case page(SharedPage)
    /// The page with its words and the name of the app.
    case post(SharedPost)

    var assetIDs: [String] {
        switch self {
        case let .photo(id), let .clip(id): [id]
        case let .page(page): page.pictures.map(\.assetID)
        case let .post(post): post.page.pictures.map(\.assetID)
        }
    }
}

/// A page of several photographs, in the points the feed drew it in.
struct SharedPage: Sendable, Equatable {
    let pictures: [PagePicture]
    /// What shows between the photographs.
    let mount: PlateColor

    /// The smallest box that holds every photograph. The page around it, and
    /// everything written there, stays behind.
    var bounds: CGRect {
        pictures.reduce(CGRect.null) {
            $0.union(CGRect(x: $1.x, y: $1.y, width: $1.width, height: $1.height))
        }
    }
}

struct SharedClip: @unchecked Sendable {
    let asset: AVAsset
    var audioMix: AVAudioMix?
}

/// Where the pixels come from: the photo library, or a test.
/// `progress` runs from 0 to 1 while something comes down from iCloud.
protocol ShareSource: Sendable {
    typealias Progress = @Sendable (Double) -> Void
    func sharedPhoto(assetID: String, progress: @escaping Progress) async throws -> Data
    func sharedClip(assetID: String, progress: @escaping Progress) async throws -> SharedClip
    /// Upright, whole, with its longest side near `longestSide` pixels.
    func sharedPicture(
        assetID: String, longestSide: Double, progress: @escaping Progress
    ) async throws -> CGImage
    /// When it was taken, and the time zone it was taken in. Photos knows a date that
    /// somebody put right, and the file does not.
    func sharedDay(assetID: String) async -> (date: Date, zone: TimeZone)?
}

extension ShareSource {
    func sharedDay(assetID: String) async -> (date: Date, zone: TimeZone)? {
        // Without permission the question itself would bring up iOS asking for it.
        guard [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        else { return nil }
        return await LibraryLine.list {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil)
                .firstObject, let date = asset.creationDate else { return nil }
            let zone = asset.location.map(\.coordinate).map {
                CoreTimeZoneResolver.identifier(
                    for: Coordinate(latitude: $0.latitude, longitude: $0.longitude)
                )
            }
            return (date, zone.flatMap(TimeZone.init(identifier:)) ?? .current)
        }
    }
}

enum ShareError: Error, Equatable {
    /// The original is in iCloud and could not be fetched.
    case inCloud
    /// Deleted, hidden, or no longer among the photos the app may see.
    case gone
    case noRoom
    /// Everything else, such as a file nothing can read.
    case failed

    /// What a share that ended in `error` has to say.
    init(ending error: any Error) {
        self = error as? ShareError
            ?? (AppModel.isOutOfRoom(error) ? .noRoom : .failed)
    }

    /// Photos handed nothing over, and this is all it said. An original that has no room on a
    /// full phone is in iCloud as well, and no internet helps with that.
    init(nothingCame error: NSError?, isInICloud: Bool) {
        self = if error.map(Self.isAboutRoom) == true { .noRoom } else {
            isInICloud || error.map(Self.isAboutTheNetwork) == true ? .inCloud : .failed
        }
    }

    private static func isAboutRoom(_ error: NSError) -> Bool {
        error.domain == PHPhotosErrorDomain
            && error.code == PHPhotosError.notEnoughSpace.rawValue
            || AppModel.isOutOfRoom(error)
            || (error.userInfo[NSUnderlyingErrorKey] as? NSError).map(isAboutRoom) == true
    }

    private static func isAboutTheNetwork(_ error: NSError) -> Bool {
        if error.domain == PHPhotosErrorDomain {
            return [
                PHPhotosError.networkAccessRequired.rawValue,
                PHPhotosError.networkError.rawValue,
            ].contains(error.code)
        }
        if error.domain == NSURLErrorDomain || error.domain.contains("Cloud")
            || error.domain.hasPrefix("CK") { return true }
        return (error.userInfo[NSUnderlyingErrorKey] as? NSError)
            .map(isAboutTheNetwork) ?? false
    }

    /// Said only when it can help: nobody is told to try again for a photo
    /// that is not there.
    func words(isOne: Bool) -> (title: String, message: String) {
        switch self {
        case .inCloud:
            ("Some of this is still in iCloud", "Connect to the internet and try again.")
        case .gone:
            (
                "Couldn’t share this",
                "Manstu can’t see \(isOne ? "it" : "some of it") any more."
            )
        case .noRoom:
            ("Couldn’t share this", "Your iPhone is out of storage. Free up some space, then try again.")
        case .failed:
            ("Couldn’t share this", "Try again in a moment.")
        }
    }
}

/// Turns what is on screen into files. All of them, in order, or none.
actor ExportService {
    /// Fetched at the same time. Enough to hide the wait on iCloud, few enough
    /// that a dozen full size photographs are never in memory together.
    private static let width = 3
    /// How large a collage is drawn: sharper than any phone shows it.
    private static let pageWidth = 3_072.0
    private static let pagePixels = 24_000_000.0

    func export(
        _ items: [ShareItem],
        from source: any ShareSource,
        named name: String = ReplayMark.software,
        into folder: URL,
        progress: @escaping ShareSource.Progress = { _ in }
    ) async throws -> [URL] {
        guard !items.isEmpty else { throw ShareError.failed }
        let tally = ShareTally(count: items.count, report: progress)
        return try await withThrowingTaskGroup(of: (Int, URL).self) { group in
            var files = [URL?](repeating: nil, count: items.count)
            var next = 0
            func start() {
                guard next < items.count else { return }
                let index = next
                next += 1
                let base = items.count == 1
                    ? name : name + String(format: " %02d", index + 1)
                group.addTask {
                    let url = try await self.file(
                        for: items[index], from: source,
                        at: folder.appending(path: base)
                    ) { tally.set($0, at: index) }
                    tally.set(1, at: index)
                    return (index, url)
                }
            }
            // A page is in its file before the next is drawn.
            let isPages = if case .post = items[0] { true } else { false }
            for _ in 0..<(isPages ? 1 : Self.width) { start() }
            while let (index, url) = try await group.next() {
                files[index] = url
                start()
            }
            try Task.checkCancellation()
            return files.compactMap { $0 }
        }
    }

    private func file(
        for item: ShareItem, from source: any ShareSource, at base: URL,
        progress: @escaping ShareSource.Progress
    ) async throws -> URL {
        try Task.checkCancellation()
        switch item {
        case let .photo(id):
            let data = try await source.sharedPhoto(assetID: id) { progress($0 * 0.95) }
            try Task.checkCancellation()
            let day = await source.sharedDay(assetID: id)
            guard let copy = SharedPhotoFile.make(from: data, taken: day) else {
                throw ShareError.failed
            }
            let url = base.appendingPathExtension(for: copy.type)
            try copy.data.write(to: url)
            return url
        case let .clip(id):
            let clip = try await source.sharedClip(assetID: id) { progress($0 * 0.8) }
            let day = await source.sharedDay(assetID: id)
            return try await write(clip, filmed: day, at: base) { progress(0.8 + $0 * 0.2) }
        case let .page(page):
            let image = try await draw(page, from: source) { progress($0 * 0.95) }
            return try Self.write(image, at: base)
        case let .post(post):
            let tally = ShareTally(count: post.page.pictures.count, report: progress)
            var images: [CGImage] = []
            for (index, picture) in post.page.pictures.enumerated() {
                let side = max(picture.drawnWidth, picture.drawnHeight) * SharedPost.scale
                images.append(try await source.sharedPicture(
                    assetID: picture.assetID, longestSide: side
                ) { tally.set($0 * 0.95, at: index) })
            }
            guard let image = await post.draw(images) else { throw ShareError.failed }
            return try Self.write(image, at: base)
        }
    }

    // MARK: Clip

    private func write(
        _ clip: SharedClip, filmed day: (date: Date, zone: TimeZone)?, at base: URL,
        progress: @escaping ShareSource.Progress
    ) async throws -> URL {
        // A file on disk is copied stream by stream. Slow motion and other
        // edits arrive as a composition, and those have to be rendered. So does
        // a file whose streams cannot be copied. Some cameras write their location
        // beside picture and sound, so nothing but those two is taken along.
        let original = clip.asset as? AVURLAsset
        var presets = [AVAssetExportPresetHEVCHighestQuality]
        if original != nil { presets.insert(AVAssetExportPresetPassthrough, at: 0) }
        let isMP4 = ["mp4", "m4v"].contains(
            original?.url.pathExtension.lowercased() ?? ""
        )
        let url = base.appendingPathExtension(isMP4 ? "mp4" : "mov")
        let metadata = await Self.metadata(of: clip.asset, filmed: day)
        let asset = try await Self.pictureAndSound(of: clip.asset)
        let clip = SharedClip(asset: asset, audioMix: clip.audioMix)
        for preset in presets {
            do {
                try await export(
                    clip, metadata, with: preset, to: url, as: isMP4 ? .mp4 : .mov,
                    progress: progress
                )
                let result = AVURLAsset(url: url)
                if try await !Self.namesAPlace(result),
                   try await Self.isPictureAndSound(result) { return url }
            } catch {
                try Task.checkCancellation()
                if (error as? AVError)?.code == .diskFull || AppModel.isOutOfRoom(error) {
                    throw ShareError.noRoom
                }
            }
            try? FileManager.default.removeItem(at: url)
        }
        throw ShareError.failed
    }

    private func export(
        _ clip: SharedClip, _ metadata: [AVMetadataItem], with preset: String, to url: URL,
        as type: AVFileType, progress: @escaping ShareSource.Progress
    ) async throws {
        guard let session = AVAssetExportSession(
            asset: clip.asset, presetName: preset
        ) else { throw ShareError.failed }
        // Takes out the location, on the file and on its timed track.
        session.metadataItemFilter = .forSharing()
        session.metadata = metadata
        if preset != AVAssetExportPresetPassthrough {
            session.audioMix = clip.audioMix
        }
        let states = session.states(updateInterval: 0.1)
        let watching = Task {
            for await state in states {
                if case let .exporting(part) = state {
                    progress(part.fractionCompleted)
                }
            }
        }
        defer { watching.cancel() }
        try await session.export(to: url, as: type)
    }

    /// What a clip may go on saying, with the day it was filmed: a new file has today's
    /// in its header. Slow motion says nothing at all, only which file it came from.
    private static func metadata(
        of asset: AVAsset, filmed day: (date: Date, zone: TimeZone)?
    ) async -> [AVMetadataItem] {
        let sources = (asset as? AVComposition)?.tracks.flatMap(\.segments).compactMap(\.sourceURL)
        let file = sources?.first.map { AVURLAsset(url: $0) } ?? asset
        let header = try? await file.load(.creationDate)?.load(.dateValue)
        var written = (day?.date ?? header)?.formatted(
            Date.ISO8601FormatStyle(timeZone: day?.zone ?? .current).year().month().day()
                .time(includingFractionalSeconds: false).timeZone(separator: .omitted)
        )
        // The camera's own words are better, if they have the hour and the zone, and if nobody
        // has put the day right in Photos.
        for item in (try? await file.load(.metadata)) ?? []
        where item.commonKey == .commonKeyCreationDate {
            guard let words = try? await item.load(.stringValue),
                  words.contains(/T.+([+-]\d\d:?\d\d|Z)$/) else { continue }
            if let day, let own = try? await item.load(.dateValue),
               abs(own.timeIntervalSince(day.date)) >= 60 { continue }
            written = words
        }
        let own = (try? await asset.load(.metadata)) ?? []
        let kept = AVMetadataItem.metadataItems(from: own, filteredBy: .forSharing())
            .filter { $0.commonKey != .commonKeyCreationDate }
        guard let written else { return kept }
        let item = AVMutableMetadataItem()
        item.identifier = .quickTimeMetadataCreationDate
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        item.value = written as NSString
        return kept + [item]
    }

    private static func isPictureAndSound(_ asset: AVAsset) async throws -> Bool {
        try await asset.load(.tracks).allSatisfy { [.video, .audio].contains($0.mediaType) }
    }

    /// Without anything else that lies in it. The streams stay as they are.
    private static func pictureAndSound(of asset: AVAsset) async throws -> AVAsset {
        if try await isPictureAndSound(asset) { return asset }
        if let edited = (asset as? AVComposition)?.mutableCopy() as? AVMutableComposition {
            for track in edited.tracks where ![.video, .audio].contains(track.mediaType) {
                edited.removeTrack(track)
            }
            return edited
        }
        let alone = AVMutableComposition()
        for track in try await asset.load(.tracks)
        where [.video, .audio].contains(track.mediaType) {
            let copy = alone.addMutableTrack(
                withMediaType: track.mediaType, preferredTrackID: track.trackID
            )
            let time = try await track.load(.timeRange)
            try copy?.insertTimeRange(time, of: track, at: time.start)
            copy?.preferredTransform = try await track.load(.preferredTransform)
            copy?.isEnabled = try await track.load(.isEnabled)
        }
        return alone
    }

    /// Checked on the finished file, because a promise about privacy should not
    /// rest on somebody else's filter.
    static func namesAPlace(_ asset: AVURLAsset) async throws -> Bool {
        var items = try await asset.load(.metadata)
        for format in try await asset.load(.availableMetadataFormats) {
            items += try await asset.loadMetadata(for: format)
        }
        return items.contains { item in
            let name = item.identifier?.rawValue.lowercased() ?? ""
            return item.commonKey == .commonKeyLocation
                || ["location", "xyz", "loci", "gps"].contains(where: name.contains)
        }
    }

    // MARK: Page

    /// Whole pixels, so neighbouring edges stay parallel and nothing blends
    /// into the mount.
    static func pixelRect(
        of picture: PagePicture, in bounds: CGRect, scale: Double
    ) -> CGRect {
        let left = ((picture.x - bounds.minX) * scale).rounded()
        let top = ((picture.y - bounds.minY) * scale).rounded()
        let right = ((picture.x + picture.width - bounds.minX) * scale).rounded()
        let bottom = ((picture.y + picture.height - bounds.minY) * scale).rounded()
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    static func scale(for bounds: CGRect) -> Double {
        min(
            pageWidth / bounds.width,
            (pagePixels / (bounds.width * bounds.height)).squareRoot()
        )
    }

    /// Whether a page can be drawn as large as this: as wide as any, or so narrow and high
    /// that the number of its pixels ends it. Either side is rounded.
    static func isAsLargeAsAPage(width: Int, height: Int) -> Bool {
        let over = Double(width * height) - pagePixels, rounding = Double(width + height)
        return width == Int(pageWidth) ? over <= rounding : width < Int(pageWidth) && abs(over) <= rounding
    }

    private func draw(
        _ page: SharedPage, from source: any ShareSource,
        progress: @escaping ShareSource.Progress
    ) async throws -> CGImage {
        let bounds = page.bounds
        guard !bounds.isEmpty else { throw ShareError.failed }
        let scale = Self.scale(for: bounds)
        let height = (bounds.height * scale).rounded()
        guard let context = CGContext(
            data: nil,
            width: Int((bounds.width * scale).rounded()), height: Int(height),
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.displayP3)
                ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw ShareError.failed }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(
            srgbRed: page.mount.red, green: page.mount.green,
            blue: page.mount.blue, alpha: 1
        ))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))

        let tally = ShareTally(count: page.pictures.count, report: progress)
        // One at a time: each is drawn and let go before the next is decoded.
        for (index, picture) in page.pictures.enumerated() {
            try Task.checkCancellation()
            let image = try await source.sharedPicture(
                assetID: picture.assetID,
                longestSide: max(picture.drawnWidth, picture.drawnHeight) * scale
            ) { tally.set($0, at: index) }
            try Task.checkCancellation()
            let box = Self.pixelRect(of: picture, in: bounds, scale: scale)
            let width = box.width / max(1e-6, picture.crop.width)
            let tall = box.height / max(1e-6, picture.crop.height)
            context.saveGState()
            // Core Graphics counts from the bottom.
            context.clip(to: CGRect(
                x: box.minX, y: height - box.maxY, width: box.width, height: box.height
            ))
            context.draw(image, in: CGRect(
                x: box.minX - picture.crop.x * width,
                y: height - box.minY + picture.crop.y * tall - tall,
                width: width, height: tall
            ))
            context.restoreGState()
            tally.set(1, at: index)
        }
        guard let image = context.makeImage() else { throw ShareError.failed }
        return image
    }

    static func write(_ image: CGImage, at base: URL) throws -> URL {
        let url = base.appendingPathExtension("jpg")
        // Not straight into the file: ImageIO does not say that there was no room for it.
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil
        ) else { throw ShareError.failed }
        var properties = ReplayMark.properties
        properties[kCGImageDestinationLossyCompressionQuality] = 0.93
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ShareError.failed
        }
        try (data as Data).write(to: url)
        return url
    }
}

/// Adds up how far several files have come.
private final class ShareTally: @unchecked Sendable {
    private let lock = NSLock()
    private var parts: [Double]
    private let report: ShareSource.Progress

    init(count: Int, report: @escaping ShareSource.Progress) {
        parts = Array(repeating: 0, count: max(1, count))
        self.report = report
    }

    func set(_ value: Double, at index: Int) {
        lock.lock()
        // Never backwards, whatever order the callbacks arrive in.
        parts[index] = max(parts[index], min(1, value))
        let total = parts.reduce(0, +) / Double(parts.count)
        lock.unlock()
        report(total)
    }
}

/// The files of one share, in a folder of their own.
enum ShareFolder {
    private static var root: URL {
        FileManager.default.temporaryDirectory.appending(path: "Share")
    }

    static func make() throws -> URL {
        let folder = root.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true
        )
        return folder
    }

    static func remove(_ folder: URL) {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Whatever the last run left behind, including what older versions wrote
    /// beside this folder.
    static func removeAll() {
        remove(root)
        let manager = FileManager.default
        let loose = (try? manager.contentsOfDirectory(
            at: manager.temporaryDirectory, includingPropertiesForKeys: nil
        )) ?? []
        for url in loose where url.lastPathComponent.hasPrefix("Replay-") {
            try? manager.removeItem(at: url)
        }
    }
}
