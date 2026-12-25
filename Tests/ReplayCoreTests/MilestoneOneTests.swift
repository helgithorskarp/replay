import Foundation
import Testing
@testable import ReplayCore

@Test
func metadataPrefilterRecordsEveryDecisionAndHonorsExclusionPrecedence() {
    let base = testDate(2024, 1, 1, 12)
    let assets = [
        testAsset(
            "hidden",
            at: base,
            isScreenshot: true
        ),
        testAsset("date-range", at: base.addingTimeInterval(100)),
        testAsset(
            "screenshot",
            at: base.addingTimeInterval(200),
            isScreenshot: true
        ),
        testAsset(
            "small",
            at: base.addingTimeInterval(300),
            pixelWidth: 320,
            pixelHeight: 240
        ),
        testAsset(
            "corrupt-video",
            at: base.addingTimeInterval(400),
            mediaType: .video,
            duration: 0
        ),
        testAsset("available", at: base.addingTimeInterval(500))
    ]
    let exclusions = MetadataExclusions(
        hiddenAssetIDs: ["hidden"],
        // Reversed bounds are accepted defensively.
        dateRanges: [
            DateRange(
                start: base.addingTimeInterval(150),
                end: base.addingTimeInterval(50)
            )
        ]
    )

    let result = MetadataPrefilter.run(
        assets: assets.reversed(),
        exclusions: exclusions
    )

    #expect(result.includedAssets.map(\.stableID) == ["available"])
    #expect(result.decisions.count == assets.count)
    #expect(
        result.decision(for: "hidden")?.disposition
            == .excluded(rule: "hidden-asset")
    )
    #expect(
        result.decision(for: "date-range")?.disposition
            == .excluded(rule: "excluded-date-range")
    )
    #expect(
        result.decision(for: "screenshot")?.disposition
            == .junk(reason: .screenshot)
    )
    #expect(
        result.decision(for: "small")?.disposition
            == .junk(reason: .tooSmall)
    )
    #expect(
        result.decision(for: "corrupt-video")?.disposition
            == .junk(reason: .corruptVideo)
    )
    #expect(result.decision(for: "available")?.disposition == .available)

    let forward = MetadataPrefilter.run(
        assets: assets,
        exclusions: exclusions
    )
    #expect(result == forward)
}

@Test
func sessionClusteringIsIndependentOfInputOrderAcrossSeededShuffles() {
    let library = SyntheticLibraryGenerator.generate(
        .tiny80AssetLibrary,
        seed: 123
    )
    let utc = TimeZone(secondsFromGMT: 0) ?? .gmt
    let expected = sessionMembership(
        SessionClusterer.cluster(library.assets, deviceTimeZone: utc)
    )

    for seed in 0..<32 {
        var random = TestRandom(seed: UInt64(seed))
        let shuffled = library.assets.shuffled(using: &random)
        let actual = sessionMembership(
            SessionClusterer.cluster(shuffled, deviceTimeZone: utc)
        )
        #expect(actual == expected)
    }
}

@Test
func sessionPartitionsCoarsenMonotonicallyAsGapsIncrease() {
    let utc = TimeZone(secondsFromGMT: 0) ?? .gmt
    let base = testDate(2024, 2, 1, 8)
    var assets: [AssetRecord] = []
    for index in 0..<24 {
        let coordinate: Coordinate?
        if index.isMultiple(of: 5) {
            coordinate = nil
        } else {
            coordinate = Coordinate(
                latitude: 40,
                longitude: Double(index / 4)
            )
        }
        assets.append(
            testAsset(
                "monotone-\(index)",
                at: base.addingTimeInterval(TimeInterval(index * index) * 300),
                coordinate: coordinate,
                timeZoneIdentifier: "UTC"
            )
        )
    }

    let timeThresholds: [TimeInterval] = [0, 600, 1_800, 3_600, 10_800, 86_400]
    var previousTimePartition: [Set<String>]?
    for threshold in timeThresholds {
        let sessions = SessionClusterer.cluster(
            assets,
            timeGap: threshold,
            distanceGapKilometers: .infinity,
            deviceTimeZone: utc
        )
        let partition = sessions.map { Set($0.assetIDs) }
        if let previousTimePartition {
            #expect(isCoarsening(from: previousTimePartition, to: partition))
        }
        previousTimePartition = partition
    }

    let distanceThresholds: [Double] = [0, 10, 40, 120, 500, .infinity]
    var previousDistancePartition: [Set<String>]?
    for threshold in distanceThresholds {
        let sessions = SessionClusterer.cluster(
            assets,
            timeGap: .infinity,
            distanceGapKilometers: threshold,
            deviceTimeZone: utc
        )
        let partition = sessions.map { Set($0.assetIDs) }
        if let previousDistancePartition {
            #expect(isCoarsening(from: previousDistancePartition, to: partition))
        }
        previousDistancePartition = partition
    }
}

