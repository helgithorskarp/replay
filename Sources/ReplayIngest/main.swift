#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO
import ReplayCore
import Vision

/// Turns *any* folder of images into a Replay test library.
///
/// The pipeline does not consume pixels — it consumes signals: an aesthetic
/// score, scene labels, face rectangles, text coverage, and a feature vector
/// per asset. Those exist for the owner's roll because their iPhone computed
/// them, which made one person's camera roll the only library the pipeline
/// could ever be measured on. This computes the same signals with the same
/// Vision requests the app uses, so a downloaded research collection, an
/// exported album, or a second person's photos become directly comparable
/// test libraries.
///
///     replay-ingest <image-folder> <output-snapshot.json> [--limit N]
///
/// Writes `<output>.json` (IndexSnapshot: assets + signals + decisions) and
/// `embeddings-v1.bin` beside it (full-precision vectors, the same sidecar
/// format a device pull carries). Capture dates come from EXIF; files without
/// one fall back to the filesystem creation date, and GPS is read when present.
enum Ingest {
    static let visionLongestSide: CGFloat = 512
    static let featureDimensions = 64

    struct Options {
        var folder: URL
        var output: URL
        var limit: Int?
        /// filename -> capture date, for collections whose EXIF was stripped.
        var dates: [String: Date]
    }

