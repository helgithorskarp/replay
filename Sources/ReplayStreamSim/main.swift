import Foundation
import ReplayCore

// Replays a device indexing pass against a Mac library snapshot and PROVES
// (or refutes) the streaming invariant: everything the reveal policy shows
// is a prefix of the eventual full-pass feed.
//
// The simulation is the app's loop in miniature: fresh-install metadata run
// fixes the scoring order (interleaved plan, calibration sample first);
// signals then arrive in exactly that order; the pipeline reruns on the
// app's cadence (opening cadence, then geometric); every assembly is folded
// into StreamingRevealPolicy — the SAME code the app ships. At the end the
// revealed feed is compared against a from-scratch full pass.
//
//   replay-stream-sim <library.json> [reportPath.json]
//
// Env: REPLAY_SIM_CAL_SAMPLE (default 1000), REPLAY_CFG_* knobs as diag.

let arguments = CommandLine.arguments.dropFirst()
guard let libraryPath = arguments.first else {
    fatalError("usage: replay-stream-sim <library.json> [report.json]")
}
let reportPath = arguments.dropFirst().first

let decoder = JSONDecoder()
decoder.dateDecodingStrategy = .custom { decoder in
    let container = try decoder.singleValueContainer()
    if let millis = try? container.decode(Double.self) {
        return Date(timeIntervalSince1970: millis / 1000)
    }
    let text = try container.decode(String.self)
    if let parsed = ISO8601DateFormatter().date(from: text) { return parsed }
    throw DecodingError.dataCorruptedError(
        in: container, debugDescription: "Unrecognized date encoding"
    )
}
let url = URL(fileURLWithPath: NSString(string: libraryPath).expandingTildeInPath)
let snap = try! decoder.decode(IndexSnapshot.self, from: Data(contentsOf: url))

// Sidecar embeddings — the decoder that used to be copied here, in diag, and
// in the harness now lives once in `ShippedInputs`. Same two filenames, so a
// library that diag can put in the 768-d space the sim can too; the third copy
// only looked beside the snapshot for `embeddings-v1.bin`, which silently left
// every `<stem>.embeddings.bin` library in the 64-d compact fallback.
let simSidecar = ShippedInputs.embeddingSidecar(besides: url)
let fullEmbeddings = simSidecar.value ?? [:]
print(simSidecar.banner)

// The device profile, not stock defaults — the app runs
// TunedProfile.configuration(), so the sim must too or its caps and
// budgets measure an app that does not exist (the stock cap is 240; the
// shipped cap is 400, and cap pressure is exactly what the reader
// experiments are about).
var configuration = TunedProfile.configuration()
let environment = ProcessInfo.processInfo.environment
// Same rule as `replay-diag`, and now the same CODE: the default is the model
// the app bundles and `REPLAY_PROBE` is an override. A simulator of the phone
// that silently runs without the phone's junk probe is measuring a reader
// nobody has. The path used to be retyped here; `ShippedInputs` owns it.
let simProbe = ShippedInputs.junkProbe(environment: environment)
configuration.junkProbe = simProbe.value
print(simProbe.banner)
let simInterest = ShippedInputs.interestHead(environment: environment)
configuration.worthinessProbe = simInterest.value
print(simInterest.banner)
func intKnob(_ name: String, _ apply: (Int) -> Void) {
    if let raw = environment["REPLAY_CFG_\(name)"], let value = Int(raw) {
        apply(value); print("knob \(name) = \(value)")
    }
}
func doubleKnob(_ name: String, _ apply: (Double) -> Void) {
    if let raw = environment["REPLAY_CFG_\(name)"], let value = Double(raw) {
        apply(value); print("knob \(name) = \(value)")
    }
}
// The knobs that matter for the invariant experiment; generation knobs ride
// in via the same REPLAY_CFG_ convention when the tuned profile is exported.
intKnob("streamingRevealStabilityRuns") { configuration.streamingRevealStabilityRuns = $0 }
doubleKnob("streamingRevealMinimumScoredFraction") {
    configuration.streamingRevealMinimumScoredFraction = $0
}
// The two halves of the constant-time reveal. Both are shipping defaults on
// this branch; these exist so a run can turn them OFF (0) and reproduce the
// whole-roll gate the app used to have, which is the only honest A/B.
intKnob("streamingRevealWindowAssets") { configuration.streamingRevealWindowAssets = $0 }
doubleKnob("streamingPublishedPostsPerScoredAsset") {
    configuration.streamingPublishedPostsPerScoredAsset = $0
}
intKnob("streamingRevealMinimumPosts") { configuration.streamingRevealMinimumPosts = $0 }
// Sweepable so the density is measured, not asserted. `0` restores the
// scored/library ratio cap that starved his full roll at the tail.
doubleKnob("streamingEvidenceAssetsPerPost") {
    configuration.streamingEvidenceAssetsPerPost = $0
}
// Sweepable so the reader floor is measured rather than asserted. `0` restores
// the shipped-before-this-run behaviour: publication as a function of scored
// assets alone, which is the wall he hit at 35 posts.
intKnob("streamingRevealReaderMargin") { configuration.streamingRevealReaderMargin = $0 }
intKnob("maximumAssetUsesPerFeed") { configuration.maximumAssetUsesPerFeed = $0 }
intKnob("assetCooldownPositions") { configuration.assetCooldownPositions = $0 }
intKnob("maximumClusterTellings") { configuration.maximumClusterTellings = $0 }
intKnob("maximumClusterArchetypeTellings") {
    configuration.maximumClusterArchetypeTellings = $0
}
intKnob("maximumOccasionTellings") { configuration.maximumOccasionTellings = $0 }
intKnob("streamingRevealLookahead") { configuration.streamingRevealLookahead = $0 }
intKnob("recurringSubjectStandalonePerMonth") {
    configuration.recurringSubjectStandalonePerMonth = $0
}
intKnob("maximumFeedPosts") { configuration.maximumFeedPosts = $0 }
doubleKnob("greedyDupeDistanceCap") { configuration.greedyDupeDistanceCap = $0 }
intKnob("maximumHeroTellingsPerCluster") { configuration.maximumHeroTellingsPerCluster = $0 }
doubleKnob("junkProbeJunkThreshold") { configuration.junkProbeJunkThreshold = $0 }
intKnob("minimumStoryAssets") { configuration.minimumStoryAssets = $0 }
// THE LOCK-QUALITY DIAL. The diagnosis's oracle E says freezing the RIGHT
// posts is worth +5 must / +33 overall at 15k, and oracle E needs the future.
// The only thing available at open time that separates a post a later index
// will agree with from one it will not is how complete the evidence under it
// is, and this pair is that: a cluster with unscored members may only publish
// once this share of it carries real signals.
doubleKnob("streamingClusterReadyFraction") {
    configuration.streamingClusterReadyFraction = $0
}
intKnob("streamingClusterReadyMaximumAssets") {
    configuration.streamingClusterReadyMaximumAssets = $0
}
// The generation cap is the lever the told/untold sort feeds, so a run has
// to be able to lift it and see how much of the loss it is really worth.
intKnob("postGenerationMaximumClusters") {
    configuration.postGenerationMaximumClusters = $0
}

