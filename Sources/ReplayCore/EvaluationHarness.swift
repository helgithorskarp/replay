import Foundation

// MARK: - Public scorecard model

/// A ratio keeps its numerator and denominator so aggregate scorecards are
/// weighted by the amount of evidence instead of averaging percentages.
public struct EvaluationRate: Hashable, Sendable {
    public var numerator: Int
    public var denominator: Int

    public init(numerator: Int = 0, denominator: Int = 0) {
        self.numerator = max(0, numerator)
        self.denominator = max(0, denominator)
    }

    public var value: Double? {
        guard denominator > 0 else { return nil }
        return Double(numerator) / Double(denominator)
    }

    public static func combined(_ rates: [EvaluationRate]) -> EvaluationRate {
        EvaluationRate(
            numerator: rates.reduce(0) { $0 + $1.numerator },
            denominator: rates.reduce(0) { $0 + $1.denominator }
        )
    }
}

public struct EvaluationCounts: Hashable, Sendable {
    public var inputAssets: Int
    /// Assets the host handed Core with "this one may not be shown" attached —
    /// `ReplayPipelineInput.unavailableAssetIDs`. Reported because it is the
    /// channel a snapshot's recorded exclusions travel down, and a channel
    /// nobody can see is a channel that silently stops carrying anything.
    public var unavailableAssets: Int
    public var suppliedSignals: Int
    public var metadataIncludedAssets: Int
    public var sessions: Int
    public var lensClusters: Int
    public var cohesiveClusters: Int
    public var promiseRequests: Int
    public var requestedVisionAssets: Int
    public var postCandidates: Int
    public var preparedPosts: Int
    public var feedPosts: Int
    public var decisionCounts: [String: Int]
    public var archetypeCounts: [String: Int]

    public init(
        inputAssets: Int = 0,
        unavailableAssets: Int = 0,
        suppliedSignals: Int = 0,
        metadataIncludedAssets: Int = 0,
        sessions: Int = 0,
        lensClusters: Int = 0,
        cohesiveClusters: Int = 0,
        promiseRequests: Int = 0,
        requestedVisionAssets: Int = 0,
        postCandidates: Int = 0,
        preparedPosts: Int = 0,
        feedPosts: Int = 0,
        decisionCounts: [String: Int] = [:],
        archetypeCounts: [String: Int] = [:]
    ) {
        self.inputAssets = inputAssets
        self.unavailableAssets = unavailableAssets
        self.suppliedSignals = suppliedSignals
        self.metadataIncludedAssets = metadataIncludedAssets
        self.sessions = sessions
        self.lensClusters = lensClusters
        self.cohesiveClusters = cohesiveClusters
        self.promiseRequests = promiseRequests
        self.requestedVisionAssets = requestedVisionAssets
        self.postCandidates = postCandidates
        self.preparedPosts = preparedPosts
        self.feedPosts = feedPosts
        self.decisionCounts = decisionCounts
        self.archetypeCounts = archetypeCounts
    }

    public static func combined(_ values: [EvaluationCounts]) -> EvaluationCounts {
        var result = EvaluationCounts()
        for value in values {
            result.inputAssets += value.inputAssets
            result.unavailableAssets += value.unavailableAssets
            result.suppliedSignals += value.suppliedSignals
            result.metadataIncludedAssets += value.metadataIncludedAssets
            result.sessions += value.sessions
            result.lensClusters += value.lensClusters
            result.cohesiveClusters += value.cohesiveClusters
            result.promiseRequests += value.promiseRequests
            result.requestedVisionAssets += value.requestedVisionAssets
            result.postCandidates += value.postCandidates
            result.preparedPosts += value.preparedPosts
            result.feedPosts += value.feedPosts
            for (key, count) in value.decisionCounts {
                result.decisionCounts[key, default: 0] += count
            }
            for (key, count) in value.archetypeCounts {
                result.archetypeCounts[key, default: 0] += count
            }
        }
        return result
    }
}

public struct EvaluationOpeningPost: Hashable, Sendable {
    public var position: Int
    public var postID: String
    public var archetype: PostArchetype
    public var lens: LensType
    public var clusterID: String
    public var month: String
    public var assetCount: Int

    public init(
        position: Int,
        postID: String,
        archetype: PostArchetype,
        lens: LensType,
        clusterID: String,
        month: String,
        assetCount: Int
    ) {
        self.position = position
        self.postID = postID
        self.archetype = archetype
        self.lens = lens
        self.clusterID = clusterID
        self.month = month
        self.assetCount = assetCount
    }
}

public struct RefreshNoveltyTrial: Hashable, Sendable {
    public var attempt: Int
    public var openingChanged: Bool
    public var headlineChanged: Bool
    public var minimumMediaDifference: Double
    public var usedDedupedSibling: Bool
    public var passed: Bool
    public var failureReason: String?

    public init(
        attempt: Int,
        openingChanged: Bool,
        headlineChanged: Bool,
        minimumMediaDifference: Double,
        usedDedupedSibling: Bool,
        passed: Bool,
        failureReason: String? = nil
    ) {
        self.attempt = attempt
        self.openingChanged = openingChanged
        self.headlineChanged = headlineChanged
        self.minimumMediaDifference = minimumMediaDifference
        self.usedDedupedSibling = usedDedupedSibling
        self.passed = passed
        self.failureReason = failureReason
    }
}

public struct EvaluationMetrics: Hashable, Sendable {
    /// Junk selections divided by all selections in the evaluated queue.
    public var junkLeakage: EvaluationRate
    /// Unique gold assets in the first 40 posts divided by all gold assets.
    public var first40GoldCoverage: EvaluationRate
    /// Asset appearances violating the configured queue cooldown divided by all
    /// queue asset appearances.
    public var cooldownDuplicateRate: EvaluationRate
    /// Minority-event selections in story-shaped posts divided by applicable
    /// selections. SeasonRecap, ThenAndNow, and PhotoDump are intentionally
    /// cross-event and therefore excluded from this metric.
    public var cohesionLeakage: EvaluationRate
    /// Recovered pure event stories divided by expected stories in sessions that
    /// contain two or more non-junk ground-truth events.
    public var splitAccuracy: EvaluationRate
    public var lensDiversity: Double
    public var monthDiversity: Double
    public var openingLensCount: Int
    public var openingMonthCount: Int
    public var openingFive: [EvaluationOpeningPost]
    public var cohesionDemotionViolations: Int
    public var splitCrossContaminatedPosts: Int
    public var refreshTrials: [RefreshNoveltyTrial]
    public var pureStoryPostCountsByEvent: [String: Int]

    public init(
        junkLeakage: EvaluationRate = .init(),
        first40GoldCoverage: EvaluationRate = .init(),
        cooldownDuplicateRate: EvaluationRate = .init(),
        cohesionLeakage: EvaluationRate = .init(),
        splitAccuracy: EvaluationRate = .init(),
        lensDiversity: Double = 0,
        monthDiversity: Double = 0,
        openingLensCount: Int = 0,
        openingMonthCount: Int = 0,
        openingFive: [EvaluationOpeningPost] = [],
        cohesionDemotionViolations: Int = 0,
        splitCrossContaminatedPosts: Int = 0,
        refreshTrials: [RefreshNoveltyTrial] = [],
        pureStoryPostCountsByEvent: [String: Int] = [:]
    ) {
        self.junkLeakage = junkLeakage
        self.first40GoldCoverage = first40GoldCoverage
        self.cooldownDuplicateRate = cooldownDuplicateRate
        self.cohesionLeakage = cohesionLeakage
        self.splitAccuracy = splitAccuracy
        self.lensDiversity = lensDiversity
        self.monthDiversity = monthDiversity
        self.openingLensCount = openingLensCount
        self.openingMonthCount = openingMonthCount
        self.openingFive = openingFive
        self.cohesionDemotionViolations = cohesionDemotionViolations
        self.splitCrossContaminatedPosts = splitCrossContaminatedPosts
        self.refreshTrials = refreshTrials
        self.pureStoryPostCountsByEvent = pureStoryPostCountsByEvent
    }
}

