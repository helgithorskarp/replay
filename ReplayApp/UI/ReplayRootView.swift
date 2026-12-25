import AVFoundation
import Photos
import ReplayCore
import SwiftUI

struct ReplayRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            screen
                .allowsHitTesting(!model.isArriving)
                .accessibilityHidden(model.isArriving)
            // On top of the first post until its photographs are drawn, and
            // then it dissolves into them.
            if model.isWaiting {
                // Below and not over: the wait screen draws to its edges.
                VStack(spacing: 0) {
                    IndexingView()
                    StorageNotice()
                        .padding(.horizontal, ReplayStyle.margin)
                        // This screen does not scroll, and at the largest
                        // sizes the notice alone would fill a small one.
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }
                .background(.black)
                .transition(.asymmetric(insertion: .identity, removal: .opacity))
                .zIndex(1)
            }
        }
        .animation(
            reduceMotion ? ReplayStyle.reducedMotion : ReplayStyle.arrival,
            value: model.isWaiting
        )
        .sensoryFeedback(.success, trigger: model.isArriving) { was, now in was && !now }
        // The globe dissolving is all that says it otherwise. VoiceOver says
        // these words and then goes to the new screen.
        .onChange(of: model.isArriving) { was, now in
            guard was, !now else { return }
            UIAccessibility.post(
                notification: .screenChanged, argument: "Your feed is ready."
            )
        }
        .preferredColorScheme(.dark)
        .keepsItsColours()
        #if DEBUG
        // Only the inspector's export fails out loud like this.
        .alert(
            "Replay couldn’t finish that",
            isPresented: Binding(
                get: { model.presentedError != nil },
                set: { if !$0 { model.presentedError = nil } }
            ),
            actions: {
                Button("OK", role: .cancel) { model.presentedError = nil }
            },
            message: {
                Text(model.presentedError ?? "")
            }
        )
        #endif
    }

    private var screen: some View {
        Group {
            switch model.phase {
            case .restoring:
                LaunchPlaceholder()
            case .needsPermission:
                PhotoPermissionView()
            case .permissionDenied:
                PermissionDeniedView()
            case .indexing:
                Color.black.ignoresSafeArea()
            case .ready, .emptyLibrary:
                FeedView()
            case let .failed(message):
                FailureView(message: message)
            }
        }
    }
}

// MARK: - Shared

/// The mark at the point and the size it has in the feed, so launch, the wait
/// and the first post are one screen on which only the picture changes.
struct Wordmark: View {
    var body: some View {
        Text("Replay")
            .font(ReplayStyle.wordmark)
            .tracking(ReplayStyle.wordmarkTracking)
            .foregroundStyle(ReplayStyle.ink)
            .shadow(color: .black.opacity(0.85), radius: 2)
            .shadow(color: .black.opacity(0.7), radius: 7, y: 2)
            .accessibilityAddTraits(.isHeader)
            .frame(height: ReplayStyle.button)
            .padding(.leading, ReplayStyle.margin)
            .padding(.top, ReplayStyle.headerTop)
    }
}

/// A photograph of the library while the reader waits. Nobody has measured yet
/// what a crop of it would lose, so it stands whole on its own ground.
private struct ShowcaseImage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var displayScale
    let assetID: String
    /// How far above a post's caption the words over it reach.
    let captionLift: CGFloat
    @State private var image: UIImage?
    /// Which photograph the displayed layers belong to. The view persists across
    /// asset changes, and the old photograph stays until the next one has arrived,
    /// so the two cross-dissolve without passing through black.
    @State private var shownAssetID: String?
    @State private var token: UUID?
    @State private var generation = UUID()
    @State private var lastSize: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                if let image {
                    ZStack(alignment: .topLeading) {
                        PageGround(color: ground)
                        PlacedPicture(
                            place: PicturePlace(
                                whole: image.size, page: proxy.size, scale: displayScale
                            ),
                            page: proxy.size, captionLift: captionLift
                        ) {
                            Image(uiImage: image).resizable()
                        }
                    }
                    .id(shownAssetID)
                    .transition(.opacity)
                }
            }
            .onAppear {
                lastSize = proxy.size
                request(size: proxy.size)
            }
            .onChange(of: assetID) {
                request(size: lastSize == .zero ? proxy.size : lastSize)
            }
            .onDisappear {
                model.photoLibrary.cancelImageRequest(token)
                token = nil
                generation = UUID()
                image = nil
                shownAssetID = nil
            }
        }
        .accessibilityHidden(true)
    }

    private var ground: PlateColor {
        .derived(
            from: [shownAssetID.flatMap { model.visionSignals[$0]?.meanLinearRGB }]
                .compactMap { $0 }
        )
    }

    private func request(size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        let requestGeneration = UUID()
        let requestedID = assetID
        generation = requestGeneration
        model.photoLibrary.cancelImageRequest(token)
        token = model.photoLibrary.requestDisplayImage(
            assetID: requestedID,
            targetSize: CGSize(
                width: size.width * displayScale,
                height: size.height * displayScale
            ),
            contentMode: .aspectFit
        ) { delivery in
            guard generation == requestGeneration,
                  delivery.requestedAssetID == requestedID
            else { return }
            // The cross-dissolve starts here, when the pixels exist. A second delivery
            // for the same asset (degraded, then final) keeps its identity and sharpens in
            // place with no fade.
            withAnimation(.easeInOut(duration: 0.9)) {
                shownAssetID = requestedID
                image = delivery.image
            }
        } unavailable: {}
    }
}

// MARK: - Launch

private struct LaunchPlaceholder: View {
    var body: some View {
        Wordmark()
            .frame(
                maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading
            )
            .background(.black)
            .ignoresSafeArea()
    }
}

// MARK: - Intro sample posts

private enum IntroDesign {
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
private struct PhotoPermissionView: View {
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

/// One frame of a page: a photo, or a clip with its poster underneath.
private struct IntroFrame: Identifiable {
    let id: Int
    let poster: String
    var player: AVPlayer?
    /// Where the subject stands from left to right, in a picture that fills the
    /// phone. Nil for one that would lose somebody, and stands whole.
    var subject: Double?
}

/// A bundled picture and the colour of the ground it stands on.
private struct IntroPicture {
    let image: UIImage
    let ground: PlateColor

    /// Only the colours are kept. The pictures are the system's to drop once
    /// the intro is over.
    @MainActor private static var grounds: [String: PlateColor] = [:]

    @MainActor static func named(_ name: String) -> IntroPicture? {
        guard let image = UIImage(named: name) else { return nil }
        if let ground = grounds[name] { return IntroPicture(image: image, ground: ground) }
        let mean = image.cgImage.flatMap(VisionAdapter.meanLinearRGB(of:))
        let ground = PlateColor.derived(from: [mean].compactMap { $0 })
        grounds[name] = ground
        return IntroPicture(image: image, ground: ground)
    }
}

/// One feed page at real size, made of the feed's own parts. A day of several
/// pictures pages sideways under `CarouselSegments`, as it does in the feed. The
/// header is not drawn here because the intro pins one above the pager.
private struct IntroFeedPage: View {
    let frames: [IntroFrame]
    let date: String
    let place: String
    let size: CGSize
    /// From the bottom of the screen up to the caption's last baseline.
    let bottomInset: CGFloat
    /// Owned by the page above so it can tell which frame is showing — a clip
    /// buried at frame two must not be heard while frame one is on screen.
    @Binding var selected: Int
    @State private var scrolledFrameID: Int? = 0
    /// There is no feed yet to keep it in, but a tap is answered.
    @State private var isLiked = false

    private var captionLift: CGFloat { bottomInset - ReplayStyle.captionFloor }

