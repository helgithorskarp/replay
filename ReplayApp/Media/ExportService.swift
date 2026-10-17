@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import CoreText
import Foundation
import ImageIO
import ReplayCore
import UIKit
import UniformTypeIdentifiers

enum ExportArtifact: Sendable {
    case image(URL)
    case video(URL)

    var url: URL {
        switch self {
        case let .image(url), let .video(url):
            url
        }
    }
}

struct VideoExportAsset: @unchecked Sendable {
    let asset: AVAsset
}

enum ExportError: LocalizedError {
    case noMedia
    case cannotCreateWriter
    case cannotAppendFrame
    case audioMuxFailed

    var errorDescription: String? {
        switch self {
        case .noMedia:
            "No local media was available for this export."
        case .cannotCreateWriter:
            "Replay could not start the video encoder."
        case .cannotAppendFrame:
            "Replay could not encode a video frame."
        case .audioMuxFailed:
            "Replay could not add the selected music track."
        }
    }
}

/// Deterministic 1080×1920 rendering. AVAssetWriter creates a conservative
/// H.264 video first; AVMutableComposition then loops and muxes licensed audio.
actor ExportService {
    static let outputSize = CGSize(width: 1080, height: 1920)

    /// Export URLs only need to survive the current share-sheet session.
    /// Remove artifacts left by a prior process before creating new ones.
    func cleanupStaleArtifacts() {
        let directory = FileManager.default.temporaryDirectory
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in urls
        where url.lastPathComponent.hasPrefix("Replay-")
            && ["png", "mp4"].contains(url.pathExtension.lowercased()) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// THE SUBJECT GEOMETRY THE FEED CROPS BY, so the file the reader shares
    /// is cropped by it too. One hint per asset, in the renderer's own
    /// top-left space; a caller that passes nothing gets aspect-fit, which is
    /// what every export did before the hints were drawn at all.
    func export(
        spec: PostSpec,
        images: [String: CGImage],
        videoAssets: [String: VideoExportAsset] = [:],
        subjects: [String: ReplayCore.TemplateCropHint] = [:],
        trackURL: URL?,
        watermark: Bool,
        copyAtTop: Bool = false
    ) async throws -> ExportArtifact {
        let ordered = spec.orderedAssetIDs.compactMap { id in
            images[id].map { (id, $0) }
        }
        guard !ordered.isEmpty else { throw ExportError.noMedia }

        switch spec.archetype {
        case .heroShot, .photoDump, .thenAndNow:
            let image = try renderComposite(
                spec: spec,
                media: ordered,
                subjects: subjects,
                watermark: watermark,
                copyAtTop: copyAtTop
            )
            let url = temporaryURL(extension: "png")
            guard let destination = CGImageDestinationCreateWithURL(
                url as CFURL,
                UTType.png.identifier as CFString,
                1,
                nil
            ) else {
                throw ExportError.noMedia
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else {
                throw ExportError.noMedia
            }
            return .image(url)

        case .tripRecap, .montage, .seasonRecap:
            let silentURL = try await renderVideo(
                spec: spec,
                media: ordered,
                videoAssets: videoAssets,
                subjects: subjects,
                watermark: watermark,
                copyAtTop: copyAtTop
            )
            defer { try? FileManager.default.removeItem(at: silentURL) }
            guard let trackURL else {
                // Music is mandatory; never pretend a silent export succeeded.
                throw ExportError.audioMuxFailed
            }
            let finalURL = try await muxAudio(
                videoURL: silentURL,
                audioURL: trackURL
            )
            return .video(finalURL)
        }
    }

    private func renderComposite(
        spec: PostSpec,
        media: [(String, CGImage)],
        subjects: [String: ReplayCore.TemplateCropHint],
        watermark: Bool,
        copyAtTop: Bool
    ) throws -> CGImage {
        guard let context = makeBitmapContext() else { throw ExportError.noMedia }
        let canvas = CGRect(origin: .zero, size: Self.outputSize)
        context.setFillColor(UIColor.black.cgColor)
        context.fill(canvas)

        if spec.archetype == .photoDump {
            let columns = media.count > 8 ? 3 : 2
            let rows = Int(ceil(Double(media.count) / Double(columns)))
            let gutter: CGFloat = 12
            let topInset: CGFloat = copyAtTop ? 300 : 180
            let bottomInset: CGFloat = copyAtTop ? 180 : 300
            let cellWidth = (
                canvas.width - gutter * CGFloat(columns + 1)
            ) / CGFloat(columns)
            let cellHeight = (canvas.height - topInset - bottomInset - gutter * CGFloat(rows - 1))
                / CGFloat(max(1, rows))
            for (index, item) in media.prefix(rows * columns).enumerated() {
                let column = index % columns
                let row = index / columns
                let rect = CGRect(
                    x: gutter + CGFloat(column) * (cellWidth + gutter),
                    y: canvas.height - topInset - CGFloat(row + 1) * cellHeight - CGFloat(row) * gutter,
                    width: cellWidth,
                    height: cellHeight
                )
                draw(
                    item.1,
                    subject: subjects[item.0],
                    in: rect,
                    context: context,
                    alpha: 1,
                    zoom: 1,
                    // A CELL fills. This is the only branch here that is a
                    // multi-photograph composition, and it is the one the crop
                    // hints were computed for.
                    fillsCell: true
                )
            }
        } else if spec.archetype == .thenAndNow, media.count >= 2 {
            let gutter: CGFloat = 12
            let halfHeight = (canvas.height - gutter) / 2
            let frames = [
                CGRect(x: 0, y: halfHeight + gutter, width: canvas.width, height: halfHeight),
                CGRect(x: 0, y: 0, width: canvas.width, height: halfHeight)
            ]
            for index in 0..<2 {
                draw(
                    media[index].1,
                    subject: subjects[media[index].0],
                    in: frames[index],
                    context: context,
                    alpha: 1,
                    zoom: 1
                )
            }
        } else {
            draw(
                media[0].1,
                subject: subjects[media[0].0],
                in: canvas,
                context: context,
                alpha: 1,
                zoom: 1
            )
        }

        drawProtectedGradient(in: context, bounds: canvas, copyAtTop: copyAtTop)
        drawCopy(spec: spec, in: context, bounds: canvas, copyAtTop: copyAtTop)
        if watermark { drawWatermark(in: context, bounds: canvas) }
        guard let image = context.makeImage() else { throw ExportError.noMedia }
        return image
    }

    private func renderVideo(
        spec: PostSpec,
        media: [(String, CGImage)],
        videoAssets: [String: VideoExportAsset],
        subjects: [String: ReplayCore.TemplateCropHint],
        watermark: Bool,
        copyAtTop: Bool
    ) async throws -> URL {
        let url = temporaryURL(extension: "mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: 10_000_000,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
        ]
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(Self.outputSize.width),
                AVVideoHeightKey: Int(Self.outputSize.height),
                AVVideoCompressionPropertiesKey: compression
            ]
        )
        input.expectsMediaDataInRealTime = false
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(Self.outputSize.width),
            kCVPixelBufferHeightKey as String: Int(Self.outputSize.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: attributes
        )
        guard writer.canAdd(input) else { throw ExportError.cannotCreateWriter }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? ExportError.cannotCreateWriter
        }
        writer.startSession(atSourceTime: .zero)

        let frameRate = 30
        let totalSeconds = min(30, max(15, Double(media.count) * 2.25))
        let totalFrames = Int(totalSeconds * Double(frameRate))
        let sceneDuration = totalSeconds / Double(media.count)
        let transitionDuration = min(0.4, sceneDuration * 0.2)
        var generators: [String: AVAssetImageGenerator] = [:]
        for (id, boxedAsset) in videoAssets where media.contains(where: { $0.0 == id }) {
            let generator = AVAssetImageGenerator(asset: boxedAsset.asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = Self.outputSize
            generator.requestedTimeToleranceBefore = CMTime(
                seconds: 1.0 / 30.0,
                preferredTimescale: 600
            )
            generator.requestedTimeToleranceAfter = CMTime(
                seconds: 1.0 / 30.0,
                preferredTimescale: 600
            )
            generators[id] = generator
        }
        var decodedFrameCache: [String: (tick: Int, image: CGImage)] = [:]

        for frameIndex in 0..<totalFrames {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                await Task.yield()
            }
            guard let pool = adaptor.pixelBufferPool else {
                writer.cancelWriting()
                throw ExportError.cannotCreateWriter
            }
            var optionalBuffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &optionalBuffer) == kCVReturnSuccess,
                  let pixelBuffer = optionalBuffer
            else {
                writer.cancelWriting()
                throw ExportError.cannotAppendFrame
            }

            let time = Double(frameIndex) / Double(frameRate)
            await renderVideoFrame(
                time: time,
                sceneDuration: sceneDuration,
                transitionDuration: transitionDuration,
                media: media,
                generators: generators,
                decodedFrameCache: &decodedFrameCache,
                spec: spec,
                subjects: subjects,
                watermark: watermark,
                copyAtTop: copyAtTop,
                into: pixelBuffer
            )
            let presentationTime = CMTime(value: CMTimeValue(frameIndex), timescale: CMTimeScale(frameRate))
            guard adaptor.append(pixelBuffer, withPresentationTime: presentationTime) else {
                writer.cancelWriting()
                throw writer.error ?? ExportError.cannotAppendFrame
            }
        }

        input.markAsFinished()
        await withCheckedContinuation { continuation in
            writer.finishWriting {
                continuation.resume()
            }
        }
        guard writer.status == .completed else {
            throw writer.error ?? ExportError.cannotAppendFrame
        }
        return url
    }

    private func renderVideoFrame(
        time: Double,
        sceneDuration: Double,
        transitionDuration: Double,
        media: [(String, CGImage)],
        generators: [String: AVAssetImageGenerator],
        decodedFrameCache: inout [String: (tick: Int, image: CGImage)],
        spec: PostSpec,
        subjects: [String: ReplayCore.TemplateCropHint],
        watermark: Bool,
        copyAtTop: Bool,
        into pixelBuffer: CVPixelBuffer
    ) async {
        let rawScene = time / sceneDuration
        let index = min(media.count - 1, Int(rawScene))
        let sceneProgress = rawScene - Double(index)
        let current = media[index]
        let currentImage = await decodedVideoFrame(
            id: current.0,
            fallback: current.1,
            sceneProgress: sceneProgress,
            sceneDuration: sceneDuration,
            trim: spec.videoTrims[current.0],
            generators: generators,
            cache: &decodedFrameCache
        )

        let secondsIntoScene = time - Double(index) * sceneDuration
        let transitionStart = sceneDuration - transitionDuration
        var nextImage: (item: (String, CGImage), image: CGImage, fraction: CGFloat)?
        if secondsIntoScene > transitionStart, index + 1 < media.count {
            let next = media[index + 1]
            let image = await decodedVideoFrame(
                id: next.0,
                fallback: next.1,
                sceneProgress: 0,
                sceneDuration: sceneDuration,
                trim: spec.videoTrims[next.0],
                generators: generators,
                cache: &decodedFrameCache
            )
            nextImage = (
                next,
                image,
                CGFloat((secondsIntoScene - transitionStart) / transitionDuration)
            )
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer),
              let context = CGContext(
                data: baseAddress,
                width: Int(Self.outputSize.width),
                height: Int(Self.outputSize.height),
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return }

        let bounds = CGRect(origin: .zero, size: Self.outputSize)
        context.setFillColor(UIColor.black.cgColor)
        context.fill(bounds)
        let zoom = 1 + CGFloat(sceneProgress) * 0.055
        draw(
            currentImage,
            subject: subjects[current.0],
            in: bounds,
            context: context,
            alpha: 1,
            zoom: zoom
        )

        if let nextImage {
            draw(
                nextImage.image,
                subject: subjects[nextImage.item.0],
                in: bounds,
                context: context,
                alpha: min(1, max(0, nextImage.fraction)),
                zoom: 1
            )
        }

        drawProtectedGradient(in: context, bounds: bounds, copyAtTop: copyAtTop)
        drawCopy(spec: spec, in: context, bounds: bounds, copyAtTop: copyAtTop)
        if watermark { drawWatermark(in: context, bounds: bounds) }
    }

    /// Decode the Core-selected ≤4s trim window at 15 fps and duplicate frames
    /// into the 30 fps output. This keeps export bounded while rendering actual
    /// local video—not a Ken Burns animation of its poster image.
    private func decodedVideoFrame(
        id: String,
        fallback: CGImage,
        sceneProgress: Double,
        sceneDuration: Double,
        trim: VideoTrim?,
        generators: [String: AVAssetImageGenerator],
        cache: inout [String: (tick: Int, image: CGImage)]
    ) async -> CGImage {
        guard let generator = generators[id] else { return fallback }
        let start = max(0, trim?.start ?? 0)
        let selectedDuration = min(4, max(0.1, trim?.duration ?? min(4, sceneDuration)))
        let sourceSecond = start + min(selectedDuration - 0.001, sceneProgress * selectedDuration)
        let tick = Int((sourceSecond * 15).rounded(.down))
        if let cached = cache[id], cached.tick == tick {
            return cached.image
        }
        let requested = CMTime(seconds: Double(tick) / 15, preferredTimescale: 600)
        guard let (image, _) = try? await generator.image(at: requested) else {
            return fallback
        }
        cache[id] = (tick, image)
        return image
    }

    private func muxAudio(videoURL: URL, audioURL: URL) async throws -> URL {
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)
        let videoDuration = try await videoAsset.load(.duration)
        guard let sourceVideo = try await videoAsset.loadTracks(withMediaType: .video).first,
              let sourceAudio = try await audioAsset.loadTracks(withMediaType: .audio).first
        else {
            throw ExportError.audioMuxFailed
        }
        let audioDuration = try await audioAsset.load(.duration)
        guard audioDuration > .zero else { throw ExportError.audioMuxFailed }

        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ), let audioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw ExportError.audioMuxFailed
        }
        try videoTrack.insertTimeRange(
            CMTimeRange(start: .zero, duration: videoDuration),
            of: sourceVideo,
            at: .zero
        )
        videoTrack.preferredTransform = try await sourceVideo.load(.preferredTransform)

        var cursor = CMTime.zero
        while cursor < videoDuration {
            let remaining = videoDuration - cursor
            let segment = min(audioDuration, remaining)
            try audioTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: segment),
                of: sourceAudio,
                at: cursor
            )
            cursor = cursor + segment
        }

        let parameters = AVMutableAudioMixInputParameters(track: audioTrack)
        parameters.setVolume(0.9, at: .zero)
        let fadeDuration = min(CMTime(seconds: 0.35, preferredTimescale: 600), videoDuration)
        parameters.setVolumeRamp(
            fromStartVolume: 0.9,
            toEndVolume: 0,
            timeRange: CMTimeRange(start: videoDuration - fadeDuration, duration: fadeDuration)
        )
        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = [parameters]

        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw ExportError.audioMuxFailed
        }
        exporter.audioMix = audioMix
        exporter.shouldOptimizeForNetworkUse = false
        let output = temporaryURL(extension: "mp4")
        try await exporter.export(to: output, as: .mp4)
        return output
    }

    private func draw(
        _ image: CGImage,
        subject: ReplayCore.TemplateCropHint?,
        in bounds: CGRect,
        context: CGContext,
        alpha: CGFloat,
        zoom _: CGFloat,
        fillsCell: Bool = false
    ) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(alpha)
        // A WHOLE-PAGE frame keeps every pixel. The feed is a memory viewer,
        // not an automatic crop editor, and no Ken Burns zoom is ever applied.
        //
        // A CELL of a multi-photograph layout is different, and this is where
        // the stored crop hint finally gets drawn. Until today this function
        // took the parameter as `crop _:` and threw it away, so 512 of the
        // device feed's 633 frames carried a computed rectangle that nothing
        // had ever used. The rule it is used under is the template library's
        // crop contract, not the hint's own rectangle: the SLOT decides how
        // much is kept, the hint only decides WHERE, and a window that would
        // keep less than 86% of either axis is refused back to aspect-fit
        // rather than butchering the photograph to fill a box.
        //
        // AND UNTIL TODAY IT PASSED `faceRects: []`. The one thing the crop
        // solver refuses for — a window that would cut through somebody's head
        // — could not fire on this path at all, because the export handed it a
        // frame with no faces on it. The rectangle it did hand over,
        // `preferredRect`, was the one field of the hint the solver provably
        // ignores. So every share and every saved recap was cropped by a rule
        // with its evidence removed: the whole hint travels now, faces and
        // salient boxes and all, and the feed and the file are cropped by the
        // same sentence.
        guard fillsCell, bounds.width > 0, bounds.height > 0,
              let window = ReplayCore.TemplateCropSolver.window(
                  frame: ReplayCore.TemplateFrame(
                      aspect: Double(image.width) / Double(max(1, image.height)),
                      hint: subject
                  ),
                  slotAspect: Double(bounds.width / bounds.height)
              )
        else {
            drawAspectFit(image, in: bounds, context: context)
            return
        }
        drawCropFilled(image, window: window.rect, in: bounds, context: context)
    }

    /// The photograph drawn so `window` — normalised, origin top-left — exactly
    /// fills `bounds`, and clipped to it. No letterbox and therefore no plate:
    /// there is no slack left for one.
    private func drawCropFilled(
        _ image: CGImage,
        window: ReplayCore.NormalizedRect,
        in bounds: CGRect,
        context: CGContext
    ) {
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: bounds)
        let width = bounds.width / CGFloat(max(1e-6, window.width))
        let height = bounds.height / CGFloat(max(1e-6, window.height))
        // Core Graphics' origin is bottom-left and the window's is top-left, so
        // the vertical offset is measured from the window's far edge.
        context.draw(image, in: CGRect(
            x: bounds.minX - CGFloat(window.x) * width,
            y: bounds.minY - CGFloat(1 - window.y - window.height) * height,
            width: width,
            height: height
        ))
    }

    private func drawAspectFit(_ image: CGImage, in bounds: CGRect, context: CGContext) {
        // Soft dark fill preserves extreme panoramas instead of stretching or
        // face-destructive cropping.
        context.saveGState()
        context.setAlpha(0.28)
        let fillScale = max(bounds.width / CGFloat(image.width), bounds.height / CGFloat(image.height))
        let fillRect = CGRect(
            x: bounds.midX - CGFloat(image.width) * fillScale / 2,
            y: bounds.midY - CGFloat(image.height) * fillScale / 2,
            width: CGFloat(image.width) * fillScale,
            height: CGFloat(image.height) * fillScale
        )
        context.draw(image, in: fillRect)
        context.restoreGState()

        let scale = min(bounds.width / CGFloat(image.width), bounds.height / CGFloat(image.height))
        let rect = CGRect(
            x: bounds.midX - CGFloat(image.width) * scale / 2,
            y: bounds.midY - CGFloat(image.height) * scale / 2,
            width: CGFloat(image.width) * scale,
            height: CGFloat(image.height) * scale
        )
        context.draw(image, in: rect)
    }

    private func drawProtectedGradient(
        in context: CGContext,
        bounds: CGRect,
        copyAtTop: Bool
    ) {
        let colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.82).cgColor
        ] as CFArray
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: colors,
            locations: [0, 1]
        ) else { return }
        let startY = copyAtTop ? bounds.height * 0.48 : bounds.height * 0.52
        let endY = copyAtTop ? bounds.height : 0
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: bounds.midX, y: startY),
            end: CGPoint(x: bounds.midX, y: endY),
            options: []
        )
    }

    private func drawCopy(
        spec: PostSpec,
        in context: CGContext,
        bounds: CGRect,
        copyAtTop: Bool
    ) {
        let headlineY = copyAtTop ? bounds.height - 160 : 220
        let subheadY = copyAtTop ? bounds.height - 220 : 160
        drawText(
            spec.headline,
            font: CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 60, nil),
            at: CGPoint(x: 64, y: headlineY),
            maxWidth: bounds.width - 220,
            context: context
        )
        drawText(
            spec.subhead,
            font: CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 31, nil),
            at: CGPoint(x: 66, y: subheadY),
            maxWidth: bounds.width - 220,
            context: context
        )
    }

    private func drawWatermark(in context: CGContext, bounds: CGRect) {
        drawText(
            "Replay",
            font: CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 24, nil),
            at: CGPoint(x: bounds.width - 112, y: 38),
            maxWidth: 96,
            context: context,
            alpha: 0.78
        )
    }

    private func drawText(
        _ text: String,
        font: CTFont,
        at point: CGPoint,
        maxWidth: CGFloat,
        context: CGContext,
        alpha: CGFloat = 1
    ) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String):
                UIColor.white.withAlphaComponent(alpha).cgColor
        ]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: attributes)
        )
        context.saveGState()
        context.textPosition = point
        context.clip(to: CGRect(x: point.x, y: point.y - 16, width: maxWidth, height: 90))
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private func makeBitmapContext() -> CGContext? {
        CGContext(
            data: nil,
            width: Int(Self.outputSize.width),
            height: Int(Self.outputSize.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private func temporaryURL(extension pathExtension: String) -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "Replay-\(UUID().uuidString)")
            .appendingPathExtension(pathExtension)
    }
}