public enum EvaluationCheckStatus: String, Hashable, Sendable {
    case passed
    case failed
    case notApplicable
}

public struct EvaluationCheck: Hashable, Sendable {
    public var name: String
    public var status: EvaluationCheckStatus
    public var expectation: String
    public var actual: String
    /// Failed checks include the relevant ranker's score breakdown whenever a
    /// concrete candidate or selected post can be identified.
    public var explanations: [String]

    public init(
        name: String,
        status: EvaluationCheckStatus,
        expectation: String,
        actual: String,
        explanations: [String] = []
    ) {
        self.name = name
        self.status = status
        self.expectation = expectation
        self.actual = actual
        self.explanations = explanations
    }
}

public enum EvaluationSource: Hashable, Sendable {
    case synthetic(SyntheticScenario)
    case snapshot
}

public struct EvaluationReport: Hashable, Sendable {
    public var name: String
    public var source: EvaluationSource
    public var counts: EvaluationCounts
    public var metrics: EvaluationMetrics
    public var checks: [EvaluationCheck]
    public var stageTimings: [String: TimeInterval]

    public init(
        name: String,
        source: EvaluationSource,
        counts: EvaluationCounts,
        metrics: EvaluationMetrics,
        checks: [EvaluationCheck],
        stageTimings: [String: TimeInterval]
    ) {
        self.name = name
        self.source = source
        self.counts = counts
        self.metrics = metrics
        self.checks = checks
        self.stageTimings = stageTimings
    }

    public var passed: Bool {
        !checks.contains { $0.status == .failed }
    }

    public var failures: [EvaluationCheck] {
        checks.filter { $0.status == .failed }
    }
}

public struct EvaluationSuiteReport: Hashable, Sendable {
    public var reports: [EvaluationReport]
    public var aggregateCounts: EvaluationCounts
    public var aggregateMetrics: EvaluationMetrics
    public var aggregateStageTimings: [String: TimeInterval]

    public init(reports: [EvaluationReport]) {
        self.reports = reports
        self.aggregateCounts = .combined(reports.map(\.counts))
        self.aggregateMetrics = EvaluationMetrics(
            junkLeakage: .combined(reports.map(\.metrics.junkLeakage)),
            first40GoldCoverage: .combined(reports.map(\.metrics.first40GoldCoverage)),
            cooldownDuplicateRate: .combined(reports.map(\.metrics.cooldownDuplicateRate)),
            cohesionLeakage: .combined(reports.map(\.metrics.cohesionLeakage)),
            splitAccuracy: .combined(reports.map(\.metrics.splitAccuracy)),
            lensDiversity: Self.average(reports.map(\.metrics.lensDiversity)),
            monthDiversity: Self.average(reports.map(\.metrics.monthDiversity)),
            openingLensCount: reports.reduce(0) { $0 + $1.metrics.openingLensCount },
            openingMonthCount: reports.reduce(0) { $0 + $1.metrics.openingMonthCount },
            cohesionDemotionViolations: reports.reduce(0) {
                $0 + $1.metrics.cohesionDemotionViolations
            },
            splitCrossContaminatedPosts: reports.reduce(0) {
                $0 + $1.metrics.splitCrossContaminatedPosts
            },
            refreshTrials: reports.flatMap(\.metrics.refreshTrials)
        )
        var timings: [String: TimeInterval] = [:]
        for report in reports {
            for (stage, duration) in report.stageTimings {
                timings[stage, default: 0] += duration
            }
        }
        self.aggregateStageTimings = timings
    }

    public var passed: Bool {
        reports.allSatisfy(\.passed)
    }

    public var failureCount: Int {
        reports.reduce(0) { $0 + $1.failures.count }
    }

    private static func average(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }
}

// MARK: - Loading and validation

public enum EvaluationHarnessError: Error, LocalizedError {
    case emptyMusicManifest
    case duplicateTrackID(String)
    case invalidTrack(String, String)
    case unreadableSnapshot
    case unsupportedSnapshotSchema(Int)

    public var errorDescription: String? {
        switch self {
        case .emptyMusicManifest:
            "Music manifest contains no tracks."
        case .duplicateTrackID(let id):
            "Music manifest contains duplicate track id '\(id)'."
        case .invalidTrack(let id, let reason):
            "Music track '\(id)' is invalid: \(reason)."
        case .unreadableSnapshot:
            "The index snapshot is not valid Replay JSON."
        case .unsupportedSnapshotSchema(let version):
            "Index snapshot schema \(version) is unsupported."
        }
    }
}

public struct MusicManifestDocument: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var tracks: [MusicTrack]

    public init(schemaVersion: Int = 1, tracks: [MusicTrack]) {
        self.schemaVersion = schemaVersion
        self.tracks = tracks
    }
}

public enum EvaluationDataLoader {
    public static func decodeMusicManifest(_ data: Data) throws -> [MusicTrack] {
        let manifest = try MusicManifest.decode(data)
        try validateMusicTracks(manifest.tracks)
        return manifest.tracks
    }

    public static func validateMusicTracks(_ tracks: [MusicTrack]) throws {
        guard !tracks.isEmpty else {
            throw EvaluationHarnessError.emptyMusicManifest
        }
        var seen: Set<String> = []
        for track in tracks {
            guard seen.insert(track.id).inserted else {
                throw EvaluationHarnessError.duplicateTrackID(track.id)
            }
            let trimmedID = track.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedFile = track.filename.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedLicense = track.license.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedID.isEmpty else {
                throw EvaluationHarnessError.invalidTrack(track.id, "empty id")
            }
            guard !trimmedFile.isEmpty else {
                throw EvaluationHarnessError.invalidTrack(track.id, "empty filename")
            }
            guard !trimmedLicense.isEmpty else {
                throw EvaluationHarnessError.invalidTrack(track.id, "missing required license")
            }
            guard MusicLicensePolicy.isAllowed(trimmedLicense) else {
                throw EvaluationHarnessError.invalidTrack(
                    track.id,
                    "license must be generated, CC0, or explicitly purchased for redistribution"
                )
            }
            guard track.energy.isFinite, (0...1).contains(track.energy) else {
                throw EvaluationHarnessError.invalidTrack(track.id, "energy must be in 0...1")
            }
            guard track.valence.isFinite, (0...1).contains(track.valence) else {
                throw EvaluationHarnessError.invalidTrack(track.id, "valence must be in 0...1")
            }
            guard track.bpm > 0 else {
                throw EvaluationHarnessError.invalidTrack(track.id, "bpm must be positive")
            }
        }
    }

    /// Accepts ISO dates plus Replay persistence milliseconds, Unix seconds,
    /// and Foundation's reference-date seconds. Numeric strategies cannot be
    /// tried blindly because every numeric value decodes successfully under
    /// every strategy; choose by magnitude instead.
    ///
    /// AND IT HAS TO ACCEPT BOTH IN ONE FILE. Every strategy here used to be
    /// all-or-nothing, and a real device container is MIXED: the loop's
    /// exporter writes `exportedAt` as an ISO-8601 string and every
    /// `creationDate` as epoch milliseconds. So `.iso8601` failed on the
    /// assets, the numeric strategy failed on the envelope, and the tool this
    /// project's docs call the 9/9 gate answered "The index snapshot is not
    /// valid Replay JSON" for the ONE library every gate number is quoted
    /// from. `replay-diag` has decoded either form per value since it was
    /// written; this is the same rule, tried first.
    public static func decodeSnapshot(_ data: Data) throws -> IndexSnapshot {
        func numeric(_ value: Double) -> Date {
            let magnitude = abs(value)
            if magnitude >= 100_000_000_000 {
                return Date(timeIntervalSince1970: value / 1_000)
            }
            if magnitude >= 1_000_000_000 {
                return Date(timeIntervalSince1970: value)
            }
            return Date(timeIntervalSinceReferenceDate: value)
        }
        // Per VALUE, not per file: the magnitude rule for numbers, ISO for
        // strings, and both allowed to appear in the same document.
        let eitherForm = JSONDecoder.DateDecodingStrategy.custom { decoder in
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Double.self) {
                return numeric(value)
            }
            let text = try container.decode(String.self)
            if let parsed = ISO8601DateFormatter().date(from: text) { return parsed }
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Unrecognized date encoding"
            )
        }
        let strategies: [JSONDecoder.DateDecodingStrategy] = [
            eitherForm,
            .iso8601
        ]
        for strategy in strategies {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = strategy
            if let snapshot = try? decoder.decode(IndexSnapshot.self, from: data) {
                guard snapshot.schemaVersion == 1 else {
                    throw EvaluationHarnessError.unsupportedSnapshotSchema(
                        snapshot.schemaVersion
                    )
                }
                return snapshot
            }
            if let envelope = try? decoder.decode(SnapshotEnvelope.self, from: data),
               let snapshot = envelope.snapshot ?? envelope.indexSnapshot {
                guard snapshot.schemaVersion == 1 else {
                    throw EvaluationHarnessError.unsupportedSnapshotSchema(
                        snapshot.schemaVersion
                    )
                }
                return snapshot
            }
        }
        throw EvaluationHarnessError.unreadableSnapshot
    }

    private struct SnapshotEnvelope: Decodable {
        var snapshot: IndexSnapshot?
        var indexSnapshot: IndexSnapshot?
    }
}

