#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO
import ReplayCore

/// What a crop of each picture may not lose, for pictures on this disk:
///
///     replay-ingest --framings <snapshot.json> <out-folder> <frames-folder>...
///
/// The phone measures a photograph when it is about to be shown; here every
/// picture that has a frame is measured, by the same code and at the same size,
/// and lands in `<out-folder>/<stem>.framings.json`, which every harness reads
/// beside the snapshot or through `REPLAY_FRAMINGS`.
///
/// A file iCloud has evicted is counted and never opened.
enum Framings {
    /// The size the phone reads a photograph at before it shows it.
    private static let longestSide = 1_024

    static func run(_ arguments: [String]) {
        let paths = arguments.filter { $0 != "--framings" }.map {
            URL(fileURLWithPath: NSString(string: $0).expandingTildeInPath)
        }
        guard paths.count >= 3, let ids = Plates.assetIDs(in: paths[0]) else {
            print("usage: replay-ingest --framings <snapshot.json> <out-folder> <frames-folder>...")
            exit(1)
        }
        let stem = paths[0].deletingPathExtension().lastPathComponent
        let out = paths[1].appendingPathComponent("\(stem)\(ShippedInputs.framingSuffix)")
        // What an earlier run measured is kept: a new feed shows a few new
        // pictures, not a new library.
        let known = (try? Data(contentsOf: out)).flatMap {
            try? JSONDecoder().decode([String: PhotoFraming].self, from: $0)
        } ?? [:]
        let waiting = ids.filter { known[$0] == nil }
        let found = Found(known)
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        for id in waiting {
            queue.addOperation {
                autoreleasepool {
                    let name = id.split(separator: "/").first.map(String.init) ?? id
                    let picture = paths.dropFirst(2)
                        .map { $0.appendingPathComponent("\(name).jpg").resolvingSymlinksInPath() }
                        .first { FileManager.default.fileExists(atPath: $0.path) }
                    guard let picture, !Plates.isEvicted(picture),
                          let image = decoded(picture),
                          let framing = FramingReader.read(image) else { return }
                    found.keep(framing, for: id)
                }
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        do {
            try encoder.encode(found.all).write(to: out, options: .atomic)
        } catch {
            print("could not write \(out.path): \(error.localizedDescription)")
            exit(1)
        }
        print("\(out.lastPathComponent): \(found.all.count) of \(ids.count) pictures, \(known.count) known before")
    }

    private static func decoded(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
        ] as CFDictionary)
    }

    private final class Found: @unchecked Sendable {
        private let lock = NSLock()
        private var framings: [String: PhotoFraming]
        init(_ known: [String: PhotoFraming]) { framings = known }
        func keep(_ framing: PhotoFraming, for id: String) {
            lock.withLock { framings[id] = framing }
        }
        var all: [String: PhotoFraming] { lock.withLock { framings } }
    }
}
#endif
