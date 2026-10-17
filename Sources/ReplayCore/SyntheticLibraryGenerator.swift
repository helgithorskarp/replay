import Foundation

/// The nine deterministic libraries required by Replay's evaluation brief.
public enum SyntheticScenario: String, Codable, CaseIterable, Sendable {
    case commuterYear = "commuter year with two trips and a festival"
    case screenshotHeavyStudentSemester = "screenshot-heavy student semester"
    case noGPSLibrary = "no-GPS library"
    case twoTimeZoneRelocationYear = "two-timezone relocation year"
    case newbornBurstYear = "newborn-burst year"
    case tiny80AssetLibrary = "tiny 80-asset library"
    case stress50KLibrary = "50k-asset stress library"
    case pollutedEventsLibrary = "polluted-events library"
    case fusedStoriesEvening = "fused-stories evening"
}

/// Seeded scenario factory. It performs no I/O and uses a fixed reference date,
/// making generated records byte-for-byte reproducible across process launches.
public enum SyntheticLibraryGenerator {
    /// WHICH LIBRARY EXISTS — never which posts ship.
    ///
    /// It is the same value `AppModel` once used to seed RANKING, and that
    /// coincidence has already cost this project one set of published numbers
    /// (see `DeviceFeedDefaults`). `EvaluationHarness` then handed this seed
    /// straight through to `ReplayPipelineInput.seed`, so the binary the docs
    /// call the 9/9 gate ranked with a value the App retired — one number
    /// answering two unrelated questions, which is how the fork came back
    /// after it was fixed. Ranking's seed is `DeviceFeedDefaults.feedSeed`;
    /// this one only decides which synthetic corpus gets built, and
    /// `RetiredSeedScanTests` keeps it the only declaration of the literal in
    /// the tree.
    public static let defaultSeed: UInt64 = 0x5245_504C_4159
    public static let defaultStressAssetCount = 50_000

    public static func generate(
        _ scenario: SyntheticScenario,
        seed: UInt64 = defaultSeed,
        stressAssetCount: Int = defaultStressAssetCount
    ) -> SyntheticLibrary {
        var builder = Builder(scenario: scenario, seed: seed)

        switch scenario {
        case .commuterYear:
            buildCommuterYear(with: &builder)
        case .screenshotHeavyStudentSemester:
            buildStudentSemester(with: &builder)
        case .noGPSLibrary:
            buildNoGPSLibrary(with: &builder)
        case .twoTimeZoneRelocationYear:
            buildRelocationYear(with: &builder)
        case .newbornBurstYear:
            buildNewbornBurstYear(with: &builder)
        case .tiny80AssetLibrary:
            buildTinyLibrary(with: &builder)
        case .stress50KLibrary:
            buildStressLibrary(
                with: &builder,
                assetCount: max(0, stressAssetCount)
            )
        case .pollutedEventsLibrary:
            buildPollutedEvents(with: &builder)
        case .fusedStoriesEvening:
            buildFusedStoriesEvening(with: &builder)
        }

        return builder.finish()
    }

    /// Generates all scenarios. Tests can lower `stressAssetCount`; production
    /// evals use the 50,000-record default.
    public static func allScenarios(
        seed: UInt64 = defaultSeed,
        stressAssetCount: Int = defaultStressAssetCount
    ) -> [SyntheticLibrary] {
        SyntheticScenario.allCases.map {
            generate(
                $0,
                seed: seed,
                stressAssetCount: stressAssetCount
            )
        }
    }

    public static func stressLibrary(
        assetCount: Int = defaultStressAssetCount,
        seed: UInt64 = defaultSeed
    ) -> SyntheticLibrary {
        generate(
            .stress50KLibrary,
            seed: seed,
            stressAssetCount: assetCount
        )
    }
}

// MARK: - Scenario definitions

private extension SyntheticLibraryGenerator {
    static let reykjavik = Coordinate(latitude: 64.1466, longitude: -21.9426)
    static let lisbon = Coordinate(latitude: 38.7223, longitude: -9.1393)
    static let tokyo = Coordinate(latitude: 35.6762, longitude: 139.6503)
    static let newYork = Coordinate(latitude: 40.7128, longitude: -74.0060)
    static let london = Coordinate(latitude: 51.5072, longitude: -0.1276)

