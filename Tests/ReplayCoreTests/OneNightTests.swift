import Foundation
import Testing
@testable import ReplayCore

/// A night that goes on past midnight is told with the day on which its evening began, and a
/// feast of that evening keeps its name.
@Suite struct OneNightTests {
    /// Eight ordinary days in March, and a night of six different pictures.
    struct Night {
        var assets: [AssetRecord]
        var signals: [String: VisionSignals]
        let ids: [String]
        var at: Range<Int> { 24..<24 + ids.count }

        /// - Parameter minutes: when the pictures were taken, counted from `start`.
        init(_ start: String, minutes: [Double] = [130, 145, 160, 175, 190, 205]) {
            (assets, signals) = InventedRoll.days(9, framesPerDay: 6)
            for at in assets.indices { assets[at].creationDate -= 200 * 86_400 }
            ids = minutes.indices.map { "roll-4-\($0)" }
            let start = ISO8601DateFormatter().date(from: start)!
            for (shot, minute) in minutes.enumerated() {
                let at = 24 + shot
                assets[at].creationDate = start + minute * 60
                assets[at].coordinate = Coordinate(latitude: 52.63, longitude: 1.3 + Double(shot) / 4_000)
                assets[at].timeZoneIdentifier = "Europe/London"
                assets[at].hasCameraMetadata = true
                signals[ids[shot]]?.aestheticScore = 0.9
                signals[ids[shot]]?.featureVector = (0..<16).map { $0 == shot ? 1 : 0 }
            }
        }

        var known: [String: AssetRecord] {
            Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        }

        func feed(after queue: [PostSpec] = [], isFinished: Bool = true) -> [PostSpec] {
            var input = InventedRoll.input(assets: assets, signals: signals)
            input.deviceTimeZone = TimeZone(identifier: "Europe/London")!
            input.feedState.queue = queue
            input.feedState.rulesEpoch = queue.isEmpty ? nil : PipelineRules.epoch
            input.retainedQueueIsLocked = !queue.isEmpty
            input.retainedQueueIsFinished = !queue.isEmpty && isFinished
            return ReplayPipeline.run(input).state.queue
        }

        /// The post that holds pictures of both sides of midnight.
        func post(in feed: [PostSpec]) -> PostSpec? {
            feed.filter { !Set(ids).isDisjoint(with: $0.orderedAssetIDs) }
                .max { $0.orderedAssetIDs.count < $1.orderedAssetIDs.count }
        }
    }

    @Test func aPartyHasTheDateOfItsEvening() throws {
        func said(_ start: String) throws -> PostSpec {
            let night = Night(start)
            let post = try #require(night.post(in: night.feed()))
            try #require(Set(post.orderedAssetIDs) == Set(night.ids))
            return post
        }
        // From ten past eleven to twenty-five past midnight.
        let eve = try said("2023-12-31T21:00:00Z")
        #expect(eve.headline == "New Year's Eve 2023")
        #expect(eve.caption(for: Locale(identifier: "en_GB")).date == "New Year\u{2019}s Eve 2023")
        let party = try said("2024-03-09T21:00:00Z")
        #expect(party.headline == "March 9, 2024")
        #expect(party.caption(for: Locale(identifier: "en_GB")).date == "9 March 2024")
        // The last evening of a month is no two months, and Christmas Eve is Christmas.
        #expect(try said("2024-02-29T21:00:00Z").headline == "February 29, 2024")
    }

