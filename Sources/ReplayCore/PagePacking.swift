import Foundation

// Page packing: how the frames of a post are divided into pages.
//
// The fill of a page (the share a photograph covers) is a pure function of the
// frames' aspects and the shape, so the shapes are chosen from that
// arithmetic: full-width rows (`band`, `stack`) and the collage (`tiles`).
// The rules apply per page, so one frame that cannot be tiled does not force
// the rest of its post onto a page each.
//
//   * Packing never crops a photograph; every shape here is aspect-fit.
//     Template slots and the lone-clip window are decided after packing.
//   * A frame with motion in it gets a page to itself. `PlaybackController`
//     plays one clip per page, so a tiled clip would be a frozen poster.
//     Saving swipes does not justify that.
//   * A shape declares what it can hold honestly; a frame outside that may not
//     sit in one.
//
// A portrait photograph on a tiled page is drawn half as wide as it would be
// alone: fill measures ink on the page, not the size of the picture. A
// landscape photograph in a full-width row is drawn at the size it would have
// alone, so those rows cost it nothing.

// A lone wide clip.
//
// A landscape clip aspect-fit on a tall page is a narrow strip. A photograph
// is left that way because somebody framed it. Nobody framed a moving picture
// in the same sense, so a clip that covers less than a 3:4 frame would (the
// commonest camera shape, 0.614 of the reference page) is drawn through the
// shallowest window that reaches that, and only when `TemplateCropSolver` can
// place the window without cutting a face.
//
// The rule does not touch:
//   * photographs;
//   * portrait clips, which already cover more (the trigger is fill, not
//     orientation);
//   * panoramas, whose shape is the picture;
//   * playback: the window is a box on the page and a source crop, so the
//     poster and the player land on the same pixels.
//
// Behind `pack.wideClipSolo`.


/// Which class of frame a page cell can hold without lying about it.
public enum FrameOrientation: String, Codable, Sendable {
    case portrait
    case landscape
    /// Square frames belong to neither class and only ever get a whole page.
    case square

    public init(width: Int, height: Int) {
        if height > width { self = .portrait } else if width > height {
            self = .landscape
        } else {
            self = .square
        }
    }
}

/// A frame as the packer sees it: its shape, whether it moves, and, when the
/// caller can say, which moment it belongs to.
public struct FrameGeometry: Codable, Hashable, Sendable {
    /// width / height of the file, before any fitting.
    public var aspect: Double
    public var isVideo: Bool
    /// Which moment this frame belongs to. `nil` means the caller could not
    /// say. The packer prefers plans that keep a moment on one page, so that a
    /// swipe shows something new.
    public var momentKey: String?
    /// Which continuous take this frame is of. Frames sharing a key are
    /// near-identical repeats and a page may hold at most one of them; `nil`
    /// means no opinion.
    ///
    /// `momentKey` groups by the clock to pull a moment onto one page. This
    /// asks whether two frames on one page are two pictures at all, which only
    /// the pixels can tell. `FrameGeometryBuilder` sets it for clips only: two
    /// posters of one take are one picture drawn twice, while two similar
    /// photographs were both taken on purpose and can be compared.
    public var repeatKey: String?
    // Forbidding two copies of one picture on a page does not help: the pair
    // moves to consecutive pages. Copies are removed instead, by
    // `AssetCopies.dispositions`.

    public init(
        aspect: Double,
        isVideo: Bool,
        momentKey: String? = nil,
        repeatKey: String? = nil
    ) {
        self.aspect = aspect
        self.isVideo = isVideo
        self.momentKey = momentKey
        self.repeatKey = repeatKey
    }

    public init(
        width: Int,
        height: Int,
        isVideo: Bool,
        momentKey: String? = nil,
        repeatKey: String? = nil
    ) {
        self.init(
            aspect: Double(max(1, width)) / Double(max(1, height)),
            isVideo: isVideo,
            momentKey: momentKey,
            repeatKey: repeatKey
        )
    }

    public var orientation: FrameOrientation {
        if aspect < 1 { return .portrait }
        if aspect > 1 { return .landscape }
        return .square
    }
}

/// One cell of a page, in fractions of the page.
public struct PageCell: Hashable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// The cell's own aspect on a page of the given aspect.
    public func aspect(pageAspect: Double) -> Double {
        (width / max(.leastNonzeroMagnitude, height)) * pageAspect
    }
}

/// The shape of one page: the vocabulary the packer chooses from and the
/// renderer draws. `PostLayout` is the shape of the post.
///
/// Full-width frames stacked are the standard; a collage is the exception.
public enum PageShape: String, Codable, CaseIterable, Sendable {
    /// One frame, the whole page's width, at its own aspect. The held look,
    /// and the only shape a clip, a square frame or an unmeasurable frame may
    /// ever wear.
    case full
    /// The collage: two portrait frames side by side, or four in a 2x2. It is
    /// drawn through the template library, which fills every cell by its crop
    /// and refuses the page when the cells would not come out equal.
    case tiles
    /// A retired 2x3 field, too cramped for a phone screen. The case stays
    /// because it is persisted and an old index must still decode. Its
    /// capacity is empty, so nothing plans one.
    case grid
    /// Three frames stacked, each the page's full width at its own aspect,
    /// with one seam between them.
    case stack
    /// Two frames, each the page's full width at its own aspect.
    case band
    /// Three portraits: one across the page, two side by side below it.
    case lead

    /// The reference page, 440x956 points, which is also `ReplayFeedRender`'s
    /// default. Shape choice depends on page aspect only through the fill
    /// comparison, which a phone-sized change of aspect does not flip.
    public static let referencePageAspect: Double = 440.0 / 956.0

