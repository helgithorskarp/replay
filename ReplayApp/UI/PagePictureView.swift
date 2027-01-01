import AVKit
import Photos
import ReplayCore
import SwiftUI

/// Draws a picture in its place: the whole of it at the size its window asks
/// for, slid so that the window lies in its box, and cut off at the box. The
/// feed and the loading screen draw every picture with this.
struct PlacedPicture<Pixels: View>: View {
    let place: PicturePlace
    /// The size of the page it stands on.
    let page: CGSize
    /// The shades behind the words lie on the picture and not on the ground,
    /// which is dark enough by itself and stays one flat colour.
    var shade = PageShade.full
    var captionLift: CGFloat = 0
    /// The photograph, and over it the clip if it is one. Both fill the same
    /// rectangle, so nothing moves when a clip starts.
    @ViewBuilder let pixels: Pixels

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack { pixels }
                .frame(width: place.whole.width, height: place.whole.height)
                .offset(
                    x: place.whole.minX - place.window.minX,
                    y: place.whole.minY - place.window.minY
                )
            PageShades(shade: shade, captionLift: captionLift)
                .frame(width: page.width, height: page.height)
                .offset(x: -place.window.minX, y: -place.window.minY)
        }
        .frame(
            width: place.window.width, height: place.window.height, alignment: .topLeading
        )
        .clipped()
        .offset(x: place.window.minX, y: place.window.minY)
        .accessibilityHidden(true)
    }
}

/// One picture of a page in the feed, photograph or clip.
struct PagePictureView: View {
    @Environment(AppModel.self) private var model
    @Environment(FeedLook.self) private var look: FeedLook?
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    let picture: PagePicture
    /// The size of the page it stands on.
    let page: CGSize
    /// Whether this is the clip that moves on this page.
    var plays = false
    /// Whether a hold shows it whole: only a picture with the page to itself.
    var opens = false
    var shade = PageShade.full
    /// Whether it is a tile of a wall. The copy that the phone keeps of a photograph in iCloud
    /// does for a small one, and nobody downloads a screenful of them for a few pixels more.
    var isTile = false

    @State private var image: UIImage?
    /// The same with more of its pixels, while two fingers have it larger.
    @State private var closer: UIImage?
    /// How it comes to rest, if it does so in front of the reader.
    @State private var motion: StillMotion?
    /// It is a panorama that stands high here, and not the strip.
    @State private var isTall = false
    /// What this page is called where it tells so.
    @State private var name = UUID()
    /// Its page is the one in front of the reader. Told by what settles or glides alone.
    @State private var isInFront = false
    @State private var loadedAssetID: String?
    /// The pixels came from another picture of the same moment, because this
    /// one's could not be produced.
    @State private var isSibling = false
    /// As good as it was asked for, and not a small copy that stands in for it.
    @State private var isFinished = false
    @State private var isUnavailable = false
    @State private var requestToken: UUID?
    @State private var generation = UUID()

    var body: some View {
        // Pixels of another picture are never drawn, even when a view that is
        // used again arrives still holding them.
        let image = loadedAssetID == picture.assetID ? image : nil
        let isWhole = opens && look?.isHolding == true
        let picture = drawn
        let place = PicturePlace(
            picture: picture, page: page, pixels: image?.size, isSibling: isSibling,
            isWhole: isWhole, scale: displayScale
        )
        ZStack(alignment: .topLeading) {
            // Always there, so that there is something to appear.
            Color.clear
            if let image {
                PlacedPicture(place: place, page: page, shade: shade) {
                    if let motion, let look, !isSibling, place.isKnown || !isTall {
                        StillMoment(
                            assetID: picture.assetID, image: sharper(image), motion: motion,
                            touch: isWhole ? .held : look.isLooking ? .pinched : .none,
                            earth: look.visit?.stage, isInFront: $isInFront, model: model
                        )
                        .id(motion)
                    } else {
                        Image(uiImage: sharper(image)).resizable()
                    }
                    if plays {
                        // Clear until the clip has a player and a frame to
                        // show, then it dissolves in over its own poster.
                        FeedClipView(assetID: picture.assetID, playback: model.playback)
                            .allowsHitTesting(false)
                    } else if opens, !isSibling, isLive {
                        LiveMoment(
                            assetID: picture.assetID, pixels: wanted.pixels, isHeld: isWhole,
                            earth: look?.visit?.stage, model: model
                        )
                        .id(picture.assetID)
                        .allowsHitTesting(false)
                    }
                }
                .transition(.opacity)
            } else if isUnavailable {
                unavailable
                    .frame(width: place.window.width, height: place.window.height)
                    .offset(x: place.window.minX, y: place.window.minY)
            }
        }
        .frame(width: page.width, height: page.height, alignment: .topLeading)
        // With Reduce Motion the pager crossfades instead; see `FeedLookGestures`.
        .animation(reduceMotion ? nil : ReplayStyle.open, value: isWhole)
        .onAppear {
            request()
            noteHowItStands()
        }
        .onChange(of: wanted) { request() }
        .onChange(of: DeferredFetchGate.shared.returns.count) {
            // One that is out of sight asks when it comes back.
            if isUnavailable, requestToken != nil { request(again: true) }
        }
        .onChange(of: picture, initial: true) { decide() }
        // The fingers may be there before the photograph is.
        .task(id: Closeness(
            of: image?.size.width, zoom: look?.closeness ?? 1, glides: isTall && isInFront
        )) {
            await lookCloser(look?.closeness ?? 1)
        }
        .onDisappear {
            closer = nil
            model.photoLibrary.liveStage.pageLeft(name)
            // Keep the pixels, so that swiping back to a page finds them. The
            // request is cancelled and the generation rolled so that a late
            // callback cannot land. `DisplayImageCache` bounds everything
            // beyond the live cells.
            model.photoLibrary.cancelImageRequest(requestToken)
            requestToken = nil
            generation = UUID()
        }
    }