    /// Research collections routinely ship stripped EXIF and carry capture
    /// times in a sidecar instead. Without them every asset collapses onto the
    /// import day, one meaningless event, and the library tests nothing.
    /// Accepts a two-column CSV: filename,datetaken.
    static func loadDates(_ url: URL) -> [String: Date] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.timeZone = .current
        // A fixed format needs a fixed locale, or the user's calendar and
        // numbering silently refuse to parse it.
        formatter.locale = Locale(identifier: "en_US_POSIX")
        var dates: [String: Date] = [:]
        for line in text.split(whereSeparator: \.isNewline).dropFirst() {
            let parts = line.split(separator: ",", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let raw = parts[1]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ".0", with: "")
            if let date = formatter.date(from: raw) { dates[parts[0]] = date }
        }
        return dates
    }

    static func parseOptions() -> Options {
        var arguments = Array(CommandLine.arguments.dropFirst())
        var limit: Int?
        if let index = arguments.firstIndex(of: "--limit"),
           index + 1 < arguments.count,
           let value = Int(arguments[index + 1]) {
            limit = value
            arguments.removeSubrange(index...(index + 1))
        }
        var dates: [String: Date] = [:]
        if let index = arguments.firstIndex(of: "--dates"), index + 1 < arguments.count {
            dates = loadDates(URL(
                fileURLWithPath: NSString(string: arguments[index + 1]).expandingTildeInPath
            ))
            arguments.removeSubrange(index...(index + 1))
            print("dates sidecar: \(dates.count) entries")
        }
        guard arguments.count >= 2 else {
            print("usage: replay-ingest <image-folder> <output.json> [--limit N] [--dates csv]")
            exit(1)
        }
        return Options(
            folder: URL(fileURLWithPath: NSString(string: arguments[0]).expandingTildeInPath),
            output: URL(fileURLWithPath: NSString(string: arguments[1]).expandingTildeInPath),
            limit: limit,
            dates: dates
        )
    }

    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "webp"
    ]

    static func imageFiles(in folder: URL, limit: Int?) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .creationDateKey]
        guard let walker = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: keys
        ) else { return [] }
        var found: [URL] = []
        for case let url as URL in walker
        where imageExtensions.contains(url.pathExtension.lowercased()) {
            found.append(url)
            if let limit, found.count >= limit { break }
        }
        return found.sorted { $0.path < $1.path }
    }

    /// Capture metadata straight from the file: EXIF first, filesystem second.
    /// A library whose dates all collapse onto the import day would cluster
    /// into one meaningless event, so the fallback is reported, not hidden.
    struct Capture {
        var date: Date
        var width: Int
        var height: Int
        var coordinate: Coordinate?
        var fromEXIF: Bool
    }

    static func capture(of url: URL) -> Capture? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any]
        else { return nil }
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0

        var date: Date?
        var fromEXIF = false
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
           let raw = (exif[kCGImagePropertyExifDateTimeOriginal]
                      ?? exif[kCGImagePropertyExifDateTimeDigitized]) as? String {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            formatter.timeZone = .current
            date = formatter.date(from: raw)
            fromEXIF = date != nil
        }
        if date == nil {
            date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        }
        guard let date, width > 0, height > 0 else { return nil }

        var coordinate: Coordinate?
        if let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           let latitude = gps[kCGImagePropertyGPSLatitude] as? Double,
           let longitude = gps[kCGImagePropertyGPSLongitude] as? Double {
            let latitudeRef = gps[kCGImagePropertyGPSLatitudeRef] as? String ?? "N"
            let longitudeRef = gps[kCGImagePropertyGPSLongitudeRef] as? String ?? "E"
            coordinate = Coordinate(
                latitude: latitudeRef == "S" ? -latitude : latitude,
                longitude: longitudeRef == "W" ? -longitude : longitude
            )
        }
        return Capture(
            date: date,
            width: width,
            height: height,
            coordinate: coordinate,
            fromEXIF: fromEXIF
        )
    }

    /// `REPLAY_INGEST_DECODE=preview` accepts a container's own embedded
    /// preview instead of forcing a full decode of the master image. Every
    /// ProRAW DNG and most HEICs carry one, and on this roll 489 DNGs hold
    /// 65% of all still bytes — so whether that preview is good enough for
    /// Vision decides most of the cost of getting pixels. Default is the
    /// shipping behaviour: always decode the master.
    static let acceptEmbeddedPreview =
        ProcessInfo.processInfo.environment["REPLAY_INGEST_DECODE"] == "preview"
    /// A preview is only a bargain while it is still big enough to look at.
    /// Embedded previews vary from a 160 px icon to a full-size JPEG, and
    /// accepting whatever turns up analysed a mean of 108k pixels where the
    /// shipping path analyses 171k. `REPLAY_INGEST_PREVIEW_FLOOR` re-decodes
    /// the master whenever the preview comes back under the floor — the same
    /// size hedge a device would need on a `.fastFormat` delivery.
    static let previewFloor: CGFloat =
        (ProcessInfo.processInfo.environment["REPLAY_INGEST_PREVIEW_FLOOR"]
            .flatMap(Double.init)).map { CGFloat($0) } ?? 0

    static func decode(_ url: URL, longestSide: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        func thumbnail(fromMasterAlways: Bool) -> CGImage? {
            var options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longestSide
            ]
            if fromMasterAlways {
                options[kCGImageSourceCreateThumbnailFromImageAlways] = true
            } else {
                options[kCGImageSourceCreateThumbnailFromImageIfAbsent] = true
            }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        guard acceptEmbeddedPreview else { return thumbnail(fromMasterAlways: true) }
        let cheap = thumbnail(fromMasterAlways: false)
        let floor = min(previewFloor, longestSide)
        if let cheap, CGFloat(max(cheap.width, cheap.height)) >= floor { return cheap }
        return thumbnail(fromMasterAlways: true) ?? cheap
    }

    static func featurePrintValues(_ observation: FeaturePrintObservation) -> [Double] {
        switch observation.elementType {
        case .float:
            observation.data.withUnsafeBytes { bytes in
                (0..<observation.elementCount).map {
                    Double(bytes.loadUnaligned(
                        fromByteOffset: $0 * MemoryLayout<Float>.stride,
                        as: Float.self
                    ))
                }
            }
        case .double:
            observation.data.withUnsafeBytes { bytes in
                (0..<observation.elementCount).map {
                    bytes.loadUnaligned(
                        fromByteOffset: $0 * MemoryLayout<Double>.stride,
                        as: Double.self
                    )
                }
            }
        @unknown default: []
        }
    }

    /// Same reduction the app applies: average into 64 buckets, then unit
    /// length, so distances computed here mean what they mean on device.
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

    /// One definition of "which readings are worth keeping", the same one
    /// `VisionAdapter.lines(from:)` applies on the phone. The numbers live in
    /// `RecognizedTextReadings` so the two worlds cannot drift apart the way
    /// the seed and the timezone did.
    static func lines(
        from observations: [RecognizedTextObservation]
    ) -> [RecognizedTextLine] {
        var lines: [RecognizedTextLine] = []
        for observation in observations.prefix(
            RecognizedTextReadings.maximumLinesPerFrame
        ) {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= RecognizedTextReadings.minimumCharacters,
                  Double(candidate.confidence)
                    >= RecognizedTextReadings.minimumConfidence else { continue }
            lines.append(
                RecognizedTextLine(
                    text: text, confidence: Double(candidate.confidence)
                )
            )
        }
        return lines
    }

    static func analyze(_ image: CGImage) async throws -> (VisionSignals, [Float]) {
        // One handler, one batched perform — mirrors the app's VisionAdapter
        // (bit-identical outputs, ~3x: requests run concurrently inside the
        // handler instead of re-ingesting the image five times).
        let handler = ImageRequestHandler(image)

        // THE HARNESS READS THE TEXT, because otherwise the place reader does
        // not exist outside the owner's phone.
        //
        // `DetectTextRectangles` above is geometry and answers "is this a
        // screen". `RecognizeText` is what a frame SAYS, and it is the only
        // input `RecognizedTextGate` has — 622 lines of admission argument
        // whose whole job is to let a caption name Old Trafford off its own
        // ring boards. Every library this binary has ever produced arrived
        // with `recognizedText == nil` on every asset, so on every generality
        // roll that gate was dead code: it could not be measured, it could not
        // regress a gate, and no foreign library could ever show what it says.
        // The only readings this project has seen came off one phone.
        //
        // Configured to match the device request exactly — `.accurate`,
        // language correction on, default revision — because a Mac reading
        // that differs from the device reading is a THIRD pipeline, and the
        // whole point of ingesting through the same requests is that the
        // numbers transfer.
        var recognizeText = RecognizeTextRequest()
        recognizeText.recognitionLevel = .accurate
        recognizeText.usesLanguageCorrection = true

        let (
            aesthetics,
            faces,
            classifications,
            featurePrint,
            textObservations,
            recognized
        ) = try await handler.perform(
                CalculateImageAestheticsScoresRequest(),
                DetectFaceRectanglesRequest(),
                ClassifyImageRequest(),
                // PINNED. See `FeaturePrintPin`: the OS's current revision is a
                // version number Apple owns, and every fitted distance and every
                // `JunkProbe` coefficient in this project lives in this exact space.
                GenerateImageFeaturePrintRequest(.revision2),
                DetectTextRectanglesRequest(),
                recognizeText
            )

        let labels = classifications
            .filter { $0.confidence >= 0.08 }
            .prefix(10)
            .map { SceneLabel($0.identifier, confidence: Double($0.confidence)) }
        let textCoverage = min(
            1,
            textObservations.reduce(0.0) {
                $0 + Double($1.boundingBox.width) * Double($1.boundingBox.height)
            }
        )
        let values = featurePrintValues(featurePrint)
        let readings = lines(from: recognized)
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
            textRegionCoverage: textCoverage,
            recognizedText: readings.isEmpty ? nil : readings,
            // What the read was actually asked at — the same honest baseline
            // the device records, so a foreign roll's readings can be compared
            // with his phone's rather than merely counted.
            textReadLongestSide: Double(max(image.width, image.height))
        )
        return (signals, unitFullVector(values))
    }

    /// The sidecar a device pull carries: uint16 id length, id bytes,
    /// uint16 dimension, then dimension float16 values, per asset.
    static func writeSidecar(_ vectors: [(String, [Float])], to url: URL) {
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
        try? data.write(to: url)
        // …and beside it, the revision these prints were generated at. See
        // `FeaturePrintPin`: a sidecar whose space nobody recorded is a set of
        // distances trusted on faith.
        FeaturePrintPin.recordRevision(besides: url)
    }

    static func run() async {
        let options = parseOptions()
        let files = imageFiles(in: options.folder, limit: options.limit)
        guard !files.isEmpty else {
            print("no images found under \(options.folder.path)")
            exit(1)
        }
        print("found \(files.count) images")

        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var vectors: [(String, [Float])] = []
        var withoutEXIFDate = 0
        var geotagged = 0
        var failed = 0

        for (index, file) in files.enumerated() {
            guard var capture = capture(of: file) else { failed += 1; continue }
            if let supplied = options.dates[file.lastPathComponent] {
                capture.date = supplied
                capture.fromEXIF = true
            }
            if !capture.fromEXIF { withoutEXIFDate += 1 }
            if capture.coordinate != nil { geotagged += 1 }
            let id = "ingest-\(String(format: "%06d", index))"
            let record = AssetRecord(
                stableID: id,
                creationDate: capture.date,
                coordinate: capture.coordinate,
                timeZoneIdentifier: TimeZone.current.identifier,
                mediaType: .photo,
                duration: 0,
                pixelWidth: capture.width,
                pixelHeight: capture.height
            )
            guard let image = decode(file, longestSide: visionLongestSide),
                  let analysis = try? await analyze(image)
            else { failed += 1; continue }
            let (rawSignal, fullVector) = analysis
            var signal = rawSignal
            signal.assetID = id
            assets.append(record)
            signals[id] = signal
            vectors.append((id, fullVector))
            if (index + 1) % 200 == 0 {
                print("  analyzed \(index + 1)/\(files.count)")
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
        writeSidecar(
            vectors,
            to: options.output.deletingLastPathComponent()
                .appendingPathComponent("embeddings-v1.bin")
        )
        print("""
        wrote \(assets.count) assets to \(options.output.path)
          sidecar: \(vectors.count) vectors (\(vectors.first?.1.count ?? 0)-d)
          geotagged: \(geotagged)
          no EXIF capture date (filesystem fallback): \(withoutEXIFDate)
          failed to analyze: \(failed)
        """)
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--emit-days") {
    LibraryIngest.emitDays(arguments)
} else if arguments.contains("--plates") {
    Plates.run(arguments)
} else if arguments.contains("--thumbs") {
    await Thumbs.run(arguments)
} else if arguments.contains("--manifest") {
    await LibraryIngest.run(arguments)
} else {
    await Ingest.run()
}
#endif