    var body: some View {
        ZStack {
            Color.black

            if frames.count == 1 {
                IntroFrameView(frame: frames[0], size: size, captionLift: captionLift)
            } else {
                // Driven by `scrollPosition`, as `PostTemplate` drives the feed's own
                // carousel. An index derived from the raw offset can follow a passing layout
                // value to frame two before anyone has touched the page.
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(frames) { frame in
                            IntroFrameView(
                                frame: frame, size: size, captionLift: captionLift
                            )
                            .id(frame.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollIndicators(.hidden)
                .scrollPosition(id: $scrolledFrameID)
                .onChange(of: scrolledFrameID) { _, id in
                    guard let id else { return }
                    withAnimation(.easeInOut(duration: 0.3)) { selected = id }
                }
            }

            VStack(spacing: 0) {
                if frames.count > 1 {
                    CarouselSegments(selectedIndex: selected, count: frames.count)
                        .padding(.horizontal, ReplayStyle.margin)
                        .padding(.top, ReplayStyle.positionBar)
                        .allowsHitTesting(false)
                }

                Spacer(minLength: 24)

                HStack(alignment: .bottom, spacing: 14) {
                    FeedPostCopy(place: place, date: date)
                        .allowsHitTesting(false)

                    FeedActionButton(
                        label: "Love",
                        systemImage: isLiked ? "heart.fill" : "heart",
                        tint: isLiked ? ReplayStyle.liked : ReplayStyle.ink
                    ) {
                        isLiked.toggle()
                    }
                    // It saves nothing, so it is not offered as if it did.
                    .accessibilityHidden(true)
                }
                .padding(.horizontal, ReplayStyle.margin)
                .padding(.bottom, bottomInset)
            }
            .foregroundStyle(.white)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}

private struct IntroFrameView: View {
    let frame: IntroFrame
    let size: CGSize
    let captionLift: CGFloat
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let picture = IntroPicture.named(frame.poster)
        ZStack(alignment: .topLeading) {
            PageGround(color: picture?.ground ?? .neutral)

            // The poster is under the player, so a clip never opens on a hole.
            if let picture {
                PlacedPicture(
                    place: place(of: picture.image), page: size, captionLift: captionLift
                ) {
                    Image(uiImage: picture.image).resizable()
                    if let player = frame.player { ClipView(player: player) }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private func place(of image: UIImage) -> PicturePlace {
        let aspect = image.size.width / max(1, image.size.height)
        let share = size.width / max(1, size.height) / aspect
        guard let subject = frame.subject, share < 1 else {
            return PicturePlace(whole: image.size, page: size, scale: displayScale)
        }
        return PicturePlace(
            picture: PagePicture(
                assetID: frame.poster, x: 0, y: 0,
                width: size.width, height: size.height,
                crop: NormalizedRect(
                    x: min(max(0, subject - share / 2), 1 - share), y: 0,
                    width: share, height: 1
                )
            ),
            page: size, scale: displayScale
        )
    }
}

/// A page whose single frame is a looping clip, silent until tapped. The tap,
/// the badge and the hint are the feed's own sound language, and the clip
/// pauses when swiped off screen the way every feed video does.
private struct IntroVideoPage: View {
    let asset: String
    let poster: String
    let date: String
    let place: String
    let size: CGSize
    let bottomInset: CGFloat
    let isActive: Bool
    @Environment(AppModel.self) private var model
    @State private var player: AVPlayer?
    @State private var clipTaps = 0
    @State private var frameIndex = 0

    var body: some View {
        ZStack {
            IntroFeedPage(
                frames: [.init(id: 0, poster: poster, player: player, subject: 0.5)],
                date: date,
                place: place,
                size: size,
                bottomInset: bottomInset,
                selected: $frameIndex
            )

            ClipSoundBadge(
                clipID: isActive ? asset : nil,
                hasSound: player != nil,
                isHeard: model.playback.areSamplesHeard,
                isWaiting: model.playback.isClipWaiting,
                taps: clipTaps,
                hintInset: bottomInset + 86
            )
        }
        // Behind the chrome, not over it: the buttons and the header consume
        // their own presses, so only a tap on the photograph itself reaches
        // this gesture.
        .contentShape(Rectangle())
        .onTapGesture {
            model.toggleSampleSound()
            clipTaps += 1
        }
        .introClip(asset, player: $player, isShowing: isActive)
        .accessibilityLabel("\(place), \(date). Sample video")
        .accessibilityHint("Turns its sound on or off")
        .accessibilityAddTraits(.isButton)
    }
}

/// The Kyoto day: a kayak clip and the lake, paged sideways under the
/// feed's segment indicator, as a post of several frames.
private struct IntroLakePage: View {
    let size: CGSize
    let bottomInset: CGFloat
    let isActive: Bool
    @Environment(AppModel.self) private var model
    @State private var player: AVPlayer?
    @State private var clipTaps = 0
    @State private var frameIndex = 0

    /// The clip is frame two. It runs only while that frame and this page are on
    /// screen, so its sound never plays over the still photograph.
    private var clipShouldPlay: Bool { isActive && frameIndex == 1 }

    var body: some View {
        IntroFeedPage(
            frames: [
                .init(id: 0, poster: "IntroLakeKayak", subject: 0.5),
                .init(id: 1, poster: "IntroLakePoster", player: player, subject: 0.55),
                .init(id: 2, poster: "IntroLakeLake", subject: 0.4),
            ],
            date: IntroDesign.day(2025, 6, 14),
            place: "Kyoto",
            size: size,
            bottomInset: bottomInset,
            selected: $frameIndex
        )
        .contentShape(Rectangle())
        .onTapGesture {
            guard clipShouldPlay else { return }
            model.toggleSampleSound()
            clipTaps += 1
        }
        .overlay {
            ClipSoundBadge(
                clipID: clipShouldPlay ? "IntroLake" : nil,
                hasSound: player != nil,
                isHeard: model.playback.areSamplesHeard,
                isWaiting: model.playback.isClipWaiting,
                taps: clipTaps,
                hintInset: bottomInset + 86
            )
        }
        .introClip("IntroLake", player: $player, isShowing: clipShouldPlay)
    }
}

/// One of the intro's bundled clips: made when its page appears, started from
/// its first frame when the page is in front of the reader, and heard only if
/// `PlaybackController` says so.
private struct IntroClip: ViewModifier {
    @Environment(AppModel.self) private var model
    let resource: String
    @Binding var player: AVPlayer?
    let isShowing: Bool
    @State private var looper: AVPlayerLooper?

    func body(content: Content) -> some View {
        content
            .task {
                guard player == nil,
                      let url = Bundle.main.url(
                          forResource: resource, withExtension: "m4v"
                      )
                else { return }
                // Before the wait below, during which the page may turn.
                if isShowing { model.playback.showSample(resource) }
                let queue = AVQueuePlayer()
                await model.playback.addSample(
                    queue, id: resource, ceiling: IntroDesign.sampleVolume
                )
                guard !Task.isCancelled else { return }
                looper = AVPlayerLooper(
                    player: queue, templateItem: AVPlayerItem(url: url)
                )
                player = queue
            }
            .onChange(of: isShowing) { _, showing in
                guard showing else {
                    model.playback.hideSample(resource)
                    return
                }
                player?.seek(to: .zero)
                model.playback.showSample(resource)
            }
            .onDisappear {
                model.playback.removeSample(resource)
                player = nil
                looper = nil
            }
    }
}

private extension View {
    func introClip(
        _ resource: String, player: Binding<AVPlayer?>, isShowing: Bool
    ) -> some View {
        modifier(IntroClip(resource: resource, player: player, isShowing: isShowing))
    }
}

/// A photo-only post that owns its carousel position.
private struct IntroPhotoPage: View {
    let frames: [IntroFrame]
    let date: String
    let place: String
    let size: CGSize
    let bottomInset: CGFloat
    @State private var frameIndex = 0

    var body: some View {
        IntroFeedPage(
            frames: frames,
            date: date,
            place: place,
            size: size,
            bottomInset: bottomInset,
            selected: $frameIndex
        )
    }
}

private struct PermissionDeniedView: View {
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var model

    /// `.restricted` is not `.denied`: Screen Time or a device-management profile
    /// bars photo access, and it cannot be granted from the app's page in Settings.
    /// Both statuses land on this screen, so each needs its own words.
    private var isRestricted: Bool { model.photoAuthorization == .restricted }

    var body: some View {
        GeometryReader { screen in
            MessageScreen(
                title: isRestricted
                    ? "Photo access is blocked on this iPhone."
                    : "Replay needs your photos.",
                detail: isRestricted
                    ? "To change it, open Settings, Screen Time, Content & Privacy Restrictions, then Photos."
                    : "In Settings, tap Photos, then Full Access. You can also pick only some photos.",
                action: isRestricted ? nil : .init("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                },
                safeAreaInsets: screen.safeAreaInsets
            )
            // In here: outside, the reader would be told there is no safe area,
            // and the button would stand lower than on the feed's own pages.
            .overlay(alignment: .topLeading) { Wordmark() }
            .ignoresSafeArea()
        }
    }
}

// MARK: - Indexing

// The wait screen: one point of light per photograph, on a sky of date against
// time of day, or on a globe when the roll has places. A point brightens once
// Vision has looked at it, and each post takes a turn and marks the horizon.
// The GPU and Neural Engine belong to the scoring pass, so it stays cheap:
// equatable `Canvas` layers, motion by transforms, opacity and masks, no blur
// filters, and at most one full-size photograph resident.

/// One photograph, placed in the sky.
///
/// The position carries meaning: `x` is where the frame sits in the library's
/// timeline and `y` its time of day, so the same roll always draws the same sky.
private struct SkyStar {
    let id: String
    let x: CGFloat
    let y: CGFloat
    let radius: CGFloat
    let alpha: Double
    /// 0 = the far plane (small, faint, drifts least). 1 = the near plane.
    let plane: Int
    /// Vision has looked at this photograph.
    var lit: Bool = false
}

private struct SkyPlanes {
    var far: [SkyStar] = []
    var near: [SkyStar] = []
}

private struct SkyField {
    var stars: [SkyStar] = []
    var first: Date?
    var last: Date?
    /// The true roll size, which is what gets printed. `stars` may be an
    /// even sample of it — see `Sky.maxPoints`.
    var total = 0
    var hasPhotos = false
    var hasVideos = false
    var origin: Double = 0
    var span: Double = 1
}

private enum Sky {
    /// The most points drawn. A larger roll is sampled evenly across time, so the
    /// shape of its distribution survives. The printed count is always the true one.
    static let maxPoints = 900
    /// How much of the screen's height the sky occupies. The rest belongs
    /// to the readout and the horizon.
    static let band = GlobeStage.band

    /// A stable hash, so that re-rendering never reshuffles the stars.
    static func fraction(_ id: String, salt: UInt64) -> Double {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325 ^ salt
        for byte in id.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3
        }
        return Double(hash % 10_000) / 10_000
    }

    static func build(from records: [AssetRecord]) -> SkyField {
        var field = SkyField()
        guard !records.isEmpty else { return field }
        let sorted = records.sorted { $0.creationDate < $1.creationDate }
        field.total = sorted.count
        field.hasPhotos = sorted.contains { $0.mediaType != .video }
        field.hasVideos = sorted.contains { $0.mediaType == .video }
        field.first = sorted.first?.creationDate
        field.last = sorted.last?.creationDate
        field.origin = sorted[0].creationDate.timeIntervalSinceReferenceDate
        field.span = max(
            sorted[sorted.count - 1].creationDate.timeIntervalSinceReferenceDate
                - field.origin,
            1
        )

        let step = max(1, sorted.count / maxPoints)
        var stars: [SkyStar] = []
        stars.reserveCapacity(min(sorted.count, maxPoints) + 1)
        var index = 0
        while index < sorted.count {
            stars.append(star(for: sorted[index], in: field))
            index += step
        }
        field.stars = stars
        return field
    }

    /// `x` is the date across the library's whole span. `y` is the time of day, in
    /// the zone the photograph was taken, running from 4am at the top to 4am at the
    /// bottom. The frames of one occasion are therefore neighbours on both axes.
    static func star(for record: AssetRecord, in field: SkyField) -> SkyStar {
        let time =
            (record.creationDate.timeIntervalSinceReferenceDate - field.origin)
            / field.span
        // A hair of jitter on each axis, so a burst shot inside one minute
        // reads as a tight knot of light rather than one overdrawn dot.
        let jitter = (fraction(record.stableID, salt: 7) - 0.5) * 0.012
        let grade = fraction(record.stableID, salt: 41)
        let plane = grade > 0.74 ? 1 : 0

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone =
            record.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current
        let parts = calendar.dateComponents([.hour, .minute], from: record.creationDate)
        let hour = Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60
        // 04:00 sits at the top; the day runs down the screen.
        let dayFraction = (hour - 4 + 24).truncatingRemainder(dividingBy: 24) / 24
        let settle = (fraction(record.stableID, salt: 19) - 0.5) * 0.03

        return SkyStar(
            id: record.stableID,
            x: CGFloat(min(max(time + jitter, 0), 1)),
            y: 0.055 + 0.9 * CGFloat(min(max(dayFraction + settle, 0), 1)),
            radius: plane == 1
                ? 1.45 + CGFloat(grade - 0.74) * 2.2
                : 0.7 + CGFloat(grade) * 0.75,
            alpha: plane == 1 ? 0.46 + grade * 0.2 : 0.2 + grade * 0.2,
            plane: plane
        )
    }

    static func split(_ stars: [SkyStar]) -> SkyPlanes {
        SkyPlanes(
            far: stars.filter { $0.plane == 0 },
            near: stars.filter { $0.plane == 1 }
        )
    }

    /// Where a moment sits on the screen's time axis.
    static func position(of date: Date, in field: SkyField) -> CGFloat {
        let time =
            (date.timeIntervalSinceReferenceDate - field.origin) / field.span
        return CGFloat(min(max(time, 0), 1))
    }
}

/// The curve of the world, low across the bottom. The line shows how far the pass
/// has got (a real fraction, or nothing while there is none), and the points on
/// it are the stories found, each at its date on the same time axis as the sky.
private enum Horizon {
    static let inset = ReplayStyle.margin
    static let rise: CGFloat = 21
    /// The band the arc is drawn into, so its `Canvas` backing store stays
    /// a sliver instead of a screen.
    static let bandHeight: CGFloat = rise + 34
    static let bandBaseline: CGFloat = rise + 8

    static func point(_ time: CGFloat, width: CGFloat, baseline: CGFloat) -> CGPoint {
        let unit = min(max(time, 0), 1)
        return CGPoint(
            x: inset + (width - inset * 2) * unit,
            y: baseline - rise * 4 * unit * (1 - unit)
        )
    }

    static func path(width: CGFloat, baseline: CGFloat) -> Path {
        var path = Path()
        let steps = 64
        for step in 0...steps {
            let next = point(
                CGFloat(step) / CGFloat(steps),
                width: width,
                baseline: baseline
            )
            if step == 0 { path.move(to: next) } else { path.addLine(to: next) }
        }
        return path
    }
}

/// The wait before a first feed: the globe, the number of photographs, and one
/// line that says how long it still takes. It goes when the first chapter is
/// ready (`AppModel.makeFirstChapter`).
private struct IndexingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The sky.
    @State private var field = SkyField()
    @State private var planes = SkyPlanes()
    @State private var skyGeneration = 0
    @State private var builtAssetCount = -1
    @State private var litBucket = -1

    // The cold open.
    @State private var wordmarkIn = false
    @State private var horizonDrawn = false
    @State private var skyIn = false
    @State private var sweep: CGFloat = 0
    @State private var sweepDone = false
    @State private var rollCount = 0

    // One story's turn.
    @State private var story: Story?
    @State private var celebrated: Set<String> = []
    @State private var shownFrames: Set<String> = []
    @State private var figureDrawn = false
    @State private var converged = false
    @State private var ignited = false
    @State private var flareDecay = false
    @State private var heroAsset: String?
    @State private var heroUp = false
    @State private var heroPush = false
    @State private var lightFell = false

    // The horizon's catalogue of found stories.
    @State private var markers: [CGFloat] = []
    @State private var markerGeneration = 0

    // When enough of the roll is located (a share of this roll, see `updateStage`),
    // the sky band becomes a globe: photographs at their coordinates, places
    // glowing, and each story flown to before it opens. Otherwise the screen keeps
    // the sky.
    private enum StageMode { case sky, globe }
    @State private var stageMode: StageMode = .sky
    @State private var globe = GlobeModel()
    @State private var lastFlownPlace: StoryPlace?
    /// The last places visited, newest first, at most two. The tour avoids them
    /// when it can, so a roll with two places does not ping-pong.
    @State private var recentPlaces: [StoryPlace] = []

    /// The camera aims at the stage's centre, so that is where a photograph opens
    /// out of the globe.
    private static let globeCentreY = 0.5 + GlobeStage.drop / Sky.band

    /// One found story, resolved into the geometry that presents it.
    private struct Story {
        let postID: String
        /// Unit positions inside the sky band, at the frames' date and time of day.
        let members: [CGPoint]
        /// The same figure enlarged around its own centre. The frames of one
        /// occasion form a knot too small to read at true scale.
        let figure: [CGPoint]
        let centre: CGPoint
        /// Where this story sits in the library's timeline.
        let time: CGFloat
        let hero: String?
        /// The place the story happened, when the globe is showing and a majority
        /// of its located frames agree. Held by value, because an index into the
        /// live cluster array goes stale when the roll refreshes.
        let place: StoryPlace?
    }

    struct StoryPlace {
        let latitude: Double
        let longitude: Double
    }

    private func samePlace(_ a: StoryPlace?, _ b: StoryPlace?) -> Bool {
        guard let a, let b else { return false }
        return ReplayGeography.distanceKilometers(
            from: Coordinate(latitude: a.latitude, longitude: a.longitude),
            to: Coordinate(latitude: b.latitude, longitude: b.longitude)
        ) <= 60
    }

    // MARK: Safety

    /// This screen is full-bleed and slow, the worst place to surface a frame the
    /// pipeline should not have kept, such as a banking app photographed off a
    /// screen. The bar to appear is therefore higher than the bar to be in the feed.
    /// A story with nothing that clears it takes its turn without a photograph.
    /// This filters only the display, not the feed. The sky shows no pixels, so it
    /// needs no filter.
    private func isSafeToShowcase(_ id: String) -> Bool {
        #if targetEnvironment(simulator)
        // Compiled only for the simulator, for recording demos: its fabricated
        // signals can never pass this check, so a synthetic demo roll may opt in
        // through the environment.
        if ProcessInfo.processInfo.environment["REPLAY_DEMO_SHOWCASE"] == "1" {
            return model.assetRecord(for: id)?.isScreenshot != true
        }
        #endif
        if model.assetRecord(for: id)?.isScreenshot == true { return false }
        guard model.isReadAndClear(id) else { return false }
        guard let signal = model.visionSignals[id] else { return false }
        if signal.isUtility { return false }
        // Text covering the frame is how Core already recognises a screen, a
        // document or a receipt — the same geometry, never the words.
        if let coverage = signal.textRegionCoverage, coverage > 0.04 { return false }
        var faces = signal.faceRects
        #if targetEnvironment(simulator)
        // Simulator only, because it guards against fabricated signals. A device
        // always produces a real text coverage and real face rects, and a
        // persisted signal without the coverage field decodes as nil there, so
        // these rules would only reject real memories.
        // The simulator's fallback invents a scene label, invents a face for some
        // frames (always the same rect) and cannot detect text, so here invented
        // evidence counts for nothing and unknown text coverage disqualifies.
        faces.removeAll {
            $0.x == 0.35 && $0.y == 0.3 && $0.width == 0.22 && $0.height == 0.24
        }
        if signal.textRegionCoverage == nil, faces.isEmpty {
            return false
        }
        #endif
        // Something has to be in it: a person, or a scene Vision could name.
        return !faces.isEmpty || !signal.sceneLabels.isEmpty
    }

    // MARK: Readout

    private var spanYears: (first: String, last: String)? {
        guard let first = field.first, let last = field.last else { return nil }
        let style = Date.FormatStyle.dateTime.year()
        return (first.formatted(style), last.formatted(style))
    }

    var body: some View {
        // Measured inside the safe area and drawn over all of it, so that the
        // clock and the home bar are known and not guessed at.
        GeometryReader { proxy in
            let safe = proxy.safeAreaInsets
            let size = CGSize(
                width: proxy.size.width + safe.leading + safe.trailing,
                height: proxy.size.height + safe.top + safe.bottom
            )
            let bandHeight = size.height * Sky.band
            let safeBottom = max(safe.bottom, 20)
            let baseline = size.height - (safeBottom + 34)
            // The count stands higher than a caption does, and the dark under
            // it has to reach as far.
            let captionLift = readoutFloor(safeBottom) + 51 - ReplayStyle.captionFloor

            ZStack {
                Color.black

                if stageMode == .globe {
                    GlobeStage(
                        model: globe,
                        shown: skyIn,
                        resting: heroUp,
                        still: reduceMotion
                    )
                    .frame(width: size.width, height: bandHeight)
                    .frame(maxHeight: .infinity, alignment: .top)
                    // Down toward the true middle of the screen — the earth
                    // is the subject, not a header.
                    .offset(y: size.height * GlobeStage.drop)
                    .transition(.opacity)
                } else {
                    ConstellationSky(
                        planes: planes,
                        generation: skyGeneration,
                        still: reduceMotion
                    )
                    .frame(width: size.width, height: bandHeight)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .opacity(skyIn ? 1 : 0)
                    .modifier(SweepReveal(progress: sweep, finished: sweepDone))
                    .transition(.opacity)
                }

                // The type stands on the sky as it stands on a photograph.
                PageShades(captionLift: captionLift)

                ignition(size: size, bandHeight: bandHeight)

                // It is there only for its own turn: between stories nothing
                // full-size stays resident while the pass is using memory.
                if let heroAsset, let story {
                    let showcase = ShowcaseImage(
                        assetID: heroAsset, captionLift: captionLift
                    )
                        // The push is anchored where the photograph was born, so it goes on
                        // expanding away from its own ignition.
                        .scaleEffect(
                            heroPush ? 1.075 : 1.012,
                            anchor: UnitPoint(
                                x: story.centre.x,
                                y: story.centre.y * Sky.band
                            )
                        )
                    if stageMode == .globe {
                        // On the globe the photograph opens out of the place the camera
                        // just landed on, from a 22pt disc to the screen, and closes back
                        // into it before the light falls to the horizon.
                        showcase
                            .mask {
                                // With Reduce Motion it only fades.
                                let isOpen = heroUp || reduceMotion
                                Circle()
                                    .frame(
                                        width: isOpen ? size.height * 2.4 : 22,
                                        height: isOpen ? size.height * 2.4 : 22
                                    )
                                    .position(
                                        x: story.centre.x * size.width,
                                        y: story.centre.y * bandHeight
                                    )
                            }
                            .opacity(heroUp ? 1 : 0)
                    } else {
                        showcase
                            .opacity(heroUp ? 1 : 0)
                    }
                }

                fallingLight(size: size, bandHeight: bandHeight, baseline: baseline)

                horizon(size: size, baseline: baseline)

                topChrome

                readout(safeBottom: safeBottom)
            }
            .frame(width: size.width, height: size.height)
            .ignoresSafeArea()
        }
        .task { await keepSkyCurrent() }
        .task { await run() }
        .onChange(of: model.isArriving) {
            // A small library is ready before the number has counted up to it.
            withAnimation(.smooth(duration: 0.3)) {
                skyIn = true
                rollCount = max(rollCount, field.total)
                // Whatever the globe was showing goes back into it: only post
                // one is there to dissolve into.
                heroUp = false
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            field.total > 0
                ? "\(library). \(model.waitLine.text)"
                : model.waitLine.text
        )
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// The number on screen with its noun, for a reader who cannot see it.
    private var library: String {
        AppModel.counted(
            field.total, photos: field.hasPhotos, videos: field.hasVideos
        )
    }

    // MARK: The ignition

    @ViewBuilder
    private func ignition(size: CGSize, bandHeight: CGFloat) -> some View {
        if let story {
            let centre = CGPoint(
                x: story.centre.x * size.width,
                y: story.centre.y * bandHeight
            )
            let homes = story.members.map {
                CGPoint(x: $0.x * size.width, y: $0.y * bandHeight)
            }
            let opened = story.figure.map {
                CGPoint(x: $0.x * size.width, y: $0.y * bandHeight)
            }
            ZStack {
                // A line through the story's frames in the order taken, traced
                // with `Path.trim`. Bare moving dots against a sky of dots do
                // not read; the line does.
                ConstellationFigure(points: opened, drawn: figureDrawn)
                    .opacity(converged ? 0 : 1)
                    .animation(.easeOut(duration: 0.45), value: converged)

                // The frames lift out of the sky, hold as the figure, then pull
                // together. Each property has its own timing through stacked
                // `.animation(_:value:)`.
                ForEach(Array(homes.enumerated()), id: \.offset) { index, home in
                    ZStack {
                        Circle().fill(.white.opacity(0.15)).frame(width: 13, height: 13)
                        Circle().fill(.white).frame(width: 3.6, height: 3.6)
                    }
                    // With Reduce Motion the figure fades in and out in place.
                    .position(
                        reduceMotion
                            ? opened[index]
                            : converged ? centre : (figureDrawn ? opened[index] : home)
                    )
                    .animation(
                        reduceMotion
                            ? .easeOut(duration: 0.35)
                            : .spring(duration: 1.0, bounce: 0.16)
                                .delay(Double(index) * 0.045),
                        value: figureDrawn
                    )
                    .animation(
                        reduceMotion
                            ? .easeOut(duration: 0.35)
                            : .spring(duration: 1.05, bounce: 0.14)
                                .delay(Double(index) * 0.035),
                        value: converged
                    )
                    .opacity(ignited ? 0 : (figureDrawn ? 1 : 0))
                    .animation(.easeOut(duration: 0.45), value: ignited)
                    .animation(.easeOut(duration: 0.5), value: figureDrawn)
                }

                // Ignition. A radial gradient blooming and decaying, and a
                // ring leaving it — transform and opacity only.
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                .white.opacity(0.95),
                                .white.opacity(0.28),
                                .white.opacity(0),
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: 65
                        )
                    )
                    .frame(width: 130, height: 130)
                    .scaleEffect(reduceMotion ? 1 : flareDecay ? 2.9 : (ignited ? 1 : 0.1))
                    .opacity(ignited && !flareDecay ? 1 : 0)
                    .position(centre)

                Circle()
                    .stroke(.white.opacity(0.5), lineWidth: 1)
                    .frame(width: 130, height: 130)
                    .scaleEffect(reduceMotion ? 1 : flareDecay ? 1.85 : (ignited ? 0.3 : 0.04))
                    .opacity(ignited && !flareDecay ? 0.9 : 0)
                    .position(centre)
            }
            .allowsHitTesting(false)
            .opacity(heroUp ? 0 : 1)
        }
    }

    // MARK: The light that falls to the horizon

    @ViewBuilder
    private func fallingLight(size: CGSize, bandHeight: CGFloat, baseline: CGFloat) -> some View {
        // With Reduce Motion nothing falls: the mark on the horizon appears.
        if let story, ignited, !reduceMotion {
            let from = CGPoint(
                x: story.centre.x * size.width,
                y: story.centre.y * bandHeight
            )
            let to = Horizon.point(story.time, width: size.width, baseline: baseline)
            ZStack {
                Circle().fill(.white.opacity(0.13)).frame(width: 15, height: 15)
                Circle().fill(.white).frame(width: 3.4, height: 3.4)
            }
            .position(lightFell ? to : from)
            .opacity(heroUp ? 0 : (lightFell ? 1 : 0.85))
            .allowsHitTesting(false)
        }
    }

    // MARK: The horizon

    @ViewBuilder
    private func horizon(size: CGSize, baseline: CGFloat) -> some View {
        ZStack {
            HorizonLine(
                width: size.width,
                progress: model.indexingProgress,
                drawn: horizonDrawn
            )
            .equatable()
            MarkerLayer(
                width: size.width,
                markers: markers,
                generation: markerGeneration
            )
            .equatable()
        }
        .frame(width: size.width, height: Horizon.bandHeight)
        .position(
            x: size.width / 2,
            y: baseline - Horizon.bandBaseline + Horizon.bandHeight / 2
        )
        .overlay(alignment: .bottom) {
            if let spanYears {
                HStack {
                    Text(spanYears.first)
                    Spacer()
                    // One year is said once.
                    if spanYears.last != spanYears.first { Text(spanYears.last) }
                }
                .font(ReplayStyle.small)
                .monospacedDigit()
                .foregroundStyle(ReplayStyle.quietInk)
                // Any larger and they stand on the line.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .padding(.horizontal, ReplayStyle.margin)
                .padding(.bottom, safeYearInset)
                .opacity(skyIn ? 1 : 0)
            }
        }
        .allowsHitTesting(false)
    }

    /// Keeps the years clear of the home indicator.
    private var safeYearInset: CGFloat { 12 }

    // MARK: Chrome

    @ViewBuilder
    private var topChrome: some View {
        Wordmark()
            .opacity(wordmarkIn ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// From the bottom of the screen up to the foot of the words.
    private func readoutFloor(_ safeBottom: CGFloat) -> CGFloat {
        safeBottom + 34 + Horizon.rise + 34
    }

    /// How many photographs there are, and under it one line about the wait.
    private func readout(safeBottom: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(rollCount.formatted())
                .font(.system(size: 66, weight: .semibold).width(.compressed))
                .monospacedDigit()
                .tracking(-1.4)
                .foregroundStyle(ReplayStyle.ink)
                .contentTransition(.numericText(value: Double(rollCount)))
                .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
                .opacity(skyIn ? 1 : 0)

            // The old line has gone before the new one comes, so that two
            // sentences never lie on top of each other.
            ZStack(alignment: .topLeading) {
                Text(model.waitLine.text)
                    .font(ReplayStyle.body)
                    .foregroundStyle(ReplayStyle.secondInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.6), radius: 4)
                    .id(model.waitLine.text)
                    .transition(.asymmetric(
                        insertion: .opacity.animation(ReplayStyle.chrome.delay(0.15)),
                        removal: .opacity.animation(ReplayStyle.chrome)
                    ))
            }
            .animation(ReplayStyle.chrome, value: model.waitLine)
            .opacity(wordmarkIn ? 1 : 0)
        }
        .padding(.horizontal, ReplayStyle.margin)
        .padding(.bottom, readoutFloor(safeBottom))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    // MARK: Keeping the sky true

    /// Rebuilds the field when the roll changes and re-lights it as Vision gets
    /// through it. The lit set is bucketed, one redraw per 1/120th of the library,
    /// because a redraw is the only real cost this screen has.
    private func keepSkyCurrent() async {
        while !Task.isCancelled {
            let assets = model.indexedAssets
            if assets.count != builtAssetCount {
                builtAssetCount = assets.count
                var next = Sky.build(from: assets)
                light(&next)
                field = next
                planes = Sky.split(next.stars)
                skyGeneration += 1
                litBucket = model.visionSignals.count / litStep
                if sweepDone { rollCount = next.total }
                updateStage(with: assets)
            } else {
                let bucket = model.visionSignals.count / litStep
                if bucket != litBucket {
                    litBucket = bucket
                    light(&field)
                    planes = Sky.split(field.stars)
                    skyGeneration += 1
                    if stageMode == .globe {
                        globe.updateLit(signals: model.visionSignals)
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(450))
        }
    }

    /// Runs again whenever the roll's size changes. The stage may move from sky to
    /// globe as the roll arrives. It never moves back, and never during a story's
    /// turn, because a turn's geometry belongs to the stage that built it.
    private func updateStage(with assets: [AssetRecord]) {
        guard !assets.isEmpty else { return }
        if stageMode == .globe {
            globe.updateStars(records: assets)
            globe.updateLit(signals: model.visionSignals)
            return
        }
        guard story == nil else { return }
        let located = assets.lazy.filter {
            $0.coordinate.map(ReplayGeography.isValid) == true
        }.count
        guard assets.count >= 40,
              Double(located) >= Double(assets.count) * 0.2
        else { return }
        globe.updateStars(records: assets)
        guard globe.clusters.count >= 3 else { return }
        globe.loadLandDots()
        globe.globeAlpha = 1
        globe.updateLit(signals: model.visionSignals)
        withAnimation(.easeInOut(duration: 1.4)) {
            stageMode = .globe
        }
    }

    private var litStep: Int { max(3, builtAssetCount / 120) }

    private func light(_ field: inout SkyField) {
        let signals = model.visionSignals
        for index in field.stars.indices {
            field.stars[index].lit = signals[field.stars[index].id] != nil
        }
    }

    // MARK: The sequence

    private func run() async {
        withAnimation(.smooth(duration: 0.9)) { wordmarkIn = true }
        try? await Task.sleep(for: .milliseconds(280))
        guard !Task.isCancelled else { return }

        // The horizon draws itself before anything about the library is known.
        withAnimation(.easeInOut(duration: reduceMotion ? 0.4 : 2.0)) {
            horizonDrawn = true
        }

        // The roll arrives and becomes a sky.
        while !Task.isCancelled, field.total == 0 {
            try? await Task.sleep(for: .milliseconds(160))
        }
        guard !Task.isCancelled else { return }
        revealSky()
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 500 : 3000))

        // The stories, one at a time, for as long as the wait takes.
        while !Task.isCancelled {
            guard var next = nextStory() else {
                try? await Task.sleep(for: .milliseconds(320))
                continue
            }
            // Do not fly straight back to the place just left. If the only story
            // on offer would, wait a moment for discovery to offer another.
            if stageMode == .globe, samePlace(next.place, lastFlownPlace) {
                try? await Task.sleep(for: .milliseconds(2800))
                guard !Task.isCancelled else { return }
                if let fresher = nextStory() { next = fresher }
            }
            await present(next)
        }
    }

    private func revealSky() {
        guard field.total > 0 else { return }
        if reduceMotion {
            sweep = 1
            sweepDone = true
            rollCount = field.total
            withAnimation(.easeOut(duration: 0.7)) { skyIn = true }
            return
        }
        withAnimation(.easeOut(duration: 0.4)) { skyIn = true }
        withAnimation(.timingCurve(0.22, 0.68, 0.16, 1, duration: 2.8)) { sweep = 1 }
        Task { @MainActor in
            let steps = 18
            for step in 1...steps {
                try? await Task.sleep(for: .milliseconds(140))
                guard !Task.isCancelled else { return }
                let eased = pow(Double(step) / Double(steps), 0.7)
                withAnimation(.smooth(duration: 0.3)) {
                    rollCount = max(rollCount, Int(Double(field.total) * eased))
                }
            }
            withAnimation(.smooth(duration: 0.45)) { rollCount = field.total }
            sweepDone = true
        }
    }

    private func nextStory() -> Story? {
        guard field.total > 0 else { return nil }
        if stageMode == .globe {
            // Order of preference: a place not among the last two, then any
            // place but the last one, then a story with no place, and only then
            // a return to the last place.
            var notLastPlace: Story?
            var placeless: Story?
            var returnTrip: Story?
            var scanned = 0
            for post in model.formingPosts where !celebrated.contains(post.id) {
                guard let built = build(post) else {
                    celebrated.insert(post.id)
                    continue
                }
                if let place = built.place {
                    if !recentPlaces.contains(where: { samePlace($0, place) }) {
                        return built
                    }
                    if !samePlace(place, lastFlownPlace) {
                        if notLastPlace == nil { notLastPlace = built }
                    } else if returnTrip == nil {
                        returnTrip = built
                    }
                } else if placeless == nil {
                    placeless = built
                }
                // Scan far enough that a run of stories from one region does not
                // hide the variety further down.
                scanned += 1
                if scanned >= 40 { break }
            }
            // A story with a place outranks one without, even a return trip.
            return notLastPlace ?? returnTrip ?? placeless
        }
        for post in model.formingPosts where !celebrated.contains(post.id) {
            if let built = build(post) { return built }
            celebrated.insert(post.id)
        }
        return nil
    }

    private func build(_ post: PostSpec) -> Story? {
        let records = post.orderedAssetIDs.compactMap { model.assetRecord(for: $0) }
        guard !records.isEmpty else { return nil }
        if stageMode == .globe { return buildGlobeStory(post, records: records) }
        // At most twelve points: the figure sketches the story, it does not
        // list it.
        let members = records.prefix(12).map { record -> CGPoint in
            let star = Sky.star(for: record, in: field)
            return CGPoint(x: star.x, y: star.y)
        }
        let trueCentre = CGPoint(
            x: members.map(\.x).reduce(0, +) / CGFloat(members.count),
            y: members.map(\.y).reduce(0, +) / CGFloat(members.count)
        )
        // Open the knot out to a readable size, keeping its own proportions,
        // and pull the whole figure inboard if it would fall off an edge.
        let reachX = members.map { abs($0.x - trueCentre.x) }.max() ?? 0
        let reachY = members.map { abs($0.y - trueCentre.y) }.max() ?? 0
        let magnify = min(
            8,
            max(
                1.8,
                min(
                    reachX > 0.0005 ? 0.17 / reachX : 8,
                    reachY > 0.0005 ? 0.21 / reachY : 8
                )
            )
        )
        let centre = CGPoint(
            x: min(max(trueCentre.x, 0.24), 0.76),
            y: min(max(trueCentre.y, 0.26), 0.78)
        )
        let figure = members.map { member in
            CGPoint(
                x: centre.x + (member.x - trueCentre.x) * magnify,
                y: centre.y + (member.y - trueCentre.y) * magnify
            )
        }
        let anchor = records[records.count / 2]
        let hero = post.orderedAssetIDs
            .filter { isSafeToShowcase($0) && !shownFrames.contains($0) }
            .max {
                (model.visionSignals[$0]?.aestheticScore ?? 0)
                    < (model.visionSignals[$1]?.aestheticScore ?? 0)
            }
        return Story(
            postID: post.id,
            members: members,
            figure: figure,
            centre: centre,
            time: Sky.position(of: anchor.creationDate, in: field),
            hero: hero,
            place: nil
        )
    }

    /// A story's turn on the globe. It gets a flight only if it has a photograph
    /// that may be shown, at least half its frames are located and most of those
    /// fall in one place. Otherwise it has no flight, and only its mark on the
    /// horizon is added.
    private func buildGlobeStory(_ post: PostSpec, records: [AssetRecord]) -> Story? {
        let hero = post.orderedAssetIDs
            .filter { isSafeToShowcase($0) && !shownFrames.contains($0) }
            .max {
                (model.visionSignals[$0]?.aestheticScore ?? 0)
                    < (model.visionSignals[$1]?.aestheticScore ?? 0)
            }
        let located = records.compactMap { record -> Coordinate? in
            guard let c = record.coordinate, ReplayGeography.isValid(c) else {
                return nil
            }
            return c
        }
        var place: StoryPlace?
        if hero != nil, !located.isEmpty, located.count * 2 >= records.count {
            // The flight goes where most of the story happened, so that one stray
            // frame, such as a stop on the road, does not veto it. An even split
            // has no place.
            var votes: [Int: Int] = [:]
            for coordinate in located {
                if let index = globe.clusterIndex(
                    near: coordinate.latitude, longitude: coordinate.longitude
                ) {
                    votes[index, default: 0] += 1
                }
            }
            if let winner = votes.max(by: { $0.value < $1.value }),
               winner.value * 2 > located.count,
               globe.clusters.indices.contains(winner.key) {
                place = StoryPlace(
                    latitude: globe.clusters[winner.key].latitude,
                    longitude: globe.clusters[winner.key].longitude
                )
            }
        }
        let anchor = records[records.count / 2]
        let time = Sky.position(of: anchor.creationDate, in: field)
        // A flown story opens at the centre of the globe's face, where the
        // flight puts its place. A story without a place stays low, at its date.
        let centre = place != nil
            ? CGPoint(x: 0.5, y: Self.globeCentreY)
            : CGPoint(x: min(max(time, 0.18), 0.82), y: 0.86)
        return Story(
            postID: post.id,
            members: [],
            figure: [],
            centre: centre,
            time: time,
            hero: hero,
            place: place
        )
    }

    private func present(_ next: Story) async {
        celebrated.insert(next.postID)
        if stageMode == .globe {
            await presentOnGlobe(next)
            return
        }
        story = next
        figureDrawn = false
        converged = false
        ignited = false
        flareDecay = false
        lightFell = false
        heroUp = false
        heroPush = false

        // Let the members render at home for one beat before anything moves,
        // otherwise the springs start from the positions they were given.
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled else { return }

        // The frames lift out of the sky and the figure is traced through
        // them, in the order they were taken.
        figureDrawn = true
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 500 : 1900))
        guard !Task.isCancelled else { return }

        // Then it pulls together. Driven by the per-view
        // `.animation(_:value:)` above, not by a transaction here.
        converged = true
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 380 : 980))
        guard !Task.isCancelled else { return }

        // Ignition is two beats, because the flare has to peak before the
        // photograph starts.
        withAnimation(.easeOut(duration: 0.22)) { ignited = true }
        try? await Task.sleep(for: .milliseconds(220))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.75)) { flareDecay = true }

        // The photograph opens out of the flare, if this story has a frame
        // that clears the showcase bar.
        if let hero = next.hero, !model.isArriving {
            heroAsset = hero
            shownFrames.insert(hero)
            model.noteOnTheGlobe(hero)
            // No spring: an overshooting opacity reads as a flicker.
            withAnimation(.easeInOut(duration: 0.9)) { heroUp = true }
            if !reduceMotion {
                withAnimation(.easeOut(duration: 5.6)) { heroPush = true }
            }
        }

        try? await Task.sleep(for: .milliseconds(next.hero == nil ? 1900 : 4600))
        guard !Task.isCancelled else { return }

        // The photograph goes, and the story's light falls to its own date on
        // the horizon — which is where it stays for the rest of the wait.
        withAnimation(.easeInOut(duration: 0.8)) { heroUp = false }
        withAnimation(
            reduceMotion ? .easeOut(duration: 0.4) : .spring(duration: 1.05, bounce: 0.2)
        ) { lightFell = true }
        try? await Task.sleep(for: .milliseconds(1050))
        guard !Task.isCancelled else { return }

        heroAsset = nil
        markers.append(next.time)
        markerGeneration += 1
        story = nil
        figureDrawn = false
        converged = false
        ignited = false
        flareDecay = false
        lightFell = false
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 1400 : 1000))
    }

