import ReplayCore
import SwiftUI

/// The feed teaches by moving, one thing on a page and each thing once: the
/// first post lifts and shows the next one beneath it, the first post with
/// several pages slides and shows the second. A finger on the glass ends it, and
/// whoever has done it by themselves is never shown.
struct FeedLesson: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(FeedLook.self) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// VoiceOver says in its own words how to go on from every post.
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    static let hasTurnedAPageKey = "replay.hasTurnedAPage"
    static let hasTurnedSidewaysKey = "replay.hasTurnedSideways"
    static let hasHeldKey = "replay.hasHeld"
    static let hasBroughtTheTopKey = "replay.hasBroughtTheTop"
    static let hasSeenAPlaceKey = "replay.hasSeenAPlace"

    private static func knows(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
    static func learnt(_ key: String) { UserDefaults.standard.set(true, forKey: key) }

    let post: PostSpec
    let position: Int
    let page: Int
    let isActive: Bool
    let pager: PagerState
    /// One thing on a post, and this post has said its own.
    @State private var hasSpoken = false

    private struct Moment: Equatable {
        let page: Int
        let isActive: Bool
    }

    func body(content: Content) -> some View {
        content
            .task(id: Moment(page: page, isActive: isActive)) {
                guard isActive, pager.kind == .feed, !voiceOver else { return }
                await teach()
            }
            .onChange(of: page) { Self.learnt(Self.hasTurnedSidewaysKey) }
            .onChange(of: look.isHolding) { _, isHolding in
                if isActive, isHolding { Self.learnt(Self.hasHeldKey) }
            }
            .onChange(of: look.messages.current) { _, message in
                if isActive, message != nil { hasSpoken = true }
            }
    }

    private func teach() async {
        // Asked after a rest and not at once: that the reader has turned a page
        // is noted a moment after the page that they turned to is here.
        let arrived = ContinuousClock.now
        guard await look.rest(for: .seconds(2), since: arrived) else { return }
        let planned = model.plannedPages(for: post)
        let pages = planned.map { $0.pictures(on: model.devicePage) }
        // On a clip a tap is about its sound.
        let isClip = planned.indices.contains(page) && planned[page].clip {
            model.assetRecord(for: $0)?.mediaType == .video
        } != nil
        // What they read the last time stands above the post they opened on, and teaches nothing.
        let position = position - model.postsAboveTheOpening
        let lesson = Self.next(on: page, of: pages, at: position) { key in
            switch key {
            // Without movement there is nothing to show.
            case Self.hasTurnedSidewaysKey: Self.knows(key) || reduceMotion
            case Self.hasBroughtTheTopKey:
                Self.knows(key) || hasSpoken || isClip || look.showsTop
            case Self.hasSeenAPlaceKey:
                Self.knows(key) || hasSpoken || isClip
                    || model.photographOnEarth(of: post, page: page) == nil
            default: Self.knows(key)
            }
        }
        switch lesson {
        case .up:
            await teachSwipingUp(since: arrived)
        case .sideways:
            _ = await pager.nudge(.horizontal)
            if !Task.isCancelled { Self.learnt(Self.hasTurnedSidewaysKey) }
            hasSpoken = true
        case .hold:
            await say(.hold, after: .seconds(4), since: arrived, once: Self.hasHeldKey)
        case .place:
            await say(.place, after: .seconds(2.5), since: arrived, once: Self.hasSeenAPlaceKey)
        case .top:
            guard await look.rest(for: .seconds(2.5), since: arrived), !look.showsTop
            else { return }
            look.messages.say(.top)
            defer { look.messages.withdraw(.top) }
            if await look.wasRead(.top) { Self.learnt(Self.hasBroughtTheTopKey) }
            // Until the top is there, or the words have been read.
            while look.messages.current == .top, !look.showsTop, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
            }
        case nil:
            break
        }
    }

    private func say(
        _ hint: FeedMessage, after rest: Duration, since arrived: ContinuousClock.Instant,
        once key: String
    ) async {
        guard await look.rest(for: rest, since: arrived) else { return }
        look.messages.say(hint)
        defer { look.messages.withdraw(hint) }
        guard await look.wasRead(hint) else { return }
        Self.learnt(key)
        try? await Task.sleep(for: .seconds(5))
    }

    /// The page shows it first. The words follow for somebody who still has not
    /// moved, and come back now and then until they do.
    private func teachSwipingUp(since arrived: ContinuousClock.Instant) async {
        guard await look.rest(for: .seconds(2.5), since: arrived) else { return }
        if !reduceMotion {
            _ = await pager.nudge(.vertical)
            guard await look.rest(for: .seconds(2)) else { return }
        }
        defer { look.messages.withdraw(.swipe) }
        while !Task.isCancelled {
            look.messages.say(.swipe)
            guard (try? await Task.sleep(for: .seconds(15))) != nil else { return }
        }
    }

    enum Lesson { case up, sideways, hold, top, place }

    /// The one thing worth showing on this page to somebody who knows this much.
    static func next(
        on page: Int, of pages: [[PagePicture]], at position: Int, knows: (String) -> Bool
    ) -> Lesson? {
        if !knows(hasTurnedAPageKey) { return .up }
        if pages.count > 1, page == 0, !knows(hasTurnedSidewaysKey) { return .sideways }
        if position >= 6, !knows(hasHeldKey), pages.indices.contains(page),
           hidesPartOfItself(pages[page]) { return .hold }
        if position >= 4, !knows(hasBroughtTheTopKey) { return .top }
        return position >= 5 && !knows(hasSeenAPlaceKey) ? .place : nil
    }

    /// A picture alone on its page with more than a tenth of it cut away, its paper aside.
    static func hidesPartOfItself(_ pictures: [PagePicture]) -> Bool {
        guard pictures.count == 1, let crop = pictures.first?.crop else { return false }
        return min(crop.width, crop.height) < 0.9 * max(crop.width, crop.height)
    }
}
