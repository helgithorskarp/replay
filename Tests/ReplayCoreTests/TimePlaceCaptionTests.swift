import Foundation
import Testing
@testable import ReplayCore

/// THE CAPTION LAW AFTER THE VOICE DIED (0821).
///
/// This suite is the successor to `CaptionDateLastResortTests`, and the
/// inversion is the point: the date used to be the LAST resort, the line the
/// writer printed when a ladder of twelve invented registers had all declined.
/// It is now the first and only one, beside a place name the pipeline
/// derived. What survives from the old suite is the half that was never about
/// prose — **a date claim must be true of every member** — because that is the
/// rule that shipped "eleven frames from January" over January-to-June frames
/// and "the fourth of july, documented" over a photograph taken in August.
@Suite
struct TimePlaceCaptionTests {

    private func inputs(
        year: Int = 2024,
        month: Int = 1,
        day: Int = 4,
        spanDays: Int = 1,
        months: [Int]? = nil,
        place: String? = nil,
        venue: String? = nil,
        holiday: String? = nil
    ) -> CaptionInputs {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 15
        let start = calendar.date(from: components)!
        var value = CaptionInputs(
            startDate: start,
            endDate: start.addingTimeInterval(Double(spanDays - 1) * 86_400),
            season: .winter,
            timeZoneIdentifier: "GMT",
            placeName: place,
            venueName: venue,
            labels: [],
            assetCount: 4,
            peopleCount: 0,
            holiday: holiday
        )
        value.memberLocalYearMonths = months ?? [year * 100 + month]
        value.libraryDayCount = 400
        return value
    }

    // MARK: - the rung ladder

    @Test func oneDayNamesTheDay() {
        let written = TimePlaceCaption.write(inputs: inputs())
        #expect(written.copy.headline == "January 4, 2024")
        #expect(written.copy.subhead.isEmpty)
        #expect(written.copy.family == "date-day")
    }

    @Test func oneMonthNamesTheMonth() {
        let written = TimePlaceCaption.write(
            inputs: inputs(spanDays: 9, months: [202401])
        )
        #expect(written.copy.headline == "January 2024")
        #expect(written.copy.family == "date-month")
    }

    /// A MEMBER SITTING IN ANOTHER MONTH IS ANOTHER MONTH, whatever the
    /// endpoints say. The old suite proved the writer would not CLAIM one
    /// month over two; the new one proves it names the span instead of
    /// silently anchoring.
    @Test func membersInTwoMonthsMayNotClaimOne() {
        let written = TimePlaceCaption.write(
            inputs: inputs(
                month: 4, spanDays: 40, months: [202404, 202405, 202406]
            )
        )
        #expect(written.copy.headline == "April to June 2024")
        #expect(written.copy.family == "date-months")
    }

    /// The endpoints agree and a member in between does not. The endpoint
    /// reading would say "April 2024"; the member reading is the law.
    @Test func aMemberBetweenTheEndpointsMovesTheRung() {
        var endpointsAgree = inputs(month: 4, spanDays: 40, months: [202404])
        endpointsAgree.endDate = endpointsAgree.startDate
            .addingTimeInterval(20 * 86_400)
        endpointsAgree.memberLocalYearMonths = [202404, 202405, 202404]
        let written = TimePlaceCaption.write(inputs: endpointsAgree)
        #expect(written.copy.headline == "April to May 2024")
    }

    @Test func crossingYearsSaysTheYears() {
        let written = TimePlaceCaption.write(
            inputs: inputs(
                year: 2018, month: 6, spanDays: 900,
                months: [201806, 202001, 202111]
            )
        )
        #expect(written.copy.headline == "2018 to 2021")
        #expect(written.copy.family == "date-years")
    }

    /// A legacy payload carries no member months at all. It reads its own
    /// endpoints, which is the reading it was written under.
    @Test func legacyPayloadsFallBackToTheEndpoints() {
        var value = inputs(month: 3, spanDays: 70)
        value.memberLocalYearMonths = []
        let written = TimePlaceCaption.write(inputs: value)
        #expect(written.copy.headline == "March to May 2024")
    }

    // MARK: - the holiday decoration

    @Test func aHolidayDecoratesTheDay() {
        let written = TimePlaceCaption.write(
            inputs: inputs(
                year: 2024, month: 12, day: 25, months: [202412],
                holiday: "Christmas"
            )
        )
        #expect(written.copy.headline == "Christmas 2024")
        #expect(written.copy.family == "date-holiday")
    }

    /// THE FOURTH OF JULY, DOCUMENTED — the headline a photograph taken
    /// 2024-08-19 shipped under, because a holiday derived from an anchor was
    /// inherited by a post that had since grown a second day. A holiday is a
    /// property of ONE day, so a post covering more than one may not wear it.
    @Test func aHolidayNeverSurvivesASecondDay() {
        let written = TimePlaceCaption.write(
            inputs: inputs(
                year: 2024, month: 7, day: 4, spanDays: 3,
                months: [202407], holiday: "the Fourth of July"
            )
        )
        #expect(written.copy.headline == "July 2024")
        #expect(!written.copy.headline.lowercased().contains("july 4"))
    }

    // MARK: - the place

    @Test func aPlaceHeadlinesAndTheDateSitsUnderIt() {
        let written = TimePlaceCaption.write(
            inputs: inputs(month: 4, day: 8, place: "Old Trafford")
        )
        #expect(written.copy.headline == "Old Trafford")
        #expect(written.copy.subhead == "April 8, 2024")
        #expect(written.copy.family == "place")
    }

