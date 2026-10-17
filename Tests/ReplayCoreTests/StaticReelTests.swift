import Foundation
import Testing
@testable import ReplayCore

/// "Stanford, no regrets" shipped as storefront slot four: seven takes of
/// two students rehearsing against one beige wall, one face per clip, every
/// clip on its own page. Membership was right to keep the session (the
/// camera never stopped) and the clips own their pages by the owner's own
/// law — so ranking prices the shape instead. These pin the signature the
/// price is keyed on.
struct StaticReelTests {
    private func clip(_ id: String, minute: Int) -> AssetRecord {
        AssetRecord(
            stableID: id,
            creationDate: Date(timeIntervalSince1970: 1_754_800_000 + Double(minute * 60)),
            mediaType: .video,
            duration: 8,
            pixelWidth: 2160,
            pixelHeight: 3840
        )
    }

    private func face(
        _ id: String, x: Double, y: Double, w: Double
    ) -> VisionSignals {
        VisionSignals(
            assetID: id,
            aestheticScore: 0.6,
            faceRects: [NormalizedRect(x: x, y: y, width: w, height: w * 1.2)]
        )
    }

    @Test
    func sevenTakesOfOneWallReadAsOneFraming() {
        // The rehearsal wall: the face sits in the same fifth of the frame,
        // take after take.
        let pool = (0..<7).map { clip("take-\($0)", minute: $0) }
        let signals = Dictionary(uniqueKeysWithValues: (0..<7).map {
            ("take-\($0)", face("take-\($0)", x: 0.4, y: 0.2, w: 0.18))
        })
        let spread = PostCandidateGenerator.framingSpread(pool, signals: signals)
        #expect(spread != nil)
        #expect(spread! < TuningConfiguration.default.retakeFaceRectSpread)
    }

    @Test
    func aGameReelIsNotOneFraming() {
        // Eight clips of a football game: the subject moves through the
        // frame, near and far. The spread carries the difference.
        let pool = (0..<8).map { clip("game-\($0)", minute: $0 * 5) }
        let positions: [(Double, Double, Double)] = [
            (0.1, 0.1, 0.05), (0.7, 0.4, 0.22), (0.3, 0.6, 0.08),
            (0.8, 0.2, 0.15), (0.2, 0.3, 0.30), (0.5, 0.7, 0.06),
            (0.6, 0.1, 0.12), (0.05, 0.5, 0.25)
        ]
        let signals = Dictionary(uniqueKeysWithValues: pool.indices.map {
            ("game-\($0)", face("game-\($0)",
                               x: positions[$0].0,
                               y: positions[$0].1,
                               w: positions[$0].2))
        })
        let spread = PostCandidateGenerator.framingSpread(pool, signals: signals)
        if let spread {
            #expect(spread >= TuningConfiguration.default.retakeFaceRectSpread)
        }
    }

    @Test
    func aCrowdSceneIsNotTheShapeAtAll() {
        // Multiple faces per frame — a concert, a group — is nil, not a low
        // spread: the signature is one face filmed over and over.
        let pool = (0..<6).map { clip("crowd-\($0)", minute: $0) }
        let signals = Dictionary(uniqueKeysWithValues: pool.indices.map { i in
            ("crowd-\(i)", VisionSignals(
                assetID: "crowd-\(i)",
                aestheticScore: 0.6,
                faceRects: [
                    NormalizedRect(x: 0.2, y: 0.2, width: 0.1, height: 0.12),
                    NormalizedRect(x: 0.6, y: 0.3, width: 0.1, height: 0.12)
                ]
            ))
        })
        #expect(
            PostCandidateGenerator.framingSpread(pool, signals: signals) == nil
        )
    }
}
