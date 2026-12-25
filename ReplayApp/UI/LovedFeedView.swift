import ReplayCore
import SwiftUI

/// Everything with a heart on it, newest heart first, in the same full-screen
/// feed.
struct LovedFeedView: View {
    @Environment(AppModel.self) private var model
    let posts: [PostSpec]
    @State private var visiblePostID: String?
    let look: FeedLook
    let safeAreaInsets: EdgeInsets
    let close: () -> Void

    init(
        posts: [PostSpec], look: FeedLook, safeAreaInsets: EdgeInsets,
        close: @escaping () -> Void
    ) {
        self.posts = posts
        _visiblePostID = State(initialValue: posts.first?.id)
        self.look = look
        self.safeAreaInsets = safeAreaInsets
        self.close = close
    }

    var body: some View {
        ZStack {
            Color.black
            if posts.isEmpty {
                MessageScreen(
                    title: "Nothing loved yet",
                    detail: "Double tap a story to keep it here.",
                    // A double tap is how VoiceOver presses anything at all.
                    spokenDetail: "Use the Like button on a story to keep it here.",
                    safeAreaInsets: safeAreaInsets
                )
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
        // One container, or every element in it is a modal of its own and
        // VoiceOver is left with the last: a close button and nothing to close.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }
}
