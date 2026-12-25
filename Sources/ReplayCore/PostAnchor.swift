import Foundation

// A bag (a month of loose ends, a quarter of residue, a day's footnotes) has to
// have something in it you could name aloud.
//
// The bag itself is not the defect: a month of stray moments is something
// people make by hand. The defect is a bag with no face, no scene rare for
// this library, nothing written and nothing beautiful, which cannot be
// captioned or opened on.
//
// The bar is read off the library: "rare" is relative to `libraryDayCount` and
// "beautiful" is its own top quantile.
//
// It is a pure function so that generation and ranking ask it the same way.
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

    /// How big a face has to be before it means somebody is in the picture:
    /// `VisionSignals.bigFaceMinimumArea`, an area rather than a count because a
    /// photographed squad list is a dozen card portraits.
    static var faceArea: Double { VisionSignals.bigFaceMinimumArea }

    /// A scene is worth naming when it happens on at most this share of the
    /// library's days: beyond it a label describes the library, not an occasion.
    static let rareLabelDayShare = 0.05

    /// The confidence a label needs before it counts as read at all. The same
    /// 0.6 `PostGenerationContext` counts its day-labels at, so the numerator
    /// and the denominator are measured the same way.
    static let labelConfidence = 0.6

    /// Does this post hold one thing you could name aloud?
    ///
    /// Two conditions, and both are required. The frame has to be one that may
    /// anchor a page: an unsure frame or one that names nothing to look at is
    /// already refused the front of a post, and a bag whose only nameable
    /// thing may not be shown first has not solved anything. And it has to be
    /// nameable by one of four independent routes, each of which is a fact
    /// about the frame rather than a judgement about the subject.
    public static func hasNameableAnchor(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        pageAnchorEligible: Set<String>,
        context: RollContext
    ) -> Bool {
        anchor(
            assets: assets,
            signals: signals,
            pageAnchorEligible: pageAnchorEligible,
            context: context
        ) != nil
    }

    /// The frame that makes the post nameable, so the caller can lead with it.
    /// Deterministic: the first eligible frame in the order it was handed,
    /// which is chronological everywhere this is called.
    public static func anchor(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        pageAnchorEligible: Set<String>,
        context: RollContext
    ) -> AssetRecord? {
        assets.first { asset in
            guard pageAnchorEligible.contains(asset.stableID),
                  let signal = signals[asset.stableID] else { return false }
            return isNameable(signal, context: context)
        }
    }

    /// The four routes. Any one of them is enough; none of them is a
    /// classification of what the photograph is OF.
    static func isNameable(
        _ signal: VisionSignals,
        context: RollContext
    ) -> Bool {
        // 1. Somebody is in it, at a size that means they are the picture.
        if signal.faceRects.contains(where: { $0.width * $0.height >= faceArea }) {
            return true
        }
        // 2. A scene this library does not see every week; the bar is a share of its
        //    own days.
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
        // 3. Something written that a caption could speak, deliberately the weakest
        //    form of the question, because the full gate (`RecognizedTextGate.read`)
        //    needs several frames and this is a per-frame predicate.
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
        // 4. This library's own top quantile, not "a good photo" in absolute terms.
        if context.aestheticTopQuantile <= 1,
           signal.aestheticScore >= context.aestheticTopQuantile {
            return true
        }
        return false
    }
}