    /// One story's turn on the globe: the camera flies to the story's place, the
    /// place flares, the photograph opens and the light falls to its date.
    private func presentOnGlobe(_ next: Story) async {
        story = next
        figureDrawn = false
        converged = false
        ignited = false
        flareDecay = false
        lightFell = false
        heroUp = false
        heroPush = false

        if let place = next.place {
            if reduceMotion {
                globe.cut(toLatitude: place.latitude, longitude: place.longitude)
                try? await Task.sleep(for: .milliseconds(400))
            } else {
                globe.fly(
                    toLatitude: place.latitude, longitude: place.longitude,
                    duration: 1.7
                )
                try? await Task.sleep(for: .milliseconds(1750))
            }
            guard !Task.isCancelled else { return }
            globe.flare(nearLatitude: place.latitude, longitude: place.longitude)
            lastFlownPlace = place
            recentPlaces.insert(place, at: 0)
            if recentPlaces.count > 2 { recentPlaces.removeLast() }
            // The flare belongs to a place, so a story without one has none.
            withAnimation(.easeOut(duration: 0.22)) { ignited = true }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.75)) { flareDecay = true }
        } else {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
        }

        // On the globe a photograph appears only after a flight has arrived at
        // its place.
        let showsHero = next.place != nil ? next.hero : nil
        if let hero = showsHero, !model.isArriving {
            heroAsset = hero
            shownFrames.insert(hero)
            model.noteOnTheGlobe(hero)
            withAnimation(.easeInOut(duration: 0.9)) { heroUp = true }
            if !reduceMotion {
                withAnimation(.easeOut(duration: 5.6)) { heroPush = true }
            }
        }

