import Foundation
import Testing

@testable import ReplayCore

/// The last look at a finished post beside what its day left over: which picture
/// opens it, which ones have the seats, and which page is not worth a swipe.
@Suite("The best pictures get the seats")
struct BestSeatsTests {
    private struct Frame {
        var id: String
        var minute: Double
        var worth: Double
        var axis: Int
        var tilt = 0.0
        var faces = 0
        var label: String?
        var latitude: Double? = 38.70
        var clip = false
        /// How wide and high each face is, of the whole picture.
        var side = 0.25

        var vector: [Double] {
            var vector = [Double](repeating: 0, count: 64)
            vector[axis % 64] = cos(tilt)
            vector[(axis + 1) % 64] = sin(tilt)
            return vector
        }
    }

    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// One post, the pictures its day left over, and a library around them large
    /// enough to have bars of its own. Left over and not offered means that a wall
    /// turned them away.
    ///
    /// - Parameter usual: how large faces are in the rest of the library.
    private func told(
        _ post: [Frame], left: [Frame] = [], offered: Bool = true, usual: Double = 0.25
    ) -> (ids: [String], outcome: FeedRanker.BestSeats) {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        var worth: [String: Double] = [:]
        func add(_ f: Frame) {
            assets.append(AssetRecord(
                stableID: f.id, creationDate: start.addingTimeInterval(f.minute * 60),
                coordinate: f.latitude.map { Coordinate(latitude: $0, longitude: -9.14) },
                mediaType: f.clip ? .video : .photo, duration: f.clip ? 8 : 0,
                pixelWidth: 3_024, pixelHeight: 4_032, hasCameraMetadata: true
            ))
            signals[f.id] = VisionSignals(
                assetID: f.id, aestheticScore: 0.6,
                faceRects: (0..<f.faces).map {
                    NormalizedRect(
                        x: 0.05 + Double($0) * 0.3, y: 0.3, width: f.side, height: f.side
                    )
                },
                sceneLabels: [SceneLabel(f.label ?? "outdoor", confidence: 0.8)],
                featureVector: f.vector
            )
            worth[f.id] = f.worth
        }
        (post + left).forEach(add)
        for k in 0..<40 {
            let minute = Double(k + 1) * 4_320
            let worth = 0.5 + Double(k % 10) / 25
            add(Frame(
                id: "other-\(k)", minute: minute, worth: worth,
                axis: 20 + k % 40, tilt: Double(k) * 0.03, faces: k % 2, side: usual
            ))
        }
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        var prepared = [seat("the-day", post.map(\.id))]
        for k in stride(from: 0, to: 36, by: 4) {
            let ids = (k..<k + 4).map { "other-\($0)" }
            prepared.append(seat("n\(k)", ids))
        }
        let context = RankingContext(
            assets: assets, signals: signals, clusters: [],
            referenceDate: start.addingTimeInterval(86_400 * 400), deviceTimeZone: .gmt,
            eventOfAsset: Dictionary(
                uniqueKeysWithValues: (post + left).map { ($0.id, "one-day") }
            ),
            worthByID: worth, offered: Set((offered ? post + left : post).map(\.id))
        )
        var descriptors = prepared.map {
            FeedRanker.storyDescriptor(
                assetIDs: $0.spec.orderedAssetIDs, lens: .day,
                assetsByID: byID, signals: signals
            )
        }
        var sets = prepared.map { Set($0.spec.orderedAssetIDs) }
        var recipes = prepared.map { $0.spec.orderedAssetIDs.joined() }
        let outcome = FeedRanker.seatTheBest(
            selected: Array(prepared.indices), prepared: &prepared,
            descriptors: &descriptors, candidateAssetSets: &sets,
            candidateRecipes: &recipes, assetsByID: byID, looseBar: 0.7, postBar: 0.6,
            pageLaw: PageLaw(assetsByID: byID), context: context
        )
        return (prepared[0].spec.orderedAssetIDs, outcome)
    }

