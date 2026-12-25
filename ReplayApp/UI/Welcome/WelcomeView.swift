import AVFoundation
import ReplayCore
import SwiftUI

/// What stands in front of the earth until somebody lets Replay see their photos:
/// a few words and one button.
///
/// A build that carries sample posts shows them first, filling the glass and
/// under the feed's own gesture, and the last swipe uncovers the earth. Without
/// them the welcome is that last page.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    let opening: Opening
    /// The sample posts fill the glass, and nobody sees the earth behind them.
    @Binding var isEarthCovered: Bool

    @State private var hasAppeared = false
    @State private var isAsking = false
    @State private var hasSwiped = false
    @State private var page = 0
    /// From the bottom of the glass to the top of the button.
    @State private var askHeight = ReplayStyle.pageButtonFloor + ReplayStyle.pageButton

    private let posts = SamplePost.all

    var body: some View {
        GeometryReader { glass in
            ZStack(alignment: .bottom) {
                if posts.isEmpty {
                    pitch("Your life, as a feed", below: "Replay turns your camera roll into posts.")
                        .frame(width: glass.size.width, height: glass.size.height)
                } else {
                    DarkEarth()
                }
                ask
                if !posts.isEmpty { speaker }
            }
        }
        .ignoresSafeArea()
        .opacity(hasAppeared && !isAsking ? 1 : 0)
        .allowsHitTesting(!isAsking)
        .task {
            isEarthCovered = !posts.isEmpty
            opening.waitAsTheIcon(calm: reduceMotion)
            // With nothing in front of it the earth comes first, then the words.
            if posts.isEmpty {
                await opening.appear()
                await opening.arriveAsTheIcon()
            }
            withAnimation(.smooth(duration: 0.4)) { hasAppeared = true }
        }
    }

    // MARK: The question

    private var ask: some View {
        VStack(spacing: 0) {
            Button("Make my feed", action: askForPhotos)
                .buttonStyle(WhiteButton())
                .accessibilityHint("Asks for access to your photos")
            smallPrint
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: ReplayStyle.button, alignment: .leading)
                .allowsHitTesting(false)
        }
        .padding(.bottom, ReplayStyle.pageButtonFloor - ReplayStyle.button)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { askHeight = $0 }
        .padding(.horizontal, ReplayStyle.margin)
        // Past this size the words would cover the photographs they are about.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var smallPrint: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Everything stays on this iPhone.")
            Text("Full access makes the best feed.")
        }
        .font(ReplayStyle.small)
        .foregroundStyle(ReplayStyle.secondInk)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Only the words leave. The system asks its question over a calm earth.
    private func askForPhotos() {
        guard !isAsking else { return }
        isEarthCovered = false
        withAnimation(.easeOut(duration: posts.isEmpty ? 0.25 : 0.5)) { isAsking = true }
        Task {
            if posts.isEmpty {
                try? await Task.sleep(for: .seconds(0.25))
            } else {
                await opening.arriveAsTheIcon()
            }
            await model.requestPhotoPermission()
            // Still nothing to go on with, so the words stand again.
            guard model.phase == .needsPermission else { return }
            withAnimation(ReplayStyle.reducedMotion) { isAsking = false }
        }
    }

    // MARK: The words

    /// The words over the button. Too many for the glass at the largest sizes, and
    /// then they scroll.
    private func pitch(_ title: String, below: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                headline(title)
                Text(below)
                    .font(ReplayStyle.body)
                    .foregroundStyle(ReplayStyle.secondInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .standsOnTheEarth(floor: ReplayStyle.pageWordsGap)
        }
        .defaultScrollAnchor(.bottom)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        // Without this the earth behind could not be turned.
        .scrollDisabled(!typeSize.isAccessibilitySize)
        .allowsHitTesting(typeSize.isAccessibilitySize)
        .padding(.top, ReplayStyle.headerFloor + 14)
        .padding(.bottom, askHeight)
        .background(alignment: .bottom) {
            Color.black.frame(height: askHeight)
                .allowsHitTesting(false)
        }
    }

    private func headline(_ title: String) -> some View {
        Text(title)
            .font(ReplayStyle.title)
            .tracking(ReplayStyle.titleTracking)
            .foregroundStyle(ReplayStyle.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: The samples

    private func samples(on size: CGSize) -> some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                IntroVideoPage(
                    asset: "IntroLoop",
                    poster: "IntroConcertPoster",
                    date: IntroDesign.day(2025, 5, 3),
                    place: "Lisbon",
                    size: size,
                    bottomInset: onAsk + openingHeight,
                    isActive: page == 0
                )

                // A real multi-frame day: the clip and the lake, paged
                // sideways under the feed's own segment indicator.
                IntroLakePage(size: size, bottomInset: onAsk, isActive: page == 1)

                // Three frames of one evening.
                IntroPhotoPage(
                    frames: [
                        .init(id: 0, poster: "IntroEvening"),
                        .init(id: 1, poster: "IntroEveningShot"),
                        .init(id: 2, poster: "IntroEveningAll"),
                    ],
                    date: IntroDesign.day(2025, 9, 20),
                    place: "Paris",
                    size: size,
                    bottomInset: onAsk
                )

                MessageScreen(
                    title: "Now do yours.",
                    detail: "Replay goes through your camera roll and turns it into posts like these."
                )
                .frame(width: size.width, height: size.height)
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: CGFloat.self) {
            $0.contentOffset.y
        } action: { _, now in
            // The page and not the offset: a swipe draws nothing anew.
            if size.height > 0 {
                let front = Int((now / size.height).rounded())
                if front != page { page = front }
            }
            if now > 24, !hasSwiped {
                withAnimation(ReplayStyle.reducedMotion) { hasSwiped = true }
            }
            let last = size.height * CGFloat(posts.count)
            let isCovered = now <= last - size.height + 1
            if isCovered != isEarthCovered, !isAsking { isEarthCovered = isCovered }
            if now >= last - 1 { Task { await opening.arriveAsTheIcon() } }
        }
    }

    /// All that stands on the first page, and a chevron that is gone for good
    /// after the first swipe.
    private var opener: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: "chevron.up")
                .font(ReplayStyle.capsuleGlyph)
                .foregroundStyle(ReplayStyle.ink)
                .phaseAnimator([CGFloat(1.5), -1.5]) { chevron, offset in
                    chevron.offset(y: reduceMotion ? 0 : offset)
                } animation: { _ in
                    reduceMotion ? nil : .easeInOut(duration: 1.1)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 12)
                .opacity(hasSwiped ? 0 : 1)
                .accessibilityHidden(true)
            headline("Your life, as a feed")
        }
        .padding(.horizontal, ReplayStyle.margin)
        .padding(.bottom, askHeight + ReplayStyle.pageWordsGap)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        // The thumb rests here, and a swipe that starts on words turns the page
        // like any other.
        .allowsHitTesting(false)
    }

    /// The sound of the samples, where the feed has its own. Gone on the page
    /// that has nothing to hear.
    private var speaker: some View {
        let isHeard = model.playback.areSamplesHeard
        let label = isHeard ? "Mute Replay" : "Unmute Replay"
        let symbol = isHeard ? "speaker.wave.2.fill" : "speaker.slash.fill"
        return GlassEffectContainer {
            if page < posts.count {
                Button(action: model.toggleSampleSound) {
                    Image(systemName: symbol)
                        .font(ReplayStyle.capsuleGlyph)
                        .foregroundStyle(ReplayStyle.ink)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: ReplayStyle.button, height: ReplayStyle.button)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .controlGlass(in: .circle)
                .glassEffectTransition(.materialize)
                .accessibilityLabel(label)
                .accessibilityShowsLargeContentViewer { Label(label, systemImage: symbol) }
            }
        }
        .animation(ReplayStyle.reducedMotion, value: page < posts.count)
        .padding(.top, ReplayStyle.headerTop)
        .padding(.trailing, ReplayStyle.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

/// The one white button of a page, which only stands where Replay needs something
/// from the reader. It gives a little under the finger.
private struct WhiteButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ReplayStyle.buttonLabel)
            .foregroundStyle(.black)
            .multilineTextAlignment(.center)
            .padding(.vertical, 8)
            .padding(.horizontal, ReplayStyle.margin)
            .frame(maxWidth: .infinity, minHeight: ReplayStyle.pageButton)
            .background(.white.opacity(configuration.isPressed ? 0.88 : 1), in: Capsule())
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
