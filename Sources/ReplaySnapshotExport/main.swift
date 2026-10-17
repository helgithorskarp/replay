#if os(macOS)
import AVFoundation
import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import Photos
import ReplayCore
import Vision

/// Exports an anonymized `IndexSnapshot` from the Mac's synced Photos library
/// so `replay-eval --snapshot` can score the real pipeline against a real
/// camera roll instead of synthetic fixtures.
///
/// Privacy contract, identical to the in-app inspector export: identifiers are
/// hashed, coordinates are rounded to a coarse grid, and no pixels, filenames,
/// or recognized text ever leave the device — the output is derived numbers and
/// scene labels only. Everything runs locally and writes one JSON file.
///
/// This is a developer tool. It is not part of the shipped iOS app.
enum SnapshotExport {
    static let hashSalt = "Replay.snapshot.v1|"
    static let coordinateGrid = 0.2
    static let visionLongestSide: CGFloat = 512
    static let featureDimensions = 64
    static let maximumVideoSamples = 8

    struct Options {
        var years: Double?
        var limit: Int?
        var outputURL: URL
        var skipVision: Bool
        /// Fetching an iCloud-offloaded original pulls it from the user's own
        /// library to the user's own Mac — no third party is involved, so this
        /// is a bandwidth decision, not a privacy one. Without it, a library
        /// with Optimize Storage yields no Vision signals at all.
        var allowNetwork: Bool
        /// Writes the analyzed pixels out as dated JPEGs so the real library
        /// can be loaded into a simulator and scrolled in the actual app.
        var mediaDirectory: URL?
    }

    /// When launched from Finder there is no console, so mirror stdout/stderr
    /// into a log next to the snapshot. Running from a terminal is unaffected.
    static func redirectOutputIfDetached() {
        guard isatty(1) == 0 else { return }
        let log = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Desktop/replay-snapshot-export.log")
        setvbuf(stdout, nil, _IOLBF, 0)
        freopen(log.path, "w", stdout)
        freopen(log.path, "a", stderr)
    }

    static func parseOptions() -> Options {
        // Finder launches pass no arguments, so the double-click default is the
        // window the user asked about: the last three years of the library.
        var years: Double? = CommandLine.arguments.count > 1 ? nil : 3
        var limit: Int? = nil
        var skipVision = false
        var allowNetwork = true
        var mediaDirectory: URL? = nil
        var output = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Desktop/replay-index-snapshot.json")

        var arguments = Array(CommandLine.arguments.dropFirst())
        while let argument = arguments.first {
            arguments.removeFirst()
            switch argument {
            case "--years":
                years = arguments.first.flatMap(Double.init)
                if !arguments.isEmpty { arguments.removeFirst() }
            case "--limit":
                limit = arguments.first.flatMap(Int.init)
                if !arguments.isEmpty { arguments.removeFirst() }
            case "--out":
                if let value = arguments.first {
                    output = URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
                    arguments.removeFirst()
                }
            case "--skip-vision":
                skipVision = true
            case "--offline":
                allowNetwork = false
            case "--export-media":
                if let value = arguments.first {
                    mediaDirectory = URL(
                        fileURLWithPath: (value as NSString).expandingTildeInPath
                    )
                    arguments.removeFirst()
                }
            default:
                break
            }
        }
        return Options(
            years: years,
            limit: limit,
            outputURL: output,
            skipVision: skipVision,
            allowNetwork: allowNetwork,
            mediaDirectory: mediaDirectory
        )
    }

