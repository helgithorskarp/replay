import Foundation
import Testing

@testable import ReplayCore

/// THE MINT AND THE EXIT ARE ONE JUDGE.
///
/// The coherence split lifts components out of a union of strangers and mints
/// them as posts of their own. A lifted part that the end-of-line publication
/// verdict would decline is a lost slot AND an orphaned frame — on the
/// measured feed, 10 of 17 end-of-line declines were parts minted here and
/// shot there — so `rank.verdictAtTheMint` asks the question early: a part
/// that would decline is never lifted, and its frames stay in the anchor post
/// that ships.
///
/// That is a prediction only while both ends ask the SAME question. A mint
/// that calls the bare three-argument gate defaults the whole library away,
/// and the reduced court gets two things wrong that no counter can see:
///
///  1. **THE FAVOURITE MERCY INVERTS.** An arm spares a starred frame by
///     asking `assetsByID[frame]?.isFavorite`. Against an empty dictionary
///     that reads `nil`, so a favourited frame is REFUSED at the mint that
///     the exit would have spared. The owner's star is the one input the
///     pipeline may never overrule.
///  2. **THREE ARMS RUN DEAD.** `acquiredSolo` needs the roll's camera
///     shapes; `singleMomentPost` and `sameMomentFrames` need its clock.
///     Without them the mint waves through exactly the parts the exit exists
///     to refuse.
///
/// Both are properties of one shared `PostVerdict.Context`, and these are the
/// tests that keep them properties.
@Suite("Mint verdict agreement")
struct MintVerdictAgreementTests {

    private static func date(
        _ day: Int, hour: Int = 12, second: Int = 0
    ) -> Date {
        var components = DateComponents()
        components.year = 2024
        components.month = 5
        components.day = day
        components.hour = hour
        components.second = second
        components.timeZone = TimeZone(identifier: "UTC")
        return Calendar(identifier: .gregorian).date(from: components)!
    }

