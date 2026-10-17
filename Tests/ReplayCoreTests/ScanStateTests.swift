import Foundation
import Testing

@testable import ReplayCore

/// A RELAUNCH MAY NEVER COST SCAN STATE — the two decisions that enforce it.
///
/// Both were paid for by the 0821 trace off the owner's phone, where three
/// launches loaded a checkpoint with 2,564 scored assets and then planned all
/// 2,564 again. The night was spent hunting a watchdog; the watchdog was
/// innocent. What the trace could not say was that a Start Over had happened,
/// that the pass-starter had run twice in one turn, or which of five
/// subtractions had emptied the checkpoint.
///
/// The priorities here are the App's own ladder (`AppModel.indexPriority`):
/// manual 5, exclusionsChanged 4, initial 3, libraryChange 2, background 1.
@Suite("Scan state")
struct ScanStateTests {

    private enum Reason {
        static let manual = 5
        static let exclusions = 4
        static let initial = 3
        static let libraryChange = 2
        static let background = 1
    }

    // MARK: - one launch per turn

    /// THE DOUBLE LAUNCH, IN ONE TEST. Two calls in the same turn: `isIndexing`
    /// is still false for both, because the pass sets it a hop later. The
    /// second must not make a task — the handle it would take is the only one
    /// Start Over and the watchdog have on the pass that is running.
    @Test
    func aSecondLaunchInTheSameTurnMakesNoSecondPass() {
        let first = PassLaunchGate.decide(
            passIsRunning: false,
            runningPriority: nil,
            runningPassHasReadTheLibrary: false,
            inFlightPriority: nil,
            incomingPriority: Reason.initial
        )
        #expect(first == .start)

        // The caller now holds an in-flight claim at `initial`.
        let second = PassLaunchGate.decide(
            passIsRunning: false,
            runningPriority: nil,
            runningPassHasReadTheLibrary: false,
            inFlightPriority: Reason.initial,
            incomingPriority: Reason.initial
        )
        #expect(second == .alreadyInFlight)
    }

