import Foundation

/// The caption is a time and a place, and nothing else.
///
/// A caption says only what can be derived: a place name that has already been
/// voted on and home-suppressed (`M2PostGeneration.makeCaptionInputs`) and a
/// date off the calendar. No model words and no template prose.
///
///  * The headline is the place, `venueName ?? placeName`. A venue wins because
///    it is a fact about the occasion rather than the coordinate.
///  * With no place the headline is the date and the second line is empty, so
///    the date is never printed twice.
///  * A date claim has to be true of every member, not of the anchor.
///
/// The date ladder, from the most specific rung a post can honestly reach:
///
///     Christmas 2024          a holiday, and every frame is that one day
///     January 4, 2024         every frame is that one day
///     April 2 to 3, 2026      the first and last day are a week apart at most, and it is
///                             not one evening that went on past midnight (`OneNight`)
///     January 2024            every frame shares one month
///     April to June 2024      every frame shares one year
///     Dec 2023 to Jan 2024    one stretch across a new year
///     2018 to 2021            it spans years, and says so
///     Saved in March 2026     scans of old prints: only that day is known
///
/// A day on which cameras begin to count again is known by its year alone.
///
/// Layout belongs to the views. The dateline above a headline in `FeedView`
/// can repeat a date-only headline.
public enum TimePlaceCaption {

    /// The words, and the one ranking-visible fact about them.
    public struct Written: Equatable, Sendable {
        public var copy: PostCopy
        /// Whether the caption prints a place. Ranking reads it (the muted-hero rule,
        /// the closing reserve's tie-break and `OpenerGuard`), so it decides which
        /// posts exist and which opens the feed. It is a fact of the post, not a test
        /// of the words, so nothing downstream can invalidate it.
        public var namesNothing: Bool

        public init(copy: PostCopy, namesNothing: Bool) {
            self.copy = copy
            self.namesNothing = namesNothing
        }
    }

    /// Deterministic and pure: two posts at one place on one day say the same
    /// thing.
    public static func write(inputs: CaptionInputs) -> Written {
        let rung = dateRung(inputs: inputs)
        guard let place = heading(inputs: inputs) else {
            return Written(
                copy: PostCopy(
                    headline: rung.text,
                    // The date has the headline, so there is no second line to repeat it.
                    subhead: "",
                    family: rung.family
                ),
                namesNothing: true
            )
        }
        return Written(
            copy: PostCopy(
                headline: place,
                subhead: rung.text,
                family: "place"
            ),
            namesNothing: false
        )
    }

    // MARK: - the place

    /// `venueName ?? placeName`, as their sources spell them.
    ///
    /// `makeCaptionInputs` and `PlaceNamer` have already decided what may be said,
    /// so nothing is compacted or rewritten. The only edit is a leading capital,
    /// for names a gazetteer files in lower case ("le Marais").
    static func placeName(inputs: CaptionInputs) -> String? {
        guard inputs.savedIn == nil else { return nil }
        for candidate in [inputs.venueName, inputs.placeName] {
            guard let value = candidate?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { continue }
            return capitalizeFirst(value)
        }
        return nil
    }

    /// What stands over a post: the place that is true of every picture, or else from where to
    /// where the journey went. Only the first is a place to compare posts by.
    static func heading(inputs: CaptionInputs) -> String? {
        if let place = placeName(inputs: inputs) { return place }
        guard inputs.savedIn == nil, let route = inputs.route, route.count == 2 else { return nil }
        return "\(capitalizeFirst(route[0])) to \(route[1])"
    }

    private static func capitalizeFirst(_ value: String) -> String {
        guard let first = value.first else { return value }
        return first.uppercased() + value.dropFirst()
    }

    // MARK: - the date

    /// Which rung a post may stand on, and the word for it.
    struct Rung: Equatable {
        var text: String
        /// What the instruments group by. See `PostCopy.family`.
        var family: String
    }

