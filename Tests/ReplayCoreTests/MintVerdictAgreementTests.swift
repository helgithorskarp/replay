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
/// It asked a DIFFERENT question. The mint called the bare three-argument
/// gate, which defaults the whole library away, and the reduced court got two
/// things wrong that no counter could see:
///
///  1. **THE FAVOURITE MERCY INVERTED.** Four solo arms spare a starred frame
///     by asking `assetsByID[frame]?.isFavorite`. Against an empty dictionary
///     that reads `nil`, so the mercy never applied — a favourited frame was
///     REFUSED at the mint that the exit would have spared. The owner's star
///     is the one input the pipeline may never overrule, and it was being
///     overruled precisely where nothing was watching.
///  2. **THREE ARMS RAN DEAD.** `acquiredSolo` needs the roll's camera
///     shapes, `acquiredSet` needs its attested-name index, and the
///     same-moment arm wants its face bar. Without them the mint waved
///     through exactly the parts the exit exists to refuse.
///
/// Both are properties of one shared `PostVerdict.Context` now, and these are
/// the tests that keep them properties.
@Suite("Mint verdict agreement")
struct MintVerdictAgreementTests {

    private static func date(_ day: Int, hour: Int = 12) -> Date {
        var components = DateComponents()
        components.year = 2024
        components.month = 5
        components.day = day
        components.hour = hour
        components.timeZone = TimeZone(identifier: "UTC")
        return Calendar(identifier: .gregorian).date(from: components)!
    }

