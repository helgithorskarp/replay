import Foundation

/// What to have ready, given where the reader is. One answer for every
/// consumer, so that separate prefetch caches cannot evict each other's work.
public struct ReadyPlan: Equatable, Sendable {
    /// A page of a post, both counted from zero.
    public struct Place: Hashable, Sendable {
        public let post: Int
        public let page: Int

        public init(post: Int, page: Int) {
            self.post = post
            self.page = page
        }
    }

    /// A picture at the size its page wants it, in points. The size is part of
    /// it: pixels fetched at another one are fetched again.
    public struct Photo: Hashable, Sendable {
        public let assetID: String
        public let width: Double
        public let height: Double
    }

    /// The most urgent first.
    public var photos: [Photo] = []
    /// The clip on this page.
    public var playing: String?
    /// The clip to have loaded behind it.
    public var next: String?

    public init() {}

    /// The pages worth holding, the most urgent first: this one, the two a
    /// thumb can reach from it, the page after, the page before, and the
    /// openings one further away.
    ///
    /// `opening` is the page a post shows when it is arrived at, which for one
    /// already visited is the page it was left on.
    public static func places(
        around here: Place,
        postCount: Int,
        pageCount: (Int) -> Int,
        opening: (Int) -> Int
    ) -> [Place] {
        func page(_ offset: Int) -> Place? {
            let page = here.page + offset
            guard page >= 0, page < pageCount(here.post) else { return nil }
            return Place(post: here.post, page: page)
        }
        func post(_ offset: Int) -> Place? {
            let post = here.post + offset
            guard post >= 0, post < postCount else { return nil }
            let pages = pageCount(post)
            guard pages > 0 else { return nil }
            return Place(post: post, page: min(max(0, opening(post)), pages - 1))
        }
        return [page(0), page(1), post(1), page(2), page(-1), post(2), post(-1)]
            .compactMap(\.self)
    }

    /// The whole plan for one place in the feed.
    public static func make(
        around here: Place,
        postCount: Int,
        pages: (Int) -> [PlannedPage],
        opening: (Int) -> Int,
        isVideo: (String) -> Bool,
        pageWidth: Double,
        pageHeight: Double
    ) -> ReadyPlan {
        var plan = ReadyPlan()
        guard here.post >= 0, here.post < postCount else { return plan }
        var known: [Int: [PlannedPage]] = [:]
        func pagesOf(_ post: Int) -> [PlannedPage] {
            if let pages = known[post] { return pages }
            let found = pages(post)
            known[post] = found
            return found
        }
        var seen: Set<Photo> = []
        for place in places(
            around: here, postCount: postCount,
            pageCount: { pagesOf($0).count }, opening: opening
        ) {
            let page = pagesOf(place.post)[place.page]
            for picture in page.pictures(pageWidth: pageWidth, pageHeight: pageHeight) {
                let size = picture.fetchedSize(pageWidth: pageWidth, pageHeight: pageHeight)
                let photo = Photo(
                    assetID: picture.assetID, width: size.width, height: size.height
                )
                if seen.insert(photo).inserted { plan.photos.append(photo) }
            }
            guard let only = page.clip(isVideo: isVideo) else { continue }
            if place == here {
                plan.playing = only
            } else if plan.next == nil, only != plan.playing {
                plan.next = only
            }
        }
        return plan
    }
}
