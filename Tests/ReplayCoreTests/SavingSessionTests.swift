import Foundation
import Testing
@testable import ReplayCore

/// What tells an afternoon at the scanner from everything else that comes without a camera.
@Suite
struct SavingSessionTests {
    private typealias Box = ScannedPrintsTests

    private func sittings(
        _ assets: [AssetRecord], _ change: (Int, inout AssetRecord) -> Void = { _, _ in }
    ) -> [SavingSession] {
        var assets = assets
        for index in assets.indices { change(index, &assets[index]) }
        // The order of a library is nobody's promise.
        return SavingSession.all(in: assets.reversed())
    }

    private var prints: [AssetRecord] { Box.box(occasions: 3).map(\.0) }

    @Test("Prints that come all afternoon in one size are one sitting, and next week's another")
    func aBoxIsFound() {
        let first = prints
        let second = Box.box(
            occasions: 3, from: Box.afternoon.addingTimeInterval(14 * 86_400)
        ).map(\.0)
        let found = sittings(first + second)
        #expect(found.count == 2)
        #expect(first.allSatisfy(found[0].isPrint) && second.allSatisfy(found[1].isPrint))
        // The coffee is photographed with the phone, and one print is cut to another size.
        #expect(sittings(first) { index, asset in
            if index == 7 { asset.hasCameraMetadata = true }
            if index == 9 { asset.pixelWidth = 1_900 }
        }.count == 1)
    }

    @Test("What friends send, what is taken off a screen and what has a date of its own is none")
    func nothingElseIsFound() {
        #expect(sittings(Box.box(occasions: 1, each: 60).map(\.0)).isEmpty)
        #expect(sittings(Array(prints.prefix(11))).isEmpty)
        for long in SavingSession.sentSizes.union([1_080, 1_200, 1_280]) {
            #expect(sittings(Box.box(occasions: 3, long: long).map(\.0)).isEmpty)
        }
        #expect(sittings(prints) { $1.pixelHeight = 1_100 }.isEmpty)
        #expect(sittings(prints) { $1.pixelWidth += $0 % 4 * 100 }.isEmpty)
        #expect(sittings(prints) { $1.isScreenshot = true }.isEmpty)
        #expect(sittings(prints) { $1.mediaType = .video }.isEmpty)
        // Nobody has read the header yet, or a device wrote where it was.
        #expect(sittings(prints) { $1.hasCameraMetadata = nil }.isEmpty)
        #expect(sittings(prints) { $1.coordinate = Coordinate(latitude: 41.9, longitude: -87.6) }
            .isEmpty)
        // The whole box was given its year in Photos.
        #expect(sittings(prints) { $1.creationDate.addTimeInterval(-50 * 365 * 86_400) }.isEmpty)
    }

    @Test("A size that comes on many days is that of somebody's own pictures")
    func aSizeOfEveryDayIsNoPrint() {
        func others(_ days: Int) -> [AssetRecord] {
            (1...days).flatMap { day in
                Box.box(
                    occasions: 1, each: 2,
                    from: Box.afternoon.addingTimeInterval(Double(-day) * 86_400)
                ).map(\.0)
            }
        }
        #expect(sittings(prints + others(9)).isEmpty)
        #expect(sittings(prints + others(5)).count == 1)
    }

    private func sheet(_ months: [Int]) throws -> CaptionInputs {
        var sheet = CaptionInputs(
            startDate: Box.afternoon, endDate: Box.afternoon.addingTimeInterval(3_600),
            season: .spring, timeZoneIdentifier: "America/Chicago", placeName: "Oak Park",
            assetCount: 4, weekday: "Saturday"
        )
        sheet.memberLocalYearMonths = months
        sheet.savedIn = sittings(prints)
        return sheet
    }

    @Test("The one line is the month, or the years, and no place, for every reader")
    func theLine() throws {
        func line(_ months: [Int]) throws -> DisplayCaption {
            TimePlaceCaption.display(
                inputs: try sheet(months), locale: Locale(identifier: "de_DE")
            )
        }
        #expect(try line([202_603]) == DisplayCaption(place: nil, date: "Saved in March 2026"))
        #expect(try line([202_603, 202_604]).date == "Saved in 2026")
        #expect(try line([202_512, 202_603]).date == "Saved from 2025 to 2026")
        let written = TimePlaceCaption.write(inputs: try sheet([202_603]))
        #expect(written.namesNothing && written.copy.subhead.isEmpty)
    }

    @Test("The fact goes with the post, and a post from before has none and keeps its words")
    func theFactIsStored() throws {
        let new = try sheet([202_603])
        let data = try JSONEncoder().encode(new)
        #expect(try JSONDecoder().decode(CaptionInputs.self, from: data) == new)
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["savedIn"] = nil
        let read = try JSONDecoder().decode(
            CaptionInputs.self, from: JSONSerialization.data(withJSONObject: old)
        )
        #expect(read.savedIn == nil)
        #expect(TimePlaceCaption.write(inputs: read).copy.subhead == "March 7, 2026")
    }

    @Test("Cut again, a post says it while half of its pictures are prints")
    func theFactFollowsTheCut() throws {
        var camera = Box.box(occasions: 1, each: 5, signed: true).map(\.0)
        for index in camera.indices { camera[index].stableID = "own-\(index)" }
        for (own, isSaved) in [(0, true), (4, true), (5, false)] {
            var sheet = try sheet([202_603])
            CaptionOccasionFacts.renewWitness(
                &sheet, from: Array(prints.prefix(4)) + camera.prefix(own), signals: [:]
            )
            CaptionOccasionFacts.restate(&sheet)
            #expect((sheet.savedIn != nil) == isSaved)
            #expect((sheet.weekday == nil) == isSaved)
        }
    }

    @Test("Photographs of the phone taken among the scans stay the memory they are")
    func aPhonesPictureAmongTheScans() {
        var own = prints[0]
        own.hasCameraMetadata = true
        #expect(!SavingSession.made([own], in: sittings(prints)))
        #expect(SavingSession.made([own, prints[1]], in: sittings(prints)))
        #expect(!SavingSession.made([], in: sittings(prints)))
    }
}
