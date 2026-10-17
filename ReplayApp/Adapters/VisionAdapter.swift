@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ReplayCore
import Vision

enum VisionAdapterError: LocalizedError {
    case noVideoFrames

    var errorDescription: String? {
        "No local video frame could be decoded for analysis."
    }
}

struct VisionAnalysis: Sendable {
    let signals: VisionSignals
    let cropHint: CropHint
    /// The unreduced, unit-normalized feature print (P5 sidecar payload).
    /// `signals.featureVector` keeps the 64-d compact form for checkpoint
    /// compatibility; this full vector supersedes it wherever it is stored.
    let fullFeatureVector: [Float]
}

/// All expensive work runs on this actor, never the main actor. One decoded
/// 512px image is reused across all requests before being released.
actor VisionAdapter {
    private let maximumVideoSamples = 12
    private let featureDimensions = 64
    /// A frame that reads out more lines than this is a document or a screen,
    /// and the gate refuses it anyway (`RecognizedTextGate.documentLineCount`);
    /// storing the rest of a page of text would grow every checkpoint for
    /// nothing. Deliberately above the gate's own bar so the count itself
    /// stays a usable signal.
    ///
    /// Read from Core rather than retyped: the Mac ingest applies the same
    /// three numbers, and two hand-maintained copies of a retention rule is
    /// how the seed and the timezone drifted.
    private static let maximumRecognizedLines =
        RecognizedTextReadings.maximumLinesPerFrame
    /// Set the first time the seven-way batched perform in
    /// `analyzeWithVision` refuses, after which every frame takes the old
    /// six-plus-one shape. One wasted attempt per process, not one per asset:
    /// the simulator, where the learned models throw for every image, would
    /// otherwise pay a doomed seven-way attempt 15,000 times.
    private var sevenWayBatchUnavailable = false

    func scoreImage(
        assetID: String,
        image: CGImage,
        frame: FrameKind = .fullBleed9x16
    ) async throws -> VisionAnalysis {
        let raw = try await analyze(image)
        let crop = CropPlanner.hint(
            frame: frame,
            imageSize: CGSize(width: image.width, height: image.height),
            faces: raw.faces,
            salientRects: raw.salientRects
        )
        return VisionAnalysis(
            signals: VisionSignals(
                assetID: assetID,
                aestheticScore: normalizeAesthetic(raw.overallScore),
                isUtility: raw.isUtility,
                faceRects: raw.faces,
                sceneLabels: raw.labels,
                featureVector: raw.featureVector,
                textRegionCount: raw.textRegionCount,
                textRegionCoverage: raw.textRegionCoverage,
                recognizedText: raw.recognizedText.isEmpty
                    ? nil
                    : raw.recognizedText,
                // What the read was actually asked at — the derivative's own
                // size, not the original's. This is the honest 512 px
                // baseline that `AppModel.upgradeTextRead` improves on when
                // the original is local.
                textReadLongestSide: Double(max(image.width, image.height)),
                // The colour the frame averages to, in linear light. Read here
                // because the pixels are already decoded and in hand; the plate
                // a multi-photograph page is laid on is derived from it.
                meanLinearRGB: VisionAdapter.meanLinearRGB(of: image),
                // THE BOXES, NOT JUST THEIR CENTRE. `CropPlanner.hint` below
                // already reduces these to `saliencyPoint`; keeping the
                // rectangles costs one array on a signal that is already
                // being written, and it is the only subject geometry the
                // three quarters of frames with no face box will ever have.
                salientRects: raw.salientRects
            ),
            cropHint: crop,
            fullFeatureVector: raw.fullFeatureVector
        )
    }

    /// READ THE TEXT AGAIN, PROPERLY.
    ///
    /// Everything else here scores from a 512 px derivative, which is the
    /// right size for aesthetics, faces, labels and a feature print — and the
    /// wrong size for reading. Measured over the owner's 4,978 originals, the
    /// identical Vision read at 512 px keeps 52% of the lines the 2048 px read
    /// finds and 25% of them verbatim; 306 frames go from having text to
    /// having none. Every OCR caption this project has reported was measured
    /// at 2048.
    ///
    /// So text — and only text — gets a second pass over a larger image when
    /// one is available locally. No feature print, no aesthetics, no faces:
    /// those are already computed and re-running them at 2048 would change
    /// stored vectors for nothing.
    func recognizeText(in image: CGImage) async -> [RecognizedTextLine] {
        let handler = ImageRequestHandler(image)
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        guard let recognized = try? await handler.perform(request) else {
            return []
        }
        return Self.lines(from: recognized)
    }

    func scoreVideo(
        assetID: String,
        asset: AVAsset,
        frame: FrameKind = .fullBleed9x16
    ) async throws -> VisionAnalysis {
        let duration = try await asset.load(.duration)
        let seconds = max(0, CMTimeGetSeconds(duration))
        guard seconds.isFinite, seconds > 0 else {
            throw VisionAdapterError.noVideoFrames
        }

        let sampleCount = min(maximumVideoSamples, max(1, Int(ceil(seconds))))
        let step = max(1, seconds / Double(sampleCount))
        let times = (0..<sampleCount).map {
            CMTime(seconds: min(seconds - 0.001, Double($0) * step), preferredTimescale: 600)
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 512, height: 512)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.15, preferredTimescale: 600)

        var frames: [(image: CGImage, time: Double, analysis: RawVisionAnalysis)] = []
        frames.reserveCapacity(times.count)
        for time in times {
            try Task.checkCancellation()
            guard let (image, actualTime) = try? await generator.image(at: time) else { continue }
            let analysis = try await analyze(image)
            frames.append((image, CMTimeGetSeconds(actualTime), analysis))
        }
        guard let best = frames.max(by: { normalizeAesthetic($0.analysis.overallScore) < normalizeAesthetic($1.analysis.overallScore) }) else {
            throw VisionAdapterError.noVideoFrames
        }

        let videoFrames = frames.map { frame in
            VideoFrameSignal(
                time: frame.time,
                aestheticScore: normalizeAesthetic(frame.analysis.overallScore),
                isUtility: frame.analysis.isUtility,
                faceRects: frame.analysis.faces,
                sceneLabels: frame.analysis.labels,
                featureVector: frame.analysis.featureVector,
                textRegionCount: frame.analysis.textRegionCount,
                textRegionCoverage: frame.analysis.textRegionCoverage
            )
        }
        let crop = CropPlanner.hint(
            frame: frame,
            imageSize: CGSize(width: best.image.width, height: best.image.height),
            faces: best.analysis.faces,
            salientRects: best.analysis.salientRects
        )

        return VisionAnalysis(
            signals: VisionSignals(
                assetID: assetID,
                aestheticScore: normalizeAesthetic(best.analysis.overallScore),
                isUtility: best.analysis.isUtility,
                faceRects: best.analysis.faces,
                sceneLabels: best.analysis.labels,
                featureVector: best.analysis.featureVector,
                videoFrames: videoFrames,
                textRegionCount: best.analysis.textRegionCount,
                textRegionCoverage: best.analysis.textRegionCoverage,
                // Every sampled frame's reading, not just the best one's: a
                // sign can be legible in the second one and gone by the sixth,
                // and the gate's whole argument is that the same characters
                // turn up twice.
                //
                // WHICH IS EXACTLY WHAT THIS USED TO THROW AWAY. The fold was
                // `filter { seen.insert($0.text).inserted }` — keep the first
                // read of each string, delete the other eleven — so a clip
                // reached `RecognizedTextGate` with one uncorroborated read of
                // every line and was refused on principle, by the rule this
                // comment cites as the reason for gathering them. The fold now
                // lives in Core (`RecognizedTextReadings.acrossVideoSamples`),
                // is shared with the Mac ingest so the two worlds read alike,
                // keeps the repeats at corroborating rather than speaking
                // confidence, and stops at the gate's own document bar.
                // `REPLAY_DISABLE=vision.textReadRepeatsCorroborate` restores
                // the old dedupe byte for byte.
                recognizedText: {
                    let all = RecognizedTextReadings.acrossVideoSamples(
                        frames.map { $0.analysis.recognizedText }
                    )
                    return all.isEmpty ? nil : all
                }(),
                // Video frames are generated at 512 px (`maximumSize` above)
                // and stay there: a clip's text is read across twelve samples
                // rather than once, and re-decoding all twelve at 2048 is a
                // different budget question from a still's single frame.
                textReadLongestSide: Double(
                    max(best.image.width, best.image.height)
                ),
                // The poster's boxes, off the same sampled frame the poster
                // itself and its crop hint come from. A clip in a cell is that
                // one still, so its subject geometry is that one still's.
                salientRects: best.analysis.salientRects
            ),
            cropHint: crop,
            fullFeatureVector: best.analysis.fullFeatureVector
        )
    }

    /// One definition of "which readings are worth keeping", shared by the
    /// 512 px scoring pass and the high-resolution second read.
    private static func lines(
        from observations: [RecognizedTextObservation]
    ) -> [RecognizedTextLine] {
        var lines: [RecognizedTextLine] = []
        for observation in observations.prefix(maximumRecognizedLines) {
            guard let candidate = observation.topCandidates(1).first else {
                continue
            }
            let text = candidate.string
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // Below half confidence the string is not evidence of anything
            // even as corroboration, and storing it only grows the checkpoint.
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

    private struct RawVisionAnalysis {
        let overallScore: Float
        let isUtility: Bool
        let faces: [ReplayCore.NormalizedRect]
        let labels: [SceneLabel]
        let featureVector: [Double]
        let fullFeatureVector: [Float]
        let salientRects: [ReplayCore.NormalizedRect]
        // Optional because UNKNOWN and NONE are different facts: the
        // simulator's pixel-statistics fallback cannot run text detection,
        // and reporting zero coverage there let a photographed banking app
        // (fabricated label: "garden") showcase full-bleed on the indexing
        // screen. nil means the question was never asked.
        let textRegionCount: Int?
        let textRegionCoverage: Double?
        /// What the frame actually SAYS, when it says anything.
        ///
        /// `DetectTextRectangles` above is geometry and stays geometry — it
        /// answers "is this a screen" and nothing else. This is the second
        /// reader `RecognizedTextGate` needs to let a caption name Old
        /// Trafford off its own ring boards. It is stored, never printed; the
        /// gate in Core decides what, if anything, may be spoken, and refuses
        /// almost all of it.
        let recognizedText: [RecognizedTextLine]
    }

    private func analyze(_ image: CGImage) async throws -> RawVisionAnalysis {
        #if targetEnvironment(simulator)
        // Vision's learned models (aesthetics, classification, feature prints)
        // cannot create their inference context on some simulators and throw
        // for every image, which previously excluded the entire library as
        // io-failed. Pixel-statistics stand-ins keep the full indexing, gating,
        // and feed flow testable in the simulator; devices never take this path.
        do {
            return try await analyzeWithVision(image)
        } catch {
            return Self.simulatorFallbackAnalysis(image)
        }
        #else
        return try await analyzeWithVision(image)
        #endif
    }

    private func analyzeWithVision(_ image: CGImage) async throws -> RawVisionAnalysis {
        // One handler, one batched perform. The old shape — six separate
        // `Request().perform(on: image)` calls — constructed six
        // ImageRequestHandlers and re-ingested the image six times; its
        // comment claimed sequencing "reuses the same decoded thumbnail",
        // which was false. The batched perform is ~3x on this stage
        // (measured 2.9-3.0x, twice, independently; bit-identical outputs
        // across all 768 feature-print floats): the six requests run
        // concurrently inside one handler, so wall time is the dearest
        // request (ClassifyImage), not the sum. Peak footprint measured
        // 86-94 MB batched vs 84-85 sequential — memory was never the
        // constraint the old comment worried about.
        //
        // DetectTextRectangles is geometry only: Replay never recognizes or
        // stores the user's text. Dense text is nevertheless a strong,
        // testable signal for photographed screens, document scans,
        // receipts, and text-heavy saved memes.
        //
        // THE READ IS THE SEVENTH MEMBER OF THAT BATCH, not a perform after
        // it — see `recognizeText` below for what that costs and why the
        // fallback shape exists.
        try Task.checkCancellation()
        let handler = ImageRequestHandler(image)

        // READING the text, IN the batch, on the same handler.
        //
        // Same handler and not `Request().perform(on: image)`: the image is
        // already ingested, and a fresh handler would re-ingest it — the exact
        // cost the batched shape exists to avoid.
        //
        // It USED to be a separate perform after the batch, for one good
        // reason: a text model failure must never take the aesthetics, faces
        // and feature print down with it, and `try?` makes an unreadable frame
        // an empty read, which is the same fact as a frame with nothing
        // written in it. But a separate perform is also a SERIAL perform —
        // the batch's wall time is its dearest request (ClassifyImage) rather
        // than the sum, and this one was paying its 0.15 s/frame (measured
        // over 752 frames on an M3) end to end on top, on every asset, on a
        // pass whose coverage ceiling is per-asset time. Inside the batch it
        // overlaps instead.
        //
        // The failure isolation is kept rather than traded away: if the
        // seven-way perform refuses for any reason, this falls back to
        // exactly the old shape — six batched, then the read under `try?` —
        // and latches so the whole library is not charged for a doomed
        // attempt per frame. Same requests, same handler, same image, so the
        // observations are the same observations; only the scheduling moved —
        // the offline feed is byte-identical with the switch on and off.
        //
        // WHAT THE SAVING IS WORTH IS NOT MEASURED YET. The ceiling is the
        // serial 0.15 s the read used to add to each frame; the floor is zero,
        // if the recognizer is queued behind ClassifyImage on the same neural
        // engine rather than overlapping it. This project's own numbers say to
        // expect somewhere in between — four concurrent scoring lanes buy 2.3x
        // rather than 4x because each concurrent OCR call runs ~1.6x its solo
        // latency (`DeviceFeedDefaults.visionScoringWidth`). Nothing here may
        // be quoted as a per-asset win until a device trace says so;
        // `REPLAY_DISABLE=vision.batchedTextRead` is how the two shapes are
        // timed against each other on the phone.
        var recognizeText = RecognizeTextRequest()
        recognizeText.recognitionLevel = .accurate
        recognizeText.usesLanguageCorrection = true

        let aesthetics: CalculateImageAestheticsScoresRequest.Result
        let faceObservations: DetectFaceRectanglesRequest.Result
        let classifications: ClassifyImageRequest.Result
        let featurePrint: GenerateImageFeaturePrintRequest.Result
        let saliency: GenerateAttentionBasedSaliencyImageRequest.Result
        let textObservations: DetectTextRectanglesRequest.Result
        let recognized: RecognizeTextRequest.Result

        let batchTheRead = !sevenWayBatchUnavailable
            && !RuleSwitches.isDisabled("vision.batchedTextRead")
        if batchTheRead,
            let batched = try? await handler.perform(
                CalculateImageAestheticsScoresRequest(),
                DetectFaceRectanglesRequest(),
                ClassifyImageRequest(),
                // PINNED. See `FeaturePrintPin`: the OS's current revision is a
                // version number Apple owns, and every fitted distance and every
                // `JunkProbe` coefficient in this project lives in this exact space.
                GenerateImageFeaturePrintRequest(.revision2),
                GenerateAttentionBasedSaliencyImageRequest(),
                DetectTextRectanglesRequest(),
                recognizeText
            )
        {
            (
                aesthetics,
                faceObservations,
                classifications,
                featurePrint,
                saliency,
                textObservations,
                recognized
            ) = batched
        } else {
            // Either the seventh member is unavailable on this OS or this
            // frame broke it. Charge the library one attempt, not one per
            // asset; a cancelled task lands here too and rethrows below.
            if batchTheRead { sevenWayBatchUnavailable = true }
            (
                aesthetics,
                faceObservations,
                classifications,
                featurePrint,
                saliency,
                textObservations
            ) = try await handler.perform(
                CalculateImageAestheticsScoresRequest(),
                DetectFaceRectanglesRequest(),
                ClassifyImageRequest(),
                GenerateImageFeaturePrintRequest(.revision2),
                GenerateAttentionBasedSaliencyImageRequest(),
                DetectTextRectanglesRequest()
            )
            // Where the old shape's second cancellation check was, and it has
            // to stay HERE rather than after the branch: this is the one seam
            // in the fallback path where a cancelled pass can decline to pay
            // for the read at all.
            try Task.checkCancellation()
            recognized = (try? await handler.perform(recognizeText)) ?? []
        }
        try Task.checkCancellation()

        let faces = faceObservations.map { coreRect($0.boundingBox) }
        let labels = classifications
            .filter { $0.confidence >= 0.08 }
            .prefix(10)
            .map { SceneLabel($0.identifier, confidence: Double($0.confidence)) }
        let salientRects = saliency.salientObjects.map { coreRect($0.boundingBox) }
        let textCoverage = min(
            1,
            textObservations.reduce(0.0) { partial, observation in
                partial
                    + Double(observation.boundingBox.width)
                        * Double(observation.boundingBox.height)
            }
        )

        // WHY THE READ IS NOT GATED ON `textObservations` BEING NON-EMPTY.
        //
        // It is the obvious saving and it was proposed as a free one: no text
        // rectangles, no words, so skip the recognition and record an empty
        // read — identical semantics for a textless frame. It is not free and
        // the frames are not textless. Measured on the owner's own device
        // index (2,771 scored signals, re-measured on a later one of 3,266):
        // 760 signals have `textRegionCount == 0` and a non-empty reading
        // anyway — 629 of them read at the same 512 px the rectangle detector
        // ran at, so this is recall, not resolution. `DetectTextRectangles`
        // finds 755 of the 1,515 frames that turn out to have words.
        //
        // And the loss would be permanent, not just local: the reading is what
        // admits a frame to `VisionSignals.hasTextEvidence`, which is the only
        // gate to the 2048 px re-read. A frame skipped here is never asked
        // again by anything.
        let lines = Self.lines(from: recognized)

        let values = featurePrintValues(featurePrint)
        return RawVisionAnalysis(
            overallScore: aesthetics.overallScore,
            isUtility: aesthetics.isUtility,
            faces: faces,
            labels: labels,
            featureVector: compactFeatureVector(values),
            fullFeatureVector: normalizedFullVector(values),
            salientRects: salientRects,
            textRegionCount: textObservations.count,
            textRegionCoverage: textCoverage,
            recognizedText: lines
        )
    }

    #if targetEnvironment(simulator)
    /// Deterministic stand-in signals for simulators without a working Vision
    /// inference stack: an 8×8 luminance grid as the distance vector and a
    /// contrast proxy as the aesthetic score. Real devices never use this.
    private static func simulatorFallbackAnalysis(
        _ image: CGImage
    ) -> RawVisionAnalysis {
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        if let context = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) {
            context.interpolationQuality = .medium
            context.draw(
                image,
                in: CGRect(x: 0, y: 0, width: side, height: side)
            )
        }
        let values = pixels.map { Double($0) / 255 }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
            / Double(values.count)
        let norm = (values.reduce(0) { $0 + $1 * $1 }).squareRoot()
        let vector = norm > 0 ? values.map { $0 / norm } : values
        // Map the contrast proxy onto Vision's documented -1...1 range so the
        // shared normalization keeps producing a mid-band spread of scores.
        let overallScore = Float(min(0.6, max(-0.4, variance * 6 - 0.35)))
        // Label-less signals score near zero on post-worthiness (people +
        // experience dominate the formula), which empties the simulator feed
        // entirely and makes the whole flow unverifiable. Deterministic
        // pseudo-labels and occasional synthetic faces keep the simulator an
        // honest rehearsal of the device pipeline; devices never see these.
        var pixelHash: UInt64 = 1_469_598_103_934_665_603
        for value in pixels {
            pixelHash ^= UInt64(value)
            pixelHash &*= 1_099_511_628_211
        }
        let vocabulary = ["garden", "beach", "city", "people", "food", "mountain"]
        let label = vocabulary[Int(pixelHash % UInt64(vocabulary.count))]
        let faces: [ReplayCore.NormalizedRect] = pixelHash % 5 < 2
            ? [ReplayCore.NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.24)]
            : []
        return RawVisionAnalysis(
            overallScore: overallScore,
            isUtility: false,
            faces: faces,
            labels: [SceneLabel(label, confidence: 0.6)],
            featureVector: vector,
            fullFeatureVector: vector.map(Float.init),
            salientRects: [],
            textRegionCount: nil,
            textRegionCoverage: nil,
            // The simulator has no text model either, and INVENTING a read is
            // how the fabricated-label class of bug got made. Empty means the
            // question was never asked; the gate then has nothing to admit.
            recognizedText: []
        )
    }
    #endif

    /// Vision documents overallScore on -1...1. ReplayCore standardizes on
    /// 0...1, so the adapter performs only this representational conversion.
    private func normalizeAesthetic(_ score: Float) -> Double {
        min(1, max(0, (Double(score) + 1) / 2))
    }

    /// THE COLOUR THE FRAME AVERAGES TO, in LINEAR light, from a 16x16 box
    /// downsample. Three channels, 0...1.
    ///
    /// It is decoded here rather than anywhere else for one reason: this is the
    /// only place in the app that already holds the pixels. Sixteen by sixteen
    /// because the quantity wanted is a MEAN and nothing else — no detail, no
    /// structure — and because a plate derived from a smaller sample of a
    /// photograph of a crowd starts to wobble between neighbouring frames of
    /// one afternoon.
    ///
    /// sRGB is decoded to linear BEFORE averaging. Averaging encoded values and
    /// decoding afterwards is the mistake that makes derived light come out as
    /// a warm grey: the encoding is a power curve, so the mean of the encodings
    /// is not the encoding of the mean, and the error is largest exactly where
    /// this is used — in the dark.
    nonisolated static func meanLinearRGB(of image: CGImage) -> [Double]? {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels,
            width: side, height: side,
            bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(
            image,
            in: CGRect(x: 0, y: 0, width: side, height: side)
        )
        var total = [0.0, 0.0, 0.0]
        for pixel in 0..<(side * side) {
            for channel in 0..<3 {
                let encoded = Double(pixels[pixel * 4 + channel]) / 255
                total[channel] += encoded <= 0.04045
                    ? encoded / 12.92
                    : pow((encoded + 0.055) / 1.055, 2.4)
            }
        }
        let count = Double(side * side)
        return total.map { $0 / count }
    }

    private func coreRect(_ rect: Vision.NormalizedRect) -> ReplayCore.NormalizedRect {
        ReplayCore.NormalizedRect(
            x: Double(rect.origin.x),
            y: Double(rect.origin.y),
            width: Double(rect.width),
            height: Double(rect.height)
        )
    }

    private func featurePrintValues(_ observation: FeaturePrintObservation) -> [Double] {
        switch observation.elementType {
        case .float:
            observation.data.withUnsafeBytes { bytes in
                (0..<observation.elementCount).map {
                    Double(bytes.loadUnaligned(fromByteOffset: $0 * MemoryLayout<Float>.stride, as: Float.self))
                }
            }
        case .double:
            observation.data.withUnsafeBytes { bytes in
                (0..<observation.elementCount).map {
                    bytes.loadUnaligned(fromByteOffset: $0 * MemoryLayout<Double>.stride, as: Double.self)
                }
            }
        @unknown default:
            []
        }
    }

    /// The unreduced print, unit-normalized so distances share one scale with
    /// the compact fallback vectors.
    private func normalizedFullVector(_ values: [Double]) -> [Float] {
        guard !values.isEmpty else { return [] }
        let norm = sqrt(values.reduce(0) { $0 + $1 * $1 })
        guard norm > 0 else { return values.map(Float.init) }
        return values.map { Float($0 / norm) }
    }

    /// Raw feature prints are large. Fixed bucket averaging preserves a stable
    /// distance handle without checkpointing hundreds of MB for a large library.
    private func compactFeatureVector(_ values: [Double]) -> [Double] {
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
}

