import Foundation

@testable import ReplayCore

/// A roll that never existed: one place and one afternoon per day out.
enum InventedRoll {
    static func days(
        _ count: Int, framesPerDay: Int
    ) -> ([AssetRecord], [String: VisionSignals]) {
        let start = Date(timeIntervalSince1970: 1_700_049_600)
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for day in 0..<count {
            for shot in 0..<framesPerDay {
                let id = "roll-\(day)-\(shot)"
                assets.append(AssetRecord(
                    stableID: id,
                    creationDate: start.addingTimeInterval(
                        Double(day) * 9 * 86_400 + Double(shot) * 600
                    ),
                    coordinate: Coordinate(
                        latitude: 10 + Double(day) / 4, longitude: 20 + Double(shot) / 400
                    ),
                    timeZoneIdentifier: "UTC"
                ))
                signals[id] = VisionSignals(
                    assetID: id,
                    aestheticScore: 0.5 + Double((day * 7 + shot * 3) % 17) / 40,
                    faceRects: shot % 2 == 0
                        ? [NormalizedRect(x: 0.35, y: 0.3, width: 0.22, height: 0.26)] : [],
                    sceneLabels: [SceneLabel("outdoor", confidence: 0.8)],
                    featureVector: [
                        Double(day % 7) / 7, Double(shot) / Double(framesPerDay),
                        Double(day) / Double(count)
                    ]
                )
            }
        }
        return (assets, signals)
    }

    static func input(
        assets: [AssetRecord], signals: [String: VisionSignals]
    ) -> ReplayPipelineInput {
        var input = ReplayPipelineInput(
            assets: assets, signals: signals,
            referenceDate: Date(timeIntervalSince1970: 1_780_000_000),
            deviceTimeZone: .gmt, namedPlaces: [:],
            musicTracks: [MusicTrack(
                id: "t", filename: "t.m4a", moodTags: ["chill"], bpm: 90,
                energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
            )],
            seed: DeviceFeedDefaults.feedSeed
        )
        input.visionScoringComplete = true
        return input
    }
}
