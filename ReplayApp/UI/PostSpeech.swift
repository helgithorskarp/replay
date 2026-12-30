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
        let planned = model.plannedPages(for: post), pages = planned.count
        let page = max(0, min(selectedPage, pages - 1))
        let scopes = planned.isEmpty
            ? [] : AppModel.shareScopes(for: model.sharePageKind(of: planned[page]), pages: pages)
        content
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier(pages > 1 ? "post-carousel" : "post-photo")
            .accessibilityLabel(sentence)
            .accessibilityValue(Self.value(
                page: page, pages: pages,
                isMissing: !planned.isEmpty && !MissingPictures.shared.ids
                    .isDisjoint(with: planned[page].assetIDs)
            ))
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
                ForEach(scopes, id: \.self) { scope in
                    Button(Self.words(for: scope, pages: pages)) {
                        model.share(post, page: page, scope: scope)
                    }
                }
                if model.photographOnEarth(of: post) != nil {
                    Button("Show on the earth", action: showOnTheEarth)
                }
                if canHide {
                    Button("Hide this post") { model.hide(post: post) }
                }
            }
    }

    static func value(page: Int, pages: Int, isMissing: Bool) -> String {
        [pages > 1 ? "Page \(page + 1) of \(pages)" : nil, isMissing ? "Not downloaded" : nil]
            .compactMap(\.self).joined(separator: ", ")
    }

    static func words(for scope: AppModel.ShareScope, pages: Int) -> String {
        scope == .post ? "Share post" : scope == .all ? "Share all" : pages > 1 ? "Share this page" : "Share"
    }

    private var sentence: String {
        let media = model.mediaCounts(in: post)
        return post.caption().sentence(
            position: position, photos: media.photos, videos: media.videos
        )
    }
}
