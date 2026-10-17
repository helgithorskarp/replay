import Foundation

// ONE QUEUE. The night the eight schedulers died.
//
// The 0820 rot audit counted the describer's owners in the App and found
// EIGHT independent schedulers — showcase, storefront bloom, afterglow,
// reader-ahead, cool-loop walk, opening captions, enhancement sweep,
// background window — with three disagreeing 120-second re-arm ladders, two
// thermal vocabularies coupled only by prose, five weight-eviction sites and
// budgets in wall-seconds measured on one phone on one night. The live trace
// that convicted them is one line long: thermal NOMINAL at scan start with
// two successful describes, thermal SERIOUS at scan end with 0 of 12 opening
// captions written. The cool window existed, at the start, and every
// scheduler was aimed at the end.
//
// This file is the replacement's brain, and it is in Core so a Mac can drive
// it against a scripted phone: one admission vocabulary (thermal AND the
// memory arm `ThermalLevel` never had), one priority function
// (likely-to-be-seen first), one bank (sentences persist per asset with a
// version stamp and are never re-bought), one residency lifetime (load once
// per session-window, evict on real idle or pressure), and budgets
// denominated in WORK — looks — because wall-seconds measured on one phone
// are a different number on every other phone.
//
// The App owns what the brain must not know: what a look costs, where the
// pixels come from, what a caption writer is. `FinishingCoolLoop` (the
// cancellation-honest wait primitive from 0a) survives INSIDE the engine as
// the only way the queue ever waits for a phone.

// MARK: - one admission vocabulary

/// WHETHER THE PHONE WILL CARRY AN INFERENCE RIGHT NOW — the single
/// definition, with both arms.
///
/// There were two vocabularies: `ThermalLevel` (thermal only, used by the
/// background window) and `SceneDescriber.admitsInferenceNow()` (thermal plus
/// a memory floor, used by everything else), coupled by nothing but comments.
/// A window controller that admits what the describer refuses walks a queue
/// describing nothing — the 0816 trace, one mechanism over. This enum is the
/// one place the question is answered; every caller, App and VLM alike, asks
/// through it. Grep for `DescribeAdmission.` — that is the whole admission
/// path.
/// The two ways a phone refuses an inference, which need two different waits.
public enum DescribeRefusal: Int, Sendable, Hashable, CaseIterable {
    /// The GPU is being throttled. This one is a wait: heat leaves on its own.
    case thermal = 0
    /// Jetsam headroom is under the floor. Time alone changes nothing here —
    /// only giving memory back does, and the queue gives the weights back
    /// BEFORE it cools.
    case memory = 1
}

public enum DescribeAdmission {

    /// May ONE evaluation commit a command buffer?
    ///
    /// * Thermal at or above `serious` refuses: the GPU is already being
    ///   throttled, and a failed Metal buffer is an uncatchable C++ throw on
    ///   the completion thread — three crash logs off the owner's phone end
    ///   exactly there.
    /// * The memory arm is `DescriberMemoryFloor.admitsEvaluation`, measured
    ///   on the shipped 4B (see NeverFailsFloors.swift). `availableBytes` is
    ///   nil where no per-process jetsam limit exists (the Mac), and nil
    ///   admits — the contract every caller already had.
    public static func admitsEvaluation(
        thermal: ThermalLevel,
        availableMemoryBytes: Int?
    ) -> Bool {
        guard thermal < .serious else { return false }
        return DescriberMemoryFloor.admitsEvaluation(
            availableBytes: availableMemoryBytes
        )
    }

    /// WHY the phone said no — because the two answers are not the same wait.
    ///
    /// The 0821 trace: three re-arms of 120 seconds each at thermal NOMINAL, a
    /// cool phone sleeping two minutes at a time in front of a reader waiting
    /// for his feed. The refusal was never thermal; it was the memory floor,
    /// and a sleep frees no memory. What frees it is the eviction the engine
    /// has ALREADY done before it cools (`DescribeQueueEngine.drain`), which
    /// lands in milliseconds — so the honest answer to a memory refusal is to
    /// let the eviction settle and ask again, not to spend a thermal interval
    /// on it.
    ///
    /// Returns nil when the phone admits: a caller that asks this instead of
    /// `admitsEvaluation` gets the same answer plus the reason.
    public static func refusal(
        thermal: ThermalLevel,
        availableMemoryBytes: Int?
    ) -> DescribeRefusal? {
        if thermal >= .serious { return .thermal }
        return DescriberMemoryFloor.admitsEvaluation(
            availableBytes: availableMemoryBytes
        ) ? nil : .memory
    }

