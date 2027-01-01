import CoreGraphics
import Foundation
import ReplayCore

/// Looking at photographs, several at a time.
extension AppModel {
    /// Why a run through the photographs stopped before the end.
    enum PassInterruption { case atBoundary, workerCancelled, demoteAfterReveal }

    /// Four lanes while somebody is waiting. Once they are reading the scroll owns the
    /// main thread and the phone's warmth: two, and four only while the page rests, the
    /// phone is cool and the library behind it is not known yet. Asked at every dispatch, so
    /// a scan narrows itself the moment a finger moves. Fewer on a phone that is hot or
    /// saving power (`ScanPace`), unless somebody waits: for their first feed, or at the
    /// end of what has been read of it.
    var scoringWidth: Int {
        let isResting = persisted.checkpoint.lastCompletedAt == nil
            && PhoneState.heat == .nominal && !movesAPage.values.contains { $0() }
        return ScanPace.width(
            full: phase == .indexing || isResting
                ? DeviceFeedDefaults.visionScoringWidth
                : DeviceFeedDefaults.visionScoringWidthSettled,
            isHot: PhoneState.isHot,
            isSavingPower: PhoneState.isSavingPower,
            isWaitedFor: isSceneActive && (phase == .indexing || isAtTheLastReadPost)
        )
    }

    /// The reader has caught up with what may be shown, and there is more. It is asked
    /// several times for every photograph, so it looks at the next post and not at all
    /// of them.
    var isAtTheLastReadPost: Bool {
        let seen = persisted.feedState.streamingReveal?.seenDepth ?? 0
        let queue = persisted.feedState.queue
        return seen < queue.count ? !isCleared(queue[seen]) : isStillMade
    }

    /// The library is looked at for the first time while somebody reads, and every post they
    /// have is one of a longer feed that comes.
    private var isStillMade: Bool {
        persisted.checkpoint.lastCompletedAt == nil && persisted.feedState.streamingReveal?.isOpen == true
    }

    /// The reader has no more posts ahead than are plenty, and there are more: the next ones
    /// are wanted at once.
    var isShortOfPosts: Bool {
        let ready = clearedDepth
        return (ready < persisted.feedState.queue.count || isStillMade) && ready - seenDepth <= Self.readyIsPlenty
    }

    /// How many posts the reader has been to. A finished feed does not count them. There it is
    /// as far as the page they are on.
    private var seenDepth: Int {
        if let reveal = persisted.feedState.streamingReveal { return reveal.seenDepth }
        if readerIsAtTheEnd { return posts.count }
        let queue = persisted.feedState.queue, here = readerPlace(in: queue)
        return queue.firstIndex { $0.id == here }.map { $0 + 1 } ?? 0
    }

    /// The seconds somebody gives a post who may outrun the first feed. Nil if the phone must be spared.
    var hurry: Double? {
        guard feedIsProvisional, isSceneActive, !PhoneState.isHot, !PhoneState.isSavingPower,
              let reveal = persisted.feedState.streamingReveal, reveal.isOpen else { return nil }
        // Not by how many posts are ready: those come to the screen only while they are in a hurry.
        return reveal.pace.seconds(isWaiting: readerIsAtTheEnd).flatMap { $0 < 5 ? $0 : nil }
    }

    /// The app was left in the middle of work it was given to do in front of
    /// somebody. A night's work on the charger is another matter.
    var isLeftAlone: Bool { !isSceneActive && passRunningReason != .background }

    /// The lanes that are left for looking while photographs are being read.
    private var lookingWidth: Int { max(1, scoringWidth - lanesReading) }

