import ReplayCore
import SwiftUI

/// What stands behind and over the pictures: the night, the two shades and the
/// caption. The feed, the intro and the loading screen all draw these.

extension EnvironmentValues {
    /// The name in the caption over this page. A long one takes two lines, and
    /// the shade has to reach as far up as it does.
    @Entry var captionPlace: String?
    /// The name of the app and the clock stand over this page for as long as it
    /// is there. In the feed they come and go; see `FeedLook`.
    @Entry var topStands = false
}

/// How much higher than two 13pt lines the caption reaches at the reader's own
/// text size. The dark part of the bottom shade reaches as far up as the words
/// do.
struct CaptionGrowth: DynamicProperty {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.captionPlace) private var place

    @MainActor func points(on pageWidth: CGFloat) -> CGFloat {
        let type = UITraitCollection(
            preferredContentSizeCategory: .init(min(typeSize, CaptionPlace.largest))
        )
        let font = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: type)
        let line = font.lineHeight.rounded(.up)
        let isLarge = typeSize.isAccessibilitySize
        let room = pageWidth - ReplayStyle.margin
            - (isLarge ? ReplayStyle.margin : CaptionPlace.besideTheCapsule)
        func height(_ words: String, _ weight: UIFont.Weight) -> CGFloat {
            let font = UIFont.systemFont(ofSize: font.pointSize, weight: weight)
            let width = (words as NSString).size(withAttributes: [.font: font]).width
            return width > room ? 2 * line : line
        }
        // The accessibility sizes give the date a second line too, and any date
        // is about as long as this one.
        var words = isLarge ? height("28 to 30 September 2025", .regular) : line
        if let place, !place.isEmpty {
            words += height(place, .semibold) + PageMetrics.copyGap
        }
        let glass = ReplayStyle.glass
        let top = CaptionPlace.top(ofWords: words, isLarge: isLarge, on: glass)
        return max(0, top - (glass.height - glass.captionTop))
    }
}

/// One flat colour behind every page, nearly black, in the pictures' own hue.
/// Nothing is ever drawn over it but pictures and words.
struct PageGround: View {
    let color: PlateColor

    var body: some View {
        Color(red: color.red, green: color.green, blue: color.blue)
            .accessibilityHidden(true)
    }
}

extension PageSize {
    init(_ size: CGSize) {
        self.init(width: size.width, height: size.height)
    }
}

extension PageShade {
    /// The light under the words was measured for two ordinary lines and a
    /// little above them. Words that have grown past that and stand on a
    /// picture get the whole shade.
    func under(
        _ pictures: [PagePicture], captionGrowth: CGFloat, on page: PageSize
    ) -> PageShade {
        guard captionGrowth > 18 else { return self }
        let top = page.captionTop - Double(captionGrowth)
        let isOnAPicture = pictures.contains { $0.y + $0.height > top }
        // A clip has the whole of it already, and keeps its short rise.
        return isOnAPicture && bottom < 1 ? PageShade(top: self.top, bottom: 1) : self
    }
}

/// The two shades that keep white type readable over a photograph, the size of
/// the page and as strong as the page asks for. `PageMetrics` holds the numbers
/// of the full ones.
struct PageShades: View {
    @Environment(FeedLook.self) private var look: FeedLook?
    @Environment(\.topStands) private var topStands
    var shade = PageShade.full
    /// How far above its place in the feed the caption stands. The welcome lifts
    /// it clear of its button.
    var captionLift: CGFloat = 0
    private let growth = CaptionGrowth()

    var body: some View {
        // Belongs to the name of the app and the buttons beside it, and is
        // there as long as they are. The name already stands over the first post
        // while that is uncovered.
        let hasTop = topStands || look.map { $0.showsTop || $0.isArriving } == true
        RoomReader { page in
            // Each hangs from its own edge and neither takes any room: on a small
            // phone at the largest text the two together are taller than the page.
            Color.clear
                .overlay(alignment: .top) {
                    gradient(
                        PageMetrics.topScrim, strength: shade.top, from: .top, to: .bottom
                    )
                    .opacity(hasTop ? 1 : 0)
                    .animation(look?.pace, value: hasTop)
                }
                .overlay(alignment: .top) {
                    // A phone with a home button keeps its clock, which has no
                    // place of its own beside the picture there.
                    if ReplayStyle.keepsItsClock {
                        gradient(
                            PageMetrics.clockScrim, strength: shade.top,
                            from: .top, to: .bottom
                        )
                        .opacity(hasTop ? 0 : 1)
                        .animation(look?.pace, value: hasTop)
                        .clearsForLooking()
                    }
                }
                .overlay(alignment: .bottom) {
                    gradient(
                        PageMetrics.bottomScrim(
                            line: ReplayStyle.footCentre + captionLift,
                            captionGrowth: growth.points(on: page.size.width),
                            reach: shade.reach
                        ),
                        strength: shade.bottom, from: .bottom, to: .top
                    )
                    .clearsForLooking()
                }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func gradient(
        _ stops: [PageMetrics.ScrimStop], strength: Double,
        from: UnitPoint, to: UnitPoint
    ) -> some View {
        let reach = stops.last?.distance ?? 1
        if strength > 0 {
            LinearGradient(
                stops: stops.map {
                    Gradient.Stop(
                        color: .black.opacity($0.alpha * strength),
                        location: $0.distance / reach
                    )
                },
                startPoint: from, endPoint: to
            )
            .frame(height: reach)
        }
    }
}

/// Where and when, in one quiet voice: the place, and the date beneath it.
struct FeedPostCopy: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    /// `nil` for a post that has none, which prints the date alone.
    let place: String?
    let date: String?
    /// On the plain ground white needs no help.
    var isOnAPicture = true

    var body: some View {
        VStack(alignment: .leading, spacing: PageMetrics.copyGap) {
            if let place, !place.isEmpty {
                // A long name gets a little smaller, and then a second line.
                line(place, font: ReplayStyle.smallStrong, lines: 2)
            }
            if let date, !date.isEmpty {
                line(date, font: ReplayStyle.small, lines: typeSize.isAccessibilitySize ? 2 : 1)
            }
        }
        .foregroundStyle(ReplayStyle.ink)
        .shadow(color: .black.opacity(isOnAPicture ? 0.35 : 0), radius: 6, y: 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func line(_ text: String, font: Font, lines: Int) -> some View {
        Text(text)
            .font(font)
            .lineLimit(lines)
            .minimumScaleFactor(0.85)
    }
}