    /// A REASON MAY STILL BE RAISED INTO A LAUNCH THAT HAS NOT STARTED. The
    /// tap that asks for a rebuild by hand arrives one hop after the phase
    /// change that started an ordinary pass; it must be carried, not dropped,
    /// and not answered with a second task.
    @Test
    func aHigherReasonIsRaisedIntoTheLaunchAlreadyMade() {
        #expect(
            PassLaunchGate.decide(
                passIsRunning: false,
                runningPriority: nil,
                runningPassHasReadTheLibrary: false,
                inFlightPriority: Reason.initial,
                incomingPriority: Reason.manual
            ) == .raiseInFlight
        )
    }

    /// THE INTRO'S DOUBLE START. `requestPhotoPermission` sets
    /// `phase = .indexing`, whose `didSet` starts the pass, and then starts
    /// one itself with the same reason. Before the pass has read the library
    /// those are one request — and answering the second by retaining a pending
    /// reason bought a whole second pass on the far side of the first, which
    /// is exactly the first-open time this wave exists to give back.
    @Test
    func theSameRequestBeforeTheFetchIsOneRequest() {
        #expect(
            PassLaunchGate.decide(
                passIsRunning: true,
                runningPriority: Reason.initial,
                runningPassHasReadTheLibrary: false,
                inFlightPriority: nil,
                incomingPriority: Reason.initial
            ) == .alreadyServedByRunningPass
        )
    }

    /// AND AFTER THE FETCH IT IS TWO. The running pass drew its plan against
    /// the roll as it was; a change arriving now is a photograph it will never
    /// see, so it goes to the tail — the behaviour that has always been there,
    /// unchanged by the gate above it.
    @Test
    func aChangeAfterTheFetchStillQueuesBehindThePass() {
        #expect(
            PassLaunchGate.decide(
                passIsRunning: true,
                runningPriority: Reason.initial,
                runningPassHasReadTheLibrary: true,
                inFlightPriority: nil,
                incomingPriority: Reason.initial
            ) == .queueBehindRunningPass
        )
        // A DIFFERENT reason is never folded away, fetch or no fetch: a
        // library change during an initial pass is new photographs, and a
        // manual rebuild is the reader asking for something the running pass
        // is not doing.
        #expect(
            PassLaunchGate.decide(
                passIsRunning: true,
                runningPriority: Reason.initial,
                runningPassHasReadTheLibrary: false,
                inFlightPriority: nil,
                incomingPriority: Reason.libraryChange
            ) == .queueBehindRunningPass
        )
        #expect(
            PassLaunchGate.decide(
                passIsRunning: true,
                runningPriority: Reason.initial,
                runningPassHasReadTheLibrary: false,
                inFlightPriority: nil,
                incomingPriority: Reason.manual
            ) == .queueBehindRunningPass
        )
    }

    // MARK: - what may re-plan a scored roll

    /// THE SIDECAR THAT DID NOT LOAD. A signal with no vector means "scored
    /// before the sidecar existed" on a v4 library and "the file did not read
    /// this launch" on any library — and the arm subtracts it from the
    /// checkpoint either way, which turns one unreadable file into a whole-roll
    /// rescore on every launch for ever.
    @Test
    func anUnreadableSidecarIsNotAMigration() {
        #expect(
            ScanStateGuard.embeddingRescoreIsMigration(
                sidecarExists: true, loadedVectorCount: 0
            ) == false
        )
    }

    /// A LIBRARY SCORED BEFORE THE SIDECAR EXISTED STILL MIGRATES. There is no
    /// file, so there is nothing that could have failed to read, and the
    /// rescore is the upgrade it says it is.
    @Test
    func anAbsentSidecarStillMigrates() {
        #expect(
            ScanStateGuard.embeddingRescoreIsMigration(
                sidecarExists: false, loadedVectorCount: 0
            )
        )
    }

    /// AND A PARTIAL SIDECAR IS ORDINARY WORK. Some assets have vectors and
    /// some do not — a pass interrupted mid-roll, an asset whose read failed —
    /// and those are exactly the ones the arm is for.
    @Test
    func aPartlyFilledSidecarMigrates() {
        #expect(
            ScanStateGuard.embeddingRescoreIsMigration(
                sidecarExists: true, loadedVectorCount: 1
            )
        )
    }

    // MARK: - the heartbeat the hunt was about

    /// THE HYPOTHESIS THAT SENT THE NIGHT WRONG, PINNED SO IT STAYS FALSE.
    ///
    /// A 120-second hang detector firing 0.1 seconds into a process can only
    /// mean one thing, and the one thing it can mean is that the heartbeat
    /// survived the previous process — persisted, or held somewhere a launch
    /// does not clear. So the tree was read for that, and it is not there:
    /// `lastPassHeartbeat` is an in-memory optional that starts nil, the
    /// watchdog's arm is `if let`, and a fresh process therefore cannot
    /// convict anybody of a silence it never heard. (What actually fired was
    /// the ordinary starter under a misleading name — see the App's
    /// `ensurePassAlive`.)
    ///
    /// A scan rather than a comment, because "nothing persists this" is a
    /// property of the whole tree and the cheapest way to break it is to add
    /// a line somewhere else.
    @Test
    func thePassHeartbeatCannotOutliveItsProcess() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let app = root.appendingPathComponent("ReplayApp")
        let model = try String(
            contentsOf: app.appendingPathComponent("AppModel.swift"),
            encoding: .utf8
        )
        #expect(
            model.contains(
                "private var lastPassHeartbeat: ContinuousClock.Instant?"
            ),
            """
            the pass heartbeat is no longer an in-memory optional that starts \
            nil. A heartbeat a new process can inherit is a hang detector that \
            convicts a pass of the previous pass's silence — the mechanism the \
            0821 night went looking for and did not find.
            """
        )
        // Every file that can put a value somewhere a launch would read it
        // back: the snapshot, the journal, the sidecar, the defaults.
        let persistence = try String(
            contentsOf: app.appendingPathComponent("Infrastructure")
                .appendingPathComponent("AppPersistence.swift"),
            encoding: .utf8
        )
        #expect(!persistence.lowercased().contains("heartbeat"))
        #expect(!model.contains("UserDefaults.standard.set(lastPassHeartbeat"))
    }

    /// EVERY ARM THAT CAN GROW THE PLAN HAS A NAME. The trace writes the raw
    /// value, so the codes are a contract with every pull already taken.
    @Test
    func everyPlanGrowthCauseKeepsItsCode() {
        #expect(PlanGrowthCause.deferredRelease.rawValue == 0)
        #expect(PlanGrowthCause.ioRetryManual.rawValue == 1)
        #expect(PlanGrowthCause.ioRetryTrickle.rawValue == 2)
        #expect(PlanGrowthCause.legacyVisionGeometry.rawValue == 3)
        #expect(PlanGrowthCause.missingEmbedding.rawValue == 4)
        #expect(PlanGrowthCause.allCases.count == 5)
    }
}
