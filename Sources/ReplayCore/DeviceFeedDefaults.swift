import Foundation

/// The pipeline inputs that are neither tuning knobs nor library data — the
/// handful of bare constants a caller has to pick — in the one place every
/// caller can read them from.
///
/// THIS TYPE EXISTS BECAUSE OF A SPECIFIC, EXPENSIVE FAILURE. `TuningConfiguration`
/// has always been shared, so knobs could not drift; these constants were not,
/// so they did. `AppModel` seeded the ranker with `0x52_45_50_4C_41_59` while
/// `replay-diag` hardcoded `42`, and `AppModel` always pinned a 1,000-asset
/// calibration sample while `replay-diag` pinned nothing unless an environment
/// variable said so. Neither divergence was a decision anybody made; both were
/// two call sites written months apart. The cost, measured on the gate library:
/// the loop and the phone drew 1,225 candidates and 158 posts versus 1,206 and
/// 156, at must 337/360 versus 334/360 — so every number this project quoted
/// was true of a pipeline nobody shipped.
///
/// The rule that follows: a constant that both the App and the harness need is
/// declared here once and referenced by name at both call sites, never
/// retyped. Anything worth an environment override in the harness overrides
/// *this* value rather than replacing it.
public enum DeviceFeedDefaults {
    /// Seed for every pseudo-random tiebreak inside ranking.
    ///
    /// Both former values were arbitrary; the tiebreak between them was not.
    /// Only `42` has ever been checked against an answer key — every gate
    /// floor, every by-eye judgement and every foreign-roll tier this project
    /// records was measured with it — so `42` is the value that keeps that
    /// corpus true, and the App is the side that moved. On the gate library
    /// the two draws differ by must 337 vs 334 and 158 posts vs 156: a
    /// different draw of the same pipeline, not a better or worse one, which
    /// is exactly why the tiebreak should go to the measured one.
    public static let feedSeed: UInt64 = 42

    /// Size of the stratified sample that pins every distribution-calibrated
    /// threshold. `AppModel` has always pinned this; the harness now does too.
    /// Measured on the gate library, pinning is a small win in its own right
    /// (nice +2, overall +2, junk -1) on top of being reproducible.
    public static let calibrationSampleSize: Int = 1_000

    /// Seed for that sample. Separate from `feedSeed`: this one only decides
    /// *which assets are measured*, never which posts ship.
    public static let calibrationSampleSeed: UInt64 = 42

    /// The device's home zone, and the zone every frame without capture
    /// metadata of its own falls back to.
    ///
    /// The harness used to hardcode `TimeZone(identifier: "UTC")` and the App
    /// passes `.current`. That row has always been green, but only because of
    /// where it was run: green by geography rather than by agreement, and it
    /// would have gone quietly red on any other machine. Naming the zone
    /// instead of `.current` keeps the harness reproducible anywhere (running
    /// the same library eight hours to the west re-dated frames a day
    /// backwards and produced two headlines quality.py called false); naming
    /// it rather than `UTC` says what is actually meant.
    /// `Atlantic/Reykjavik` is UTC+0 year-round with no DST, so this is
    /// numerically identical to what the harness did before.
    public static let homeTimeZoneIdentifier = "Atlantic/Reykjavik"

    public static var homeTimeZone: TimeZone {
        TimeZone(identifier: homeTimeZoneIdentifier) ?? TimeZone(secondsFromGMT: 0)!
    }

    /// THE FIRST CHAPTER, in photographs looked at and in posts promised.
    ///
    /// A first open shows a feed once this many photographs have been looked
    /// at, whatever the size of the roll (`OpeningScanPlan` decides which).
    ///
    /// Chosen by comparing the first 20 posts of a chapter with the first 20 of
    /// the whole roll, on five rolls, in ratings made by eye from 1 to 3. The
    /// photographs posts open with are at most 0.09 worse at 800, 0.17 at 600
    /// and 0.29 at 400. A thousand is hardly better and costs seconds.
    public static let openingFrames = 800

    /// The feed opens on at least this many posts, read for paperwork and
    /// promised to stay as they are. Fewer only when the roll has fewer.
    public static let openingPosts = 20

    /// Moments looked at in one clip, spread over its length. Each costs as
    /// much as a photograph, so twelve of them made a clip the price of twelve
    /// pictures; on five libraries four chose the same posts, give or take one.
    public static let clipSamples = 4

    /// How many assets the Vision scoring pass has in flight at once while the
    /// user is still on the loading screen.
    ///
    /// THE PHONE WAS THE DIVERGENT SIDE. Every gate library this project has
    /// ever measured was ingested by `LibraryIngest`'s TaskGroup — six wide,
    /// through the identical request set — while the App scored one asset at a
    /// time. Widening the App is parity-RESTORING, and the number belongs here
    /// for the same reason `feedSeed` does: it is one constant two worlds have
    /// to agree on, and the last time such a constant was retyped at a second
    /// call site it cost this project every number it had quoted for months.
    ///
    /// Four, not six. Measured on the owner's own 4,978 originals in
    /// load-controlled interleaved pairs (deepfix/R1-parallel-scoring.md §4.3):
    /// width 4 runs the identical work 2.2-2.33x faster than width 1, and
    /// width 6 buys 4% more than width 4 for a third more concurrent decodes.
    /// The ceiling is inside Apple's stack, not ours — each concurrent OCR
    /// call runs ~1.6x its solo latency, so four lanes buy 2.3x rather than
    /// Amdahl's 3.2x. Four is where the curve flattens, and it is also what
    /// the memory budget can afford: in-flight decoded pixels are bounded at
    /// `visionScoringWidth + prefetch`, and a 512 px CGImage is 1-3 MB.
    public static let visionScoringWidth: Int = 4

    /// The same knob once the reader is inside the feed.
    ///
    /// Narrower for exactly the reason `runPipeline` drops to `.utility` once
    /// the feed is up: the scroll owns the main thread and the thermal budget,
    /// and an indexer that races to idle behind a reader is an indexer that
    /// drops frames under their thumb. Backfill passes over a completed index
    /// are small enough that the difference costs nothing.
    public static let visionScoringWidthSettled: Int = 2
}
