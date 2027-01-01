import Foundation
import Testing
@testable import ReplayCore

/// Sub-scene chapters: a long day is told as several posts, on any library. A pause
/// is not the only thing that changes when a day moves on; place, scene and who is in
/// frame change too, and the cut reads all four. No bar is typed: a break has to be
/// real on the library's own scale and an outlier on the pool's own, so a uniform pool
/// never splits.
@Suite(.serialized)
struct SubSceneChapterTests {
    // MARK: - Fixtures

    private static let epoch = Date(timeIntervalSince1970: 1_720_000_000)

    /// A frame. `look` seeds an orthogonal component, so two frames of one scene are near
    /// each other and far from another scene's, as in the 768-dimensional embeddings.
    private func frame(
        _ id: String,
        minute: Double,
        scene: Double,
        jitter: Int,
        faces: Int = 1,
        faceArea: Double = 0.04,
        coordinate: Coordinate? = nil
    ) -> (AssetRecord, VisionSignals) {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Self.epoch.addingTimeInterval(minute * 60)
        )
        asset.pixelWidth = 3024
        asset.pixelHeight = 4032
        asset.hasCameraMetadata = true
        asset.coordinate = coordinate
        var vector = [Double](repeating: 0, count: 32)
        vector[0] = scene
        vector[1] = scene * 0.7
        vector[3 + (jitter % 28)] = 0.8
        let side = faceArea.squareRoot()
        let signal = VisionSignals(
            assetID: id,
            aestheticScore: 0.8,
            faceRects: (0..<faces).map { index in
                NormalizedRect(
                    x: 0.1 + 0.05 * Double(index),
                    y: 0.4,
                    width: side,
                    height: side
                )
            },
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)],
            featureVector: vector
        )
        return (asset, signal)
    }

    private func context(
        _ built: [(AssetRecord, VisionSignals)]
    ) -> PostGenerationContext {
        var signals: [String: VisionSignals] = [:]
        for (_, signal) in built { signals[signal.assetID] = signal }
        return PostGenerationContext(
            assets: built.map(\.0),
            signals: signals,
            configuration: .default
        )
    }

    /// A day with three beats, each with its own scene, ground and cast, separated by
    /// walking pauses; frames inside a beat are 3 minutes apart. Nine frames a beat keeps
    /// three chapters legal under the pacing cap of about one chapter per
    /// `chapterTargetAssets` frames (see `subSceneChapters`).
    private func threeBeatDay(perBeat: Int = 9) -> [(AssetRecord, VisionSignals)] {
        var built: [(AssetRecord, VisionSignals)] = []
        let beats: [(scene: Double, faces: Int, lat: Double)] = [
            (0.2, 0, 51.00),
            (2.4, 3, 51.02),
            (4.8, 1, 51.05),
        ]
        var minute = 0.0
        for (beatIndex, beat) in beats.enumerated() {
            for index in 0..<perBeat {
                built.append(
                    frame(
                        "b\(beatIndex)-\(index)",
                        minute: minute,
                        scene: beat.scene,
                        jitter: beatIndex * perBeat + index,
                        faces: beat.faces,
                        coordinate: Coordinate(
                            latitude: beat.lat, longitude: -2.29
                        )
                    )
                )
                minute += 3
            }
            minute += 40 // the walk to the next beat
        }
        return built
    }

    // MARK: - A trip's days

    /// A trip to Kyoto read by somebody who lives in London, where it is eight
    /// hours earlier. The hours are Kyoto's, counted from midnight of the first day.
    private func kyotoDays(
        _ frames: [(id: String, hour: Double, placed: Bool)]
    ) -> [String: String] {
        let midnight = Date(timeIntervalSince1970: 1_712_070_000)
        let assets = frames.map {
            AssetRecord(
                stableID: $0.id,
                creationDate: midnight.addingTimeInterval($0.hour * 3_600),
                timeZoneIdentifier: $0.placed ? "Asia/Tokyo" : nil
            )
        }
        return PostCandidateGenerator.tripDays(
            assets,
            context: PostGenerationContext(
                assets: assets, signals: [:],
                deviceTimeZone: TimeZone(identifier: "Europe/London")!
            )
        )
    }

    @Test("A picture a friend passed on belongs to the day it was where the trip was")
    func aPassedOnPictureReadsTheTripsClock() {
        let days = kyotoDays([
            ("temple", 15, true), ("dinner", 20, true),
            // Breakfast on the second day: in London it is still the evening before.
            ("breakfast", 24 + 7, false), ("garden", 24 + 10, true),
        ])
        #expect(days["temple"] == "2024-04-03" && days["dinner"] == "2024-04-03")
        #expect(days["breakfast"] == "2024-04-04" && days["garden"] == "2024-04-04")
    }

    @Test("A day only passed-on pictures tell is left as it was")
    func aDayOfPassedOnPicturesStays() {
        // Nobody with a clock was up on what London calls the second day, and supper is
        // no part of the third one.
        let days = kyotoDays([
            ("temple", 15, true), ("friends", 24 + 20, false), ("supper", 48 + 1, false),
            ("airport", 72 + 12, true),
        ])
        #expect(days["friends"] == "2024-04-04" && days["supper"] == "2024-04-04")
        // One with a place never asks a neighbour what day it is.
        #expect(days["airport"] == "2024-04-06")
        // A trip nobody has a clock for is read at home.
        #expect(kyotoDays([("a", 7, false), ("b", 20, false)])
            == ["a": "2024-04-02", "b": "2024-04-03"])
    }

    /// The day of each picture of an evening in Athens and of what came after it. The hours
    /// are counted from the midnight before; `apart` is how far north it was taken.
    private func athensDays(
        _ frames: [(id: String, hour: Double, event: String, apart: Double?)]
    ) -> [String: String] {
        let midnight = Date(timeIntervalSince1970: 1_788_296_400)
        let assets = frames.map { frame in
            AssetRecord(
                stableID: frame.id,
                creationDate: midnight.addingTimeInterval(frame.hour * 3_600),
                coordinate: frame.apart.map {
                    Coordinate(latitude: 37.98 + $0, longitude: 23.73)
                },
                timeZoneIdentifier: "Europe/Athens"
            )
        }
        let events = Dictionary(grouping: assets) { asset in
            frames.first { $0.id == asset.stableID }!.event
        }.map { id, own in
            CaptureEvent(
                id: id, assetIDs: own.map(\.stableID),
                startDate: own.map(\.creationDate).min()!,
                endDate: own.map(\.creationDate).max()!, localDayKey: ""
            )
        }.sorted { $0.id < $1.id }
        return PostCandidateGenerator.tripDays(
            assets,
            context: PostGenerationContext(
                assets: assets, signals: [:],
                deviceTimeZone: TimeZone(secondsFromGMT: 3_600)!, events: events
            )
        )
    }

    @Test("An evening abroad that runs past midnight is told with the evening")
    func anEveningEndsInTheNight() {
        let first = "2026-09-02", second = "2026-09-03"
        // Dinner, a walk that begins at midnight, and the next afternoon.
        let days = athensDays([
            ("dinner", 23, "dinner", 0), ("toast", 23.6, "dinner", 0),
            ("cake", 24.2, "dinner", 0), ("lights", 24.7, "walk", 0.005),
            ("beach", 38, "beach", 0.1), ("swim", 38.5, "beach", 0.1),
            ("ice", 39, "beach", 0.1),
        ])
        #expect(["dinner", "toast", "cake", "lights"].allSatisfy { days[$0] == first })
        #expect(["beach", "swim", "ice"].allSatisfy { days[$0] == second })
        // A picture that does not know its place goes with its own occasion only.
        let unplaced = athensDays([
            ("dinner", 23.7, "dinner", 0), ("sent", 24.1, "other", nil),
            ("cake", 24.2, "dinner", nil),
        ])
        #expect(unplaced["cake"] == first && unplaced["sent"] == second)
    }

    /// Pictures before midnight, after it and on the next afternoon. Three make a post, so
    /// the night stays where it was when an evening or a next day would be left with fewer.
    @Test("The night leaves no day behind that is too small to be told", arguments: [
        (before: 1, after: 1, next: 2, moves: false),
        (before: 1, after: 1, next: 3, moves: false),
        (before: 2, after: 2, next: 1, moves: false),
        (before: 1, after: 3, next: 1, moves: false),
        (before: 2, after: 1, next: 3, moves: true),
        (before: 1, after: 3, next: 0, moves: true),
        (before: 3, after: 1, next: 1, moves: true),
    ])
    func theNightLeavesNoDayTooSmall(before: Int, after: Int, next: Int, moves: Bool) {
        func taken(_ id: String, _ count: Int, _ hour: Double, _ step: Double)
            -> [(id: String, hour: Double, event: String, apart: Double?)] {
            (0..<count).map { ("\(id)\($0)", hour + Double($0) * step, id, 0) }
        }
        let days = athensDays(
            taken("before", before, 23.8, -0.4) + taken("after", after, 24.2, 0.4)
                + taken("next", next, 38, 0.4)
        )
        let evening = moves ? "2026-09-02" : "2026-09-03"
        #expect((0..<after).allSatisfy { days["after\($0)"] == evening }, "\(days)")
        #expect((0..<next).allSatisfy { days["next\($0)"] == "2026-09-03" })
    }

    @Test("A flight, a long pause and a night without sleep still end at midnight")
    func whatIsNoEveningEndsAtMidnight() {
        let second = "2026-09-03"
        let flight = athensDays([("gate", 23.5, "trip", 0), ("landing", 24.4, "trip", 2)])
        #expect(flight["landing"] == second)
        let later = athensDays([("dinner", 22.9, "dinner", 0), ("bar", 24.1, "dinner", 0)])
        #expect(later["bar"] == second)
        let shift = athensDays((0..<16).map { ("\($0)", 22 + Double($0) * 0.75, "work", 0) })
        #expect((0..<16).allSatisfy { (shift["\($0)"] == second) == ($0 > 2) })
    }

    // MARK: - The seam rule

    /// A day with three real beats becomes three chapters.
    @Test
    func aDayWithThreeRealBeatsCutsIntoThree() {
        let built = threeBeatDay()
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 12,
            minimum: 4,
            context: context(built)
        )
        #expect(
            chapters.count == 3,
            "expected three beats, got \(chapters.map(\.count))"
        )
    }

    /// One continuous shoot (same scene, cast and ground, even spacing) never splits,
    /// however many frames it holds.
    @Test
    func aUniformShootNeverSplits() {
        var built: [(AssetRecord, VisionSignals)] = []
        for index in 0..<24 {
            built.append(
                frame(
                    "u-\(index)",
                    minute: Double(index) * 3,
                    scene: 0.2,
                    jitter: index,
                    coordinate: Coordinate(latitude: 51.0, longitude: -2.29)
                )
            )
        }
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 12,
            minimum: 4,
            context: context(built)
        )
        #expect(
            chapters.isEmpty || chapters.count == 1,
            "a uniform shoot was cut into \(chapters.map(\.count))"
        )
    }

    /// A pause alone is not a seam when nothing else changed: a coffee break in the middle
    /// of a shoot stays one chapter.
    @Test
    func aPauseAloneDoesNotCutWhenNothingElseChanged() {
        var built: [(AssetRecord, VisionSignals)] = []
        var minute = 0.0
        for index in 0..<16 {
            built.append(
                frame(
                    "p-\(index)",
                    minute: minute,
                    scene: 0.2,
                    jitter: index,
                    coordinate: Coordinate(latitude: 51.0, longitude: -2.29)
                )
            )
            minute += index == 7 ? 9 : 3
        }
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 12,
            minimum: 4,
            context: context(built)
        )
        #expect(
            chapters.count <= 1,
            "a lone pause cut an unchanged scene: \(chapters.map(\.count))"
        )
    }

    /// A pause long enough to be a break by any standard is a seam on its own. Arrival,
    /// set and encore of a concert can look the same from first frame to last.
    @Test
    func aVeryLongPauseCutsEvenWhenTheSceneNeverChanges() {
        var built: [(AssetRecord, VisionSignals)] = []
        var minute = 0.0
        for index in 0..<16 {
            built.append(
                frame(
                    "c-\(index)",
                    minute: minute,
                    scene: 0.2,
                    jitter: index,
                    coordinate: Coordinate(latitude: 51.0, longitude: -2.29)
                )
            )
            minute += index == 7 ? 240 : 3
        }
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 12,
            minimum: 4,
            context: context(built)
        )
        #expect(
            chapters.count == 2,
            "the concert law broke: \(chapters.map(\.count))"
        )
    }

    /// No chapter is smaller than the floor.
    @Test
    func noChapterLandsBelowTheFloor() {
        let built = threeBeatDay()
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 12,
            minimum: 6,
            context: context(built)
        )
        #expect(
            chapters.allSatisfy { $0.count >= 6 },
            "a chapter landed under the floor: \(chapters.map(\.count))"
        )
    }

    /// Every frame survives the cut, once, in time order.
    @Test
    func chaptersPartitionThePoolExactlyOnce() {
        let built = threeBeatDay()
        let assets = built.map(\.0)
        let chapters = PostCandidateGenerator.subSceneChapters(
            assets, target: 12, minimum: 4, context: context(built)
        )
        let flattened = chapters.flatMap { $0 }.map(\.stableID)
        #expect(Set(flattened) == Set(assets.map(\.stableID)))
        #expect(flattened.count == assets.count, "frames were duplicated")
        for chapter in chapters {
            #expect(chapter == chapter.sorted { $0.creationDate < $1.creationDate })
        }
    }

    /// The rule reads the pool's own distribution, so a 900-frame uniform shoot is still
    /// one thing.
    @Test
    func aVeryLargeUniformPoolStillNeverSplits() {
        var built: [(AssetRecord, VisionSignals)] = []
        for index in 0..<900 {
            built.append(
                frame(
                    "big-\(index)",
                    minute: Double(index) * 2,
                    scene: 0.2,
                    jitter: index,
                    coordinate: Coordinate(latitude: 51.0, longitude: -2.29)
                )
            )
        }
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 12,
            minimum: 4,
            context: context(built)
        )
        #expect(
            chapters.count <= 1,
            "a 900-frame uniform shoot split into \(chapters.count)"
        )
    }

    /// `REPLAY_DISABLE=gen.subSceneChapters` returns the call site to the shutter-pause rule.
    @Test
    func theRuleIsAblatable() {
        #expect(RuleSwitches.isDisabled("gen.subSceneChapters") == false)
    }

    // MARK: - The gates (item 2)

    /// The size gate for chapters comes from the library's own post sizes and never sinks
    /// below what a post needs. A fixed count shuts most clusters out.
    @Test
    func theChapterEntryFloorIsDiscoveredNotTyped() {
        let built = threeBeatDay()
        let floor = PostCandidateGenerator.chapterEntryFloor(
            context: context(built)
        )
        #expect(floor >= 4, "the floor sank below a tellable post: \(floor)")
        #expect(floor <= 12, "the floor is still the old absolute: \(floor)")
    }

    /// "Alive" is judged against a percentile of the library's own face sizes. A fixed
    /// share of the frame reads a stadium, zoo or stage, where people are far away, as scenery.
    @Test
    func aRollOfDistantFacesStillReadsAsAlive() {
        var built: [(AssetRecord, VisionSignals)] = []
        for index in 0..<20 {
            built.append(
                frame(
                    "far-\(index)",
                    minute: Double(index) * 3,
                    scene: 0.2,
                    jitter: index,
                    faces: 1,
                    faceArea: 0.002 // a person across a stadium
                )
            )
        }
        let ctx = context(built)
        #expect(
            PostCandidateGenerator.aliveness(built.map(\.0), context: ctx) > 0.5,
            "a roll shot entirely at distance read as lifeless scenery"
        )
    }

    /// A library with no faces stays scenery: a percentile of an empty distribution must
    /// not promote empty frames to alive.
    @Test
    func aRollWithNoFacesIsStillScenery() {
        var built: [(AssetRecord, VisionSignals)] = []
        for index in 0..<20 {
            built.append(
                frame(
                    "none-\(index)",
                    minute: Double(index) * 3,
                    scene: 0.2,
                    jitter: index,
                    faces: 0
                )
            )
        }
        let ctx = context(built)
        #expect(
            PostCandidateGenerator.aliveness(built.map(\.0), context: ctx) < 0.5,
            "an empty-frame roll was called alive"
        )
    }

    // MARK: - Recap variety (item 3)

    /// `thenAndNow` vetoes cross-year pairs that look too different. In a real embedding
    /// space the closest anniversary pair can sit above any typed bar, so the bar is read
    /// off what the anniversary offers and may only relax.
    @Test
    func aThenAndNowPairIsJudgedAgainstWhatTheAnniversaryCanOffer() {
        let far = PostCandidateGenerator.thenAndNowPairBar(
            distances: [0.78, 0.90, 1.10, 1.15, 1.20, 1.30],
            configured: 0.60
        )
        #expect(
            far >= 0.78,
            "the closest pair this anniversary has was still vetoed: \(far)"
        )
        #expect(
            far < 1.10,
            "the bar relaxed all the way to an unrelated pair: \(far)"
        )
        // It never tightens: near-identical frames must not pull the bar below the configured radius.
        let near = PostCandidateGenerator.thenAndNowPairBar(
            distances: [0.05, 0.06, 0.07, 0.08], configured: 0.60
        )
        #expect(near >= 0.60, "the bar tightened below the configured radius")
    }

    /// A song in one year and a meal in the other can be the closest pair of their date, and
    /// have nothing to do with each other. Only a pair from one place may be less alike than
    /// the bar: there the place is what it is about.
    @Test(arguments: [(0.0, true), (0.01, false)])
    func onlyAPairFromOnePlaceMayBeLessAlike(degreesApart: Double, isTold: Bool) throws {
        let days = try ["2019-03-05T20:00:00Z", "2024-03-05T20:00:00Z"].map {
            try #require(ISO8601DateFormatter().date(from: $0))
        }
        // The closest two of different years are .89 apart.
        let looks: [(year: Int, look: [Double])] = [
            (0, [1, 0, 0]), (0, [0, 1, 0]), (1, [0.6, 0, 0.8]), (1, [0, 0.6, 0.8]),
        ]
        let shots = looks.indices.map { at in
            AssetRecord(
                stableID: "shot-\(at)", creationDate: days[looks[at].year] + Double(at) * 60,
                coordinate: Coordinate(
                    latitude: -30 + Double(looks[at].year) * degreesApart, longitude: -20
                )
            )
        }
        let told = PostCandidateGenerator.generate(
            clusters: [ClusterCandidate(
                id: "anniversary", assetIDs: shots.map(\.stableID), lens: .anniversary,
                confidence: 0.9, features: ClusterFeatures(season: .spring, seasonYear: 2024),
                cohesionScore: 0.9
            )],
            context: PostGenerationContext(
                assets: shots,
                signals: Dictionary(uniqueKeysWithValues: shots.indices.map { at in
                    (shots[at].stableID, VisionSignals(
                        assetID: shots[at].stableID, aestheticScore: 0.8,
                        sceneLabels: [SceneLabel("utensil", confidence: 0.9)],
                        featureVector: looks[at].look
                    ))
                }),
                referenceDate: days[1] + 86_400 * 300, baseSeed: 41
            )
        )
        #expect(told.contains { $0.archetype == .thenAndNow } == isTold)
    }

    /// Recaps that summarise one occasion get a proportional frame floor like montage's,
    /// so an absolute 8 to 12 frames does not shut them out.
    @Test
    func aRecapAsksForAShareOfWhatQualifiedNotAFixedTwelve() {
        let small = PostCandidateGenerator.recapFrameRange(
            archetype: .tripRecap, available: 6, storyFloor: 3
        )
        #expect(
            small.lowerBound <= 6,
            "a trip recap still cannot be told in six frames: \(small)"
        )
        #expect(small.lowerBound >= 4, "a trip recap sank below a recap: \(small)")
        let large = PostCandidateGenerator.recapFrameRange(
            archetype: .tripRecap, available: 40, storyFloor: 3
        )
        #expect(
            large.upperBound >= small.upperBound,
            "a trip recap does not grow with the material: \(large)"
        )
    }

    /// A season is not an occasion and keeps the absolute floor: it claims a quarter of a
    /// year's tellings to show one frame of each, which costs the feed other posts.
    @Test
    func aSeasonRecapKeepsItsAbsoluteFloor() {
        let small = PostCandidateGenerator.recapFrameRange(
            archetype: .seasonRecap, available: 6, storyFloor: 3
        )
        #expect(
            small.lowerBound == 8,
            "a season recap was let through on a share of its material: \(small)"
        )
        let large = PostCandidateGenerator.recapFrameRange(
            archetype: .seasonRecap, available: 40, storyFloor: 3
        )
        #expect(
            large == small,
            "a season recap's range moved with the material: \(large)"
        )
    }

    // MARK: - the undeniable pause

    /// Fourteen frames over 8.6 hours with gaps of 42, 133, 120 and 205 minutes, five
    /// sittings. The seams are found but the pacing ceiling and size floor can discard them
    /// all. Look, cast and place are silent, so the pause is the only evidence.
    private func universalDay() -> [(AssetRecord, VisionSignals)] {
        // Three quick frames, 12 minutes, two more, then the four long pauses.
        let gaps: [Double] = [
            0.2, 0.1, 12, 0.5, 42, 133, 0.1, 0.6, 120, 205, 2, 0.3, 1.2, 21
        ]
        var built: [(AssetRecord, VisionSignals)] = []
        var minute = 0.0
        for index in 0...gaps.count {
            built.append(
                frame("u-\(index)", minute: minute, scene: 0.2, jitter: index)
            )
            if index < gaps.count { minute += gaps[index] }
        }
        return built
    }

    @Test
    func anUndeniablePauseCutsWhateverTheCeilingSays() {
        let built = universalDay()
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 6,
            minimum: 5,
            context: context(built)
        )
        guard !RuleSwitches.isDisabled("gen.subSceneChapters") else { return }
        /// The longest pause inside any one chapter.
        func longestSwallowedGap(_ cut: [[AssetRecord]]) -> Double {
            var worst = 0.0
            for chapter in cut where chapter.count >= 2 {
                for index in 1..<chapter.count {
                    worst = max(
                        worst,
                        chapter[index].creationDate
                            .timeIntervalSince(chapter[index - 1].creationDate)
                    )
                }
            }
            return worst
        }
        // The partition invariant, as every splitter in this file owes it.
        #expect(chapters.flatMap { $0 }.count == built.count)
        /// The shortest pause the cutter chose to cut at.
        func shortestCutGap(_ cut: [[AssetRecord]]) -> Double {
            var best = Double.infinity
            for index in 1..<max(1, cut.count) {
                guard let opens = cut[index].first?.creationDate,
                      let closes = cut[index - 1].last?.creationDate
                else { continue }
                best = min(best, opens.timeIntervalSince(closes))
            }
            return best
        }
        if RuleSwitches.isDisabled("gen.pauseUndeniable") {
            // Without this arm the cutter may spend its budget on a shorter pause than one it
            // leaves inside a chapter.
            #expect(
                shortestCutGap(chapters) < longestSwallowedGap(chapters),
                "the ablated cutter already cut the longest pauses: \(chapters.map(\.count))"
            )
            return
        }
        // Every pause cut at is at least as long as every pause left inside a chapter. The
        // budget may force a beat to be swallowed, but always the shortest break.
        #expect(chapters.count >= 3, "sizes: \(chapters.map(\.count))")
        #expect(
            shortestCutGap(chapters) >= longestSwallowedGap(chapters),
            "the cutter spent on a shorter pause than one it kept: \(chapters.map(\.count))"
        )
        // Never more chapters than the day may tell. With more beats than tellings the weakest
        // seams are dropped, merging adjacent beats.
        #expect(
            chapters.count
                <= max(2, TuningConfiguration.default.occasionDayDisjointTellings)
        )
    }

    /// At an even three minutes no gap is ten times the median, so this arm stays silent.
    @Test
    func anEvenlyPacedDayHasNoUndeniablePause() {
        let built = (0..<14).map {
            frame("even-\($0)", minute: Double($0) * 3, scene: 0.2, jitter: $0)
        }
        #expect(
            PostCandidateGenerator.subSceneChapters(
                built.map(\.0), target: 6, minimum: 5, context: context(built)
            ).isEmpty
        )
    }
}