        try? await Task.sleep(for: .milliseconds(showsHero == nil ? 1700 : 4600))
        guard !Task.isCancelled else { return }

        withAnimation(.easeInOut(duration: 0.9)) { heroUp = false }
        if showsHero != nil {
            // Let the iris settle back into its dot before the light falls.
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
        }
        if next.place != nil {
            withAnimation(
                reduceMotion
                    ? .easeOut(duration: 0.4)
                    : .spring(duration: 1.05, bounce: 0.2)
            ) { lightFell = true }
            try? await Task.sleep(for: .milliseconds(1050))
            guard !Task.isCancelled else { return }
        }

        // The story leaves the stage BEFORE the camera pulls out, so the
        // horizon holds one dot, not a marker and a parked light together.
        heroAsset = nil
        markers.append(next.time)
        markerGeneration += 1
        story = nil
        ignited = false
        flareDecay = false
        lightFell = false
        globe.extinguishFlare()

        if next.place != nil {
            // Every flight ends the same way: a moment's stillness, then straight
            // back out to the overview.
            if reduceMotion {
                // Still mode has no spin to vary the face, so the cut back
                // out keeps supplying it.
                globe.cutToOverview(advancingBy: 30)
            } else {
                try? await Task.sleep(for: .milliseconds(550))
                guard !Task.isCancelled else { return }
                globe.flyToOverview(duration: 1.4)
                try? await Task.sleep(for: .milliseconds(1400))
            }
        }
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 1400 : 500))
    }
}