@Test
func everyIncludedAssetIsAssignedToExactlyOneSession() {
    let utc = TimeZone(secondsFromGMT: 0) ?? .gmt
    for library in SyntheticLibraryGenerator.allScenarios(
        seed: 7,
        stressAssetCount: 750
    ) {
        let filtered = MetadataPrefilter.run(assets: library.assets)
        let sessions = SessionClusterer.cluster(
            filtered.includedAssets,
            deviceTimeZone: utc
        )
        let assignedIDs = sessions.flatMap(\.assetIDs)
        let expectedIDs = filtered.includedAssets.map(\.stableID)

        #expect(assignedIDs.count == expectedIDs.count)
        #expect(Set(assignedIDs).count == assignedIDs.count)
        #expect(Set(assignedIDs) == Set(expectedIDs))
        #expect(sessions.allSatisfy { !$0.assetIDs.isEmpty })
    }
}

@Test
func noGPSAssetsUseTimeOnly() {
    let library = SyntheticLibraryGenerator.generate(
        .noGPSLibrary,
        seed: 98
    )
    #expect(library.assets.allSatisfy { $0.coordinate == nil })

    let sessions = SessionClusterer.cluster(
        library.assets,
        deviceTimeZone: TimeZone(secondsFromGMT: 0) ?? .gmt
    )
    #expect(sessions.count == 12)
    #expect(sessions.allSatisfy { $0.assetIDs.count == 20 })
    #expect(sessions.allSatisfy { $0.representativeCoordinate == nil })
}

@Test
func GPSlessAssetsSandwichedBetweenDistantPlacesJoinTheNearestSide() {
    let base = testDate(2024, 6, 1, 10)
    let utc = TimeZone(secondsFromGMT: 0) ?? .gmt
    let assets = [
        testAsset(
            "left-anchor",
            at: base,
            coordinate: Coordinate(latitude: 64.1466, longitude: -21.9426),
            timeZoneIdentifier: "UTC"
        ),
        testAsset(
            "near-left",
            at: base.addingTimeInterval(20 * 60),
            timeZoneIdentifier: "UTC"
        ),
        testAsset(
            "near-right",
            at: base.addingTimeInterval(100 * 60),
            timeZoneIdentifier: "UTC"
        ),
        testAsset(
            "right-anchor",
            at: base.addingTimeInterval(120 * 60),
            coordinate: Coordinate(latitude: 40.7128, longitude: -74.0060),
            timeZoneIdentifier: "UTC"
        )
    ]

    let sessions = SessionClusterer.cluster(
        assets.reversed(),
        timeGap: 3 * 3_600,
        distanceGapKilometers: 40,
        deviceTimeZone: utc
    )

    #expect(
        sessions.map(\.assetIDs)
            == [
                ["left-anchor", "near-left"],
                ["near-right", "right-anchor"]
            ]
    )
}

@Test
func captureTimezoneControlsLocalGapAndInvalidIdentifierFallsBack() {
    let utc = TimeZone(secondsFromGMT: 0) ?? .gmt
    let firstDate = testDate(2024, 7, 1, 10)
    let first = testAsset(
        "reykjavik",
        at: firstDate,
        timeZoneIdentifier: "Atlantic/Reykjavik"
    )
    let second = testAsset(
        "helsinki",
        at: firstDate.addingTimeInterval(3_600),
        timeZoneIdentifier: "Europe/Helsinki"
    )

    // Absolute time differs by one hour, while local wall time differs by four.
    let timezoneAware = SessionClusterer.cluster(
        [second, first],
        timeGap: 2 * 3_600,
        distanceGapKilometers: .infinity,
        deviceTimeZone: utc
    )
    #expect(timezoneAware.count == 2)

    let fallbackOnly = SessionClusterer.cluster(
        [
            testAsset("first", at: firstDate, timeZoneIdentifier: "invalid"),
            testAsset(
                "second",
                at: firstDate.addingTimeInterval(3_600),
                timeZoneIdentifier: nil
            )
        ],
        timeGap: 2 * 3_600,
        distanceGapKilometers: .infinity,
        deviceTimeZone: utc
    )
    #expect(fallbackOnly.count == 1)
    #expect(fallbackOnly[0].localTimeZoneIdentifier == utc.identifier)
}

@Test
func geographicAndLocalCalendarHelpersHaveStableKnownResults() {
    let reykjavik = Coordinate(latitude: 64.1466, longitude: -21.9426)
    let newYork = Coordinate(latitude: 40.7128, longitude: -74.0060)
    let distance = ReplayGeography.distanceKilometers(
        from: reykjavik,
        to: newYork
    )
    #expect(distance > 4_150)
    #expect(distance < 4_250)

    let key = ReplayGeography.coarsePlaceKey(
        for: reykjavik,
        gridDegrees: 0.2
    )
    let nearbyKey = ReplayGeography.coarsePlaceKey(
        for: Coordinate(latitude: 64.15, longitude: -21.94),
        gridDegrees: 0.2
    )
    #expect(key == nearbyKey)

    let asset = testAsset(
        "local-hour",
        at: testDate(2024, 1, 10, 14),
        timeZoneIdentifier: "America/New_York"
    )
    #expect(
        ReplayLocalCalendar.components(
            [.hour],
            for: asset,
            fallbackTimeZone: TimeZone(secondsFromGMT: 0) ?? .gmt
        ).hour == 9
    )
}

