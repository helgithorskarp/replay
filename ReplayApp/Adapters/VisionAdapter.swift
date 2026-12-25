@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import ReplayCore
import Vision

enum VisionAdapterError: Error {
    case noVideoFrames
}

struct VisionAnalysis: Sendable {
    let signals: VisionSignals
    let cropHint: CropHint
    /// The whole feature print, unit length, for the sidecar file.
    /// `signals.featureVector` is its 64-number form, used where this is missing.
    let fullFeatureVector: [Float]
    /// The same decoded picture, small and grey, for `SameShot`.
    let plate: GreyPlate?
}

/// All expensive work runs on this actor, never the main actor. One decoded
/// 512px image is reused across all requests before being released.
actor VisionAdapter {
    private let featureDimensions = 64
    /// A frame with more lines than this is a document or a screen, which the gate
    /// refuses anyway (`RecognizedTextGate.documentLineCount`), so the rest of the
    /// page is not stored. It is above the gate's own bar, so the count still says
    /// which side of it a frame is on. The Mac ingest reads the same constant.
    private static let maximumRecognizedLines =
        RecognizedTextReadings.maximumLinesPerFrame

    /// Asks every request about a blank picture, once. The first use of a model
    /// loads it, and on a phone that never ran the app that takes seconds.
    func loadModels() async {
        guard let blank = Self.blankPicture() else { return }
        _ = try? await analyze(blank)
        _ = await readWords(in: blank)
    }

    nonisolated static func blankPicture() -> CGImage? {
        CGContext(
            data: nil, width: 512, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )?.makeImage()
    }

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
                // The plate behind a page of several photographs is derived from
                // this. Read here because the pixels are already decoded.
                meanLinearRGB: VisionAdapter.meanLinearRGB(of: image),
                // The boxes, not only the centre that `CropPlanner.hint` makes of
                // them: a frame without a face has no other subject geometry.
                salientRects: raw.salientRects,
                faceQuality: raw.faceQuality
            ),
            cropHint: crop,
            fullFeatureVector: raw.fullFeatureVector,
            plate: Self.plate(of: image)
        )
    }

    /// The grey plate of a decoded frame. The Mac's tool for making a roll's
    /// plates reduces them the same way (`Plates.swift` in `ReplayIngest`).
    private static func plate(of image: CGImage) -> GreyPlate? {
        guard let size = GreyPlate.size(ofPicture: image.width, by: image.height)
        else { return nil }
        var grey = [UInt8](repeating: 0, count: size.width * size.height)
        let drawn = grey.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: size.width, height: size.height,
                bitsPerComponent: 8, bytesPerRow: size.width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(
                x: 0, y: 0, width: size.width, height: size.height
            ))
            return true
        }
        guard drawn else { return nil }
        return GreyPlate(width: size.width, height: size.height, grey: grey)
    }

    /// The words in a photograph, read when it is about to be shown.
    ///
    /// Not part of the scan: on the same frames this one request costs several
    /// times what all the others cost together. And not at the scan's 512
    /// pixels, where half the lines a full-size read finds are already gone.
    ///
    /// The quick reader is the second opinion for a frame the careful one
    /// refuses, because `nil` (nobody could read it) keeps the photograph out
    /// of the feed and an empty answer does not.
    func readWords(in image: CGImage) async -> [RecognizedTextLine]? {
        for level in [RecognizeTextRequest.RecognitionLevel.accurate, .fast] {
            if Task.isCancelled { return nil }
            var request = RecognizeTextRequest()
            request.recognitionLevel = level
            request.usesLanguageCorrection = level == .accurate
            if let found = try? await ImageRequestHandler(image).perform(request) {
                return Self.lines(from: found)
            }
        }
        #if targetEnvironment(simulator)
        // The text model does not run here at all, and a feed that waited for
        // it would never open.
        return []
        #else
        return nil
        #endif
    }

    /// Reads a clip that is about to be shown, and first looks at the whole of it
    /// where only a moment was looked at before. No words when either could not be
    /// done: then nobody knows enough about it to show it.
    func read(
        _ clip: AVAsset, assetID: String, looksAgain: Bool
    ) async -> (VisionAnalysis?, (lines: [RecognizedTextLine], longestSide: Double)?) {
        guard looksAgain else { return (nil, await readWords(in: clip)) }
        guard let whole = try? await scoreVideo(assetID: assetID, asset: clip)
        else { return (nil, nil) }
        return (whole, await readWords(in: clip))
    }

    /// The words in a clip: every moment the scan looked at, folded together,
    /// because the same sign read twice is worth more than one read once.
    func readWords(in asset: AVAsset) async -> (lines: [RecognizedTextLine], longestSide: Double)? {
        guard let times = try? await Self.sampleTimes(of: asset) else { return nil }
        let generator = Self.frameGenerator(for: asset, longestSide: 1_024)
        var readings: [[RecognizedTextLine]] = []
        var longestSide = 0.0
        for time in times {
            guard let (image, _) = try? await generator.image(at: time) else { continue }
            guard let lines = await readWords(in: image) else { return nil }
            readings.append(lines)
            longestSide = max(longestSide, Double(max(image.width, image.height)))
        }
        guard !readings.isEmpty else { return nil }
        return (RecognizedTextReadings.acrossVideoSamples(readings), longestSide)
    }

    /// - Parameter isGlance: one moment in place of all of them. An eighth of the
    ///   way in, the camera has settled and what it was taken out for is there: of
    ///   any single moment it came closest to the best of a clip.
    private static func sampleTimes(
        of asset: AVAsset, isGlance: Bool = false
    ) async throws -> [CMTime] {
        let seconds = max(0, CMTimeGetSeconds(try await asset.load(.duration)))
        guard seconds.isFinite, seconds > 0 else {
            throw VisionAdapterError.noVideoFrames
        }
        let count = min(DeviceFeedDefaults.clipSamples, max(1, Int(ceil(seconds))))
        if isGlance, count > 1 {
            return [CMTime(seconds: seconds / 8, preferredTimescale: 600)]
        }
        let step = max(1, seconds / Double(count))
        return (0..<count).map {
            CMTime(seconds: min(seconds - 0.001, Double($0) * step), preferredTimescale: 600)
        }
    }

    private static func frameGenerator(
        for asset: AVAsset, longestSide: CGFloat
    ) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: longestSide, height: longestSide)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.15, preferredTimescale: 600)
        return generator
    }

    /// - Parameter isGlance: looks at one moment only, and says so in what it
    ///   returns. A quarter of the work, for a clip that may never be shown.
    func scoreVideo(
        assetID: String,
        asset: AVAsset,
        isGlance: Bool = false,
        frame: FrameKind = .fullBleed9x16
    ) async throws -> VisionAnalysis {
        let times = try await Self.sampleTimes(of: asset, isGlance: isGlance)
        // A clip of a second has one moment, its first, and that is all of it.
        let isGlance = isGlance && times.first != .zero
        let generator = Self.frameGenerator(for: asset, longestSide: 512)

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
                featureVector: [],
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

        var signals = VisionSignals(
            assetID: assetID,
            aestheticScore: normalizeAesthetic(best.analysis.overallScore),
            isUtility: best.analysis.isUtility,
            faceRects: best.analysis.faces,
            sceneLabels: best.analysis.labels,
            featureVector: best.analysis.featureVector,
            // The rules that ask what share of a clip is a screen, or which of
            // its moments is the best, have nothing to go on after one.
            videoFrames: isGlance ? [] : videoFrames,
            textRegionCount: best.analysis.textRegionCount,
            textRegionCoverage: best.analysis.textRegionCoverage,
            // The boxes of the frame the poster and its crop hint come from:
            // in a cell, a clip is that one still.
            salientRects: best.analysis.salientRects
        )
        if isGlance { signals.isGlance = true }

        return VisionAnalysis(
            signals: signals,
            cropHint: crop,
            fullFeatureVector: best.analysis.fullFeatureVector,
            plate: Self.plate(of: best.image)
        )
    }

    /// Which readings are worth keeping.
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
        let faceQuality: Double?
        let labels: [SceneLabel]
        let featureVector: [Double]
        let fullFeatureVector: [Float]
        let salientRects: [ReplayCore.NormalizedRect]
        // `nil` means nobody looked, which is not the same as no text: the
        // simulator's stand-in cannot detect any, and a zero from it would let a
        // photographed screen through.
        let textRegionCount: Int?
        let textRegionCoverage: Double?
    }

    private func analyze(_ image: CGImage) async throws -> RawVisionAnalysis {
        #if targetEnvironment(simulator)
        // On some simulators Vision's learned models cannot run and throw for
        // every image. Stand-ins made from pixel statistics keep the scan and the
        // feed testable there. A phone never takes this path.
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
        // One handler and one batched perform. The six requests run side by side
        // on one ingested image, about three times as fast as six separate calls,
        // with identical results and hardly more memory.
        //
        // `DetectTextRectangles` finds writing without reading it, which is all the
        // scan needs: dense text is a strong sign of a screen, a scan or a receipt.
        // `readWords` reads it later, for the few frames about to be shown.
        try Task.checkCancellation()
        let handler = ImageRequestHandler(image)

        let (
            aesthetics, faceObservations, classifications,
            featurePrint, saliency, textObservations
        ) = try await handler.perform(
            CalculateImageAestheticsScoresRequest(),
            // Finds the same faces as `DetectFaceRectanglesRequest` and says how
            // well each came out, for about two milliseconds more.
            DetectFaceCaptureQualityRequest(),
            ClassifyImageRequest(),
            // Pinned, see `FeaturePrintPin`: every fitted distance and every
            // `JunkProbe` coefficient belongs to this revision's space, and the
            // system's default revision can change.
            GenerateImageFeaturePrintRequest(.revision2),
            GenerateAttentionBasedSaliencyImageRequest(),
            DetectTextRectanglesRequest()
        )
        try Task.checkCancellation()

        let faces = faceObservations.map { coreRect($0.boundingBox) }
        let faceQuality = FaceQuality.of(faceObservations.compactMap { face in
            face.captureQuality.map { (coreRect(face.boundingBox), Double($0.score)) }
        })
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

        let values = featurePrintValues(featurePrint)
        return RawVisionAnalysis(
            overallScore: aesthetics.overallScore,
            isUtility: aesthetics.isUtility,
            faces: faces,
            faceQuality: faceQuality,
            labels: labels,
            featureVector: compactFeatureVector(values),
            fullFeatureVector: normalizedFullVector(values),
            salientRects: salientRects,
            textRegionCount: textObservations.count,
            textRegionCoverage: textCoverage
        )
    }

    #if targetEnvironment(simulator)
    /// Stand-in signals for simulators where Vision cannot run: an 8×8 luminance
    /// grid as the distance vector and the contrast as the aesthetic score.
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
        // Without labels and faces nothing is worth a post and the simulator's feed
        // would be empty, so each picture gets a made-up label and some get a face,
        // always the same ones for the same pixels.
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
            faceQuality: nil,
            labels: [SceneLabel(label, confidence: 0.6)],
            featureVector: vector,
            fullFeatureVector: vector.map(Float.init),
            salientRects: [],
            textRegionCount: nil,
            textRegionCoverage: nil
        )
    }
    #endif

    /// Vision documents overallScore on -1...1. ReplayCore standardizes on
    /// 0...1, so the adapter performs only this representational conversion.
    private func normalizeAesthetic(_ score: Float) -> Double {
        min(1, max(0, (Double(score) + 1) / 2))
    }

    /// The colour the frame averages to, in linear light: three channels, 0...1,
    /// from a 16x16 box downsample, which is as fine as a mean needs.
    ///
    /// sRGB is decoded to linear before averaging. The encoding is a power curve,
    /// so averaging first and decoding afterwards gives a warm grey, and the error
    /// is largest in the dark, where the plate is used.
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
