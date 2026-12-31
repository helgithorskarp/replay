import PhotosUI
import ReplayCore
import SwiftUI

/// The three seconds of a Live Photo that has its page to itself, over its
/// photograph. They play once when the reader comes to rest on the page, silently,
/// and again for as long as the page is held. Until there is something that moves,
/// and always afterwards, there is nothing here and the photograph is seen.
struct LiveMoment: UIViewRepresentable {
    let assetID: String
    /// As many pixels as the photograph under it was asked for.
    let pixels: CGSize
    let isHeld: Bool
    /// How far the page has closed into its light on the earth, if it was asked to.
    let earth: PlaceVisit.Stage?
    let model: AppModel

    func makeUIView(context: Context) -> LiveMomentView {
        LiveMomentView(assetID: assetID, model: model)
    }

    func updateUIView(_ view: LiveMomentView, context: Context) {
        view.pixels = pixels
        view.earth = earth
        view.isHeld = isHeld
    }

    static func dismantleUIView(_ view: LiveMomentView, coordinator: ()) {
        view.stage.remove(view)
    }
}

/// Which Live Photo may move: the one in front of the reader and no other.
///
/// Told by the page that comes and goes and by `AppModel.keepReady`, the one door
/// for every rest on a page, which the clips follow too. Pushed and not observed: a
/// page off screen can miss a change.
@MainActor
final class LiveStage {
    typealias Fetch = @MainActor (String, CGSize) async -> PHLivePhoto?

    private struct Page { weak var view: LiveMomentView? }

    /// The ones on the glass or beside it, in the order they came. Loved lies over the
    /// feed and may show the same photograph, so the last one counts.
    private var pages: [Page] = []
    private(set) weak var front: LiveMomentView?
    /// The photographs that have come to rest once and stay there.
    var settled: Set<String> = []
    /// Whether a panorama stands high or as the strip, told by each page that has it, in the
    /// order they came. One that has left counts until there is another.
    private var stands: [(page: UUID, assetID: String, isTall: Bool, hasLeft: Bool)] = []
    var fetch: Fetch = { _, _ in nil }
    /// More of a photograph's own pixels, if the file is on this phone.
    var closer: @MainActor (AppModel, String, CGSize) async -> UIImage? = {
        await $0.photoLibrary.localDisplayImage(assetID: $1, size: $2)
    }
    /// The same word of the reader that the clips obey, and Reduce Motion.
    var startsByItself: @MainActor () -> Bool = {
        UIAccessibility.isVideoAutoplayEnabled && !UIAccessibility.isReduceMotionEnabled
    }
    private let observers = ObservationTokens()
    private var waiting: Task<Void, Never>?

    init() {
        observers.add(UIApplication.didEnterBackgroundNotification) { [weak self] _ in
            self?.pages.forEach { $0.view?.settle() }
        }
    }

    func add(_ view: LiveMomentView) {
        pages.append(Page(view: view))
        lookSoon()
    }

    func remove(_ view: LiveMomentView) {
        pages.removeAll { $0.view == nil || $0.view === view }
        guard front === view else { return }
        front = nil
        view.leave()
        lookSoon()
    }

    /// What draws this photograph. Of two the last one, which lies over the other.
    func view(of assetID: String) -> LiveMomentView? {
        pages.last { $0.view?.assetID == assetID }?.view
    }

    /// How it stands on the page that is seen. Loved lies over the feed, whose own page stays
    /// as it is, and is the one that is seen again afterwards.
    func standsTall(_ assetID: String) -> Bool? {
        stands.last { $0.assetID == assetID }?.isTall
    }

    func note(_ assetID: String, on page: UUID, isTall: Bool) {
        let index = stands.firstIndex { $0.page == page }
        if let index { return stands[index] = (page, assetID, isTall, false) }
        stands.removeAll { $0.assetID == assetID && $0.hasLeft }
        stands.append((page, assetID, isTall, false))
    }

    func pageLeft(_ page: UUID) {
        guard let index = stands.firstIndex(where: { $0.page == page }) else { return }
        stands[index].hasLeft = true
        let assetID = stands[index].assetID
        if stands.contains(where: { $0.assetID == assetID && $0.page != page }) {
            stands.remove(at: index)
        }
    }

    /// Outside the update that asks for it.
    func lookSoon() { Task { look() } }

    /// The reader may be on another page.
    func look() {
        let views = pages.compactMap(\.view)
        guard let inFront = views.last?.model?.photographInFront else { return turn(to: nil) }
        turn(to: views.last { $0.assetID == inFront && !$0.isCovered })
    }

    /// Half way the pages of a post say that the next one is in front. What moves goes with its
    /// own page until that is out of sight or lies still.
    private func turn(to view: LiveMomentView?) {
        guard view !== front else { return }
        guard front?.isGoing != true else { return lookWhenItHasGone() }
        front?.leave()
        front = view
        view?.arrive()
    }

    private func lookWhenItHasGone() {
        guard waiting == nil else { return }
        waiting = Task {
            while front?.isGoing == true { try? await Task.sleep(for: .milliseconds(30)) }
            waiting = nil
            look()
        }
    }
}

extension AppModel {
    /// What is on the page on which the reader rests.
    var picturesInFront: [String] {
        guard !isArriving, let restingOn,
              let post = (lovedShelf ?? posts).first(where: { $0.id == restingOn.postID })
        else { return [] }
        let pages = plannedPages(for: post)
        return pages.indices.contains(restingOn.page) ? pages[restingOn.page].assetIDs : []
    }

