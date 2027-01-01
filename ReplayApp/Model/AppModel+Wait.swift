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

    /// Every wait starts from nothing, so that none opens on the line the last one
    /// ended with.
    func beginWait() {
        waitEstimate = WaitEstimate()
        waitIsFinishing = false
        waitSaidFinishing = false
        waitedForTheFirst = 0
        openingPhotographs = []
        waitResumedUntil = nil
        waitStories = []
        sketchWorth = [:]
        photographsOnTheGlobe = []
        photographsKeptOffTheGlobe = []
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
        // Nothing more has to be looked at, but thirty photographs still to be read
        // are not a moment yet. Eight are.
        if waitIsFinishing, !waitSaidFinishing,
           unread(among: openingPhotographs).count <= 8 {
            waitSaidFinishing = true
            Task { await FirstOpenTrace.shared.mark("wait.moment") }
        }
        // Nobody is slow for that.
        let photosIsSilent = photosIsSilent(.seconds(15))
        if photosIsSilent { waitEstimate.interrupted() }
        let line = WaitLine.current(
            isFinishing: waitSaidFinishing,
            hasJustResumed: waitResumedUntil.map { $0 > .now } ?? false,
            isWarm: PhoneState.isHot,
            isStandingStill: isCoolingDown,
            photosIsSilent: photosIsSilent,
            estimate: waitEstimate
        )
        #if DEBUG
        if line != waitLine {
            Task { await FirstOpenTrace.shared.mark("wait.line", text: ["line": line.text]) }
        }
        #endif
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

    /// Returns when nobody is waiting any more, or is back in front of the wait.
    func finishesWait() async {
        while phase == .indexing, !isSceneActive, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    // MARK: The stories

    /// Stories the wait screen may tell. Never the ones the feed is likely to
    /// open with: those are met for the first time in the feed.
    var formingPosts: [PostSpec] {
        _ = persistedStateRevision
        return waitStories
    }

    /// Gives the globe places to go, as soon as there is a sketch to choose them
    /// from, and again when it has told nearly all of them. Runs beside the scan,
    /// which does not wait.
    ///
    /// What has been read costs nobody any time. It is never given up for a story
    /// that still has to be, and joins the others whenever it turns up: once the
    /// feed is being finished nothing more is read for the globe.
    func beginWaitStories(with queue: [PostSpec], passGen: Int) {
        guard phase == .indexing else { return }
        // No feed is up, and the earth tells of this one. What was heard before it was arranged
        // it has judged.
        picturesInDoubt.takeOver(queue.flatMap(\.orderedAssetIDs), intoLatest: false)
        // Those that know no place are told last, and so they are read last.
        let unplaced = Set(queue.filter { !hasAPlace($0) }.flatMap(\.orderedAssetIDs))
        func tellable(besides stories: [PostSpec], readFirst: Bool) -> [PostSpec] {
            WaitStories.tellable(
                queue, told: photographsOnTheGlobe.union(stories.flatMap(\.orderedAssetIDs))
            ) {
                gladness(of: $0) - (unplaced.contains($0) ? 10 : 0)
                    + (readFirst && mayOpenOnTheEarth($0) ? 100 : 0)
            }
        }
        var stories = waitStories.filter {
            photographsOnTheGlobe.isDisjoint(with: $0.orderedAssetIDs)
        }
        stories += tellable(besides: stories, readFirst: true).filter(isReadyToBeTold)
        let ready = stories.filter(isReadyToBeTold)
        var asked: [PostSpec] = []
        if !isReadingStories, !waitIsFinishing,
           ready.count(where: hasAPlace) < WaitStories.few {
            asked = tellable(besides: ready, readFirst: false)
            // Enough to tell, and only a place is still worth reading for.
            if ready.count >= WaitStories.few { asked.removeAll { !hasAPlace($0) } }
            if !asked.isEmpty { stories = ready + asked }
        }
        guard !asked.isEmpty || stories != waitStories else { return }
        // Each may be told as soon as it has been read (`isReadAndClear`).
        waitStories = stories
        publishPersistedState(pageGeometryChanged: false)
        guard !asked.isEmpty else { return }
        // One photograph of each, read like any other before it is shown. The wait is not
        // made longer by one that has to come out of iCloud, unless they all have to.
        let faces = asked.compactMap { post in
            let here = post.orderedAssetIDs.filter { !isCopy($0) }
            return (here.isEmpty ? post.orderedAssetIDs : here)
                .max { gladness(of: $0) < gladness(of: $1) }
        }
        isReadingStories = true
        Task {
            defer { isReadingStories = false }
            _ = await read(
                unread(among: faces), width: { 1 },
                isOutdated: {
                    self.waitIsFinishing || self.phase != .indexing || self.isArriving
                },
                passGen: passGen
            )
        }
    }

    /// One with a light is being read, and those without come after it.
    var aPlaceIsComing: Bool {
        isReadingStories && !waitIsFinishing
            && waitStories.contains { hasAPlace($0) && !isReadyToBeTold($0) }
    }

    private func isReadyToBeTold(_ story: PostSpec) -> Bool {
        story.orderedAssetIDs.contains(where: mayOpenOnTheEarth)
    }

    private func hasAPlace(_ story: PostSpec) -> Bool {
        story.orderedAssetIDs.contains {
            assetsByStableID[$0]?.coordinate.map(ReplayGeography.isValid) == true
        }
    }

    /// See `WaitStories.gladness`.
    func gladness(of id: String) -> Double {
        guard let signal = persisted.signals[id] else { return -1 }
        return WaitStories.gladness(
            of: signal, worth: sketchWorth[id],
            isClip: assetsByStableID[id]?.mediaType == .video
        )
    }

    /// The feed will open with the first of these, unless a better arrangement
    /// comes along, and from here on the globe tells none of them.
    func keepOffTheGlobe(theOpeningOf queue: [PostSpec]) {
        guard queue.count > WaitStories.kept * 2 else { return }
        photographsKeptOffTheGlobe = Set(
            queue.prefix(WaitStories.kept).flatMap(\.orderedAssetIDs)
        )
        let left = waitStories.filter(mayBeTold)
        guard left.count < waitStories.count else { return }
        waitStories = left
        publishPersistedState(pageGeometryChanged: false)
    }

    private func mayBeTold(_ story: PostSpec) -> Bool {
        photographsKeptOffTheGlobe.isDisjoint(with: story.orderedAssetIDs)
    }

    /// Read, measured, and nobody's papers. Asked by the wait screen of every
    /// photograph it is about to put on the globe, where it is a page of its own.
    func isReadAndClear(_ id: String) -> Bool {
        ReadBeforeShow.isCleared(visionSignals[id]) && !needsFraming(id)
            && !picturesInDoubt.holdsBack(id)
    }

    func noteOnTheGlobe(_ id: String) { photographsOnTheGlobe.insert(id) }

    /// Whether a photograph on the globe has its pixels, and will not say
    /// "Not downloaded" instead.
    func isDrawn(_ id: String) -> Bool {
        drawnPhotographs.contains(id) && persisted.ioFailureReasons[id] == nil
    }

    /// Everything has been looked at, and the feed is a moment away.
    var isFinishingWait: Bool { waitIsFinishing }

    // MARK: The arrival

    /// The feed is ready. It is put in place behind the earth, which flies to
    /// the first post and opens on it: `Opening.land` calls `land` as the
    /// photograph fills the glass.
    func arrive() {
        hasStableFirstFeed = true
        indexingProgress = nil
        guard phase == .indexing, !posts.isEmpty else {
            phase = posts.isEmpty ? .emptyLibrary : .ready
            return
        }
        drawnPhotographs = []
        isFirstPageDrawn = false
        // The feed is in its final order now, and a story told from here on
        // could be one of the posts it opens with.
        waitStories = []
        isArriving = true
        phase = .ready
        Task { [weak self] in
            // Whatever happens to the picture, nobody is locked out. The clock
            // stands still while nobody is looking.
            var waited = 0.0
            while waited < Self.longestArrival, self?.isArriving == true {
                try? await Task.sleep(for: .seconds(0.25))
                if self?.isSceneActive == true { waited += 0.25 }
            }
            self?.land()
        }
    }

    /// Twice as long as the flight to the first post ever takes.
    static let longestArrival = 4.0

    /// A photograph has reached the screen at full quality, or never will.
    func photographWasDrawn(_ id: String) {
        if !hasDrawnOne {
            hasDrawnOne = true
            Task { await FirstOpenTrace.shared.mark("first.photograph") }
        }
        guard isWaiting else { return }
        drawnPhotographs.insert(id)
        guard isArriving, !isFirstPageDrawn else { return }
        guard let first = posts.first,
              let page = plannedPages(for: first).first,
              drawnPhotographs.isSuperset(of: page.assetIDs)
        else { return }
        isFirstPageDrawn = true
    }

    /// The first post fills the glass. From here on it can be touched and heard.
    func land() {
        guard isArriving else { return }
        let drawn = Double(drawnPhotographs.count)
        Task { await FirstOpenTrace.shared.mark("first.page", ["drawn": drawn]) }
        isArriving = false
        drawnPhotographs = []
        guard let id = onScreenPostID, let post = posts.first(where: { $0.id == id })
        else { return }
        keepReady(postID: id, page: carouselPage(for: id))
        playback.transitionMusic(to: song(for: post, in: posts)?.url)
    }
}
