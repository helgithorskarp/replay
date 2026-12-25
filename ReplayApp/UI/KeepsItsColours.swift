import SwiftUI
import UIKit

extension View {
    /// Smart Invert is for light screens. Here it would turn the photographs
    /// into negatives and the dark around them white.
    ///
    /// For the root of a screen, and of every sheet. It is asked of the UIKit
    /// view the screen stands on, because that is what the system looks at:
    /// SwiftUI's own modifier marks no view at all, and the feed's pages are
    /// UIKit's.
    func keepsItsColours() -> some View {
        background { ScreenFinder().accessibilityHidden(true) }
    }
}

private struct ScreenFinder: UIViewRepresentable {
    final class Finder: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            var screen = window?.rootViewController
            while let shown = screen {
                shown.view.accessibilityIgnoresInvertColors = true
                screen = shown.presentedViewController
            }
        }
    }

    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: Finder, context: Context) {}
}
