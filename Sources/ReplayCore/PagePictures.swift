import Foundation

/// One photograph of a page: the box it is drawn in, in points from the page's
/// top left corner, and the window of itself that is seen there.
public struct PagePicture: Hashable, Sendable {
    public let assetID: String
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    /// Normalised, origin top left. `.full` for a photograph drawn whole.
    public let crop: NormalizedRect
    /// How round it is, in points.
    public let corners: SlotCorners

    public init(
        assetID: String, x: Double, y: Double, width: Double, height: Double,
        crop: NormalizedRect = .full, corners: SlotCorners = .square
    ) {
        self.assetID = assetID
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.crop = crop
        self.corners = corners
    }

    /// The size of the whole photograph when its window fills the box.
    public var drawnWidth: Double { width / max(1e-6, crop.width) }
    public var drawnHeight: Double { height / max(1e-6, crop.height) }
}

public extension PlannedPage {
    /// Every photograph of this page, exactly where the feed draws it.
    ///
    /// Read off the same composition and the same `photoPlacements` the feed
    /// reads, so a shared page cannot be laid out by a second opinion. Empty
    /// when a photograph cannot be measured.
    func pictures(
        frames: [FrameGeometry], pageWidth: Double, pageHeight: Double
    ) -> [PagePicture] {
        guard pageWidth > 0, pageHeight > 0, !assetIDs.isEmpty,
              frames.count == assetIDs.count else { return [] }
        if let composition, composition.rects.count == assetIDs.count {
            return assetIDs.indices.map { index in
                let rect = composition.rects[index]
                return PagePicture(
                    assetID: assetIDs[index],
                    x: rect.x * pageWidth, y: rect.y * pageHeight,
                    width: rect.width * pageWidth,
                    height: rect.height * pageHeight,
                    crop: composition.crops.indices.contains(index)
                        ? composition.crops[index] : .full,
                    corners: composition.corners(at: index).scaled(by: pageWidth)
                )
            }
        }
        return shape.photoPlacements(
            frames, pageWidth: pageWidth, pageHeight: pageHeight
        ).map { placement in
            PagePicture(
                assetID: assetIDs[placement.index],
                x: placement.cellX
                    + (placement.cellWidth - placement.drawnWidth) / 2,
                y: placement.cellY
                    + (placement.cellHeight - placement.drawnHeight) / 2
                    + placement.photoOffsetY,
                width: placement.drawnWidth, height: placement.drawnHeight
            )
        }
    }
}

private extension SlotCorners {
    func scaled(by factor: Double) -> SlotCorners {
        SlotCorners(
            topLeading: topLeading * factor, topTrailing: topTrailing * factor,
            bottomLeading: bottomLeading * factor,
            bottomTrailing: bottomTrailing * factor
        )
    }
}