    static func buildCommuterYear(with builder: inout Builder) {
        let start = utcDate(2024, 1, 2, 7)

        // A repeated home-base pattern gives PlaceAffinityLens honest support.
        for day in 0..<260 {
            builder.add(
                eventID: "commute-week-\(day / 5)",
                date: start.addingTimeInterval(TimeInterval(day) * 86_400),
                coordinate: reykjavik,
                timeZoneIdentifier: "Atlantic/Reykjavik",
                expectedLens: .placeAffinity,
                isGold: day.isMultiple(of: 43),
                mediaType: day.isMultiple(of: 23) ? .video : .photo,
                labels: ["city", "train", "street"],
                featureCenter: [0.22, 0.31, 0.40]
            )
        }

        let lisbonStart = start.addingTimeInterval(70 * 86_400 + 10 * 3_600)
        for day in 0..<5 {
            for index in 0..<12 {
                builder.add(
                    eventID: "lisbon-trip",
                    date: lisbonStart.addingTimeInterval(
                        TimeInterval(day) * 86_400 + TimeInterval(index) * 480
                    ),
                    coordinate: lisbon,
                    timeZoneIdentifier: "Europe/Lisbon",
                    expectedLens: .trip,
                    isGold: index.isMultiple(of: 4),
                    mediaType: index.isMultiple(of: 7) ? .video : .photo,
                    labels: ["lisbon", "architecture", "outdoor", "travel"],
                    featureCenter: [0.78, 0.42, 0.30]
                )
            }
        }

        let tokyoStart = start.addingTimeInterval(220 * 86_400 + 9 * 3_600)
        for day in 0..<7 {
            for index in 0..<10 {
                builder.add(
                    eventID: "tokyo-trip",
                    date: tokyoStart.addingTimeInterval(
                        TimeInterval(day) * 86_400 + TimeInterval(index) * 540
                    ),
                    coordinate: tokyo,
                    timeZoneIdentifier: "Asia/Tokyo",
                    expectedLens: .trip,
                    isGold: index.isMultiple(of: 3),
                    mediaType: index.isMultiple(of: 6) ? .video : .photo,
                    labels: ["tokyo", "night", "city", "travel"],
                    featureCenter: [0.62, 0.82, 0.48]
                )
            }
        }

        let festivalStart = start.addingTimeInterval(168 * 86_400 + 19 * 3_600)
        for index in 0..<42 {
            builder.add(
                eventID: "summer-festival",
                date: festivalStart.addingTimeInterval(TimeInterval(index) * 240),
                coordinate: reykjavik,
                timeZoneIdentifier: "Atlantic/Reykjavik",
                expectedLens: .outing,
                isGold: index.isMultiple(of: 5),
                mediaType: index.isMultiple(of: 4) ? .video : .photo,
                labels: ["festival", "concert", "friends", "night"],
                featureCenter: [0.88, 0.70, 0.54]
            )
        }
    }

    static func buildStudentSemester(with builder: inout Builder) {
        let start = utcDate(2024, 8, 26, 9)
        for day in 0..<120 {
            for index in 0..<4 {
                let isScreenshot = index < 3
                builder.add(
                    eventID: isScreenshot
                        ? "coursework-screenshots"
                        : "campus-month-\(day / 30)",
                    date: start.addingTimeInterval(
                        TimeInterval(day) * 86_400 + TimeInterval(index) * 900
                    ),
                    coordinate: isScreenshot ? nil : reykjavik,
                    timeZoneIdentifier: "Atlantic/Reykjavik",
                    expectedLens: isScreenshot ? nil : .placeAffinity,
                    junkKind: isScreenshot ? .screenshot : .none,
                    isGold: !isScreenshot && day.isMultiple(of: 17),
                    labels: isScreenshot
                        ? ["text", "screen", "document"]
                        : ["campus", "friends", "outdoor"],
                    featureCenter: isScreenshot
                        ? [0.96, 0.06, 0.06]
                        : [0.28, 0.58, 0.45]
                )
            }
        }
    }

