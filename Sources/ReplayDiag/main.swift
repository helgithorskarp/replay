import Foundation
import ReplayCore

// Refuse to start on a `REPLAY_DISABLE` name that matches no rule: a
// misspelled ablation is a control run labelled as an experiment, and its
// unchanged numbers read as "the rule is free".
//
// Harness only. The app never calls `RuleSwitches.validationFailure()`: a
// phone that will not build a feed over a misspelt diagnostics variable would
// be worse.
if let failure = RuleSwitches.validationFailure() {
    FileHandle.standardError.write(Data((failure + "\n").utf8))
    exit(2)
}
if !RuleSwitches.disabled.isEmpty {
    print("ablating \(RuleSwitches.disabled.sorted().joined(separator: ", "))")
}

// Prints why ranking rejected candidates for a snapshot. Answering "why is
// the feed only N posts" from the eval alone is guesswork; this makes the
// binding constraint obvious.
let path = CommandLine.arguments.dropFirst().first
    ?? "~/Desktop/replay-index-snapshot.json"
let url = URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)
let decoder = JSONDecoder()
// The on-device state encodes dates as milliseconds since the epoch, while
// the inspector's snapshot export uses ISO-8601. Accept either so a container
// pulled straight off a phone can be scored without hand-editing.
decoder.dateDecodingStrategy = .custom { decoder in
    let container = try decoder.singleValueContainer()
    if let millis = try? container.decode(Double.self) {
        return Date(timeIntervalSince1970: millis / 1000)
    }
    let text = try container.decode(String.self)
    if let parsed = ISO8601DateFormatter().date(from: text) { return parsed }
    throw DecodingError.dataCorruptedError(
        in: container,
        debugDescription: "Unrecognized date encoding"
    )
}
let snap = try! decoder.decode(IndexSnapshot.self, from: Data(contentsOf: url))

// A pulled embeddings sidecar beside the snapshot (embeddings-v1.bin, or
// <snapshot-stem>-embeddings.bin) puts diag in the same embedding space the
// device runs in — without it, distances come from the 64-d compact fallback
// and every threshold conclusion is about the wrong geometry.
let sidecarCandidates = [
    url.deletingLastPathComponent().appendingPathComponent("embeddings-v1.bin"),
    url.deletingPathExtension().appendingPathExtension("embeddings.bin"),
]
var fullEmbeddings: [String: [Float]] = [:]
if let sidecarURL = sidecarCandidates.first(where: {
    FileManager.default.fileExists(atPath: $0.path)
}), let data = try? Data(contentsOf: sidecarURL) {
    var offset = 0
    func readUInt16() -> Int? {
        guard offset + 2 <= data.count else { return nil }
        let value = Int(data[offset]) | (Int(data[offset + 1]) << 8)
        offset += 2
        return value
    }
    while offset < data.count {
        guard let idLength = readUInt16(),
              offset + idLength <= data.count,
              let id = String(
                data: data.subdata(in: offset..<(offset + idLength)),
                encoding: .utf8
              ) else { break }
        offset += idLength
        guard let dimension = readUInt16(),
              offset + dimension * 2 <= data.count else { break }
        let vectorData = data.subdata(in: offset..<(offset + dimension * 2))
        offset += dimension * 2
        var vector = [Float](repeating: 0, count: dimension)
        vectorData.withUnsafeBytes { bytes in
            let halves = bytes.bindMemory(to: Float16.self)
            for index in 0..<dimension {
                vector[index] = Float(halves[index])
            }
        }
        fullEmbeddings[id] = vector
    }
    print("sidecar: \(fullEmbeddings.count) full embeddings from \(sidecarURL.lastPathComponent)")
    let sample = Array(fullEmbeddings.values.prefix(5))
    for vector in sample {
        let norm = (vector.reduce(0) { $0 + Double($1) * Double($1) }).squareRoot()
        print("  norm \(String(format: "%.4f", norm)) dim \(vector.count) head \(vector.prefix(4).map { String(format: "%.3f", $0) })")
    }
    if sample.count >= 2 {
        let d = zip(sample[0], sample[1]).reduce(0.0) { $0 + Double($1.0 - $1.1) * Double($1.0 - $1.1) }.squareRoot()
        print("  sample pair distance \(String(format: "%.4f", d))")
    }
} else {
    print("sidecar: none found — running on compact 64-d vectors")
}
let plateSidecar = ShippedInputs.plateSidecar(besides: url)
let plates = plateSidecar.value ?? [:]
print(plateSidecar.banner)