    /// May a LOAD commit? A load is a commitment to a whole window of work,
    /// so it must clear the evaluation bar AND the load floor (weights plus
    /// the measured stage transients).
    public static func admitsLoad(
        weightBytes: Int,
        thermal: ThermalLevel,
        availableMemoryBytes: Int?
    ) -> Bool {
        admitsEvaluation(
            thermal: thermal, availableMemoryBytes: availableMemoryBytes
        ) && DescriberMemoryFloor.admitsLoad(
            weightBytes: weightBytes, availableBytes: availableMemoryBytes
        )
    }
}

// MARK: - the sentence bank

/// SENTENCES ARE BOUGHT ONCE AND KEPT FOREVER.
///
/// A model sentence is a fact about a photograph, not about a telling: it
/// survives the re-rank, the refresh, the relaunch and the year. The index
/// has persisted it (`VisionSignals.sceneDescription`) since 0808; what it
/// never had was a VERSION, so "the prompt changed" and "the sentence is
/// missing" were indistinguishable, and the only migration tool was wiping
/// sentences wholesale. The stamp closes that: an asset is re-described
/// exactly when its banked version is older than the current one, and never
/// otherwise. Feeds improve session over session because the bank only grows.
public enum DescribeBank {

    /// The version of the look that produces banked sentences — the prompt,
    /// the parser, the model family. Bump it when the WORDS a look produces
    /// change meaning, never when the machinery merely gets faster; a bump
    /// re-opens every banked sentence for one more look each.
    public static let sentenceVersion = 1

    /// Whether this asset is owed a look. A missing or empty sentence is
    /// always owed one; a banked sentence is owed one only when it was
    /// written by an older look.
    public static func needsLook(sentence: String?, bankedVersion: Int?) -> Bool {
        guard let sentence, !sentence.isEmpty else { return true }
        return (bankedVersion ?? 0) < sentenceVersion
    }
}

// MARK: - the work

/// One unit of describer work, named by what it buys.
///
/// THERE USED TO BE TWO KINDS, and the other one was the point: `.words` was
/// the look-and-write on a post's hero, the call that produced the feed's
/// copy. It died on 2026-08-21 with the writer it fed. A caption is a place
/// and a date, decided at ranking time from the fact sheet and final from
/// that instant, so no describer look can change a word the reader sees.
///
/// What is left is EVIDENCE — a sentence per frame, banked, read by the
/// editor's twin and outlier arms, by the junk walls, and by nothing that
/// writes.
public struct DescribeTarget: Equatable, Hashable, Sendable {
    /// `CaseIterable` so the ban is checkable rather than remembered: a second
    /// kind is exactly how the caption loop would come back, and it would come
    /// back on the path to a first feed. See `FirstFeedCriticalPathTests`.
    public enum Kind: String, Equatable, Sendable, CaseIterable {
        /// A sentence-only look on one frame, banked as evidence — heroes
        /// during the scan (so the finishing stage assembles instead of
        /// sprinting), members always (the editor's twin and outlier arms
        /// read them).
        case sentence
    }

    public var kind: Kind
    public var postID: String
    public var assetID: String

    public init(kind: Kind, postID: String, assetID: String) {
        self.kind = kind
        self.postID = postID
        self.assetID = assetID
    }
}

/// THE ONE PRIORITY FUNCTION: likely-to-be-seen first.
///
/// 1. **The opening.** The storefront posts, hero sentences first, then their
///    members. During the scan this is the front-loading: the opening's
///    sentences are BANKED in the cool window at the start, so scan end is
///    assembly, not a sprint.
/// 2. **The backlog.** The rest of the feed in order, because the feed is
///    read from the top.
///
/// THE READER-AHEAD CLASS IS GONE with the words it carried. It existed
/// because a word target inside the margin ahead of the thumb was the one
/// piece of describer work a human could catch happening — copy changing two
/// swipes before they arrived. Evidence changes nothing the reader can see,
/// so there is nothing to race, and the reader's position no longer steers
/// the queue.
///
/// Pure arithmetic over ids: the App builds the inputs from live state and
/// executes whatever comes back, so there is exactly one place order can be
/// wrong.
public enum DescribeScheduler {

    public struct Post: Equatable, Sendable {
        public var id: String
        /// The hero first — the ordered frames of the post.
        public var assetIDs: [String]

