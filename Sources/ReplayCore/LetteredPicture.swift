import Foundation

/// Pictures that somebody wrote on before sending them round.
///
/// A greeting is a photograph with words over it. What reads text knows few scripts and
/// often sees nothing at all on one, and what tells junk by its subject sees the sunrise
/// below. But the print Vision makes of every picture knows writing from a scene whatever
/// the script, and a straight line through its numbers says how much there is (`sign`).
///
/// Only a picture that nobody signed is asked: no camera's name, no place, no heart. That
/// the headers of a library say nothing (`LostHeaders`) is no excuse here, because the
/// writing is a sign of its own.
enum LetteredPicture {
    static func isOne(_ asset: AssetRecord, signal: VisionSignals, plate: GreyPlate?) -> Bool {
        !RuleSwitches.isDisabled("wall.lettered") && nobodySigned(asset)
            && carriesWriting(signal, plate: plate)
    }

    private static func nobodySigned(_ asset: AssetRecord) -> Bool {
        guard asset.mediaType == .photo, !asset.isScreenshot, !asset.isFavorite,
              asset.coordinate == nil else { return false }
        // `LostHeaders` puts a missing header in question by leaving exactly this in the
        // place of the answer. Of one that nobody has read yet, the library's own rate is
        // thought, or nothing.
        let origin = asset.provenance
        return origin.headerProvenAbsent || !origin.headerWasRead
            && origin.cameraConfidence == JunkProbe.headerWithheldValue
    }

    /// Somebody's face with a line under it is often a friend's joke and worth keeping, so
    /// there it takes more writing than on a sunrise. A band from side to side is a second
    /// witness (`LetteredBand`), and with one a little of the sign is enough.
    private static func carriesWriting(_ signal: VisionSignals, plate: GreyPlate?) -> Bool {
        guard let sign = sign(of: signal.featureVector), sign >= barWithABand
        else { return false }
        return sign >= (signal.faceRects.isEmpty ? bar : barWithAFace)
            || plate?.carriesALetteredBand == true
    }

    /// Of 3,072 stills of invented people that the numbers had not seen, none but one stands
    /// higher, and that one at 0.25.
    static let barWithABand = 0.2
    /// Above most of what an app stamps on a picture of the reader's own, like the weather.
    static let bar = 0.5
    static let barWithAFace = 0.65

    /// About one for a picture with writing laid over it, about minus one for a photograph.
    /// `nil` for numbers of another make than those it was fitted on.
    static func sign(of print: [Double]) -> Double? {
        guard print.count == weights.count else { return nil }
        return zip(print, weights).reduce(offset) { $0 + $1.0 * $1.1 }
    }
}
