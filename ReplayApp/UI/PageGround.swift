import ReplayCore
import SwiftUI

/// What stands behind and over the photographs: the mount, the two scrims and
/// the caption. The feed, the intro and the loading screen all draw these.

/// How much taller than two 13pt lines the reader's own text size makes the
/// caption. The dark part of the bottom scrim reaches as far up as the words
/// do, and the mount has to know how far that is.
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

/// One flat colour behind every page, in the photographs' own hue.
///
/// The scrims are drawn over it, and a scrim over a flat colour is a gradient.
/// So the mount is painted lighter exactly where they are darker, and what the
/// eye gets is one colour from edge to edge. While the reader holds the page the
/// scrims fade away, and the paint follows them.
struct MountView: View {
    @Environment(FeedLook.self) private var look: FeedLook?
    let color: PlateColor
    /// How far above its place in the feed the caption stands. The intro lifts
    /// it clear of its button.
    let captionLift: CGFloat
    private let growth = CaptionGrowth()

    init(color: PlateColor, captionLift: CGFloat = 0) {
        self.color = color
        self.captionLift = captionLift
    }

    var body: some View {
        let isLooking = look?.isLooking == true
        MountFill(
            color: color, captionGrowth: growth.points + captionLift,
            scrimStrength: isLooking ? 0 : 1
        )
        .equatable()
        .animation(ReplayStyle.chrome, value: isLooking)
        .accessibilityHidden(true)
    }
}

private struct MountFill: View, Animatable, Equatable {
    let color: PlateColor
    let captionGrowth: CGFloat
    var scrimStrength: Double

    nonisolated var animatableData: Double {
        get { scrimStrength }
        set { scrimStrength = newValue }
    }

    /// Close enough together that the straight lines between the stops stay
    /// within one step of what a display can show.
    private static let step: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            LinearGradient(
                stops: stops(height: proxy.size.height),
                startPoint: .top, endPoint: .bottom
            )
        }
    }

    private func stops(height: CGFloat) -> [Gradient.Stop] {
        guard height > 0 else { return [] }
        let count = max(1, Int((height / Self.step).rounded(.up)))
        return (0...count).map { index in
            let location = CGFloat(index) / CGFloat(count)
            let painted = color.painted(
                at: Double(location * height), pageHeight: Double(height),
                captionGrowth: Double(captionGrowth), scrimStrength: scrimStrength
            )
            return Gradient.Stop(
                color: Color(
                    red: painted.red, green: painted.green, blue: painted.blue
                ),
                location: location
            )
        }
    }
}

/// The two scrims that keep white type readable over any photograph. The
/// numbers live in `PageMetrics`, which the mount and the Mac renderer read too.
struct FeedScrims: View {
    /// See `MountView.captionLift`.
    let captionLift: CGFloat
    private let growth = CaptionGrowth()

    init(captionLift: CGFloat = 0) {
        self.captionLift = captionLift
    }

    var body: some View {
        // Each hangs from its own edge and neither takes any room: on a small
        // phone at the largest text the two together are taller than the page.
        Color.clear
            .overlay(alignment: .top) {
                gradient(PageMetrics.topScrim, from: .top, to: .bottom)
            }
            .overlay(alignment: .bottom) {
                gradient(
                    PageMetrics.bottomScrim(
                        captionGrowth: Double(growth.points + captionLift)
                    ),
                    from: .bottom, to: .top
                )
            }
            .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func gradient(
        _ stops: [PageMetrics.ScrimStop], from: UnitPoint, to: UnitPoint
    ) -> some View {
        let reach = stops.last?.distance ?? 1
        return LinearGradient(
            stops: stops.map {
                Gradient.Stop(
                    color: .black.opacity($0.alpha), location: $0.distance / reach
                )
            },
            startPoint: from, endPoint: to
        )
        .frame(height: reach)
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
