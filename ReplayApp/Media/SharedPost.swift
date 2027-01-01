import ReplayCore
import SwiftUI

/// A page of the feed as one picture to send: its ground, its photographs, its
/// words, and the sign and name of the app where the heart was. In points, three
/// pixels to each: 1080 by 1920 from every phone and at every text size.
struct SharedPost: Sendable, Equatable {
    static let glass = PageSize(width: 360, height: 640)
    static let scale = 3.0

    private(set) var page: SharedPage
    /// Its photographs as the page engine knows them: nothing new may cut or cover
    /// what matters in them.
    let frames: [String: TemplateFrame]
    let place: String?
    let date: String?
    /// Those of all pictures that are sent of this post, so that nothing jumps from one to the
    /// next. See `FeedPostCopy`.
    var places: [String] = []

    /// This picture is wider for its height than most phones. Photographs that lie
    /// under the words there fill it by showing more at their sides, never less. When
    /// they cannot, or a face would be under the words, or a head that is clear of them on
    /// the phone, they end above them. Several photographs that would be a narrow column
    /// there lose some of their height.
    func laidOut(from phone: PageSize) -> SharedPost {
        let glass = Self.glass, filled = fitted(glass.height, foot: glass.height)
        if page.bounds.maxY > phone.captionTop, filled.isWide,
           filled.underWords(Self.faces).isEmpty,
           filled.underWords(Self.heads).isSubset(of: underWords(Self.heads, on: phone)) { return filled }
        let above = fitted(glass.roomBottom, foot: glass.roomBottom)
        if above.isWide { return above }
        return lowered() ?? fitted(glass.roomBottom - glass.strip, foot: glass.roomBottom)
    }

    private var isWide: Bool { page.bounds.width > Self.glass.width - 0.5 }
    private var isUnderWords: Bool { page.bounds.maxY > Self.glass.captionTop }

    /// The heads that the words or the name stand on.
    private func underWords(
        _ heads: (TemplateFrame) -> [NormalizedRect], on glass: PageSize = glass
    ) -> Set<NormalizedRect> {
        Set(page.pictures.flatMap { picture in
            let crop = picture.crop
            return (frames[picture.assetID].map(heads) ?? []).filter { head in
                let top = max(crop.y, head.y), foot = min(crop.y + crop.height, head.y + head.height)
                return foot > top && head.x < crop.x + crop.width && head.x + head.width > crop.x
                    && picture.y + (top - crop.y) * picture.drawnHeight < glass.captionFoot
                    && picture.y + (foot - crop.y) * picture.drawnHeight > glass.captionTop
            }
        })
    }

    /// Every face from the brow to the chin. Those of the scan too: each look finds
    /// some that the other missed.
    private static func faces(of frame: TemplateFrame) -> [NormalizedRect] {
        ((frame.framing?.faces ?? []) + frame.faces).map { part($0, 0.2, 0.7) }
    }

    /// The upper seventh of everybody else too, and an animal but for its paws.
    private static func heads(of frame: TemplateFrame) -> [NormalizedRect] {
        faces(of: frame) + (frame.framing?.people ?? []).map { part($0, 0, 0.15) }
            + (frame.framing?.animals ?? []).map { part($0, 0, 0.87) }
    }

    private static func part(_ box: NormalizedRect, _ from: Double, _ share: Double) -> NormalizedRect {
        NormalizedRect(x: box.x, y: box.y + from * box.height, width: box.width, height: share * box.height)
    }

    private func fitted(_ most: Double, foot: Double) -> SharedPost {
        let glass = Self.glass, block = page.bounds
        let whole = block.height * glass.width / block.width
        // A hair too high is not worth a line of ground at the sides.
        let height = whole < most * 1.002 ? whole : most, scale = height / block.height
        let widest = 1 / (page.pictures.map(across).max() ?? 1)
        var wider = min(glass.width / (block.width * scale), widest)
        var crops = page.pictures.compactMap { window($0, wider: wider) }
        if crops.count < page.pictures.count { (wider, crops) = (1, page.pictures.map(\.crop)) }
        let left = (glass.width - block.width * scale * wider) / 2
        let top = min(glass.top(ofBlock: height), foot - height)
        var post = self
        post.page = SharedPage(pictures: zip(page.pictures, crops).map { picture, crop in
            PagePicture(
                assetID: picture.assetID, x: left + (picture.x - block.minX) * scale * wider,
                y: top + (picture.y - block.minY) * scale,
                width: picture.width * scale * wider, height: picture.height * scale, crop: crop
            )
        }, mount: page.mount)
        return post
    }

