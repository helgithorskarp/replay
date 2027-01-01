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
    /// The last turn, forward or back.
    @State private var turn = (from: 0, to: 0)

    func body(content: Content) -> some View {
        let planned = model.plannedPages(for: post), pages = planned.count
        let page = max(0, min(selectedPage, pages - 1))
        let captions = model.captions(of: post)
        // While a page is just being turned, the last turn ended on the one they leave.
        let before = turn.to == selectedPage ? turn.from : turn.to
        let scopes = planned.isEmpty
            ? [] : AppModel.shareScopes(for: model.sharePageKind(of: planned[page]), pages: pages)
        content
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier(pages > 1 ? "post-carousel" : "post-photo")
            .accessibilityLabel(sentence)
            .accessibilityValue(Self.value(
                day: dayOfThePage(planned, page) ?? Self.news(on: page, after: before, of: captions),
                page: page, pages: pages, isLoved: model.isLiked(post),
                isMissing: !planned.isEmpty && !MissingPictures.shared.ids
                    .isDisjoint(with: planned[page].assetIDs)
            ))
            .onChange(of: selectedPage) { turn = ($0, $1) }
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
                if model.photographOnEarth(of: post, page: page) != nil {
                    Button("Show on the earth", action: showOnTheEarth)
                }
                if canHide {
                    Button("Hide this post") { model.hide(post: post) }
                }
            }
    }

    static func value(
        day: String? = nil, page: Int, pages: Int, isLoved: Bool = false, isMissing: Bool
    ) -> String {
        [
            day, pages > 1 ? "Page \(page + 1) of \(pages)" : nil, isLoved ? "Loved" : nil,
            isMissing ? "Not downloaded" : nil,
        ]
            .compactMap(\.self).joined(separator: ", ")
    }

    /// What stands under this page and not under the one they came from. The first page that
    /// they hear has the words that are in the sentence.
    static func news(on page: Int, after last: Int, of captions: [DisplayCaption]) -> String? {
        guard captions.indices.contains(page), captions.indices.contains(last) else { return nil }
        let (now, before) = (captions[page], captions[last])
        let news = [now.place == before.place ? nil : now.place, now.date == before.date ? nil : now.date]
            .compactMap(\.self)
        return news.isEmpty ? nil : news.joined(separator: ", ")
    }

    static func words(for scope: AppModel.ShareScope, pages: Int) -> String {
        scope == .post ? "Share post" : scope == .all ? "Share all" : pages > 1 ? "Share this page" : "Share"
    }

    /// Which of the two is then and which is now. See `PageCaption`.
    private func dayOfThePage(_ pages: [PlannedPage], _ page: Int) -> String? {
        guard post.archetype == .thenAndNow, pages.count > 1,
              let record = pages[page].assetIDs.first.flatMap(model.assetRecord) else { return nil }
        return SpokenDate.day(record.creationDate, timeZone: post.spokenTimeZone(of: record))
    }

    private var sentence: String {
        let media = model.mediaCounts(in: post)
        return post.caption().sentence(
            position: position, photos: media.photos, videos: media.videos
        )
    }
}

/// Whoever hears the pages and does not see them: what is said to them without being
/// asked, and where their cursor goes when a page changes under it.
@MainActor
enum Listener {
    #if DEBUG
    /// For the tests, where nobody listens: whether somebody does, and what they hear.
    static var isPretended = false
    static var heard: ((String) -> Void)?
    static var wentTo: ((NSObject) -> Void)?
    #endif

    static var isHere: Bool {
        #if DEBUG
        if isPretended { return true }
        #endif
        return UIAccessibility.isVoiceOverRunning
    }

    /// Steps from one element to the next, by ear or with a switch, and needs time to come
    /// to a button.
    static var isSlow: Bool { isHere || UIAccessibility.isSwitchControlRunning }

    /// - Parameter first: also while the element is being read that the cursor has just
    ///   been put on, which would cut anything else off.
    static func say(_ sentence: String, first: Bool = false) {
        #if DEBUG
        heard?(sentence)
        #endif
        var words = AttributedString(sentence)
        if first { words.accessibilitySpeechAnnouncementPriority = .high }
        AccessibilityNotification.Announcement(words).post()
    }

    /// How long a page takes to leave, and a menu or a question over it to close.
    static let leaving = Duration.milliseconds(600)

    /// Puts the cursor on something of a page that has just come. It is looked for until
    /// the page stands.
    static func goTo(
        in page: @escaping () -> UIView?, where isIt: @escaping (NSObject) -> Bool
    ) {
        guard isHere else { return }
        Task {
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(50))
                guard let found = page().flatMap({ element(in: $0, where: isIt) }) else { continue }
                #if DEBUG
                wentTo?(found)
                #endif
                return UIAccessibility.post(notification: .screenChanged, argument: found)
            }
        }
    }

    /// The first one that VoiceOver comes to.
    static func element(in part: NSObject, where isIt: (NSObject) -> Bool) -> NSObject? {
        guard !part.accessibilityElementsHidden, (part as? UIView)?.isHidden != true else { return nil }
        if part.isAccessibilityElement { return isIt(part) ? part : nil }
        let inside = part.accessibilityElements?.compactMap { $0 as? NSObject }
            ?? (part as? UIView)?.subviews ?? []
        for part in inside { if let found = element(in: part, where: isIt) { return found } }
        return nil
    }
}
