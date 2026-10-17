import Foundation

/// A learned answer to "is this frame a memory or clutter", read off the image
/// embedding the pipeline already computes.
///
/// Every hand-written junk wall in `CoreDedupePolicy` asks a semantic question
/// through a proxy: text-rectangle geometry stands in for "is this a
/// document", a scene-label whitelist for "is this a screen", pixel size and
/// GPS-presence for "did a camera take this". Measured against a fully
/// hand-labelled four-year roll, that stack killed 411 frames the owner
/// wanted, wiping 36 distinct memories, and still let 103 pieces of clutter
/// reach the feed. The proxies are not mistuned; they are the wrong inputs.
///
/// The embedding is a better input and it is already there —
/// `GenerateImageFeaturePrintRequest` runs on every asset for dedupe. A linear
/// model over it costs one dot product, no resident memory, and no additional
/// indexing work, which is the only budget a background indexer has to spare.
///
/// Deliberately linear. A deeper head would fit this owner's particular
/// obsessions (his roll is full of saved football photography) and read as an
/// accuracy win right up until it met somebody else's library.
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

    /// The full input: embedding plus the free per-asset scalars. The scalar
    /// block let the fitted model resolve cases the embedding alone leaves in
    /// the gray zone — his own photographs of lecture slides embed near real
    /// indoor scenes, but text coverage plus zero faces plus screenshot
    /// provenance separates them. Order is a wire contract with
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

    /// THE SAME QUESTION WITH THE HEADER QUESTION UNASKED.
    ///
    /// The camera-header feature is the last scalar, and it is the one place
    /// in this model where an ABSENCE enters as evidence: a probed-headerless
    /// file reads 0.0, and a file nobody probed reads whatever
    /// `CameraHeaderPrior` guesses — on his own no-GPS cell, 0.07. The
    /// provenance doctrine holds that a missing header is evidence and never a
    /// verdict, and this is how a caller asks the model to honour that
    /// literally: set the feature to the midpoint the codebase already
    /// designates as *not asked* (see `assetScalars`, which uses the same
    /// value as its own fallback) and score it again.
    ///
    /// A conviction that survives is the PIXELS convicting. A conviction that
    /// evaporates was bought by the absence, and an absence is not a witness.
    ///
    /// Measured on the reference roll, over the 214 clips that reach the
    /// lone-card filter: 92 are convicted at the 0.30 bar and exactly **9** of
    /// those stop being convicted when the header question is withdrawn. The
    /// owner's 78-second 10cc recording is one of them (0.323 -> 0.093); the
    /// television broadcast beside it is not (0.692 -> 0.455), nor is the
    /// streamer split-screen (0.739 -> 0.513), nor either saved TikTok
    /// (0.96 -> 0.90).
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
            // A known header answers for itself. An unknown one used to read
            // as the midpoint, on the reasoning that it should "neither
            // convict nor vouch" — but this model is linear in the logit, so
            // 0.5 does not withhold the feature, it halves it: 1.54 logits
            // taken off every real photograph and handed to every save. On a
            // library rebuilt with his phone's own nil pattern (76% unknown)
            // that cost 12 must-clusters. `CameraHeaderPrior` estimates the
            // value instead, from provenance the Photos database can answer
            // without downloading the original, and falls back to this same
            // midpoint whenever the roll gives it nothing to estimate from.
            // All three cases — read, estimated, no opinion — live in
            // `ProvenanceVerdict.cameraConfidence`, which is the one place
            // the tri-state is unpacked.
            asset.provenance.cameraConfidence ?? headerWithheldValue,
        ]
    }
}
