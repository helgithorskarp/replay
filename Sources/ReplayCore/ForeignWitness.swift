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
    /// closes to the last percent.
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