    /// The member-honesty ladder.
    ///
    /// The endpoints are not the claim: a post that starts and ends in January can
    /// hold a February frame between them. So the rung is chosen from
    /// `memberLocalYearMonths`, and the endpoints are consulted only for the day.
    /// Stored posts without that field fall back to the endpoint span.
    static func dateRung(inputs: CaptionInputs, locale: Locale? = nil) -> Rung {
        let (start, end) = localEnds(inputs)
        let dayFirst = locale.map(SpokenDate.isDayFirst) ?? false
        let startYear = start.year ?? 1970
        let startMonth = start.month ?? 1
        let endYear = end.year ?? startYear
        let endMonth = end.month ?? startMonth

        // Every month any member sits in, in that member's own zone.
        let months: Set<Int> = inputs.memberLocalYearMonths.isEmpty
            ? [startYear * 100 + startMonth, endYear * 100 + endMonth]
            : Set(inputs.memberLocalYearMonths)
        let years = Set(months.map { $0 / 100 })
        let yearSpan = spanned(
            "\(years.min() ?? startYear)", "\(years.max() ?? endYear)", " to "
        )
        // When an old print was taken nobody knows, so its post does not guess.
        if inputs.savedIn != nil {
            let when = months.count == 1 ? "\(monthName((months.min() ?? 1) % 100)) " : ""
            return Rung(
                text: years.count > 1 ? "Saved from \(yearSpan)" : "Saved in \(when)\(yearSpan)",
                family: "date-saved"
            )
        }
        if inputs.dayWitness != nil, isWhereClocksBegin(start) || isWhereClocksBegin(end),
           !RuleSwitches.isDisabled("caption.futureIsNoDate") {
            return Rung(text: yearSpan, family: "date-years")
        }
        if let evening = OneNight.evening(of: inputs) {
            return dateRung(inputs: evening, locale: locale)
        }
        let days = inclusiveDayCount(start: start, end: end)
        let plainDates = RuleSwitches.isDisabled("caption.datesSayTheirDays")

        // A few days say which days, so a night away does not read as a month and
        // four days over a new year do not read as two years. Every member has to sit
        // in the months the range prints.
        if !plainDates, (2...dayRangeLongest).contains(days),
           months.isSubset(of: [
               startYear * 100 + startMonth, endYear * 100 + endMonth
           ]) {
            return Rung(text: self.days(start, to: end, dayFirst: dayFirst), family: "date-days")
        }

        if months.count <= 1 {
            let only = months.first ?? (startYear * 100 + startMonth)
            let month = monthName(only % 100)
            if days == 1 {
                // A holiday replaces the rung ("Christmas 2024") rather than joining it,
                // and only for a post of one day, since a post that has grown a second day
                // must not inherit it.
                if let holiday = inputs.holiday?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !holiday.isEmpty,
                   CaptionOccasionFacts.isKnown(holiday, of: inputs, in: locale) {
                    return Rung(
                        text: spanned(holiday, yearSpan, " "),
                        family: "date-holiday"
                    )
                }
                return Rung(
                    text: SpokenDate.day(
                        start.day ?? 1, month: only % 100, year: only / 100,
                        dayFirst: dayFirst
                    ),
                    family: "date-day"
                )
            }
            return Rung(
                text: spanned(month, yearSpan, " "), family: "date-month"
            )
        }
        let ordered = months.sorted()
        let first = ordered.first ?? 0
        let last = ordered.last ?? 0
        if years.count <= 1 {
            let line: ((Int) -> String) -> String = {
                "\($0(first % 100)) to \($0(last % 100)) \(yearSpan)"
            }
            return Rung(
                text: plainDates ? line(monthName) : fitted(line),
                family: "date-months"
            )
        }
        // A post that starts in December and ends
        // in January says so, up to about half a year; past that the months
        // at its two ends no longer describe what lies between them.
        if !plainDates, last / 100 - first / 100 == 1,
           days <= newYearSpanLongest {
            return Rung(
                text: fitted {
                    "\($0(first % 100)) \(first / 100) to \($0(last % 100)) \(last / 100)"
                },
                family: "date-months"
            )
        }
        return Rung(text: yearSpan, family: "date-years")
    }

    /// One day in full, or the first and the last. The year once, after the last day, unless
    /// they are so far apart that nobody could tell the other.
    static func days(_ first: DateComponents, to last: DateComponents, dayFirst: Bool) -> String {
        let (day, month, year) = (first.day ?? 1, first.month ?? 1, first.year ?? 1970)
        let (lastDay, lastMonth, lastYear) = (last.day ?? 1, last.month ?? 1, last.year ?? 1970)
        if (day, month, year) == (lastDay, lastMonth, lastYear) {
            return SpokenDate.day(day, month: month, year: year, dayFirst: dayFirst)
        }
        if (month, year) == (lastMonth, lastYear) {
            let name = monthName(month)
            return dayFirst
                ? "\(day) to \(lastDay) \(name) \(year)" : "\(name) \(day) to \(lastDay), \(year)"
        }
        let saysBoth = year != lastYear && inclusiveDayCount(start: first, end: last) > dayRangeLongest
        return fitted { name in
            dayFirst
                ? "\(day) \(name(month))\(saysBoth ? " \(year)" : "") to \(lastDay) \(name(lastMonth)) \(lastYear)"
                : "\(name(month)) \(day)\(saysBoth ? ", \(year)" : "") to \(name(lastMonth)) \(lastDay), \(lastYear)"
        }
    }

    /// The first of January of 1980 or 2000, where a camera that lost the time begins
    /// again, and the day on either side, since it writes no zone. Some of these pictures
    /// were taken then, so they stay, and only the day is not claimed.
    static func isWhereClocksBegin(_ day: DateComponents) -> Bool {
        switch (day.month, day.day) {
        case (1, 1), (1, 2): day.year == 1980 || day.year == 2000
        case (12, 31): day.year == 1979 || day.year == 1999
        default: false
        }
    }

    /// First and last day a week apart, both counted. Longer than that a range
    /// starts to describe one continuous trip that nobody took.
    static let dayRangeLongest = 8

    /// About half a year, both ends counted.
    static let newYearSpanLongest = 200

    /// The longest line naming two months in full that fits beside the heart on
    /// the narrowest phone.
    static let twoMonthLineLongest = 30

    /// Two months in full while the line has room for them, short when not.
    private static func fitted(_ line: ((Int) -> String) -> String) -> String {
        let full = line(monthName)
        return full.count <= twoMonthLineLongest ? full : line(shortMonthName)
    }

    // MARK: - as this reader writes dates

