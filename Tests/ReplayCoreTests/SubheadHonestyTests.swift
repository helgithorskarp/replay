import Foundation
import Testing
@testable import ReplayCore

/// THE SECOND LINE, AUDITED (round 13) — and what outlived the writer.
///
/// Four defects the round-13 audit read off the owner's own rendered feed,
/// every one of them in the SUBHEAD. Three of the four were properties of a
/// template writer that no longer exists — a named second line shipping twice,
/// a post shrugging "no notes" at Christmas, an amputated compound head
/// (*"the yellow high-visibility — 2023"*) — and they went out with it on
/// 2026-08-21, along with the `FeedCaptionVariety` pass that policed the
/// first of them.
///
/// TWO SURVIVE, because neither was ever about wording:
///
///   * slot 43 printed *"the white dog — 2018 to 2021 2018 to 2021"*: a post
///     that crosses a new year has no month to name, the month span collapses
///     TO the year span, and any line that glues the two prints the era
///     twice. `spanned` is the one implementation of that law and every rung
///     of the new ladder goes through it.
///   * five subheads were REPORTED as one day behind their members and are
///     not a defect: they are one day behind the members' UTC timestamps,
///     which is what a Californian evening looks like from GMT. The honest
///     local date is the rung everything else stands on, and an "off-by-one
///     fix" applied to it would break every post in the feed.
@Suite
struct SubheadHonestyTests {
    private func inputs(
        start: Date,
        end: Date,
        zone: String = "GMT",
        months: [Int] = [],
        assetCount: Int = 4,
        configure: (inout CaptionInputs) -> Void = { _ in }
    ) -> CaptionInputs {
        var inputs = CaptionInputs(
            startDate: start,
            endDate: end,
            season: .summer,
            timeZoneIdentifier: zone,
            labels: [],
            assetCount: assetCount
        )
        inputs.memberLocalYearMonths = months
        inputs.libraryDayCount = 900
        inputs.spanSeconds = end.timeIntervalSince(start)
        configure(&inputs)
        return inputs
    }

    private static func date(_ iso: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: iso)!
    }

    // MARK: - 1. One span, spoken once

    /// The exact shipped shape, asked of the helper every site now goes
    /// through. A cross-year post's two span facts are ONE fact.
    @Test
    func aCollapsedSpanIsSaidOnce() {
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

    /// End to end, over the post that shipped it: five frames of one dog
    /// collected from 2018 to 2021, at a place — so the place headlines and
    /// the span is the whole of the second line, which is exactly the shape
    /// slot 43 doubled.
    @Test
    func aCrossYearPostNeverPrintsItsEraTwice() {
        let facts = inputs(
            start: Self.date("2018-03-04T12:00:00Z"),
            end: Self.date("2021-11-19T15:00:00Z"),
            months: [201803, 201907, 202111],
            assetCount: 5
        ) { $0.placeName = "Keflavík" }
        let copy = TimePlaceCaption.write(inputs: facts).copy
        #expect(copy.headline == "Keflavík")
        #expect(copy.subhead == "2018 to 2021")
        for line in [copy.headline, copy.subhead] {
            #expect(
                !line.contains("2018 to 2021 2018 to 2021"),
                "era doubled: \(line)"
            )
            #expect(
                !line.contains("2018 to 2021, 2018 to 2021"),
                "era doubled: \(line)"
            )
        }
    }

    /// And with no place to headline, the span IS the headline and there is
    /// no second line at all — the strongest form of the same law.
    @Test
    func aDateOnlyPostHasNoSecondLineToDoubleWith() {
        let facts = inputs(
            start: Self.date("2018-03-04T12:00:00Z"),
            end: Self.date("2021-11-19T15:00:00Z"),
            months: [201803, 202111],
            assetCount: 5
        )
        let copy = TimePlaceCaption.write(inputs: facts).copy
        #expect(copy.headline == "2018 to 2021")
        #expect(copy.subhead.isEmpty)
    }

    // MARK: - 2. The date is the members' local day

    /// A Californian evening, timestamped the following morning in UTC. The
    /// caption dates it by the members' own clock or it dates it wrong.
    @Test
    func aCaptionDatesAPostByItsMembersLocalDay() {
        let evening = inputs(
            start: Self.date("2025-06-30T02:42:04Z"),
            end: Self.date("2025-06-30T04:45:32Z"),
            zone: "America/Los_Angeles",
            months: [202506],
            assetCount: 3
        )
        let copy = TimePlaceCaption.write(inputs: evening).copy
        let line = "\(copy.headline) \(copy.subhead)"
        #expect(!line.contains("June 30"), "dated by UTC: \(line)")
        #expect(line.contains("June 29"), "did not name the local day: \(line)")
    }
}
