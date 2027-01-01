import Foundation

/// One page of a post, ready to be drawn.
public struct PlannedPage: Hashable, Sendable {
    public let shape: PageShape
    public let assetIDs: [String]
    /// Where every picture of this page stands and what is seen of it, in the
    /// order of `assetIDs`.
    public let composition: PageComposition
    /// The one flat colour behind this page's pictures.
    public var mount: PlateColor
    /// How much of the shades behind the words this page needs.
    public var shade: PageShade

    public init(
        shape: PageShape,
        assetIDs: [String],
        composition: PageComposition,
        mount: PlateColor = .neutral,
        shade: PageShade = .full
    ) {
        self.shape = shape
        self.assetIDs = assetIDs
        self.composition = composition
        self.mount = mount
        self.shade = shade
    }

    /// Whether it stays as it is when its post is joined by another. Three to a page are
    /// a makeshift, and a picture between two empty bands is glad of company.
    func stays(on page: PageSize) -> Bool {
        assetIDs.count <= 2 && !PagePacker.isBare(composition.fill, on: page)
    }
}

/// Turns the pictures of a post into the pages the reader swipes: which share
/// one, where each stands, what is seen of it and what lies behind it.
///
/// The phone, the ranking and the Mac tools all ask here. The answer depends on
/// the post alone, never on its place in the feed.
public enum FeedPagePlanner {
    /// The pages of one post, in order.
    public static func pages(
        of post: PostSpec,
        on page: PageSize = .reference,
        assetsByID: [String: AssetRecord],
        templateFrame: (String) -> TemplateFrame?
    ) -> [PlannedPage] {
        let ids = post.orderedAssetIDs
        let whole = ids.map(templateFrame), frames = whole.map { $0?.withoutPaper }
        func compose(
            _ places: [Int], _ shape: PageShape, after previous: PageComposition? = nil
        ) -> PageComposition? {
            let known = places.compactMap { frames[$0] }
            guard known.count == places.count else { return nil }
            return PageComposer.compose(known, shape: shape, on: page, after: previous)
        }
        let staying = (post.madeOf ?? []).compactMap { $0.keepingOnly(ids.contains) }.flatMap {
            pages(of: $0, on: page, assetsByID: assetsByID, templateFrame: templateFrame)
                .filter { $0.stays(on: page) }
                .map { $0.assetIDs.compactMap(ids.firstIndex).sorted() }
        }
        let plan = PagePacker.plan(
            FrameGeometry.of(ids, in: assetsByID),
            layout: post.drawnLayout, archetype: post.archetype, on: page, staying: staying,
            fill: { compose($0, $1)?.fill }
        )
        var previous: PageComposition?
        return plan.map { planned in
            let shown = planned.frames.compactMap { frames[$0] }
            let composition = compose(planned.frames, planned.shape, after: previous)
            previous = composition
            return PlannedPage(
                shape: planned.shape,
                assetIDs: planned.frames.map { ids[$0] },
                composition: composition?.onPaper(of: planned.frames.compactMap { whole[$0] })
                    ?? .unknown,
                mount: .derived(from: shown.compactMap(\.meanLinearRGB)),
                shade: composition.map { .needed(by: $0, frames: shown, on: page) } ?? .full
            )
        }
    }
}

/// What a post will be drawn as, for the ranking: asked once and kept.
///
/// It knows the shapes of the pictures and not what was measured in them. That
/// is measured only when a photograph is about to be shown, so a post would
/// change its place in the feed for having been looked at.
public final class PageLaw: @unchecked Sendable {
    private let page: PageSize
    private let assetsByID: [String: AssetRecord]
    private let signals: [String: VisionSignals]

    /// What a plan is kept under. The order too, because covers are picked
    /// again, and the layout, because the form pass asks about other ones.
    private struct Key: Hashable {
        let order: [String]
        let layout: PostLayout
        let archetype: PostArchetype
        let madeOf: [PostSpec]?
    }
    private var plans: [Key: [PlannedPage]] = [:]
    private let lock = NSLock()

    public init(
        assetsByID: [String: AssetRecord],
        signals: [String: VisionSignals] = [:],
        page: PageSize = .reference
    ) {
        self.assetsByID = assetsByID
        self.signals = signals
        self.page = page
    }

    /// The pages of this post, in order, as the reader swipes them.
    public func pages(of spec: PostSpec) -> [PlannedPage] {
        let key = Key(
            order: spec.orderedAssetIDs, layout: spec.drawnLayout, archetype: spec.archetype,
            madeOf: spec.madeOf
        )
        if let known = lock.withLock({ plans[key] }) { return known }
        let planned = FeedPagePlanner.pages(of: spec, on: page, assetsByID: assetsByID) { id in
            assetsByID[id].map {
                TemplateFrame(record: $0, signals: signals[id]).unmeasured
            }
        }
        lock.withLock { plans[key] = planned }
        return planned
    }

    /// Two pictures that fill a page together, and stay together whatever joins them.
    func pairs(in spec: PostSpec) -> [[String]] {
        pages(of: spec).filter { $0.assetIDs.count == 2 && $0.stays(on: page) }.map(\.assetIDs)
    }

    /// The frames the reader arrives on: the whole first page, not only the
    /// first asset.
    public func arrivingPage(of spec: PostSpec) -> [String] {
        pages(of: spec).first?.assetIDs ?? Array(spec.orderedAssetIDs.prefix(1))
    }

    /// How much of that page its pictures cover.
    public func arrivingFill(of spec: PostSpec) -> Double {
        pages(of: spec).first?.composition.fill ?? 1
    }

    /// How many pages the reader swipes through.
    public func pageCount(of spec: PostSpec) -> Int {
        max(1, pages(of: spec).count)
    }

    /// The shape of the first page holding more than one frame, by their
    /// number, or `solo` when every page holds one.
    public func shapeKey(of spec: PostSpec) -> String {
        for page in pages(of: spec) where page.assetIDs.count > 1 {
            return "t\(page.assetIDs.count)"
        }
        return "solo"
    }
}