// MARK: - Sky rendering

/// Two `Canvas` planes drifting at different rates over a turning sky. All the
/// motion is transforms and opacity on rasterized layers, so it stays smooth
/// while Vision uses the GPU.
private struct ConstellationSky: View {
    let planes: SkyPlanes
    let generation: Int
    let still: Bool

    @State private var driftFar = false
    @State private var driftNear = false
    @State private var turn = false
    @State private var breatheFar = false
    @State private var breatheNear = false

    var body: some View {
        ZStack {
            StarLayer(generation: generation, stars: planes.far)
                .equatable()
                .offset(x: driftFar ? 4 : -4, y: driftFar ? -2.5 : 2.5)
                .opacity(breatheFar ? 0.78 : 1)

            StarLayer(generation: generation, stars: planes.near)
                .equatable()
                .offset(x: driftNear ? -11 : 11, y: driftNear ? 6 : -6)
                .opacity(breatheNear ? 1 : 0.84)
        }
        .rotationEffect(.degrees(turn ? 0.75 : -0.75))
        .allowsHitTesting(false)
        .task {
            guard !still else { return }
            withAnimation(.easeInOut(duration: 41).repeatForever(autoreverses: true)) {
                driftFar = true
            }
            withAnimation(.easeInOut(duration: 29).repeatForever(autoreverses: true)) {
                driftNear = true
            }
            withAnimation(.linear(duration: 130).repeatForever(autoreverses: true)) {
                turn = true
            }
            withAnimation(.easeInOut(duration: 5.3).repeatForever(autoreverses: true)) {
                breatheFar = true
            }
            withAnimation(.easeInOut(duration: 7.9).repeatForever(autoreverses: true)) {
                breatheNear = true
            }
        }
    }
}