// Loop knobs by environment so a sweep costs a run, not a rebuild:
//   REPLAY_CFG_occasionAssetsPerTelling=5 swift run ... replay-diag ...
var configuration = TuningConfiguration.default
let environment = ProcessInfo.processInfo.environment
func intKnob(_ name: String, _ apply: (Int) -> Void) {
    if let raw = environment["REPLAY_CFG_\(name)"], let value = Int(raw) {
        apply(value)
        print("knob \(name) = \(value)")
    }
}
func doubleKnob(_ name: String, _ apply: (Double) -> Void) {
    if let raw = environment["REPLAY_CFG_\(name)"], let value = Double(raw) {
        apply(value)
        print("knob \(name) = \(value)")
    }
}
// The learned junk probe is read from a file, so a run can say which weights
// filtered it. The default is the weights the app bundles
// (`ReplayApp/Resources/JunkProbe.weights.json`), so a plain run measures what
// ships; `REPLAY_PROBE` overrides it.
let bundledProbePath = "ReplayApp/Resources/JunkProbe.weights.json"
let probePath = environment["REPLAY_PROBE"] ?? bundledProbePath
let probeURL = URL(fileURLWithPath: NSString(string: probePath).expandingTildeInPath)
if let data = try? Data(contentsOf: probeURL),
   let probe = try? JSONDecoder().decode(JunkProbe.self, from: data) {
    configuration.junkProbe = probe
    let origin = environment["REPLAY_PROBE"] == nil ? "bundled" : "REPLAY_PROBE"
    print("probe: \(probe.weights.count)-d  \(probe.provenance)  [\(origin)]")
} else {
    // Loud, because the alternative is a plausible-looking number that is wrong.
    print("""
        probe: FAILED to load \(probeURL.path)
        probe: *** RUNNING WITHOUT THE JUNK PROBE — THIS IS NOT THE SHIPPED \
        PIPELINE. Expect must ~83% and junk ~150. Do not compare this run to \
        any gate. ***
        """)
}
// The interest head rides in like the probe: a model file, not a knob.
let interestHead = ShippedInputs.interestHead(environment: environment)
configuration.worthinessProbe = interestHead.value
print(interestHead.banner)
doubleKnob("worthinessHeroThreshold") { configuration.worthinessHeroThreshold = $0 }
doubleKnob("worthinessFloorThreshold") { configuration.worthinessFloorThreshold = $0 }
doubleKnob("junkProbeJunkThreshold") { configuration.junkProbeJunkThreshold = $0 }
doubleKnob("junkProbeKeepThreshold") { configuration.junkProbeKeepThreshold = $0 }
doubleKnob("junkProbeFacelessKeepThreshold") {
    configuration.junkProbeFacelessKeepThreshold = $0
}
doubleKnob("junkProbeNoCameraJunkThreshold") {
    configuration.junkProbeNoCameraJunkThreshold = $0
}
intKnob("corroborationTextRegionCount") {
    configuration.corroborationTextRegionCount = $0
}
doubleKnob("corroborationTextCoverage") {
    configuration.corroborationTextCoverage = $0
}
doubleKnob("mutedHero") { configuration.rankingWeights.mutedHero = $0 }
doubleKnob("crossPostLookalikeWindow") {
    configuration.crossPostLookalikeWindow = $0
}
doubleKnob("neighbourhoodContextWindow") {
    configuration.neighbourhoodContextWindow = $0
}
doubleKnob("neighbourhoodJunkThreshold") {
    configuration.neighbourhoodJunkThreshold = $0
}
doubleKnob("neighbourhoodKeepThreshold") {
    configuration.neighbourhoodKeepThreshold = $0
}
doubleKnob("selectionQuality") { configuration.selectionWeights.quality = $0 }
doubleKnob("selectionCoverage") { configuration.selectionWeights.coverage = $0 }
doubleKnob("depthRhythm") { configuration.rankingWeights.depthRhythm = $0 }
doubleKnob("oneMomentSpan") { configuration.oneMomentSpan = $0 }
doubleKnob("sameMomentDistance") { configuration.sameMomentDistance = $0 }
doubleKnob("sameMomentWindow") { configuration.sameMomentWindow = $0 }
doubleKnob("sameMomentPageDistance") { configuration.sameMomentPageDistance = $0 }
doubleKnob("selectionDiversity") { configuration.selectionWeights.diversity = $0 }
doubleKnob("selectionCohesion") { configuration.selectionWeights.cohesion = $0 }
intKnob("occasionAssetsPerTelling") { configuration.occasionAssetsPerTelling = $0 }
intKnob("maximumOccasionTellings") { configuration.maximumOccasionTellings = $0 }
intKnob("chapterTargetAssets") { configuration.chapterTargetAssets = $0 }
intKnob("minimumChapterAssets") { configuration.minimumChapterAssets = $0 }
intKnob("heroSuppressionStoryFrames") { configuration.heroSuppressionStoryFrames = $0 }
intKnob("maximumClusterTellings") { configuration.maximumClusterTellings = $0 }
intKnob("maximumClusterArchetypeTellings") { configuration.maximumClusterArchetypeTellings = $0 }
intKnob("minimumSceneGroups") { configuration.minimumSceneGroups = $0 }
doubleKnob("greedyDupeDistanceCap") { configuration.greedyDupeDistanceCap = $0 }
intKnob("heroVariantsPerCluster") { configuration.heroVariantsPerCluster = $0 }
intKnob("maximumHeroTellingsPerCluster") {
    configuration.maximumHeroTellingsPerCluster = $0
}
doubleKnob("poolJunkProbeVetoThreshold") {
    configuration.poolJunkProbeVetoThreshold = $0
}
doubleKnob("lonePostJunkThreshold") {
    configuration.lonePostJunkThreshold = $0
}
doubleKnob("lonePostMinimumFaceArea") {
    configuration.lonePostMinimumFaceArea = $0
}
intKnob("lonePostMinimumLongSide") {
    configuration.lonePostMinimumLongSide = $0
}
doubleKnob("lonePostLongSideLibraryFraction") {
    configuration.lonePostLongSideLibraryFraction = $0
}
doubleKnob("lonePostMinimumPageFill") {
    configuration.lonePostMinimumPageFill = $0
}
intKnob("hardMinimumLongSide") {
    configuration.hardMinimumLongSide = $0
}
doubleKnob("dedupePeopledMinimumFaceArea") {
    configuration.dedupePeopledMinimumFaceArea = $0
}
intKnob("maximumFramesPerSceneGroup") { configuration.maximumFramesPerSceneGroup = $0 }
intKnob("maximumFramesPerPoseSession") { configuration.maximumFramesPerPoseSession = $0 }
intKnob("maximumVideosPerPost") { configuration.maximumVideosPerPost = $0 }
doubleKnob("poseSessionDistance") { configuration.poseSessionDistance = $0 }
intKnob("dedupePeopleKeepCount") { configuration.dedupePeopleKeepCount = $0 }
intKnob("minimumStoryAssets") { configuration.minimumStoryAssets = $0 }
intKnob("montageMaximumFrames") { configuration.montageMaximumFrames = $0 }
intKnob("photoDumpMaximumFrames") { configuration.photoDumpMaximumFrames = $0 }
intKnob("recurringSubjectMinimumFrames") {
    configuration.recurringSubjectMinimumFrames = $0
}
intKnob("occasionDayDisjointTellings") {
    configuration.occasionDayDisjointTellings = $0
}
intKnob("subjectOpenBudget") { configuration.subjectOpenBudget = $0 }
intKnob("subjectCatalogueBudget") { configuration.subjectCatalogueBudget = $0 }
intKnob("foldMaximumAddedFrames") { configuration.foldMaximumAddedFrames = $0 }
intKnob("foldForcedHeadroom") { configuration.foldForcedHeadroom = $0 }
doubleKnob("foldCoverageDistance") { configuration.foldCoverageDistance = $0 }
intKnob("recurringSubjectSpacingPositions") {
    configuration.recurringSubjectSpacingPositions = $0
}
intKnob("recurringSubjectSpacingIsHard") {
    configuration.recurringSubjectSpacingIsHard = $0 != 0
}
intKnob("recurringSubjectStandalonePerMonth") {
    configuration.recurringSubjectStandalonePerMonth = $0
}
intKnob("subjectCollectionEraMonths") {
    configuration.subjectCollectionEraMonths = $0
}
intKnob("subjectOpenerFoldOverflow") {
    configuration.subjectOpenerFoldOverflow = $0 != 0
}
intKnob("subjectOpenerBudgetEnabled") {
    configuration.subjectOpenerBudgetEnabled = $0 != 0
}
doubleKnob("subjectOpenerCaptureDistance") {
    configuration.subjectOpenerCaptureDistance = $0
}
doubleKnob("subjectOpenerEscapeDistance") {
    configuration.subjectOpenerEscapeDistance = $0
}
intKnob("occasionUnionByCaptureDay") {
    configuration.occasionUnionByCaptureDay = $0 != 0
}
intKnob("occasionClaimSpanDays") { configuration.occasionClaimSpanDays = $0 }
intKnob("dayMinimumAssets") { configuration.dayMinimumAssets = $0 }
intKnob("outingMinimumAssets") { configuration.outingMinimumAssets = $0 }
doubleKnob("maximumHeroFraction") { configuration.maximumHeroFraction = $0 }
doubleKnob("minimumPostWorthiness") { configuration.minimumPostWorthiness = $0 }
doubleKnob("chapterMinimumSceneChange") { configuration.chapterMinimumSceneChange = $0 }
doubleKnob("sceneGroupDistance") { configuration.sceneGroupDistance = $0 }
intKnob("minimumShrunkenStoryAssets") { configuration.minimumShrunkenStoryAssets = $0 }
intKnob("leftoverRunLength") { configuration.leftoverRunLength = $0 }
intKnob("sceneGroupFramesEach") { configuration.sceneGroupFramesEach = $0 }
intKnob("maximumFeedPosts") { configuration.maximumFeedPosts = $0 }
intKnob("recurringSubjectStandalonePerMonth") {
    configuration.recurringSubjectStandalonePerMonth = $0
}
intKnob("occasionEvidenceMinimumDayAssets") {
    configuration.occasionEvidenceMinimumDayAssets = $0
}
intKnob("recurringSubjectDiscoveryMinimumDays") {
    configuration.recurringSubjectDiscoveryMinimumDays = $0
}
intKnob("occasionSpacingPositions") {
    configuration.occasionSpacingPositions = $0
}
intKnob("recurringSubjectSpacingPositions") {
    configuration.recurringSubjectSpacingPositions = $0
}
doubleKnob("openerSameLookDistance") { configuration.openerSameLookDistance = $0 }
intKnob("monthBagMaximumSpanDays") { configuration.monthBagMaximumSpanDays = $0 }
doubleKnob("monthBagMinimumCohesion") { configuration.monthBagMinimumCohesion = $0 }
doubleKnob("coherenceAttachHours") { configuration.coherenceAttachHours = $0 }
doubleKnob("coherenceAttachDistance") { configuration.coherenceAttachDistance = $0 }
doubleKnob("coherenceAttachRarity") { configuration.coherenceAttachRarity = $0 }
doubleKnob("coherenceDominantShare") { configuration.coherenceDominantShare = $0 }
intKnob("coherenceMinimumPartFrames") { configuration.coherenceMinimumPartFrames = $0 }
intKnob("coherenceLoneStrangerPolicy") { configuration.coherenceLoneStrangerPolicy = $0 }
doubleKnob("heroMaximumAspect") { configuration.heroMaximumAspect = $0 }
intKnob("visionPromiseChunkSize") { configuration.visionPromiseChunkSize = $0 }
intKnob("maximumAssetUsesPerFeed") { configuration.maximumAssetUsesPerFeed = $0 }
doubleKnob("storyMinimumPoolSpread") { configuration.storyMinimumPoolSpread = $0 }
doubleKnob("heroAestheticPercentile") { configuration.heroAestheticPercentile = $0 }
// Research collections ship downscaled images (YFCC is 500x375, well under the
// real-photo floor), so a generalization run needs this floor lowered or the
// whole library reads as tooSmall.
intKnob("minimumPixelArea") { configuration.minimumPixelArea = $0 }
doubleKnob("experienceVideoBonusBase") { configuration.experienceVideoBonusBase = $0 }
doubleKnob("experienceVideoBonusSpan") { configuration.experienceVideoBonusSpan = $0 }
doubleKnob("experienceVideoDurationKnee") { configuration.experienceVideoDurationKnee = $0 }
doubleKnob("heroSubjectlessMinimumAesthetic") { configuration.heroSubjectlessMinimumAesthetic = $0 }

// The table above stays so that sweep scripts using `REPLAY_CFG_<name>` keep
// working. It mirrors only some knobs; `REPLAY_CFG_JSON` reaches all of them:
// it encodes the whole configuration, merges a sparse object over it and
// decodes the result. It runs last, so the overlay wins over any single-knob
// variable.
//
//     REPLAY_CFG_JSON='{"occasionDayDisjointTellings":2}'
//     REPLAY_CFG_JSON='{"rankingWeights":{"depthRhythm":0.4}}'
//     REPLAY_CFG_JSON=sweep/arm-7.json
//
// An unknown key exits non-zero, because a sweep arm that silently collapses
// onto the control reads as a flat knob.
if let raw = environment["REPLAY_CFG_JSON"] {
    do {
        let text = try TuningOverlay.text(from: raw)
        configuration = try TuningOverlay.apply(text, to: configuration)
        print("overlay: REPLAY_CFG_JSON applied (\(text.count) bytes)")
    } catch {
        FileHandle.standardError.write(
            Data((String(describing: error) + "\n").utf8)
        )
        exit(2)
    }
}