    /// How far a page's aspect may differ from the reference before the
    /// compositions solved there are re-fitted to it. Phones of nearly the
    /// same proportions count as the same page; a much squarer one (an SE)
    /// would otherwise stretch every composed page.
    public static let pageAspectEpsilon: Double = 1e-4

    /// Frames this shape holds. `grid` is retired and holds none.
    public var capacity: [Int] {
        switch self {
        case .full: return [1]
        // Larger first: a quad and a pair can cost the same, and the planner
        // keeps the fuller page.
        case .tiles, .grid: return []
        case .stack, .lead: return [3]
        case .band: return [2]
        }
    }

    /// The orientation class this shape may hold; `nil` means any. The
    /// full-width shapes name none: what decides is whether the frames stack
    /// inside the page at full width (`stacksWithinThePage`).
    public var admits: FrameOrientation? {
        switch self {
        case .full, .stack, .band: return nil
        case .tiles, .grid, .lead: return .portrait
        }
    }

    /// Whether this shape's rows are the page's full width, which makes it the
    /// standard and not a collage.
    public var isFullWidth: Bool {
        switch self {
        case .full, .band, .stack: return true
        case .tiles, .grid, .lead: return false
        }
    }

    /// The cells this shape divides the page into, top row first.
    public func cells(count: Int) -> [PageCell] {
        switch self {
        case .full:
            return [PageCell(x: 0, y: 0, width: 1, height: 1)]
        case .grid:
            return PageShape.uniform(columns: 2, rows: 3)
        case .stack:
            return PageShape.uniform(columns: 1, rows: 3)
        case .band:
            return PageShape.uniform(columns: 1, rows: 2)
        case .lead:
            return [
                PageCell(x: 0, y: 0, width: 1, height: 2.0 / 3),
                PageCell(x: 0, y: 2.0 / 3, width: 0.5, height: 1.0 / 3),
                PageCell(x: 0.5, y: 2.0 / 3, width: 0.5, height: 1.0 / 3),
            ]
        case .tiles:
            // Two to a row; a lone trailing tile spans its row, because a page
            // that ends in half a screen of black reads as a bug.
            let n = max(1, count)
            let rows = (n + 1) / 2
            let rowHeight = 1.0 / Double(rows)
            var out: [PageCell] = []
            for row in 0..<rows {
                let inRow = min(2, n - row * 2)
                let cellWidth = 1.0 / Double(inRow)
                for column in 0..<inRow {
                    out.append(PageCell(
                        x: Double(column) * cellWidth,
                        y: Double(row) * rowHeight,
                        width: cellWidth,
                        height: rowHeight
                    ))
                }
            }
            return out
        }
    }

    private static func uniform(columns: Int, rows: Int) -> [PageCell] {
        var out: [PageCell] = []
        for row in 0..<rows {
            for column in 0..<columns {
                out.append(PageCell(
                    x: Double(column) / Double(columns),
                    y: Double(row) / Double(rows),
                    width: 1.0 / Double(columns),
                    height: 1.0 / Double(rows)
                ))
            }
        }
        return out
    }

    /// Whether these frames may honestly wear this shape.
    ///
    /// The count has to match the capacity, and nothing that moves may share a
    /// page. A full-width shape then only asks that the frames stack inside the
    /// page. A collage asks that every frame is of its declared class, that the
    /// cells are of that class too (a portrait photograph in a landscape cell
    /// floats in blurred bands), and that the template library can compose
    /// these aspects.
    public func admits(
        _ frames: [FrameGeometry],
        pageAspect: Double = PageShape.referencePageAspect
    ) -> Bool {
        guard !frames.isEmpty else { return false }
        if self == .full { return frames.count == 1 }
        guard capacity.contains(frames.count) else { return false }
        guard !frames.contains(where: \.isVideo) else { return false }
        if isFullWidth {
            return PageShape.stacksWithinThePage(frames, pageAspect: pageAspect)
        }
        if self == .lead { return frames.allSatisfy { $0.aspect < 0.95 } }
        guard let admits else { return true }
        guard frames.allSatisfy({ $0.orientation == admits }) else { return false }
        guard cells(count: frames.count).allSatisfy({ cell in
            switch admits {
            case .portrait: return cell.aspect(pageAspect: pageAspect) < 1
            case .landscape: return cell.width > 0.999
            case .square: return false
            }
        }) else { return false }
        // Ask the library, where the arithmetic lives, so the packer never
        // plans a collage page the composer would refuse.
        return PageTemplateLibrary.collageComposes(
            aspects: frames.map(\.aspect)
        )
    }

    /// Whether these frames stack inside the page, each drawn at the page's full
    /// width and its own aspect with one seam between them, none below the
    /// minimum cell height. Orientation alone does not answer this: a portrait
    /// and a wide clip fit, three 4:3 frames do not.
    static func stacksWithinThePage(
        _ frames: [FrameGeometry],
        pageAspect: Double = PageShape.referencePageAspect
    ) -> Bool {
        guard !frames.isEmpty else { return false }
        let pageWidth = PageMetrics.width
        let pageHeight = pageWidth / max(1e-9, pageAspect)
        var total = PageComposer.hairline * Double(frames.count - 1)
        for frame in frames {
            let height = pageWidth / max(1e-9, frame.aspect)
            // A panorama's shape is the picture, so it is exempt from the
            // height floor.
            if frame.aspect < PageMetrics.panorama,
               height < PageMetrics.minimumCellHeight - 1e-6 { return false }
            total += height
        }
        // Rows a sliver too tall give that sliver up.
        return total <= pageHeight / (1 - CropWindow.sliver)
    }

