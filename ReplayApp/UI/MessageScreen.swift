import SwiftUI

/// Every page that has something to say instead of a photograph: the earth, and
/// at the foot a few words and one thing to do about them.
///
/// The end of the feed and every reason there might not be one are this screen.
/// The words stand on the button and in the same place without one. Where the
/// phone is short they reach over the earth, which goes out into the dark
/// behind them; at the largest text sizes they scroll and the button stays.
struct MessageScreen: View {
    struct Action {
        let title: String
        let perform: @MainActor () -> Void

        init(_ title: String, _ perform: @escaping @MainActor () -> Void) {
            self.title = title
            self.perform = perform
        }
    }

    struct Words {
        let title: String
        let detail: String
        /// For VoiceOver, where the words name a gesture that means something else.
        var spokenDetail: String?
        /// White: Replay needs something from the reader.
        var action: Action?
        /// A way on that nobody has to take. Under the white button it is quiet,
        /// and without one it stands in its place, on glass.
        var other: Action?
        /// Sends a picture of the page. The way on then stands beside it, where
        /// a post has its heart and its share.
        var share: (@MainActor () -> Void)?
    }

    /// Nil while it is not known yet what there is to say.
    let words: Words?
    let earth: PageEarth.Light
    @Environment(\.dynamicTypeSize) private var textSize

    init(_ words: Words?, earth: PageEarth.Light = .dark) {
        self.words = words
        self.earth = earth
    }

    init(
        title: String, detail: String, spokenDetail: String? = nil,
        action: Action? = nil, other: Action? = nil, earth: PageEarth.Light = .dark
    ) {
        self.init(
            Words(
                title: title, detail: detail, spokenDetail: spokenDetail,
                action: action, other: other
            ),
            earth: earth
        )
    }

    var body: some View {
        ZStack {
            PageEarth(light: earth)
            if let words {
                PageWords(title: words.title, detail: words.detail, spoken: words.spokenDetail) {
                    foot(of: words)
                }
                // Only the words change, and the earth stays.
                .id(words.title)
                .transition(.opacity)
            }
        }
        .animation(ReplayStyle.reducedMotion, value: words?.title)
    }

    @ViewBuilder
    private func foot(of words: Words) -> some View {
        if let share = words.share {
            GlassEffectContainer(spacing: 0) {
                HStack(spacing: 10) {
                    if let main = words.other {
                        Button(main.title, action: main.perform)
                            .buttonStyle(PageButton(isGlass: true, height: ReplayStyle.button))
                    }
                    Button(action: share) {
                        Image(systemName: "square.and.arrow.up")
                            .font(ReplayStyle.capsuleGlyph)
                            .foregroundStyle(ReplayStyle.ink)
                            .offset(y: -1)
                            .frame(width: ReplayStyle.button, height: ReplayStyle.button)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .controlGlass(in: .circle, onGround: true)
                    .accessibilityLabel("Share")
                    .accessibilityShowsLargeContentViewer {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .padding(.bottom, ReplayStyle.footCentre - ReplayStyle.button / 2)
        } else {
            column(of: words)
        }
    }

    private func column(of words: Words) -> some View {
        let main = words.action ?? words.other
        let second = words.action == nil ? nil : words.other
        return VStack(spacing: Self.rowGap) {
            if let main {
                Button(main.title, action: main.perform)
                    .buttonStyle(PageButton(isGlass: words.action == nil))
            } else if !textSize.isAccessibilitySize {
                Color.clear.frame(height: ReplayStyle.pageButton)
            }
            if let second {
                Button(action: second.perform) {
                    Text(second.title)
                        .wordsAsButton()
                        .font(ReplayStyle.buttonLabel)
                        .foregroundStyle(ReplayStyle.secondInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .dynamicTypeSize(...PageButton.largestText)
                        .frame(maxWidth: .infinity, minHeight: ReplayStyle.button)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        // The button stands at the same height with a row under it and without.
        // At the largest text, words without a button reach as far down as the row.
        .padding(.bottom, second != nil || main == nil && textSize.isAccessibilitySize
            ? ReplayStyle.pageButtonFloor - ReplayStyle.button - Self.rowGap
            : ReplayStyle.pageButtonFloor)
    }

    private static var rowGap: CGFloat { 4 }
}

/// The words at the foot of a page of the earth, and what they stand on.
struct PageWords<Foot: View>: View {
    let title: String
    let detail: String
    var spoken: String?
    /// Whether the earth goes out behind the words.
    var isOverNight = true
    /// Reaches down to the edge of the glass.
    @ViewBuilder let foot: Foot

    /// Where the earth goes out behind the words.
    private static var dusk: CGFloat { 64 }
    /// Words that scroll go out below the name of the app and above the button.
    private static var edge: CGFloat { 20 }

    var body: some View {
        VStack(spacing: ReplayStyle.pageWordsGap - Self.edge) {
            RoomReader { space in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(title)
                            .font(ReplayStyle.title)
                            .tracking(ReplayStyle.titleTracking)
                            .foregroundStyle(ReplayStyle.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(detail)
                            .font(ReplayStyle.body)
                            .foregroundStyle(ReplayStyle.secondInk)
                            .accessibilityLabel(spoken ?? detail)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ReplayStyle.margin)
                    .background(alignment: .bottom) { night.opacity(isOverNight ? 1 : 0) }
                    // At rest nothing of them stands where they go out.
                    .padding(.vertical, Self.edge)
                    .frame(minHeight: space.size.height, alignment: .bottom)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [.clear, .black], startPoint: .top, endPoint: .bottom
                        )
                        .frame(height: Self.edge)
                        Color.black
                        LinearGradient(
                            colors: [.black, .clear], startPoint: .top, endPoint: .bottom
                        )
                        .frame(height: Self.edge)
                    }
                }
            }
            .padding(.top, ReplayStyle.headerFloor)
            foot
                .padding(.horizontal, ReplayStyle.margin)
        }
    }

    private var night: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black.opacity(0.55), location: 0.5),
                .init(color: .black, location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .frame(height: Self.dusk)
        .frame(maxHeight: .infinity, alignment: .top)
        .background { Color.black.padding(.top, Self.dusk) }
        .padding(.top, -Self.dusk)
        .accessibilityHidden(true)
    }
}

/// The one button of a page of words. White when Replay needs something from
/// the reader, glass when it is only a way on.
struct PageButton: ButtonStyle {
    var isGlass = false
    var height = ReplayStyle.pageButton
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Beyond this a button would be two lines, and the words need the room more.
    static let largestText = DynamicTypeSize.accessibility3
    /// How much smaller than that the words may get to fit: down to their ordinary
    /// size and no further. A price is never cut short.
    static let smallest: CGFloat = 0.45

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(ReplayStyle.buttonLabel)
            .foregroundStyle(isGlass ? ReplayStyle.ink : .black)
            .lineLimit(1)
            .minimumScaleFactor(Self.smallest)
            .dynamicTypeSize(...Self.largestText)
            .padding(.vertical, 6)
            .padding(.horizontal, ReplayStyle.margin)
            .frame(maxWidth: .infinity, minHeight: height)
            .contentShape(.capsule)
        if isGlass {
            // The glass answers the finger by itself.
            label.controlGlass(in: .capsule, onGround: true)
        } else {
            label
                .background(.white.opacity(configuration.isPressed ? 0.88 : 1), in: .capsule)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}
