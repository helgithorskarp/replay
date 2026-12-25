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

    private static func knows(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
    private static func learnt(_ key: String) { UserDefaults.standard.set(true, forKey: key) }

    let post: PostSpec
    let position: Int
    let page: Int
    let isActive: Bool
    let pager: PagerState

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
    }

    private func teach() async {
        // Asked after a rest and not at once: that the reader has turned a page
        // is noted a moment after the page that they turned to is here.
        let arrived = ContinuousClock.now
        guard await look.rest(for: .seconds(2), since: arrived) else { return }
        let pages = model.plannedPages(for: post).map { $0.pictures(on: model.devicePage) }
        let lesson = Self.next(on: page, of: pages, at: position) { key in
            // Without movement there is nothing to show.
            Self.knows(key) || (reduceMotion && key == Self.hasTurnedSidewaysKey)
        }
        switch lesson {
        case .up:
            await teachSwipingUp(since: arrived)
        case .sideways:
            _ = await pager.nudge(.horizontal)
            if !Task.isCancelled { Self.learnt(Self.hasTurnedSidewaysKey) }
        case .hold:
            guard await look.rest(for: .seconds(4), since: arrived) else { return }
            Self.learnt(Self.hasHeldKey)
            look.messages.say(.hold)
            defer { look.messages.withdraw(.hold) }
            try? await Task.sleep(for: .seconds(5))
        case nil:
            break
        }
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

    enum Lesson { case up, sideways, hold }

    /// The one thing worth showing on this page to somebody who knows this much.
    static func next(
        on page: Int, of pages: [[PagePicture]], at position: Int, knows: (String) -> Bool
    ) -> Lesson? {
        if !knows(hasTurnedAPageKey) { return .up }
        if pages.count > 1, page == 0, !knows(hasTurnedSidewaysKey) { return .sideways }
        guard position >= 6, !knows(hasHeldKey), pages.indices.contains(page),
              hidesPartOfItself(pages[page]) else { return nil }
        return .hold
    }

    /// A picture alone on its page with more than a tenth of it cut away.
    static func hidesPartOfItself(_ pictures: [PagePicture]) -> Bool {
        guard pictures.count == 1, let crop = pictures.first?.crop else { return false }
        return crop.width * crop.height < 0.9
    }
}