    /// The share of the page the photographs cover. Asked of
    /// `photoPlacements`, the one function that says where a photograph goes,
    /// because the rows are as tall as their pictures and not as their cells.
    public func fill(
        _ frames: [FrameGeometry],
        pageAspect: Double = PageShape.referencePageAspect
    ) -> Double {
        let pageWidth = PageMetrics.width
        let pageHeight = pageWidth / max(1e-9, pageAspect)
        if self == .lead, frames.count == 3 {
            let pair = pageWidth / (frames[1].aspect + frames[2].aspect)
            return min(1, (pageWidth / frames[0].aspect + pair) / pageHeight)
        }
        let placements = photoPlacements(
            frames, pageWidth: pageWidth, pageHeight: pageHeight
        )
        guard !placements.isEmpty else { return 0 }
        let ink = placements.reduce(0) { $0 + $1.drawnWidth * $1.drawnHeight }
        return ink / max(1e-9, pageWidth * pageHeight)
    }
}

/// Where one photograph is drawn on a page: the cell it belongs to, which never
/// moves, and how far the photograph itself has to move inside it.
public struct PagePhotoPlacement: Hashable, Sendable {
    /// This cell's index on the page: into `cells(count:)` and into the page's
    /// frames, which are the same order.
    public let index: Int
    /// Which row of the page the cell sits in, top row 0.
    public let row: Int
    /// The cell's box in points, origin at the page's top left: an equal share
    /// of the page, and what `photoOffsetY` is measured in.
    public let cellX: Double
    public let cellY: Double
    public let cellWidth: Double
    public let cellHeight: Double
    /// The photograph at the size aspect-fit draws it inside that box. Never a
    /// crop and never a resize.
    public let drawnWidth: Double
    public let drawnHeight: Double
    /// How far down the photograph moves from the middle of its cell, in
    /// points. Negative is up.
    public let photoOffsetY: Double

    public init(
        index: Int,
        row: Int,
        cellX: Double,
        cellY: Double,
        cellWidth: Double,
        cellHeight: Double,
        drawnWidth: Double,
        drawnHeight: Double,
        photoOffsetY: Double
    ) {
        self.index = index
        self.row = row
        self.cellX = cellX
        self.cellY = cellY
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        self.drawnWidth = drawnWidth
        self.drawnHeight = drawnHeight
        self.photoOffsetY = photoOffsetY
    }
}

public extension PageShape {
    // A placement is not the same as a cell. A cell that centres its
    // photograph leaves half of its slack above and half below, and between
    // two rows those halves add up to a full-width empty strip across the
    // middle of the screen. So the cells stay where they are and the
    // photographs move inside them: the rows sit shoulder to shoulder and the
    // slack collects at the top and bottom of the page. Nothing is cropped or
    // resized.

    /// The gap between cells, in points: the same seam a composed page uses,
    /// so the whole feed is spaced one way, on the phone and in the renderer.
    static var cellGutter: Double { PageMetrics.seam }

