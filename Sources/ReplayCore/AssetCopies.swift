import Foundation

// ONE MOMENT, SEVERAL FILES.
//
// The eye audit's slot 141 was read for hours as a rendering bug — "the
// identical motorbike photo in two renderings side by side" — and it is not a
// bug. It is one picture that exists as several FILES: the original, a
// re-crop, a scaled re-save, a next-morning screenshot with baked black bars.
// Two more specimens sit in the reference feed and were verified frame by
// frame: post 143 ships `36BE929E` at 3024x4032 and `1367FB52` at 6048x8064,
// two seconds apart, an exact 2x derivative, both on the same tiled page; post
// 4 and post 15 do the same thing.
//
// Every existing collapse in the pipeline asks the EMBEDDING whether two
// frames are one picture, and on these pairs the embedding says no: they sit
// at 0.50, 0.57 and 0.69 while `sameMomentDistance` is 0.35. A resize and a
// re-encode move a SigLIP vector further than a person moves between two
// shutter presses, which is the whole reason this class survives every wall.
//
// SO THIS ASKS THE FILES, NOT THE PIXELS. It is the standing doctrine —
// junk is PROVENANCE, never semantics — generalised from "where did this file
// come from" to "is this file a copy of that one". A pair is a copy only when
// a FILE RELATIONSHIP fires; the embedding is then allowed to VETO, never to
// convict. The negatives that route is chosen against are already banked and
// are not re-litigated here:
//
//   * clock alone at 120 s: -107 must clusters (magic report);
//   * clock and look at r=0.47: -11 must clusters (magic report);
//   * "identical capture second + identical dimensions": measured here on his
//     roll, this fires 525 times, removes 183 frames of which 43 are
//     hand-labelled `must`, and empties four `must` clusters. It is not the
//     re-import class, it is the RAPID BURST class — his roll's timestamps
//     have one-second resolution — and it is dead. See
//     `Tools/loop/work/newloop/worldA/source/sweep.py`.
//   * "same aspect, different pixel count, under 1.5x": fires on
//     4284x5712 beside 3024x4032 two seconds apart — two `must` frames his
//     own labels put in DIFFERENT clusters. Dead for the same reason; the
//     1.5x bar is exactly where that pair falls on the safe side.
//
// Both surviving clauses are about a file being a DERIVATIVE of another file,
// and both bars they use are read off the roll rather than typed in (C2).
public enum AssetCopies {

    /// Which file relationship makes one of these two files a copy of the
    /// other. Deliberately a small closed set: every member is a statement
    /// about the FILES, and none of them is a statement about the subject.
    public enum Relation: String, Codable, Sendable {
        /// Identical shape, and one file is at least half again as large on
        /// its long edge. A camera does not write the same frame twice at two
        /// resolutions two seconds apart; an export, a share-sheet re-save and
        /// a "duplicate and resize" all do.
        case scaledDerivative
        /// One file was acquired from a screen and the other was not. The
        /// screenshot is the copy — this is the screenshot-arm's one true
        /// target, and wave 4's face guard now spares it, so it needs to be
        /// caught as a DUPLICATE rather than as junk.
        case screenCopy
    }

    /// The shapes have to agree to within this fraction of the ratio before
    /// two files can be the same picture. Not a taste constant: 1% is the
    /// width of the rounding a resize introduces (3024/4032 and 6048/8064 are
    /// exactly equal; 1170/2532 against 1179/2556 is 0.4% apart).
    static let aspectTolerance = 0.01

    /// How much bigger one file has to be before "different size" means
    /// "derivative" rather than "different camera". Measured, and the whole
    /// difference between a safe rule and one that costs a must cluster: on
    /// his roll every pair above 1.5x that his labels judged is one picture,
    /// and the first pair below it (1.42x) is two.
    static let scaleBar = 1.5

    /// Is there evidence this file came off a screen rather than a lens?
    /// Provenance only, exactly as `CoreDedupePolicy.statesScreenOrSaved`
    /// opens — but WITHOUT the pixel and label arms, because here the question
    /// is "which of these two is the copy", not "is this junk", and a label is
    /// not a fact about a file.
    ///
    /// This spelled the four-clause disjunction out for itself until 0820. It
    /// was one of four hand-copies of one sentence; it reads
    /// `ProvenanceVerdict.statesAcquisition` now, and so does everyone else.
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

    /// The file relationship between two frames, or `nil` when the files say
    /// nothing. Symmetric by construction — a relation that depended on
    /// argument order would make the keeper depend on iteration order.
    ///
    /// Video is never a copy: two clips seconds apart hold different footage
    /// by definition, and that exemption is the same one `capRapidSequences`
    /// and `capSingleMomentPosts` already take.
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

