import Foundation
import Testing

@testable import ReplayCore

/// The two solo arms of the publication verdict, tested on the two frames that
/// commissioned them.
///
/// Both leaked into the feed the owner scrolled on 2026-08-14, and both were
/// traced through the shipped pipeline against his own evening index before a
/// line of the fix was written. They are one defect: the learned junk probe
/// scored the saved press photograph 0.2268 and the lecture slide 0.2171
/// against a keep bar of 0.30, and the wall's rescue clause returns as soon as
/// the probe vouches — so `isSavedMediaWithoutContext`, which convicts the
/// first, and `junkAttribution`, which convicts the second, were never asked.
///
/// The fixtures below carry those frames' MEASURED signals, so a future change
/// that re-opens either hole fails here rather than on his phone. The tests
/// that matter most are the survivals: the same provenance with somebody
/// actually in the frame is a photograph a friend sent him, and it keeps its
/// page.
@Suite("Solo provenance and utility verdicts")
struct SoloProvenanceVerdictTests {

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

    /// A library with a camera vocabulary: 240 attested 4032x3024 frames, well
    /// clear of `CameraShapes.minimumSample`. Every bar the verdict uses is
    /// measured off this population by the code under test.
    private static func attestedLibrary() -> [AssetRecord] {
        (0..<240).map { index in
            AssetRecord(
                stableID: "cam-\(index)",
                creationDate: date(1),
                coordinate: Coordinate(latitude: 64, longitude: -22),
                timeZoneIdentifier: "UTC",
                mediaType: .photo,
                duration: 0,
                pixelWidth: 4032,
                pixelHeight: 3024,
                isFavorite: false,
                isScreenshot: false,
                burstID: nil,
                sourceHints: [],
                hasCameraMetadata: true
            )
        }
    }

    /// A background roll big enough for `RollBars` to be measurable, with a
    /// median top-label confidence of 0.80 — deliberately BELOW the fixtures'
    /// own 0.87, so `namelessSolo` cannot be what refuses them and each arm is
    /// tested on its own merits.
    private static func backgroundRoll() -> [String: VisionSignals] {
        var signals: [String: VisionSignals] = [:]
        for index in 0..<60 {
            signals["bg-\(index)"] = VisionSignals(
                assetID: "bg-\(index)",
                aestheticScore: index < 4 ? 0.40 : 0.80,
                sceneLabels: [SceneLabel("outdoor", confidence: 0.80)]
            )
        }
        return signals
    }

    private static func asset(
        _ id: String,
        width: Int,
        height: Int,
        hasCameraMetadata: Bool?,
        coordinate: Coordinate? = nil
    ) -> AssetRecord {
        AssetRecord(
            stableID: id,
            creationDate: date(10),
            coordinate: coordinate,
            timeZoneIdentifier: "UTC",
            mediaType: .photo,
            duration: 0,
            pixelWidth: width,
            pixelHeight: height,
            isFavorite: false,
            isScreenshot: false,
            burstID: nil,
            sourceHints: [],
            hasCameraMetadata: hasCameraMetadata
        )
    }

