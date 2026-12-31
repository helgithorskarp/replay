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
    /// The page the words are of while a finger drags the pages back and forth.
    @State private var heldPage: Int?

    /// The clip that plays on the page in front of the reader.
    private var visibleVideoAssetID: String? {
        let pages = model.plannedPages(for: post)
        guard pages.indices.contains(selectedPage) else { return nil }
        return pages[selectedPage].clip {
            model.assetRecord(for: $0)?.mediaType == .video
        }
    }

    private func longest(_ words: [String]) -> String? {
        words.max { ($0.count, $0) < ($1.count, $1) }
    }

    var body: some View {
        let captions = model.captions(of: post)
        ZStack {
            PostTemplate(post: post, selectedIndex: $selectedPage, isActive: isActive)
                .onScrollPhaseChange { _, phase in
                    heldPage = phase == .tracking || phase == .interacting
                        ? heldPage ?? selectedPage : nil
                }
                .onTapGesture(count: 2, perform: love)
                // Registered after the double tap, so that a heart never also
                // turns the sound on.
                .onTapGesture(perform: tapped)
                .modifier(PostSpeech(
                    post: post,
                    position: position,
                    canHide: pager.kind == .feed,
                    isOnClip: visibleVideoAssetID != nil,
                    showOnTheEarth: { look.showOnTheEarth(post, of: pager.kind, in: model) },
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

            PostWords(post: post, page: selectedPage, heldPage: $heldPage, pager: pager)
        }
        .onChange(of: selectedPage) { if isActive { look.messages.dropHints() } }
        // The shade under every page reaches as far up as the highest words of the post.
        .environment(\.captionPlace, longest(captions.compactMap(\.place)) ?? post.caption().place)
        .environment(\.captionDate, longest(captions.map(\.date)))
        .coordinateSpace(.named(AnswersAsAButton.page))
        .background(.black)
        .clipped()
        .accessibilityElement(children: .contain)
    }

    /// Never takes a heart away: the second double tap means the same as the
    /// first. It is kept and felt at once; only the button waits for the heart
    /// that flies to it.
    private func love(at point: CGPoint) {
        guard pager.front?.id == post.id, !look.isAway else { return }
        let isNew = !model.isLiked(post)
        pager.giveHeart(point, isNew)
        if isNew { model.toggleLike(post) } else { Haptics.heart() }
    }

    /// On a clip a tap is about its sound, and the speaker comes back for a
    /// moment to show what happened. On a photograph it is about the top, which
    /// stands over every loved post, and so it is where the menu would be. The second
    /// of two taps on the earth is about neither.
    private func tapped(at point: CGPoint) {
        guard pager.isStill(), !look.isAway, !look.wasTouchedEarly else { return }
        guard visibleVideoAssetID != nil, !look.isLookedFor(at: point) else {
            guard pager.kind == .feed else { return }
            if !look.showsTop { FeedLesson.learnt(FeedLesson.hasBroughtTheTopKey) }
            look.toggleTop()
            return
        }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let post: PostSpec
    let page: Int
    @Binding var heldPage: Int?
    let pager: PagerState

    var body: some View {
        // Pages, not photographs: a page can hold several.
        let count = model.plannedPages(for: post).count
        let isSaying = pager.message(of: look) != nil
        let isAway = look.isAway && look.visit?.hasTheWords == true
        let isAsking = pager.isActive(post.id) && look.messages.current == .place
        let button = pager.caption(of: post.id)
        ZStack {
            PageCaption(
                post: post, page: heldPage ?? page, saysItsOwnDay: true,
                count: isAsking ? FeedMessage.place.words : nil
            )
                .environment(\.captionButton, button)
                .onChange(of: isAsking) { if isAsking, !reduceMotion { button.breathe() } }
                .opacity(isSaying ? 0 : 1)
                .animation(isSaying ? ReplayStyle.chrome : ReplayStyle.appearing, value: isSaying)
                // The same words stand in the same place over the earth.
                .opacity(isAway ? 0 : 1)

            if count > 1 {
                PageMarks(content: .pages(count: count, current: max(0, min(page, count - 1))))
                    .underTheFootLine()
                    .opacity(isAway ? 0 : 1)
                    .animation(ReplayStyle.appearing, value: isAway)
            }
        }
        .clearsForLooking()
        .modifier(WordsLeaveBeforeTheTop(departure: pager.departure(of: post.id)))
        // A swipe that starts on the words belongs to the pictures beneath, and
        // `CaptionPress` finds a tap.
        .allowsHitTesting(false)
        // Already in the sentence VoiceOver reads for the post.
        .accessibilityHidden(true)
    }
}

/// The two lines of one page in their place, over its photograph and over the
/// earth that takes its place.
struct PageCaption: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let post: PostSpec
    let page: Int
    /// Over the earth stands the heading of the whole post.
    var saysItsOwnDay = false
    /// What the reader has from there, or how to see it, instead of the date.
    var count: String?

    var body: some View {
        let pages = model.plannedPages(for: post)
        let page = max(0, min(page, pages.count - 1))
        let glass = model.devicePage
        let foot = pages.indices.contains(page)
            ? pages[page].pictures(on: glass).foot(on: glass) : nil
        // The stored words were written in one calendar; these are the same
        // facts in the reader's.
        let captions = saysItsOwnDay ? model.captions(of: post) : []
        let caption = captions.indices.contains(page) ? captions[page] : post.caption()
        let date = dateOfThePage(pages, page) ?? caption.date
        PostCaption(
            place: caption.place, date: date, count: count,
            places: Set(captions.map(\.place)).count > 1
                ? Set(captions.compactMap(\.place)).sorted() : []
        )
        .environment(\.captionPlace, caption.place)
        .environment(\.picturesFoot, foot)
        .animation(ReplayStyle.appearing, value: count)
        .animation(reduceMotion ? nil : ReplayStyle.appearing, value: [caption.place, date])
    }

    /// Then and now are the one post whose pages are two different days, and
    /// which is which is the whole point of it.
    private func dateOfThePage(_ pages: [PlannedPage], _ page: Int) -> String? {
        guard post.archetype == .thenAndNow, pages.count > 1,
              let id = pages[page].assetIDs.first,
              let record = model.assetRecord(for: id) else { return nil }
        return SpokenDate.day(
            record.creationDate, timeZone: post.spokenTimeZone(of: record)
        )
    }
}
