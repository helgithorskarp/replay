import Foundation
import Testing

@testable import ReplayCore

/// A relaunch may never cost scan state: scored assets are not planned again.
///
/// The priorities are the app's ladder (`AppModel.indexPriority`): manual 5,
/// exclusionsChanged 4, initial 3, libraryChange 2, background 1.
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

    /// Two calls in one turn: `isIndexing` is still false for both, since the pass sets it
    /// a hop later. The second must not make a task, or it would take over the only handle
    /// Start Over and the watchdog have.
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

    /// A stronger reason arriving before the launch starts is carried into it, not dropped
    /// and not given a second task.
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

    /// `requestPhotoPermission` sets `phase = .indexing`, whose `didSet` starts the pass,
    /// and then starts one itself with the same reason. Before the library is read these are
    /// one request, and a pending reason would buy a whole second pass.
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

    /// After the fetch a new change is photographs the running pass will never see, so it
    /// queues behind.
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
        // A different reason is never folded away, fetched or not.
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

    /// A file that did not open says nothing about any photo; treating it as empty would
    /// rescan the whole library.
    @Test
    func aVectorFileThatDidNotOpenCostsNobodyAnything() {
        #expect(ScanStateGuard.vectorsToReadAgain(
            scored: ["a", "b"], hasVector: { _ in false }, sidecarCouldNotBeRead: true
        ).isEmpty)
    }

    /// A missing, empty or holed file plans exactly the photos without a vector, and not
    /// those that failed to read.
    @Test
    func onlyThePhotosWithoutAVectorAreReadAgain() {
        #expect(ScanStateGuard.vectorsToReadAgain(
            scored: ["a", "b", "c"],
            hasVector: { $0 == "a" },
            hasFailed: { $0 == "c" },
            sidecarCouldNotBeRead: false
        ) == ["b"])
        #expect(ScanStateGuard.vectorsToReadAgain(
            scored: ["a", "b"], hasVector: { _ in false }, sidecarCouldNotBeRead: false
        ) == ["a", "b"])
    }

    // MARK: - the heartbeat the hunt was about

    /// A hang detector firing right after launch would mean the heartbeat survived the
    /// previous process. `lastPassHeartbeat` is an in-memory optional that starts nil and
    /// the watchdog's arm is `if let`, so it cannot.
    ///
    /// A source scan rather than a comment, because one added line elsewhere would break it.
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
                " var lastPassHeartbeat: ContinuousClock.Instant?\n"
            ),
            """
            the pass heartbeat is no longer an in-memory optional that starts \
            nil. A heartbeat a new process can inherit is a hang detector that \
            convicts a pass of the previous pass's silence — the mechanism the \
            0821 night went looking for and did not find.
            """
        )
        // Every file that can put a value where a launch would read it back.
        let persistence = try String(
            contentsOf: app.appendingPathComponent("Infrastructure")
                .appendingPathComponent("AppPersistence.swift"),
            encoding: .utf8
        )
        #expect(!persistence.lowercased().contains("heartbeat"))
        #expect(!model.contains("UserDefaults.standard.set(lastPassHeartbeat"))
    }

    /// The trace writes the raw value, so the codes are a contract with every existing trace.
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
