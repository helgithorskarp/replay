import CoreGraphics
import Foundation
import ReplayCore

/// Looking at photographs, several at a time.
extension AppModel {
    /// Why a run through the photographs stopped before the end.
    enum PassInterruption { case atBoundary, workerCancelled, demoteAfterReveal }

    /// Four lanes while somebody is waiting, two once they are reading: then
    /// the scroll owns the main thread and the phone's warmth. Asked at every
    /// dispatch, so a scan narrows itself the moment the feed opens. One on a
    /// phone that is hot or saving power.
    var scoringWidth: Int {
        ScanPace.width(
            full: phase == .indexing
                ? DeviceFeedDefaults.visionScoringWidth
                : DeviceFeedDefaults.visionScoringWidthSettled,
            isHot: ProcessInfo.processInfo.isHot,
            isSavingPower: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
    }

    /// Looks at the photographs in `pendingIDs`, in that order.
    ///
    /// THE PASS RUNS WIDE AND COMMITS NARROW. Everything from pixels to
    /// verdicts is a pure function of one photograph and runs off the main
    /// actor, `scoringWidth` at once. Everything that touches state runs here,
    /// strictly in the order it was asked for, out of a reorder buffer: what is
    /// on disk after a kill is always a prefix of the plan, and the same roll
    /// always makes the same feed.
    ///
    /// Images are fetched a little ahead of the lanes. That window is also the
    /// memory budget: at most `scoringWidth` + 8 of them exist at once, at one
    /// to three megabytes each.
    ///
    /// - Parameter readsHeaders: whether to open each original for its camera
    ///   header. Slow, so the wait does without (`rebuiltFeed` asks for
    ///   the few that matter).
    /// - Parameter afterEach: called with the number looked at so far. It may
    ///   rebuild the feed, and may end the scan.
    func look(
        at pendingIDs: [String],
        readsHeaders: Bool,
        passGen: Int,
        afterEach: (Int) async -> PassInterruption?
    ) async -> PassInterruption? {
        let library = photoLibrary
        let scorer = vision
        var prefetched: [String: Task<(String, CGImage)?, Never>] = [:]
        @MainActor func prefetch(from index: Int) {
            for id in pendingIDs[index..<min(index + scoringWidth + 8, pendingIDs.count)]
            where prefetched[id] == nil && assetsByStableID[id]?.mediaType != .video {
                let network = mayStillFetch()
                prefetched[id] = Task.detached(priority: .utility) {
                    await library.localCGImage(assetID: id, allowNetwork: network)
                }
            }
        }

        var buffer = PlanOrderBuffer<ScoredAsset>()
        var cursor = 0
        var dispatched = 0
        var completed = 0
        var interruption: PassInterruption?

        await withTaskGroup(of: ScoredAsset.self) { group in
            var inFlight = 0

            @MainActor func dispatchNext() -> Bool {
                while cursor < pendingIDs.count {
                    let index = cursor
                    cursor += 1
                    let id = pendingIDs[index]
                    guard !persisted.checkpoint.scoredAssetIDs.contains(id),
                          let record = assetsByStableID[id]
                    else { continue }
                    prefetch(from: index)
                    // Keyed on the order of dispatch, not the place in the
                    // plan: a skipped photograph would be a hole nothing could
                    // ever cross.
                    let sequence = dispatched
                    dispatched += 1
                    let pixels = record.mediaType == .video
                        ? nil : prefetched.removeValue(forKey: id)
                    let probes = Self.headerIsUnread(record)
                        && stagedCameraHeaders[id] == nil
                    let network = mayStillFetch()
                    group.addTask {
                        await AppModel.scoreAsset(
                            sequence: sequence, record: record, prefetched: pixels,
                            photoLibrary: library, vision: scorer,
                            allowNetworkFetch: network,
                            probeProvenance: probes, readsHeader: readsHeaders
                        )
                    }
                    inFlight += 1
                    return true
                }
                return false
            }

            /// Non-nil means the scan stops here.
            @MainActor func commit(_ result: ScoredAsset) async -> PassInterruption? {
                if Task.isCancelled || passGen != passGeneration { return .atBoundary }
                if result.wasCancelled { return .workerCancelled }
                guard !persisted.checkpoint.scoredAssetIDs.contains(result.assetID)
                else { return nil }
                completed += 1
                // What is known of its origin goes in before its signals do:
                // everything downstream takes a signal to mean "looked at".
                if let hasMake = result.hasCameraMake {
                    stagedCameraHeaders[result.assetID] = hasMake
                }
                if let origin = result.origin {
                    stagedOrigins[result.assetID] = origin
                }
                await keep(result, cameraMetadataUpdates: stagedCameraHeaders)
                // Every 64: enough to see the rate, and whether it falls as
                // the phone heats up, which nothing on a Mac can show.
                if completed.isMultiple(of: 64) {
                    await FirstOpenTrace.shared.mark("asset.progress", [
                        "completed": Double(completed),
                        "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                        "planned": Double(pendingIDs.count),
                        "thermal": Double(ProcessInfo.processInfo.thermalState.rawValue),
                    ])
                }
                return await afterEach(completed)
            }

            while inFlight < scoringWidth, dispatchNext() {}
            while inFlight > 0 {
                await coolDownIfNeeded()
                guard let finished = await group.next() else { break }
                inFlight -= 1
                buffer.insert(finished, at: finished.sequence)
                while let ready = buffer.nextReady() {
                    if let stop = await commit(ready) {
                        interruption = stop
                        break
                    }
                }
                if interruption != nil {
                    // What is thrown away was never written down, so the next
                    // pass looks at it again.
                    buffer.abandon()
                    group.cancelAll()
                    break
                }
                while inFlight < scoringWidth,
                      buffer.count < 2 * scoringWidth,
                      dispatchNext() {}
            }
        }
        prefetched.values.forEach { $0.cancel() }
        return interruption
    }

    /// Writes one scored asset down: in memory, in the vector sidecar and in
    /// the journal that a killed pass resumes from.
    func keep(
        _ result: ScoredAsset, cameraMetadataUpdates: [String: Bool]
    ) async {
        let assetID = result.assetID
        clearedAssetIDs.remove(assetID)
        if let signals = result.signals {
            persisted.signals[assetID] = ReadBeforeShow.keepingWords(
                of: persisted.signals[assetID], in: signals
            )
            persisted.cropHints[assetID] = result.cropHint
            persisted.ioFailureReasons.removeValue(forKey: assetID)
            if !result.fullFeatureVector.isEmpty {
                fullEmbeddings[assetID] = result.fullFeatureVector
                try? await persistence.appendEmbedding(
                    assetID: assetID, vector: result.fullFeatureVector
                )
            }
            if let plate = result.plate {
                plates[assetID] = plate
                try? await persistence.appendPlate(assetID: assetID, plate: plate)
            }
        } else if persisted.signals[assetID] != nil {
            // Asked again only for its vector, and it is in iCloud today. What
            // was seen in it is still true, and so is the post it is in.
            persisted.ioFailureReasons[assetID] =
                result.failureReason ?? Self.deferredFetchReason
        } else {
            persisted.cropHints.removeValue(forKey: assetID)
            fullEmbeddings.removeValue(forKey: assetID)
            plates.removeValue(forKey: assetID)
            // Why it could not be looked at decides how it heals: something
            // went wrong and it is tried again, or its pixels are in iCloud
            // and it waits for the pass that may fetch them.
            persisted.ioFailureReasons[assetID] =
                result.failureReason ?? Self.deferredFetchReason
        }
        persisted.checkpoint.scoredAssetIDs.insert(assetID)
        notePassHeartbeat()
        do {
            try await persistence.appendVisionCheckpoint(
                assetID: assetID,
                signal: persisted.signals[assetID],
                cropHint: persisted.cropHints[assetID],
                failureReason: persisted.ioFailureReasons[assetID],
                hasCameraMake: cameraMetadataUpdates[assetID],
                origin: stagedOrigins[assetID]
            )
        } catch {
            // Said now and not at the end: this is the progress being lost.
            if Self.isOutOfRoom(error), !storageIsFull { storageIsFull = true }
        }
        // Worker seconds, not wall clock: divided by the length of the pass
        // they give the width the phone really achieved.
        await StageProfiler.shared.record(
            "app.vision", duration: result.visionDuration, itemCount: 1
        )
    }

    /// Looks at the rest of the library behind the reader. The feed is rebuilt
    /// now and then on the way, and only ever gets longer.
    func lookAtTheRest(_ pendingIDs: [String], passGen: Int) async -> PassInterruption? {
        var nextRerunAt = PassRerunSchedule.first
        return await look(at: pendingIDs, readsHeaders: true, passGen: passGen) { completed in
            noteLooked(done: completed, of: pendingIDs.count)
            // One rebuild for each time the reader runs out, however long the
            // thumb rests at the end.
            guard PassRerunSchedule.shouldRerun(
                completed: completed, nextRerunAt: nextRerunAt,
                readerPressure: readerStarvedAt > lastRerunStartedAt
            ) else { return nil }
            nextRerunAt = PassRerunSchedule.advanced(
                nextRerunAt: nextRerunAt, completed: completed
            )
            lastRerunStartedAt = .now
            await lengthenFeed(passGen: passGen)
            return nil
        }
    }

    /// One rebuild behind the reader. It is only put in place when it gives
    /// them at least as much as they have: half way through a scan a rebuild
    /// can come out shorter, and posts nobody has read yet would vanish from
    /// under a thumb on its way to them.
    ///
    /// - Parameter asWholeFeed: right after the opening, when the first chapter
    ///   is all there is. It holds more posts than it opened with, and they
    ///   only have to be read.
    func lengthenFeed(asWholeFeed: Bool = false, passGen: Int) async {
        await FirstOpenTrace.shared.mark("rerun.start", [
            "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
        ])
        applyCameraMetadataUpdates(&stagedCameraHeaders)
        let depth = persisted.checkpoint.lastCompletedAt == nil
            ? posts.count + Self.pipelineConfiguration.streamingRevealReaderMargin
            : Int.max
        guard let output = await rebuiltFeed(
            readingThrough: depth, asWholeFeed: asWholeFeed, passGen: passGen
        ) else { return }
        let isLonger = clearedDepth(of: output.state.queue) >= posts.count
        if isLonger { apply(output) }
        await savePersisted()
        await FirstOpenTrace.shared.mark("rerun.done", [
            "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
            "queue": Double(output.state.queue.count),
            "gen": Double(queueGeneration),
            "published": Double(posts.count),
            "kept": isLonger ? 1 : 0,
        ])
    }

    /// Ends a pass that was interrupted.
    func leave(_ stop: PassInterruption, passGen: Int) async {
        await FirstOpenTrace.shared.mark(
            stop == .demoteAfterReveal ? "pass.demote" : "pass.cancelled",
            [
                "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                "abandoned": passGen != passGeneration ? 1 : 0,
            ]
        )
        // A pass that was replaced must not write over its replacement.
        guard passGen == passGeneration else { return }
        await savePersisted()
        // The same work, from the same place, at a lower priority.
        if stop == .demoteAfterReveal { retainPendingIndexReason(.initial) }
    }
}
