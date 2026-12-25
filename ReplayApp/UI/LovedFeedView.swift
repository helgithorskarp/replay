import ReplayCore
import SwiftUI

/// Everything with a heart on it, newest heart first, in the same full-screen
/// feed.
struct LovedFeedView: View {
    @Environment(AppModel.self) private var model
    /// The list as it was when it was opened. A heart taken away in here leaves
    /// the post where it is until the reader comes back: they are looking at it.
    @State private var posts: [PostSpec]
    @State private var visiblePostID: String?
    let look: FeedLook
    let safeAreaInsets: EdgeInsets
    let close: () -> Void

    init(
        posts: [PostSpec], look: FeedLook, safeAreaInsets: EdgeInsets,
        close: @escaping () -> Void
    ) {
        _posts = State(initialValue: posts)
        _visiblePostID = State(initialValue: posts.first?.id)
        self.look = look
        self.safeAreaInsets = safeAreaInsets
        self.close = close
    }

    var body: some View {
        ZStack {
            Color.black
            if posts.isEmpty {
                empty
            } else {
                FeedPagerView(
                    kind: .loved,
                    posts: posts,
                    look: look,
                    visiblePostID: $visiblePostID,
                    safeAreaInsets: safeAreaInsets,
                    model: model
                )
            }
            LovedHeader(
                isMuted: model.isMuted,
                toggleMuted: model.toggleMuted,
                backToTop: posts.count > 1 ? { visiblePostID = posts.first?.id } : nil,
                close: close
            )
            .pinnedAsHeader(topInset: safeAreaInsets.top)
            .clearsForLooking()
        }
        .onChange(of: visiblePostID, initial: true) { _, id in
            guard let post = posts.first(where: { $0.id == id }) else { return }
            model.playback.transitionMusic(to: model.playbackMusicURL(for: post))
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }

    private var empty: some View {
        // Scrolls only when the largest text does not fit.
        ScrollView {
            VStack(spacing: 10) {
                Text("Nothing loved yet")
                    .font(ReplayStyle.title)
                    .tracking(ReplayStyle.titleTracking)
                    .foregroundStyle(ReplayStyle.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Double tap a story to keep it here.")
                    .font(ReplayStyle.body)
                    .foregroundStyle(ReplayStyle.secondInk)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 34)
            .padding(.top, safeAreaInsets.top + ReplayStyle.wordmarkCentre * 2)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
    }
}