    static func requestAuthorization() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
    }

    static func hashIdentifier(_ value: String) -> String {
        SHA256.hash(data: Data((hashSalt + value).utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    static func fetchAssets(options: Options) -> [PHAsset] {
        let fetchOptions = PHFetchOptions()
        fetchOptions.sortDescriptors = [
            NSSortDescriptor(key: "creationDate", ascending: true)
        ]
        if let years = options.years {
            let cutoff = Date().addingTimeInterval(-years * 365.25 * 24 * 3_600)
            fetchOptions.predicate = NSPredicate(
                format: "creationDate >= %@",
                cutoff as NSDate
            )
        }
        let result = PHAsset.fetchAssets(with: fetchOptions)
        var assets: [PHAsset] = []
        assets.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in assets.append(asset) }
        if let limit = options.limit, assets.count > limit {
            // Keep a temporally even sample so clustering still sees real
            // sessions rather than one dense slice of the timeline.
            let stride = Double(assets.count) / Double(limit)
            assets = (0..<limit).compactMap { index in
                let position = Int((Double(index) * stride).rounded(.down))
                return position < assets.count ? assets[position] : nil
            }
        }
        return assets
    }

    /// Mirrors `PhotoLibraryAdapter.fetchMetadata()` so the snapshot reflects
    /// exactly the metadata the shipped app would ingest.
    static func makeRecord(from asset: PHAsset) -> AssetRecord? {
        let mediaType: MediaType
        switch asset.mediaType {
        case .video:
            mediaType = .video
        case .image where asset.mediaSubtypes.contains(.photoLive):
            mediaType = .livePhoto
        case .image:
            mediaType = .photo
        default:
            return nil
        }

        var sourceHints: Set<SourceHint> = []
        if asset.mediaSubtypes.contains(.videoScreenRecording) {
            sourceHints.insert(.screenRecording)
        }
        if asset.sourceType.contains(.typeCloudShared) {
            sourceHints.insert(.shared)
        }
        if asset.sourceType.contains(.typeiTunesSynced) {
            sourceHints.insert(.imported)
        }

        let coordinate = asset.location.map {
            Coordinate(
                latitude: ($0.coordinate.latitude / coordinateGrid).rounded()
                    * coordinateGrid,
                longitude: ($0.coordinate.longitude / coordinateGrid).rounded()
                    * coordinateGrid
            )
        }
        return AssetRecord(
            stableID: hashIdentifier(asset.localIdentifier),
            creationDate: asset.creationDate
                ?? asset.modificationDate
                ?? .distantPast,
            coordinate: coordinate,
            timeZoneIdentifier: nil,
            mediaType: mediaType,
            duration: asset.duration,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            isFavorite: asset.isFavorite,
            isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot),
            burstID: asset.representsBurst
                ? asset.burstIdentifier.map(hashIdentifier)
                : nil,
            sourceHints: sourceHints
        )
    }

    /// Fetches the asset's encoded data, downloading from iCloud when allowed.
    ///
    /// `requestImage` was the wrong API here: for an offloaded asset it invokes
    /// the handler immediately with a nil placeholder and only later with real
    /// pixels, so resuming on the first callback abandoned every download
    /// before it began — which is why a "networked" run finished in seconds
    /// having analyzed nothing. `requestImageDataAndOrientation` calls back
    /// exactly once, after the download completes.
    static func imageData(
        for asset: PHAsset,
        manager: PHImageManager,
        allowNetwork: Bool
    ) async -> (data: Data, failure: String?) {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = allowNetwork
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isSynchronous = false
        options.version = .current

        return await withCheckedContinuation { continuation in
            let resumed = Resumed()
            manager.requestImageDataAndOrientation(
                for: asset,
                options: options
            ) { data, _, _, info in
                guard resumed.claim() else { return }
                if let data, !data.isEmpty {
                    continuation.resume(returning: (data, nil))
                    return
                }
                let error = (info?[PHImageErrorKey] as? NSError)?
                    .localizedDescription
                let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
                continuation.resume(
                    returning: (
                        Data(),
                        error ?? (inCloud ? "in-cloud, not fetched" : "no data")
                    )
                )
            }
        }
    }

    /// Decodes to a bounded thumbnail. Vision reads 512 px, so decoding the
    /// full original would only cost memory.
    /// Writes a dated, geotagged JPEG. `simctl addmedia` reads EXIF, so the
    /// simulator library reproduces the real capture timeline and locations —
    /// which is what clustering actually consumes.
    static func writeMedia(
        _ image: CGImage,
        asset: PHAsset,
        index: Int,
        directory: URL
    ) {
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let url = directory.appending(path: String(format: "replay-%05d.jpg", index))
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            "public.jpeg" as CFString,
            1,
            nil
        ) else { return }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let stamp = formatter.string(from: asset.creationDate ?? Date())
        var properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: stamp,
                kCGImagePropertyExifDateTimeDigitized: stamp
            ],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFDateTime: stamp
            ]
        ]
        if let location = asset.location {
            let latitude = location.coordinate.latitude
            let longitude = location.coordinate.longitude
            properties[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: abs(latitude),
                kCGImagePropertyGPSLatitudeRef: latitude >= 0 ? "N" : "S",
                kCGImagePropertyGPSLongitude: abs(longitude),
                kCGImagePropertyGPSLongitudeRef: longitude >= 0 ? "E" : "W"
            ]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
    }

    static func decode(_ data: Data, longestSide: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longestSide
            ] as CFDictionary
        )
    }

    final class Resumed: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return false }
            done = true
            return true
        }
    }

    /// Same request set, thresholds, and normalization as
    /// `ReplayApp/Adapters/VisionAdapter.swift`, so the exported signals are
    /// directly comparable to what the device produces.
    static func analyze(
        _ image: CGImage,
        assetID: String
    ) async throws -> VisionSignals {
        // One handler, one batched perform — mirrors the app's VisionAdapter
        // (bit-identical outputs, ~3x: requests run concurrently inside the
        // handler instead of re-ingesting the image five times).
        let handler = ImageRequestHandler(image)
        let (aesthetics, faceObservations, classifications, featurePrint, textObservations) =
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

        let faces = faceObservations.map { observation in
            NormalizedRect(
                x: Double(observation.boundingBox.origin.x),
                y: Double(observation.boundingBox.origin.y),
                width: Double(observation.boundingBox.width),
                height: Double(observation.boundingBox.height)
            )
        }
        let labels = classifications
            .filter { $0.confidence >= 0.08 }
            .prefix(10)
            .map { SceneLabel($0.identifier, confidence: Double($0.confidence)) }
        let textCoverage = min(
            1,
            textObservations.reduce(0.0) { partial, observation in
                partial
                    + Double(observation.boundingBox.width)
                        * Double(observation.boundingBox.height)
            }
        )
        return VisionSignals(
            assetID: assetID,
            aestheticScore: min(1, max(0, (Double(aesthetics.overallScore) + 1) / 2)),
            isUtility: aesthetics.isUtility,
            faceRects: faces,
            sceneLabels: labels,
            featureVector: compactFeatureVector(featurePrint),
            textRegionCount: textObservations.count,
            textRegionCoverage: textCoverage
        )
    }

    static func compactFeatureVector(
        _ observation: FeaturePrintObservation
    ) -> [Double] {
        let values: [Double]
        switch observation.elementType {
        case .float:
            values = observation.data.withUnsafeBytes { bytes in
                (0..<observation.elementCount).map {
                    Double(
                        bytes.loadUnaligned(
                            fromByteOffset: $0 * MemoryLayout<Float>.stride,
                            as: Float.self
                        )
                    )
                }
            }
        case .double:
            values = observation.data.withUnsafeBytes { bytes in
                (0..<observation.elementCount).map {
                    bytes.loadUnaligned(
                        fromByteOffset: $0 * MemoryLayout<Double>.stride,
                        as: Double.self
                    )
                }
            }
        @unknown default:
            values = []
        }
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
        let norm = sqrt(buckets.reduce(0) { $0 + $1 * $1 })
        return norm > 0 ? buckets.map { $0 / norm } : buckets
    }

    static func run() async {
        redirectOutputIfDetached()
        let options = parseOptions()
        print("Replay snapshot export started \(Date().formatted())")
        if let years = options.years {
            print("Window: last \(Int(years)) years")
        }
        let status = await requestAuthorization()
        guard status == .authorized || status == .limited else {
            FileHandle.standardError.write(
                Data("Photos access was not granted (status \(status.rawValue)).\n".utf8)
            )
            exit(2)
        }

        print("Reading photo metadata…")
        let assets = fetchAssets(options: options)
        var records: [AssetRecord] = []
        var recordsByHashedID: [String: PHAsset] = [:]
        records.reserveCapacity(assets.count)
        for asset in assets {
            guard let record = makeRecord(from: asset) else { continue }
            records.append(record)
            recordsByHashedID[record.stableID] = asset
        }
        print("Found \(records.count) eligible assets.")

        var signals: [String: VisionSignals] = [:]
        var decisions: [AssetDecision] = []
        if !options.skipVision {
            let manager = PHImageManager.default()
            var analyzed = 0
            var unavailable = 0
            let started = Date()
            for record in records {
                guard let asset = recordsByHashedID[record.stableID] else { continue }
                if record.mediaType == .video {
                    // Video frame sampling needs AVAsset export; metadata-only
                    // is enough for clustering diagnostics on this pass.
                    continue
                }
                let fetched = await imageData(
                    for: asset,
                    manager: manager,
                    allowNetwork: options.allowNetwork
                )
                guard !fetched.data.isEmpty,
                      let image = decode(
                        fetched.data,
                        longestSide: visionLongestSide
                      )
                else {
                    unavailable += 1
                    if unavailable <= 3, let failure = fetched.failure {
                        print("  fetch failed: \(failure)")
                        fflush(stdout)
                    }
                    continue
                }
                if let mediaDirectory = options.mediaDirectory,
                   let display = decode(fetched.data, longestSide: 1_600) {
                    // Vision reads 512 px, but a simulator library must hold
                    // display-sized media or every asset trips the app's
                    // minimum-pixel-area junk rule.
                    writeMedia(
                        display,
                        asset: asset,
                        index: analyzed,
                        directory: mediaDirectory
                    )
                }
                if let signal = try? await analyze(image, assetID: record.stableID) {
                    signals[record.stableID] = signal
                    analyzed += 1
                }
                if analyzed > 0, analyzed.isMultiple(of: 100) {
                    let rate = Double(analyzed) / max(1, Date().timeIntervalSince(started))
                    let remaining = Double(records.count - analyzed) / max(0.001, rate)
                    print(
                        "  analyzed \(analyzed)/\(records.count)"
                            + "  (~\(Int(remaining / 60)) min left,"
                            + " \(unavailable) not local)"
                    )
                    fflush(stdout)
                }
            }
            print("Vision complete: \(analyzed) analyzed, \(unavailable) offloaded to iCloud.")
        }

        decisions = records.map { record in
            AssetDecision(
                assetID: record.stableID,
                disposition: signals[record.stableID] == nil
                    ? .pendingVision
                    : .available
            )
        }

        let snapshot = IndexSnapshot(
            assets: records,
            signals: signals,
            decisions: decisions
        )
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(snapshot).write(
                to: options.outputURL,
                options: [.atomic]
            )
            print("Wrote snapshot to \(options.outputURL.path)")
            print("DONE \(Date().formatted())")
        } catch {
            FileHandle.standardError.write(
                Data("Failed to write snapshot: \(error)\n".utf8)
            )
            exit(1)
        }
    }
}

await SnapshotExport.run()
#else
print("replay-snapshot-export requires macOS.")
#endif
