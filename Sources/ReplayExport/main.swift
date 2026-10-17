#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import Photos
import ReplayCore
import Vision

/// Builds a Replay test library from the Mac Photos library over a date range.
///
/// The device only carries what the phone has indexed — both pulls from the
/// owner's iPhone begin in December 2023 — so the years before that are
/// unreachable from a device container and the pipeline has never been measured
/// on them. They are the best generalization test available: the same person's
/// photography, a different era, and (per the owner) a far higher junk ratio.
///
/// Signals come from the same five Vision requests the app runs, so a library
/// built here is directly comparable to a device pull.
///
///     replay-export <output.json> --from yyyy-MM-dd --to yyyy-MM-dd [--limit N]
///
/// Must run from an .app bundle carrying NSPhotoLibraryUsageDescription; a bare
/// CLI cannot be granted Photos access.
enum Export {
    static let visionLongestSide: CGFloat = 512
    static let featureDimensions = 64

    struct Options {
        var output: URL
        var from: Date
        var to: Date
        var limit: Int?
    }

    static func parseOptions() -> Options {
        var arguments = Array(CommandLine.arguments.dropFirst())
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag),
                  index + 1 < arguments.count else { return nil }
            let found = arguments[index + 1]
            arguments.removeSubrange(index...(index + 1))
            return found
        }
        let limit = value("--limit").flatMap(Int.init)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        let from = value("--from").flatMap(formatter.date(from:))
            ?? Date(timeIntervalSince1970: 0)
        let to = value("--to").flatMap(formatter.date(from:)) ?? Date()
        guard let first = arguments.first else {
            print("usage: replay-export <output.json> --from yyyy-MM-dd --to yyyy-MM-dd")
            exit(1)
        }
        return Options(
            output: URL(fileURLWithPath: NSString(string: first).expandingTildeInPath),
            from: from,
            to: to,
            limit: limit
        )
    }

    static func authorize() async -> Bool {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .authorized || current == .limited { return true }
        let granted = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return granted == .authorized || granted == .limited
    }

    /// A poster frame is enough: every signal the pipeline reads is a
    /// whole-image judgement, and the phone scores videos from one frame too.
    static func image(for asset: PHAsset) async -> CGImage? {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        let size = CGSize(width: visionLongestSide, height: visionLongestSide)
        return await withCheckedContinuation { continuation in
            var resumed = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: size,
                contentMode: .aspectFit,
                options: options
            ) { image, info in
                if let info, (info[PHImageResultIsDegradedKey] as? Bool) == true {
                    return
                }
                guard !resumed else { return }
                resumed = true
                continuation.resume(
                    returning: image?.cgImage(
                        forProposedRect: nil, context: nil, hints: nil
                    )
                )
            }
        }
    }

    static func featurePrintValues(_ observation: FeaturePrintObservation) -> [Double] {
        switch observation.elementType {
        case .float:
            observation.data.withUnsafeBytes { bytes in
                (0..<observation.elementCount).map {
                    Double(bytes.loadUnaligned(
                        fromByteOffset: $0 * MemoryLayout<Float>.stride, as: Float.self
                    ))
                }
            }
        case .double:
            observation.data.withUnsafeBytes { bytes in
                (0..<observation.elementCount).map {
                    bytes.loadUnaligned(
                        fromByteOffset: $0 * MemoryLayout<Double>.stride, as: Double.self
                    )
                }
            }
        @unknown default: []
        }
    }

    /// Same reduction the app applies: average into 64 buckets, then unit
    /// length, so distances mean what they mean on device.
    static func compact(_ values: [Double]) -> [Double] {
        guard !values.isEmpty else { return [] }
        var buckets = Array(repeating: 0.0, count: min(featureDimensions, values.count))
        var counts = Array(repeating: 0, count: buckets.count)
        for (index, value) in values.enumerated() {
            let bucket = index * buckets.count / values.count
            buckets[bucket] += value
            counts[bucket] += 1
        }
        for index in buckets.indices where counts[index] > 0 {
            buckets[index] /= Double(counts[index])
        }
        let norm = (buckets.reduce(0) { $0 + $1 * $1 }).squareRoot()
        return norm > 0 ? buckets.map { $0 / norm } : buckets
    }

    static func unitFullVector(_ values: [Double]) -> [Float] {
        let norm = (values.reduce(0) { $0 + $1 * $1 }).squareRoot()
        guard norm > 0 else { return values.map(Float.init) }
        return values.map { Float($0 / norm) }
    }

    static func analyze(_ image: CGImage) async throws -> (VisionSignals, [Float]) {
        // One handler, one batched perform — mirrors the app's VisionAdapter
        // (bit-identical outputs, ~3x: requests run concurrently inside the
        // handler instead of re-ingesting the image five times).
        let handler = ImageRequestHandler(image)
        let (aesthetics, faces, classifications, featurePrint, textObservations) =
            try await handler.perform(
                CalculateImageAestheticsScoresRequest(),
                DetectFaceRectanglesRequest(),
                ClassifyImageRequest(),
                // PINNED. See `FeaturePrintPin`: the OS's current revision is a
                // version number Apple owns, and every fitted distance and every
                // `JunkProbe` coefficient in this project lives in this exact space.
                GenerateImageFeaturePrintRequest(.revision2),
                DetectTextRectanglesRequest()
            )

        let labels = classifications
            .filter { $0.confidence >= 0.08 }
            .prefix(10)
            .map { SceneLabel($0.identifier, confidence: Double($0.confidence)) }
        let textCoverage = min(1, textObservations.reduce(0.0) {
            $0 + Double($1.boundingBox.width) * Double($1.boundingBox.height)
        })
        let values = featurePrintValues(featurePrint)
        let signals = VisionSignals(
            assetID: "",
            aestheticScore: min(1, max(0, (Double(aesthetics.overallScore) + 1) / 2)),
            isUtility: aesthetics.isUtility,
            faceRects: faces.map {
                ReplayCore.NormalizedRect(
                    x: Double($0.boundingBox.origin.x),
                    y: Double($0.boundingBox.origin.y),
                    width: Double($0.boundingBox.width),
                    height: Double($0.boundingBox.height)
                )
            },
            sceneLabels: Array(labels),
            featureVector: compact(values),
            textRegionCount: textObservations.count,
            textRegionCoverage: textCoverage
        )
        return (signals, unitFullVector(values))
    }

    /// uint16 id length, id bytes, uint16 dimension, dimension float16 values.
    static func encodeSidecar(_ vectors: [(String, [Float])]) -> Data {
        var data = Data()
        for (id, vector) in vectors {
            let idBytes = Array(id.utf8)
            var length = UInt16(idBytes.count).littleEndian
            withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
            data.append(contentsOf: idBytes)
            var dimension = UInt16(vector.count).littleEndian
            withUnsafeBytes(of: &dimension) { data.append(contentsOf: $0) }
            for value in vector {
                var half = Float16(value)
                withUnsafeBytes(of: &half) { data.append(contentsOf: $0) }
            }
        }
        return data
    }

    static func run() async {
        let options = parseOptions()
        guard await authorize() else {
            print("photos access not granted")
            exit(1)
        }
        let fetch = PHFetchOptions()
        fetch.predicate = NSPredicate(
            format: "creationDate >= %@ AND creationDate <= %@",
            options.from as NSDate, options.to as NSDate
        )
        fetch.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: fetch)
        var found: [PHAsset] = []
        result.enumerateObjects { asset, _, stop in
            found.append(asset)
            if let limit = options.limit, found.count >= limit { stop.pointee = true }
        }
        print("photos in range: \(found.count)")
        guard !found.isEmpty else { return }

        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var vectors: [(String, [Float])] = []
        var failed = 0

        for (index, asset) in found.enumerated() {
            guard let created = asset.creationDate else { failed += 1; continue }
            // Screenshots and tiny images are the metadata prefilter's job, and
            // it needs the same media subtype the phone sees.
            let record = AssetRecord(
                stableID: asset.localIdentifier,
                creationDate: created,
                coordinate: asset.location.map {
                    Coordinate(
                        latitude: $0.coordinate.latitude,
                        longitude: $0.coordinate.longitude
                    )
                },
                timeZoneIdentifier: TimeZone.current.identifier,
                mediaType: asset.mediaType == .video ? .video : .photo,
                duration: asset.duration,
                pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight,
                isFavorite: asset.isFavorite,
                isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot)
            )
            guard let image = await image(for: asset),
                  let analysis = try? await analyze(image)
            else { failed += 1; continue }
            var (signal, vector) = analysis
            signal.assetID = asset.localIdentifier
            assets.append(record)
            signals[asset.localIdentifier] = signal
            vectors.append((asset.localIdentifier, vector))
            if (index + 1) % 200 == 0 {
                print("  analyzed \(index + 1)/\(found.count)")
                fflush(stdout)
            }
        }

        let snapshot = IndexSnapshot(
            schemaVersion: 1,
            exportedAt: Date(),
            assets: assets,
            signals: signals,
            decisions: assets.map {
                AssetDecision(assetID: $0.stableID, disposition: .available)
            }
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(snapshot).write(to: options.output)
        try? encodeSidecar(vectors).write(
            to: options.output.deletingLastPathComponent()
                .appendingPathComponent("embeddings-v1.bin")
        )
        print("""
        wrote \(assets.count) assets -> \(options.output.path)
          sidecar: \(vectors.count) vectors
          failed: \(failed)
        """)
    }
}

await Export.run()
#endif
