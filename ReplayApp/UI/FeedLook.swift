import ReplayCore
import SwiftUI
import UIKit

/// What stands over the photograph just now. One value for the whole feed,
/// because what comes and goes lives in three places: the pinned top, the
/// pinned foot, and the page.
@Observable @MainActor
final class FeedLook {
    /// The reader is looking at the photograph alone.
    fileprivate(set) var isLooking = false {
        didSet {
            pace = ReplayStyle.chrome
            // The rest begins when the finger leaves, however long it was there.
            touched()
        }
    }
    /// Looking with one finger held down, which shows a cropped picture whole.
    /// Under two fingers it stays as it is, and grows with them.
    fileprivate(set) var isHolding = false
    /// How many times larger two fingers have made the photograph so far, in the steps at
    /// which more of its pixels are worth fetching. 1 is the page as it stands.
    var closeness = 1.0
    /// On the card after the last post, where there is no post to act on.
    var isOnTail = false

    /// The first post is still being uncovered, and nothing stands on it yet.
    var isArriving = false {
        didSet { pace = ReplayStyle.appearing }
    }
    /// Whether the buttons and the words are there at all.
    var isClear: Bool { isLooking || isArriving }

    /// The photograph in front has closed into its light on the earth.
    var visit: PlaceVisit?
    /// There is no photograph to do anything with.
    var isAway: Bool { visit.map { $0.stage != .opening } ?? false }

    /// A second tap on the same words turns it round.
    func showOnTheEarth(_ post: PostSpec, of kind: FeedPagerView.Kind, in model: AppModel) {
        let page = model.carouselPage(for: post.id)
        if let visit, visit.post.id == post.id, visit.page == page, visit.kind == kind {
            return visit.stage == .opening ? visit.close() : visit.open()
        }
        visit?.end()
        // Its button is not there on the earth, and nobody expects its sheet.
        model.cancelShare()
        pace = ReplayStyle.appearing
        FeedLesson.learnt(FeedLesson.hasSeenAPlaceKey)
        // The words the finger was on go over into the ones about the earth.
        let hint = messages.current == .place ? FeedMessage.place.words : nil
        messages.withdraw(.place)
        visit = PlaceVisit(post: post, page: page, kind: kind, words: hint, model: model) { [weak self] in
            self?.visit = nil
        }
    }

    let messages = FeedMessages()

    // MARK: The top

    /// The name, the sound, the menu and the clock stand over the first post
    /// after opening and leave when somebody starts to read. They stand wherever
    /// there is no photograph.
    private var topIsWanted = true {
        didSet { pace = ReplayStyle.appearing }
    }
    /// For a reader who finds a control by its name or one after the other, or
    /// who reads at the largest sizes: it never leaves.
    var topStands = false
    var showsTop: Bool { !isClear && (topIsWanted || topStands || isOnTail || isAway) }
    /// How fast the last change goes: a hold clears the glass at once.
    @ObservationIgnored private(set) var pace = ReplayStyle.appearing
    @ObservationIgnored private var leaving: Task<Void, Never>?

    func showTop() {
        keepTop()
        if !topIsWanted { topIsWanted = true }
    }

    func leaveTop() {
        keepTop()
        if topIsWanted { topIsWanted = false }
    }

    func toggleTop() { topIsWanted ? leaveTop() : showTop() }

    /// The menu is not there, and a finger comes down where it was.
    func isLookedFor(at point: CGPoint) -> Bool {
        !showsTop && point.y < ReplayStyle.headerFloor
    }

    /// Long enough to see what a tap has done to the speaker.
    func glanceAtTop(for time: Duration = .seconds(2.5)) {
        guard !topIsWanted || leaving != nil else { return }
        showTop()
        leaving = Task { [weak self] in
            guard (try? await Task.sleep(for: time)) != nil else { return }
            self?.leaveTop()
        }
    }

    /// It was only to stay a moment, and somebody has reached for it.
    func keepTop() {
        touched()
        leaving?.cancel()
        leaving = nil
    }

    // MARK: Rest

    @ObservationIgnored private var touchedAt = ContinuousClock.now

    /// The last finger came while the photograph was still opening out of its
    /// light. A tap is only known to be one when that is over.
    @ObservationIgnored private(set) var wasTouchedEarly = false

    func touched() {
        touchedAt = .now
        wasTouchedEarly = visit != nil
    }

    /// Returns when nobody has touched the feed for this long and nothing else
    /// is being said. False when the page has gone meanwhile.
    func rest(
        for patience: Duration, since began: ContinuousClock.Instant = .now
    ) async -> Bool {
        while !Task.isCancelled {
            if isCovered { touchedAt = .now }
            let left = patience - max(touchedAt, began).duration(to: .now)
            if left <= .zero, !isLooking, visit == nil, messages.current == nil { return true }
            try? await Task.sleep(for: max(left, .milliseconds(200)))
        }
        return false
    }

    /// Settings, a menu, a question or the share sheet stands over the feed.
    private var isCovered: Bool {
        UIApplication.shared.connectedScenes.contains {
            ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController != nil
        }
    }

