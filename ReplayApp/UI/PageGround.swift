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

extension PageShade {
    /// The light under the words was measured for two ordinary lines and a
    /// little above them. Words that have grown past that and stand on a
    /// picture get the whole shade.
    func under(
        _ pictures: [PagePicture], captionGrowth: CGFloat, pageHeight: CGFloat
    ) -> PageShade {
        guard captionGrowth > 18 else { return self }
        let top = Double(pageHeight - captionGrowth)
            - (PageMetrics.height - PageMetrics.captionTop)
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

/// Where and when, in one quiet voice: the place, and the date beneath it. The
/// date is always the last line, so it stands on the same baseline on every
/// post, with a place or without one.
struct FeedPostCopy: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    /// `nil` for a post that has none, which prints the date alone.
    let place: String?
    let date: String?

    var body: some View {
        StandingOnItsBaseline {
            VStack(alignment: .leading, spacing: PageMetrics.copyGap) {
                if let place, !place.isEmpty {
                    line(place, font: ReplayStyle.smallStrong)
                }
                if let date, !date.isEmpty {
                    line(date, font: ReplayStyle.small)
                }
            }
        }
        .foregroundStyle(ReplayStyle.ink)
        .shadow(color: .black.opacity(0.7), radius: 6, y: 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func line(_ text: String, font: Font) -> some View {
        Text(text)
            .font(font)
            .lineLimit(CaptionGrowth.linesPerFact(typeSize))
            // Smaller before shorter: half a place name is worse than a small
            // one.
            .minimumScaleFactor(0.7)
    }
}

/// Reports its text as ending on the last baseline rather than under the
/// descenders, so whatever stands beside it can stand on the same line.
private struct StandingOnItsBaseline: Layout {
    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGSize {
        guard let text = subviews.first else { return .zero }
        let box = text.dimensions(in: Self.anyHeight(proposal))
        return CGSize(width: box.width, height: box[.lastTextBaseline])
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
        cache: inout ()
    ) {
        subviews.first?.place(at: bounds.origin, proposal: Self.anyHeight(proposal))
    }

    /// The width limits the text and the height never does. Offered only the
    /// height it reports, the text would shrink to make room for its own
    /// descenders.
    private static func anyHeight(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: proposal.width, height: nil)
    }
}
