import Foundation

/// How many pictures share a page and how: the vocabulary the packer chooses
/// from. `PageComposer` says where they stand.
public enum PageShape: String, Codable, CaseIterable, Sendable {
    /// One picture. The only shape a clip may ever have.
    case full
    /// Two pictures, each the page's full width.
    case band
    /// Three, each the page's full width.
    case stack
    /// Three upright or square pictures: one across the page, two side by side
    /// below it.
    case lead

    public var count: Int {
        switch self {
        case .full: return 1
        case .band: return 2
        case .stack, .lead: return 3
        }
    }

    /// No row lower than this: a wide picture drawn thinner is a strip.
    static let lowestRow = 140.0

    /// Whether these frames may share a page of this shape at all. Whether
    /// they make a good one is the composer's to say.
    ///
    /// Nothing that moves shares a page: `PlaybackController` plays one clip at
    /// a time, so a second one would be a frozen poster.
    func admits(_ frames: [FrameGeometry], on page: PageSize) -> Bool {
        guard frames.count == count else { return false }
        if self == .full { return true }
        guard !frames.contains(where: \.isVideo) else { return false }
        // Half a page is too little for a picture wider than tall.
        if self == .lead { return frames.allSatisfy { $0.aspect <= 1.01 } }
        var total = PageComposer.hairline * Double(count - 1)
        for frame in frames {
            let height = page.width / frame.aspect
            // A panorama's shape is the picture, so it may be a strip.
            if frame.aspect < PageMetrics.panorama, height < PageShape.lowestRow {
                return false
            }
            total += height
        }
        // Rows a sliver too tall give that sliver up.
        return total <= page.height / (1 - CropWindow.sliver)
    }
}

/// A frame as the packer sees it: its shape, whether it moves, and, when the
/// caller can say, which moment it belongs to.
public struct FrameGeometry: Hashable, Sendable {
    /// width / height of the file.
    public var aspect: Double
    public var isVideo: Bool
    /// Which moment this frame belongs to. The packer prefers plans that keep a
    /// moment on one page, so that a swipe shows something new.
    public var momentKey: String?

    public init(aspect: Double, isVideo: Bool, momentKey: String? = nil) {
        self.aspect = max(1e-6, aspect)
        self.isVideo = isVideo
        self.momentKey = momentKey
    }

    /// Frames within this many seconds of the previous one are one moment.
    /// Generous, because the question is only whether the next swipe would show
    /// something new.
    static let momentWindow: TimeInterval = 120

    /// What the packer wants to know of a post's frames, in the post's order;
    /// nil for one that is not in the library.
    public static func of(
        _ assetIDs: [String], in assetsByID: [String: AssetRecord]
    ) -> [FrameGeometry?] {
        var moment = 0
        var previous: Date?
        return assetIDs.map { id in
            guard let asset = assetsByID[id] else {
                previous = nil
                return nil
            }
            if let previous, asset.creationDate.timeIntervalSince(previous) > momentWindow
                || asset.creationDate < previous {
                moment += 1
            }
            previous = asset.creationDate
            return FrameGeometry(
                aspect: Double(max(1, asset.pixelWidth)) / Double(max(1, asset.pixelHeight)),
                isVideo: asset.mediaType == .video,
                momentKey: "m\(moment)"
            )
        }
    }
}

/// Decides which pictures of a post share a page.
///
/// A swipe costs one and `fillWeight` prices empty page; a dynamic program over
/// the frames picks the cheapest plan. Frame order is never changed: it is the
/// post's own and its first frame is the cover.
public enum PagePacker {
    /// The price of an empty page against a swipe. Values from 1 to 8 give the
    /// same plan on a measured feed; it has to be positive and finite.
    static let fillWeight = 3.0

    /// What a page pays for cutting a moment in half, and earns for holding one
    /// whole. Kept well below one page, so that it only breaks ties between
    /// plans of equal length and never buys worse shapes.
    static let momentSplitCost = 0.35
    static let wholeMomentBonus = 0.15