    /// Where every photograph of one page is drawn, and how far it moves.
    ///
    /// Pure, and shared by the phone and the off-device renderer so that they
    /// cannot disagree. Cells are divided as a `VStack`/`HStack` divides them,
    /// in equal shares of what the gutters leave. Frames beyond the shape's
    /// cells are ignored.
    func photoPlacements(
        _ frames: [FrameGeometry],
        pageWidth: Double,
        pageHeight: Double,
        gutter: Double = PageShape.cellGutter
    ) -> [PagePhotoPlacement] {
        guard !frames.isEmpty, pageWidth > 0, pageHeight > 0 else { return [] }
        guard frames.count > 1 else {
            // One photograph is a block of one row: centred on the stage, the
            // area the caption leaves, not on the whole page.
            let drawn = PageShape.fitted(frames[0].aspect, pageWidth, pageHeight)
            let centred = (pageHeight - drawn.height) / 2
            let staged = PageMetrics.blockTop(
                blockHeight: drawn.height, pageHeight: pageHeight
            )
            return [PagePhotoPlacement(
                index: 0, row: 0,
                cellX: 0, cellY: 0, cellWidth: pageWidth, cellHeight: pageHeight,
                drawnWidth: drawn.width, drawnHeight: drawn.height,
                photoOffsetY: staged - centred
            )]
        }

        // Rows are read off the shape's own cells, which are in reading order, so
        // a change of `y` starts a row.
        let cells = cells(count: frames.count)
        var rows: [[Int]] = []
        var currentY = 0.0
        for index in cells.indices where index < frames.count {
            if rows.isEmpty || abs(cells[index].y - currentY) > 1e-9 {
                rows.append([])
                currentY = cells[index].y
            }
            rows[rows.count - 1].append(index)
        }
        guard !rows.isEmpty else { return [] }

        let rowCount = rows.count
        let rowHeight = max(
            0, (pageHeight - gutter * Double(rowCount - 1)) / Double(rowCount)
        )
        struct Box {
            let index: Int
            let row: Int
            let x: Double
            let y: Double
            let width: Double
            let height: Double
            let drawnWidth: Double
            let drawnHeight: Double
        }
        var boxes: [Box] = []
        // How tall the tallest photograph of each row is drawn. A row is as
        // tall as its own picture, not as tall as its cell.
        var rowPhotoHeights: [Double] = []
        // A row of one photograph takes the page's full width at its own
        // aspect. Fitting it into an equal share of the page would shrink it
        // and leave empty strips down both sides. A row of several is a
        // collage row and keeps equal cells.
        let fullWidthRows = rows.allSatisfy { $0.count == 1 }
        for (row, indices) in rows.enumerated() {
            let columns = indices.count
            let cellWidth = max(
                0, (pageWidth - gutter * Double(columns - 1)) / Double(columns)
            )
            let cellY = Double(row) * (rowHeight + gutter)
            var tallest = 0.0
            for (column, index) in indices.enumerated() {
                let drawn = fullWidthRows
                    ? (width: pageWidth,
                       height: pageWidth
                           / max(.leastNonzeroMagnitude, frames[index].aspect))
                    : PageShape.fitted(
                        frames[index].aspect, cellWidth, rowHeight
                    )
                tallest = max(tallest, drawn.height)
                boxes.append(Box(
                    index: index, row: row,
                    x: Double(column) * (cellWidth + gutter), y: cellY,
                    width: cellWidth, height: rowHeight,
                    drawnWidth: drawn.width, drawnHeight: drawn.height
                ))
            }
            rowPhotoHeights.append(tallest)
        }
        // A block taller than the page (a very tall frame, or a stack the
        // packer never planned) shrinks by one factor.
        let natural = rowPhotoHeights.reduce(0, +)
            + gutter * Double(rowCount - 1)
        if natural > pageHeight + 1e-6, natural > 0 {
            let scale = pageHeight / natural
            rowPhotoHeights = rowPhotoHeights.map { $0 * scale }
            boxes = boxes.map {
                Box(index: $0.index, row: $0.row, x: $0.x, y: $0.y,
                    width: $0.width, height: $0.height,
                    drawnWidth: $0.drawnWidth * scale,
                    drawnHeight: $0.drawnHeight * scale)
            }
        }

        // The rows' photographs sit shoulder to shoulder and the block is
        // centred on the stage, as a composed page's block is, so that
        // composed and uncomposed pages look like one design.
        let block = rowPhotoHeights.reduce(0, +) + gutter * Double(rowCount - 1)
        var top = PageMetrics.blockTop(
            blockHeight: block, pageHeight: pageHeight
        )
        var rowTops: [Double] = []
        for height in rowPhotoHeights {
            rowTops.append(top)
            top += height + gutter
        }

        return boxes.map { box in
            let wanted = rowTops[box.row]
                + (rowPhotoHeights[box.row] - box.drawnHeight) / 2
            let centred = box.y + (box.height - box.drawnHeight) / 2
            return PagePhotoPlacement(
                index: box.index, row: box.row,
                cellX: box.x, cellY: box.y,
                cellWidth: box.width, cellHeight: box.height,
                drawnWidth: box.drawnWidth, drawnHeight: box.drawnHeight,
                photoOffsetY: wanted - centred
            )
        }
    }

    /// Aspect-fit: the largest box of the frame's own proportions that fits
    /// inside the given one.
    internal static func fitted(
        _ aspect: Double,
        _ width: Double,
        _ height: Double
    ) -> (width: Double, height: Double) {
        let aspect = max(.leastNonzeroMagnitude, aspect)
        let scale = min(width / aspect, height)
        return (aspect * scale, scale)
    }
}

/// Where a lone clip is drawn when it is cropped to cover more of the page.
/// `nil` is the ordinary aspect-fit page.
public struct SoloClipWindow: Codable, Hashable, Sendable {
    /// The box on the page the clip is drawn in, as a fraction of the page,
    /// origin top-left. Full width, since narrowing it would shrink the
    /// picture.
    public let rect: NormalizedRect
    /// The window of the clip drawn there, origin top-left. Full height and
    /// centred horizontally; see `SoloClipPage`.
    public let crop: NormalizedRect
    /// The share of the page the moving picture covers.
    public let fill: Double

    public init(rect: NormalizedRect, crop: NormalizedRect, fill: Double) {
        self.rect = rect
        self.crop = crop
        self.fill = fill
    }
}

/// The window for a clip alone on a page, when fitting it would give a strip.
///
/// Pure, and outside `PagePacker`: it changes how one frame is drawn, never
/// which frames share a page, so it cannot move ranking.
public enum SoloClipPage {
    /// The commonest camera shape, 3:4. A page that covers less than such a
    /// frame would is short of picture. Written as a shape so that a page of
    /// another aspect asks the same question.
    public static let rollSoloShape: Double = 0.75

    /// The fill below which a page is short of picture.
    public static func fillFloor(
        pageAspect: Double = PageShape.referencePageAspect
    ) -> Double {
        pageAspect / rollSoloShape
    }

    /// The window a lone clip is drawn through, or `nil` for the aspect-fit
    /// page: for a photograph, a clip that already covers enough, a panorama,
    /// and a clip whose faces the window cannot hold.
    ///
    /// `isVideo` is a parameter and not a field of `TemplateFrame` because the
    /// template solver draws a clip's poster like any photograph.
    public static func window(
        frame: TemplateFrame,
        isVideo: Bool,
        pageAspect: Double = PageShape.referencePageAspect
    ) -> SoloClipWindow? {
        // This is pure arithmetic. The view draws the window on a sublayer:
        // resizing its backing layer during layout would loop forever
        // (`ClipWindowLayoutTests`).
        guard isVideo else { return nil }
        // A panorama's shape is the picture, so it is never cropped.
        guard frame.aspect < PageMetrics.panorama else { return nil }
        let floor = fillFloor(pageAspect: pageAspect)
        // The trigger is the fill, not the orientation.
        let fit = min(1, pageAspect / frame.aspect)
        guard fit < floor - 1e-9, floor <= 1 + 1e-9 else { return nil }
        // The shallowest window that reaches the floor. The crop solver
        // refuses a window that would cut a face, and the clip then keeps the
        // fitted page.
        guard let solved = TemplateCropSolver.window(
            frame: frame, slotAspect: rollSoloShape, minimumKeep: 0
        ) else { return nil }
        // Full page width, centred on the stage like every other block.
        let height = min(1, floor)
        // The stage is measured in points (the scrims around it are), so ask in
        // points and divide by this page's height.
        let pageHeight = PageMetrics.width / max(1e-9, pageAspect)
        let top = PageMetrics.blockTop(
            blockHeight: height * pageHeight, pageHeight: pageHeight
        ) / pageHeight
        return SoloClipWindow(
            rect: NormalizedRect(x: 0, y: top, width: 1, height: height),
            crop: solved.rect,
            fill: height
        )
    }
}

