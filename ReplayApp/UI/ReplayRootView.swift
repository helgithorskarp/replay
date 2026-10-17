import AVFoundation
import Photos
import ReplayCore
import SwiftUI

struct ReplayRootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.phase {
            case .restoring:
                LaunchPlaceholder()
            case .needsPermission:
                PhotoPermissionView()
            case .permissionDenied:
                PermissionDeniedView()
            case .indexing:
                IndexingView()
            case .ready, .emptyLibrary:
                FeedView()
            case let .failed(message):
                FailureView(message: message)
            }
        }
        .preferredColorScheme(.dark)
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
    }
}

// MARK: - Shared

/// One wordmark, one treatment, everywhere. Heavy SF at tight tracking: the
/// italic serif this replaces is the face an AI reaches for by default, and it
/// said nothing about a camera roll.
private struct Wordmark: View {
    var size: CGFloat = 17

    var body: some View {
        Text("Replay")
            .font(.system(size: size, weight: .heavy))
            .tracking(size * -0.032)
            .foregroundStyle(.white)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A photograph presented the way this app presents every photograph: whole and
/// uncropped, filling the screen over an ambient render of itself. A framed
/// card in the middle of the screen was the mistake — a fixed box makes every
/// aspect ratio look wrong, and the frame belonged to no visual language the
/// app actually speaks.
private struct ShowcaseImage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var displayScale
    let assetID: String
    @State private var image: UIImage?
    @State private var ambient: UIImage?
    /// Which photograph the displayed layers belong to. The view is
    /// persistent across asset changes; the OLD photograph stays on screen
    /// until the next one has actually arrived, and the two cross-dissolve
    /// directly — the swap-on-identity approach faded through the black
    /// base while the incoming image was still loading, and the loading
    /// screen visibly popped to black between every pair of photos.
    @State private var shownAssetID: String?
    @State private var token: UUID?
    @State private var generation = UUID()
    @State private var lastSize: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                if let image {
                    ZStack {
                        if let ambient {
                            Image(uiImage: ambient)
                                .resizable()
                                .scaledToFill()
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .scaleEffect(1.12)
                                .overlay(.black.opacity(0.34))
                                .clipped()
                        }
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: proxy.size.width, height: proxy.size.height)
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
                ambient = nil
                shownAssetID = nil
            }
        }
        .accessibilityHidden(true)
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
            // The cross-dissolve happens HERE, when the pixels exist — a
            // repeated delivery for the same asset (degraded then final)
            // keeps the identity and sharpens in place with no fade.
            withAnimation(.easeInOut(duration: 0.9)) {
                shownAssetID = requestedID
                image = delivery.image
            }
            Task.detached(priority: .utility) {
                let rendered = AmbientImageRenderer.render(from: delivery.image)
                await MainActor.run {
                    guard generation == requestGeneration, let rendered
                    else { return }
                    withAnimation(.easeInOut(duration: 0.6)) {
                        ambient = rendered
                    }
                }
            }
        } unavailable: {}
    }
}

// MARK: - Launch

private struct LaunchPlaceholder: View {
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Wordmark(size: 30)
        }
    }
}

// MARK: - Permission

// MARK: - Intro sample posts

/// Before access is granted the app cannot read the library, so the intro
/// ships two real memories: a sixteen-second concert clip (with its sound) and
/// a group photograph, each with its true capture date. Both are rendered full
/// bleed by the feed's own components — `AmbientImageRenderer`,
/// `AspectFitVideoView`, `FeedScrims`, `FeedHeader`, `FeedPostCopy`,
/// `FeedActionButton` — and paged with the feed's own gesture, so the intro
/// *is* the feed, not a picture of it.
private enum IntroDesign {
    /// Personal intro media is omitted from the public source distribution.
    static var hasSamples: Bool { UIImage(named: "IntroConcertPoster") != nil }

    /// Chrome insets mirroring `FeedView`'s pinned header (`safeTop + 6`) and
    /// `ProtectedOverlay`'s bottom floor.
    static let topInset: CGFloat = 65
    static let bottomInset: CGFloat = 60
    /// Loud enough to hear the crowd, quiet enough that launching the app in a
    /// room full of people is not an event.
    static let sampleVolume: Float = 0.35
}

/// The intro *is* the feed. The concert clip plays full bleed as page one —
/// tap for its sound — and a swipe up lands on the group photo, through the
/// same paging gesture the feed lives on. The only additions are the pinned
/// call-to-action at the bottom and a chevron that retires after the first
/// swipe. Nothing here is a picture of the app; it is the app, running on two
/// bundled memories.
private struct PhotoPermissionView: View {
    @Environment(AppModel.self) private var model
    @State private var appeared = false
    /// Sound is on from the first frame — a memory with its own audio muted by
    /// default is a memory half shown. It plays at `IntroDesign.sampleVolume`
    /// rather than full, so opening the app is never a shock, and the pinned
    /// speaker turns it off.
    @State private var soundOn = true
    @State private var scrollOffset: CGFloat = 0

    /// Keeps each page's caption clear of the pinned call-to-action block.
    private static let captionClearance: CGFloat = 196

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

                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        if IntroDesign.hasSamples {
                            IntroVideoPage(
                                asset: "IntroLoop",
                                poster: "IntroConcertPoster",
                                dateLine: "Jul 9, 2025  ·  1 frame",
                                place: "Levi's Stadium",
                                size: viewport.size,
                                bottomInset: Self.captionClearance,
                                soundOn: $soundOn,
                                isActive: page == 0
                            )

                            // A real multi-frame day: the clip and the lake, paged
                            // sideways under the feed's own segment indicator.
                            IntroTahoePage(
                                size: viewport.size,
                                bottomInset: Self.captionClearance,
                                soundOn: $soundOn,
                                isActive: page == 1
                            )

                            // Three frames of one evening: the posed shot, the
                            // moment it was being taken, and the whole programme.
                            IntroPhotoPage(
                                frames: [
                                    .init(id: 0, poster: "IntroStanford", player: nil),
                                    .init(id: 1, poster: "IntroStanfordShot", player: nil),
                                    .init(id: 2, poster: "IntroStanfordAll", player: nil),
                                ],
                                dateLine: "Aug 13, 2025  ·  3 frames",
                                place: "Stanford",
                                size: viewport.size,
                                bottomInset: Self.captionClearance
                            )

                        }

                        IntroEndPage(size: viewport.size, bottomInset: Self.captionClearance)
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollIndicators(.hidden)
                .onScrollGeometryChange(for: CGFloat.self) {
                    $0.contentOffset.y
                } action: { _, offset in
                    scrollOffset = offset
                }