    /// What may be seen of a photograph, all but its paper, and how much of its width is.
    private func seen(_ picture: PagePicture) -> NormalizedRect { frames[picture.assetID]?.inside ?? .full }
    private func across(_ picture: PagePicture) -> Double { picture.crop.width / seen(picture).width }

    /// A wider window around the old one, with no edge through a head that was whole.
    private func window(_ picture: PagePicture, wider: Double) -> NormalizedRect? {
        let crop = picture.crop, seen = seen(picture), edge = seen.x + seen.width
        let width = min(seen.width, crop.width * wider)
        func cut(_ start: Double, _ end: Double) -> Int {
            (frames[picture.assetID].map(Self.faces) ?? []).count {
                // There is more head than its box says.
                let head = ($0.x - 0.35 * $0.width)...($0.x + 1.35 * $0.width)
                return start > seen.x + 0.001 && head.contains(start)
                    || end < edge - 0.001 && head.contains(end)
            }
        }
        let low = max(seen.x, crop.x + crop.width - width)
        let high = max(low, min(crop.x, edge - width))
        return [min(high, max(low, crop.x - (width - crop.width) / 2)), low, high]
            .first { cut($0, $0 + width) <= cut(crop.x, crop.x + crop.width) }
            .map { NormalizedRect(x: $0, y: crop.y, width: width, height: crop.height) }
    }

    /// The most of its height that a photograph gives up for the full width.
    static let mostLost = 0.28
    /// How much of what pulls the eye stays in each, at best and at least: of two
    /// ways to be as wide, the one that takes less of it.
    private static let pulls = [0.9, 0.85, 0.8, 0.75, 0.7, 0.65, 0.6]
    private static let losses = (0...28).map { mostLost * Double($0) / 28 }

    /// As wide as the glass and as high, each photograph a little lower than on the
    /// phone. When something that matters would be cut or a head be under the words:
    /// above the words, as wide as it can be there. Nil for one photograph alone, whose
    /// shape is the picture, and for a page that is not made of rows.
    private func lowered() -> SharedPost? {
        guard page.pictures.count > 1, let rows else { return nil }
        let glass = Self.glass, block = page.bounds
        let whole = block.height * glass.width / block.width
        let sides = fitted(whole * (page.pictures.map(across).max() ?? 1), foot: whole)
        let tall = sides.isWide ? sides : fitted(whole, foot: whole)
        // Of each row and each loss the best that can stay.
        let pulls = rows.map { row in
            Self.losses.map { lost in
                row.map { tall.windows($0, 1 - lost).map(\.pull).max() ?? 0 }.min() ?? 0
            }
        }
        let alike = 1 - glass.height / tall.page.bounds.height
        for pull in Self.pulls {
            // The last row lies under the words: when it stands badly there with as much
            // of it as of the others, more or less of it may do.
            let own = Self.losses.filter { $0 <= Self.spare(pulls[rows.count - 1], pull) }
            for last in [nil] + own.sorted(by: { abs($0 - alike) < abs($1 - alike) }) {
                if let post = tall.cut(rows, pulls, pull, to: glass.height, foot: glass.height, last: last),
                   post.isWide, post.underWords(Self.heads).isEmpty { return post }
            }
        }
        for pull in Self.pulls {
            if let above = tall.cut(rows, pulls, pull, to: glass.roomBottom, foot: glass.roomBottom),
               above.isWide { return above }
        }
        let height = glass.roomBottom - glass.strip
        return tall.cut(rows, pulls, Self.pulls.last ?? 1, to: height, foot: glass.roomBottom)
    }

    /// The photographs of each row, from the top.
    private var rows: [[Int]]? {
        let all = page.pictures
        let rows = Dictionary(grouping: all.indices) { index in
            all.map(\.y).first { abs($0 - all[index].y) < 0.5 } ?? 0
        }.sorted { $0.key < $1.key }.map(\.value)
        let isRows = rows.allSatisfy { row in
            row.allSatisfy { abs(all[$0].height - all[row[0]].height) < 0.5 }
        } && zip(rows, rows.dropFirst()).allSatisfy {
            all[$0[0]].y + all[$0[0]].height < all[$1[0]].y + 0.5
        }
        return isRows ? rows : nil
    }

