import Foundation

/// Hard user exclusions applied before any pixel decode.
public struct MetadataExclusions: Codable, Hashable, Sendable {
    public var hiddenAssetIDs: Set<String>
    public var dateRanges: [DateRange]
    /// What the feed already tells. A rule learned since takes none of it away.
    var toldAssetIDs: Set<String> = []

    private enum CodingKeys: String, CodingKey { case hiddenAssetIDs, dateRanges }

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
        if !PipelineRules.retiresQueue(feedState) {
            toldAssetIDs = Set(feedState.queue.flatMap(\.orderedAssetIDs))
        }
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
    /// `shown` are the pictures of a finished feed. Whether one of them is small for its
    /// time was answered when the feed was made. Asked again of a part of the library
    /// (`Surroundings`), an old one stands among this year's, and its post would go.
    public static func run(
        assets: [AssetRecord],
        exclusions: MetadataExclusions = MetadataExclusions(),
        configuration: TuningConfiguration = .default,
        shown: Set<String> = [],
        today: Date = Date()
    ) -> MetadataPrefilterResult {
        let orderedAssets = assets.sorted(by: deterministicAssetOrder)
        var includedAssets: [AssetRecord] = []
        var decisions: [AssetDecision] = []
        includedAssets.reserveCapacity(orderedAssets.count)
        decisions.reserveCapacity(orderedAssets.count)

        // With a learned probe, the metadata classes are not terminal: the asset goes
        // on to Vision, which condemns it again unless the probe is confident it is a
        // memory. Metadata cannot tell a screenshot of a photograph from one of a
        // spreadsheet. Screen recordings stay terminal (the capture pipeline defines
        // them), as do corrupt videos.
        let probeCanRescue = configuration.junkProbe != nil
        let ordinarySmall = (!probeCanRescue || assets.contains(where: {
            isBelowHardFloor($0, configuration: configuration)
        }) ? ordinarySmallStills(in: assets, configuration: configuration) : []).union(shown)

        for asset in orderedAssets {
            let disposition: AssetDisposition

            if exclusions.hiddenAssetIDs.contains(asset.stableID) {
                disposition = .excluded(rule: "hidden-asset")
            } else if exclusions.dateRanges.contains(where: {
                contains(asset.creationDate, in: $0)
            }) {
                disposition = .excluded(rule: "excluded-date-range")
            } else if isNoDate(
                asset.creationDate,
                today: exclusions.toldAssetIDs.contains(asset.stableID) ? .distantFuture : today
            ) {
                disposition = .excluded(rule: "no-date")
            } else if asset.sourceHints.contains(.madeByReplay) {
                // Its photographs are in the library already. No probe is
                // asked: it reads a page of good photographs as a good one.
                disposition = .junk(reason: .savedImage)
            } else if asset.sourceHints.contains(.screenRecording) {
                disposition = .junk(reason: .semanticUtility)
            } else if asset.mediaType == .video,
                      (!asset.duration.isFinite || asset.duration <= 0) {
                disposition = .junk(reason: .corruptVideo)
            } else if isALine(asset) {
                disposition = .junk(reason: .tooSmall)
            } else if isBelowHardFloor(asset, configuration: configuration),
                      !ordinarySmall.contains(asset.stableID)
                          || asset.pixelWidth < narrowestPage {
                // Terminal, like the screen recording above: the probe is not asked to argue
                // that a thumbnail is a memory. Where every picture of its time is as small,
                // it is no thumbnail, and only what a page cannot show stays out.
                disposition = .junk(reason: .tooSmall)
            } else if let reason = suspectClass(asset, configuration: configuration),
                      reason != .tooSmall || !ordinarySmall.contains(asset.stableID) {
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

    /// Whether this is what stands where a date is missing: a time before there was
    /// photography, which is what the library reader writes when Photos has none, or
    /// the zero of one of the two clocks files count from. A post is a day in
    /// somebody's life, and these would be told as New Year's Day of the year 1.
    ///
    /// A camera without the time starts at 1970 and counts on, and writes it as local
    /// time, so those days are meant and not the one second.
    ///
    /// A day that has not come was written by a clock that was wrong. It has not come
    /// anywhere on earth two days from now.
    public static func isNoDate(_ date: Date, today: Date = Date()) -> Bool {
        let seconds = date.timeIntervalSince1970
        if date.timeIntervalSince(today) > 172_800,
           !RuleSwitches.isDisabled("caption.futureIsNoDate") { return true }
        return seconds < -4_544_208_000 || seconds == -2_082_844_800 || abs(seconds) <= 172_800
    }

    /// Fewest pixels across that still make a pleasant page. A page draws a picture
    /// as wide as the phone, and below this a face falls apart into squares.
    static let narrowestPage = 280

    /// Drawn as wide as the phone this is a line, and a page of it is an empty page.
    /// A panorama is about six times as wide as it is high, and rarely ten. A damaged
    /// file can say that it has no size at all, and there is no page for that either.
    static func isALine(_ asset: AssetRecord) -> Bool {
        let short = min(asset.pixelWidth, asset.pixelHeight)
        return (short <= 0 || max(asset.pixelWidth, asset.pixelHeight) > 20 * short)
            && !RuleSwitches.isDisabled("wall.aLineIsNoPicture")
    }

    /// Below this the file is a thumbnail of a photograph and no pixel model gets
    /// a vote. Separate from `minimumPixelArea`, a rescuable suspect class.
    ///
    /// A favourite still escapes: a picture the reader starred is meant.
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
            // downloads, and share-sheet images, a large junk class that
            // Vision cannot catch because memes often contain faces.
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

    /// Only the unambiguous saved-video class is judged here: sub-1100px
    /// short-form sizes (576×1024, 886×1920, 480×854) no camera produces.
    /// Subtler cases (messenger re-encodes, press photos, odd aspect ratios) are
    /// judged at the Vision stage, where faces and nearby events can spare a group
    /// photo a friend sent the same night.
    private static func isSavedResolution(_ asset: AssetRecord) -> Bool {
        guard !asset.isFavorite, !asset.isScreenshot,
              asset.mediaType == .video else { return false }
        let longSide = max(asset.pixelWidth, asset.pixelHeight)
        return longSide > 0 && longSide < 1100
    }

    /// The small stills that are no smaller than this library's own pictures of the
    /// same time.
    ///
    /// `minimumPixelArea` suspects a small file because among twelve-megapixel
    /// photographs it is a thumbnail or a download. In the years of a small camera, or
    /// in a library that was exported small, every picture has that size and the size
    /// says nothing. So each one is measured against the pictures taken nearest to it
    /// in time, and is suspected only below half of what those usually hold.
    ///
    /// The reader's own pictures are those whose header was not found missing. A
    /// library with too few of them is measured against everything it holds.
    public static func ordinarySmallStills(
        in assets: [AssetRecord], configuration: TuningConfiguration
    ) -> Set<String> {
        guard !RuleSwitches.isDisabled("wall.sizeIsOfItsTime") else { return [] }
        let stills = assets.filter {
            $0.mediaType != .video && !$0.isScreenshot
                && !$0.sourceHints.contains(.savedFromWeb) && $0.pixelArea > 0
        }.sorted { $0.creationDate < $1.creationDate }
        let small = stills.filter { $0.pixelArea < configuration.minimumPixelArea }
        guard !small.isEmpty else { return [] }
        let reach = 25
        let own = stills.filter { !$0.provenance.headerProvenAbsent }
        let peers = own.count > 2 * reach ? own : stills
        return Set(small.filter { asset in
            var low = 0, high = peers.count
            while low < high {
                let middle = (low + high) / 2
                if peers[middle].creationDate < asset.creationDate {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            let near = peers[max(0, low - reach)..<min(peers.count, low + reach)]
                .map(\.pixelArea).sorted()
            return near.count >= reach && asset.pixelArea * 2 >= near[near.count / 2]
        }.map(\.stableID))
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