@Test
func generatorCoversAllNineScenariosWithCompleteGroundTruth() {
    #expect(SyntheticScenario.allCases.count == 9)
    let libraries = SyntheticLibraryGenerator.allScenarios(
        seed: 44,
        stressAssetCount: 512
    )
    #expect(libraries.count == 9)

    for library in libraries {
        let assetIDs = Set(library.assets.map(\.stableID))
        #expect(Set(library.signals.keys) == assetIDs)
        #expect(Set(library.groundTruth.keys) == assetIDs)
        #expect(
            library.groundTruth.allSatisfy {
                $0.key == $0.value.assetID
                    && !($0.value.isJunk && $0.value.isGold)
                    && !$0.value.eventID.isEmpty
            }
        )
    }

    let tiny = libraries.first {
        $0.name == SyntheticScenario.tiny80AssetLibrary.rawValue
    }
    #expect(tiny?.assets.count == 80)

    let noGPS = libraries.first {
        $0.name == SyntheticScenario.noGPSLibrary.rawValue
    }
    #expect(noGPS?.assets.allSatisfy { $0.coordinate == nil } == true)

    let newborn = libraries.first {
        $0.name == SyntheticScenario.newbornBurstYear.rawValue
    }
    #expect(newborn?.assets.count == 3_000)
    #expect(newborn?.assets.allSatisfy { $0.burstID != nil } == true)

    let relocation = libraries.first {
        $0.name == SyntheticScenario.twoTimeZoneRelocationYear.rawValue
    }
    let relocationZones = Set(
        relocation?.assets.compactMap(\.timeZoneIdentifier) ?? []
    )
    #expect(
        relocationZones
            == ["Atlantic/Reykjavik", "America/New_York"]
    )

    let fused = libraries.first {
        $0.name == SyntheticScenario.fusedStoriesEvening.rawValue
    }
    let fusedEvents = Set(
        fused?.groundTruth.values.map(\.eventID) ?? []
    )
    #expect(fusedEvents == ["harbor-concert", "warehouse-afterparty"])
}

@Test
func generatorIsSeedDeterministicAndStressOutputIsScalableToFiftyThousand() {
    let first = SyntheticLibraryGenerator.generate(
        .commuterYear,
        seed: 0xCAFE
    )
    let second = SyntheticLibraryGenerator.generate(
        .commuterYear,
        seed: 0xCAFE
    )
    let different = SyntheticLibraryGenerator.generate(
        .commuterYear,
        seed: 0xBEEF
    )
    #expect(first == second)
    #expect(first != different)

    let smallStress = SyntheticLibraryGenerator.stressLibrary(
        assetCount: 1_024,
        seed: 1
    )
    #expect(smallStress.assets.count == 1_024)

    let fullStress = SyntheticLibraryGenerator.stressLibrary(seed: 1)
    #expect(fullStress.assets.count == 50_000)
    #expect(fullStress.signals.count == 50_000)
    #expect(fullStress.groundTruth.count == 50_000)
}

private func testAsset(
    _ id: String,
    at date: Date,
    coordinate: Coordinate? = nil,
    timeZoneIdentifier: String? = nil,
    mediaType: MediaType = .photo,
    duration: TimeInterval = 0,
    pixelWidth: Int = 3_024,
    pixelHeight: Int = 4_032,
    isScreenshot: Bool = false
) -> AssetRecord {
    AssetRecord(
        stableID: id,
        creationDate: date,
        coordinate: coordinate,
        timeZoneIdentifier: timeZoneIdentifier,
        mediaType: mediaType,
        duration: duration,
        pixelWidth: pixelWidth,
        pixelHeight: pixelHeight,
        isScreenshot: isScreenshot
    )
}

private func testDate(
    _ year: Int,
    _ month: Int,
    _ day: Int,
    _ hour: Int
) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
    return calendar.date(
        from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour
        )
    ) ?? .distantPast
}

private func sessionMembership(_ sessions: [Session]) -> [[String]] {
    sessions.map(\.assetIDs)
}

private func isCoarsening(
    from finer: [Set<String>],
    to coarser: [Set<String>]
) -> Bool {
    finer.allSatisfy { fineGroup in
        coarser.contains { coarseGroup in
            fineGroup.isSubset(of: coarseGroup)
        }
    }
}

private struct TestRandom: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