    /// A picture whose pixels cannot be produced says so. One that is only on
    /// its way shows the ground.
    private var unavailable: some View {
        VStack(spacing: 8) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 26, weight: .light))
            Text("Not downloaded")
                .font(.footnote)
        }
        .foregroundStyle(ReplayStyle.quietInk)
        .accessibilityHidden(true)
    }

    /// What is asked of the photo library: the picture, and how many pixels of
    /// it. `ReadyPlan` asks for the same, so what was fetched ahead is found.
    private struct Wanted: Equatable {
        let assetID: String
        let pixels: CGSize
    }

    private var isLive: Bool {
        model.assetRecord(for: picture.assetID)?.mediaType == .livePhoto
    }

    private var drawn: PagePicture { isTall ? picture.standingTall : picture }

    /// Whether it moves here, or stands still as on every other page. Whoever has seen it
    /// come to rest finds it so, and nothing changes in front of the reader.
    /// What is in front may also be the same photograph on another page: Loved opens over the
    /// feed, and on the same post.
    private func decide() {
        let stage = model.photoLibrary.liveStage
        let isShown = stage.front?.assetID == picture.assetID
        guard !isShown || !isInFront else { return motion = nil }
        let mayMove = opens && look != nil && !isLive && stage.stillsMove
        isTall = mayMove && picture.tall != nil && !typeSize.isAccessibilitySize
        noteHowItStands()
        guard mayMove, isTall || !isShown && !stage.settled.contains(picture.assetID),
              let record = model.assetRecord(for: picture.assetID) else { return motion = nil }
        motion = isTall ? .gliding(picture) : .settling(
            TemplateFrame(record: record, signals: model.persisted.signals[picture.assetID]),
            in: picture.crop
        )
    }

    /// For what is sent of the page, and for the circle that closes on it.
    private func noteHowItStands() {
        guard picture.tall != nil, look != nil else { return }
        model.photoLibrary.liveStage.note(picture.assetID, on: name, isTall: isTall)
    }

    /// So many pixels has the shorter side of the copy (`PictureWay`).
    private static let copySide: CGFloat = 360

    private var wanted: Wanted {
        let size = picture.fetchedSize(on: PageSize(page))
        var pixels = CGSize(
            width: size.width * displayScale, height: size.height * displayScale
        )
        let shorter = min(pixels.width, pixels.height)
        // One much larger than the copy would be soft.
        if isTile, shorter > Self.copySide, shorter <= Self.copySide * 1.5 {
            let scale = Self.copySide / shorter
            pixels = CGSize(
                width: (pixels.width * scale).rounded(), height: (pixels.height * scale).rounded()
            )
        }
        return Wanted(assetID: picture.assetID, pixels: pixels)
    }

    /// When more pixels are worth a question.
    private struct Closeness: Equatable {
        let of: CGFloat?
        let zoom: Double
        let glides: Bool
    }

    private static func wide(_ image: UIImage) -> CGFloat { image.size.width * image.scale }

    private func sharper(_ image: UIImage) -> UIImage {
        closer.flatMap { Self.wide($0) > Self.wide(image) ? $0 : nil } ?? image
    }

    /// Out of what is on this phone, and kept by nobody. Without it the photograph stays
    /// as it was. The panorama in front is given as many as it takes from end to end, and
    /// no other page holds that many.
    private func lookCloser(_ zoom: Double) async {
        let glides = isTall && isInFront
        if zoom <= 1, closer != nil {
            // Not before it has sprung back, but at once where a panorama has left.
            if !isTall || isInFront {
                guard (try? await Task.sleep(for: .milliseconds(600))) != nil else { return }
            }
            if !glides { closer = nil }
        }
        guard zoom > 1 || glides, let image, !isSibling,
              let record = model.assetRecord(for: picture.assetID), record.mediaType != .video, model.picturesInFront.contains(picture.assetID)
        else { return }
        let pixels = drawn.pixels(
            at: zoom, scale: displayScale, of: (record.pixelWidth, record.pixelHeight),
            most: zoom <= 1 ? 12e6 : opens ? 24e6 : 8e6
        )
        let size = CGSize(width: pixels.width, height: pixels.height)
        // Under two fingers it only ever grows.
        let shown = Self.wide(zoom > 1 ? sharper(image) : image)
        guard size.width > 1.1 * shown else { return }
        let found = await model.photoLibrary.liveStage.closer(model, picture.assetID, size)
        // The phone may have less at hand than is on the page already. Unpacked, and no
        // larger than was asked for, before it is drawn.
        guard let found, Self.wide(found) > shown,
              let found = await found.byPreparingThumbnail(ofSize: size), !Task.isCancelled
        else { return }
        closer = found
    }

    /// Whether a picture that has come takes the place of the one that is held. What is
    /// sharp stays until something as good is there, and another picture of the moment is not.
    static func lands(
        width: CGFloat, isFinished: Bool, isSibling: Bool = false,
        over held: (width: CGFloat, isFinished: Bool, isSibling: Bool)?
    ) -> Bool {
        guard let held else { return true }
        if isFinished { return !isSibling || held.isSibling || !held.isFinished }
        return !held.isFinished && width >= held.width
    }

    /// - Parameter again: the page has said that there is nothing, and goes on saying so
    ///   until there is.
    private func request(again: Bool = false) {
        let wanted = wanted
        guard wanted.pixels.width > 1, wanted.pixels.height > 1 else { return }
        model.photoLibrary.cancelImageRequest(requestToken)
        // The pixels stay while the same picture is asked for again, so a page
        // that is made anew never blinks.
        if loadedAssetID != wanted.assetID {
            image = nil
            isSibling = false
            isFinished = false
        }
        if !again {
            isUnavailable = false
            MissingPictures.shared.note(wanted.assetID, isMissing: false)
        }
        let returns = DeferredFetchGate.shared.returns.count
        let asked = ContinuousClock.now
        let requestGeneration = UUID()
        generation = requestGeneration
        requestToken = model.photoLibrary.requestDisplayImage(
            assetID: wanted.assetID, targetSize: wanted.pixels, contentMode: .aspectFit
        ) { delivery in
            // Both checks protect against a late callback that fills a page
            // used again with the wrong picture.
            guard generation == requestGeneration,
                  delivery.requestedAssetID == wanted.assetID
            else { return }
            let isAnother = delivery.usedSiblingFallback
                || delivery.deliveredAssetID != wanted.assetID
            guard Self.lands(
                width: Self.wide(delivery.image), isFinished: !delivery.isDegraded,
                isSibling: isAnother,
                over: image.map { (Self.wide($0), isFinished, isSibling) }
            ) else { return }
            // A picture is nearly always ready before its page is. One that
            // comes while somebody waits for it comes softly.
            let isLate = image == nil && asked.duration(to: .now) > .milliseconds(150)
            withAnimation(isLate ? ReplayStyle.chrome : nil) {
                image = delivery.image
                loadedAssetID = wanted.assetID
            }
            isSibling = isAnother
            isFinished = !delivery.isDegraded
            isUnavailable = false
            MissingPictures.shared.note(wanted.assetID, isMissing: false)
            if isFinished { model.photographWasDrawn(wanted.assetID) }
        } unavailable: {
            guard generation == requestGeneration else { return }
            // The network came back while this was still being asked.
            guard returns == DeferredFetchGate.shared.returns.count
            else { return request(again: isUnavailable) }
            isUnavailable = true
            MissingPictures.shared.note(wanted.assetID, isMissing: image == nil)
            model.photographWasDrawn(wanted.assetID)
            model.localMediaBecameUnavailable(assetID: wanted.assetID)
        }
    }
}

