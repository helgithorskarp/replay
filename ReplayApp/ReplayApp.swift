import SwiftUI
import UIKit

/// A `beginBackgroundTask` assertion that ends exactly once, from whichever
/// of the two paths gets there first — the work finishing, or the system
/// expiring it. There was no assertion anywhere in this app before; a
/// backgrounded save simply raced suspension.
@MainActor
private final class BackgroundAssertion {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    init(name: String) {
        // The expiration handler is documented as called on the main thread,
        // which is also where every caller of `end()` lives.
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) {
            [weak self] in self?.end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

@main
struct ReplayApplication: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: AppModel

    @MainActor
    init() {
        let photoLibrary = PhotoLibraryAdapter()
        let model = AppModel(photoLibrary: photoLibrary)
        _model = State(initialValue: model)
        BackgroundIndexing.shared.register(appModel: model)
        // The anchor every other milestone is measured from. First line that
        // can run in our own code — dyld and the bundle's page-in are already
        // behind us, which is a known and stated limit of the number.
        Task { await FirstOpenTrace.shared.mark("launch") }
    }

    var body: some Scene {
        // Of no actor, and it looks nothing up: SwiftUI may ask for it on a thread
        // of its own, and Swift ends the app when a closure of the main actor is
        // called there.
        WindowGroup { @Sendable [model] in
            ReplayWindow(model: model)
        }
        .onChange(of: scenePhase) { previous, phase in
            // Decided on the way back in, before anything is drawn.
            if previous == .background { model.returnToFeed() }
            switch phase {
            case .active:
                Task { await FirstOpenTrace.shared.mark("app.foreground") }
                model.setSceneActive(true)
                // R7-1: the one moment a dead or hung pass gets noticed. A
                // charger-window BG pass killed by this very foregrounding was
                // otherwise never relaunched, and nothing else in a live
                // process restarts an interrupted first index.
                model.ensurePassAlive()
                // They may have been away making room.
                if model.storageIsFull { Task { await model.checkpointNow() } }
                model.playback.enter()
                BackgroundIndexing.shared.scheduleNextPass()
                // Leaving the app let go of the screen; coming back to a wait
                // or a share takes hold of it again.
                UIApplication.shared.isIdleTimerDisabled = model.needsScreen
            case .inactive, .background:
                // Makes an interrupted run legible instead of an unexplained
                // gap between two timestamps — and .inactive is not
                // .background: today's trace needed scene semantics
                // reverse-engineered to tell a control-center swipe from a
                // real exit.
                let name = phase == .inactive ? "app.inactive" : "app.background"
                Task { await FirstOpenTrace.shared.mark(name) }
                model.setSceneActive(false)
                if phase == .background {
                    // Nothing may open over another app's return. The app also
                    // goes inactive for Control Center, and that cancels nothing.
                    model.cancelShare()
                    model.playback.leave()
                } else {
                    model.playback.glance()
                }
                // Auto-lock is the system's business again the moment the app
                // is not on screen.
                UIApplication.shared.isIdleTimerDisabled = false
                // WITH AN ASSERTION AROUND IT. Backgrounding suspends the app
                // as soon as the run loop yields, and this save is an atomic
                // write of the whole index — tens of megabytes on a large
                // roll. Unasserted it was a race the app lost silently, and
                // what it lost was the checkpoint that makes an interrupted
                // pass resumable.
                let assertion = BackgroundAssertion(name: "is.replay.app.checkpoint")
                Task {
                    await model.checkpointNow()
                    // Most of a wait is shorter than the half minute the system
                    // gives an app that is left. When it is used up the assertion
                    // ends itself, and the rest is made on the way back.
                    await model.finishesWait()
                    assertion.end()
                }
            @unknown default:
                break
            }
        }
    }
}

/// What is in the window.
private struct ReplayWindow: View {
    let model: AppModel

    nonisolated init(model: AppModel) { self.model = model }

    var body: some View {
        ReplayRootView()
            .environment(model)
            // The accent, for every control and sheet. The project names
            // its accent colour under a setting Xcode does not read, so
            // the one in the asset catalogue never arrives by itself.
            .tint(ReplayStyle.ink)
            .task {
                #if DEBUG
                // The app that hosts the tests has the same library and defaults as they have,
                // and would write its own pages into them.
                guard NSClassFromString("XCTestCase") == nil else { return }
                #endif
                await model.start()
            }
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didReceiveMemoryWarningNotification
            )) { _ in model.giveMemoryBack() }
            // The wait ends when the phone locks itself, so it does not
            // while the wait screen is up. Afterwards the scan runs behind
            // a reader, and the screen may sleep when they stop reading.
            .onChange(of: model.isWaiting, initial: true) {
                UIApplication.shared.isIdleTimerDisabled = model.needsScreen
            }
            // A clip keeps the screen on by itself. Lying on a table, the phone locks on a
            // photograph too.
            .task(id: model.listening) { await model.listen(to: model.listening) }
            .onChange(of: model.storageIsFull) { if !model.storageIsFull { model.roomCameBack() } }
    }
}
