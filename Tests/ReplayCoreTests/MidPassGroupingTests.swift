import Foundation
import Testing
@testable import ReplayCore

/// The state every real feed is actually built in: a pass that is still
/// scoring. Until 0812 nothing tested it — the harness could only express
/// "everything scored" or "nothing scored", so every gate keyed on
/// `visionScoringComplete` ran its settled branch in the tests and its
/// mid-pass branch on the phone. That gap is why a device feed came back 37%
/// one-frame posts with the siblings of those frames sitting unscored beside
/// them, while every gate stayed green.
private func midPassTrack() -> MusicTrack {
    MusicTrack(
        id: "midpass-track",
        filename: "midpass-track.m4a",
        moodTags: ["warm", "night"],
        bpm: 105,
        energy: 0.6,
        valence: 0.6,
        loopable: true,
        license: "generated"
    )
}

@Suite
struct MidPassGroupingTests {
    private func midPassDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12)
        -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt
        return calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    /// A morning of nine frames with one of them scored is not a day that
    /// happened once. Telling it as a lone card banks the day in the telling
    /// history, and the grouped morning that arrives when the other eight
    /// finish scoring then sorts told-last behind its own stand-in — which is
    /// how "August in Keflavík" shipped as a single portrait.
    @Test
    func anUnscoredDayIsNotToldAsALoneCardWhileItsFramesAreStillArriving() {
        let day = midPassDate(2020, 8, 24, 9)
        var assets: [AssetRecord] = []
        for index in 0..<9 {
            assets.append(
                AssetRecord(
                    stableID: "keflavik-\(index)",
                    creationDate: day.addingTimeInterval(Double(index) * 120),
                    coordinate: Coordinate(latitude: 64.00, longitude: -22.56),
                    timeZoneIdentifier: "Atlantic/Reykjavik"
                )
            )
        }
        // Exactly one of the nine has been looked at, as on his phone.
        let signals: [String: VisionSignals] = [
            "keflavik-0": VisionSignals(
                assetID: "keflavik-0",
                aestheticScore: 0.78,
                faceRects: [NormalizedRect(x: 0.3, y: 0.2, width: 0.3, height: 0.3)],
                sceneLabels: [SceneLabel("people", confidence: 0.9)],
                featureVector: [0.2, 0.4]
            )
        ]
        // The lone arm only runs with a probe configured, so a fixture without
        // one cannot fail this test however broken the rule is. A probe of
        // zero weights and a hard-negative bias vouches for every frame, which
        // isolates the coverage question from the probe's own taste — the same
        // fixture `GenerationCapScalingTests` uses for the same reason.
        var configuration = TuningConfiguration.default
        configuration.junkProbe = JunkProbe(
            weights: Array(
                repeating: 0,
                count: 2 + JunkProbe.assetScalars(
                    asset: assets[0], signal: signals["keflavik-0"]!
                ).count
            ),
            bias: -8,
            provenance: "test"
        )
        func run(visionComplete: Bool) -> [PostCandidate] {
            let input = ReplayPipelineInput(
                assets: assets,
                signals: signals,
                referenceDate: midPassDate(2026, 1, 1),
                deviceTimeZone: TimeZone(identifier: "Atlantic/Reykjavik") ?? .gmt,
                namedPlaces: [:],
                musicTracks: [midPassTrack()],
                configuration: configuration,
                seed: 77,
                visionScoringComplete: visionComplete
            )
            return ReplayPipeline.run(input).candidates
        }
        let midPass = run(visionComplete: false)
        let lonePosts = midPass.filter {
            $0.orderedAssetIDs.count == 1
                && $0.clusterID.contains("uncovered-lone")
        }
        #expect(lonePosts.isEmpty)

        // And the rule is strictly about the pass being unfinished: told that
        // scoring is done, the same library behaves exactly as it always did.
        // A day really is quiet when nothing more is coming.
        let settled = run(visionComplete: true)
        #expect(settled.count >= midPass.count)
    }

    /// The gap that ends a moment is learned from the roll, never fixed. A
    /// dense shooter's afternoon breaks at minutes; a sparse shooter's stays
    /// whole. Both clamp into the segmenter's own band, so the scoring plan
    /// and the segmenter cannot disagree about where an occasion stops.
    @Test
    func theMomentGapIsLearnedFromTheRollAndStaysInsideTheSegmentersBand() {
        let configuration = TuningConfiguration.default
        let ceiling = max(configuration.eventMinimumGap, configuration.sessionTimeGap)

        func gap(spacingSeconds: Double, count: Int) -> TimeInterval {
            let start = midPassDate(2024, 5, 4)
            let assets = (0..<count).map { index in
                AssetRecord(
                    stableID: "rhythm-\(index)",
                    creationDate: start.addingTimeInterval(Double(index) * spacingSeconds)
                )
            }
            return VisionPromisePrioritizer.learnedMomentGap(
                assets: assets, configuration: configuration
            )
        }
        let dense = gap(spacingSeconds: 20, count: 200)
        let sparse = gap(spacingSeconds: 3_000, count: 200)
        #expect(dense <= sparse)
        #expect(dense >= configuration.eventMinimumGap)
        #expect(sparse <= ceiling)
        // Too little evidence to learn anything: fall back to the session
        // boundary rather than inventing a rhythm from four photographs.
        #expect(gap(spacingSeconds: 60, count: 3) == ceiling)
    }

    /// Scoring a moment through rather than sampling across it. The old plan
    /// spread every prefix evenly over the library — a deliberate property,
    /// and the reason no occasion was ever complete at partial coverage.
    @Test
    func theScoringPlanCompletesMomentsInsteadOfSamplingAcrossThem() {
        let start = midPassDate(2024, 3, 2, 10)
        var assets: [AssetRecord] = []
        // Six moments of five frames each, an hour apart: unambiguous
        // occasions by any learned gap.
        for moment in 0..<6 {
            for frame in 0..<5 {
                assets.append(
                    AssetRecord(
                        stableID: "m\(moment)-f\(frame)",
                        creationDate: start.addingTimeInterval(
                            Double(moment) * 3_600 + Double(frame) * 15
                        ),
                        coordinate: Coordinate(latitude: 64.14, longitude: -21.94),
                        timeZoneIdentifier: "Atlantic/Reykjavik"
                    )
                )
            }
        }
        let cluster = ClusterCandidate(
            id: "moments",
            assetIDs: assets.map(\.stableID),
            lens: .day,
            confidence: 0.8,
            features: ClusterFeatures(),
            sourceSessionIDs: []
        )
        let plan = VisionPromisePrioritizer.plan(
            clusters: [cluster],
            assets: assets,
            referenceDate: midPassDate(2026, 1, 1)
        )
        // Take the first moment's worth of the plan and ask how much of ONE
        // occasion it holds. Spread-by-frame answers "one frame from each";
        // spread-by-moment answers "all of one".
        let prefix = plan.orderedAssetIDs.prefix(5)
        let momentsTouched = Set(prefix.compactMap { $0.split(separator: "-").first })
        #expect(momentsTouched.count == 1)
    }
}
