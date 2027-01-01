import Foundation
import Testing
@testable import ReplayCore

/// The caption as one reader sees it: the day where their region puts it, and
/// no holiday that belongs to somebody else's country.
@Suite
struct DisplayCaptionTests {
    private func inputs(
        month: Int = 1, day: Int = 4, months: [Int]? = nil,
        through end: DateComponents? = nil,
        place: String? = nil, holiday: String? = nil, zone: String = "GMT"
    ) -> CaptionInputs {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let start = calendar.date(from: DateComponents(
            year: 2024, month: month, day: day, hour: 15
        ))!
        var value = CaptionInputs(
            startDate: start, endDate: end.flatMap(calendar.date) ?? start,
            season: .winter, timeZoneIdentifier: zone, placeName: place, labels: [],
            assetCount: 4, peopleCount: 0, holiday: holiday
        )
        value.memberLocalYearMonths = months ?? [2024 * 100 + month]
        return value
    }

    private func date(_ inputs: CaptionInputs, _ region: String) -> String {
        TimePlaceCaption.display(
            inputs: inputs, locale: Locale(identifier: region)
        ).date
    }

    @Test(arguments: ["en_US", "en_CA", "en_PH", "ja_JP"])
    func theMonthComesFirstWhereThatIsTheCustom(region: String) {
        #expect(date(inputs(), region) == "January 4, 2024")
    }

    /// `is_IS` and `ja_JP` are phones set to other languages. The app speaks English, so the
    /// words stay English.
    @Test(arguments: ["en_GB", "en_IS", "en_DE", "en_FR", "en_AU", "en_IN", "is_IS", "de_DE", "ar_SA"])
    func theDayComesFirstEverywhereElse(region: String) {
        #expect(date(inputs(), region) == "4 January 2024")
    }

    /// A phone set to another calendar still has photographs from 2024.
    @Test func theYearIsTheSameYearEverywhere() {
        for region in ["th_TH", "ar_SA", "ja_JP", "fa_IR"] {
            #expect(date(inputs(), region).hasSuffix("2024"), "\(region)")
            #expect(date(inputs(), region).contains("January"), "\(region)")
        }
    }

    @Test func aPhoneWithNoRegionGetsTheStoredOrder() {
        #expect(date(inputs(), "en") == "January 4, 2024")
    }

    @Test func monthsAndYearsReadTheSameEverywhere() {
        let spring = inputs(month: 4, months: [202_404, 202_406])
        for region in ["en_US", "en_GB"] {
            #expect(date(spring, region) == "April to June 2024")
        }
    }

    @Test(arguments: [
        (4, 2, 4, 3, 2024, "2 to 3 April 2024", "April 2 to 3, 2024"),
        (5, 30, 6, 2, 2024, "30 May to 2 June 2024", "May 30 to June 2, 2024"),
        (9, 28, 10, 2, 2024, "28 September to 2 October 2024", "Sep 28 to Oct 2, 2024"),
        (12, 30, 1, 2, 2025, "30 December to 2 January 2025", "December 30 to January 2, 2025"),
    ])
    func aFewDaysFollowTheRegionToo(
        month: Int, day: Int, lastMonth: Int, lastDay: Int, lastYear: Int,
        dayFirst: String, monthFirst: String
    ) {
        let trip = inputs(
            month: month, day: day,
            months: [202_400 + month, lastYear * 100 + lastMonth],
            through: DateComponents(
                year: lastYear, month: lastMonth, day: lastDay, hour: 15
            )
        )
        #expect(date(trip, "en_GB") == dayFirst)
        #expect(date(trip, "en_US") == monthFirst)
        #expect(TimePlaceCaption.write(inputs: trip).copy.headline == monthFirst)
    }

    /// It takes a photograph taken there and a reader who lives there.
    @Test func theFourthOfJulyIsNamedOnlyInTheUnitedStates() {
        for name in ["Fourth of July", "the Fourth of July"] {
            let there = inputs(
                month: 7, day: 4, holiday: name, zone: "America/Chicago"
            )
            #expect(date(there, "en_US").hasSuffix("Fourth of July 2024"))
            #expect(date(there, "en_GB") == "4 July 2024")
            #expect(date(there, "en_CA") == "July 4, 2024")
            let elsewhere = inputs(
                month: 7, day: 4, holiday: name, zone: "Europe/Paris"
            )
            #expect(date(elsewhere, "en_US") == "July 4, 2024")
        }
    }

    @Test func christmasIsChristmasEverywhere() {
        let christmas = inputs(month: 12, day: 25, holiday: "Christmas")
        for region in ["en_US", "en_GB", "en_IS"] {
            #expect(date(christmas, region) == "Christmas 2024")
        }
    }

