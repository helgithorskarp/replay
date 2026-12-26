import SwiftUI
import UIKit

/// The words of one page as something that can be pressed: where they stand on
/// the glass, and whether a finger is on them.
@Observable @MainActor
final class CaptionButton {
    fileprivate(set) var isPressed = false
    /// How often the name of the place has said that it is one.
    private(set) var breaths = 0
    @ObservationIgnored private var frame = CGRect.null

    func breathe() { breaths += 1 }

    func stand(at frame: CGRect) { self.frame = frame }

    /// As wide as the words and never lower than a finger needs. What is beside
    /// them belongs to the photograph.
    func contains(_ point: CGPoint) -> Bool {
        frame.insetBy(dx: 0, dy: min(0, (frame.height - ReplayStyle.button) / 2)).contains(point)
    }
}

extension EnvironmentValues {
    @Entry var captionButton: CaptionButton?
}

/// Answers the finger like every button of the app.
struct AnswersAsAButton: ViewModifier {
    @Environment(\.captionButton) private var button
    nonisolated static let page = "page"

    func body(content: Content) -> some View {
        let isPressed = button?.isPressed == true
        content
            .scaleEffect(isPressed ? 0.97 : 1)
            .opacity(isPressed ? 0.88 : 1)
            .animation(.easeOut(duration: 0.12), value: isPressed)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named(Self.page))
            } action: {
                button?.stand(at: $0)
            }
    }
}

/// The name of the place grows a little and is as it was.
struct Breathes: ViewModifier {
    @Environment(\.captionButton) private var button

    func body(content: Content) -> some View {
        content.keyframeAnimator(
            initialValue: 1, trigger: button?.breaths ?? 0
        ) { words, scale in
            words.scaleEffect(scale, anchor: .leading)
        } keyframes: { _ in
            CubicKeyframe(1.04, duration: 0.25)
            CubicKeyframe(1, duration: 0.25)
        }
    }
}

/// A tap on the words of the page in front. A recogniser on the pager and not a
/// button on the page: a swipe that begins on the words turns the page like any
/// other, a hold there holds, and a tap is answered at once and does not wait to
/// see whether a second one makes a heart of it.
final class CaptionPress: UIGestureRecognizer {
    /// The words at a place on the glass, if a tap on them leads anywhere.
    private let words: (CGPoint) -> CaptionButton?
    private let tapped: () -> Void
    private var button: CaptionButton?
    private var start = CGPoint.zero

    init(words: @escaping (CGPoint) -> CaptionButton?, tapped: @escaping () -> Void) {
        self.words = words
        self.tapped = tapped
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(recognised))
    }

    @objc private func recognised() { tapped() }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        start = touches.first?.location(in: nil) ?? .zero
        guard event.touches(for: self)?.count == 1, let button = words(start) else {
            state = .failed
            return
        }
        self.button = button
        button.isPressed = true
        // The first time of all it has to be compiled, and a finger is slower.
        Task.detached(priority: .userInitiated) { _ = GlobePainter.shared }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let now = touches.first?.location(in: nil) else { return }
        if hypot(now.x - start.x, now.y - start.y) > 10 { state = .failed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .ended }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

    /// A swipe, a hold and a pinch take the finger away. The page's own taps have
    /// it from the first moment and do not.
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer || other is UILongPressGestureRecognizer
            || other is UIPinchGestureRecognizer
    }

    override func reset() {
        button?.isPressed = false
        button = nil
    }
}
