import Foundation
import Testing
@testable import ReplayCore

@Suite(.serialized)
struct EvaluationTests {
    @Test
    func musicManifestRequiresAnExplicitRedistributableLicense() throws {
        let valid = """
        {
          "schemaVersion": 1,
          "tracks": [{
            "id": "test-bed",
            "filename": "test-bed.m4a",
            "moodTags": ["warm"],
            "bpm": 96,
            "energy": 0.5,
            "valence": 0.7,
            "loopable": true,
            "license": "generated"
          }]
        }
        """
        let tracks = try EvaluationDataLoader.decodeMusicManifest(
            Data(valid.utf8)
        )
        #expect(tracks.map(\.id) == ["test-bed"])

        let invalid = valid.replacingOccurrences(
            of: "\"generated\"",
            with: "\"all-rights-reserved\""
        )
        #expect(throws: (any Error).self) {
            try EvaluationDataLoader.decodeMusicManifest(Data(invalid.utf8))
        }
        #expect(
            MusicLicensePolicy.isAllowed(
                "purchased-for-redistribution: contract REPLAY-2026-07"
            )
        )
        #expect(!MusicLicensePolicy.isAllowed("royalty free"))
        #expect(!MusicLicensePolicy.isAllowed("purchased-for-redistribution:"))
    }

    @Test
    func snapshotDecoderAcceptsISO8601InspectorExports() throws {
        let library = SyntheticLibraryGenerator.generate(
            .tiny80AssetLibrary,
            seed: 81
        )
        let asset = try #require(library.assets.first)
        let signal = try #require(library.signals[asset.stableID])
        let snapshot = IndexSnapshot(
            schemaVersion: 1,
            exportedAt: Date(timeIntervalSince1970: 1_725_000_000),
            assets: [asset],
            signals: [asset.stableID: signal],
            decisions: [
                AssetDecision(
                    assetID: asset.stableID,
                    disposition: .available
                )
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoded = try EvaluationDataLoader.decodeSnapshot(
            encoder.encode(snapshot)
        )
        #expect(decoded.schemaVersion == snapshot.schemaVersion)
        #expect(decoded.exportedAt == snapshot.exportedAt)
        #expect(decoded.assets.map(\.stableID) == [asset.stableID])
        #expect(Set(decoded.signals.keys) == Set(snapshot.signals.keys))
        #expect(decoded.decisions == snapshot.decisions)
    }

    @Test
    func snapshotDecoderDistinguishesPersistenceMilliseconds() throws {
        let library = SyntheticLibraryGenerator.generate(.tiny80AssetLibrary)
        let asset = try #require(library.assets.first)
        let signal = try #require(library.signals[asset.stableID])
        let snapshot = IndexSnapshot(
            exportedAt: Date(timeIntervalSince1970: 1_753_000_000),
            assets: [asset],
            signals: [asset.stableID: signal],
            decisions: []
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970

        let decoded = try EvaluationDataLoader.decodeSnapshot(
            encoder.encode(snapshot)
        )

        #expect(decoded.exportedAt == snapshot.exportedAt)
        #expect(decoded.assets.first?.creationDate == asset.creationDate)
    }

    /// AN EXCLUDED ASSET IS STILL IN THE LIBRARY, and this pins the boundary
    /// the phone actually has.
    ///
    /// This used to assert `inputAssets == library.assets.count - 1`: the
    /// harness DELETED a recorded exclusion from the library before Core saw
    /// it. `AppModel` does not — it keeps every asset in `persisted.assets`,
    /// records the reason in `ioFailureReasons`, and hands Core the ids as
    /// `unavailableAssetIDs`, which is a replacement instruction rather than a
    /// deletion. The difference is not cosmetic: on the reference roll the
    /// harness's library came out 127 assets shorter than the phone's, and
    /// every population-derived threshold moved with it (metadata-included
    /// 13,510 against 13,637). What the ids buy — the post is REPLACED, not
    /// left as a hole — is pinned by `FeedParityExclusionTests`; what this
    /// pins is that the harness routes them down that channel instead of
    /// shortening the library.
    @Test
    func snapshotEvaluationRoutesExclusionsWithoutShorteningTheLibrary() throws {
        let library = SyntheticLibraryGenerator.generate(.tiny80AssetLibrary)
        let excluded = try #require(
            library.assets.first {
                !$0.isScreenshot && $0.pixelArea >= 480_000
            }
        )
        let snapshot = IndexSnapshot(
            exportedAt: library.referenceDate,
            assets: library.assets,
            signals: library.signals,
            decisions: [
                AssetDecision(
                    assetID: excluded.stableID,
                    disposition: .excluded(rule: "local-bytes-unavailable-offline")
                )
            ]
        )

        let report = try makeHarness().evaluate(snapshot: snapshot)

        #expect(report.counts.inputAssets == library.assets.count)
        #expect(report.counts.unavailableAssets == 1)
        #expect(report.metrics.junkLeakage.numerator == 0)
    }

    @Test
    func LisbonGoldenScenarioMeetsFeedTargets() throws {
        let report = try makeHarness().evaluate(
            .commuterYear,
            seed: 7
        )

        #expect(report.metrics.junkLeakage.numerator == 0)
        #expect((report.metrics.first40GoldCoverage.value ?? 0) >= 0.60)
        #expect(report.metrics.cooldownDuplicateRate.numerator == 0)
        #expect(report.metrics.cohesionDemotionViolations == 0)
        #expect(report.metrics.openingMonthCount >= 3)
        #expect(report.metrics.openingLensCount >= 2)
        #expect(report.metrics.refreshTrials.count == 3)
        #expect(report.metrics.refreshTrials.allSatisfy { $0.passed })
        #expect(check("Lisbon story", in: report) == .passed)
        #expect(check("Lisbon near-event repetition", in: report) == .passed)
        #expect(report.passed)
    }

    @Test
    func fusedEveningSplitsIntoPureConcertAndAfterpartyStories() throws {
        let report = try makeHarness().evaluate(
            .fusedStoriesEvening,
            seed: 19
        )

        #expect(report.metrics.splitAccuracy.numerator == 2)
        #expect(report.metrics.splitAccuracy.denominator == 2)
        #expect(report.metrics.cohesionLeakage.numerator == 0)
        #expect(
            (report.metrics.pureStoryPostCountsByEvent["harbor-concert"] ?? 0)
                >= 1
        )
        #expect(
            (report.metrics.pureStoryPostCountsByEvent[
                "warehouse-afterparty"
            ] ?? 0) >= 1
        )
        #expect(
            check(
                "fused evening produces two pure stories",
                in: report
            ) == .passed
        )
        #expect(report.passed)
    }

    @Test
    func pollutedEventsNeverSurfaceUtilityAssetsOrClusterDemotions() throws {
        let report = try makeHarness().evaluate(
            .pollutedEventsLibrary,
            seed: 23
        )

        #expect(report.metrics.junkLeakage.numerator == 0)
        #expect(report.metrics.cohesionDemotionViolations == 0)
        #expect(check("zero junk leakage", in: report) == .passed)
        #expect(check("cohesion demotions excluded", in: report) == .passed)
    }

    @Test
    func dedupeIsDeterministicAndIdempotentOnItsSurvivors() throws {
        let library = SyntheticLibraryGenerator.generate(
            .newbornBurstYear,
            seed: 29
        )
        let sessions = SessionClusterer.cluster(
            library.assets,
            deviceTimeZone: TimeZone(secondsFromGMT: 0) ?? .gmt
        )
        let firstSession = try #require(sessions.first)
        let ids = Set(firstSession.assetIDs)
        let assets = library.assets.filter { ids.contains($0.stableID) }
        let signals = library.signals.filter { ids.contains($0.key) }

        let first = CoreDedupePolicy.run(
            assets: assets,
            sessions: [firstSession],
            signals: signals
        )
        let repeated = CoreDedupePolicy.run(
            assets: assets,
            sessions: [firstSession],
            signals: signals
        )
        #expect(first == repeated)
        // A peopled burst now keeps a few survivors — expressions differ
        // between "identical" frames, and collapsing to one left portrait
        // sessions with too little material to form a story. Faceless bursts
        // still collapse to a single keeper.
        #expect(first.availableAssetIDs.count <= 3)
        #expect(!first.availableAssetIDs.isEmpty)

        let survivors = assets.filter {
            first.availableAssetIDs.contains($0.stableID)
        }
        let survivorSession = Session(
            id: firstSession.id,
            assetIDs: first.availableAssetIDs,
            startDate: firstSession.startDate,
            endDate: firstSession.endDate,
            representativeCoordinate: firstSession.representativeCoordinate,
            localTimeZoneIdentifier: firstSession.localTimeZoneIdentifier
        )
        let second = CoreDedupePolicy.run(
            assets: survivors,
            sessions: [survivorSession],
            signals: signals
        )
        #expect(second.availableAssetIDs == first.availableAssetIDs)
        #expect(second.decisions.allSatisfy {
            $0.disposition == .available
        })
    }

    /// THE TERMINATION GUARANTEE, AFTER THE LADDER IT GUARDED DIED.
    ///
    /// This test used to feed a hundred invalid model captions to
    /// `CaptionResolver` and prove the ladder always came to rest on a valid
    /// template. There is no ladder, no model attempt and no validator: the
    /// maker reads a fact sheet and returns. What is worth keeping is the
    /// property underneath — a post ALWAYS gets words, whatever its sheet
    /// says — because an empty headline is the one caption failure the feed
    /// cannot draw around.
    @Test
    func everyFactSheetProducesWords() {
        let sheets = [
            CaptionInputs(
                startDate: Date(timeIntervalSince1970: 1_719_792_000),
                endDate: Date(timeIntervalSince1970: 1_720_051_200),
                season: .summer,
                placeName: "Lisbon",
                labels: ["architecture", "outdoor"],
                assetCount: 10
            ),
            // Nothing at all: no place, no venue, no zone, no members.
            CaptionInputs(
                startDate: Date(timeIntervalSince1970: 0),
                endDate: Date(timeIntervalSince1970: 0),
                season: .winter,
                labels: [],
                assetCount: 1
            ),
        ]
        for sheet in sheets {
            let written = TimePlaceCaption.write(inputs: sheet)
            #expect(!written.copy.headline.isEmpty)
        }
    }

    @Test
    func rankingAndScorecardsAreDeterministicGivenASeed() throws {
        let harness = try makeHarness()
        let first = try harness.evaluate(.tiny80AssetLibrary, seed: 37)
        let second = try harness.evaluate(.tiny80AssetLibrary, seed: 37)

        #expect(first.counts == second.counts)
        #expect(first.metrics == second.metrics)
        #expect(first.checks == second.checks)
    }

    @Test
    func productionRunnerHasTheRequiredNineScenarioCatalog() {
        #expect(SyntheticScenario.allCases.count == 9)
        #expect(Set(SyntheticScenario.allCases).count == 9)
    }

    private func makeHarness() throws -> EvaluationHarness {
        try EvaluationHarness(
            tracks: [
                MusicTrack(
                    id: "test-bed",
                    filename: "test-bed.m4a",
                    moodTags: ["warm", "night", "travel", "seasonal"],
                    bpm: 100,
                    energy: 0.58,
                    valence: 0.68,
                    loopable: true,
                    license: "generated"
                )
            ]
        )
    }

    private func check(
        _ name: String,
        in report: EvaluationReport
    ) -> EvaluationCheckStatus? {
        report.checks.first { $0.name == name }?.status
    }
}
