import Foundation

/// One picture of a page: the box it is drawn in, in points from the page's
/// top left corner, and the window of itself that is seen there.
public struct PagePicture: Hashable, Sendable {
    public let assetID: String
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    /// A fraction of the picture, origin top left. `.full` when it is whole.
    public let crop: NormalizedRect
    /// A panorama stands this high where it may glide, and comes to rest in this window.
    public struct Tall: Hashable, Sendable { public let y, height: Double, crop: NormalizedRect }
    public var tall: Tall?
    public var standingTall: PagePicture {
        tall.map {
            PagePicture(assetID: assetID, x: x, y: $0.y, width: width, height: $0.height, crop: $0.crop)
        } ?? self
    }

    public init(
        assetID: String, x: Double, y: Double, width: Double, height: Double,
        crop: NormalizedRect = .full
    ) {
        self.assetID = assetID
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.crop = crop
    }

    /// The size of the whole picture when its window fills the box.
    public var drawnWidth: Double { width / max(1e-6, crop.width) }
    public var drawnHeight: Double { height / max(1e-6, crop.height) }

    /// The size its pixels are fetched at, in points: as large as it is drawn,
    /// but never more of them than the page itself has. Most of a cropped
    /// picture lies outside its box, and what it gives up by this is finer than
    /// the eye can see from where a phone is held.
    /// One that glides is seen from end to end: twelve million pixels at most.
    public func fetchedSize(on page: PageSize) -> (width: Double, height: Double) {
        if tall != nil {
            let whole = standingTall, area = whole.drawnWidth * whole.drawnHeight
            let scale = min(1, (12e6 / 9 / area).squareRoot())
            return (whole.drawnWidth * scale, whole.drawnHeight * scale)
        }
        let share = page.width * page.height / max(1e-6, drawnWidth * drawnHeight)
        let scale = min(1, share.squareRoot())
        return (drawnWidth * scale, drawnHeight * scale)
    }

    /// The pixels it takes to be sharp when it is drawn `zoom` times larger, on a glass
    /// with `scale` of them to the point: never more than the file has, nor than `most`.
    public func pixels(
        at zoom: Double, scale: Double, of file: (width: Int, height: Int), most: Double
    ) -> (width: Double, height: Double) {
        let width = Double(max(1, file.width)), height = Double(max(1, file.height))
        let share = min(1, drawnWidth * zoom * scale / width, (most / (width * height)).squareRoot())
        return (width * share, height * share)
    }
}

public extension PlannedPage {
    /// Every picture of this page. The feed draws these, a shared page is made
    /// of them and the pixels are fetched for them, so none of the three can
    /// have an opinion of its own.
    func pictures(on page: PageSize) -> [PagePicture] {
        assetIDs.indices.map { index in
            let rect = composition.strip?.rect ?? composition.rects[index]
            var picture = PagePicture(
                assetID: assetIDs[index],
                x: rect.x * page.width, y: rect.y * page.height,
                width: rect.width * page.width, height: rect.height * page.height,
                crop: composition.strip?.crop ?? composition.crops[index]
            )
            if composition.strip != nil {
                let high = composition.rects[index]
                picture.tall = .init(
                    y: high.y * page.height, height: high.height * page.height,
                    crop: composition.crops[index]
                )
            }
            return picture
        }
    }

    /// The clip that moves on this page. A page never holds two, because one
    /// thing moves at a time and only one is heard.
    func clip(isVideo: (String) -> Bool) -> String? { assetIDs.first(where: isVideo) }
}