PostGenerationTrace.clusterID = ProcessInfo.processInfo
    .environment["REPLAY_TRACE_GEN"]
// REPLAY_STRIP_SIGNALS=1 simulates a fresh install's first run: metadata only,
// no Vision signals or embeddings, scoring incomplete. That run's promisePlan
// fixes the device's scoring order.
let stripSignals = environment["REPLAY_STRIP_SIGNALS"] == "1"
if stripSignals { print("STRIPPED signals: simulating fresh-install metadata-only run") }
// Every real feed is built mid-pass, with a partial signal set. This sets
// `visionScoringComplete = false` so the gates keyed on it (cluster readiness,
// the uncovered-day lone arm, evidence fractions) take the branch they take on
// the phone.
let visionIncomplete = environment["REPLAY_VISION_INCOMPLETE"] == "1"
if visionIncomplete {
    print("MID-PASS: visionScoringComplete=false — scoring gates run as they do on device")
}

// Two fractions reproduce a phone's partial state from the command line.
// `REPLAY_VISION_INCOMPLETE` only says the pass is unfinished; these make the
// inputs unfinished too.
//
//   REPLAY_SIGNAL_FRACTION=0.18       how much of the library Vision has scored.
//   REPLAY_HEADER_NIL_FRACTION=0.81   how much has no camera-header result,
//                                     because the original is only in iCloud.
//                                     The provenance rules are keyed on it.
//
// Membership is a hash of the stable ID against the fraction, so runs repeat
// and two fractions of one library nest. The scorer works newest first, so the
// signal fraction keeps a newest-first prefix; eviction is not chronological,
// so the header fraction is scattered.
func fractionLever(_ name: String) -> Double? {
    guard let raw = environment[name], let value = Double(raw) else { return nil }
    return min(1, max(0, value))
}
/// Stable in `[0, 1)` for one id, so a fraction is a reproducible membership
/// test rather than a sample. FNV-1a: no dependence on Swift's per-process
/// hash seed, which would make every run a different library.
func stableFraction(_ id: String) -> Double {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in id.utf8 {
        hash ^= UInt64(byte)
        hash = hash &* 0x1000_0000_01b3
    }
    return Double(hash % 1_000_000) / 1_000_000
}
// Calibration is pinned by default, as the app pins it: every
// distribution-calibrated threshold comes from some population, and the app
// hands Core a deterministic stratified sample of 1,000 assets. An unpinned
// harness derives different thresholds from the phone's.
//
// REPLAY_CAL_SAMPLE=<n> overrides the size; 0 turns the pin off.
let calibrationSampleSize = environment["REPLAY_CAL_SAMPLE"].flatMap(Int.init)
    ?? DeviceFeedDefaults.calibrationSampleSize
let calibration: CalibrationPopulation? = {
    guard calibrationSampleSize > 0 else {
        print("calibration NOT pinned (REPLAY_CAL_SAMPLE=0): thresholds come from the live inputs")
        return nil
    }
    let calSeed = UInt64(environment["REPLAY_CAL_SEED"] ?? "")
        ?? DeviceFeedDefaults.calibrationSampleSeed
    let sampled = CalibrationSampler.sample(
        assets: snap.assets, size: calibrationSampleSize, seed: calSeed
    )
    let scored = sampled.filter { snap.signals[$0.stableID] != nil }.count
    print("calibration pinned: \(sampled.count) sampled, \(scored) scored")
    return CalibrationPopulation(assets: sampled, allSignals: snap.signals)
}()
// REPLAY_REF_DATE=<epoch seconds> pins the reference date. Without it two
// runs of the same binary are not comparable: "now" moves between them and
// forgotten-age scoring moves with it.
let referenceDate = ProcessInfo.processInfo.environment["REPLAY_REF_DATE"]
    .flatMap(Double.init)
    .map(Date.init(timeIntervalSince1970:)) ?? Date()
