import Foundation
import ReplayCore

/// Keeping a finished feed up to date without anybody noticing the work.
///
/// Only photographs the index has never read are read. Their posts slip in
/// behind the reader (`VisitOrder.slippingIn`); nothing already in the feed is
/// ranked again, moved or taken away, except when its photographs are gone.
extension AppModel {
    // MARK: What changed

    /// Compares the library with what is known, and catches up if they differ.
    func checkLibrary() {
        guard persisted.checkpoint.lastCompletedAt != nil,
              photoAuthorization == .authorized || photoAuthorization == .limited,
              libraryCheck == nil
        else { return }
        libraryCheck = Task { [weak self] in
            guard let differs = await self?.libraryDiffers(), let self
            else { return }
            guard !Task.isCancelled else { return }
            libraryCheck = nil
            var isOwed = differs || libraryLooksEmpty
                || persisted.checkpoint.hasDeferredLibraryChange
            if !isOwed, hasDeferredFetchWork {
                isOwed = await DeferredFetchGate.shared.reading().isSatisfied
            }
            guard isOwed else { return }
            launchIndex(reason: .libraryChange)
        }
    }

    /// Whether photographs have come or gone since the index was written.
    func libraryDiffers() async -> Bool {
        let known = persisted.assets
        let library = photoLibrary
        // Off the main actor: a hundred thousand of them is a dropped frame.
        return await Task.detached(priority: .utility) {
            await library.assetIdentifiers() != Set(known.map(\.stableID))
        }.value
    }

    /// The system's photo chooser has closed. What was picked is wanted now.
    func selectionMayHaveChanged() {
        photoAuthorization = photoLibrary.authorizationStatus
        cancelPendingLibraryChange()
        if persisted.checkpoint.lastCompletedAt != nil {
            checkLibrary()
        } else if photoLibrary.visibleAssetCount > 0 {
            launchIndex(reason: .initial)
        }
    }

    /// Before the first frame: photographs deleted since the last visit, asked
    /// only of the ones the feed would show. Bounded, because the library can
    /// be slow to answer right after a restart and the feed is not.
    func forgetPhotographsGoneFromTheFeed() async {
        let shown = Set(persisted.feedState.queue.flatMap(\.orderedAssetIDs))
        guard !shown.isEmpty else { return }
        let library = photoLibrary
        let present = await Self.answer(within: .milliseconds(400)) {
            await library.present(among: shown)
        }
        guard let present else { return }
        // None of them at all is a selection that was emptied, or a library
        // that could not be read. Neither is a reason to take a feed apart.
        guard !present.isEmpty else {
            libraryLooksEmpty = photoAuthorization == .limited
                && library.visibleAssetCount == 0
            return
        }
        let gone = shown.subtracting(present)
        guard !gone.isEmpty else { return }
        persisted.assets.removeAll { gone.contains($0.stableID) }
        for id in gone { persisted.signals.removeValue(forKey: id) }
        persisted.checkpoint.scoredAssetIDs.subtract(gone)
        rebuildAssetIndex()
        trimDeletedPhotographs()
        publishPersistedState()
    }

    /// What `question` answers, or nil once `limit` has passed. A fetch cannot
    /// be cancelled, so one that is late is left to finish by itself; a task
    /// group would wait for it.
    static func answer<Value: Sendable>(
        within limit: Duration,
        _ question: @escaping @Sendable () async -> Value
    ) async -> Value? {
        let (answers, first) = AsyncStream.makeStream(of: Value?.self)
        let asking = Task { first.yield(await question()) }
        let clock = Task {
            try? await Task.sleep(for: limit)
            first.yield(nil)
        }
        defer {
            asking.cancel()
            clock.cancel()
        }
        for await answer in answers { return answer }
        return nil
    }

    /// Takes photographs that no longer exist out of their posts, and a post
    /// with too little left out of the feed. The post on screen waits until
    /// the reader has left it.
    func trimDeletedPhotographs() {
        let held = heldDeletedPostID
        let known = assetsByStableID
        persisted.feedState.queue = persisted.feedState.queue.compactMap { post in
            let gone = Set(post.orderedAssetIDs.filter { known[$0] == nil })
            guard !gone.isEmpty, post.id != held else { return post }
            return post.removing(
                gone, assets: known, deviceTimeZone: .current,
                configuration: Self.pipelineConfiguration
            )
        }
    }

    /// The post on screen, which keeps what it shows until the page is turned.
    var heldDeletedPostID: String? { isSceneActive ? onScreenPostID : nil }

    /// The page was turned away from a post whose photographs may be gone.
    func letGoOfDeletedPost(_ id: String?) {
        guard let post = persisted.feedState.queue.first(where: { $0.id == id })
        else { return }
        if PersonalDocument.removed(
            from: [post], signals: persisted.signals
        ).isEmpty {
            removePapers()
            saveSoon()
            return
        }
        guard post.orderedAssetIDs.contains(where: { assetsByStableID[$0] == nil })
        else { return }
        trimDeletedPhotographs()
        publishPersistedState()
        saveSoon()
    }