    static func buildNoGPSLibrary(with builder: inout Builder) {
        let start = utcDate(2023, 2, 4, 11)
        for event in 0..<12 {
            let eventStart = start.addingTimeInterval(
                TimeInterval(event) * 14 * 86_400
            )
            for index in 0..<20 {
                builder.add(
                    eventID: "gpsless-outing-\(event)",
                    date: eventStart.addingTimeInterval(TimeInterval(index) * 300),
                    coordinate: nil,
                    timeZoneIdentifier: nil,
                    expectedLens: .outing,
                    isGold: index == 3 || index == 11,
                    mediaType: index.isMultiple(of: 8) ? .video : .photo,
                    labels: ["friends", "indoor", event.isMultiple(of: 2) ? "food" : "music"],
                    featureCenter: [
                        0.25 + Double(event % 3) * 0.18,
                        0.35 + Double(event % 4) * 0.10,
                        0.52
                    ]
                )
            }
        }
    }

    static func buildRelocationYear(with builder: inout Builder) {
        let start = utcDate(2024, 1, 6, 10)
        for week in 0..<52 {
            let isNewYorkEra = week >= 26
            let place = isNewYorkEra ? newYork : reykjavik
            let timeZone = isNewYorkEra
                ? "America/New_York"
                : "Atlantic/Reykjavik"
            let era = isNewYorkEra ? "new-york-era" : "reykjavik-era"
            for index in 0..<6 {
                builder.add(
                    eventID: "\(era)-week-\(week)",
                    date: start.addingTimeInterval(
                        TimeInterval(week) * 7 * 86_400
                            + TimeInterval(index) * 420
                    ),
                    coordinate: place,
                    timeZoneIdentifier: timeZone,
                    expectedLens: .placeAffinity,
                    isGold: index == 2 && week.isMultiple(of: 4),
                    mediaType: index == 5 && week.isMultiple(of: 3) ? .video : .photo,
                    labels: isNewYorkEra
                        ? ["new york", "city", "friends"]
                        : ["reykjavik", "city", "friends"],
                    featureCenter: isNewYorkEra
                        ? [0.70, 0.34, 0.58]
                        : [0.24, 0.48, 0.62]
                )
            }
        }
    }

    static func buildNewbornBurstYear(with builder: inout Builder) {
        let start = utcDate(2024, 1, 10, 8)
        for burst in 0..<125 {
            let burstStart = start.addingTimeInterval(
                TimeInterval(burst) * 2 * 86_400
            )
            for index in 0..<24 {
                builder.add(
                    eventID: "newborn-month-\(burst / 15)",
                    date: burstStart.addingTimeInterval(TimeInterval(index) * 1.8),
                    coordinate: burst.isMultiple(of: 4) ? nil : reykjavik,
                    timeZoneIdentifier: "Atlantic/Reykjavik",
                    expectedLens: .burstStory,
                    isGold: index == 7,
                    mediaType: .photo,
                    burstID: "newborn-burst-\(burst)",
                    labels: ["baby", "family", "indoor"],
                    featureCenter: [
                        0.40 + Double(burst % 5) * 0.03,
                        0.74,
                        0.56
                    ],
                    featureJitter: 0.0015
                )
            }
        }
    }

    static func buildTinyLibrary(with builder: inout Builder) {
        let start = utcDate(2022, 3, 5, 12)
        for event in 0..<10 {
            for index in 0..<8 {
                let ordinal = event * 8 + index
                let isScreenshot = ordinal.isMultiple(of: 19)
                builder.add(
                    eventID: isScreenshot ? "tiny-junk" : "tiny-event-\(event)",
                    date: start.addingTimeInterval(
                        TimeInterval(event) * 21 * 86_400
                            + TimeInterval(index) * 360
                    ),
                    coordinate: event.isMultiple(of: 3) ? nil : reykjavik,
                    timeZoneIdentifier: event.isMultiple(of: 3)
                        ? nil
                        : "Atlantic/Reykjavik",
                    expectedLens: isScreenshot ? nil : .outing,
                    junkKind: isScreenshot ? .screenshot : .none,
                    isGold: !isScreenshot && (index == 2 || index == 5),
                    mediaType: index == 6 ? .video : .photo,
                    labels: isScreenshot
                        ? ["screen", "text"]
                        : ["friends", "outdoor", "weekend"],
                    featureCenter: [
                        0.30 + Double(event % 4) * 0.12,
                        0.48,
                        0.62
                    ]
                )
            }
        }
    }

