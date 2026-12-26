import ReplayCore
import SwiftUI

/// The marks under the words at the foot: one for each page of a post, or,
/// while the first feed is being made, one line that fills. It is one thing in
/// one place, so the line of the wait can become the marks of the first post.
struct PageMarks: View {
    enum Content: Equatable {
        case pages(count: Int, current: Int)
        case progress(Double)
    }

    /// The most room they take, however many pages there are.
    static let width: CGFloat = 128
    nonisolated static let height: CGFloat = 3

    let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch content {
            case let .pages(count, current):
                pages(count: count, current: current)
            case let .progress(part):
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.4))
                    Capsule().fill(.white)
                        .frame(width: max(Self.height, Self.width * min(1, max(0, part))))
                }
                .frame(width: Self.width)
            }
        }
        .frame(height: Self.height)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: content)
        // The post says which page it is on, and the wait how far it has come.
        .accessibilityHidden(true)
    }

    private func pages(count: Int, current: Int) -> some View {
        let shown = Self.shown(count: count, current: current)
        let full = CGFloat(shown.count) * 12 + CGFloat(shown.count - 1) * 4
        let scale = min(1, Self.width / full)
        return HStack(spacing: 4 * scale) {
            ForEach(shown, id: \.self) { page in
                Capsule()
                    .fill(.white.opacity(page == current ? 1 : 0.4))
                    .frame(width: 12 * scale)
            }
        }
    }

    /// A very long post shows only the marks around the page in front.
    nonisolated static func shown(count: Int, current: Int) -> Range<Int> {
        guard count >= 25 else { return 0..<max(1, count) }
        let first = min(max(0, current - 7), count - 15)
        return first..<(first + 15)
    }
}

extension View {
    /// Stands on the line at the foot, centred on it whether it is one line
    /// high or two. For views that fill the whole screen, past the safe area.
    func onTheFootLine(_ side: HorizontalAlignment = .leading) -> some View {
        standing(side, centre: ReplayStyle.footCentre)
    }

    /// The words of a post, or what is said in their place: on the line, beside
    /// the capsule. Three lines of large type would run into the marks beneath, so
    /// they grow upwards from there. At the accessibility sizes they leave the
    /// line and take the whole width above the capsule, at most twice as large as
    /// usual: past that the page is a sign with a photograph behind it. The words
    /// of a post have a place of their own there; see `PostCaption`.
    func standsAsCaption() -> some View { modifier(CaptionPlace()) }

    /// Stands where the page marks stand.
    func underTheFootLine() -> some View {
        standing(.leading, centre: ReplayStyle.marksCentre)
    }

    private func standing(_ side: HorizontalAlignment, centre: CGFloat) -> some View {
        alignmentGuide(.bottom) { @Sendable in $0[VerticalAlignment.center] + centre }
            .padding(.horizontal, ReplayStyle.margin)
            .frame(
                maxWidth: .infinity, maxHeight: .infinity,
                alignment: Alignment(horizontal: side, vertical: .bottom)
            )
    }
}

struct CaptionPlace: ViewModifier {
    static let largest = DynamicTypeSize.accessibility2
    /// The least room a date has on the line at the accessibility sizes: what
    /// stands above it stands clear of the capsule beside it, and what it leaves
    /// free under it is the marks'.
    static let dateRow: CGFloat = 60
    /// What is left free at the right of ordinary words: the capsule, and a gap.
    @MainActor static var besideTheCapsule: CGFloat {
        ReplayStyle.margin + ReplayStyle.capsule.width + 14
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    /// How far above the bottom of the glass words of this height begin. SwiftUI
    /// asks on a thread of its own while anything on the page fades, so this
    /// must not look anything up on the main one: that ended the app.
    nonisolated static func top(
        ofWords height: CGFloat, isLarge: Bool, on glass: PageSize
    ) -> CGFloat {
        let line = glass.line, marks = glass.height - glass.marksCentre
        return isLarge
            ? height + line + ReplayStyle.button / 2 + 12
            : max(height / 2 + line, height + marks + PageMarks.height + 4)
    }

    func body(content: Content) -> some View {
        let isLarge = typeSize.isAccessibilitySize, glass = ReplayStyle.glass
        content
            .dynamicTypeSize(...Self.largest)
            .alignmentGuide(.bottom) { @Sendable in
                Self.top(ofWords: $0.height, isLarge: isLarge, on: glass)
            }
            .padding(.leading, ReplayStyle.margin)
            .padding(.trailing, isLarge ? ReplayStyle.margin : Self.besideTheCapsule)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}