    private func seat(_ name: String, _ ids: [String]) -> PreparedPost {
        let inputs = CaptionInputs(
            startDate: start, endDate: start, season: .autumn, assetCount: ids.count
        )
        var spec = PostSpec(
            id: "post:\(name)", archetype: .photoDump, orderedAssetIDs: ids,
            cropRects: [:], headline: name, subhead: name, trackID: "t", seed: 1,
            provenance: PostProvenance(
                lens: .day, clusterID: "day:\(name)", candidateID: name
            ),
            cohesionScore: 0.8, captionInputs: inputs
        )
        spec.layout = .carousel
        return PreparedPost(
            candidate: PostCandidate(
                id: name, clusterID: "day:\(name)", lens: .day, archetype: .photoDump,
                orderedAssetIDs: ids, cropHints: [:], captionInputs: inputs,
                musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
                cohesionScore: 0.8, noveltySeed: 1
            ),
            spec: spec,
            musicMatch: MusicMatch(
                track: MusicTrack(
                    id: "t", filename: "t.m4a", moodTags: [], bpm: 100,
                    energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
                ),
                distance: 0, topMatches: []
            )
        )
    }

    private var walk: [Frame] {
        [
            Frame(id: "couple", minute: 0, worth: 0.85, axis: 0, faces: 2),
            Frame(id: "river", minute: 40, worth: 0.75, axis: 3),
            Frame(id: "trunk", minute: 80, worth: 0.50, axis: 6),
        ]
    }

    // MARK: - Seats

    @Test("A portrait no post shows takes the seat of the plainest view")
    func thePortraitComesIn() {
        let portrait = Frame(id: "portrait", minute: 60, worth: 0.80, axis: 9, faces: 1)
        let result = told(walk, left: [portrait])
        #expect(result.ids == ["couple", "river", "portrait"])
        #expect(result.outcome.seats == 1)
        // What was never offered stays out, however good it is.
        #expect(told(walk, left: [portrait], offered: false).ids == walk.map(\.id))
    }

    @Test("A picture that is only a little better, or shows the opener again, does not")
    func theSeatIsKept() {
        let meadow = Frame(id: "meadow", minute: 60, worth: 0.58, axis: 9)
        #expect(told(walk, left: [meadow]).ids == walk.map(\.id))
        let again = Frame(
            id: "again", minute: 60, worth: 0.84, axis: 0, tilt: 0.3, faces: 2
        )
        #expect(told(walk, left: [again]).ids == walk.map(\.id))
    }

    @Test("A face pressed into the lens gives its seat to two people before the same view")
    func theLensGivesWay() {
        // On other pages faces are a tenth of the picture across, here nearly all of it.
        var day = walk
        day[2] = Frame(id: "nose", minute: 80, worth: 0.60, axis: 6, faces: 1, side: 0.9)
        let others = Frame(
            id: "the others", minute: 2, worth: 0.80, axis: 0, tilt: 0.5, faces: 2
        )
        #expect(told(day, left: [others], usual: 0.1).ids == ["couple", "the others", "river"])
        // Only the face in the lens gives way to that, no view.
        #expect(told(walk, left: [others], usual: 0.1).ids == walk.map(\.id))
        var alone = others
        alone.faces = 1
        #expect(told(day, left: [alone], usual: 0.1).ids == day.map(\.id))
    }