    @Test func venueBeatsLocality() {
        let written = TimePlaceCaption.write(
            inputs: inputs(place: "Puerto de la Cruz", venue: "Loro Parque")
        )
        #expect(written.copy.headline == "Loro Parque")
    }

    /// The venue vocabulary speaks common nouns ("zoo", "amusement park").
    /// They read as a label rather than a shout, and a proper noun that
    /// already carries its own capital is untouched.
    @Test func aCommonNounVenueGetsItsCapitalAndNothingElse() {
        #expect(
            TimePlaceCaption.write(inputs: inputs(venue: "zoo"))
                .copy.headline == "Zoo"
        )
        #expect(
            TimePlaceCaption.write(inputs: inputs(place: "Keflavík"))
                .copy.headline == "Keflavík"
        )
    }

    /// Home suppression, the majority vote and the venue corroboration all
    /// happen upstream, in `makeCaptionInputs`. What reaches this file when
    /// they refuse is a fact sheet with no place on it — and the caption is
    /// then the date, with nothing invented to fill the hole.
    @Test func aSuppressedPlaceLeavesTheDateToHeadline() {
        let written = TimePlaceCaption.write(inputs: inputs())
        #expect(written.copy.headline == "January 4, 2024")
        #expect(written.namesNothing)
    }

    // MARK: - the two laws that outrank the ladder

    /// NEVER THE ERA TWICE. Structural rather than guarded: a place headlines
    /// and the date sits under it, or the date headlines and there is no
    /// second line at all.
    @Test func theEraIsNeverPrintedTwice() {
        let cases = [
            inputs(),
            inputs(spanDays: 9, months: [202401]),
            inputs(month: 4, spanDays: 40, months: [202404, 202406]),
            inputs(place: "Reykjavík"),
            inputs(place: "Manchester", venue: "stadium"),
            inputs(
                year: 2018, month: 6, spanDays: 900, months: [201806, 202111]
            ),
        ]
        for value in cases {
            let copy = TimePlaceCaption.write(inputs: value).copy
            let headline = copy.headline
            let subhead = copy.subhead
            #expect(
                subhead.isEmpty || subhead != headline,
                "\(headline) / \(subhead)"
            )
            #expect(
                headline.components(separatedBy: " to ").count <= 2,
                "a span said twice: \(headline)"
            )
        }
    }

    /// `namesNothing` IS THE PLACE, and nothing else. It is read by
    /// `mutedHero` and by all four arms of `OpenerGuard`, so this is a
    /// statement about which posts exist rather than about words.
    @Test func namesNothingIsExactlyWhetherAPlaceIsPrinted() {
        #expect(TimePlaceCaption.write(inputs: inputs()).namesNothing)
        #expect(
            !TimePlaceCaption.write(inputs: inputs(place: "Lisbon"))
                .namesNothing
        )
        #expect(
            !TimePlaceCaption.write(inputs: inputs(venue: "aquarium"))
                .namesNothing
        )
    }

    /// NOTHING A MODEL OR A TEMPLATE EVER SAID. Every word a caption can now
    /// print comes from one of three closed sets: a place name, the calendar
    /// vocabulary, or digits.
    @Test func noWordThatIsNotAFact() {
        let prose = [
            "seen here", "documented", "briefly", "worth keeping",
            "no regrets", "unfiltered", "camera roll", "apparently",
            "loosely", "whatever stuck", "no particular order",
        ]
        let cases = [
            inputs(), inputs(spanDays: 9, months: [202401]),
            inputs(month: 4, spanDays: 40, months: [202404, 202406]),
            inputs(place: "Old Trafford"), inputs(venue: "zoo"),
            inputs(
                year: 2024, month: 12, day: 25, months: [202412],
                holiday: "Christmas"
            ),
        ]
        for value in cases {
            let copy = TimePlaceCaption.write(inputs: value).copy
            let line = "\(copy.headline) \(copy.subhead)".lowercased()
            for phrase in prose {
                #expect(!line.contains(phrase), "\(line) said \(phrase)")
            }
        }
    }

    // MARK: - the moved vocabulary

    /// ONE SPAN, SPOKEN ONCE — the guard that survived the demolition,
    /// bought by *"the white dog — 2018 to 2021 2018 to 2021"* on the owner's
    /// own feed.
    @Test func spannedCollapsesWhenTheTwoFactsAreOne() {
        #expect(
            TimePlaceCaption.spanned("2018 to 2021", "2018 to 2021")
                == "2018 to 2021"
        )
        #expect(
            TimePlaceCaption.spanned("2018 to 2021", "2018 to 2021", ", ")
                == "2018 to 2021"
        )
        #expect(TimePlaceCaption.spanned("May", "2021") == "May 2021")
        #expect(
            TimePlaceCaption.spanned("May to July", "2021", ", ")
                == "May to July, 2021"
        )
    }

    /// The inclusive LOCAL day count, not the raw interval: a post running
    /// 09:00 to 23:00 spans 0.6 of a day and is one day; a post running 23:50
    /// to 00:10 spans 0.01 of a day and is two.
    @Test func theDayCountCountsLocalDates() {
        func components(_ y: Int, _ m: Int, _ d: Int) -> DateComponents {
            DateComponents(year: y, month: m, day: d)
        }
        #expect(
            TimePlaceCaption.inclusiveDayCount(
                start: components(2024, 1, 4), end: components(2024, 1, 4)
            ) == 1
        )
        #expect(
            TimePlaceCaption.inclusiveDayCount(
                start: components(2024, 1, 4), end: components(2024, 1, 5)
            ) == 2
        )
        #expect(
            TimePlaceCaption.inclusiveDayCount(
                start: components(2023, 12, 31), end: components(2024, 1, 1)
            ) == 2
        )
    }
}
