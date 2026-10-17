import Foundation

// A BAG HAS TO HAVE SOMETHING IN IT YOU COULD NAME ALOUD.
//
// Measured on the reference feed: BAG-class posts — the month of loose ends,
// the quarter of residue, the day's footnotes — are 3 of the first 14 slots
// and 9 of the last 15. The tail of the feed IS bags, and the bags are what
// carries the junk the eye keeps finding: a car-dealership lot opens 58, 80 is
// three dog frames and an empty living room, 135 is a van and a pot noodle,
// 141 is "june, loosely".
//
// The bag itself is not the defect. A month of stray moments is a real thing
// people make by hand, and refusing it outright costs coverage the residue
// pass exists to protect. The defect is a bag with NOTHING IN IT — no face, no
// scene this roll does not see every week, nothing written, nothing beautiful.
// That post cannot be captioned, cannot be opened on, and is exactly what the
// eye means by "the feed can't tell a moment from a leftover".
//
// THE BAR IS READ OFF THE ROLL, NOT TYPED IN (C2). "A rare scene" is rare
// relative to `libraryDayCount`; "beautiful" is this roll's own top quantile.
// A roll of nothing but kitchen photographs has a different idea of both, and
// that is the whole point of a friend downloading the app.
//
// It is a PURE FUNCTION on purpose: generation refuses to build an anchorless
// bag, and ranking may want to ask the same question about a post it assembled
// itself. Two copies of this predicate would drift within a week.
public enum PostAnchor {

    /// Everything the predicate needs to know about the roll it is judging.
    /// Built once per generation context; a caller with no measurements gets
    /// `unmeasured`, where only the face and text arms can fire — the two
    /// that need no population to be true.
    public struct RollContext: Sendable, Hashable {
        /// How many distinct days the roll covers.
        public var libraryDayCount: Int
        /// How many of those days each scene label appears on.
        public var labelDayCounts: [String: Int]
        /// The aesthetic score at this roll's own top quantile.
        public var aestheticTopQuantile: Double

        public init(
            libraryDayCount: Int,
            labelDayCounts: [String: Int],
            aestheticTopQuantile: Double
        ) {
            self.libraryDayCount = libraryDayCount
            self.labelDayCounts = labelDayCounts
            self.aestheticTopQuantile = aestheticTopQuantile
        }

        public static let unmeasured = RollContext(
            libraryDayCount: 0, labelDayCounts: [:], aestheticTopQuantile: 1.1
        )
    }

    /// A face has to be THIS BIG before it means "somebody is in this
    /// picture" rather than "a face happens to be in the frame". Not a new
    /// number: it is `VisionSignals.bigFaceMinimumArea`, which three other
    /// sites already share, and it is an AREA rather than a count because a
    /// photographed squad list is a dozen card portraits.
    static var faceArea: Double { VisionSignals.bigFaceMinimumArea }

    /// A scene is worth naming when it happens on at most this share of the
    /// roll's days. A twentieth is not a taste call, it is the point where a
    /// label stops describing the roll and starts describing an occasion:
    /// on his roll `material`, `structure` and `people` sit above a third of
    /// all days and say nothing, while `volcano`, `stadium` and `aquarium`
    /// sit under a hundredth.
    static let rareLabelDayShare = 0.05

    /// The confidence a label needs before it counts as read at all. The same
    /// 0.6 `PostGenerationContext` counts its day-labels at, so the numerator
    /// and the denominator are measured the same way.
    static let labelConfidence = 0.6

    /// Does this post hold one thing you could name aloud?
    ///
    /// Two conditions, and both are required. The frame has to be one that may
    /// ANCHOR A PAGE — an UNSURE frame or one that names nothing to look at is
    /// already refused the front of a post, and a bag whose only nameable
    /// thing may not be shown first has not solved anything. And it has to be
    /// nameable by one of four independent routes, each of which is a fact
    /// about the frame rather than a judgement about the subject.
    public static func hasNameableAnchor(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        pageAnchorEligible: Set<String>,
        context: RollContext,
        ownerNames: [String] = []
    ) -> Bool {
        anchor(
            assets: assets,
            signals: signals,
            pageAnchorEligible: pageAnchorEligible,
            context: context,
            ownerNames: ownerNames
        ) != nil
    }

    /// The frame that makes the post nameable, so the caller can lead with it.
    /// Deterministic: the first eligible frame in the order it was handed,
    /// which is chronological everywhere this is called.
    public static func anchor(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        pageAnchorEligible: Set<String>,
        context: RollContext,
        ownerNames: [String] = []
    ) -> AssetRecord? {
        assets.first { asset in
            guard pageAnchorEligible.contains(asset.stableID),
                  let signal = signals[asset.stableID] else { return false }
            return isNameable(signal, context: context, ownerNames: ownerNames)
        }
    }

    /// The four routes. Any one of them is enough; none of them is a
    /// classification of what the photograph is OF.
    static func isNameable(
        _ signal: VisionSignals,
        context: RollContext,
        ownerNames: [String] = []
    ) -> Bool {
        // 1. SOMEBODY IS IN IT, at a size that means they are the picture.
        if signal.faceRects.contains(where: { $0.width * $0.height >= faceArea }) {
            return true
        }
        // 2. A SCENE THIS ROLL DOES NOT SEE EVERY WEEK. Roll-relative by
        //    construction: the bar is a share of the roll's own days.
        if context.libraryDayCount > 0 {
            let ceiling = max(
                1, Int((Double(context.libraryDayCount) * rareLabelDayShare).rounded())
            )
            let rare = signal.sceneLabels.contains { entry in
                guard entry.confidence >= labelConfidence else { return false }
                guard let days = context.labelDayCounts[entry.label] else {
                    // Never counted on any day at this confidence — rarer
                    // than anything the population measured, not commoner.
                    return true
                }
                return days <= ceiling
            }
            if rare { return true }
        }
        // 3. SOMETHING WRITTEN THAT A CAPTION COULD SPEAK. Deliberately the
        //    WEAKEST form of the text question — "is there a confidently-read
        //    word here that is not shopfront furniture" — because the full
        //    gate (`RecognizedTextGate.read`) is a POST-wide corroboration
        //    over several frames and this is a per-frame predicate. Asking a
        //    strong question badly is worse than asking a weak one honestly.
        if let lines = signal.recognizedText, !lines.isEmpty {
            let speakable = lines.contains { line in
                guard line.confidence >= 0.9 else { return false }
                let tokens = RecognizedTextGate.tokenize(line.text)
                return tokens.contains { token in
                    RecognizedTextGate.isWordShaped(token)
                        && token.count >= 4
                        && !RecognizedTextGate.notNames.contains(token)
                        && !RecognizedTextGate.notNameParts.contains(token)
                }
            }
            if speakable { return true }
        }
        // 4. THIS ROLL'S OWN TOP QUANTILE. Not "a good photo" in any absolute
        //    sense — the best this particular camera roll produces.
        if context.aestheticTopQuantile <= 1,
           signal.aestheticScore >= context.aestheticTopQuantile {
            return true
        }
        return false
    }
}
