import UIKit

/// What the hand feels. A page turn is not here on purpose: the scroll already
/// answers.
@MainActor
enum Haptics {
    /// A heart, by either route. Taking one away is silent.
    static func heart() { light() }
    /// Press and hold has cleared the screen.
    static func hold() { light() }

    private static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
