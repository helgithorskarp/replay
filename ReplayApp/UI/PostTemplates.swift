import AVKit
import Photos
import ReplayCore
import SwiftUI

extension PostLayout {
    /// `PostLayout` lives in ReplayCore, so the ranker, which spreads shapes across an
    /// occasion's tellings, and the feed, which draws them, agree on what a shape is.
    ///
    /// Every page shape uses the same horizontal paging `ScrollView` as a carousel,
    /// with one to six frames on a page. The vertical feed is a UIKit paging scroll
    /// view and its pan arbitration must not meet a second gesture recogniser, so no
    /// layout here may add one.
    ///
    /// The shape is the one the ranker chose for this post, not one derived here.
    /// `drawnLayout` falls back to the natural shape when a post can no longer wear it.
    static func of(_ post: PostSpec) -> PostLayout {
        post.drawnLayout
    }

    /// Pages this post will occupy, for the segment bar. The plan is per page, so the
    /// count needs the frames' dimensions, which the asset store holds.
    @MainActor
    static func pageCount(_ post: PostSpec, model: AppModel) -> Int {
        pages(post, model: model).count
    }

    /// The pages the reader swipes, in the shapes the packer chose. `PagePacker` is
    /// pure and lives in ReplayCore, so the phone and the off-device renderer agree
    /// on what a page is.
    ///
    /// Main-actor because the asset store is; the packer takes it as a closure. The
    /// template each page wears comes from a ledger that crosses posts, so the model
    /// owns the plan and the view only reads it.
    @MainActor
    static func pages(_ post: PostSpec, model: AppModel) -> [PlannedPage] {
        model.plannedPages(for: post)
    }
}

/// Displays a story without turning a group of still photos into a timed video.
/// Multi-image stories are deliberately user-controlled horizontal carousels.
struct PostTemplate: View {
    @Environment(AppModel.self) private var model
    let post: PostSpec
    @Binding var selectedIndex: Int
    let isActive: Bool
    // Scroll position is keyed by asset id, never by index: an index-keyed
    // `.id(_:)` gave frame N the same SwiftUI identity in every post, so a
    // recycled page inherited another post's frame state (stale images,
    // wrong resting position). Asset ids are unique across posts.
    @State private var scrolledAssetID: String?

    /// The pages the reader swipes. `selectedIndex` indexes this, not the frame list,
    /// and the segment bar and prefetcher must agree. Each page keeps the id of its
    /// first frame, so the scroll position stays a `String?` keyed by asset.
    ///
    /// `firstFrameIndex` is the packer's running total, never
    /// `pageIndex * framesPerPage`: page sizes are balanced and not all equal.
    private var pages: [PostFramePage] {
        PostLayout.pages(post, model: model).compactMap { page in
            guard let first = page.assetIDs.first else { return nil }
            return PostFramePage(
                id: first,
                assetIDs: page.assetIDs,
                firstFrameIndex: page.firstFrameIndex,
                shape: page.shape,
                composition: page.composition,
                soloWindow: page.soloWindow,
                mount: page.mount,
                playsFullPage: page.playsFullPage
            )
        }
    }

    private var visibleAssetIDs: [String] { pages.flatMap(\.assetIDs) }

    /// The videos this post draws as frozen posters: those the page plan put in a cell
    /// of a multi-cell page. Playback works from the post's frame order, and only this
    /// view knows which cell a frame landed in.
    private var posterOnlyVideoIDs: Set<String> {
        var out: Set<String> = []
        for page in pages where !page.playsFullPage {
            for id in page.assetIDs
            where model.assetRecord(for: id)?.mediaType == .video {
                out.insert(id)
            }
        }
        return out
    }

    /// Declared independently of `isActive`: the feed promotes a post's opening clip
    /// when the post becomes visible, possibly before this view has drawn a page.
    private func publishPosterOnlyVideos() {
        model.playback.setPosterOnlyVideos(posterOnlyVideoIDs, forPost: post.id)
    }