    private static func solo(_ id: String, labels: [String]) -> PreparedPost {
        let inputs = CaptionInputs(
            startDate: date(10),
            endDate: date(10),
            season: .spring,
            timeZoneIdentifier: "UTC",
            labels: labels,
            assetCount: 1,
            peopleCount: labels.contains("people") ? 1 : 0,
            sceneDescription: nil
        )
        let candidate = PostCandidate(
            id: id,
            clusterID: "cluster:\(id)",
            lens: .hero,
            archetype: .heroShot,
            orderedAssetIDs: [id],
            cropHints: [id: CropHint(frame: .fullBleed9x16)],
            captionInputs: inputs,
            musicMood: MusicMoodVector(energy: 0.4, valence: 0.5, warmth: 0.5, night: 0),
            cohesionScore: 1,
            noveltySeed: ReplayMath.stableSeed(id)
        )
        let spec = PostSpec(
            id: "post:\(id)",
            archetype: .heroShot,
            orderedAssetIDs: [id],
            cropRects: [id: NormalizedRect.full],
            headline: "from november 12",
            subhead: "2021",
            trackID: "track",
            seed: candidate.noveltySeed,
            provenance: PostProvenance(
                lens: .hero,
                clusterID: candidate.clusterID,
                candidateID: id,
                eventIDs: nil
            ),
            cohesionScore: 1,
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

    /// The driver frame's own measured signals: one face filling 0.69% of the
    /// frame, `people`/`adult` at 0.761, a high aesthetic (press photography is
    /// well shot — that is the whole problem) and a trace of sponsor text.
    private static func savedPressPhotographSignal(
        _ id: String, faceArea: Double = 0.0069
    ) -> VisionSignals {
        let side = faceArea.squareRoot()
        var signal = VisionSignals(
            assetID: id,
            aestheticScore: 0.8557,
            faceRects: [
                NormalizedRect(x: 0.67, y: 0.78, width: side, height: side)
            ],
            sceneLabels: [
                SceneLabel("people", confidence: 0.761),
                SceneLabel("adult", confidence: 0.761),
                SceneLabel("machine", confidence: 0.597),
                SceneLabel("vehicle", confidence: 0.594),
                SceneLabel("automobile", confidence: 0.594),
                SceneLabel("car", confidence: 0.591),
            ],
            featureVector: [0.4, 0.1]
        )
        signal.textRegionCount = 1
        signal.textRegionCoverage = 0.0183
        return signal
    }

    /// The lecture frame's own measured signals: text geometry covering 0.488
    /// of the frame, a lecturer's face at 0.23%, and `people`/`adult` at 0.871
    /// — confidently ABOVE the roll's median, which is exactly why
    /// `namelessSolo` waved it through.
    private static func lectureSlideSignal(
        _ id: String, faceArea: Double = 0.00227
    ) -> VisionSignals {
        let side = faceArea.squareRoot()
        var signal = VisionSignals(
            assetID: id,
            aestheticScore: 0.5054,
            faceRects: [
                NormalizedRect(x: 0.18, y: 0.38, width: side, height: side)
            ],
            sceneLabels: [
                SceneLabel("people", confidence: 0.871),
                SceneLabel("adult", confidence: 0.871),
                SceneLabel("machine", confidence: 0.353),
                SceneLabel("clock", confidence: 0.353),
                SceneLabel("structure", confidence: 0.22),
                SceneLabel("sign", confidence: 0.22),
                SceneLabel("whiteboard", confidence: 0.132),
            ],
            featureVector: [0.4, 0.1]
        )
        signal.textRegionCount = 1
        signal.textRegionCoverage = 0.48828125
        return signal
    }

    private static func verdict(
        post: PreparedPost,
        signal: VisionSignals,
        asset: AssetRecord,
        library: [AssetRecord]
    ) -> PostVerdict.Verdict {
        var signals = backgroundRoll()
        signals[signal.assetID] = signal
        return PostVerdict.rule(
            on: [post],
            signals: signals,
            configuration: TunedProfile.configuration(),
            assets: library + [asset]
        ).verdicts[0]
    }

    // MARK: - the two frames that leaked

    @Test("A saved press photograph given a whole page is declined")
    func savedPressPhotographSoloDeclines() {
        // 1200x1199 is the driver frame's real shape, and no attested camera
        // in the fixture library ever wrote it.
        let asset = Self.asset("verstappen", width: 1200, height: 1199, hasCameraMetadata: false)
        let verdict = Self.verdict(
            post: Self.solo("verstappen", labels: ["people", "adult", "machine"]),
            signal: Self.savedPressPhotographSignal("verstappen"),
            asset: asset,
            library: Self.attestedLibrary()
        )
        #expect(verdict == .decline(check: "acquiredSolo"))
    }

    @Test("A photographed lecture slide given a whole page is declined")
    func lectureSlideSoloDeclines() {
        // A REAL camera wrote this one, with GPS — nothing about its
        // provenance is suspicious, and that is the point: the acquisition arm
        // must not be what refuses it.
        let asset = Self.asset(
            "lecture", width: 4032, height: 3024, hasCameraMetadata: true,
            coordinate: Coordinate(latitude: 63.99, longitude: -22.55)
        )
        let verdict = Self.verdict(
            post: Self.solo("lecture", labels: ["people", "adult", "machine"]),
            signal: Self.lectureSlideSignal("lecture"),
            asset: asset,
            library: Self.attestedLibrary()
        )
        #expect(verdict == .decline(check: "utilitySolo"))
    }

    @Test("namelessSolo could never have caught the lecture")
    func lectureIsNotNameless() {
        // The frame names plenty — `people` at 0.871 against a 0.80 median —
        // which is why point 11 needed an arm of its own rather than a wider
        // `namelessSolo`. Pinned so nobody 'simplifies' the two into one.
        let signal = Self.lectureSlideSignal("lecture")
        let bars = PostVerdict.RollBars.measure(signals: Self.backgroundRoll())
        #expect(PostVerdict.topLabelConfidence(signal)! > bars.topLabelConfidenceMedian!)
    }

    // MARK: - what must NOT be refused

    @Test("The same provenance with somebody actually in the frame keeps its page")
    func airDroppedPhotographOfPeopleSurvives() {
        // Byte for byte the driver's provenance — headerless, a shape no
        // camera in the library wrote — and a face filling 4% of the frame.
        // This is the photograph a friend sent him, and the doctrine says it
        // is a real memory.
        let asset = Self.asset("shared", width: 1200, height: 1199, hasCameraMetadata: false)
        let verdict = Self.verdict(
            post: Self.solo("shared", labels: ["people", "adult"]),
            signal: Self.savedPressPhotographSignal("shared", faceArea: 0.04),
            asset: asset,
            library: Self.attestedLibrary()
        )
        #expect(verdict == .publish)
    }

    @Test("A whiteboard with somebody standing at it keeps its page")
    func lectureWithCompanyInTheRoomSurvives() {
        let asset = Self.asset(
            "seminar", width: 4032, height: 3024, hasCameraMetadata: true,
            coordinate: Coordinate(latitude: 63.99, longitude: -22.55)
        )
        let verdict = Self.verdict(
            post: Self.solo("seminar", labels: ["people", "adult"]),
            signal: Self.lectureSlideSignal("seminar", faceArea: 0.05),
            asset: asset,
            library: Self.attestedLibrary()
        )
        #expect(verdict == .publish)
    }

    @Test("A headerless dog photograph keeps its page")
    func headerlessDogSurvives() {
        // The class the blunt fix would have destroyed: 37 shipped frames on
        // his evening feed are headerless small-format REAL photographs, and
        // the measured examples are dogs and landscapes. This one is
        // camera-shaped, so the acquisition arm never sees it, and it names no
        // screen or document, so the utility arm never sees it either.
        let asset = Self.asset("dog", width: 4032, height: 3024, hasCameraMetadata: false)
        var signal = VisionSignals(
            assetID: "dog",
            aestheticScore: 0.72,
            sceneLabels: [
                SceneLabel("animal", confidence: 0.93),
                SceneLabel("canine", confidence: 0.92),
                SceneLabel("dog", confidence: 0.91),
            ],
            featureVector: [0.4, 0.1]
        )
        signal.textRegionCount = 0
        signal.textRegionCoverage = 0
        let verdict = Self.verdict(
            post: Self.solo("dog", labels: ["animal", "canine", "dog"]),
            signal: signal,
            asset: asset,
            library: Self.attestedLibrary()
        )
        #expect(verdict == .publish)
    }

    // MARK: - generality

    @Test("A library too small to have a camera vocabulary stands the arm down")
    func smallLibraryStandsAcquisitionArmDown() {
        // 300 assets, none attested: `CameraShapes` cannot be built, so the
        // arm refuses to guess. The same frame that declines above publishes
        // here, and that is the difference between a measured rule and a typed
        // one.
        let library = (0..<300).map {
            Self.asset("small-\($0)", width: 4032, height: 3024, hasCameraMetadata: nil)
        }
        let asset = Self.asset("verstappen", width: 1200, height: 1199, hasCameraMetadata: false)
        let verdict = Self.verdict(
            post: Self.solo("verstappen", labels: ["people", "adult", "machine"]),
            signal: Self.savedPressPhotographSignal("verstappen"),
            asset: asset,
            library: library
        )
        #expect(verdict == .publish)
    }

    @Test("A camcorder's shape is not evidence about a still")
    func cameraShapesIgnoreVideo() {
        // The category error found on 2026-08-14: the vocabulary was built
        // from every attested asset, so the VIDEO sensor's 1920x1080 sat in a
        // set that is only ever consulted about a photograph — and a
        // headerless 1080x1920 still, which is the shape of a phone screen,
        // read as camera-produced on the strength of a clip. A camcorder shape
        // can only ever excuse a still, never convict one, so this direction
        // is the whole point.
        var library = Self.attestedLibrary()
        for index in 0..<40 {
            var clip = Self.asset(
                "clip-\(index)", width: 1920, height: 1080, hasCameraMetadata: true
            )
            clip.mediaType = .video
            library.append(clip)
        }
        let screenShaped = Self.asset(
            "screen", width: 1080, height: 1920, hasCameraMetadata: false
        )
        let shapes = SavedContentProvenance.CameraShapes(assets: library)
        #expect(shapes.isUsable)
        #expect(!shapes.produced(screenShaped))
        #expect(
            SavedContentProvenance.verdict(for: screenShaped, shapes: shapes)
                == .saved
        )
        // And the still the clips were shot beside is untouched, so this is a
        // narrowing of the vocabulary and not a widening of the verdict.
        let cameraShaped = Self.asset(
            "real", width: 4032, height: 3024, hasCameraMetadata: false
        )
        #expect(
            SavedContentProvenance.verdict(for: cameraShaped, shapes: shapes)
                == .unknown
        )
    }

