import Foundation
import Testing

@testable import ReplayCore

/// A sticker or another head on top of a photograph makes a joke of it and no memory.
/// Nothing that looks at the picture finds that out, but Photos keeps which app edited it.
@Suite("Something was put on top in a chat app")
struct PutOnTopTests {
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    private static func record(
        _ id: String = "it", edited: Bool? = true, header: Bool? = false, place: Bool = false,
        heart: Bool = false, type: MediaType = .photo, day: Double = 0
    ) -> AssetRecord {
        var record = AssetRecord(
            stableID: id, creationDate: start.addingTimeInterval(day * 86_400),
            coordinate: place ? Coordinate(latitude: 10, longitude: 10) : nil,
            mediaType: type, duration: type == .video ? 8 : 0,
            isFavorite: heart, hasCameraMetadata: header
        )
        record.wasEditedInAChatApp = edited
        return record
    }

    // MARK: Who says so

    @Test("Only what a chat app writes is a sign, no other editor")
    func whoEditedIt() {
        #expect(ProvenanceVerdict.isOfAChatApp("com.snapchat.preview-no-continuity"))
        for other in [nil, "", "com.apple.photo", "ScreenshotServices", "com.snapchatter.app",
                      "com.apple.ScreenshotServicesService", "com.apple.PaperKit.Markup"] {
            #expect(!ProvenanceVerdict.isOfAChatApp(other))
        }
    }

    @Test("A camera, a place, a heart and a file that nobody opened each speak against it")
    func neverAlone() {
        func isOnTop(_ record: AssetRecord) -> Bool {
            let origin = record.provenance
            #expect(origin.statesAcquisition == origin.evidence.contains(.putOnTop))
            return origin.statesAcquisition
        }
        #expect(isOnTop(Self.record()))
        #expect(isOnTop(Self.record(type: .livePhoto)) && isOnTop(Self.record(type: .video)))
        #expect(!isOnTop(Self.record(edited: nil)) && !isOnTop(Self.record(edited: false)))
        #expect(!isOnTop(Self.record(header: true)) && !isOnTop(Self.record(header: nil)))
        #expect(!isOnTop(Self.record(place: true)) && !isOnTop(Self.record(heart: true)))
    }

    /// Where a library lost its headers, a missing one is held against nobody. This is a sign
    /// of its own.
    @Test("A library that lost its headers excuses nothing that was put on top")
    func lostHeaders() {
        let others = (0..<300).map { Self.record("\($0)", edited: nil, day: Double($0)) }
        let library = others + [Self.record(), Self.record("loved", heart: true)]
        let judged = LostHeaders(assets: library).applied(to: library)
        #expect(judged[0].isExcusedForItsHeader)
        #expect(judged[300].provenance.statesAcquisition)
        #expect(!judged[301].provenance.statesAcquisition)
    }

    // MARK: What is kept

    @Test("It is kept with the library, and an older index is read as before")
    func savedAndRead() throws {
        let kept = try JSONEncoder().encode(Self.record())
        #expect(try JSONDecoder().decode(AssetRecord.self, from: kept) == Self.record())
        let old = Self.record(edited: nil)
        let text = try #require(String(data: JSONEncoder().encode(old), encoding: .utf8))
        #expect(!text.contains("chatEdit"))
        #expect(try JSONDecoder().decode(AssetRecord.self, from: Data(text.utf8)) == old)
    }

    // MARK: The feed

    /// Forty days with four pictures each, and one more on the third day and on one of its own.
    private func posts(
        loved: [String] = [], _ change: (inout AssetRecord) -> Void
    ) -> [[String]] {
        var assets: [AssetRecord] = [], signals: [String: VisionSignals] = [:]
        func add(_ asset: AssetRecord, print axes: [Int], looks: Double) {
            var print = [Double](repeating: 0, count: 64)
            for (at, axis) in axes.enumerated() { print[axis] = at == 0 ? 1 : 0.8 }
            assets.append(asset)
            signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID, aestheticScore: looks,
                faceRects: [NormalizedRect(x: 0.4, y: 0.3, width: 0.2, height: 0.2)],
                sceneLabels: [SceneLabel("people", confidence: 0.8)], featureVector: print
            )
        }
        // The third day has only two, and room for another.
        for number in 0..<160 where number != 10 && number != 11 {
            add(
                Self.record(
                    "day-\(number)", edited: nil, header: true,
                    day: Double(number / 4) * 5 + Double(number % 4) / 144
                ), print: [number / 4, 40 + number % 4], looks: 0.5 + Double(number * 7 % 30) / 60
            )
        }
        for (id, day, axes) in [("with others", 10.03, [2, 45]), ("alone", 12.0, [51])] {
            var asset = Self.record(id, edited: nil, day: day)
            change(&asset)
            add(asset, print: axes, looks: 0.95)
        }
        var configuration = TuningConfiguration.default
        let length = 64 + JunkProbe.assetScalars(asset: assets[0], signal: signals["day-0"]!).count
        let weights = [Double](repeating: 0, count: length)
        configuration.junkProbe = JunkProbe(weights: weights, bias: -1)
        configuration.worthinessProbe = JunkProbe(weights: weights, bias: 0.2)
        var state = FeedState()
        state.readerChoices.loved = loved.map { id in
            LovedPost(post: PostSpec(
                id: "loved-\(id)", archetype: .heroShot, orderedAssetIDs: [id], cropRects: [:],
                headline: "A day", subhead: "", trackID: "t", seed: 1,
                provenance: PostProvenance(lens: .day, clusterID: id, candidateID: id),
                cohesionScore: 0.8, captionInputs: CaptionInputs(
                    startDate: Self.start, endDate: Self.start, season: .autumn, assetCount: 1
                )
            ), lovedAt: Self.start)
        }
        return ReplayPipeline.run(ReplayPipelineInput(
            assets: assets, signals: signals,
            referenceDate: Self.start.addingTimeInterval(400 * 86_400), deviceTimeZone: .gmt,
            namedPlaces: [:], musicTracks: [MusicTrack(
                id: "t", filename: "t.m4a", moodTags: [], bpm: 100, energy: 0.5, valence: 0.5,
                loopable: true, license: "CC0"
            )], feedState: state, configuration: configuration, seed: 1,
            visionScoringComplete: true
        )).state.queue.map(\.orderedAssetIDs)
    }

    @Test("It makes no post and joins none, and a heart brings it back")
    func noPost() {
        let both: Set = ["with others", "alone"]
        func shown(_ change: (inout AssetRecord) -> Void) -> Set<String> {
            both.intersection(posts(change).joined())
        }
        #expect(shown { _ in } == both)
        #expect(shown { $0.wasEditedInAChatApp = true }.isEmpty)
        #expect(shown { $0.wasEditedInAChatApp = true; $0.isFavorite = true } == both)
        #expect(shown { $0.wasEditedInAChatApp = true; $0.hasCameraMetadata = true } == both)
    }

    @Test("A heart that was given here brings its picture back like one in Photos, and no other")
    func lovedHere() {
        let queue = posts(loved: ["alone"]) { $0.wasEditedInAChatApp = true }
        #expect(queue.contains(["alone"]))
        #expect(!queue.joined().contains("with others"))
    }
}
