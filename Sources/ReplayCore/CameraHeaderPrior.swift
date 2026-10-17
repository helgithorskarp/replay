import Foundation

/// What to believe about `AssetRecord.hasCameraMetadata` when nobody has read
/// the header yet.
///
/// `hasCameraMetadata` is the single strongest provenance fact the pipeline
/// has — it carries a weight of −3.09 in the learned junk probe, second only
/// to `isScreenshot` — and it lives in the ORIGINAL file. An original evicted
/// to iCloud does not answer without a download, and downloading a 5,000-asset
/// roll's originals is a 49 GB, three-hour bill nobody is going to pay to
/// learn one bit per asset. So on a real phone the field is not "not read
/// yet"; it is *permanently* unknown for most of the roll: measured on the
/// owner's device, 3,851 of 5,079 assets (76%) have no verdict, against 100%
/// known in every library the loop has ever developed against.
///
/// The probe reads the gap as `0.5` — the midpoint, chosen so an unread header
/// "neither convicts nor vouches". That is the right instinct and the wrong
/// arithmetic. The probe is linear in the logit, so 0.5 does not withhold the
/// feature; it *halves* it, subtracting 1.54 logits from every genuine
/// photograph's protection and handing the same 1.54 to every saved image.
/// Measured end to end, that costs 12 must-clusters and 28 covered clusters
/// on a library rebuilt with the device's own nil pattern.
///
/// The fix is not to fetch the header. It is to notice that the header is not
/// the only evidence about how a file arrived — it is merely the only evidence
/// that requires the file. The Photos database, which costs nothing to read,
/// already knows two provenance facts about every asset whether the original
/// is resident or not:
///
/// * **whether a GPS fix is attached.** A location is written by a capture
///   device with Location Services on. It is not semantic — it says nothing
///   about what the picture shows — and it survives eviction because Photos
///   stores it in its own index.
/// * **whether the asset is a Live Photo.** The still/video pairing is
///   produced by the capture pipeline; it is not something a download or a
///   share sheet can manufacture. Measured across two independent rolls
///   (his Mac-ingested library and his phone's own index) **1,139 of 1,139**
///   attested Live Photos have a camera header. Not most. All of them.
///
/// So this estimates P(the original names a camera | provenance cell) from
/// whatever assets in THIS roll already have a verdict, and hands the estimate
/// to the probe in place of the midpoint. It is the `CameraShapes` idiom one
/// door down: *built from the library rather than hard-coded, because the
/// answer is different for every roll*.
///
/// Three properties make it safe to ship:
///
/// 1. **It cannot touch an asset whose header IS known.** The estimate is only
///    consulted where the field is `nil`, so on a fully-attested library the
///    feed is unchanged by construction, not by measurement.
/// 2. **It is evidence, never a verdict.** It fills a continuous probe feature
///    and nothing else. `hasCameraMetadata` itself stays `nil`, so every
///    hard gate that *convicts* on a missing header (`condemnBar`,
///    `screenAcquisitionCorroborated`, `SavedContentProvenance`) keeps its
///    conservative reading. A guess never sends a frame to the wall.
/// 3. **It vanishes when it has no evidence.** A roll with no attested assets
///    — a brand-new user, whose whole library is in iCloud and none of it
///    local — produces no prior at all and every unknown reads 0.5 again,
///    byte for byte today's behaviour. Cells below the sample floor fall back
///    to the roll's own overall rate.
///
/// Measured on the owner's device index, fitting on a random half of the 1,228
/// attested assets and scoring the other half: the estimate's sign is right
/// **89.4%** of the time and the feature's mean absolute error falls from
/// 0.500 (the midpoint) to 0.154. On his phone that is 1.54 logits of error
/// per unknown asset replaced by 0.48.
public struct CameraHeaderPrior: Hashable, Sendable {
    /// The provenance cell an asset falls in. Both coordinates are facts about
    /// how the file arrived, never about what it depicts — the junk doctrine
    /// holds that semantic classification does not generalise, and this is a
    /// provenance estimator or it is nothing.
    public struct Cell: Hashable, Sendable {
        public enum Media: String, Hashable, Sendable {
            case photo, video, livePhoto
        }
        public var media: Media
        /// Does the Photos database hold a capture location for this asset.
        public var hasCoordinate: Bool

        public init(_ asset: AssetRecord) {
            switch asset.mediaType {
            case .video: media = .video
            case .livePhoto: media = .livePhoto
            case .photo: media = .photo
            }
            hasCoordinate = asset.coordinate != nil
        }
    }

    /// Cells that cleared the sample floor.
    private let cells: [Cell: Double]
    /// This roll's overall attested rate — the fallback for a thin cell.
    private let overall: Double
    /// How many assets the estimate was fitted on, carried so a feed can be
    /// traced back to the evidence that shaped it.
    public let attestedCount: Int

    /// `nil` when the roll has too few attested assets to say anything, which
    /// is the case that must degrade to exactly today's behaviour.
    public init?(
        assets: [AssetRecord],
        configuration: TuningConfiguration = .default
    ) {
        guard !RuleSwitches.isDisabled("provenance.cameraHeaderPrior") else {
            return nil
        }
        var attested: [Cell: (n: Int, camera: Int)] = [:]
        var total = 0
        var totalCamera = 0
        for asset in assets {
            // Fitted on READ headers alone — the answers, never the
            // questions. `ProvenanceVerdict` is the one place the tri-state is
            // unpacked, including here, where the estimate is born.
            let provenance = asset.provenance
            guard provenance.headerWasRead else { continue }
            let known = provenance.headerAttested
            let cell = Cell(asset)
            var bucket = attested[cell] ?? (0, 0)
            bucket.n += 1
            bucket.camera += known ? 1 : 0
            attested[cell] = bucket
            total += 1
            totalCamera += known ? 1 : 0
        }
        guard total >= max(1, configuration.cameraHeaderPriorMinimumSample) else {
            return nil
        }
        // Laplace, so a cell that happens to be unanimous does not claim
        // certainty it has not earned.
        self.overall = (Double(totalCamera) + 0.5) / (Double(total) + 1)
        var table: [Cell: Double] = [:]
        let floor = max(1, configuration.cameraHeaderPriorMinimumCell)
        for (cell, bucket) in attested where bucket.n >= floor {
            table[cell] = (Double(bucket.camera) + 0.5) / (Double(bucket.n) + 1)
        }
        self.cells = table
        self.attestedCount = total
    }

    /// The value the probe should read for this asset's camera-header feature.
    /// A known header answers for itself; nothing here can override it.
    public func value(for asset: AssetRecord) -> Double {
        let provenance = asset.provenance
        if provenance.headerWasRead { return provenance.headerAttested ? 1 : 0 }
        return cells[Cell(asset)] ?? overall
    }

    /// Stamp the estimate onto every asset whose header is unknown. Run once
    /// per pass at the pipeline's mouth so every stage — the junk wall, post
    /// generation, the residue sweep, ranking — reads one number rather than
    /// each recomputing its own.
    public func applied(to assets: [AssetRecord]) -> [AssetRecord] {
        assets.map { asset in
            guard !asset.provenance.headerWasRead else { return asset }
            var copy = asset
            copy.cameraHeaderLikelihood = value(for: asset)
            return copy
        }
    }
}
