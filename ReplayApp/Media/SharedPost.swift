import ReplayCore
import SwiftUI

/// A page of the feed as one picture to send: its ground, its photographs, its
/// words, and the name of the app where the heart was. In points, three pixels to
/// each: 1080 by 1920 from every phone and at every text size.
struct SharedPost: Sendable, Equatable {
    static let glass = PageSize(width: 360, height: 640)
    static let scale = 3.0

    private(set) var page: SharedPage
    /// The faces in its photographs, which nothing new may cut or cover.
    let faces: [String: [NormalizedRect]]
    /// What no edge may take from its photographs' height; see `heads(of:)`.
    var heads: [String: [NormalizedRect]] = [:]
    let place: String?
    let date: String?

    /// This picture is wider for its height than most phones. Photographs that lie
    /// under the words there fill it by showing more at their sides, never less. When
    /// they cannot, or a face would be under the words, they end above them. Several
    /// photographs that would be a narrow column there lose some of their height.
    func laidOut(from phone: PageSize) -> SharedPost {
        let glass = Self.glass, filled = fitted(glass.height, foot: glass.height)
        if page.bounds.maxY > phone.captionTop, filled.isWide, !filled.hidesAFace { return filled }
        let above = fitted(glass.roomBottom, foot: glass.roomBottom)
        if above.isWide { return above }
        return lowered() ?? fitted(glass.roomBottom - glass.strip, foot: glass.roomBottom)
    }

    private var isWide: Bool { page.bounds.width > Self.glass.width - 0.5 }
    private var isUnderWords: Bool { page.bounds.maxY > Self.glass.captionTop }
    /// Whether the words or the name stand on a face, from the brow to the chin.
    private var hidesAFace: Bool {
        page.pictures.contains { picture in
            faces[picture.assetID, default: []].contains { face in
                let brow = picture.y + (face.y + 0.2 * face.height - picture.crop.y)
                    * picture.drawnHeight
                return brow < Self.glass.captionFoot
                    && brow + 0.7 * face.height * picture.drawnHeight > Self.glass.captionTop
                    && face.x < picture.crop.x + picture.crop.width
                    && face.x + face.width > picture.crop.x
            }
        }
    }

