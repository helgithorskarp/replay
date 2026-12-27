import SwiftUI

/// What stands in front of the earth until somebody lets Replay see their photos:
/// a few words and one button.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    let opening: Opening

    @State private var hasAppeared = false
    @State private var isEarthWhole = false
    @State private var isAsking = false
    /// From the bottom of the glass to the top of the button.
    @State private var askHeight = ReplayStyle.pageButtonFloor + ReplayStyle.pageButton

    var body: some View {
        RoomReader { glass in
            ZStack(alignment: .bottom) {
                pitch.frame(width: glass.size.width, height: glass.size.height)
                ask
            }
        }
        .ignoresSafeArea()
        .opacity(hasAppeared && !isAsking ? 1 : 0)
        .allowsHitTesting(!isAsking)
        .task {
            opening.waitAsTheIcon(calm: reduceMotion)
            await opening.appear()
            // The words come while the earth is still closing.
            async let isWhole: Void = opening.arriveAsTheIcon()
            try? await Task.sleep(for: .seconds(0.3))
            withAnimation(.smooth(duration: 0.4)) { hasAppeared = true }
            await isWhole
            withAnimation(.easeOut(duration: 0.4)) { isEarthWhole = true }
        }
    }

    /// The words over the button. Too many for the glass at the largest sizes, and
    /// then they scroll.
    private var pitch: some View {
        PageWords(
            title: "Do you remember?",
            detail: "That’s what Manstu means in Icelandic.\nThe app turns your camera roll into posts.",
            // It would be a shadow on the cream of the icon.
            isOverNight: isEarthWhole || typeSize.isAccessibilitySize
        ) {
            Color.black.frame(height: askHeight).padding(.horizontal, -ReplayStyle.margin)
        }
        // Without this the earth behind could not be turned.
        .allowsHitTesting(typeSize.isAccessibilitySize)
    }

    // MARK: The question

    private var ask: some View {
        VStack(alignment: .leading, spacing: ReplayStyle.pageWordsGap) {
            Button("Make my feed", action: askForPhotos)
                .buttonStyle(PageButton())
                // After Start over the answer is already there, and nothing is asked again.
                .accessibilityHint(
                    model.photoAuthorization == .notDetermined ? "Asks for access to your photos" : ""
                )
            smallPrint
                .allowsHitTesting(false)
        }
        .padding(.bottom, Self.floor)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { askHeight = $0 }
        .padding(.horizontal, ReplayStyle.margin)
        // Past this size nothing would be left of the earth.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var smallPrint: some View {
        Text("No account, no uploads. All on this iPhone.\nFull access makes the best feed.")
            .font(ReplayStyle.small)
            .foregroundStyle(ReplayStyle.secondInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The last line stands as far down as the row under a button does elsewhere.
    private static let floor: CGFloat = 36

    /// Only the words leave. The system asks its question over a calm earth.
    private func askForPhotos() {
        guard !isAsking else { return }
        withAnimation(.easeOut(duration: 0.25)) { isAsking = true }
        Task {
            try? await Task.sleep(for: .seconds(0.25))
            await model.requestPhotoPermission()
            // Still nothing to go on with, so the words stand again.
            guard model.phase == .needsPermission else { return }
            withAnimation(ReplayStyle.reducedMotion) { isAsking = false }
        }
    }
}
