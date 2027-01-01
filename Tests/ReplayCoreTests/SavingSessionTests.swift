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

    @Test("Cut again, a post says it while all of its pictures are prints")
    func theFactFollowsTheCut() throws {
        var camera = Box.box(occasions: 1, each: 5, signed: true).map(\.0)
        for index in camera.indices { camera[index].stableID = "own-\(index)" }
        for (own, isSaved) in [(0, true), (1, false), (5, false)] {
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

    @Test("What lies in iCloud unopened belongs to the box when it is as large as its prints")
    func theUnreadPartOfABox() throws {
        // An afternoon of sixty, of which every fourth has been opened.
        let box = Box.box(occasions: 5).map(\.0).enumerated().map { index, asset in
            var asset = asset
            if index % 4 != 2 { asset.hasCameraMetadata = nil }
            return asset
        }
        let found = SavingSession.all(in: box)
        #expect(found.count == 1)
        #expect(SavingSession.areAll(box, in: found))
        #expect(SavingSession.prints(of: found, among: box).count == 60)
        // Too few to say what that afternoon was.
        #expect(SavingSession.all(in: Array(box.prefix(44))).isEmpty)

        func belongs(_ minute: Double, _ change: (inout AssetRecord) -> Void) -> Bool {
            var other = box[0]
            other.stableID = "other"
            other.creationDate = Box.afternoon.addingTimeInterval(minute * 60)
            change(&other)
            return SavingSession.areAll([other], in: SavingSession.all(in: box + [other]))
        }
        // The last print came after 95 minutes and three quarters.
        for (minute, isPrint) in [(40.0, true), (150, true), (170, false), (-50, true), (-70, false)] {
            #expect(belongs(minute) { _ in } == isPrint, "\(minute)")
        }
        #expect(belongs(40) { $0.pixelWidth = 1_800; $0.pixelHeight = 2_400 })
        #expect(!belongs(40) { $0.hasCameraMetadata = true })
        #expect(!belongs(40) { $0.pixelWidth = 4_032; $0.pixelHeight = 3_024 })
        #expect(!belongs(40) { $0.pixelHeight = 1_100 })
        #expect(!belongs(40) { $0.coordinate = Coordinate(latitude: 41.9, longitude: -87.6) })
        #expect(!belongs(40) { $0.isScreenshot = true })
        #expect(!belongs(40) { $0.mediaType = .video })
    }

    // MARK: - Whose size it is

    /// Two pictures a day from a phone.
    private func phone(_ days: Int, long: Int = 4_032, signed: Bool = true) -> [AssetRecord] {
        (1...days).flatMap { day in
            Box.box(
                occasions: 1, each: 2,
                from: Box.afternoon.addingTimeInterval(Double(-day) * 86_400 - 40_000),
                long: long, signed: signed
            ).map { asset, _ in
                var asset = asset
                asset.stableID = "own-\(day)-\(asset.stableID)"
                return asset
            }
        }
    }

    /// Series of sixteen, half an hour each, on one day after another.
    private func evenings(_ count: Int, long: Int = 2_400) -> [AssetRecord] {
        (0..<count * 16).map { index in
            let (day, place) = index.quotientAndRemainder(dividingBy: 16)
            var asset = AssetRecord(
                stableID: "evening-\(day)-\(place)",
                creationDate: Box.afternoon.addingTimeInterval(
                    Double(day) * 86_400 + Double(place) * 120
                )
            )
            asset.pixelWidth = long
            asset.pixelHeight = long * 3 / 4
            asset.hasCameraMetadata = false
            return asset
        }
    }

    /// The library as it is read, and as the pipeline has it once the headers were judged.
    private func bothWays(_ assets: [AssetRecord]) -> [Int] {
        let input = ReplayPipelineInput(
            assets: assets, signals: [:], deviceTimeZone: Box.chicago, musicTracks: []
        ).normalized()
        return [assets, input.assets, input.assets.map(\.asFound)]
            .map { SavingSession.all(in: $0).count }
    }

    @Test("Where the phone signs its pictures, prints scanned on many evenings are prints")
    func manyEveningsAtTheScanner() {
        #expect(bothWays(evenings(9) + phone(120)) == [9, 9, 9])
        #expect(bothWays(evenings(12) + phone(120)) == [12, 12, 12])
    }

    @Test("Prints as long as the phone's own photographs are prints like the others")
    func printsAsLargeAsThePhonesOwn() {
        let large = Box.box(occasions: 5, long: 4_032).map(\.0)
        for days in [5, 30, 60] {
            #expect(bothWays(large + phone(days)) == [1, 1, 1])
        }
    }

    @Test("Where nothing is signed, the evenings of a phone keep their days")
    func ownEveningsWithoutHeaders() {
        // The parties have one size, and the other days another.
        #expect(bothWays(evenings(6) + phone(30, long: 3_088, signed: false)) == [0, 0, 0])
        // A phone of a week has few days, and no evening of it is most of the library.
        #expect(bothWays(evenings(8)) == [0, 0, 0])
        // Most were taken with a phone that has a size of its own, and the parties with another.
        #expect(bothWays(evenings(1) + phone(30, signed: false)) == [0, 0, 0])
        // Half of a library came from the same phone and lost its headers on the way.
        #expect(bothWays(evenings(8, long: 4_032) + phone(120)) == [0, 0, 0])
        // Two afternoons with the box, and little else.
        #expect(bothWays(evenings(2)) == [2, 2, 2])
        #expect(bothWays(evenings(2) + phone(1, long: 1_600, signed: false)) == [2, 2, 2])
        // The phone before this one: a camera took these whatever became of their headers.
        #expect(bothWays(evenings(25, long: 4_000) + phone(200)) == [0, 0, 0])
    }

    /// Where the headers of a whole life are lost every evening looks like a sitting. Each of
    /// thousands once went through the whole library, and the feed waited seconds for it.
    @Test("Eight times the photographs do not take sixteen times as long")
    func aWholeLifeWithoutHeaders() {
        var shortest = [120: UInt64.max, 960: .max]
        let lives = shortest.keys.sorted().map { ($0, evenings($0)) }
        // In turns, and by the work of this thread alone: other tests run beside it.
        for _ in 0..<5 {
            for (days, life) in lives {
                let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                let found = SavingSession.all(in: life)
                let work = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start
                shortest[days] = min(shortest[days]!, work)
                #expect(found.isEmpty)
            }
        }
        #expect(shortest[960]! < shortest[120]! * 16)
    }

    @Test("The camera somebody carried about for years scanned nothing on its long days")
    func aFormerCamera() {
        /// So small that `LostHeaders` does not know it for a phone.
        let days = phone(46, long: 2_272, signed: false)
        #expect(bothWays(evenings(2, long: 2_272) + days + phone(120)) == [0, 0, 0])
        // A few other pictures of that size, and the box is still a box.
        #expect(bothWays(evenings(2, long: 2_272) + days.prefix(20) + phone(120)) == [2, 2, 2])
        // Of another size they say nothing.
        #expect(bothWays(evenings(2) + days + phone(120)) == [2, 2, 2])
    }

    // MARK: - Scanners that sign

    /// Prints whose scanner wrote its own name into each of them.
    private func signedByTheScanner(_ prints: [AssetRecord]) -> [AssetRecord] {
        prints.map { print in
            var print = print
            print.hasCameraMetadata = true
            print.sourceHints.insert(.scanned)
            return print
        }
    }

    @Test("A box of prints that its scanner signed is a box of prints")
    func aScannerThatSigns() throws {
        let forty = Box.box(occasions: 4, each: 10).map(\.0)
        let box = signedByTheScanner(forty)
        #expect(bothWays(box) == [1, 1, 1])
        #expect(SavingSession.areAll(box, in: SavingSession.all(in: box)))
        // The phone signs its own, and on many days somebody saved a picture of another size.
        let saved = phone(30, long: 1_600, signed: false)
        #expect(bothWays(box + phone(120) + saved) == [1, 1, 1])
        #expect(bothWays(forty + phone(120) + saved) == [1, 1, 1])
        // A camera wrote how long it looked, and its afternoon is one.
        #expect(bothWays(forty.map { var own = $0; own.hasCameraMetadata = true; return own }
            + phone(120)) == [0, 0, 0])
        // Nobody knows yet what the file says.
        #expect(bothWays(box.map { var own = $0; own.hasCameraMetadata = nil; return own }
            + phone(120)) == [0, 0, 0])

        var said = try sheet([202_603])
        said.savedIn = SavingSession.all(in: box)
        let line = TimePlaceCaption.display(inputs: said, locale: Locale(identifier: "en_US"))
        #expect(line.date == "Saved in March 2026")
    }

    @Test("An old phone that wrote its name and nothing else took its pictures itself")
    func anOldPhoneThatWroteLittle() {
        // Twelve pictures on six days, and an evening of sixteen among forty other days.
        #expect(bothWays(signedByTheScanner(phone(6, long: 2_592)) + phone(120)) == [0, 0, 0])
        let evening = evenings(1, long: 2_592)
        #expect(bothWays(
            signedByTheScanner(evening + phone(40, long: 2_592)) + phone(120)
        ) == [0, 0, 0])
        for one in signedByTheScanner(evening) {
            #expect(one.provenance.attestsCapture && !one.provenance.statesAcquisition)
        }
    }

    @Test("What a file said of its scanner is kept, and a record from before decodes as it was")
    func theScannersNameIsStored() throws {
        let print = signedByTheScanner(prints)[0]
        let data = try JSONEncoder().encode(print)
        #expect(try JSONDecoder().decode(AssetRecord.self, from: data) == print)
        let old = Data("""
        {"stableID":"old","creationDate":0,"hasCameraMetadata":true,"sourceHints":["shared"]}
        """.utf8)
        let read = try JSONDecoder().decode(AssetRecord.self, from: old)
        #expect(read.hasCameraMetadata == true && read.sourceHints == [.shared])
    }

    // MARK: - Words written again

    @Test("Given their true date in Photos, prints were not saved in the year they show")
    func theTrueDateOfAPrint() throws {
        let six = Array(prints.prefix(6))
        var post = PostSpec(
            id: "post", archetype: .montage, orderedAssetIDs: six.map(\.stableID),
            cropRects: [:], headline: "", subhead: "", trackID: "track", seed: 1,
            provenance: PostProvenance(lens: .day, clusterID: "c", candidateID: "c"),
            cohesionScore: 1
        )
        post.captionInputs = try sheet([202_603])
        post.captionInputs?.placeName = nil
        // The 24th of June 1968, around noon in Chicago.
        func said(given dated: Int, removing gone: Int = 1) throws -> String? {
            var library = six
            for index in library.indices.suffix(dated) {
                library[index].creationDate =
                    Date(timeIntervalSince1970: -47_977_200 + Double(index) * 60)
            }
            let left = try #require(post.removing(
                Set(six.prefix(gone).map(\.stableID)),
                assets: Dictionary(uniqueKeysWithValues: library.map { ($0.stableID, $0) }),
                deviceTimeZone: Box.chicago, configuration: .default
            ))
            let caption = TimePlaceCaption.display(
                inputs: try #require(left.captionInputs), locale: Locale(identifier: "en_US")
            )
            #expect(caption.date == left.subhead || caption.date == left.headline)
            return caption.date
        }
        #expect(try said(given: 0) == "Saved in March 2026")
        #expect(try said(given: 6) == "June 24, 1968")
        // Only some of them: nothing was saved in 1968 either.
        #expect(try said(given: 1) == "1968 to 2026")
        #expect(try said(given: 4) == "1968 to 2026")
    }

    @Test("A date that lost its fraction of a second in the file is still that of the sitting")
    func theLastPrintOfTheAfternoon() {
        var last = prints[35]
        last.creationDate.addTimeInterval(0.6)
        #expect(SavingSession.made([last], in: sittings(prints)))
        last.creationDate.addTimeInterval(60)
        #expect(!SavingSession.made([last], in: sittings(prints)))
    }
}
