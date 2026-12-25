import AVKit
import CoreImage
import Photos
import ReplayCore
import SwiftUI

extension PostLayout {
    /// `PostLayout` itself lives in ReplayCore so that the ranker, which
    /// spreads shapes across an occasion's tellings, and the feed, which draws
    /// them, cannot disagree about what a shape is.
    ///
    /// Every page shape goes through the same horizontal paging `ScrollView` a
    /// carousel uses, with one to six frames on a page instead of always one.
    /// Reusing that container is deliberate: the vertical feed is a UIKit
    /// paging scroll view and its pan arbitration must not meet a second
    /// gesture recogniser (PITFALLS #20), so no layout here may introduce one.
    ///
    /// The shape the ranker CHOSE for this post, not one the view re-derives.
    /// Generation spreads shapes across an occasion's tellings and the ranker
    /// may re-shape a winner whose occasion has already worn its natural look;
    /// re-deriving here would throw both away and draw everything natural
    /// again. `drawnLayout` falls back to the natural shape on its own when a
    /// post can no longer wear what was asked for.
    static func of(_ post: PostSpec) -> PostLayout {
        post.drawnLayout
    }

    /// Pages this post will occupy, for the segment bar.
    ///
    /// The page plan is per PAGE, not per post: a run of portrait stills
    /// becomes one tiled page, a run of landscape stills one stacked page, a
    /// clip keeps its own. So the count cannot be derived from the post's
    /// shape alone any more — it needs the frames' own dimensions, which the
    /// asset store holds.
    @MainActor
    static func pageCount(_ post: PostSpec, model: AppModel) -> Int {
        pages(post, model: model).count
    }

    /// The pages the reader swipes, in the shapes the packer chose.
    /// `PagePacker` is pure and lives in ReplayCore beside `PostLayout`, so
    /// the phone, the diagnostics dump and the off-device renderer cannot
    /// disagree about what a page is.
    ///
    /// Main-actor because the asset store is: the packer itself is pure and
    /// isolation-free, and takes the store as a closure precisely so it stays
    /// that way.
    /// Moment keys come from the same builder the dump and the renderer use,
    /// so a page that holds one afternoon on the phone holds the same afternoon
    /// in the sheets, and the TEMPLATE each page wears comes from a ledger that
    /// crosses posts — which is why the model owns the plan and the view only
    /// reads it.
    @MainActor
    static func pages(_ post: PostSpec, model: AppModel) -> [PlannedPage] {
        model.plannedPages(for: post)
    }
}

extension PlannedPage {
    /// WHETHER THIS PAGE MAY SHOW A MOVING PICTURE — and the single place that
    /// question is answered.
    ///
    /// A page that is one frame filling the screen plays its clip. Every other
    /// page is cells, and a cell shows the poster frame with a play badge:
    /// `PlaybackController` keeps two `AVPlayer`s and plays one, so three
    /// playing cells is a different playback architecture.
    ///
    /// This used to be a statement about photographs only — the packer put a
    /// clip on nothing but a `full` page — and every reader of it could
    /// therefore spell it out for itself. Since `pack.videoSharesBand` a wide
    /// clip may be one row of a band or a stack, so the drawing branch in
    /// `PostPageContent`, the playback gate in `PostTemplate` and the sound
    /// affordances in `FeedView` all read it HERE instead, because three
    /// hand-written copies of it is three answers.
    var playsFullPage: Bool { shape == .full || assetIDs.count <= 1 }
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

