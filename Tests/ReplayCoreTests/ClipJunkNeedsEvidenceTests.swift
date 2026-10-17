import Foundation
import Testing
@testable import ReplayCore

/// THE 10CC CONCERT, AND WHAT CONVICTED IT.
///
/// The owner filmed 78 seconds of a band on his own phone. Vision read it
/// `people 0.80 / adult 0.78 / performance 0.54 / concert 0.52`, aesthetic
/// 0.75, no text at all. It carried no coordinate and no camera header, it was
/// the only thing he filmed that night so nothing sat beside it to vouch for
/// it, and it died `junk.savedImage` in every build with `junkRule` EMPTY —
/// no semantic rule had anything to say about it. Nothing accused it. It
/// simply failed to produce papers.
///
/// The doctrine it broke is the roll's oldest: *acquired-from-a-screen is
/// junk; everything else is UNSURE, not keep* — and UNSURE must not be
/// CONVICTED. Every signal below is the real reading for that clip
/// (`382BE267` in `library-bloom.json`) and for the saved tweet that must
/// stay dead beside it (`DA9D0C96`).
@Suite("A clip needs an accuser")
struct ClipJunkNeedsEvidenceTests {

    // MARK: - fixtures

    /// The concert clip's own record: 720x1280, no coordinate, PROBED and
    /// headerless. The probed header is the point — this is not an unknown,
    /// it is a measured absence, and a measured absence is still an absence.
    private static func concertClip() -> AssetRecord {
        var asset = AssetRecord(
            stableID: "10cc",
            creationDate: Date(timeIntervalSince1970: 1_782_252_818),
            pixelWidth: 720,
            pixelHeight: 1280,
            hasCameraMetadata: false
        )
        asset.mediaType = .video
        asset.duration = 78.1
        return asset
    }

    private static func concertSignal(
        frames: [VideoFrameSignal] = [],
        textRegions: Int = 0,
        textCoverage: Double = 0,
        extraLabels: [SceneLabel] = []
    ) -> VisionSignals {
        VisionSignals(
            assetID: "10cc",
            aestheticScore: 0.751,
            isUtility: false,
            faceRects: [],
            sceneLabels: [
                SceneLabel("people", confidence: 0.80),
                SceneLabel("adult", confidence: 0.78),
                SceneLabel("performance", confidence: 0.54),
                SceneLabel("concert", confidence: 0.52)
            ] + extraLabels,
            videoFrames: frames,
            textRegionCount: textRegions,
            textRegionCoverage: textCoverage
        )
    }

    /// Twelve frames of a band playing — the clip's own evidence, which says
    /// nothing about screens.
    private static func bandFrames() -> [VideoFrameSignal] {
        (0..<12).map { index in
            VideoFrameSignal(
                time: Double(index) * 6.5,
                aestheticScore: 0.7,
                isUtility: false,
                faceRects: [],
                sceneLabels: [
                    SceneLabel("performance", confidence: 0.6),
                    SceneLabel("people", confidence: 0.8)
                ]
            )
        }
    }

    /// The saved-tweet shape: a quarter of the clip reads `screenshot`.
    private static func screenFrames() -> [VideoFrameSignal] {
        (0..<12).map { index in
            VideoFrameSignal(
                time: Double(index) * 6.5,
                aestheticScore: 0.6,
                isUtility: index < 2,
                faceRects: [],
                sceneLabels: index < 4
                    ? [
                        SceneLabel("document", confidence: 0.85),
                        SceneLabel("screenshot", confidence: 0.85)
                    ]
                    : [SceneLabel("people", confidence: 0.8)]
            )
        }
    }

    private static func convicted(
        _ asset: AssetRecord,
        _ signal: VisionSignals,
        speaksOnlyUnattestedNames: Bool = false
    ) -> Bool {
        CoreDedupePolicy.isSavedMediaWithoutContext(
            asset,
            signal: signal,
            // The owner's roll: real captures carry coordinates and headers,
            // so both norms are armed. This is the state in which the clip
            // died.
            gpsIsNorm: true,
            nearRealCapture: false,
            sessionCompanions: 0,
            headerIsNorm: true,
            typicalLongSide: 4032,
            speaksOnlyUnattestedNames: speaksOnlyUnattestedNames,
            configuration: .default
        )
    }