    /// Whether these words stood in front of somebody for as long as it takes to read them.
    func wasRead(_ message: FeedMessage) async -> Bool {
        var left = FeedMessages.reading
        while messages.current == message, left > .zero, message != .top || !showsTop {
            guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return false }
            if !isCovered { left -= .milliseconds(100) }
        }
        return left <= .zero
    }
}

private struct ClearsForLooking: ViewModifier {
    @Environment(FeedLook.self) private var look: FeedLook?

    func body(content: Content) -> some View {
        let isClear = look?.isClear == true
        content
            .opacity(isClear ? 0 : 1)
            .animation(look?.pace, value: isClear)
    }
}

extension View {
    /// For words and shades over a photograph: gone while the reader holds or
    /// pinches, back when they let go. Glass does not fade; see `ControlGlass`.
    func clearsForLooking() -> some View { modifier(ClearsForLooking()) }
}

/// A photograph under two fingers. `sublayerTransform` works from the middle of
/// the page, so every point here is measured from there.
struct PinchZoom {
    static let limit: CGFloat = 4

    /// What a photograph has to be sharp at that is drawn so many times larger.
    static func closeness(at scale: CGFloat) -> Double { scale < 1.3 ? 1 : scale < 2 ? 2 : limit }

    let pageSize: CGSize
    /// Where the fingers first met the photograph.
    let start: CGPoint

    /// The page drawn `scale` times larger with the point that was under the
    /// fingers still under them, and never slid so far that its edge shows.
    func transform(scale: CGFloat, fingers: CGPoint) -> CATransform3D {
        let scale = min(Self.limit, max(1, scale))
        func shift(_ now: CGFloat, _ then: CGFloat, _ length: CGFloat) -> CGFloat {
            let slack = (scale - 1) * length / 2
            return min(slack, max(-slack, now - scale * then))
        }
        return CATransform3DConcat(
            CATransform3DMakeScale(scale, scale, 1),
            CATransform3DMakeTranslation(
                shift(fingers.x, start.x, pageSize.width),
                shift(fingers.y, start.y, pageSize.height), 0
            )
        )
    }
}

/// Press and hold to see only the photograph, pinch to look closer: two UIKit
/// recognisers on the paging view. A clip goes on under the finger, since all of
/// it is what the reader holds it to see. A pinch moves the two fingers unevenly,
/// so the scroll views usually see a drag first; the pinch may begin beside it and
/// ends it. It counts only fingers that landed on a feed at rest, and no scrolling
/// is left switched off. The zoom transforms the layers, so nothing is laid out
/// again.
@MainActor
final class FeedLookGestures: NSObject, UIGestureRecognizerDelegate {
    private weak var pager: UICollectionView?
    private let look: FeedLook
    /// A post, and not the card at the end.
    private let isOnPost: () -> Bool
    /// Every finger that lands on the feed, whatever becomes of it.
    private let didTouch: () -> Void
    /// Runs when the page is back as it was.
    private let didLetGo: () -> Void

    private let hold = UILongPressGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    /// When the finger came down, by the clock of the glass.
    private var pressedAt: TimeInterval = 0
    private var zoom: PinchZoom?
    private weak var zoomedCell: UICollectionViewCell?

