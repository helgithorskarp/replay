import Foundation
import Testing

@testable import ReplayCore

/// Whoever gets the family's pictures through a chat has pictures without a camera's name.
/// A few photographs of their own beside them do not make that name a rule, and where it is
/// no rule it counts once against a face, not twice.
@Suite("A missing camera's name")
struct MissingNameTests {

    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// So many photographs of the reader's own, and thirty that others sent, a day apart.
    private static func library(own: Int, media: MediaType = .photo) -> [AssetRecord] {
        (0..<own).map {
            AssetRecord(
                stableID: "own-\($0)", creationDate: start.addingTimeInterval(Double($0) * 86_400),
                pixelWidth: 4032, pixelHeight: 3024, hasCameraMetadata: true
            )
        } + (0..<30).map {
            AssetRecord(
                stableID: "sent-\($0)",
                creationDate: start.addingTimeInterval(Double(100 + $0) * 86_400),
                mediaType: media, pixelWidth: 1600, pixelHeight: 1200, hasCameraMetadata: false
            )
        }
    }

    /// A junk probe that reads nothing but the camera's name, and is so sure without one.
    private static func probe(sure: Double) -> TuningConfiguration {
        var configuration = TuningConfiguration.default
        var weights = [Double](repeating: 0, count: 128 + 11)
        weights[weights.count - 1] = -8
        configuration.junkProbe = JunkProbe(weights: weights, bias: log(sure / (1 - sure)))
        return configuration
    }

    /// How many of the thirty are refused, and why.
    private static func refused(
        own: Int, configuration: TuningConfiguration = .default, media: MediaType = .photo,
        face: Double = 0.04, writing: Double = 0, label: String = "wedding"
    ) -> [AssetDisposition: Int] {
        let assets = library(own: own, media: media)
        let side = face.squareRoot()
        let signals = assets.enumerated().map { place, asset in
            var print = [Double](repeating: 0, count: 128)
            print[place] = 1
            return (asset.stableID, VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.8,
                faceRects: face > 0
                    ? [NormalizedRect(x: 0.4, y: 0.4, width: side, height: side)] : [],
                sceneLabels: [SceneLabel(label, confidence: 0.9)], featureVector: print,
                textRegionCount: 0, textRegionCoverage: writing
            ))
        }
        let decisions = CoreDedupePolicy.run(
            assets: assets, sessions: [], signals: Dictionary(uniqueKeysWithValues: signals),
            configuration: configuration
        ).decisions.filter { $0.assetID.hasPrefix("sent") && $0.disposition != .available }
        return Dictionary(grouping: decisions, by: \.disposition).mapValues(\.count)
    }

    @Test("One more photograph of their own takes nobody's picture out", arguments: 0...40)
    func aFewOfTheirOwn(own: Int) {
        guard !RuleSwitches.isDisabled("foreign.enough") else { return }
        #expect(Self.refused(own: own) == [:])
    }

    @Test("Many of their own make the name a rule")
    func manyOfTheirOwn() {
        guard !RuleSwitches.isDisabled("wall.probedForeign"),
              !RuleSwitches.isDisabled("wall.savedImage"),
              !RuleSwitches.isDisabled("wall.evidenceArmsTheNorm") else { return }
        #expect(Self.refused(own: 60) == [.junk(reason: .savedImage): 30])
    }

    @Test("A bride sent through a chat is held to the bar everybody is held to")
    func aFace() {
        guard !RuleSwitches.isDisabled("lost.once"), !RuleSwitches.isDisabled("foreign.enough")
        else { return }
        for sure in [0.76, 0.86, 0.92] {
            #expect(Self.refused(own: 20, configuration: Self.probe(sure: sure)) == [:])
        }
        #expect(
            Self.refused(own: 20, configuration: Self.probe(sure: 0.95))
                == [.junk(reason: .learnedJunk): 30],
            "sure is sure, and the missing name bears it out"
        )
    }

    @Test("Without a clear face, or with writing, a screen or a paper, it still counts twice")
    func anythingElse() {
        guard !RuleSwitches.isDisabled("wall.noCameraTier") else { return }
        let sure = Self.probe(sure: 0.86)
        let junk: [AssetDisposition: Int] = [.junk(reason: .learnedJunk): 30]
        #expect(Self.refused(own: 20, configuration: sure, face: 0) == junk)
        #expect(Self.refused(own: 20, configuration: sure, face: 0.004) == junk)
        #expect(Self.refused(own: 20, configuration: sure, writing: 0.5) == junk)
        #expect(Self.refused(own: 20, configuration: sure, label: "television") == junk)
        #expect(Self.refused(own: 20, configuration: sure, label: "document") == junk)
        #expect(Self.refused(own: 20, configuration: sure, media: .video) == junk)
        #expect(Self.refused(own: 60, configuration: sure) == junk, "there the name is a rule")
    }
}
