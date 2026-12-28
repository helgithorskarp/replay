import Foundation
import Testing
@testable import ReplayCore

/// v4 atom tests: capture events must cut where occasions actually change —
/// place jumps, real pauses, visual discontinuity — and never inside a burst.
/// The lens tests pin the structural guarantee that motivated the redesign:
/// a cluster is a union of whole events, so unrelated media cannot share a
/// post no matter what the calendar says.
@Suite
struct EventSegmenterTests {
    @Test
    func placeJumpInsideOneSessionSplitsIntoTwoEvents() {
        let zone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        let park = Coordinate(latitude: 64.14, longitude: -21.94)
        let restaurant = Coordinate(latitude: 64.25, longitude: -21.80)
        var assets: [AssetRecord] = []
        for index in 0..<6 {
            assets.append(evsAsset("park-\(index)", evsDate(2025, 6, 7, 10, index * 5), park))
        }
        for index in 0..<5 {
            assets.append(
                evsAsset("meal-\(index)", evsDate(2025, 6, 7, 12, 30 + index * 5), restaurant)
            )
        }
        let sessions = SessionClusterer.cluster(assets, deviceTimeZone: zone)
        #expect(sessions.count == 1)

        let events = EventSegmenter.segment(
            assets: assets,
            sessions: sessions,
            signals: [:],
            configuration: .default,
            deviceTimeZone: zone
        )
        #expect(events.count == 2)
        #expect(events[0].assetIDs == (0..<6).map { "park-\($0)" })
        #expect(events[1].assetIDs == (0..<5).map { "meal-\($0)" })
        #expect(events[0].localDayKey == "2025-06-07")
    }

    @Test
    func visualDiscontinuityNeedsARealPauseSoBurstsStayWhole() {
        let zone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        // Five frames of one scene, a 15-minute pause, five of another.
        for index in 0..<5 {
            let asset = evsAsset("a-\(index)", evsDate(2025, 3, 2, 14, index), nil)
            assets.append(asset)
            signals[asset.stableID] = evsSignal(asset.stableID, vector: [1, 0])
        }
        for index in 0..<5 {
            let asset = evsAsset("b-\(index)", evsDate(2025, 3, 2, 15, 20 + index), nil)
            assets.append(asset)
            signals[asset.stableID] = evsSignal(asset.stableID, vector: [0, 1])
        }
        // A rapid burst that alternates subjects: seconds apart, never split.
        var burst: [AssetRecord] = []
        for index in 0..<6 {
            let asset = evsAsset(
                "burst-\(index)",
                evsDate(2025, 3, 3, 12, 0, index * 5),
                nil
            )
            burst.append(asset)
            assets.append(asset)
            signals[asset.stableID] = evsSignal(
                asset.stableID,
                vector: index.isMultiple(of: 2) ? [1, 0] : [0, 1]
            )
        }
        let sessions = SessionClusterer.cluster(assets, deviceTimeZone: zone)
        let events = EventSegmenter.segment(
            assets: assets,
            sessions: sessions,
            signals: signals,
            configuration: .default,
            deviceTimeZone: zone
        )
        let dayOne = events.filter { $0.localDayKey == "2025-03-02" }
        let dayTwo = events.filter { $0.localDayKey == "2025-03-03" }
        #expect(dayOne.count == 2)
        #expect(dayTwo.count == 1)
        #expect(dayTwo.first?.assetIDs == burst.map(\.stableID))
    }