/// The pages of one post, each with its shape and its fill.
public struct PlannedPage: Hashable, Sendable {
    public let shape: PageShape
    public let assetIDs: [String]
    /// Index of this page's first frame in the post's frame list. A running
    /// total, never `pageIndex * framesPerPage`, since pages differ in size.
    public let firstFrameIndex: Int
    public let fill: Double
    /// The template this page is drawn as. Filled by `FeedPagePlanner`; `nil`
    /// from `PagePacker.plan` and for any page no template can hold.
    public var composition: PageComposition?
    /// The window a lone clip is drawn through. Filled by `FeedPagePlanner`,
    /// which has the crop hints the packer lacks; `nil` elsewhere.
    public var soloWindow: SoloClipWindow?
    /// The one flat colour behind this page's photographs. Filled by
    /// `FeedPagePlanner` from the photographs' own means, for every page alike.
    public var mount: PlateColor = .neutral
    /// How much of the shades behind the words this page needs. Filled by
    /// `FeedPagePlanner`.
    public var shade: PageShade = .full

    public init(
        shape: PageShape,
        assetIDs: [String],
        firstFrameIndex: Int,
        fill: Double,
        composition: PageComposition? = nil,
        soloWindow: SoloClipWindow? = nil
    ) {
        self.shape = shape
        self.assetIDs = assetIDs
        self.firstFrameIndex = firstFrameIndex
        self.fill = fill
        self.composition = composition
        self.soloWindow = soloWindow
    }
}

/// Gives every page of a feed its template, in feed order.
///
/// Which frames a post holds is untouched; this decides how a page is
/// arranged, and may split a page that nothing composes.
public enum FeedPagePlanner {
    /// One entry per post, in the order they were given.
    public static func plan(
        posts: [PostSpec],
        assetsByID: [String: AssetRecord],
        templateFrame: (String) -> TemplateFrame?,
        pageAspect: Double = PageShape.referencePageAspect,
        vector: (String) -> [Double]? = { _ in nil }
    ) -> [[PlannedPage]] {
        var composer = FeedPageComposer()
        return plan(
            posts: posts, assetsByID: assetsByID,
            templateFrame: templateFrame, pageAspect: pageAspect,
            composer: &composer, vector: vector
        )
    }

    /// The same, with the composer handed in, for a caller that plans the feed a
    /// post at a time.
    public static func plan(
        posts: [PostSpec],
        assetsByID: [String: AssetRecord],
        templateFrame: (String) -> TemplateFrame?,
        pageAspect: Double = PageShape.referencePageAspect,
        composer: inout FeedPageComposer,
        vector: (String) -> [Double]? = { _ in nil }
    ) -> [[PlannedPage]] {
        posts.map { post in
            composer.beginPost()
            let geometry = FrameGeometryBuilder.geometry(
                assetIDs: post.orderedAssetIDs, assetsByID: assetsByID,
                vector: vector
            )
            let frames = post.orderedAssetIDs.map(templateFrame)
            let pages = post.pagePlan(
                geometry: geometry, pageAspect: pageAspect,
                composes: { range, shape in
                    let known = frames[range].compactMap { $0 }
                    return known.count < range.count || PageComposer.compose(
                        known, shape: shape, pageAspect: pageAspect
                    ) != nil
                }
            )
            var led = false
            return pages.map { page in
                var page = page
                let frames = page.assetIDs.compactMap(templateFrame)
                page.mount = .derived(from: frames.compactMap(\.meanLinearRGB))
                // Two such pages in a row are each other's mirror.
                let mirrored = page.shape == .lead && led
                led = page.shape == .lead && !led
                guard frames.count == page.assetIDs.count,
                      let composition = PageComposer.compose(
                          frames, shape: page.shape, pageAspect: pageAspect, mirrored: mirrored
                      ) else { return page }
                page.composition = composition
                page.shade = .needed(by: composition, frames: frames, pageAspect: pageAspect)
                return page
            }
        }
    }
}

/// What a post is drawn as, asked once and answered everywhere.
///
/// It packs with moment keys and take keys at the page aspect of the device,
/// then composes, so the pages it reports are the pages the reader swipes.
///
/// Whether a page composes does not depend on what the feed showed before, so
/// page membership is the same in and out of feed order.
///
/// `templateFrame` may answer `nil` (no crop hints, or a frame that cannot be
/// measured); the page is then the packed one, and composing only ever splits.
public final class PageLaw: @unchecked Sendable {
    /// The proportions of the page this feed will be drawn on. The reference
    /// page unless a device says otherwise.
    public let pageAspect: Double
    private let assetsByID: [String: AssetRecord]
    private let vector: (String) -> [Double]?
    private let templateFrame: (String) -> TemplateFrame?

