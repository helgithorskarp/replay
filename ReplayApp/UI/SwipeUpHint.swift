import SwiftUI

/// "Swipe up", for somebody who has been looking at the first post for a while
/// and does not know that there is a second one. It is gone for good with the
/// first page they turn.
///
/// It stands in the empty strip under the date, so it covers neither the
/// photograph nor the caption.
struct SwipeUpHint: View {
    static let hasTurnedAPageKey = "replay.hasTurnedAPage"
    static let patience: Duration = .seconds(2.5)

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(hasTurnedAPageKey) private var hasTurnedAPage = false
    @State private var isShown = false

    var body: some View {
        ZStack {
            if isShown, !hasTurnedAPage {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.up")
                        .phaseAnimator([CGFloat(2), -2]) { chevron, offset in
                            chevron.offset(y: reduceMotion ? 0 : offset)
                        } animation: { _ in
                            reduceMotion ? nil : .easeInOut(duration: 1.1)
                        }
                    Text("Swipe up")
                }
                .font(ReplayStyle.smallStrong)
                .foregroundStyle(ReplayStyle.ink)
                .shadow(color: .black.opacity(0.6), radius: 4)
                // The strip does not grow with the type.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.bottom, 24)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(ReplayStyle.reducedMotion, value: isShown && !hasTurnedAPage)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        // VoiceOver says how to move on in its own words on every post.
        .accessibilityHidden(true)
        .task(id: canBeSeen) {
            isShown = false
            guard canBeSeen, !hasTurnedAPage else { return }
            try? await Task.sleep(for: Self.patience)
            guard !Task.isCancelled else { return }
            isShown = true
        }
    }

    private var canBeSeen: Bool {
        model.phase == .ready && !model.isArriving && !model.posts.isEmpty
            // Loved covers the feed, and may have nothing to turn to.
            && model.lovedShelf == nil
    }
}