    /// The caption as shown and spoken, in the reader's own date order.
    ///
    /// `write` is the stored caption, which ranking compares, so it is the same on
    /// every phone. This differs in three ways: the day stands where the reader's
    /// region puts it, a holiday belonging to one country is named only there, and
    /// apostrophes are the ones a printer would use.
    public static func display(
        inputs: CaptionInputs, locale: Locale = .current
    ) -> DisplayCaption {
        let rung = dateRung(inputs: inputs, locale: locale)
        return DisplayCaption(
            place: heading(inputs: inputs).map(typeset),
            date: typeset(capitalizeFirst(rung.text))
        )
    }

    /// A town of the place list, as a heading shows it.
    static func shown(_ town: String) -> String { typeset(capitalizeFirst(town)) }

    /// The place list and the holidays are typed with a straight apostrophe.
    static func typeset(_ words: String) -> String {
        words.replacingOccurrences(of: "'", with: "\u{2019}")
    }

    // MARK: - spans

    /// One span, spoken once.
    ///
    /// A post crossing a new year has no month to name, so both spans can come out
    /// as the same years, and gluing them would print the era twice. The ladder
    /// relies on this for the year span and the holiday line.
    static func spanned(
        _ lower: String,
        _ upper: String,
        _ separator: String = " "
    ) -> String {
        lower == upper ? upper : "\(lower)\(separator)\(upper)"
    }

    static func monthName(_ month: Int) -> String {
        let names = [
            "January", "February", "March", "April", "May", "June",
            "July", "August", "September", "October", "November", "December"
        ]
        return names[min(11, max(0, month - 1))]
    }

    static func shortMonthName(_ month: Int) -> String {
        String(monthName(month).prefix(3))
    }

    /// A post's first and last dates, each read on its own clock.
    static func localEnds(
        _ inputs: CaptionInputs
    ) -> (start: DateComponents, end: DateComponents) {
        let zones = inputs.captionZones
        let fields: Set<Calendar.Component> = [.year, .month, .day]
        return (
            ReplayMath.localComponents(inputs.startDate, timeZone: zones.start, components: fields),
            ReplayMath.localComponents(inputs.endDate, timeZone: zones.end, components: fields)
        )
    }

    /// How many local dates a post covers, by the count the ladder prints.
    static func localDays(_ inputs: CaptionInputs) -> Int {
        let ends = localEnds(inputs)
        return inclusiveDayCount(start: ends.start, end: ends.end)
    }

    /// Endpoint-local components are mapped into a neutral Gregorian calendar
    /// before subtraction, so this counts the represented local dates rather
    /// than letting either endpoint's UTC offset distort a cross-timezone
    /// span. A post running 09:00 to 23:00 spans 0.6 of a day and is plainly
    /// one day; a post running 23:50 to 00:10 spans 0.01 of a day and is two.
    static func inclusiveDayCount(
        start: DateComponents,
        end: DateComponents
    ) -> Int {
        guard let startYear = start.year,
              let startMonth = start.month,
              let startDay = start.day,
              let endYear = end.year,
              let endMonth = end.month,
              let endDay = end.day else { return 1 }
        if let first = LocalClock.dayNumber(startYear, startMonth, startDay),
           let last = LocalClock.dayNumber(endYear, endMonth, endDay) {
            return max(1, last - first + 1)
        }
        var ordinalCalendar = Calendar(identifier: .gregorian)
        ordinalCalendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        guard let startOrdinal = ordinalCalendar.date(
            from: DateComponents(
                year: startYear, month: startMonth, day: startDay
            )
        ),
        let endOrdinal = ordinalCalendar.date(
            from: DateComponents(year: endYear, month: endMonth, day: endDay)
        ) else { return 1 }
        let difference = ordinalCalendar.dateComponents(
            [.day], from: startOrdinal, to: endOrdinal
        ).day ?? 0
        return max(1, difference + 1)
    }
}

/// What a post says about itself on the screen: where, if that is known, and
/// when.
public struct DisplayCaption: Hashable, Sendable {
    public var place: String?
    public var date: String

    public init(place: String?, date: String) {
        self.place = place
        self.date = date
    }