    /// What a plan is cached under: post id, frame order and layout. All three,
    /// because `repickCovers` reorders frames and the form pass asks about
    /// other layouts.
    private struct Key: Hashable {
        let id: String
        let order: [String]
        let layout: PostLayout
        let opensLarge: Bool
    }
    private var cache: [Key: [PlannedPage]] = [:]
    private let lock = NSLock()

    public init(
        assetsByID: [String: AssetRecord],
        pageAspect: Double = PageShape.referencePageAspect,
        vector: @escaping (String) -> [Double]? = { _ in nil },
        templateFrame: @escaping (String) -> TemplateFrame? = { _ in nil }
    ) {
        self.assetsByID = assetsByID
        self.pageAspect = pageAspect
        self.vector = vector
        self.templateFrame = templateFrame
    }

    /// The pages of this post, in order, as the reader swipes them.
    public func pages(of spec: PostSpec) -> [PlannedPage] {
        let key = Key(
            id: spec.id, order: spec.orderedAssetIDs, layout: spec.drawnLayout,
            opensLarge: spec.opensLarge ?? false
        )
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        var composer = FeedPageComposer()
        composer.beginPost()
        let planned = FeedPagePlanner.plan(
            posts: [spec],
            assetsByID: assetsByID,
            templateFrame: templateFrame,
            pageAspect: pageAspect,
            composer: &composer,
            vector: vector
        ).first ?? []
        lock.lock()
        cache[key] = planned
        lock.unlock()
        return planned
    }

    /// The frames the reader arrives on: the whole first page, not only the
    /// first asset.
    public func arrivingPage(of spec: PostSpec) -> [String] {
        pages(of: spec).first?.assetIDs ?? Array(spec.orderedAssetIDs.prefix(1))
    }

    /// How much of that page its pictures cover, as it is drawn.
    public func arrivingFill(of spec: PostSpec) -> Double {
        guard let page = pages(of: spec).first else { return 1 }
        return page.composition?.fill ?? page.soloWindow?.fill ?? page.fill
    }

    /// How many pages the reader swipes through, splits included.
    public func pageCount(of spec: PostSpec) -> Int {
        max(1, pages(of: spec).count)
    }

    /// The same for a layout this post is not drawn in yet, planned the same
    /// way so the two can be compared.
    public func pageCount(of spec: PostSpec, drawnAs layout: PostLayout) -> Int {
        var hypothetical = spec
        hypothetical.layout = layout
        return pageCount(of: hypothetical)
    }

    /// The shape of the first page holding more than one frame, by its cell
    /// count, or `solo` when every page holds one. Read off the plan, not from
    /// a list of shapes.
    public func shapeKey(of spec: PostSpec) -> String {
        for page in pages(of: spec) where page.assetIDs.count > 1 {
            return "t\(page.assetIDs.count)"
        }
        return "solo"
    }
}

/// Decides the shape of every page of a post.
///
/// It chooses the shapes that cover the most page per swipe, subject to the
/// hard rules: a swipe costs one, `fillWeight` prices empty page, and a dynamic
/// program over the frames picks the cheapest plan. Frame order is never
/// changed: it is chronological and its first frame is the cover.
public enum PagePacker {
    /// The price of a page of empty mount against a swipe. Values from 1 to 8
    /// give the same plan on a measured feed; it has to be positive and finite.
    public static let fillWeight = 3.0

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

    /// Which packing rules are live. The defaults read the ablation switches;
    /// the fields exist because `RuleSwitches` is parsed once per process and a
    /// test cannot re-parse it.
    struct PackRules {
        /// A page never shows one picture twice. Defaulted so that tests of
        /// other rules run the shipped packer.
        var oneTakePerPage: Bool = true
        /// A post with more pages behind it opens on a full-width page, so the
        /// best frame is not shown at a quarter of its size. A one-page post
        /// may still be a collage, unless the feed opens on it
        /// (`PostSpec.opensLarge`).
        var opensOnAPicture: Bool = true

        static var live: PackRules {
            PackRules(
                oneTakePerPage: !RuleSwitches.isDisabled("pack.oneTakePerPage"),
                opensOnAPicture: !RuleSwitches.isDisabled("pack.opensOnAPicture")
            )
        }
    }

    /// The pages of a post, in order.
    ///
    /// `geometry` may return `nil` for an asset id; an unmeasurable frame is
    /// never tiled and gets a whole page. That keeps this safe for a post the
    /// ranker grew after generation measured it, and for a caller without an
    /// asset store.
    ///
    /// With `layout.pagePacking` disabled the result is `PostLayout.pages`,
    /// which is the control for comparisons.
    /// against.
    public static func plan(
        assetIDs: [String],
        layout: PostLayout,
        archetype: PostArchetype,
        geometry: (String) -> FrameGeometry?,
        pageAspect: Double = PageShape.referencePageAspect,
        opensLarge: Bool = false,
        composes: (Range<Int>, PageShape) -> Bool = { _, _ in true }
    ) -> [PlannedPage] {
        plan(
            assetIDs: assetIDs, layout: layout, archetype: archetype,
            geometry: geometry, pageAspect: pageAspect, rules: .live,
            opensLarge: opensLarge, composes: composes
        )
    }