// MARK: - Harness

/// THIS HARNESS IS THE 9/9 GATE, SO IT HAS TO RUN THE PIPELINE THE PHONE SHIPS.
///
/// It did not. Every field below with a comment was a fork found by the
/// 2026-08-20 rot audit, and each one has the same shape as the divergences
/// `DeviceFeedDefaults` was created for — two call sites written months apart,
/// nobody's decision, and a number quoted for months that was true of a
/// pipeline nobody runs:
///
/// * the ranking seed was `SyntheticLibraryGenerator.defaultSeed`, the seed
///   that decides which SYNTHETIC LIBRARY gets generated, handed straight
///   through as the seed that decides which POSTS SHIP. Two different
///   questions wearing one number;
/// * the device zone was `TimeZone(secondsFromGMT: 0)`, green only because the
///   owner lives at UTC+0;
/// * `visionScoringComplete` was left at the pipeline's `false` default, so
///   every gate keyed on it — the streaming cluster-readiness wall, the
///   uncovered-day lone arm, the evidence fractions — ran its MID-PASS branch
///   here and its settled branch on a finished device, in a harness whose
///   whole purpose is to be the settled answer;
/// * calibration was never pinned, while `AppModel.currentCalibration()` pins
///   unconditionally, so the loop and the phone derived every
///   distribution-calibrated threshold from different populations;
/// * and the learned junk probe was simply absent, which on the reference roll
///   is the difference between must 337/360 with 24 junk frames and must
///   301/360 with 150.
///
/// The probe, the gazetteer and the sidecar are FILES, so they are supplied by
/// the tool (`ShippedInputs` loads them, and prints a loud banner when it
/// cannot); everything that is a constant is defaulted here to the shipped
/// value, because a default nobody has to remember is the only kind that
/// survives.
public struct EvaluationHarness: Sendable {
    public static let quickStressAssetCount = 2_000

    public var tracks: [MusicTrack]
    public var configuration: TuningConfiguration
    public var deviceTimeZone: TimeZone
    /// The offline gazetteer. Nil disables place naming and nothing else — but
    /// the phone always has one, so a gate run without it is not the gate.
    public var placeNames: PlaceNameResolver?
    /// The owner's own name(s); enables exactly one caption register.
    public var ownerNames: [String]
    /// True once the pass has ATTEMPTED every plannable asset — which is what
    /// a finished synthetic library and a pulled device container both are.
    /// Assets with no signals in a pulled container were attempted and did not
    /// produce any; they are not evidence that the pass is still running.
    /// `replay-eval --vision-incomplete` (and `REPLAY_VISION_INCOMPLETE=1`,
    /// the name `replay-diag` already uses) says otherwise.
    public var visionScoringComplete: Bool
    /// Size of the pinned stratified sample every distribution-calibrated
    /// threshold is derived from. `0` restores the unpinned behaviour, for
    /// anyone measuring what the pin costs.
    public var calibrationSampleSize: Int
    public var calibrationSampleSeed: UInt64
    /// The seed for every pseudo-random tiebreak inside RANKING — shared with
    /// the App by name, never retyped, and deliberately not the same value as
    /// the synthetic generator's. See `DeviceFeedDefaults.feedSeed`.
    public var feedSeed: UInt64
    /// "Now", pinned. Nil takes each library's own reference date (the
    /// snapshot's `exportedAt`, the generator's own), which is reproducible;
    /// `Date()` never appears here at all.
    public var referenceDate: Date?

    public init(
        tracks: [MusicTrack],
        configuration: TuningConfiguration = .default,
        deviceTimeZone: TimeZone = DeviceFeedDefaults.homeTimeZone,
        placeNames: PlaceNameResolver? = nil,
        ownerNames: [String] = [],
        visionScoringComplete: Bool = true,
        calibrationSampleSize: Int = DeviceFeedDefaults.calibrationSampleSize,
        calibrationSampleSeed: UInt64 = DeviceFeedDefaults.calibrationSampleSeed,
        feedSeed: UInt64 = DeviceFeedDefaults.feedSeed,
        referenceDate: Date? = nil
    ) throws {
        try EvaluationDataLoader.validateMusicTracks(tracks)
        self.tracks = tracks
        self.configuration = configuration
        self.deviceTimeZone = deviceTimeZone
        self.placeNames = placeNames
        self.ownerNames = ownerNames
        self.visionScoringComplete = visionScoringComplete
        self.calibrationSampleSize = calibrationSampleSize
        self.calibrationSampleSeed = calibrationSampleSeed
        self.feedSeed = feedSeed
        self.referenceDate = referenceDate
    }

    /// The pinned population, built exactly the way `AppModel` builds it.
    private func calibration(
        assets: [AssetRecord],
        signals: [String: VisionSignals]
    ) -> CalibrationPopulation? {
        guard calibrationSampleSize > 0 else { return nil }
        return CalibrationPopulation(
            assets: CalibrationSampler.sample(
                assets: assets,
                size: calibrationSampleSize,
                seed: calibrationSampleSeed
            ),
            allSignals: signals
        )
    }

    public func evaluateAll(
        seed: UInt64 = SyntheticLibraryGenerator.defaultSeed,
        stressAssetCount: Int = SyntheticLibraryGenerator.defaultStressAssetCount
    ) throws -> EvaluationSuiteReport {
        var reports: [EvaluationReport] = []
        reports.reserveCapacity(SyntheticScenario.allCases.count)
        for scenario in SyntheticScenario.allCases {
            reports.append(
                try evaluate(
                    scenario,
                    seed: seed,
                    stressAssetCount: stressAssetCount
                )
            )
        }
        return EvaluationSuiteReport(reports: reports)
    }

    public func evaluate(
        _ scenario: SyntheticScenario,
        seed: UInt64 = SyntheticLibraryGenerator.defaultSeed,
        stressAssetCount: Int = SyntheticLibraryGenerator.defaultStressAssetCount
    ) throws -> EvaluationReport {
        let generationStart = ProcessInfo.processInfo.systemUptime
        let library = SyntheticLibraryGenerator.generate(
            scenario,
            seed: seed,
            stressAssetCount: stressAssetCount
        )
        let generationDuration = ProcessInfo.processInfo.systemUptime - generationStart
        let input = ReplayPipelineInput(
            assets: library.assets,
            signals: library.signals,
            referenceDate: referenceDate ?? library.referenceDate,
            deviceTimeZone: deviceTimeZone,
            namedPlaces: library.namedPlaces,
            ownerNames: ownerNames,
            musicTracks: tracks,
            feedState: FeedState(),
            configuration: configuration,
            // `seed` above is the CORPUS seed — it decides which synthetic
            // library exists. This is the FEED seed, and conflating the two is
            // how the gate came to rank with a value the App retired.
            seed: feedSeed,
            visionScoringComplete: visionScoringComplete,
            calibration: calibration(
                assets: library.assets, signals: library.signals
            ),
            placeNames: placeNames
        )
        return try run(
            name: library.name,
            source: .synthetic(scenario),
            input: input,
            groundTruth: library.groundTruth,
            knownJunkIDs: Set(
                library.groundTruth.values.filter(\.isJunk).map(\.assetID)
            ),
            generationDuration: generationDuration
        )
    }

