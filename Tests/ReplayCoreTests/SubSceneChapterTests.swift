import Foundation
import Testing
@testable import ReplayCore

/// SUB-SCENE CHAPTERS — his core ask, in his words: "you see all the stuff i
/// took in an old trafford trip, can i break this down to get as many posts as
/// possible making them as good as possible… has to generalize to all
/// camerarolls".
///
/// Measured on his roll before this suite existed: the pipeline's only
/// occasion cut was `timeGapChapters`, a shutter-pause rule. Nine clusters in
/// the whole roll ever reached it and eight of the nine found no cut at all,
/// so his zoo day shipped as ONE 25-frame carousel spanning 09:47 to 19:11.
/// A pause is not the only thing that changes when a day moves on: where you
/// stand moves, what you are looking at changes, and who is in the frame
/// changes. This suite is about a cut that reads all four.
///
/// The bars are never typed. A break has to be real on the LIBRARY's own
/// scale, and then it has to be an outlier on the POOL's own scale — so a
/// uniform pool has no bars to clear and never splits, and a varied one
/// splits where it actually changed.
@Suite(.serialized)
struct SubSceneChapterTests {
    // MARK: - Fixtures

    private static let epoch = Date(timeIntervalSince1970: 1_720_000_000)

    /// A frame. `look` seeds an orthogonal component so two frames of the same
    /// scene are near each other and far from another scene's, exactly the
    /// geometry the 768-d sidecar has on his roll.
    private func frame(
        _ id: String,
        minute: Double,
        scene: Double,
        jitter: Int,
        faces: Int = 1,
        faceArea: Double = 0.04,
        coordinate: Coordinate? = nil
    ) -> (AssetRecord, VisionSignals) {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Self.epoch.addingTimeInterval(minute * 60)
        )
        asset.pixelWidth = 3024
        asset.pixelHeight = 4032
        asset.hasCameraMetadata = true
        asset.coordinate = coordinate
        var vector = [Double](repeating: 0, count: 32)
        vector[0] = scene
        vector[1] = scene * 0.7
        vector[3 + (jitter % 28)] = 0.8
        let side = faceArea.squareRoot()
        let signal = VisionSignals(
            assetID: id,
            aestheticScore: 0.8,
            faceRects: (0..<faces).map { index in
                NormalizedRect(
                    x: 0.1 + 0.05 * Double(index),
                    y: 0.4,
                    width: side,
                    height: side
                )
            },
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)],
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

    /// A day that moved on: three beats, each its own scene, its own patch of
    /// ground and its own cast, separated by the kind of pause a day takes
    /// when it walks somewhere else. Frames inside a beat are 3 minutes apart.
    ///
    /// Nine frames a beat, not seven, and the difference is the pacing law
    /// rather than the seam rule: chapters are capped at roughly one per
    /// `chapterTargetAssets` frames, so a 21-frame pool is allowed two
    /// chapters however many beats it really had. That cap is measured — see
    /// the ceiling comment in `subSceneChapters` for what happened on his roll
    /// without it — so the fixture asks the question at a size where three
    /// chapters are a pacing-legal answer.
    private func threeBeatDay(perBeat: Int = 9) -> [(AssetRecord, VisionSignals)] {
        var built: [(AssetRecord, VisionSignals)] = []
        let beats: [(scene: Double, faces: Int, lat: Double)] = [
            (0.2, 0, 51.00),
            (2.4, 3, 51.02),
            (4.8, 1, 51.05),
        ]
        var minute = 0.0
        for (beatIndex, beat) in beats.enumerated() {
            for index in 0..<perBeat {
                built.append(
                    frame(
                        "b\(beatIndex)-\(index)",
                        minute: minute,
                        scene: beat.scene,
                        jitter: beatIndex * perBeat + index,
                        faces: beat.faces,
                        coordinate: Coordinate(
                            latitude: beat.lat, longitude: -2.29
                        )
                    )
                )
                minute += 3
            }
            minute += 40 // the walk to the next beat
        }
        return built
    }

    // MARK: - The seam rule

    /// The headline behaviour: a day with three real beats becomes three
    /// chapters, not one carousel.
    @Test
    func aDayWithThreeRealBeatsCutsIntoThree() {
        let built = threeBeatDay()
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 12,
            minimum: 4,
            context: context(built)
        )
        #expect(
            chapters.count == 3,
            "expected three beats, got \(chapters.map(\.count))"
        )
    }

    /// THE UNIFORM-POOL LAW. One continuous shoot — same scene, same cast,
    /// same ground, even spacing — has no bars to clear, so it never splits
    /// however many frames it holds. This is what keeps the rule from
    /// shredding a roll that simply kept shooting.
    @Test
    func aUniformShootNeverSplits() {
        var built: [(AssetRecord, VisionSignals)] = []
        for index in 0..<24 {
            built.append(
                frame(
                    "u-\(index)",
                    minute: Double(index) * 3,
                    scene: 0.2,
                    jitter: index,
                    coordinate: Coordinate(latitude: 51.0, longitude: -2.29)
                )
            )
        }
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 12,
            minimum: 4,
            context: context(built)
        )
        #expect(
            chapters.isEmpty || chapters.count == 1,
            "a uniform shoot was cut into \(chapters.map(\.count))"
        )
    }

    /// A pause ALONE is not a seam when nothing else changed. Two halves of
    /// one scene, one patch of ground, one cast, separated by a wait that is
    /// long for the pool but not long by any standard — the coffee break in
    /// the middle of a shoot — stay one chapter.
    @Test
    func aPauseAloneDoesNotCutWhenNothingElseChanged() {
        var built: [(AssetRecord, VisionSignals)] = []
        var minute = 0.0
        for index in 0..<16 {
            built.append(
                frame(
                    "p-\(index)",
                    minute: minute,
                    scene: 0.2,
                    jitter: index,
                    coordinate: Coordinate(latitude: 51.0, longitude: -2.29)
                )
            )
            minute += index == 7 ? 9 : 3
        }
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 12,
            minimum: 4,
            context: context(built)
        )
        #expect(
            chapters.count <= 1,
            "a lone pause cut an unchanged scene: \(chapters.map(\.count))"
        )
    }

    /// THE CONCERT LAW, kept from the seam rule this replaces: a pause so long
    /// it is a break by any standard is a seam on its own evidence. Arrival,
    /// set and encore look the same from first frame to last, and a rule that
    /// demanded a scene change folded whole nights back into one post
    /// (measured then: concert clips in the feed 17 -> 3).
    @Test
    func aVeryLongPauseCutsEvenWhenTheSceneNeverChanges() {
        var built: [(AssetRecord, VisionSignals)] = []
        var minute = 0.0
        for index in 0..<16 {
            built.append(
                frame(
                    "c-\(index)",
                    minute: minute,
                    scene: 0.2,
                    jitter: index,
                    coordinate: Coordinate(latitude: 51.0, longitude: -2.29)
                )
            )
            minute += index == 7 ? 240 : 3
        }
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 12,
            minimum: 4,
            context: context(built)
        )
        #expect(
            chapters.count == 2,
            "the concert law broke: \(chapters.map(\.count))"
        )
    }

    /// No chapter smaller than the floor. A seam that would strand three
    /// frames on one side is not taken — a two-frame "chapter" is not a
    /// telling of anything.
    @Test
    func noChapterLandsBelowTheFloor() {
        let built = threeBeatDay()
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 12,
            minimum: 6,
            context: context(built)
        )
        #expect(
            chapters.allSatisfy { $0.count >= 6 },
            "a chapter landed under the floor: \(chapters.map(\.count))"
        )
    }

    /// Every frame survives the cut, once, in time order — a chapter rule that
    /// drops or duplicates material would quietly cost coverage.
    @Test
    func chaptersPartitionThePoolExactlyOnce() {
        let built = threeBeatDay()
        let assets = built.map(\.0)
        let chapters = PostCandidateGenerator.subSceneChapters(
            assets, target: 12, minimum: 4, context: context(built)
        )
        let flattened = chapters.flatMap { $0 }.map(\.stableID)
        #expect(Set(flattened) == Set(assets.map(\.stableID)))
        #expect(flattened.count == assets.count, "frames were duplicated")
        for chapter in chapters {
            #expect(chapter == chapter.sorted { $0.creationDate < $1.creationDate })
        }
    }

    /// GENERALITY, both ends. The rule reads the pool's own distribution, so
    /// the same code has to behave on a tiny pool and on a huge one. A
    /// 900-frame uniform shoot is still one thing.
    @Test
    func aVeryLargeUniformPoolStillNeverSplits() {
        var built: [(AssetRecord, VisionSignals)] = []
        for index in 0..<900 {
            built.append(
                frame(
                    "big-\(index)",
                    minute: Double(index) * 2,
                    scene: 0.2,
                    jitter: index,
                    coordinate: Coordinate(latitude: 51.0, longitude: -2.29)
                )
            )
        }
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 12,
            minimum: 4,
            context: context(built)
        )
        #expect(
            chapters.count <= 1,
            "a 900-frame uniform shoot split into \(chapters.count)"
        )
    }

    /// The switch. `REPLAY_DISABLE=gen.subSceneChapters` has to return the
    /// call site to the shutter-pause rule, so the ablation harness can price
    /// the whole idea.
    @Test
    func theRuleIsAblatable() {
        #expect(RuleSwitches.isDisabled("gen.subSceneChapters") == false)
    }

    // MARK: - The gates (item 2)

    /// The size gate was an absolute twelve scored frames. On his roll that
    /// let thirty clusters in the WHOLE library even ask for chapters. The
    /// floor has to come from the roll's own post sizes, and never sink below
    /// what a post needs to be a post.
    @Test
    func theChapterEntryFloorIsDiscoveredNotTyped() {
        let built = threeBeatDay()
        let floor = PostCandidateGenerator.chapterEntryFloor(
            context: context(built)
        )
        #expect(floor >= 4, "the floor sank below a tellable post: \(floor)")
        #expect(floor <= 12, "the floor is still the old absolute: \(floor)")
    }

    /// ALIVENESS AT THE ROLL'S OWN SCALE. `isLiveFrame` demanded a face over
    /// 1% of frame area. A stadium, a zoo, a stage — the whole class of day
    /// where people are far away — read as scenery, and scenery is what shut
    /// the chapter branch off entirely for his zoo day. The bar has to be a
    /// percentile of the roll's own face sizes.
    @Test
    func aRollOfDistantFacesStillReadsAsAlive() {
        var built: [(AssetRecord, VisionSignals)] = []
        for index in 0..<20 {
            built.append(
                frame(
                    "far-\(index)",
                    minute: Double(index) * 3,
                    scene: 0.2,
                    jitter: index,
                    faces: 1,
                    faceArea: 0.002 // a person across a stadium
                )
            )
        }
        let ctx = context(built)
        #expect(
            PostCandidateGenerator.aliveness(built.map(\.0), context: ctx) > 0.5,
            "a roll shot entirely at distance read as lifeless scenery"
        )
    }

    /// The other end of the same bar: a roll with NO faces at all is still
    /// scenery, and must still be treated as scenery. A percentile of an empty
    /// distribution must not quietly promote empty frames to alive.
    @Test
    func aRollWithNoFacesIsStillScenery() {
        var built: [(AssetRecord, VisionSignals)] = []
        for index in 0..<20 {
            built.append(
                frame(
                    "none-\(index)",
                    minute: Double(index) * 3,
                    scene: 0.2,
                    jitter: index,
                    faces: 0
                )
            )
        }
        let ctx = context(built)
        #expect(
            PostCandidateGenerator.aliveness(built.map(\.0), context: ctx) < 0.5,
            "an empty-frame roll was called alive"
        )
    }

    // MARK: - Recap variety (item 3)

    /// THE SAME DISEASE AS THE LOOK FENCE, in a second place. `thenAndNow`
    /// vetoes any cross-year pair further apart than a typed 0.60. Measured on
    /// his roll in the 768-d space the device runs in: across both anniversary
    /// clusters, 695 candidate pairs, the CLOSEST is 0.681 and the median is
    /// 1.12 — not one pair in the library can ever clear the bar, which is why
    /// the archetype has produced nothing. The bar has to be read off what
    /// this anniversary can actually offer, and may only ever relax.
    @Test
    func aThenAndNowPairIsJudgedAgainstWhatTheAnniversaryCanOffer() {
        let far = PostCandidateGenerator.thenAndNowPairBar(
            distances: [0.78, 0.90, 1.10, 1.15, 1.20, 1.30],
            configured: 0.60
        )
        #expect(
            far >= 0.78,
            "the closest pair this anniversary has was still vetoed: \(far)"
        )
        #expect(
            far < 1.10,
            "the bar relaxed all the way to an unrelated pair: \(far)"
        )
        // It may never TIGHTEN: a cluster whose frames are genuinely
        // near-identical must not have its bar pulled below the configured
        // radius and start refusing real pairs.
        let near = PostCandidateGenerator.thenAndNowPairBar(
            distances: [0.05, 0.06, 0.07, 0.08], configured: 0.60
        )
        #expect(near >= 0.60, "the bar tightened below the configured radius")
    }

    /// tripRecap / seasonRecap / thenAndNow carried absolute 8-to-12 frame
    /// floors with no proportional arm, and produced ZERO posts on his roll —
    /// tripRecap never even minted a candidate. The recaps that summarise ONE
    /// occasion get the same proportional arm montage has, floored where a
    /// recap stops being one.
    @Test
    func aRecapAsksForAShareOfWhatQualifiedNotAFixedTwelve() {
        let small = PostCandidateGenerator.recapFrameRange(
            archetype: .tripRecap, available: 6, storyFloor: 3
        )
        #expect(
            small.lowerBound <= 6,
            "a trip recap still cannot be told in six frames: \(small)"
        )
        #expect(small.lowerBound >= 4, "a trip recap sank below a recap: \(small)")
        let large = PostCandidateGenerator.recapFrameRange(
            archetype: .tripRecap, available: 40, storyFloor: 3
        )
        #expect(
            large.upperBound >= small.upperBound,
            "a trip recap does not grow with the material: \(large)"
        )
    }

    /// A SEASON IS NOT AN OCCASION, so a season recap does not get the arm.
    /// It claims a quarter of the year's tellings to print one frame from
    /// each, and on his roll letting one through cost the feed nine posts
    /// (134 -> 125) — two of them sub-scene chapters. The absolute floor was
    /// protecting the feed from the archetype by accident, and it stays.
    @Test
    func aSeasonRecapKeepsItsAbsoluteFloor() {
        let small = PostCandidateGenerator.recapFrameRange(
            archetype: .seasonRecap, available: 6, storyFloor: 3
        )
        #expect(
            small.lowerBound == 8,
            "a season recap was let through on a share of its material: \(small)"
        )
        let large = PostCandidateGenerator.recapFrameRange(
            archetype: .seasonRecap, available: 40, storyFloor: 3
        )
        #expect(
            large == small,
            "a season recap's range moved with the material: \(large)"
        )
    }

    // MARK: - the undeniable pause (wave G, G7)

    /// THE UNIVERSAL DAY. Fourteen frames over 8.6 hours with intra-day gaps
    /// of 42, 133, 120 and 205 MINUTES — five obvious sittings — shipped as
    /// ONE post on his live queue. Every one of those gaps WAS found as a
    /// seam; all of them were then thrown away downstream, by a ceiling that
    /// lets a pool hold about one chapter per pacing target and by a size
    /// floor that will not leave a beat of three beside a beat of nine.
    ///
    /// The fixture is that day's clock, with the look and cast channels held
    /// deliberately SILENT — one scene, one cast, no coordinates — so the
    /// pause is the only witness and the test cannot pass on some other
    /// channel's evidence.
    private func universalDay() -> [(AssetRecord, VisionSignals)] {
        // The recorded shape: three quick frames, 12 minutes, two more, then
        // the four long pauses.
        let gaps: [Double] = [
            0.2, 0.1, 12, 0.5, 42, 133, 0.1, 0.6, 120, 205, 2, 0.3, 1.2, 21
        ]
        var built: [(AssetRecord, VisionSignals)] = []
        var minute = 0.0
        for index in 0...gaps.count {
            built.append(
                frame("u-\(index)", minute: minute, scene: 0.2, jitter: index)
            )
            if index < gaps.count { minute += gaps[index] }
        }
        return built
    }

    @Test
    func anUndeniablePauseCutsWhateverTheCeilingSays() {
        let built = universalDay()
        let chapters = PostCandidateGenerator.subSceneChapters(
            built.map(\.0),
            target: 6,
            minimum: 5,
            context: context(built)
        )
        guard !RuleSwitches.isDisabled("gen.subSceneChapters") else { return }
        /// The longest pause any single chapter still swallows. The whole
        /// point of the arm is that this number is small: a telling may not
        /// span a gap the day itself calls a break.
        func longestSwallowedGap(_ cut: [[AssetRecord]]) -> Double {
            var worst = 0.0
            for chapter in cut where chapter.count >= 2 {
                for index in 1..<chapter.count {
                    worst = max(
                        worst,
                        chapter[index].creationDate
                            .timeIntervalSince(chapter[index - 1].creationDate)
                    )
                }
            }
            return worst
        }
        // The partition invariant, as every splitter in this file owes it.
        #expect(chapters.flatMap { $0 }.count == built.count)
        /// The shortest pause the cutter chose to CUT at.
        func shortestCutGap(_ cut: [[AssetRecord]]) -> Double {
            var best = Double.infinity
            for index in 1..<max(1, cut.count) {
                guard let opens = cut[index].first?.creationDate,
                      let closes = cut[index - 1].last?.creationDate
                else { continue }
                best = min(best, opens.timeIntervalSince(closes))
            }
            return best
        }
        if RuleSwitches.isDisabled("gen.pauseUndeniable") {
            // THE DEFECT, REPRODUCED. Without the arm the cutter is free to
            // spend its budget on a shorter pause than one it leaves inside a
            // chapter — the day's own strongest evidence losing to the day's
            // own arithmetic, which is the eight-hour Universal carousel in
            // miniature.
            #expect(
                shortestCutGap(chapters) < longestSwallowedGap(chapters),
                "the ablated cutter already cut the longest pauses: \(chapters.map(\.count))"
            )
            return
        }
        // THE ARM'S WHOLE PROMISE, and it needs no number: every pause the
        // cutter CUT at is at least as long as every pause it left inside a
        // chapter. The budget may still force a beat to be swallowed — a day
        // may only be told three times — but it is always the SHORTEST break
        // that gets swallowed, never the longest.
        #expect(chapters.count >= 3, "sizes: \(chapters.map(\.count))")
        #expect(
            shortestCutGap(chapters) >= longestSwallowedGap(chapters),
            "the cutter spent on a shorter pause than one it kept: \(chapters.map(\.count))"
        )
        // AND NEVER MORE CHAPTERS THAN THE DAY MAY TELL. Beats are the unit
        // tellings are cut from; when there are more beats than tellings the
        // weakest seams are dropped, which merges ADJACENT beats and never
        // welds a morning to an evening.
        #expect(
            chapters.count
                <= max(2, TuningConfiguration.default.occasionDayDisjointTellings)
        )
    }

    /// AND A DAY THAT NEVER STOPS IS NEVER CUT BY THIS ARM. The same fourteen
    /// frames at an even three minutes apart: no gap is ten times the median,
    /// so the undeniable bar never speaks and the pool stays whole.
    @Test
    func anEvenlyPacedDayHasNoUndeniablePause() {
        let built = (0..<14).map {
            frame("even-\($0)", minute: Double($0) * 3, scene: 0.2, jitter: $0)
        }
        #expect(
            PostCandidateGenerator.subSceneChapters(
                built.map(\.0), target: 6, minimum: 5, context: context(built)
            ).isEmpty
        )
    }
}

