import ReplayCore
import SwiftUI

/// One post of the feed: its pages, its words, and what a finger does to them.
/// The buttons at the foot and the top are pinned above the pager and do not
/// belong to it.
struct PostPage: View {
    @Environment(AppModel.self) private var model
    @Environment(FeedLook.self) private var look
    let post: PostSpec
    /// Counted from one, for VoiceOver.
    let position: Int
    let isActive: Bool
    let pager: PagerState
    @State private var selectedPage = 0
    @State private var clipTaps = 0

    /// The clip that plays on the page in front of the reader.
    private var visibleVideoAssetID: String? {
        let pages = model.plannedPages(for: post)
        guard pages.indices.contains(selectedPage) else { return nil }
        return pages[selectedPage].clip {
            model.assetRecord(for: $0)?.mediaType == .video
        }
    }

    /// Nil for every page but the one in front of the reader.
    private var hidesFaceUnderSong: Bool? {
        guard isActive else { return nil }
        let pages = model.plannedPages(for: post)
        return pages.indices.contains(selectedPage) && pages[selectedPage].hidesFaceUnderSong
    }

    var body: some View {
        ZStack {
            PostTemplate(post: post, selectedIndex: $selectedPage, isActive: isActive)
                .onTapGesture(count: 2, perform: love)
                // Registered after the double tap, so that a heart never also
                // turns the sound on.
                .onTapGesture(perform: tapped)
                .modifier(PostSpeech(
                    post: post,
                    position: position,
                    canHide: pager.kind == .feed,
                    isOnClip: visibleVideoAssetID != nil,
                    selectedPage: $selectedPage
                ))
                .modifier(SoundHint(
                    clipID: isActive ? visibleVideoAssetID : nil,
                    hasSound: model.playback.clipHasSound,
                    isHeard: model.playback.isClipHeard,
                    isWaiting: model.playback.isClipWaiting,
                    taps: clipTaps
                ) { isWorthSaying in
                    if isWorthSaying {
                        look.messages.say(.sound)
                    } else if isActive {
                        look.messages.withdraw(.sound)
                    }
                })
                .modifier(FeedLesson(
                    post: post, position: position, page: selectedPage,
                    isActive: isActive && !look.isArriving, pager: pager
                ))

            PostWords(post: post, page: selectedPage, pager: pager)
        }
        .onChange(of: hidesFaceUnderSong, initial: true) { _, isHidden in
            if let isHidden { look.faceIsUnderSong = isHidden }
        }
        .environment(\.captionPlace, post.caption().place)
        .background(.black)
        .clipped()
        .accessibilityElement(children: .contain)
    }

    /// Never takes a heart away: the second double tap means the same as the
    /// first. It is kept and felt at once; only the button waits for the heart
    /// that flies to it.
    private func love(at point: CGPoint) {
        guard pager.front?.id == post.id else { return }
        let isNew = !model.isLiked(post)
        pager.giveHeart(point, isNew)
        if isNew { model.toggleLike(post) } else { Haptics.heart() }
    }

    /// On a clip a tap is about its sound, and the speaker comes back for a
    /// moment to show what happened. On a photograph it is about the top.
    private func tapped(at _: CGPoint) {
        guard pager.isStill() else { return }
        guard visibleVideoAssetID != nil else { return look.toggleTop() }
        model.toggleClipSound()
        clipTaps += 1
        look.glanceAtTop()
    }
}

/// The two short lines over a photograph, and the marks of its pages under them.
/// They travel with the page and give their place to whatever the feed has to
/// say.
private struct PostWords: View {
    @Environment(AppModel.self) private var model
    @Environment(FeedLook.self) private var look
    let post: PostSpec
    let page: Int
    let pager: PagerState
    private let growth = CaptionGrowth()

    var body: some View {
        // Pages, not photographs: a page can hold several.
        let pages = model.plannedPages(for: post)
        let page = max(0, min(page, pages.count - 1))
        let isSaying = pager.message(of: look) != nil
        // The stored words were written in one calendar; these are the same
        // facts in the reader's.
        let caption = post.caption()
        ZStack {
            FeedPostCopy(
                place: caption.place, date: dateOfThePage(pages, page) ?? caption.date,
                isOnAPicture: isOnAPicture(pages, page)
            )
            .opacity(isSaying ? 0 : 1)
            .animation(isSaying ? ReplayStyle.chrome : ReplayStyle.appearing, value: isSaying)
            .standsAsCaption()

            if pages.count > 1 {
                PageMarks(content: .pages(count: pages.count, current: page))
                    .underTheFootLine()
            }
        }
        .clearsForLooking()
        // A swipe that starts on the words belongs to the pictures beneath.
        .allowsHitTesting(false)
        // Already in the sentence VoiceOver reads for the post.
        .accessibilityHidden(true)
    }

    private func isOnAPicture(_ pages: [PlannedPage], _ page: Int) -> Bool {
        let glass = model.devicePage
        let top = glass.captionTop - Double(growth.points(on: glass.width))
        return pages.indices.contains(page) && pages[page].pictures(on: glass).contains {
            $0.y + $0.height > top
        }
    }

    /// Then and now are the one post whose pages are two different days, and
    /// which is which is the whole point of it.
    private func dateOfThePage(_ pages: [PlannedPage], _ page: Int) -> String? {
        guard post.archetype == .thenAndNow, pages.count > 1,
              let id = pages[page].assetIDs.first,
              let record = model.assetRecord(for: id) else { return nil }
        return SpokenDate.day(
            record.creationDate,
            timeZone: record.timeZoneIdentifier.flatMap { TimeZone(identifier: $0) } ?? .current
        )
    }
}
