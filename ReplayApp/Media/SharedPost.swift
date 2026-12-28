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
    let place: String?
    let date: String?

    /// This picture is wider for its height than most phones. Photographs that lie
    /// under the words there fill it by showing more at their sides, never less. When
    /// they cannot, or a face would be under the words, they end above them.
    func laidOut(from phone: PageSize) -> SharedPost {
        let glass = Self.glass, filled = fitted(glass.height, foot: glass.height)
        if page.bounds.maxY > phone.captionTop, filled.isWide, !filled.hidesAFace { return filled }
        let above = fitted(glass.roomBottom, foot: glass.roomBottom)
        return above.isWide ? above : fitted(glass.roomBottom - glass.strip, foot: glass.roomBottom)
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
