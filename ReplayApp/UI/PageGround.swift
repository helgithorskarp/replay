import ReplayCore
import SwiftUI

/// What stands behind and over the pictures: the night, the two shades and the
/// caption. The feed, the intro and the loading screen all draw these.

extension EnvironmentValues {
    /// The name in the caption over this page. A long one takes two lines, and
    /// the shade has to reach as far up as it does.
    @Entry var captionPlace: String?
    /// The longest date under a page of this post, for the same reason.
    @Entry var captionDate: String?
    /// Where the lowest picture of this page ends, up from the bottom of the
    /// glass. Words at the accessibility sizes keep clear of that edge.
    @Entry var picturesFoot: CGFloat?
    /// The name of the app and the clock stand over this page for as long as it
    /// is there. In the feed they come and go; see `FeedLook`.
    @Entry var topStands = false
}

/// Where a caption at the accessibility sizes stands. The date stands beside the
/// capsule and the place above it, over the whole width; where the edge of the
/// picture would run through them, all of it stands on the picture.
struct LargeCaption: Equatable {
    /// How far above the bottom of the glass the words end and begin.
    var foot: CGFloat
    var top: CGFloat
    /// What the date has to itself, up to where the place stands: as much on every page as the
    /// longest date of the post takes, or the place would move from one page to the next.
    var room: CGFloat
    var date: String
    var isOnThePicture: Bool
}

/// How much higher than two 13pt lines the caption reaches at the reader's own
/// text size. The dark part of the bottom shade reaches as far up as the words
/// do.
struct CaptionGrowth: DynamicProperty {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.captionPlace) private var place
    @Environment(\.captionDate) private var longestDate
    @Environment(\.picturesFoot) private var picturesFoot

    @MainActor func points(on pageWidth: CGFloat, date: String? = nil) -> CGFloat {
        let glass = ReplayStyle.glass
        let top = large(on: pageWidth, date: date)?.top ?? ordinaryTop(on: pageWidth)
        return max(0, top - (glass.height - glass.captionTop))
    }

    @MainActor private func ordinaryTop(on pageWidth: CGFloat) -> CGFloat {
        let room = pageWidth - ReplayStyle.margin - CaptionPlace.besideTheCapsule
        var words = font.lineHeight.rounded(.up)
        if let place, !place.isEmpty {
            words += height(place, .semibold, in: room) + PageMetrics.copyGap
        }
        return CaptionPlace.top(ofWords: words, isLarge: false, on: ReplayStyle.glass)
    }

    /// Nil at the ordinary sizes. Without a date it is asked for the longest of the post.
    @MainActor func large(on pageWidth: CGFloat, date own: String? = nil) -> LargeCaption? {
        guard typeSize.isAccessibilitySize else { return nil }
        let room = pageWidth - 2 * ReplayStyle.margin
        let name = place.map { $0.isEmpty ? 0 : height($0, .semibold, in: room) } ?? 0
        let longest = longestDate ?? own ?? ""
        // Any date is about as long as this one, but for the days of two years.
        func date(in room: CGFloat) -> CGFloat {
            max(height("28 to 30 September 2025", .regular, in: room), height(longest, .regular, in: room))
        }
        let narrow = pageWidth - ReplayStyle.margin - CaptionPlace.besideTheCapsule
        let beside = date(in: narrow), row = max(CaptionPlace.dateRow, beside)
        // One line stands in the middle of its row. Two fill it, down to the page marks.
        func end(of said: String) -> CGFloat {
            max(
                ReplayStyle.footCentre - CaptionPlace.dateRow / 2,
                isOneLine(said, in: narrow) ? 0 : ReplayStyle.marksCentre + PageMarks.height + 4
            )
        }
        let foot = end(of: own ?? longest), over = end(of: longest) + row
        // The letters of a date alone end below the top of its row.
        let top = name > 0 ? over + name : foot + (row + beside) / 2
        if let edge = picturesFoot, edge > foot, edge < top + 8 {
            let gap = name > 0 ? PageMetrics.copyGap : 0
            return LargeCaption(
                foot: edge + 10, top: edge + 10 + date(in: room) + gap + name,
                room: date(in: room),
                date: Self.dayByDay(own ?? longest) { isOneLine($0, in: room) }, isOnThePicture: true
            )
        }
        return LargeCaption(
            foot: foot, top: top, room: max(row, over - foot),
            date: Self.dayByDay(own ?? longest) { isOneLine($0, in: narrow) }, isOnThePicture: false
        )
    }

    /// A span that takes two lines breaks between its days, not between a month and its day.
    static func dayByDay(_ date: String, isOneLine: (String) -> Bool) -> String {
        let days = date.components(separatedBy: " to ")
        guard days.count == 2, !isOneLine(date), isOneLine(days[0] + " to"), isOneLine(days[1])
        else { return date }
        return days.joined(separator: " to\n")
    }

    @MainActor private func isOneLine(_ date: String, in room: CGFloat) -> Bool {
        height(date, .regular, in: room) <= font.lineHeight.rounded(.up)
    }

    @MainActor private var font: UIFont {
        UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: UITraitCollection(
            preferredContentSizeCategory: .init(min(typeSize, CaptionPlace.largest))
        ))
    }

    /// One line of these words or two.
    @MainActor private func height(
        _ words: String, _ weight: UIFont.Weight, in room: CGFloat
    ) -> CGFloat {
        let line = font.lineHeight.rounded(.up)
        let bold = UIFont.systemFont(ofSize: font.pointSize, weight: weight)
        let width = (words as NSString).size(withAttributes: [.font: bold]).width
        return width > room ? 2 * line : line
    }
}

