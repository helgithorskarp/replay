import Foundation
import Testing

@testable import ReplayCore

/// The publication verdict, shaped after a post of one bare-ceiling frame that passes
/// every frame, cluster and place gate because none of them sees the assembled post.
///
/// The tests that matter most say what must not be refused: a landscape carried by a
/// confident label, a portrait carried by a face, and the same ceiling frame in a
/// library whose labels are all weak, where 0.50 is a normal reading.
@Suite("Publication verdict")
struct PostVerdictTests {

    // MARK: - fixtures

    private static func date(_ day: Int) -> Date {
        var components = DateComponents()
        components.year = 2024
        components.month = 3
        components.day = day
        components.hour = 12
        components.timeZone = TimeZone(identifier: "UTC")
        return Calendar(identifier: .gregorian).date(from: components)!
    }

    /// A library with a known median top-label confidence (0.80) and aesthetic floor (0.40),
    /// over the sample floor.
    private static func backgroundRoll() -> [String: VisionSignals] {
        var signals: [String: VisionSignals] = [:]
        for index in 0..<60 {
            let id = "bg-\(index)"
            // Four frames at 0.40 put the twentieth percentile exactly there;
            // the rest sit well clear of it.
            let aesthetic = index < 4 ? 0.40 : 0.80
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: aesthetic,
                sceneLabels: [SceneLabel("outdoor", confidence: 0.80)]
            )
        }
        return signals
    }

    private static func inputs(
        labels: [String] = [],
        peopleCount: Int = 0,
        assetCount: Int = 1
    ) -> CaptionInputs {
        CaptionInputs(
            startDate: date(10),
            endDate: date(10),
            season: .spring,
            timeZoneIdentifier: "UTC",
            labels: labels,
            assetCount: assetCount,
            peopleCount: peopleCount
        )
    }

    private static func post(
        _ id: String,
        archetype: PostArchetype,
        frames: [String],
        inputs: CaptionInputs
    ) -> PreparedPost {
        let candidate = PostCandidate(
            id: id,
            clusterID: "cluster:\(id)",
            lens: .day,
            archetype: archetype,
            orderedAssetIDs: frames,
            cropHints: Dictionary(
                uniqueKeysWithValues: frames.map {
                    ($0, CropHint(frame: .fullBleed9x16))
                }
            ),
            captionInputs: inputs,
            musicMood: MusicMoodVector(energy: 0.4, valence: 0.5, warmth: 0.5, night: 0),
            cohesionScore: 0.8,
            noveltySeed: ReplayMath.stableSeed(id)
        )
        let spec = PostSpec(
            id: "post:\(id)",
            archetype: archetype,
            orderedAssetIDs: frames,
            cropRects: Dictionary(
                uniqueKeysWithValues: frames.map { ($0, NormalizedRect.full) }
            ),
            headline: "the start of a long run",
            subhead: "March 2024",
            trackID: "track",
            seed: candidate.noveltySeed,
            provenance: PostProvenance(
                lens: .day,
                clusterID: candidate.clusterID,
                candidateID: id,
                eventIDs: nil
            ),
            cohesionScore: 0.8,
            captionInputs: inputs
        )
        return PreparedPost(
            candidate: candidate,
            spec: spec,
            musicMatch: MusicMatch(
                track: MusicTrack(
                    id: "track", filename: "t.m4a", moodTags: ["chill"], bpm: 90,
                    energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
                ),
                distance: 0,
                topMatches: []
            )
        )
    }

    // MARK: - the bars are the roll's own

    @Test("The bars are read off the roll, not written into the code")
    func barsAreMeasuredFromTheRoll() {
        let bars = PostVerdict.RollBars.measure(signals: Self.backgroundRoll())
        #expect(bars.topLabelConfidenceMedian == 0.80)
        #expect(bars.aestheticFloor == 0.40)
        #expect(bars.population == 60)
    }

    @Test("A roll too small for a percentile to mean anything gets no bars")
    func aTinyRollHasNoBars() {
        var signals: [String: VisionSignals] = [:]
        for index in 0..<8 {
            signals["s-\(index)"] = VisionSignals(
                assetID: "s-\(index)",
                aestheticScore: 0.2,
                sceneLabels: [SceneLabel("indoor", confidence: 0.2)]
            )
        }
        let bars = PostVerdict.RollBars.measure(signals: signals)
        #expect(bars.topLabelConfidenceMedian == nil)
        #expect(bars.aestheticFloor == nil)
    }

    // MARK: - namelessSolo: the ceiling

    @Test("The ceiling post is declined")
    func theCeilingPostIsDeclined() {
        var signals = Self.backgroundRoll()
        // One frame, no faces, empty caption labels, a well exposed photograph of nothing.
        signals["ceiling"] = VisionSignals(
            assetID: "ceiling",
            aestheticScore: 0.80,
            sceneLabels: [
                SceneLabel("material", confidence: 0.50),
                SceneLabel("structure", confidence: 0.18)
            ]
        )
        let verdict = PostVerdict.assess(
            post: Self.post(
                "ceiling", archetype: .photoDump, frames: ["ceiling"],
                inputs: Self.inputs()
            ),
            signals: signals,
            configuration: .default
        )
        #expect(verdict == .decline(check: "namelessSolo"))
    }

    @Test("A frame nothing can name publishes when the interest head is sure of it")
    func theHeadAnswersForANamelessFrame() {
        var signals = Self.backgroundRoll()
        // A pale pet on a pale sofa, as the classifier reports it.
        signals["sofa"] = VisionSignals(
            assetID: "sofa",
            aestheticScore: 0.80,
            sceneLabels: [SceneLabel("textile", confidence: 0.46)]
        )
        func verdict(_ worth: Double) -> PostVerdict.Verdict {
            PostVerdict.assess(
                post: Self.post(
                    "sofa", archetype: .heroShot, frames: ["sofa"],
                    inputs: Self.inputs()
                ),
                signals: signals,
                context: PostVerdict.Context(
                    signals: signals,
                    assets: [AssetRecord(stableID: "sofa", creationDate: .distantPast)],
                    worthByID: ["sofa": worth]
                ),
                configuration: .default
            )
        }
        #expect(verdict(0.50) == .decline(check: "namelessSolo"))
        #expect(verdict(0.85) == .publish)
    }

    @Test("The same ceiling frame survives on a roll whose labels are all weak")
    func theBarIsRelativeToTheRollAndNotAbsolute() {
        // Here the median top label is 0.50, so a 0.50 frame is ordinary.
        var signals: [String: VisionSignals] = [:]
        for index in 0..<60 {
            signals["bg-\(index)"] = VisionSignals(
                assetID: "bg-\(index)",
                aestheticScore: 0.70,
                sceneLabels: [SceneLabel("material", confidence: 0.50)]
            )
        }
        signals["ceiling"] = VisionSignals(
            assetID: "ceiling",
            aestheticScore: 0.80,
            sceneLabels: [SceneLabel("material", confidence: 0.50)]
        )
        let verdict = PostVerdict.assess(
            post: Self.post(
                "ceiling", archetype: .photoDump, frames: ["ceiling"],
                inputs: Self.inputs()
            ),
            signals: signals,
            configuration: .default
        )
        #expect(verdict == .publish)
    }

    @Test("A fjord passes on its label confidence")
    func aConfidentLandscapePasses() {
        var signals = Self.backgroundRoll()
        signals["fjord"] = VisionSignals(
            assetID: "fjord",
            aestheticScore: 0.75,
            sceneLabels: [
                SceneLabel("land", confidence: 0.96),
                SceneLabel("mountain", confidence: 0.91)
            ]
        )
        let verdict = PostVerdict.assess(
            post: Self.post(
                "fjord", archetype: .heroShot, frames: ["fjord"],
                inputs: Self.inputs()
            ),
            signals: signals,
            configuration: .default
        )
        #expect(verdict == .publish)
    }

    @Test("A portrait passes on its faces")
    func aPortraitPasses() {
        var signals = Self.backgroundRoll()
        signals["portrait"] = VisionSignals(
            assetID: "portrait",
            aestheticScore: 0.70,
            faceRects: [NormalizedRect(x: 0.3, y: 0.3, width: 0.3, height: 0.3)],
            sceneLabels: [SceneLabel("material", confidence: 0.40)]
        )
        let verdict = PostVerdict.assess(
            post: Self.post(
                "portrait", archetype: .heroShot, frames: ["portrait"],
                inputs: Self.inputs()
            ),
            signals: signals,
            configuration: .default
        )
        #expect(verdict == .publish)
    }

    @Test("A post whose sheet names something passes even on a weak label")
    func aPostThatNamesSomethingPasses() {
        var signals = Self.backgroundRoll()
        signals["hill"] = VisionSignals(
            assetID: "hill",
            aestheticScore: 0.77,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.57)]
        )
        let verdict = PostVerdict.assess(
            post: Self.post(
                "hill", archetype: .heroShot, frames: ["hill"],
                inputs: Self.inputs(labels: ["outdoor", "land", "hill"])
            ),
            signals: signals,
            configuration: .default
        )
        #expect(verdict == .publish)
    }

    @Test("An unscored solo frame is not refused on evidence nobody gathered")
    func anUnscoredSoloFrameIsNotRefused() {
        let verdict = PostVerdict.assess(
            post: Self.post(
                "unscored", archetype: .heroShot, frames: ["unscored"],
                inputs: Self.inputs()
            ),
            signals: Self.backgroundRoll(),
            configuration: .default
        )
        #expect(verdict == .publish)
    }

    // MARK: - worstFrame

    @Test("A frame under the roll's own floor is dropped from a post that survives it")
    func theWorstFrameIsDropped() {
        var signals = Self.backgroundRoll()
        for (id, aesthetic) in [
            ("f1", 0.72), ("f2", 0.17), ("f3", 0.68), ("f4", 0.71), ("f5", 0.66)
        ] {
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: aesthetic,
                sceneLabels: [SceneLabel("outdoor", confidence: 0.9)]
            )
        }
        let verdict = PostVerdict.assess(
            post: Self.post(
                "story", archetype: .montage, frames: ["f1", "f2", "f3", "f4", "f5"],
                inputs: Self.inputs(labels: ["outdoor"], assetCount: 5)
            ),
            signals: signals,
            configuration: .default
        )
        #expect(verdict == .trim(dropping: ["f2"], check: "worstFrame"))
    }

    @Test("A hero pair whose second frame is under the floor trims to its hero")
    func aHeroPairTrimsToItsHero() {
        var signals = Self.backgroundRoll()
        signals["hero"] = VisionSignals(
            assetID: "hero", aestheticScore: 0.74,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)]
        )
        signals["spare"] = VisionSignals(
            assetID: "spare", aestheticScore: 0.22,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)]
        )
        let verdict = PostVerdict.assess(
            post: Self.post(
                "pair", archetype: .heroShot, frames: ["hero", "spare"],
                inputs: Self.inputs(labels: ["outdoor"], assetCount: 2)
            ),
            signals: signals,
            configuration: .default
        )
        #expect(verdict == .trim(dropping: ["spare"], check: "worstFrame"))
    }

    @Test("A story that cannot survive the trim is declined instead")
    func aStoryBelowItsFloorIsDeclined() {
        var signals = Self.backgroundRoll()
        signals["good"] = VisionSignals(
            assetID: "good", aestheticScore: 0.74,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)]
        )
        signals["bad"] = VisionSignals(
            assetID: "bad", aestheticScore: 0.19,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)]
        )
        let verdict = PostVerdict.assess(
            post: Self.post(
                "thin", archetype: .montage, frames: ["good", "bad"],
                inputs: Self.inputs(labels: ["outdoor"], assetCount: 2)
            ),
            signals: signals,
            configuration: .default
        )
        #expect(verdict == .decline(check: "worstFrame"))
    }

    /// The verdict on a pair of which one frame is under the floor, by what the
    /// interest head thinks of the other.
    private static func verdictOnTheOther(
        worth: Double, archetype: PostArchetype = .montage, isPaper: Bool = false
    ) -> PostVerdict.Verdict {
        var signals = backgroundRoll()
        for (id, look) in [("good", 0.74), ("bad", 0.19)] {
            signals[id] = VisionSignals(
                assetID: id, aestheticScore: look,
                isUtility: isPaper && id == "good",
                sceneLabels: [SceneLabel("outdoor", confidence: 0.9)],
                textRegionCount: isPaper && id == "good" ? 60 : nil,
                textRegionCoverage: isPaper && id == "good" ? 0.6 : nil
            )
        }
        return PostVerdict.assess(
            post: post(
                "pair", archetype: archetype, frames: ["good", "bad"],
                inputs: inputs(labels: ["outdoor"], assetCount: 2)
            ),
            signals: signals,
            context: PostVerdict.Context(
                signals: signals,
                assets: ["good", "bad"].enumerated().map {
                    AssetRecord(
                        stableID: $1,
                        creationDate: date(4).addingTimeInterval(Double($0) * 3_600)
                    )
                },
                worthByID: ["good": worth, "bad": 0.2]
            ),
            configuration: .default
        )
    }

    @Test("A bad picture does not take a good one down with it")
    func theGoodOneStays() {
        #expect(Self.verdictOnTheOther(worth: 0.8) == .trim(dropping: ["bad"], check: "worstFrame"))
        #expect(Self.verdictOnTheOther(worth: 0.5) == .decline(check: "worstFrame"))
        // Half a comparison compares nothing.
        #expect(Self.verdictOnTheOther(worth: 0.8, archetype: .thenAndNow)
            == .decline(check: "worstFrame"))
        // What may not have a page to itself does not get one this way either.
        #expect(Self.verdictOnTheOther(worth: 0.8, isPaper: true)
            == .decline(check: "worstFrame"))
    }

    @Test("A then-and-now diptych is never broken into a single frame")
    func aDiptychIsDeclinedRatherThanHalved() {
        var signals = Self.backgroundRoll()
        signals["then"] = VisionSignals(
            assetID: "then", aestheticScore: 0.20,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)]
        )
        signals["now"] = VisionSignals(
            assetID: "now", aestheticScore: 0.75,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)]
        )
        let verdict = PostVerdict.assess(
            post: Self.post(
                "pair", archetype: .thenAndNow, frames: ["then", "now"],
                inputs: Self.inputs(labels: ["outdoor"], assetCount: 2)
            ),
            signals: signals,
            configuration: .default
        )
        #expect(verdict == .decline(check: "worstFrame"))
    }

    @Test("A post whose frames all clear the bar is left exactly as it was")
    func aGoodPostIsUntouched() {
        var signals = Self.backgroundRoll()
        for (index, aesthetic) in [0.64, 0.67, 0.68, 0.71].enumerated() {
            signals["g\(index)"] = VisionSignals(
                assetID: "g\(index)", aestheticScore: aesthetic,
                sceneLabels: [SceneLabel("animal", confidence: 0.95)]
            )
        }
        let verdict = PostVerdict.assess(
            post: Self.post(
                "dogs", archetype: .montage, frames: ["g0", "g1", "g2", "g3"],
                inputs: Self.inputs(labels: ["animal", "dog"], assetCount: 4)
            ),
            signals: signals,
            configuration: .default
        )
        #expect(verdict == .publish)
    }

    @Test("An unscored frame inside a story is never dropped for its aesthetic")
    func unscoredFramesAreNotTrimmed() {
        var signals = Self.backgroundRoll()
        signals["scored"] = VisionSignals(
            assetID: "scored", aestheticScore: 0.70,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)]
        )
        let verdict = PostVerdict.assess(
            post: Self.post(
                "half", archetype: .montage, frames: ["scored", "never-scored"],
                inputs: Self.inputs(labels: ["outdoor"], assetCount: 2)
            ),
            signals: signals,
            configuration: .default
        )
        #expect(verdict == .publish)
    }

    // MARK: - the batch ruling the ranker consumes

    @Test("The ruling counts what it refused and says so in one warning")
    func theRulingReportsItself() {
        var signals = Self.backgroundRoll()
        signals["ceiling"] = VisionSignals(
            assetID: "ceiling", aestheticScore: 0.80,
            sceneLabels: [SceneLabel("material", confidence: 0.50)]
        )
        signals["f1"] = VisionSignals(
            assetID: "f1", aestheticScore: 0.72,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)]
        )
        signals["f2"] = VisionSignals(
            assetID: "f2", aestheticScore: 0.17,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)]
        )
        signals["f3"] = VisionSignals(
            assetID: "f3", aestheticScore: 0.69,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.9)]
        )
        let ruling = PostVerdict.rule(
            on: [
                Self.post(
                    "ceiling", archetype: .photoDump, frames: ["ceiling"],
                    inputs: Self.inputs()
                ),
                Self.post(
                    "story", archetype: .montage, frames: ["f1", "f2", "f3"],
                    inputs: Self.inputs(labels: ["outdoor"], assetCount: 3)
                )
            ],
            signals: signals,
            configuration: .default
        )
        #expect(ruling.declined == 1)
        #expect(ruling.trimmedPosts == 1)
        #expect(ruling.droppedFrames == 1)
        #expect(ruling.verdicts[0] == .decline(check: "namelessSolo"))
        #expect(ruling.verdicts[1] == .trim(dropping: ["f2"], check: "worstFrame"))
        #expect(ruling.warning?.contains("publication verdict") == true)
    }

    /// The gate runs after the greedy selection has closed, so a declined post's slot is not
    /// refilled. The warning must not promise a refill.
    @Test("The warning says the feed got shorter, and never promises a refill")
    func theWarningDoesNotPromiseAReplacement() throws {
        var signals = Self.backgroundRoll()
        signals["ceiling"] = VisionSignals(
            assetID: "ceiling", aestheticScore: 0.80,
            sceneLabels: [SceneLabel("material", confidence: 0.50)]
        )
        let ruling = PostVerdict.rule(
            on: [
                Self.post(
                    "ceiling", archetype: .photoDump, frames: ["ceiling"],
                    inputs: Self.inputs()
                )
            ],
            signals: signals,
            configuration: .default
        )
        let warning = try #require(ruling.warning)
        #expect(warning.contains("SHORTER"))
        #expect(warning.contains("next-best") == false)
        // The bars used travel with the warning, so they can be checked against the library.
        #expect(warning.contains("0.400"))
        #expect(warning.contains("0.800"))
        #expect(warning.contains("61 scored frames"))
    }

    @Test("A ruling that refused nothing files no warning")
    func aCleanRulingIsSilent() {
        let ruling = PostVerdict.rule(
            on: [],
            signals: Self.backgroundRoll(),
            configuration: .default
        )
        #expect(ruling.warning == nil)
        #expect(ruling.declined == 0)
    }

    // MARK: - singleMomentPost

    /// A frame at `seconds` past a fixed instant, with a vector far from every
    /// other frame's so the embedding can never be what convicts.
    private static func momentAsset(_ id: String, seconds: Double) -> AssetRecord {
        AssetRecord(
            stableID: id,
            creationDate: Self.date(4).addingTimeInterval(seconds)
        )
    }

    private static func momentSignal(_ id: String, axis: Int) -> VisionSignals {
        var vector = [Double](repeating: 0, count: 32)
        vector[axis % 32] = 1.0
        return VisionSignals(
            assetID: id,
            aestheticScore: 0.8,
            sceneLabels: [SceneLabel("outdoor", confidence: 0.85)],
            featureVector: vector
        )
    }

    /// Two frames 40 seconds apart are one moment photographed twice even with orthogonal
    /// vectors. The clock alone decides, and only for a pair.
    @Test("A pair inside one sitting is not a story")
    func aTwinPairIsDeclined() {
        let frames = ["twin-a", "twin-b"]
        var signals = Self.backgroundRoll()
        signals["twin-a"] = Self.momentSignal("twin-a", axis: 1)
        signals["twin-b"] = Self.momentSignal("twin-b", axis: 2)
        let assets = [
            Self.momentAsset("twin-a", seconds: 0),
            Self.momentAsset("twin-b", seconds: 40)
        ]
        let ruling = PostVerdict.rule(
            on: [Self.post("twins", archetype: .montage, frames: frames,
                           inputs: Self.inputs())],
            signals: signals,
            configuration: .default,
            assets: assets
        )
        let declined = RuleSwitches.isDisabled("verdict.singleMomentPost")
            ? 0
            : 1
        #expect(ruling.declined == declined)
    }

    /// The same pair twenty minutes apart is two sittings and survives.
    @Test("A pair across two sittings survives")
    func aSpacedPairSurvives() {
        let frames = ["far-a", "far-b"]
        var signals = Self.backgroundRoll()
        signals["far-a"] = Self.momentSignal("far-a", axis: 1)
        signals["far-b"] = Self.momentSignal("far-b", axis: 2)
        let assets = [
            Self.momentAsset("far-a", seconds: 0),
            Self.momentAsset("far-b", seconds: 1_200)
        ]
        let ruling = PostVerdict.rule(
            on: [Self.post("spaced", archetype: .montage, frames: frames,
                           inputs: Self.inputs())],
            signals: signals,
            configuration: .default,
            assets: assets
        )
        #expect(ruling.declined == 0)
    }

    /// A sitting may give a post up to three frames, and the pair arm stops at two. Above
    /// a pair the embedding gets a vote.
    @Test("Three frames in one sitting need the pixels to agree")
    func aTrioInOneSittingSurvivesWhenThePixelsDisagree() {
        let frames = ["trio-a", "trio-b", "trio-c"]
        var signals = Self.backgroundRoll()
        for (index, id) in frames.enumerated() {
            signals[id] = Self.momentSignal(id, axis: index + 1)
        }
        let assets = [
            Self.momentAsset("trio-a", seconds: 0),
            Self.momentAsset("trio-b", seconds: 20),
            Self.momentAsset("trio-c", seconds: 40)
        ]
        let ruling = PostVerdict.rule(
            on: [Self.post("trio", archetype: .montage, frames: frames,
                           inputs: Self.inputs())],
            signals: signals,
            configuration: .default,
            assets: assets
        )
        #expect(ruling.declined == 0)
    }

    /// Three frames with one shared vector are one photograph: complete linkage closes and
    /// the post is refused.
    @Test("Three frames of one photograph are refused")
    func aTrioOfOnePhotographIsDeclined() {
        let frames = ["same-a", "same-b", "same-c"]
        var signals = Self.backgroundRoll()
        for id in frames { signals[id] = Self.momentSignal(id, axis: 1) }
        let assets = [
            Self.momentAsset("same-a", seconds: 0),
            Self.momentAsset("same-b", seconds: 5),
            Self.momentAsset("same-c", seconds: 10)
        ]
        let ruling = PostVerdict.rule(
            on: [Self.post("same", archetype: .montage, frames: frames,
                           inputs: Self.inputs())],
            signals: signals,
            configuration: .default,
            assets: assets
        )
        // Ablated, the frame-level same-moment trim still takes two of the three. The arm's
        // contribution is that the post is judged once, as a post.
        if RuleSwitches.isDisabled("verdict.singleMomentPost") {
            if case .publish = ruling.verdicts[0] {
                Issue.record("one photograph shipped whole as a three-frame post")
            }
            return
        }
        #expect(ruling.declined == 1)
        if case .decline(let check) = ruling.verdicts[0] {
            #expect(check == "singleMomentPost")
        } else {
            Issue.record("the whole-post arm did not judge it")
        }
    }

    /// A favourite anywhere in the pair spares it.
    @Test("A favourite spares the pair")
    func aFavouriteSparesTheTwinPair() {
        let frames = ["fav-a", "fav-b"]
        var signals = Self.backgroundRoll()
        signals["fav-a"] = Self.momentSignal("fav-a", axis: 1)
        signals["fav-b"] = Self.momentSignal("fav-b", axis: 2)
        var starred = Self.momentAsset("fav-a", seconds: 0)
        starred.isFavorite = true
        let assets = [starred, Self.momentAsset("fav-b", seconds: 40)]
        let ruling = PostVerdict.rule(
            on: [Self.post("fav", archetype: .montage, frames: frames,
                           inputs: Self.inputs())],
            signals: signals,
            configuration: .default,
            assets: assets
        )
        #expect(ruling.declined == 0)
    }
}