                // The feed's pinned chrome, pinned the same way: above the
                // pager, so a swipe moves only the memory. The speaker is live
                // — it mutes the clips, which is exactly what it does in the
                // feed — and it consumes its own taps so pressing it can no
                // longer fall through to the page underneath.
                if IntroDesign.hasSamples {
                    FeedHeader(
                        isMuted: !soundOn,
                        musicLabel: nil,
                        toggleMuted: { soundOn.toggle() },
                        hidePost: {},
                        neverShowMedia: {},
                        showSettings: {}
                    )
                    .padding(.horizontal, 18)
                    .padding(.top, max(viewport.safeAreaInsets.top, 44) + 6)
                    .frame(
                        maxWidth: .infinity,
                        maxHeight: .infinity,
                        alignment: .top
                    )
                    .foregroundStyle(.white)
                } else {
                    Wordmark(size: 30)
                        .foregroundStyle(.white)
                        .padding(.top, max(viewport.safeAreaInsets.top, 44) + 6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }

                // The pinned ask. One line, one button, one fact — floating
                // over the feed like the rest of the chrome.
                VStack(alignment: .leading, spacing: 0) {
                    if IntroDesign.hasSamples && page < 3 {
                        Text("Your life, as a feed.")
                            .font(.system(size: 26, weight: .heavy))
                            .tracking(-0.9)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .accessibilityAddTraits(.isHeader)
                            .transition(.opacity)
                    }

                    Button {
                        Task { await model.requestPhotoPermission() }
                    } label: {
                        Text("Choose photos")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.white)
                    .foregroundStyle(.black)
                    .padding(.top, 14)
                    .accessibilityHint("Opens the system photo access sheet")

                    // Plain statement of fact, not a trust badge.
                    //
                    // Says "no network" no longer, because the app may pull a
                    // vision model down so captions can be written from the
                    // photographs themselves. The promise that actually matters
                    // is directional and is unchanged: nothing goes out. Naming
                    // the photos explicitly is both truer and stronger than the
                    // blanket claim it replaces.
                    Text("Your photos never leave this device. No account, no uploads, no analytics.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.top, 12)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, max(viewport.safeAreaInsets.bottom, 20) + 8)
                .background(alignment: .bottom) {
                    // A touch of extra grounding beneath the ask, on top of
                    // the page's own scrim, so the button reads over any frame.
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.55)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 260)
                    .allowsHitTesting(false)
                }
                .opacity(appeared ? 1 : 0)
                .animation(.smooth(duration: 0.3), value: page)
            }
        }
        .ignoresSafeArea()
        .task {
            withAnimation(.smooth(duration: 0.6)) { appeared = true }
        }
    }
}

/// One frame of a page: a photo, or a clip with its poster underneath.
private struct IntroFrame: Identifiable {
    let id: Int
    let poster: String
    let player: AVPlayer?
}

/// One feed page at real size: media over its own ambient render, the feed's
/// scrims, the copy block and the action rail — the real components. A
/// multi-frame day pages sideways under `CarouselSegments`, exactly as it does
/// in the feed. The header is not drawn here because the intro pins one above
/// the pager, as `FeedView` does.
private struct IntroFeedPage: View {
    let frames: [IntroFrame]
    let dateLine: String
    /// The PLACE, in the feed's own register — see `FeedPostCopy`.
    let place: String
    let size: CGSize
    var bottomInset: CGFloat = IntroDesign.bottomInset
    /// Owned by the page above so it can tell which frame is showing — a clip
    /// buried at frame two must not be heard while frame one is on screen.
    @Binding var selected: Int
    @State private var scrolledFrameID: Int? = 0
    @State private var ambient: UIImage?

    private var currentPoster: String {
        frames[min(selected, frames.count - 1)].poster
    }

