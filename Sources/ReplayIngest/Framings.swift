#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO
import ReplayCore
import Vision

/// What a crop of each picture may not lose, how well the people in it came out
/// and who of them smiles, for pictures on this disk:
///
///     replay-ingest --framings <snapshot.json> <out-folder> <frames-folder>...
///
/// The phone measures a photograph when it is about to be shown; here every
/// picture that has a frame is measured, by the same code and at the same size,
/// and lands in `<out-folder>/<stem>.framings.json`, `<stem>.faces.json` and
/// `<stem>.expressions.json`, which every harness reads beside the snapshot or
/// through `REPLAY_FRAMINGS` and `REPLAY_FACES`.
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
        let outFaces = paths[1].appendingPathComponent("\(stem)\(ShippedInputs.facesSuffix)")
        let knownFaces = (try? Data(contentsOf: outFaces)).flatMap {
            try? JSONDecoder().decode([String: Double].self, from: $0)
        }
        let outSmiles = paths[1].appendingPathComponent(
            "\(stem)\(ShippedInputs.expressionsSuffix)"
        )
        let knownSmiles = (try? Data(contentsOf: outSmiles)).flatMap {
            try? JSONDecoder().decode([String: FaceExpression].self, from: $0)
        } ?? [:]
        let labels = labels(in: paths[0])
        let waiting = ids.filter {
            known[$0]?.shouldAskWhatIsInFront(labels[$0] ?? []) != false || knownFaces == nil
                || knownFaces?[$0] != nil && knownSmiles[$0] == nil
        }
        let found = Found(known, faces: knownFaces ?? [:], smiles: knownSmiles)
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
                          let image = decoded(picture) else { return }
                    if let quality = knownFaces?[id] ?? faceQuality(of: image) {
                        found.keep(quality, for: id)
                        found.keep(
                            ExpressionReader.read(image) ?? FaceExpression(faces: 0), for: id
                        )
                    }
                    guard let framing = (known[id] ?? FramingReader.read(image)).map({
                        FramingReader.asked($0, whatIsInFrontIn: image, labels: labels[id] ?? [])
                    }) else { return }
                    found.keep(framing, for: id)
                }
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        do {
            try encoder.encode(found.all).write(to: out, options: .atomic)
            try encoder.encode(found.allFaces).write(to: outFaces, options: .atomic)
            try encoder.encode(found.allSmiles).write(to: outSmiles, options: .atomic)
        } catch {
            print("could not write \(out.path): \(error.localizedDescription)")
            exit(1)
        }
        print("\(out.lastPathComponent): \(found.all.count) of \(ids.count) pictures, \(known.count) known before; people in \(found.allFaces.count)")
    }

    /// What each picture of the snapshot shows.
    private static func labels(in snapshot: URL) -> [String: [SceneLabel]] {
        struct Seen: Decodable {
            struct Signals: Decodable { var sceneLabels: [SceneLabel] }
            var signals: [String: Signals]
        }
        return (try? JSONDecoder().decode(Seen.self, from: Data(contentsOf: snapshot)))
            .map { $0.signals.mapValues(\.sceneLabels) } ?? [:]
    }

    private static func faceQuality(of image: CGImage) -> Double? {
        let request = VNDetectFaceCaptureQualityRequest()
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return FaceQuality.of((request.results ?? []).compactMap { face in
            let box = face.boundingBox
            return face.faceCaptureQuality.map {
                (NormalizedRect(
                    x: box.minX, y: box.minY, width: box.width, height: box.height
                ), Double($0))
            }
        })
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
        private var faces: [String: Double]
        private var smiles: [String: FaceExpression]
        init(
            _ known: [String: PhotoFraming], faces: [String: Double],
            smiles: [String: FaceExpression]
        ) {
            framings = known
            self.faces = faces
            self.smiles = smiles
        }
        func keep(_ framing: PhotoFraming, for id: String) {
            lock.withLock { framings[id] = framing }
        }
        func keep(_ quality: Double, for id: String) {
            lock.withLock { faces[id] = quality }
        }
        func keep(_ expression: FaceExpression, for id: String) {
            lock.withLock { smiles[id] = expression }
        }
        var allSmiles: [String: FaceExpression] { lock.withLock { smiles } }
        var all: [String: PhotoFraming] { lock.withLock { framings } }
        var allFaces: [String: Double] { lock.withLock { faces } }
    }
}
#endif
