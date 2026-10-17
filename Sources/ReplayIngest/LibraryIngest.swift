#if os(macOS)
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import ReplayCore
import Vision

/// Ingest driven by a Photos-library manifest rather than by sniffing a folder.
///
/// The folder path is fine for a downloaded research collection, but it cannot
/// see what the phone sees. `PHAsset` carries a screenshot flag, a favourite
/// flag, live-photo and burst identity, and source hints for screen recordings
/// and saved-from-web images — every one of them an input to the junk walls,
/// and every one of them absent from a JPEG on disk. Running the pipeline on
/// macOS without them measured a *different* pipeline than the one that ships.
///
/// The manifest carries those fields straight out of the library database, and
/// the asset's UUID becomes its stable ID, so a verdict in the ground truth
/// points back at an actual file that can be looked at.
///
///     replay-ingest --manifest <manifest.json> <output.json> [--cache <dir>]
///                   [--limit N] [--workers N] [--only-day YYYY-MM-DD]
///
/// Analysis is cached per asset. The camera-roll download runs for hours, so
/// this is expected to be run repeatedly against a growing library and must
/// never redo work: assets whose originals have not arrived yet are skipped
/// and counted, not treated as failures.
enum LibraryIngest {
    /// The pixels the device hands Vision. `REPLAY_INGEST_SIDE` exists so the
    /// loop can ask what a *cheaper* fetch would cost the feed: the phone pays
    /// for these pixels twice over, once in iCloud bytes and once in decode,
    /// and nothing outside a measured generation can say whether 512 is a
    /// requirement or an assumption. Unset = the shipping value.
    static let visionLongestSide: CGFloat =
        environmentValue("REPLAY_INGEST_SIDE").map { CGFloat($0) } ?? 512
    static let featureDimensions = 64
    /// Matches `VisionAdapter.maximumVideoSamples` — the device samples the
    /// same frames, so the hero frame and per-frame signals agree. Twelve
    /// frames per clip is the single largest block of Vision work in the
    /// pass (393 clips ≈ 4,700 analyses, more than the 4,585 photographs),
    /// so `REPLAY_INGEST_VIDEO_SAMPLES` lets the loop price it.
    static let maximumVideoSamples =
        environmentValue("REPLAY_INGEST_VIDEO_SAMPLES").map { Int($0) } ?? 12
    /// Emulates an iCloud-served derivative: the original is first reduced to
    /// this longest side and re-encoded as JPEG at
    /// `REPLAY_INGEST_DERIVATIVE_QUALITY`, and only that image reaches Vision.
    /// Unset = the original's own pixels, which is what the phone downloads
    /// today.
    static let derivativeSide: CGFloat? =
        environmentValue("REPLAY_INGEST_DERIVATIVE_SIDE").map { CGFloat($0) }
    static let derivativeQuality: Double =
        environmentValue("REPLAY_INGEST_DERIVATIVE_QUALITY") ?? 0.75

    static func environmentValue(_ name: String) -> Double? {
        ProcessInfo.processInfo.environment[name].flatMap(Double.init)
    }