    /// The video derivative — the exemption above ("video is never a copy")
    /// stated a truth about FOOTAGE and got read as a truth about FILES: a
    /// re-encode, a share-sheet re-save or an app export of one clip is the
    /// same footage twice, and the audited feed showed the same motorcycle
    /// clip on three pages and one mall clip pixel-identical on two. Two
    /// REAL consecutive clips almost never match durations to a twentieth
    /// of a second; a copy always does. Live Photos are excluded — their
    /// clips are all the same fixed length by construction — and two
    /// full-provenance camera files of equal size are left alone, because a
    /// copy has to have come from somewhere.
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
        // "A copy has to have come from somewhere": two files of equal size
        // are only a pair when their PROVENANCE ANSWERS disagree. That used to
        // read `(lhs.hasCameraMetadata == true) != (rhs.hasCameraMetadata ==
        // true)`, which collapses `nil` into `false` and so called a camera
        // clip beside an UNPROBED clip a provenance split — 3,153 assets of
        // the reference roll are unprobed, and four fifths of a real phone's
        // are. An unread header is a question, not the opposite of an answer;
        // `ProvenanceVerdict.answersDiffer` is the reading that says so.
        let provenanceSplit = ProvenanceVerdict.answersDiffer(
            lhs.provenance, rhs.provenance
        )
        guard differentSizes || provenanceSplit else { return nil }
        return .scaledDerivative
    }

    /// Which of two copies to keep: never the one off a screen, then the
    /// bigger file, then the one the owner starred, then the id so a tie is
    /// still deterministic. "Not cropped" is carried by the shape test — a
    /// crop changes the aspect, and a pair whose aspects differ is only ever
    /// a `screenCopy` here, where the screen file loses anyway.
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

    /// THE TWO BARS, READ OFF THE ROLL.
    ///
    /// `window` is how long this photographer stays on one picture: the 25th
    /// percentile of same-day consecutive capture gaps. On his roll that is
    /// 3 s, which is exactly where all three shipped specimens sit; on a roll
    /// shot at a different rhythm it is a different number, which is the
    /// point.
    ///
    /// `look` is how far apart two frames of one scene sit in THIS roll's
    /// embedding space: the 75th percentile of the distances between frames
    /// captured inside that window. It is a VETO bar and nothing else — the
    /// file relationship has already fired, and this only refuses a pair whose
    /// pictures are further apart than three quarters of what the roll shoots
    /// inside its own shutter window (his roll: 0.80, against an in-window
    /// median of 0.55 and a `sameMomentDistance` of 0.35).
    public struct Bars: Sendable, Hashable {
        public var window: TimeInterval
        public var look: Double

        public init(window: TimeInterval, look: Double) {
            self.window = window
            self.look = look
        }

        /// What a caller with no roll to measure gets: a window that still
        /// covers the specimens and a veto that never fires. Deliberately
        /// permissive rather than absent — a missing measurement must not
        /// silently turn the rule off.
        public static let unmeasured = Bars(window: 3, look: .infinity)
    }

    /// Measure the roll. One pass for the gaps, one bounded pass for the
    /// in-window distances; both are O(n) in practice because the inner loop
    /// breaks the moment it leaves the window.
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
        // Clamped: a roll shot in continuous bursts would derive a window of
        // zero and stop seeing its own derivatives, and a roll of one photo a
        // week would derive an hour and start calling an afternoon a copy.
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
    /// Deliberately PAIRWISE and deliberately WITHIN A POST. A global sweep
    /// was measured and is banked in `WHAT-LANDED.md`: over the whole roll it
    /// removes eight frames and empties one `must` cluster whose only frame
    /// sits at fate `available`, which is a coverage landmine for any refill
    /// pass. Inside a post the cost of a wrong call is bounded — the frame
    /// stays in the pool and remains free to carry its cluster somewhere else
    /// — and the win is exactly the one the eye asked for: no page ever shows
    /// one photograph twice.
    ///
    /// AND IT NAMES WHICH RELATION SAID SO. The relation used to be thrown
    /// away at the door — the pass returned `[copy: keeper]` and nothing else
    /// — and one of the two is
    /// an exemption-undo nobody could see: `wall.screenshotFaceGuard` spares a
    /// screenshot that shows a face and reads as no text — the guard's whole
    /// measured purpose — and then `screenCopy` removes that same frame from
    /// the page as a duplicate. That is very likely the right answer (a
    /// screenshot OF a photograph beside the photograph is the copy), but a
    /// removal that leaves no name behind cannot be priced, and the discard
    /// audit's histogram never showed the class at all. So the relation rides
    /// out with the pair and generation's trace prints it.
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
        // A POST OF NOTHING BUT CLIPS USED TO SKIP THE CLIP RULE. The still
        // pass guarded with an early `return [:]` on "fewer than two stills",
        // which took the video pass below out with it: a post made of three
        // clips — the exact shape the video-derivative rule was written for,
        // after the audited feed showed one motorcycle clip on three pages —
        // never reached it. A guard on one pass may not decide another; the
        // switch `dedupe.videoCopies` still governs the clip half alone.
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
                    // The veto. A pair the vector space cannot judge is NOT
                    // vetoed: the file relationship is the evidence, and a
                    // missing embedding is not a counter-argument.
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
        // Video derivatives, over the same window logic but on the clips the
        // still pass filtered out. The duration+shape match IS the evidence;
        // no embedding veto applies, because two files of one clip can carry
        // arbitrarily different poster vectors.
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
        // A copy of a copy keeps the surviving original: resolve the chain so
        // a three-file moment does not keep the middle file. The RELATION
        // stays the one that convicted this file — it is the pair's evidence,
        // not the chain's.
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
