import Foundation
import Testing

@testable import ReplayCore

/// G0, G8 AND G9 — the leftover law, the footnotes bar and the schnitzel class.
///
/// The defect these were written for, measured on his live queue on 0821: the
/// concert of 2025-07-09 was ONE night of 33 shipped frames and it shipped
/// TWICE, once as the outing's own telling (14 frames) and once as
/// `day:2025-07-09:footnotes` wearing the night's leftovers (19 frames, eleven
/// of them clips), the two interleaving in time. Thirteen of 103 posts were
/// bags like it, and the schnitzel — a plate, no faces, aesthetic 0.696,
/// Vision's own utility flag FALSE — shipped inside one.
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

    // MARK: - G0, the pool

    /// THE LEVI'S DOUBLE, in miniature. One day, one cluster holding half of
    /// it, and the half nobody claimed. The loose frames join the telling's
    /// draw pool BEFORE the draw, so the telling takes the best of the whole
    /// day and there is no second post about that day to make.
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

    /// A DEFERRAL IS WAITING, NOT LOOSE. A frame another cohesive cluster
    /// holds — including one the compute ceiling held back from generation —
    /// is never spent as somebody else's pool frame.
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

    /// THE NEAREST TELLING ON THE CLOCK TAKES IT. A day with two outings has
    /// two hosts, and a loose frame belongs to whichever the shutter puts it
    /// next to. No place lookup, no semantics.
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

    /// A DAY WITH NO TELLING KEEPS ITS LOOSE FRAMES LOOSE. Pooling is what a
    /// telling does; where there is none there is nothing to pool into, and
    /// the bag path (at the G8 bar) is still that day's only chance.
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

    // MARK: - G9, the schnitzel class

    /// THE CASE ITSELF, with its measured signals: a plate of schnitzel, no
    /// faces, three top labels TIED at 0.273 of which exactly one — the
    /// `tableware` the curated domestic list already held — would have been
    /// read had `sceneLabels.first` sorted differently. The frame's own top
    /// labels decide now, so the sort order of three equal numbers cannot
    /// acquit it.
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

    /// LIFE SPARES IT. The identical plate with two people at the table is a
    /// restaurant dinner, and it ships. This is the generality clause: the
    /// rule may not learn "food is junk".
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

    /// AND MERCY STANDS. A favourite is the owner speaking, and he outranks
    /// every detector in the file — the beautiful solo food shot ships.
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

    /// A PEOPLE-LED FRAME IS NEVER CLAIMED BY THE VOCABULARY BENEATH IT. Half
    /// the label mass is `people` + `adult`, so the `wood_processed` under
    /// them never speaks — which is the whole reason the top set is read off
    /// the frame's own distribution rather than off a fixed depth.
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

    // MARK: - G8, the footnotes bar

    /// A BAG OF NOBODY IS A CONTACT SHEET. Three frames, no faces anywhere:
    /// the day gets no post rather than a grid of nothing.
    @Test
    func aBagWithNoLifeIsRefused() {
        let built = (0..<3).map { frame("dead-\($0)", minute: Double($0) * 40, faces: 0) }
        let admitted = PostCandidateGenerator.bagAdmits(
            built.map(\.0), context: context(built)
        )
        #expect(admitted.isEmpty != RuleSwitches.isDisabled("gen.dayPoolsItsFrames"))
    }

    /// AND A BAG IS NEVER ONE OF THE BIGGEST POSTS IN THE FEED. The nineteen
    /// frames that opened his July draw down to the ceiling, best first.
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
        // …and it comes back in the order it was given, never re-sorted by
        // quality: a bag is still read in the order the day happened.
        #expect(admitted == admitted.sorted { $0.creationDate < $1.creationDate })
    }

    // MARK: - G6, the opener is chosen

    /// A CARD NEVER OPENS A POST THAT HAS A PERSON IN IT. The day starts with
    /// a beautifully exposed sign and ends with the photograph of his friends;
    /// the opener used to be whichever came first on the clock.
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
        // ROTATION ONLY: everything else stays where the archetype put it.
        #expect(opened?.count == 2)
        #expect(Set(opened?.map(\.stableID) ?? []) == ["sign", "friends"])
    }

    /// AND AMONG PEOPLED FRAMES, THE ONE WITH THE MOST LIFE IN IT. Three
    /// faces at real size beat one, whatever the clock says.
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

    // MARK: - G5, the re-take of one song

    /// A NIGHT AT A SHOW IS FILMED THE WAY A NIGHT AT A SHOW IS FILMED: lift
    /// the phone, nine seconds, put it down, lift it again for the same
    /// chorus. Every one of those is an alive clip of an experience, so every
    /// ladder in the file seats all of them and the reader gets one song five
    /// times. Inside a sitting gap of a clip already seated, a clip is a
    /// re-take and goes back to the pool.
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
        // The longer of the two re-takes keeps the seat; the next song is a
        // separate seat, because the rule is greedy around what it already
        // shows rather than a chain over the whole night.
        #expect(kept.map(\.stableID) == ["clip-1", "clip-2"])
    }

    /// AND THE PINNED ANCHOR IS NEVER CUT. The occasion's longest deliberate
    /// recording is chosen before any cap runs, and this rule may not overrule
    /// that choice.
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

    /// THE ROLLUP KEEPS ITS OWN FLOORS. "March, loose ends" exists because
    /// eleven months on the real roll held exactly one stray and threw it
    /// away; holding it to the day bar cost the commuter-year corpus a third
    /// of its feed. It pays the junk bar and nothing else.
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