    /// Ranking compares the stored words, so where the phone is must not reach
    /// them.
    @Test func theStoredCaptionDoesNotDependOnTheRegion() {
        let written = TimePlaceCaption.write(
            inputs: inputs(month: 7, day: 4, holiday: "Fourth of July")
        )
        #expect(written.copy.headline == "Fourth of July 2024")
    }

    @Test func thePlaceAndTheDateArriveApart() {
        let caption = TimePlaceCaption.display(
            inputs: inputs(place: "Lisbon"), locale: Locale(identifier: "en_GB")
        )
        #expect(caption == DisplayCaption(place: "Lisbon", date: "4 January 2024"))
    }

    /// Shown with a printer's apostrophe, stored as it was typed: ranking
    /// compares the stored words.
    @Test func apostrophesAreCurvedOnScreenOnly() {
        let eve = inputs(
            month: 2, day: 14, place: "Land's End", holiday: "Valentine's Day"
        )
        let caption = TimePlaceCaption.display(
            inputs: eve, locale: Locale(identifier: "en_US")
        )
        #expect(caption == DisplayCaption(
            place: "Land’s End", date: "Valentine’s Day 2024"
        ))
        #expect(TimePlaceCaption.write(inputs: eve).copy.headline == "Land's End")
        var old = PostSpec.sample(id: "old", assetIDs: ["a"])
        old.headline = "Land's End"
        old.subhead = "May 2021"
        #expect(old.caption().place == "Land’s End")
    }

    @Test func aPostWithoutFactsKeepsItsWords() {
        var post = PostSpec.sample(id: "old", assetIDs: ["a"])
        post.headline = "Lisbon"
        post.subhead = "May 2021"
        #expect(post.caption() == DisplayCaption(place: "Lisbon", date: "May 2021"))
        post.headline = "May 2021"
        post.subhead = ""
        #expect(post.caption() == DisplayCaption(place: nil, date: "May 2021"))
    }

    @Test func aPostIsOneSentence() {
        let placed = DisplayCaption(place: "Lisbon", date: "January 1, 2024")
        #expect(placed.sentence(position: 3, photos: 9, videos: 0)
            == "Post 3, Lisbon, January 1, 2024, 9 photos")
        #expect(placed.sentence(position: 1, photos: 0, videos: 1)
            == "Post 1, Lisbon, January 1, 2024, 1 video")
        let dated = DisplayCaption(place: nil, date: "May 2021")
        #expect(dated.sentence(position: 2, photos: 1, videos: 2)
            == "Post 2, May 2021, 1 photo and 2 videos")
    }

    @Test func aStretchIsADayOrItsYears() {
        func text(_ first: Double, _ last: Double) -> String {
            SpokenDate.span(
                Date(timeIntervalSince1970: first), Date(timeIntervalSince1970: last),
                timeZone: .gmt, locale: Locale(identifier: "en_GB")
            )
        }
        let day = 86_400.0, start = 1_704_326_400.0
        #expect(text(start, start + 3_600) == "4 January 2024")
        #expect(text(start, start + 30 * day) == "2024")
        #expect(text(start - 1_000 * day, start) == "2021 to 2024")
    }

    /// A phone in Thailand counts 543 years more, and the wait, the settings and the pages at
    /// the end would say so beside posts that do not.
    @Test func everyYearIsCountedLikeThoseOfThePosts() throws {
        #expect(SpokenDate.year(Date(timeIntervalSince1970: 1_704_339_000), timeZone: .gmt) == "2024")
        let root = URL(filePath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let files = try #require(FileManager.default.enumerator(
            at: root.appending(path: "ReplayApp"), includingPropertiesForKeys: nil
        ))
        var read = 0
        for case let file as URL in files where file.pathExtension == "swift" {
            read += 1
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!["Calendar.current", "calendar: .current", ".dateTime"].contains(where: text.contains),
                    "\(file.lastPathComponent) asks the phone for a year")
        }
        #expect(read > 100, "the folder is where it was")
    }

    @Test func aSinglePhotographIsDatedInItsOwnZone() {
        // Late on the 3rd in New York is already the 4th in London.
        let instant = Date(timeIntervalSince1970: 1_704_339_000)
        #expect(SpokenDate.day(
            instant, timeZone: TimeZone(identifier: "America/New_York")!,
            locale: Locale(identifier: "en_US")
        ) == "January 3, 2024")
        #expect(SpokenDate.day(
            instant, timeZone: .gmt, locale: Locale(identifier: "en_GB")
        ) == "4 January 2024")
    }
}
