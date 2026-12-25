import AVFoundation
import ReplayCore
import SwiftUI

/// A bundled memory the welcome shows before Replay may see anybody's own.
struct SamplePost: Identifiable {
    struct Frame {
        /// The photograph, or the picture under the clip.
        let picture: String
        var clip: String?
        /// Where the subject stands from left to right, in a picture that fills
        /// the glass. Nil for one that would lose somebody, and stands whole.
        var subject: Double?
    }

    let id: Int
    let place: String
    /// In the order the feed will write its own dates on this phone.
    let date: String
    let frames: [Frame]

    /// The samples are somebody's own photographs and are not part of the public
    /// source. Without them there are none.
    @MainActor static let all: [SamplePost] = {
        guard UIImage(named: "IntroConcertPoster") != nil else { return [] }
        return [
            SamplePost(id: 0, place: "Lisbon", date: day(2025, 5, 3), frames: [
                Frame(picture: "IntroConcertPoster", clip: "IntroLoop", subject: 0.5),
            ]),
            SamplePost(id: 1, place: "Kyoto", date: day(2025, 6, 14), frames: [
                Frame(picture: "IntroLakeKayak", subject: 0.5),
                Frame(picture: "IntroLakePoster", clip: "IntroLake", subject: 0.55),
                Frame(picture: "IntroLakeLake", subject: 0.4),
            ]),
            SamplePost(id: 2, place: "Paris", date: day(2025, 9, 20), frames: [
                Frame(picture: "IntroEvening"),
                Frame(picture: "IntroEveningShot"),
                Frame(picture: "IntroEveningAll"),
            ]),
        ]
    }()

    private static func day(_ year: Int, _ month: Int, _ day: Int) -> String {
        let parts = DateComponents(year: year, month: month, day: day, hour: 12)
        return SpokenDate.day(Calendar(identifier: .gregorian).date(from: parts) ?? .now)
    }
}

/// One sample as the feed would show it: the picture fills the page, the words
/// and the marks stand at its foot. Everything sits as much higher as the button
/// of the welcome takes. No heart, because it would save nothing.
struct SamplePage: View {
    @Environment(AppModel.self) private var model
    let post: SamplePost
    let size: CGSize
    /// From the bottom of the glass to the top of the button.
    let floor: CGFloat
    /// The first one says what Replay is instead of where it was.
    let isFirst: Bool
    let isActive: Bool
    @State private var frame: Int? = 0
    @State private var player: AVPlayer?

    /// How much higher than in the feed the words stand.
    private var lift: CGFloat { floor + 20 - ReplayStyle.marksCentre }

    /// The clip on the page in front, if there is one. It runs only then, so its
    /// sound never plays over a still photograph.
    private var clip: String? {
        isActive ? post.frames[frame ?? 0].clip : nil
    }

    var body: some View {
        let clip = clip
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(post.frames.indices, id: \.self) { index in
                    let frame = post.frames[index]
                    SamplePicture(
                        frame: frame, player: frame.clip == nil ? nil : player,
                        size: size, captionLift: lift + ReplayStyle.footCentre - ReplayStyle.captionFloor
                    )
                    .id(index)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $frame)
        .scrollDisabled(post.frames.count == 1)
        .environment(\.captionPlace, post.place)
        .overlay {
            if !isFirst {
                ZStack {
                    FeedPostCopy(place: post.place, date: post.date)
                        .onTheFootLine()
                    if post.frames.count > 1 {
                        PageMarks(content: .pages(count: post.frames.count, current: frame ?? 0))
                            .underTheFootLine()
                    }
                }
                .padding(.bottom, lift)
                .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height)
        .background(.black)
        .contentShape(.rect)
        .onTapGesture { if clip != nil { model.toggleSampleSound() } }
        .modifier(SampleClip(
            resource: post.frames.lazy.compactMap(\.clip).first, player: $player,
            isShowing: clip != nil
        ))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(post.place), \(post.date). Sample post")
        .accessibilityHidden(!isActive)
    }
}

private struct SamplePicture: View {
    @Environment(\.displayScale) private var displayScale
    let frame: SamplePost.Frame
    let player: AVPlayer?
    let size: CGSize
    let captionLift: CGFloat

    var body: some View {
        if let image = UIImage(named: frame.picture) {
            ZStack(alignment: .topLeading) {
                PageGround(color: Self.ground(of: image, named: frame.picture))
                // The picture is under the clip, so it never opens on a hole.
                PlacedPicture(place: place(of: image), page: size, captionLift: captionLift) {
                    Image(uiImage: image).resizable()
                    if let player { ClipView(player: player) }
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }

    /// Only the colours are kept. The pictures are the system's to drop once the
    /// welcome is over.
    private static var grounds: [String: PlateColor] = [:]

    private static func ground(of image: UIImage, named name: String) -> PlateColor {
        if let known = grounds[name] { return known }
        let mean = image.cgImage.flatMap(VisionAdapter.meanLinearRGB(of:))
        let ground = PlateColor.derived(from: [mean].compactMap { $0 })
        grounds[name] = ground
        return ground
    }

    private func place(of image: UIImage) -> PicturePlace {
        let aspect = image.size.width / max(1, image.size.height)
        let share = size.width / max(1, size.height) / aspect
        guard let subject = frame.subject, share < 1 else {
            return PicturePlace(whole: image.size, page: size, scale: displayScale)
        }
        return PicturePlace(
            picture: PagePicture(
                assetID: frame.picture, x: 0, y: 0,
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

/// The bundled clip of a page: made when the page appears, started from its
/// first frame when it is in front of the reader, and heard only if
/// `PlaybackController` says so.
private struct SampleClip: ViewModifier {
    /// Loud enough to hear the crowd, quiet enough not to startle anybody nearby.
    private static let volume: Float = 0.35

    @Environment(AppModel.self) private var model
    let resource: String?
    @Binding var player: AVPlayer?
    let isShowing: Bool
    @State private var looper: AVPlayerLooper?

    func body(content: Content) -> some View {
        content
            .task {
                guard player == nil, let resource,
                      let url = Bundle.main.url(forResource: resource, withExtension: "m4v")
                else { return }
                // Before the wait below, during which the page may turn.
                if isShowing { model.playback.showSample(resource) }
                let queue = AVQueuePlayer()
                await model.playback.addSample(queue, id: resource, ceiling: Self.volume)
                guard !Task.isCancelled else { return }
                looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
                player = queue
            }
            .onChange(of: isShowing) { _, showing in
                guard let resource else { return }
                guard showing else { return model.playback.hideSample(resource) }
                player?.seek(to: .zero)
                model.playback.showSample(resource)
            }
            .onDisappear {
                if let resource { model.playback.removeSample(resource) }
                player = nil
                looper = nil
            }
    }
}