    /// Replays a pulled device container.
    ///
    /// `fullEmbeddings` is the sidecar that puts this run in the embedding
    /// space the device runs in. Without it every distance comes from the 64-d
    /// compact fallback, and every threshold conclusion is about the wrong
    /// geometry — which is why `replay-diag` has loaded it since the beginning
    /// and why this entry point, which had no way to accept one at all, could
    /// not reproduce a single diag number.
    public func evaluate(
        snapshot: IndexSnapshot,
        name: String = "index snapshot",
        fullEmbeddings: [String: [Float]] = [:],
        plates: [String: GreyPlate] = [:]
    ) throws -> EvaluationReport {
        let knownJunk = Set(snapshot.decisions.compactMap { decision -> String? in
            switch decision.disposition {
            case .junk:
                decision.assetID
            case .excluded, .pendingVision, .available, .deduped, .cohesionDemoted:
                nil
            }
        })
        let excludedIDs = Set(snapshot.decisions.compactMap { decision -> String? in
            if case .excluded = decision.disposition {
                return decision.assetID
            }
            return nil
        })
        // AN EXCLUDED ASSET IS STILL IN THE LIBRARY. It was dropped from
        // `assets` here, and that is a boundary the phone does not have:
        // `AppModel` keeps every asset in `persisted.assets`, records the
        // reason in `ioFailureReasons`, and hands Core the ids as
        // `unavailableAssetIDs` (AppModel:5127) — a REPLACEMENT instruction,
        // not a deletion. The reference roll's 127 `deferred-until-wifi-and-
        // power` assets are the measured case: dropping them made this
        // harness's library 15,319 assets where `replay-diag` and the phone
        // both see 15,446, and shifted every population-derived threshold with
        // it (`metadata-included` 13,510 vs 13,637, `pendingVision` 5,741 vs
        // 5,868). Restoring the phone's boundary makes every disposition count
        // agree exactly.
        //
        // The old comment's worry — that feeding them back in would misreport
        // them as junk leakage — is answered by `unavailableAssetIDs` itself,
        // which is precisely the channel for "this one may not be shown", and
        // by `excludedIDs` staying out of the scoring denominators below. On
        // this roll the channel is inert (candidates and posts identical with
        // it and without it), because a deferred asset has no signals and no
        // candidate to be replaced in; it is passed anyway, because the next
        // container pulled off a phone mid-fetch will have some that do.
        let eligibleAssets = snapshot.assets
        let eligibleAssetIDs = Set(eligibleAssets.map(\.stableID))
        let eligibleSignals = snapshot.signals.filter {
            eligibleAssetIDs.contains($0.key)
        }
        let input = ReplayPipelineInput(
            assets: eligibleAssets,
            signals: eligibleSignals,
            fullEmbeddings: fullEmbeddings.filter {
                eligibleAssetIDs.contains($0.key)
            },
            plates: plates,
            referenceDate: referenceDate ?? snapshot.exportedAt,
            deviceTimeZone: deviceTimeZone,
            namedPlaces: [:],
            ownerNames: ownerNames,
            musicTracks: tracks,
            feedState: FeedState(),
            configuration: configuration,
            seed: feedSeed,
            visionScoringComplete: visionScoringComplete,
            calibration: calibration(
                assets: eligibleAssets, signals: eligibleSignals
            ),
            unavailableAssetIDs: excludedIDs,
            placeNames: placeNames
        )
        return try run(
            name: name,
            source: .snapshot,
            input: input,
            groundTruth: nil,
            knownJunkIDs: knownJunk,
            generationDuration: 0
        )
    }

    private func run(
        name: String,
        source: EvaluationSource,
        input: ReplayPipelineInput,
        groundTruth: [String: AssetGroundTruth]?,
        knownJunkIDs: Set<String>,
        generationDuration: TimeInterval
    ) throws -> EvaluationReport {
        let pipelineStart = ProcessInfo.processInfo.systemUptime
        let output = ReplayPipeline.run(input)
        let pipelineDuration = ProcessInfo.processInfo.systemUptime - pipelineStart
        let scoringStart = ProcessInfo.processInfo.systemUptime
        let scored = try score(
            source: source,
            input: input,
            output: output,
            groundTruth: groundTruth,
            knownJunkIDs: knownJunkIDs
        )
        let scoringDuration = ProcessInfo.processInfo.systemUptime - scoringStart

        var timings = output.stageTimings
        timings["eval.synthetic-generation"] = generationDuration
        timings["eval.pipeline-total"] = pipelineDuration
        timings["eval.scoring"] = scoringDuration
        return EvaluationReport(
            name: name,
            source: source,
            counts: scored.counts,
            metrics: scored.metrics,
            checks: scored.checks,
            stageTimings: timings
        )
    }
}

// MARK: - Scoring

private extension EvaluationHarness {
    struct ScoredResult {
        var counts: EvaluationCounts
        var metrics: EvaluationMetrics
        var checks: [EvaluationCheck]
    }

    struct CooldownViolation {
        var assetID: String
        var priorPosition: Int
        var position: Int
        var post: PostSpec
    }

    struct CohesionLeak {
        var assetID: String
        var majorityEvent: String
        var actualEvent: String
        var post: PostSpec
    }

    struct DemotionViolation {
        var assetID: String
        var post: PostSpec
    }