    /// Photographs no post may be made of: they could not be read at all.
    ///
    /// One that was read before and would not load just now is not among them.
    /// Its post stays, and shows it again when it can.
    var unavailableAssetIDs: Set<String> {
        Set(persisted.ioFailureReasons.keys.filter {
            persisted.signals[$0] == nil
        })
    }

    // MARK: Reading them

    /// How many new photographs to read before the first of their posts is
    /// offered, when there are many. Each later round waits for four times as
    /// many, so a thousand photographs cost three rankings and not thirty.
    private static let firstRound = 96
    /// Below this an empty feed says it is looking, in a line; above it the
    /// wait is long enough to be shown as one.
    private static let worthAWaitScreen = 24

    /// The pass behind a finished feed. `isOwed` says an earlier one read
    /// photographs whose posts never got in.
    func catchUp(reason: IndexReason, passGen: Int, isOwed: Bool) async {
        persisted.checkpoint.hasDeferredLibraryChange = true
        startPassWatchdogIfNeeded()
        defer {
            indexingProgress = nil
            isLookingAtPhotos = false
        }
        if savedFeedIsRetired {
            guard await remakeFeed(passGen: passGen) else { return }
        }
        let startingIDs = Set(persisted.feedState.queue.map(\.id))
        let waitingInCloud = deferredAssetCount
        let pending = photographsToRead()
        publishPersistedState()

        let asked = reason == .manual || reason == .exclusionsChanged
        if !pending.isEmpty || isOwed || asked {
            if posts.isEmpty, !pending.isEmpty {
                if pending.count >= Self.worthAWaitScreen {
                    phase = .indexing
                } else {
                    isLookingAtPhotos = true
                }
            }
            guard await read(
                pending, startingIDs: startingIDs, passGen: passGen
            ) else { return }
            if deferredAssetCount < waitingInCloud, deferredDraftIsLive {
                await redraftUnread()
            }
        }
        if await passShouldLeave(passGen: passGen, at: "catchUp") { return }
        persisted.checkpoint.hasDeferredLibraryChange = false
        persisted.checkpoint.unrankedAssetIDs = nil
        completePass()
        let values: [String: Double] = [
            "read": Double(pending.count),
            "added": Double(
                persisted.feedState.queue.lazy
                    .filter { !startingIDs.contains($0.id) }.count
            ),
            "queue": Double(persisted.feedState.queue.count),
        ]
        await FirstOpenTrace.shared.mark("catchup.done", values)
        await savePersisted()
        await finishOldReadings(passGen: passGen)
    }

    /// Facts older photographs still lack because their originals were in
    /// iCloud when they were read. The feed does not wait for them: they count
    /// the next time it is ranked, except that somebody's papers go now.
    private func finishOldReadings(passGen: Int) async {
        var headers: [String: Bool] = [:]
        await backfillCameraHeaders(into: &headers)
        applyCameraMetadataUpdates(&headers)
        await backfillTextReads()
        if await passShouldLeave(passGen: passGen, at: "catchUp.old") { return }
        removePapers()
        await savePersisted()
    }

    /// Takes out every post that turned out to show somebody's papers, except
    /// one that is on screen, which goes when the page is turned.
    private func removePapers() {
        let queue = persisted.feedState.queue
        let kept = Set(PersonalDocument.removed(
            from: queue, signals: persisted.signals
        ).map(\.id)).union([heldDeletedPostID].compactMap { $0 })
        guard kept.count < queue.count else { return }
        setQueue(queue.filter { kept.contains($0.id) })
        publishPersistedState()
    }

    /// A finished feed's old readings give way to whatever is asked for next.
    var oldReadingsShouldYield: Bool {
        persisted.checkpoint.lastCompletedAt != nil && pendingIndexReason != nil
    }

    /// Unread photographs worth reading, newest first.
    private func photographsToRead() -> [AssetRecord] {
        MetadataPrefilter.run(
            assets: persisted.assets,
            exclusions: MetadataExclusions(feedState: persisted.feedState),
            configuration: Self.pipelineConfiguration
        ).includedAssets
            .filter { !persisted.checkpoint.scoredAssetIDs.contains($0.stableID) }
            .sorted {
                ($0.creationDate, $0.stableID) > ($1.creationDate, $1.stableID)
            }
    }