    var body: some View {
        ZStack {
            Color.black

            // Ambient follows the visible frame, as it does in the feed.
            if let ambient {
                Image(uiImage: ambient)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(1.12)
                    .overlay(.black.opacity(0.30))
                    .clipped()
                    .id(currentPoster)
                    .transition(.opacity)
            }

            if frames.count == 1 {
                IntroFrameView(frame: frames[0], size: size)
            } else {
                // Driven by `scrollPosition`, the way `PostTemplate` drives the
                // feed's own carousel. Deriving the index from raw offset
                // instead let a transient layout value land the page on frame
                // two before a finger had touched it.
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(frames) { frame in
                            IntroFrameView(frame: frame, size: size)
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

            FeedScrims()

            VStack(spacing: 0) {
                if frames.count > 1 {
                    CarouselSegments(selectedIndex: selected, count: frames.count)
                        .padding(.horizontal, 18)
                        .padding(.top, IntroDesign.topInset + 46)
                        .allowsHitTesting(false)
                }

                Spacer(minLength: 24)

                HStack(alignment: .bottom, spacing: 14) {
                    FeedPostCopy(dateLine: dateLine, place: place)
                        .allowsHitTesting(false)

                    // Real buttons, inert actions: they have to consume their
                    // own taps, or a press lands on the page behind and toggles
                    // the clip's sound instead.
                    GlassEffectContainer(spacing: 14) {
                        VStack(spacing: 14) {
                            FeedActionButton(
                                label: "Like",
                                systemImage: "heart"
                            ) {}
                            FeedActionButton(
                                label: "Share",
                                systemImage: "square.and.arrow.up"
                            ) {}
                        }
                    }
                }
                .padding(.leading, 18)
                .padding(.trailing, 14)
                .padding(.bottom, bottomInset)
            }
            .foregroundStyle(.white)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: currentPoster) {
            guard let source = UIImage(named: currentPoster) else { return }
            let rendered = await Task.detached(priority: .utility) {
                AmbientImageRenderer.render(from: source)
            }.value
            ambient = rendered
        }
    }
}

private struct IntroFrameView: View {
    let frame: IntroFrame
    let size: CGSize

    var body: some View {
        ZStack {
            // The poster sits under the player so the first paint is never a
            // black hole; the player draws through the same layer class as
            // every clip in the feed.
            Image(frame.poster)
                .resizable()
                .scaledToFit()
                .frame(width: size.width, height: size.height)

            if let player = frame.player {
                AspectFitVideoView(player: player)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}

/// A page whose single frame is a looping clip, silent until tapped. The tap,
/// the badge and the hint are the feed's own sound language, and the clip
/// pauses when swiped off screen the way every feed video does.
private struct IntroVideoPage: View {
    let asset: String
    let poster: String
    let dateLine: String
    /// The PLACE, in the feed's own register — see `FeedPostCopy`.
    let place: String
    let size: CGSize
    let bottomInset: CGFloat
    @Binding var soundOn: Bool
    let isActive: Bool
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var badgeID = 0
    @State private var badgeVisible = false
    @State private var frameIndex = 0

    var body: some View {
        ZStack {
            IntroFeedPage(
                frames: [.init(id: 0, poster: poster, player: player)],
                dateLine: dateLine,
                place: place,
                size: size,
                bottomInset: bottomInset,
                selected: $frameIndex
            )

            // The same badge PostPage shows when a tap toggles a clip's audio.
            if badgeVisible {
                Image(
                    systemName: soundOn
                        ? "speaker.wave.2.fill"
                        : "speaker.slash.fill"
                )
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white)
                .padding(22)
                .background(.black.opacity(0.4), in: Circle())
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .task(id: badgeID) {
                    try? await Task.sleep(for: .milliseconds(900))
                    withAnimation(.easeOut(duration: 0.25)) {
                        badgeVisible = false
                    }
                }
            }

        }
        // Behind the chrome, not over it: the buttons and the header consume
        // their own presses, so only a tap on the photograph itself reaches
        // this gesture.
        .contentShape(Rectangle())
        .onTapGesture { toggleSound() }
        .onChange(of: isActive) { _, nowActive in
            // Swiping to the next memory pauses the clip, exactly as the feed
            // pauses any video that leaves the screen; coming back resumes it.
            if nowActive {
                player?.play()
            } else {
                player?.pause()
            }
        }
        .onChange(of: soundOn) { _, on in
            // The pinned speaker button and the tap-to-hear gesture drive the
            // same state, so every clip on the screen agrees with the icon.
            player?.isMuted = !on
        }
        .task {
            guard player == nil,
                  let url = Bundle.main.url(
                      forResource: asset,
                      withExtension: "m4v"
                  )
            else { return }
            let queue = AVQueuePlayer()
            queue.isMuted = !soundOn
            queue.volume = IntroDesign.sampleVolume
            looper = AVPlayerLooper(
                player: queue,
                templateItem: AVPlayerItem(url: url)
            )
            player = queue
            if isActive { queue.play() }
        }
        .onDisappear {
            player?.pause()
            player = nil
            looper = nil
        }
        .accessibilityLabel("\(place). Video example, tap to toggle its sound.")
        .accessibilityAddTraits(.isButton)
    }

    private func toggleSound() {
        soundOn.toggle()
        badgeID += 1
        withAnimation(.spring(duration: 0.3, bounce: 0.4)) {
            badgeVisible = true
        }
    }
}

/// The Lake Tahoe day: the kayak clip and the lake, paged sideways under the
/// feed's segment indicator — a real multi-frame post, not a single still.
private struct IntroTahoePage: View {
    let size: CGSize
    let bottomInset: CGFloat
    @Binding var soundOn: Bool
    let isActive: Bool
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var frameIndex = 0

    /// The clip is frame two. It runs only while that frame is the one on
    /// screen and the page itself is showing — otherwise its audio played over
    /// a still photograph.
    private var clipShouldPlay: Bool { isActive && frameIndex == 1 }

    var body: some View {
        IntroFeedPage(
            frames: [
                .init(id: 0, poster: "IntroTahoeKayak", player: nil),
                .init(id: 1, poster: "IntroTahoePoster", player: player),
                .init(id: 2, poster: "IntroTahoeLake", player: nil),
            ],
            dateLine: "Jul 19, 2025  ·  3 frames",
            place: "Lake Tahoe",
            size: size,
            bottomInset: bottomInset,
            selected: $frameIndex
        )
        .contentShape(Rectangle())
        .onTapGesture { soundOn.toggle() }
        .onChange(of: clipShouldPlay) { _, shouldPlay in
            if shouldPlay {
                player?.seek(to: .zero)
                player?.play()
            } else {
                player?.pause()
            }
        }
        .onChange(of: soundOn) { _, on in
            player?.isMuted = !on
        }
        .task {
            guard player == nil,
                  let url = Bundle.main.url(
                      forResource: "IntroTahoe",
                      withExtension: "m4v"
                  )
            else { return }
            let queue = AVQueuePlayer()
            queue.isMuted = !soundOn
            queue.volume = IntroDesign.sampleVolume
            looper = AVPlayerLooper(
                player: queue,
                templateItem: AVPlayerItem(url: url)
            )
            player = queue
            if clipShouldPlay { queue.play() }
        }
        .onDisappear {
            player?.pause()
            player = nil
            looper = nil
        }
    }
}

/// A photo-only post that owns its carousel position.
private struct IntroPhotoPage: View {
    let frames: [IntroFrame]
    let dateLine: String
    /// The PLACE, in the feed's own register — see `FeedPostCopy`.
    let place: String
    let size: CGSize
    let bottomInset: CGFloat
    @State private var frameIndex = 0

    var body: some View {
        IntroFeedPage(
            frames: frames,
            dateLine: dateLine,
            place: place,
            size: size,
            bottomInset: bottomInset,
            selected: $frameIndex
        )
    }
}

/// The last page: the feed's own end card, saying the samples have run out and
/// the real one is a tap away. The button that does it is already pinned below.
private struct IntroEndPage: View {
    let size: CGSize
    let bottomInset: CGFloat

    var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 0) {
                Spacer()
                // The last page hands the app over: it stops describing the
                // samples and turns to the library sitting on this phone. It
                // also stopped calling them "someone else's camera roll" —
                // they are the owner's own photographs.
                FeedEndCard(
                    title: IntroDesign.hasSamples ? "Now do yours." : "Your days. Rediscovered.",
                    detail: IntroDesign.hasSamples
                        ? "That was three days.\nThere are a few thousand more on this phone."
                        : "Turn the photos and videos already on your iPhone into a feed worth coming back to."
                )
                Spacer()
                Spacer().frame(height: bottomInset)
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

private struct PermissionDeniedView: View {
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var model

    /// `.restricted` is not `.denied`. It means photo access is barred by
    /// Screen Time or a device-management profile, and the user CANNOT grant it
    /// from Settings however many times they are sent there. Both statuses land
    /// on this screen, and telling a restricted user to "turn it on in
    /// Settings" sends them to look for a switch that is not there.
    private var isRestricted: Bool { model.photoAuthorization == .restricted }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                Text("Replay can't see\nyour photos.")
                    .font(.system(size: 36, weight: .heavy))
                    .tracking(-1.2)
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)

                Text(isRestricted
                    ? "Photo access is blocked by Screen Time or a device profile on this iPhone. It has to be allowed there before Replay can ask."
                    : "Photo access is off. Turn it on in Settings — limited access to a few albums is enough to start.")
                    .font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)

                Spacer()

                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                } label: {
                    Text(isRestricted ? "Open Screen Time settings" : "Open Settings")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                }
                .buttonStyle(.glassProminent)
                .tint(.white)
                .foregroundStyle(.black)
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 26)
        }
    }
}