    @Test
    func adaptiveGapFollowsTheUsersShootingRhythm() {
        let zone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt

        // Dense shooter: 20-second rhythm, so a 25-minute pause ends an event.
        var dense: [AssetRecord] = []
        for index in 0..<30 {
            dense.append(
                evsAsset("d-\(index)", evsDate(2025, 5, 1, 10, 0, index * 20), nil)
            )
        }
        for index in 0..<10 {
            dense.append(
                evsAsset("d2-\(index)", evsDate(2025, 5, 1, 10, 35, index * 20), nil)
            )
        }
        let denseSessions = SessionClusterer.cluster(dense, deviceTimeZone: zone)
        let denseEvents = EventSegmenter.segment(
            assets: dense,
            sessions: denseSessions,
            signals: [:],
            configuration: .default,
            deviceTimeZone: zone
        )
        #expect(denseEvents.count == 2)

        // Sparse shooter: ten-minute rhythm, so the same 25-minute pause is
        // just how this person shoots — one event.
        var sparse: [AssetRecord] = []
        for index in 0..<26 {
            sparse.append(
                evsAsset("s-\(index)", evsDate(2025, 5, 2, 10, index * 10), nil)
            )
        }
        sparse.append(evsAsset("s-tail", evsDate(2025, 5, 2, 14, 35), nil))
        let sparseSessions = SessionClusterer.cluster(sparse, deviceTimeZone: zone)
        let sparseEvents = EventSegmenter.segment(
            assets: sparse,
            sessions: sparseSessions,
            signals: [:],
            configuration: .default,
            deviceTimeZone: zone
        )
        #expect(sparseEvents.count == 1)
    }

    @Test
    func segmentationIsDeterministic() {
        let zone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        let place = Coordinate(latitude: 64.14, longitude: -21.94)
        let assets = (0..<12).map {
            evsAsset("x-\($0)", evsDate(2025, 4, 4, 9 + $0 / 4, ($0 % 4) * 7), place)
        }
        let sessions = SessionClusterer.cluster(assets, deviceTimeZone: zone)
        let first = EventSegmenter.segment(
            assets: assets, sessions: sessions, signals: [:],
            configuration: .default, deviceTimeZone: zone
        )
        let second = EventSegmenter.segment(
            assets: assets.shuffled(), sessions: sessions, signals: [:],
            configuration: .default, deviceTimeZone: zone
        )
        #expect(first == second)
    }
}

@Suite
struct EventLensTests {
    @Test
    func tripAggregatesWholeAwayEventsAsChapters() {
        let zone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        let home = Coordinate(latitude: 64.1466, longitude: -21.9426)
        let away = Coordinate(latitude: 38.7223, longitude: -9.1393)
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for day in 0..<25 {
            let asset = evsAsset(
                "home-\(day)",
                evsDate(2025, 1 + day / 28, day % 28 + 1, 18),
                home
            )
            assets.append(asset)
            signals[asset.stableID] = evsSignal(asset.stableID)
        }
        var awayIDs: [String] = []
        for day in 0..<3 {
            for index in 0..<4 {
                let asset = evsAsset(
                    "away-\(day)-\(index)",
                    evsDate(2025, 6, 10 + day, 11, index * 9),
                    away
                )
                assets.append(asset)
                awayIDs.append(asset.stableID)
                signals[asset.stableID] = evsSignal(
                    asset.stableID,
                    faces: 1,
                    labels: ["beach", "travel"]
                )
            }
        }
        let sessions = SessionClusterer.cluster(assets, deviceTimeZone: zone)
        let events = EventSegmenter.segment(
            assets: assets, sessions: sessions, signals: signals,
            configuration: .default, deviceTimeZone: zone
        )
        let context = LensContext(
            assets: assets,
            sessions: sessions,
            events: events,
            signals: signals,
            referenceDate: evsDate(2026, 1, 1, 0),
            deviceTimeZone: zone
        )
        let trips = EventTripLens().discover(in: context)
        #expect(trips.count == 1)
        guard let trip = trips.first else { return }
        #expect(Set(trip.assetIDs) == Set(awayIDs))
        #expect(trip.eventIDs?.count == 3)
    }

    @Test
    func anniversaryTakesOnlyTheBestWholeEventPerYear() {
        let zone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        let home = Coordinate(latitude: 64.1466, longitude: -21.9426)
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]

