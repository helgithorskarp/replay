import Foundation

/// One picture of a page: the box it stands in, in points from the page's top
/// left corner, and the window of itself that is seen there.
public struct PagePicture: Hashable, Sendable {
    public let assetID: String
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    /// Normalised, origin top left. `.full` for a picture drawn whole.
    public let crop: NormalizedRect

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
    public func fetchedSize(
        pageWidth: Double, pageHeight: Double
    ) -> (width: Double, height: Double) {
        let share = pageWidth * pageHeight / max(1e-6, drawnWidth * drawnHeight)
        let scale = min(1, share.squareRoot())
        return (drawnWidth * scale, drawnHeight * scale)
    }
}

public extension PlannedPage {
    /// Every picture of this page. The feed draws these, a shared page is made
    /// of them and the pixels are fetched for them, so none of the three can
    /// have an opinion of its own.
    ///
    /// A page that nothing could compose gives its picture the whole page.
    func pictures(pageWidth: Double, pageHeight: Double) -> [PagePicture] {
        assetIDs.enumerated().map { index, assetID in
            let rect = composition.flatMap {
                $0.rects.indices.contains(index) ? $0.rects[index] : nil
            } ?? .full
            let crop = composition.flatMap {
                $0.crops.indices.contains(index) ? $0.crops[index] : nil
            } ?? .full
            return PagePicture(
                assetID: assetID,
                x: rect.x * pageWidth, y: rect.y * pageHeight,
                width: rect.width * pageWidth, height: rect.height * pageHeight,
                crop: crop
            )
        }
    }

    /// The clip that moves on this page. A page never holds two, because one
    /// thing moves at a time and only one is heard.
    func clip(isVideo: (String) -> Bool) -> String? { assetIDs.first(where: isVideo) }
}
