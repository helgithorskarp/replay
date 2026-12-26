import SwiftUI

/// The material behind every floating control: system glass, or solid dark when
/// the reader has asked for less transparency. Never on content, and one shape
/// for controls that stand together.
///
/// Glass at half its opacity is a grey plate, so it never fades: what comes and
/// goes is taken out of its `GlassEffectContainer`, and the glass materialises.
///
/// It is the clear kind with black in it, because the signs on it are always
/// white: enough black for 3 to 1 over a white picture without a shade. The
/// regular kind turns white over such a picture, and it came back white on the
/// dark page after one. On the plain ground black glass is only an outline, and
/// there it has a little white in it instead.
private struct ControlGlass<Outline: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let outline: Outline
    let isOnGround: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(ReplayStyle.solidControl, in: outline)
                .overlay { outline.stroke(.white.opacity(0.25), lineWidth: 1) }
                .transition(.opacity)
        } else {
            content
                .glassEffect(
                    .clear.tint(isOnGround ? .white.opacity(0.12) : .black.opacity(0.6))
                        .interactive(),
                    in: outline
                )
                .glassEffectTransition(.materialize)
        }
    }
}

/// A button that is only words, for a reader who has asked for button shapes.
/// The plain style draws none.
private struct WordsAsButton: ViewModifier {
    @Environment(\.accessibilityShowButtonShapes) private var showsShapes

    func body(content: Content) -> some View {
        content.underline(showsShapes)
    }
}

extension View {
    func wordsAsButton() -> some View { modifier(WordsAsButton()) }

    func controlGlass(in outline: some Shape, onGround: Bool = false) -> some View {
        modifier(ControlGlass(outline: outline, isOnGround: onGround))
    }
}

/// Two neighbouring buttons on one piece of glass, at the top and at the foot.
/// Always of one size, and never with words in it.
struct ControlCapsule<Buttons: View>: View {
    @ViewBuilder let buttons: Buttons

    var body: some View {
        HStack(spacing: 0) { buttons }
            .buttonStyle(.plain)
            .padding(.horizontal, (ReplayStyle.capsule.width - 2 * ReplayStyle.button) / 2)
            .frame(height: ReplayStyle.capsule.height)
            .controlGlass(in: .capsule)
    }
}

/// One button on a round piece of glass of its own.
struct RoundButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { ControlSign(systemImage: systemImage) }
            .buttonStyle(.plain)
            .controlGlass(in: .circle)
            .accessibilityLabel(label)
            .accessibilityShowsLargeContentViewer { Label(label, systemImage: systemImage) }
    }
}

/// One sign in a capsule, and everything around it that answers the finger.
struct ControlSign: View {
    let systemImage: String
    var tint = ReplayStyle.ink
    /// Moves a sign whose weight is not in its middle.
    var lift: CGFloat = 0

    var body: some View {
        Image(systemName: systemImage)
            .font(ReplayStyle.capsuleGlyph)
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(tint)
            .offset(y: -lift)
            .frame(width: ReplayStyle.button, height: ReplayStyle.button)
            .contentShape(.rect)
    }
}