    var body: some View {
        ZStack {
            Color.black

            if pages.count > 1 {
                // A lazy paging ScrollView, matching the vertical feed.
                // `TabView(.page)` builds and retains every page of a long story,
                // which stutters and flashes on the first swipes.
                // Pages are sized from measured geometry, not
                // `containerRelativeFrame`: inside the feed's UIKit cell the nearest
                // container reports a fraction of the screen.
                GeometryReader { geometry in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(pages) { page in
                                PostPageContent(
                                    page: page,
                                    label: { frameLabel(at: $0) }
                                )
                                .frame(
                                    width: geometry.size.width,
                                    height: geometry.size.height
                                )
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $scrolledAssetID)
                }
                .onAppear { scrolledAssetID = assetID(at: selectedIndex) }
                .onChange(of: scrolledAssetID) { _, newValue in
                    guard let newValue,
                          let index = pages.firstIndex(where: { $0.id == newValue }),
                          index != selectedIndex
                    else { return }
                    selectedIndex = index
                }
                .onChange(of: selectedIndex) { _, newValue in
                    let target = assetID(at: newValue)
                    guard scrolledAssetID != target else { return }
                    scrolledAssetID = target
                }
                // No gestures here: UIKit's pan arbitration decides whether a drag
                // belongs to this carousel or to the feed. Adding a DragGesture, even
                // a simultaneous one, breaks it after its first recognition.
            } else if let page = pages.first {
                PostPageContent(
                    page: page,
                    label: { frameLabel(at: $0) }
                )
            }
        }
        .onAppear {
            publishPosterOnlyVideos()
            restoreCarouselPage()
            normalizeSelection()
            prepareVisibleMedia()
        }
        .onChange(of: selectedIndex) { _, newValue in
            // The one place a carousel move is observed, so the one place it
            // can be remembered past the cell that holds it.
            model.recordCarouselPage(newValue, for: post.id)
            prepareVisibleMedia()
        }
        // Keyed on the pages, not on the asset ids: a plan rebuild can hand the
        // same frames back in a different shape — the mid-pass feed packs
        // everything `full` until the frames are measured — and it is the shape
        // that decides which clips are posters.
        .onChange(of: pages) { oldPages, newPages in
            publishPosterOnlyVideos()
            // A re-pack can change how many pages there are, and nothing else
            // normalizes the selection then.
            guard oldPages.count != newPages.count else { return }
            normalizeSelection()
        }
        .onChange(of: visibleAssetIDs) { oldIDs, newIDs in
            // A regrouping of the same photographs must not send the reader back
            // to page one; `normalizeSelection` handles a stale index. Reset
            // only when frames arrive or leave, and never while the reader is
            // past the first page of the active post.
            let framesChanged = Set(oldIDs) != Set(newIDs)
            guard framesChanged, !(isActive && selectedIndex > 0) else {
                normalizeSelection()
                prepareVisibleMedia()
                return
            }
            selectedIndex = 0
            scrolledAssetID = newIDs.first
            prepareVisibleMedia()
        }
        .onChange(of: isActive) { _, active in
            guard active else { return }
            publishPosterOnlyVideos()
            normalizeSelection()
            prepareVisibleMedia()
        }
    }

    private func assetID(at index: Int) -> String? {
        let pages = pages
        return pages.indices.contains(index) ? pages[index].id : pages.first?.id
    }

    /// Puts the reader back on the page they were on when this post was last
    /// drawn. See `AppModel.carouselPages` for why the view cannot do this by
    /// itself. A remembered page that no longer exists is simply not restored —
    /// `normalizeSelection` runs immediately after and owns the clamping.
    private func restoreCarouselPage() {
        let remembered = model.carouselPage(for: post.id)
        guard remembered != selectedIndex,
              pages.indices.contains(remembered)
        else { return }
        selectedIndex = remembered
    }

    private func normalizeSelection() {
        if !pages.indices.contains(selectedIndex) {
            selectedIndex = 0
        }
        let target = assetID(at: selectedIndex)
        if scrolledAssetID != target {
            scrolledAssetID = target
        }
    }

    private func prepareVisibleMedia() {
        guard isActive, pages.indices.contains(selectedIndex) else { return }
        model.keepReady(postID: post.id, page: selectedIndex)
    }

