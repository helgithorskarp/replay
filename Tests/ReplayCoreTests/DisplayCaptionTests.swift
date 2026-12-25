import Foundation
import Testing
@testable import ReplayCore

/// The caption as one reader sees it: the day where their region puts it, and
/// no holiday that belongs to somebody else's country.
@Suite
struct DisplayCaptionTests {
    private func inputs(
        month: Int = 1, day: Int = 4, months: [Int]? = nil,
        place: String? = nil, holiday: String? = nil
    ) -> CaptionInputs {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let start = calendar.date(from: DateComponents(
            year: 2024, month: month, day: day, hour: 15
        ))!
        var value = CaptionInputs(
            startDate: start, endDate: start, season: .winter,
            timeZoneIdentifier: "GMT", placeName: place, labels: [],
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

    @Test(arguments: ["en_US", "en_CA", "en_PH"])
    func theMonthComesFirstWhereThatIsTheCustom(region: String) {
        #expect(date(inputs(), region) == "January 4, 2024")
    }

    /// `is_IS` and `ja_JP` are phones set to another language entirely. The app
    /// speaks English to them all the same, so the words stay English.
    @Test(arguments: ["en_GB", "en_IS", "en_DE", "en_FR", "en_AU", "en_IN", "is_IS"])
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

    @Test func theFourthOfJulyIsNamedOnlyInTheUnitedStates() {
        let fourth = inputs(month: 7, day: 4, holiday: "the Fourth of July")
        #expect(date(fourth, "en_US") == "The Fourth of July 2024")
        #expect(date(fourth, "en_GB") == "4 July 2024")
        #expect(date(fourth, "en_CA") == "July 4, 2024")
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
            inputs: inputs(month: 7, day: 4, holiday: "the Fourth of July")
        )
        #expect(written.copy.headline == "the Fourth of July 2024")
    }

    @Test func thePlaceAndTheDateArriveApart() {
        let caption = TimePlaceCaption.display(
            inputs: inputs(place: "Lisbon"), locale: Locale(identifier: "en_GB")
        )
        #expect(caption == DisplayCaption(place: "Lisbon", date: "4 January 2024"))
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
