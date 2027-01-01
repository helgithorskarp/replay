import AVFoundation
import CoreGraphics
import Foundation
import ReplayCore
import Vision

/// Measures what a crop of a photograph may not lose.
///
/// The Mac tools build this same file (`Sources/ReplayIngest` links to it), so
/// the pages they draw are the pages the phone draws.
enum FramingReader {
    /// `nil` when nobody can say where the faces are or what draws the eye: a crop
    /// that does not know that could cut through it. What else is missing costs the
    /// page one thing it knows, and not its size.
    nonisolated static func read(_ image: CGImage) -> PhotoFraming? {
        let faces = VNDetectFaceRectanglesRequest()
        let people = everybody()
        let animals = VNRecognizeAnimalsRequest()
        let words = VNDetectTextRectanglesRequest()
        let attention = VNGenerateAttentionBasedSaliencyImageRequest()
        let objects = VNGenerateObjectnessBasedSaliencyImageRequest()
        ask([faces, people, animals, words, attention, objects], about: image)
        let gaze = attention.results?.first.flatMap(pull)
        let mass = objects.results?.first.flatMap(pull)
        let (width, height) = (PhotoFraming.lightWidth, PhotoFraming.lightHeight)
        let inside = inside(image), across = Double(image.width), down = Double(image.height)
        let picture = inside.flatMap { image.cropping(to: CGRect(
            x: $0.x * across, y: $0.y * down, width: $0.width * across, height: $0.height * down
        )) } ?? image
        guard faces.results != nil, let looked = gaze ?? mass, let stood = mass ?? gaze,
              let small = pixels(of: picture, width, height, quality: .high) else { return nil }
        return PhotoFraming(
            faces: boxes(faces.results, atLeast: 0.5),
            people: boxes(people.results, atLeast: 0.6),
            animals: boxes(animals.results, atLeast: 0.5),
            words: boxes(words.results, atLeast: 0.5),
            attentionColumns: PhotoFraming.profile(looked.columns),
            attentionRows: PhotoFraming.profile(looked.rows),
            objectColumns: PhotoFraming.profile(stood.columns),
            objectRows: PhotoFraming.profile(stood.rows),
            light: PhotoFraming.light(rgba: small, width: width, height: height),
            inside: inside.map { .init(rect: $0, meanLinearRGB: PhotoFraming.meanLinearRGB(rgba: small)) }
        )
    }

    /// The picture inside the paper of a scanned print: a band of one even colour along all four
    /// sides that ends in one straight step. A sky, a night, a wall or two bars are no paper.
    nonisolated static func inside(_ image: CGImage) -> ReplayCore.NormalizedRect? {
        // Lines of a copy half as large as the one that was read, and only those at its sides.
        let scale = min(1, 512 / Double(max(image.width, image.height)))
        let width = Int(Double(image.width) * scale), height = Int(Double(image.height) * scale)
        guard min(width, height) >= 64 else { return nil }
        var paper: [Double] = [], rims: [Double] = []
        for (sideways, far) in [(false, false), (false, true), (true, false), (true, true)] {
            let (depth, length) = sideways ? (width, height) : (height, width)
            let most = depth * 8 / 100, strip = most + 3
            // Core Graphics counts from the bottom.
            guard let pixels = pixels(
                of: image, sideways ? strip : width, sideways ? height : strip, quality: .low,
                at: CGRect(x: sideways && far ? strip - width : 0,
                           y: sideways || far ? 0 : strip - height, width: width, height: height)
            ) else { return nil }
            let (inwards, along) = sideways ? (1, strip) : (width, 1)
            // The ends of a line lie in the paper of the other sides.
            let middle = length / 10..<length - length / 10
            func value(_ line: Int, _ place: Int, _ channel: Int) -> Double {
                Double(pixels[((far ? strip - 1 - line : line) * inwards + place * along) * 4 + channel])
            }
            func share(of line: Int, _ isMeant: (Double) -> Bool) -> Double {
                Double(middle.count { place in
                    isMeant((0..<3).reduce(0) { max($0, abs(value(line, place, $1) - paper[$1])) })
                }) / Double(middle.count)
            }
            // The outermost line may be the edge of the scanner.
            if paper.isEmpty { paper = (0..<3).map { channel in
                middle.reduce(0) { $0 + value(1, $1, channel) } / Double(middle.count)
            } }
            var lines = 1
            while lines <= most, share(of: lines, { $0 <= 14 }) >= 0.97 { lines += 1 }
            // In the next line paper and picture can be mixed, so it goes too.
            guard lines >= max(2, depth / 200), lines <= most,
                  share(of: lines + 1, { $0 > 20 }) >= 0.6 else { return nil }
            rims.append(Double(lines + 1) / Double(depth))
        }
        return .init(x: rims[2], y: rims[0], width: 1 - rims[2] - rims[3], height: 1 - rims[0] - rims[1])
    }

    /// The same with what stands in front, where the scan saw an animal nobody found.
    nonisolated static func asked(
        _ framing: PhotoFraming, whatIsInFrontIn image: CGImage, labels: [SceneLabel]
    ) -> PhotoFraming {
        guard framing.shouldAskWhatIsInFront(labels) else { return framing }
        let request = VNGenerateForegroundInstanceMaskRequest()
        ask([request], about: image)
        // An iPhone that cannot say goes on without it.
        guard let found = request.results,
              let things = found.isEmpty ? [] : found.first.flatMap(boxes(of:)) else { return framing }
        var framing = framing
        framing.inFront = things
        return framing
    }

