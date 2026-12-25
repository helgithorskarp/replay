import Foundation
import Testing

@testable import ReplayCore

/// The two solo arms of the publication verdict: saved media without context and junk
/// attribution. The learned junk probe can vouch for a saved press photograph or a
/// lecture slide, and the wall's rescue clause then never asks those checks.
///
/// The fixtures carry realistic measured signals. The survivals matter most: the same
/// provenance with somebody actually in the frame is a photograph a friend sent, and
/// keeps its page.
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

    /// A library with a camera vocabulary: 240 attested 4032x3024 frames, well over
    /// `CameraShapes.minimumSample`.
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

    /// A background library big enough for `RollBars`, with a median top-label confidence
    /// of 0.80, below the fixtures' 0.87, so `namelessSolo` is not what refuses them.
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
            peopleCount: labels.contains("people") ? 1 : 0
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

    /// A saved press photograph: a face filling 0.69% of the frame, `people`/`adult` at
    /// 0.761, a high aesthetic and a trace of sponsor text.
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

    /// A lecture slide: text covering 0.488 of the frame, a face at 0.23%, and
    /// `people`/`adult` at 0.871, above the median, so `namelessSolo` passes it.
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
        // No attested camera in the fixture library wrote 1200x1199.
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
        // A real camera wrote this one, with GPS, so the acquisition arm must not refuse it.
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
        // The frame names plenty (`people` at 0.871 against a 0.80 median), so it needs an
        // arm of its own rather than a wider `namelessSolo`.
        let signal = Self.lectureSlideSignal("lecture")
        let bars = PostVerdict.RollBars.measure(signals: Self.backgroundRoll())
        #expect(PostVerdict.topLabelConfidence(signal)! > bars.topLabelConfidenceMedian!)
    }

    // MARK: - what must NOT be refused

    @Test("The same provenance with somebody actually in the frame keeps its page")
    func airDroppedPhotographOfPeopleSurvives() {
        // The same provenance with a face filling 4% of the frame: a photograph a friend sent.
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
        // Headerless small-format real photographs exist, many of dogs and landscapes. This
        // one is camera-shaped and names no screen or document, so neither arm sees it.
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
        // With no attested assets `CameraShapes` cannot be built, so the arm does not guess.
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
        // The camera vocabulary is consulted about photographs, so video shapes such as
        // 1920x1080 must not let a headerless 1080x1920 still (a phone screen's shape) pass
        // as camera-produced.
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
        // The still shot beside the clips is untouched.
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
        // Live Photos count as stills, since their pixels come off the stills sensor.
        // Dropping them can take the sample under `minimumSample` and stand the arm down.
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
        // Inside a post with company, the probe's rescue costs only one frame among several.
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

    /// A frame off a real camera with GPS. The garment's name is the whole case, carried
    /// as a label the system classifier does not offer today.
    private static func intimateSignal(_ id: String) -> VisionSignals {
        VisionSignals(
            assetID: id,
            aestheticScore: 0.7157,
            faceRects: [
                NormalizedRect(x: 0.38, y: 0.54, width: 0.0609, height: 0.0457)
            ],
            sceneLabels: [
                SceneLabel("people", confidence: 0.8425),
                SceneLabel("adult", confidence: 0.8306),
                SceneLabel("structure", confidence: 0.7047),
                SceneLabel("clothing", confidence: 0.6338),
                SceneLabel("underwear", confidence: 0.6102),
            ],
            featureVector: [0.4, 0.1],
            textRegionCount: 0,
            textRegionCoverage: 0
        )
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
        // A star means the frame is wanted.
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
        // The rule sits in the solo lane only: among four frames of one telling the same
        // photograph is context and ships.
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
        // Ordinary holiday and sport labels keep their page. All but the last two are real
        // classifier labels.
        #expect(!PostVerdict.labelsSpeakIntimateClothing([
            "clothing", "swimsuit", "wetsuit", "suit", "footwear",
            "shorts", "bikini",
        ]))
    }

    @Test("A label convicts only when it IS the word")
    func aLabelConvictsOnlyWhenItIsTheWord() {
        // Classifier labels that contain one of the words inside another, which a substring
        // test would refuse.
        #expect(!PostVerdict.labelsSpeakIntimateClothing([
            "briefcase", "library", "zebra", "branch", "brass_music",
            "celebration",
        ]))
        #expect(PostVerdict.labelsSpeakIntimateClothing(["people", "Underwear"]))
        #expect(PostVerdict.labelsSpeakIntimateClothing(["BRA"]))
        #expect(!PostVerdict.labelsSpeakIntimateClothing([]))
    }

    @Test("Both arms are ablatable")
    func bothArmsAreAblatable() {
        // Asserts the switch names exist; the ablation itself is an environment variable.
        #expect(!PostVerdict.soloArmSwitchNames.isEmpty)
        #expect(PostVerdict.soloArmSwitchNames.contains("verdict.acquiredSolo"))
        #expect(PostVerdict.soloArmSwitchNames.contains("verdict.utilitySolo"))
    }
}