    static func buildStressLibrary(
        with builder: inout Builder,
        assetCount: Int
    ) {
        let start = utcDate(2019, 1, 1, 8)
        let places: [(Coordinate, String, [String])] = [
            (reykjavik, "Atlantic/Reykjavik", ["reykjavik", "city"]),
            (lisbon, "Europe/Lisbon", ["lisbon", "travel"]),
            (newYork, "America/New_York", ["new york", "city"]),
            (tokyo, "Asia/Tokyo", ["tokyo", "travel"]),
            (london, "Europe/London", ["london", "city"])
        ]

        for index in 0..<assetCount {
            let day = index / 24
            let position = index % 24
            let placeIndex = (day / 90) % places.count
            let place = places[placeIndex]
            let junkKind: JunkKind
            if index.isMultiple(of: 5_003) {
                junkKind = .corruptVideo
            } else if index.isMultiple(of: 1_201) {
                junkKind = .tooSmall
            } else if index.isMultiple(of: 97) {
                junkKind = .screenshot
            } else {
                junkKind = .none
            }

            builder.add(
                eventID: "stress-day-\(day)",
                date: start.addingTimeInterval(
                    TimeInterval(day) * 86_400 + TimeInterval(position) * 180
                ),
                coordinate: index.isMultiple(of: 11) ? nil : place.0,
                timeZoneIdentifier: index.isMultiple(of: 29) ? nil : place.1,
                expectedLens: junkKind == .none ? .season : nil,
                junkKind: junkKind,
                isGold: junkKind == .none && index.isMultiple(of: 41),
                mediaType: index.isMultiple(of: 17) ? .video : .photo,
                labels: junkKind == .none
                    ? place.2 + ["outdoor"]
                    : ["screen", "document"],
                featureCenter: [
                    0.18 + Double(placeIndex) * 0.15,
                    0.30 + Double(day % 7) * 0.06,
                    0.55
                ]
            )
        }
    }

    static func buildPollutedEvents(with builder: inout Builder) {
        let start = utcDate(2023, 4, 1, 14)
        let places = [reykjavik, london, lisbon]
        let timeZones = ["Atlantic/Reykjavik", "Europe/London", "Europe/Lisbon"]

        for event in 0..<20 {
            let eventStart = start.addingTimeInterval(
                TimeInterval(event) * 12 * 86_400
            )
            for index in 0..<20 {
                let isPollutant = index.isMultiple(of: 5)
                builder.add(
                    eventID: isPollutant
                        ? "pollutant-for-event-\(event)"
                        : "real-event-\(event)",
                    date: eventStart.addingTimeInterval(TimeInterval(index) * 240),
                    coordinate: places[event % places.count],
                    timeZoneIdentifier: timeZones[event % timeZones.count],
                    expectedLens: isPollutant ? nil : .outing,
                    junkKind: isPollutant ? .visionUtility : .none,
                    isGold: !isPollutant && (index == 3 || index == 13),
                    labels: isPollutant
                        ? ["whiteboard", "document", "text"]
                        : ["friends", "food", "outdoor"],
                    featureCenter: isPollutant
                        ? [0.98, 0.05, 0.90]
                        : [0.38, 0.66, 0.42]
                )
            }
        }
    }