    /// One box round every thing of a mask.
    nonisolated private static func boxes(
        of things: VNInstanceMaskObservation
    ) -> [ReplayCore.NormalizedRect]? {
        let mask = things.instanceMask
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
        let width = CVPixelBufferGetWidth(mask), height = CVPixelBufferGetHeight(mask)
        let stride = CVPixelBufferGetBytesPerRow(mask)
        var found: [UInt8: (left: Int, top: Int, right: Int, foot: Int)] = [:]
        for y in 0..<height {
            let line = base.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width where line[x] > 0 {
                let known = found[line[x]] ?? (x, y, x, y)
                found[line[x]] = (min(known.left, x), known.top, max(known.right, x), y)
            }
        }
        return found.sorted { $0.key < $1.key }.map { _, thing in
            ReplayCore.NormalizedRect(
                x: rounded(CGFloat(thing.left) / CGFloat(width)),
                y: rounded(CGFloat(thing.top) / CGFloat(height)),
                width: rounded(CGFloat(thing.right + 1 - thing.left) / CGFloat(width)),
                height: rounded(CGFloat(thing.foot + 1 - thing.top) / CGFloat(height))
            )
        }
    }

    /// Everybody who matters in a clip, at a moment of each of its thirds. The still that
    /// stands for it shows where they were once, and they move. `nil` when one of these
    /// moments could not be looked at: that is not the same as nobody there.
    nonisolated static func people(in film: AVAsset) async -> [ReplayCore.NormalizedRect]? {
        // Of the picture and not of the file: the sound may go on after it.
        guard let track = try? await film.loadTracks(withMediaType: .video).first,
              let range = try? await track.load(.timeRange),
              case let length = range.duration.seconds, length.isFinite, length > 0
        else { return nil }
        let generator = AVAssetImageGenerator(asset: film)
        generator.appliesPreferredTrackTransform = true
        // The size a photograph is read at.
        generator.maximumSize = CGSize(width: 1_024, height: 1_024)
        func time(_ sixths: Double) -> CMTime {
            range.start + CMTime(seconds: length * sixths / 6, preferredTimescale: 600)
        }
        // Any frame of the third will do, and most are quicker than one exact one.
        let sixth = CMTime(seconds: length / 6, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = sixth
        generator.requestedTimeToleranceAfter = sixth
        let isWaitedFor = Task.currentPriority >= .userInitiated
        let look = pretended?.people ?? everybody
        var found: [ReplayCore.NormalizedRect] = []
        for moment in [time(1), time(3), time(5)] {
            var seen: [ReplayCore.NormalizedRect]?
            // Twice: what iOS refused while the app was away can fail when it is back.
            for _ in 0..<2 where seen == nil {
                guard let image = try? await generator.image(at: moment).image else { continue }
                // Vision works on the thread that asks.
                seen = await withCheckedContinuation { answer in
                    DispatchQueue.global(qos: isWaitedFor ? .userInitiated : .utility).async {
                        answer.resume(returning: autoreleasepool { look(image) })
                    }
                }
            }
            guard let seen else { return nil }
            found += CropWindow.peopleThatMatter(in: seen)
        }
        return found
    }

    /// What a test says of a poster and of who is in a frame of its film. No simulator
    /// can say either.
    @TaskLocal nonisolated static var pretended:
        (still: PhotoFraming, people: @Sendable (CGImage) -> [ReplayCore.NormalizedRect]?)?

    nonisolated private static func everybody(in image: CGImage) -> [ReplayCore.NormalizedRect]? {
        let people = everybody()
        ask([people], about: image)
        return people.results.map { boxes($0, atLeast: 0.6) }
    }

    nonisolated private static func everybody() -> VNDetectHumanRectanglesRequest {
        let request = VNDetectHumanRectanglesRequest()
        request.upperBodyOnly = false
        return request
    }

    /// All at once, which shares the work. One that an iPhone cannot answer takes the
    /// others down with it, and then each is asked alone. Without the first there is
    /// nothing to measure, and the rest need not be asked.
    nonisolated private static func ask(_ requests: [VNRequest], about image: CGImage) {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform(requests)) == nil else { return }
        for request in requests where request.results == nil {
            try? handler.perform([request])
            if requests.first?.results == nil { return }
        }
    }

    /// Vision counts from the bottom, the page from the top.
    nonisolated private static func boxes(
        _ found: [VNDetectedObjectObservation]?, atLeast confidence: Float
    ) -> [ReplayCore.NormalizedRect] {
        (found ?? []).filter { $0.confidence >= confidence }.map {
            ReplayCore.NormalizedRect(
                x: rounded($0.boundingBox.minX),
                y: rounded(1 - $0.boundingBox.maxY),
                width: rounded($0.boundingBox.width),
                height: rounded($0.boundingBox.height)
            )
        }
    }

    nonisolated private static func rounded(_ value: CGFloat) -> Double {
        (Double(value) * 10_000).rounded() / 10_000
    }

    /// The columns and the rows of a saliency map, added up.
    nonisolated private static func pull(
        _ map: VNSaliencyImageObservation
    ) -> (columns: [Double], rows: [Double])? {
        let buffer = map.pixelBuffer
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess
        else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var columns = [Double](repeating: 0, count: width)
        var rows = [Double](repeating: 0, count: height)
        for y in 0..<height {
            let line = base.advanced(by: y * stride)
                .assumingMemoryBound(to: Float32.self)
            for x in 0..<width where line[x] > 0 {
                columns[x] += Double(line[x])
                rows[y] += Double(line[x])
            }
        }
        return (columns, rows)
    }

    /// A small copy, four bytes to the pixel. `place` is where all of the picture would lie in it.
    nonisolated private static func pixels(
        of image: CGImage, _ width: Int, _ height: Int, quality: CGInterpolationQuality,
        at place: CGRect? = nil
    ) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: bytes.baseAddress, width: width, height: height,
                      bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                  ) else { return false }
            context.interpolationQuality = quality
            context.draw(image, in: place ?? CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }
}