// MARK: - Indexing

// =====================================================================
// THE CONSTELLATION
//
// The premise is unchanged and it was always the right one: you are not
// watching a loading screen, you are watching your feed being written.
// What changed is the SCALE at which that is shown.
//
// The old screen made that claim with one photograph every 4.6 seconds —
// about 78 frames over a pass that touches thousands. The work was
// enormous and the screen read as slow.
//
// So the roll becomes a sky. One point of light per photograph, placed at
// the moment it was taken: the horizontal axis of this entire screen is
// TIME, from the oldest frame in the library to the newest. What that
// draws is a scatter plot of a real life — thin where nothing was
// photographed, banded where something was — and it is a different
// picture for every person who opens the app.
//
// Three things then happen on that sky, and all three are real events:
//
//   1. A star is faint until Vision has actually looked at its
//      photograph, and bright afterwards. `visionSignals` is keyed per
//      asset, so this is not a proxy for progress, it IS progress, one
//      frame at a time. The sky lights up as the phone reads it.
//
//   2. When the pipeline forms a story its frames are adjacent in time,
//      so their stars are already neighbours. They pull together, ignite,
//      and the story's best frame opens out of the flare to full bleed
//      with one line of plain facts under it.
//
//   3. The photograph collapses and the story's light falls to the
//      horizon arc, landing at its true date. The arc fills with the
//      stories found, in the order your life put them.
//
// Nothing here is generated. Every number is read off the model, every
// position off a capture date, every brightness off whether a real
// analysis has run. The one thing the screen animates that it does not
// measure is the ENTRANCE of a fact it already knows — the sky sweeping
// in once, the roll count rolling up once. The fact is true before the
// animation starts, which is the line between choreography and a fake
// progress bar.
//
// COST — constraint 2, the GPU and ANE belong to the scoring pass:
//
//   * The sky is TWO `Canvas` layers (one per parallax plane) that redraw
//     only when their data changes, and are stopped from redrawing on
//     every model tick by `.equatable()` over an integer generation. The
//     lit set is bucketed so the whole pass costs ~120 redraws, not one
//     per scored asset. They are framed to the sky band (72% of height),
//     not the full screen, to keep their backing stores small.
//   * Every ambient motion — parallax drift, the sky's rotation, the
//     plane breathing, the reveal sweep, convergence, the flare, the
//     photograph's push, the falling light — is `offset` / `scaleEffect`
//     / `rotationEffect` / `opacity` / a moving mask over already
//     rasterized layers. That is Core Animation compositor work.
//   * Glow is drawn as a second wider disc at low alpha, never as a blur
//     filter, so no layer on this screen ever takes an offscreen blur
//     pass. The horizon's glow is a wider stroke of the same path for the
//     same reason.
//   * No shader, no fullscreen blur, no `TimelineView(.animation)`, no
//     `MeshGradient`, no video decode, and never more than one full-size
//     photograph resident — it is unmounted between stories.
// =====================================================================

/// One photograph, placed in the sky.
///
/// The position is not decoration. `x` is where the frame sits in the
/// library's own timeline and `y` is a stable hash of its identifier, so
/// the same roll always draws the same sky and the constellation a story
/// makes is the shape that story really has in a life.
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
    var origin: Double = 0
    var span: Double = 1
}

private enum Sky {
    /// The most points drawn. A ten-thousand frame roll is sampled down to
    /// this, evenly across time so the shape of the distribution survives;
    /// the number printed on screen is always the true count.
    static let maxPoints = 900
    /// How much of the screen's height the sky occupies. The rest belongs
    /// to the readout and the horizon.
    static let band: CGFloat = 0.72

    /// Deterministic, so a roll always draws the same sky. Not random:
    /// re-rendering must never reshuffle the stars under the reader.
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

    /// BOTH AXES ARE REAL, and that is what makes the sky a portrait of a
    /// particular life rather than noise.
    ///
    /// `x` is the date, across the library's whole span. `y` is the TIME OF
    /// DAY the photograph was taken, read in the zone it was taken in, with
    /// 4am at the top and 4am again at the bottom — so the dense middle of
    /// the sky is daylight, the thin top is early morning and the thin
    /// bottom is the small hours. A roll draws its own band.
    ///
    /// It also earns the constellation: the frames of one occasion happen on
    /// one date across a few hours, so they are genuinely neighbours in both
    /// axes, and the figure they make is the shape that afternoon really had.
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

/// The curve of the world, low across the bottom. It carries two honest
/// facts at once and they never collide: the LINE is how far the pass has
/// got (a real fraction, or nothing at all while there is no fraction to
/// report), and the POINTS on it are the stories found, each sitting at its
/// own date in the library's span — the same time axis as the sky above it.
private enum Horizon {
    static let inset: CGFloat = 26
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

/// Holds the user until the first feed is worth entering. The gate in
/// `AppModel` flips the phase to `.ready` once the opening posts are stable;
/// remaining analysis continues behind the feed and only appends.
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
    @State private var labelIn = false
    @State private var heroAsset: String?
    @State private var heroUp = false
    @State private var heroPush = false
    @State private var lightFell = false

    // The horizon's catalogue of found stories.
    @State private var markers: [CGFloat] = []
    @State private var markerGeneration = 0

    // THE GLOBE. When the roll has a geography — a relative rule, decided
    // per roll, never an absolute count — the sky band becomes the earth:
    // his photographs as stars at their true coordinates, his places
    // glowing by the days of his life spent there, and each found story
    // flown to before it opens. A roll with no geography keeps the
    // Constellation, untouched.
    private enum StageMode { case sky, globe }
    @State private var stageMode: StageMode = .sky
    @State private var globe = GlobeModel()
    @State private var lastFlownPlace: StoryPlace?
    /// The last places visited, newest first, at most two — the tour
    /// avoids ALL of them when it can, so a two-place roll doesn't
    /// ping-pong and a one-place stretch is a deliberate return, not a rut.
    @State private var recentPlaces: [StoryPlace] = []

    /// How far the earth sits below the sky band's own centre, as a
    /// fraction of screen height. The flight choreography aims the camera
    /// at the band's centre, so the story anchor shares this constant.
    private static let globeDrop: CGFloat = 0.06
    private static var globeCentreY: CGFloat { 0.5 + globeDrop / Sky.band }

