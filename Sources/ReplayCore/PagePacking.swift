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
        // Rows a sliver too tall give that sliver up.
        let rows = frames.reduce(0) { $0 + page.width / $1.aspect }
        return rows + PageComposer.hairline * Double(count - 1)
            <= page.height / (1 - CropWindow.sliver)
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
/// the frames picks the cheapest plan. The post is told in its order, and its
/// first frame is the cover. Only where a picture would stand between two empty
/// bands may one from a little further on come forward and fill them.
public enum PagePacker {
    /// The price of an empty page against a swipe. Values from 1 to 8 give the
    /// same plan on a measured feed; it has to be positive and finite.
    static let fillWeight = 3.0

    /// Plans whose prices are this close cover the same but for a few points.
    static let sameFill = 0.01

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

    /// How far ahead of the story company may be fetched from, in pictures.
    static let reach = 5

    /// What every picture costs that is passed over for it.
    static let passedOver = 0.05

    /// What the whole plan has to gain before anything leaves its place: a third
    /// of the ground around one upright picture that stands whole.
    static let worthMoving = 0.4

    /// One page of a post: which of its frames, and how they share it.
    struct Page: Hashable {
        let shape: PageShape
        /// Their places in the post, as they stand on the page.
        let frames: [Int]
    }

    /// The pages of a post, in order.
    ///
    /// `fill` says how much of the page these frames would cover, or nil when
    /// they do not make one. A frame that is `nil` cannot be measured and gets
    /// a page of its own.
    ///
    /// `staying` are pages that nothing is taken from and nothing put on.
    static func plan(
        _ frames: [FrameGeometry?],
        layout: PostLayout,
        archetype: PostArchetype,
        on page: PageSize,
        opensOnAPicture: Bool = !RuleSwitches.isDisabled("pack.opensOnAPicture"),
        staying: [[Int]] = [],
        fill: ([Int], PageShape) -> Double?
    ) -> [Page] {
        let n = frames.count
        guard n > 0 else { return [] }
        if layout == .single { return [Page(shape: .full, frames: [0])] }
        // Then and now stand on pages of their own, so they can be compared.
        guard archetype != .thenAndNow, !RuleSwitches.isDisabled("layout.pagePacking")
        else { return (0..<n).map { Page(shape: .full, frames: [$0]) } }

        let moments = momentRuns(frames)
        /// What these frames cost as a page of this shape, or nil when they make none.
        func price(_ places: [Int], _ shape: PageShape) -> Double? {
            let known = places.compactMap { frames[$0] }
            guard known.count == shape.count, shape.admits(known, on: page),
                  staying.allSatisfy({ $0 == places || Set($0).isDisjoint(with: places) })
            else { return nil }
            // A post opens on its strongest picture, drawn large, or on
            // full-width rows.
            if opensOnAPicture, places[0] == 0, shape == .lead { return nil }
            return fill(places, shape).map {
                1 + fillWeight * (1 - $0) + momentCost(places, moments)
            }
        }
        // best[i]: the price of frames i..<n and the page that starts there.
        var best = [(cost: Double, page: Page)](
            repeating: (0, Page(shape: .full, frames: [])), count: n + 1
        )
        for i in stride(from: n - 1, through: 0, by: -1) {
            // What a frame nobody can measure costs.
            best[i] = (1 + fillWeight + best[i + 1].cost, Page(shape: .full, frames: [i]))
            for shape in PageShape.allCases where i + shape.count <= n {
                let places = Array(i..<(i + shape.count))
                guard let its = price(places, shape) else { continue }
                let cost = its + best[i + shape.count].cost
                // Ties, which nobody could see, go to the fuller page.
                let tie = shape.count > best[i].page.frames.count ? sameFill : -1e-9
                if cost < best[i].cost + tie {
                    best[i] = (cost, Page(shape: shape, frames: places))
                }
            }
        }
        var pages: [Page] = []
        var next = 0
        while next < n {
            pages.append(best[next].page)
            next += best[next].page.frames.count
        }

        // Company for the pictures that stand between two empty bands.
        let bare = pages.map { its in
            frames[its.frames[0]]?.isVideo == false
                && isBare(fill(its.frames, its.shape) ?? 1, on: page)
        }
        // Or for a page that stays and has got something between its pictures.
        let isCut = !staying.allSatisfy(pages.map(\.frames).contains)
        guard pages.count > 1, isCut || bare.contains(true) else { return pages }
        guard let moved = moving(n, keeping: isCut || bare[0] ? nil : pages[0], price: price),
              moved.cost + worthMoving <= best[0].cost else { return pages }
        return moved.pages
    }

