import Foundation

// One moment, several files.
//
// One picture can exist as several files: the original, a re-crop, a scaled
// re-save, a screenshot of it. The embedding does not reliably call these the
// same frame, because a resize and re-encode can move a vector further than a
// new shutter press does.
//
// So this asks about the files, not the pixels. A pair is a copy only when a
// file relationship fires; the embedding may then veto, never convict. Rules
// on capture time alone, on time plus look, on identical second and
// dimensions (which catches rapid bursts), and on a small pixel-count
// difference were rejected because they remove distinct photographs. The
// bars are read off the library.
public enum AssetCopies {

    /// Which file relationship makes one of two files a copy of the other. Every
    /// member is a statement about the files, not the subject.
    public enum Relation: String, Codable, Sendable {
        /// Identical shape, and one file at least half again as large on its long
        /// edge. A camera does not write one frame at two resolutions seconds apart;
        /// an export or a re-save does.
        case scaledDerivative
        /// One file was acquired from a screen and the other was not, so the screen
        /// file is the copy.
        case screenCopy
    }

    /// The aspect ratios must agree to within this fraction, about the rounding a
    /// resize introduces.
    static let aspectTolerance = 0.01

    /// How much larger one file must be before a different size means a derivative
    /// rather than a different camera. Below this, distinct photographs qualify.
    static let scaleBar = 1.5

    /// Whether there is evidence this file came off a screen rather than a lens.
    /// Provenance only, because the question is which of two files is the copy,
    /// not whether a frame is junk.
    static func isScreenAcquired(_ asset: AssetRecord) -> Bool {
        asset.provenance.statesAcquisition
    }

    private static func aspect(_ asset: AssetRecord) -> Double? {
        guard asset.pixelWidth > 0, asset.pixelHeight > 0 else { return nil }
        return Double(asset.pixelWidth) / Double(asset.pixelHeight)
    }

    private static func longEdge(_ asset: AssetRecord) -> Int {
        max(asset.pixelWidth, asset.pixelHeight)
    }

    /// The file relationship between two frames, or nil when the files say
    /// nothing. Symmetric, so the keeper does not depend on iteration order.
    ///
    /// Video is exempt here; `videoRelation` handles copies of clips.
    public static func fileRelation(
        _ lhs: AssetRecord,
        _ rhs: AssetRecord
    ) -> Relation? {
        guard lhs.mediaType != .video, rhs.mediaType != .video else { return nil }
        guard let lhsAspect = aspect(lhs), let rhsAspect = aspect(rhs) else {
            return nil
        }
        let sameShape = abs(lhsAspect - rhsAspect)
            <= aspectTolerance * max(lhsAspect, rhsAspect)
        let ratio = Double(longEdge(lhs)) / Double(max(1, longEdge(rhs)))
        if sameShape, ratio >= scaleBar || ratio <= 1 / scaleBar {
            return .scaledDerivative
        }
        if isScreenAcquired(lhs) != isScreenAcquired(rhs) {
            return .screenCopy
        }
        return nil
    }

    /// A clip that was re-encoded, re-saved or exported is the same footage twice.
    /// Two real clips almost never match durations this closely. Live Photos are
    /// excluded because their clips share one fixed length, and equal-size files
    /// whose provenance agrees are left alone, since a copy has to come from
    /// somewhere.
    static func videoRelation(
        _ lhs: AssetRecord,
        _ rhs: AssetRecord
    ) -> Relation? {
        guard lhs.mediaType == .video, rhs.mediaType == .video,
              lhs.duration >= 1, rhs.duration >= 1,
              abs(lhs.duration - rhs.duration)
                <= max(0.05, 0.01 * max(lhs.duration, rhs.duration)),
              abs(lhs.creationDate.timeIntervalSince(rhs.creationDate)) <= 300,
              let lhsAspect = aspect(lhs), let rhsAspect = aspect(rhs),
              abs(lhsAspect - rhsAspect)
                <= aspectTolerance * max(lhsAspect, rhsAspect)
        else { return nil }
        let differentSizes = longEdge(lhs) != longEdge(rhs)
        // Two files of equal size are a pair only when their provenance answers
        // disagree. An unread header is not a disagreement.
        let provenanceSplit = ProvenanceVerdict.answersDiffer(
            lhs.provenance, rhs.provenance
        )
        guard differentSizes || provenanceSplit else { return nil }
        return .scaledDerivative
    }

    /// Which of two copies to keep: never the one off a screen, then the larger
    /// file, then the favourite, then the id so ties are deterministic.
    public static func keeper(
        _ lhs: AssetRecord,
        _ rhs: AssetRecord
    ) -> AssetRecord {
        func rank(_ asset: AssetRecord) -> (Int, Int, Int, String) {
            (
                isScreenAcquired(asset) ? 0 : 1,
                longEdge(asset),
                asset.isFavorite ? 1 : 0,
                asset.stableID
            )
        }
        return rank(lhs) > rank(rhs) ? lhs : rhs
    }