    /// Reads them two at a time and ranks what they make. False when the pass
    /// was abandoned; what it read is kept and the next one carries on.
    private func read(
        _ pending: [AssetRecord], startingIDs: Set<String>, passGen: Int
    ) async -> Bool {
        var headers: [String: Bool] = [:]
        var nextRound = Self.firstRound
        var readCount = 0
        let newAssetIDs = Set(pending.map(\.stableID))
            .union(persisted.checkpoint.unrankedAssetIDs ?? [])
        persisted.checkpoint.unrankedAssetIDs = newAssetIDs
        let network = indexingAllowsNetworkFetch
        let width = phase == .indexing
            ? DeviceFeedDefaults.visionScoringWidth
            : DeviceFeedDefaults.visionScoringWidthSettled
        var waiting = pending.makeIterator()
        var sequence = 0

        let finished = await withTaskGroup(of: ScoredAsset.self) { group in
            @MainActor func dispatch() -> Bool {
                guard let record = waiting.next() else { return false }
                let order = sequence
                sequence += 1
                let library = photoLibrary
                let scorer = vision
                let probes = Self.headerIsUnread(record)
                group.addTask {
                    await AppModel.scoreAsset(
                        sequence: order,
                        record: record,
                        prefetched: nil,
                        photoLibrary: library,
                        vision: scorer,
                        allowNetworkFetch: network,
                        probeProvenance: probes,
                        upgradeTextInline: true
                    )
                }
                return true
            }
            for _ in 0..<width where !dispatch() { break }
            while let result = await group.next() {
                guard !Task.isCancelled, passGen == passGeneration,
                      !result.wasCancelled
                else {
                    group.cancelAll()
                    return false
                }
                if let hasMake = result.hasCameraMake {
                    headers[result.assetID] = hasMake
                }
                if let savedFromWeb = result.savedFromWeb {
                    stagedSavedFromWeb[result.assetID] = savedFromWeb
                }
                await keep(result, cameraMetadataUpdates: headers)
                readCount += 1
                if phase == .indexing {
                    indexingProgress = min(
                        0.99, Double(readCount) / Double(pending.count)
                    )
                }
                if readCount == nextRound, readCount < pending.count {
                    nextRound *= 4
                    applyCameraMetadataUpdates(&headers)
                    let output = await runPipeline(libraryIsRead: false)
                    guard passGen == passGeneration else { return false }
                    apply(output, placing: slippingIn(
                        startingIDs: startingIDs, newAssetIDs: newAssetIDs
                    ))
                    await savePersisted()
                }
                _ = dispatch()
            }
            return true
        }
        // Before any way out: a photograph with its labels and without its
        // provenance would be ranked as if nobody had asked.
        applyCameraMetadataUpdates(&headers)
        if await passShouldLeave(passGen: passGen, at: "catchUp.read") {
            return false
        }
        guard finished else {
            await savePersisted()
            return false
        }
        let output = await runPipeline()
        guard passGen == passGeneration else { return false }
        apply(output, placing: slippingIn(
            startingIDs: startingIDs, newAssetIDs: newAssetIDs
        ))
        return true
    }

    // MARK: Putting their posts in

    /// How a finished run's posts join the feed somebody is holding.
    func slippingIn(
        startingIDs: Set<String>, newAssetIDs: Set<String> = []
    ) -> ([PostSpec], [PostSpec]) -> [PostSpec] {
        { [self] result, current in
            let readAt = VisitOrder.readDates(
                queue: current,
                tellingHistory: persisted.feedState.tellingHistory
            )
            return VisitOrder.slippingIn(
                result,
                into: current,
                startingIDs: startingIDs,
                visibleID: readerIsAtTheEnd
                    ? current.last?.id
                    : onScreenPostID ?? UserDefaults.standard
                        .string(forKey: Self.resumePostIDDefaultsKey),
                newAssetIDs: newAssetIDs,
                // As many as have left. An empty feed takes what there is.
                others: current.isEmpty
                    ? result.count
                    : (feedLength ?? current.count) - current.count,
                isUnread: { readAt[$0.id] == nil }
            )
        }
    }

    /// An update has changed the rules, so the whole feed is made again from
    /// what is already known about the photographs, and shown when it is done.
    private func remakeFeed(passGen: Int) async -> Bool {
        let output = await runPipeline()
        if await passShouldLeave(passGen: passGen, at: "remake") { return false }
        apply(output)
        hasStableFirstFeed = true
        // In the order of a new visit whatever the hour: there is no old place
        // in a new feed to go back to.
        beginVisit(lastVisitAt: lastActiveAt)
        phase = posts.isEmpty ? .emptyLibrary : .ready
        await savePersisted()
        return true
    }

    /// Photographs came down from iCloud after the feed was finished without
    /// them. While nobody is looking, everything unread is ranked once more
    /// with all of them; what was read stays as it was.
    private func redraftUnread() async {
        guard !isSceneActive else { return }
        let queue = persisted.feedState.queue
        let readAt = VisitOrder.readDates(
            queue: queue, tellingHistory: persisted.feedState.tellingHistory
        )
        let place = UserDefaults.standard
            .string(forKey: Self.resumePostIDDefaultsKey)
        let kept = queue.filter { readAt[$0.id] != nil || $0.id == place }
        let output = await runPipeline(around: kept)
        // Somebody came back while it worked. They keep the feed they have,
        // which already holds the new photographs.
        guard !isSceneActive, !Task.isCancelled else { return }
        let keptIDs = Set(kept.map(\.id))
        apply(output) { result, _ in
            result.filter { !keptIDs.contains($0.id) }
                + result.filter { keptIDs.contains($0.id) }
        }
    }
}