    /// One found story, resolved into the geometry that presents it.
    private struct Story {
        let postID: String
        /// Unit positions, inside the sky band, where these frames actually
        /// sit — their true date and their true time of day.
        let members: [CGPoint]
        /// The same figure, opened out around its own centre so it can be
        /// seen. An occasion happens on one afternoon, so in the sky it is a
        /// knot 40pt across; drawn at true scale the constellation is a
        /// smudge. This is the star-chart move — the inset — and the shape is
        /// the story's own, only bigger.
        let figure: [CGPoint]
        let centre: CGPoint
        /// Where this story sits in the library's timeline.
        let time: CGFloat
        let words: [String]
        let hero: String?
        /// The place this story happened, when the globe is the stage and
        /// its located frames agree on one. The camera flies here. Held BY
        /// VALUE — an index into the live cluster array goes stale the
        /// moment the roll refreshes.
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

    /// This screen is full-bleed and slow — the worst possible place to
    /// surface a frame the pipeline should not have kept. A banking app
    /// photographed off a screen appeared here once with an account balance
    /// on it, so the bar to appear is deliberately higher than the bar to be
    /// in the feed, and a story with nothing that clears it ignites and
    /// takes its place on the horizon WITHOUT a photograph rather than
    /// showing one badly. This filters the display only; the feed is
    /// untouched.
    ///
    /// The sky is not covered by it and does not need to be: it shows no
    /// pixels at all, only the fact that a frame exists and when it was
    /// taken.
    private func isSafeToShowcase(_ id: String) -> Bool {
        #if targetEnvironment(simulator)
        // The recording rig's door, compiled only for the simulator: the
        // sim's fabricated signals can never clear this gate honestly, so
        // a synthetic demo roll (safe by construction) may opt in via the
        // environment. Device builds do not contain this branch.
        if ProcessInfo.processInfo.environment["REPLAY_DEMO_SHOWCASE"] == "1" {
            return model.assetRecord(for: id)?.isScreenshot != true
        }
        #endif
        if model.assetRecord(for: id)?.isScreenshot == true { return false }
        guard let signal = model.visionSignals[id] else { return false }
        if signal.isUtility { return false }
        // Text covering the frame is how Core already recognises a screen, a
        // document or a receipt — the same geometry, never the words.
        if let coverage = signal.textRegionCoverage, coverage > 0.04 { return false }
        var faces = signal.faceRects
        #if targetEnvironment(simulator)
        // Everything below is simulator-only, because it defends against
        // FABRICATED signals rather than real ones. On a device
        // `analyzeWithVision` always produces a genuine text coverage and
        // genuine face rects, so these rules would only ever reject real
        // memories there — including any signal persisted by a build that
        // predates the coverage field, which decodes as nil.
        //
        // The simulator's fallback invents a scene label from a six-word
        // vocabulary, invents a face for two frames in five (always the same
        // rect), and cannot run text detection at all. Together those let a
        // photographed banking app showcase full-bleed, so here fabricated
        // evidence counts for nothing and an unknown text coverage is
        // disqualifying.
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

    /// The screen's own vocabulary, derived from state it can verify.
    ///
    /// `model.indexingStatus` is deliberately not printed raw: it says
    /// "Writing your captions" during a stage where nothing is written by a
    /// model any more, and a screen whose whole claim is honesty cannot go
    /// on repeating a line it knows to be stale.
    private var phaseWord: String {
        // The terminal stage outranks every count: the pass is over and the
        // describer is looking at the opening posts, one by one, before the
        // feed is assembled on what it saw. This is the stretch that used to
        // read "Putting them in order" forever while giving no clue anything
        // was alive. It said "Writing your captions" until 0821, and then the
        // captions stopped being written — the stage is still real, it just
        // buys evidence now instead of words.
        if model.openingIsFinishing { return "Finishing your feed" }
        // A BAR THAT STARTS AGAIN IS NOT A LIBRARY BEING SEEN FOR THE FIRST
        // TIME. When a migration arm hands already-scored assets back to the
        // plan — new text geometry, a sidecar the index predates — a phone
        // that has been showing a feed for a week counts to two and a half
        // thousand a second time, with this screen calling it "Looking at
        // every photograph". The denominator was honest and the REASON was
        // missing. It is not a first pass and it does not happen twice, so it
        // says so, and it says ONCE: the count is zero on a first pass by
        // construction (`AppModel.libraryUpgradeAssetCount`).
        if model.libraryUpgradeAssetCount > 0 {
            return "Upgrading your library once"
        }
        if field.total == 0 { return "Reading your library" }
        let looked = model.visionSignals.count
        if looked >= field.total { return "Putting them in order" }
        return model.formingPosts.isEmpty
            ? "Looking at every photograph"
            : "Finding your stories"
    }

    private var spanYears: (first: String, last: String)? {
        guard let first = field.first, let last = field.last else { return nil }
        let style = Date.FormatStyle.dateTime.year()
        return (first.formatted(style), last.formatted(style))
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let bandHeight = size.height * Sky.band
            let safeBottom = max(proxy.safeAreaInsets.bottom, 20)
            let baseline = size.height - (safeBottom + 34)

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
                    .offset(y: size.height * Self.globeDrop)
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

                ignition(size: size, bandHeight: bandHeight)

                // Full bleed over its own ambient render, exactly as the feed
                // presents a photograph. No card, no border, no fixed box — so
                // every aspect ratio arrives looking deliberate. It is mounted
                // only for its own turn: between stories nothing full-size is
                // resident, which is what keeps this screen inside its memory
                // budget while the pass runs at 400-800 MB.
                if let heroAsset, let story {
                    let showcase = ShowcaseImage(assetID: heroAsset)
                        // The push is anchored at the point the photograph was
                        // born from, so it goes on expanding away from its own
                        // ignition instead of running one preset for every
                        // frame in the library.
                        .scaleEffect(
                            heroPush ? 1.075 : 1.012,
                            anchor: UnitPoint(
                                x: story.centre.x,
                                y: story.centre.y * Sky.band
                            )
                        )
                    if stageMode == .globe {
                        // THE IRIS. On the earth the memory is CONCRETELY its
                        // dot: the photograph opens out of the glowing place
                        // the camera just landed on — a 22pt disc becoming
                        // the screen — and collapses back into it before the
                        // light falls to the horizon. A mask over an
                        // already-rendered layer: compositor work.
                        showcase
                            .mask {
                                Circle()
                                    .frame(
                                        width: heroUp ? size.height * 2.4 : 22,
                                        height: heroUp ? size.height * 2.4 : 22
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

                // The app's own scrims, so the type survives a bright frame.
                FeedScrims()

                horizon(size: size, baseline: baseline)

                topChrome(proxy: proxy)

                readout(safeBottom: safeBottom)
            }
            .frame(width: size.width, height: size.height)
        }
        .ignoresSafeArea()
        .task { await keepSkyCurrent() }
        .task { await run() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "Building your feed. \(phaseWord). \(model.formingPosts.count) stories found so far."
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
                // THE FIGURE, DRAWN. A line through this story's frames in the
                // order they were taken, traced on with `Path.trim` — which is
                // what makes the whole beat legible. The first cut moved bare
                // dots against a sky of bare dots and nothing read at all; the
                // line is the only mark on screen that is not a point of
                // light, so the eye finds it instantly. One 12-point path.
                ConstellationFigure(points: opened, drawn: figureDrawn)
                    .opacity(converged ? 0 : 1)
                    .animation(.easeOut(duration: 0.45), value: converged)

                // The frames themselves: they lift out of the sky, hold as the
                // figure, then pull together. Per-property timing by stacked
                // `.animation(_:value:)` — the lift on one staggered spring,
                // the collapse on another, the fade into the flare on its own
                // curve, and no keyframe animator needed for any of it.
                ForEach(Array(homes.enumerated()), id: \.offset) { index, home in
                    ZStack {
                        Circle().fill(.white.opacity(0.15)).frame(width: 13, height: 13)
                        Circle().fill(.white).frame(width: 3.6, height: 3.6)
                    }
                    .position(
                        converged ? centre : (figureDrawn ? opened[index] : home)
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
                    .scaleEffect(flareDecay ? 2.9 : (ignited ? 1 : 0.1))
                    .opacity(ignited && !flareDecay ? 1 : 0)
                    .position(centre)

                Circle()
                    .stroke(.white.opacity(0.5), lineWidth: 1)
                    .frame(width: 130, height: 130)
                    .scaleEffect(flareDecay ? 1.85 : (ignited ? 0.3 : 0.04))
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
        if let story, ignited {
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
                drawn: horizonDrawn,
                // Reduce Motion holds the line at full, steady light — the
                // stage is still announced by the phase word and the prose.
                breathing: model.openingIsFinishing && !reduceMotion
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
                    Text(spanYears.last)
                }
                .font(.system(size: 9, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(.white.opacity(0.3))
                .padding(.horizontal, Horizon.inset)
                .padding(.bottom, safeYearInset)
                .opacity(skyIn ? 1 : 0)
            }
        }
        .allowsHitTesting(false)
    }

    /// Clear of the home indicator's crowding — 2pt read fine in the
    /// simulator and clipped on the phone in his hand.
    private var safeYearInset: CGFloat { 12 }

    // MARK: Chrome

    @ViewBuilder
    private func topChrome(proxy: GeometryProxy) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Wordmark()
                .shadow(color: .black.opacity(0.55), radius: 1.5)
                .shadow(color: .black.opacity(0.45), radius: 7, y: 2)

            HStack(spacing: 7) {
                Text(phaseWord.uppercased())
                    .lineLimit(1)
                    .contentTransition(.opacity)
                if model.formingPosts.count > 0 {
                    Text("·").foregroundStyle(.white.opacity(0.25))
                    Text("\(model.formingPosts.count)")
                        .monospacedDigit()
                        .contentTransition(
                            .numericText(value: Double(model.formingPosts.count))
                        )
                    Text(model.formingPosts.count == 1 ? "STORY" : "STORIES")
                }
            }
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(1.4)
            // The finishing stage steps forward: FINISHING YOUR FEED at
            // near-full white while every other phase word stays recessed —
            // "kinda really subtle" was the verdict on it whispering.
            .foregroundStyle(
                .white.opacity(model.openingIsFinishing ? 0.95 : 0.55)
            )
            .shadow(color: .black.opacity(0.5), radius: 3)
            .animation(.smooth(duration: 0.45), value: phaseWord)
            .animation(.smooth(duration: 0.4), value: model.formingPosts.count)
            .animation(.smooth(duration: 0.6), value: model.openingIsFinishing)
        }
        .opacity(wordmarkIn ? 1 : 0)
        .padding(.horizontal, 26)
        .padding(.top, max(proxy.safeAreaInsets.top, 44) + 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// One bold element and one quiet line under it, in one slot, for the
    /// whole wait.
    ///
    /// The numeral is the thesis of a camera-roll app stated in one breath —
    /// a large, specific, HIS number — set COMPRESSED against an EXPANDED
    /// caps line. That width contrast is the whole typographic idea and it
    /// costs zero GPU; the alternative escape from black-plus-one-accent
    /// would have been a hue, which the brief rightly pins shut.
    @ViewBuilder
    private func readout(safeBottom: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(rollCount.formatted())
                .font(.system(size: 66, weight: .semibold).width(.compressed))
                .monospacedDigit()
                .tracking(-1.4)
                .foregroundStyle(.white.opacity(0.97))
                .contentTransition(.numericText(value: Double(rollCount)))
                .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
                .opacity(skyIn ? 1 : 0)

            ZStack(alignment: .leading) {
                AmbientLine(looked: model.visionSignals.count)
                    .opacity(skyIn && story == nil ? 1 : 0)
                if let story {
                    WrittenLine(words: story.words, shown: labelIn, still: reduceMotion)
                }
            }
            .animation(.smooth(duration: 0.4), value: story?.postID)
            .frame(height: 15, alignment: .leading)
        }
        .padding(.horizontal, 26)
        .padding(.bottom, safeBottom + 34 + Horizon.rise + 34)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    // MARK: Keeping the sky true

    /// Rebuilds the field when the roll changes and re-lights it as Vision
    /// gets through it. The lit set is BUCKETED — one redraw per ~1/120th of
    /// the library rather than one per scored asset — because a redraw is
    /// the only real cost this screen has.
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

    /// Re-evaluated every time the roll's size moves (which stops within
    /// seconds of launch, once metadata is done). The stage may PROMOTE
    /// from sky to globe as the roll finishes arriving; it never demotes,
    /// and it never flips mid-turn — a story's beats are anchored in the
    /// stage that built it.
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

        // ACT 0 — the world draws itself, before anything about him is known.
        withAnimation(.easeInOut(duration: reduceMotion ? 0.4 : 2.0)) {
            horizonDrawn = true
        }

        // ACT 1 — the roll arrives and becomes a sky.
        while !Task.isCancelled, field.total == 0 {
            try? await Task.sleep(for: .milliseconds(160))
        }
        guard !Task.isCancelled else { return }
        revealSky()
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 500 : 3000))

        // ACT 2 — the stories, one at a time, for as long as it takes.
        while !Task.isCancelled {
            guard var next = nextStory() else {
                try? await Task.sleep(for: .milliseconds(320))
                continue
            }
            // HIS RULE: never go straight back to the place just left.
            // When the only story on offer is a return trip, the earth
            // keeps touring for a breath — discovery may hand it
            // somewhere new while it turns — and returns only if that is
            // still all there is.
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
            // The earth's turn order, in strict preference: somewhere not
            // visited in the last two stops → anywhere that isn't the
            // place just left → a quiet placeless turn → and only then a
            // return trip. Only ever reorders real stories — when
            // everything left is at one place, that place is simply where
            // his life was.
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
                // Deep enough that a region-clustered stretch of discovery
                // (an early pass is all one trip) can't hide the variety
                // that exists further down.
                scanned += 1
                if scanned >= 40 { break }
            }
            // Placed stories ALWAYS outrank placeless ones — his rule is
            // "try somewhere new, else go back", and a run of flightless
            // photo turns is neither. Placeless fills genuine gaps only.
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
        // Twelve points at most. The label prints the true frame count; the
        // constellation is a portrait of the story, not an inventory of it.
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
            words: words(for: post, anchor: anchor),
            hero: hero,
            place: nil
        )
    }

    /// A story's turn on the earth. Its place is claimed the way captions
    /// claim one: at least half the frames located, and all of them
    /// agreeing on a single place — otherwise the story has no flight
    /// and ignites low, near its own date, instead of somewhere false.
    ///
    /// A story with no SHOWABLE frame also stays grounded, whatever its
    /// geography: the flight's whole promise is a memory at the end of
    /// it, and a seven-second trip to nothing is how the wait learns to
    /// feel broken. Its label and marker still take their quiet turn.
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
            // The flight goes where MOST of the story happened. The first
            // cut required every frame to agree on one cluster, so a single
            // stray frame — a highway stop, a second town on the same day —
            // vetoed the ceremony and the photograph arrived out of nowhere,
            // flightless, which is exactly what `clusterIndex`'s own comment
            // promises against. Majority wins; a story split clean down the
            // middle stays honest and keeps the quiet placeless turn.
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
        // A flown story opens where the flight just put its place — the
        // centre of the earth's face. A placeless story keeps low, at its
        // own date on the time axis.
        let centre = place != nil
            ? CGPoint(x: 0.5, y: Self.globeCentreY)
            : CGPoint(x: min(max(time, 0.18), 0.82), y: 0.86)
        return Story(
            postID: post.id,
            members: [],
            figure: [],
            centre: centre,
            time: time,
            words: words(for: post, anchor: anchor),
            hero: hero,
            place: place
        )
    }

    /// Plain facts, in the order that makes them worth reading: where, when,
    /// how much. Nothing here is written by a model — the place name is read
    /// off the photographs' own metadata, the month off the capture date in
    /// the zone it was captured in, the count off the post itself.
    private func words(for post: PostSpec, anchor: AssetRecord) -> [String] {
        var parts: [String] = []
        if let place = post.captionInputs?.placeName?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !place.isEmpty, place.count <= 18 {
            parts.append(place.uppercased())
        }
        var style = Date.FormatStyle.dateTime.month(.wide).year()
        style.timeZone =
            anchor.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current
        parts.append(anchor.creationDate.formatted(style).uppercased())
        parts.append(
            post.orderedAssetIDs.count == 1
                ? "1 FRAME"
                : "\(post.orderedAssetIDs.count) FRAMES"
        )
        return parts
            .joined(separator: " · ")
            .split(separator: " ")
            .map(String.init)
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
        labelIn = false
        lightFell = false
        heroUp = false
        heroPush = false

        // Let the members render at home for one beat before anything moves,
        // otherwise the springs start from the positions they were given.
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled else { return }

        // The frames lift out of the sky and the figure is traced through
        // them, in the order they were taken. The label writes itself on at
        // the same moment: the facts are known the instant the story is, and
        // holding them back left a hole under the numeral for four seconds.
        figureDrawn = true
        withAnimation(.smooth(duration: 0.5)) { labelIn = true }
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 500 : 1900))
        guard !Task.isCancelled else { return }

