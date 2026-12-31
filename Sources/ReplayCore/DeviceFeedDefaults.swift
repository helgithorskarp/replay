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

    /// The feed opens on at least this many posts, read for paperwork and
    /// promised to stay as they are. Fewer only when the roll has fewer.
    /// Nobody gets further while the next ones are being read.
    public static let openingPosts = 8

    /// The most photographs a first feed is chosen from. `OpeningScanPlan`
    /// decides which, `OpeningDoor` when there are enough, which on a slow phone
    /// is about half of them. What is left of the chapter comes next, behind the
    /// reader and before the rest of the library.
    public static let chapterFrames = 800

    /// Moments looked at in one clip, spread over its length. Each costs as
    /// much as a photograph, so twelve of them made a clip the price of twelve
    /// pictures; on five libraries four chose the same posts, give or take one.
    public static let clipSamples = 4

    /// How many assets the Vision scoring pass has in flight at once while the
    /// user is still on the loading screen.
    ///
    /// The app and `LibraryIngest` share this width. Each look runs slower beside
    /// others than alone, so the speed gain flattens at about four, which is also
    /// what the memory budget affords: decoded pixels in flight are bounded at
    /// `visionScoringWidth + prefetch`, and a 512 px image is 1 to 3 MB.
    public static let visionScoringWidth: Int = 4

    /// How many of those read while the others still look at photographs.
    ///
    /// The text reader takes one picture at a time, so a second would mostly stand
    /// in line. Looking with it instead opened the first feed of five libraries up
    /// to fifteen seconds sooner, on the same number of posts.
    public static let readingWidthWhileLooking: Int = 1

    /// The same knob once the reader is inside the feed and a page moves, or the phone is no
    /// longer cool.
    ///
    /// Narrower for exactly the reason `runPipeline` drops to `.utility` once
    /// the feed is up: the scroll owns the main thread and the thermal budget,
    /// and an indexer that races to idle behind a reader is an indexer that
    /// drops frames under their thumb. While a page rests a library that is read for the
    /// first time gets all the lanes: whoever scrolls faster than it is read sees half of
    /// their days. Behind a finished feed there is little to look at and no hurry.
    public static let visionScoringWidthSettled: Int = 2
}