        public init(id: String, assetIDs: [String]) {
            self.id = id
            self.assetIDs = assetIDs
        }
    }

    /// The next `limit` targets, most-likely-to-be-seen first.
    ///
    /// - Parameters:
    ///   - posts: the feed, in feed order (the forming queue during a scan,
    ///     the published feed after the reveal).
    ///   - needsSentence: answers per ASSET — the bank's `needsLook` plus the
    ///     provenance gate, both the App's to answer.
    ///   - openingReach: the storefront in posts — the gate's own unit,
    ///     `2 × streamingRevealMinimumPosts`.
    public static func plan(
        posts: [Post],
        needsSentence: (String) -> Bool,
        openingReach: Int,
        limit: Int
    ) -> [DescribeTarget] {
        guard limit > 0, !posts.isEmpty else { return [] }
        var targets: [DescribeTarget] = []
        var claimed: Set<DescribeTarget> = []

        func add(_ target: DescribeTarget) -> Bool {
            guard targets.count < limit else { return false }
            guard claimed.insert(target).inserted else { return true }
            targets.append(target)
            return targets.count < limit
        }

        func sentenceTargets(_ post: Post, membersToo: Bool) -> Bool {
            for (index, assetID) in post.assetIDs.enumerated() {
                if index > 0, !membersToo { break }
                guard needsSentence(assetID) else { continue }
                guard add(DescribeTarget(
                    kind: .sentence, postID: post.id, assetID: assetID
                )) else { return false }
            }
            return true
        }

        // 1. The opening: every hero first — the bank the finishing assembly
        //    stands on — then the members behind them.
        let opening = posts.prefix(max(0, openingReach))
        for post in opening where !sentenceTargets(post, membersToo: false) {
            return targets
        }
        for post in opening where !sentenceTargets(post, membersToo: true) {
            return targets
        }

        // 2. The backlog, in feed order.
        for post in posts where !sentenceTargets(post, membersToo: true) {
            return targets
        }
        return targets
    }
}

// MARK: - the engine

/// What one executed look did, in the engine's terms.
public enum DescribeLookOutcome: Equatable, Sendable {
    /// The look landed something — a banked sentence, shipped words, or a
    /// grounded template. Progress.
    case banked
    /// The look was paid for and bought nothing (validator refusal, an empty
    /// generation, a post that left the queue). Not progress, but not a
    /// reason to stop — the target is consumed either way.
    case declined
    /// The executor could not even start — the frame is in iCloud, the
    /// provenance gate refused, the service reported no describer. Consumed;
    /// the engine keeps walking.
    case skipped
}

/// The queue's accounting for one drain, in the trace's own words.
public struct DescribeDrainOutcome: Equatable, Sendable {
    public var stop: FinishingCoolStop
    /// Looks actually executed — the work-denominated spend.
    public var looks: Int
    /// Of those, the ones that landed something.
    public var banked: Int
    /// Weight loads this drain caused: transitions from evicted to working.
    /// The residency law is checked against this — at most 2 per session in
    /// the first-open sim.
    public var weightLoads: Int
    public var laps: Int
    public var rearms: Int
    /// Whether the drain left the weights resident (a mid-scan bite that ran
    /// out of budget with more work coming) or handed them back.
    public var weightsLeftResident: Bool

    public init(
        stop: FinishingCoolStop = .exhausted,
        looks: Int = 0,
        banked: Int = 0,
        weightLoads: Int = 0,
        laps: Int = 0,
        rearms: Int = 0,
        weightsLeftResident: Bool = false
    ) {
        self.stop = stop
        self.looks = looks
        self.banked = banked
        self.weightLoads = weightLoads
        self.laps = laps
        self.rearms = rearms
        self.weightsLeftResident = weightsLeftResident
    }
}

/// THE ONE WORKER LOOP, generic over every device dependency, so the Mac can
/// run the exact sequencing the phone runs against a scripted thermal story.
///
/// `FinishingCoolLoop` is the wait primitive inside it — the
/// cancellation-honest core from 0a, unchanged — driven with a WORK clock:
/// `now()` is looks-spent, `budgetSeconds` is the look budget, so no bound in
/// here is a wall-second measured on one phone.
///
/// ## The residency lifetime, in one place
///
/// * A look on an evicted describer is a LOAD, counted.
/// * An admission refusal is PRESSURE: the weights go back before the wait,
///   because a hot phone holding 2.9 GB is the jettison the 0813 trace
///   measured.
/// * `budgetSpent` mid-scan keeps the weights resident — the next bite is one
///   scoring commit away, and the evict/reload churn was the cost this
///   design exists to kill.
/// * Every other ending is real idle or teardown, and the weights go back.
///
/// ## The floor tier
///
/// `describerOnFloor` true means the model cannot run at all on this install
/// — no weights, a cached load refusal, a 4 GB device, the simulator. The
/// drain returns `.exhausted` having spent NOTHING: no fetch, no wait, no
/// load. Nothing downstream blocks on it, which is the never-fails contract.
public enum DescribeQueueEngine {

