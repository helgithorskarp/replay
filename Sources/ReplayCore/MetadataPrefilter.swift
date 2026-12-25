import Foundation

/// Hard user exclusions applied before any pixel decode.
public struct MetadataExclusions: Codable, Hashable, Sendable {
    public var hiddenAssetIDs: Set<String>
    public var dateRanges: [DateRange]

    public init(
        hiddenAssetIDs: Set<String> = [],
        dateRanges: [DateRange] = []
    ) {
        self.hiddenAssetIDs = hiddenAssetIDs
        self.dateRanges = dateRanges
    }

    public init(feedState: FeedState) {
        self.init(
            hiddenAssetIDs: feedState.hiddenAssetIDs,
            dateRanges: feedState.excludedDateRanges
        )
    }
}

/// Stage-A output. Every input receives exactly one recorded decision.
public struct MetadataPrefilterResult: Codable, Hashable, Sendable {
    public var includedAssets: [AssetRecord]
    public var decisions: [AssetDecision]

    public init(
        includedAssets: [AssetRecord],
        decisions: [AssetDecision]
    ) {
        self.includedAssets = includedAssets
        self.decisions = decisions
    }

    public func decision(for assetID: String) -> AssetDecision? {
        decisions.first { $0.assetID == assetID }
    }
}

/// Conservative metadata-only junk policy.
///
/// Eligibility rules intentionally stop at facts that cannot discard a real
/// memory: screenshots, insufficient pixel area, and corrupt zero-duration
/// videos. User exclusions have precedence over junk reasons.
public enum MetadataPrefilter {
    public static func run(
        assets: [AssetRecord],
        exclusions: MetadataExclusions = MetadataExclusions(),
        configuration: TuningConfiguration = .default
    ) -> MetadataPrefilterResult {
        let orderedAssets = assets.sorted(by: deterministicAssetOrder)
        var includedAssets: [AssetRecord] = []
        var decisions: [AssetDecision] = []
        includedAssets.reserveCapacity(orderedAssets.count)
        decisions.reserveCapacity(orderedAssets.count)

        // With a learned probe configured, the metadata classes stop being
        // terminal: the asset flows on to the Vision stage, which re-condemns
        // it for the same reason unless the probe — looking at pixels — is
        // confident it is a memory. Metadata cannot tell a screenshot of a
        // photograph from a screenshot of a spreadsheet, and on a fully
        // labelled roll these blind kills wiped 14 memories outright: rescued
        // screenshots of real photographs, sub-1100px clips friends shot and
        // sent, thumbnails of pictures the owner deliberately kept.
        // Screen recordings stay terminal — the capture pipeline, not the
        // content, defines them — and so do corrupt videos.
        let probeCanRescue = configuration.junkProbe != nil

        for asset in orderedAssets {
            let disposition: AssetDisposition

            if exclusions.hiddenAssetIDs.contains(asset.stableID) {
                disposition = .excluded(rule: "hidden-asset")
            } else if exclusions.dateRanges.contains(where: {
                contains(asset.creationDate, in: $0)
            }) {
                disposition = .excluded(rule: "excluded-date-range")
            } else if asset.sourceHints.contains(.madeByReplay) {
                // Its photographs are in the library already. No probe is
                // asked: it reads a page of good photographs as a good one.
                disposition = .junk(reason: .savedImage)
            } else if asset.sourceHints.contains(.screenRecording) {
                disposition = .junk(reason: .semanticUtility)
            } else if asset.mediaType == .video,
                      (!asset.duration.isFinite || asset.duration <= 0) {
                disposition = .junk(reason: .corruptVideo)
            } else if isBelowHardFloor(asset, configuration: configuration) {
                // Terminal, like the screen recording above it: the probe's
                // job is to tell a screenshot of a real photograph from a
                // screenshot of a spreadsheet, not to argue that a 163-pixel
                // thumbnail is a memory. It argued exactly that, at 0.244, and
                // the frame shipped as a full-bleed card.
                disposition = .junk(reason: .tooSmall)
            } else if let reason = suspectClass(asset, configuration: configuration) {
                if probeCanRescue {
                    disposition = .available
                    includedAssets.append(asset)
                } else {
                    disposition = .junk(reason: reason)
                }
            } else {
                disposition = .available
                includedAssets.append(asset)
            }

            decisions.append(
                AssetDecision(assetID: asset.stableID, disposition: disposition)
            )
        }

        return MetadataPrefilterResult(
            includedAssets: includedAssets,
            decisions: decisions
        )
    }

    /// Below this, the file is not a photograph — it is a thumbnail OF one,
    /// and no pixel model gets a vote. Kept separate from `minimumPixelArea`,
    /// which is a rescuable suspect class by design.
    ///
    /// A favourite still escapes: if the owner reached in and starred a
    /// 200-pixel picture, he meant it.
    static func isBelowHardFloor(
        _ asset: AssetRecord,
        configuration: TuningConfiguration
    ) -> Bool {
        let floor = configuration.hardMinimumLongSide
        guard floor > 0, !asset.isFavorite else { return false }
        let longSide = max(asset.pixelWidth, asset.pixelHeight)
        return longSide > 0 && longSide < floor
    }

    /// The metadata-only junk classes, shared with the Vision stage so a
    /// probe-rescued suspect that fails its rescue dies under the same name
    /// it would have died under here.
    public static func suspectClass(
        _ asset: AssetRecord,
        configuration: TuningConfiguration
    ) -> JunkReason? {
        if asset.isScreenshot {
            return .screenshot
        }
        if asset.sourceHints.contains(.savedFromWeb) {
            // Set by the adapter for still images whose file format no
            // camera produces (PNG/WebP/GIF). These are saved memes,
            // downloads, and share-sheet images — the single largest junk
            // class observed on a real device feed, and one Vision cannot
            // catch because memes often contain faces.
            return .savedImage
        }
        if asset.pixelArea < max(0, configuration.minimumPixelArea) {
            return .tooSmall
        }
        if isSavedResolution(asset) {
            return .savedImage
        }
        return nil
    }

    /// Only the unambiguous saved-video class stays at this stage: sub-1100px
    /// short-form saves (576×1024, 886×1920, 480×854) that no camera in any
    /// supported era produces. Everything subtler — messenger re-encodes,
    /// press photos, non-camera aspect ratios — moved to the Vision stage,
    /// where faces and event adjacency can spare a group photo a friend sent
    /// from the same night. A device discard audit found dozens of received
    /// real memories dying here when this stage decided alone.
    private static func isSavedResolution(_ asset: AssetRecord) -> Bool {
        guard !asset.isFavorite, !asset.isScreenshot,
              asset.mediaType == .video else { return false }
        let longSide = max(asset.pixelWidth, asset.pixelHeight)
        return longSide > 0 && longSide < 1100
    }

    private static func contains(_ date: Date, in range: DateRange) -> Bool {
        let lowerBound = min(range.start, range.end)
        let upperBound = max(range.start, range.end)
        return date >= lowerBound && date <= upperBound
    }

    private static func deterministicAssetOrder(
        _ lhs: AssetRecord,
        _ rhs: AssetRecord
    ) -> Bool {
        if lhs.creationDate != rhs.creationDate {
            return lhs.creationDate < rhs.creationDate
        }
        return lhs.stableID < rhs.stableID
    }
}