    /// The whole post in one sentence, for a reader who cannot see it:
    /// "Post 3, Lisbon, January 1, 2024, 9 photos". Without the number where
    /// posts stand side by side.
    public func sentence(position: Int? = nil, photos: Int, videos: Int) -> String {
        func counted(_ count: Int, _ noun: String) -> String? {
            count > 0 ? "\(count) \(noun)\(count == 1 ? "" : "s")" : nil
        }
        let contents = [counted(photos, "photo"), counted(videos, "video")]
            .compactMap(\.self).joined(separator: " and ")
        return [position.map { "Post \($0)" }, place, date, contents]
            .compactMap(\.self).filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

extension PostSpec {
    /// The caption in the reader's own date order. A post made before the facts
    /// were stored with it keeps the words it was given.
    public func caption(for locale: Locale = .current) -> DisplayCaption {
        if let captionInputs {
            return TimePlaceCaption.display(inputs: captionInputs, locale: locale)
        }
        let first = TimePlaceCaption.typeset(headline)
        return subhead.isEmpty
            ? DisplayCaption(place: nil, date: first)
            : DisplayCaption(place: first, date: TimePlaceCaption.typeset(subhead))
    }
}

/// The one place a day is written out.
///
/// The words are English everywhere, because the app is. The order is the
/// region's: "January 4, 2024" in the United States, "4 January 2024" in most of the
/// world. The system knows which regions do which, so it is asked for the
/// order and nothing else; its own full format would bring other calendars'
/// years and a full stop after the day in some regions.
public enum SpokenDate {
    public static func day(
        _ date: Date, timeZone: TimeZone = .current, locale: Locale = .current
    ) -> String {
        let parts = ReplayMath.calendar(timeZone: timeZone)
            .dateComponents([.year, .month, .day], from: date)
        return day(
            parts.day ?? 1, month: parts.month ?? 1, year: parts.year ?? 1970,
            dayFirst: isDayFirst(locale)
        )
    }

    /// The year alone.
    public static func year(_ date: Date, timeZone: TimeZone = .current) -> String {
        "\(calendar(timeZone).component(.year, from: date))"
    }

    /// What the years beside photographs are counted in, whatever the phone shows elsewhere.
    /// In Thailand that is 543 years ahead.
    public static func calendar(_ timeZone: TimeZone = .current) -> Calendar {
        ReplayMath.calendar(timeZone: timeZone)
    }

    /// One day in full, or the years a longer stretch lies in.
    public static func span(
        _ first: Date, _ last: Date, timeZone: TimeZone = .current,
        locale: Locale = .current
    ) -> String {
        let calendar = ReplayMath.calendar(timeZone: timeZone)
        guard !calendar.isDate(first, inSameDayAs: last) else {
            return day(first, timeZone: timeZone, locale: locale)
        }
        return TimePlaceCaption.spanned(
            "\(calendar.component(.year, from: first))",
            "\(calendar.component(.year, from: last))", " to "
        )
    }

    static func day(
        _ day: Int, month: Int, year: Int, dayFirst: Bool
    ) -> String {
        let month = TimePlaceCaption.monthName(month)
        return dayFirst ? "\(day) \(month) \(year)" : "\(month) \(day), \(year)"
    }

    static func isDayFirst(_ locale: Locale) -> Bool {
        guard let region = locale.region?.identifier,
              let format = DateFormatter.dateFormat(
                  fromTemplate: "MMMMd", options: 0,
                  locale: Locale(identifier: "en_\(region)")
              ),
              let day = format.firstIndex(of: "d"),
              let month = format.firstIndex(of: "M")
        else { return false }
        return day < month
    }
}

/// The two caption facts that belong to a calendar day, the weekday and the
/// holiday. `M2PostGeneration.makeCaptionInputs` derives them and every pass
/// that re-cuts a post restates them (`restate`), so a post never inherits a
/// fact from a cut it no longer has. No rung prints the weekday; it is stored
/// on the fact sheet.
enum CaptionOccasionFacts {
    static let weekdayNames = [
        "Sunday", "Monday", "Tuesday", "Wednesday",
        "Thursday", "Friday", "Saturday"
    ]

    static func weekday(_ date: Date, timeZone: TimeZone) -> String? {
        if let clock = LocalClock(date, in: timeZone),
           let number = LocalClock.dayNumber(clock.year, clock.month, clock.day) {
            // The first of January 1970 was a Thursday.
            return weekdayNames[((number + 4) % 7 + 7) % 7]
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let index = calendar.component(.weekday, from: date) - 1
        return weekdayNames.indices.contains(index) ? weekdayNames[index] : nil
    }

    /// Both facts, asked again of a post whose frames have changed. A post that
    /// covers two days has neither; one cut back to a single day has both. The
    /// caller settles the sheet's ends and clocks first.
    static func restate(_ inputs: inout CaptionInputs) {
        guard TimePlaceCaption.localDays(inputs) == 1, inputs.savedIn == nil else {
            inputs.weekday = nil
            inputs.holiday = nil
            return
        }
        inputs.weekday = weekday(inputs.startDate, timeZone: inputs.captionZones.start)
        inputs.holiday = feast(of: inputs)
    }

    /// The name of the post's day, if somebody kept it. Without a witness, which is a post
    /// made before anybody asked, the calendar decides.
    static func feast(of inputs: CaptionInputs) -> String? {
        let zone = inputs.captionZones.start
        func name(_ date: Date, _ zone: TimeZone) -> String? {
            holiday(date, timeZone: zone, zoneIdentifier: inputs.startTimeZoneIdentifier)
        }
        guard let feast = name(inputs.startDate, zone) else { return nil }
        guard let witness = inputs.dayWitness else { return feast }
        // On a clock nobody knows, the day has to be this one on all the clocks there are. An
        // evening past midnight ends there, and midnight comes to each of them.
        if inputs.startTimeZoneIdentifier == nil {
            for clock in witness.clocks.compactMap(TimeZone.init(secondsFromGMT:))
            where name(inputs.startDate, clock) != feast
                || witness.isOneNight != true && name(inputs.endDate, clock) != feast {
                return nil
            }
        }
        guard !RuleSwitches.isDisabled("caption.feastShown") else { return feast }
        // The sign of a night may be from after midnight, and that is the next day.
        let isShown = witness.isOneNight == true ? !witness.shown.isEmpty
            : witness.shown.contains { inputs.startDate <= $0 && $0 <= inputs.endDate }
        switch feast {
        case "Christmas": return isShown || witness.keepsChristmas ? feast : nil
        case "Halloween", "Valentine's Day": return isShown ? feast : nil
        case "New Year's Eve":
            func isEvening(_ date: Date, _ zone: TimeZone) -> Bool {
                (ReplayMath.localComponents(date, timeZone: zone, components: [.hour]).hour ?? 0) >= 16
            }
            // One picture of the evening is enough, and who is up at midnight has seen it.
            return isShown || isEvening(inputs.startDate, zone)
                || isEvening(inputs.endDate, inputs.captionZones.end)
                || TimePlaceCaption.localDays(inputs) > 1 ? feast : nil
        default: return feast
        }
    }

    /// What a picture of the feast shows, in the words of the system's reader of pictures.
    private static let signs: [String: Set<String>] = [
        "Christmas": ["christmas_tree", "christmas_decoration", "santa_claus"],
        "Halloween": ["jack_o_lantern", "costume", "skeleton", "spiderweb", "pumpkin"],
        "Valentine's Day": ["bouquet", "rose", "gift"],
        "New Year's Eve": ["fireworks", "sparkler", "sparkling_wine"],
    ]

    /// How sure the reader of pictures has to be. Measured on the pictures of twenty
    /// libraries that carry one of the words, looked at one by one.
    ///
    /// Christmas: all 48 from .32 to .96 show it, among them a lit tree in a dark room
    /// (.45 and .48) and presents in Christmas paper (.42). The surest wrong one is a guest
    /// at a wedding in June (.23).
    ///
    /// The other feasts: between .35 and .55 the surest wrong one is a cracked telephone as
    /// a spider's web (.48), and below it right and wrong are mixed: cut pumpkins and
    /// sparklers, dancers as costumes, the wreaths on a grave as a bouquet. Of the 69 from
    /// .49 on one is wrong, a gift (.79) that nobody can see beside a Christmas tree.
    private static func certain(_ feast: String) -> Double { feast == "Christmas" ? 0.4 : 0.5 }

    private static func shows(_ feast: String, _ signal: VisionSignals?) -> Bool {
        guard let signal, let words = signs[feast] else { return false }
        return signal.sceneLabels.contains {
            $0.confidence >= certain(feast) && words.contains($0.label)
        }
    }

    /// Whether a picture of the library's owner, of any year, shows Christmas at Christmas
    /// time. One that somebody sent shows only that somebody else keeps it, and while no
    /// header is read it looks like any other, so a picture counts once it says itself that
    /// a camera took it. Until then the day has its date, which is always true.
    static func keepsChristmas(
        _ assets: [AssetRecord], signals: [String: VisionSignals], deviceTimeZone: TimeZone
    ) -> Bool {
        assets.contains { asset in
            guard shows("Christmas", signals[asset.stableID]),
                  !asset.sourceHints.contains(.shared),
                  !asset.provenance.headerProvenAbsent,
                  asset.provenance.attestsCapture || asset.provenance.hasCaptureCoordinate,
                  SavedContentProvenance.mayDescribe(asset) else { return false }
            let day = ReplayMath.localComponents(
                asset.creationDate,
                timeZone: ReplayMath.timeZone(for: asset, fallback: deviceTimeZone),
                components: [.month, .day]
            )
            return day.month == 12 || day.month == 1 && (day.day ?? 31) <= 6
        }
    }

    /// What is known about the day of these pictures. `zoneIdentifier` is their own clock.
    static func witness(
        of assets: [AssetRecord], zoneIdentifier: String?, zone: TimeZone,
        context: PostGenerationContext
    ) -> DayWitness {
        var clocks: [Int] = []
        if zoneIdentifier == nil, let first = assets.map(\.creationDate).min(),
           !RuleSwitches.isDisabled("caption.offsetZone") {
            let all = context.knownZones.map { $0.secondsFromGMT(for: first) }
            clocks = [all.min(), all.max()].compactMap(\.self)
        }
        return DayWitness(
            keepsChristmas: context.keepsChristmas,
            shown: signs(
                in: assets, signals: context.signals, zoneIdentifier: zoneIdentifier, zone: zone
            ),
            clocks: clocks
        )
    }

    /// Pictures have joined the post or left it since it was made, and nobody has read it yet.
    static func renewWitness(
        _ inputs: inout CaptionInputs, from assets: [AssetRecord], signals: [String: VisionSignals]
    ) {
        if let sittings = inputs.savedIn, !SavingSession.areAll(assets, in: sittings) {
            inputs.savedIn = nil
        }
        let shown = signs(
            in: assets, signals: signals,
            zoneIdentifier: inputs.startTimeZoneIdentifier, zone: inputs.captionZones.start
        )
        inputs.dayWitness?.shown = shown
        // One that nothing here speaks for keeps the zone it was told by before.
        let zone = inputs.startTimeZoneIdentifier ?? inputs.endTimeZoneIdentifier
        inputs.dayWitness?.zones?.merge(
            CaptionTimeResolver.zones(of: assets, neighborZoneIdentifier: { _ in zone })
        ) { _, new in new }
        inputs.keepClocks(of: assets)
    }

    /// When those of the pictures were taken that show the feast of their day.
    private static func signs(
        in assets: [AssetRecord], signals: [String: VisionSignals],
        zoneIdentifier: String?, zone: TimeZone
    ) -> [Date] {
        assets.filter { asset in
            holiday(asset.creationDate, timeZone: zone, zoneIdentifier: zoneIdentifier)
                .map { shows($0, signals[asset.stableID]) } ?? false
        }.map(\.creationDate).sorted()
    }

    /// When those of these pictures were taken that show this feast.
    static func signs(
        of feast: String, in assets: [AssetRecord], signals: [String: VisionSignals]
    ) -> [Date] {
        assets.filter { shows(feast, signals[$0.stableID]) }.map(\.creationDate)
    }

    /// Dates a caption may name outright. Deliberately small and unambiguous —
    /// a wrong holiday is worse than none, and these are the ones whose photos
    /// read as that occasion without needing to guess.
    ///
    /// `zoneIdentifier` is the clock the frame was taken on, and nil when the
    /// frame cannot say. Only one of these days asks: the others are the same
    /// day everywhere, and the Fourth of July is a Tuesday in Paris.
    static func holiday(
        month: Int, day: Int, zoneIdentifier: String?
    ) -> String? {
        switch (month, day) {
        case (12, 24), (12, 25): "Christmas"
        case (12, 31): "New Year's Eve"
        case (1, 1): "New Year's Day"
        case (10, 31): "Halloween"
        case (2, 14): "Valentine's Day"
        case (7, 4):
            isUnitedStates(zoneIdentifier)
                || RuleSwitches.isDisabled("caption.datesSayTheirDays")
                ? "Fourth of July" : nil
        default: nil
        }
    }

    /// Whether this reader would call the day by this name. The Fourth of July
    /// takes a photograph taken in the United States and a reader who lives there.
    /// A nil locale means the stored caption, which is the same everywhere.
    ///
    /// The photograph's zone is checked again here because a saved post may carry
    /// a holiday that was derived without regard to zone.
    static func isKnown(_ holiday: String, of inputs: CaptionInputs, in locale: Locale?) -> Bool {
        guard let locale, holiday.hasSuffix("Fourth of July") else { return true }
        return locale.region?.identifier == "US"
            && isUnitedStates(inputs.startTimeZoneIdentifier)
    }

    static func holiday(
        _ date: Date, timeZone: TimeZone, zoneIdentifier: String?
    ) -> String? {
        let parts = ReplayMath.localComponents(
            date, timeZone: timeZone, components: [.month, .day]
        )
        return holiday(
            month: parts.month ?? 0, day: parts.day ?? 0,
            zoneIdentifier: zoneIdentifier
        )
    }

    /// The zones the tz database lists for the United States, and its older
    /// aliases for them. A located frame's zone comes from
    /// `CoreTimeZoneResolver`, which goes by the nearest town: a photograph
    /// taken a few steps over the border can still read as American here.
    private static func isUnitedStates(_ identifier: String?) -> Bool {
        guard let identifier else { return false }
        let zones: Set<String> = [
            "America/New_York", "America/Detroit", "America/Chicago",
            "America/Menominee", "America/Denver", "America/Boise",
            "America/Phoenix", "America/Los_Angeles", "America/Anchorage",
            "America/Juneau", "America/Sitka", "America/Metlakatla",
            "America/Yakutat", "America/Nome", "America/Adak",
            "Pacific/Honolulu"
        ]
        let families = [
            "America/Indiana/", "America/Kentucky/", "America/North_Dakota/",
            "US/"
        ]
        return zones.contains(identifier)
            || families.contains(where: identifier.hasPrefix)
    }
}

/// What was known about a post's day when it was made. It goes with the post, so its words
/// do not change while somebody reads it, whatever the library shows later.
public struct DayWitness: Codable, Hashable, Sendable {
    /// A picture of the library shows that its owner keeps Christmas.
    var keepsChristmas: Bool
    /// When the pictures were taken that show the feast of their day.
    var shown: [Date]
    /// The library's clocks furthest west and furthest east, in seconds from Greenwich,
    /// where the pictures do not say which is theirs.
    var clocks: [Int]
    /// The zone each picture was told by. What is read, learned or deleted later changes
    /// none of the words that were shown. Nil in a post from before it was kept.
    var zones: [String: String]?
    /// Whether the pictures are of one evening that went on past midnight. Nil where nobody
    /// has asked, or the post does not go past one. See `OneNight`.
    var isOneNight: Bool?
    /// The town of each picture, where the heading names none that is true of all of them.
    /// Nil in a post from before it was kept. See `PostSpec.captions(ofPages:)`.
    var towns: [String: PictureTown]?
}

/// A day that goes on past midnight is told with the day on which it began, as people say it,
/// and a feast of that day keeps its name. A party from nine to two on the last of December is
/// New Year's Eve, and a wedding is of the day somebody said yes.
///
/// Only a finished post knows this, for its words alone. What ranks counts two days.
enum OneNight {
    /// From here on it is morning, as for the days of a trip.
    static let morning = 5
    /// What is longer may be somebody's sleep.
    static let longestPause: TimeInterval = 3 * 3_600

    /// The midnight a post goes past that begins on the day before and ends before morning.
    static func midnight(in inputs: CaptionInputs) -> Date? {
        let (first, last) = (inputs.startDate, inputs.endDate)
        guard inputs.savedIn == nil, first < last, last.timeIntervalSince(first) < 86_400 else { return nil }
        let zones = inputs.captionZones
        guard zones.start.secondsFromGMT(for: first) == zones.end.secondsFromGMT(for: first)
        else { return nil }
        func midnight(_ zone: TimeZone) -> Date? {
            let calendar = ReplayMath.calendar(timeZone: zone)
            let midnight = calendar.startOfDay(for: last)
            return first < midnight && calendar.isDate(midnight - 1, inSameDayAs: first)
                && calendar.component(.hour, from: first) >= morning
                && calendar.component(.hour, from: last) < morning ? midnight : nil
        }
        // On a clock nobody knows, it has to be so on all the clocks there are.
        let clocks = inputs.startTimeZoneIdentifier == nil ? inputs.dayWitness?.clocks ?? [] : []
        guard clocks.compactMap(TimeZone.init(secondsFromGMT:)).allSatisfy({ midnight($0) != nil })
        else { return nil }
        return midnight(zones.start)
    }

    /// The facts of a post of one night, as if it had ended at midnight.
    static func evening(of inputs: CaptionInputs) -> CaptionInputs? {
        guard inputs.dayWitness?.isOneNight == true, let midnight = midnight(in: inputs) else { return nil }
        var evening = inputs
        evening.endDate = midnight - 1
        evening.endTimeZoneIdentifier = inputs.startTimeZoneIdentifier
        evening.memberLocalYearMonths = []
        evening.holiday = CaptionOccasionFacts.feast(of: evening)
        return evening
    }

    /// Whether this post, whose facts are those of its pictures, tells an evening past midnight.
    static func isOne(
        _ spec: PostSpec, assetsByID: [String: AssetRecord], arrived: Set<String>
    ) -> Bool {
        guard let inputs = spec.captionInputs, let midnight = midnight(in: inputs) else { return false }
        return isOne(
            spec.orderedAssetIDs.compactMap { assetsByID[$0] }, past: midnight,
            inputs: inputs, arrived: arrived
        )
    }

    /// Whether these pictures, all of the post, are of one night: no pause to sleep in from the
    /// last before midnight on, one clock, no daylight of the next day, and none whose clock
    /// says when it was sent or saved.
    static func isOne(
        _ pictures: [AssetRecord], past midnight: Date, inputs: CaptionInputs, arrived: Set<String>
    ) -> Bool {
        let dates = pictures.map(\.creationDate).sorted()
        // A second for what a date loses when it is written to the file.
        guard let first = dates.first, let last = dates.last,
              abs(first.timeIntervalSince(inputs.startDate)) < 1,
              abs(last.timeIntervalSince(inputs.endDate)) < 1,
              zip(dates, dates.dropFirst()).allSatisfy({
                  $1 < midnight || $1.timeIntervalSince($0) <= longestPause
              })
        else { return false }
        let clock = inputs.captionZones.start.secondsFromGMT(for: first)
        let spot = pictures.lazy.compactMap(\.coordinate).first(where: ReplayGeography.isValid)
        return pictures.allSatisfy { picture in
            if let zones = inputs.dayWitness?.zones {
                // One that may join is in no list yet, and abroad it is not on the clock of home.
                let zone = (zones[picture.stableID] ?? ReplayMath.placeTimeZoneIdentifier(for: picture)
                    ?? inputs.deviceTimeZoneIdentifier)
                    .flatMap(LocalClock.zone) ?? .current
                guard zone.secondsFromGMT(for: first) == clock else { return false }
            }
            if picture.creationDate >= midnight,
               let spot = picture.coordinate.flatMap({ ReplayGeography.isValid($0) ? $0 : nil }) ?? spot,
               ReplayMath.solarAltitudeDegrees(
                   latitude: spot.latitude, longitude: spot.longitude, utc: picture.creationDate
               ) > 0 { return false }
            let origin = picture.provenance
            return !arrived.contains(picture.stableID) && !origin.statesAcquisition
                && !picture.sourceHints.contains(.shared)
                && (picture.mediaType == .video ? origin.isWitnessed : !origin.headerProvenAbsent
                    && (origin.hasCaptureCoordinate || !picture.isExcusedForItsHeader))
        }
    }
}

extension PostSpec {
    /// This finished post, which knows whether it is of one night. `members` are its pictures
    /// at the time they are told at.
    func knowingItsNight(
        of members: [AssetRecord], arrived: Set<String>, signals: [String: VisionSignals]
    ) -> PostSpec {
        guard !RuleSwitches.isDisabled("caption.eveningGoesOn"),
              var inputs = captionInputs, let witness = inputs.dayWitness, witness.isOneNight != true,
              members.count == orderedAssetIDs.count, let midnight = OneNight.midnight(in: inputs)
        else { return self }
        let isOne = OneNight.isOne(members, past: midnight, inputs: inputs, arrived: arrived)
        inputs.dayWitness?.isOneNight = isOne
        guard isOne else {
            var post = self
            post.captionInputs = inputs
            return post
        }
        if let feast = CaptionOccasionFacts.holiday(
            inputs.startDate, timeZone: inputs.captionZones.start,
            zoneIdentifier: inputs.startTimeZoneIdentifier
        ) {
            let late = members.filter { $0.creationDate >= midnight }
            inputs.dayWitness?.shown = Set(
                witness.shown + CaptionOccasionFacts.signs(of: feast, in: late, signals: signals)
            ).sorted()
        }
        return saying(inputs)
    }
}

/// A picture's date in the library, and the one its post was told with.
public struct MovedClock: Codable, Hashable, Sendable {
    var recorded: Date
    var told: Date

    /// Of the same pictures in the same order, those with another date.
    static func between(_ recorded: [AssetRecord], _ told: [AssetRecord]) -> [String: MovedClock] {
        var clocks: [String: MovedClock] = [:]
        for (before, after) in zip(recorded, told) where before.creationDate != after.creationDate {
            clocks[after.stableID] = MovedClock(
                recorded: before.creationDate, told: after.creationDate
            )
        }
        return clocks
    }
}

/// The clock a camera went by. One that never writes a place writes it all the same, in the
/// head of the file.
public enum HeaderClock {
    /// The name of the zone the Exif part of a header gives, or nil where it gives none. The
    /// moment of the picture is asked first, then the moment it was stored, then the file.
    public static func minutes(exif: [CFString: Any]) -> Int? {
        ["OffsetTimeOriginal", "OffsetTimeDigitized", "OffsetTime"].lazy
            .compactMap { exif[$0 as CFString] as? String }
            .compactMap(minutes(of:)).first
    }

    /// "+09:00", and nothing else.
    private static func minutes(of offset: String) -> Int? {
        guard let parts = offset.wholeMatch(of: /([+-])([01][0-9]):([0-5][0-9])/)?.output,
              let hours = Int(parts.2), let minutes = Int(parts.3) else { return nil }
        let east = (hours * 60 + minutes) * (parts.1 == "-" ? -1 : 1)
        return isOnEarth(east) ? east : nil
    }

    /// A place knows the time better than a clock somebody set: a camera can be on the time of
    /// home beside a phone in Tokyo. So a picture without a place goes by a place of its post
    /// that was taken within this time of it, and then by one of the library within the other.
    static let reachInPost: TimeInterval = 12 * 3_600
    static let reachInLibrary: TimeInterval = 3 * 3_600
    /// Where the clock says the same time as the nearest place, both name one zone, and only
    /// the place says in which country it is. No day depends on it, so it may be as far away
    /// as a neighbour that lends its zone (`nearestCaptionZoneIdentifier`).
    static let reachInAgreement: TimeInterval = 24 * 3_600

    /// These pictures, and those without a place know the zone of the nearest one with a place.
    static func besidePlaces(_ assets: [AssetRecord]) -> [AssetRecord] {
        let places = assets.filter {
            $0.timeZoneIdentifier != nil || $0.coordinate.map(ReplayGeography.isValid) == true
        }.sorted { ($0.creationDate, $0.stableID) < ($1.creationDate, $1.stableID) }
        guard !places.isEmpty, places.count < assets.count else { return assets }
        return assets.map { asset in
            guard asset.timeZoneIdentifier == nil,
                  asset.coordinate.map(ReplayGeography.isValid) != true else { return asset }
            var low = 0, high = places.count
            while low < high {
                let middle = (low + high) / 2
                if places[middle].creationDate < asset.creationDate { low = middle + 1 } else { high = middle }
            }
            func gap(_ at: Int) -> TimeInterval {
                abs(places[at].creationDate.timeIntervalSince(asset.creationDate))
            }
            guard let nearest = [low - 1, low].filter(places.indices.contains).min(by: { gap($0) < gap($1) }),
                  gap(nearest) <= (asset.headerClock == nil ? reachInLibrary : reachInAgreement),
                  let zone = ReplayMath.placeTimeZoneIdentifier(for: places[nearest]),
                  gap(nearest) <= reachInLibrary
                      || TimeZone(identifier: zone)?.secondsFromGMT(for: asset.creationDate)
                          == asset.headerClock.map({ $0 * 60 })
            else { return asset }
            var asset = asset
            asset.zoneOfPlaceBeside = zone
            asset.awayFromPlace = gap(nearest)
            return asset
        }
    }

    static func identifier(minutes: Int) -> String? {
        isOnEarth(minutes) ? TimeZone(secondsFromGMT: minutes * 60)?.identifier : nil
    }

    /// Clocks go from twelve hours behind Greenwich to fourteen ahead, by the hour, the half
    /// hour and, east of Greenwich, the three quarters.
    private static func isOnEarth(_ minutes: Int) -> Bool {
        (-720...840).contains(minutes)
            && (minutes % 30 == 0 || minutes > 0 && minutes % 60 == 45)
    }
}

struct CaptionZones {
    var start: TimeZone
    var end: TimeZone
}

extension CaptionInputs {
    /// The capture-local zones the caption reads its clock in, with the device's
    /// zone as the last resort.
    var captionZones: CaptionZones {
        let deviceFallback = deviceTimeZoneIdentifier
            .flatMap(LocalClock.zone)
            ?? .current
        return CaptionZones(
            start: startTimeZoneIdentifier
                .flatMap(LocalClock.zone)
                ?? deviceFallback,
            end: endTimeZoneIdentifier
                .flatMap(LocalClock.zone)
                ?? deviceFallback
        )
    }

    /// A then and now, or a post of the week in which somebody moved, goes by two clocks, and
    /// the one of the post is that of its first picture. See `HomeClock`.
    mutating func keepClocks(of assets: [AssetRecord]) {
        for asset in assets where dayWitness?.zones?[asset.stableID] == nil {
            guard let zone = asset.journeyZone, zone != deviceTimeZoneIdentifier else { continue }
            dayWitness?.zones?[asset.stableID] = zone
        }
    }
}
