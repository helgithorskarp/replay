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
///
/// Greetings also come as clips. Hardly any clip says who filmed it, so there every one
/// without a witness is asked. What the rule finds among somebody's own is a screen that
/// they filmed.
enum LetteredPicture {
    /// - Parameter isCut: whether it was cut to a shape that no camera here makes.
    static func isOne(
        _ asset: AssetRecord, signal: VisionSignals, plate: GreyPlate?,
        isCut: @autoclosure () -> Bool = false
    ) -> Bool {
        !RuleSwitches.isDisabled("wall.lettered") && nobodySigned(asset)
            && carriesWriting(signal, plate: plate, isCut: isCut())
    }

    /// Whether what was read on it may make it a greeting. The print has the last word, and
    /// that is asked when the feed is arranged.
    static func mayBeOne(_ asset: AssetRecord, signal: VisionSignals) -> Bool {
        nobodySigned(asset) && signal.faceRects.isEmpty && readsAsASentence(signal)
    }

    private static func nobodySigned(_ asset: AssetRecord) -> Bool {
        guard !asset.isScreenshot, !asset.isFavorite, asset.coordinate == nil
        else { return false }
        if asset.mediaType == .video {
            return !asset.provenance.isWitnessed && !RuleSwitches.isDisabled("wall.letteredClip")
        }
        // `LostHeaders` puts a missing header in question by leaving exactly this in the
        // place of the answer. Of one that nobody has read yet, the library's own rate is
        // thought, or nothing.
        let origin = asset.provenance
        return origin.headerProvenAbsent || !origin.headerWasRead
            && origin.cameraConfidence == JunkProbe.headerWithheldValue
    }

    /// Somebody's face with a line under it is often a friend's joke and worth keeping, so
    /// there it takes more writing than on a sunrise. With a second witness a little of the
    /// sign is enough: a band from side to side (`LetteredBand`), what was read, or its shape.
    private static func carriesWriting(
        _ signal: VisionSignals, plate: GreyPlate?, isCut: @autoclosure () -> Bool
    ) -> Bool {
        guard let sign = sign(of: signal.featureVector), sign >= barWithAWitness
        else { return false }
        guard signal.faceRects.isEmpty else {
            return sign >= barWithAFace || plate?.carriesALetteredBand == true
        }
        return sign >= bar || plate?.carriesALetteredBand == true
            || signal.textRegionCount == 0 || readsAsASentence(signal) || isCut()
    }

    /// Where the print sees writing and what looks for text finds none, it is a script that
    /// one does not know, a slide, a page or a drawing. What an app stamps on somebody's own
    /// picture it does find, and that is a number, a place or its name. A greeting is a
    /// sentence.
    private static func readsAsASentence(_ signal: VisionSignals) -> Bool {
        (signal.recognizedText ?? []).contains { line in
            line.confidence >= 0.5
                && line.text.split { !$0.isLetter }.count { $0.count > 1 } >= 3
        }
    }

    /// Of 3,072 stills of invented people that the numbers had not seen, none but one stands
    /// higher, and that one at 0.25.
    static let barWithAWitness = 0.2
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