    private func frameLabel(at index: Int) -> String? {
        guard post.archetype == .thenAndNow else { return nil }
        return index == 0 ? "Then" : "Now"
    }
}

/// One swipeable page of a post, the frames on it and the shape they wear.
struct PostFramePage: Identifiable, Hashable {
    /// The id of the page's first frame. Asset ids are unique across posts, so
    /// a recycled page cannot inherit another post's scroll state.
    let id: String
    let assetIDs: [String]
    /// Index of this page's first frame in the post, for the media prefetcher.
    /// A running total — pages are not all the same size.
    let firstFrameIndex: Int
    /// Chosen by `PagePacker`, per page, from the frames' dimensions.
    let shape: PageShape
    /// The template this page is drawn as, and the rectangles that follow from it.
    /// `nil` for a solo page and for a page no template can hold.
    let composition: PageComposition?
    /// The window a lone clip is drawn through, solved by `SoloClipPage` in
    /// ReplayCore. `nil` on photograph pages and on clips not worth cropping. The
    /// clip still plays: the picture is moved and scaled, not frozen.
    let soloWindow: SoloClipWindow?
    /// The colour behind this page's photographs.
    let mount: PlateColor
    /// Read straight off `PlannedPage.playsFullPage` rather than re-derived, so
    /// the branch that draws a clip and the gate that lets one play cannot
    /// disagree about which pages those are.
    let playsFullPage: Bool
}

/// Draws one page in the shape the packer chose for it.
///
/// Every shape but `full` is a grid of cells with one aspect-fit photograph each.
/// Video is off inside a cell: `PlaybackController` keeps two `AVPlayer`s and
/// plays one. With `pack.videoSharesBand` the packer puts wide clips in bands and
/// stacks, and the play glyph tells a frozen clip from a photograph. A cell must
/// never hold a player: `allowVideo: false` is one half of that, the gate in
/// `PostTemplate` and `PlaybackController` the other.
private struct PostPageContent: View {
    @Environment(AppModel.self) private var model
    let page: PostFramePage
    let label: (Int) -> String?

