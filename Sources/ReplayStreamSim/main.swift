import Foundation
import ReplayCore

setlinebuf(stdout)

// Plays what an iPhone does with a library against a snapshot of it, at the speeds an
// iPhone was measured at, and with the code the app ships.
//
//   replay-stream-sim <library.json>
//
// REPLAY_SIM_FIRST_MINUTE=1   the first session, from the first photograph looked at to the
//                             last page somebody turns (`FirstMinute`).
// REPLAY_SIM_NEW=<count>      photographs that are taken later, moment by moment
//                             (`NewPhotographs`).
//
// REPLAY_CFG_* knobs as in `replay-diag`.

let arguments = CommandLine.arguments.dropFirst()
guard let libraryPath = arguments.first else {
    fatalError("usage: REPLAY_SIM_FIRST_MINUTE=1 replay-stream-sim <library.json>")
}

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
// With what a phone measures and an older snapshot does not hold, as in `replay-diag`.
let (snap, measured) = {
    var snap = try! decoder.decode(IndexSnapshot.self, from: Data(contentsOf: url))
    let framed = ShippedInputs.framed(snap.signals, besides: url)
    snap.signals = framed.value ?? snap.signals
    let faced = ShippedInputs.faced(snap.signals, besides: url)
    snap.signals = faced.value ?? snap.signals
    return (snap, framed.banner + "\n" + faced.banner)
}()
print(measured)

// Sidecar embeddings come from `ShippedInputs`, so a library the diagnostics
// tool can put in the 768-d space the sim can too.
let simSidecar = ShippedInputs.embeddingSidecar(besides: url)
let fullEmbeddings = simSidecar.value ?? [:]
print(simSidecar.banner)
let simPlates = ShippedInputs.plateSidecar(besides: url)
print(simPlates.banner)
let plates = simPlates.value ?? [:]

// The device profile, not stock defaults: the app runs
// `TunedProfile.configuration()`, and reader experiments are about cap
// pressure.
var configuration = TunedProfile.configuration()
let environment = ProcessInfo.processInfo.environment
// As in `replay-diag`: the default is the probe the app bundles and
// `REPLAY_PROBE` overrides it. `ShippedInputs` owns the path.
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
intKnob("streamingRevealMinimumPosts") { configuration.streamingRevealMinimumPosts = $0 }
// Sweepable so the density is measured. `0` restores the scored/library ratio
// cap, which starves the tail of a large library.
doubleKnob("streamingEvidenceAssetsPerPost") {
    configuration.streamingEvidenceAssetsPerPost = $0
}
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
// The lock-quality dial. What separates a post a later index will agree with
// is how complete the evidence under it is: a cluster with unscored members
// may publish only once this share of it has real signals.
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

// REPLAY_REF_DATE=<epoch seconds> pins the reference date, as `replay-diag`
// does. Recency, anniversary and forgotten age all move with "now", so
// unpinned runs taken hours apart do not compare.
let referenceDate = ShippedInputs.referenceDate(
    default: Date(), environment: environment
)
// The seed and the zone by name, as every caller takes them: a different seed
// is a different draw of the pipeline, and `.current` is whatever zone the Mac
// is in. `REPLAY_DEVICE_TZ` overrides, as in `replay-diag`.
let seed = DeviceFeedDefaults.feedSeed
let deviceTimeZone = ShippedInputs.deviceTimeZone(environment: environment)

let resolvedConfiguration = configuration
func input(
    signals: [String: VisionSignals],
    embeddings: [String: FeaturePrint],
    retained: [PostSpec],
    reached: Int,
    coming: [String]
) -> ReplayPipelineInput {
    var feedState = FeedState()
    feedState.queue = retained
    for (position, post) in retained.enumerated() {
        for assetID in post.orderedAssetIDs {
            feedState.lastShownPositions[assetID] = position
        }
    }
    // The app persists `rulesEpoch` with the queue. A state rebuilt here without
    // it reads as minted under older rules, so every rerun would retire its own
    // queue and the lock experiments would measure nothing.
    feedState.rulesEpoch = PipelineRules.epoch
    // The retained array is the reveal's locked prefix, and the app hands Core the
    // same reveal on `persisted.feedState`. Passing it lets the pipeline scope the
    // repair waiver to what the reader has seen (`rank.lockIsTheSeenPrefix`).
    // Only the locked ids are filled in: nothing in Core reads the rest off the
    // input state.
    if !retained.isEmpty {
        var reveal = StreamingRevealState()
        reveal.isOpen = true
        reveal.revealedPostIDs = retained.map(\.id).filter { !coming.contains($0) }
        reveal.comingPostIDs = coming
        reveal.seenDepth = reached
        feedState.streamingReveal = reveal
    }
    return ReplayPipelineInput(
        assets: snap.assets,
        signals: signals,
        fullEmbeddings: embeddings,
        plates: plates.filter { signals[$0.key] != nil },
        referenceDate: referenceDate,
        deviceTimeZone: deviceTimeZone,
        musicTracks: [MusicTrack(
            id: "t", filename: "t.m4a", moodTags: ["chill"], bpm: 90,
            energy: 0.5, valence: 0.5, loopable: true, license: "CC0"
        )],
        feedState: feedState,
        configuration: resolvedConfiguration,
        seed: seed,
        visionScoringComplete: true,
        retainedQueueIsLocked: !retained.isEmpty,
        placeNames: simPlaceNames
    )
}

