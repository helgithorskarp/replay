import Foundation
import Testing
@testable import ReplayCore

/// A clip needs an accuser.
///
/// A concert clip with no coordinate, a probed and absent camera header and nothing
/// beside it to vouch for it has no semantic rule against it. Acquired-from-a-screen is
/// junk; everything else is unsure, and unsure must not be convicted. The signals are
/// realistic readings for that clip and for a saved tweet that must stay dead.
@Suite("A clip needs an accuser")
struct ClipJunkNeedsEvidenceTests {

    // MARK: - fixtures

    /// 720x1280, no coordinate, probed and headerless: a measured absence, still only an absence.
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

    /// Twelve frames of a band playing, nothing about screens.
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

    /// A saved tweet: a quarter of the clip reads `screenshot`.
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
        _ signal: VisionSignals
    ) -> Bool {
        CoreDedupePolicy.isSavedMediaWithoutContext(
            asset,
            signal: signal,
            // Real captures carry coordinates and headers, so both norms are armed.
            gpsIsNorm: true,
            nearRealCapture: false,
            sessionCompanions: 0,
            headerIsNorm: true,
            typicalLongSide: 4032,
            configuration: .default
        )
    }

    // MARK: - the absence is not a witness

    @Test("A headerless, GPS-less clip nothing accuses is not junk")
    func silenceDoesNotConvictAClip() {
        let clip = Self.concertClip()
        let signal = Self.concertSignal(frames: Self.bandFrames())
        // Failing to produce provenance is not guilt.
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

    /// No semantic rule is involved in this wall: `junkAttribution` stays empty.
    @Test("Nothing semantic ever had an opinion about the concert clip")
    func noSemanticRuleEverNamedIt() {
        #expect(
            CoreDedupePolicy.junkAttribution(
                Self.concertSignal(frames: Self.bandFrames())
            ) == nil
        )
    }

    // MARK: - the witnesses still convict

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

    // MARK: - nothing behind the wall moved

    /// The narrowing is clip-only: a photograph with the same absences is convicted.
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

    /// The metadata prefilter's sub-1100 short-form class runs before Vision and is not
    /// asked this question.
    @Test("The sub-1100 saved-video class dies before Vision, as before")
    func theShortFormPrefilterStillKills() {
        var save = Self.concertClip()
        save.pixelWidth = 576
        save.pixelHeight = 1024
        #expect(
            MetadataPrefilter.suspectClass(save, configuration: .default)
                == .savedImage
        )
        // The concert clip's 1280 long side is above it.
        #expect(
            MetadataPrefilter.suspectClass(
                Self.concertClip(), configuration: .default
            ) == nil
        )
    }

    // MARK: - the same absence, one stage later

    /// The probe's last scalar is the camera header, so the lone-card bar could convict on
    /// its absence. `probabilityWithoutTheHeader` asks with it withheld.
    ///
    /// The probe is synthetic: every weight is zero except the header's, so the two readings
    /// differ by exactly the header term.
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
        // Bias 2 stands in for everything the model saw in the picture.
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
    /// can answer the header question are one constant, so they cannot drift.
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

    /// `REPLAY_DISABLE=wall.clipJunkNeedsEvidence` puts the clip back on the wall. The switch
    /// is read once per process, so the claim holds in both halves.
    @Test("The rule ablates")
    func theRuleAblates() {
        #expect(
            Self.convicted(Self.concertClip(), Self.concertSignal(frames: Self.bandFrames()))
                == RuleSwitches.isDisabled("wall.clipJunkNeedsEvidence")
        )
    }
}