    /// The photograph that has the page to itself on which the reader rests.
    fileprivate var photographInFront: String? {
        let photographs = picturesInFront
        return photographs.count == 1 ? photographs[0] : nil
    }
}

/// Empty until its page is in front, and empty again when it has left. Laying it out
/// places what is in it and never the view itself; see `ClipLayoutTests`.
class LiveMomentView: UIView, PHLivePhotoViewDelegate {
    let assetID: String
    let stage: LiveStage
    fileprivate(set) weak var model: AppModel?
    var pixels = CGSize.zero
    /// What moves goes on in the circle that closes, and is gone behind the earth.
    var isCovered: Bool { earth == .standing || earth == .returning }
    var earth: PlaceVisit.Stage? {
        didSet {
            let wasCovered = oldValue == .standing || oldValue == .returning
            if isCovered != wasCovered { stage.lookSoon() }
        }
    }
    var isHeld = false {
        didSet {
            guard isHeld != oldValue, stage.front === self else { return }
            isHeld ? begin(afterRest: false) : settle()
        }
    }

    private var work: Task<Void, Never>?
    private var turning: [NSKeyValueObservation] = []
    /// The reader has gone past its page, also where no other page says that it is in
    /// front: the card at the end.
    private var isPassed = false {
        didSet {
            guard isPassed != oldValue, stage.front === self else { return }
            isPassed ? letGo() : begin(afterRest: true)
        }
    }
    private(set) var player: PHLivePhotoView?
    /// Its moment is being shown.
    private(set) var isMoving = false

    init(assetID: String, model: AppModel) {
        self.assetID = assetID
        self.model = model
        stage = model.photoLibrary.liveStage
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        clipsToBounds = true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        window == nil ? stage.remove(self) : stage.add(self)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        UIView.performWithoutAnimation { player?.frame = bounds }
    }

    // MARK: The reader

    func arrive() {
        turning = pagers.map {
            $0.observe(\.contentOffset) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.pageTurns() }
            }
        }
        begin(afterRest: !isHeld)
    }

    func leave() {
        turning = []
        isPassed = false
        letGo()
    }

    private func pageTurns() { isPassed = !isOnTheGlass }

    /// Its page is under way with what moves on it, and still to be seen.
    var isGoing: Bool { player != nil && isScrolled && isOnTheGlass }

    /// The pages of the post, and the posts.
    private var pagers: [UIScrollView] {
        sequence(first: self as UIView, next: \.superview).compactMap { $0 as? UIScrollView }
    }

    var isOnTheGlass: Bool {
        pagers.allSatisfy { $0.bounds.intersects(convert(bounds, to: $0)) }
    }

    func letGo() {
        work?.cancel()
        work = nil
        isMoving = false
        player?.delegate = nil
        player?.stopPlayback()
        player?.removeFromSuperview()
        player = nil
    }

    /// Back to the photograph, the way Apple's view does it: it draws what moves a
    /// little larger, and faded out in the middle of that everybody would be seen twice.
    /// What was asked to begin and has not yet does not begin.
    func settle() {
        work?.cancel()
        work = nil
        player?.stopPlayback()
    }

    private func begin(afterRest: Bool) {
        work?.cancel()
        work = Task { [weak self] in
            if afterRest {
                guard self?.stage.startsByItself() == true, await self?.rest() == true
                else { return }
            }
            await self?.play()
        }
    }

    /// Returns when the page is on the glass and nothing has moved for a moment, no
    /// circle either. Nothing is asked of Photos before.
    private func rest() async -> Bool {
        var calm = 0
        while calm < 3 {
            guard (try? await Task.sleep(for: .milliseconds(60))) != nil else { return false }
            calm = isScrolled || earth != nil || !isOnTheGlass ? 0 : calm + 1
        }
        return true
    }

    var isScrolled: Bool {
        pagers.contains {
            $0.isTracking || $0.isDragging || $0.isDecelerating || $0.isScrollAnimating
        }
    }

    // MARK: The moment

    func play() async {
        guard !Task.isCancelled else { return }
        if player == nil {
            let moment = await stage.fetch(assetID, pixels)
            guard let moment, !Task.isCancelled, stage.front === self else { return }
            let player = PHLivePhotoView(frame: bounds)
            player.contentMode = .scaleAspectFill
            player.isMuted = true
            player.playbackGestureRecognizer.isEnabled = false
            player.delegate = self
            player.alpha = 0
            player.livePhoto = moment
            addSubview(player)
            self.player = player
        }
        // From its beginning, also when it is under way, and that is not its end.
        isMoving = false
        player?.stopPlayback()
        player?.startPlayback(with: .full)
    }

    func livePhotoView(
        _ livePhotoView: PHLivePhotoView,
        willBeginPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle
    ) {
        isMoving = true
        fade(to: 1)
    }

    func livePhotoView(
        _ livePhotoView: PHLivePhotoView,
        didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle
    ) {
        guard isMoving else { return }
        if isHeld { return begin(afterRest: false) }
        isMoving = false
        fade(to: 0)
    }

    /// Over the same photograph, so nothing is seen of it but what moves.
    private func fade(to alpha: CGFloat) {
        UIView.animate(
            withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]
        ) { [player] in
            player?.alpha = alpha
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }
}
