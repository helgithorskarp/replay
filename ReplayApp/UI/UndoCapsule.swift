import SwiftUI

/// "Story hidden", with the way back, for as long as there is one.
struct UndoCapsule: View {
    let undo: () -> Void

    var body: some View {
        // Side by side while there is room, one above the other at the largest
        // text sizes.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                words.padding(.leading, 20)
                button.padding(.trailing, 4)
            }
            VStack(spacing: 0) {
                words.padding(.top, 14)
                button.padding(.bottom, 8)
            }
            .padding(.horizontal, 20)
        }
        .foregroundStyle(ReplayStyle.ink)
        .controlGlass(in: .rect(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var words: some View {
        Text("Story hidden").font(ReplayStyle.body)
    }

    private var button: some View {
        Button(action: undo) {
            Text("Undo")
                .wordsAsButton()
                .font(ReplayStyle.body.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(minHeight: ReplayStyle.button)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Puts the story back in its place")
    }
}