    static func plan(
        assetIDs: [String],
        layout: PostLayout,
        archetype: PostArchetype,
        geometry: (String) -> FrameGeometry?,
        pageAspect: Double = PageShape.referencePageAspect,
        rules: PackRules,
        opensLarge: Bool = false,
        composes: (Range<Int>, PageShape) -> Bool = { _, _ in true }
    ) -> [PlannedPage] {
        guard !assetIDs.isEmpty else { return [] }
        let frames = assetIDs.map(geometry)

        func page(_ shape: PageShape, _ range: Range<Int>) -> PlannedPage {
            let ids = Array(assetIDs[range])
            let known = range.compactMap { frames[$0] }
            return PlannedPage(
                shape: shape,
                assetIDs: ids,
                firstFrameIndex: range.lowerBound,
                // Frames that cannot all be measured report no fill; it is
                // never the basis of a choice.
                fill: known.count == ids.count
                    ? shape.fill(known, pageAspect: pageAspect) : 0
            )
        }

        // Layouts the packer may not reshape: a hero draws one frame, and
        // `thenAndNow` puts then and now on separate pages so they can be
        // compared.
        let packable = !RuleSwitches.isDisabled("layout.pagePacking")
            && layout != .single
            && archetype != .thenAndNow
        if !packable {
            var out: [PlannedPage] = []
            var start = 0
            for group in layout.pages(assetIDs) {
                let range = start..<(start + group.count)
                start += group.count
                // A persisted post may carry a mosaic chosen before its media
                // types were known; a group with a clip in it is still unpacked
                // into single pages.
                if group.count > 1,
                   range.contains(where: { frames[$0]?.isVideo == true }) {
                    for index in range { out.append(page(.full, index..<(index + 1))) }
                    continue
                }
                out.append(page(group.count > 1 ? .tiles : .full, range))
            }
            return out
        }

        // By default the dynamic program packs from the first frame. With
        // `layout.packedOpener` disabled, the first frame is held on a page of
        // its own, which costs more swipes.
        let start = RuleSwitches.isDisabled("layout.packedOpener") ? 1 : 0
        let opener: [PlannedPage] = start == 1 ? [page(.full, 0..<1)] : []
        if start == 1, assetIDs.count == 1 { return opener }

        let menu = PageShape.allCases
        let n = assetIDs.count
        // Moments are runs over the frame order, so each extent is read once.
        let momentAware = !RuleSwitches.isDisabled("layout.momentPacking")
        let moments: [String?] = frames.map { momentAware ? $0?.momentKey : nil }
        // For each index, the first and last index of its moment run.
        var runStart = [Int](repeating: 0, count: max(1, n))
        var runEnd = [Int](repeating: 0, count: max(1, n))
        if n > 0 {
            var index = 0
            while index < n {
                var last = index
                if let key = moments[index] {
                    while last + 1 < n, moments[last + 1] == key { last += 1 }
                }
                for inner in index...last {
                    runStart[inner] = index
                    runEnd[inner] = last
                }
                index = last + 1
            }
        }
        /// A page pays for every moment run that continues past one of its
        /// edges, and earns a small credit for every run it holds entire.
        func momentCost(_ range: Range<Int>) -> Double {
            guard range.count > 0 else { return 0 }
            var cost = 0.0
            var index = range.lowerBound
            while index < range.upperBound {
                let key = moments[index]
                let end = runEnd[index]
                let start = runStart[index]
                if key != nil {
                    let whole = start >= range.lowerBound
                        && end < range.upperBound
                    if whole {
                        cost -= wholeMomentBonus
                    } else {
                        cost += momentSplitCost
                    }
                }
                index = max(index + 1, min(end, range.upperBound - 1) + 1)
            }
            return cost
        }
        /// Whether two frames in this range share a repeat key. A key covers a
        /// whole chain of near-identical frames, so the ends of a drifting take
        /// still count as one. Always false for callers without embeddings.
        func repeatsWithin(_ range: Range<Int>) -> Bool {
            guard range.count > 1 else { return false }
            var seen = Set<String>()
            for index in range {
                guard let key = frames[index]?.repeatKey else { continue }
                if !seen.insert(key).inserted { return true }
            }
            return false
        }
        /// The dynamic program over the frame order.
        func packed() -> [PlannedPage] {
            // best[i] = (cost of packing frames i..<n, the shape that starts it)
            var best = [(cost: Double, shape: PageShape, size: Int)](
                repeating: (0, .full, 1), count: n + 1
            )
            best[n] = (0, .full, 0)
            for i in stride(from: n - 1, through: start, by: -1) {
                var bestCost = Double.infinity
                var bestShape = PageShape.full
                var bestSize = 1
                for shape in menu {
                    for size in shape.capacity where i + size <= n {
                        let window = frames[i..<(i + size)]
                        guard window.allSatisfy({ $0 != nil }) else { continue }
                        let measured = window.map { $0! }
                        guard shape.admits(
                            measured, pageAspect: pageAspect
                        ) else { continue }
                        if size > 1, !composes(i..<(i + size), shape) { continue }
                        // A page never shows one picture twice.
                        if rules.oneTakePerPage, size > 1,
                           repeatsWithin(i..<(i + size)) { continue }
                        // The first page of a longer post is full width.
                        if rules.opensOnAPicture, i == 0, !shape.isFullWidth {
                            continue
                        }
                        let moment = momentCost(i..<(i + size))
                        let fill = shape.fill(measured, pageAspect: pageAspect)
                        let cost = 1.0 + fillWeight * (1.0 - fill)
                            + moment + best[i + size].cost
                        // Ties go to the fuller page. The shapes are walked in
                        // declaration order, so `full` would otherwise win them.
                        if cost < bestCost - 1e-9
                            || (cost < bestCost + 1e-9 && size > bestSize) {
                            bestCost = cost
                            bestShape = shape
                            bestSize = size
                        }
                    }
                }
                if bestCost == .infinity {
                    // Nothing fits (an unmeasurable frame, or a clip): one page.
                    bestCost = 1.0 + fillWeight + best[i + 1].cost
                    bestShape = .full
                    bestSize = 1
                }
                best[i] = (bestCost, bestShape, bestSize)
            }

            var out = opener
            var i = start
            while i < n {
                let step = best[i]
                out.append(page(step.shape, i..<(i + step.size)))
                i += step.size
            }
            return out
        }

        return packed()
    }
}

