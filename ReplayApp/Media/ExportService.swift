@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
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

    var assetIDs: [String] {
        switch self {
        case let .photo(id), let .clip(id): [id]
        case let .page(page): page.pictures.map(\.assetID)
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
}

enum ShareError: Error, Equatable {
    /// The original is in iCloud and could not be fetched.
    case inCloud
    /// No longer in the photo library.
    case gone
    case noRoom
    /// Everything else, such as a file nothing can read.
    case failed

    /// What a share that ended in `error` has to say.
    init(ending error: any Error) {
        self = error as? ShareError
            ?? (AppModel.isOutOfRoom(error) ? .noRoom : .failed)
    }

    /// Said only when it can help: nobody is told to try again for a photo
    /// that is not there.
    func words(isOne: Bool) -> (title: String, message: String) {
        switch self {
        case .inCloud:
            ("Some of this is still in iCloud.", "Connect to the internet and try again.")
        case .gone:
            (
                "Couldn’t share this",
                "\(isOne ? "It" : "Some of it") is no longer in your photo library."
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
        named name: String = "Replay",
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
            for _ in 0..<Self.width { start() }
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
            guard let copy = SharedPhotoFile.make(from: data) else {
                throw ShareError.failed
            }
            let url = base.appendingPathExtension(for: copy.type)
            try copy.data.write(to: url)
            return url
        case let .clip(id):
            let clip = try await source.sharedClip(assetID: id) { progress($0 * 0.8) }
            return try await write(clip, at: base) { progress(0.8 + $0 * 0.2) }
        case let .page(page):
            let image = try await draw(page, from: source) { progress($0 * 0.95) }
            return try write(image, at: base)
        }
    }

    // MARK: Clip

    private func write(
        _ clip: SharedClip, at base: URL,
        progress: @escaping ShareSource.Progress
    ) async throws -> URL {
        // A file on disk is copied stream by stream. Slow motion and other
        // edits arrive as a composition, and those have to be rendered. So does
        // a file that carries text, where some cameras write their location,
        // and one whose streams cannot be copied.
        let original = clip.asset as? AVURLAsset
        var presets = [AVAssetExportPresetHEVCHighestQuality]
        if let original, try await !Self.carriesText(original) {
            presets.insert(AVAssetExportPresetPassthrough, at: 0)
        }
        let isMP4 = ["mp4", "m4v"].contains(
            original?.url.pathExtension.lowercased() ?? ""
        )
        let url = base.appendingPathExtension(isMP4 ? "mp4" : "mov")
        for preset in presets {
            do {
                try await export(
                    clip, with: preset, to: url, as: isMP4 ? .mp4 : .mov,
                    progress: progress
                )
                let result = AVURLAsset(url: url)
                if try await !Self.namesAPlace(result),
                   try await !Self.carriesText(result) { return url }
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
        _ clip: SharedClip, with preset: String, to url: URL,
        as type: AVFileType, progress: @escaping ShareSource.Progress
    ) async throws {
        guard let session = AVAssetExportSession(
            asset: clip.asset, presetName: preset
        ) else { throw ShareError.failed }
        // Takes out the location, on the file and on its timed track.
        session.metadataItemFilter = .forSharing()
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

    private static func carriesText(_ asset: AVAsset) async throws -> Bool {
        try await asset.load(.tracks).contains {
            [.text, .subtitle, .closedCaption].contains($0.mediaType)
        }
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

    /// The shape the feed gives this photograph, from the bottom up as Core
    /// Graphics counts. The corners of the whole picture stay square, as the
    /// corners of a page do: a round one would be a notch in it.
    private static func outline(
        of picture: PagePicture, box: CGRect, scale: Double, in size: CGSize
    ) -> CGPath {
        let (left, right) = (box.minX <= 0.5, box.maxX >= size.width - 0.5)
        let (top, bottom) = (box.minY <= 0.5, box.maxY >= size.height - 0.5)
        let round = picture.corners
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: top && left ? 0 : round.topLeading * scale,
            bottomLeadingRadius: bottom && left ? 0 : round.bottomLeading * scale,
            bottomTrailingRadius: bottom && right ? 0 : round.bottomTrailing * scale,
            topTrailingRadius: top && right ? 0 : round.topTrailing * scale,
            style: .continuous
        ).path(in: box)
        return shape.applying(
            CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)
        ).cgPath
    }

    static func scale(for bounds: CGRect) -> Double {
        min(
            pageWidth / bounds.width,
            (pagePixels / (bounds.width * bounds.height)).squareRoot()
        )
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
            context.addPath(Self.outline(
                of: picture, box: box, scale: scale,
                in: CGSize(width: Double(context.width), height: height)
            ))
            context.clip()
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

    private func write(_ image: CGImage, at base: URL) throws -> URL {
        let url = base.appendingPathExtension("jpg")
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ) else { throw ShareError.failed }
        var properties = ReplayMark.properties
        properties[kCGImageDestinationLossyCompressionQuality] = 0.93
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ShareError.failed
        }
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
