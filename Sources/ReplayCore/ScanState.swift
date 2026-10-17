import Foundation

// A RELAUNCH MAY NEVER COST SCAN STATE.
//
// The 0821 forensics went hunting for a watchdog that stole a scored roll and
// found something quieter and worse: nothing in the app could say why a plan
// had grown. A launch that ran twice, a sidecar that failed to load, a
// migration arm that subtracted two and a half thousand assets from the
// checkpoint — all three look identical from outside, and all three end the
// same way, with the owner watching "2,564 out of 2,614" for a second time.
//
// This file is the two decisions that keep a scored asset scored, in Core so a
// Mac can drive them: whether a launch is a NEW pass or a duplicate of one
// already in flight, and whether an arm that would re-plan the roll is a
// migration or a load failure wearing one's clothes.

// MARK: - one launch per turn

/// WHETHER THIS `launchIndex` IS A PASS OR A DUPLICATE.
///
/// `isIndexing` is set by the pass ITSELF, one actor hop after the task that
/// runs it is created — so two calls in the same synchronous turn both read
/// `false` and both create a task. It happens on the ordinary paths: the
/// intro's grant sets `phase = .indexing`, whose `didSet` starts a pass, and
/// then the grant starts one itself; a cold launch races `start()` against the
/// scene going active.
///
/// The second task is not harmless. Whichever one enters `indexLibrary` second
/// meets the `!isIndexing` guard and returns — but the model's `indexTask`
/// points at THAT one, so Start Over's drain and the watchdog's abandonment
/// both cancel a corpse and never touch the pass that is actually running.
/// The two mechanisms that exist to stop a pass are defeated by an ordinary
/// double tap.
///
/// The gate is stated over a launch that has been CREATED but has not yet
/// entered the pass, which is exactly the window `isIndexing` cannot see.
public enum PassLaunchGate {

    /// What the caller should do with an incoming launch.
    public enum Decision: Equatable, Sendable {
        /// Nothing is in flight and no pass is running: create the pass.
        case start
        /// A launch is in flight that has not entered the pass yet, and this
        /// reason outranks it — raise it and let the existing task carry it.
        case raiseInFlight
        /// A launch is in flight and this reason does not outrank it: drop it.
        case alreadyInFlight
        /// The running pass is already serving this exact request: same
        /// reason, and it has not yet looked at the library, so whatever
        /// prompted this launch is inside the picture it is about to draw.
        case alreadyServedByRunningPass
        /// A pass is running and could not have folded this in. The reason
        /// goes to the pass's tail, which is where a continuation has always
        /// been decided.
        case queueBehindRunningPass
    }

    /// - Parameters:
    ///   - passIsRunning: a pass has entered `indexLibrary` and not left.
    ///   - runningPriority: the reason that pass is serving, if one is.
    ///   - runningPassHasReadTheLibrary: the running pass has completed its
    ///     metadata fetch — the moment it fixes its picture of the roll, and
    ///     therefore the moment an identical request stops being redundant.
    ///   - inFlightPriority: the reason of a launch created but not yet
    ///     entered, or nil when there is none.
    ///   - incomingPriority: the reason asking now.
    ///
    /// The in-flight question is asked FIRST because it is the narrower one:
    /// a task exists, and the only choice is whether it carries this reason or
    /// the one it was made with.
    ///
    /// THE SAME REQUEST TWICE IS ONE REQUEST — but only before the fetch.
    /// "Start the first pass", asked twice in a turn, is answered by the pass
    /// already starting; a library change arriving after the fetch is a photo
    /// the running pass will never see, and queueing that behind it is the
    /// whole reason the tail can relaunch at all.
    public static func decide(
        passIsRunning: Bool,
        runningPriority: Int?,
        runningPassHasReadTheLibrary: Bool,
        inFlightPriority: Int?,
        incomingPriority: Int
    ) -> Decision {
        if let inFlightPriority {
            return incomingPriority > inFlightPriority
                ? .raiseInFlight
                : .alreadyInFlight
        }
        guard passIsRunning else { return .start }
        if incomingPriority == runningPriority, !runningPassHasReadTheLibrary {
            return .alreadyServedByRunningPass
        }
        return .queueBehindRunningPass
    }
}

// MARK: - what may re-plan a scored roll

/// EVERY ARM THAT CAN GROW THE PLAN, NAMED.
///
/// They ran silently: the trace showed a plan with 2,564 pending against a
/// checkpoint that had loaded 2,564 scored, and nothing in between said which
/// of five subtractions had done it. A number that can only be explained by
/// reading the source is not an instrument.
public enum PlanGrowthCause: Int, Sendable, CaseIterable {
    /// Assets whose pixels are in iCloud, released by a pass that earned the
    /// network.
    case deferredRelease = 0
    /// A user-asked rebuild retrying every I/O failure.
    case ioRetryManual = 1
    /// The bounded per-pass trickle of offline failures.
    case ioRetryTrickle = 2
    /// Signals scored before text geometry existed.
    case legacyVisionGeometry = 3
    /// Signals with no full-fidelity embedding in the sidecar.
    case missingEmbedding = 4
}

/// WHETHER AN ARM THAT WOULD RE-PLAN THE ROLL IS ALLOWED TO.
public enum ScanStateGuard {

    /// The embedding-sidecar migration, and the load failure that wears its
    /// clothes.
    ///
    /// `fullEmbeddings` is read once per process from a standalone sidecar
    /// file. Per asset, "this signal predates the sidecar" and "the sidecar
    /// did not load this launch" are the same observation — a signal with no
    /// vector — and the arm subtracts it from `scoredAssetIDs` either way. So
    /// one unreadable file re-plans the entire roll, on every launch, for
    /// ever: the worst failure this app has, arrived at silently.
    ///
    /// The discriminator is not a threshold and not a fraction of the roll —
    /// it is a FACT about the file. A sidecar that is absent has nothing to
    /// migrate from and the arm is a genuine v4 migration. A sidecar that
    /// EXISTS and yielded nothing is a read that failed, and a failed read may
    /// not cost anybody their scan.
    ///
    /// - Parameters:
    ///   - sidecarExists: the embeddings file is on disk.
    ///   - loadedVectorCount: how many vectors came out of it.
    public static func embeddingRescoreIsMigration(
        sidecarExists: Bool,
        loadedVectorCount: Int
    ) -> Bool {
        !(sidecarExists && loadedVectorCount == 0)
    }
}