    @Test("A Live Photo counts as a still, so a Live-Photo roll keeps a vocabulary")
    func livePhotosCountTowardsTheVocabulary() {
        // The regression the stills-only narrowing could have caused: on the
        // owner's roll 172 of the 382 attested frames are Live Photos, and
        // dropping them takes the sample to 111 — under `minimumSample`, which
        // would stand the whole acquisition arm down. A Live Photo is a still
        // with a clip stapled to it and its pixels come off the stills sensor.
        var library = (0..<240).map { index -> AssetRecord in
            var asset = Self.asset(
                "live-\(index)", width: 4032, height: 3024, hasCameraMetadata: true
            )
            asset.mediaType = .livePhoto
            return asset
        }
        library.append(
            Self.asset("odd", width: 1200, height: 1199, hasCameraMetadata: false)
        )
        let shapes = SavedContentProvenance.CameraShapes(assets: library)
        #expect(shapes.isUsable)
        #expect(shapes.sampleCount == 240)
        #expect(!shapes.produced(library.last!))
    }

    @Test("A multi-frame post is never touched by either arm")
    func multiFramePostsAreUntouched() {
        // The narrowing that made the fix shippable: inside a post with
        // company, the probe's rescue costs one frame among several that vouch
        // for it. Measured on his evening feed, every one of the 183 surviving
        // posts is frame-for-frame identical and only 6 solos left.
        var post = Self.solo("verstappen", labels: ["people", "adult", "machine"])
        post.spec.orderedAssetIDs = ["verstappen", "bg-10"]
        post.candidate.orderedAssetIDs = ["verstappen", "bg-10"]
        post.spec.archetype = .photoDump
        post.candidate.archetype = .photoDump
        let asset = Self.asset("verstappen", width: 1200, height: 1199, hasCameraMetadata: false)
        let verdict = Self.verdict(
            post: post,
            signal: Self.savedPressPhotographSignal("verstappen"),
            asset: asset,
            library: Self.attestedLibrary()
        )
        #expect(verdict == .publish)
    }