    /// The two bars, read off the library.
    ///
    /// `window` is how long this photographer stays on one picture: the 25th
    /// percentile of same-day capture gaps. `look` is the 75th percentile of the
    /// embedding distances between frames captured inside that window. It is only
    /// a veto: the file relationship has already fired.
    public struct Bars: Sendable, Hashable {
        public var window: TimeInterval
        public var look: Double

        public init(window: TimeInterval, look: Double) {
            self.window = window
            self.look = look
        }

        /// The bars for a caller with no library to measure: a short window and a veto
        /// that never fires, so a missing measurement does not switch the rule off.
        public static let unmeasured = Bars(window: 3, look: .infinity)
    }

    /// Measures the library: one pass for the gaps and one for the in-window
    /// distances, each inner loop stopping when it leaves the window.
    public static func measure(
        assets: [AssetRecord],
        signals: [String: VisionSignals]
    ) -> Bars {
        let stills = assets
            .filter { $0.mediaType != .video }
            .sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
        guard stills.count > 2 else { return .unmeasured }
        var gaps: [Double] = []
        gaps.reserveCapacity(stills.count)
        for index in 1..<stills.count {
            let gap = stills[index].creationDate
                .timeIntervalSince(stills[index - 1].creationDate)
            if gap >= 0, gap <= 3600 { gaps.append(gap) }
        }
        gaps.sort()
        // Clamped, so continuous bursts cannot give a zero window and a sparse
        // library cannot give one of an hour.
        let window = max(1.0, min(8.0, ReplayMath.percentile(gaps, 0.25)))
        var distances: [Double] = []
        for index in 0..<stills.count {
            var other = index + 1
            while other < stills.count {
                let gap = stills[other].creationDate
                    .timeIntervalSince(stills[index].creationDate)
                if gap > window { break }
                if let lhs = signals[stills[index].stableID]?.featureVector,
                   let rhs = signals[stills[other].stableID]?.featureVector,
                   let distance = ReplayMath.vectorDistance(lhs, rhs) {
                    distances.append(distance)
                }
                other += 1
            }
        }
        distances.sort()
        let look = distances.count >= 32
            ? ReplayMath.percentile(distances, 0.75)
            : Double.infinity
        return Bars(window: window, look: look)
    }

    /// Copy pairs among one post's frames: `[copy: (keeper, relation)]`.
    ///
    /// Pairwise and within a post: a frame dropped here stays in the pool and can
    /// still represent its moment elsewhere. The relation is returned so the trace
    /// can say why a frame left the page; `screenCopy` can remove a screenshot
    /// that `wall.screenshotFaceGuard` spared.
    public static func dispositions(
        among assets: [AssetRecord],
        signals: [String: VisionSignals],
        bars: Bars
    ) -> [String: (keeper: String, relation: Relation)] {
        guard assets.count > 1 else { return [:] }
        let ordered = assets
            .filter { $0.mediaType != .video }
            .sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
        var result: [String: (keeper: String, relation: Relation)] = [:]
        // The still pass is guarded on its own so that a post made only of clips
        // still reaches the video pass below, which `dedupe.videoCopies` switches.
        if ordered.count > 1 {
            for index in 0..<ordered.count {
                var other = index + 1
                while other < ordered.count {
                    let lhs = ordered[index]
                    let rhs = ordered[other]
                    let gap = rhs.creationDate.timeIntervalSince(lhs.creationDate)
                    if gap > bars.window { break }
                    other += 1
                    guard let relation = fileRelation(lhs, rhs) else { continue }
                    // The veto. A pair with no embeddings is not vetoed, since the file
                    // relationship is the evidence.
                    if bars.look.isFinite,
                       let lhsVector = signals[lhs.stableID]?.featureVector,
                       let rhsVector = signals[rhs.stableID]?.featureVector,
                       let distance = ReplayMath.vectorDistance(lhsVector, rhsVector),
                       distance > bars.look {
                        continue
                    }
                    let kept = keeper(lhs, rhs)
                    let dropped = kept.stableID == lhs.stableID ? rhs : lhs
                    result[dropped.stableID] = (kept.stableID, relation)
                }
            }
        }
        // Video derivatives among the clips. Matching duration and shape is the
        // evidence; no embedding veto, because poster frames of one clip can differ.
        let clips = assets
            .filter { $0.mediaType == .video }
            .sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID
                    : $0.creationDate < $1.creationDate
            }
        if clips.count > 1, !RuleSwitches.isDisabled("dedupe.videoCopies") {
            for index in 0..<clips.count {
                for other in (index + 1)..<clips.count {
                    let lhs = clips[index]
                    let rhs = clips[other]
                    guard let relation = videoRelation(lhs, rhs) else { continue }
                    let kept = keeper(lhs, rhs)
                    let dropped = kept.stableID == lhs.stableID ? rhs : lhs
                    result[dropped.stableID] = (kept.stableID, relation)
                }
            }
        }
        // A copy of a copy resolves to the surviving original. The relation stays the
        // one that convicted this file.
        for (copy, entry) in result {
            var keeper = entry.keeper
            var hops = 0
            while let next = result[keeper], hops < 8 {
                keeper = next.keeper
                hops += 1
            }
            result[copy] = (keeper, entry.relation)
        }
        return result.filter { $0.key != $0.value.keeper }
    }
}