    init(
        pager: UICollectionView,
        look: FeedLook,
        isOnPost: @escaping () -> Bool,
        didTouch: @escaping () -> Void,
        didLetGo: @escaping () -> Void
    ) {
        self.pager = pager
        self.look = look
        self.isOnPost = isOnPost
        self.didTouch = didTouch
        self.didLetGo = didLetGo
        super.init()
        hold.minimumPressDuration = 0.35
        hold.allowableMovement = 10
        hold.addTarget(self, action: #selector(holdChanged))
        pinch.addTarget(self, action: #selector(pinchChanged))
        for gesture in [hold, pinch] {
            gesture.delegate = self
            pager.addGestureRecognizer(gesture)
        }
    }

    // MARK: Hold

    @objc private func holdChanged() {
        switch hold.state {
        case .began:
            Haptics.hold()
            update()
        case .ended, .cancelled, .failed:
            update()
        default:
            break
        }
    }

    // MARK: Pinch

    @objc private func pinchChanged() {
        guard let pager else { return }
        switch pinch.state {
        case .began:
            for scrollView in scrollViews { scrollView.endDrag() }
            zoomedCell = pager.indexPathForItem(at: CGPoint(
                x: pager.bounds.midX, y: pager.bounds.midY
            )).flatMap(pager.cellForItem)
            zoom = zoomedCell.map {
                PinchZoom(pageSize: $0.bounds.size, start: fingers(in: $0))
            }
            update()
        case .changed:
            // One finger lifted: what is left is not a pinch, and following it
            // would make the photograph jump.
            guard pinch.numberOfTouches > 1 else {
                pinch.isEnabled = false
                pinch.isEnabled = true
                return
            }
            guard let zoom, let zoomedCell else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            zoomedCell.layer.sublayerTransform = zoom.transform(
                scale: pinch.scale, fingers: fingers(in: zoomedCell)
            )
            CATransaction.commit()
            let closeness = PinchZoom.closeness(at: pinch.scale)
            if closeness > look.closeness { look.closeness = closeness }
        case .ended, .cancelled, .failed:
            springBack()
            look.closeness = 1
            update()
        default:
            break
        }
    }

    private func fingers(in cell: UICollectionViewCell) -> CGPoint {
        let point = pinch.location(in: cell)
        return CGPoint(x: point.x - cell.bounds.midX, y: point.y - cell.bounds.midY)
    }

    private func springBack() {
        defer { zoom = nil; zoomedCell = nil }
        guard let layer = zoomedCell?.layer,
              !CATransform3DIsIdentity(layer.sublayerTransform) else { return }
        let reset = {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayerTransform = CATransform3DIdentity
            CATransaction.commit()
        }
        if UIAccessibility.isReduceMotionEnabled {
            pager?.crossfade(reset)
            return
        }
        let spring = CASpringAnimation(perceptualDuration: 0.35, bounce: 0.12)
        spring.keyPath = "sublayerTransform"
        spring.fromValue = layer.sublayerTransform
        spring.toValue = CATransform3DIdentity
        spring.duration = spring.settlingDuration
        reset()
        layer.add(spring, forKey: "springBack")
    }

    private func update() {
        func isActive(_ gesture: UIGestureRecognizer) -> Bool {
            gesture.state == .began || gesture.state == .changed
        }
        let isHolding = isActive(hold), isLooking = isHolding || isActive(pinch)
        if look.isHolding != isHolding {
            let change = { self.look.isHolding = isHolding }
            if UIAccessibility.isReduceMotionEnabled {
                pager?.crossfade(change)
            } else {
                change()
            }
        }
        guard look.isLooking != isLooking else { return }
        look.isLooking = isLooking
        if !isLooking { didLetGo() }
    }

    // MARK: Arbitration

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard isOnPost() else { return false }
        return gesture === pinch || (!isScrolling && !isLate)
    }

    func gestureRecognizer(
        _ gesture: UIGestureRecognizer, shouldReceive touch: UITouch
    ) -> Bool {
        guard let pager else { return false }
        if gesture === hold {
            pressedAt = touch.timestamp
            didTouch()
        }
        // A thumb at the very edge is holding the phone.
        let point = touch.location(in: pager)
        guard !isScrolling,
              pager.bounds.insetBy(dx: ReplayStyle.margin, dy: 0).contains(point)
        else { return false }
        // A finger resting on the heart or on share is pressing a button.
        return gesture === pinch || !(touch.view?.isInside(PagerFoot.self) ?? false)
    }

    /// The second finger of a pinch often lands after the first has been held
    /// long enough to clear the screen, and a drag often begins before it.
    func gestureRecognizer(
        _ gesture: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        if gesture === hold { return other === pinch }
        return other === hold || other is UIPanGestureRecognizer
    }

    /// The hold's timer goes off before the finger's own movements are read when
    /// the app has been busy for a moment, and a swipe made in that moment would
    /// be taken for a hold. A hold that comes late is therefore not one.
    private var isLate: Bool {
        ProcessInfo.processInfo.systemUptime - pressedAt
            > hold.minimumPressDuration + 0.15
    }

    var isScrolling: Bool {
        scrollViews.contains { $0.isDragging || $0.isDecelerating }
    }

    /// The feed, and the carousel on the page in front if it has one.
    private var scrollViews: [UIScrollView] {
        guard let pager else { return [] }
        let middle = CGPoint(x: pager.bounds.midX, y: pager.bounds.midY)
        let cell = pager.visibleCells.first { $0.frame.contains(middle) }
        return [pager] + (cell?.firstScrollView.map { [$0] } ?? [])
    }
}

private extension UIView {
    func isInside(_ kind: UIView.Type) -> Bool {
        sequence(first: self, next: \.superview).contains { type(of: $0) == kind }
    }
}

extension UIView {
    var firstScrollView: UIScrollView? {
        for view in subviews {
            if let found = view as? UIScrollView ?? view.firstScrollView {
                return found
            }
        }
        return nil
    }
}

extension UIScrollView {
    /// Drops the drag in progress. The view settles on its nearest page and
    /// takes the next touch as usual.
    func endDrag() {
        panGestureRecognizer.isEnabled = false
        panGestureRecognizer.isEnabled = true
    }
}

extension UICollectionView {
    /// Changes what is on screen under a still of what was there, and lets the
    /// still go. How the feed gets somewhere far away without flying past
    /// everything in between, and how it moves at all with Reduce Motion on.
    func crossfade(_ change: () -> Void) {
        guard let still = snapshotView(afterScreenUpdates: false) else {
            return change()
        }
        change()
        still.frame = bounds
        still.isUserInteractionEnabled = false
        still.layer.zPosition = 1_000
        addSubview(still)
        UIView.animate(
            withDuration: ReplayStyle.reducedArrivalSeconds, delay: 0,
            options: [.curveEaseInOut, .allowUserInteraction]
        ) {
            still.alpha = 0
        } completion: { _ in
            still.removeFromSuperview()
        }
    }
}