        // Then it pulls together. Driven by the per-view
        // `.animation(_:value:)` above, not by a transaction here.
        converged = true
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 380 : 980))
        guard !Task.isCancelled else { return }

        // Ignition: bloom, then decay. Two beats rather than one keyframe
        // animator, because the flare has to peak before the photograph
        // starts and the sequencer already owns that clock.
        withAnimation(.easeOut(duration: 0.22)) { ignited = true }
        try? await Task.sleep(for: .milliseconds(220))
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.75)) { flareDecay = true }

        // The photograph opens out of the flare, if this story has a frame
        // that clears the showcase bar.
        if let hero = next.hero {
            heroAsset = hero
            shownFrames.insert(hero)
            // Linear-ish crossfade, no spring: a spring makes the opacity
            // overshoot and reads as a flicker at the swap.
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
        withAnimation(.smooth(duration: 0.45)) { labelIn = false }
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

    /// One story's turn, on the earth. The same beats as the sky's turn —
    /// label, ignition, photograph, the light falling to its date — with
    /// the figure-drawing replaced by the flight: the camera leaves the
    /// idle spin, crosses to the story's place, and the place itself
    /// flares to meet it.
    private func presentOnGlobe(_ next: Story) async {
        story = next
        figureDrawn = false
        converged = false
        ignited = false
        flareDecay = false
        labelIn = false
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
            // The bloom belongs to a PLACE. A story with no place gets its
            // label and its marker and nothing else — a flare in empty
            // space is the old sky leaking through the earth.
            withAnimation(.easeOut(duration: 0.22)) { ignited = true }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.75)) { flareDecay = true }
        } else {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
        }

        withAnimation(.smooth(duration: 0.5)) { labelIn = true }

        // NO FLIGHT, NO PHOTOGRAPH. A placeless story used to raise its hero
        // out of nowhere — no landing, no iris origin, just a picture
        // appearing ("I'm still seeing photos appear without zooming in").
        // On the earth stage the photograph is earned by the arrival; a
        // story with no arrival keeps its label and its marker only.
        let showsHero = next.place != nil ? next.hero : nil
        if let hero = showsHero {
            heroAsset = hero
            shownFrames.insert(hero)
            withAnimation(.easeInOut(duration: 0.9)) { heroUp = true }
            if !reduceMotion {
                withAnimation(.easeOut(duration: 5.6)) { heroPush = true }
            }
        }

        try? await Task.sleep(for: .milliseconds(showsHero == nil ? 1700 : 4600))
        guard !Task.isCancelled else { return }

        withAnimation(.easeInOut(duration: 0.9)) { heroUp = false }
        withAnimation(.smooth(duration: 0.45)) { labelIn = false }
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
            // HIS RULE, final form: every memory ends the same way — the
            // camera holds its genuine stillness for a breath (the state
            // machine guarantees it), then pulls STRAIGHT back out. Where
            // it goes next is the tour's decision, made from orbit.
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