        // July 5 of one year: a family moment.
        var familyIDs: [String] = []
        for index in 0..<4 {
            let asset = evsAsset("family-\(index)", evsDate(2024, 7, 5, 12, index * 6), home)
            assets.append(asset)
            familyIDs.append(asset.stableID)
            signals[asset.stableID] = evsSignal(
                asset.stableID, score: 0.72, faces: 2, labels: ["people", "garden"]
            )
        }
        // Hours later: a utility errand, coherent but unworthy.
        for index in 0..<3 {
            let asset = evsAsset("errand-\(index)", evsDate(2024, 7, 5, 19, index * 5), home)
            assets.append(asset)
            signals[asset.stableID] = evsSignal(
                asset.stableID, score: 0.30, labels: ["packaging", "box"]
            )
        }
        // 2025, July 5: another good moment.
        var laterIDs: [String] = []
        for index in 0..<4 {
            let asset = evsAsset("later-\(index)", evsDate(2025, 7, 5, 13, index * 6), home)
            assets.append(asset)
            laterIDs.append(asset.stableID)
            signals[asset.stableID] = evsSignal(
                asset.stableID, score: 0.70, faces: 1, labels: ["people", "beach"]
            )
        }
        let sessions = SessionClusterer.cluster(assets, deviceTimeZone: zone)
        let events = EventSegmenter.segment(
            assets: assets, sessions: sessions, signals: signals,
            configuration: .default, deviceTimeZone: zone
        )
        let context = LensContext(
            assets: assets,
            sessions: sessions,
            events: events,
            signals: signals,
            referenceDate: evsDate(2026, 2, 1, 0),
            deviceTimeZone: zone
        )
        let clusters = EventAnniversaryLens().discover(in: context)
        guard let dayCluster = clusters.first(where: { $0.id == "anniversary:day:07-05" }) else {
            Issue.record("expected a July 5 anniversary cluster")
            return
        }
        #expect(Set(dayCluster.assetIDs) == Set(familyIDs + laterIDs))
        #expect(!dayCluster.assetIDs.contains { $0.hasPrefix("errand") })
    }

    @Test
    func seasonRecapSelectsWorthiestWholeEventsAndSkipsUtilityOnes() {
        let zone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        let home = Coordinate(latitude: 64.1466, longitude: -21.9426)
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]

        for day in 0..<4 {
            for index in 0..<4 {
                let asset = evsAsset(
                    "june-\(day)-\(index)",
                    evsDate(2025, 6, 3 + day * 5, 15, index * 8),
                    home
                )
                assets.append(asset)
                signals[asset.stableID] = evsSignal(
                    asset.stableID, score: 0.68, faces: 1, labels: ["garden", "people"]
                )
            }
        }
        // The wiring photos: perfectly coherent, zero worthiness.
        for index in 0..<4 {
            let asset = evsAsset("wiring-\(index)", evsDate(2025, 7, 2, 11, index * 4), home)
            assets.append(asset)
            signals[asset.stableID] = evsSignal(
                asset.stableID, score: 0.28, labels: ["cable", "tool"]
            )
        }
        let sessions = SessionClusterer.cluster(assets, deviceTimeZone: zone)
        let events = EventSegmenter.segment(
            assets: assets, sessions: sessions, signals: signals,
            configuration: .default, deviceTimeZone: zone
        )
        var configuration = TuningConfiguration.default
        configuration.seasonMaximumEvents = 4
        let context = LensContext(
            assets: assets,
            sessions: sessions,
            events: events,
            signals: signals,
            referenceDate: evsDate(2026, 1, 1, 0),
            deviceTimeZone: zone,
            configuration: configuration
        )
        let seasons = EventSeasonLens().discover(in: context)
        let summer = seasons.first { $0.id.contains("summer") }
        #expect(summer != nil)
        #expect(summer?.assetIDs.contains { $0.hasPrefix("wiring") } == false)
    }

    /// What an hour of pictures without a found face is worth, each given by its labels.
    private func worth(_ pictures: [[(String, Double)]], faces: Int = 0) -> Double {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for (index, labels) in pictures.enumerated() {
            let asset = evsAsset("p\(index)", evsDate(2025, 5, 4, 12, index * 5), nil)
            assets.append(asset)
            signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.76,
                faceRects: (0..<faces).map { _ in
                    NormalizedRect(x: 0.35, y: 0.3, width: 0.2, height: 0.2)
                },
                sceneLabels: labels.map { SceneLabel($0.0, confidence: $0.1) },
                featureVector: [0.2, 0.3]
            )
        }
        return EventWorthiness.score(assets, signals: signals)
    }

    private let told = TuningConfiguration.default.minimumPostWorthiness
    private let doorway = [("structure", 0.83), ("conveyance", 0.83), ("portal", 0.83)]
    private let plate = [("food", 0.8), ("baked_goods", 0.8), ("plate", 0.2)]

    /// A family at home on a feast day, covered or turned away: a hug at the door,
    /// somebody in the kitchen, a veil, the sweets.
    @Test
    func aDayAtHomeIsNoClutterBecauseNobodyShowsAFace() {
        let kitchen = [("people", 0.76), ("structure", 0.67), ("wood_processed", 0.51)]
        let veil = [("clothing", 0.45), ("headgear", 0.4)]
        #expect(worth([doorway, doorway, kitchen, veil, plate, plate]) >= told)
        #expect(worth([doorway, doorway, doorway, veil, plate, plate]) < told, "nobody there")
        let faint = [("people", 0.42), ("structure", 0.67), ("wood_processed", 0.51)]
        #expect(worth([doorway, doorway, faint, veil, plate, plate]) < told, "hardly anybody")
        // A baby on a blanket, somebody on the stairs, somebody at the table.
        for things in [
            [("material", 0.8), ("textile", 0.8)], doorway, plate,
            [("interior_room", 0.6), ("cabinet", 0.5)], [("cord", 0.4)],
        ] {
            #expect(worth([things + [("people", 0.7)]]) >= told)
            #expect(worth([things]) < told)
        }
    }

    /// Vision sees people on a page, in front of a projected slide and on a television.
    @Test
    func peopleOnAPageOrATelevisionAreNoCompany() {
        for (people, thing) in [
            (0.7, [("document", 0.6), ("printed_page", 0.6)]),
            (0.9, [("structure", 0.95), ("document", 0.8), ("screenshot", 0.8)]),
            (0.7, [("structure", 0.8), ("whiteboard", 0.6)]),
            (0.7, [("recreation", 0.9), ("soccer", 0.9), ("grass", 0.9)]),
            (0.7, [("television", 0.9)]),
        ] {
            let signal = VisionSignals(
                assetID: "x", aestheticScore: 0.76, faceRects: [],
                sceneLabels: (thing + [("people", people)]).map {
                    SceneLabel($0.0, confidence: $0.1)
                },
                featureVector: [0.2, 0.3]
            )
            #expect(!EventWorthiness.showsSomebody(signal))
            if people < 0.85 { #expect(worth([thing + [("people", people)]]) < told) }
        }
    }

    /// A day that was no clutter is worth what it was, so its place in a feed stays.
    @Test
    func aDayThatWasNoClutterIsWorthWhatItWas() {
        let garden = [("garden", 0.8), ("plant", 0.7)]
        #expect(worth([garden + [("people", 0.7)]]) == worth([garden]))
        #expect(
            worth([plate + [("people", 0.7)]], faces: 1) == worth([plate], faces: 1)
        )
    }
}

private func evsDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int,
    _ minute: Int = 0,
    _ second: Int = 0
) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(
            year: year, month: month, day: day,
            hour: hour, minute: minute, second: second
        )
    )!
}

private func evsAsset(
    _ id: String,
    _ date: Date,
    _ coordinate: Coordinate?,
    media: MediaType = .photo
) -> AssetRecord {
    AssetRecord(
        stableID: id,
        creationDate: date,
        coordinate: coordinate,
        timeZoneIdentifier: "Atlantic/Reykjavik",
        mediaType: media,
        duration: media == .video ? 12 : 0
    )
}

private func evsSignal(
    _ id: String,
    score: Double = 0.6,
    faces: Int = 0,
    labels: [String] = ["city"],
    vector: [Double] = [0.2, 0.3]
) -> VisionSignals {
    VisionSignals(
        assetID: id,
        aestheticScore: score,
        faceRects: Array(
            repeating: NormalizedRect(x: 0.35, y: 0.3, width: 0.2, height: 0.2),
            count: faces
        ),
        sceneLabels: labels.map { SceneLabel($0, confidence: 0.8) },
        featureVector: vector
    )
}
