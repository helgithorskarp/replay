import AVFoundation
import ReplayCore
import SwiftUI

/// A bundled memory the welcome shows before Replay may see anybody's own.
struct SamplePost: Identifiable {
    struct Picture {
        let name: String
        /// What stays in when the picture has to be cut.
        var subject = UnitPoint.center
    }

    /// One picture that fills the glass, or several from edge to edge, one above
    /// the other.
    struct Frame {
        let pictures: [Picture]
        /// Lies over its picture and moves.
        var clip: String?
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
                Frame(pictures: [Picture(name: "IntroConcertPoster")], clip: "IntroLoop"),
            ]),
            SamplePost(id: 1, place: "Kyoto", date: day(2025, 6, 14), frames: [
                Frame(pictures: [Picture(name: "IntroLakeKayak")]),
                Frame(
                    pictures: [Picture(name: "IntroLakePoster", subject: UnitPoint(x: 0.55, y: 0.5))],
                    clip: "IntroLake"
                ),
                Frame(pictures: [Picture(name: "IntroLakeLake", subject: UnitPoint(x: 0.4, y: 0.5))]),
            ]),
            SamplePost(id: 2, place: "Paris", date: day(2025, 9, 20), frames: [
                Frame(pictures: [
                    Picture(name: "IntroEvening", subject: UnitPoint(x: 0.5, y: 0.4)),
                    Picture(name: "IntroEveningAll", subject: UnitPoint(x: 0.5, y: 0.7)),
                ]),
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
                    SampleFrame(
                        frame: frame, player: frame.clip == nil ? nil : player,
                        size: size, captionLift: lift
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
                        .standsAsCaption()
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

private struct SampleFrame: View {
    @Environment(\.displayScale) private var displayScale
    let frame: SamplePost.Frame
    let player: AVPlayer?
    let size: CGSize
    let captionLift: CGFloat

    var body: some View {
        let images = frame.pictures.compactMap { picture in
            UIImage(named: picture.name).map { (picture: picture, image: $0) }
        }
        let boxes = boxes(for: images.map(\.image.size))
        ZStack(alignment: .topLeading) {
            PageGround(color: Self.ground(under: images))
            // The picture is under the clip, so it never opens on a hole.
            ForEach(Array(zip(images, boxes)), id: \.0.picture.name) { shown, box in
                PlacedPicture(
                    place: place(shown.picture, of: shown.image.size, in: box),
                    page: size, captionLift: captionLift
                ) {
                    Image(uiImage: shown.image).resizable()
                    if let player { ClipView(player: player) }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    /// Several stand in the middle of the glass, or as much higher as the words
    /// need, and are whole where there is room.
    private func boxes(for pictures: [CGSize]) -> [CGRect] {
        guard pictures.count > 1 else { return [CGRect(origin: .zero, size: size)] }
        let line: CGFloat = 2, lines = line * CGFloat(pictures.count - 1)
        let words = PageSize(size).captionTop - Double(captionLift)
        let room = words - PageMetrics.clearance
        let whole = pictures.map { size.width * $0.height / max(1, $0.width) }
        let all = whole.reduce(0, +)
        let share = min(1, (room - lines) / max(1, all))
        let height = share * all + lines
        var y = max(0, min((size.height - height) / 2, room - height))
        return whole.map { whole in
            defer { y += share * whole + line }
            return CGRect(x: 0, y: y, width: size.width, height: share * whole)
        }
    }

    /// As much of a picture as fills its box, with the subject in the middle as
    /// far as its edges allow.
    private func place(
        _ picture: SamplePost.Picture, of whole: CGSize, in box: CGRect
    ) -> PicturePlace {
        let drawn = max(box.width / max(1, whole.width), box.height / max(1, whole.height))
        let across = min(1, box.width / (whole.width * drawn))
        let down = min(1, box.height / (whole.height * drawn))
        return PicturePlace(
            picture: PagePicture(
                assetID: picture.name, x: box.minX, y: box.minY,
                width: box.width, height: box.height,
                crop: NormalizedRect(
                    x: min(max(0, picture.subject.x - across / 2), 1 - across),
                    y: min(max(0, picture.subject.y - down / 2), 1 - down),
                    width: across, height: down
                )
            ),
            page: size, scale: displayScale
        )
    }

    /// Only the colours are kept. The pictures are the system's to drop once the
    /// welcome is over.
    private static var light: [String: [Double]] = [:]

    private static func ground(
        under images: [(picture: SamplePost.Picture, image: UIImage)]
    ) -> PlateColor {
        for (picture, image) in images where light[picture.name] == nil {
            light[picture.name] = image.cgImage.flatMap(VisionAdapter.meanLinearRGB(of:))
        }
        return .derived(from: images.compactMap { light[$0.picture.name] })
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