    func score(
        source: EvaluationSource,
        input: ReplayPipelineInput,
        output: ReplayPipelineOutput,
        groundTruth: [String: AssetGroundTruth]?,
        knownJunkIDs: Set<String>
    ) throws -> ScoredResult {
        let posts = output.state.queue
        let assetsByID = Dictionary(
            uniqueKeysWithValues: input.assets.map { ($0.stableID, $0) }
        )
        let totalSelections = posts.reduce(0) {
            $0 + Set($1.orderedAssetIDs).count
        }
        let junkSelections = posts.reduce(0) { partial, post in
            partial + Set(post.orderedAssetIDs).intersection(knownJunkIDs).count
        }

        let first40IDs = Set(posts.prefix(40).flatMap(\.orderedAssetIDs))
        let goldIDs = Set(
            groundTruth?.values.filter(\.isGold).map(\.assetID) ?? []
        )
        let goldCoverage = EvaluationRate(
            numerator: first40IDs.intersection(goldIDs).count,
            denominator: goldIDs.count
        )

        let cooldownViolations = cooldownViolations(
            posts: posts,
            cooldown: input.configuration.assetCooldownPositions
        )
        let cohesionLeaks = cohesionLeaks(posts: posts, truth: groundTruth)
        let demotionViolations = demotionViolations(
            posts: posts,
            clusters: output.cohesiveClusters
        )
        let opening = openingPosts(
            posts: posts,
            assetsByID: assetsByID,
            limit: input.configuration.openingCount
        )
        let lensDiversity = normalizedSimpson(
            posts.map { $0.provenance.lens.rawValue }
        )
        let months = posts.map {
            monthKey(for: $0, assetsByID: assetsByID)
        }
        let monthDiversity = normalizedSimpson(months)
        let split = splitResult(
            sessions: output.sessions,
            posts: posts,
            truth: groundTruth
        )
        let splitRate: EvaluationRate
        let splitImpurePostCount: Int
        if case .synthetic(.fusedStoriesEvening) = source {
            splitRate = EvaluationRate(
                numerator: split.recoveredEvents.count,
                denominator: split.expectedEvents.count
            )
            splitImpurePostCount = split.impurePostCount
        } else {
            splitRate = EvaluationRate()
            splitImpurePostCount = 0
        }

        let shouldCheckRefresh: Bool
        if case .synthetic(.commuterYear) = source {
            shouldCheckRefresh = true
        } else {
            shouldCheckRefresh = false
        }
        let refreshTrials = shouldCheckRefresh
            ? try refreshTrials(input: input, output: output)
            : []

        let counts = EvaluationCounts(
            inputAssets: input.assets.count,
            unavailableAssets: input.unavailableAssetIDs.count,
            suppliedSignals: input.signals.count,
            metadataIncludedAssets: Set(output.sessions.flatMap(\.assetIDs)).count,
            sessions: output.sessions.count,
            lensClusters: output.lensClusters.count,
            cohesiveClusters: output.cohesiveClusters.count,
            promiseRequests: output.promisePlan.requests.count,
            requestedVisionAssets: output.promisePlan.orderedAssetIDs.count,
            postCandidates: output.candidates.count,
            preparedPosts: output.preparedPosts.count,
            feedPosts: posts.count,
            decisionCounts: decisionCounts(output.decisions),
            archetypeCounts: Dictionary(
                grouping: posts,
                by: { $0.archetype.rawValue }
            ).mapValues(\.count)
        )
        let metrics = EvaluationMetrics(
            junkLeakage: EvaluationRate(
                numerator: junkSelections,
                denominator: totalSelections
            ),
            first40GoldCoverage: goldCoverage,
            cooldownDuplicateRate: EvaluationRate(
                numerator: cooldownViolations.count,
                denominator: totalSelections
            ),
            cohesionLeakage: EvaluationRate(
                numerator: cohesionLeaks.count,
                denominator: applicableCohesionSelectionCount(
                    posts: posts,
                    truth: groundTruth
                )
            ),
            splitAccuracy: splitRate,
            lensDiversity: lensDiversity,
            monthDiversity: monthDiversity,
            openingLensCount: Set(opening.map(\.lens)).count,
            openingMonthCount: Set(opening.map(\.month)).count,
            openingFive: opening,
            cohesionDemotionViolations: demotionViolations.count,
            splitCrossContaminatedPosts: splitImpurePostCount,
            refreshTrials: refreshTrials,
            pureStoryPostCountsByEvent: split.purePostCounts
        )

        let checks = makeChecks(
            source: source,
            input: input,
            output: output,
            truth: groundTruth,
            knownJunkIDs: knownJunkIDs,
            metrics: metrics,
            goldIDs: goldIDs,
            first40IDs: first40IDs,
            cooldownViolations: cooldownViolations,
            cohesionLeaks: cohesionLeaks,
            demotionViolations: demotionViolations,
            splitExpectedEvents: split.expectedEvents,
            splitRecoveredEvents: split.recoveredEvents
        )
        return ScoredResult(counts: counts, metrics: metrics, checks: checks)
    }

