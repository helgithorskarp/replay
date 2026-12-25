import Foundation

/// The pipeline inputs that are neither tuning knobs nor library data, in the
/// one place every caller reads them from.
///
/// A constant that both the app and the harness need is declared here once and
/// never retyped, or the two run different pipelines: a different seed or
/// calibration sample changes which posts ship. A harness environment
/// override replaces this value's use, not the declaration.
public enum DeviceFeedDefaults {
    /// Seed for every pseudo-random tiebreak inside ranking.
    ///
    /// Arbitrary, but the harness measurements are made with it, so the app uses
    /// the same one.
    public static let feedSeed: UInt64 = 42

    /// Size of the stratified sample that pins every distribution-calibrated
    /// threshold, in the app and the harness alike.
    public static let calibrationSampleSize: Int = 1_000

    /// Seed for that sample. Separate from `feedSeed`: this one only decides
    /// *which assets are measured*, never which posts ship.
    public static let calibrationSampleSeed: UInt64 = 42

    /// The device's home zone, which frames without capture metadata of their own
    /// fall back to. Named, not `.current`, so the harness gives the same result
    /// on any machine. This zone is UTC+0 all year with no daylight saving.
    public static let homeTimeZoneIdentifier = "Atlantic/Reykjavik"

    public static var homeTimeZone: TimeZone {
        TimeZone(identifier: homeTimeZoneIdentifier) ?? TimeZone(secondsFromGMT: 0)!
    }

    /// The first chapter, in photographs looked at and in posts promised.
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
    /// The app and `LibraryIngest` share this width. Each concurrent OCR call runs
    /// slower than alone, so the speed gain flattens at about four, which is also
    /// what the memory budget affords: decoded pixels in flight are bounded at
    /// `visionScoringWidth + prefetch`, and a 512 px image is 1 to 3 MB.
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
