import Foundation
import Testing

@testable import ReplayCore

/// Two good pictures of one moment are one post of two pages, and two scraps are not.
@Suite("Two good pictures")
struct GoodPairTests {
    private static func isGoodPair(
        worth: (Double, Double) = (0.8, 0.7), minutes: Double = 10,
        faces: (Int, Int) = (1, 2), angle: Double = 0.55, clip: Bool = false
    ) -> Bool {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let pool = [
            AssetRecord(stableID: "one", creationDate: start),
            AssetRecord(
                stableID: "other", creationDate: start.addingTimeInterval(minutes * 60),
                mediaType: clip ? .video : .photo, duration: clip ? 8 : 0
            ),
        ]
        func signal(_ id: String, _ count: Int, _ turn: Double) -> VisionSignals {
            var vector = [Double](repeating: 0, count: 64)
            vector[0] = cos(turn)
            vector[1] = sin(turn)
            return VisionSignals(
                assetID: id, aestheticScore: 0.7,
                faceRects: (0..<count).map {
                    NormalizedRect(x: 0.1 + Double($0) * 0.3, y: 0.3, width: 0.2, height: 0.2)
                },
                featureVector: vector
            )
        }
        var context = PostGenerationContext(
            assets: pool,
            signals: [
                "one": signal("one", faces.0, 0), "other": signal("other", faces.1, angle),
            ],
            deviceTimeZone: .gmt
        )
        context.worthinessByID = ["one": worth.0, "other": worth.1]
        return PostCandidateGenerator.isGoodPair(pool, context: context)
    }

    @Test("Two pictures worth a page each, minutes apart and different, are a post")
    func twoGoodPictures() {
        #expect(Self.isGoodPair())
        // The same person in another scene is as different as somebody new.
        #expect(Self.isGoodPair(faces: (1, 1), angle: 0.9))
    }

    @Test("Two scraps, one look twice, one sitting or two halves of a day are not")
    func notAPair() {
        #expect(!Self.isGoodPair(worth: (0.8, 0.5)))
        #expect(!Self.isGoodPair(faces: (1, 1), angle: 0.4))
        #expect(!Self.isGoodPair(minutes: 1))
        #expect(!Self.isGoodPair(minutes: 9 * 60))
        #expect(!Self.isGoodPair(faces: (0, 1)))
        #expect(!Self.isGoodPair(clip: true))
    }

    @Test("Without the interest head no pair is good")
    func noHead() {
        #expect(!Self.isGoodPair(worth: (0, 0)))
    }
}
