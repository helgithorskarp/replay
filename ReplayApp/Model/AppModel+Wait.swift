import Foundation
import ReplayCore

/// What the wait screen says, and what it may show.
extension AppModel {
    /// How long "Picking up where it left off." stays up.
    private static let resumeLine: Duration = .seconds(4)
    /// Reading the opening's words, in photographs' worth of looking: about
    /// four and a half photographs to a post, each four times the work.
    private static let readingWorth =
        Double(DeviceFeedDefaults.openingPosts) * 4.5 * 4

    /// Every wait starts from nothing. The last one ended on "Finishing your
    /// feed", which is no way to begin a new one.
    func beginWait() {
        waitEstimate = WaitEstimate()
        waitIsFinishing = false
        waitResumedUntil = nil
        waitStories = []
        photographsOnTheGlobe = []
        indexingProgress = nil
        updateWaitLine()
    }

    // MARK: The line

    /// One more photograph has been looked at.
    ///
    /// - Parameter left: how many are still to come, where that is not simply
    ///   what is missing from `total`.
    func noteLooked(done: Int, of total: Int, left: Double? = nil) {
        guard phase == .indexing else { return }
        waitEstimate.looked(
            at: ProcessInfo.processInfo.systemUptime,
            remaining: (left ?? Double(max(0, total - done))) + Self.readingWorth,
            finishing: 2 * rebuildSeconds
        )
        updateWaitLine()
        // It never goes back, even when the work grew, and never says it is
        // finished before it is.
        let fraction = min(0.99, Double(done) / Double(max(1, total)))
        // One redraw a visible step, not one a photograph.
        if fraction >= (indexingProgress ?? 0) + 0.005 { indexingProgress = fraction }
    }

    func updateWaitLine() {
        let line = WaitLine.current(
            isFinishing: waitIsFinishing,
            hasJustResumed: waitResumedUntil.map { $0 > .now } ?? false,
            isWarm: ProcessInfo.processInfo.thermalState.rawValue
                >= ProcessInfo.ThermalState.serious.rawValue,
            isStandingStill: isCoolingDown,
            estimate: waitEstimate
        )
        if line != waitLine { waitLine = line }
    }

    /// The wait was broken off, by a call or by the app being closed, and goes
    /// on from where it was.
    func noteWaitResumed() {
        guard phase == .indexing else { return }
        waitResumedUntil = .now + Self.resumeLine
        updateWaitLine()
        Task { [weak self] in
            try? await Task.sleep(for: Self.resumeLine)
            self?.updateWaitLine()
        }
    }

    /// Somebody is back in front of the wait screen.
    func noteWaitReturned(after away: Duration) {
        guard phase == .indexing else { return }
        waitEstimate.interrupted()
        // A glance at Control Center interrupted nothing.
        if away > .seconds(3), indexingProgress ?? 0 > 0 { noteWaitResumed() }
    }

    // MARK: The stories

    /// Stories the wait screen may tell. Never the ones the feed is likely to
    /// open with: those are met for the first time in the feed.
    var formingPosts: [PostSpec] {
        _ = persistedStateRevision
        return waitStories
    }

    /// Half way through the first chapter, arranges what has been looked at so
    /// the globe has places to go. Runs beside the scan, which does not wait.
    func sketchWaitStories(passGen: Int) async {
        let output = await runPipeline(asWholeFeed: true)
        guard passGen == passGeneration, !Task.isCancelled else { return }
        // A roll where so much is clutter that half of the chapter makes this
        // little needs a longer chapter. Better known now than at the end.
        if output.state.queue.count * 2 < DeviceFeedDefaults.openingPosts {
            chapterFrames += DeviceFeedDefaults.openingFrames
        }
        guard phase == .indexing else { return }
        let stories = WaitStories.tellable(output.state.queue)
        // One photograph of each, read like any other before it is shown.
        let faces = stories.prefix(WaitStories.kept).compactMap { post in
            post.orderedAssetIDs.max {
                (persisted.signals[$0]?.aestheticScore ?? 0)
                    < (persisted.signals[$1]?.aestheticScore ?? 0)
            }
        }
        _ = await read(
            faces.filter { persisted.signals[$0]?.textReadLongestSide == nil },
            width: 1, passGen: passGen
        )
        guard passGen == passGeneration, phase == .indexing else { return }
        waitStories = stories
        publishPersistedState(pageGeometryChanged: false)
    }

    /// Read, and nobody's papers. Asked by the wait screen of every photograph
    /// it is about to put on the globe.
    func isReadAndClear(_ id: String) -> Bool {
        ReadBeforeShow.isCleared(visionSignals[id])
    }

    func noteOnTheGlobe(_ id: String) { photographsOnTheGlobe.insert(id) }

    // MARK: The arrival

    /// The feed is ready. It is put in place behind the wait screen, and the
    /// wait screen dissolves once the first page's photographs are drawn.
    func arrive() {
        hasStableFirstFeed = true
        indexingProgress = nil
        guard phase == .indexing, !posts.isEmpty else {
            phase = posts.isEmpty ? .emptyLibrary : .ready
            return
        }
        drawnPhotographs = []
        // The feed is in its final order now, and a story told from here on
        // could be one of the posts it opens with.
        waitStories = []
        arrivedAt = .now
        isArriving = true
        phase = .ready
        Task { [weak self] in
            // One photograph that will not load does not hold the door.
            try? await Task.sleep(for: .seconds(2.5))
            self?.finishArrival()
        }
    }

    /// A photograph has reached the screen at full quality, or never will.
    func photographWasDrawn(_ id: String) {
        guard isArriving else { return }
        drawnPhotographs.insert(id)
        guard let first = posts.first,
              let page = plannedPages(for: first).first,
              drawnPhotographs.isSuperset(of: page.assetIDs)
        else { return }
        // The number and the line get a moment to come to rest.
        let settled = arrivedAt + .milliseconds(450)
        Task { [weak self] in
            try? await Task.sleep(until: settled, clock: .continuous)
            self?.finishArrival()
        }
    }

    private func finishArrival() {
        guard isArriving else { return }
        isArriving = false
        drawnPhotographs = []
    }
}
