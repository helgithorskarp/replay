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
    @Binding var selectedPage: Int

    func body(content: Content) -> some View {
        let pages = model.plannedPages(for: post).count
        content
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier(pages > 1 ? "post-carousel" : "post-photo")
            .accessibilityLabel(sentence)
            .accessibilityValue(
                pages > 1 ? "Page \(min(selectedPage, pages - 1) + 1) of \(pages)" : ""
            )
            .accessibilityAddTraits(.isImage)
            .accessibilityActions {
                if selectedPage < pages - 1 {
                    Button("Next page") { selectedPage += 1 }
                }
                if selectedPage > 0 {
                    Button("Previous page") { selectedPage -= 1 }
                }
                if isOnClip {
                    Button(
                        model.playback.videoAudioEnabled
                            ? "Turn clip sound off" : "Turn clip sound on",
                        action: model.playback.toggleVideoAudio
                    )
                }
                Button(model.isLiked(post) ? "Remove heart" : "Heart") {
                    model.toggleLike(post)
                }
                Button("Share") { Task { await model.exportAndShare(post) } }
                if canHide {
                    Button("Hide this story") { model.hide(post: post) }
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