/// THE ONE TELLING LAW (wave 4b) — the trip/occasion chapter fork, converged.
///
/// Two field-for-field copies of one minting loop stood in `generateInternal`,
/// and the copy had gone stale: the occasion path learned the Levi's-Stadium
/// lesson and grew `mergeSimilarChapters` as corroboration; the trip path,
/// which cuts a rich trip day the same way, merged only when the seam cutter
/// was ABLATED — which on every real run means never. They also disagreed
/// about the entry floor, about whether an uncut pool may be asked the kind
/// question, and about when a partition may be a single telling.
///
/// These tests pin the CONVERGENCE rather than any one number: one predicate
/// answers the entry question, one expression corroborates seams for both
/// sources, and one formula prices heroes.
@Suite(.serialized)
struct OneTellingLawTests {
    private static let epoch = Date(timeIntervalSince1970: 1_720_000_000)

    private func frame(_ id: String, minute: Double) -> (AssetRecord, VisionSignals) {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Self.epoch.addingTimeInterval(minute * 60)
        )
        asset.pixelWidth = 4032
        asset.pixelHeight = 3024
        asset.hasCameraMetadata = true
        var vector = [Double](repeating: 0, count: 32)
        vector[0] = 0.5
        vector[1] = 0.35
        let signal = VisionSignals(
            assetID: id,
            aestheticScore: 0.6,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)],
            featureVector: vector
        )
        return (asset, signal)
    }

    /// A library whose tellable events have a known size distribution, so the
    /// discovered entry floor can be checked against the quartile it claims.
    private func context(eventSizes: [Int]) -> PostGenerationContext {
        var built: [(AssetRecord, VisionSignals)] = []
        var events: [CaptureEvent] = []
        var next = 0
        for (index, size) in eventSizes.enumerated() {
            var ids: [String] = []
            for member in 0..<size {
                let id = "e\(index)-\(member)"
                built.append(frame(id, minute: Double(next)))
                ids.append(id)
                next += 1
            }
            events.append(
                CaptureEvent(
                    id: "event-\(index)",
                    assetIDs: ids,
                    startDate: Self.epoch,
                    endDate: Self.epoch,
                    localDayKey: "2024-07-03"
                )
            )
        }
        var signals: [String: VisionSignals] = [:]
        for (_, signal) in built { signals[signal.assetID] = signal }
        var ctx = PostGenerationContext(
            assets: built.map(\.0),
            signals: signals,
            configuration: .default
        )
        ctx.events = events
        return ctx
    }

    /// ONE QUESTION, ONE ANSWER. Three sites asked "is this set big enough to
    /// be asked whether it is SEVERAL posts?" and answered three ways: the
    /// footnote bag with `max(2 * minimumChapterAssets, occasionChapterMinimum-
    /// Assets)`, a trip day with `2 * minimumChapterAssets` spelled apart, and
    /// an occasion with the only discovered one. The knob is gone and so are
    /// the two spellings.
    @Test
    func theEntryQuestionHasOneAnswerAtEverySite() {
        let ctx = context(eventSizes: [3, 3, 4, 4, 5, 6, 6, 7, 9, 12])
        let floor = PostCandidateGenerator.chapterEntryFloor(context: ctx)
        for site in [
            PostCandidateGenerator.PartEntrySite.footnoteBag,
            .tripDay,
            .occasion
        ] {
            #expect(
                PostCandidateGenerator.mayBeAskedForParts(
                    floor, site: site, context: ctx
                ),
                "site \(site) refused a pool at the discovered floor"
            )
            #expect(
                !PostCandidateGenerator.mayBeAskedForParts(
                    floor - 1, site: site, context: ctx
                ),
                "site \(site) admitted a pool below the discovered floor"
            )
        }
    }

    /// THE FLOOR IS AN UPPER-QUANTILE QUESTION. It used to be `2 *
    /// chapterFloor`, and `chapterFloor` is a MINIMUM taken from the MEDIAN —
    /// a minimum doubled is not an answer to "is this set big". On his roll
    /// that read eight, and eight-frame afternoons cut into two four-frame
    /// chapters that arrived as near-identical siblings. Entry takes the
    /// roll's own upper quartile instead, and doubles that.
    @Test
    func theEntryFloorIsTwiceTheRollsUpperQuartileTelling() {
        // p75 of [3,3,4,4,5,6,6,7,9,12] is 6.75 -> 7, so entry is 14.
        let ctx = context(eventSizes: [3, 3, 4, 4, 5, 6, 6, 7, 9, 12])
        #expect(PostCandidateGenerator.chapterEntryFloor(context: ctx) == 14)
        // A roll of quick snatches gets a lower bar from the same code.
        let snatches = context(eventSizes: [3, 3, 3, 3, 3, 3, 3, 3, 4, 4])
        #expect(PostCandidateGenerator.chapterEntryFloor(context: snatches) == 8)
        // Too few tellings to have an opinion: the minimum doubled stands.
        let tiny = context(eventSizes: [3, 4, 5])
        #expect(
            PostCandidateGenerator.chapterEntryFloor(context: tiny)
                == 2 * PostCandidateGenerator.chapterFloor(context: tiny)
        )
    }

    /// SEAMS PROPOSE, THE MERGE CORROBORATES — for BOTH sources. The trip
    /// path's retracted no-corroboration theory survives one wave as the
    /// control that prices its retraction, and nothing else.
    @Test
    func corroborationIsOneExpressionForBothChapterSources() {
        var built: [(AssetRecord, VisionSignals)] = []
        // Seven frames a minute apart and one long tail, so the occasion's own
        // p90 pause is the tail rather than the boundary the cutter proposed —
        // which is exactly the stage-light shape: a cut where nothing paused.
        for index in 0..<8 {
            built.append(frame("m-\(index)", minute: index == 7 ? 20 : Double(index)))
        }
        var signals: [String: VisionSignals] = [:]
        for (_, signal) in built { signals[signal.assetID] = signal }
        let ctx = PostGenerationContext(
            assets: built.map(\.0),
            signals: signals,
            configuration: .default
        )
        let cuts = [Array(built.prefix(4).map(\.0)), Array(built.suffix(4).map(\.0))]
        // One scene, no pause: corroboration folds the two proposed chapters.
        #expect(
            PostCandidateGenerator.corroboratedChapters(cuts, context: ctx).count == 1
        )
        // The fork's behaviour, kept only as the control.
        #expect(
            PostCandidateGenerator.corroboratedChapters(
                cuts, context: ctx, legacyWithheld: true
            ).count == 2
        )
    }

    /// ONE HERO FORMULA. Two hand-written expressions of `maximumHeroFraction`
    /// lived in the ranker and the second silently replaced the first
    /// everywhere outside the opening beam, so moving the knob moved two rules
    /// by two different amounts. Rounding is the only licensed difference
    /// between the two askings.
    @Test
    func theHeroCeilingIsOneFormulaWithOneLicensedDifference() {
        var configuration = TuningConfiguration.default
        configuration.maximumHeroFraction = 0.65
        // 10 stories * 0.65 / 0.35 = 18.57
        #expect(
            RankingPolicy.heroCeiling(
                nonHeroPosts: 10, rounding: .down, configuration: configuration
            ) == 18
        )
        #expect(
            RankingPolicy.heroCeiling(
                nonHeroPosts: 10, rounding: .up, configuration: configuration
            ) == 19
        )
        // A hero-free feed still gets its first hero: a fraction of nothing is
        // nothing, and a feed that can never open with a photograph is not
        // what the fraction was written to say.
        #expect(
            RankingPolicy.heroCeiling(
                nonHeroPosts: 0, rounding: .down, configuration: configuration
            ) == 1
        )
    }

    /// THE SWITCHES THIS WAVE ADDED ARE REAL SWITCHES. A misspelt ablation is
    /// a control run wearing an experiment's label; the registry is what stops
    /// that, so every arm of the one telling law has to be in it.
    @Test
    func everyArmOfTheOneTellingLawIsAblatable() {
        for name in [
            "gen.oneMintingLaw", "gen.tripsCorroborate", "gen.mergeKeepsKinds",
            "rank.formPricedInSelection", "rank.openingPrefersPeople",
            "verdict.trimKeepsTheLastTelling"
        ] {
            #expect(
                RuleSwitches.knownNames.contains(name),
                "\(name) is not in the registry, so ablating it does nothing"
            )
            #expect(RuleSwitches.isDisabled(name) == false)
        }
    }
}
