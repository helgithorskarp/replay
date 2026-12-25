import Foundation

/// THE CAPTION IS A TIME AND A PLACE. NOTHING ELSE, EVER.
///
/// Two nights of caption work ended in the same verdict twice, and on
/// 2026-08-21 the owner closed the question: the invented voice dies. A
/// caption may say only what the pipeline can DERIVE — a place name that has
/// already been voted on, corroborated and home-suppressed
/// (`M2PostGeneration.makeCaptionInputs`, untouched by this file), and a date
/// off the calendar. No model words. No template prose. No "the baby, seen
/// here", which is the line that opened his reference feed the day this
/// shipped.
///
/// ## The law
///
///   * **The headline is the place**, `venueName ?? placeName`. A venue wins
///     when both exist, because the venue is a fact about the OCCASION and
///     the locality is a fact about the coordinate.
///   * **When no place is derivable the headline IS the date rung**, and then
///     the second line is empty. The era is printed once or not at all —
///     `SubheadHonesty`'s law survives this demolition intact, and it survives
///     structurally rather than by a guard: the two facts never share a line.
///   * **The truth floor is trivial.** Every claim is a calendar fact or a
///     gazetteer fact, so the validator that used to stand at the exit has
///     nothing left to refuse. What replaces it is the RUNG CHOOSER below,
///     which is `contradictsCalendar`'s only surviving half: a date claim must
///     be true of EVERY member, not of the anchor. That is the rule that once
///     shipped "eleven frames from January" over January-to-June frames, and
///     it is the rule that keeps a two-month post from naming one month.
///
/// The date ladder, from the most specific rung a post can honestly reach:
///
///     Christmas 2024          a holiday, and every frame is that one day
///     January 4, 2024         every frame is that one day
///     April 2 to 3, 2026      the first and last day are a week apart at most
///     January 2024            every frame shares one month
///     April to June 2024      every frame shares one year
///     Dec 2023 to Jan 2024    one stretch across a new year
///     2018 to 2021            it spans years, and says so
///
/// ## What this file does NOT decide
///
/// Where the words are drawn is the typography surface's business. The feed
/// already draws a chrome dateline above every headline (`FeedView`), and on a
/// date-only post that line and this headline now say the same thing twice on
/// screen. That is a LAYOUT question — it is recorded as a debt for the
/// typography wave rather than answered here by a caption maker reaching into
/// a view.
public enum TimePlaceCaption {

    /// The words, and the one ranking-visible fact about them.
    public struct Written: Equatable, Sendable {
        public var copy: PostCopy
        /// THE FACT-DERIVED FLAG, and why it is not a word count any more.
        ///
        /// `captionNamesNothing` is read by ranking twice — `mutedHero` and
        /// the closing reserve's tie-break in `M2Ranking`, plus all four arms
        /// of `OpenerGuard` — so its definition decides which posts exist and
        /// which one opens the feed. It used to be a vocabulary test over a
        /// sentence a later pass was still free to rewrite
        /// (`CaptionSpecificity.namesNothing`), which meant ranking priced
        /// words that the same run replaced.
        ///
        /// Now it is one fact: **a caption names something exactly when it
        /// prints a place.** A date-only post names nothing, which is the same
        /// answer the old vocabulary gave for the same posts (every calendar
        /// word was in its `calendar` set) — so the muted-hero rule keeps
        /// doing precisely the job it was written for, on a signal nothing
        /// downstream can invalidate.
        public var namesNothing: Bool

        public init(copy: PostCopy, namesNothing: Bool) {
            self.copy = copy
            self.namesNothing = namesNothing
        }
    }

