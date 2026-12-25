import BackgroundTasks
import XCTest
@testable import Replay

/// The overnight task as iOS runs it: the system calls both of its closures, and
/// not on the main thread unless it is told to. Swift ends the app when a closure
/// that belongs to the main actor is called anywhere else, so in the old form this
/// test does not fail, it ends the process.
@MainActor
final class OvernightTaskTests: XCTestCase {

    func testTheAppSurvivesBeingStartedAndStoppedByTheSystem() async throws {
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
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        overnight.register(appModel: model)

        // `using: nil` means a queue of the system's own.
        let night = PretendNight(on: chosen ?? .global())
        nonisolated(unsafe) let started = try XCTUnwrap(launch)
        nonisolated(unsafe) let task: BGProcessingTask = night.task
        night.queue.async { started(task) }
        await fulfillment(of: [night.ended], timeout: 20)
        XCTAssertTrue(night.wasStopped, "the closure for running out of time was never called")
    }
}

/// A task nobody can make but the system, with its two ends in our hands. It runs
/// out of time the moment the app has said what to do about that.
private final class PretendNight: @unchecked Sendable {
    let queue: DispatchQueue
    let ended = XCTestExpectation(description: "the task was given back")
    private(set) var wasStopped = false
    private(set) var task: BGProcessingTask!

    init(on queue: DispatchQueue) {
        self.queue = queue
        let kind: AnyClass = objc_allocateClassPair(
            BGProcessingTask.self, "PretendNight\(UUID().uuidString)", 0
        )!
        let expires: @convention(block) (AnyObject, (@convention(block) () -> Void)?) -> Void = {
            [unowned self] _, handler in
            guard let handler, !wasStopped else { return }
            nonisolated(unsafe) let stop = handler
            DispatchQueue.global().sync { stop() }
            wasStopped = true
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