/// One plane of the sky.
///
/// `Equatable` on an integer generation keeps this `Canvas` from redrawing on
/// every model tick while the scoring pass needs the GPU.
private struct StarLayer: View, Equatable {
    let generation: Int
    let stars: [SkyStar]

    nonisolated static func == (lhs: StarLayer, rhs: StarLayer) -> Bool {
        lhs.generation == rhs.generation
    }

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            for star in stars {
                let centre = CGPoint(x: star.x * size.width, y: star.y * size.height)
                if star.lit {
                    // The halo is a radial gradient: a blur would cost an offscreen pass
                    // per redraw, and a flat disc reads as a grey ring with a hard edge.
                    let halo = star.radius * 6.4
                    context.fill(
                        Path(
                            ellipseIn: CGRect(
                                x: centre.x - halo,
                                y: centre.y - halo,
                                width: halo * 2,
                                height: halo * 2
                            )
                        ),
                        with: .radialGradient(
                            Gradient(stops: [
                                .init(color: .white.opacity(0.32), location: 0),
                                .init(color: .white.opacity(0.09), location: 0.32),
                                .init(color: .white.opacity(0), location: 1),
                            ]),
                            center: centre,
                            startRadius: 0,
                            endRadius: halo
                        )
                    )
                }
                let radius = star.lit ? star.radius * 1.3 : star.radius
                context.fill(
                    Path(
                        ellipseIn: CGRect(
                            x: centre.x - radius,
                            y: centre.y - radius,
                            width: radius * 2,
                            height: radius * 2
                        )
                    ),
                    with: .color(
                        .white.opacity(star.lit ? min(0.98, star.alpha + 0.45) : star.alpha)
                    )
                )
            }
        }
        .allowsHitTesting(false)
    }
}