    // MARK: - the third arm: a seat, not a frame

    /// The frame that held round 15's install, with its measured signals: a
    /// full-bleed hero at slot 29 of the opening stretch, shot on his own
    /// camera with GPS — so nothing about its provenance is suspicious, and
    /// nothing about it should be. The garment is the whole case.
    private static func intimateSignal(_ id: String) -> VisionSignals {
        var signal = VisionSignals(
            assetID: id,
            aestheticScore: 0.7157,
            faceRects: [
                NormalizedRect(x: 0.38, y: 0.54, width: 0.0609, height: 0.0457)
            ],
            sceneLabels: [
                SceneLabel("people", confidence: 0.8425),
                SceneLabel("adult", confidence: 0.8306),
                SceneLabel("structure", confidence: 0.7047),
                SceneLabel("door", confidence: 0.6665),
                SceneLabel("clothing", confidence: 0.6338),
                SceneLabel("textile", confidence: 0.5938),
            ],
            featureVector: [0.4, 0.1]
        )
        signal.sceneDescription = """
            A shirtless man wearing black Puma underwear and a black watch \
            standing on a bed in a room with a mounted TV, a white door, and \
            a blue suitcase nearby
            """
        signal.textRegionCount = 0
        signal.textRegionCoverage = 0
        return signal
    }