    /// The marker on a cell whose frame is a video, in both multi-cell branches.
    @ViewBuilder
    private func playBadge(forAssetID assetID: String) -> some View {
        if model.assetRecord(for: assetID)?.mediaType == .video {
            Image(systemName: "play.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .padding(5)
                .background(.black.opacity(0.42), in: Circle())
                .padding(7)
                .accessibilityHidden(true)
        }
    }

    /// Where a lone photograph is drawn and how big, from
    /// `PageShape.photoPlacements`, the same function every other page asks. The
    /// offset centres the block on the stage rather than the page, and the size is
    /// the page's full width at the frame's aspect. Nothing for a clip drawn through
    /// a window or a frame the index cannot measure.
    private func soloPlacement(pageSize: CGSize) -> (CGSize, CGFloat)? {
        guard page.soloWindow == nil,
              let id = page.assetIDs.first,
              let record = model.assetRecord(for: id),
              pageSize.width > 0, pageSize.height > 0
        else { return nil }
        let geometry = FrameGeometry(
            width: record.pixelWidth,
            height: record.pixelHeight,
            isVideo: record.mediaType == .video
        )
        guard let placement = PageShape.full.photoPlacements(
            [geometry],
            pageWidth: Double(pageSize.width),
            pageHeight: Double(pageSize.height)
        ).first else { return nil }
        return (
            CGSize(width: placement.drawnWidth, height: placement.drawnHeight),
            CGFloat(placement.photoOffsetY)
        )
    }

    var body: some View {
        // One flat mount under every kind of page. While a photograph loads,
        // the mount is the page.
        ZStack {
            MountView(color: page.mount)
            photographs
        }
    }

    @ViewBuilder
    private var photographs: some View {
        if page.playsFullPage {
            GeometryReader { proxy in
                let placement = soloPlacement(pageSize: proxy.size)
                StoryFrame(
                    assetID: page.assetIDs.first ?? "",
                    label: label(page.firstFrameIndex),
                    allowVideo: true,
                    soloWindow: page.soloWindow,
                    photoSize: placement?.0,
                    photoOffsetY: placement?.1 ?? 0
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        } else if let composition = page.composition,
                  composition.rects.count == page.assetIDs.count {
            // `PageTemplateLibrary` solved these rectangles as fractions, for
            // the phone and the off-device renderer alike.
            //
            // The fractions must be for this page's proportions, or the crop,
            // drawn at `slot / crop` per axis, stretches. `FeedPagePlanner`
            // re-fits each composition to the page it will be drawn on (see
            // `AppModel.devicePageAspect`), and
            // `PageTemplateTests.composedSlotsAreNeverStretched` holds it.
            //
            // A slot is filled by its crop, never letterboxed.
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    ForEach(slots(composition)) { slot in
                        AssetImageView(assetID: slot.assetID, crop: slot.crop)
                            .frame(
                                width: slot.rect.width * proxy.size.width,
                                height: slot.rect.height * proxy.size.height
                            )
                            // Radii come from ReplayCore as fractions of the page's
                            // width. A corner that sits in the page's own corner is
                            // zero, or it would cut a notch into a bleeding edge.
                            .clipShape(
                                UnevenRoundedRectangle(
                                    topLeadingRadius: slot.corners.topLeading
                                        * proxy.size.width,
                                    bottomLeadingRadius: slot.corners.bottomLeading
                                        * proxy.size.width,
                                    bottomTrailingRadius: slot.corners.bottomTrailing
                                        * proxy.size.width,
                                    topTrailingRadius: slot.corners.topTrailing
                                        * proxy.size.width,
                                    style: .continuous
                                )
                            )
                            // Empty for a photograph, and takes no layout space.
                            .overlay(alignment: .bottomLeading) {
                                playBadge(forAssetID: slot.assetID)
                            }
                            .offset(
                                x: slot.rect.x * proxy.size.width,
                                y: slot.rect.y * proxy.size.height
                            )
                    }
                }
                // From the page's corner: the slots' offsets are measured from
                // it, and the stack itself is only as big as one photograph.
                .frame(
                    width: proxy.size.width, height: proxy.size.height,
                    alignment: .topLeading
                )
                .clipped()
            }
        } else {
            // Rows of cells, top down, with two-point gutters. A lone trailing cell
            // spans its row (`PageShape.cells`), so no row ends half empty.
            // The page measures itself because whether a frame is width- or
            // height-limited depends on the cell's size in points.
            GeometryReader { proxy in
                let rows = cellRows(pageSize: proxy.size)
                VStack(spacing: CGFloat(PageShape.cellGutter)) {
                    ForEach(rows) { row in
                        HStack(spacing: CGFloat(PageShape.cellGutter)) {
                            ForEach(row.cells) { cell in
                                StoryFrame(
                                    assetID: cell.assetID,
                                    label: nil,
                                    allowVideo: false,
                                    photoSize: cell.photoSize,
                                    photoOffsetY: cell.photoOffsetY
                                )
                                .overlay(alignment: .bottomLeading) {
                                    playBadge(forAssetID: cell.assetID)
                                }
                            }
                        }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
    }

    /// One photograph of a templated page: where it goes, and the window of
    /// itself it is drawn through. Identity is the asset id, never the
    /// position, so a recycled page cannot inherit another frame's state.
    private struct TemplateSlot: Identifiable {
        let assetID: String
        let rect: NormalizedRect
        let crop: NormalizedRect
        /// Radii as fractions of the page's width, solved in `ReplayCore`.
        let corners: SlotCorners
        var id: String { assetID }
    }

    private func slots(_ composition: PageComposition) -> [TemplateSlot] {
        page.assetIDs.enumerated().map { index, assetID in
            TemplateSlot(
                assetID: assetID,
                rect: composition.rects[index],
                crop: composition.crops.indices.contains(index)
                    ? composition.crops[index] : .full,
                corners: composition.corners(at: index)
            )
        }
    }

    /// One cell of a tiled page: which photograph, and how far that photograph
    /// moves inside its cell so the rows sit shoulder to shoulder. Identity is
    /// the asset id, never the position, so a recycled page cannot inherit
    /// another frame's state.
    private struct PageCellSlot: Identifiable {
        let assetID: String
        /// The size the photograph is drawn at: the page's full width at its own
        /// aspect on a standard page, the cell's aspect-fit on a collage. `nil` when
        /// the index cannot measure the page's frames.
        let photoSize: CGSize?
        let photoOffsetY: CGFloat
        var id: String { assetID }
    }

    private struct PageCellRow: Identifiable {
        let id: Int
        let cells: [PageCellSlot]
    }

    /// The page's cells grouped into rows, read straight off the shape's cells
    /// so SwiftUI and the off-device renderer draw the same grid, each carrying
    /// the offset `PageShape.photoPlacements` computed for it.
    private func cellRows(pageSize: CGSize) -> [PageCellRow] {
        let frames = page.assetIDs.map { id -> FrameGeometry? in
            guard let record = model.assetRecord(for: id) else { return nil }
            return FrameGeometry(
                width: record.pixelWidth,
                height: record.pixelHeight,
                isVideo: record.mediaType == .video
            )
        }
        // A page whose frames cannot all be measured gets no placements. The packer
        // never tiles an unmeasurable frame, so this is a persisted legacy page.
        let measured = frames.compactMap { $0 }
        let placements = measured.count == frames.count
            ? page.shape.photoPlacements(
                measured,
                pageWidth: Double(pageSize.width),
                pageHeight: Double(pageSize.height)
            )
            : []
        let placementByIndex = Dictionary(
            placements.map { ($0.index, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        let cells = page.shape.cells(count: page.assetIDs.count)
        var grouped: [[PageCellSlot]] = []
        var currentY: Double = -1
        for (index, cell) in cells.enumerated() where index < page.assetIDs.count {
            if abs(cell.y - currentY) > 1e-9 {
                grouped.append([])
                currentY = cell.y
            }
            let placement = placementByIndex[index]
            grouped[grouped.count - 1].append(PageCellSlot(
                assetID: page.assetIDs[index],
                photoSize: placement.map {
                    CGSize(width: $0.drawnWidth, height: $0.drawnHeight)
                },
                photoOffsetY: CGFloat(placement?.photoOffsetY ?? 0)
            ))
        }
        return grouped.indices.map {
            PageCellRow(id: $0, cells: grouped[$0])
        }
    }
}

private struct StoryFrame: View {
    let assetID: String
    let label: String?
    let allowVideo: Bool
    /// See `PostFramePage.soloWindow`. Only ever set on a full page.
    var soloWindow: SoloClipWindow?
    /// The size the photograph is drawn at, from `PageShape.photoPlacements`.
    /// `nil` aspect-fits it inside the cell.
    var photoSize: CGSize?
    /// How far the photograph moves inside this cell, never the cell. It centres a
    /// block on the stage and keeps neighbouring rows' pictures together.
    var photoOffsetY: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            FeedMedia(
                assetID: assetID,
                allowVideo: allowVideo,
                photoSize: photoSize,
                photoOffsetY: photoOffsetY,
                soloWindow: soloWindow
            )

            if let label {
                Text(label)
                    .font(ReplayStyle.smallStrong)
                    .foregroundStyle(ReplayStyle.ink)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(.horizontal, ReplayStyle.margin)
                    .padding(.top, ReplayStyle.positionBar + 21)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct FeedMedia: View {
    @Environment(AppModel.self) private var model
    let assetID: String
    var allowVideo = true
    /// See `StoryFrame.photoSize`.
    var photoSize: CGSize?
    var photoOffsetY: CGFloat = 0
    /// See `PostFramePage.soloWindow`.
    var soloWindow: SoloClipWindow?

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                AssetImageView(
                    assetID: assetID, photoSize: photoSize,
                    photoOffsetY: photoOffsetY,
                    soloWindow: soloWindow
                )
                .frame(width: proxy.size.width, height: proxy.size.height)

                if allowVideo,
                   model.assetRecord(for: assetID)?.mediaType == .video {
                    // Clear until the clip has a player and a frame to show,
                    // then it dissolves in over its own poster.
                    //
                    // The player is drawn through the same window as the poster, by
                    // the same arithmetic, or the picture would jump when the clip
                    // starts.
                    let box = videoBox(in: proxy.size)
                    FeedClipView(
                        assetID: assetID, playback: model.playback,
                        window: soloWindow?.crop
                    )
                        .frame(width: box.width, height: box.height)
                        .offset(x: box.minX, y: box.minY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    /// The box the moving picture is drawn in: the window's rectangle, else the
    /// placement's box, else the whole page. It must be the poster's box to the
    /// point, or the clip jumps as it starts.
    private func videoBox(in size: CGSize) -> CGRect {
        if let rect = soloWindow?.rect {
            return CGRect(
                x: rect.x * size.width, y: rect.y * size.height,
                width: rect.width * size.width,
                height: rect.height * size.height
            )
        }
        guard let photoSize else { return CGRect(origin: .zero, size: size) }
        return CGRect(
            x: (size.width - photoSize.width) / 2,
            y: (size.height - photoSize.height) / 2 + photoOffsetY,
            width: photoSize.width, height: photoSize.height
        )
    }
}

// Internal, not private: the intro screen renders miniature feed pages and
// must draw video through the exact same layer as the feed itself.
struct AspectFitVideoView: UIViewRepresentable {
    let player: AVPlayer
    /// The part of itself the clip is drawn through, normalised, origin top-left:
    /// the same rectangle as the poster's. `nil` aspect-fits.
    var window: NormalizedRect?

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.player = player
        view.sourceWindow = window
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        view.player = player
        view.sourceWindow = window
    }
}

/// A clip in the feed. Its player comes and goes with the pages, so the layer
/// follows `PlaybackController` instead of being given one.
private struct FeedClipView: UIViewRepresentable {
    let assetID: String
    let playback: PlaybackController
    var window: NormalizedRect?

    func makeUIView(context: Context) -> PlayerLayerView { PlayerLayerView() }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        playback.show(assetID, on: view)
        view.sourceWindow = window
    }
}

/// The clip's layer is a sublayer, never this view's backing layer; see
/// `ClipWindowLayoutTests`. A windowed layer is larger than the view, and writing
/// that frame to the backing layer would resize the view inside its own layout
/// pass, which schedules another pass on the bigger bounds without end.
///
/// As a sublayer, `layoutSubviews` only reads `bounds`, is idempotent, and
/// `clipsToBounds` masks the overflow.
final class PlayerLayerView: UIView, ClipScreen {
    var clipID: String?
    private let playerLayer = AVPlayerLayer()

    private var readiness: NSKeyValueObservation?

    var player: AVPlayer? {
        get { playerLayer.player }
        set {
            guard playerLayer.player !== newValue else { return }
            conceal()
            playerLayer.player = newValue
        }
    }

    /// The clip dissolves in from its poster only when there is a frame to show;
    /// until then the layer is transparent over the photograph. Opacity only, on the
    /// sublayer, so it cannot ask for a layout pass.
    private(set) var isRevealed = false

    private func conceal() {
        isRevealed = false
        playerLayer.removeAnimation(forKey: "reveal")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.opacity = 0
        CATransaction.commit()
    }

    private func reveal() {
        guard !isRevealed, playerLayer.player != nil else { return }
        isRevealed = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.opacity = 1
        CATransaction.commit()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.3
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        playerLayer.add(fade, forKey: "reveal")
    }

    /// The source window the clip is drawn through, or `nil` for aspect-fit.
    ///
    /// The layer is bigger than the view and slid, as `AssetImageView` does
    /// with the poster: the whole clip is laid out so that `window` fills the
    /// view. This is done in layout because `videoGravity` can only centre.
    var sourceWindow: NormalizedRect? {
        didSet {
            guard sourceWindow != oldValue else { return }
            setNeedsLayout()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true
        playerLayer.backgroundColor = UIColor.clear.cgColor
        playerLayer.videoGravity = .resizeAspect
        playerLayer.opacity = 0
        layer.addSublayer(playerLayer)
        readiness = playerLayer.observe(\.isReadyForDisplay) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.playerLayer.isReadyForDisplay else { return }
                self.reveal()
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A layer with no view behind it animates its geometry by default, and
        // placing the clip must not animate.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        guard let window = sourceWindow,
              window.width > 1e-6, window.height > 1e-6 else {
            // Set on both branches: SwiftUI recycles this view, and a gravity
            // left by the last clip would crop the next.
            playerLayer.videoGravity = .resizeAspect
            playerLayer.frame = CGRect(origin: .zero, size: bounds.size)
            return
        }
        let width = bounds.width / window.width
        let height = bounds.height / window.height
        // `resizeAspectFill` on a box of the clip's own proportions draws the
        // whole clip undistorted, offset so the window's corner meets the
        // view's.
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.frame = CGRect(
            x: -window.x * width, y: -window.y * height,
            width: width, height: height
        )
    }

    /// Where the picture landed, for tests: layout must move this and never the
    /// view.
    var clipLayerFrameForTesting: CGRect { playerLayer.frame }

    /// For tests: the layer whose frame layout writes is not the view's own.
    var clipLayerIsNotTheBackingLayerForTesting: Bool { playerLayer !== layer }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }
}

private struct AssetImageView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var displayScale
    let assetID: String
    /// The size `PageShape.photoPlacements` says this photograph is drawn at. `nil`
    /// aspect-fits it inside the cell.
    var photoSize: CGSize?
    /// Applied to the photograph only, never to the cell.
    var photoOffsetY: CGFloat = 0
    /// The part of itself this photograph is drawn through, normalised, origin
    /// top-left. `nil` aspect-fits, as on a solo page or a page no template holds.
    var crop: NormalizedRect?
    /// A lone clip's window: the picture is drawn through `soloWindow.crop` inside
    /// `soloWindow.rect`. `nil` everywhere else.
    var soloWindow: SoloClipWindow?
    @State private var image: UIImage?
    @State private var loadedAssetID: String?
    @State private var requestToken: UUID?
    @State private var generation = UUID()
    @State private var isUnavailable = false
    /// Whether the pixels delivered are a sibling's. When the requested asset cannot
    /// be produced, the adapter delivers a duplicate of the same moment, framed
    /// differently. `crop` and `soloWindow` were solved for the requested frame, so
    /// a substitute is drawn whole, aspect-fit.
    @State private var drawsSubstituteFrame = false

    /// The window this view may draw through: none at all when the pixels came
    /// from a sibling. See `drawsSubstituteFrame`.
    private var solvedCrop: NormalizedRect? {
        drawsSubstituteFrame ? nil : crop
    }

    private var solvedSoloWindow: SoloClipWindow? {
        drawsSubstituteFrame ? nil : soloWindow
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                // The identity check makes carried-over state harmless: pixels
                // belonging to a different asset are never drawn, even if a
                // recycled view arrives still holding them.
                if let image, loadedAssetID == assetID {
                    if let soloWindow = solvedSoloWindow {
                        // The same arithmetic as the crop branch below, in the window's
                        // rectangle, so the poster lands on the same pixels as the player.
                        let box = CGSize(
                            width: soloWindow.rect.width * proxy.size.width,
                            height: soloWindow.rect.height * proxy.size.height
                        )
                        let window = soloWindow.crop
                        let drawn = CGSize(
                            width: box.width / max(1e-6, window.width),
                            height: box.height / max(1e-6, window.height)
                        )
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: drawn.width, height: drawn.height)
                            .offset(
                                x: -window.x * drawn.width,
                                y: -window.y * drawn.height
                            )
                            .frame(
                                width: box.width, height: box.height,
                                alignment: .topLeading
                            )
                            .clipped()
                            // The ZStack centres, so the offset is from the page's middle.
                            .offset(
                                x: (soloWindow.rect.x + soloWindow.rect.width / 2
                                    - 0.5) * proxy.size.width,
                                y: (soloWindow.rect.y + soloWindow.rect.height / 2
                                    - 0.5) * proxy.size.height
                            )
                            .accessibilityHidden(true)
                    } else if let crop = solvedCrop {
                        // The box drawn is `slot / crop`, slid so the window's corner lands
                        // on the slot's.
                        let drawn = CGSize(
                            width: proxy.size.width / max(1e-6, crop.width),
                            height: proxy.size.height / max(1e-6, crop.height)
                        )
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: drawn.width, height: drawn.height)
                            .offset(
                                x: -crop.x * drawn.width,
                                y: -crop.y * drawn.height
                            )
                            .frame(
                                width: proxy.size.width,
                                height: proxy.size.height,
                                alignment: .topLeading
                            )
                            .clipped()
                            .accessibilityHidden(true)
                    } else {
                        // The size comes from the placement. Fitting into the cell instead
                        // would leave mount down both sides of a photograph on a stacked
                        // page.
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(
                                width: photoSize?.width ?? proxy.size.width,
                                height: photoSize?.height ?? proxy.size.height
                            )
                            // Only the photograph moves. `.offset` is a draw-time transform,
                            // so layout and the PhotoKit request are unchanged.
                            .offset(y: photoOffsetY)
                            .accessibilityHidden(true)
                    }
                } else if isUnavailable {
                    // A frame whose pixels cannot be produced must say so.
                    // One that is only on its way shows the mount.
                    VStack(spacing: 8) {
                        Image(systemName: "icloud.slash")
                            .font(.system(size: 26, weight: .light))
                        Text("Not downloaded")
                            .font(.footnote)
                    }
                    .foregroundStyle(ReplayStyle.quietInk)
                    .accessibilityHidden(true)
                }
            }
            // A photograph may be taller than its cell. Unframed, it stretches
            // this stack, and a geometry reader pins what it holds to the top
            // corner, so the picture lands half the overflow too low. Framed,
            // the overflow is centred, which is what `photoOffsetY` is measured
            // from.
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onAppear { request(size: proxy.size) }
            .onChange(of: proxy.size) { _, newSize in request(size: newSize) }
            .onChange(of: assetID) { _, _ in request(size: proxy.size) }
            .onDisappear {
                // Keep the pixels, so that swiping back to a page shows no spinner.
                // The request is cancelled and the generation rolled so a late callback
                // cannot land. The state dies with the SwiftUI tree on cell reuse, and
                // `DisplayImageCache` bounds everything beyond the live cells.
                model.photoLibrary.cancelImageRequest(requestToken)
                requestToken = nil
                generation = UUID()
            }
        }
    }

    private func request(size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        model.photoLibrary.cancelImageRequest(requestToken)
        // Keep the current pixels while the same asset is requested again,
        // so that rebuilding a page shows no spinner.
        if loadedAssetID != assetID {
            image = nil
            drawsSubstituteFrame = false
        }
        isUnavailable = false
        let requestGeneration = UUID()
        generation = requestGeneration
        // Pixels are requested at the size the photograph is drawn, which is
        // larger than its slot when cropped. Same arithmetic as
        // `PlannedPage.drawnSizes`, so a prefetched photograph is found.
        let slot = soloWindow.map {
            CGSize(width: size.width * $0.rect.width, height: size.height * $0.rect.height)
        } ?? photoSize ?? size
        let window = soloWindow?.crop ?? crop ?? .full
        let wanted = CGSize(
            width: slot.width / max(1e-6, window.width),
            height: slot.height / max(1e-6, window.height)
        )
        requestToken = model.photoLibrary.requestDisplayImage(
            assetID: assetID,
            targetSize: CGSize(
                width: wanted.width * displayScale,
                height: wanted.height * displayScale
            ),
            contentMode: .aspectFit
        ) { delivery in
            // Both generation and identifier checks protect against a late
            // callback populating a recycled page with the wrong photo.
            guard generation == requestGeneration,
                  delivery.requestedAssetID == assetID
            else { return }
            image = delivery.image
            loadedAssetID = assetID
            // A sibling fallback answers this request too, so record it: see
            // `drawsSubstituteFrame`.
            drawsSubstituteFrame = delivery.usedSiblingFallback
                || delivery.deliveredAssetID != assetID
            if !delivery.isDegraded { model.photographWasDrawn(assetID) }
        } unavailable: {
            guard generation == requestGeneration else { return }
            isUnavailable = true
            model.photographWasDrawn(assetID)
            model.localMediaBecameUnavailable(assetID: assetID)
        }
    }
}
