import ReplayCore
import SwiftUI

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

    /// The pages the reader swipes. `selectedIndex` counts these, not the
    /// photographs. Every page keeps the id of its first photograph.
    private var pages: [PlannedPage] { model.plannedPages(for: post) }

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
                            ForEach(pages, id: \.scrollID) { page in
                                PageView(page: page, label: label(of: page))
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
                          let index = pages.firstIndex(where: { $0.scrollID == newValue }),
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
                PageView(page: page, label: label(of: page))
            }
        }
        .onAppear {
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
        // The same photographs can come back on other pages, once more of the
        // library is known. The reader stays with the photograph they are
        // looking at; only when photographs arrive or leave, and nobody has
        // turned a page yet, does the post begin at its first.
        .onChange(of: pages) { oldPages, newPages in
            let framesChanged = Set(oldPages.flatMap(\.assetIDs))
                != Set(newPages.flatMap(\.assetIDs))
            if framesChanged, !(isActive && selectedIndex > 0) {
                selectedIndex = 0
            } else if oldPages.indices.contains(selectedIndex),
                      let index = newPages.firstIndex(where: {
                          $0.assetIDs.contains(oldPages[selectedIndex].scrollID)
                      }) {
                selectedIndex = index
            }
            normalizeSelection()
            prepareVisibleMedia()
        }
        .onChange(of: isActive) { _, active in
            guard active else { return }
            normalizeSelection()
            prepareVisibleMedia()
        }
    }

    private func assetID(at index: Int) -> String? {
        let pages = pages
        return pages.indices.contains(index) ? pages[index].scrollID : pages.first?.scrollID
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

    private func label(of page: PlannedPage) -> String? {
        guard post.archetype == .thenAndNow, page.assetIDs.count == 1 else { return nil }
        return page.firstFrameIndex == 0 ? "Then" : "Now"
    }
}

private extension PlannedPage {
    /// Where a carousel stands is kept by photograph, never by number: a page
    /// that is used again would otherwise inherit another post's place.
    var scrollID: String { assetIDs.first ?? "" }
}

/// One page: the night behind it, and the pictures standing on it.
struct PageView: View {
    @Environment(AppModel.self) private var model
    let page: PlannedPage
    var label: String?
    private let growth = CaptionGrowth()

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let pictures = page.pictures(
                pageWidth: Double(size.width), pageHeight: Double(size.height)
            )
            let clip = page.clip { model.assetRecord(for: $0)?.mediaType == .video }
            ZStack(alignment: .topLeading) {
                PageGround(color: page.mount)
                ForEach(pictures, id: \.assetID) { picture in
                    PagePictureView(
                        picture: picture, page: size,
                        plays: picture.assetID == clip,
                        opens: pictures.count == 1,
                        shade: page.shade.under(
                            pictures, captionGrowth: growth.points, pageHeight: size.height
                        )
                    )
                }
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
                        .clearsForLooking()
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
        }
    }
}