    public static func drain(
        lookBudget: Int,
        configuration: TuningConfiguration,
        keepResidentOnBudgetSpent: Bool = false,
        weightsAlreadyResident: Bool = false,
        isolation: isolated (any Actor)? = #isolation,
        isCancelled: () -> Bool = { Task.isCancelled },
        admits: () -> Bool,
        describerOnFloor: () async -> Bool,
        nextTargets: (Int) async -> [DescribeTarget],
        execute: (DescribeTarget) async -> DescribeLookOutcome,
        cool: (Int) async -> Void,
        releaseWeights: () async -> Void
    ) async -> DescribeDrainOutcome {
        var accounting = DescribeDrainOutcome()
        // Carried between drains by the caller, so a bite that kept the
        // weights warm is not billed a second load by the bite after it —
        // the accounting has to mirror `ModelResidency`, or the ≤2-loads law
        // is checked against a fiction.
        var weightsResident = weightsAlreadyResident
        var onFloor = false

        func evict() async {
            guard weightsResident else { return }
            weightsResident = false
            await releaseWeights()
        }

        let outcome = await FinishingCoolLoop.run(
            enabled: true,
            budgetSeconds: Double(max(0, lookBudget)),
            configuration: configuration,
            now: { Double(accounting.looks) },
            isCancelled: isCancelled,
            admits: admits,
            isWon: { false },
            lap: {
                if await describerOnFloor() {
                    onFloor = true
                    return .exhausted
                }
                let room = max(0, lookBudget - accounting.looks)
                guard room > 0 else { return .budgetSpent }
                let bite = await nextTargets(room)
                guard !bite.isEmpty else { return .exhausted }
                var progressed = false
                for target in bite {
                    if isCancelled() { return .exhausted }
                    guard accounting.looks < lookBudget else {
                        return .budgetSpent
                    }
                    // Asked before EVERY look, not once per lap: the phone
                    // heats mid-bite, and a refusal is pressure — hand the
                    // weights back before waiting on it.
                    guard admits() else {
                        await evict()
                        return .refused
                    }
                    if !weightsResident {
                        weightsResident = true
                        accounting.weightLoads += 1
                    }
                    accounting.looks += 1
                    switch await execute(target) {
                    case .banked:
                        accounting.banked += 1
                        progressed = true
                    case .declined:
                        progressed = true
                    case .skipped:
                        break
                    }
                }
                return progressed ? .progressed : .exhausted
            },
            cool: { attempt in await cool(attempt) }
        )

        accounting.stop = onFloor ? .exhausted : outcome.stop
        accounting.laps = outcome.laps
        accounting.rearms = outcome.rearms

        switch accounting.stop {
        case .budgetSpent where keepResidentOnBudgetSpent:
            // A mid-scan bite: the next grant is one commit away, and evict
            // then reload is the churn this owner exists to end.
            break
        default:
            await evict()
        }
        accounting.weightsLeftResident = weightsResident
        return accounting
    }
}

// MARK: - work-denominated finishing budgets

extension FinishingCoolPolicy {

    /// The finishing stage's budget, in LOOKS.
    ///
    /// `revealFinishingDescribeBudgetSeconds` (420) and
    /// `revealFinishingOpeningBudgetSeconds` (240) were wall-clock measured on
    /// one phone one night; on a faster phone they overspent and on a hot one
    /// they bought nothing. The budget is the work itself.
    ///
    /// IT USED TO BE SPLIT IN TWO — a words share (two attempts per post the
    /// storefront wanted written) and whatever was left for evidence — so
    /// that a slow member walk could not starve the copy. There is no copy to
    /// starve any more, so the split is gone and the stage spends the whole
    /// budget on the only thing it can still buy.
    public static func evidenceLookBudget(
        configuration: TuningConfiguration
    ) -> Int {
        max(0, configuration.revealFinishingLookBudget)
    }
}
