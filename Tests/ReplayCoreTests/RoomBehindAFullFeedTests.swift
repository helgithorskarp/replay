import Foundation
import Testing

@testable import ReplayCore

/// Life goes on behind a feed that is as long as it may be. `FeedParityExclusionTests`
/// has the same for the whole pipeline.
@Suite("Room behind a full feed")
struct RoomBehindAFullFeedTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// Another day has its post, a few at a time, and an old one nobody told has none.
    @Test func anOccasionPhotographedSinceIsTold() {
        #expect(told([1: 44, 200: 48], limit: 20).map(Set.init) == [["new200", "also200"]])
        #expect(told([1: 44], limit: 20).isEmpty)
        #expect(told([1: 44, 200: 48], limit: 20, finished: false).isEmpty)
        #expect(told([1: 44, 200: 48], limit: 40).count == 2)
        // Two at a time for a feed of twenty.
        #expect(told([200: 48, 210: 52, 220: 56], limit: 20).count == 2)
    }

    /// What is added to a feed of twenty posts when these days are left over, each with
    /// two pictures on an axis of their own.
    private func told(_ days: [Int: Int], limit: Int, finished: Bool = true) -> [[String]] {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var worth: [String: Double] = [:]
        var events: [String: String] = [:]
        func take(_ id: String, day: Int, minute: Double = 0, axis: Int, worth value: Double) {
            assets.append(AssetRecord(
                stableID: id,
                creationDate: start.addingTimeInterval(Double(day) * 86_400 + minute * 60),
                coordinate: Coordinate(latitude: 10, longitude: 10), mediaType: .photo,
                pixelWidth: 3_024, pixelHeight: 4_032, hasCameraMetadata: true
            ))
            var vector = [Double](repeating: 0, count: 64)
            vector[axis] = 1
            signals[id] = VisionSignals(
                assetID: id, aestheticScore: 0.6,
                faceRects: [NormalizedRect(x: 0.1, y: 0.3, width: 0.15, height: 0.15)],
                featureVector: vector
            )
            worth[id] = value
            events[id] = "day-\(day)"
        }
        for n in 1...20 { take("o\(n)", day: n * 3, axis: 2 * n, worth: 0.5) }
        for (day, axis) in days {
            take("new\(day)", day: day, axis: axis, worth: 0.8)
            take("also\(day)", day: day, minute: 30, axis: axis + 2, worth: 0.8)
        }
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        var configuration = TuningConfiguration.default
        configuration.maximumFeedPosts = limit
        var state = FeedState()
        state.queue = (1...20).map { Self.post("t\($0)", ["o\($0)"], at: start).spec }
        let context = RankingContext(
            assets: assets, signals: signals, clusters: [], feedState: state,
            referenceDate: start.addingTimeInterval(86_400 * 400),
            deviceTimeZone: .gmt, configuration: configuration,
            evidenceFraction: 1, feedIsFinished: finished, faceAreaBar: 0.003,
            eventOfAsset: events, worthByID: worth,
            sameShot: SameShot.Context(
                assets: byID, signals: signals, configuration: configuration, plates: [:]
            ),
            offered: Set(byID.keys),
            telling: { event, ids in Self.post(event, ids, at: byID[ids[0]]!.creationDate) }
        )
        var selected: [Int] = [], prepared: [PreparedPost] = [], sets: [Set<String>] = []
        var descriptors: [StoryDescriptor] = [], recipes: [String] = []
        _ = FeedRanker.tellMore(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &sets, candidateRecipes: &recipes,
            assetsByID: byID, assetSubjectKeys: [:], looseBar: 0.8, gone: [],
            pageLaw: PageLaw(assetsByID: byID, signals: signals), context: context
        )
        return selected.map { prepared[$0].spec.orderedAssetIDs }
    }

    private static func post(_ name: String, _ ids: [String], at date: Date) -> PreparedPost {
        let inputs = CaptionInputs(
            startDate: date, endDate: date, season: .autumn, assetCount: ids.count
        )
        return PreparedPost(
            candidate: PostCandidate(
                id: name, clusterID: name, lens: .day, archetype: .montage,
                orderedAssetIDs: ids, cropHints: [:], captionInputs: inputs,
                musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
                cohesionScore: 0.8, noveltySeed: 1
            ),
            spec: PostSpec(
                id: "post:\(name)", archetype: .montage, orderedAssetIDs: ids,
                cropRects: [:], headline: name, subhead: name, trackID: "t", seed: 1,
                provenance: PostProvenance(lens: .day, clusterID: name, candidateID: name),
                cohesionScore: 0.8, captionInputs: inputs
            ),
            musicMatch: MusicMatch(
                track: MusicTrack(
                    id: "t", filename: "t.m4a", moodTags: [], bpm: 100,
                    energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
                ),
                distance: 0, topMatches: []
            )
        )
    }
}
