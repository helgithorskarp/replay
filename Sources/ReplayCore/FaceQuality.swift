import Foundation

/// How well the people in a picture came out, by the measure Apple makes for
/// exactly one question: which of several pictures of the same person to keep.
/// It likes a sharp, well lit, open-eyed face turned to the camera.
///
/// That is all it may be asked. Closed eyes score low and so does a face that
/// looks down, and either can be a lovely picture. So it never judges a
/// picture; it only chooses between takes of one shot.
public enum FaceQuality {
    /// A face this much smaller than the largest one, by area, is somebody the
    /// picture is not of.
    static let besideTheLargest = 0.25
    /// The least part of the picture a face has to cover for the measure to
    /// say more than noise about it.
    static let visible = 0.002
    /// How much better another take has to be. Of 60 pairs of takes sorted by
    /// eye, the one ahead by this much was never the worse picture; ahead by
    /// half as much it was as often worse as better.
    static let clearlyBetter = 0.05

    /// One number for a picture: the faces it is of, weighed by their size.
    public static func of(_ faces: [(box: NormalizedRect, quality: Double)]) -> Double? {
        let areas = faces.map { $0.box.width * $0.box.height }
        guard let largest = areas.max(), largest >= visible else { return nil }
        var sum = 0.0, weight = 0.0
        for (face, area) in zip(faces, areas)
        where area >= largest * besideTheLargest && face.quality.isFinite {
            sum += area.squareRoot() * face.quality
            weight += area.squareRoot()
        }
        return weight > 0 ? sum / weight : nil
    }
}
