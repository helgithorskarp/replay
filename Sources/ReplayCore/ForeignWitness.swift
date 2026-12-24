import Foundation

/// WHETHER A MISSING CAMERA HEADER MEANS ANYTHING ON THIS ROLL.
///
/// A file with no header is foreign only where headers are the norm. On a
/// scanned album or a messenger export nothing carries one, and a frame
/// without it is just another frame. The saved-media wall asks here before it
/// lets a header that was read and found absent convict anything.
public enum ForeignWitness {
    /// The arming test, over the roll's probed capture-sized photos: is the
    /// TRUE camera-header rate above 60%, and not merely its point estimate?
    ///
    /// A COUNT CANNOT RANK EVIDENCE. The gate once demanded 50 probed frames
    /// before it would look at the rate at all, and mid-pass on the device
    /// that stood the wall down while press saves the Mac kills shipped into
    /// the feed: 45 probed photos, 45 of them camera-true. 45-of-45 is far
    /// stronger evidence of a >=60% true rate than the 30-of-50 the absolute
    /// count waved through.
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
    /// The bar keeps its meaning — 60% — and the sample size stops being a
    /// separate magic number, because the bound already refuses a sample too
    /// small to know anything. Measured on the cases that decided this:
    /// 45/45 → L = 0.921, arms (the mid-pass device roll). 30/50, the old
    /// gate's exact boundary → L = 0.462, refuses; a point estimate sitting
    /// ON the bar is not evidence of clearing it. 5/5 → L = 0.566, refuses.
    /// An all-true sample collapses to L = n/(n + z²) = n/(n + 3.8416), so
    /// the smallest perfect roll that can arm is n = 6 (L = 0.610). That is
    /// the only absolute floor left, and the bound derives it rather than
    /// asserting it.
    ///
    /// The bound cuts BOTH ways and the cost is named here rather than
    /// discovered later: the rate a roll must show to arm now moves with the
    /// sample it is read off — 0.740 at n = 50, 0.700 at n = 100, 0.670 at
    /// n = 200, 0.631 at n = 1000 — so a fifty-frame roll sitting between
    /// 60% and 74% true, which the old gate armed on a coin flip, stands the
    /// wall down. That is the bar being MEASURED, not lowered: the wall
    /// convicts a headerless frame on the claim that this roll's cameras
    /// attest, and a claim the sample cannot support is not a conviction.
    /// On a real roll the probed sample runs to thousands and the band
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