// BIMODAL ARRIVAL — the local-first pass, simulated.
//
// The sim has always modelled ONE continuous arrival order. The local-first
// indexing pass is not that: about a third of the roll has no pixels on the
// phone, so its signals do not arrive during the first pass at all — they
// arrive hours or days later, from a Wi-Fi + charger pass. The whole design
// rests on a claim about what happens at that seam, and until this existed
// the claim was argued rather than measured
// (`recon/local-first-price.md` §6).
//
//   REPLAY_SIM_DEFERRED=<file>   one asset id per line: the assets whose
//                                signals arrive only in the second phase.
//
// Phase 1 walks the whole plan with those assets attempted and unreadable —
// which is exactly what the app records: present in `scoredAssetIDs`, absent
// from `signals`. It ends with `visionScoringComplete`, because the pass IS
// complete. Then the reader reads whatever the reader model says, and phase
// 2 delivers the deferred signals in five instalments.
let deferredIDs: Set<String> = {
    guard let path = environment["REPLAY_SIM_DEFERRED"] else { return [] }
    let expanded = NSString(string: path).expandingTildeInPath
    guard let text = try? String(contentsOfFile: expanded, encoding: .utf8) else {
        print("deferred: FAILED to read \(expanded) — running single-phase")
        return []
    }
    return Set(
        text.split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    )
}()

// REPLAY_REF_DATE=<epoch seconds> pins the reference date, exactly as
// `replay-diag` has always done. An unpinned run is not COMPARABLE with one
// taken hours later: recency, anniversary and forgotten-age all move with
// "now". This cost the previous attempt a wrong table row.
let referenceDate = ShippedInputs.referenceDate(
    default: Date(), environment: environment
)
// THE SEED AND THE ZONE, BY NAME, LIKE EVERY OTHER CALLER.
//
// This line used to RETYPE `0x52_45_50_4C_41_59` — the value `AppModel`
// retired when `DeviceFeedDefaults` was written, three months after the
// divergence it documents cost this project every number it had quoted. A
// simulator of the phone that ranks with a seed the phone does not use is
// simulating a different draw of the pipeline: on the gate library the two
// seeds differ by must 337 vs 334 and 158 posts vs 156, which is exactly the
// size of difference a reveal experiment is trying to detect.
//
// The zone was `.current` — the zone of whatever Mac the sim happens to run
// on, and the zone every frame with no capture metadata of its own falls back
// to. Running the identical library from California re-dates those frames a
// day backwards. `REPLAY_DEVICE_TZ` overrides, exactly as in `replay-diag`.
let seed = DeviceFeedDefaults.feedSeed
let deviceTimeZone = ShippedInputs.deviceTimeZone(environment: environment)

let resolvedConfiguration = configuration
func input(
    signals: [String: VisionSignals],
    embeddings: [String: [Float]],
    complete: Bool,
    calibration: CalibrationPopulation?,
    retained: [PostSpec] = [],
    history: [String: [TellingRecord]] = [:]
) -> ReplayPipelineInput {
    var feedState = FeedState()
    feedState.queue = retained
    // The app carries `tellingHistory` across every rerun of a pass (it lives
    // on `persisted.feedState`, and `StreamingRankingPolicy.rankingBase`
    // filters only the queue). A sim that rebuilt the state from scratch each
    // rerun therefore modelled an app that does not exist, and was blind to
    // every defect that needs a SECOND pass over a non-empty history to
    // appear — which is most of what a streamed feed does.
    // REPLAY_SIM_NOHISTORY suppresses the carried telling history on EVERY
    // rerun, not just the last one. The decomposition oracles can only say
    // what the history costs at the final assembly; this says whether it
    // shaped the lock on the way there, which is the other half of the claim.
    feedState.tellingHistory =
        ProcessInfo.processInfo.environment["REPLAY_SIM_NOHISTORY"] == nil
        ? history : [:]
    for (position, post) in retained.enumerated() {
        for assetID in post.orderedAssetIDs {
            feedState.lastShownPositions[assetID] = position
        }
    }
    // THE SIM WAS MODELLING THE BUG IT WAS BUILT TO CATCH. `rulesEpoch` is
    // minted by every run and persisted by the app (`carryingPipelineResult`),
    // so a device pass carries one rules generation from rerun to rerun. This
    // state was rebuilt from scratch each time and left the field nil, which
    // the pipeline reads as "minted under older rules" — so every rerun of
    // every simulation retired its own retained queue before it did anything
    // else, and the lock experiments were measuring a lock that held nothing.
    // The sim runs one build's rules from end to end, so the honest carry is
    // the current generation on every rerun; a bump mid-simulation is not a
    // thing that can happen.
    feedState.rulesEpoch = PipelineRules.epoch
    // The retained array here IS the reveal's locked prefix (see where
    // `revealedSpecs` is rebuilt from `revealState.revealedPostIDs` after
    // each assembly), and the app hands Core the same reveal on
    // `persisted.feedState`. Saying so is what lets the pipeline scope the
    // repair waiver to what the reader has seen (rank.lockIsTheSeenPrefix)
    // instead of guessing from a queue with no provenance — and it keeps the
    // decomposition oracles meaning what they say, since each one locks the
    // prefix it was handed.
    // Only the locked ids are filled in: the pass's real reveal bookkeeping
    // lives in the loop's own `revealState`, and nothing in Core reads the
    // rest off the input state. Inventing a `seenDepth` here would be
    // writing down a reader who does not exist.
    if !retained.isEmpty {
        var reveal = StreamingRevealState()
        reveal.isOpen = true
        reveal.revealedPostIDs = retained.map(\.id)
        feedState.streamingReveal = reveal
    }
    return ReplayPipelineInput(
        assets: snap.assets,
        signals: signals,
        fullEmbeddings: embeddings,
        referenceDate: referenceDate,
        deviceTimeZone: deviceTimeZone,
        musicTracks: [MusicTrack(
            id: "t", filename: "t.m4a", moodTags: ["chill"], bpm: 90,
            energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
        )],
        feedState: feedState,
        configuration: resolvedConfiguration,
        seed: seed,
        visionScoringComplete: complete,
        calibration: calibration,
        retainedQueueIsLocked: !retained.isEmpty,
        placeNames: simPlaceNames
    )
}

// The gazetteer the app bundles, same default-and-override contract as the
// probe and now the same code: the sim is the phone unless a run deliberately
// says otherwise.
let simGazetteer = ShippedInputs.placeNames(environment: environment)
let simPlaceNames = simGazetteer.value
print(simGazetteer.banner)

// 1. Fresh install: metadata-only run fixes the scoring order.
//
// Both numbers by name. The size and the seed of the pinned sample are the
// App's (`AppModel.currentCalibration()`), and a simulator that invents its
// own is waiting for a different set of assets than the phone waits for —
// which is the one thing this binary exists to measure. `REPLAY_SIM_CAL_SAMPLE`
// stays as the sweep lever.
let sampleSize = Int(environment["REPLAY_SIM_CAL_SAMPLE"] ?? "")
    ?? DeviceFeedDefaults.calibrationSampleSize
let sample = CalibrationSampler.sample(
    assets: snap.assets,
    size: sampleSize,
    seed: DeviceFeedDefaults.calibrationSampleSeed
)
let sampleIDs = Set(sample.map(\.stableID))
let bootstrap = ReplayPipeline.run(input(
    signals: [:], embeddings: [:], complete: false, calibration: nil
))
// The app frontloads the sample through plan(frontloadAssetIDs:); the
// bootstrap plan here is recomputed the same way.
let plan = VisionPromisePrioritizer.plan(
    clusters: bootstrap.lensClusters,
    assets: snap.assets,
    referenceDate: referenceDate,
    configuration: configuration,
    frontloadAssetIDs: sample.map(\.stableID)
)
let order = plan.orderedAssetIDs
print("plan: \(order.count) assets, sample \(sample.count) frontloaded")

