import AVFoundation
import Photos
import ReplayCore
import SwiftUI

enum IntroDesign {
    /// Loud enough to hear the crowd, quiet enough not to startle anybody nearby.
    static let sampleVolume: Float = 0.35
    /// Between the pinned words and whatever stands on them.
    static let gap: CGFloat = 18
    /// The three sample memories are somebody's own photographs and are not part
    /// of the public source. Without them the intro is the globe, its words and its
    /// button.
    static let hasSamples = UIImage(named: "IntroConcertPoster") != nil
    /// In the order the feed will write its own dates on this phone.
    static func day(_ year: Int, _ month: Int, _ day: Int) -> String {
        let parts = DateComponents(year: year, month: month, day: day, hour: 12)
        return SpokenDate.day(Calendar(identifier: .gregorian).date(from: parts) ?? .now)
    }
}

/// The intro is the feed. Before access is granted the app cannot read the
/// library, so three bundled memories play through the feed's own components
/// and under its own gesture. The only additions are the words and the button
/// pinned at the bottom, and a chevron that goes for good after the first swipe.
struct PhotoPermissionView: View {
    @Environment(AppModel.self) private var model
    @State private var appeared = false
    @State private var scrollOffset: CGFloat = 0
    @State private var hasSwiped = false
    /// How tall the pinned words are, which depends on the phone and on the
    /// reader's text size. The captions stand on top of them.
    @State private var askHeight: CGFloat = 150
    @State private var openingHeight: CGFloat = 80
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Which page the pager has settled on, used to start and stop the clips
    /// the way the feed starts and stops its own.
    private func page(in viewport: CGSize) -> Int {
        guard viewport.height > 0 else { return 0 }
        return Int((scrollOffset / viewport.height).rounded())
    }

    var body: some View {
        GeometryReader { viewport in
            let page = page(in: viewport.size)

            ZStack(alignment: .bottom) {
                Color.black

                if IntroDesign.hasSamples {
                    samples(size: viewport.size, page: page)
                } else {
                    GlobeWelcome(size: viewport.size)
                }

                chrome

                words(on: page, safeBottom: viewport.safeAreaInsets.bottom)
            }
        }
        .ignoresSafeArea()
        .task {
            withAnimation(.smooth(duration: 0.6)) { appeared = true }
        }
    }

    private func samples(size: CGSize, page: Int) -> some View {
        let onAsk = askHeight + IntroDesign.gap
        return ScrollView(.vertical) {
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
                    detail: "Replay goes through your camera roll and turns it into posts like these.",
                    safeAreaInsets: EdgeInsets(
                        top: 0, leading: 0, bottom: askHeight, trailing: 0
                    )
                )
                .frame(width: size.width, height: size.height)
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: CGFloat.self) {
            $0.contentOffset.y
        } action: { _, offset in
            scrollOffset = offset
            if offset > 24, !hasSwiped {
                withAnimation(ReplayStyle.reducedMotion) { hasSwiped = true }
            }
        }
    }

    /// The words and the button, which stay while the samples go by.
    private func words(on page: Int, safeBottom: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !IntroDesign.hasSamples {
                pitch
            } else if page == 0 {
                opening
                    // The thumb rests here, and a swipe that starts on
                    // words turns the page like any other.
                    .allowsHitTesting(false)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: { openingHeight = $0 }
                    .transition(.opacity)
            }
            ask
                .padding(.bottom, max(safeBottom, 20) + 8)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: { askHeight = $0 }
        }
        .padding(.horizontal, ReplayStyle.margin)
        // Past this size the words would cover the photographs they
        // are about.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .opacity(appeared ? 1 : 0)
        .animation(.smooth(duration: 0.3), value: page)
    }

    /// The feed's pinned chrome, pinned the same way: above the pager, so a
    /// swipe moves only the memory. The speaker is live: it mutes the clips,
    /// as it does in the feed, and it keeps its own taps so that pressing it
    /// never falls through to the page underneath.
    @ViewBuilder
    private var chrome: some View {
        if IntroDesign.hasSamples {
            FeedHeader(
                isMuted: !model.playback.areSamplesHeard,
                toggleMuted: model.toggleSampleSound,
                showsMenu: false
            )
            .pinnedAsHeader()
        } else {
            Wordmark()
                .frame(
                    maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading
                )
        }
    }

    private var opening: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: "chevron.up")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(ReplayStyle.ink)
                .phaseAnimator([CGFloat(3), -3]) { chevron, offset in
                    chevron.offset(y: reduceMotion ? 0 : offset)
                } animation: { _ in
                    reduceMotion ? nil : .easeInOut(duration: 1.1)
                }
                .frame(maxWidth: .infinity)
                .opacity(hasSwiped ? 0 : 1)
                .accessibilityHidden(true)

            headline
                .padding(.top, 8)
                .padding(.bottom, 14)
        }
    }

    private var headline: some View {
        Text("Your life, as a feed.")
            .font(ReplayStyle.title)
            .tracking(ReplayStyle.titleTracking)
            .foregroundStyle(ReplayStyle.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    /// The words under the globe. On a small phone they reach up over it, and
    /// the earth goes out into the dark there.
    private var pitch: some View {
        VStack(alignment: .leading, spacing: 8) {
            headline
            Text("Replay goes through your camera roll and turns it into posts.")
                .font(ReplayStyle.body)
                .foregroundStyle(ReplayStyle.secondInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom
                )
                .frame(height: 64)
                Color.black
            }
            .padding(.top, -64)
            .padding(.horizontal, -ReplayStyle.margin)
        }
        .allowsHitTesting(false)
    }

    private var ask: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                Task { await model.requestPhotoPermission() }
            } label: {
                Text("Make my feed")
                    .font(ReplayStyle.buttonLabel)
                    .foregroundStyle(.black)
                    .padding(.vertical, 15)
                    .frame(maxWidth: .infinity)
                    .background(ReplayStyle.ink, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Asks for access to your photos")

            Text("Everything happens on this iPhone. No account, no uploads. Full access makes the best feed.")
                .font(ReplayStyle.small)
                .foregroundStyle(ReplayStyle.secondInk)
                .fixedSize(horizontal: false, vertical: true)
                .allowsHitTesting(false)
        }
    }
}