    /// The one maker. Deterministic, pure, and free — no seed, no rotation,
    /// no avoid-sets, no model. Two posts at the same place on the same day
    /// SAY THE SAME THING, and that is correct: they were at the same place
    /// on the same day.
    public static func write(inputs: CaptionInputs) -> Written {
        let rung = dateRung(inputs: inputs)
        guard let place = placeName(inputs: inputs) else {
            return Written(
                copy: PostCopy(
                    headline: rung.text,
                    // NEVER THE ERA TWICE. The date has the headline; there is
                    // nothing left for a second line to say that is not this
                    // line again.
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

    /// `venueName ?? placeName`, spoken the way its source speaks it.
    ///
    /// No compaction and no rewriting. `makeCaptionInputs` and `PlaceNamer`
    /// have already done every honest thing that can be done to these two
    /// fields — the owner's pin beats a sign read off the pixels beats the
    /// gazetteer's town, the majority vote, the venue's witness, the home
    /// suppression — and a caption maker that trims a name it did not earn is
    /// a second opinion about a question that was already answered. The only
    /// edit is a leading capital, for the names a gazetteer files under a
    /// small letter ("la Rambla").
    static func placeName(inputs: CaptionInputs) -> String? {
        for candidate in [inputs.venueName, inputs.placeName] {
            guard let value = candidate?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { continue }
            return capitalizeFirst(value)
        }
        return nil
    }

    private static func capitalizeFirst(_ value: String) -> String {
        guard let first = value.first else { return value }
        return first.uppercased() + value.dropFirst()
    }

    // MARK: - the date

    /// Which rung a post may stand on, and the word for it.
    struct Rung: Equatable {
        var text: String
        /// What the instruments group by, now that a family is no longer the
        /// name of a sentence list. See `PostCopy.family`.
        var family: String
    }

    /// THE MEMBER-HONESTY LADDER.
    ///
    /// Moved from `CaptionTemplateEngine.anchorLine`, which computed the same
    /// three shapes off the post's ENDPOINTS. The endpoints are not the claim:
    /// a post whose first and last frames are both in January can hold a
    /// February frame between them, and `memberLocalYearMonths` is the field
    /// that exists to say so (`CaptionInputs`, "the anchor was January, so the
    /// claim validated"). So the rung is chosen from every member, and the
    /// endpoints are consulted only for the DAY — a day the endpoints agree on
    /// is a day every frame between them shares.
    ///
    /// Legacy payloads carry an empty `memberLocalYearMonths`; those fall back
    /// to the endpoint span, which is the reading they were written under.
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
        let days = inclusiveDayCount(start: start, end: end)
        let plainDates = RuleSwitches.isDisabled("caption.datesSayTheirDays")

        // A FEW DAYS SAY WHICH DAYS. There was no rung between one day and
        // one month, so a night away read "April 2026", a weekend across a
        // month's end read "May to June 2025", and four days over a new year
        // read as two whole years. Every member has to sit in the months the
        // range prints, for the same reason every other rung asks them all.
        if !plainDates, (2...dayRangeLongest).contains(days),
           months.isSubset(of: [
               startYear * 100 + startMonth, endYear * 100 + endMonth
           ]) {
            let first = start.day ?? 1
            let last = end.day ?? 1
            let range: ((Int) -> String) -> String = {
                dayFirst
                    ? "\(first) \($0(startMonth)) to \(last) \($0(endMonth)) \(endYear)"
                    : "\($0(startMonth)) \(first) to \($0(endMonth)) \(last), \(endYear)"
            }
            let text: String
            if startYear != endYear {
                // The year once, after the last day. Said twice the line is
                // 308 points wide with its frame count, and it has 301.
                text = range(shortMonthName)
            } else if startMonth == endMonth {
                let month = monthName(startMonth)
                text = dayFirst
                    ? "\(first) to \(last) \(month) \(endYear)"
                    : "\(month) \(first) to \(last), \(endYear)"
            } else {
                text = fitted(range)
            }
            return Rung(text: text, family: "date-days")
        }

        if months.count <= 1 {
            let only = months.first ?? (startYear * 100 + startMonth)
            let month = monthName(only % 100)
            if days == 1 {
                // A HOLIDAY IS A CALENDAR FACT, and the only decoration this
                // maker allows. It replaces the rung rather than joining it —
                // "Christmas 2024", never "Christmas, December 25, 2024" —
                // and it is gated on the post being ONE DAY, because a
                // holiday inherited by a post that has since grown a second
                // day is exactly how a photograph taken 2024-08-19 shipped
                // headlined "the fourth of july, documented".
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
        // ONE WINTER IS NOT TWO YEARS. A post that starts in December and ends
        // in January says so, up to about half a year; past that the months
        // at its two ends no longer describe what lies between them.
        if !plainDates, last / 100 - first / 100 == 1,
           days <= newYearSpanLongest {
            return Rung(
                text: "\(shortMonthName(first % 100)) \(first / 100) to "
                    + "\(shortMonthName(last % 100)) \(last / 100)",
                family: "date-months"
            )
        }
        return Rung(text: yearSpan, family: "date-years")
    }

    /// First and last day a week apart, both counted. Longer than that a range
    /// starts to describe one continuous trip that nobody took.
    static let dayRangeLongest = 8

    /// About half a year, both ends counted.
    static let newYearSpanLongest = 200

    /// The longest line naming two months in full that fits.
    ///
    /// The date shares one line with the frame count, and that line has 301
    /// points on a 393 point phone. Measured in SwiftUI's own layout beside
    /// "24 frames", every such line of twenty-three characters fits (to the
    /// point) and most longer ones are cut off at the end.
    static let twoMonthLineLongest = 23

    /// Two months in full while the line has room for them, short when not.
    private static func fitted(_ line: ((Int) -> String) -> String) -> String {
        let full = line(monthName)
        return full.count <= twoMonthLineLongest ? full : line(shortMonthName)
    }

    // MARK: - as this reader writes dates

    /// THE CAPTION AS IT IS SHOWN AND SPOKEN, in the reader's own date order.
    ///
    /// `write` is the stored caption. Ranking compares it, so it is the same on
    /// every phone in the world; this is what goes on the screen and into
    /// VoiceOver. Same facts, same ladder, two differences: the day stands
    /// where the reader's region puts it, and a holiday that belongs to one
    /// country is named only there.
    public static func display(
        inputs: CaptionInputs, locale: Locale = .current
    ) -> DisplayCaption {
        let rung = dateRung(inputs: inputs, locale: locale)
        return DisplayCaption(
            place: placeName(inputs: inputs), date: capitalizeFirst(rung.text)
        )
    }

    // MARK: - the moved vocabulary

    /// ONE SPAN, SPOKEN ONCE.
    ///
    /// Moved verbatim from `CaptionTemplateEngine`, where it was written after
    /// *"the white dog — 2018 to 2021 2018 to 2021"* shipped on the owner's
    /// own feed: a post that crosses a new year has no month to name, so the
    /// month span collapses TO the year span and any line that glues the two
    /// prints the era twice. The two facts are one fact whenever they are the
    /// same string, and a fact is said once.
    ///
    /// It is load-bearing twice over in the ladder above — the year span
    /// itself ("2024", not "2024 to 2024") and the holiday decoration — which
    /// is why it survived a demolition that took six thousand lines of its
    /// neighbours.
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
    private static func localEnds(
        _ inputs: CaptionInputs
    ) -> (start: DateComponents, end: DateComponents) {
        let zones = inputs.captionZones
        let fields: Set<Calendar.Component> = [.year, .month, .day]
        return (
            ReplayMath.calendar(timeZone: zones.start)
                .dateComponents(fields, from: inputs.startDate),
            ReplayMath.calendar(timeZone: zones.end)
                .dateComponents(fields, from: inputs.endDate)
        )
    }

    /// How many local dates a post covers, by the count the ladder prints.
    static func localDays(_ inputs: CaptionInputs) -> Int {
        let ends = localEnds(inputs)
        return inclusiveDayCount(start: ends.start, end: ends.end)
    }

    /// Endpoint-local components are mapped into a neutral Gregorian calendar
    /// before subtraction, so this counts the represented LOCAL dates rather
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
    /// "Post 3, Lisbon, January 1, 2024, 9 photos".
    public func sentence(position: Int, photos: Int, videos: Int) -> String {
        func counted(_ count: Int, _ noun: String) -> String? {
            count > 0 ? "\(count) \(noun)\(count == 1 ? "" : "s")" : nil
        }
        let contents = [counted(photos, "photo"), counted(videos, "video")]
            .compactMap(\.self).joined(separator: " and ")
        return ["Post \(position)", place, date, contents]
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
        return subhead.isEmpty
            ? DisplayCaption(place: nil, date: headline)
            : DisplayCaption(place: headline, date: subhead)
    }
}

/// THE ONE PLACE A DAY IS WRITTEN OUT.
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

/// THE TWO CAPTION FACTS THAT ARE PROPERTIES OF A CALENDAR DAY.
///
/// A weekday and a holiday are pure functions of one instant in one zone, and
/// they are derived here for `M2PostGeneration.makeCaptionInputs`, when a post
/// is built, and for every pass that re-cuts one (`restate`). A fact that can
/// only be derived at one site is a fact every other site inherits — which is
/// exactly how a photograph taken on 2024-08-19 shipped headlined *"the fourth
/// of july, documented"*.
///
/// Moved out of `M2Captions` when the template writer died. The weekday is now
/// a fact NOBODY PRINTS — no rung of the ladder names a weekday, because
/// "a Thursday in November" is the chrome dateline's job and was always the
/// second printing of something already on screen — but it is still derived,
/// still persisted on the fact sheet, and still what a later wave would read
/// if it ever wanted to ask what day of the week an occasion fell on.
enum CaptionOccasionFacts {
    static let weekdayNames = [
        "Sunday", "Monday", "Tuesday", "Wednesday",
        "Thursday", "Friday", "Saturday"
    ]

    static func weekday(_ date: Date, timeZone: TimeZone) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let index = calendar.component(.weekday, from: date) - 1
        return weekdayNames.indices.contains(index) ? weekdayNames[index] : nil
    }

    /// BOTH OF THEM, ASKED AGAIN OF A POST WHOSE FRAMES HAVE CHANGED.
    ///
    /// They are facts of one day, so a post that covers two has neither, and a
    /// post cut back to one has both. Read off the sheet's own ends and
    /// clocks, which the caller settles first. The passes that re-cut a post
    /// each did this by hand and disagreed: one dropped the holiday whenever
    /// the first frame changed, and New Year's Day reached the feed as
    /// "January 1, 2024".
    static func restate(_ inputs: inout CaptionInputs) {
        guard TimePlaceCaption.localDays(inputs) == 1 else {
            inputs.weekday = nil
            inputs.holiday = nil
            return
        }
        let zone = inputs.captionZones.start
        inputs.weekday = weekday(inputs.startDate, timeZone: zone)
        inputs.holiday = holiday(
            inputs.startDate, timeZone: zone,
            zoneIdentifier: inputs.startTimeZoneIdentifier
        )
    }

    /// Dates a caption may name outright. Deliberately small and unambiguous —
    /// a wrong holiday is worse than none, and these are the ones whose photos
    /// read as that occasion without needing to guess.
    ///
    /// `zoneIdentifier` is the clock the frame was TAKEN on, and nil when the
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

    /// Whether this reader would call the day by this name. The fourth of July
    /// is an ordinary Friday in most of the world, so it takes a photograph
    /// taken in the United States and a reader who lives there. The others in
    /// the table are kept in more places than not. No locale means the stored
    /// caption, which is the same everywhere.
    ///
    /// The photograph is asked again here because a loved post keeps the facts
    /// it was given by an earlier version, which named the day on any clock.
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

struct CaptionZones {
    var start: TimeZone
    var end: TimeZone
}

extension CaptionInputs {
    /// The capture-local zones the caption reads its clock in, with the
    /// device's zone as the witness of last resort. Moved from `M2Captions`.
    var captionZones: CaptionZones {
        let deviceFallback = deviceTimeZoneIdentifier
            .flatMap(TimeZone.init(identifier:))
            ?? .current
        return CaptionZones(
            start: startTimeZoneIdentifier
                .flatMap(TimeZone.init(identifier:))
                ?? deviceFallback,
            end: endTimeZoneIdentifier
                .flatMap(TimeZone.init(identifier:))
                ?? deviceFallback
        )
    }
}
