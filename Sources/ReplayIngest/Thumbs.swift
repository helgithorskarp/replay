#if os(macOS)
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import ReplayCore
import UniformTypeIdentifiers

/// Renders every asset in the manifest to a small JPEG so the roll can be
/// *looked at*.
///
/// Phase 1 asks for a verdict on every photograph in four years, and a verdict
/// reached from JSON is not a verdict — it is a guess dressed up as one. HEIC
/// and QuickTime are not things a contact-sheet script can open, so the
/// decoding happens here, next to the code that already decodes them for
/// Vision.
///
/// Videos become a three-frame strip rather than a single still. A clip judged
/// on one frame is judged on the least informative thing about it: whether the
/// camera was moving, whether anything happens, whether it is thirty seconds of
/// a floor — none of that survives a single frame.
///
///     replay-ingest --manifest <manifest.json> --thumbs <dir> [--thumb-size 400]
enum Thumbs {
    static func write(_ image: CGImage, to url: URL, quality: Double = 0.72) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return false }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: quality
        ] as CFDictionary)
        return CGImageDestinationFinalize(destination)
    }

    /// Lays frames out left to right on one canvas, each scaled to a common
    /// height, so a strip reads as one image in a contact sheet cell.
    static func filmstrip(_ frames: [CGImage], height: Int) -> CGImage? {
        guard !frames.isEmpty else { return nil }
        let widths = frames.map { max(1, Int(Double($0.width) / Double($0.height) * Double(height))) }
        let total = widths.reduce(0, +) + 2 * (frames.count - 1)
        guard let context = CGContext(
            data: nil, width: total, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: total, height: height))
        var x = 0
        for (frame, width) in zip(frames, widths) {
            context.draw(frame, in: CGRect(x: x, y: 0, width: width, height: height))
            x += width + 2
        }
        return context.makeImage()
    }

    static func videoFrames(_ url: URL, count: Int, size: CGFloat) async -> [CGImage] {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return [] }
        let seconds = max(0, CMTimeGetSeconds(duration))
        guard seconds.isFinite, seconds > 0 else { return [] }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: size * 2, height: size * 2)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.4, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.4, preferredTimescale: 600)

        var frames: [CGImage] = []
        for index in 0..<count {
            let fraction = (Double(index) + 0.5) / Double(count)
            let time = CMTime(seconds: min(seconds - 0.05, seconds * fraction),
                              preferredTimescale: 600)
            if let (image, _) = try? await generator.image(at: time) { frames.append(image) }
        }
        return frames
    }

    static func run(_ arguments: [String]) async {
        var arguments = arguments
        func take(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count
            else { return nil }
            let value = arguments[index + 1]
            arguments.removeSubrange(index...(index + 1))
            return value
        }
        func expand(_ path: String) -> URL {
            URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)
        }
        guard let manifestPath = take("--manifest"), let outPath = take("--thumbs") else {
            print("usage: replay-ingest --manifest <m.json> --thumbs <dir> [--thumb-size N]")
            exit(1)
        }
        let size = CGFloat(take("--thumb-size").flatMap(Double.init) ?? 400)
        let onlyDay = take("--only-day")
        let limit = take("--limit").flatMap(Int.init)
        let workers = max(1, take("--workers").flatMap(Int.init) ?? 8)
        let out = expand(outPath)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: expand(manifestPath)),
              var entries = try? decoder.decode([LibraryIngest.ManifestEntry].self, from: data)
        else { print("could not read manifest"); exit(1) }
        if let onlyDay { entries = entries.filter { $0.day == onlyDay } }
        entries = entries.filter { entry in
            guard let path = entry.path,
                  FileManager.default.fileExists(atPath: path) else { return false }
            return !FileManager.default.fileExists(
                atPath: out.appendingPathComponent("\(entry.uuid).jpg").path
            )
        }
        if let limit { entries = Array(entries.prefix(limit)) }
        print("thumbs: \(entries.count) to render at \(Int(size))px into \(out.path)")

        let counter = LibraryIngest.Counters()
        await withTaskGroup(of: Void.self) { group in
            var iterator = entries.makeIterator()
            func submit(_ entry: LibraryIngest.ManifestEntry) {
                group.addTask { await render(entry, out: out, size: size, counter: counter) }
            }
            for _ in 0..<workers { if let next = iterator.next() { submit(next) } }
            while await group.next() != nil {
                if let next = iterator.next() { submit(next) }
                await counter.tick(total: entries.count)
            }
        }
        let failed = await counter.failed
        print("thumbs done: \(entries.count - failed) written, \(failed) failed")
    }

    static func render(
        _ entry: LibraryIngest.ManifestEntry,
        out: URL,
        size: CGFloat,
        counter: LibraryIngest.Counters
    ) async {
        guard let path = entry.path else { await counter.fail(); return }
        let url = URL(fileURLWithPath: path)
        let target = out.appendingPathComponent("\(entry.uuid).jpg")

        if entry.media == "video" {
            // Frames in proportion to length, not a fixed three. A photograph
            // is one moment and three samples of it are redundant; a clip is
            // *time*, and two minutes sampled three times can hide everything
            // that happens in it. Judging whether two clips are the same thing
            // twice — the call coverage is measured on — is exactly the call
            // that a sparse strip gets wrong.
            let count = min(8, max(3, Int(entry.duration / 12) + 3))
            let frames = await videoFrames(url, count: count, size: size)
            guard let strip = filmstrip(frames, height: Int(size)),
                  write(strip, to: target)
            else { await counter.fail(); return }
        } else if let image = Ingest.decode(url, longestSide: size) {
            guard write(image, to: target) else { await counter.fail(); return }
        } else {
            // A live photo whose still never arrived: its motion clip is the
            // only copy of the picture, so show a frame of it.
            guard let frame = await videoFrames(url, count: 1, size: size).first,
                  write(frame, to: target)
            else { await counter.fail(); return }
        }
        await counter.done()
    }
}
#endif