    /// The page count at which posts stop being common: 95% of a measured feed
    /// had six pages or fewer. `M2Ranking` reads it.
    static let rollPageTail = 6

    /// Frames per page of a typical multi-frame post (the measured median).
    static let rollFramesPerPage = 2

    /// One page of a post: which of its frames, and how they share it.
    struct Page: Hashable {
        let shape: PageShape
        let frames: Range<Int>
    }

    /// The pages of a post, in order.
    ///
    /// `fill` says how much of the page these frames would cover, or nil when
    /// they do not make one. A frame that is `nil` cannot be measured and gets
    /// a page of its own.
    static func plan(
        _ frames: [FrameGeometry?],
        layout: PostLayout,
        archetype: PostArchetype,
        on page: PageSize,
        opensOnAPicture: Bool = !RuleSwitches.isDisabled("pack.opensOnAPicture"),
        fill: (Range<Int>, PageShape) -> Double?
    ) -> [Page] {
        let n = frames.count
        guard n > 0 else { return [] }
        if layout == .single { return [Page(shape: .full, frames: 0..<1)] }
        // Then and now stand on pages of their own, so they can be compared.
        guard archetype != .thenAndNow, !RuleSwitches.isDisabled("layout.pagePacking")
        else { return (0..<n).map { Page(shape: .full, frames: $0..<($0 + 1)) } }

        let moments = momentRuns(frames)
        // best[i]: the price of frames i..<n and the page that starts there.
        var best = [(cost: Double, page: Page)](
            repeating: (0, Page(shape: .full, frames: n..<n)), count: n + 1
        )
        for i in stride(from: n - 1, through: 0, by: -1) {
            // What a frame nobody can measure costs.
            best[i] = (
                1 + fillWeight + best[i + 1].cost, Page(shape: .full, frames: i..<(i + 1))
            )
            for shape in PageShape.allCases where i + shape.count <= n {
                let range = i..<(i + shape.count)
                let known = frames[range].compactMap { $0 }
                guard known.count == shape.count, shape.admits(known, on: page) else { continue }
                // A post opens on its strongest picture, drawn large, or on
                // full-width rows.
                if opensOnAPicture, i == 0, shape == .lead { continue }
                guard let fill = fill(range, shape) else { continue }
                let cost = 1 + fillWeight * (1 - fill)
                    + momentCost(range, moments) + best[range.upperBound].cost
                // Ties go to the fuller page.
                if cost < best[i].cost - 1e-9
                    || (cost < best[i].cost + 1e-9 && shape.count > best[i].page.frames.count) {
                    best[i] = (cost, Page(shape: shape, frames: range))
                }
            }
        }
        var pages: [Page] = []
        var next = 0
        while next < n {
            pages.append(best[next].page)
            next = best[next].page.frames.upperBound
        }
        return pages
    }

    /// For every frame the run of its moment, or nil when that is not known.
    private static func momentRuns(_ frames: [FrameGeometry?]) -> [Range<Int>?] {
        guard !RuleSwitches.isDisabled("layout.momentPacking") else {
            return frames.map { _ in nil }
        }
        var runs: [Range<Int>?] = []
        while runs.count < frames.count {
            let start = runs.count
            guard let key = frames[start]?.momentKey else {
                runs.append(nil)
                continue
            }
            let end = frames[start...].firstIndex { $0?.momentKey != key } ?? frames.count
            runs += Array(repeating: start..<end, count: end - start)
        }
        return runs
    }

    /// A page pays for every moment that continues past one of its edges, and
    /// earns a small credit for every one it holds entire.
    private static func momentCost(_ page: Range<Int>, _ runs: [Range<Int>?]) -> Double {
        var cost = 0.0
        for index in page {
            guard let run = runs[index],
                  index == max(run.lowerBound, page.lowerBound) else { continue }
            let isWhole = page.lowerBound <= run.lowerBound && run.upperBound <= page.upperBound
            cost += isWhole ? -wholeMomentBonus : momentSplitCost
        }
        return cost
    }
}