    static func buildFusedStoriesEvening(with builder: inout Builder) {
        let start = utcDate(2024, 7, 19, 19)
        for index in 0..<36 {
            builder.add(
                eventID: "harbor-concert",
                date: start.addingTimeInterval(TimeInterval(index) * 120),
                coordinate: reykjavik,
                timeZoneIdentifier: "Atlantic/Reykjavik",
                expectedLens: .outing,
                isGold: index.isMultiple(of: 4),
                mediaType: index.isMultiple(of: 5) ? .video : .photo,
                labels: ["concert", "stage", "music", "crowd"],
                featureCenter: [0.12, 0.84, 0.28]
            )
        }

        let afterpartyStart = start.addingTimeInterval(75 * 60)
        for index in 0..<36 {
            builder.add(
                eventID: "warehouse-afterparty",
                date: afterpartyStart.addingTimeInterval(TimeInterval(index) * 120),
                coordinate: Coordinate(latitude: 64.1470, longitude: -21.9418),
                timeZoneIdentifier: "Atlantic/Reykjavik",
                expectedLens: .outing,
                isGold: index.isMultiple(of: 4),
                mediaType: index.isMultiple(of: 6) ? .video : .photo,
                labels: ["friends", "dance", "indoor", "party"],
                featureCenter: [0.86, 0.18, 0.76]
            )
        }
    }

    static func utcDate(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int,
        _ minute: Int = 0
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar.date(
            from: DateComponents(
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: minute
            )
        ) ?? .distantPast
    }
}

// MARK: - Deterministic builder

private enum JunkKind {
    case none
    case screenshot
    case tooSmall
    case corruptVideo
    case visionUtility
}

private struct Builder {
    let scenario: SyntheticScenario
    let referenceDate: Date
    let seedTag: String
    var random: SplitMix64
    var assets: [AssetRecord] = []
    var signals: [String: VisionSignals] = [:]
    var groundTruth: [String: AssetGroundTruth] = [:]

    init(scenario: SyntheticScenario, seed: UInt64) {
        self.scenario = scenario
        self.referenceDate = SyntheticLibraryGenerator.utcDate(2026, 1, 15, 12)
        self.seedTag = String(seed, radix: 36)
        self.random = SplitMix64(seed: seed ^ stableHash(scenario.rawValue))
    }

    mutating func add(
        eventID: String,
        date: Date,
        coordinate: Coordinate?,
        timeZoneIdentifier: String?,
        expectedLens: LensType?,
        junkKind: JunkKind = .none,
        isGold: Bool,
        mediaType requestedMediaType: MediaType = .photo,
        burstID: String? = nil,
        labels: [String],
        featureCenter: [Double],
        featureJitter: Double = 0.025
    ) {
        let index = assets.count
        let prefix = scenarioPrefix(scenario)
        let assetID = "\(prefix)-\(seedTag)-\(index)"
        let cleanGold = isGold && junkKind == .none
        let mediaType = junkKind == .corruptVideo ? .video : requestedMediaType
        let duration: TimeInterval
        if junkKind == .corruptVideo {
            duration = 0
        } else if mediaType == .video {
            duration = 6 + random.unitInterval() * 18
        } else {
            duration = 0
        }

        let dimensions: (Int, Int) = junkKind == .tooSmall
            ? (320, 240)
            : (3_024, 4_032)
        let jitteredCoordinate = coordinate.map {
            Coordinate(
                latitude: $0.latitude + random.signedUnit() * 0.003,
                longitude: $0.longitude + random.signedUnit() * 0.003
            )
        }

        let asset = AssetRecord(
            stableID: assetID,
            creationDate: date.addingTimeInterval(random.signedUnit() * 8),
            coordinate: jitteredCoordinate,
            timeZoneIdentifier: timeZoneIdentifier,
            mediaType: mediaType,
            duration: duration,
            pixelWidth: dimensions.0,
            pixelHeight: dimensions.1,
            isFavorite: cleanGold && random.unitInterval() < 0.30,
            isScreenshot: junkKind == .screenshot,
            burstID: burstID,
            sourceHints: junkKind == .screenshot ? [.shared] : []
        )

        let aestheticRange: ClosedRange<Double>
        if cleanGold {
            aestheticRange = 0.82...0.98
        } else if junkKind != .none {
            aestheticRange = 0.04...0.26
        } else {
            aestheticRange = 0.38...0.79
        }
        let aesthetic = random.value(in: aestheticRange)
        let featureVector = featureCenter.map {
            min(1, max(0, $0 + random.signedUnit() * featureJitter))
        }
        let hasPeople = labels.contains("friends")
            || labels.contains("family")
            || labels.contains("baby")
            || labels.contains("crowd")
        let faceRects: [NormalizedRect]
        if hasPeople {
            faceRects = [
                NormalizedRect(
                    x: 0.30 + random.signedUnit() * 0.04,
                    y: 0.32 + random.signedUnit() * 0.04,
                    width: 0.20,
                    height: 0.24
                )
            ]
        } else {
            faceRects = []
        }
        let sceneLabels = labels.enumerated().map { offset, label in
            SceneLabel(
                label,
                confidence: max(0.35, 0.94 - Double(offset) * 0.11)
            )
        }
        let frames: [VideoFrameSignal]
        if mediaType == .video, duration > 0 {
            frames = [
                VideoFrameSignal(
                    time: min(1, duration),
                    aestheticScore: aesthetic,
                    isUtility: junkKind == .visionUtility,
                    faceRects: faceRects,
                    sceneLabels: sceneLabels,
                    featureVector: featureVector
                ),
                VideoFrameSignal(
                    time: min(3, duration),
                    aestheticScore: min(1, aesthetic + 0.03),
                    isUtility: junkKind == .visionUtility,
                    faceRects: faceRects,
                    sceneLabels: sceneLabels,
                    featureVector: featureVector
                )
            ]
        } else {
            frames = []
        }

        assets.append(asset)
        signals[assetID] = VisionSignals(
            assetID: assetID,
            aestheticScore: aesthetic,
            isUtility: junkKind == .visionUtility,
            faceRects: faceRects,
            sceneLabels: sceneLabels,
            featureVector: featureVector,
            videoFrames: frames
        )
        groundTruth[assetID] = AssetGroundTruth(
            assetID: assetID,
            isJunk: junkKind != .none,
            isGold: cleanGold,
            eventID: eventID,
            expectedLens: expectedLens
        )
    }

