import SwiftUI

/// The material behind every floating control: system glass, or solid dark when
/// the reader has asked for less transparency. Never on content.
private struct ControlGlass<Outline: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let outline: Outline

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(ReplayStyle.solidControl, in: outline)
                .overlay { outline.stroke(.white.opacity(0.25), lineWidth: 1) }
        } else {
            content.glassEffect(.regular.interactive(), in: outline)
        }
    }
}

extension View {
    func controlGlass(in outline: some Shape) -> some View {
        modifier(ControlGlass(outline: outline))
    }
}