    /// The pages the reader swipes. `selectedIndex` indexes THIS, not the raw
    /// frame list: a tiled page's four photographs are one page, and the
    /// segment bar and the media prefetcher both have to agree about that.
    /// Each page keeps the id of its first frame so the scroll-position
    /// binding stays a `String?` and the comment above about per-post identity
    /// still holds.
    ///
    /// `firstFrameIndex` is the packer's RUNNING TOTAL, never
    /// `pageIndex * framesPerPage`. That arithmetic was wrong before this
    /// change too — `PostLayout.pages` balances page sizes, so a six-frame
    /// mosaic is two pages of three and page 1 begins at frame 3 while the
    /// old formula told the prefetcher 4.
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
                playsFullPage: page.playsFullPage
            )
        }
    }

    private var visibleAssetIDs: [String] { pages.flatMap(\.assetIDs) }

    /// THE CLIPS THIS POST DRAWS AS FROZEN POSTERS: every video the drawn page
    /// plan put in a cell of a multi-cell page.
    ///
    /// Promotion is page-blind by construction — the feed reads the post's
    /// FRAME order and tells `PlaybackController` which clip is current — and
    /// that was safe for exactly as long as a clip could only ever wear a page
    /// of its own. This view is the only thing that knows which cell a frame
    /// landed in, so it is the thing that has to say so.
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

    /// Declared independently of `isActive` and before anything this view can
    /// trigger: the feed promotes a post's OPENING clip when the post becomes
    /// visible, which can happen before this view has drawn a single page.
    private func publishPosterOnlyVideos() {
        model.playback.setPosterOnlyVideos(posterOnlyVideoIDs, forPost: post.id)
    }

    var body: some View {
        ZStack {
            Color.black

            if pages.count > 1 {
                // A lazy paging ScrollView, matching the vertical feed. The
                // former `TabView(.page)` builds and retains every page of a
                // 9-14 image story at once, which is what made long carousels
                // stutter and flash on the first swipes.
                // Pages are sized from measured geometry, NOT
                // `containerRelativeFrame`: inside the feed's UIKit cell a
                // hosting configuration is the nearest "container" and it
                // reports a fraction of the screen, which shrank every page
                // and left the carousel resting between frames.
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
                                // Same transform-only settle as the vertical
                                // feed, so paging sideways feels like one motion
                                // language rather than a different app.
                                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                    content
                                        .scaleEffect(phase.isIdentity ? 1 : 0.96)
                                        .opacity(phase.isIdentity ? 1 : 0.78)
                                }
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
                // No gestures and no phase plumbing here: the vertical feed is
                // a UIKit paging scroll view, so UIKit's own pan arbitration
                // decides whether a drag belongs to this carousel or to the
                // feed. A DragGesture (even simultaneous) must never be added —
                // it poisons that arbitration after its first recognition
                // (PITFALLS #20).
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(post.archetype.accessibilityName) carousel")
                .accessibilityValue(carouselAccessibilityValue)
                .accessibilityHint("Swipe up or down to browse every moment")
                .accessibilityAdjustableAction(adjustCarouselSelection)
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
        // Keyed on the PAGES, not on the asset ids: a plan rebuild can hand the
        // same frames back in a different shape — the mid-pass feed packs
        // everything `full` until the frames are measured — and it is the shape
        // that decides which clips are posters.
        .onChange(of: pages) { oldPages, newPages in
            publishPosterOnlyVideos()
            // AND A RE-PACK CAN CHANGE HOW MANY PAGES THERE ARE. Nothing
            // noticed: `normalizeSelection` ran on appearance and on
            // activation, and neither of those is a re-pack, so a post that
            // went from six pages to three under a resting reader kept a
            // selection indexing a page that no longer exists — which the
            // segment bar and the prefetcher both read.
            guard oldPages.count != newPages.count else { return }
            normalizeSelection()
        }
        .onChange(of: visibleAssetIDs) { oldIDs, newIDs in
            // A DIFFERENT SHAPE IS NOT A DIFFERENT POST, and this reset could
            // not tell them apart. Any republish that re-packed the same
            // photographs into different pages changed this flattened list and
            // snapped the reader to page one — mid-story, mid-clip, while they
            // were reading it. Only frames actually ARRIVING or LEAVING make
            // the selection meaningless; a regrouping leaves it merely stale,
            // which `normalizeSelection` handles without moving anyone.
            //
            // And never under a reader who is already somewhere: an active post
            // past its first page is being read right now, and there is no
            // republish worth interrupting that for.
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
        let pages = pages
        guard isActive, pages.indices.contains(selectedIndex) else { return }
        // The prefetcher speaks in FRAME indexes, so a mosaic asks for the
        // first frame of the page it is resting on rather than the page number.
        model.prepareSequenceMedia(
            post: post,
            mediaIndex: pages[selectedIndex].firstFrameIndex
        )
    }

    private var carouselAccessibilityValue: String {
        let pages = pages
        guard pages.indices.contains(selectedIndex) else {
            return "\(visibleAssetIDs.count) photos"
        }
        let page = pages[selectedIndex]
        let description = page.assetIDs
            .map { model.accessibilityLabel(forAssetID: $0) }
            .joined(separator: ". ")
        if page.assetIDs.count > 1 {
            return "Page \(selectedIndex + 1) of \(pages.count),"
                + " \(page.assetIDs.count) photos. \(description)"
        }
        return "Photo \(page.firstFrameIndex + 1) of \(visibleAssetIDs.count). \(description)"
    }

    private func adjustCarouselSelection(_ direction: AccessibilityAdjustmentDirection) {
        switch direction {
        case .increment:
            selectedIndex = min(pages.count - 1, selectedIndex + 1)
        case .decrement:
            selectedIndex = max(0, selectedIndex - 1)
        @unknown default:
            break
        }
    }

    private func frameLabel(at index: Int) -> String? {
        guard post.archetype == .thenAndNow else { return nil }
        return index == 0 ? "THEN" : "NOW"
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
    /// Chosen by `PagePacker`, per page, from the frames' own dimensions.
    let shape: PageShape
    /// The template this page is drawn as, and the rectangles that follow from
    /// it. `nil` for a solo page and for the rare page no template can hold —
    /// both draw exactly as they did before.
    let composition: PageComposition?
    /// THE WINDOW A LONE CLIP IS DRAWN THROUGH, solved by `SoloClipPage` in
    /// ReplayCore. `nil` on every photograph page and on any clip the roll's
    /// own page is not worth cropping for — both draw exactly as they always
    /// have. The clip still PLAYS: this moves and scales the picture, it does
    /// not freeze it.
    let soloWindow: SoloClipWindow?
    /// Read straight off `PlannedPage.playsFullPage` rather than re-derived, so
    /// the branch that DRAWS a clip and the gate that lets one PLAY cannot
    /// disagree about which pages those are.
    let playsFullPage: Bool
}

/// Draws one page in the shape the packer chose for it.
///
/// Every shape but `full` is a grid of cells with one aspect-fit photograph in
/// each. Video is off inside a cell and has to be: `PlaybackController` keeps
/// two `AVPlayer`s and plays one, so four playing cells is a different playback
/// architecture. The play glyph on a cell is therefore not a legacy marker any
/// more — since `pack.videoSharesBand` the packer puts wide clips in the rows
/// of a band or a stack on purpose, and the glyph is how the reader tells a
/// frozen clip from a photograph. What must never appear in a cell is a PLAYER,
/// and `allowVideo: false` is only half of that: the other half is the gate in
/// `PostTemplate`/`PlaybackController` that stops a cell-bound clip being
/// promoted and played behind a poster it can never draw into.
private struct PostPageContent: View {
    @Environment(AppModel.self) private var model
    let page: PostFramePage
    let label: (Int) -> String?

    /// The marker a cell wears when the frame in it MOVES. Shared by both
    /// multi-cell branches: a templated page is as much a page of cells as a
    /// tiled one, and a clip drawn silently as a still in either of them is a
    /// clip the reader has no way to recognise.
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

    /// WHERE A LONE PHOTOGRAPH IS DRAWN AND HOW BIG — asked of
    /// `PageShape.photoPlacements`, the same pure function every other page
    /// asks, rather than computed here, because a second answer to "where does
    /// this photograph go" is a second page.
    ///
    /// Both halves matter now. The OFFSET puts the photograph's block on the
    /// STAGE's centre instead of the page's, which is ten points and the
    /// caption's own weight. The SIZE is the page's full width at the frame's
    /// own aspect — for a lone frame that is the aspect-fit this view already
    /// drew, and for a stacked page it is not, which is why the size travels.
    ///
    /// Nothing for a clip drawn through `SoloClipPage`'s window, which carries
    /// its own rectangle, and nothing for a frame the index cannot measure.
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
            // THE TEMPLATE. The view does no geometry: `PageTemplateLibrary`
            // solved these rectangles in the 440x956 reference page and
            // reported them as fractions, and the same function answers for the
            // phone, the diagnostics dump and the off-device renderer.
            //
            // AND THE FRACTIONS ARE THIS PAGE'S, not the reference page's. A
            // slot is `rect * proxy.size` and the photograph in it is drawn at
            // `slot / crop`, which is two divisions — one per axis — and is
            // uniform only while the slot's own proportions are the ones the
            // crop was solved for. Scaling a 440x956 page to 375x667 scales x
            // and y by different factors, so every composed page on an SE was
            // stretched 22% until `PageComposition.fitted(toPageAspect:frames:)`
            // existed. `FeedPagePlanner` re-fits every composition to the page
            // it will be drawn on, so the arithmetic below is uniform by
            // construction; `PageTemplateTests.composedSlotsAreNeverStretched`
            // holds it at three real phone aspects. What this view must keep
            // doing is asking `AppModel` for the plan of THIS page — see
            // `AppModel.devicePageAspect`.
            //
            // A slot is FILLED by its crop, never letterboxed, and that is what
            // kills the dead band: there is no slack left to accumulate, so
            // there is no `AmbientImageRenderer` on this path, no blur, no
            // 1.12x scale and no 30% black wash. Under the photographs is one
            // flat plate, painted through the shipping scrims so what the eye
            // sees is a single colour.
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    PlateView(color: composition.plateColor)
                        // The plate is a PURE FUNCTION of `color` — 256 band
                        // fills through a `Canvas`, every one of them derived
                        // from it and nothing else. Without this, any
                        // unrelated republish that reaches this page repaints
                        // all 256 bands to produce the same pixels. Equal
                        // colour, equal plate; see `PlateView: Equatable`.
                        .equatable()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                    ForEach(slots(composition)) { slot in
                        AssetImageView(assetID: slot.assetID, crop: slot.crop)
                            .frame(
                                width: slot.rect.width * proxy.size.width,
                                height: slot.rect.height * proxy.size.height
                            )
                            // THE CORNERS ARE SOLVED IN CORE, never here. The
                            // radii arrive as fractions of the page's WIDTH and
                            // the only arithmetic this view does is the one
                            // multiplication below, so the phone and the
                            // off-device renderer round the same corners by the
                            // same amount. A corner that sits in the page's own
                            // corner comes back as zero — a radius on a
                            // bleeding edge cuts a notch out of the page and
                            // shows the plate through it.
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
                            // Layout-neutral, and empty for a photograph: a
                            // page with no clip on it draws exactly the pixels
                            // it drew before.
                            .overlay(alignment: .bottomLeading) {
                                playBadge(forAssetID: slot.assetID)
                            }
                            .offset(
                                x: slot.rect.x * proxy.size.width,
                                y: slot.rect.y * proxy.size.height
                            )
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
            }
        } else {
            // Rows of cells, top down, gutters of two points. A row never ends
            // in half a screen of black -- that reads as a bug, not a layout --
            // so `tiles`' lone trailing cell spans its row, which is what
            // `PageShape.cells` already says.
            //
            // THE PAGE MEASURES ITSELF, because where a photograph sits inside
            // its cell is a question about points and not about fractions:
            // whether a frame is width- or height-limited depends on the cell's
            // real size, and the two-point gutters do not scale with it.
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
                        // A photograph that has moved towards the middle of the
                        // page reaches a little way into the next cell — never
                        // over another photograph, they are laid out touching,
                        // but over that cell's blurred plate, which would cut
                        // the picture off with a hard edge. `photoPlacements`
                        // says which row that is and it is drawn last.
                        .zIndex(Double(row.drawOrder))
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
        /// Radii as fractions of the PAGE's width, solved in `ReplayCore`.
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
        /// The size the photograph is DRAWN at: the page's full width at its
        /// own aspect on a standard page, the cell's aspect-fit on a collage.
        /// `nil` for a page whose frames the index cannot measure, which keeps
        /// exactly the geometry it had.
        let photoSize: CGSize?
        let photoOffsetY: CGFloat
        var id: String { assetID }
    }

    private struct PageCellRow: Identifiable {
        let id: Int
        let cells: [PageCellSlot]
        let drawOrder: Int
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
        // A page whose frames cannot all be measured keeps exactly the geometry
        // it had. The packer never tiles an unmeasurable frame, so this is a
        // legacy page off a persisted feed, and moving it is not this change's
        // business.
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
        var drawOrders: [Int] = []
        var currentY: Double = -1
        for (index, cell) in cells.enumerated() where index < page.assetIDs.count {
            if abs(cell.y - currentY) > 1e-9 {
                grouped.append([])
                drawOrders.append(placementByIndex[index]?.drawOrder ?? 0)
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
            PageCellRow(id: $0, cells: grouped[$0], drawOrder: drawOrders[$0])
        }
    }
}

private struct StoryFrame: View {
    let assetID: String
    let label: String?
    let allowVideo: Bool
    /// See `PostFramePage.soloWindow`. Only ever set on a full page.
    var soloWindow: SoloClipWindow?
    /// THE SIZE THE PHOTOGRAPH IS DRAWN AT, from `PageShape.photoPlacements`.
    /// `nil` aspect-fits it inside the cell, which is what every page did
    /// before the standard took the page's whole width: fitting a frame into
    /// an equal share of the page's height shrank a 4:3 photograph off both
    /// edges and left plate down each side of it.
    var photoSize: CGSize?
    /// How far the PHOTOGRAPH moves inside this cell — never the cell, and
    /// never the ambience, which has to keep filling the page edge to edge.
    /// It is what centres a block on the STAGE rather than on the page, and
    /// what makes two neighbouring rows' pictures sit shoulder to shoulder.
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
                    .font(.caption.weight(.heavy))
                    .tracking(1.8)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.64), in: Capsule())
                    .overlay {
                        Capsule()
                            .stroke(.white.opacity(0.16), lineWidth: 0.5)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 132)
                    .foregroundStyle(.white)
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
        let _ = model.playback.videoRevision
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                // A single PhotoKit delivery supplies both layers: the blurred,
                // edge-filling ambience and the untouched aspect-fit foreground.
                AssetImageView(
                    assetID: assetID, photoSize: photoSize,
                    photoOffsetY: photoOffsetY,
                    soloWindow: soloWindow
                )
                .frame(width: proxy.size.width, height: proxy.size.height)

                if allowVideo,
                   model.assetRecord(for: assetID)?.mediaType == .video,
                   let player = model.playback.player(for: assetID) {
                    // `PlayerLayerView` dissolves the clip in over its own
                    // poster once it has a frame to show.
                    //
                    // THE PLAYER IS DRAWN THROUGH THE SAME WINDOW AS THE
                    // POSTER, by the same arithmetic, and that is not a detail:
                    // if the two disagreed by a point the picture would jump
                    // the moment the clip started.
                    let box = videoBox(in: proxy.size)
                    AspectFitVideoView(player: player, window: soloWindow?.crop)
                        .frame(width: box.width, height: box.height)
                        .offset(x: box.minX, y: box.minY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    /// The box the moving picture is drawn in: the window's own rectangle
    /// where there is one, the placement's box where there is one, and the
    /// whole page otherwise.
    ///
    /// IT HAS TO BE THE POSTER'S BOX, to the point. The poster moved to the
    /// stage's centre and the player layer did not, so a clip would jump ten
    /// points the instant it started playing — the exact defect the comment
    /// beside the player warns about, arriving through the one path that had
    /// no box to hand.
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
    /// THE WINDOW OF ITSELF THE CLIP IS DRAWN THROUGH, normalised, origin
    /// top-left — the same rectangle `AssetImageView` draws its poster through,
    /// and `nil` is the aspect-fit layer every page took before `SoloClipPage`.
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

/// THE CLIP'S LAYER IS A SUBLAYER, NEVER THIS VIEW'S OWN, AND THAT IS THE
/// WHOLE DESIGN — see `ClipWindowLayoutTests`.
///
/// This class used to return `AVPlayerLayer` from `layerClass`, which made the
/// player layer the view's BACKING layer: `playerLayer.frame = x` and
/// `self.frame = x` were the same statement written two ways. `sourceWindow`
/// then asked `layoutSubviews` to lay the picture out at `bounds / window` —
/// wider than the bounds it had just read — and writing that rectangle resized
/// the view from inside its own layout pass. `CALayer` marks a layer as needing
/// layout whenever its bounds SIZE changes, so the pass ran again on the bigger
/// bounds and multiplied it by `1 / window.width` again: a geometric series
/// with ratio 2.37 for a 16:9 clip in the roll's 3:4 page, and no fixed point
/// to settle on. The main thread never left the layout pass. On 0815 that was
/// the owner's first post — music still playing, last frame still on screen,
/// not one touch delivered.
///
/// A sublayer's geometry is not this view's geometry, so a layout pass now
/// READS `bounds` and WRITES something that is not `bounds`. `layoutSubviews`
/// is a pure function of `(bounds, sourceWindow)` and idempotent by
/// construction; there is no state it can dirty and nothing for it to feed
/// back into. The oversize is masked by `clipsToBounds`, in UIKit, exactly as
/// before.
final class PlayerLayerView: UIView {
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

    /// THE CLIP DISSOLVES FROM ITS POSTER WHEN THERE IS A FRAME TO SHOW, not
    /// when a view appears: until then this layer is a hole over the
    /// photograph, and fading in a hole ends in a pop.
    ///
    /// Opacity only, on the sublayer. It never touches geometry, so it cannot
    /// ask for a layout pass (`ClipWindowLayoutTests`).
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
    /// THE LAYER IS BIGGER THAN THE VIEW AND SLID, which is exactly what
    /// `AssetImageView` does with the poster: the whole clip is laid out at the
    /// size that makes `window` fill this view, and the view clips the rest.
    /// Doing it as a layout rather than as `videoGravity` is the point — a
    /// gravity can only ever centre, and a window that has slid onto somebody's
    /// face is not centred.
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
        // A LAYER WITH NO VIEW BEHIND IT ANIMATES ITS OWN GEOMETRY BY DEFAULT.
        // Placing the clip is a layout, not a motion: without this every page
        // turn would slide the picture into position over a quarter-second.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        guard let window = sourceWindow,
              window.width > 1e-6, window.height > 1e-6 else {
            // Set on BOTH branches, never only on the windowed one: this view
            // is recycled by SwiftUI, and a gravity left behind by the last
            // clip would crop the next one that wants none.
            playerLayer.videoGravity = .resizeAspect
            playerLayer.frame = CGRect(origin: .zero, size: bounds.size)
            return
        }
        let width = bounds.width / window.width
        let height = bounds.height / window.height
        // `resizeAspectFill` on a box of the CLIP'S OWN proportions is the
        // whole clip drawn at that size — no crop of its own, no distortion —
        // and the offset is the window's corner landing on the view's.
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.frame = CGRect(
            x: -window.x * width, y: -window.y * height,
            width: width, height: height
        )
    }

    /// Where the picture actually landed. The invariant this class exists to
    /// keep is that laying out never moves the VIEW, so the tests have to be
    /// able to read the thing that did move.
    var clipLayerFrameForTesting: CGRect { playerLayer.frame }

    /// Proof, readable at runtime, that the frame written above cannot be this
    /// view's own — the exact identity whose failure froze the phone.
    var clipLayerIsNotTheBackingLayerForTesting: Bool { playerLayer !== layer }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }
}

/// The edge-filling ambience behind each photo is rendered once per delivery
/// from a tiny downsample instead of live-blurring the full-resolution raster
/// on the GPU during every scroll frame.
enum AmbientImageRenderer {
    // CIContext is thread-safe; rendering happens on detached utility tasks.
    private static let context = CIContext()

    nonisolated static func render(from image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let source = CIImage(cgImage: cgImage)
        let longest = max(source.extent.width, source.extent.height)
        guard longest > 0 else { return nil }
        let scale = min(1, 96 / longest)
        let downsampled = source.transformed(
            by: CGAffineTransform(scaleX: scale, y: scale)
        )
        let adjusted = downsampled
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 7)
            .cropped(to: downsampled.extent)
            .applyingFilter(
                "CIColorControls",
                parameters: [kCIInputSaturationKey: 0.88]
            )
        guard let output = context.createCGImage(
            adjusted,
            from: adjusted.extent
        ) else { return nil }
        return UIImage(cgImage: output)
    }
}