    /// A post of pictures taken so many minutes after `start`, asked whether it is one night.
    private func asked(
        _ start: String, _ minutes: [Double], zone: String? = "Europe/London", arrived: Set<String> = [],
        shown: [Int: String] = [:], keepsChristmas: Bool = false, clocks: [Int] = [],
        _ change: (inout [AssetRecord]) -> Void = { _ in }
    ) -> PostSpec {
        let start = ISO8601DateFormatter().date(from: start)!
        var pictures = minutes.enumerated().map { shot, minute in
            var picture = AssetRecord(
                stableID: "p\(shot)", creationDate: start + minute * 60, timeZoneIdentifier: zone
            )
            picture.hasCameraMetadata = true
            return picture
        }
        change(&pictures)
        pictures.sort { $0.creationDate < $1.creationDate }
        let signals = Dictionary(uniqueKeysWithValues: pictures.enumerated().map { shot, picture in
            (picture.stableID, VisionSignals(
                assetID: picture.stableID, aestheticScore: 0.5,
                sceneLabels: shown[shot].map { [SceneLabel($0, confidence: 0.9)] } ?? []
            ))
        })
        var inputs = CaptionInputs(
            startDate: pictures[0].creationDate, endDate: pictures[pictures.count - 1].creationDate,
            season: .winter, startTimeZoneIdentifier: pictures[0].timeZoneIdentifier,
            endTimeZoneIdentifier: pictures[pictures.count - 1].timeZoneIdentifier,
            deviceTimeZoneIdentifier: "Europe/London", assetCount: pictures.count,
            dayWitness: DayWitness(
                keepsChristmas: keepsChristmas, shown: [], clocks: clocks,
                zones: pictures.reduce(into: [:]) { $0[$1.stableID] = $1.timeZoneIdentifier }
            )
        )
        CaptionOccasionFacts.renewWitness(&inputs, from: pictures, signals: signals)
        CaptionOccasionFacts.restate(&inputs)
        return PostSpec(
            id: "post", archetype: .montage, orderedAssetIDs: pictures.map(\.stableID), cropRects: [:],
            headline: "", subhead: "", trackID: "", seed: 1,
            provenance: PostProvenance(lens: .outing, clusterID: "", candidateID: ""),
            cohesionScore: 1, captionInputs: inputs
        ).saying(inputs).knowingItsNight(of: pictures, arrived: arrived, signals: signals)
    }

    private let both = "December 31 to January 1, 2024"

    @Test func whatIsNoSingleNightKeepsBothDays() {
        // Ten to midnight, and eight the next morning.
        #expect(asked("2023-12-31T23:50:00Z", [0, 490]).headline == both)
        // Somebody slept, or it is morning.
        #expect(asked("2023-12-31T23:50:00Z", [0, 240]).headline == both)
        #expect(asked("2023-12-31T21:00:00Z", [0, 170, 340, 485]).headline == both)
        #expect(asked("2023-12-31T16:10:00Z", [0, 170, 340, 480]).headline == "New Year's Eve 2023")
    }

    /// A wedding from one in the afternoon until one at night is of one day, however long nobody
    /// took a picture before it was dark.
    @Test func aDayThatGoesOnIsToldWithItsDate() {
        let hours: [Double] = [0, 40, 300, 520, 640, 710]
        #expect(asked("2023-06-10T13:00:00Z", hours).headline == "June 10, 2023")
        #expect(asked("2023-12-31T13:00:00Z", hours).headline == "New Year's Eve 2023")
        // Before breakfast it is the night before that goes on.
        #expect(asked("2023-06-10T01:00:00Z", [0, 1_300, 1_400]).headline == "June 10 to 11, 2023")
    }

