import SwiftUI

/// Something seen through a round hole that opens and closes, or something with
/// such a hole in it.
///
/// Core Animation moves the hole, not SwiftUI: the first post opens while the
/// app is still putting its feed in place, and a busy main thread must not show.
/// Wide open and shut it is no mask at all and costs nothing.
struct Iris<Content: View>: UIViewControllerRepresentable {
    enum Role {
        /// The content is only there inside the circle.
        case window
        /// The content is cut away inside the circle.
        case hole
    }

    let role: Role
    let isOpen: Bool
    /// In shares of the content's size.
    let centre: UnitPoint
    /// Reduce Motion: it fades instead.
    let fades: Bool
    var opening = IrisMove.opening
    /// Of the page seen through the hole.
    var closeUp: CloseUp?
    @ViewBuilder let content: Content

    func makeUIViewController(context: Context) -> IrisController<Content> {
        let controller = IrisController(
            role: role, isOpen: isOpen, centre: centre, content: content
        )
        controller.opening = opening
        controller.closeUp = closeUp
        return controller
    }

    func updateUIViewController(
        _ controller: IrisController<Content>, context: Context
    ) {
        controller.host.rootView = content
        controller.closeUp = closeUp
        controller.set(isOpen: isOpen, fades: fades)
    }
}

/// How the circle moves.
enum IrisMove {
    static let opening = 0.5
    static let closing = 0.4
    /// The first post, which opens and stays.
    static let landing = 0.6
    static let fading = 0.25

    /// How much further than the corners it opens, so that it does not creep over
    /// them.
    static let beyond = 1.08
    /// When a landing circle passes the corners, in seconds from its start.
    static let landed = 0.4

    /// How much of its way a spring without a bounce has come after a time.
    static func sprung(at time: Double, duration: Double) -> Double {
        let turn = 2 * .pi * time / duration
        return 1 - (1 + turn) * exp(-turn)
    }

    static func radius(in size: CGSize, from centre: UnitPoint) -> CGFloat {
        let x = max(centre.x, 1 - centre.x) * size.width
        let y = max(centre.y, 1 - centre.y) * size.height
        return hypot(x, y) * beyond
    }
}

final class IrisController<Content: View>: UIViewController {
    /// Inside the hole and not the same as it: the content moves, and a mask moves with
    /// the layer it is on.
    let host: UIHostingController<Content>
    private let role: Iris<Content>.Role
    private let centre: UnitPoint
    private(set) var isOpen: Bool
    /// How long the circle takes to open.
    var opening = IrisMove.opening
    var closeUp: CloseUp?
    private let circle = CAShapeLayer()
    private var moves = 0

    init(role: Iris<Content>.Role, isOpen: Bool, centre: UnitPoint, content: Content) {
        self.role = role
        self.isOpen = isOpen
        self.centre = centre
        host = UIHostingController(rootView: content)
        super.init(nibName: nil, bundle: nil)
        host.safeAreaRegions = []
        circle.fillRule = .evenOdd
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        rest()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        circle.frame = view.bounds
    }

    /// Nothing of the content is left to see.
    private var isGone: Bool { isOpen == (role == .hole) }

    private func rest() {
        view.layer.mask = nil
        view.isHidden = isGone
        view.alpha = 1
    }

    func set(isOpen: Bool, fades: Bool) {
        guard isOpen != self.isOpen else { return }
        let from = circle.presentation()?.path ?? path(isOpen: self.isOpen)
        self.isOpen = isOpen
        moves += 1
        let move = moves
        let done = { [weak self] in
            guard let self, moves == move else { return }
            rest()
        }
        guard view.window != nil, view.bounds.width > 1 else { return rest() }
        view.isHidden = false
        if fades {
            view.layer.mask = nil
            view.alpha = isGone ? 1 : 0
            UIView.animate(withDuration: IrisMove.fading) { [self] in
                view.alpha = isGone ? 0 : 1
            } completion: { _ in done() }
            return
        }
        view.alpha = 1
        circle.frame = view.bounds
        view.layer.mask = circle
        circle.path = path(isOpen: isOpen)

        let opening = CASpringAnimation(perceptualDuration: opening, bounce: 0)
        let closing = CABasicAnimation()
        closing.duration = IrisMove.closing
        closing.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.3, 1)
        opening.duration = opening.settlingDuration
        let animation = isOpen ? opening : closing
        animation.keyPath = "path"
        animation.fromValue = from
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(done)
        circle.add(animation, forKey: "iris")
        if let page = seenThroughTheHole, let zoom = zoom(from: radius(of: from), with: animation) {
            page.add(zoom, forKey: "closeUp")
        }
        CATransaction.commit()
    }

    /// The page in the circle: this one's own content, or the page in front of the
    /// reader, which lies behind it.
    private var seenThroughTheHole: CALayer? {
        guard role == .hole else { return host.view.layer }
        guard let window = view.window else { return nil }
        let middle = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        func page(in view: UIView) -> UIView? {
            guard !(view is PagerPageCell) else {
                return view.convert(view.bounds, to: window).contains(middle) ? view : nil
            }
            return view.subviews.reversed().lazy.compactMap(page).first
        }
        return page(in: window)?.layer
    }

    /// The page grows and moves with the circle. Of a circle on its way it is known how
    /// far it is at any time, so every picture of the screen gets its own value.
    private func zoom(from: CGFloat, with move: CABasicAnimation) -> CAAnimation? {
        guard let closeUp else { return nil }
        let to = radius(isOpen: isOpen), size = view.bounds.size
        let steps = Int((move.duration * 120).rounded(.up))
        let zoom = CAKeyframeAnimation(keyPath: "transform")
        zoom.values = (0...steps).map { step in
            var part = Double(step) / Double(steps)
            if move is CASpringAnimation {
                part = IrisMove.sprung(at: part * move.duration, duration: opening)
            }
            return closeUp.transform(at: from + (to - from) * part, in: size)
        }
        zoom.duration = move.duration
        zoom.timingFunction = move.timingFunction
        return zoom
    }

    /// Of a circle that may be on its way. It is the last thing in the path, and it
    /// begins at its right end.
    private func radius(of path: CGPath) -> CGFloat {
        var start = CGPoint.zero
        path.applyWithBlock { element in
            if element.pointee.type == .moveToPoint { start = element.pointee.points[0] }
        }
        return max(0.5, start.x - view.bounds.width * centre.x)
    }

    private func radius(isOpen: Bool) -> CGFloat {
        isOpen ? IrisMove.radius(in: view.bounds.size, from: centre) : 0.5
    }

    private func path(isOpen: Bool) -> CGPath {
        let bounds = view.bounds
        let radius = radius(isOpen: isOpen)
        let path = CGMutablePath()
        if role == .hole { path.addRect(bounds) }
        path.addEllipse(in: CGRect(
            x: bounds.width * centre.x - radius, y: bounds.height * centre.y - radius,
            width: radius * 2, height: radius * 2
        ))
        return path
    }
}