    private func fitted(_ most: Double, foot: Double) -> SharedPost {
        let glass = Self.glass, block = page.bounds
        let whole = block.height * glass.width / block.width
        // A hair too high is not worth a line of ground at the sides.
        let height = whole < most * 1.002 ? whole : most, scale = height / block.height
        let widest = 1 / (page.pictures.map(\.crop.width).max() ?? 1)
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

    /// A wider window around the old one, with no edge through a head that was whole.
    private func window(_ picture: PagePicture, wider: Double) -> NormalizedRect? {
        let crop = picture.crop, width = min(1, crop.width * wider)
        func cut(_ start: Double, _ end: Double) -> Int {
            faces[picture.assetID, default: []].count {
                // There is more head than its box says.
                let head = ($0.x - 0.35 * $0.width)...($0.x + 1.35 * $0.width)
                return start > 0.001 && head.contains(start) || end < 0.999 && head.contains(end)
            }
        }
        let low = max(0, crop.x + crop.width - width), high = max(low, min(crop.x, 1 - width))
        return [min(high, max(low, crop.x - (width - crop.width) / 2)), low, high]
            .first { cut($0, $0 + width) <= cut(crop.x, crop.x + crop.width) }
            .map { NormalizedRect(x: $0, y: crop.y, width: width, height: crop.height) }
    }

    /// The most of its height that a photograph gives up for the full width.
    static let mostLost = 0.28

    /// Every head with its hair, somebody's seen from behind too, and an animal but
    /// for its paws. A person's head is about the upper seventh of them.
    static func heads(of frame: TemplateFrame) -> [NormalizedRect] {
        func part(_ box: NormalizedRect, above: Double, _ share: Double) -> NormalizedRect {
            let height = above + share * box.height
            return NormalizedRect(x: box.x, y: box.y - above, width: box.width, height: height)
        }
        return (frame.framing?.faces ?? frame.faces).map {
            part($0, above: 0.35 * $0.width * frame.aspect, 1)
        } + (frame.framing?.people ?? []).map { part($0, above: 0.03 * $0.height, 0.15) }
            + (frame.framing?.animals ?? []).map { part($0, above: 0, 0.87) }
    }

    /// As wide as the glass and as high, each photograph a little lower than on the
    /// phone. When a head would be cut or a face be under the words: above the words,
    /// as wide as it can be there. Nil for one photograph alone, whose shape is the
    /// picture, and for a page that is not made of rows.
    private func lowered() -> SharedPost? {
        guard page.pictures.count > 1, let rows else { return nil }
        let glass = Self.glass, block = page.bounds
        let whole = block.height * glass.width / block.width
        let sides = fitted(whole * (page.pictures.map(\.crop.width).max() ?? 1), foot: whole)
        let tall = sides.isWide ? sides : fitted(whole, foot: whole)
        // The last row lies under the words: when it stands badly there with as much of
        // it as of the others, more or less of it may do.
        let most = tall.spare(rows[rows.count - 1]), alike = 1 - glass.height / tall.page.bounds.height
        let others = (0...20).map { most * Double($0) / 20 }
        for last in [nil] + others.sorted(by: { abs($0 - alike) < abs($1 - alike) }) {
            if let post = tall.cut(rows, to: glass.height, foot: glass.height, last: last),
               post.isWide, !post.hidesAFace { return post }
        }
        let above = tall.cut(rows, to: glass.roomBottom, foot: glass.roomBottom)
        return above?.isWide == true ? above
            : tall.cut(rows, to: glass.roomBottom - glass.strip, foot: glass.roomBottom)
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

    /// This height, taken alike from every row that can give as much. When all they
    /// can give is too little, the page is smaller. `last` settles the last row.
    private func cut(
        _ rows: [[Int]], to height: Double, foot: Double, last: Double? = nil
    ) -> SharedPost? {
        let all = page.pictures, most = rows.map(spare)
        let heights = rows.map { all[$0[0]].height }
        let line = (page.bounds.height - heights.reduce(0, +)) / Double(max(1, rows.count - 1))
        func kept(_ row: Int, _ level: Double) -> Double {
            if let last, row == rows.count - 1 { return 1 - last }
            return 1 - min(most[row], level)
        }
        func total(_ level: Double) -> Double {
            rows.indices.reduce(-line) { $0 + heights[$1] * kept($1, level) + line }
        }
        let scale = min(1, height / total(1))
        guard total(0) * scale > height - 0.01 else { return nil }
        var low = 0.0, high = 1.0
        for _ in 0..<40 {
            let level = (low + high) / 2
            if total(level) * scale > height { low = level } else { high = level }
        }
        var pictures = all, top = foot - height
        for (row, indices) in rows.enumerated() {
            for index in indices {
                pictures[index] = lower(all[index], kept(row, high), scale: scale, top: top)
            }
            top += (heights[row] * kept(row, high) + line) * scale
        }
        var post = self
        post.page = SharedPage(pictures: pictures, mount: page.mount)
        return post
    }

    /// How much of its height a row can lose.
    private func spare(_ row: [Int]) -> Double {
        row.map { index in
            let picture = page.pictures[index], held = held(in: picture)
            let needed = (held.upperBound - held.lowerBound) / picture.crop.height
            return max(0, min(Self.mostLost, 1 - needed))
        }.min() ?? 0
    }

    /// From the top to the foot of all heads that its page shows. No head: its middle.
    private func held(in picture: PagePicture) -> ClosedRange<Double> {
        let crop = picture.crop, end = crop.y + crop.height
        let seen = heads[picture.assetID, default: []].filter {
            $0.x < crop.x + crop.width && $0.x + $0.width > crop.x
                && $0.y < end && $0.y + $0.height > crop.y
        }
        guard let top = seen.map(\.y).min(), let foot = seen.map({ $0.y + $0.height }).max()
        else { return (crop.y + crop.height / 2)...(crop.y + crop.height / 2) }
        return max(crop.y, top)...min(end, foot)
    }

    /// Through the window nearest to the middle of the old one that has all heads in
    /// it and no face under the words.
    private func lower(
        _ picture: PagePicture, _ kept: Double, scale: Double, top: Double
    ) -> PagePicture {
        let crop = picture.crop, height = crop.height * kept, held = held(in: picture)
        let low = max(crop.y, held.upperBound - height)
        let high = max(low, min(crop.y + crop.height - height, held.lowerBound))
        let middle = min(high, max(low, crop.y + (crop.height - height) / 2))
        let starts = (0...20).map { low + (high - low) * Double($0) / 20 }
            .sorted { abs($0 - middle) < abs($1 - middle) }
        let windows = ([middle] + starts).map { start in
            PagePicture(
                assetID: picture.assetID,
                x: Self.glass.width / 2 + (picture.x - Self.glass.width / 2) * scale, y: top,
                width: picture.width * scale, height: picture.height * kept * scale,
                crop: NormalizedRect(x: crop.x, y: start, width: crop.width, height: height)
            )
        }
        return windows.first { window in
            var post = self
            post.page = SharedPage(pictures: [window], mount: page.mount)
            return !post.hidesAFace
        } ?? windows[0]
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
                FeedPostCopy(place: place, date: date, isOnAPicture: isUnderWords)
                Text(Wordmark.name).font(ReplayStyle.small.weight(.heavy))
                    .foregroundStyle(ReplayStyle.ink).fixedSize()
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