    // MARK: - the absence is not a witness

    @Test("A headerless, GPS-less clip nothing accuses is not junk")
    func silenceDoesNotConvictAClip() {
        let clip = Self.concertClip()
        let signal = Self.concertSignal(frames: Self.bandFrames())
        // The absences are all real — this is not a test that the clip looks
        // innocent, it is a test that failing to produce papers is not guilt.
        #expect(clip.hasCameraMetadata == false)
        #expect(clip.coordinate == nil)
        #expect(max(clip.pixelWidth, clip.pixelHeight) < 2000)
        #expect(!CoreDedupePolicy.statesScreenOrSaved(
            clip, signal: signal, configuration: .default
        ))
        #expect(!CoreDedupePolicy.recordsAScreen(signal))
        #expect(
            !Self.convicted(clip, signal)
                || RuleSwitches.isDisabled("wall.clipJunkNeedsEvidence"),
            "the concert clip was convicted with nothing accusing it"
        )
    }

    /// The map to the arm. The clip died with `junkAttribution` EMPTY: no
    /// semantic rule was involved at all, which is what made the defect
    /// invisible in every fate dump.
    @Test("Nothing semantic ever had an opinion about the concert clip")
    func noSemanticRuleEverNamedIt() {
        #expect(
            CoreDedupePolicy.junkAttribution(
                Self.concertSignal(frames: Self.bandFrames())
            ) == nil
        )
    }

    // MARK: - the three witnesses still convict

    @Test("A clip whose own frames read as a screen is still junk")
    func aScreenRecordingIsStillConvicted() {
        let signal = Self.concertSignal(frames: Self.screenFrames())
        #expect(CoreDedupePolicy.recordsAScreen(signal))
        #expect(Self.convicted(Self.concertClip(), signal))
    }

    @Test("A clip carrying writing at the corroboration geometry is still junk")
    func chromeOnTheFrameStillConvicts() {
        let signal = Self.concertSignal(
            frames: Self.bandFrames(), textRegions: 12, textCoverage: 0.4
        )
        #expect(CoreDedupePolicy.statesScreenOrSaved(
            Self.concertClip(), signal: signal, configuration: .default
        ))
        #expect(Self.convicted(Self.concertClip(), signal))
    }

    @Test("A clip the system says was saved or screen-recorded is still junk")
    func statedAcquisitionStillConvicts() {
        var clip = Self.concertClip()
        clip.sourceHints = [.screenRecording]
        #expect(Self.convicted(clip, Self.concertSignal(frames: Self.bandFrames())))
        var imported = Self.concertClip()
        imported.sourceHints = [.imported]
        #expect(
            Self.convicted(imported, Self.concertSignal(frames: Self.bandFrames()))
        )
    }

    @Test("A clip that speaks only names this roll's camera never spoke is still junk")
    func theForeignWitnessStillConvicts() {
        #expect(Self.convicted(
            Self.concertClip(),
            Self.concertSignal(frames: Self.bandFrames()),
            speaksOnlyUnattestedNames: true
        ))
    }

    // MARK: - nothing behind the wall moved

    /// The narrowing is CLIP-ONLY. A photograph with the identical absences
    /// is convicted exactly as it was — the 49 photo kills on the reference
    /// roll are untouched, and this is the test that says so.
    @Test("A photograph with the same absences is convicted exactly as before")
    func photographsAreUntouched() {
        var still = Self.concertClip()
        still.mediaType = .photo
        still.duration = 0
        still.pixelWidth = 1200
        still.pixelHeight = 800
        let signal = VisionSignals(
            assetID: "10cc",
            aestheticScore: 0.751,
            sceneLabels: [SceneLabel("people", confidence: 0.80)]
        )
        #expect(Self.convicted(still, signal))
    }

    /// The rule narrows ONE wall. The metadata prefilter's sub-1100 short-form
    /// class runs before Vision and is not asked this question at all.
    @Test("The sub-1100 saved-video class dies before Vision, as before")
    func theShortFormPrefilterStillKills() {
        var save = Self.concertClip()
        save.pixelWidth = 576
        save.pixelHeight = 1024
        #expect(
            MetadataPrefilter.suspectClass(save, configuration: .default)
                == .savedImage
        )
        // …and the concert clip's own 1280 long side is above it, which is
        // why the Vision wall was the only thing standing between it and the
        // feed.
        #expect(
            MetadataPrefilter.suspectClass(
                Self.concertClip(), configuration: .default
            ) == nil
        )
    }

    // MARK: - the same absence, one stage later

    /// The lone-card bar was the same conviction wearing a probability: the
    /// probe's LAST scalar is the camera header, and on the concert clip it
    /// reads 0.0. `probabilityWithoutTheHeader` asks the model the same
    /// question with that absence taken out of the evidence.
    ///
    /// The probe here is synthetic and its arithmetic is checkable by hand —
    /// every weight is zero except the header's, so the two readings differ by
    /// exactly the header term and nothing else can be confounding them.
    @Test("A conviction a missing header bought does not survive withholding it")
    func theHeaderCanBeWithheld() {
        let scalarCount = JunkProbe.assetScalars(
            asset: Self.concertClip(),
            signal: Self.concertSignal()
        ).count
        var weights = [Double](repeating: 0, count: 2 + scalarCount)
        weights[weights.count - 1] = -4
        let probe = JunkProbe(weights: weights, bias: 0)
        var scalars = [Double](repeating: 0, count: scalarCount)
        scalars[scalarCount - 1] = 0  // a probed, headerless file
        let convicted = probe.probability(embedding: [0, 0], scalars: scalars)
        let withheld = probe.probabilityWithoutTheHeader(
            embedding: [0, 0], scalars: scalars
        )
        #expect(convicted == 0.5)
        // sigmoid(-4 * 0.5) = 0.119: the whole conviction was the absence.
        #expect((withheld ?? 1) < 0.30)
    }

    @Test("A conviction the pixels bought survives withholding the header")
    func thePixelsStillConvict() {
        let scalarCount = JunkProbe.assetScalars(
            asset: Self.concertClip(),
            signal: Self.concertSignal()
        ).count
        var weights = [Double](repeating: 0, count: 2 + scalarCount)
        weights[weights.count - 1] = -4
        // The embedding itself pushes this one over: bias 2 stands in for
        // everything the model saw in the picture.
        let probe = JunkProbe(weights: weights, bias: 2)
        var scalars = [Double](repeating: 0, count: scalarCount)
        scalars[scalarCount - 1] = 0
        let withheld = probe.probabilityWithoutTheHeader(
            embedding: [0, 0], scalars: scalars
        )
        // sigmoid(2 - 2) = 0.5, still over the 0.30 lone-card bar.
        #expect((withheld ?? 0) >= 0.30)
    }

    /// The withheld value and the fallback `assetScalars` uses when nothing
    /// can answer the header question are ONE constant, so they cannot drift.
    @Test("Withholding uses the value the scalar block already calls unknown")
    func theWithheldValueIsTheUnknownValue() {
        var unprobed = Self.concertClip()
        unprobed.hasCameraMetadata = nil
        unprobed.cameraHeaderLikelihood = nil
        let scalars = JunkProbe.assetScalars(
            asset: unprobed, signal: Self.concertSignal()
        )
        #expect(scalars.last == JunkProbe.headerWithheldValue)
    }

    // MARK: - the switch

    /// ABLATION: `REPLAY_DISABLE=wall.clipJunkNeedsEvidence` puts the clip
    /// back on the wall. The switch is an environment flag read once per
    /// process, so the claim is written to hold in both halves of the sweep.
    @Test("The rule ablates")
    func theRuleAblates() {
        #expect(
            Self.convicted(Self.concertClip(), Self.concertSignal(frames: Self.bandFrames()))
                == RuleSwitches.isDisabled("wall.clipJunkNeedsEvidence")
        )
    }
}
