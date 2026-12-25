import Foundation

// A relaunch may never cost scan state.
//
// These are the two decisions that keep a scored asset scored, in Core so a Mac
// can test them: whether a launch is a new pass or a duplicate of one in
// flight, and whether an arm that would re-plan the library is a migration or a
// load failure that looks like one.

// MARK: - one launch per turn

/// Whether this `launchIndex` is a pass or a duplicate.
///
/// `isIndexing` is set by the pass itself, one actor hop after its task is
/// created, so two calls in one synchronous turn both read `false` and both
/// create a task. The second meets the guard and returns, but `indexTask` then
/// points at it, so Start Over's drain and the watchdog cancel a finished task
/// and never touch the running pass. The gate covers a launch that has been
/// created and has not yet entered the pass.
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
    /// The in-flight question is asked first because it is narrower: a task
    /// exists, and the only choice is which reason it carries.
    ///
    /// The same request twice is one request, but only before the fetch. A library
    /// change arriving after it names a photo the running pass will never see, so
    /// it is queued behind the pass.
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

/// Every arm that can grow the plan, named, so a trace can say which of them
/// did it.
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

/// Whether an arm that would re-plan the library is allowed to.
public enum ScanStateGuard {

    /// Scored photos whose vector is not in the sidecar, to be read again once.
    ///
    /// "Its record was lost in a write that was cut short", "it was scored
    /// before the sidecar existed" and "the file did not open this launch" are
    /// the same observation, a photo with no vector. The first two are worth one
    /// reading. The third would read the whole roll again on every launch, for
    /// ever, so a file that could not be read costs nobody anything: the photos
    /// keep their compact prints until a launch that can read it.
    ///
    /// A fact about the file and not a share of the roll, so it holds for three
    /// hundred photos and for fifteen thousand.
    public static func vectorsToReadAgain(
        scored: some Sequence<String>,
        hasVector: (String) -> Bool,
        hasFailed: (String) -> Bool = { _ in false },
        sidecarCouldNotBeRead: Bool
    ) -> Set<String> {
        guard !sidecarCouldNotBeRead else { return [] }
        return Set(scored.filter { !hasVector($0) && !hasFailed($0) })
    }
}