/// The photographs in whose place a page says "Not downloaded", for whoever hears the page.
@MainActor @Observable
final class MissingPictures {
    static let shared = MissingPictures()
    private(set) var ids: Set<String> = []

    func note(_ id: String, isMissing: Bool) {
        guard ids.contains(id) != isMissing else { return }
        if isMissing { ids.insert(id) } else { ids.remove(id) }
    }
}

/// Where one picture is on the page: the part that is seen, and the whole of it.
struct PicturePlace: Equatable {
    /// What is seen, in points on the page.
    let window: CGRect
    /// The whole picture, in points on the page. Never smaller than the window.
    let whole: CGRect
    /// It has the proportions that its window was solved for.
    let isKnown: Bool

    /// - Parameter pixels: the size of the picture as it was delivered.
    /// - Parameter isSibling: it is another picture of the same moment.
    /// - Parameter isWhole: the reader is holding the page to see all of it.
    init(
        picture: PagePicture, page: CGSize, pixels: CGSize? = nil,
        isSibling: Bool = false, isWhole: Bool = false, scale: CGFloat
    ) {
        // Whole pixels, or the line between two pictures is a blur.
        func snapped(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        let left = snapped(picture.x), top = snapped(picture.y)
        let box = CGRect(
            x: left, y: top,
            width: snapped(picture.x + picture.width) - left,
            height: snapped(picture.y + picture.height) - top
        )
        let crop = picture.crop
        let drawn = CGSize(
            width: box.width / max(1e-6, crop.width),
            height: box.height / max(1e-6, crop.height)
        )
        // The window was solved for a picture of these proportions. One of
        // others, or another picture altogether, is drawn whole in the box.
        let aspect = pixels.map { $0.width / max(1, $0.height) } ?? drawn.width / drawn.height
        isKnown = !isSibling && abs(aspect * drawn.height / drawn.width - 1) < 0.02
        guard isKnown, !isWhole || crop == .full else {
            whole = Self.fit(aspect, in: isWhole ? CGRect(origin: .zero, size: page) : box, around: box)
            window = whole
            return
        }
        window = box
        whole = CGRect(
            x: box.minX - crop.x * drawn.width, y: box.minY - crop.y * drawn.height,
            width: drawn.width, height: drawn.height
        )
    }

    /// The whole of a picture nobody has measured, in the middle of the page.
    init(whole pixels: CGSize, page: CGSize, scale: CGFloat) {
        self.init(
            picture: PagePicture(
                assetID: "", x: 0, y: 0, width: page.width, height: page.height
            ),
            page: page, pixels: pixels, isSibling: true, scale: scale
        )
    }

    /// The largest rectangle of this shape in `room`, as near to the middle of
    /// `box` as the room allows.
    private static func fit(_ aspect: CGFloat, in room: CGRect, around box: CGRect) -> CGRect {
        let width = min(room.width, room.height * aspect)
        let size = CGSize(width: width, height: width / max(1e-6, aspect))
        func start(_ middle: CGFloat, _ length: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            min(max(low, middle - length / 2), high - length)
        }
        return CGRect(
            origin: CGPoint(
                x: start(box.midX, size.width, room.minX, room.maxX),
                y: start(box.midY, size.height, room.minY, room.maxY)
            ),
            size: size
        )
    }
}

/// A clip in the feed. Its player comes and goes with the pages, so the layer
/// follows `PlaybackController` instead of being given one.
private struct FeedClipView: UIViewRepresentable {
    let assetID: String
    let playback: PlaybackController

