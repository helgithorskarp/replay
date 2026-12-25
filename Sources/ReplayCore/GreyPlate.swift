import Foundation
#if canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

/// A frame reduced to what "is this the same picture" needs: 96 px on its long
/// edge, grey, about a kilobyte and a half.
///
/// The feature print cannot answer that question. It places a retake and an
/// unrelated picture of the same room at the same distance, and it moves
/// further for a crop or a re-export of one file than for two presses of the
/// shutter. Pixels answer it cleanly, and this many of them are enough.
public struct GreyPlate: Sendable, Hashable {
    public static let longEdge = 96
    /// JPEG quality. The matcher subtracts everything finer than about two
    /// pixels, which is where this setting puts its damage.
    static let quality = 0.6

    public let encoded: Data
    /// Names the CONTENT, so an answer about two plates can be kept for as
    /// long as the process lives: an edited photo gets another plate and
    /// therefore another key, and nothing has to be invalidated.
    let key: UInt64

    public init(encoded: Data) {
        self.encoded = encoded
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in encoded { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        key = hash
    }
}

/// A plate opened up for arithmetic.
struct GreyPixels: Sendable {
    let width: Int
    let height: Int
    let values: [Float]
}

#if canImport(ImageIO)
extension GreyPlate {
    /// The one place a plate is made. The phone hands over the image it has
    /// already decoded for scoring and the Mac tool hands over a local file,
    /// so both rolls are compared through the same reduction.
    public init?(image: CGImage) {
        let longest = max(image.width, image.height)
        guard longest > 0 else { return nil }
        let scale = Double(Self.longEdge) / Double(longest)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let grey = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, "public.jpeg" as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, grey, [
            kCGImageDestinationLossyCompressionQuality: Self.quality
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        self.init(encoded: data as Data)
    }

    func pixels() -> GreyPixels? {
        guard let source = CGImageSourceCreateWithData(encoded as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width >= 8, image.height >= 8
        else { return nil }
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return GreyPixels(width: width, height: height, values: bytes.map(Float.init))
    }
}
#else
extension GreyPlate {
    func pixels() -> GreyPixels? { nil }
}
#endif
