import SwiftUI
import UIKit

extension View {
    /// Smart Invert is for light screens. Here it would turn the photographs
    /// into negatives and the dark around them white.
    ///
    /// For the root of the app and of every sheet. It is asked of the UIKit
    /// view each screen stands on, because that is what the system looks at:
    /// SwiftUI's own modifier marks no view at all, and the feed's pages are
    /// UIKit's.
    func keepsItsColours() -> some View {
        onAppear {
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            for window in windows {
                var screen = window.rootViewController
                while let shown = screen {
                    shown.view.accessibilityIgnoresInvertColors = true
                    screen = shown.presentedViewController
                }
            }
        }
    }
}