    private static func ownCamera(_ id: String) -> AssetRecord {
        Self.asset(
            id, width: 4032, height: 3024, hasCameraMetadata: true,
            coordinate: Coordinate(latitude: 28.12, longitude: -16.72)
        )
    }

    @Test("A man in his underwear is declined a full-bleed page")
    func intimateSoloDeclines() {
        let verdict = Self.verdict(
            post: Self.solo("hotel", labels: ["people", "adult", "clothing"]),
            signal: Self.intimateSignal("hotel"),
            asset: Self.ownCamera("hotel"),
            library: Self.attestedLibrary()
        )
        #expect(
            verdict
                == (RuleSwitches.isDisabled("verdict.intimateSoloStandsDown")
                    ? .publish
                    : .decline(check: "intimateSolo"))
        )
    }

    @Test("A starred one is the owner asking for the page")
    func starredIntimateSoloSurvives() {
        // The mercy the blur and paperwork arms already grant, in the same
        // shape: a star is him saying he wants this frame.
        var asset = Self.ownCamera("hotel")
        asset.isFavorite = true
        let verdict = Self.verdict(
            post: Self.solo("hotel", labels: ["people", "adult", "clothing"]),
            signal: Self.intimateSignal("hotel"),
            asset: asset,
            library: Self.attestedLibrary()
        )
        #expect(verdict == .publish)
    }

    @Test("The frame is refused a SEAT, not the library")
    func intimateFrameRidesInsideATelling() {
        // The narrowing that makes this shippable, and the whole argument
        // for putting it in the solo lane: four-up inside a May telling the
        // same photograph is context, and the ablated build ships it there.
        var post = Self.solo("hotel", labels: ["people", "adult", "clothing"])
        post.spec.orderedAssetIDs = ["hotel", "bg-10"]
        post.candidate.orderedAssetIDs = ["hotel", "bg-10"]
        post.spec.archetype = .photoDump
        post.candidate.archetype = .photoDump
        let verdict = Self.verdict(
            post: post,
            signal: Self.intimateSignal("hotel"),
            asset: Self.ownCamera("hotel"),
            library: Self.attestedLibrary()
        )
        #expect(verdict == .publish)
    }

    @Test("Beachwear and sportswear are not underwear")
    func theWardrobeIsNotTheIntimateList() {
        // The generality line. The wardrobe list this vocabulary sits beside
        // holds `shorts`, `vest`, `top` — a roll of holidays and five-a-side
        // is made of those, and every one of them keeps its page.
        for sentence in [
            "A man in blue swim shorts standing at the edge of a hotel pool",
            "A young man in a white vest and shorts on a football pitch",
            "A woman in a red bikini lying on a towel on the sand",
            "A woman in a grey sports bra stretching before a run",
        ] {
            #expect(!DescriptionEditor.speaksIntimateClothing(sentence))
        }
    }

    @Test("A garment with nobody in it, and a fighter, are not the rule")
    func theIntimateWordsNeedSomebodyWearingThem() {
        #expect(
            !DescriptionEditor.speaksIntimateClothing(
                "Folded underwear stacked in an open wooden drawer"
            )
        )
        #expect(
            !DescriptionEditor.speaksIntimateClothing(
                "Two boxers trading punches in a floodlit ring"
            )
        )
        // And the shapes that can only be the garment still convict.
        #expect(
            DescriptionEditor.speaksIntimateClothing(
                "A man standing in his boxers by the window"
            )
        )
        #expect(
            DescriptionEditor.speaksIntimateClothing(
                "A woman in a bra and knickers sitting on the edge of a bed"
            )
        )
    }

    @Test("Both arms are ablatable")
    func bothArmsAreAblatable() {
        // Every rule behind a switch. This asserts the switch NAMES exist and
        // are the ones the loop will type; the ablation itself is an
        // environment variable and cannot be set from inside a test process.
        #expect(!PostVerdict.soloArmSwitchNames.isEmpty)
        #expect(PostVerdict.soloArmSwitchNames.contains("verdict.acquiredSolo"))
        #expect(PostVerdict.soloArmSwitchNames.contains("verdict.utilitySolo"))
    }
}