/// Two `Canvas` planes, drifting at different rates over a sky that turns.
/// Everything animated here is a transform or an opacity applied to an
/// already-rasterized layer, which is why the sky can move continuously
/// while Vision owns the GPU.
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
/// `Equatable` on an integer generation is what stops this `Canvas`
/// re-rasterizing on every model tick — without it the screen would redraw
/// ~900 discs several times a second, for minutes, while the scoring pass is
/// trying to use the same GPU.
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
                    // The halo is a radial-gradient disc, never a blur filter:
                    // a blur would be an offscreen pass per redraw, and a FLAT
                    // disc at low alpha reads as a grey ring with a hard edge
                    // — which turned the first cut of this sky into polka dots.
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

/// The one-shot entrance for the sky: a soft wavefront crossing the time
/// axis, oldest frame to newest, so the roll appears in the order it was
/// lived. Built as an offset view rather than an animated gradient because
/// an offset is a compositor transform and reliably animatable — and the
/// modifier removes the mask entirely once the sweep is done, so no
/// compositing pass survives into the long middle of the wait.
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
    /// The writing stage: the lit stroke breathes — a slow luminance swell,
    /// composited as an opacity change on an existing layer, because the
    /// describer owns the GPU during exactly this stretch and a traveling
    /// shimmer would re-render the path every frame. Light, not hue: this
    /// screen's brief pins colour shut.
    let breathing: Bool

    @State private var breath = false
    @State private var sweepHead: CGFloat = 0

    nonisolated static func == (lhs: HorizonLine, rhs: HorizonLine) -> Bool {
        lhs.width == rhs.width && lhs.progress == rhs.progress
            && lhs.drawn == rhs.drawn && lhs.breathing == rhs.breathing
    }

    var body: some View {
        ZStack {
            Horizon.path(width: width, baseline: Horizon.bandBaseline)
                .trim(from: 0, to: drawn ? 1 : 0)
                .stroke(
                    .white.opacity(0.15),
                    style: StrokeStyle(lineWidth: 1, lineCap: .round)
                )

            // The non-streamed path clears `progress` before its caption
            // stage; the pass is complete there, so the writing stage
            // breathes a full line rather than no line.
            if let progress = progress ?? (breathing ? 1.0 : nil), drawn {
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
                    .opacity(breathing ? (breath ? 1 : 0.4) : 1)
                Horizon.path(width: width, baseline: Horizon.bandBaseline)
                    .trim(from: 0, to: filled)
                    .stroke(
                        .white.opacity(0.9),
                        style: StrokeStyle(lineWidth: 1.4, lineCap: .round)
                    )
                    .opacity(breathing ? (breath ? 1 : 0.55) : 1)
            }

            // THE LIGHT RUNS THE LINE. A short bright window sweeping the
            // whole arc end to end, over the breathing base — the
            // unmistakable mode change the first cut's quiet breathing
            // failed to be ("some sick animation that says something is
            // happening NOW"). Costs a sliver-band redraw per frame, paid
            // only during the writing stage; Reduce Motion never enters
            // here (the call site passes breathing: false).
            if breathing, drawn {
                Horizon.path(width: width, baseline: Horizon.bandBaseline)
                    .trim(from: max(0, sweepHead - 0.13), to: min(sweepHead, 1))
                    .stroke(
                        .white.opacity(0.85),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                    )
            }
        }
        .animation(.easeInOut(duration: 2.0), value: drawn)
        .animation(.smooth(duration: 0.7), value: progress)
        .animation(
            breathing
                ? .easeInOut(duration: 2.6).repeatForever(autoreverses: true)
                : .easeOut(duration: 0.6),
            value: breath
        )
        .onChange(of: breathing, initial: true) { _, active in
            breath = active
            if active {
                sweepHead = 0
                withAnimation(
                    .linear(duration: 2.4).repeatForever(autoreverses: false)
                ) {
                    sweepHead = 1.13
                }
            } else {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { sweepHead = 0 }
            }
        }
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

// MARK: - Type

/// What the screen says between stories. The unit label for the numeral
/// above it, and then — the moment there is one — a real count of the
/// photographs the phone has actually looked at, rolling rather than
/// swapping, which is the labor illusion compressed into a glyph.
private struct AmbientLine: View {
    let looked: Int

    var body: some View {
        HStack(spacing: 0) {
            Text("FRAMES")
            if looked > 0 {
                Text("  ·  ").foregroundStyle(.white.opacity(0.3))
                Text(looked.formatted())
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(looked)))
                Text(" LOOKED AT")
            } else {
                Text(" IN YOUR LIBRARY")
            }
        }
        .font(.system(size: 10.5, weight: .semibold).width(.expanded))
        .tracking(1.5)
        .foregroundStyle(.white.opacity(0.62))
        .lineLimit(1)
        .shadow(color: .black.opacity(0.5), radius: 3)
        .animation(.smooth(duration: 0.6), value: looked)
    }
}