    func finish() -> SyntheticLibrary {
        let orderedAssets = assets.sorted {
            if $0.creationDate != $1.creationDate {
                return $0.creationDate < $1.creationDate
            }
            return $0.stableID < $1.stableID
        }
        var namedPlaces: [String: String] = [:]
        for (coordinate, name) in [
            (SyntheticLibraryGenerator.reykjavik, "Reykjavík"),
            (SyntheticLibraryGenerator.lisbon, "Lisbon"),
            (SyntheticLibraryGenerator.tokyo, "Tokyo"),
            (SyntheticLibraryGenerator.newYork, "New York"),
            (SyntheticLibraryGenerator.london, "London")
        ] {
            if let key = ReplayGeography.coarsePlaceKey(
                for: coordinate,
                gridDegrees: 0.2
            ) {
                namedPlaces[key] = name
            }
        }

        return SyntheticLibrary(
            name: scenario.rawValue,
            assets: orderedAssets,
            signals: signals,
            groundTruth: groundTruth,
            namedPlaces: namedPlaces,
            referenceDate: referenceDate
        )
    }
}

private struct SplitMix64 {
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

    mutating func unitInterval() -> Double {
        Double(next() >> 11) / 9_007_199_254_740_992
    }

    mutating func signedUnit() -> Double {
        unitInterval() * 2 - 1
    }

    mutating func value(in range: ClosedRange<Double>) -> Double {
        range.lowerBound
            + (range.upperBound - range.lowerBound) * unitInterval()
    }
}

private func stableHash(_ string: String) -> UInt64 {
    var hash: UInt64 = 14_695_981_039_346_656_037
    for byte in string.utf8 {
        hash ^= UInt64(byte)
        hash &*= 1_099_511_628_211
    }
    return hash
}

private func scenarioPrefix(_ scenario: SyntheticScenario) -> String {
    switch scenario {
    case .commuterYear: "commuter"
    case .screenshotHeavyStudentSemester: "student"
    case .noGPSLibrary: "nogps"
    case .twoTimeZoneRelocationYear: "relocation"
    case .newbornBurstYear: "newborn"
    case .tiny80AssetLibrary: "tiny"
    case .stress50KLibrary: "stress"
    case .pollutedEventsLibrary: "polluted"
    case .fusedStoriesEvening: "fused"
    }
}
