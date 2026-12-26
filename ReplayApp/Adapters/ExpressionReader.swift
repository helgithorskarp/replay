import CoreGraphics
import CoreImage
import Foundation
import ReplayCore
import Vision

/// Looks who smiles, laughs, has their eyes shut or has turned away.
///
/// The Mac tools build this same file (`Sources/ReplayIngest` links to it), so
/// they choose the takes the phone chooses.
enum ExpressionReader {
    /// Core Image needs a tenth of a second for it at any size. A picture of half a
    /// thousand pixels says as much as one of a thousand.
    ///
    /// `nil` when it could not be looked at, as behind the lock screen.
    nonisolated static func read(_ image: CGImage) -> FaceExpression? {
        let request = VNDetectFaceLandmarksRequest()
        guard (try? VNImageRequestHandler(cgImage: image, options: [:])
            .perform([request])) != nil else { return nil }
        let found = request.results ?? []
        guard !found.isEmpty else { return .of([]) }
        let smiles = CIDetector(
            ofType: CIDetectorTypeFace, context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )?.features(
            in: CIImage(cgImage: image),
            options: [CIDetectorSmile: true, CIDetectorEyeBlink: true]
        ).compactMap { $0 as? CIFaceFeature } ?? []
        guard !smiles.isEmpty else { return nil }
        let width = Double(image.width), height = Double(image.height)
        return .of(found.map { face in
            let box = face.boundingBox
            let middle = CGPoint(x: box.midX * width, y: box.midY * height)
            func away(_ other: CIFaceFeature) -> Double {
                hypot(other.bounds.midX - middle.x, other.bounds.midY - middle.y)
            }
            let same = smiles.filter { $0.bounds.contains(middle) }
                .min { away($0) < away($1) }
            return FaceExpression.Face(
                box: ReplayCore.NormalizedRect(
                    x: box.minX, y: box.minY, width: box.width, height: box.height
                ),
                smiles: same?.hasSmile,
                isShut: same.map { $0.leftEyeClosed && $0.rightEyeClosed } ?? false,
                mouthOpen: opening(
                    of: face.landmarks?.innerLips, in: box, of: (width, height),
                    tilted: face.roll?.doubleValue ?? 0
                ),
                turned: face.yaw?.doubleValue ?? 0
            )
        })
    }

    /// How high a ring of points is by its width, on a head held upright.
    nonisolated private static func opening(
        of ring: VNFaceLandmarkRegion2D?, in box: CGRect,
        of size: (width: Double, height: Double), tilted roll: Double
    ) -> Double {
        guard let points = ring?.normalizedPoints, points.count >= 4 else { return 0 }
        let upright = points.map { point in
            let x = point.x * box.width * size.width
            let y = point.y * box.height * size.height
            return (x: x * cos(roll) + y * sin(roll), y: y * cos(roll) - x * sin(roll))
        }
        let across = upright.map(\.x), up = upright.map(\.y)
        let width = across.max()! - across.min()!
        return width > 0 ? (up.max()! - up.min()!) / width : 0
    }
}
