import SwiftUI

/// The light a photograph opens out of: for a moment it is all there is in the
/// circle, and then it has become the photograph. Without it a dark one would open
/// as a black hole.
struct IrisLight: UIViewRepresentable {
    let isOpen: Bool
    let centre: UnitPoint

    func makeUIView(context: Context) -> Light { Light(centre: centre, isOpen: isOpen) }

    func updateUIView(_ light: Light, context: Context) { light.set(isOpen: isOpen) }

    final class Light: UIView {
        private static let radius: CGFloat = 150
        private static let seconds = 0.26
        private let centre: UnitPoint
        private var isOpen: Bool
        private let glow = CAGradientLayer()

        init(centre: UnitPoint, isOpen: Bool) {
            self.centre = centre
            self.isOpen = isOpen
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            glow.type = .radial
            glow.startPoint = CGPoint(x: 0.5, y: 0.5)
            glow.endPoint = CGPoint(x: 1, y: 1)
            glow.colors = [
                UIColor(red: 1, green: 0.97, blue: 0.92, alpha: 1).cgColor,
                UIColor(red: 1, green: 0.88, blue: 0.72, alpha: 0.7).cgColor,
                UIColor(red: 1, green: 0.74, blue: 0.48, alpha: 0).cgColor,
            ]
            glow.locations = [0, 0.4, 1]
            glow.opacity = 0
            layer.addSublayer(glow)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            glow.bounds.size = CGSize(width: Self.radius * 2, height: Self.radius * 2)
            glow.position = CGPoint(
                x: bounds.width * centre.x, y: bounds.height * centre.y
            )
            CATransaction.commit()
        }

        func set(isOpen: Bool) {
            guard isOpen != self.isOpen else { return }
            self.isOpen = isOpen
            guard isOpen, window != nil else { return }
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.08
            grow.toValue = 1
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 1, 0]
            fade.keyTimes = [0, 0.3, 1]
            let both = CAAnimationGroup()
            both.animations = [grow, fade]
            both.duration = Self.seconds
            both.timingFunction = CAMediaTimingFunction(name: .easeOut)
            glow.add(both, forKey: "light")
        }
    }
}
