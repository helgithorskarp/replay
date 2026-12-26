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
    @ViewBuilder let content: Content

    func makeUIViewController(context: Context) -> IrisController<Content> {
        let controller = IrisController(
            role: role, isOpen: isOpen, centre: centre, content: content
        )
        controller.opening = opening
        return controller
    }

    func updateUIViewController(
        _ controller: IrisController<Content>, context: Context
    ) {
        controller.rootView = content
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

    static func radius(in size: CGSize, from centre: UnitPoint) -> CGFloat {
        let x = max(centre.x, 1 - centre.x) * size.width
        let y = max(centre.y, 1 - centre.y) * size.height
        return hypot(x, y) * beyond
    }
}

final class IrisController<Content: View>: UIHostingController<Content> {
    private let role: Iris<Content>.Role
    private let centre: UnitPoint
    private(set) var isOpen: Bool
    /// How long the circle takes to open.
    var opening = IrisMove.opening
    private let circle = CAShapeLayer()
    private var moves = 0

    init(role: Iris<Content>.Role, isOpen: Bool, centre: UnitPoint, content: Content) {
        self.role = role
        self.isOpen = isOpen
        self.centre = centre
        super.init(rootView: content)
        safeAreaRegions = []
        circle.fillRule = .evenOdd
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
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
        CATransaction.commit()
    }

    private func path(isOpen: Bool) -> CGPath {
        let bounds = view.bounds
        let radius = isOpen ? IrisMove.radius(in: bounds.size, from: centre) : 0.5
        let path = CGMutablePath()
        if role == .hole { path.addRect(bounds) }
        path.addEllipse(in: CGRect(
            x: bounds.width * centre.x - radius, y: bounds.height * centre.y - radius,
            width: radius * 2, height: radius * 2
        ))
        return path
    }
}