// REPLAY_DEVICE_TZ pins the phone's zone, which frames with no capture zone of
// their own fall back to. The default is a named zone and not `.current`, so a
// run does not depend on where the Mac is.
// The real music manifest, because that is what the phone loads. Music does
// not decide which posts ship, only which track each carries, and a single
// invented track cannot show a sequencing bug. REPLAY_MUSIC_MANIFEST overrides
// the path. The invented track is the fallback, because with no tracks
// PostMaterializer throws and the feed comes out empty.
let fallbackTrack = MusicTrack(
    id: "t", filename: "t.m4a", moodTags: ["chill"], bpm: 90,
    energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
)
let musicTracks: [MusicTrack] = {
    let path = environment["REPLAY_MUSIC_MANIFEST"] ?? "Music/manifest.json"
    let manifestURL = URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)
    guard let data = try? Data(contentsOf: manifestURL),
          let manifest = try? JSONDecoder().decode(MusicManifest.self, from: data),
          !manifest.tracks.isEmpty
    else {
        print("music: could not load \(manifestURL.path) — falling back to 1 synthetic track")
        return [fallbackTrack]
    }
    print("music: \(manifest.tracks.count) tracks from \(path)")
    return manifest.tracks
}()
// The gazetteer the app bundles, like the probe above: the harness is
// the app unless someone deliberately says otherwise. REPLAY_GAZETTEER
// overrides for ablation ("" disables).
let placeNames: PlaceNameResolver? = {
    let bundledGazetteerPath = "ReplayApp/Resources/ReplayGazetteer.bin"
    let path = environment["REPLAY_GAZETTEER"] ?? bundledGazetteerPath
    guard !path.isEmpty else {
        print("gazetteer: DISABLED by REPLAY_GAZETTEER=\"\"")
        return nil
    }
    let url = URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)
    guard let resolver = try? PlaceNameResolver(contentsOf: url) else {
        print("""
            gazetteer: FAILED to load \(url.path)
            gazetteer: *** RUNNING WITHOUT PLACE NAMES — THIS IS NOT THE \
            SHIPPED PIPELINE. Place and venue captions will not name places.
            """)
        return nil
    }
    print("gazetteer: loaded [\(environment["REPLAY_GAZETTEER"] == nil ? "bundled" : "REPLAY_GAZETTEER")]")
    return resolver
}()
// The two levers, in the order the device produces them: headers first, then
// what has been scored.
var leveredAssets = snap.assets
if let fraction = fractionLever("REPLAY_HEADER_NIL_FRACTION") {
    var blanked = 0
    leveredAssets = leveredAssets.map { asset in
        guard stableFraction(asset.stableID + ":header") < fraction else {
            return asset
        }
        var copy = asset
        copy.hasCameraMetadata = nil
        blanked += 1
        return copy
    }
    print(
        "header-nil fraction \(fraction): \(blanked) of \(leveredAssets.count)"
            + " assets have no camera-header verdict"
    )
}
var leveredSignals = stripSignals ? [:] : snap.signals
var leveredEmbeddings = stripSignals ? [:] : fullEmbeddings
if let fraction = fractionLever("REPLAY_SIGNAL_FRACTION"), !stripSignals {
    // Newest first, the order the device scores in: a mid-pass library is a recent
    // prefix, and a scatter would measure old-frame rules wrongly.
    let newestFirst = snap.assets.sorted {
        $0.creationDate == $1.creationDate
            ? $0.stableID > $1.stableID
            : $0.creationDate > $1.creationDate
    }
    let keep = Set(
        newestFirst.prefix(Int((Double(newestFirst.count) * fraction).rounded()))
            .map(\.stableID)
    )
    leveredSignals = leveredSignals.filter { keep.contains($0.key) }
    leveredEmbeddings = leveredEmbeddings.filter { keep.contains($0.key) }
    print(
        "signal fraction \(fraction): \(leveredSignals.count) of"
            + " \(snap.assets.count) assets scored (newest first)"
    )
}
// The first chapter, as a new reader gets it.
//
//   REPLAY_OPENING=800        only the first 800 frames of the opening plan
//                             have been looked at, and the feed is built from
//                             them by the same final passes as a whole library.
//   REPLAY_OPENING_SHOWN=20   the first 20 of those posts have been shown; the
//                             rest of the library then arrives, and the output
//                             is the feed the scan ends with.
//
// The plan is drawn over the frames this snapshot has pixels for.
let openingFrames = environment["REPLAY_OPENING"].flatMap(Int.init)
let wholeRollSignals = leveredSignals
let wholeRollEmbeddings = leveredEmbeddings
if let openingFrames {
    let chapter = Set(OpeningScanPlan.order(
        assets: MetadataPrefilter.run(
            assets: leveredAssets, configuration: configuration
        ).includedAssets.filter { wholeRollSignals[$0.stableID] != nil },
        limit: openingFrames
    ))
    leveredSignals = leveredSignals.filter { chapter.contains($0.key) }
    leveredEmbeddings = leveredEmbeddings.filter { chapter.contains($0.key) }
    let clips = leveredAssets.count {
        chapter.contains($0.stableID) && $0.mediaType == .video
    }
    print("opening: \(chapter.count) frames looked at, \(clips) of them clips")
}
var input = ReplayPipelineInput(
    assets: leveredAssets,
    signals: leveredSignals,
    fullEmbeddings: leveredEmbeddings,
    plates: plates.filter { leveredSignals[$0.key] != nil },
    referenceDate: referenceDate,
    deviceTimeZone: ProcessInfo.processInfo.environment["REPLAY_DEVICE_TZ"]
        .flatMap(TimeZone.init(identifier:)) ?? DeviceFeedDefaults.homeTimeZone,
    musicTracks: musicTracks,
    configuration: configuration,
    // Shared with the App by name, never retyped. See DeviceFeedDefaults.
    seed: DeviceFeedDefaults.feedSeed,
    // A pulled device container is not necessarily a finished pass, so
    // REPLAY_VISION_INCOMPLETE exists to say so.
    visionScoringComplete: !stripSignals && !visionIncomplete,
    calibration: openingFrames == nil ? calibration : nil,
    placeNames: placeNames
)
var out = ReplayPipeline.run(input)
if openingFrames != nil,
   let shown = environment["REPLAY_OPENING_SHOWN"].flatMap(Int.init) {
    var state = out.state
    state.queue = Array(state.queue.prefix(shown))
    var reveal = StreamingRevealState()
    reveal.isOpen = true
    reveal.revealedPostIDs = state.queue.map(\.id)
    reveal.seenDepth = state.queue.count
    state.streamingReveal = reveal
    input.feedState = state
    input.signals = wholeRollSignals
    input.fullEmbeddings = wholeRollEmbeddings
    input.calibration = calibration
    input.retainedQueueIsLocked = true
    out = ReplayPipeline.run(input)
    let held = zip(state.queue, out.state.queue).prefix {
        $0.id == $1.id && $0.orderedAssetIDs == $1.orderedAssetIDs
    }.count
    print("opening: \(held) of \(state.queue.count) shown posts kept their"
        + " photographs and their place through the rest of the scan")
    out.rankingResult.posts = out.state.queue
}
// Per-stage cost, largest first.
for (stage, seconds) in out.stageTimings.sorted(by: { $0.value > $1.value }) {
    let padded = stage.padding(toLength: 24, withPad: " ", startingAt: 0)
    print("stage \(padded) \(String(format: "%8.3f", seconds)) s")
}
// REPLAY_DUMP_PROMISE=<path> writes the plan that decides device scoring
// order: the globally ordered asset IDs plus each cluster request's lens,
// score, and components.
if let promisePath = environment["REPLAY_DUMP_PROMISE"] {
    struct PromiseDump: Encodable {
        var orderedAssetIDs: [String]
        var requests: [VisionPromiseRequest]
        var deferredClusterIDs: [String]
    }
    let dump = PromiseDump(
        orderedAssetIDs: out.promisePlan.orderedAssetIDs,
        requests: out.promisePlan.requests,
        deferredClusterIDs: out.promisePlan.deferredClusterIDs
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    try! encoder.encode(dump).write(to: URL(fileURLWithPath: promisePath))
    print("promise plan dumped: \(out.promisePlan.orderedAssetIDs.count) assets, \(out.promisePlan.requests.count) requests -> \(promisePath)")
}
print("candidates:", out.candidates.count, "posts:", out.rankingResult.posts.count)
// REPLAY_TRACE_ASSET=<prefix> prints every candidate carrying an asset and
// its ranking fate — the "why isn't my favorite video in the feed" question
// answered from data instead of guesswork.
if let clusterPrefix = ProcessInfo.processInfo.environment["REPLAY_TRACE_CLUSTER"] {
    let selectedIDs = Set(out.rankingResult.selectedCandidateIDs)
    for candidate in out.candidates where candidate.clusterID.contains(clusterPrefix) {
        let fate = out.ranking.first { $0.candidateID == candidate.id }
        let mark = selectedIDs.contains(candidate.id) ? "SHIPPED" : "dead"
        print("CTRACE \(mark) \(candidate.id.prefix(60)) frames=\(candidate.orderedAssetIDs.count) rejected=\(fate?.rejectedReasons.sorted() ?? [])")
    }
}
// REPLAY_TRACE_DAY=<yyyy-MM-dd> answers why a day with many usable frames ships
// only one: was a story candidate never built, or built and ranked out? Every
// candidate touching the day is listed with its size and rejection reasons.
if let traceDay = ProcessInfo.processInfo.environment["REPLAY_TRACE_DAY"] {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd"
    formatter.timeZone = TimeZone(identifier: "UTC")
    let dayAssetIDs = Set(
        snap.assets
            .filter { formatter.string(from: $0.creationDate) == traceDay }
            .map(\.stableID)
    )
    let selectedIDs = Set(out.rankingResult.selectedCandidateIDs)
    print("DTRACE \(traceDay): \(dayAssetIDs.count) assets in library")
    // Worthiness decides whether a cluster may tell a story at all or is
    // demoted to hero-only, so it belongs next to the candidate list: a day
    // that ships nothing but single frames is usually a worthiness verdict,
    // not a ranking one.
    let assetByID = Dictionary(uniqueKeysWithValues: snap.assets.map { ($0.stableID, $0) })
    for cluster in out.cohesiveClusters
    where !dayAssetIDs.isDisjoint(with: Set(cluster.assetIDs)) {
        let demoted = Set(cluster.assetCohesion.filter(\.isDemoted).map(\.assetID))
        let members = cluster.assetIDs
            .filter { !demoted.contains($0) }
            .compactMap { assetByID[$0] }
        let worthiness = EventWorthiness.score(members, signals: snap.signals)
        let faces = members.filter { (snap.signals[$0.stableID]?.faceCount ?? 0) > 0 }.count
        let mean = members.compactMap { snap.signals[$0.stableID]?.aestheticScore }
            .reduce(0, +) / Double(max(1, members.count))
        print(
            "DCLUSTER \(cluster.lens) n=\(members.count)/\(cluster.assetIDs.count)"
                + " demoted=\(demoted.count)"
                + " cohesion=\(String(format: "%.2f", cluster.cohesionScore ?? -1))"
                + " worthiness=\(String(format: "%.2f", worthiness))"
                + " faces=\(faces) meanAe=\(String(format: "%.2f", mean))"
                + " \(cluster.id.suffix(46))"
        )
    }
    for candidate in out.candidates
    where !dayAssetIDs.isDisjoint(with: Set(candidate.orderedAssetIDs)) {
        let fate = out.ranking.first { $0.candidateID == candidate.id }
        let mark = selectedIDs.contains(candidate.id) ? "SHIPPED" : "dead   "
        let onDay = candidate.orderedAssetIDs.filter { dayAssetIDs.contains($0) }.count
        print(
            "DTRACE \(mark) frames=\(candidate.orderedAssetIDs.count)"
                + " onDay=\(onDay) \(candidate.archetype)"
                + " \(candidate.clusterID.suffix(46))"
                + " rejected=\(fate?.rejectedReasons.sorted() ?? [])"
        )
    }
}
if let tracePrefix = ProcessInfo.processInfo.environment["REPLAY_TRACE_ASSET"] {
    for candidate in out.candidates
    where candidate.orderedAssetIDs.contains(where: { $0.hasPrefix(tracePrefix) }) {
        let fate = out.ranking.first { $0.candidateID == candidate.id }
        print(
            "TRACE \(tracePrefix): \(candidate.id)"
                + " rejected=\(fate?.rejectedReasons.sorted() ?? [])"
        )
    }
    let selectedIDs = Set(out.rankingResult.selectedCandidateIDs)
    for candidate in out.candidates
    where candidate.orderedAssetIDs.contains(where: { $0.hasPrefix(tracePrefix) })
        && selectedIDs.contains(candidate.id) {
        print("TRACE \(tracePrefix): SELECTED in \(candidate.id)")
    }
}
// Which worthy events never reached a candidate — the recall question the
// ground-truth loop keeps asking.
// Delivery, not claim: whether anything built holds this event's frames. A bag
// does not claim the occasions it was not built from, so claims alone would
// make events look orphaned.
var candidateEventIDs: Set<String> = []
for candidate in out.candidates {
    candidateEventIDs.formUnion(candidate.deliveredEventIDs)
}
let orphanEvents = out.events.filter {
    !candidateEventIDs.contains($0.id) && $0.worthiness >= 0.4
}
print("worthy events with NO candidate: \(orphanEvents.count)")
for event in orphanEvents where ["2026-06-26", "2024-06-09", "2025-07-17", "2024-11-23", "2025-01-20"].contains(event.localDayKey) {
    let heroCluster = out.lensClusters.first {
        $0.lens == .hero && !Set($0.assetIDs).isDisjoint(with: Set(event.assetIDs))
    }
    let details = event.assetIDs.map { id -> String in
        guard let signal = snap.signals[id] else { return "nosignal" }
        return "util=\(signal.isUtility) faces=\(signal.faceCount) ae=\(String(format: "%.2f", signal.aestheticScore))"
    }
    print("  \(event.localDayKey) w=\(String(format: "%.2f", event.worthiness)) hero=\(heroCluster?.id.prefix(20) ?? "none") \(details)")
}
var decisionCounts: [String: Int] = [:]
for decision in out.dedupeResult.decisions {
    let key: String
    switch decision.disposition {
    case .available: key = "available"
    case .pendingVision: key = "pendingVision"
    case .junk(let reason): key = "junk.\(reason.rawValue)"
    case .deduped: key = "deduped"
    case .cohesionDemoted: key = "cohesionDemoted"
    case .excluded(let rule): key = "excluded.\(rule)"
    }
    decisionCounts[key, default: 0] += 1
}
print("dispositions:", decisionCounts.sorted { $0.value > $1.value })
// The third way, counted: frames the learned probe convicted with no
// provenance evidence behind it. They are not condemned; the number is the
// size of the doubt the interest floor then has to arbitrate.
let unsure = Set(out.dedupeResult.unsureAssetIDs)
let unsureShipped = Set(
    out.rankingResult.posts.flatMap(\.orderedAssetIDs)
).intersection(unsure)
print("unsure (probe-high, uncorroborated): \(unsure.count)"
      + "  shipped in the feed: \(unsureShipped.count)")
var attribution: [String: Int] = [:]
for decision in out.dedupeResult.decisions {
    guard case .junk(let reason) = decision.disposition,
          reason == .semanticUtility || reason == .utilityVision,
          let signal = snap.signals[decision.assetID],
          let rule = CoreDedupePolicy.junkAttribution(signal) else { continue }
    attribution[rule, default: 0] += 1
}
print("junk attribution:", attribution.sorted { $0.value > $1.value })
// Every warning, one per line. They are ordered by the stage that wrote them,
// not by importance, so a truncated list reads as "no such warning".
print("warnings: \(out.rankingResult.constraintWarnings.count)")
for warning in out.rankingResult.constraintWarnings {
    print("  · \(warning)")
}
var hist: [String: Int] = [:]
for e in out.ranking { for r in e.rejectedReasons { hist[r, default: 0] += 1 } }
for (k, v) in hist.sorted(by: { $0.value > $1.value }).prefix(12) { print(String(format: "%6d  %@", v, k)) }
print("events:", out.events.count)
if !out.events.isEmpty {
    let sizes = out.events.map(\.assetCount).sorted()
    let multi = sizes.filter { $0 > 1 }.count
    print(
        "  event sizes: median \(sizes[sizes.count / 2]),"
            + " max \(sizes.last ?? 0), multi-asset \(multi)/\(sizes.count)"
    )
    let worthySplit = out.events.filter { $0.worthiness >= 0.30 }.count
    print("  events at/above worthiness 0.30: \(worthySplit)/\(out.events.count)")
}
let discovered = Dictionary(grouping: out.lensClusters, by: \.lens).mapValues(\.count)
print("discovered clusters by lens:", discovered)
let lenses = Dictionary(grouping: out.cohesiveClusters, by: \.lens).mapValues(\.count)
print("cohesive clusters by lens:", lenses)
let demotionStats = out.cohesiveClusters.reduce(into: (kept: 0, demoted: 0)) { acc, cluster in
    for value in cluster.assetCohesion {
        if value.isDemoted { acc.demoted += 1 } else { acc.kept += 1 }
    }
}
print("cohesion members: kept \(demotionStats.kept), demoted \(demotionStats.demoted)")
let cohesionScores = out.cohesiveClusters
    .filter { $0.lens != .hero }
    .compactMap(\.cohesionScore)
    .sorted()
if !cohesionScores.isEmpty {
    print(String(
        format: "story cohesionScore: p10 %.3f p50 %.3f p90 %.3f",
        cohesionScores[cohesionScores.count / 10],
        cohesionScores[cohesionScores.count / 2],
        cohesionScores[cohesionScores.count * 9 / 10]
    ))
}
let availableIDs = Set(out.dedupeResult.availableAssetIDs)
let scoredIDs = Set(snap.signals.keys)
for cluster in out.lensClusters
where cluster.lens == .trip || cluster.lens == .anniversary {
    let scored = cluster.assetIDs.filter {
        availableIDs.contains($0) && scoredIDs.contains($0)
    }.count
    let unscored = cluster.assetIDs.filter { !scoredIDs.contains($0) }.count
    print(
        "  \(cluster.id): members \(cluster.assetIDs.count),"
            + " scored+available \(scored), unscored \(unscored),"
            + " events \(cluster.eventIDs?.count ?? 0)"
    )
}

// A story that spans places the reader travelled between is the most visible
// kind of incoherence, so report it directly.
let byID = Dictionary(uniqueKeysWithValues: snap.assets.map { ($0.stableID, $0) })
// The copy relation's bars, measured on this snapshot exactly as the
// generation context measures them, so the dumped page plan and the plan the
// pipeline built are the same plan.
let diagCopyBars = AssetCopies.measure(
    assets: snap.assets, signals: snap.signals
)
print(String(
    format: "COPY BARS window %.0fs  look %.3f (roll-derived)",
    diagCopyBars.window,
    diagCopyBars.look.isFinite ? diagCopyBars.look : -1
))
var spanning = 0
for post in out.rankingResult.posts {
    let cells = Set(post.orderedAssetIDs.compactMap { id -> String? in
        guard let c = byID[id]?.coordinate else { return nil }
        return "\(Int((c.latitude / 5).rounded())),\(Int((c.longitude / 5).rounded()))"
    })
    if cells.count > 1 {
        spanning += 1
        print("  SPANS \(cells.sorted()): \(post.headline)")
    }
}
print("posts spanning >1 coarse region: \(spanning) / \(out.rankingResult.posts.count)")

// What the feed read off its own pixels. A caption that names a place has to
// be traceable to the reads that support it, so this prints every post whose
// frames carry recognised text and what the gate did with it.
var readPosts = 0
for (position, post) in out.rankingResult.posts.enumerated() {
    let frames = post.orderedAssetIDs.compactMap { byID[$0] }
    guard frames.contains(where: {
        !(snap.signals[$0.stableID]?.recognizedText ?? []).isEmpty
    }) else { continue }
    let reading = RecognizedTextGate.read(
        frames: frames.map { asset in
            RecognizedTextGate.Frame(
                lines: snap.signals[asset.stableID]?.recognizedText ?? [],
                mayBeSpokenAbout: SavedContentProvenance.mayDescribe(asset)
            )
        }
    )
    guard !reading.isEmpty else { continue }
    // Whether the caption actually says it. A merged month telling drops a
    // read place on purpose (`refreshCaptionAfterMerge`: the post is no
    // longer about one occasion), so "read" and "spoken" are different
    // numbers and printing only the first would overstate the win.
    let spoken = reading.placeName.map {
        post.headline.lowercased().contains($0.lowercased())
            || post.subhead.lowercased().contains($0.lowercased())
    } ?? post.headline.lowercased().contains("my name")
    if spoken { readPosts += 1 }
    print("  READ\(spoken ? "" : "(not spoken)") #\(position) \(post.headline)"
          + " | \(post.subhead) <- \(reading.evidence)")
}
print("posts speaking something they read: \(readPosts)"
      + " / \(out.rankingResult.posts.count)")
let candidateMix = Dictionary(
    grouping: out.candidates,
    by: { "\($0.lens.rawValue)/\($0.archetype.rawValue)" }
).mapValues(\.count)
print("candidates by lens/archetype:")
for (key, count) in candidateMix.sorted(by: { $0.key < $1.key }) {
    print(String(format: "  %4d  %@", count, key))
}
let postMix = Dictionary(
    grouping: out.rankingResult.posts,
    by: { "\($0.provenance.lens.rawValue)/\($0.archetype.rawValue)" }
).mapValues(\.count)
print("posts by lens/archetype:", postMix.sorted(by: { $0.key < $1.key }))

// Swipes and fill, so a change that makes the scroll longer or the pages
// emptier is visible.
do {
    let plans = out.rankingResult.posts.map { post in
        post.pagePlan(
            geometry: FrameGeometryBuilder.geometry(
                assetIDs: post.orderedAssetIDs,
                assetsByID: byID,
                // The sidecar's 768-d print, so the packer's "a page never
                // shows one picture twice" reaches this instrument too. An
                // instrument that re-derives a plan without it reports pages
                // the phone does not draw, and is believed anyway.
                vector: { fullEmbeddings[$0].map { $0.map(Double.init) } }
            )
        )
    }
    let pages = plans.flatMap { $0 }
    let frames = out.rankingResult.posts.reduce(0) { $0 + $1.orderedAssetIDs.count }
    let fills = pages.map(\.fill).sorted()
    let median = fills.isEmpty ? 0 : fills[fills.count / 2]
    let bands = fills.filter { $0 <= PageShape.referencePageAspect + 1e-6 }.count
    var shapes: [String: Int] = [:]
    for page in pages { shapes[page.shape.rawValue, default: 0] += 1 }
    print(String(
        format: "SWIPES   %d pages for %d frames in %d slots (%.2f pages/frame)",
        pages.count, frames, out.rankingResult.posts.count,
        frames == 0 ? 0 : Double(pages.count) / Double(frames)
    ))
    print(String(
        format: "FILL     median %.0f%% of the page is photograph; %d of %d pages are <=46%% (bands)",
        median * 100, bands, pages.count
    ))
    print("SHAPES   " + shapes.sorted { $0.key < $1.key }
        .map { "\($0.key) \($0.value)" }.joined(separator: "  "))
}
// Why did every candidate touching one day die? The aggregated warnings hide
// which reason struck whom; this prints the per-candidate verdicts for a
// single day so a coverage miss can be traced without archaeology.
if let traceDay = ProcessInfo.processInfo.environment["REPLAY_TRACE_RANK"] {
    let iso = ISO8601DateFormatter()
    let dayAssets = Set(snap.assets.filter {
        iso.string(from: $0.creationDate).hasPrefix(traceDay)
    }.map(\.stableID))
    let rejectedByID = Dictionary(
        uniqueKeysWithValues: out.rankingResult.explanations.map {
            ($0.candidateID, $0.rejectedReasons)
        }
    )
    // Spec ids are "post:<candidateID>" — comparing candidate ids against raw
    // spec ids silently marked every shipped post as unexplained.
    let shippedIDs = Set(out.rankingResult.selectedCandidateIDs)
    print("\nRANKTRACE \(traceDay)")
    for candidate in out.candidates
    where !dayAssets.isDisjoint(with: candidate.orderedAssetIDs) {
        let spec = out.preparedPosts.first { $0.candidate.id == candidate.id }
        let frames = spec?.spec.orderedAssetIDs.count
            ?? candidate.orderedAssetIDs.count
        let verdict = shippedIDs.contains(candidate.id)
            ? "SHIPPED"
            : (rejectedByID[candidate.id] ?? []).joined(separator: ",")
        print("  \(candidate.lens.rawValue)/\(candidate.archetype.rawValue)"
              + " f\(frames)  \(verdict.isEmpty ? "?" : verdict)"
              + "  \(candidate.clusterID.suffix(28))")
    }
}
print("\nHEADLINES")
for post in out.rankingResult.posts.prefix(14) {
    print("  \(post.archetype.rawValue.padding(toLength: 12, withPad: " ", startingAt: 0)) \(post.headline) — \(post.subhead)")
}

// Optional second argument: write every post with its members' labels/dates
// so the refinement loop can audit content without re-running the pipeline.
if let dumpPath = CommandLine.arguments.dropFirst(2).first {
    var rows: [[String: Any]] = []
    // The drawn plan beside the packer's. `PagePacker.plan` reports the fill of an
    // aspect-fit page, but a composed slot is filled by its crop, so `pages` is the
    // packer's grouping and `drawn` is what the reader swipes, composed through the
    // same `FeedPageComposer` ledger the phone runs, in feed order.
    //
    // Crop hints come from the candidates: an `IndexSnapshot` carries `faceRects`
    // but no `CropHint`.
    var hintsByID: [String: CropHint] = [:]
    for prepared in out.preparedPosts {
        for (id, hint) in prepared.candidate.cropHints { hintsByID[id] = hint }
    }
    // The page aspect this dump is planned for. The phone hands
    // `FeedPagePlanner.plan` its own, and a short screen differs from the default
    // reference page enough to matter.
    //
    //     --page-aspect 0.4603      the reference (default)
    //     --page-aspect 0.46025     440x956
    //     --page-aspect 0.5622      an SE, 375x667
    let pageAspect: Double = {
        guard let flag = CommandLine.arguments.firstIndex(of: "--page-aspect"),
              CommandLine.arguments.count > flag + 1,
              let value = Double(CommandLine.arguments[flag + 1]),
              value > 0 else { return PageShape.referencePageAspect }
        return value
    }()
    if abs(pageAspect - PageShape.referencePageAspect) > 1e-9 {
        print("PAGE ASPECT \(pageAspect) (reference \(PageShape.referencePageAspect))")
    }
    let drawnPlan = FeedPagePlanner.plan(
        posts: out.rankingResult.posts,
        assetsByID: byID,
        templateFrame: { id in
            guard let record = byID[id] else { return nil }
            return TemplateFrame(
                aspect: Double(max(1, record.pixelWidth))
                    / Double(max(1, record.pixelHeight)),
                // The salient boxes live on the SIGNAL, not on the hint, and
                // the phone reads them there too. An instrument that re-derives
                // a page without them reports a page the phone does not draw.
                hint: hintsByID[id].map {
                    TemplateCropHint(
                        $0, salientRects: snap.signals[id]?.salientRects ?? []
                    )
                },
                meanLinearRGB: snap.signals[id]?.meanLinearRGB
            )
        },
        pageAspect: pageAspect,
        vector: { fullEmbeddings[$0].map { $0.map(Double.init) } }
    )
    for (postIndex, post) in out.rankingResult.posts.enumerated() {
        var members: [[String: Any]] = []
        for id in post.orderedAssetIDs {
            let asset = byID[id]
            let signal = snap.signals[id]
            members.append([
                "id": id,
                "date": asset.map {
                    ISO8601DateFormatter().string(from: $0.creationDate)
                } ?? "",
                // The file's shape, so an offline instrument can ask what the page looks like
                // without re-reading the library: a 16:9 clip drawn full bleed is a sliver
                // over a blurred plate of itself.
                "w": asset?.pixelWidth ?? 0,
                "h": asset?.pixelHeight ?? 0,
                "video": asset?.mediaType == .video,
                "faces": signal?.faceCount ?? 0,
                "aesthetic": signal?.aestheticScore ?? -1,
                "labels": signal?.sceneLabels.prefix(4).map {
                    "\($0.label):\(String(format: "%.2f", $0.confidence))"
                } ?? []
            ])
        }
        // The pages the reader swipes, each with its shape and its fill: the
        // share of the page the photographs cover, aspect-fit and uncropped.
        // Dumped rather than re-derived for the same reason `layout` is: the
        // off-device renderer draws what the pipeline decided, and an
        // instrument that re-implements the packer is an instrument that will
        // one day disagree with the phone and be believed.
        let geometry = FrameGeometryBuilder.geometry(
            assetIDs: post.orderedAssetIDs,
            assetsByID: byID,
            // The sidecar's 768-d print, so the packer's "a page never
            // shows one picture twice" reaches this instrument too. An
            // instrument that re-derives a plan without it reports pages
            // the phone does not draw, and is believed anyway.
            vector: { fullEmbeddings[$0].map { $0.map(Double.init) } }
        )
        let plan = post.pagePlan(geometry: geometry)
        rows.append([
            // The post's id, so a sheet can join this row to the caption fact sheet
            // (`REPLAY_CAPTION_FACTS`).
            "id": post.id,
            "archetype": post.archetype.rawValue,
            // The drawn shape, so an offline instrument reads what the phone
            // draws instead of re-deriving it from the archetype and silently
            // disagreeing with the app.
            "layout": post.drawnLayout.rawValue,
            "pages": plan.map { page in
                [
                    "shape": page.shape.rawValue,
                    "ids": page.assetIDs,
                    "first": page.firstFrameIndex,
                    "fill": (page.fill * 1000).rounded() / 1000,
                ] as [String: Any]
            },
            // What the reader actually swipes: the same pages after the template ledger
            // has had them. `fill` here is the drawn share of the page: a composed page's
            // own, a solo clip's window, and the aspect-fit number where nothing
            // composed.
            "drawn": (drawnPlan.indices.contains(postIndex)
                ? drawnPlan[postIndex] : []).map { page in
                // Where the picture begins, in points down the page. It is asked of whichever
                // path draws the page (a composition's rectangles, a lone clip's window, or
                // the packer's cells through `photoPlacements`) and not re-derived, so an
                // audit cannot disagree with the phone.
                let pageHeight = PageMetrics.width / max(1e-9, pageAspect)
                var blockTop = -1.0
                var blockHeight = -1.0
                // Where every photograph on an uncomposed page is drawn, as fractions of the
                // page, dumped from the function that draws. `rects` covers a composed page
                // and `window` a lone clip.
                var boxes: [[Double]] = []
                if let composition = page.composition {
                    blockTop = (composition.rects.map(\.y).min() ?? 0) * pageHeight
                    blockHeight = (composition.rects
                        .map { $0.y + $0.height }.max() ?? 0) * pageHeight - blockTop
                } else if let window = page.soloWindow {
                    blockTop = window.rect.y * pageHeight
                    blockHeight = window.rect.height * pageHeight
                } else {
                    let frames = page.assetIDs.compactMap(geometry)
                    if frames.count == page.assetIDs.count {
                        let placements = page.shape.photoPlacements(
                            frames,
                            pageWidth: PageMetrics.width, pageHeight: pageHeight
                        ).sorted { $0.index < $1.index }
                        let bands = placements.map { placement -> (Double, Double) in
                            let top = placement.cellY
                                + (placement.cellHeight - placement.drawnHeight) / 2
                                + placement.photoOffsetY
                            return (top, top + placement.drawnHeight)
                        }
                        for (placement, band) in zip(placements, bands) {
                            let x = placement.cellX
                                + (placement.cellWidth - placement.drawnWidth) / 2
                            boxes.append([
                                x / PageMetrics.width,
                                band.0 / pageHeight,
                                placement.drawnWidth / PageMetrics.width,
                                placement.drawnHeight / pageHeight,
                            ])
                        }
                        blockTop = bands.map(\.0).min() ?? -1
                        blockHeight = (bands.map(\.1).max() ?? 0) - blockTop
                    }
                }
                var row: [String: Any] = [
                    "shape": page.shape.rawValue,
                    "ids": page.assetIDs,
                    "first": page.firstFrameIndex,
                    "template": page.composition?.templateName ?? "",
                    "top": (blockTop * 100).rounded() / 100,
                    // And how tall the block is, so the anchor rule can be checked as a formula:
                    // top == max(0, min(stageTop, page - block)).
                    "block": (blockHeight * 100).rounded() / 100,
                    "fill": ((page.composition?.fill
                        ?? page.soloWindow?.fill ?? page.fill) * 1000)
                        .rounded() / 1000,
                ]
                // Where each photograph sits and what is kept of it, as the composed page
                // says, so an off-device instrument need not re-implement the solver.
                // Fractions of the page, origin top-left, in the page's frame order.
                if let composition = page.composition {
                    row["rects"] = composition.rects.map {
                        [$0.x, $0.y, $0.width, $0.height]
                    }
                    row["crops"] = composition.crops.map {
                        [$0.x, $0.y, $0.width, $0.height]
                    }
                    // Radii as fractions of the page's width, clockwise from
                    // the top left.
                    row["corners"] = composition.rects.indices.map { index in
                        let corners = composition.corners(at: index)
                        return [
                            corners.topLeading, corners.topTrailing,
                            corners.bottomTrailing, corners.bottomLeading,
                        ]
                    }
                    row["plate"] = composition.plateStyle.rawValue
                    row["silhouette"] = composition.silhouette
                }
                if !boxes.isEmpty { row["boxes"] = boxes }
                // The colour behind the photographs, as the eye sees it after
                // the scrims. `PlateColor.painted(at:)` is how a renderer gets
                // from here to what it fills with.
                row["mountRGB"] = [
                    page.mount.red, page.mount.green, page.mount.blue,
                ]
                if let window = page.soloWindow {
                    row["window"] = [
                        "x": window.rect.x, "y": window.rect.y,
                        "w": window.rect.width, "h": window.rect.height,
                        // The window's origin too: `TemplateCropSolver` slides the crop off centre to
                        // keep a face whole, so its size alone cannot be drawn. Same fields and space
                        // as `crops` above.
                        "cropX": window.crop.x, "cropY": window.crop.y,
                        "cropW": window.crop.width, "cropH": window.crop.height,
                    ]
                }
                return row
            },
            "lens": post.provenance.lens.rawValue,
            // Where the post came from. A month bag, a subject catalogue and a day telling
            // claim different scopes, and `lens` alone cannot tell them apart.
            "clusterID": post.provenance.clusterID,
            "headline": post.headline,
            "subhead": post.subhead,
            // The refusal signal, so an offline instrument can count the posts
            // the writer could find nothing to say about without re-deriving
            // the vocabulary and disagreeing with the engine.
            "captionNamesNothing": post.captionNamesNothing ?? false,
            // The branch list the headline came out of, when it came out of
            // one. Repetition of FORM is the defect that is hardest to count
            // from the text alone — twelve ways of saying "I took this twice"
            // share no words — and this is the writer telling the instrument
            // which sentence it actually spoke.
            "captionFamily": post.captionFamily ?? "",
            "events": post.provenance.eventIDs ?? [],
            "members": members
        ])
    }
    // The discard pile rides along so every render shows what was filtered next to
    // the feed.
    var discardsByReason: [String: [String]] = [:]
    for decision in out.dedupeResult.decisions {
        switch decision.disposition {
        case .junk(let reason):
            discardsByReason["discard.\(reason.rawValue)", default: []]
                .append(decision.assetID)
        case .deduped:
            discardsByReason["discard.deduped", default: []].append(decision.assetID)
        default:
            break
        }
    }
    for (reason, ids) in discardsByReason.sorted(by: { $0.key < $1.key }) {
        let step = max(1, ids.count / 60)
        let sampled = stride(from: 0, to: ids.count, by: step).map { ids[$0] }
        for chunk in stride(from: 0, to: sampled.count, by: 12) {
            let members = sampled[chunk..<min(chunk + 12, sampled.count)].map {
                ["id": $0, "faces": 0, "labels": [String](), "aesthetic": 0,
                 "video": false, "date": ""] as [String: Any]
            }
            rows.append([
                "archetype": reason,
                "lens": "discard",
                "headline": "\(reason) (\(ids.count) total)",
                "subhead": "",
                "events": [],
                "members": members,
            ])
        }
    }
    let data = try! JSONSerialization.data(
        withJSONObject: rows,
        options: [.prettyPrinted]
    )
    try! data.write(to: URL(fileURLWithPath: dumpPath))
    print("dumped \(rows.count) rows (incl. discards) to \(dumpPath)")

    // The fact sheet each post's words were written from. `PostSpec.captionInputs`
    // is what the writer was handed; dumping it makes a claim checkable against
    // the frames the post ships. Off unless asked for, and a separate file, so the
    // shape of `posts.json`, which `postdiff.py`, `coverage.py` and `feedscore.py`
    // parse, does not move.
    if let factsPath = ProcessInfo.processInfo.environment["REPLAY_CAPTION_FACTS"] {
        let iso = ISO8601DateFormatter()
        var factRows: [[String: Any]] = []
        for post in out.rankingResult.posts {
            // `captionInputs` is Optional on `PostSpec` (every persisted field
            // is). A post without one is a post whose sheet was never written
            // down, which is itself worth seeing in the dump.
            guard let inputs = post.captionInputs else {
                factRows.append([
                    "id": post.id, "headline": post.headline,
                    "frames": post.orderedAssetIDs.count, "noCaptionInputs": true
                ])
                continue
            }
            let dates = post.orderedAssetIDs
                .compactMap { byID[$0]?.creationDate }
                .sorted()
            var row: [String: Any] = [:]
            row["id"] = post.id
            row["cluster"] = post.provenance.clusterID
            row["archetype"] = post.archetype.rawValue
            row["headline"] = post.headline
            row["subhead"] = post.subhead
            row["family"] = post.captionFamily ?? ""
            row["frames"] = post.orderedAssetIDs.count
            // What the post actually holds, so a fact can be checked against
            // it without a second pass over the library.
            row["firstFrameDate"] = dates.first.map { iso.string(from: $0) } ?? ""
            row["lastFrameDate"] = dates.last.map { iso.string(from: $0) } ?? ""
            row["leadFrameDate"] = post.orderedAssetIDs.first
                .flatMap { byID[$0]?.creationDate }
                .map { iso.string(from: $0) } ?? ""
            row["inAssetCount"] = inputs.assetCount
            row["inStartDate"] = iso.string(from: inputs.startDate)
            row["inEndDate"] = iso.string(from: inputs.endDate)
            row["inSeason"] = inputs.season.rawValue
            // Without the zone the sheet cannot be checked: weekdays read from UTC
            // timestamps can look wrong when they are not.
            row["inStartZone"] = inputs.startTimeZoneIdentifier ?? ""
            row["inEndZone"] = inputs.endTimeZoneIdentifier ?? ""
            row["inDeviceZone"] = inputs.deviceTimeZoneIdentifier ?? ""
            row["inWeekday"] = inputs.weekday ?? ""
            row["inHoliday"] = inputs.holiday ?? ""
            row["inVenue"] = inputs.venueName ?? ""
            row["inPlace"] = inputs.placeName ?? ""
            row["inPlaceWasRead"] = inputs.placeWasRead
            row["inLabels"] = inputs.labels
            row["inBurst"] = inputs.tightestBurstCount
            row["inPlayedVideoSeconds"] = inputs.playedVideoSeconds
            row["inSubjectDayCount"] = inputs.subjectDayCount ?? -1
            row["inSpanSeconds"] = inputs.spanSeconds
            // Where, relative to everywhere else the reader goes. Dumped like the weekday:
            // a place claim is only auditable against the fact it was written from. `-1`
            // and `""` mean no claim.
            row["inPlaceVisitDays"] = inputs.placeVisitDays ?? -1
            row["inPlaceVisitCount"] = inputs.placeVisitCount ?? -1
            row["inPlaceVisitOrdinal"] = inputs.placeVisitOrdinal ?? -1
            row["inPlaceIsHome"] = inputs.placeIsHome
            row["inKilometresFromHome"] = inputs.kilometresFromHome ?? -1
            row["inPlaceFirstVisit"] = inputs.placeFirstVisit
            row["inPlaceEverReturned"] = inputs.placeEverReturned
            row["inPlaceHomecomingAfterDays"] =
                inputs.placeHomecomingAfterDays ?? -1
            factRows.append(row)
        }
        try! JSONSerialization
            .data(withJSONObject: factRows, options: [.prettyPrinted])
            .write(to: URL(fileURLWithPath: factsPath))
        print("dumped \(factRows.count) caption fact sheets to \(factsPath)")
    }

    // Every shape the ranker was offered for an occasion, shipped or not, with the
    // refusal against each. The shipped feed cannot tell "no sibling existed" from
    // "the sibling was refused".
    let shippedIDs = Set(out.rankingResult.selectedCandidateIDs)
    var refusalsByCandidate: [String: [String]] = [:]
    for explanation in out.rankingResult.explanations {
        refusalsByCandidate[explanation.candidateID] = explanation.rejectedReasons
    }
    let candidateRows: [[String: Any]] = out.preparedPosts.map { item in
        let spec = item.spec
        return [
            "id": item.candidate.id,
            "cluster": item.candidate.clusterID,
            "lens": item.candidate.lens.rawValue,
            "archetype": item.candidate.archetype.rawValue,
            "frames": spec.orderedAssetIDs.count,
            "videos": spec.orderedAssetIDs.filter { spec.videoTrims[$0] != nil }.count,
            "layout": spec.drawnLayout.rawValue,
            "layoutsAvailable": PostLayout.available(
                archetype: spec.archetype,
                frameCount: spec.orderedAssetIDs.count,
                videoCount: spec.orderedAssetIDs
                    .filter { spec.videoTrims[$0] != nil }.count,
                framesTile: spec.tileDimensionsAgree ?? true
            ).map(\.rawValue),
            "tileDimensionsAgree": spec.tileDimensionsAgree ?? true,
            "events": item.candidate.eventIDs ?? [],
            "shipped": shippedIDs.contains(item.candidate.id),
            "refusals": refusalsByCandidate[item.candidate.id] ?? []
        ]
    }
    let candidatePath = dumpPath.replacingOccurrences(
        of: ".json", with: "-candidates.json"
    )
    try! JSONSerialization.data(withJSONObject: candidateRows, options: [])
        .write(to: URL(fileURLWithPath: candidatePath))
    print("dumped \(candidateRows.count) prepared candidates to \(candidatePath)")

    // Events ride in a sibling file: the refinement loop needs to see the
    // atom structure (what coalesced, what stayed split) to judge grouping.
    let iso = ISO8601DateFormatter()
    var candidatesByEvent: [String: Int] = [:]
    for candidate in out.candidates {
        // Delivery again: the events sheet answers "was this moment ever
        // offered", which is a question about frames, not about claims.
        for eventID in candidate.deliveredEventIDs {
            candidatesByEvent[eventID, default: 0] += 1
        }
    }
    let eventRows: [[String: Any]] = out.events.map { event in
        [
            "candidates": candidatesByEvent[event.id] ?? 0,
            "id": event.id,
            "start": iso.string(from: event.startDate),
            "end": iso.string(from: event.endDate),
            "dayKey": event.localDayKey,
            "worthiness": event.worthiness,
            "photoCount": event.photoCount,
            "videoCount": event.videoCount,
            "hasGPS": event.representativeCoordinate != nil,
            "topLabels": event.topLabels.map(\.label),
            "assetIDs": event.assetIDs
        ]
    }
    let eventData = try! JSONSerialization.data(
        withJSONObject: eventRows,
        options: [.prettyPrinted]
    )
    let eventPath = dumpPath.replacingOccurrences(of: ".json", with: "-events.json")
    try! eventData.write(to: URL(fileURLWithPath: eventPath))
    print("dumped \(eventRows.count) events to \(eventPath)")

    // Every asset's fate, unsampled: the leftover audit needs to know
    // exactly which assets reached no post and why, so they can be rendered and
    // looked at. Sampled discard rows above are for eyeballing walls; this is
    // the complete ledger.
    var fateByID: [String: String] = [:]
    for decision in out.dedupeResult.decisions {
        switch decision.disposition {
        case .junk(let reason): fateByID[decision.assetID] = "junk.\(reason.rawValue)"
        case .deduped: fateByID[decision.assetID] = "deduped"
        case .available: fateByID[decision.assetID] = "available"
        default: fateByID[decision.assetID] = "\(decision.disposition)"
        }
    }
    var deliveredCounts: [String: Int] = [:]
    for post in out.rankingResult.posts {
        for id in post.orderedAssetIDs { deliveredCounts[id, default: 0] += 1 }
    }
    // Whether a frame was ever offered to ranking, not just whether it shipped:
    // "ranking refused it" and "generation built no post around it" need opposite
    // fixes. Counted over prepared specs and raw candidates.
    var candidateCounts: [String: Int] = [:]
    for candidate in out.candidates {
        for id in candidate.orderedAssetIDs { candidateCounts[id, default: 0] += 1 }
    }
    var preparedCounts: [String: Int] = [:]
    for item in out.preparedPosts {
        for id in item.spec.orderedAssetIDs { preparedCounts[id, default: 0] += 1 }
    }
    // Clustered but never chosen, versus never clustered at all. The two look
    // the same from the feed and need opposite fixes: one is the lenses not
    // seeing a moment, the other is post generation declining to show it.
    var clusterCounts: [String: Int] = [:]
    for cluster in out.cohesiveClusters {
        for id in cluster.assetIDs { clusterCounts[id, default: 0] += 1 }
    }
    // Did any cluster holding this asset manage to produce a candidate at
    // all? Separates "the cluster was told, but chose other frames" from
    // "the cluster never became a post of any kind" — selection versus gates.
    var clustersWithCandidates: Set<String> = []
    for candidate in out.candidates {
        clustersWithCandidates.insert(candidate.clusterID)
        // Chapters mint sibling IDs off the parent (`…:story-ch2`); credit
        // the parent so its members count as told.
        if let base = candidate.clusterID.range(of: ":story-") {
            clustersWithCandidates.insert(
                String(candidate.clusterID[..<base.lowerBound])
            )
        }
    }
    var clusterTold: [String: Bool] = [:]
    for cluster in out.cohesiveClusters
    where clustersWithCandidates.contains(cluster.id) {
        for id in cluster.assetIDs { clusterTold[id] = true }
    }
    // Union of ranking rejection reasons across every candidate carrying the
    // asset — the per-asset answer to "its candidate existed; why didn't it
    // ship". Assets in a shipped candidate get an empty set.
    var rejectionsByCandidateID: [String: [String]] = [:]
    for explanation in out.rankingResult.explanations {
        rejectionsByCandidateID[explanation.candidateID] = explanation.rejectedReasons
    }
    let shippedCandidateIDs = Set(out.rankingResult.selectedCandidateIDs)
    var reasonsByAsset: [String: Set<String>] = [:]
    for item in out.preparedPosts {
        let reasons = shippedCandidateIDs.contains(item.candidate.id)
            ? []
            : (rejectionsByCandidateID[item.candidate.id] ?? ["unranked"])
        for id in item.spec.orderedAssetIDs {
            if reasons.isEmpty {
                reasonsByAsset[id] = []
            } else if reasonsByAsset[id] == nil {
                reasonsByAsset[id, default: []].formUnion(reasons)
            } else if let existing = reasonsByAsset[id], !existing.isEmpty {
                reasonsByAsset[id, default: []].formUnion(reasons)
            }
        }
    }
    let fateRows: [[String: Any]] = snap.assets.map { asset in
        let signal = snap.signals[asset.stableID]
        return [
            "id": asset.stableID,
            "date": ISO8601DateFormatter().string(from: asset.creationDate),
            "fate": fateByID[asset.stableID] ?? "unknown",
            // The exact rule that condemned the frame, not just the bucket:
            // `.semanticUtility` covers three different walls and a loop that
            // cannot tell them apart cannot tell which one is mistuned.
            "junkRule": snap.signals[asset.stableID]
                .flatMap { CoreDedupePolicy.junkAttribution($0) } ?? "",
            "delivered": deliveredCounts[asset.stableID] ?? 0,
            "inCandidate": candidateCounts[asset.stableID] ?? 0,
            "inPrepared": preparedCounts[asset.stableID] ?? 0,
            "inCluster": clusterCounts[asset.stableID] ?? 0,
            "clusterTold": clusterTold[asset.stableID] ?? false,
            "rankReasons": (reasonsByAsset[asset.stableID] ?? []).sorted(),
            "video": asset.mediaType == .video,
            "duration": asset.duration,
            "screenshot": asset.isScreenshot,
            "favorite": asset.isFavorite,
            "aesthetic": signal?.aestheticScore ?? -1,
            "faces": signal?.faceCount ?? 0,
            "labels": signal?.sceneLabels.prefix(4).map {
                "\($0.label):\(String(format: "%.2f", $0.confidence))"
            } ?? []
        ]
    }
    let fatePath = dumpPath.replacingOccurrences(of: ".json", with: "-fates.json")
    try! JSONSerialization.data(withJSONObject: fateRows, options: [])
        .write(to: URL(fileURLWithPath: fatePath))
    print("dumped \(fateRows.count) asset fates to \(fatePath)")
}
