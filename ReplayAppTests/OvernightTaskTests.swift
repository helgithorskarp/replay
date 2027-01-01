import BackgroundTasks
import XCTest
@testable import Replay

/// The overnight task as iOS runs it: the system calls both of its closures, and
/// not on the main thread unless it is told to. Swift ends the app when a closure
/// that belongs to the main actor is called anywhere else, so in the old form this
/// test does not fail, it ends the process.
@MainActor
final class OvernightTaskTests: XCTestCase {
    override func tearDown() async throws { PretendPhone.removeLibraryFile() }

    func testTheAppSurvivesBeingStartedAndStoppedByTheSystem() async throws {
        try await spendTheNight(with: AppModel(photoLibrary: PhotoLibraryAdapter()))
    }

    /// iOS wants the time back while the pass waits for the list of the library, or before there
    /// is a pass, while it is asked what is new. That cannot be called off, and iOS ends an app
    /// that keeps the time.
    func testTheTimeIsGivenBackWhilePhotosIsSilent() async throws {
        for isPrepared in [true, false] { try await spendASilentNight(isPrepared: isPrepared) }
    }

    private func spendASilentNight(isPrepared: Bool) async throws {
        let phone = try PretendPhone()
        phone.access = "all"
        if isPrepared { phone.listing = 40 } else { phone.naming = 40 }
        phone.writeLibrary()
        func makeModel() -> AppModel {
            let model = AppModel(photoLibrary: PhotoLibraryAdapter())
            model.persistence = AppPersistence(root: phone.folder)
            return model
        }
        // There is something to do.
        let before = makeModel()
        before.stateLoaded = true
        before.persisted.checkpoint.lastCompletedAt = .now
        before.persisted.checkpoint.hasDeferredLibraryChange = true
        _ = await before.savePersisted()
        try await spendTheNight(with: makeModel(), stoppedAfter: 2, isPrepared: isPrepared)
    }

    private func spendTheNight(
        with model: AppModel, stoppedAfter time: TimeInterval? = nil, isPrepared: Bool = true
    ) async throws {
        let scheduler = BGTaskScheduler.shared
        let register = #selector(BGTaskScheduler.register(forTaskWithIdentifier:using:launchHandler:))
        let method = try XCTUnwrap(class_getInstanceMethod(type(of: scheduler), register))
        typealias Launch = @convention(block) (BGTask) -> Void
        nonisolated(unsafe) var launch: Launch?
        nonisolated(unsafe) var chosen: DispatchQueue?
        let listens: @convention(block) (AnyObject, NSString, DispatchQueue?, @escaping Launch) -> Bool = {
            chosen = $2
            launch = $3
            return true
        }
        let real = method_setImplementation(method, imp_implementationWithBlock(listens))
        defer { method_setImplementation(method, real) }

        let overnight = BackgroundIndexing()
        overnight.register(appModel: model)

        // `using: nil` means a queue of the system's own.
        let night = PretendNight(on: chosen ?? .global(), stopsAfter: time, isPrepared: isPrepared)
        nonisolated(unsafe) let started = try XCTUnwrap(launch)
        nonisolated(unsafe) let task: BGProcessingTask = night.task
        night.queue.async { started(task) }
        await fulfillment(of: [night.ended], timeout: 20)
        XCTAssertTrue(night.wasStopped, "the closure for running out of time was never called")
    }
}

/// A task nobody can make but the system, with its two ends in our hands. It runs
/// out of time the moment the app has said what to do about that, or so long after the
/// work has begun.
private final class PretendNight: @unchecked Sendable {
    let queue: DispatchQueue
    let ended = XCTestExpectation(description: "the task was given back")
    private(set) var wasStopped = false
    private(set) var task: BGProcessingTask!

    private var ways = 0

    init(on queue: DispatchQueue, stopsAfter time: TimeInterval?, isPrepared: Bool) {
        self.queue = queue
        let kind: AnyClass = objc_allocateClassPair(
            BGProcessingTask.self, "PretendNight\(UUID().uuidString)", 0
        )!
        let expires: @convention(block) (AnyObject, (@convention(block) () -> Void)?) -> Void = {
            [unowned self] _, handler in
            guard let handler, !wasStopped else { return }
            nonisolated(unsafe) let stop = handler
            guard let time else {
                DispatchQueue.global().sync { stop() }
                wasStopped = true
                return
            }
            // The first is for the time before there is a pass.
            ways += 1
            guard ways == (isPrepared ? 2 : 1) else { return }
            DispatchQueue.global().asyncAfter(deadline: .now() + time) { [self] in
                wasStopped = true
                stop()
            }
        }
        let ends: @convention(block) (AnyObject, Bool) -> Void = { [ended] _, _ in ended.fulfill() }
        class_addMethod(
            kind, #selector(setter: BGTask.expirationHandler),
            imp_implementationWithBlock(expires), "v@:@?"
        )
        class_addMethod(
            kind, #selector(BGTask.setTaskCompleted(success:)),
            imp_implementationWithBlock(ends), "v@:B"
        )
        objc_registerClassPair(kind)
        task = (class_createInstance(kind, 0) as! BGProcessingTask)
    }
}
