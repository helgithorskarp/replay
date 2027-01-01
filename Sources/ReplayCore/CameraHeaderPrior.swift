import Foundation

/// What to believe about `AssetRecord.hasCameraMetadata` when nobody has read
/// the header.
///
/// It is the strongest provenance fact the pipeline has (second only to
/// `isScreenshot` in the junk probe), and it lives in the original file. An
/// original evicted to iCloud does not answer without a download, so on a real
/// phone the field is unknown for most of a library. The probe reads the gap
/// as 0.5, which halves the feature instead of withholding it: it takes
/// protection from genuine photographs and hands it to saved images.
///
/// The Photos database already knows two provenance facts whether or not the
/// original is resident:
///
/// * whether a GPS fix is attached, which a capture device with Location
///   Services writes;
/// * whether the asset is a Live Photo, a pairing only the capture pipeline
///   produces.
///
/// So this estimates P(the original names a camera | provenance cell) from the
/// assets in this library that already have an answer, and hands the estimate
/// to the probe in place of the midpoint. It is safe because:
///
/// 1. It is consulted only where the field is `nil`, so a fully attested
///    library is unchanged.
/// 2. It is evidence, never a result: `hasCameraMetadata` stays `nil`, so every
///    hard gate that convicts on a missing header (`condemnBar`,
///    `screenAcquisitionCorroborated`, `SavedContentProvenance`) keeps its
///    conservative reading.
/// 3. In a cell below the sample floor a still that has a place counts as `witnessed`, and
///    the others use the library's overall rate: most headers that were read belong to
///    pictures somebody saved, and they say nothing about one that knows where it was
///    taken. A library that has not answered yet, as every one on its first evening, says
///    nothing about the others either.
/// 4. The files of small stills without a place are opened first, and where the originals
///    lie in iCloud hardly any others: a messenger sends what is like that
///    (`AppModel.wantsItsCamera`). They answer for each other. With nothing but those
///    opened the library has not answered for the rest, and a large still without a place
///    is thought of as the other large ones, or not at all.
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
        /// A still without a place that is smaller than what a camera writes, or as large.
        var isSmall: Bool
        var isLarge: Bool { media != .video && !hasCoordinate && !isSmall }
        /// Nothing taken off a page says where it was taken, and messengers take the
        /// place out of what they send.
        var isWitnessed: Bool { hasCoordinate || media == .livePhoto }

        public init(_ asset: AssetRecord) {
            switch asset.mediaType {
            case .video: media = .video
            case .livePhoto: media = .livePhoto
            case .photo: media = .photo
            }
            hasCoordinate = asset.coordinate != nil
            isSmall = media != .video && !hasCoordinate
                && asset.pixelWidth * asset.pixelHeight < ProvenanceVerdict.asLargeAsACamera
        }
    }

    /// How surely a camera wrote what has a place or is a Live Photo, before the library
    /// has answered for itself.
    static let witnessed = 0.95

    /// Cells that cleared the sample floor.
    private let cells: [Cell: Double]
    /// The library's overall attested rate, used for a thin cell. `nil` when too few
    /// assets are attested to say anything.
    private let overall: Double?
    /// Whether enough were opened that are no small stills without a place.
    private let isAnswered: Bool
    /// How many assets the estimate was fitted on, carried so a feed can be
    /// traced back to the evidence that shaped it.
    public let attestedCount: Int

    /// `nil` when it is switched off.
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
        var others = 0
        for asset in assets {
            // Fitted on read headers alone (the answers, never the
            // questions). `ProvenanceVerdict` is the one place the tri-state is
            // unpacked, including here, where the estimate is born.
            let provenance = asset.provenance
            guard provenance.fileWasOpened else { continue }
            let known = provenance.headerAttested
            let cell = Cell(asset)
            // The large ones say something about the small ones as well.
            var small = cell
            small.isSmall = cell.isSmall || cell.isLarge
            for cell in Set([cell, small]) {
                var bucket = attested[cell] ?? (0, 0)
                bucket.n += 1
                bucket.camera += known ? 1 : 0
                attested[cell] = bucket
            }
            total += 1
            totalCamera += known ? 1 : 0
            others += cell.isSmall ? 0 : 1
        }
        let enough = max(1, configuration.cameraHeaderPriorMinimumSample)
        let isKnown = total >= enough, isAnswered = others >= enough
        // Laplace, so a cell that happens to be unanimous does not claim
        // certainty it has not earned.
        self.overall = isKnown ? (Double(totalCamera) + 0.5) / (Double(total) + 1) : nil
        var table: [Cell: Double] = [:]
        let floor = max(1, configuration.cameraHeaderPriorMinimumCell)
        for (cell, bucket) in attested
        where (cell.isSmall ? isKnown : isAnswered) && bucket.n >= floor {
            table[cell] = (Double(bucket.camera) + 0.5) / (Double(bucket.n) + 1)
        }
        self.cells = table
        self.isAnswered = isAnswered
        self.attestedCount = total
    }

    /// The value the probe should read for this asset's camera-header feature.
    /// A known header answers for itself; nothing here can override it.
    public func value(for asset: AssetRecord) -> Double? {
        let provenance = asset.provenance
        if provenance.headerWasRead { return provenance.headerAttested ? 1 : 0 }
        let cell = Cell(asset)
        let overall = cell.isSmall || isAnswered && !cell.isLarge ? overall : nil
        let isWitnessed = cell.isWitnessed && (overall == nil || cell.media != .video
            && !RuleSwitches.isDisabled("provenance.placeIsWitness"))
        guard let guess = cells[cell] ?? (isWitnessed ? Self.witnessed : overall)
        else { return nil }
        // The midpoint means that nobody asked (`LostHeaders`), and this is an answer.
        return guess == JunkProbe.headerWithheldValue ? guess.nextUp : guess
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