/// The line a story makes: its frames, joined in the order they were taken,
/// traced on rather than faded in. One `Path` of at most twelve points with
/// an animated `trim` — the whole beat costs a stroked polyline.
private struct ConstellationFigure: View {
    let points: [CGPoint]
    let drawn: Bool

    var body: some View {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            for point in points.dropFirst() { path.addLine(to: point) }
        }
        .trim(from: 0, to: drawn ? 1 : 0)
        .stroke(
            .white.opacity(0.42),
            style: StrokeStyle(lineWidth: 0.8, lineCap: .round, lineJoin: .round)
        )
        .animation(.easeInOut(duration: 1.15), value: drawn)
        .allowsHitTesting(false)
    }
}

/// The sky's one-time entrance, a soft wavefront from the oldest frame to the
/// newest. An offset mask animates reliably on the compositor, and it is removed
/// when the sweep is done, so no compositing pass remains.
private struct SweepReveal: ViewModifier {
    let progress: CGFloat
    let finished: Bool

    func body(content: Content) -> some View {
        if finished {
            content
        } else {
            content.mask { SweepMask(progress: progress) }
        }
    }
}

private struct SweepMask: View {
    let progress: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Color.clear
                HStack(spacing: 0) {
                    Rectangle().fill(.white).frame(width: width + 40)
                    LinearGradient(
                        colors: [.white, .white.opacity(0)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 140)
                }
                .frame(width: width + 180, alignment: .leading)
                .offset(x: (width + 180) * (progress - 1))
            }
        }
    }
}