    @Test func aTimeOfSavingMakesNoNight() {
        let night: [Double] = [0, 90, 200]
        func said(_ change: @escaping (inout AssetRecord) -> Void) -> String {
            asked("2023-12-31T21:30:00Z", night) { change(&$0[1]) }.headline
        }
        #expect(said { $0.hasCameraMetadata = false } == both)
        #expect(said { $0.sourceHints = [.shared] } == both)
        #expect(said { $0.sourceHints = [.savedFromWeb] } == both)
        #expect(said { $0.mediaType = .video; $0.hasCameraMetadata = nil } == both)
        #expect(asked("2023-12-31T21:30:00Z", night, arrived: ["p1"]).headline == both)
        // A file that nobody has opened says nothing against its picture.
        #expect(said { $0.hasCameraMetadata = nil } == "New Year's Eve 2023")
        #expect(said {
            $0.mediaType = .video
            $0.hasCameraMetadata = nil
            $0.coordinate = Coordinate(latitude: 52.63, longitude: 1.3)
        } == "New Year's Eve 2023")
    }

    @Test func aFlightOrAnUnknownClockMakesNoNight() {
        #expect(asked("2023-12-31T21:30:00Z", [0, 90, 200]) { $0[2].timeZoneIdentifier = "Europe/Paris" }
            .headline == both)
        #expect(asked("2023-12-31T21:30:00Z", [0, 90, 200]) { $0[1].timeZoneIdentifier = "Europe/Paris" }
            .headline == both)
        // Nobody knows the clock: it has to be one night on all that the library has.
        #expect(asked("2023-12-31T21:30:00Z", [0, 90, 200], zone: nil, clocks: [0, 32_400]).headline == both)
        #expect(asked("2023-12-31T21:30:00Z", [0, 90, 200], zone: nil, clocks: [0, 0]).headline
            == "New Year's Eve 2023")
        // It is one with a clock an hour further east, where midnight comes sooner.
        #expect(asked("2023-12-31T21:00:00Z", [0, 90, 170, 230], zone: nil, clocks: [0, 3_600]).headline
            == "New Year's Eve 2023")
        // Where that clock says it began after midnight, nobody knows whose evening it was.
        #expect(asked("2023-12-31T23:30:00Z", [0, 20, 60], zone: nil, clocks: [0, 3_600]).headline == both)
    }

    /// In June the sun over Trondheim is up again at half past three.
    @Test func theSunOfTheNextDayMakesTwoDays() {
        func said(_ last: Double) -> String {
            asked("2024-06-20T20:30:00Z", [0, 170, last], zone: "Europe/Oslo") {
                $0[0].coordinate = Coordinate(latitude: 63.43, longitude: 10.4)
            }.headline
        }
        #expect(said(200) == "June 20, 2024")
        #expect(said(340) == "June 20 to 21, 2024")
    }

    @Test func aFeastIsTheOneOfTheEvening() {
        let night: [Double] = [0, 90, 200]
        // The costume is seen only after midnight.
        #expect(asked("2023-10-31T21:30:00Z", night, shown: [2: "costume"]).headline == "Halloween 2023")
        #expect(asked("2023-10-31T21:30:00Z", night).headline == "October 31, 2023")
        #expect(asked("2023-12-24T21:30:00Z", night, keepsChristmas: true).headline == "Christmas 2023")
        #expect(asked("2023-12-25T21:30:00Z", night, shown: [2: "christmas_tree"]).headline == "Christmas 2023")
        #expect(asked("2023-12-24T21:30:00Z", night).headline == "December 24, 2023")
        #expect(asked("2024-01-01T21:30:00Z", night).headline == "New Year's Day 2024")
        // The feast of the next day has not begun.
        #expect(asked("2024-02-13T21:30:00Z", night, shown: [2: "bouquet"]).headline == "February 13, 2024")
        #expect(asked("2023-12-30T21:30:00Z", night).headline == "December 30, 2023")
        // Whatever was taken after midnight alone has the date it has.
        #expect(asked("2024-01-01T00:20:00Z", [0]).headline == "New Year's Day 2024")
    }

    /// A feed on a phone from before the app knew this: every post, picture and place in it
    /// stays, and one post gets better words.
    @Test func aFinishedFeedGetsTheBetterWords() throws {
        let night = Night("2023-12-31T21:00:00Z")
        let now = night.feed()
        func answering(_ answer: Bool?) -> [PostSpec] {
            now.map { post in
                guard var inputs = post.captionInputs else { return post }
                inputs.dayWitness?.isOneNight = answer
                return post.saying(inputs)
            }
        }
        let old = answering(nil)
        #expect(try #require(night.post(in: old)).headline == both)
        let after = night.feed(after: old)
        #expect(after.map(\.id) == old.map(\.id))
        #expect(after.map(\.orderedAssetIDs) == old.map(\.orderedAssetIDs))
        #expect(try #require(night.post(in: after)).headline == "New Year's Eve 2023")
        #expect(zip(old, after).count { $0.headline != $1.headline } == 1)
        // What was answered once is what somebody has read.
        #expect(try #require(night.post(in: night.feed(after: answering(false)))).headline == both)
    }

    @Test func aNightKeepsItsNameWhenPicturesGo() throws {
        let night = Night("2023-10-31T21:00:00Z")
        var shown = night
        shown.signals["roll-4-4"]?.sceneLabels.append(SceneLabel("costume", confidence: 0.9))
        let post = try #require(shown.post(in: shown.feed()))
        try #require(post.orderedAssetIDs.count == 6)
        #expect(post.headline == "Halloween 2023")
        func without(_ shots: [Int]) throws -> String? {
            let read = try JSONDecoder().decode(PostSpec.self, from: JSONEncoder().encode(post))
            return read.removing(
                Set(shots.map { "roll-4-\($0)" }), assets: shown.known, deviceTimeZone: .gmt,
                configuration: .default
            )?.headline
        }
        #expect(try without([4]) == "Halloween 2023")
        #expect(try without([0, 1]) == "Halloween 2023")
        #expect(try without([4, 5]) == "Halloween 2023")
    }
}