// THE REVEAL'S QUALITY TERM — built once per pass, from the plan the pass
// already owns, exactly where and how `AppModel` builds it (AppModel:1988,
// before the first `apply`).
//
// The sim omitted it, and an omitted census is not a neutral simplification:
// `momentQualityCleared` stands down entirely when it is handed `nil`, so
// every gate this binary has ever opened was the gate MINUS the term that
// asks whether the moments the pass has touched are whole. On the owner's 15k
// roll that share is 3.8% at the window's own opening — a feed of half-scored
// occasions — which is the difference between the reveal the sim proved and
// the reveal the reader gets. `scoredAssetIDs` is the other half of the same
// omission: the census answers its question over that set, and passing the
// COUNT alone (which is all `advance` used to get) cannot name which moments
// are whole.
let momentCensus = RevealMomentCensus.from(
    plan: plan,
    clusters: bootstrap.lensClusters,
    assets: snap.assets,
    momentGap: bootstrap.promiseMomentGap,
    alreadyScoredAssetIDs: []
)
print("census: \(momentCensus.moments.count) planned moments "
      + "(bar \(StreamingRevealPolicy.momentQualityBar(configuration: configuration)))")

// 2. Walk the order on the app's rerun cadence.
struct Checkpoint: Codable {
    var scored: Int
    var scoredFraction: Double
    var queueDepth: Int
    var stableRevealed: Int
    var calibrationComplete: Bool
    /// The assembly's first positions — the churn diagnosis lives here.
    var openingIDs: [String]
    /// How deep this assembly agrees with the previous one.
    var agreementWithPrevious: Int
    /// Occasions banked as told so far, against the occasions this assembly
    /// actually delivers. The gap between them is content already spent.
    var toldOccasions: Int
    var deliveredOccasions: Int
}
/// How the simulated reader consumes the feed. The lock follows them, so
/// this is an experimental variable, not scenery.
enum ReaderModel {
    case none
    case fast
    case postsPerRerun(Int)
    /// Posts read per ASSET SCORED — a reader with a human speed limit.
    ///
    /// The other three models cannot evaluate a publication rule that depends
    /// on the reader, and `fast` cannot even in principle: it reads whatever
    /// was published, so pairing it with a floor of `seenDepth + margin` is a
    /// runaway by construction — every post it is handed becomes the reason to
    /// hand it more. `postsPerRerun` has the opposite flaw, noted in recon 02:
    /// six posts per rerun is six posts per several HUNDRED scored assets, a
    /// reader so slow the wall is unreachable. Between them they are why a cap
    /// measured as safe put a wall in front of a man scrolling slowly.
    ///
    /// This model reads at a rate the pass can be compared against. The
    /// owner's own session is the calibration: he reached 34 posts by the time
    /// 1,768 assets had been scored, so his rate is **0.019** — which is the
    /// shipped cap `streamingPublishedPostsPerScoredAsset = 0.02` almost
    /// exactly. That is the whole defect in one number: he reads at the speed
    /// the feed is allowed to grow, so he is permanently AT the bottom.
    case postsPerScoredAsset(Double)
}
let readerModel: ReaderModel = {
    switch ProcessInfo.processInfo.environment["REPLAY_SIM_READER"] ?? "fast" {
    case "none": return .none
    case "fast": return .fast
    case let value where value.hasPrefix("pps"):
        return .postsPerScoredAsset(Double(value.dropFirst(3)) ?? 0.02)
    case let value: return .postsPerRerun(Int(value) ?? 6)
    }
}()
print("reader: \(readerModel)")
/// Reproduces the behaviour that shipped before `recordActivated` existed:
/// the pager's automatic activation counted as a read, so launching the app
/// locked `queue[0]`. Kept as a switch so the fix is measured rather than
/// asserted — it is an instrument setting, not a product knob, and nothing in
/// the app reads it.
let launchLocksOpener = environment["REPLAY_SIM_LAUNCH_LOCKS_OPENER"] != nil
if launchLocksOpener {
    print("launch-locks-opener: ON (pre-fix behaviour)")
}
/// Per-rerun retention forensics: what the pipeline did to the retained
/// (locked) queue it was handed. Off by default; it is a diagnosis tool.
let traceRetention = environment["REPLAY_SIM_TRACE"] != nil
var wasOpenReported = false
var scoredIDs: Set<String> = []
var revealState = StreamingRevealState()
var checkpoints: [Checkpoint] = []
var revealedAtFirstOpen: [String] = []
/// Assets scored at the moment the feed opened — the number the owner feels
/// as the wait, and the one that is supposed to stop growing with the roll.
var firstOpenScored = 0
var firstOpenPublished = 0
/// THE WAIT, MEASURED RATHER THAN MODELLED.
///
/// Time to first post is two terms: the Vision scorings (assets × per-asset
/// cost, which no Mac run can measure) and the CPU of the pipeline reruns
/// along the way, which this loop runs for real. Every number this project has
/// published for the second term came from a model — `1.77 ms/asset × 2.5`.
/// These are the actual stage timings of the actual pre-reveal assemblies.
///
/// `preRevealRankingSeconds` is tracked separately because it prices the thing
/// `build-parity-ranking` deleted: `AppModel.apply()` ran a SECOND
/// `FeedRanker.rank` over the same prepared posts on every one of these
/// reruns. Its cost is the ranking stage, so the pre-parity phone paid
/// `stages + ranking` per rerun and today's phone pays `stages`.
var rerunsSoFar = 0
var firstOpenRerunIndex = 0
var preRevealStageSeconds = 0.0
var preRevealRankingSeconds = 0.0
var openingAssembly: [PostSpec] = []
/// The last pipeline output, kept whole: the cause histogram is read off its
/// candidates, its ranking explanations and its generation cluster list.
var finalOutput: ReplayPipelineOutput?
/// (scored, assembled, published, locked, read) per rerun — question 4.
var readerTrace: [[Int]] = []
var previousQueueIDs: [String]?
var nextRerunAt = 288
var scheduled: [Int] = []
// Mirrors the app: once the reveal gate is eligible, reruns tighten to
// every 48 assets so the two confirmation assemblies land promptly.
//
// AND THE TARGET COMES FROM CORE, CENSUS INCLUDED. This used to be a hand-made
// `max(sample.count, revealTargetAssets(...))` — the same arithmetic Core
// already owns in `revealEligibilityTarget`, minus the completeness term. A
// second copy of a moving stage with no mechanism to notice the stage move is
// the exact defect `revealEligibilityTarget` was written to retire on the App
// side; the sim was still carrying it, so its confirmation cadence tightened
// at a number the gate no longer opens at, and every "reveal target" line this
// binary has printed named an asset count the phone does not use.
let eligibilityThreshold = StreamingRevealPolicy.revealEligibilityTarget(
    plannedAssetCount: order.count,
    calibrationPlannedCount: sample.count,
    configuration: configuration,
    momentCensus: momentCensus
)
print("reveal target: \(eligibilityThreshold) assets of \(order.count)")
var cursor = 0
while cursor < order.count {
    cursor += 1
    let awaitingReveal = cursor > 240 && cursor >= eligibilityThreshold
        && cursor <= eligibilityThreshold + 192
    let shouldRerun =
        (cursor <= 24 && cursor.isMultiple(of: 4))
        || (cursor > 24 && cursor <= 240 && cursor.isMultiple(of: 24))
        || (cursor > 240 && cursor >= nextRerunAt)
        || (awaitingReveal && cursor.isMultiple(of: 48))
    if shouldRerun {
        if cursor >= nextRerunAt {
            nextRerunAt = max(cursor + 48, Int(Double(cursor) * 1.3))
        }
        scheduled.append(cursor)
    }
}
scheduled.append(order.count)