    @Test("A picture that is a post alone gets the others who were there")
    func theLoneOneGetsCompany() {
        let three = Frame(id: "three", minute: 0, worth: 0.80, axis: 0, faces: 2)
        let table = Frame(id: "table", minute: 4, worth: 0.71, axis: 5, faces: 3)
        let result = told([three], left: [table])
        #expect(result.ids == ["three", "table"])
        #expect(result.outcome.pairs == [0])

        var others = [table, table, table, table, table]
        others[0].minute = 45
        others[1].worth = 0.55
        others[2].faces = 0
        others[3].faces = 2
        others[4].clip = true
        for other in others { #expect(told([three], left: [other]).ids == ["three"]) }
        let view = Frame(id: "view", minute: 0, worth: 0.80, axis: 0)
        #expect(told([view], left: [table]).ids == ["view"])
    }

    @Test("A fourth picture of one sitting takes the place of one of the three")
    func oneSittingKeepsThree() {
        let day = [
            Frame(id: "couple", minute: 0, worth: 0.85, axis: 0, faces: 2),
            Frame(id: "trunk", minute: 40, worth: 0.45, axis: 3),
            Frame(id: "bank", minute: 80, worth: 0.60, axis: 6),
            Frame(id: "quay", minute: 82, worth: 0.55, axis: 9),
            Frame(id: "boat", minute: 84, worth: 0.60, axis: 12),
        ]
        let portrait = Frame(id: "portrait", minute: 83, worth: 0.80, axis: 15, faces: 1)
        #expect(
            told(day, left: [portrait]).ids == ["couple", "trunk", "bank", "portrait", "boat"]
        )
        // An hour later it is no part of that sitting, and the plainest one goes.
        let later = Frame(id: "portrait", minute: 144, worth: 0.80, axis: 15, faces: 1)
        #expect(
            told(day, left: [later]).ids == ["couple", "bank", "quay", "boat", "portrait"]
        )
    }

    @Test("Ten portraits of one person do not push the day out of its post")
    func varietyStays() {
        let day = [
            Frame(id: "couple", minute: 0, worth: 0.85, axis: 0, faces: 2),
            Frame(id: "river", minute: 40, worth: 0.50, axis: 3),
            Frame(id: "trunk", minute: 80, worth: 0.50, axis: 6),
            Frame(id: "gate", minute: 120, worth: 0.50, axis: 9),
            Frame(id: "tram", minute: 160, worth: 0.50, axis: 12),
            Frame(id: "bridge", minute: 200, worth: 0.50, axis: 15),
        ]
        let portraits = (0..<10).map { k in
            Frame(
                id: "portrait-\(k)", minute: Double(20 + k * 18), worth: 0.80,
                axis: 20 + k * 3, faces: 1
            )
        }
        let kept = told(day, left: portraits).ids
        #expect(kept.count == day.count)
        #expect(kept.first == "couple")
        #expect(kept.count { $0.hasPrefix("portrait") } == 3, "\(kept)")
    }

    // MARK: - The opener

    @Test("A post opens on the best take of its first moment")
    func theBetterTakeOpens() {
        var day = walk
        day[0].worth = 0.60
        let better = Frame(
            id: "better", minute: 0.5, worth: 0.85, axis: 0, tilt: 0.55, faces: 2
        )
        let result = told(day, left: [better])
        #expect(result.ids == ["better", "river", "trunk"])
        #expect(result.outcome.covers == 1)
    }

    @Test("An hour later, or with somebody else in it, it is no take of that moment")
    func anotherMomentDoesNotOpen() {
        var day = walk
        day[0].worth = 0.60
        let later = Frame(
            id: "later", minute: 60, worth: 0.85, axis: 0, tilt: 0.3, faces: 2
        )
        #expect(told(day, left: [later]).ids.first == "couple")
        let company = Frame(
            id: "company", minute: 0.5, worth: 0.85, axis: 0, tilt: 0.55, faces: 3
        )
        #expect(told(day, left: [company]).ids.first == "couple")
    }

    // MARK: - The last page

    private func evening(_ last: Frame) -> [Frame] {
        [
            Frame(id: "couple", minute: 0, worth: 0.85, axis: 0, faces: 2),
            Frame(id: "river", minute: 40, worth: 0.75, axis: 3),
            Frame(id: "square", minute: 80, worth: 0.75, axis: 6),
            Frame(id: "table", minute: 120, worth: 0.75, axis: 9, faces: 1),
            Frame(id: "gate", minute: 140, worth: 0.75, axis: 15),
            last,
        ]
    }

    @Test("A story does not end on the least of its pictures alone on a page")
    func theTrunkGoes() {
        let trunk = Frame(id: "trunk", minute: 150, worth: 0.55, axis: 12)
        let result = told(evening(trunk))
        #expect(result.ids == ["couple", "river", "square", "table", "gate"])
        #expect(result.outcome.pages == 1)
    }

    @Test("An ending that is good, alive or from another part of the town stays")
    func theEndingStays() {
        let endings = [
            Frame(id: "sunset", minute: 150, worth: 0.70, axis: 12),
            Frame(id: "gull", minute: 150, worth: 0.55, axis: 12, label: "animal"),
            Frame(id: "bridge", minute: 150, worth: 0.55, axis: 12, latitude: 38.72),
        ]
        for ending in endings {
            #expect(told(evening(ending)).ids.last == ending.id)
        }
    }

    @Test("A plain clip after one strong picture is a page fewer")
    func thePairIsOne() {
        let couple = Frame(id: "couple", minute: 0, worth: 0.85, axis: 0, faces: 2)
        let plain = Frame(id: "plain", minute: 40, worth: 0.20, axis: 3, clip: true)
        #expect(told([couple, plain]).ids == ["couple"])
    }

    @Test("Not where the first is no post by itself, or only the clip knows the place")
    func thePairStays() {
        var couple = Frame(id: "couple", minute: 0, worth: 0.50, axis: 0, faces: 2)
        let plain = Frame(id: "plain", minute: 40, worth: 0.20, axis: 3, clip: true)
        #expect(told([couple, plain]).ids == ["couple", "plain"])
        couple.worth = 0.85
        couple.latitude = nil
        #expect(told([couple, plain]).ids == ["couple", "plain"])
    }
}