    /// Somebody in the room with the camera, twice over.
    private static let company = [
        NormalizedRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3),
        NormalizedRect(x: 0.5, y: 0.1, width: 0.3, height: 0.3),
    ]

    /// The roll the gate measures its bars on, one photograph at a time.
    private struct Library {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]

        mutating func add(
            _ id: String,
            at date: Date,
            aesthetic: Double = 0.80,
            faces: [NormalizedRect] = MintVerdictAgreementTests.company,
            labels: [SceneLabel] = [SceneLabel("outdoor", confidence: 0.80)],
            textCoverage: Double = 0,
            vectorAxis: Int? = nil,
            starred: Bool = false,
            camera: Bool = true,
            width: Int = 3024,
            height: Int = 4032
        ) {
            assets.append(
                AssetRecord(
                    stableID: id,
                    creationDate: date,
                    coordinate: camera
                        ? Coordinate(latitude: 53.4, longitude: -2.2) : nil,
                    pixelWidth: width,
                    pixelHeight: height,
                    isFavorite: starred,
                    hasCameraMetadata: camera
                )
            )
            var vector: [Double] = []
            if let vectorAxis {
                vector = [Double](repeating: 0, count: 32)
                vector[vectorAxis % 32] = 1
            }
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: aesthetic,
                faceRects: faces,
                sceneLabels: labels,
                featureVector: vector,
                textRegionCount: textCoverage > 0 ? 1 : 0,
                textRegionCoverage: textCoverage
            )
        }
    }

    /// A roll with known bars — 0.80 median top label, 0.40 aesthetic floor —
    /// and 300 attested camera stills in one sensor shape, so it also has a
    /// usable shape vocabulary.
    private static func roll() -> Library {
        var library = Library()
        for index in 0..<300 {
            library.add(
                "bg-\(index)",
                at: date(1 + index % 20, hour: index % 24),
                aesthetic: index < 20 ? 0.40 : 0.80
            )
        }
        return library
    }

    private static func post(
        _ id: String,
        frames: [String],
        labels: [String] = ["outdoor"]
    ) -> PreparedPost {
        let inputs = CaptionInputs(
            startDate: date(4),
            endDate: date(4),
            season: .spring,
            timeZoneIdentifier: "UTC",
            labels: labels,
            assetCount: frames.count,
            peopleCount: 2
        )
        let candidate = PostCandidate(
            id: id,
            clusterID: "day:2024-05-04:\(id)",
            lens: .day,
            archetype: frames.count == 1 ? .heroShot : .photoDump,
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
            archetype: candidate.archetype,
            orderedAssetIDs: frames,
            cropRects: Dictionary(
                uniqueKeysWithValues: frames.map { ($0, NormalizedRect.full) }
            ),
            headline: "a walk on the beach",
            subhead: "May 2024",
            trackID: "track",
            seed: candidate.noveltySeed,
            provenance: PostProvenance(
                lens: .day, clusterID: candidate.clusterID, candidateID: id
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

    /// The mint's own call, argument for argument — see
    /// `FeedRanker.splitIncoherentPosts`.
    private static func atTheMint(
        _ post: PreparedPost,
        signals: [String: VisionSignals],
        context: PostVerdict.Context,
        tally: inout PostVerdict.ArmTally
    ) -> PostVerdict.Verdict {
        PostVerdict.assess(
            post: post,
            signals: signals,
            bars: context.bars,
            configuration: .default,
            assetsByID: context.assetsByID,
            shapes: context.shapes,
            faceAreaBar: context.faceAreaBar,
            tally: &tally
        )
    }

    // MARK: - the agreement

    /// One post for the golden set: what it is, which arm it exists for, and
    /// what that arm is supposed to do with it.
    private struct Exhibit {
        var post: PreparedPost
        /// The `PostVerdict.Arm` this post is here to wake; `nil` for the
        /// ordinary post nothing has a quarrel with.
        var arm: String?
        var verdict: PostVerdict.Verdict
    }

    /// A post per arm, each guilty of exactly one thing, plus two the gate
    /// must let through.
    private static func goldenSet(
        in library: inout Library
    ) -> [Exhibit] {
        var exhibits: [Exhibit] = []
        func exhibit(
            _ id: String,
            _ frames: [String],
            labels: [String] = ["outdoor"],
            arm: String?,
            _ verdict: PostVerdict.Verdict
        ) {
            exhibits.append(
                Exhibit(
                    post: post(id, frames: frames, labels: labels),
                    arm: arm, verdict: verdict
                )
            )
        }

        exhibit("plain", ["bg-21", "bg-22", "bg-23"], arm: nil, .publish)

        // Nobody in it, nothing on the caption sheet, and a classifier less
        // sure than it usually is on this roll.
        library.add(
            "ceiling", at: date(2, hour: 3), faces: [],
            labels: [SceneLabel("material", confidence: 0.10)]
        )
        exhibit(
            "nameless", ["ceiling"], labels: [], arm: "namelessSolo",
            .decline(check: "namelessSolo")
        )

        // Its own camera wrote it, and half the frame is writing.
        library.add(
            "slide", at: date(3, hour: 3), faces: [],
            labels: [SceneLabel("structure", confidence: 0.90)],
            textCoverage: 0.488
        )
        exhibit(
            "utility", ["slide"], arm: "utilitySolo",
            .decline(check: "utilitySolo")
        )

        // A shape no camera in this roll ever wrote, header read and absent,
        // nobody in the room with the camera.
        library.add(
            "save", at: date(4, hour: 3),
            faces: [NormalizedRect(x: 0.4, y: 0.4, width: 0.02, height: 0.02)],
            labels: [SceneLabel("sport", confidence: 0.90)],
            camera: false, width: 1200, height: 1199
        )
        exhibit(
            "acquired", ["save"], arm: "acquiredSolo",
            .decline(check: "acquiredSolo")
        )

        let garment = [
            SceneLabel("people", confidence: 0.84),
            SceneLabel("underwear", confidence: 0.61),
        ]
        library.add("undressed", at: date(5, hour: 3), labels: garment)
        exhibit(
            "intimate", ["undressed"], arm: "intimateSolo",
            .decline(check: "intimateSolo")
        )
        // The same photograph with the owner's star on it.
        library.add(
            "undressed-starred", at: date(6, hour: 3), labels: garment,
            starred: true
        )
        exhibit(
            "starred", ["undressed-starred"], arm: "intimateSolo", .publish
        )

        // Two frames forty seconds apart and as unalike as the space allows:
        // the clock convicts alone.
        library.add("pair-a", at: date(7, hour: 3), vectorAxis: 1)
        library.add("pair-b", at: date(7, hour: 3, second: 40), vectorAxis: 2)
        exhibit(
            "one-moment", ["pair-a", "pair-b"], arm: "singleMomentPost",
            .decline(check: "singleMomentPost")
        )

        // A two-day story that shows one of its photographs twice.
        library.add("twin-a", at: date(8, hour: 3), vectorAxis: 3)
        library.add("twin-b", at: date(8, hour: 3, second: 5), vectorAxis: 3)
        library.add("next-day", at: date(9, hour: 3), vectorAxis: 4)
        exhibit(
            "twice", ["twin-a", "twin-b", "next-day"], arm: "sameMomentFrames",
            .trim(dropping: ["twin-b"], check: "worstFrame")
        )

        // A story carrying one frame from the bottom of the roll.
        library.add("murk", at: date(10, hour: 3), aesthetic: 0.05)
        exhibit(
            "worst", ["bg-31", "murk", "bg-32"], arm: "worstFrame",
            .trim(dropping: ["murk"], check: "worstFrame")
        )
        return exhibits
    }

    /// A GOLDEN SET, judged twice. Every post the exit rules on gets the same
    /// verdict from the call the mint makes, given the same context — which is
    /// the only thing that makes "judged at the mint" a prediction rather than
    /// a second opinion.
    ///
    /// `sittingTwinPost` is excluded and cannot be otherwise — see
    /// `onlyTheExitSeesTwoPostsAtOnce`.
    @Test("Every post gets the same verdict from the mint's gate and the exit's")
    func mintAndExitAgree() {
        var library = Self.roll()
        let exhibits = Self.goldenSet(in: &library)
        let ruling = PostVerdict.rule(
            on: exhibits.map(\.post), signals: library.signals,
            configuration: .default, assets: library.assets
        )
        let context = PostVerdict.Context(
            signals: library.signals, assets: library.assets
        )
        var mintArms = PostVerdict.ArmTally()
        for (index, exhibit) in exhibits.enumerated() {
            var woken = PostVerdict.ArmTally()
            let atTheMint = Self.atTheMint(
                exhibit.post, signals: library.signals,
                context: context, tally: &woken
            )
            mintArms.absorb(woken)
            let atTheExit = ruling.verdicts[index]
            #expect(
                atTheMint == atTheExit,
                "\(exhibit.post.spec.id): mint said \(atTheMint), exit said \(atTheExit)"
            )
            // An agreement between two courts that both wave everything
            // through is worth nothing, so the verdict itself is pinned too,
            // and so is the one arm that may have reached it.
            if RuleSwitches.disabled.isEmpty {
                #expect(
                    atTheExit == exhibit.verdict,
                    "\(exhibit.post.spec.id): expected \(exhibit.verdict), got \(atTheExit)"
                )
                #expect(
                    Array(woken.firings.keys) == [exhibit.arm].compactMap { $0 },
                    "\(exhibit.post.spec.id) woke \(woken.firings)"
                )
            }
        }
        // The same arms fired at both ends, the same number of times.
        #expect(mintArms == ruling.arms)
        // …and not one of them slept through the set.
        guard !RuleSwitches.isDisabled("verdict") else { return }
        let silent = PostVerdict.arms.filter {
            $0.id != "sittingTwinPost"
                && !RuleSwitches.isDisabled($0.control)
                && ruling.arms.firings[$0.id] == nil
        }
        #expect(
            silent.isEmpty,
            "no post in the golden set wakes \(silent.map(\.id))"
        )
    }

    /// The one arm that compares two posts to each other: a sitting that came
    /// out as two lone heroes. At the mint there is one post and no assembly,
    /// so this is the only verdict the two ends may differ on.
    @Test("Two heroes from one sitting are the exit's alone to judge")
    func onlyTheExitSeesTwoPostsAtOnce() {
        guard !RuleSwitches.isDisabled("verdict"),
              !RuleSwitches.isDisabled("verdict.sittingTwinPosts")
        else { return }
        var library = Self.roll()
        library.add("first", at: Self.date(11, hour: 3), aesthetic: 0.70)
        library.add("second", at: Self.date(11, hour: 3, second: 20))
        let heroes = ["first", "second"].map { Self.post($0, frames: [$0]) }

        let context = PostVerdict.Context(
            signals: library.signals, assets: library.assets
        )
        var arms = PostVerdict.ArmTally()
        for hero in heroes {
            #expect(
                Self.atTheMint(
                    hero, signals: library.signals,
                    context: context, tally: &arms
                ) == .publish
            )
        }
        #expect(arms.isEmpty)

        // The better-looking of the two keeps its page.
        let ruling = PostVerdict.rule(
            on: heroes, signals: library.signals,
            configuration: .default, assets: library.assets
        )
        #expect(
            ruling.verdicts == [.decline(check: "sittingTwinPost"), .publish]
        )
        #expect(ruling.arms.firings == ["sittingTwinPost": 1])
    }

    // MARK: - the inverted mercy

    /// The defect itself, pinned in both directions: the reduced court refuses
    /// a starred frame, and the full one spares it.
    @Test("A favourited frame the exit spares is not refused at the mint")
    func theFavouriteMercyIsNotInverted() {
        guard !RuleSwitches.isDisabled("verdict"),
              !RuleSwitches.isDisabled("verdict.intimateSoloStandsDown")
        else { return }
        var library = Self.roll()
        library.add(
            "hotel", at: Self.date(5, hour: 3),
            labels: [
                SceneLabel("people", confidence: 0.84),
                SceneLabel("underwear", confidence: 0.61),
            ],
            starred: true
        )
        let post = Self.post("starred", frames: ["hotel"])

        // THE REDUCED COURT — the three-argument gate. No library, so
        // `isFavorite` reads nil and the mercy cannot apply.
        #expect(
            PostVerdict.assess(
                post: post, signals: library.signals, configuration: .default
            ) == .decline(check: "intimateSolo")
        )

        // THE FULL COURT — the context both ends of the gate share.
        let context = PostVerdict.Context(
            signals: library.signals, assets: library.assets
        )
        var arms = PostVerdict.ArmTally()
        let atTheMint = Self.atTheMint(
            post, signals: library.signals, context: context, tally: &arms
        )
        #expect(atTheMint == .publish, "the owner's star was overruled")
        // Overruled by the star, not asleep: the arm is counted before mercy.
        #expect(arms.firings["intimateSolo"] == 1)

        // And the exit agrees with the mint, which is the whole property.
        let ruling = PostVerdict.rule(
            on: [post], signals: library.signals,
            configuration: .default, assets: library.assets
        )
        #expect(ruling.verdicts == [atTheMint])
    }

    // MARK: - the arms a missing library puts to sleep

    /// A provenance arm needs the roll's camera-shape vocabulary, and without
    /// a library it cannot fire at all. This is the arm that moved a frame on
    /// the reference roll.
    @Test("The acquisition arm is awake at the mint")
    func theAcquisitionArmIsAwake() {
        guard !RuleSwitches.isDisabled("verdict"),
              !RuleSwitches.isDisabled("verdict.acquiredSolo")
        else { return }
        var library = Self.roll()
        library.add(
            "save", at: Self.date(9, hour: 3),
            faces: [NormalizedRect(x: 0.4, y: 0.4, width: 0.02, height: 0.02)],
            labels: [SceneLabel("sport", confidence: 0.90)],
            camera: false, width: 1200, height: 1199
        )
        let post = Self.post("acquired", frames: ["save"])
        // The reduced court has no shape vocabulary, so the arm is inert.
        #expect(
            PostVerdict.assess(
                post: post, signals: library.signals, configuration: .default
            ) == .publish
        )
        #expect(
            PostVerdict.assess(
                post: post, signals: library.signals,
                context: PostVerdict.Context(
                    signals: library.signals, assets: library.assets
                ),
                configuration: .default
            ) == .decline(check: "acquiredSolo")
        )
    }

    /// The two arms that read the clock, which is a fact about the library
    /// and not about the pixels.
    @Test("The clock arms are awake at the mint")
    func theClockArmsAreAwake() {
        guard !RuleSwitches.isDisabled("verdict"),
              !RuleSwitches.isDisabled("verdict.singleMomentPost"),
              !RuleSwitches.isDisabled("verdict.sameMomentFrames")
        else { return }
        var library = Self.roll()
        library.add("twin-a", at: Self.date(8, hour: 3), vectorAxis: 3)
        library.add(
            "twin-b", at: Self.date(8, hour: 3, second: 5), vectorAxis: 3
        )
        library.add("next-day", at: Self.date(9, hour: 3), vectorAxis: 4)
        let pair = Self.post("pair", frames: ["twin-a", "twin-b"])
        let story = Self.post(
            "story", frames: ["twin-a", "twin-b", "next-day"]
        )
        for post in [pair, story] {
            #expect(
                PostVerdict.assess(
                    post: post, signals: library.signals,
                    configuration: .default
                ) == .publish
            )
        }
        let context = PostVerdict.Context(
            signals: library.signals, assets: library.assets
        )
        #expect(
            PostVerdict.assess(
                post: pair, signals: library.signals,
                context: context, configuration: .default
            ) == .decline(check: "singleMomentPost")
        )
        #expect(
            PostVerdict.assess(
                post: story, signals: library.signals,
                context: context, configuration: .default
            ) == .trim(dropping: ["twin-b"], check: "worstFrame")
        )
    }
}