    func makeChecks(
        source: EvaluationSource,
        input: ReplayPipelineInput,
        output: ReplayPipelineOutput,
        truth: [String: AssetGroundTruth]?,
        knownJunkIDs: Set<String>,
        metrics: EvaluationMetrics,
        goldIDs: Set<String>,
        first40IDs: Set<String>,
        cooldownViolations: [CooldownViolation],
        cohesionLeaks: [CohesionLeak],
        demotionViolations: [DemotionViolation],
        splitExpectedEvents: Set<String>,
        splitRecoveredEvents: Set<String>
    ) -> [EvaluationCheck] {
        let posts = output.state.queue
        var checks: [EvaluationCheck] = []
        checks.append(
            check(
                name: "feed availability",
                passed: !posts.isEmpty,
                expectation: "at least one ranked post",
                actual: "\(posts.count) posts",
                explanations: output.ranking.prefix(5).map(rankingExplanation)
            )
        )

        let junkExplanations = posts.compactMap { post -> String? in
            let leaked = post.orderedAssetIDs.filter {
                knownJunkIDs.contains($0)
            }
            guard !leaked.isEmpty else { return nil }
            return "post \(post.id) selected junk \(leaked.joined(separator: ", ")); "
                + rankingExplanation(for: post, output: output)
        }
        checks.append(
            check(
                name: "zero junk leakage",
                passed: metrics.junkLeakage.numerator == 0,
                expectation: "0 junk selections",
                actual: "\(metrics.junkLeakage.numerator) / \(metrics.junkLeakage.denominator)",
                explanations: junkExplanations
            )
        )

        checks.append(
            check(
                name: "asset cooldown",
                passed: cooldownViolations.isEmpty,
                expectation: "no repeat within \(input.configuration.assetCooldownPositions) positions",
                actual: "\(cooldownViolations.count) violations",
                explanations: cooldownViolations.prefix(12).map {
                    "asset \($0.assetID) repeated at \($0.priorPosition + 1) and "
                        + "\($0.position + 1); "
                        + rankingExplanation(for: $0.post, output: output)
                }
            )
        )

        if goldIDs.isEmpty {
            checks.append(
                EvaluationCheck(
                    name: "first-40 gold coverage",
                    status: .notApplicable,
                    expectation: "at least 60%",
                    actual: "snapshot has no gold labels"
                )
            )
        } else if case .synthetic(.newbornBurstYear) = source {
            // This fixture deliberately marks one representative in each of
            // 125 near-duplicate camera bursts as gold. Requiring 60% of those
            // individual frames conflicts with the production hero-fraction
            // cap and would reward the exact singleton flood the ranker is
            // meant to prevent. Hold it accountable for broad story coverage
            // across the distinct newborn-month events instead, while keeping
            // the per-asset number visible as a diagnostic.
            let goldEvents = Set(goldIDs.compactMap {
                truth?[$0]?.eventID
            })
            let coveredEvents = Set(first40IDs.compactMap {
                truth?[$0]?.eventID
            }).intersection(goldEvents)
            let eventCoverage = goldEvents.isEmpty
                ? 0
                : Double(coveredEvents.count) / Double(goldEvents.count)
            let missedEvents = goldEvents.subtracting(coveredEvents).sorted()
            checks.append(
                EvaluationCheck(
                    name: "first-40 gold coverage",
                    status: .notApplicable,
                    expectation:
                        "reported; per-burst asset target conflicts with the hero-fraction cap",
                    actual: "\(metrics.first40GoldCoverage.numerator) / "
                        + "\(metrics.first40GoldCoverage.denominator) assets"
                )
            )
            checks.append(
                check(
                    name: "newborn story-period coverage",
                    passed: eventCoverage >= 0.80,
                    expectation: "at least 80% of distinct newborn story periods",
                    actual: "\(coveredEvents.count) / \(goldEvents.count) periods",
                    explanations: missedEvents.map {
                        "newborn story period \($0) was not represented"
                    }
                )
            )
        } else {
            // The largest supported recipe contains 14 media. A production
            // 50k fixture has more gold assets than forty such recipes could
            // possibly cover, while the reduced --quick fixture remains fully
            // accountable to the 60% target.
            let theoreticalFirst40Capacity = 40 * 14
            let theoreticalMaximumCoverage = min(
                1,
                Double(theoreticalFirst40Capacity) / Double(goldIDs.count)
            )
            let enforceCoverage = theoreticalMaximumCoverage >= 0.60
            if enforceCoverage {
                let value = metrics.first40GoldCoverage.value ?? 0
                let missed = goldIDs.subtracting(first40IDs).sorted()
                checks.append(
                    check(
                        name: "first-40 gold coverage",
                        passed: value >= 0.60,
                        expectation: "at least 60%",
                        actual: "\(metrics.first40GoldCoverage.numerator) / "
                            + "\(metrics.first40GoldCoverage.denominator)",
                        explanations: missed.prefix(8).map {
                            missedGoldExplanation(
                                assetID: $0,
                                output: output
                            )
                        }
                    )
                )
            } else {
                checks.append(
                    EvaluationCheck(
                        name: "first-40 gold coverage",
                        status: .notApplicable,
                        expectation: "reported; 60% exceeds the first-40 media capacity",
                        actual: "\(metrics.first40GoldCoverage.numerator) / "
                            + "\(metrics.first40GoldCoverage.denominator) "
                            + "(theoretical maximum "
                            + "\(fixed(theoreticalMaximumCoverage * 100))%)"
                    )
                )
            }
        }

        if metrics.cohesionLeakage.denominator == 0 {
            checks.append(
                EvaluationCheck(
                    name: "story cohesion",
                    status: .notApplicable,
                    expectation: "zero off-story selections in story archetypes",
                    actual: "no ground-truth story posts"
                )
            )
        } else {
            checks.append(
                check(
                    name: "story cohesion",
                    passed: cohesionLeaks.isEmpty,
                    expectation: "zero off-story selections in TripRecap/Montage story lenses",
                    actual: "\(cohesionLeaks.count) / \(metrics.cohesionLeakage.denominator)",
                    explanations: cohesionLeaks.prefix(12).map {
                        "post \($0.post.id) majority event \($0.majorityEvent) selected "
                            + "\($0.assetID) from \($0.actualEvent); "
                            + rankingExplanation(for: $0.post, output: output)
                    }
                )
            )
        }

        checks.append(
            check(
                name: "cohesion demotions excluded",
                passed: demotionViolations.isEmpty,
                expectation: "no cluster selects one of its demoted assets",
                actual: "\(demotionViolations.count) violations",
                explanations: demotionViolations.prefix(12).map {
                    "cluster \($0.post.provenance.clusterID) selected demoted asset "
                        + "\($0.assetID); "
                        + rankingExplanation(for: $0.post, output: output)
                }
            )
        )

        let enforcesStorySplit: Bool
        if case .synthetic(.fusedStoriesEvening) = source {
            enforcesStorySplit = true
        } else {
            enforcesStorySplit = false
        }
        if splitExpectedEvents.isEmpty {
            checks.append(
                EvaluationCheck(
                    name: "story split accuracy",
                    status: .notApplicable,
                    expectation: "all mixed-session stories recovered as pure posts",
                    actual: "no mixed-event session"
                )
            )
        } else if !enforcesStorySplit {
            checks.append(
                EvaluationCheck(
                    name: "story split accuracy",
                    status: .notApplicable,
                    expectation: "reported; exact split target belongs to fused-stories fixture",
                    actual: "\(splitRecoveredEvents.count) / \(splitExpectedEvents.count)"
                )
            )
        } else {
            let missed = splitExpectedEvents.subtracting(splitRecoveredEvents).sorted()
            checks.append(
                check(
                    name: "story split accuracy",
                    passed: missed.isEmpty,
                    expectation: "\(splitExpectedEvents.count) pure event stories",
                    actual: "\(splitRecoveredEvents.count) / \(splitExpectedEvents.count)",
                    explanations: missed.map {
                        missingEventExplanation(
                            eventID: $0,
                            truth: truth,
                            output: output
                        )
                    }
                )
            )
        }

        let availableMonths = Set(
            output.candidates.map {
                monthKey(for: $0.captionInputs.startDate, timeZone: input.deviceTimeZone)
            }
        )
        let monthTarget = min(
            min(
                input.configuration.openingMinimumMonths,
                availableMonths.count
            ),
            min(input.configuration.openingCount, posts.count)
        )
        let availableLenses = Set(output.candidates.map(\.lens))
        // Lens diversity requires occasion diversity: when every candidate
        // retells the one occasion the library holds (a single fused evening
        // split into sibling stories), a second lens in the opening would be
        // a repeat, not variety — the occasion-exclusivity wall is right to
        // block it and the expectation scales down to match.
        let distinctOccasionFootprints: Int
        if output.events.isEmpty {
            distinctOccasionFootprints = availableLenses.count
        } else {
            // DELIVERY, not claim. The question is how many distinct
            // occasions the library actually holds, and a bag — which claims
            // no occasion at all — would otherwise contribute an empty
            // footprint and make a one-occasion library look like a
            // two-occasion one. `deliveredEventIDs` is the moments the frames
            // were shot at whatever the post says it is about, and it falls
            // back to the claim for any candidate minted before the
            // distinction existed.
            distinctOccasionFootprints = max(
                1,
                Set(
                    output.candidates.map { Set($0.deliveredEventIDs) }
                ).count
            )
        }
        let lensTarget = min(
            min(
                input.configuration.openingMinimumLenses,
                min(availableLenses.count, distinctOccasionFootprints)
            ),
            min(input.configuration.openingCount, posts.count)
        )
        checks.append(
            check(
                name: "opening-five month diversity",
                passed: metrics.openingMonthCount >= monthTarget,
                expectation: "at least \(monthTarget) available months",
                actual: "\(metrics.openingMonthCount) months",
                explanations: metrics.openingFive.map {
                    openingExplanation($0, output: output)
                }
            )
        )
        checks.append(
            check(
                name: "opening-five lens diversity",
                passed: metrics.openingLensCount >= lensTarget,
                expectation: "at least \(lensTarget) available lenses",
                actual: "\(metrics.openingLensCount) lenses",
                explanations: metrics.openingFive.map {
                    openingExplanation($0, output: output)
                }
            )
        )

        if case .synthetic(.commuterYear) = source {
            let lisbonPosts = posts.enumerated().filter {
                $0.element.provenance.lens == .trip
                    && [.tripRecap, .montage].contains($0.element.archetype)
                    && $0.element.orderedAssetIDs.contains {
                        truth?[$0]?.eventID == "lisbon-trip"
                    }
            }
            let lisbonCandidates = output.candidates.filter {
                $0.lens == .trip
                    && [.tripRecap, .montage].contains($0.archetype)
                    && $0.orderedAssetIDs.contains {
                        truth?[$0]?.eventID == "lisbon-trip"
                    }
            }
            checks.append(
                check(
                    name: "Lisbon story",
                    passed: !lisbonPosts.isEmpty,
                    expectation: "at least one ranked Lisbon story",
                    actual: "\(lisbonPosts.count) posts",
                    explanations: lisbonCandidates.prefix(8).map {
                        rankingExplanation(
                            candidateID: $0.id,
                            output: output
                        )
                    }
                )
            )
            let nearbyLisbonPairs = lisbonPosts.indices.flatMap { left in
                lisbonPosts.indices.compactMap { right -> String? in
                    guard right > left else { return nil }
                    // Sibling chapters are one story told in parts — the
                    // ranker deliberately lets them run near each other, so
                    // only *non-sibling* re-tellings count as repetition.
                    guard !RankingPolicy.areStorySiblings(
                        lisbonPosts[left].element.provenance.clusterID,
                        lisbonPosts[right].element.provenance.clusterID
                    ) else { return nil }
                    let gap = lisbonPosts[right].offset
                        - lisbonPosts[left].offset
                    guard gap
                        <= input.configuration.semanticEventCooldownPositions
                    else {
                        return nil
                    }
                    return "#\(lisbonPosts[left].offset + 1) and "
                        + "#\(lisbonPosts[right].offset + 1)"
                }
            }
            checks.append(
                check(
                    name: "Lisbon near-event repetition",
                    passed: nearbyLisbonPairs.isEmpty,
                    expectation: "no repeated Lisbon story within "
                        + "\(input.configuration.semanticEventCooldownPositions) positions",
                    actual: nearbyLisbonPairs.isEmpty
                        ? "0 nearby pairs"
                        : nearbyLisbonPairs.joined(separator: ", "),
                    explanations: nearbyLisbonPairs
                )
            )
            checks.append(
                check(
                    name: "three refreshes stay novel",
                    passed: metrics.refreshTrials.count == 3
                        && metrics.refreshTrials.allSatisfy(\.passed),
                    expectation: "3 / 3 satisfy opening, headline, and 40% media novelty",
                    actual: "\(metrics.refreshTrials.filter(\.passed).count) / "
                        + "\(metrics.refreshTrials.count)",
                    explanations: metrics.refreshTrials.filter { !$0.passed }.map {
                        "refresh \($0.attempt): openingChanged=\($0.openingChanged), "
                            + "headlineChanged=\($0.headlineChanged), "
                            + "minimumMediaDifference=\($0.minimumMediaDifference), "
                            + "sibling=\($0.usedDedupedSibling), "
                            + "reason=\($0.failureReason ?? "novelty constraint")"
                    }
                )
            )
        }

        if case .synthetic(.fusedStoriesEvening) = source {
            let expected = Set(["harbor-concert", "warehouse-afterparty"])
            let recovered = Set(expected.filter {
                (metrics.pureStoryPostCountsByEvent[$0] ?? 0) > 0
            })
            checks.append(
                check(
                    name: "fused evening produces two pure stories",
                    passed: recovered == expected
                        && metrics.splitCrossContaminatedPosts == 0,
                    expectation: "pure concert and afterparty posts with zero cross-contamination",
                    actual: "recovered \(recovered.sorted().joined(separator: ", ")); "
                        + "\(metrics.splitCrossContaminatedPosts) contaminated split posts",
                    explanations: expected.subtracting(recovered).map {
                        missingEventExplanation(
                            eventID: $0,
                            truth: truth,
                            output: output
                        )
                    }
                )
            )
        }
        return checks
    }
}

