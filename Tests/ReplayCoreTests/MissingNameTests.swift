import Foundation
import Testing

@testable import ReplayCore

/// Whoever gets the family's pictures through a chat has pictures without a camera's name.
/// The photographs of their own beside them do not make that name a rule while clearly more
/// were sent, and where it is no rule it counts once against a face, not twice.
@Suite("A missing camera's name")
struct MissingNameTests {

    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// So many photographs of the reader's own, so many that others sent, a day apart, and
    /// so many of which nobody has asked yet who took them.
    private static func library(
        own: Int, sent: Int, unread: Int = 0, media: MediaType = .photo
    ) -> [AssetRecord] {
        func record(
            _ name: String, day: Int, _ media: MediaType, long: Int, signed: Bool?
        ) -> AssetRecord {
            AssetRecord(
                stableID: name, creationDate: start.addingTimeInterval(Double(day) * 86_400),
                mediaType: media, pixelWidth: long, pixelHeight: long * 3 / 4,
                hasCameraMetadata: signed
            )
        }
        var assets: [AssetRecord] = []
        for day in 0..<own {
            assets.append(record("own-\(day)", day: day, .photo, long: 4032, signed: true))
        }
        for day in 200..<(200 + sent) {
            assets.append(record("sent-\(day)", day: day, media, long: 1600, signed: false))
        }
        for day in 600..<(600 + unread) {
            assets.append(record("unread-\(day)", day: day, .photo, long: 4032, signed: nil))
        }
        return assets
    }

    private static let printLength = 512

    /// A junk probe that reads nothing but the camera's name, and is so sure without one.
    private static func probe(sure: Double) -> TuningConfiguration {
        var configuration = TuningConfiguration.default
        var weights = [Double](repeating: 0, count: printLength + 11)
        weights[weights.count - 1] = -8
        configuration.junkProbe = JunkProbe(weights: weights, bias: log(sure / (1 - sure)))
        return configuration
    }

    /// How many of those that were sent are refused, and why.
    private static func refused(
        own: Int, sent: Int = 100, unread: Int = 0,
        configuration: TuningConfiguration = .default, media: MediaType = .photo,
        face: Double = 0.04, writing: Double = 0, label: String = "wedding"
    ) -> [AssetDisposition: Int] {
        let assets = library(own: own, sent: sent, unread: unread, media: media)
        let side = face.squareRoot()
        let signals = assets.enumerated().map { place, asset in
            var print = [Double](repeating: 0, count: printLength)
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

    @Test("Where hundreds were sent, no number of their own is a cliff", arguments: [41, 60, 100])
    func hundredsWereSent(own: Int) {
        guard !RuleSwitches.isDisabled("foreign.enough") else { return }
        #expect(Self.refused(own: own, sent: 300) == [:])
    }

    private static var refusesSavedPictures: Bool {
        !RuleSwitches.isDisabled("wall.probedForeign")
            && !RuleSwitches.isDisabled("wall.savedImage")
            && !RuleSwitches.isDisabled("wall.evidenceArmsTheNorm")
    }

    @Test(
        "Landscapes saved beside as many photographs of their own stay out",
        arguments: [(20, 15), (30, 15), (30, 30), (40, 30), (60, 30)]
    )
    func asManyOfTheirOwn(own: Int, saved: Int) {
        guard Self.refusesSavedPictures else { return }
        #expect(
            Self.refused(own: own, sent: saved, face: 0, label: "mountain")
                == [.junk(reason: .savedImage): saved]
        )
    }

    @Test("Landscapes and things without a name stay out however many were sent")
    func nobodyInIt() {
        guard Self.refusesSavedPictures else { return }
        let refused: [AssetDisposition: Int] = [.junk(reason: .savedImage): 300]
        #expect(Self.refused(own: 41, sent: 300, face: 0, label: "mountain") == refused)
        #expect(Self.refused(own: 41, sent: 300, face: 0, label: "people") == [:])
    }

    @Test("Photographs nobody has read yet are not taken for sent ones")
    func mostAreUnread() {
        guard Self.refusesSavedPictures else { return }
        #expect(
            Self.refused(own: 20, sent: 100, unread: 100) == [.junk(reason: .savedImage): 100]
        )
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
                == [.junk(reason: .learnedJunk): 100],
            "sure is sure, and the missing name bears it out"
        )
    }

    @Test("Without a clear face, or with writing, a screen or a paper, it still counts twice")
    func anythingElse() {
        guard !RuleSwitches.isDisabled("wall.noCameraTier") else { return }
        let sure = Self.probe(sure: 0.86)
        let junk: [AssetDisposition: Int] = [.junk(reason: .learnedJunk): 100]
        #expect(Self.refused(own: 20, configuration: sure, face: 0) == junk)
        #expect(Self.refused(own: 20, configuration: sure, face: 0.004) == junk)
        #expect(Self.refused(own: 20, configuration: sure, writing: 0.5) == junk)
        #expect(Self.refused(own: 20, configuration: sure, label: "television") == junk)
        #expect(Self.refused(own: 20, configuration: sure, label: "document") == junk)
        #expect(Self.refused(own: 20, configuration: sure, media: .video) == junk)
        #expect(
            Self.refused(own: 60, sent: 30, configuration: sure)
                == [.junk(reason: .learnedJunk): 30], "there the name is a rule"
        )
    }
}
