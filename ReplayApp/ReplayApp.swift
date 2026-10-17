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
        // can run in our own code — dyld and the 536 MB bundle's page-in are
        // already behind us, which is a known and stated limit of the number.
        Task { await FirstOpenTrace.shared.mark("launch") }
    }

    var body: some Scene {
        WindowGroup {
            ReplayRootView()
                .environment(model)
                .task {
                    await model.start()
                }
                // The vision model is by far the largest thing the app can be
                // holding. When the system says it is short, giving that back
                // first is the cheapest way to stay alive — captions simply
                // fall back to templates until it is loaded again.
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: UIApplication.didReceiveMemoryWarningNotification
                    )
                ) { _ in
                    model.releaseVisionModelUnderPressure()
                }
                // A foreground index used to die at auto-lock. The screen
                // going dark is not the user leaving — they put the phone
                // down while it works, which is the posture the loading
                // screen invites — and losing the pass there is the one
                // failure the checkpoint cannot soften, because the next
                // launch restarts on a cold prefetch window. Held only while
                // a pass is actually running.
                // AND ONLY WHILE THEY ARE ACTUALLY WAITING. Most of a pass is
                // no longer spent on the loading screen — the feed now opens
                // from disk and the rest of the roll is indexed behind a reader
                // who is holding a finished feed. Keying the assertion on
                // `isIndexing` alone would hold their screen awake for the
                // whole of that, which is not what the posture above describes.
                .onChange(of: model.isIndexing) { _, indexing in
                    UIApplication.shared.isIdleTimerDisabled =
                        indexing && !model.firstPassComplete
                }
                .onChange(of: model.phase) { _, phase in
                    UIApplication.shared.isIdleTimerDisabled =
                        model.isIndexing && !model.firstPassComplete
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await FirstOpenTrace.shared.mark("app.foreground") }
                model.setSceneActive(true)
                // R7-1: the one moment a dead or hung pass gets noticed. A
                // charger-window BG pass killed by this very foregrounding was
                // otherwise never relaunched, and nothing else in a live
                // process restarts an interrupted first index.
                model.ensurePassAlive()
                model.playback.resume()
                BackgroundIndexing.shared.scheduleNextPass()
                // AND PUT IT BACK. Leaving the app clears the assertion below,
                // but `onChange(of: model.isIndexing)` only fires when the flag
                // MOVES — and it does not move across a leave-and-return. So a
                // reader who checked a message mid-pass came back to a phone
                // that would auto-lock and kill the very pass the assertion
                // exists to protect, and the comment above it described a
                // guarantee the app stopped providing the moment it was
                // backgrounded once.
                UIApplication.shared.isIdleTimerDisabled =
                    model.isIndexing && !model.firstPassComplete
            case .inactive, .background:
                // Makes an interrupted run legible instead of an unexplained
                // gap between two timestamps — and .inactive is not
                // .background: today's trace needed scene semantics
                // reverse-engineered to tell a control-center swipe from a
                // real exit.
                let name = phase == .inactive ? "app.inactive" : "app.background"
                Task { await FirstOpenTrace.shared.mark(name) }
                // R7-2: the describer is 536 MB resident, and a suspended app
                // holding ~750-990 MB is the first thing jetsam reclaims —
                // taking the checkpoint race with it. Evicted, the app
                // suspends at ~250 MB and survives. Only on a real exit:
                // transient .inactive (control center, notification shade)
                // would thrash a half-gigabyte reload.
                if phase == .background {
                    model.releaseVisionModelUnderPressure()
                }
                model.setSceneActive(false)
                model.playback.pause()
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
                    assertion.end()
                }
            @unknown default:
                break
            }
        }
    }
}