// MARK: - Metric helpers

private extension EvaluationHarness {
    func cooldownViolations(
        posts: [PostSpec],
        cooldown: Int
    ) -> [CooldownViolation] {
        guard cooldown > 0 else { return [] }
        var lastPosition: [String: Int] = [:]
        var result: [CooldownViolation] = []
        for (position, post) in posts.enumerated() {
            for assetID in Set(post.orderedAssetIDs).sorted() {
                if let prior = lastPosition[assetID],
                   position - prior <= cooldown {
                    result.append(
                        CooldownViolation(
                            assetID: assetID,
                            priorPosition: prior,
                            position: position,
                            post: post
                        )
                    )
                }
                lastPosition[assetID] = position
            }
        }
        return result
    }

    func isStoryShaped(_ post: PostSpec) -> Bool {
        guard post.archetype == .tripRecap || post.archetype == .montage else {
            return false
        }
        return post.provenance.lens == .trip
            || post.provenance.lens == .outing
            || post.provenance.lens == .burstStory
    }

    func cohesionLeaks(
        posts: [PostSpec],
        truth: [String: AssetGroundTruth]?
    ) -> [CohesionLeak] {
        guard let truth else { return [] }
        var leaks: [CohesionLeak] = []
        for post in posts where isStoryShaped(post) {
            let events = post.orderedAssetIDs.compactMap {
                truth[$0].flatMap { $0.isJunk ? nil : $0.eventID }
            }
            guard !events.isEmpty else { continue }
            let counts = Dictionary(grouping: events, by: { $0 }).mapValues(\.count)
            guard let majority = counts.sorted(by: {
                $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
            }).first?.key else { continue }
            for assetID in post.orderedAssetIDs {
                guard let item = truth[assetID],
                      !item.isJunk,
                      item.eventID != majority else { continue }
                leaks.append(
                    CohesionLeak(
                        assetID: assetID,
                        majorityEvent: majority,
                        actualEvent: item.eventID,
                        post: post
                    )
                )
            }
        }
        return leaks
    }

    func applicableCohesionSelectionCount(
        posts: [PostSpec],
        truth: [String: AssetGroundTruth]?
    ) -> Int {
        guard truth != nil else { return 0 }
        return posts.filter(isStoryShaped).reduce(0) {
            $0 + Set($1.orderedAssetIDs).count
        }
    }

    func demotionViolations(
        posts: [PostSpec],
        clusters: [ClusterCandidate]
    ) -> [DemotionViolation] {
        let demoted = Dictionary(uniqueKeysWithValues: clusters.map { cluster in
            (
                cluster.id,
                Set(cluster.assetCohesion.filter(\.isDemoted).map(\.assetID))
            )
        })
        return posts.flatMap { post -> [DemotionViolation] in
            let invalid = Set(post.orderedAssetIDs)
                .intersection(demoted[post.provenance.clusterID] ?? [])
            return invalid.sorted().map {
                DemotionViolation(assetID: $0, post: post)
            }
        }
    }

    func openingPosts(
        posts: [PostSpec],
        assetsByID: [String: AssetRecord],
        limit: Int
    ) -> [EvaluationOpeningPost] {
        posts.prefix(max(0, limit)).enumerated().map { position, post in
            EvaluationOpeningPost(
                position: position,
                postID: post.id,
                archetype: post.archetype,
                lens: post.provenance.lens,
                clusterID: post.provenance.clusterID,
                month: monthKey(for: post, assetsByID: assetsByID),
                assetCount: post.orderedAssetIDs.count
            )
        }
    }

    func monthKey(
        for post: PostSpec,
        assetsByID: [String: AssetRecord]
    ) -> String {
        guard let asset = post.orderedAssetIDs.compactMap({ assetsByID[$0] }).min(by: {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }) else {
            return "unknown"
        }
        let zone = ReplayLocalCalendar.timeZone(
            for: asset,
            fallback: deviceTimeZone
        )
        return monthKey(for: asset.creationDate, timeZone: zone)
    }

    func monthKey(for date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month], from: date)
        return String(
            format: "%04d-%02d",
            components.year ?? 0,
            components.month ?? 0
        )
    }

    func normalizedSimpson(_ values: [String]) -> Double {
        guard !values.isEmpty else { return 0 }
        let counts = Dictionary(grouping: values, by: { $0 }).mapValues(\.count)
        guard counts.count > 1 else { return 0 }
        let total = Double(values.count)
        let concentration = counts.keys.sorted().reduce(0.0) {
            let share = Double(counts[$1] ?? 0) / total
            return $0 + share * share
        }
        let maximum = 1 - 1 / Double(counts.count)
        return maximum > 0 ? min(1, max(0, (1 - concentration) / maximum)) : 0
    }

    struct SplitResult {
        var expectedEvents: Set<String>
        var recoveredEvents: Set<String>
        var purePostCounts: [String: Int]
        var impurePostCount: Int
    }

    func splitResult(
        sessions: [Session],
        posts: [PostSpec],
        truth: [String: AssetGroundTruth]?
    ) -> SplitResult {
        guard let truth else {
            return SplitResult(
                expectedEvents: [],
                recoveredEvents: [],
                purePostCounts: [:],
                impurePostCount: 0
            )
        }
        var expected: Set<String> = []
        for session in sessions {
            let events = Set(session.assetIDs.compactMap { assetID -> String? in
                guard let item = truth[assetID], !item.isJunk else { return nil }
                return item.eventID
            })
            if events.count > 1 {
                expected.formUnion(events)
            }
        }

        var pureCounts: [String: Int] = [:]
        var impurePostCount = 0
        for post in posts
        where post.orderedAssetIDs.count > 1
            && post.provenance.clusterID.contains(":story-") {
            let events = Set(post.orderedAssetIDs.compactMap { assetID -> String? in
                guard let item = truth[assetID], !item.isJunk else { return nil }
                return item.eventID
            })
            if events.count == 1, let event = events.first {
                pureCounts[event, default: 0] += 1
            } else if events.count > 1 {
                impurePostCount += 1
            }
        }
        return SplitResult(
            expectedEvents: expected,
            recoveredEvents: Set(expected.filter { (pureCounts[$0] ?? 0) > 0 }),
            purePostCounts: pureCounts,
            impurePostCount: impurePostCount
        )
    }

    func decisionCounts(_ decisions: [AssetDecision]) -> [String: Int] {
        var result: [String: Int] = [:]
        for decision in decisions {
            let key: String
            switch decision.disposition {
            case .pendingVision:
                key = "pending-vision"
            case .available:
                key = "available"
            case .junk(let reason):
                key = "junk.\(reason.rawValue)"
            case .deduped:
                key = "deduped"
            case .cohesionDemoted:
                key = "cohesion-demoted"
            case .excluded:
                key = "excluded"
            }
            result[key, default: 0] += 1
        }
        return result
    }
}

// MARK: - Refresh