/// THE PLATE — one flat colour, painted THROUGH the shipping scrims.
///
/// This is the fix the previous two rounds of this design were missing, and it
/// is one function. Derived light was the right idea and both of them had it;
/// it failed for a mechanical reason nobody checked: the plate lives exactly
/// where the scrims are heaviest. A foot at y=840..956 sits under 34..72% black
/// and a head at y=0..132 under 52..3%. Paint rgb(44,44,56) there and what
/// reaches the eye is rgb(12,12,16), with a gradient in it — which is black.
///
/// So `PlateColor` is specified as the colour you SEE, and this paints
/// `value / (1 - alpha(y))`, which composites to exactly that colour, dead flat
/// across the whole band. The chrome is untouched: the scrims are still drawn
/// afterwards, unmodified, at their shipping stops. What changed is what is
/// UNDER them — and a scrim exists to keep white type legible over a
/// PHOTOGRAPH; over a flat dark mount it has no work to do, and now it does
/// none.
///
/// Drawn as horizontal bands rather than as a `LinearGradient` deliberately.
/// `1 / (1 - alpha(y))` is not linear between the scrim's knees, and a gradient
/// interpolating in whichever colour space SwiftUI picks would put a visible
/// ramp back into the one surface whose entire purpose is to be flat.
/// `Equatable` on `color` alone is the WHOLE truth about this view: it stores
/// nothing else, and every band it paints is `color.painted(at:)`. The band
/// count stays at 256 — that number is a claim about what a display can show,
/// not a performance knob.
private struct PlateView: View, Equatable {
    let color: PlateColor