/// One rerun point. `deferred` is how many of the deferred assets have
/// arrived by then; it is 0 for the whole of phase 1.
struct Stop {
    var scored: Int
    var deferred: Int
    var visionComplete: Bool
    var libraryComplete: Bool
}
let deferredOrder = order.filter { deferredIDs.contains($0) }
var stops: [Stop] = scheduled.map {
    Stop(
        scored: $0,
        deferred: 0,
        visionComplete: $0 == order.count,
        libraryComplete: deferredIDs.isEmpty
    )
}
let deferredInstalments = 5
if !deferredOrder.isEmpty {
    for step in 1...deferredInstalments {
        stops.append(Stop(
            scored: order.count,
            deferred: deferredOrder.count * step / deferredInstalments,
            visionComplete: true,
            libraryComplete: step == deferredInstalments
        ))
    }
    print("deferred: \(deferredOrder.count) of \(order.count) assets arrive in phase 2")
}
/// The last rerun before the deferred signals start landing — the feed the
/// user actually reads in their first session.
let firstSessionStopIndex = scheduled.count - 1

var revealedSpecs: [PostSpec] = []
var lastAssembly: [PostSpec] = []
/// The last assembly as CORE built it, before the reveal pin. The invariant
/// is judged here.
var lastRawAssemblyIDs: [String] = []
var retainedForFinalAssembly: [PostSpec] = []
/// The banked tellings, carried rerun to rerun exactly as the app carries
/// them. This is what makes a cluster look "already told" to the next
/// assembly's generation budget.
var carriedHistory: [String: [TellingRecord]] = [:]
var historyForFinalAssembly: [String: [TellingRecord]] = [:]
/// The final assembly's state, kept so the run can ask the shipping rule —
/// RefreshEngine.deliveredHistory — which occasions the pass actually treats
/// as spent. The raw history is append-only bookkeeping and is not that set.
var lastStreamedState = FeedState()
/// The feed as it stood at the end of the first (local-only) session, kept
/// so the heal can be measured against it rather than asserted.
var firstSessionAssembly: [PostSpec] = []
var firstSessionLocked: [String] = []
for (stopIndex, stop) in stops.enumerated() {
    for index in scoredIDs.count..<stop.scored {
        scoredIDs.insert(order[index])
    }
    // An attempted-but-unreadable asset is in `scoredAssetIDs` and NOT in
    // `signals` — the app's own state for an iCloud-evicted original.
    let readableIDs = deferredOrder.isEmpty
        ? scoredIDs
        : scoredIDs.subtracting(deferredIDs)
            .union(deferredOrder.prefix(stop.deferred))
    let partialSignals = snap.signals.filter { readableIDs.contains($0.key) }
    let partialEmbeddings = fullEmbeddings.filter { readableIDs.contains($0.key) }
    let calibrationComplete = sampleIDs.subtracting(scoredIDs)
        .allSatisfy { snap.signals[$0] == nil }
    let calibration = calibrationComplete
        ? CalibrationPopulation(assets: sample, allSignals: partialSignals)
        : nil
    let complete = stop.visionComplete
    if stopIndex == stops.count - 1 {
        retainedForFinalAssembly = revealedSpecs
        historyForFinalAssembly = carriedHistory
    }
    let retainedInputIDs = revealedSpecs.map(\.id)
    let output = ReplayPipeline.run(input(
        signals: partialSignals,
        embeddings: partialEmbeddings,
        complete: complete,
        calibration: calibration,
        retained: revealedSpecs,
        history: carriedHistory
    ))
    var streamedState = output.state
    rerunsSoFar += 1
    if !wasOpenReported {
        preRevealStageSeconds += output.stageTimings.values.reduce(0, +)
        preRevealRankingSeconds += output.stageTimings["ranking"] ?? 0
    }
    if traceRetention {
        var positions: [String: Int] = [:]
        for (position, id) in streamedState.queue.map(\.id).enumerated()
        where positions[id] == nil {
            positions[id] = position
        }
        var dropped: [String] = []
        var moved: [(String, Int, Int)] = []
        for (index, id) in retainedInputIDs.enumerated() {
            guard let position = positions[id] else { dropped.append(id); continue }
            if position != index { moved.append((id, index, position)) }
        }
        let rankedIDs = Set(output.rankingResult.posts.map(\.id))
        let readmitted = moved.filter { rankedIDs.contains($0.0) }
        let reordered = moved.filter { !rankedIDs.contains($0.0) }
        print("   TRACE retained \(retainedInputIDs.count)"
              + "\tdropped \(dropped.count)\tmoved \(moved.count)"
              + "\tREADMITTED \(readmitted.count)\treordered \(reordered.count)"
              + "\tfirstReadmit \(readmitted.first.map { "\($0.1)->\($0.2)" } ?? "-")"
              + "\tfirstReorder \(reordered.first.map { "\($0.0) \($0.1)->\($0.2)" } ?? "-")")
    }
    let fraction = Double(stop.scored) / Double(order.count)
    let wasOpen = revealState.isOpen
    revealState = StreamingRevealPolicy.advance(
        state: revealState,
        assembledQueueIDs: streamedState.queue.map(\.id),
        calibrationComplete: calibrationComplete,
        scoredAssetCount: stop.scored,
        plannedAssetCount: order.count,
        visionPassComplete: stop.visionComplete,
        // The completeness term, by name. `advance` defaults both of these so
        // that a caller reasoning about the gate without a plan in hand gets
        // the gate as it was before the term existed — and this caller HAS a
        // plan, walks it, and knows every id it has touched. Omitting them
        // here made the simulator's whole verdict a verdict on a gate the
        // phone does not run, which is the failure `PARITY IS PERMANENT`
        // records and the reason the sim exists at all.
        scoredAssetIDs: scoredIDs,
        momentCensus: momentCensus,
        configuration: configuration,
        libraryIsComplete: stop.libraryComplete
    )
    // The app pins the locked prefix back in front before anybody sees the
    // assembly (AppModel.advanceStreamingReveal, immediately after advance).
    // The sim did not, so it was reporting the invariant against a queue the
    // app never publishes — which is how "locked prefix intact at end: false"
    // could sit beside a shipping app that pins. Same Core call, same order,
    // so there is one behaviour and not two.
    streamedState.queue = StreamingRevealPolicy.pinned(
        assembled: streamedState.queue,
        state: revealState,
        fallback: Dictionary(
            revealedSpecs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
    )
    // The invariant is a claim about what CORE builds, so it is judged on the
    // raw assembly. Judging it on the pinned queue would be judging the
    // dressing, and it would read "true" however badly the pipeline behaved.
    lastRawAssemblyIDs = output.state.queue.map(\.id)
    lastAssembly = streamedState.queue
    let queueIDs = streamedState.queue.map(\.id)
    // What the app would actually PUBLISH out of that assembly. The
    // published-depth cap is the other half of the bounded reveal window, so a
    // sim that let its reader swipe the whole assembly would be measuring a
    // feed the app does not ship.
    let publishedCount = StreamingRevealPolicy.publishedDepth(
        assembledCount: queueIDs.count,
        scoredAssetCount: stop.scored,
        plannedAssetCount: order.count,
        // The app lifts the cap when the PASS is over, not when every asset
        // succeeded. Inert in these runs — every stop with `visionComplete`
        // also has `scored == order.count`, which lifts the cap by the
        // fraction rule anyway — but the sim should model the app, not a
        // simplification of it.
        visionPassComplete: stop.visionComplete,
        // The reader-aware floor is half of what publication now means, so a
        // sim that omitted it would once again be measuring a feed the app
        // does not ship — the exact failure `PARITY IS PERMANENT` records.
        seenDepth: revealState.seenDepth,
        configuration: configuration
    )
    // The reader. The lock now follows whoever is scrolling, so the reader
    // IS a parameter of the experiment: `fast` is the worst case this
    // redesign exists to serve — someone who swipes straight to the tail
    // and parks there, freezing the most feed and leaving later assemblies
    // the least freedom. `none` is the lower bound.
    if revealState.isOpen {
        // THE APP OPENS. Before any reader model applies, `FeedView`'s pager
        // activates the visible post the instant it appears — `onAppear` ->
        // `activatePost` -> `didShowPost` — with no thumb involved. That
        // event reached `recordSeen(depth: 1)`, and at the incomplete-library
        // lookahead of 0 it locked exactly one post: the opener, permanently,
        // because `seenDepth` never falls. A simulator that left it out was
        // measuring a reader who never launches the app, and reported
        // `reader=none` healing perfectly while the shipped app could not.
        revealState = launchLocksOpener
            ? StreamingRevealPolicy.recordSeen(
                state: revealState,
                depth: 1,
                assembledQueueIDs: queueIDs,
                scoredAssetCount: stop.scored,
                plannedAssetCount: order.count,
                visionPassComplete: stop.visionComplete,
                configuration: configuration,
                libraryIsComplete: stop.libraryComplete
            )
            : StreamingRevealPolicy.recordActivated(
                state: revealState,
                depth: 1,
                assembledQueueIDs: queueIDs,
                scoredAssetCount: stop.scored,
                plannedAssetCount: order.count,
                visionPassComplete: stop.visionComplete,
                configuration: configuration,
                libraryIsComplete: stop.libraryComplete
            )
        let depth: Int
        switch readerModel {
        case .none: depth = 0
        case .fast: depth = publishedCount
        case let .postsPerRerun(rate): depth = revealState.seenDepth + rate
        case let .postsPerScoredAsset(rate):
            // Where a reader who started at the open and has been turning
            // pages at a steady rate ever since would have got to. Clamped by
            // `recordSeen` to what was actually published, which is the point:
            // when the rate outruns publication the reader sits AT the bottom,
            // and that is exactly the state to measure.
            depth = Int((Double(stop.scored) * rate).rounded(.down))
        }
        revealState = StreamingRevealPolicy.recordSeen(
            state: revealState,
            depth: depth,
            assembledQueueIDs: queueIDs,
            scoredAssetCount: stop.scored,
            plannedAssetCount: order.count,
            visionPassComplete: stop.visionComplete,
            configuration: configuration,
            libraryIsComplete: stop.libraryComplete
        )
        // The app does this on every page turn (AppModel.didShowPost). It is
        // what makes a telling count as told, so a sim that skipped it would
        // measure a reader who never banks anything.
        streamedState = RefreshEngine.markSeen(
            throughDepth: revealState.seenDepth,
            in: streamedState
        )
    }
    carriedHistory = streamedState.tellingHistory
    lastStreamedState = streamedState
    let before = wasOpen ? 1 : 0
    // The locked prefix becomes the next assembly's retained queue.
    var specsByID: [String: PostSpec] = [:]
    for post in output.state.queue { specsByID[post.id] = post }
    revealedSpecs = revealState.revealedPostIDs.compactMap { id in
        specsByID[id] ?? revealedSpecs.first { $0.id == id }
    }
    // THE OPEN IS THE ASSEMBLY THAT FLIPS THE GATE, NOT THE ONE AFTER IT.
    // This used to fire on `before == 1` — the first rerun that STARTED
    // open — so every "assets scored at first open" in this project was one
    // rerun late, 48 assets on the confirmation cadence. Both policies carried
    // the same bias so the A/B was fair, but the absolute wait was not. The
    // app shows the feed inside the same rerun that flips `isOpen`
    // (`advanceStreamingReveal` runs immediately after `apply`, and sets
    // `indexingProgress = 1.0` there), so this is where the reader's wait ends.
    if revealState.isOpen, !wasOpenReported {
        wasOpenReported = true
        revealedAtFirstOpen = revealState.revealedPostIDs
        firstOpenScored = stop.scored
        firstOpenPublished = publishedCount
        firstOpenRerunIndex = rerunsSoFar
        // The screenful a stranger opens for the first time. Kept whole so it
        // can be RENDERED — the question a coverage table cannot answer is
        // whether the early feed LOOKS worse.
        openingAssembly = Array(streamedState.queue.prefix(publishedCount))
        print("FIRST OPEN at \(stop.scored)/\(order.count) scored (\(Int(fraction * 100))%): \(publishedCount) published of \(queueIDs.count) assembled, \(revealState.revealedPostIDs.count) locked")
    }
    var agreement = 0
    if let previous = previousQueueIDs {
        while agreement < min(previous.count, queueIDs.count),
              previous[agreement] == queueIDs[agreement] {
            agreement += 1
        }
    }
    previousQueueIDs = queueIDs
    let deliveringOccasions = Set(
        output.state.queue.map { $0.provenance.parts.occasionKey }
    ).count
    checkpoints.append(Checkpoint(
        scored: stop.scored,
        scoredFraction: fraction,
        queueDepth: queueIDs.count,
        stableRevealed: revealState.revealedPostIDs.count,
        calibrationComplete: calibrationComplete,
        openingIDs: Array(queueIDs.prefix(8)),
        agreementWithPrevious: agreement,
        toldOccasions: carriedHistory.count,
        deliveredOccasions: deliveringOccasions
    ))
    finalOutput = output
    readerTrace.append([
        stop.scored, queueIDs.count, publishedCount,
        revealState.revealedPostIDs.count, revealState.seenDepth
    ])
    print("  scored \(stop.scored)+\(stop.deferred)\tassembled \(queueIDs.count)\tpublished \(publishedCount)\tagreePrev \(agreement)\tlocked \(revealState.revealedPostIDs.count)\tread \(revealState.seenDepth)\tviolations \(revealState.violationCount)\ttold \(carriedHistory.count)\tdelivering \(deliveringOccasions)")
    // The seam. Everything up to here is the feed the user reads in their
    // first session, built from local pixels only.
    if stopIndex == firstSessionStopIndex, !deferredOrder.isEmpty {
        firstSessionAssembly = lastAssembly
        firstSessionLocked = revealState.revealedPostIDs
        print("--- FIRST SESSION ENDS: \(lastAssembly.count) posts, "
              + "\(revealState.revealedPostIDs.count) locked, "
              + "reader at \(revealState.seenDepth). "
              + "Deferred signals start arriving now.")
    }
}

// 3. Oracles. A: the unconditional from-scratch full pass — the coverage
// bar. B: the full pass conditioned on the locked prefix — the byte-equality
// bar for the streamed end state.
let fullCalibration = CalibrationPopulation(assets: sample, allSignals: snap.signals)
let oracleA = ReplayPipeline.run(input(
    signals: snap.signals,
    embeddings: fullEmbeddings,
    complete: true,
    calibration: fullCalibration
))
// Oracle B must reproduce the final streamed assembly's INPUTS, history
// included: the banked tellings steer generation, so a conditional pass run
// against an empty history is a different pass and the equality bar it sets
// would be meaningless.
let oracleB = ReplayPipeline.run(input(
    signals: snap.signals,
    embeddings: fullEmbeddings,
    complete: true,
    calibration: fullCalibration,
    retained: retainedForFinalAssembly,
    history: historyForFinalAssembly
))
// 3b. THE DECOMPOSITION.
//
// The FINAL streamed assembly runs against the complete index with
// `visionScoringComplete` true, so every difference between it and oracle A
// flows through exactly two carried objects: the LOCKED PREFIX and the TELLING
// HISTORY. Nothing else survives a rerun — the pipeline rebuilds clusters,
// candidates and ranking from scratch every time. Isolating each against the
// same complete index therefore prices them separately, and the pair prices
// the interaction between them. This is the whole diagnosis in four runs.
//
//   A   no lock, no history        the coverage bar
//   B   lock + history             == the streamed end state (asserted below)
//   C   lock only, history empty   THE CEILING under the design's own promise:
//                                  what a streamed feed reaches when the ONLY
//                                  permanent thing is the reader's lock
//   C2  reached-only lock          the same, minus the lookahead margin — the
//                                  ceiling under the promise as WRITTEN
//                                  ("posts the reader actually reached")
//   D   history only, no lock      what the spent budgets cost on their own
let decompose = environment["REPLAY_SIM_DECOMPOSE"] != nil
var decompositionDumps: [(String, [PostSpec])] = []
if decompose {
    let reachedPrefix = Array(retainedForFinalAssembly.prefix(
        max(0, min(retainedForFinalAssembly.count, revealState.seenDepth))
    ))
    let oracleC = ReplayPipeline.run(input(
        signals: snap.signals,
        embeddings: fullEmbeddings,
        complete: true,
        calibration: fullCalibration,
        retained: retainedForFinalAssembly,
        history: [:]
    ))
    let oracleC2 = ReplayPipeline.run(input(
        signals: snap.signals,
        embeddings: fullEmbeddings,
        complete: true,
        calibration: fullCalibration,
        retained: reachedPrefix,
        history: [:]
    ))
    let oracleD = ReplayPipeline.run(input(
        signals: snap.signals,
        embeddings: fullEmbeddings,
        complete: true,
        calibration: fullCalibration,
        retained: [],
        history: historyForFinalAssembly
    ))
    // E — THE COUNTERFACTUAL THAT SEPARATES "FROZEN" FROM "WRONG".
    //
    // C says what the streamed feed reaches when the reader's lock is the only
    // permanent thing. It does NOT say whether locking is what costs, because
    // the posts it locks were cut off a thin index. E locks the same DEPTH,
    // but locks the posts the unconditional full pass itself chose. If E comes
    // back at A, then freezing a prefix is free and the whole loss is that the
    // early assembly picks the wrong posts — a ranking problem, fixable in the
    // opening. If E comes back at B, freezing a prefix of that depth costs
    // this much no matter how good the posts in it are, and the only lever is
    // to lock less.
    let oracleE = ReplayPipeline.run(input(
        signals: snap.signals,
        embeddings: fullEmbeddings,
        complete: true,
        calibration: fullCalibration,
        retained: Array(oracleA.state.queue.prefix(retainedForFinalAssembly.count)),
        history: [:]
    ))
    // F — THE SAME POSTS, UNSHRUNK. A locked post is a cut of its cluster made
    // when part of that cluster was unscored, and it keeps that cut for ever.
    // F re-locks the identical post ids with the frame sets the complete index
    // would have given them, so the gap between F and C is exactly what the
    // thin cut costs, separated from which posts were chosen at all.
    let oracleFrames = Dictionary(
        oracleA.state.queue.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
    )
    let unshrunk = retainedForFinalAssembly.map { oracleFrames[$0.id] ?? $0 }
    let oracleF = ReplayPipeline.run(input(
        signals: snap.signals,
        embeddings: fullEmbeddings,
        complete: true,
        calibration: fullCalibration,
        retained: unshrunk,
        history: [:]
    ))
    let restored = zip(retainedForFinalAssembly, unshrunk)
        .filter { $0.0.orderedAssetIDs != $0.1.orderedAssetIDs }.count
    decompositionDumps = [
        ("C-lockonly", oracleC.state.queue),
        ("C2-reachedonly", oracleC2.state.queue),
        ("D-historyonly", oracleD.state.queue),
        ("E-oracleprefix", oracleE.state.queue),
        ("F-unshrunklock", oracleF.state.queue),
    ]
    print("locked posts whose frame set the full pass would have cut "
          + "differently: \(restored) of \(retainedForFinalAssembly.count)")
    print("")
    print("=== DECOMPOSITION ===")
    print("locked prefix carried into the final assembly: "
          + "\(retainedForFinalAssembly.count); reader reached "
          + "\(revealState.seenDepth)")
    print("posts: A \(oracleA.state.queue.count)  B \(lastAssembly.count)"
          + "  C \(oracleC.state.queue.count)"
          + "  C2 \(oracleC2.state.queue.count)"
          + "  D \(oracleD.state.queue.count)"
          + "  E \(oracleE.state.queue.count)"
          + "  F \(oracleF.state.queue.count)")
}

let finalIDs = oracleA.state.queue.map(\.id)
let conditionalIDs = oracleB.state.queue.map(\.id)
let streamedFinalIDs = lastAssembly.map(\.id)

let endStateMatchesConditional = streamedFinalIDs == conditionalIDs
let streamedSet = Set(streamedFinalIDs)
let unconditionalSet = Set(finalIDs)
let missingFromStream = unconditionalSet.subtracting(streamedSet)
let extraInStream = streamedSet.subtracting(unconditionalSet)
let revealedStillLocked = lastRawAssemblyIDs
    .prefix(revealState.revealedPostIDs.count)
    .elementsEqual(revealState.revealedPostIDs)

// Ghost occasions: a cluster the pass banked as "already told" that ends the
// pass holding no post at all. Its content was built, counted as spent, and
// then destroyed before anybody could scroll to it — and because banked
// clusters sort last against the generation cap, it can never be rebuilt.
// The owner's real device pass ended with 117 of these.
//
// THE PIPELINE'S OWN PARSER, not a mirror of it. This carried its own copy of
// `occasionHistoryKey` and the comment admitted as much ("Mirrors
// RankingPolicy.occasionHistoryKey") — a mirror is a copy that nothing keeps
// in step. `CandidateProvenance` is the one parser; an instrument that reads
// ids differently from the pipeline reports a feed the pipeline never built.
func occasionKey(_ clusterID: String) -> String {
    CandidateProvenance.occasionHistoryKey(clusterID)
}
let deliveredOccasions = Set(
    lastAssembly.map { occasionKey($0.provenance.clusterID) }
)
let bankedGhosts = carriedHistory.keys
    .filter { !deliveredOccasions.contains($0) }
    .sorted()
// The set that actually costs content. `tellingHistory` is append-only
// bookkeeping; what retires an occasion from generation is the rule
// prioritizedGenerationClusters asks, so that is the rule to measure.
let spentHistory = RefreshEngine.deliveredHistory(in: lastStreamedState)
let spentOccasions = Set(spentHistory.keys)
let ghostOccasions = spentOccasions
    .filter { !deliveredOccasions.contains($0) }
    .sorted()
let deliveredFrames = Set(lastAssembly.flatMap(\.orderedAssetIDs))
// Frames the pass SPENT and did not deliver. The old form drew from the raw
// append-only history, which includes every telling that was merely ranked
// and dropped — those cost nothing, their occasions are still generatable
// (that is exactly what RefreshEngine.deliveredHistory exists to say), and
// counting them reported 122 lost frames for a pass that lost 12.
let spentFrames = Set(spentHistory.values.flatMap { $0.flatMap(\.assetIDs) })
let lostFrames = spentFrames.subtracting(deliveredFrames).sorted()
let bankedFrames = Set(carriedHistory.values.flatMap { $0.flatMap(\.assetIDs) })
// A ghost whose frames all ship inside some OTHER post is a bookkeeping
// artifact, not a loss: aggregate occasions (`month:*:merged`,
// `occasion:*:folded`) bank under a key no delivered post ever carries while
// their photographs go out inside the days they are made of.
let ghostsWithNoFrameDelivered = ghostOccasions.filter { key in
    let frames = Set((spentHistory[key] ?? []).flatMap(\.assetIDs))
    return !frames.isEmpty && frames.isDisjoint(with: deliveredFrames)
}

print("")
print("=== CONTENT KEPT ===")
print("occasions with a record on file: \(carriedHistory.count)")
print("occasions the pass treats as SPENT: \(spentOccasions.count)")
print("occasions holding a delivered post: \(deliveredOccasions.count)")
print("GHOST occasions (spent, zero delivered posts): \(ghostOccasions.count)")
print("  ...of which lose EVERY frame too: \(ghostsWithNoFrameDelivered.count)")
print("  ...of which merely banked, not spent: \(bankedGhosts.count)")
print("frames SPENT but never delivered: \(lostFrames.count)")
print("frames in any banked telling, never delivered: "
      + "\(bankedFrames.subtracting(deliveredFrames).count)")
print("frames delivered: \(deliveredFrames.count)")
print("")
// The owner's question, in numbers: does the streamed feed CONVERGE to the
// feed we render on the Mac? Membership and order are only half of it — the
// defect he can see is FORM, so the shape of the pages is measured here too,
// and the unreached posts (the ones the design says are still living) are
// measured separately from the ones he has already locked with his thumb.
func frameStats(_ queue: [PostSpec]) -> (mean: Double, singles: Double, deep: Int) {
    guard !queue.isEmpty else { return (0, 0, 0) }
    let counts = queue.map { $0.orderedAssetIDs.count }
    let mean = Double(counts.reduce(0, +)) / Double(counts.count)
    let singles = Double(counts.filter { $0 <= 1 }.count) / Double(counts.count)
    return (mean, singles, counts.filter { $0 >= 12 }.count)
}
let streamedShape = frameStats(lastAssembly)
let batchShape = frameStats(oracleA.state.queue)
var batchFramesByID: [String: [String]] = [:]
for post in oracleA.state.queue { batchFramesByID[post.id] = post.orderedAssetIDs }
let lockedCount = revealState.revealedPostIDs.count
let unreached = lastAssembly.enumerated()
    .filter { $0.offset >= lockedCount }
    .map(\.element)
func sharedDelta(
    _ posts: [PostSpec],
    against batchFrames: [String: [String]]
) -> (shared: Int, identical: Int, delta: Double, shrank: Int, grew: Int) {
    var shared = 0, identical = 0, shrank = 0, grew = 0
    var total = 0
    for post in posts {
        guard let batch = batchFrames[post.id] else { continue }
        shared += 1
        if batch == post.orderedAssetIDs { identical += 1 }
        let delta = post.orderedAssetIDs.count - batch.count
        total += delta
        if delta < 0 { shrank += 1 }
        if delta > 0 { grew += 1 }
    }
    let mean = shared == 0 ? 0 : Double(total) / Double(shared)
    return (shared, identical, mean, shrank, grew)
}
let unreachedShared = sharedDelta(unreached, against: batchFramesByID)
let allShared = sharedDelta(lastAssembly, against: batchFramesByID)
print("")
print("=== SHAPE vs BATCH ===")
print("posts: streamed \(lastAssembly.count) vs batch \(oracleA.state.queue.count)")
print(String(
    format: "mean frames/post: %.2f vs %.2f", streamedShape.mean, batchShape.mean))
print(String(
    format: "one-frame pages: %.0f%% vs %.0f%%",
    streamedShape.singles * 100, batchShape.singles * 100))
print("posts >= 12 frames: \(streamedShape.deep) vs \(batchShape.deep)")
print("locked at end: \(lockedCount); unreached: \(unreached.count)")
print("unreached posts the batch feed also has: \(unreachedShared.shared)/\(unreached.count)"
      + ", with its EXACT frame set: \(unreachedShared.identical)")
print(String(
    format: "shared-post frame delta, unreached only: %+.2f (shrank %d, grew %d)",
    unreachedShared.delta, unreachedShared.shrank, unreachedShared.grew))
print(String(
    format: "shared-post frame delta, whole feed: %+.2f over %d shared (shrank %d, grew %d)",
    allShared.delta, allShared.shared, allShared.shrank, allShared.grew))
// The bimodal question, answered rather than argued: with the lookahead at 0
// while the library is known incomplete, does the deferred pass rewrite the
// opening the first session was stuck with, and does the feed come back to
// what a full pass would have built?
if !deferredOrder.isEmpty {
    func runLength(_ queue: [PostSpec], swipes: Int) -> Int {
        // Distinct posts across the first `swipes` PAGES. A post of n frames
        // is n pages, which is how the reader experiences it.
        var pages = 0
        var distinct = 0
        for post in queue {
            guard pages < swipes else { break }
            distinct += 1
            pages += max(1, post.orderedAssetIDs.count)
        }
        return distinct
    }
    let firstIDs = firstSessionAssembly.map(\.id)
    let healedIDs = lastAssembly.map(\.id)
    let firstSet = Set(firstIDs)
    let batchSet = Set(oracleA.state.queue.map(\.id))
    print("")
    print("=== THE SEAM: local-only session -> deferred pass ===")
    print("posts: first session \(firstIDs.count) -> healed \(healedIDs.count)"
          + " (full pass \(batchSet.count))")
    print("opener changed: \(firstIDs.first != healedIDs.first)"
          + "  [\(firstIDs.first ?? "-") -> \(healedIDs.first ?? "-")]")
    print("distinct posts in first 10 swipes: "
          + "\(runLength(firstSessionAssembly, swipes: 10)) -> "
          + "\(runLength(lastAssembly, swipes: 10))"
          + "  (full pass \(runLength(oracleA.state.queue, swipes: 10)))")
    print("distinct posts in first 20 swipes: "
          + "\(runLength(firstSessionAssembly, swipes: 20)) -> "
          + "\(runLength(lastAssembly, swipes: 20))"
          + "  (full pass \(runLength(oracleA.state.queue, swipes: 20)))")
    print("posts the first session shipped that the full pass does not: "
          + "\(firstSet.subtracting(batchSet).count)")
    print("healed feed == full pass, membership AND order: "
          + "\(healedIDs == oracleA.state.queue.map(\.id))")
    print("locked at the seam (what the reader had actually read): "
          + "\(firstSessionLocked.count)")
}

print("")
print("=== VERDICT ===")
print("assets scored at first open: \(firstOpenScored) of \(order.count)"
      + " (\(firstOpenPublished) posts published)")
// The wait, in the two terms it is actually made of. The scoring term is the
// asset count above; this is the other one, MEASURED on this Mac rather than
// modelled from a per-asset constant.
print(String(
    format: "pre-reveal reruns: %d   Core CPU: %.2f s"
        + "   of which ranking: %.2f s"
        + "   pre-parity phone also paid a duplicate rank: +%.2f s",
    firstOpenRerunIndex,
    preRevealStageSeconds,
    preRevealRankingSeconds,
    preRevealRankingSeconds
))
print("violations during stream: \(revealState.violationCount)")
print("locked posts moved (sum over assemblies): \(revealState.movedPostCount)")
print("locked posts pruned (absent from assembly): \(revealState.prunedPostCount)")
print("locked prefix intact at end: \(revealedStillLocked)")
print("streamed end == conditional full pass (locked retained): \(endStateMatchesConditional)")
print("streamed end vs UNCONDITIONAL full pass: \(streamedFinalIDs.count) vs \(finalIDs.count) posts, missing \(missingFromStream.count), extra \(extraInStream.count)")
print("final reveal depth: \(revealState.revealedPostIDs.count)")

struct Report: Codable {
    var planAssets: Int
    var sampleSize: Int
    var revealTargetAssets: Int
    var firstOpenScoredAssets: Int
    var firstOpenPublishedPosts: Int
    /// The wait's second term, measured: how many pipeline reruns ran before
    /// the gate opened and what they cost this Mac.
    var preRevealReruns: Int
    var preRevealCoreSeconds: Double
    var preRevealRankingSeconds: Double
    var readerTrace: [[Int]]
    var finalSeenDepth: Int
    var checkpoints: [Checkpoint]
    var violations: Int
    var endStateMatchesConditional: Bool
    var lockedPrefixIntact: Bool
    var missingFromStreamCount: Int
    var extraInStreamCount: Int
    var missingFromStream: [String]
    var extraInStream: [String]
    var firstOpenPostIDs: [String]
    var finalQueueIDs: [String]
    var streamedFinalIDs: [String]
    var revealedPostIDs: [String]
    var toldOccasions: Int
    var spentOccasions: Int
    var deliveredOccasions: Int
    var ghostOccasions: [String]
    var ghostOccasionsLosingEveryFrame: [String]
    var bankedGhostOccasions: [String]
    var deliveredFrameCount: Int
    var lostFrames: [String]
}
// Coverage-format dumps so Tools/loop/coverage.py can score the STREAMED
// end state directly against the Phase-1 labels — the sim's own verdict says
// whether the invariant held; this says whether the streamed feed still
// covers what deserves covering.
struct CoverageMember: Codable { var id: String }
/// Carries the headline, subhead and archetype as well as the members, so one
/// file both scores (Tools/loop/coverage.py) and RENDERS. The eye is the judge
/// and it cannot judge a list of asset ids.
struct CoveragePost: Codable {
    var id: String
    var clusterID: String
    var lens: String
    var archetype: String
    var headline: String
    var subhead: String
    var members: [CoverageMember]
}
func writeCoverageDump(_ queue: [PostSpec], to path: String) {
    let dump = queue.map { post in
        CoveragePost(
            id: post.id,
            clusterID: post.provenance.clusterID,
            lens: post.provenance.lens.rawValue,
            archetype: post.archetype.rawValue,
            headline: post.headline,
            subhead: post.subhead,
            members: post.orderedAssetIDs.map { CoverageMember(id: $0) }
        )
    }
    let encoder = JSONEncoder()
    if let data = try? encoder.encode(dump) {
        try? data.write(to: URL(fileURLWithPath: path))
        print("coverage dump -> \(path)")
    }
}
// THE CAUSE HISTOGRAM'S RAW MATERIAL.
//
// A must-cluster the full pass covers and the streamed feed does not was lost
// at exactly one of three places, and this file is what tells them apart:
//   generation — no candidate containing any of its frames was ever built,
//                because its cohesive cluster fell off `generationClusters`;
//   ranking    — a candidate existed and was refused, with a named reason;
//   selection  — a candidate existed, was eligible, and simply lost.
// Dumped for the streamed final pass AND for oracle A, because the interesting
// question is always what A did that B could not.
struct CandidateRecord: Codable {
    var id: String
    var clusterID: String
    var lens: String
    var archetype: String
    var assets: [String]
    var selected: Bool
    var reasons: [String]
}
struct AttributionDump: Codable {
    var generationClusterIDs: [String]
    var cohesiveClusterCount: Int
    var cohesiveClusterAssets: [String: [String]]
    var candidates: [CandidateRecord]
    var queueClusterIDs: [String]
}
func writeAttribution(_ output: ReplayPipelineOutput, to path: String) {
    let selected = Set(output.rankingResult.selectedCandidateIDs)
    var reasonsByID: [String: [String]] = [:]
    for line in output.rankingResult.explanations {
        reasonsByID[line.candidateID] = line.rejectedReasons
    }
    let dump = AttributionDump(
        generationClusterIDs: output.generationClusterIDs,
        cohesiveClusterCount: output.cohesiveClusters.count,
        cohesiveClusterAssets: Dictionary(
            output.cohesiveClusters.map { ($0.id, $0.assetIDs) },
            uniquingKeysWith: { first, _ in first }
        ),
        candidates: output.candidates.map { candidate in
            CandidateRecord(
                id: candidate.id,
                clusterID: candidate.clusterID,
                lens: candidate.lens.rawValue,
                archetype: candidate.archetype.rawValue,
                assets: candidate.orderedAssetIDs,
                selected: selected.contains(candidate.id),
                reasons: reasonsByID[candidate.id] ?? []
            )
        },
        queueClusterIDs: output.state.queue.map(\.provenance.clusterID)
    )
    let encoder = JSONEncoder()
    if let data = try? encoder.encode(dump) {
        try? data.write(to: URL(fileURLWithPath: path))
        print("attribution -> \(path)")
    }
}
if let reportPath {
    for (name, queue) in decompositionDumps {
        writeCoverageDump(
            queue,
            to: reportPath.replacingOccurrences(
                of: ".json", with: "-\(name)-posts.json")
        )
    }
    if let finalOutput {
        writeAttribution(
            finalOutput,
            to: reportPath.replacingOccurrences(
                of: ".json", with: "-streamed-attribution.json")
        )
    }
    writeAttribution(
        oracleA,
        to: reportPath.replacingOccurrences(
            of: ".json", with: "-oracle-attribution.json")
    )
    writeCoverageDump(
        openingAssembly,
        to: reportPath.replacingOccurrences(of: ".json", with: "-opening-posts.json")
    )
    writeCoverageDump(
        lastAssembly,
        to: reportPath.replacingOccurrences(of: ".json", with: "-streamed-posts.json")
    )
    writeCoverageDump(
        oracleA.state.queue,
        to: reportPath.replacingOccurrences(of: ".json", with: "-oracle-posts.json")
    )
}
if let reportPath {
    let report = Report(
        planAssets: order.count,
        sampleSize: sample.count,
        revealTargetAssets: eligibilityThreshold,
        firstOpenScoredAssets: firstOpenScored,
        firstOpenPublishedPosts: firstOpenPublished,
        preRevealReruns: firstOpenRerunIndex,
        preRevealCoreSeconds: preRevealStageSeconds,
        preRevealRankingSeconds: preRevealRankingSeconds,
        readerTrace: readerTrace,
        finalSeenDepth: revealState.seenDepth,
        checkpoints: checkpoints,
        violations: revealState.violationCount,
        endStateMatchesConditional: endStateMatchesConditional,
        lockedPrefixIntact: revealedStillLocked,
        missingFromStreamCount: missingFromStream.count,
        extraInStreamCount: extraInStream.count,
        missingFromStream: Array(missingFromStream).sorted(),
        extraInStream: Array(extraInStream).sorted(),
        firstOpenPostIDs: revealedAtFirstOpen,
        finalQueueIDs: finalIDs,
        streamedFinalIDs: streamedFinalIDs,
        revealedPostIDs: revealState.revealedPostIDs,
        toldOccasions: carriedHistory.count,
        spentOccasions: spentOccasions.count,
        deliveredOccasions: deliveredOccasions.count,
        ghostOccasions: ghostOccasions,
        ghostOccasionsLosingEveryFrame: ghostsWithNoFrameDelivered,
        bankedGhostOccasions: bankedGhosts,
        deliveredFrameCount: deliveredFrames.count,
        lostFrames: lostFrames
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try! encoder.encode(report).write(to: URL(fileURLWithPath: reportPath))
    print("report -> \(reportPath)")
}