    /// This height, taken alike from every row that can give as much and still keep
    /// `pull`. When all they can give is too little, the page is smaller. `last`
    /// settles the last row.
    private func cut(
        _ rows: [[Int]], _ pulls: [[Double]], _ pull: Double,
        to height: Double, foot: Double, last: Double? = nil
    ) -> SharedPost? {
        let all = page.pictures, heights = rows.map { all[$0[0]].height }
        let line = (page.bounds.height - heights.reduce(0, +)) / Double(max(1, rows.count - 1))
        var most = pulls.map { Self.spare($0, pull) }
        func kept(_ row: Int, _ level: Double) -> Double {
            if let last, row == rows.count - 1 { return 1 - last }
            return 1 - min(most[row], level)
        }
        func total(_ level: Double) -> Double {
            rows.indices.reduce(-line) { $0 + heights[$1] * kept($1, level) + line }
        }
        attempt: while true {
            let scale = min(1, height / total(1))
            guard total(0) * scale > height - 0.01 else { return nil }
            var low = 0.0, high = 1.0
            for _ in 0..<40 {
                let level = (low + high) / 2
                if total(level) * scale > height { low = level } else { high = level }
            }
            var pictures = all, top = foot - height
            for (row, indices) in rows.enumerated() {
                let kept = kept(row, high)
                for index in indices {
                    guard let lower = lower(index, kept, pull, scale: scale, top: top) else {
                        // An edge may be in the way of this much and not of less.
                        if last != nil, row == rows.count - 1 { return nil }
                        most[row] = Self.spare(pulls[row], pull, below: 1 - kept - 1e-9)
                        continue attempt
                    }
                    pictures[index] = lower
                }
                top += (heights[row] * kept + line) * scale
            }
            var post = self
            post.page = SharedPage(pictures: pictures, mount: page.mount)
            return post
        }
    }

    /// How much of its height a row can lose and still keep this much of the pull.
    private static func spare(_ pulls: [Double], _ pull: Double, below limit: Double = 1) -> Double {
        losses.indices.last { losses[$0] < limit && pulls[$0] >= pull }.map { losses[$0] } ?? 0
    }

    private func windows(_ index: Int, _ kept: Double) -> [CropWindow.Solved] {
        let picture = page.pictures[index]
        let frame = frames[picture.assetID] ?? TemplateFrame(aspect: 1)
        return CropWindow.lower(frame, in: picture.crop, to: kept)
    }

    /// Through the best window that has no head under the words, or else the best.
    private func lower(
        _ index: Int, _ kept: Double, _ pull: Double, scale: Double, top: Double
    ) -> PagePicture? {
        let picture = page.pictures[index], middle = Self.glass.width / 2
        let places = windows(index, kept).filter { $0.pull >= pull }.map { window in
            PagePicture(
                assetID: picture.assetID, x: middle + (picture.x - middle) * scale, y: top,
                width: picture.width * scale, height: picture.height * kept * scale, crop: window.rect
            )
        }
        return places.first { place in
            var post = self
            post.page = SharedPage(pictures: [place], mount: page.mount)
            return post.underWords(Self.heads).isEmpty
        } ?? places.first
    }

    /// Drawn with the feed's own views. The shade is the whole one, which keeps white
    /// type readable on any photograph: nobody has measured what lies under the name.
    @MainActor func draw(_ images: [CGImage]) -> CGImage? {
        let glass = Self.glass, size = CGSize(width: glass.width, height: glass.height)
        let renderer = ImageRenderer(content: ZStack(alignment: .topLeading) {
            PageGround(color: page.mount)
            ForEach(Array(zip(page.pictures, images)), id: \.0.assetID) { picture, image in
                let pixels = CGSize(width: image.width, height: image.height)
                PlacedPicture(
                    place: PicturePlace(picture: picture, page: size, pixels: pixels, scale: Self.scale),
                    page: size, shade: PageShade(top: 0, bottom: isUnderWords ? 1 : 0, reach: 100),
                    captionLift: glass.line - ReplayStyle.footCentre
                ) { Image(decorative: image, scale: 1).resizable().interpolation(.high) }
            }
            HStack(alignment: .lastTextBaseline, spacing: 14) {
                FeedPostCopy(place: place, date: date, isOnAPicture: isUnderWords, places: places)
                HStack(spacing: 4) {
                    IconOutline().frame(width: 10, height: 40 / 3)
                    Text(Wordmark.name).font(ReplayStyle.small.weight(.heavy)).fixedSize()
                }
                .foregroundStyle(ReplayStyle.ink)
                // One shadow under both, or that of the name would lie on the sign.
                .compositingGroup()
                .shadow(color: .black.opacity(isUnderWords ? 0.35 : 0), radius: 6, y: 1)
            }
            .alignmentGuide(.bottom) { @Sendable in
                CaptionPlace.top(ofWords: $0.height, isLarge: false, on: Self.glass)
            }
            .padding(.horizontal, ReplayStyle.margin)
            .frame(width: size.width, height: size.height, alignment: .bottom)
        }.environment(\.captionPlace, place).dynamicTypeSize(.large))
        (renderer.scale, renderer.isOpaque) = (Self.scale, true)
        return renderer.cgImage
    }
}