    /// Bands down the page. The residual error is the change in the
    /// compensation across one band; at 256 the steepest part of the bottom
    /// scrim moves less than one 255th of a channel per band, which is below
    /// what a display can show.
    private static let bands = 256

    var body: some View {
        Canvas(opaque: true, rendersAsynchronously: false) { context, size in
            let height = size.height / CGFloat(Self.bands)
            for band in 0..<Self.bands {
                let top = CGFloat(band) * height
                let center = (Double(band) + 0.5) / Double(Self.bands)
                let painted = color.painted(at: center * PageMetrics.height)
                context.fill(
                    Path(CGRect(
                        x: 0, y: top - 0.5,
                        width: size.width, height: height + 1
                    )),
                    with: .color(Color(
                        red: painted.red, green: painted.green, blue: painted.blue
                    ))
                )
            }
        }
        .accessibilityHidden(true)
    }
}

private struct AssetImageView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var displayScale
    let assetID: String
    /// See `StoryFrame.photoSize`: the size `PageShape.photoPlacements` says
    /// this photograph is drawn at, which the view multiplies by nothing and
    /// derives nothing from. `nil` aspect-fits it inside the cell.
    var photoSize: CGSize?
    /// Applied to the PHOTOGRAPH only. The ambient layer below keeps filling
    /// the whole cell — that is what stops the page showing black at its edges,
    /// and it is why the slack can be pushed out to the page's edges at all.
    var photoOffsetY: CGFloat = 0
    /// THE WINDOW OF ITSELF THIS PHOTOGRAPH IS DRAWN THROUGH, normalised,
    /// origin top-left. `nil` is the aspect-fit path every page took before the
    /// template library, and it is still what a solo page and an uncomposable
    /// page take.
    ///
    /// The hints behind this rect have been computed and persisted for every
    /// asset since long before today and had never once been drawn: every
    /// display path was `.scaledToFit`, and `ExportService` took the parameter
    /// and named it `crop _:`.
    var crop: NormalizedRect?
    /// THE LONE CLIP'S WINDOW. When it is set this view keeps its ambience —
    /// the page still fills edge to edge — and draws the picture through
    /// `soloWindow.crop` inside `soloWindow.rect` instead of aspect-fitting it
    /// across the whole page. `nil` everywhere else, which is every photograph.
    var soloWindow: SoloClipWindow?
    @State private var image: UIImage?
    @State private var ambient: UIImage?
    @State private var loadedAssetID: String?
    @State private var requestToken: UUID?
    @State private var generation = UUID()
    @State private var isUnavailable = false
    /// WHETHER THESE PIXELS ARE THE FRAME THAT WAS ASKED FOR.
    ///
    /// When the requested asset's bytes cannot be produced, the adapter walks
    /// Core's dedupe siblings and delivers one of THOSE — a different
    /// photograph of the same moment, at a different framing. Every solved
    /// geometry on this view was solved against the frame that was asked for:
    /// `crop` is a window onto a subject in that photograph and `soloWindow` is
    /// the rectangle its clip is laid out in. Applied to a substitute they cut
    /// a hole in the wrong place — the reader sees a stranger's elbow filling
    /// the page, or a stand-in stretched into a window shaped for something
    /// else. A substitute is drawn safe-fit, whole, with its ambience, which is
    /// what every page did before the template library existed.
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
                Color.black

                // No ambience on a cropped slot, and none is needed: the crop
                // FILLS its rectangle, so there is no letterbox slack for a
                // blurred plate to hide.
                if let ambient, solvedCrop == nil || solvedSoloWindow != nil {
                    Image(uiImage: ambient)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .scaleEffect(1.12)
                        .overlay(.black.opacity(0.30))
                        .clipped()
                        .accessibilityHidden(true)
                }

                // The identity check makes carried-over state harmless: pixels
                // belonging to a different asset are never drawn, even if a
                // recycled view arrives still holding them.
                if let image, loadedAssetID == assetID {
                    if let soloWindow = solvedSoloWindow {
                        // The same arithmetic as the crop branch below, in a
                        // box that is a fraction of the page rather than the
                        // whole of it — and the identical rectangle the
                        // player layer is laid out in, so the poster and the
                        // clip land on the same pixels.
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
                            // THIS ZSTACK CENTRES, so the offset is measured
                            // from the page's middle and not from its corner —
                            // which for a centred window is zero, and stays
                            // right if `SoloClipPage` ever stops centring one.
                            .offset(
                                x: (soloWindow.rect.x + soloWindow.rect.width / 2
                                    - 0.5) * proxy.size.width,
                                y: (soloWindow.rect.y + soloWindow.rect.height / 2
                                    - 0.5) * proxy.size.height
                            )
                            .accessibilityHidden(true)
                    } else if let crop = solvedCrop {
                        // The whole photograph, drawn at the size that makes
                        // `crop` exactly fill this slot, then clipped to it. The
                        // arithmetic is the definition of the crop and nothing
                        // more: the drawn box is `slot / crop`, and it is slid
                        // so the window's own corner lands on the slot's.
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
                        // THE SIZE COMES FROM THE PLACEMENT, and the view does
                        // no geometry: `photoSize` is what
                        // `PageShape.photoPlacements` said, and a photograph
                        // aspect-fitted into a box of its own proportions
                        // fills it exactly. Without it this branch fitted into
                        // the CELL, which on a stacked page is an equal share
                        // of the page's height — so a 4:3 frame came out
                        // narrower than the page with plate down both sides,
                        // which is the dead side-space the standard exists to
                        // have none of.
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(
                                width: photoSize?.width ?? proxy.size.width,
                                height: photoSize?.height ?? proxy.size.height
                            )
                            // The photograph, and nothing else, moves. Same
                            // pixels, same scale — only the point on the page
                            // it is centred on changes, so a block sits on the
                            // stage's centre and two neighbouring rows'
                            // pictures sit shoulder to shoulder. `.offset` is a
                            // draw-time transform: it does not touch the
                            // layout, so `proxy.size` and the PhotoKit request
                            // are exactly what they were.
                            .offset(y: photoOffsetY)
                            .accessibilityHidden(true)
                    }
                } else if isUnavailable {
                    // A frame whose pixels cannot be produced must say so.
                    // The spinner used to run forever here, and because
                    // nothing about the asset changes between launches it was
                    // still spinning after a relaunch — the one failure a user
                    // cannot tell from a hang.
                    VStack(spacing: 8) {
                        Image(systemName: "icloud.slash")
                            .font(.system(size: 26, weight: .light))
                        Text("Not downloaded")
                            .font(.footnote)
                    }
                    .foregroundStyle(.white.opacity(0.45))
                    .accessibilityHidden(true)
                } else {
                    ProgressView()
                        .tint(.white.opacity(0.55))
                        .accessibilityHidden(true)
                }
            }
            .onAppear { request(size: proxy.size) }
            .onChange(of: proxy.size) { _, newSize in request(size: newSize) }
            .onChange(of: assetID) { _, _ in request(size: proxy.size) }
            .onDisappear {
                // THE PIXELS STAY. Dropping them here is what made every
                // return to a page a spinner: a carousel page swiped past and
                // swiped back to threw away a fully loaded photograph and
                // re-earned it from PhotoKit, degraded frame first. The
                // in-flight REQUEST is still cancelled — a page nobody is
                // looking at has no claim on the queue — and the generation is
                // still rolled so a callback already on its way cannot land
                // against a view that has moved on.
                //
                // Nothing here leaks: this state dies with the SwiftUI tree,
                // and the pager destroys that tree on cell reuse
                // (`PagerPageCell.prepareForReuse`), so what is held is what is
                // alive. Everything past the live cells is bounded by
                // `DisplayImageCache`, which has a cost limit and answers to
                // memory warnings.
                model.photoLibrary.cancelImageRequest(requestToken)
                requestToken = nil
                generation = UUID()
            }
        }
        .accessibilityLabel(model.accessibilityLabel(forAssetID: assetID))
    }

    private func request(size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        model.photoLibrary.cancelImageRequest(requestToken)
        // Keep showing the current pixels while a same-asset re-request (size
        // change, queue republish) is in flight; clearing them here produced a
        // visible spinner flash every time the page was rebuilt.
        if loadedAssetID != assetID {
            image = nil
            ambient = nil
            drawsSubstituteFrame = false
        }
        isUnavailable = false
        let requestGeneration = UUID()
        generation = requestGeneration
        // A CROPPED slot needs MORE pixels than it is wide, not fewer: the
        // whole photograph is drawn at `slot / crop` and only the window is
        // seen, so asking for the slot's own size would hand a 0.86 crop a
        // 14%-undersized image and soften every templated page. The crop's own
        // aspect is the source's, so this asks for the full frame at exactly
        // the size the window needs.
        let wanted = CGSize(
            width: size.width / CGFloat(crop.map { max(1e-6, $0.width) } ?? 1),
            height: size.height / CGFloat(crop.map { max(1e-6, $0.height) } ?? 1)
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
            let needsAmbient = loadedAssetID != assetID || ambient == nil
            image = delivery.image
            loadedAssetID = assetID
            // See `drawsSubstituteFrame`. The old guard checked only that the
            // delivery answered THIS view's request — which a sibling fallback
            // does, by design — so a stand-in frame was drawn through geometry
            // solved for the frame it stood in for.
            drawsSubstituteFrame = delivery.usedSiblingFallback
                || delivery.deliveredAssetID != assetID
            if needsAmbient {
                // The blur destroys detail anyway, so the first delivery —
                // degraded or not — is enough for the ambient layer. The
                // delivery wrapper is the Sendable handle for its image.
                Task.detached(priority: .utility) {
                    let rendered = AmbientImageRenderer.render(
                        from: delivery.image
                    )
                    await MainActor.run {
                        guard generation == requestGeneration, let rendered
                        else { return }
                        ambient = rendered
                    }
                }
            }
        } unavailable: {
            guard generation == requestGeneration else { return }
            isUnavailable = true
            model.localMediaBecameUnavailable(assetID: assetID)
        }
    }
}

private extension PostArchetype {
    var accessibilityName: String {
        switch self {
        case .tripRecap: "trip recap"
        case .montage: "montage"
        case .photoDump: "photo dump"
        case .heroShot: "hero photo"
        case .thenAndNow: "then and now"
        case .seasonRecap: "season recap"
        }
    }
}
