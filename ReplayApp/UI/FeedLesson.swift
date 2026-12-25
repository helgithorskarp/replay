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
    @AppStorage(hasTurnedAPageKey) private var hasTurnedAPage = false
    @AppStorage(hasTurnedSidewaysKey) private var hasTurnedSideways = false
    @AppStorage(hasHeldKey) private var hasHeld = false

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
            .onChange(of: page) { hasTurnedSideways = true }
            .onChange(of: look.isHolding) { _, isHolding in
                if isActive, isHolding { hasHeld = true }
            }
    }

    private func teach() async {
        let pages = model.plannedPages(for: post)
        if !hasTurnedAPage {
            await teachSwipingUp()
        } else if pages.count > 1, page == 0, !hasTurnedSideways, !reduceMotion {
            guard await look.rest(for: .seconds(2)) else { return }
            _ = await pager.nudge(.horizontal)
            if !Task.isCancelled { hasTurnedSideways = true }
        } else if position >= 6, !hasHeld, pages.indices.contains(page),
                  Self.hidesPartOfItself(
                      pages[page].pictures(pageWidth: 440, pageHeight: 956)
                  ) {
            guard await look.rest(for: .seconds(4)) else { return }
            hasHeld = true
            look.messages.say(.hold)
            defer { look.messages.withdraw(.hold) }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    /// The page shows it first. The words follow for somebody who still has not
    /// moved, and come back now and then until they do.
    private func teachSwipingUp() async {
        guard await look.rest(for: .seconds(2.5)) else { return }
        if !reduceMotion {
            _ = await pager.nudge(.vertical)
            guard await look.rest(for: .seconds(2)) else { return }
        }
        defer { look.messages.withdraw(.swipe) }
        while !Task.isCancelled, !hasTurnedAPage {
            look.messages.say(.swipe)
            guard (try? await Task.sleep(for: .seconds(15))) != nil else { return }
        }
    }

    /// A picture alone on its page with more than a tenth of it cut away.
    static func hidesPartOfItself(_ pictures: [PagePicture]) -> Bool {
        guard pictures.count == 1, let crop = pictures.first?.crop else { return false }
        return crop.width * crop.height < 0.9
    }
}
