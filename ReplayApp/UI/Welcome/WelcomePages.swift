import AVFoundation
import Photos
import ReplayCore
import SwiftUI

/// One frame of a page: a photo, or a clip with its poster underneath.
struct IntroFrame: Identifiable {
    let id: Int
    let poster: String
    var player: AVPlayer?
    /// Where the subject stands from left to right, in a picture that fills the
    /// phone. Nil for one that would lose somebody, and stands whole.
    var subject: Double?
}

/// A bundled picture and the colour of the ground it stands on.
struct IntroPicture {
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
struct IntroFeedPage: View {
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

struct IntroFrameView: View {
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
struct IntroVideoPage: View {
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
struct IntroLakePage: View {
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
struct IntroClip: ViewModifier {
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

extension View {
    func introClip(
        _ resource: String, player: Binding<AVPlayer?>, isShowing: Bool
    ) -> some View {
        modifier(IntroClip(resource: resource, player: player, isShowing: isShowing))
    }
}

/// A photo-only post that owns its carousel position.
struct IntroPhotoPage: View {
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
