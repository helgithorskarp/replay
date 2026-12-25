import ReplayCore
import SwiftUI

/// Everything with a heart on it, newest heart first: a wall of first pictures,
/// and each grows into its post. Three posts or fewer need no wall and open as
/// posts.
struct LovedFeedView: View {
    @Environment(AppModel.self) private var model
    let posts: [PostSpec]
    let look: FeedLook
    let safeAreaInsets: EdgeInsets
    let close: () -> Void
    /// Decided when Loved is opened. A wall that grows short while somebody is
    /// in it stays a wall.
    @State private var isWall: Bool
    @State private var visiblePostID: String?

    init(
        posts: [PostSpec], look: FeedLook, safeAreaInsets: EdgeInsets,
        close: @escaping () -> Void
    ) {
        self.posts = posts
        self.look = look
        self.safeAreaInsets = safeAreaInsets
        self.close = close
        _isWall = State(initialValue: posts.count > 3)
        _visiblePostID = State(initialValue: posts.first?.id)
    }

    var body: some View {
        ZStack {
            if posts.isEmpty {
                MessageScreen(
                    title: "Nothing loved yet",
                    detail: "Double tap a post to keep it here.",
                    // A double tap is how VoiceOver presses anything at all.
                    spokenDetail: "Love a post to keep it here.",
                    safeAreaInsets: safeAreaInsets
                )
                WallHeader(close: close).pinnedAsHeader()
            } else if isWall {
                LovedWall(
                    posts: posts, look: look, safeAreaInsets: safeAreaInsets, close: close
                )
                .transition(.opacity)
            } else {
                LovedPosts(
                    posts: posts, look: look, visiblePostID: $visiblePostID,
                    safeAreaInsets: safeAreaInsets, close: close
                )
            }
        }
        // One container, or every element in it is a modal of its own and
        // VoiceOver is left with the last: a close button and nothing to close.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

/// The loved posts side by side.
private struct LovedWall: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    let posts: [PostSpec]
    let look: FeedLook
    let safeAreaInsets: EdgeInsets
    let close: () -> Void
    /// The post that was tapped, while the reader is in it. What happens to a
    /// heart in there changes nothing out here until they are back.
    @State private var opened: String?
    /// The post in front of the reader, which is where they come back to.
    @State private var visiblePostID: String?
    @Namespace private var tiles

    var body: some View {
        NavigationStack {
            GeometryReader { room in
                wall(width: room.size.width)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $opened) { tapped in
                LovedPosts(
                    posts: posts, look: look, visiblePostID: $visiblePostID,
                    safeAreaInsets: safeAreaInsets, close: { opened = nil }
                )
                .ignoresSafeArea()
                .toolbar(.hidden, for: .navigationBar)
                .navigationTransition(
                    .zoom(sourceID: visiblePostID ?? tapped, in: tiles)
                )
                .onDisappear(perform: comeBack)
            }
        }
        .accessibilityAction(.escape) { opened == nil ? close() : (opened = nil) }
    }

    private func wall(width: CGFloat) -> some View {
        let across = typeSize.isAccessibilitySize ? 2 : 3
        let side = PictureWall.side(across: across, in: width)
        let size = CGSize(width: side, height: (side * 4 / 3).rounded())
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.fixed(side), spacing: PictureWall.line),
                        count: across
                    ),
                    spacing: PictureWall.line
                ) {
                    ForEach(posts) { post in
                        Button { open(post) } label: { WallTile(post: post, size: size) }
                            .buttonStyle(.plain)
                            .matchedTransitionSource(id: post.id, in: tiles)
                            .accessibilityLabel(sentence(for: post))
                            .accessibilityAddTraits(.isImage)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .safeAreaBar(edge: .top, spacing: 0) {
                WallHeader(close: close)
                    .padding(.horizontal, ReplayStyle.margin)
                    .frame(
                        height: ReplayStyle.headerFloor - safeAreaInsets.top,
                        alignment: .bottom
                    )
                    .padding(.bottom, 8)
            }
            // The tile of the post in front is on screen before the reader
            // comes back to it.
            .onChange(of: visiblePostID) { _, id in
                guard opened != nil, let id else { return }
                scroll.scrollTo(id)
            }
        }
        .background { PageGround(color: .neutral).ignoresSafeArea() }
        .task { await model.photoLibrary.warmHandles(posts.compactMap(\.orderedAssetIDs.first)) }
    }

    private func open(_ post: PostSpec) {
        visiblePostID = post.id
        opened = post.id
    }

    private func comeBack() {
        model.cancelShare()
        model.playback.suspendVideoPlayback()
        withAnimation { model.letGoOfUnloved() }
    }

    private func sentence(for post: PostSpec) -> String {
        let media = model.mediaCounts(in: post)
        return post.caption().sentence(photos: media.photos, videos: media.videos)
    }
}

/// The loved posts one at a time, in the feed's own pager.
private struct LovedPosts: View {
    @Environment(AppModel.self) private var model
    let posts: [PostSpec]
    let look: FeedLook
    @Binding var visiblePostID: String?
    let safeAreaInsets: EdgeInsets
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black
            FeedPagerView(
                kind: .loved,
                posts: posts,
                look: look,
                visiblePostID: $visiblePostID,
                safeAreaInsets: safeAreaInsets,
                model: model
            )
            LovedHeader(
                isMuted: model.playback.isSpeakerOff,
                toggleMuted: model.toggleMuted,
                backToTop: posts.count > 1 ? { visiblePostID = posts.first?.id } : nil,
                close: close
            )
            .pinnedAsHeader()
            .clearsForLooking()
        }
        .onChange(of: visiblePostID, initial: true) { _, id in
            guard let post = posts.first(where: { $0.id == id }) else { return }
            model.playback.transitionMusic(to: model.playbackMusicURL(for: post))
        }
        .accessibilityAction(.escape, close)
    }
}

/// The name of the wall where the wordmark stands, and the way out.
private struct WallHeader: View {
    let close: () -> Void

    var body: some View {
        HStack {
            Text("Loved")
                .font(ReplayStyle.wordmark)
                .tracking(ReplayStyle.wordmarkTracking)
                .foregroundStyle(ReplayStyle.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityShowsLargeContentViewer()
            Spacer()
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(ReplayStyle.capsuleGlyph)
                    .foregroundStyle(ReplayStyle.ink)
                    .frame(width: ReplayStyle.button, height: ReplayStyle.button)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .controlGlass(in: .circle)
            .accessibilityLabel("Close")
            .accessibilityShowsLargeContentViewer { Label("Close", systemImage: "xmark") }
        }
        .frame(height: ReplayStyle.button)
    }
}
