import SwiftUI

/// A page with something to say and one thing to do about it.
///
/// The end of the feed and every reason there might not be one are the same
/// screen: a few words from the left margin, one white button, and quieter
/// ways on underneath it. At the largest text sizes the words scroll and the
/// button stays where it is.
struct MessageScreen: View {
    struct Action {
        let title: String
        let perform: @MainActor () -> Void

        init(_ title: String, _ perform: @escaping @MainActor () -> Void) {
            self.title = title
            self.perform = perform
        }
    }

    let title: String
    let detail: String
    /// For VoiceOver, where the words name a gesture that means something else.
    var spokenDetail: String?
    var action: Action?
    var others: [Action] = []
    var safeAreaInsets = EdgeInsets()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { space in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(title)
                            .font(ReplayStyle.title)
                            .tracking(ReplayStyle.titleTracking)
                            .foregroundStyle(ReplayStyle.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(detail)
                            .accessibilityLabel(spokenDetail ?? detail)
                            .font(ReplayStyle.body)
                            .foregroundStyle(ReplayStyle.secondInk)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(
                        maxWidth: .infinity, minHeight: space.size.height,
                        alignment: .leading
                    )
                }
                .scrollBounceBehavior(.basedOnSize)
            }

            if let action {
                Button(action: action.perform) {
                    Text(action.title)
                        .font(ReplayStyle.buttonLabel)
                        .foregroundStyle(.black)
                        .multilineTextAlignment(.center)
                        .padding(.vertical, 15)
                        .padding(.horizontal, ReplayStyle.margin)
                        .frame(maxWidth: .infinity)
                        .background(ReplayStyle.ink, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 14)
            }
            ForEach(others, id: \.title) { other in
                Button(action: other.perform) {
                    Text(other.title)
                        .wordsAsButton()
                        .font(ReplayStyle.buttonLabel)
                        .foregroundStyle(ReplayStyle.secondInk)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: ReplayStyle.button)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
        .padding(.horizontal, ReplayStyle.margin)
        // Clear of the wordmark and the buttons beside it.
        .padding(.top, ReplayStyle.headerFloor + 14)
        .padding(.bottom, max(safeAreaInsets.bottom, 20) + 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
    }
}
