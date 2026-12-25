import Foundation

/// A pinned statistical view of the library.
///
/// Every distribution-calibrated threshold in the pipeline — the aesthetic
/// percentiles behind hero eligibility and the quality floor, the utility
/// wall's aesthetic floor, caption label rarity — is a statement about *this
/// library*, not about whichever subset happens to be Vision-scored when a
/// streaming rerun fires. Computed from the live signal map, those anchors
/// drift as scoring progresses, and the same cluster gets different verdicts
/// at 30% and 100% indexed — which is exactly what makes a streamed feed
/// diverge from the full-pass feed.
///
/// Pinning the population the statistics are computed over — a stratified
/// sample scored before the feed opens — makes every pass, including the
/// final one, read the library through the same eyes. Streamed-equals-final
/// then holds for this whole class of thresholds by construction.
///
/// `nil` everywhere it is accepted means "compute from the live inputs",
/// which is byte-for-byte the historical behavior.
public struct CalibrationPopulation: Sendable {
    /// The sampled assets, scored or not. Unscorable members stay in the
    /// denominator on purpose: a full pass also counts assets that never
    /// produce signals, and label rarity must stay on the same scale.
    public var assets: [AssetRecord]
    /// Signals for the sampled assets that have been scored.
    public var signals: [String: VisionSignals]

    public init(assets: [AssetRecord], signals: [String: VisionSignals]) {
        self.assets = assets
        self.signals = signals
    }

    /// Convenience: restrict a full signal map to the sample's members.
    public init(assets: [AssetRecord], allSignals: [String: VisionSignals]) {
        self.assets = assets
        var restricted: [String: VisionSignals] = [:]
        restricted.reserveCapacity(assets.count)
        for asset in assets {
            if let signal = allSignals[asset.stableID] {
                restricted[asset.stableID] = signal
            }
        }
        self.signals = restricted
    }

    /// Aesthetic scores of every scored member, the shared input for
    /// percentile anchors.
    public var aestheticScores: [Double] {
        assets.compactMap { signals[$0.stableID]?.aestheticScore }
    }
}

/// Deterministic stratified sampling for the calibration population.
///
/// Stratifies by year-quarter and allocates proportionally (largest
/// remainder), so the sample is a miniature of the roll across time — the
/// property that makes its percentiles honest estimates of the full
/// library's. Within a bucket, order is a seeded FNV hash of the stable ID:
/// stable across runs and devices, indifferent to capture order, and immune
/// to the oldest-first skew that made the first streamed feed a portrait of
/// one era.
public enum CalibrationSampler {
    public static func sample(
        assets: [AssetRecord],
        size: Int,
        seed: UInt64,
        timeZone: TimeZone = TimeZone(identifier: "GMT") ?? .current
    ) -> [AssetRecord] {
        guard assets.count > size, size > 0 else { return assets }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        var buckets: [String: [AssetRecord]] = [:]
        for asset in assets {
            let components = calendar.dateComponents(
                [.year, .month], from: asset.creationDate
            )
            let quarter = ((components.month ?? 1) - 1) / 3
            buckets["\(components.year ?? 0)-q\(quarter)", default: []].append(asset)
        }

        // Proportional allocation by largest remainder, minimum one per
        // bucket while capacity lasts: thin eras stay represented without
        // letting them crowd out the dense ones.
        let orderedKeys = buckets.keys.sorted()
        let total = Double(assets.count)
        var allocations: [(key: String, base: Int, remainder: Double)] = []
        for key in orderedKeys {
            let ideal = Double(buckets[key]!.count) / total * Double(size)
            allocations.append((key, Int(ideal), ideal - Double(Int(ideal))))
        }
        var remaining = size - allocations.reduce(0) { $0 + $1.base }
        for index in allocations.indices.sorted(by: {
            allocations[$0].remainder == allocations[$1].remainder
                ? allocations[$0].key < allocations[$1].key
                : allocations[$0].remainder > allocations[$1].remainder
        }) where remaining > 0 {
            allocations[index].base += 1
            remaining -= 1
        }

        var sampled: [AssetRecord] = []
        sampled.reserveCapacity(size)
        for allocation in allocations where allocation.base > 0 {
            var members: [(rank: UInt64, asset: AssetRecord)] = []
            for asset in buckets[allocation.key]! {
                members.append((
                    ReplayMath.stableSeed("cal", String(seed), asset.stableID), asset
                ))
            }
            members.sort { lhs, rhs in
                lhs.rank == rhs.rank
                    ? lhs.asset.stableID < rhs.asset.stableID : lhs.rank < rhs.rank
            }
            for member in members.prefix(allocation.base) { sampled.append(member.asset) }
        }
        return sampled.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
    }
}
