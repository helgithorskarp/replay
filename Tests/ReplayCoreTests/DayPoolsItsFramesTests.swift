import Foundation
import Testing

@testable import ReplayCore

/// The leftover rule, the footnotes bar and solo food shots. A day with one outing must
/// not ship twice, once as the outing and again as a bag of its leftovers.
@Suite("The day pools its frames")
struct DayPoolsItsFramesTests {

    private static let epoch = Date(timeIntervalSince1970: 1_720_000_000)

    /// A frame at `minute`, optionally with faces and a scene vocabulary.
    private func frame(
        _ id: String,
        minute: Double,
        faces: Int = 1,
        labels: [SceneLabel] = [SceneLabel("outdoor", confidence: 0.9)],
        favourite: Bool = false
    ) -> (AssetRecord, VisionSignals) {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Self.epoch.addingTimeInterval(minute * 60)
        )
        asset.pixelWidth = 3024
        asset.pixelHeight = 4032
        asset.hasCameraMetadata = true
        asset.isFavorite = favourite
        var vector = [Double](repeating: 0, count: 32)
        vector[Int(minute) % 32] = 1
        let signal = VisionSignals(
            assetID: id,
            aestheticScore: 0.7,
            faceRects: (0..<faces).map {
                NormalizedRect(
                    x: 0.1 + 0.05 * Double($0), y: 0.4, width: 0.3, height: 0.3
                )
            },
            sceneLabels: labels,
            featureVector: vector
        )
        return (asset, signal)
    }

    private func context(
        _ built: [(AssetRecord, VisionSignals)]
    ) -> PostGenerationContext {
        var signals: [String: VisionSignals] = [:]
        for (_, signal) in built { signals[signal.assetID] = signal }
        return PostGenerationContext(
            assets: built.map(\.0),
            signals: signals,
            configuration: .default
        )
    }

    // MARK: - the pool

    /// One day, one cluster holding half of it. Loose frames join the telling's draw pool
    /// before the draw, so no second post about the day exists.
    @Test
    func looseFramesOfATellingsOwnDayJoinItsPool() {
        let built = (0..<12).map { frame("f-\($0)", minute: Double($0) * 7) }
        let claimed = (0..<6).map { "f-\($0)" }
        let cluster = ClusterCandidate(
            id: "outing:night",
            assetIDs: claimed,
            lens: .outing,
            confidence: 0.9,
            features: ClusterFeatures()
        )
        let pooled = PostCandidateGenerator.poolLooseDayFrames(
            [cluster], claimedElsewhere: [], context: context(built)
        )
        #expect(pooled.count == 1)
        if RuleSwitches.isDisabled("gen.dayPoolsItsFrames") {
            #expect(pooled[0].assetIDs == claimed)
        } else {
            #expect(
                Set(pooled[0].assetIDs) == Set(built.map(\.0.stableID)),
                "the day did not pool: \(pooled[0].assetIDs)"
            )
        }
    }

    /// A frame another cohesive cluster holds, including one held back by the compute
    /// ceiling, is waiting and is never pooled elsewhere.
    @Test
    func aFrameAnotherClusterClaimsIsNotLoose() {
        let built = (0..<12).map { frame("f-\($0)", minute: Double($0) * 7) }
        let cluster = ClusterCandidate(
            id: "outing:night",
            assetIDs: (0..<6).map { "f-\($0)" },
            lens: .outing,
            confidence: 0.9,
            features: ClusterFeatures()
        )
        let pooled = PostCandidateGenerator.poolLooseDayFrames(
            [cluster],
            claimedElsewhere: Set((6..<12).map { "f-\($0)" }),
            context: context(built)
        )
        #expect(pooled[0].assetIDs == cluster.assetIDs)
    }

    /// A day with two outings has two hosts; a loose frame goes to the nearer on the clock.
    @Test
    func theNearestTellingOnTheClockTakesTheFrame() {
        var built = (0..<4).map { frame("morning-\($0)", minute: Double($0) * 5) }
        built += (0..<4).map { frame("evening-\($0)", minute: 600 + Double($0) * 5) }
        built.append(frame("stray", minute: 590))
        let morning = ClusterCandidate(
            id: "outing:a", assetIDs: (0..<4).map { "morning-\($0)" },
            lens: .outing, confidence: 0.9, features: ClusterFeatures()
        )
        let evening = ClusterCandidate(
            id: "outing:b", assetIDs: (0..<4).map { "evening-\($0)" },
            lens: .outing, confidence: 0.9, features: ClusterFeatures()
        )
        let pooled = PostCandidateGenerator.poolLooseDayFrames(
            [morning, evening], claimedElsewhere: [], context: context(built)
        )
        guard !RuleSwitches.isDisabled("gen.dayPoolsItsFrames") else { return }
        #expect(!pooled[0].assetIDs.contains("stray"), "the morning took it")
        #expect(pooled[1].assetIDs.contains("stray"))
    }

    /// A day with no telling keeps its loose frames, and the bag path is its only chance.
    @Test
    func anUntoldDayPoolsNothing() {
        let built = (0..<4).map { frame("today-\($0)", minute: Double($0) * 5) }
        let elsewhere = [frame("other", minute: 60 * 24 * 3)]
        let cluster = ClusterCandidate(
            id: "outing:other", assetIDs: ["other"],
            lens: .outing, confidence: 0.9, features: ClusterFeatures()
        )
        let pooled = PostCandidateGenerator.poolLooseDayFrames(
            [cluster], claimedElsewhere: [], context: context(built + elsewhere)
        )
        #expect(pooled[0].assetIDs == ["other"])
    }

    // MARK: - solo food shots

    /// A plate of food, no faces, with three top labels tied at 0.273 and only `tableware`
    /// on the curated domestic list. The rule reads all the top labels, so sort order among
    /// equal confidences cannot decide.
    @Test
    func theSchnitzelIsUtilityJunk() {
        let plate = frame(
            "schnitzel", minute: 0, faces: 0,
            labels: [
                SceneLabel("utensil", confidence: 0.2733),
                SceneLabel("tableware", confidence: 0.2733),
                SceneLabel("plate", confidence: 0.2732),
                SceneLabel("food", confidence: 0.1142),
                SceneLabel("meat", confidence: 0.1141),
                SceneLabel("sausage", confidence: 0.1135)
            ]
        )
        let ctx = context([plate])
        #expect(
            PostCandidateGenerator.isUtilityJunk(plate.0, context: ctx)
                != RuleSwitches.isDisabled("wall.utilityJunkClass")
        )
    }

    /// The same plate with two people at the table is a restaurant dinner and ships.
    @Test
    func aDinnerWithPeopleShips() {
        let dinner = frame(
            "dinner", minute: 0, faces: 2,
            labels: [
                SceneLabel("utensil", confidence: 0.2733),
                SceneLabel("tableware", confidence: 0.2733),
                SceneLabel("plate", confidence: 0.2732)
            ]
        )
        #expect(
            !PostCandidateGenerator.isUtilityJunk(
                dinner.0, context: context([dinner])
            )
        )
    }

    /// A favourite outranks every detector.
    @Test
    func aFavouritePlateShips() {
        let starred = frame(
            "starred", minute: 0, faces: 0,
            labels: [
                SceneLabel("tableware", confidence: 0.4),
                SceneLabel("food", confidence: 0.3)
            ],
            favourite: true
        )
        #expect(
            !PostCandidateGenerator.isUtilityJunk(
                starred.0, context: context([starred])
            )
        )
    }

    /// A frame led by people is never claimed by the vocabulary beneath. The top set is
    /// read off the frame's own distribution, not a fixed depth.
    @Test
    func utilityWordsBelowTheTopSetDoNotConvict() {
        let signal = VisionSignals(
            assetID: "peopled",
            aestheticScore: 0.8,
            sceneLabels: [
                SceneLabel("people", confidence: 0.93),
                SceneLabel("adult", confidence: 0.92),
                SceneLabel("structure", confidence: 0.82),
                SceneLabel("wood_processed", confidence: 0.81)
            ]
        )
        #expect(!EventWorthiness.topLabelMassIsUtility(signal))
    }

    // MARK: - the footnotes bar

    /// Three frames with no faces make no post.
    @Test
    func aBagWithNoLifeIsRefused() {
        let built = (0..<3).map { frame("dead-\($0)", minute: Double($0) * 40, faces: 0) }
        let admitted = PostCandidateGenerator.bagAdmits(
            built.map(\.0), context: context(built)
        )
        #expect(admitted.isEmpty != RuleSwitches.isDisabled("gen.dayPoolsItsFrames"))
    }

    /// A bag draws down to the ceiling, best first.
    @Test
    func aDayBagNeverExceedsTheModestDraw() {
        let built = (0..<19).map { frame("many-\($0)", minute: Double($0) * 40) }
        let admitted = PostCandidateGenerator.bagAdmits(
            built.map(\.0), context: context(built)
        )
        guard !RuleSwitches.isDisabled("gen.dayPoolsItsFrames") else {
            #expect(admitted.count == 19)
            return
        }
        #expect(admitted.count == PostCandidateGenerator.bagDrawCeiling)
        // It keeps its original order: a bag is read in the order the day happened.
        #expect(admitted == admitted.sorted { $0.creationDate < $1.creationDate })
    }

    // MARK: - the opener is chosen

    /// A sign never opens a post that has a person in it.
    @Test
    func aPeopledFrameOpensAheadOfAPrettierEmptyOne() {
        let sign = frame("sign", minute: 0, faces: 0)
        let friends = frame("friends", minute: 40, faces: 3)
        let built = [sign, friends]
        var context = self.context(built)
        context.pageAnchorEligible = ["sign", "friends"]
        let opened = PostCandidateGenerator.openerFirst(
            built.map(\.0), context: context
        )
        let expected = RuleSwitches.isDisabled("gen.openerIsChosen")
            ? "sign"
            : "friends"
        #expect(opened?.first?.stableID == expected)
        // Rotation only: everything else stays where the archetype put it.
        #expect(opened?.count == 2)
        #expect(Set(opened?.map(\.stableID) ?? []) == ["sign", "friends"])
    }

    /// Among peopled frames the one with the most life in it opens.
    @Test
    func theFullestPeopledFrameOpens() {
        let one = frame("one", minute: 0, faces: 1)
        let crowd = frame("crowd", minute: 20, faces: 4)
        let built = [one, crowd]
        var context = self.context(built)
        context.pageAnchorEligible = ["one", "crowd"]
        let opened = PostCandidateGenerator.openerFirst(
            built.map(\.0), context: context
        )
        guard !RuleSwitches.isDisabled("gen.openerIsChosen") else { return }
        #expect(opened?.first?.stableID == "crowd")
    }

    // MARK: - the re-take of one song

    /// At a show the same song gets filmed several times, and every ladder would seat all
    /// of them. A clip within a sitting gap of a seated clip is a re-take.
    @Test
    func nearInTimeRetakesGoBackToThePool() {
        var built: [(AssetRecord, VisionSignals)] = []
        // Two re-takes of one song, then the next song four minutes later.
        for (index, minute) in [0.0, 0.5, 4.0].enumerated() {
            var pair = frame("clip-\(index)", minute: minute, faces: 1)
            pair.0.mediaType = .video
            pair.0.duration = 8 + Double(index)
            built.append(pair)
        }
        let context = self.context(built)
        let kept = PostCandidateGenerator.cutClipRetakes(
            built.map(\.0), alwaysKeep: [], context: context
        )
        if RuleSwitches.isDisabled("gen.clipRetakeCut") {
            #expect(kept.count == 3)
            return
        }
        // The longer re-take keeps the seat and the next song gets its own: the rule is greedy
        // around what is already shown, not a chain over the whole night.
        #expect(kept.map(\.stableID) == ["clip-1", "clip-2"])
    }

    /// The pinned anchor, the occasion's longest recording, is never cut.
    @Test
    func theAnchorSurvivesTheRetakeCut() {
        var built: [(AssetRecord, VisionSignals)] = []
        for (index, minute) in [0.0, 0.5].enumerated() {
            var pair = frame("clip-\(index)", minute: minute, faces: 1)
            pair.0.mediaType = .video
            pair.0.duration = 8 + Double(index)
            built.append(pair)
        }
        let kept = PostCandidateGenerator.cutClipRetakes(
            built.map(\.0), alwaysKeep: ["clip-0"], context: context(built)
        )
        #expect(kept.contains { $0.stableID == "clip-0" })
    }

    /// A monthly rollup such as "March, loose ends" pays only the junk bar. Held to the day
    /// bar, sparse libraries lose much of their feed.
    @Test
    func aRollupPaysOnlyTheJunkBar() {
        var built = (0..<2).map { frame("stray-\($0)", minute: Double($0) * 4000, faces: 0) }
        built.append(
            frame(
                "receipt", minute: 9000, faces: 0,
                labels: [SceneLabel("receipt", confidence: 0.6)]
            )
        )
        let admitted = PostCandidateGenerator.bagAdmits(
            built.map(\.0), site: .rollup, context: context(built)
        )
        guard !RuleSwitches.isDisabled("wall.utilityJunkClass"),
              !RuleSwitches.isDisabled("gen.dayPoolsItsFrames")
        else { return }
        #expect(admitted.map(\.stableID) == ["stray-0", "stray-1"])
    }
}
