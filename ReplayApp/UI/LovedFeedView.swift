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
                ZStack {
                    MessageScreen(model.lovedPostsAreOutOfReach ? .init(
                        title: "Your loved posts are waiting",
                        detail: "They come back when Manstu may see their photos again."
                    ) : .init(
                        title: "No loved posts",
                        detail: "Double tap a post to keep it here.",
                        // A double tap is how VoiceOver presses anything at all.
                        spokenDetail: "Love a post to keep it here."
                    ))
                    .onAppear {
                        model.playback.transitionMusic(to: nil)
                        model.playback.suspendVideoPlayback()
                    }
                    WallHeader(close: close).pinnedAsHeader()
                }
                // Words that scroll hand it on only to a container.
                .accessibilityElement(children: .contain)
                .accessibilityAction(.escape, close)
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
        // Somebody went to Photos, deleted one of these, and came back.
        .onChange(of: model.lovedShelfHasAHole) { _, hasAHole in
            guard hasAHole else { return }
            withAnimation(ReplayStyle.reducedMotion) { model.letGoOfDeleted() }
        }
        // One container, or every element in it is a modal of its own and
        // VoiceOver is left with the last: a close button and nothing to close.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

extension AppModel {
    /// There are hearts, and the photographs under them are not among those that were
    /// picked. With full access one that is not there was deleted, and nothing waits for it.
    var lovedPostsAreOutOfReach: Bool {
        photoAuthorization == .limited && persisted.feedState.readerChoices.loved.contains {
            $0.post.orderedAssetIDs.contains {
                assetsByStableID[$0] == nil && !persisted.feedState.hiddenAssetIDs.contains($0)
            }
        }
    }
}

/// The loved posts side by side.
private struct LovedWall: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
            RoomReader { room in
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
        // The wall is no post, so no song belongs to it: not the one of the feed
        // underneath, and not the one of a post somebody has just come back from.
        .onChange(of: opened, initial: true) { _, post in
            if post == nil { model.playback.transitionMusic(to: nil) }
        }
        .accessibilityAction(.escape) { opened == nil ? close() : (opened = nil) }
    }

    /// iOS 27.0 to 27.2 draw nothing for the soft edge, and the pictures would run
    /// through the title.
    private static var edge: ScrollEdgeEffectStyle {
        if #available(iOS 27.3, *) { return .soft }
        if #available(iOS 27, *) { return .hard }
        return .soft
    }

    private func wall(width: CGFloat) -> some View {
        let across = typeSize.isAccessibilitySize ? 2 : 3
        let side = PictureWall.side(across: across, in: width)
        let size = CGSize(width: side, height: (side * 4 / 3).rounded())
        let places = Place.of(posts, across: across, eachItsOwn: reduceMotion)
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.fixed(side), spacing: PictureWall.line),
                        count: across
                    ),
                    spacing: PictureWall.line
                ) {
                    ForEach(places) { place in
                        Button { open(place.post) } label: {
                            WallTile(post: place.post, size: size)
                        }
                        .buttonStyle(.plain)
                        .matchedTransitionSource(id: place.post.id, in: tiles)
                        .transition(.opacity)
                        .accessibilityLabel(sentence(for: place.post))
                        .accessibilityAddTraits(.isImage)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectStyle(Self.edge, for: .top)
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
                guard opened != nil,
                      let place = places.first(where: { $0.post.id == id }) else { return }
                scroll.scrollTo(place.id)
            }
        }
        .background { Color.black.ignoresSafeArea() }
        .onChange(of: model.lovedPosts.map(\.orderedAssetIDs)) {
            if opened == nil { tidy() }
        }
        .task { await model.photoLibrary.warmHandles(posts.compactMap(\.orderedAssetIDs.first)) }
    }

    private func open(_ post: PostSpec) {
        visiblePostID = post.id
        opened = post.id
    }

    private func comeBack() {
        model.cameBackToTheWall()
        tidy()
    }

    private func tidy() {
        withAnimation(reduceMotion ? ReplayStyle.reducedMotion : ReplayStyle.open) {
            model.letGoOfUnloved()
        }
    }

    private func sentence(for post: PostSpec) -> String {
        let media = model.mediaCounts(in: post)
        return post.caption().sentence(photos: media.photos, videos: media.videos)
    }
}

/// Where a post stands on the wall. When one leaves, those behind it in its row
/// close up. One that has to change rows fades out of the old and into the new:
/// tiles that fly across the wall tear holes into it.
private struct Place: Identifiable {
    let id: String
    let post: PostSpec

    static func of(_ posts: [PostSpec], across: Int, eachItsOwn: Bool) -> [Place] {
        posts.enumerated().map { index, post in
            Place(id: "\(eachItsOwn ? index : index / across)/\(post.id)", post: post)
        }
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
    /// See `FeedPagerView.recall`.
    @State private var recall = 0

    var body: some View {
        ZStack {
            Color.black
            FeedPagerView(
                kind: .loved,
                posts: posts,
                recall: recall,
                look: look,
                isAway: look.visit != nil,
                visiblePostID: $visiblePostID,
                safeAreaInsets: safeAreaInsets,
                model: model
            )
            .accessibilityHidden(look.visit != nil)
            PlaceOnEarth(kind: .loved, front: posts.first { $0.id == visiblePostID }?.id)
            LovedHeader(
                isMuted: model.playback.isSpeakerOff,
                toggleMuted: { model.toggleMuted(naming: look) },
                song: model.songHeard,
                backToTop: posts.count > 1 ? {
                    visiblePostID = posts.first?.id
                    recall += 1
                } : nil,
                close: close
            )
            .pinnedAsHeader()
            .clearsForLooking()
        }
        .onChange(of: visiblePostID, initial: true) { _, id in
            guard let post = posts.first(where: { $0.id == id }) else { return }
            model.playback.transitionMusic(to: model.song(for: post, in: posts)?.url)
        }
        // Neither the wall nor the feed has a place for these words.
        .onDisappear { look.messages.withdraw(.unloved) }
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
            RoundButton(systemImage: "xmark", label: "Close", action: close)
        }
        .frame(height: ReplayStyle.button)
    }
}
