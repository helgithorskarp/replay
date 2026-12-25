import Foundation

/// A learned answer to "is this frame a memory or clutter", read off the image
/// embedding the pipeline already computes.
///
/// The hand-written junk walls in `CoreDedupePolicy` ask semantic questions
/// through proxies: text geometry for "a document", a label whitelist for "a
/// screen", pixel size and GPS for "a camera took this". The embedding, which
/// is already computed for every asset for dedupe, is a better input, and a
/// linear model over it costs one dot product.
///
/// Deliberately linear: a deeper head would fit the habits of one training
/// library and fail on others.
public struct JunkProbe: Codable, Hashable, Sendable {
    /// One weight per embedding dimension.
    public var weights: [Double]
    public var bias: Double
    /// What the weights were fitted on, carried so a feed can be traced back
    /// to the model that filtered it.
    public var provenance: String

    public init(weights: [Double], bias: Double, provenance: String = "") {
        self.weights = weights
        self.bias = bias
        self.provenance = provenance
    }

    /// `nil` when the embedding is missing or has the wrong dimension — a
    /// compact fallback vector is not the space these weights were fitted in,
    /// and scoring it anyway would produce confident nonsense. Callers must
    /// treat `nil` as "no opinion" and fall through to the rules.
    public func probability(of embedding: [Double]) -> Double? {
        probability(embedding: embedding, scalars: [])
    }

    /// The full input: embedding plus the free per-asset scalars, which separate
    /// cases the embedding leaves in the gray zone (a photographed lecture slide
    /// embeds near a real indoor scene). Order is a wire contract with
    /// `train-probe.py`; a mismatch is caught by the dimension guard.
    /// `train-probe.py`; a mismatch is caught by the dimension guard.
    public func probability(embedding: [Double], scalars: [Double]) -> Double? {
        guard embedding.count + scalars.count == weights.count,
              !embedding.isEmpty, !weights.isEmpty else {
            return nil
        }
        var sum = bias
        for index in embedding.indices {
            sum += weights[index] * embedding[index]
        }
        for index in scalars.indices {
            sum += weights[embedding.count + index] * scalars[index]
        }
        return 1 / (1 + Foundation.exp(-sum))
    }

    /// The same question with the header question unasked.
    ///
    /// The camera-header feature is the one place an absence enters the model as
    /// evidence: a probed headerless file reads 0.0 and an unprobed one reads
    /// `CameraHeaderPrior`'s guess. A missing header is evidence and never a
    /// conviction on its own, so this scores again with the feature at the
    /// midpoint that means "not asked" (see `assetScalars`). A conviction that
    /// survives comes from the pixels; one that evaporates was bought by the
    /// absence.
    public func probabilityWithoutTheHeader(
        embedding: [Double],
        scalars: [Double]
    ) -> Double? {
        guard let last = scalars.indices.last else { return nil }
        var withheld = scalars
        withheld[last] = Self.headerWithheldValue
        return probability(embedding: embedding, scalars: withheld)
    }

    /// The value `assetScalars` itself falls back to when nothing can answer
    /// the header question. Named once so the withholding test and the
    /// fallback can never drift apart.
    public static let headerWithheldValue = 0.5

    /// The scalar block, in the exact order the trainer emits weights for.
    /// Every value is already computed for other stages; nothing here costs a
    /// decode or a model call.
    public static func assetScalars(
        asset: AssetRecord,
        signal: VisionSignals
    ) -> [Double] {
        [
            signal.aestheticScore,
            min(1, Double(signal.faceRects.count) / 3),
            min(1, Double(signal.textRegionCount ?? 0) / 12),
            signal.textRegionCoverage ?? 0,
            asset.mediaType == .video ? 1 : 0,
            min(1, asset.duration / 60),
            min(1, Double(max(asset.pixelWidth, asset.pixelHeight)) / 4_000),
            asset.isScreenshot ? 1 : 0,
            asset.sourceHints.contains(.savedFromWeb) ? 1 : 0,
            signal.isUtility ? 1 : 0,
            // An unknown header must not read as the midpoint: the model is linear in the
            // logit, so 0.5 halves the feature instead of withholding it.
            // `CameraHeaderPrior` estimates it from what the Photos database knows,
            // falling back to the midpoint. All three cases live in
            // `ProvenanceVerdict.cameraConfidence`.
            // the tri-state is unpacked.
            asset.provenance.cameraConfidence ?? headerWithheldValue,
        ]
    }
}