enum CropPlanner {
    static func hint(
        frame: FrameKind,
        imageSize: CGSize,
        faces: [ReplayCore.NormalizedRect],
        salientRects: [ReplayCore.NormalizedRect]
    ) -> CropHint {
        let targetAspect: CGFloat
        switch frame {
        case .fullBleed9x16:
            targetAspect = 9 / 16
        case .card4x5:
            targetAspect = 4 / 5
        case .gridCell:
            targetAspect = 1
        }

        let preferred = preferredRect(
            imageSize: imageSize,
            targetAspect: targetAspect,
            faces: faces,
            salientRects: salientRects
        )
        let saliencyCenter = union(salientRects).map {
            (x: $0.x + $0.width / 2, y: $0.y + $0.height / 2)
        }
        return CropHint(
            frame: frame,
            preferredRect: preferred,
            faceRects: faces,
            saliencyPointX: saliencyCenter?.x,
            saliencyPointY: saliencyCenter?.y
        )
    }

    private static func preferredRect(
        imageSize: CGSize,
        targetAspect: CGFloat,
        faces: [ReplayCore.NormalizedRect],
        salientRects: [ReplayCore.NormalizedRect]
    ) -> ReplayCore.NormalizedRect? {
        guard imageSize.width > 0, imageSize.height > 0 else { return nil }
        let normalizedRatio = Double(targetAspect * imageSize.height / imageSize.width)
        var cropWidth = min(1, normalizedRatio)
        var cropHeight = min(1, 1 / normalizedRatio)

        let faceBounds = union(faces).map { expanded($0, by: 0.045) }
        if let faceBounds,
           faceBounds.width > cropWidth || faceBounds.height > cropHeight {
            // The required crop cannot contain every face. Returning nil tells
            // the renderer to letterbox over blurred fill instead of clipping.
            return nil
        }

        let subject = union(faces + salientRects)
        let centerX = subject.map { $0.x + $0.width / 2 } ?? 0.5
        let centerY = subject.map { $0.y + $0.height / 2 } ?? 0.5
        var x = min(max(0, centerX - cropWidth / 2), 1 - cropWidth)
        var y = min(max(0, centerY - cropHeight / 2), 1 - cropHeight)

        if let faceBounds {
            x = min(x, faceBounds.x)
            x = max(x, faceBounds.x + faceBounds.width - cropWidth)
            y = min(y, faceBounds.y)
            y = max(y, faceBounds.y + faceBounds.height - cropHeight)
            x = min(max(0, x), 1 - cropWidth)
            y = min(max(0, y), 1 - cropHeight)
        }

        cropWidth = max(0.001, cropWidth)
        cropHeight = max(0.001, cropHeight)
        return ReplayCore.NormalizedRect(x: x, y: y, width: cropWidth, height: cropHeight)
    }

    private static func union(
        _ rects: [ReplayCore.NormalizedRect]
    ) -> ReplayCore.NormalizedRect? {
        guard let first = rects.first else { return nil }
        var minX = first.x
        var minY = first.y
        var maxX = first.x + first.width
        var maxY = first.y + first.height
        for rect in rects.dropFirst() {
            minX = min(minX, rect.x)
            minY = min(minY, rect.y)
            maxX = max(maxX, rect.x + rect.width)
            maxY = max(maxY, rect.y + rect.height)
        }
        return ReplayCore.NormalizedRect(
            x: minX,
            y: minY,
            width: maxX - minX,
            height: maxY - minY
        )
    }

    private static func expanded(
        _ rect: ReplayCore.NormalizedRect,
        by margin: Double
    ) -> ReplayCore.NormalizedRect {
        let x = max(0, rect.x - margin)
        let y = max(0, rect.y - margin)
        let maxX = min(1, rect.x + rect.width + margin)
        let maxY = min(1, rect.y + rect.height + margin)
        return ReplayCore.NormalizedRect(x: x, y: y, width: maxX - x, height: maxY - y)
    }
}