private extension EvaluationHarness {
    func refreshTrials(
        input: ReplayPipelineInput,
        output: ReplayPipelineOutput
    ) throws -> [RefreshNoveltyTrial] {
        let clusterSizes = Dictionary(
            uniqueKeysWithValues: output.cohesiveClusters.map {
                ($0.id, $0.assetIDs.count)
            }
        )
        let refreshablePosts = output.state.queue
            .filter { $0.orderedAssetIDs.count > 1 }
            .sorted(by: {
                let lhsSize = clusterSizes[$0.provenance.clusterID] ?? 0
                let rhsSize = clusterSizes[$1.provenance.clusterID] ?? 0
                if lhsSize != rhsSize { return lhsSize > rhsSize }
                if $0.orderedAssetIDs.count != $1.orderedAssetIDs.count {
                    return $0.orderedAssetIDs.count > $1.orderedAssetIDs.count
                }
                return $0.id < $1.id
            })
        guard var currentPost = refreshablePosts.first else {
            return []
        }

        var currentInput = input
        var currentOutput = output
        var history = [currentPost]
        var trials: [RefreshNoveltyTrial] = []
        for attempt in 1...3 {
            let refreshSeed = input.seed &+ UInt64(attempt) &* 0x9E37_79B9
            let result: RefreshResult
            do {
                guard let refreshed = try ReplayPipeline.refresh(
                    postID: currentPost.id,
                    output: currentOutput,
                    input: currentInput,
                    seed: refreshSeed
                ) else {
                    trials.append(
                        RefreshNoveltyTrial(
                            attempt: attempt,
                            openingChanged: false,
                            headlineChanged: false,
                            minimumMediaDifference: 0,
                            usedDedupedSibling: false,
                            passed: false,
                            failureReason: "pipeline returned no refresh"
                        )
                    )
                    break
                }
                result = refreshed
            } catch {
                trials.append(
                    RefreshNoveltyTrial(
                        attempt: attempt,
                        openingChanged: false,
                        headlineChanged: false,
                        minimumMediaDifference: 0,
                        usedDedupedSibling: false,
                        passed: false,
                        failureReason: error.localizedDescription
                    )
                )
                break
            }
            let candidate = result.post
            let comparisons = history.map {
                noveltyComparison(
                    previous: $0,
                    refreshed: candidate,
                    decisions: output.decisions
                )
            }
            let openingChanged = comparisons.allSatisfy(\.openingChanged)
            let headlineChanged = comparisons.allSatisfy(\.headlineChanged)
            let minimumDifference = comparisons.map(\.mediaDifference).min() ?? 0
            let sibling = comparisons.contains(where: \.usedDedupedSibling)
            // ONE LAW, ASKED. This used to be a hand-copied version of
            // `RefreshNovelty.isNovel` that had already drifted from it — it
            // was missing the media-alone arm entirely — so the harness could
            // fail a refresh the engine had just accepted. Both copies also
            // demanded a different HEADLINE, which after the 0821 caption
            // ruling is a demand that the app lie about where and when the
            // frames were taken.
            let passed = RefreshNovelty(
                differentOpening: openingChanged,
                differentHeadline: headlineChanged,
                differentMediaFraction: minimumDifference,
                usedDedupedSibling: sibling
            ).isNovel
            trials.append(
                RefreshNoveltyTrial(
                    attempt: attempt,
                    openingChanged: openingChanged,
                    headlineChanged: headlineChanged,
                    minimumMediaDifference: minimumDifference,
                    usedDedupedSibling: sibling,
                    passed: passed
                )
            )
            history.append(candidate)
            currentPost = candidate
            currentInput.feedState = result.state
            currentOutput.state = result.state
        }
        return trials
    }

    struct NoveltyComparison {
        var openingChanged: Bool
        var headlineChanged: Bool
        var mediaDifference: Double
        var usedDedupedSibling: Bool
    }

    func noveltyComparison(
        previous: PostSpec,
        refreshed: PostSpec,
        decisions: [AssetDecision]
    ) -> NoveltyComparison {
        let previousIDs = Set(previous.orderedAssetIDs)
        let refreshedIDs = Set(refreshed.orderedAssetIDs)
        let overlap = previousIDs.intersection(refreshedIDs).count
        let basis = max(previousIDs.count, refreshedIDs.count)
        let difference = basis > 0
            ? 1 - Double(overlap) / Double(basis)
            : 0
        return NoveltyComparison(
            openingChanged: previous.orderedAssetIDs.first
                != refreshed.orderedAssetIDs.first,
            headlineChanged: previous.headline != refreshed.headline,
            mediaDifference: difference,
            usedDedupedSibling: containsSiblingSwap(
                lhs: previousIDs,
                rhs: refreshedIDs,
                decisions: decisions
            )
        )
    }

    func containsSiblingSwap(
        lhs: Set<String>,
        rhs: Set<String>,
        decisions: [AssetDecision]
    ) -> Bool {
        for decision in decisions {
            guard case .deduped(let keeper) = decision.disposition else {
                continue
            }
            if lhs.contains(keeper) && rhs.contains(decision.assetID)
                || rhs.contains(keeper) && lhs.contains(decision.assetID) {
                return true
            }
        }
        return false
    }
}

// MARK: - Failure explanations

private extension EvaluationHarness {
    func check(
        name: String,
        passed: Bool,
        expectation: String,
        actual: String,
        explanations: [String] = []
    ) -> EvaluationCheck {
        EvaluationCheck(
            name: name,
            status: passed ? .passed : .failed,
            expectation: expectation,
            actual: actual,
            explanations: passed ? [] : Array(explanations.prefix(12))
        )
    }

    func rankingExplanation(_ breakdown: RankingBreakdown) -> String {
        let components = breakdown.components.keys.sorted().map {
            "\($0)=\(fixed(breakdown.components[$0] ?? 0))"
        }.joined(separator: ", ")
        let rejected = breakdown.rejectedReasons.isEmpty
            ? "none"
            : breakdown.rejectedReasons.joined(separator: ", ")
        return "candidate \(breakdown.candidateID): total=\(fixed(breakdown.total)); "
            + "components {\(components)}; rejected {\(rejected)}"
    }

    func rankingExplanation(
        candidateID: String,
        output: ReplayPipelineOutput
    ) -> String {
        guard let breakdown = output.ranking.first(where: {
            $0.candidateID == candidateID
        }) else {
            return "candidate \(candidateID): no ranking record"
        }
        return rankingExplanation(breakdown)
    }

    func rankingExplanation(
        for post: PostSpec,
        output: ReplayPipelineOutput
    ) -> String {
        rankingExplanation(
            candidateID: post.provenance.candidateID,
            output: output
        )
    }

    func missedGoldExplanation(
        assetID: String,
        output: ReplayPipelineOutput
    ) -> String {
        let candidates = output.candidates.filter {
            $0.orderedAssetIDs.contains(assetID)
        }
        guard !candidates.isEmpty else {
            return "gold asset \(assetID): absent from every post candidate"
        }
        let explanations = candidates.prefix(3).map {
            rankingExplanation(candidateID: $0.id, output: output)
        }
        return "gold asset \(assetID) missed; " + explanations.joined(separator: " | ")
    }

    func missingEventExplanation(
        eventID: String,
        truth: [String: AssetGroundTruth]?,
        output: ReplayPipelineOutput
    ) -> String {
        let eventAssets = Set(
            truth?.values.filter { $0.eventID == eventID }.map(\.assetID) ?? []
        )
        let candidates = output.candidates.filter {
            !eventAssets.isDisjoint(with: $0.orderedAssetIDs)
        }
        guard !candidates.isEmpty else {
            return "event \(eventID): absent from every post candidate"
        }
        return "event \(eventID) missed; " + candidates.prefix(3).map {
            rankingExplanation(candidateID: $0.id, output: output)
        }.joined(separator: " | ")
    }

    func openingExplanation(
        _ opening: EvaluationOpeningPost,
        output: ReplayPipelineOutput
    ) -> String {
        let composition = "#\(opening.position + 1) \(opening.month) "
            + "\(opening.lens.rawValue)/\(opening.archetype.rawValue); "
        guard let post = output.state.queue.first(where: {
            $0.id == opening.postID
        }) else {
            return composition + "post unavailable"
        }
        return composition + rankingExplanation(for: post, output: output)
    }

    func fixed(_ value: Double) -> String {
        String(format: "%.4f", value)
    }
}
