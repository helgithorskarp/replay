import SwiftUI
import UIKit

/// Holds `FeedFoot` still over the moving pages, and yet inside the pager: a
/// swipe that begins on a button turns the page like any other, which nothing
/// that lies beside a scroll view can do.
final class PagerFoot: UIView {
    private let content: UIView
    private let isAButton: (CGPoint) -> Bool
    private var heart: FlyingHeart?

    init(content: UIView, isAButton: @escaping (CGPoint) -> Bool) {
        self.content = content
        self.isAButton = isAButton
        super.init(frame: .zero)
        content.backgroundColor = .clear
        addSubview(content)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        content.frame = bounds
    }

    /// Everything but the buttons belongs to the photograph beneath.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        isAButton(point)
    }

    /// The middle of the heart in the capsule.
    private var heartPlace: CGPoint {
        CGPoint(
            x: bounds.maxX - ReplayStyle.margin
                - ReplayStyle.capsule.width / 2 - ReplayStyle.button / 2,
            y: bounds.maxY - ReplayStyle.footCentre
        )
    }

    /// Shows a heart where the finger was. A new one flies to its button and
    /// says when it is there; on a post that has one already it only answers.
    func giveHeart(at touch: CGPoint, landed: (() -> Void)?) {
        finishHeart()
        let heart = FlyingHeart()
        self.heart = heart
        addSubview(heart)
        heart.fly(
            from: touch, to: landed == nil ? nil : heartPlace, in: bounds
        ) { [weak self, weak heart] in
            landed?()
            if let heart, self?.heart === heart { self?.heart = nil }
        }
    }

    /// The page is leaving, or another heart is coming.
    func finishHeart() {
        heart?.finish()
        heart = nil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}

/// A white heart that is born under the finger and turns red on its way to the
/// button. Core Animation moves it, so a busy app cannot make it stumble.
private final class FlyingHeart: UIView {
    /// As large as a heart of this many points.
    private static let size: CGFloat = 72
    private static let birth = 0.28, rest = 0.14, flight = 0.36

    private let shape = UIView()
    private var ended: (() -> Void)?

    func fly(
        from touch: CGPoint, to place: CGPoint?, in room: CGRect,
        ended: @escaping () -> Void
    ) {
        self.ended = ended
        isUserInteractionEnabled = false
        let configuration = UIImage.SymbolConfiguration(
            pointSize: Self.size, weight: .semibold
        )
        let picture = UIImage(systemName: "heart.fill", withConfiguration: configuration)
        let white = UIImageView(image: picture), red = UIImageView(image: picture)
        white.tintColor = .white
        red.tintColor = UIColor(ReplayStyle.liked)
        red.alpha = 0
        bounds = white.bounds
        shape.frame = bounds
        shape.addSubview(white)
        shape.addSubview(red)
        addSubview(shape)
        shape.layer.shadowColor = UIColor.black.cgColor
        shape.layer.shadowOpacity = 0.3
        shape.layer.shadowRadius = 12
        // Above the finger, which would hide it, and never over the edge.
        let inside = room.insetBy(dx: 24 + bounds.width / 2, dy: 24 + bounds.height / 2)
        center = CGPoint(
            x: min(max(inside.minX, touch.x), inside.maxX),
            y: min(max(inside.minY, touch.y - 48), inside.maxY)
        )

        if UIAccessibility.isReduceMotionEnabled {
            // It stays where it is, and the button fills by itself.
            if place != nil { arrive() }
            fade(from: 0, to: 1, over: 0.15)
            leave(after: 0.5)
            return
        }
        fade(from: 0, to: 1, over: 0.08)
        let spring = CASpringAnimation(perceptualDuration: Self.birth, bounce: 0.4)
        spring.keyPath = "transform.scale"
        spring.fromValue = 0.4
        spring.toValue = 1
        spring.duration = spring.settlingDuration
        shape.layer.add(spring, forKey: "birth")
        guard let place else { return leave(after: Self.birth + 0.2) }

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            // The button fills beneath it before it goes, and nobody sees the
            // one become the other.
            self?.arrive()
            self?.leave(after: 0.05, over: 0.1)
        }
        // Outwards first and then down, as a thing that is thrown.
        let path = UIBezierPath()
        path.move(to: center)
        path.addQuadCurve(to: place, controlPoint: CGPoint(
            x: center.x + (place.x - center.x) * 0.72,
            y: center.y + (place.y - center.y) * 0.28
        ))
        let along = CAKeyframeAnimation(keyPath: "position")
        along.path = path.cgPath
        along.calculationMode = .paced
        let smaller = CABasicAnimation(keyPath: "transform.scale")
        smaller.fromValue = 1
        smaller.toValue = 17 / Self.size
        let redder = CABasicAnimation(keyPath: "opacity")
        redder.fromValue = 0
        redder.toValue = 1
        for (name, animation, layer) in [
            ("along", along, self.layer), ("smaller", smaller, self.layer),
            ("redder", redder, red.layer),
        ] as [(String, CAAnimation, CALayer)] {
            animation.beginTime = CACurrentMediaTime() + Self.birth + Self.rest
            animation.duration = Self.flight
            animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.3, 1)
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: name)
        }
        CATransaction.commit()
    }

    private func arrive() {
        let ended = ended
        self.ended = nil
        ended?()
    }

    /// Wherever it is, it has arrived.
    func finish() {
        layer.removeAllAnimations()
        removeFromSuperview()
        arrive()
    }

    private func fade(from: CGFloat, to: CGFloat, over seconds: Double) {
        shape.alpha = from
        UIView.animate(withDuration: seconds, delay: 0, options: .curveEaseOut) {
            self.shape.alpha = to
        }
    }

    private func leave(after seconds: Double, over fading: Double = 0.25) {
        UIView.animate(withDuration: fading, delay: seconds, options: .curveEaseOut) {
            self.shape.alpha = 0
        } completion: { _ in
            self.finish()
        }
    }
}