    /// Looks at the photographs in `line`, in the order it gives them out.
    ///
    /// Work from pixels to verdicts is pure per photograph and runs off the main
    /// actor, `lookingWidth` at once. Everything that touches state runs here, in
    /// the order asked for, out of a reorder buffer: what is on disk after a kill is
    /// a prefix of the order. Images are fetched a little ahead; about
    /// `scoringWidth` + 8 of them exist at once, at one to three megabytes each.
    ///
    /// - Parameter readsHeaders: whether to open each original for its camera
    ///   header. Slow, so the wait does without (`rebuiltFeed` asks for the few that
    ///   matter).
    /// - Parameter glancesAtClips: whether one moment of a clip will do for now.
    /// - Parameter leavesCopies: whether to pass over those that are only in iCloud as
    ///   long as there is no network that brings what they would be shown with.
    /// - Parameter waitsForTheHeat: whether to stand still while the phone is too hot.
    /// - Parameter afterEach: called with the number looked at so far. It may
    ///   rebuild the feed, and may end the scan.
    func look(
        at line: LookLine,
        readsHeaders: Bool,
        glancesAtClips: Bool = false,
        leavesCopies: Bool = false,
        waitsForTheHeat: Bool = true,
        passGen: Int,
        afterEach: (Int) async -> PassInterruption?
    ) async -> PassInterruption? {
        let library = photoLibrary
        let scorer = vision
        var prefetched: [String: Task<PictureLadder.Found?, Never>] = [:]
        @MainActor func prefetch(_ id: String) {
            for id in [id] + line.upcoming(scoringWidth + 7)
            where prefetched[id] == nil && assetsByStableID[id]?.mediaType != .video {
                let network = mayStillFetch()
                prefetched[id] = Task.detached(priority: .utility) {
                    await library.pictureToJudge(assetID: id, allowNetwork: network)
                }
            }
        }

        var buffer = PlanOrderBuffer<ScoredAsset>()
        var dispatched = 0
        var completed = 0
        // A clip looked at whole is several looks.
        var looks = 0
        var interruption: PassInterruption?

        await withTaskGroup(of: ScoredAsset.self) { group in
            var inFlight = 0

            @MainActor func dispatchNext() -> Bool {
                while let id = line.next() {
                    guard !persisted.checkpoint.scoredAssetIDs.contains(id),
                          let record = assetsByStableID[id]
                    else { continue }
                    prefetch(id)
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
                    let leavesIt = leavesCopies && !mayFetchToRead
                    group.addTask {
                        #if DEBUG
                        await PhoneState.holdALane()
                        #endif
                        return await AppModel.scoreAsset(
                            sequence: sequence, record: record, prefetched: pixels,
                            photoLibrary: library, vision: scorer,
                            allowNetworkFetch: network,
                            probeProvenance: probes, readsHeader: readsHeaders,
                            glancesAtClips: glancesAtClips, leavesCopies: leavesIt
                        )
                    }
                    inFlight += 1
                    return true
                }
                return false
            }

            /// Non-nil means the scan stops here.
            @MainActor func commit(_ result: ScoredAsset) async -> PassInterruption? {
                var result = result
                if Task.isCancelled || passGen != passGeneration { return .atBoundary }
                if result.wasCancelled { return .workerCancelled }
                // What goes wrong while nobody is there may be the system taking its
                // means away, and not the photograph. The next pass looks again.
                if result.failureReason == Self.failedLookReason, isLeftAlone {
                    return .atBoundary
                }
                guard !persisted.checkpoint.scoredAssetIDs.contains(result.assetID)
                else { return nil }
                completed += 1
                looks += max(1, result.signals?.videoFrames.count ?? 0)
                // What is known of its origin goes in before its signals do:
                // everything downstream takes a signal to mean "looked at".
                if let hasMake = result.hasCameraMake {
                    stagedCameraHeaders[result.assetID] = hasMake
                }
                if let origin = result.origin {
                    stagedOrigins[result.assetID] = origin
                }
                // One that was found on the phone says nothing about iCloud.
                if result.failureReason == Self.failedFetchReason,
                   assetsByStableID[result.assetID].map(Self.isTooLongToFetch) != true {
                    if wasJustAsleep || !mayStillFetch() {
                        result.failureReason = Self.deferredFetchReason
                    } else {
                        noteFetch(of: result.assetID, came: false)
                    }
                } else if result.wasFetched {
                    noteFetch(of: result.assetID, came: true)
                }
                if let clock = result.clock { stagedClocks[result.assetID] = clock }
                await keep(result, cameraMetadataUpdates: stagedCameraHeaders)
                // The first, and every 64: enough to see the rate, and whether it falls as
                // the phone heats up.
                if completed == 1 || completed.isMultiple(of: 64) {
                    await FirstOpenTrace.shared.mark("asset.progress", [
                        "completed": Double(completed),
                        "looks": Double(looks),
                        "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                        "left": Double(line.count),
                        "thermal": Double(PhoneState.heat.rawValue),
                    ])
                }
                return await afterEach(completed)
            }

            if !mayStillFetch(), indexingAllowsNetworkFetch { await waitToBeInFront() }
            while inFlight < lookingWidth, dispatchNext() {}
            while inFlight > 0 {
                if waitsForTheHeat { await coolDownIfNeeded(until: { line.isClosed }) }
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
                if !mayStillFetch(), indexingAllowsNetworkFetch { await waitToBeInFront() }
                while inFlight < lookingWidth,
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
        // Of one that was cropped in Photos the page stays up (`readAgainWhatWasChanged`).
        if persisted.checkpoint.changedAssetIDs?.contains(assetID) != true {
            clearedAssetIDs.remove(assetID)
        }
        if result.failureReason == Self.failedFetchReason,
           assetsByStableID[assetID].map(Self.isTooLongToFetch) != true { noteInVain(assetID) }
        if let signals = result.signals {
            let hadToWait = persisted.ioFailureReasons[assetID] != nil
            let known = persisted.signals[assetID]
            // A clip the feed was arranged by one moment of. Where the rest of it
            // says otherwise, it waits for an arrangement that knows.
            picturesInDoubt.learn(signals, after: known)
            // One moment of a clip that is known as a whole says nothing new.
            if known == nil || known?.isGlance == true || signals.isGlance != true {
                persisted.signals[assetID] = ReadBeforeShow.keepingWords(of: known, in: signals)
                persisted.cropHints[assetID] = result.cropHint
            }
            persisted.ioFailureReasons.removeValue(forKey: assetID)
            noteLooked(at: assetID, isCopy: result.isCopy)
            // All of it is in memory, and known to be, before a file is waited for: the
            // tables may be exchanged at every wait, with only what is known.
            printsInMemory.ids.insert(assetID)
            if let plate = result.plate { plates[assetID] = plate }
            if !result.fullFeatureVector.isEmpty {
                fullEmbeddings[assetID] = FeaturePrint(result.fullFeatureVector)
            }
            // Nobody has read it yet, so it is read before it is shown like any other.
            if needsWords(assetID) { persisted.checkpoint.changedAssetIDs?.remove(assetID) }
            if hadToWait { await writeDownWhatIsOwed() }
            if !result.fullFeatureVector.isEmpty {
                try? await persistence.appendEmbedding(
                    assetID: assetID, vector: result.fullFeatureVector
                )
            }
            if let plate = result.plate {
                try? await persistence.appendPlate(assetID: assetID, plate: plate)
            }
        } else if persisted.signals[assetID] != nil {
            // Asked again only for its vector, and it is in iCloud today. What
            // was seen in it is still true, and so is the post it is in.
            persisted.ioFailureReasons[assetID] =
                result.failureReason ?? Self.deferredFetchReason
        } else {
            persisted.cropHints.removeValue(forKey: assetID)
            if fullEmbeddings.removeValue(forKey: assetID) != nil {
                printsInMemory.ids.insert(assetID)
            }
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
                // What is staged may have been taken up meanwhile.
                origin: result.origin,
                clock: result.clock,
                isInDoubt: picturesInDoubt.holdsBack(assetID)
            )
        } catch {
            // Said now and not at the end: this is the progress being lost.
            if Self.isOutOfRoom(error), !storageIsFull { storageIsFull = true }
        }
        await exchangePrints()
        // Worker seconds, not wall clock: divided by the length of the pass
        // they give the width the phone really achieved.
        await StageProfiler.shared.record(
            "app.vision", duration: result.visionDuration, itemCount: 1
        )
    }

    /// Looks at the rest of the library behind the reader, story by story (`StoryPlan`):
    /// first those whose posts they come to next.
    /// Beside it the posts ahead of them are read, and the feed is rebuilt now and
    /// then and only ever gets longer.
    func lookAtTheRest(passGen: Int) async -> PassInterruption? {
        // Nobody waits any more. Where there is nothing to show those in iCloud stay as they
        // are, and that can be said at once. What Photos said nothing about may be there now.
        if posts.isEmpty { putBackWhatPhotosDidNotSay() } else { putBackWhatNobodyLookedAt() }
        // One moment of a clip did for the opening. The whole of it is looked at with its
        // story. Of one whose film is in iCloud there is no more to see before it is chosen.
        let glances = Set(
            persisted.signals.values.filter { $0.isGlance == true }.map(\.assetID).filter { !isCopy($0) }
        )
        persisted.checkpoint.scoredAssetIDs.subtract(glances)
        let scan = BehindTheReader(
            glances: glances, plan: await storyPlan(with: glances),
            knownAtRebuild: persisted.checkpoint.scoredAssetIDs
        )
        if await passShouldLeave(passGen: passGen, at: "plan") { return .atBoundary }
        await lookNext(at: scan)
        let count = scan.line.count
        await FirstOpenTrace.shared.mark("plan.ready", [
            "pending": Double(count),
            "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
            "stories": Double(scan.plan.stories.count),
        ])
        async let ahead: Void = stayAhead(scan, passGen: passGen)
        func lookOn() async -> PassInterruption? {
            let left = scan.line.count
            return await look(at: scan.line, readsHeaders: true, passGen: passGen) { done in
                noteLooked(done: count - left + done, of: count)
                scan.looked += 1
                return scan.isAlone ? .atBoundary : nil
            }
        }
        var stop = await lookOn()
        // Photos may have answered nobody for minutes. Those it was asked for then come last.
        let again = stop == nil ? putBackWhatPhotosDidNotSay(toAnybody: true) : []
        if !again.isEmpty {
            scan.line.putBack(again)
            stop = await lookOn()
        }
        scan.isDone = true
        await ahead
        return stop
    }

    /// The library in stories, by its dates and places and the journeys that are known. A clip of
    /// the opening is in its story also where nobody could read its words then.
    private func storyPlan(with glances: Set<String>) async -> StoryPlan {
        let readable = readableAssets(and: glances), journeys = knownJourneys ?? []
        return await Task.detached(priority: .userInitiated) {
            StoryPlan(assets: readable(), trips: journeys, deviceTimeZone: .current)
        }.value
    }

    /// Puts the stories first whose posts stand in front of the reader.
    private func lookNext(at scan: BehindTheReader) async {
        let plan = scan.plan, looked = persisted.checkpoint.scoredAssetIDs
        let seen = persisted.feedState.streamingReveal?.seenDepth ?? 0
        let ahead = persisted.feedState.queue.dropFirst(max(0, seen - 1)).flatMap(\.orderedAssetIDs)
        scan.line.reorder(await Task.detached(priority: .userInitiated) {
            plan.order(looked: looked, ahead: ahead)
        }.value)
    }

    /// What the scan tells the work that goes on beside it.
    @MainActor
    final class BehindTheReader {
        /// The clips of the opening, of which one moment was looked at.
        let glances: Set<String>
        var plan: StoryPlan
        let line = LookLine([])
        /// Those that had been looked at when the last rebuild began, in vain or not.
        var knownAtRebuild: Set<String>
        init(glances: Set<String> = [], plan: StoryPlan, knownAtRebuild: Set<String>) {
            self.glances = glances
            self.plan = plan
            self.knownAtRebuild = knownAtRebuild
        }

        /// With a few in hand a rebuild comes before reading further. So it does when the next
        /// ones would tell more: they are good for that only until they are reached.
        func wantsARebuild(ahead: ArraySlice<PostSpec>, known: Set<String>) -> Bool {
            looked >= lookedAtRebuild + PassRerunSchedule.worthAnother
                && (ahead.count <= PassRerunSchedule.postsInHand || plan.knowsMore(
                    about: ahead.prefix(StoryPlan.postsAhead), looked: known, than: knownAtRebuild
                ))
        }

        /// How many were looked at behind the reader.
        var looked = 0
        /// How many there were at the last rebuild.
        var lookedAtRebuild = 0
        var isDone = false
        /// iOS has refused the reading ahead, which ends only that. Nobody would read on
        /// or lengthen the feed, so the scan ends as well, and both begin again.
        var isAlone = false
    }

    /// Reads the posts ahead of the reader, nearest first, and rebuilds the feed
    /// when there is something to add or they are getting to the end of it.
    private func stayAhead(_ scan: BehindTheReader, passGen: Int) async {
        // What was heard of them when the app was ended is known, and the doubt is not.
        await askTheWalls(about: strangersInTheFeed, passGen: passGen)
        var nextRerunAt = PassRerunSchedule.first
        var opened: Int? = posts.count
        while !scan.isDone, !Task.isCancelled, passGen == passGeneration {
            let reader = persisted.feedState.streamingReveal?.seenDepth ?? 0
            let queue = persisted.feedState.queue
            let ready = clearedDepth(of: queue) - reader
            if let known = opened, posts.count > known {
                opened = nil
                let count = Double(posts.count)
                Task { await FirstOpenTrace.shared.mark("next.ready", ["published": count]) }
            }
            // What somebody in a hurry is through with when it is there, about four times as
            // long as it is arranged. They never have plenty, and get the next ones meanwhile.
            let hurry = hurry, used = Int(min(24, 4 * rebuildSeconds / max(0.1, hurry ?? .infinity)))
            let isWanted = scan.wantsARebuild(
                ahead: queue.dropFirst(reader + used), known: persisted.checkpoint.scoredAssetIDs
            )
            if ready >= Self.readyIsPlenty || ready >= queue.count - reader || hurry != nil,
               PassRerunSchedule.shouldRerun(
                   completed: scan.looked, nextRerunAt: nextRerunAt,
                   readerPressure: isWanted
               ) {
                nextRerunAt = PassRerunSchedule.advanced(
                    nextRerunAt: nextRerunAt, completed: scan.looked
                )
                scan.lookedAtRebuild = scan.looked
                await lengthenFeed(scan, passGen: passGen)
                continue
            }
            if ready < Self.pipelineConfiguration.streamingRevealReaderMargin,
               await readOn(
                   posts: 2,
                   // Asked again after each photograph, because the reader goes on
                   // while these are read. The feed opens with exactly as many as
                   // are plenty, and the next ones are wanted at once.
                   width: {
                       let reader = persisted.feedState.streamingReveal?.seenDepth ?? 0
                       return clearedDepth - reader <= Self.readyIsPlenty ? scoringWidth : 1
                   },
                   isUrgent: ready <= Self.readyIsPlenty / 2, passGen: passGen
               ) { continue }
            try? await Task.sleep(for: .milliseconds(150))
        }
        scan.isAlone = Task.isCancelled
    }

    /// Posts ahead of the reader that leave time for other work.
    private static let readyIsPlenty = 8

    /// One rebuild behind the reader. It is only put in place when it gives
    /// them at least as much as they have: half way through a scan a rebuild
    /// can come out shorter, and posts nobody has read yet would vanish from
    /// under a thumb on its way to them.
    ///
    /// It is read as far as they can already go and a little further, and the
    /// rest after it is in place, so nobody waits for the whole of it.
    func lengthenFeed(_ scan: BehindTheReader, passGen: Int) async {
        await FirstOpenTrace.shared.mark("rerun.start", [
            "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
        ])
        applyCameraMetadataUpdates(&stagedCameraHeaders)
        scan.knownAtRebuild = persisted.checkpoint.scoredAssetIDs
        let knewJourneys = knownJourneys != nil
        guard let output = await rebuiltFeed(
            readingThrough: posts.count + 2, storyByStory: scan.plan, passGen: passGen
        ) else { return }
        // Of what somebody in a hurry was given meanwhile the next one stays.
        let near = hurry == nil ? .max : 2 + (persisted.feedState.streamingReveal?.seenDepth ?? 0)
        let isLonger = clearedDepth(of: output.state.queue, isNew: true) >= min(posts.count, near)
        if isLonger { apply(output) }
        // A scan that was taken up again hears of the journeys from its first rebuild.
        if !knewJourneys { scan.plan = await storyPlan(with: scan.glances) }
        await lookNext(at: scan)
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