    /// The JPEG bytes a server-side derivative would be, so the analysis sees
    /// compression artefacts and not just a resample.
    static func derivativeData(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, "public.jpeg" as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: quality
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// The pixels Vision is given, by whichever route the run is pricing.
    ///
    /// The derivative is decoded back through the SAME ImageIO thumbnail call
    /// the shipping path uses, rather than a CGContext redraw — a redraw picks
    /// its own colour space and resampler, and an early version of this
    /// experiment charged that difference to the derivative and read it as a
    /// quality collapse.
    static func visionImage(from url: URL) -> CGImage? {
        guard let derivativeSide else {
            return Ingest.decode(url, longestSide: visionLongestSide)
        }
        guard let derivative = Ingest.decode(url, longestSide: derivativeSide),
              let data = derivativeData(derivative, quality: derivativeQuality),
              let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: visionLongestSide
        ] as CFDictionary)
    }
    /// Bumped whenever the analysis changes shape. A stale cache silently
    /// mixing two analyses would be worse than no cache.
    ///
    /// 3: `RecognizeTextRequest` joined the batch. Every cached analysis
    /// before this one has `recognizedText == nil` — not "this frame says
    /// nothing", but "nobody asked" — and a run that mixed the two would
    /// report the place reader's yield over a library that was half-read.
    static let analysisVersion = 3

    struct ManifestEntry: Decodable {
        var uuid: String
        var date: Date
        var day: String
        var tzOffset: Int
        var media: String
        var duration: Double
        var path: String?
        var lat: Double?
        var lon: Double?
        var width: Int
        var height: Int
        var screenshot: Bool
        var favorite: Bool
        var burstID: String?
        var sourceHints: [String]
        /// Whether the original's own header names the camera that shot it.
        ///
        /// Optional so an older manifest still decodes: absent means "not
        /// read", which `AssetRecord.hasCameraMetadata` already defines as
        /// unknown, and unknown is what every consumer got before this field
        /// existed. Emitting it is `Tools/loop/manifest.py`'s job.
        var hasCameraMetadata: Bool?
    }

    struct CachedAnalysis: Codable {
        var version: Int
        var signals: VisionSignals
        var fullVector: [Float]
    }

    struct Options {
        var manifest: URL
        var output: URL
        var cache: URL
        var limit: Int?
        var workers: Int
        var onlyDay: String?
    }

    static func record(from entry: ManifestEntry) -> AssetRecord {
        let coordinate = entry.lat.flatMap { lat in
            entry.lon.map { Coordinate(latitude: lat, longitude: $0) }
        }
        let media: MediaType = switch entry.media {
        case "video": .video
        case "livePhoto": .livePhoto
        default: .photo
        }
        return AssetRecord(
            stableID: entry.uuid,
            creationDate: entry.date,
            coordinate: coordinate,
            // Coordinate-derived only, and deliberately nil without one — that
            // is exactly what `PhotoLibraryAdapter` hands Core, and Core then
            // falls back to the device timezone. The library *does* record the
            // true capture offset, and using it here would assign better days
            // than the phone assigns; it would also mean tuning against a
            // pipeline the phone does not run. (That gap is worth closing on
            // the device side: an ungeotagged holiday photo currently lands on
            // the wrong local day.)
            timeZoneIdentifier: coordinate.map(CoreTimeZoneResolver.identifier(for:)),
            mediaType: media,
            duration: media == .video ? entry.duration : 0,
            pixelWidth: entry.width,
            pixelHeight: entry.height,
            isFavorite: entry.favorite,
            isScreenshot: entry.screenshot,
            burstID: entry.burstID,
            sourceHints: Set(entry.sourceHints.compactMap(SourceHint.init(rawValue:))),
            // The strongest single junk signal there is — 96% of headerless
            // photos and 91% of headerless videos were clutter on the labelled
            // roll — and until now it was real on device and always nil here.
            // `JunkProbe.assetScalars` read the gap as 0.5 and
            // M2VisionPolicy's tiered condemn bar never engaged, so the
            // question the junk rule actually turns on (was this taken by a
            // camera, or acquired from a screen) could not be measured offline
            // at all. Passing it through is the whole fix; nothing else in the
            // pipeline needed changing.
            hasCameraMetadata: entry.hasCameraMetadata
        )
    }

    /// The local capture day, computed by the same rule Core uses to group
    /// assets into days and events.
    ///
    /// Every Python tool in the loop — contact sheets, coverage scoring, the
    /// review page — buckets by day, and if it buckets differently from the
    /// pipeline then the ground truth and the generations are indexed on two
    /// different calendars. That mismatch is invisible and it silently
    /// misaligns exactly the days that matter most, because a trip is where
    /// the two rules disagree. So the day is emitted from here rather than
    /// recomputed over there.
    static func emitDays(_ arguments: [String]) {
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
        guard let manifestPath = take("--manifest"), let out = take("--emit-days") else {
            print("usage: replay-ingest --manifest <m.json> --emit-days <days.json>")
            exit(1)
        }
        let fallback = TimeZone(identifier: take("--fallback-zone") ?? "Atlantic/Reykjavik")
            ?? .gmt

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: expand(manifestPath)),
              let entries = try? decoder.decode([ManifestEntry].self, from: data)
        else { print("could not read manifest"); exit(1) }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")

        var days: [String: String] = [:]
        for entry in entries {
            let asset = record(from: entry)
            formatter.timeZone = ReplayLocalCalendar.timeZone(for: asset, fallback: fallback)
            days[entry.uuid] = formatter.string(from: entry.date)
        }
        if let encoded = try? JSONEncoder().encode(days) {
            try? encoded.write(to: expand(out))
        }
        let shifted = zip(entries, entries.map { days[$0.uuid] }).filter { $0.1 != $0.0.day }.count
        print("emitted \(days.count) days (\(shifted) differ from the raw capture-offset day)")
    }

    // MARK: - Video

    /// Frame-for-frame the device's `VisionAdapter.scoreVideo`: same sample
    /// count, same step, same 512px generator, same best-aesthetic hero.
    static func analyzeVideo(
        _ url: URL,
        assetID: String
    ) async -> (VisionSignals, [Float])? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return nil }
        let seconds = max(0, CMTimeGetSeconds(duration))
        guard seconds.isFinite, seconds > 0 else { return nil }

        let sampleCount = min(maximumVideoSamples, max(1, Int(ceil(seconds))))
        let step = max(1, seconds / Double(sampleCount))
        let times = (0..<sampleCount).map {
            CMTime(seconds: min(seconds - 0.001, Double($0) * step), preferredTimescale: 600)
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: visionLongestSide, height: visionLongestSide)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.15, preferredTimescale: 600)

        var frames: [(time: Double, signals: VisionSignals, full: [Float])] = []
        for time in times {
            guard let (image, actual) = try? await generator.image(at: time),
                  let analysis = try? await Ingest.analyze(image)
            else { continue }
            frames.append((CMTimeGetSeconds(actual), analysis.0, analysis.1))
        }
        guard let best = frames.max(by: { $0.signals.aestheticScore < $1.signals.aestheticScore })
        else { return nil }

        let videoFrames = frames.map {
            VideoFrameSignal(
                time: $0.time,
                aestheticScore: $0.signals.aestheticScore,
                isUtility: $0.signals.isUtility,
                faceRects: $0.signals.faceRects,
                sceneLabels: $0.signals.sceneLabels,
                featureVector: $0.signals.featureVector,
                textRegionCount: $0.signals.textRegionCount,
                textRegionCoverage: $0.signals.textRegionCoverage
            )
        }
        // Every sampled frame's reading, not just the best one's — the device
        // rule, through the device's own fold. A sign can be legible in the
        // second sample and gone by the sixth, and the gate's whole argument
        // is that the same characters turn up twice; see
        // `RecognizedTextReadings` for why the repeats survive and at what
        // confidence.
        let readings = RecognizedTextReadings.acrossVideoSamples(
            frames.map { $0.signals.recognizedText ?? [] }
        )
        let signals = VisionSignals(
            assetID: assetID,
            aestheticScore: best.signals.aestheticScore,
            isUtility: best.signals.isUtility,
            faceRects: best.signals.faceRects,
            sceneLabels: best.signals.sceneLabels,
            featureVector: best.signals.featureVector,
            videoFrames: videoFrames,
            textRegionCount: best.signals.textRegionCount,
            textRegionCoverage: best.signals.textRegionCoverage,
            recognizedText: readings.isEmpty ? nil : readings,
            // Video frames are generated at `visionLongestSide` and stay
            // there, exactly as on the device: a clip's text is read across
            // twelve samples rather than once.
            textReadLongestSide: Double(visionLongestSide)
        )
        return (signals, best.full)
    }

    static let movieExtensions: Set<String> = ["mov", "mp4", "m4v"]

    /// A still for something the pipeline treats as a still.
    ///
    /// A live photo is two files, and an export can leave only the motion clip
    /// behind. The device scores a live photo off its still image, so when the
    /// clip is all that arrived, its first frame stands in — which keeps the
    /// asset in the run instead of dropping it, and drops it nowhere near the
    /// video code path, whose 12-frame hero selection would be the wrong
    /// analysis for a photograph.
    static func decodeStill(at url: URL) -> CGImage? {
        guard movieExtensions.contains(url.pathExtension.lowercased()) else {
            return visionImage(from: url)
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: visionLongestSide, height: visionLongestSide)
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity
        return try? generator.copyCGImage(at: .zero, actualTime: nil)
    }

    // MARK: - Driver

    static func parseOptions(_ arguments: [String]) -> Options {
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
        guard let manifest = take("--manifest") else {
            print("usage: replay-ingest --manifest <manifest.json> <output.json>")
            exit(1)
        }
        let cache = take("--cache")
        let limit = take("--limit").flatMap(Int.init)
        // ONE NUMBER, COMPILED INTO BOTH WORLDS. The harness scored six wide
        // while the App scored one at a time, and the App has now caught up —
        // so the width belongs where `feedSeed` and `calibrationSampleSize`
        // already live, rather than being retyped here as a bare literal.
        // Widths are output-invariant on both sides (proved by digest), so the
        // constant costs the harness nothing but agreement.
        let workers = take("--workers").flatMap(Int.init)
            ?? DeviceFeedDefaults.visionScoringWidth
        let onlyDay = take("--only-day")
        let positional = arguments.filter { !$0.hasPrefix("--") }
        guard let output = positional.first else {
            print("usage: replay-ingest --manifest <manifest.json> <output.json>")
            exit(1)
        }
        let outputURL = expand(output)
        return Options(
            manifest: expand(manifest),
            output: outputURL,
            cache: cache.map(expand)
                ?? outputURL.deletingLastPathComponent().appendingPathComponent("analysis-cache"),
            limit: limit,
            workers: max(1, workers),
            onlyDay: onlyDay
        )
    }

    static func run(_ arguments: [String]) async {
        let options = parseOptions(arguments)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: options.manifest),
              var entries = try? decoder.decode([ManifestEntry].self, from: data)
        else {
            print("could not read manifest at \(options.manifest.path)")
            exit(1)
        }
        if let day = options.onlyDay { entries = entries.filter { $0.day == day } }
        if let limit = options.limit { entries = Array(entries.prefix(limit)) }

        try? FileManager.default.createDirectory(
            at: options.cache, withIntermediateDirectories: true
        )
        print("manifest: \(entries.count) assets, cache \(options.cache.path)")

        // The download runs for hours in parallel with this; assets whose
        // originals have not landed are simply not ready yet.
        let present = entries.filter {
            guard let path = $0.path else { return false }
            return FileManager.default.fileExists(atPath: path)
        }
        print("originals on disk: \(present.count)/\(entries.count)")

        let counters = Counters()
        let cacheDirectory = options.cache
        // THE SAME WORKER/FOLD SHAPE THE APP NOW RUNS. Assets are analysed
        // `workers` at a time and folded back in manifest order through the
        // shared `PlanOrderBuffer`, so this binary exercises the ordering
        // machinery the phone depends on every time a library is ingested —
        // and running it at two widths over the same manifest is the digest
        // proof that width does not move a byte of the output.
        var buffer = PlanOrderBuffer<Int>()
        await withTaskGroup(of: Int.self) { group in
            var iterator = present.enumerated().makeIterator()
            var inFlight = 0

            func submit(_ index: Int, _ entry: ManifestEntry) {
                group.addTask {
                    await analyzeAndCache(entry, cache: cacheDirectory, counters: counters)
                    return index
                }
            }
            while inFlight < options.workers, let (index, entry) = iterator.next() {
                submit(index, entry); inFlight += 1
            }
            while let finished = await group.next() {
                inFlight -= 1
                buffer.insert(finished, at: finished)
                while buffer.nextReady() != nil {
                    await counters.tick(total: present.count)
                }
                while inFlight < options.workers,
                      buffer.count < 2 * options.workers,
                      let (index, entry) = iterator.next() {
                    submit(index, entry); inFlight += 1
                }
            }
        }

        // Assemble from cache: everything analysed in this run plus everything
        // analysed in previous ones.
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var vectors: [(String, [Float])] = []
        for entry in entries {
            let url = cacheDirectory.appendingPathComponent("\(entry.uuid).json")
            guard let data = try? Data(contentsOf: url),
                  let cached = try? JSONDecoder().decode(CachedAnalysis.self, from: data),
                  cached.version == analysisVersion
            else { continue }
            assets.append(record(from: entry))
            signals[entry.uuid] = cached.signals
            vectors.append((entry.uuid, cached.fullVector))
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
        if let encoded = try? encoder.encode(snapshot) {
            try? encoded.write(to: options.output)
        }
        Ingest.writeSidecar(
            vectors,
            to: options.output.deletingLastPathComponent()
                .appendingPathComponent("embeddings-v1.bin")
        )

        let videos = assets.filter { $0.mediaType == .video }.count
        let failed = await counters.failed
        print("""

        wrote \(options.output.path)
          assets in snapshot   \(assets.count)
          videos               \(videos)
          live photos          \(assets.filter { $0.mediaType == .livePhoto }.count)
          screenshots          \(assets.filter(\.isScreenshot).count)
          geotagged            \(assets.filter { $0.coordinate != nil }.count)
          waiting on download  \(entries.count - present.count)
          failed to analyse    \(failed)
        \(await counters.costLine)
          vision longest side  \(Int(visionLongestSide))
          video samples        \(maximumVideoSamples)
          derivative side      \(derivativeSide.map { String(Int($0)) } ?? "none (original)")
        """)
    }

    static func analyzeAndCache(
        _ entry: ManifestEntry,
        cache: URL,
        counters: Counters
    ) async {
        let cacheURL = cache.appendingPathComponent("\(entry.uuid).json")
        if let data = try? Data(contentsOf: cacheURL),
           let cached = try? JSONDecoder().decode(CachedAnalysis.self, from: data),
           cached.version == analysisVersion {
            await counters.cached()
            return
        }
        guard let path = entry.path else { await counters.fail(); return }
        let url = URL(fileURLWithPath: path)

        var result: (VisionSignals, [Float])?
        if entry.media == "video" {
            let start = Date()
            result = await analyzeVideo(url, assetID: entry.uuid)
            await counters.spent(video: Date().timeIntervalSince(start))
        } else {
            // Split so the run can say which half a cheaper fetch would buy:
            // getting the pixels, or looking at them.
            let decodeStart = Date()
            let image = decodeStill(at: url)
            let decodeSeconds = Date().timeIntervalSince(decodeStart)
            let analyzeStart = Date()
            var analysis: (VisionSignals, [Float])?
            if let image { analysis = try? await Ingest.analyze(image) }
            await counters.spent(
                decode: decodeSeconds,
                analyze: Date().timeIntervalSince(analyzeStart),
                pixels: image.map { $0.width * $0.height } ?? 0,
                sourceBytes: (try? FileManager.default
                    .attributesOfItem(atPath: path)[.size] as? Int) .flatMap { $0 } ?? 0,
                kind: url.pathExtension.lowercased()
            )
            if var signals = analysis?.0, let analysis {
                signals.assetID = entry.uuid
                result = (signals, analysis.1)
            }
        }
        guard let result else { await counters.fail(); return }

        let payload = CachedAnalysis(
            version: analysisVersion, signals: result.0, fullVector: result.1
        )
        if let encoded = try? JSONEncoder().encode(payload) {
            try? encoded.write(to: cacheURL)
        }
        await counters.done()
    }

    actor Counters {
        private(set) var analysed = 0
        private(set) var fromCache = 0
        private(set) var failed = 0
        private(set) var decodeSeconds = 0.0
        private(set) var analyzeSeconds = 0.0
        private(set) var videoSeconds = 0.0
        private(set) var stillsTimed = 0
        private(set) var pixelsAnalysed = 0
        private(set) var sourceBytes = 0
        private var lastPrint = Date.distantPast

        func done() { analysed += 1 }
        func cached() { fromCache += 1 }
        func fail() { failed += 1 }

        /// Decode cost by container. 489 ProRAW DNGs are 65% of the still
        /// bytes on this roll; a mean over all stills would hide them.
        private(set) var byKind: [String: (count: Int, seconds: Double, bytes: Int)] = [:]

        func spent(
            decode: Double,
            analyze: Double,
            pixels: Int,
            sourceBytes: Int,
            kind: String = ""
        ) {
            decodeSeconds += decode
            analyzeSeconds += analyze
            stillsTimed += 1
            pixelsAnalysed += pixels
            self.sourceBytes += sourceBytes
            var entry = byKind[kind] ?? (0, 0, 0)
            entry.count += 1
            entry.seconds += decode
            entry.bytes += sourceBytes
            byKind[kind] = entry
        }

        func spent(video: Double) { videoSeconds += video }

        /// Worker-seconds, not wall — the run is parallel, so these sum past
        /// the elapsed time and are only comparable between runs at the same
        /// worker count.
        var costLine: String {
            let stills = max(1, stillsTimed)
            return """
              stills timed         \(stillsTimed)
              decode worker-s      \(String(format: "%.1f", decodeSeconds)) \
            (\(String(format: "%.1f", decodeSeconds / Double(stills) * 1000)) ms each)
              analyse worker-s     \(String(format: "%.1f", analyzeSeconds)) \
            (\(String(format: "%.1f", analyzeSeconds / Double(stills) * 1000)) ms each)
              video worker-s       \(String(format: "%.1f", videoSeconds))
              mean analysed pixels \(pixelsAnalysed / stills)
              source bytes read    \(String(format: "%.2f", Double(sourceBytes) / 1e9)) GB
            \(byKind.sorted { $0.value.seconds > $1.value.seconds }.map {
                let (kind, entry) = $0
                return "  \(kind.padding(toLength: 6, withPad: " ", startingAt: 0)) "
                    + "n=\(entry.count) "
                    + "decode \(String(format: "%.1f", entry.seconds))s "
                    + "(\(String(format: "%.0f", entry.seconds / Double(max(1, entry.count)) * 1000)) ms each) "
                    + "\(String(format: "%.2f", Double(entry.bytes) / 1e9)) GB"
            }.joined(separator: "\n  "))
            """
        }

        func tick(total: Int) {
            let seen = analysed + fromCache + failed
            guard Date().timeIntervalSince(lastPrint) > 10 else { return }
            lastPrint = Date()
            print("  \(seen)/\(total)  analysed \(analysed)  cached \(fromCache)  failed \(failed)")
            fflush(stdout)
        }
    }
}
#endif