/// The trip and occasion chapter paths share one rule: one predicate answers the entry
/// question, one expression corroborates seams and one formula prices heroes.
@Suite(.serialized)
struct OneTellingLawTests {
    private static let epoch = Date(timeIntervalSince1970: 1_720_000_000)

    private func frame(_ id: String, minute: Double) -> (AssetRecord, VisionSignals) {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Self.epoch.addingTimeInterval(minute * 60)
        )
        asset.pixelWidth = 4032
        asset.pixelHeight = 3024
        asset.hasCameraMetadata = true
        var vector = [Double](repeating: 0, count: 32)
        vector[0] = 0.5
        vector[1] = 0.35
        let signal = VisionSignals(
            assetID: id,
            aestheticScore: 0.6,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)],
            featureVector: vector
        )
        return (asset, signal)
    }

    /// A library with a known distribution of tellable event sizes, to check the entry
    /// floor against its quartile.
    private func context(eventSizes: [Int]) -> PostGenerationContext {
        var built: [(AssetRecord, VisionSignals)] = []
        var events: [CaptureEvent] = []
        var next = 0
        for (index, size) in eventSizes.enumerated() {
            var ids: [String] = []
            for member in 0..<size {
                let id = "e\(index)-\(member)"
                built.append(frame(id, minute: Double(next)))
                ids.append(id)
                next += 1
            }
            events.append(
                CaptureEvent(
                    id: "event-\(index)",
                    assetIDs: ids,
                    startDate: Self.epoch,
                    endDate: Self.epoch,
                    localDayKey: "2024-07-03"
                )
            )
        }
        var signals: [String: VisionSignals] = [:]
        for (_, signal) in built { signals[signal.assetID] = signal }
        var ctx = PostGenerationContext(
            assets: built.map(\.0),
            signals: signals,
            configuration: .default
        )
        ctx.events = events
        return ctx
    }

    /// Whether a set is big enough to be asked if it is several posts has one answer for
    /// footnotes, trips and occasions.
    @Test
    func theEntryQuestionHasOneAnswerAtEverySite() {
        let ctx = context(eventSizes: [3, 3, 4, 4, 5, 6, 6, 7, 9, 12])
        let floor = PostCandidateGenerator.chapterEntryFloor(context: ctx)
        for site in [
            PostCandidateGenerator.PartEntrySite.footnoteBag,
            .tripDay,
            .occasion
        ] {
            #expect(
                PostCandidateGenerator.mayBeAskedForParts(
                    floor, site: site, context: ctx
                ),
                "site \(site) refused a pool at the discovered floor"
            )
            #expect(
                !PostCandidateGenerator.mayBeAskedForParts(
                    floor - 1, site: site, context: ctx
                ),
                "site \(site) admitted a pool below the discovered floor"
            )
        }
    }

    /// Entry is twice the library's upper quartile. Twice the median-based `chapterFloor`
    /// lets an eight-frame afternoon cut into two near-identical halves.
    @Test
    func theEntryFloorIsTwiceTheRollsUpperQuartileTelling() {
        // p75 of [3,3,4,4,5,6,6,7,9,12] is 6.75 -> 7, so entry is 14.
        let ctx = context(eventSizes: [3, 3, 4, 4, 5, 6, 6, 7, 9, 12])
        #expect(PostCandidateGenerator.chapterEntryFloor(context: ctx) == 14)
        // A roll of quick snatches gets a lower bar from the same code.
        let snatches = context(eventSizes: [3, 3, 3, 3, 3, 3, 3, 3, 4, 4])
        #expect(PostCandidateGenerator.chapterEntryFloor(context: snatches) == 8)
        // Too few tellings to have an opinion: the minimum doubled stands.
        let tiny = context(eventSizes: [3, 4, 5])
        #expect(
            PostCandidateGenerator.chapterEntryFloor(context: tiny)
                == 2 * PostCandidateGenerator.chapterFloor(context: tiny)
        )
    }

    /// Seams propose and the merge corroborates, for both sources. The uncorroborated arm
    /// remains only as a control.
    @Test
    func corroborationIsOneExpressionForBothChapterSources() {
        var built: [(AssetRecord, VisionSignals)] = []
        // Seven frames a minute apart and one long tail: the occasion's p90 pause is the tail,
        // not the proposed boundary, which is a cut where nothing paused.
        for index in 0..<8 {
            built.append(frame("m-\(index)", minute: index == 7 ? 20 : Double(index)))
        }
        var signals: [String: VisionSignals] = [:]
        for (_, signal) in built { signals[signal.assetID] = signal }
        let ctx = PostGenerationContext(
            assets: built.map(\.0),
            signals: signals,
            configuration: .default
        )
        let cuts = [Array(built.prefix(4).map(\.0)), Array(built.suffix(4).map(\.0))]
        // One scene, no pause: corroboration folds the two proposed chapters.
        #expect(
            PostCandidateGenerator.corroboratedChapters(cuts, context: ctx).count == 1
        )
        // The uncorroborated behaviour, kept only as the control.
        #expect(
            PostCandidateGenerator.corroboratedChapters(
                cuts, context: ctx, legacyWithheld: true
            ).count == 2
        )
    }

    /// `maximumHeroFraction` is applied by one formula everywhere; rounding is the only
    /// difference between the two askings.
    @Test
    func theHeroCeilingIsOneFormulaWithOneLicensedDifference() {
        var configuration = TuningConfiguration.default
        configuration.maximumHeroFraction = 0.65
        // 10 stories * 0.65 / 0.35 = 18.57
        #expect(
            RankingPolicy.heroCeiling(
                nonHeroPosts: 10, rounding: .down, configuration: configuration
            ) == 18
        )
        #expect(
            RankingPolicy.heroCeiling(
                nonHeroPosts: 10, rounding: .up, configuration: configuration
            ) == 19
        )
        // A hero-free feed still gets its first hero.
        #expect(
            RankingPolicy.heroCeiling(
                nonHeroPosts: 0, rounding: .down, configuration: configuration
            ) == 1
        )
    }

    /// Every rule switch named here is registered, since a misspelt ablation is silently
    /// a control run.
    @Test
    func everyArmOfTheOneTellingLawIsAblatable() {
        for name in [
            "gen.oneMintingLaw", "gen.tripsCorroborate", "gen.mergeKeepsKinds",
            "rank.formPricedInSelection", "rank.openingPrefersPeople",
            "verdict.trimKeepsTheLastTelling"
        ] {
            #expect(
                RuleSwitches.knownNames.contains(name),
                "\(name) is not in the registry, so ablating it does nothing"
            )
            #expect(RuleSwitches.isDisabled(name) == false)
        }
    }
}
