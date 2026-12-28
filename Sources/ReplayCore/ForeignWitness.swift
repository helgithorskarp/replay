import Foundation

/// Whether a missing camera header means anything in this library.
///
/// A file with no header is foreign only where headers are the norm. On a
/// scanned album or a messenger export nothing carries one, and a frame
/// without it is just another frame. The saved-media wall asks here before it
/// lets a header that was read and found absent convict anything.
public enum ForeignWitness {
    /// The arming test, over the roll's probed capture-sized photos: is the
    /// true camera-header rate above 60%, and not merely its point estimate?
    ///
    /// A rate is judged by a lower confidence bound and not by a sample count:
    /// 45 of 45 is far stronger evidence of a true rate of 60% than 30 of 50.
    public static func headerIsNorm(attested: Int, probed: Int) -> Bool {
        if RuleSwitches.isDisabled("wall.evidenceArmsTheNorm") {
            return headerIsNormByCount(attested: attested, probed: probed)
        }
        return trueRateLowerBound(attested: attested, probed: probed) > 0.6
    }

    /// The same over photographs of which some or all have not been opened. Those a camera
    /// probably took count as signed until enough have been, but never as more than a few:
    /// a library whose own files were opened and name no camera must be able to say so.
    ///
    /// It must also where `LostHeaders` keeps no doubt of those files. A former phone says
    /// nothing about the one after it, which takes pictures of another size, so its own
    /// count only against unopened ones of the same size.
    static func headerIsNorm(among photographs: [AssetRecord]) -> Bool {
        let opened = photographs.filter(\.provenance.headerWasRead)
        let signed = opened.count(where: \.provenance.headerAttested)
        if headerIsNorm(attested: signed, probed: opened.count) { return true }
        guard !RuleSwitches.isDisabled("foreign.unopenedAreOwn") else { return false }
        let unopened = photographs.filter(ProvenanceVerdict.isProbablyACameras)
        let few = min(12, unopened.count), own = signed + unopened.count
        let sizes = Set(unopened.map(LostHeaders.Size.init))
        let nameless = photographs.count {
            $0.isExcusedForItsHeader && ($0.cameraHeaderLikelihood != LostHeaders.ofAFormerPhone
                || sizes.contains(LostHeaders.Size($0)))
        }
        return headerIsNorm(attested: signed + few, probed: opened.count + few)
            && (nameless == 0 || headerIsNorm(attested: own, probed: own + nameless))
    }

    /// Whether clearly more of the pictures here were sent than taken.
    ///
    /// The norm asks only large pictures, and what a family sends through a chat is small:
    /// a few photographs of the reader's own say nothing about the hundreds beside them.
    /// So the unsigned ones in the shape of a photograph are counted at every size against
    /// all that may be the reader's own, unread ones among them. "Clearly" is the bound
    /// again, at one half.
    static func mostWereSent(_ assets: [AssetRecord]) -> Bool {
        guard !RuleSwitches.isDisabled("foreign.enough") else { return false }
        var sent = 0, own = 0
        for asset in assets where asset.mediaType != .video {
            let origin = asset.provenance
            if origin.statesAcquisition { continue }
            if !origin.headerProvenAbsent {
                own += 1
            } else if LostHeaders.isShapedLikeAPhotograph(asset) {
                sent += 1
            }
        }
        return trueRateLowerBound(attested: sent, probed: sent + own) > 0.5
    }

    /// The absolute-count gate, kept whole so the ablation sweep can price
    /// the bound against what it replaced.
    static func headerIsNormByCount(attested: Int, probed: Int) -> Bool {
        probed >= 50 && attested * 10 >= probed * 6
    }

    /// Wilson score lower bound on the true rate, z = 1.96 (95%):
    ///
    ///     L = (p + z²/2n − z·√(p(1−p)/n + z²/4n²)) / (1 + z²/n),   p = k/n
    ///
    /// The bound refuses samples too small to know anything, so no separate count
    /// is needed: a perfect sample can arm from n = 6 (L = 0.610). The point rate
    /// needed to arm falls with the sample (about 0.74 at n = 50, 0.63 at n =
    /// 1000), so a small library between 60% and 74% stands the wall down: the
    /// wall convicts a headerless frame on the claim that this library's cameras
    /// attest, and a claim the sample cannot support is no conviction.
    static func trueRateLowerBound(attested: Int, probed: Int) -> Double {
        guard probed > 0 else { return 0 }
        let n = Double(probed)
        let p = Double(max(0, min(attested, probed))) / n
        let z = 1.96
        let z2 = z * z
        let centre = p + z2 / (2 * n)
        let spread = z * (p * (1 - p) / n + z2 / (4 * n * n)).squareRoot()
        return (centre - spread) / (1 + z2 / n)
    }
}
