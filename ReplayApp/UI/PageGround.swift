import ReplayCore
import SwiftUI

/// What stands behind and over the pictures: the night, the two shades and the
/// caption. The feed, the intro and the loading screen all draw these.

/// How much taller than two 13pt lines the reader's own text size makes the
/// caption. The dark part of the bottom shade reaches as far up as the words
/// do.
struct CaptionGrowth: DynamicProperty {
    @ScaledMetric(relativeTo: .footnote) private var line: CGFloat = 16
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Two lines at every ordinary size. The accessibility sizes let the place
    /// and the date take two each.
    static func linesPerFact(_ typeSize: DynamicTypeSize) -> Int {
        typeSize.isAccessibilitySize ? 2 : 1
    }

    var points: CGFloat {
        max(0, line * CGFloat(2 * Self.linesPerFact(typeSize)) - 32)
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
        self.init(width: Double(size.width), height: Double(size.height))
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
        return isOnAPicture ? PageShade(top: self.top, bottom: 1) : self
    }
}

/// The two shades that keep white type readable over a photograph, the size of
/// the page and as strong as the page asks for. `PageMetrics` holds the numbers
/// of the full ones.
struct PageShades: View {
    var shade = PageShade.full
    /// How far above its place in the feed the caption stands. The intro lifts
    /// it clear of its button.
    var captionLift: CGFloat = 0
    private let growth = CaptionGrowth()

    var body: some View {
        // Each hangs from its own edge and neither takes any room: on a small
        // phone at the largest text the two together are taller than the page.
        Color.clear
            .overlay(alignment: .top) {
                gradient(
                    PageMetrics.topScrim, strength: shade.top, from: .top, to: .bottom
                )
            }
            .overlay(alignment: .bottom) {
                gradient(
                    PageMetrics.bottomScrim(
                        captionGrowth: Double(growth.points + captionLift)
                    ),
                    strength: shade.bottom, from: .bottom, to: .top
                )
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
        .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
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