// MARK: - Horizon rendering

private struct HorizonLine: View, Equatable {
    let width: CGFloat
    let progress: Double?
    let drawn: Bool

    nonisolated static func == (lhs: HorizonLine, rhs: HorizonLine) -> Bool {
        lhs.width == rhs.width && lhs.progress == rhs.progress
            && lhs.drawn == rhs.drawn
    }

    var body: some View {
        ZStack {
            Horizon.path(width: width, baseline: Horizon.bandBaseline)
                .trim(from: 0, to: drawn ? 1 : 0)
                .stroke(
                    .white.opacity(0.15),
                    style: StrokeStyle(lineWidth: 1, lineCap: .round)
                )

            if let progress, drawn {
                let filled = max(0.004, min(progress, 1))
                // The glow is a wider, dimmer stroke of the same path rather
                // than a shadow: a shadow is a blur pass, and this line
                // re-renders every time real progress moves.
                Horizon.path(width: width, baseline: Horizon.bandBaseline)
                    .trim(from: 0, to: filled)
                    .stroke(
                        .white.opacity(0.16),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round)
                    )
                Horizon.path(width: width, baseline: Horizon.bandBaseline)
                    .trim(from: 0, to: filled)
                    .stroke(
                        .white.opacity(0.9),
                        style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
                    )
            }
        }
        .animation(.easeInOut(duration: 2.0), value: drawn)
        .animation(.smooth(duration: 0.7), value: progress)
        .allowsHitTesting(false)
    }
}

/// The catalogue: one point of light per story found, standing at its date.
private struct MarkerLayer: View, Equatable {
    let width: CGFloat
    let markers: [CGFloat]
    let generation: Int

    nonisolated static func == (lhs: MarkerLayer, rhs: MarkerLayer) -> Bool {
        lhs.generation == rhs.generation && lhs.width == rhs.width
    }

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            for marker in markers.suffix(140) {
                let point = Horizon.point(
                    marker,
                    width: size.width,
                    baseline: Horizon.bandBaseline
                )
                context.fill(
                    Path(CGRect(x: point.x - 0.5, y: point.y - 9, width: 1, height: 9)),
                    with: .linearGradient(
                        Gradient(colors: [.white.opacity(0), .white.opacity(0.42)]),
                        startPoint: CGPoint(x: point.x, y: point.y - 9),
                        endPoint: CGPoint(x: point.x, y: point.y)
                    )
                )
                context.fill(
                    Path(
                        ellipseIn: CGRect(
                            x: point.x - 5, y: point.y - 5, width: 10, height: 10
                        )
                    ),
                    with: .color(.white.opacity(0.13))
                )
                context.fill(
                    Path(
                        ellipseIn: CGRect(
                            x: point.x - 1.7, y: point.y - 1.7, width: 3.4, height: 3.4
                        )
                    ),
                    with: .color(.white.opacity(0.95))
                )
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Failure

/// The same page as every other screen with something to say.
private struct FailureView: View {
    @Environment(AppModel.self) private var model
    let message: String

    var body: some View {
        GeometryReader { screen in
            MessageScreen(
                title: "Replay couldn’t open your feed.",
                detail: "\(message) Your photos are not affected.",
                // Leaves this screen at once, so a second tap finds nothing.
                action: .init("Try again") {
                    Task { await model.retryAfterFailure() }
                },
                safeAreaInsets: screen.safeAreaInsets
            )
            .overlay(alignment: .topLeading) { Wordmark() }
            .ignoresSafeArea()
        }
    }
}