// The gazetteer the app bundles, with the same default-and-override rule as
// the probe.
let simGazetteer = ShippedInputs.placeNames(environment: environment)
let simPlaceNames = simGazetteer.value
print(simGazetteer.banner)

if environment["REPLAY_SIM_NEW"] != nil {
    NewPhotographs(
        assets: snap.assets, signals: snap.signals, embeddings: fullEmbeddings,
        plates: plates, configuration: configuration,
        deviceTimeZone: deviceTimeZone, placeNames: simPlaceNames,
        moments: Int(environment["REPLAY_SIM_MOMENTS"] ?? "") ?? 8,
        atLeast: Int(environment["REPLAY_SIM_NEW"] ?? "") ?? 12,
        reach: Int(environment["REPLAY_SIM_REACH"] ?? "") ?? Surroundings.reach
    ).play()
    exit(0)
}

guard environment["REPLAY_SIM_FIRST_MINUTE"] != nil else {
    fatalError("say what to play: REPLAY_SIM_FIRST_MINUTE=1 or REPLAY_SIM_NEW=<count>")
}
do {
    func seconds(_ name: String, _ usual: Double) -> Double {
        environment["REPLAY_SIM_\(name)"].flatMap(Double.init) ?? usual
    }
    // Any of these in place of the door the app would choose. LESS is empty for a
    // phone that waits for its choice however long it takes.
    var door: OpeningDoor?
    if ["FIRST", "CHOICE", "PATIENCE", "LESS"].contains(where: {
        environment["REPLAY_SIM_\($0)"] != nil
    }) {
        var other = OpeningDoor.standard
        other.firstArrangement = Int(seconds("FIRST", Double(other.firstArrangement)))
        other.choice = Int(seconds("CHOICE", Double(other.choice)))
        other.patience = seconds("PATIENCE", other.patience)
        if let less = environment["REPLAY_SIM_LESS"] {
            other.lessChoiceAfter = less.split(separator: ",").compactMap { Double($0) }
        }
        door = other
    }
    var session = FirstMinute(
        assets: snap.assets, signals: snap.signals,
        configuration: configuration,
        arrange: { signals, promised, reached, coming, stage in
            var given = input(
                signals: signals,
                embeddings: fullEmbeddings.filter { signals[$0.key] != nil },
                retained: promised, reached: reached, coming: coming
            )
            given.isFirstChapter = [.firstChapter, .firstChapterInPieces].contains(stage)
            given.opensInPieces = stage == .firstChapterInPieces
            given.isStoryByStory = stage == .storyByStory
            return ReplayPipeline.run(given)
        },
        lookSeconds: seconds("LOOK", 0.27), wordSeconds: seconds("WORDS", 0.15),
        readerSeconds: seconds("READER", 0.2),
        readingLanes: Int(seconds(
            "LANES", Double(DeviceFeedDefaults.readingWidthWhileLooking)
        )),
        smileSeconds: seconds("SMILE", 0.12),
        smilingPosts: Int(seconds("SMILES", Double(DeviceFeedDefaults.openingPosts))),
        pageSeconds: seconds("PAGE", 3),
        fixedDoor: door, drag: seconds("DRAG", 1),
        framesAtFirst: Int(seconds("FRAMES", Double(OpeningScanPlan.framesAtFirst)))
    )
    session.deviceTimeZone = deviceTimeZone
    session.settledLanes = Int(seconds("SETTLED", Double(session.settledLanes)))
    session.settledLook = environment["REPLAY_SIM_LOOK2"].flatMap(Double.init)
    session.settledWords = environment["REPLAY_SIM_WORDS2"].flatMap(Double.init)
    if let least = environment["REPLAY_SIM_ARRANGE2"].flatMap(Double.init) {
        session.settledArranging = (least, seconds("ARRANGE2_LOOK", 0.0012))
    }
    if let path = environment["REPLAY_SIM_TURNS"] {
        session.turns = try! JSONDecoder().decode([Double].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    }
    let played = session.play(posts: Int(seconds("POSTS", 40)))
    print(String(format: "first session: ended after %.0f s, the reader at post %d of %d", played.endedAt, played.reached, played.pages.count))
    print(String(
        format: "first minute: opens after %.1f s on %d posts made of %d photographs"
            + " (%d looked at, %d arrangements, %.1f s of it finishing);"
            + " %d told on the globe; %d posts read; %d asked who smiles, %d measured,"
            + " %d posts with a better take",
        played.openedAt, played.opening.count, played.looked, played.looksSpent,
        played.arrangements, played.finishing, played.told.count,
        played.pages.count, played.smiles, played.crops, played.happier
    ))
    print("rebuilds: " + played.rebuilds.map { String(format: "%.0f-%.0f", $0.from, $0.until) }.joined(separator: " "))
    for wait in played.waits {
        print(String(format: "  post %d kept the reader waiting %.1f s", wait.post + 1, wait.seconds))
    }
    if let path = environment["REPLAY_SIM_FEED"] {
        struct Given: Encodable {
            var chapter: [String]; var told: [String]; var pages: [PostSpec]; var reached: Int
            var opening: [PostSpec]; var openedAt: Double; var knownAt: [String: Double]; var promisedAt: [String: Double]; var composedAt: [String: Double]
        }
        let given = Given(
            chapter: played.chapter, told: played.told, pages: played.pages, reached: played.reached,
            opening: played.opening, openedAt: played.openedAt,
            knownAt: played.knownAt, promisedAt: played.promisedAt, composedAt: played.composedAt
        )
        try! JSONEncoder().encode(given).write(to: URL(fileURLWithPath: path))
    }
    exit(0)
}