    func makeUIView(context: Context) -> PlayerLayerView { PlayerLayerView() }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        playback.show(assetID, on: view)
    }
}

/// A clip, as large as the view.
///
/// Its layer is a sublayer, never this view's backing layer; see
/// `ClipLayoutTests`. It fades in by itself and is placed without an animation of
/// its own, and neither may touch the geometry SwiftUI gives the view.
final class PlayerLayerView: UIView, ClipScreen {
    var clipID: String?
    private let playerLayer = AVPlayerLayer()

    private var readiness: NSKeyValueObservation?

    var player: AVPlayer? {
        get { playerLayer.player }
        set {
            guard playerLayer.player !== newValue else { return }
            conceal()
            playerLayer.player = newValue
        }
    }

    /// The clip dissolves in from its poster only when there is a frame to show;
    /// until then the layer is transparent over the photograph. Opacity only, on the
    /// sublayer, so it cannot ask for a layout pass.
    private(set) var isRevealed = false

    private func conceal() {
        isRevealed = false
        playerLayer.removeAnimation(forKey: "reveal")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.opacity = 0
        CATransaction.commit()
    }

    private func reveal() {
        guard !isRevealed, playerLayer.player != nil else { return }
        isRevealed = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.opacity = 1
        CATransaction.commit()
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.3
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        playerLayer.add(fade, forKey: "reveal")
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = true
        playerLayer.backgroundColor = UIColor.clear.cgColor
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.opacity = 0
        layer.addSublayer(playerLayer)
        readiness = playerLayer.observe(\.isReadyForDisplay) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.playerLayer.isReadyForDisplay else { return }
                self.reveal()
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A layer with no view behind it animates its geometry by default, and
        // placing the clip must not animate.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    /// Where the picture landed, for tests: layout must move this and never the
    /// view.
    var clipLayerFrameForTesting: CGRect { playerLayer.frame }

    /// For tests: the layer whose frame layout writes is not the view's own.
    var clipLayerIsNotTheBackingLayerForTesting: Bool { playerLayer !== layer }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }
}