/// Builds the geometry the packer wants from an asset store, with moment and
/// repeat keys, in one place so that every caller (app, diagnostics, renderer,
/// ranker) agrees. A caller with no asset store gets `nil` keys.
public enum FrameGeometryBuilder {

    /// Frames within this many seconds of the previous one, on the same day,
    /// are one moment for packing. Generous, because the question is only
    /// whether the next swipe would show something new.
    public static let momentWindow: TimeInterval = 120

    /// Moment keys over a post's frames, in the post's order: chronological
    /// runs, broken by a gap over `momentWindow` or a change of day.
    public static func momentKeys(
        assetIDs: [String],
        assetsByID: [String: AssetRecord],
        window: TimeInterval = momentWindow
    ) -> [String: String] {
        var keys: [String: String] = [:]
        var current = 0
        var previous: Date?
        for id in assetIDs {
            guard let asset = assetsByID[id] else {
                previous = nil
                continue
            }
            if let previous, asset.creationDate.timeIntervalSince(previous) > window
                || asset.creationDate < previous {
                current += 1
            }
            keys[id] = "m\(current)"
            previous = asset.creationDate
        }
        return keys
    }

    /// Which clips are the same take, as keys over one post's frames.
    ///
    /// Two clips match when they are within `momentWindow` of each other and
    /// within `sameMomentPageDistance` of each other in embedding space; the
    /// relation is closed transitively. On a measured feed there is a wide gap
    /// in clip-pair distances just above that bar. Clips only; see
    /// `FrameGeometry.repeatKey`.
    public static func repeatKeys(
        assetIDs: [String],
        assetsByID: [String: AssetRecord],
        vector: (String) -> [Double]?,
        window: TimeInterval = momentWindow,
        distance: Double = TuningConfiguration.default.sameMomentPageDistance
    ) -> [String: String] {
        // Only frames the caller can both date and compare carry an opinion.
        var clips: [(id: String, time: Date, vector: [Double])] = []
        for id in assetIDs {
            guard let asset = assetsByID[id], asset.mediaType == .video,
                  let point = vector(id), !point.isEmpty else { continue }
            clips.append((id, asset.creationDate, point))
        }
        guard clips.count > 1, distance > 0 else { return [:] }
        let barSquared = distance * distance
        var parent = Array(clips.indices)
        func find(_ index: Int) -> Int {
            var root = index
            while parent[root] != root { root = parent[root] }
            var walk = index
            while parent[walk] != root {
                let next = parent[walk]
                parent[walk] = root
                walk = next
            }
            return root
        }
        for i in 0..<(clips.count - 1) {
            for j in (i + 1)..<clips.count {
                guard abs(clips[i].time.timeIntervalSince(clips[j].time)) <= window
                else { continue }
                let a = clips[i].vector, b = clips[j].vector
                guard a.count == b.count else { continue }
                var total = 0.0
                for channel in 0..<a.count {
                    let delta = a[channel] - b[channel]
                    total += delta * delta
                    if total > barSquared { break }
                }
                guard total <= barSquared else { continue }
                let rootA = find(i), rootB = find(j)
                if rootA != rootB { parent[rootA] = rootB }
            }
        }
        // Only a frame that shares its take gets a key.
        var members: [Int: [Int]] = [:]
        for index in clips.indices { members[find(index), default: []].append(index) }
        var keys: [String: String] = [:]
        for (root, group) in members where group.count > 1 {
            for index in group { keys[clips[index].id] = "t\(root)" }
        }
        return keys
    }

    /// The geometry closure `PagePacker.plan` wants, for one post.
    ///
    /// `vector` answers with the frame's image embedding when the caller has
    /// one: the device's 768-d print, never the 64-d fallback, which would need
    /// a different bar. Without it there are no repeat keys. Every caller that
    /// decides what is drawn should pass it, so that they all plan the same
    /// pages.
    public static func geometry(
        assetIDs: [String],
        assetsByID: [String: AssetRecord],
        vector: (String) -> [Double]? = { _ in nil }
    ) -> (String) -> FrameGeometry? {
        let moments = momentKeys(assetIDs: assetIDs, assetsByID: assetsByID)
        let repeats = repeatKeys(
            assetIDs: assetIDs, assetsByID: assetsByID, vector: vector
        )
        return { id in
            guard let asset = assetsByID[id] else { return nil }
            return FrameGeometry(
                width: asset.pixelWidth,
                height: asset.pixelHeight,
                isVideo: asset.mediaType == .video,
                momentKey: moments[id],
                repeatKey: repeats[id]
            )
        }
    }
}

public extension PostSpec {
    /// The pages this post is drawn as.
    ///
    /// Geometry comes from the caller's asset store and is not carried on the
    /// spec: a parallel array on a value the ranker reorders and merges would
    /// drift, and `PostSpec` stays unchanged in persistence.
    func pagePlan(
        geometry: (String) -> FrameGeometry?,
        pageAspect: Double = PageShape.referencePageAspect,
        composes: (Range<Int>, PageShape) -> Bool = { _, _ in true }
    ) -> [PlannedPage] {
        PagePacker.plan(
            assetIDs: orderedAssetIDs,
            layout: drawnLayout,
            archetype: archetype,
            geometry: geometry,
            pageAspect: pageAspect,
            opensLarge: opensLarge ?? false,
            composes: composes
        )
    }
}
