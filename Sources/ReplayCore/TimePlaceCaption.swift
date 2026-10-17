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
///     January 2024            every frame shares one month
///     April to June 2024      every frame shares one year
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
    /// No compaction and no rewriting. `makeCaptionInputs` has already done
    /// every honest thing that can be done to these two fields — the owner's
    /// pin beats a sign read off the pixels beats the gazetteer's locality,
    /// the majority vote, the venue corroboration, the home suppression — and
    /// a caption maker that trims a name it did not earn is a second opinion
    /// about a question that was already answered. The only edit is a leading
    /// capital, which turns the venue vocabulary's common nouns ("zoo",
    /// "amusement park") into the label register the proper nouns already
    /// read in, and leaves "Old Trafford" exactly as the gazetteer said it.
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
    static func dateRung(inputs: CaptionInputs) -> Rung {
        let zones = inputs.captionZones
        let startCalendar = ReplayMath.calendar(timeZone: zones.start)
        let endCalendar = ReplayMath.calendar(timeZone: zones.end)
        let start = startCalendar.dateComponents(
            [.year, .month, .day], from: inputs.startDate
        )
        let end = endCalendar.dateComponents(
            [.year, .month, .day], from: inputs.endDate
        )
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

        if months.count <= 1 {
            let only = months.first ?? (startYear * 100 + startMonth)
            let month = monthName(only % 100)
            let days = inclusiveDayCount(start: start, end: end)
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
                   !holiday.isEmpty {
                    return Rung(
                        text: spanned(holiday, yearSpan, " "),
                        family: "date-holiday"
                    )
                }
                return Rung(
                    text: "\(month) \(start.day ?? 1), \(only / 100)",
                    family: "date-day"
                )
            }
            return Rung(
                text: spanned(month, yearSpan, " "), family: "date-month"
            )
        }
        if years.count <= 1 {
            let ordered = months.sorted()
            let span = spanned(
                monthName((ordered.first ?? 0) % 100),
                monthName((ordered.last ?? 0) % 100),
                " to "
            )
            return Rung(
                text: spanned(span, yearSpan, " "), family: "date-months"
            )
        }
        return Rung(text: yearSpan, family: "date-years")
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
    /// It is load-bearing three times over in the ladder above — the year
    /// span itself ("2024", not "2024 to 2024"), the month rung, and the
    /// holiday decoration — which is why it survived a demolition that took
    /// six thousand lines of its neighbours.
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

/// THE TWO CAPTION FACTS THAT ARE PROPERTIES OF A CALENDAR DAY.
///
/// A weekday and a holiday are pure functions of one instant in one zone, and
/// the fact sheet derived them from two hand-copied tables in two files:
/// `M2PostGeneration.makeCaptionInputs` when a post is built, and
/// `FeedRanker.refreshCaptionAfterTrim` when a post is re-cut. Every pass that
/// re-cuts a post has to be able to re-derive them from the frames it is left
/// holding, and a fact that can only be derived at one site is a fact every
/// other site inherits — which is exactly how a photograph taken on
/// 2024-08-19 shipped headlined *"the fourth of july, documented"*.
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

    /// Dates a caption may name outright. Deliberately small and unambiguous —
    /// a wrong holiday is worse than none, and these are the ones whose photos
    /// read as that occasion without needing to guess.
    static func holiday(month: Int, day: Int) -> String? {
        switch (month, day) {
        case (12, 24), (12, 25): "Christmas"
        case (12, 31): "New Year's Eve"
        case (1, 1): "New Year's Day"
        case (10, 31): "Halloween"
        case (2, 14): "Valentine's Day"
        case (7, 4): "the Fourth of July"
        default: nil
        }
    }

    static func holiday(_ date: Date, timeZone: TimeZone) -> String? {
        let parts = ReplayMath.localComponents(
            date, timeZone: timeZone, components: [.month, .day]
        )
        return holiday(month: parts.month ?? 0, day: parts.day ?? 0)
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
