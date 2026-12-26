import ReplayCore
import SwiftUI

/// What VoiceOver says and does on a post: the photographs are one element with
/// one sentence, and everything a hand can do to them is in its actions. The
/// caption and the position bar say nothing of their own.
struct PostSpeech: ViewModifier {
    @Environment(AppModel.self) private var model
    let post: PostSpec
    let position: Int
    let canHide: Bool
    /// A clip is playing on the page in front of the reader.
    let isOnClip: Bool
    let showOnTheEarth: () -> Void
    @Binding var selectedPage: Int

    func body(content: Content) -> some View {
        let pages = model.plannedPages(for: post).count
        let page = max(0, min(selectedPage, pages - 1))
        content
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier(pages > 1 ? "post-carousel" : "post-photo")
            .accessibilityLabel(sentence)
            .accessibilityValue(
                pages > 1 ? "Page \(page + 1) of \(pages)" : ""
            )
            .accessibilityAddTraits(.isImage)
            .accessibilityActions {
                if selectedPage < pages - 1 {
                    Button("Next page") { selectedPage += 1 }
                }
                if selectedPage > 0 {
                    Button("Previous page") { selectedPage -= 1 }
                }
                if isOnClip, model.playback.isClipWaiting {
                    Button("Play clip", action: model.toggleClipSound)
                } else if isOnClip, model.playback.clipHasSound {
                    Button(
                        model.playback.isClipHeard
                            ? "Turn clip sound off" : "Turn clip sound on",
                        action: model.toggleClipSound
                    )
                }
                Button(model.isLiked(post) ? "Remove from Loved" : "Love") {
                    model.toggleLike(post)
                }
                Button(pages > 1 ? "Share this page" : "Share") {
                    model.share(post, page: page, scope: .page)
                }
                if pages > 1 {
                    Button("Share all") { model.share(post, page: page, scope: .all) }
                }
                if model.photographOnEarth(of: post) != nil {
                    Button("Show on the earth", action: showOnTheEarth)
                }
                if canHide {
                    Button("Hide this post") { model.hide(post: post) }
                }
            }
    }

    private var sentence: String {
        let media = model.mediaCounts(in: post)
        return post.caption().sentence(
            position: position, photos: media.photos, videos: media.videos
        )
    }
}
