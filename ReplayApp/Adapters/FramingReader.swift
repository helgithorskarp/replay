import CoreGraphics
import Foundation
import ReplayCore
import Vision

/// Measures what a crop of a photograph may not lose.
///
/// The Mac tools build this same file (`Sources/ReplayIngest` links to it), so
/// the pages they draw are the pages the phone draws.
enum FramingReader {
    /// `nil` when any part of it could not be measured: a crop that knows only
    /// half of what is in the picture could cut through the other half.
    nonisolated static func read(_ image: CGImage) -> PhotoFraming? {
        let faces = VNDetectFaceRectanglesRequest()
        let people = VNDetectHumanRectanglesRequest()
        people.upperBodyOnly = false
        let animals = VNRecognizeAnimalsRequest()
        let words = VNDetectTextRectanglesRequest()
        let attention = VNGenerateAttentionBasedSaliencyImageRequest()
        let objects = VNGenerateObjectnessBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([
            faces, people, animals, words, attention, objects,
        ])) != nil,
            let looked = attention.results?.first.flatMap(pull),
            let stood = objects.results?.first.flatMap(pull),
            let light = light(of: image) else { return nil }
        return PhotoFraming(
            faces: boxes(faces.results, atLeast: 0.5),
            people: boxes(people.results, atLeast: 0.6),
            animals: boxes(animals.results, atLeast: 0.5),
            words: boxes(words.results, atLeast: 0.5),
            attentionColumns: PhotoFraming.profile(looked.columns),
            attentionRows: PhotoFraming.profile(looked.rows),
            objectColumns: PhotoFraming.profile(stood.columns),
            objectRows: PhotoFraming.profile(stood.rows),
            light: light
        )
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

    nonisolated private static func light(of image: CGImage) -> [UInt8]? {
        let width = PhotoFraming.lightColumns * 4
        let height = PhotoFraming.lightRows * 4
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: bytes.baseAddress, width: width, height: height,
                      bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                  ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn
            ? PhotoFraming.light(rgba: pixels, width: width, height: height) : nil
    }
}