    /// Whether a page covered this far stands between two empty bands.
    static func isBare(_ fill: Double, on page: PageSize) -> Bool {
        fill < page.roomHeight / page.height - sameFill
    }

    /// The cheapest plan in which every page begins with the first picture not yet
    /// shown, and may hold others from up to `reach` places further on.
    private static func moving(
        _ n: Int, keeping cover: Page?, price: ([Int], PageShape) -> Double?
    ) -> (cost: Double, pages: [Page])? {
        guard n < Int.bitWidth - 1 else { return nil }
        func set(_ places: [Int]) -> Int { places.reduce(0) { $0 | 1 << $1 } }
        /// The pages that can begin with each picture, every one priced once.
        let choices = (0..<n).map { first in
            var found: [(page: Page, set: Int, price: Double)] = []
            func offer(_ places: [Int], _ shape: PageShape, _ price: Double?) {
                guard let price else { return }
                found.append((Page(shape: shape, frames: places), set(places), price))
            }
            if first == 0, let cover {
                offer(cover.frames, cover.shape, price(cover.frames, cover.shape))
                return found
            }
            offer([first], .full, price([first], .full) ?? 1 + fillWeight)
            let near = first + 1..<max(first + 1, min(n, first + 1 + reach))
            for one in near {
                offer([first, one], .band, price([first, one], .band))
                for two in near where two > one {
                    offer([first, one, two], .stack, price([first, one, two], .stack))
                    offer([first, one, two], .lead, price([first, one, two], .lead))
                }
            }
            return found
        }
        /// The price of what is left and the page to go on with, by what was shown.
        var known: [Int: (cost: Double, next: Int)] = [:]
        func rest(_ shown: Int) -> Double {
            let first = (~shown).trailingZeroBitCount
            guard first < n else { return 0 }
            if let known = known[shown] { return known.cost }
            var best = (cost: Double.infinity, next: 0)
            for (index, choice) in choices[first].enumerated() where choice.set & shown == 0 {
                let last = Int.bitWidth - choice.set.leadingZeroBitCount
                let passed = (~(shown | choice.set) & ((1 << last) - 1)).nonzeroBitCount
                let cost = choice.price + passedOver * Double(passed) + rest(shown | choice.set)
                if cost < best.cost - 1e-9 { best = (cost, index) }
            }
            known[shown] = best
            return best.cost
        }
        let cost = rest(0)
        guard cost.isFinite else { return nil }
        var pages: [Page] = []
        var shown = 0
        while let next = known[shown]?.next {
            let choice = choices[(~shown).trailingZeroBitCount][next]
            pages.append(choice.page)
            shown |= choice.set
        }
        return (cost, pages)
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

    /// A page pays for every moment that continues on another one, and earns a
    /// small credit for every one it holds entire.
    private static func momentCost(_ page: [Int], _ runs: [Range<Int>?]) -> Double {
        var cost = 0.0
        for (index, place) in page.enumerated() {
            guard let run = runs[place], !page[..<index].contains(where: run.contains)
            else { continue }
            cost += run.allSatisfy(page.contains) ? -wholeMomentBonus : momentSplitCost
        }
        return cost
    }
}
