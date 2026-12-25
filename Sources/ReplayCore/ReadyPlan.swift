import Foundation

/// WHAT TO HAVE READY, GIVEN WHERE THE READER IS.
///
/// One answer to one question. Two places used to keep the same store of
/// prefetched photographs, each for its own reasons, and each threw out what
/// the other had fetched: on a post of four photographs or more the next post
/// was never ready.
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

    /// A photograph at the size its page draws it, in points. The size is part
    /// of it: pixels fetched at another one are fetched again.
    public struct Photo: Hashable, Sendable {
        public let assetID: String
        public let width: Double
        public let height: Double
    }

    /// The most urgent first.
    public var photos: [Photo] = []
    /// The clip on this page, if this page is a clip.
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
        geometry: (String) -> FrameGeometry?,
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
            let sizes = page.drawnSizes(
                geometry: geometry, pageWidth: pageWidth, pageHeight: pageHeight
            )
            for (assetID, size) in zip(page.assetIDs, sizes) {
                let photo = Photo(assetID: assetID, width: size.width, height: size.height)
                if seen.insert(photo).inserted { plan.photos.append(photo) }
            }
            // A clip among other photographs is drawn as a still.
            guard page.playsFullPage, let only = page.assetIDs.first,
                  geometry(only)?.isVideo == true
            else { continue }
            if place == here {
                plan.playing = only
            } else if plan.next == nil, only != plan.playing {
                plan.next = only
            }
        }
        return plan
    }
}

extension PlannedPage {
    /// WHETHER THIS PAGE MAY SHOW A MOVING PICTURE, and the single place that
    /// question is answered.
    ///
    /// A page that is one frame filling the screen plays its clip. Every other
    /// page is cells, and a cell shows the poster frame with a play badge:
    /// `PlaybackController` keeps two players and plays one.
    public var playsFullPage: Bool { shape == .full || assetIDs.count <= 1 }

    /// The box each photograph is drawn in, in points and before any crop is
    /// taken: a cropped photograph is drawn whole and larger than its window.
    /// The view asks for pixels with this and so does whoever fetches ahead of
    /// it, so the two cannot ask for different ones.
    public func drawnSizes(
        geometry: (String) -> FrameGeometry?,
        pageWidth: Double,
        pageHeight: Double
    ) -> [(width: Double, height: Double)] {
        let whole = (width: pageWidth, height: pageHeight)
        if playsFullPage, let window = soloWindow {
            return [Self.uncropped(
                window.rect, window.crop, pageWidth: pageWidth, pageHeight: pageHeight
            )]
        }
        if !playsFullPage, let composition, composition.rects.count == assetIDs.count {
            return composition.rects.indices.map { index in
                Self.uncropped(
                    composition.rects[index],
                    composition.crops.indices.contains(index)
                        ? composition.crops[index] : .full,
                    pageWidth: pageWidth, pageHeight: pageHeight
                )
            }
        }
        let frames = assetIDs.compactMap(geometry)
        guard frames.count == assetIDs.count else {
            return assetIDs.map { _ in whole }
        }
        let placements = (playsFullPage ? PageShape.full : shape).photoPlacements(
            frames, pageWidth: pageWidth, pageHeight: pageHeight
        )
        return assetIDs.indices.map { index in
            placements.first { $0.index == index }
                .map { ($0.drawnWidth, $0.drawnHeight) } ?? whole
        }
    }

    private static func uncropped(
        _ rect: NormalizedRect, _ crop: NormalizedRect,
        pageWidth: Double, pageHeight: Double
    ) -> (width: Double, height: Double) {
        (
            rect.width * pageWidth / max(1e-6, crop.width),
            rect.height * pageHeight / max(1e-6, crop.height)
        )
    }
}