extension [PagePicture] {
    /// How far above the bottom of the glass the lowest of them ends.
    func foot(on glass: PageSize) -> CGFloat? {
        map { $0.y + $0.height }.max().map { glass.height - $0 }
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
    /// `nil` for a post that has none, which prints the date alone.
    let place: String?
    let date: String?
    /// Instead of the date and in its place: what there is from here, over the
    /// earth with only a round button beside it, or how to get there.
    var count: String?
    /// On the plain ground white needs no help.
    var isOnAPicture = true
    /// At the accessibility sizes, where the words stand by themselves.
    var large: LargeCaption?
    /// What stands over the date on the pages of this post, if that is not the same on all of
    /// them. Every page keeps room for it, so the date never moves.
    var places: [String] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let row = large?.isOnThePicture == false ? CaptionPlace.dateRow : nil
        VStack(alignment: .leading, spacing: row == nil ? PageMetrics.copyGap : 0) {
            let rooms = large == nil ? places : []
            if place?.isEmpty == false || !rooms.isEmpty {
                // A long name gets a little smaller, and then a second line.
                turning(place ?? "", font: ReplayStyle.smallStrong, lines: 2, rooms: rooms)
                    .modifier(Breathes())
            }
            if let date, !date.isEmpty {
                // Never two lines on top of each other: the one goes before the
                // other comes. The date keeps its room, or the place would move.
                let goes = Animation.easeOut(duration: 0.1)
                let comes = Animation.easeOut(duration: 0.2).delay(0.1)
                turning(
                    large?.date ?? date, font: ReplayStyle.small, lines: large == nil ? 1 : 2,
                    smallest: large == nil ? Self.smallestDate : 0.85
                )
                    .opacity(count == nil ? 1 : 0)
                    .animation(count == nil ? comes : goes, value: count == nil)
                    .accessibilityHidden(count != nil)
                    .padding(.trailing, row == nil
                        ? 0 : CaptionPlace.besideTheCapsule - ReplayStyle.margin)
                    .frame(minHeight: row)
                    .overlay(alignment: row == nil ? .topLeading : .leading) {
                        if let count {
                            line(
                                count, font: ReplayStyle.small, lines: large == nil ? 1 : 2,
                                smallest: large == nil ? Self.smallestDate : 0.7
                            )
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(
                                width: ReplayStyle.glass.width - 2 * ReplayStyle.margin
                                    - ReplayStyle.button - 14,
                                alignment: .leading
                            )
                            .id(count)
                            .transition(.asymmetric(
                                insertion: .opacity.animation(comes),
                                removal: .opacity.animation(goes)
                            ))
                        }
                    }
                    .frame(minHeight: large?.room, alignment: .bottomLeading)
            }
        }
        .modifier(AnswersAsAButton())
        .foregroundStyle(ReplayStyle.ink)
        .shadow(color: .black.opacity(isOnAPicture ? 0.35 : 0), radius: 6, y: 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// A date over two months is the longest thing on the line. On a narrow phone with large
    /// text it gets this small before its year is cut off.
    private static let smallestDate: CGFloat = 0.55

    /// What stands over the date on the pages of one post, if that is not the same on all.
    static func places(of captions: [DisplayCaption]) -> [String] {
        Set(captions.map(\.place)).count > 1 ? Set(captions.compactMap(\.place)).sorted() : []
    }

    /// Words that may be others on the next page, with room for all of these.
    private func turning(
        _ words: String, font: Font, lines: Int, smallest: CGFloat = 0.85, rooms: [String] = []
    ) -> some View {
        ZStack(alignment: .bottomLeading) {
            ForEach(rooms, id: \.self) { line($0, font: font, lines: lines).hidden() }
            line(words, font: font, lines: lines, smallest: smallest)
                .id(words)
                .transition(reduceMotion ? .identity : .asymmetric(
                    insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.1)),
                    removal: .opacity.animation(.easeOut(duration: 0.1))
                ))
        }
    }

    private func line(
        _ text: String, font: Font, lines: Int, smallest: CGFloat = 0.85
    ) -> some View {
        Text(text)
            .font(font)
            .lineLimit(lines)
            .minimumScaleFactor(smallest)
    }
}

/// The words of a post in their place over its page, at every text size.
struct PostCaption: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.picturesFoot) private var picturesFoot
    let place: String?
    let date: String?
    var count: String?
    /// See `FeedPostCopy`.
    var places: [String] = []
    private let growth = CaptionGrowth()

    /// Whether any of the words stand on a picture and not on the bare ground.
    private var isOnAPicture: Bool {
        guard let picturesFoot else { return true }
        let glass = ReplayStyle.glass
        return picturesFoot
            < glass.height - glass.captionTop + growth.points(on: glass.width, date: date)
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            RoomReader { room in
                let large = growth.large(on: room.size.width, date: date)
                ZStack {
                    if let large {
                        FeedPostCopy(
                            place: place, date: date, count: count, isOnAPicture: isOnAPicture,
                            large: large
                        )
                        .dynamicTypeSize(...CaptionPlace.largest)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, ReplayStyle.margin)
                        .padding(.bottom, large.foot)
                        .frame(
                            width: room.size.width, height: room.size.height,
                            alignment: .bottomLeading
                        )
                        // Two pages of a post can have different places for the
                        // words: they fade from one to the other, never jump.
                        .id(large.foot)
                        .transition(.opacity)
                    }
                }
                .animation(ReplayStyle.appearing, value: large?.foot)
            }
        } else {
            FeedPostCopy(place: place, date: date, count: count, isOnAPicture: isOnAPicture, places: places)
                .standsAsCaption()
        }
    }
}