    /// A roll with known bars, plus the assets behind them, so the context is
    /// built from a library rather than from the feed's own frames.
    private static func roll() -> (
        assets: [AssetRecord], signals: [String: VisionSignals]
    ) {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        for index in 0..<300 {
            let id = "bg-\(index)"
            assets.append(
                AssetRecord(
                    stableID: id,
                    creationDate: date(1 + index % 20, hour: index % 24),
                    coordinate: Coordinate(latitude: 53.4, longitude: -2.2),
                    pixelWidth: 3024,
                    pixelHeight: 4032,
                    hasCameraMetadata: true
                )
            )
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: index < 20 ? 0.40 : 0.80,
                faceRects: [
                    NormalizedRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3),
                    NormalizedRect(x: 0.5, y: 0.1, width: 0.3, height: 0.3),
                ],
                sceneLabels: [SceneLabel("outdoor", confidence: 0.80)],
                sceneDescription: "two people walking on a beach"
            )
        }
        return (assets, signals)
    }

    private static func post(
        _ id: String,
        frames: [String],
        sentence: String? = nil
    ) -> PreparedPost {
        let inputs = CaptionInputs(
            startDate: date(4),
            endDate: date(4),
            season: .spring,
            timeZoneIdentifier: "UTC",
            labels: ["outdoor"],
            assetCount: frames.count,
            peopleCount: 2,
            sceneDescription: sentence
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

    // MARK: - the agreement

    /// A GOLDEN SET, judged twice. Every post the exit rules on gets the same
    /// verdict from the single-post gate the mint calls, given the same
    /// context — which is the only thing that makes "judged at the mint" a
    /// prediction rather than a second opinion.
    ///
    /// `sittingTwinPost` is excluded and cannot be otherwise: it is the one
    /// arm that compares two posts to each other, so it does not exist at the
    /// mint, where there is one post and no assembly.
    @Test("Every post gets the same verdict from the mint's gate and the exit's")
    func mintAndExitAgree() {
        let (assets, signals) = Self.roll()
        var posts: [PreparedPost] = []
        // A plain multi-frame post, a nameless solo, a blurred solo, a
        // paperwork solo, and a solo whose frame the owner starred.
        posts.append(Self.post("plain", frames: ["bg-1", "bg-2", "bg-3"]))
        posts.append(Self.post("nameless", frames: ["bg-40"]))
        posts.append(
            Self.post(
                "blurred", frames: ["bg-41"],
                sentence: "a blurry out of focus image"
            )
        )
        posts.append(
            Self.post(
                "paperwork", frames: ["bg-42"],
                sentence: "a document with printed text on a page"
            )
        )
        posts.append(Self.post("starred", frames: ["bg-43"]))

        var levelled = signals
        levelled["bg-41"]?.sceneDescription = "a blurry out of focus image"
        levelled["bg-41"]?.faceRects = []
        levelled["bg-42"]?.sceneDescription =
            "a document with printed text on a page"
        levelled["bg-42"]?.faceRects = []
        levelled["bg-40"]?.sceneDescription = nil
        levelled["bg-40"]?.sceneLabels = [SceneLabel("outdoor", confidence: 0.10)]

        var starred = assets
        if let index = starred.firstIndex(where: { $0.stableID == "bg-43" }) {
            starred[index].isFavorite = true
        }

        let ruling = PostVerdict.rule(
            on: posts, signals: levelled,
            configuration: .default, assets: starred
        )
        let context = PostVerdict.Context(signals: levelled, assets: starred)
        for (index, post) in posts.enumerated() {
            let atTheMint = PostVerdict.assess(
                post: post, signals: levelled,
                context: context, configuration: .default
            )
            let exitVerdict = ruling.verdicts[index]
            #expect(
                atTheMint == exitVerdict,
                "\(post.spec.id): mint said \(atTheMint), exit said \(exitVerdict)"
            )
        }
    }

    // MARK: - the inverted mercy

    /// The defect itself, pinned in both directions: the reduced court refuses
    /// a starred frame, and the full one spares it.
    @Test("A favourited frame the exit spares is not refused at the mint")
    func theFavouriteMercyIsNotInverted() {
        let (assets, signals) = Self.roll()
        var levelled = signals
        levelled["bg-50"]?.sceneDescription = "a blurry out of focus image"
        levelled["bg-50"]?.faceRects = []
        var starred = assets
        let index = starred.firstIndex { $0.stableID == "bg-50" }!
        starred[index].isFavorite = true

        let post = Self.post(
            "starred-blur", frames: ["bg-50"],
            sentence: "a blurry out of focus image"
        )

        // THE REDUCED COURT — the three-argument gate the mint used to call.
        // No library, so `isFavorite` reads nil and the mercy cannot apply.
        let reduced = PostVerdict.assess(
            post: post, signals: levelled, configuration: .default
        )
        // The four arms that spare a starred frame. WHICH of them convicts a
        // whole-frame blur is not the point being pinned — that the star
        // cannot reach any of them is.
        let starMercyArms: Set<String> = [
            "blurSolo", "openingBlurSolo", "paperworkSolo", "intimateSolo",
        ]
        guard case .decline(let check) = reduced else {
            Issue.record("the reduced court was supposed to be the defect")
            return
        }
        #expect(starMercyArms.contains(check), "unexpected arm: \(check)")

        // THE FULL COURT — the context both ends of the gate now share.
        let context = PostVerdict.Context(signals: levelled, assets: starred)
        let full = PostVerdict.assess(
            post: post, signals: levelled,
            context: context, configuration: .default
        )
        #expect(full == .publish, "the owner's star was overruled")

        // And the exit agrees with the mint, which is the whole property.
        let ruling = PostVerdict.rule(
            on: [post], signals: levelled,
            configuration: .default, assets: starred
        )
        #expect(ruling.verdicts == [full])
    }

    /// The arms that were DEAD at the mint, alive: a provenance arm needs the
    /// roll's camera-shape vocabulary, and without a library it cannot fire at
    /// all. This is the arm that moved a frame on the reference roll.
    @Test("The acquisition arm is awake at the mint")
    func theAcquisitionArmIsAwake() {
        var assets: [AssetRecord] = []
        var signals: [String: VisionSignals] = [:]
        // 300 attested camera stills, all one sensor shape, so the roll has a
        // usable vocabulary.
        for index in 0..<300 {
            let id = "cam-\(index)"
            assets.append(
                AssetRecord(
                    stableID: id,
                    creationDate: Self.date(1 + index % 20),
                    coordinate: Coordinate(latitude: 53.4, longitude: -2.2),
                    pixelWidth: 4032,
                    pixelHeight: 3024,
                    hasCameraMetadata: true
                )
            )
            signals[id] = VisionSignals(
                assetID: id,
                aestheticScore: 0.80,
                faceRects: [
                    NormalizedRect(x: 0.3, y: 0.3, width: 0.3, height: 0.3)
                ],
                sceneLabels: [SceneLabel("outdoor", confidence: 0.80)],
                sceneDescription: "a person on a street"
            )
        }
        // One saved frame: a shape no camera in this roll ever wrote, header
        // read and absent, nobody in the room with the camera.
        let save = AssetRecord(
            stableID: "save",
            creationDate: Self.date(9),
            pixelWidth: 1200,
            pixelHeight: 1199,
            hasCameraMetadata: false
        )
        assets.append(save)
        signals["save"] = VisionSignals(
            assetID: "save",
            aestheticScore: 0.80,
            faceRects: [
                NormalizedRect(x: 0.4, y: 0.4, width: 0.02, height: 0.02)
            ],
            sceneLabels: [SceneLabel("sport", confidence: 0.90)],
            sceneDescription: "a footballer holding a trophy"
        )

        let post = Self.post(
            "acquired", frames: ["save"],
            sentence: "a footballer holding a trophy"
        )
        // The reduced court has no shape vocabulary, so the arm is inert.
        #expect(
            PostVerdict.assess(post: post, signals: signals, configuration: .default)
                == .publish
        )
        let context = PostVerdict.Context(signals: signals, assets: assets)
        #expect(
            PostVerdict.assess(
                post: post, signals: signals,
                context: context, configuration: .default
            ) == .decline(check: "acquiredSolo")
        )
    }
}