/// A line of facts that writes itself, word by word.
///
/// This is the `TextRenderer` per-glyph idea, done with stacked per-element
/// `.animation(_:value:)` and a staggered delay instead. It reads the same
/// at 10.5 pt — a word landing every 55 ms — and unlike a `TextRenderer`
/// conforming to `Animatable` it does not run a view body every frame while
/// the ANE is saturated, which is the budget this screen is held to.
private struct WrittenLine: View {
    let words: [String]
    let shown: Bool
    let still: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                Text(index == words.count - 1 ? word : word + " ")
                    .foregroundStyle(.white.opacity(word == "·" ? 0.32 : 0.72))
                    .opacity(shown ? 1 : 0)
                    .offset(y: shown || still ? 0 : 6)
                    .animation(
                        still
                            ? .easeOut(duration: 0.35)
                            : .smooth(duration: 0.55).delay(Double(index) * 0.055),
                        value: shown
                    )
            }
        }
        .font(.system(size: 10.5, weight: .semibold).width(.expanded))
        .tracking(1.5)
        .lineLimit(1)
        .shadow(color: .black.opacity(0.5), radius: 3)
    }
}

// MARK: - Failure

private struct FailureView: View {
    let message: String

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                Text("Replay stopped.")
                    .font(.system(size: 34, weight: .heavy))
                    .tracking(-1.1)
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
                Text("Reopening the app starts a fresh pass over your library.")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.top, 18)
                Spacer()
            }
            .padding(.horizontal, 26)
        }
    }
}
