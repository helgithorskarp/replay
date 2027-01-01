import Foundation
import ReplayCore

/// The first open of a library.
///
/// Nobody waits for a whole library. The best occasions are looked at
/// (`OpeningScanPlan`), and while that goes on they are arranged and read. The feed
/// opens on the first arrangement that is good enough to promise (`OpeningDoor`).
/// The rest of the library follows behind the reader, who keeps every post they
/// were given.
extension AppModel {
    /// True until this library has been given a feed once.
    var isMakingFirstChapter: Bool {
        persisted.checkpoint.lastCompletedAt == nil
            && persisted.feedState.streamingReveal?.isOpen != true
    }

    /// Looks at the first chapter and opens the feed on it.
    ///
    /// - Returns: nil when the pass may go on, the reason when it has to stop.
    func makeFirstChapter(passGen: Int) async -> PassInterruption? {
        chapterFrames = DeviceFeedDefaults.chapterFrames
        waitEstimate = WaitEstimate()
        waitIsFinishing = false
        updateWaitLine()
        leftOut = excludedDateRanges.isEmpty ? (0, 0) : (
            persisted.signals.keys.count(where: isLeftOut),
            persisted.checkpoint.scoredAssetIDs.count(where: isLeftOut)
        )
        // Somebody who comes back to a wait has had their patience tried already.
        let resumes = persisted.checkpoint.scoredAssetIDs.count > max(leftOut.tried, knownFromTheFew)
        let door = DoorToOpen(
            waited: max(waitedForTheFirst, resumes ? OpeningDoor.standard.patience : 0),
            photosIsSilent: photosIsSilent
        )
        defer { if passGen == passGeneration { waitedForTheFirst = door.waited } }
        while true {
            let plan = await chapterPlan(
                limit: chapterFrames, framesPerOccasion: OpeningScanPlan.framesAtFirst
            )
            if Task.isCancelled || passGen != passGeneration { return .atBoundary }
            if resumes, door.arranged == 0, !plan.frames.isEmpty { noteWaitResumed() }
            let failedBefore = persisted.ioFailureReasons.count
            let scan = ChapterScan(plan.frames)
            async let looking: Void = lookAtChapter(
                scan, door: door, plan: plan, passGen: passGen
            )
            let hearing = Task(priority: .userInitiated) {
                await hearWhoTookThem(plan.chapter, passGen: passGen)
            }
            let outcome = await openTheDoor(door, on: scan, plan: plan, passGen: passGen)
            scan.line.close()
            // Nobody waits for a file that does not come.
            hearing.cancel()
            await looking
            switch outcome {
            case .opened:
                await savePersisted()
                // The rest is work behind a reader and has to run as such. A task's
                // priority cannot be lowered once it is running, so this one ends and
                // the next carries on from the same place. With nobody there it just
                // goes on.
                return isSceneActive ? .demoteAfterReveal : nil
            case .stopped:
                return scan.stop ?? .atBoundary
            case .nothingToShow:
                // Nothing in the whole library makes a post. The end of the pass
                // says so, and offers what can be done about it.
                await savePersisted()
                return nil
            case .needsMore:
                rememberWhatWasLeftOut()
                // Those that could not be looked at are replaced by the next best.
                // With none of those, too much of it was nothing anybody would
                // post, and it takes a longer chapter.
                if persisted.ioFailureReasons.count == failedBefore {
                    chapterFrames += DeviceFeedDefaults.chapterFrames
                }
                waitIsFinishing = false
                // A few more, and it still is a moment. A feed, and it is not.
                if door.posts < DeviceFeedDefaults.openingPosts {
                    waitSaidFinishing = false
                }
            }
        }
    }

    private enum DoorOutcome { case opened, stopped, nothingToShow, needsMore }

    /// What the feed opens with can take minutes to come out of iCloud, and nobody waits
    /// longer than this for it when there is something to begin with.
    static let patienceWithICloud: Duration = .seconds(8)

    /// What the arrangements have come to so far.
    @MainActor
    private final class DoorToOpen {
        private var clock: OpeningClock
        /// How many photographs the last arrangement was made of, and how many
        /// posts it had.
        var arranged = 0
        var posts = 0
        /// The days it opens with, and what it did not know of them. That is nil
        /// until it has been worked out.
        var days = OpeningDays()
        var missing: Set<String>?
        /// The last arrangement when it was read and did not stand. Time alone can
        /// make it do (`OpeningDoor.lessChoiceAfter`), and it is not made again.
        var held: ReplayPipelineOutput?
        /// Photographs looked at in a second, once anybody can say.
        var pace: Double?
        /// How long they had waited when only words were missing.
        var beganToRead: TimeInterval?
        var rules: OpeningDoor { .forAPhone(looking: pace) }
        private let photosIsSilent: @Sendable (Duration) -> Bool
        /// A phone is not slow for a while in which Photos answers nobody.
        var waited: TimeInterval {
            clock.waited(
                at: ProcessInfo.processInfo.systemUptime,
                isStanding: photosIsSilent(.seconds(2))
            )
        }
        init(waited: TimeInterval, photosIsSilent: @escaping @Sendable (Duration) -> Bool) {
            clock = OpeningClock(at: ProcessInfo.processInfo.systemUptime, waited: waited)
            self.photosIsSilent = photosIsSilent
        }
    }

    /// One run through a chapter's photographs.
    @MainActor
    private final class ChapterScan {
        var hasEnded = false
        var stop: PassInterruption?
        /// The one line there is. Closing it ends everything that is looked at here.
        private(set) var line: LookLine
        /// All that was ever in it, with what no plan names (`lookFirst`).
        private var wanted: [String]

        init(_ frames: [String]) {
            line = LookLine(frames)
            wanted = frames
        }

        func putFirst(_ urgent: [String]) {
            line.putFirst(urgent)
            wanted = urgent + wanted
        }

        /// What was given out and thrown away goes back to the front.
        func putBack(notIn looked: Set<String>) {
            guard !line.isClosed else { return }
            let coming = Array(line.upcoming(line.count))
            var known = looked.union(coming)
            line = LookLine(wanted.filter { known.insert($0).inserted } + coming)
        }
    }

    /// Beside the looking it is heard who took the pictures that may have been sent. The first
    /// arrangement would open with some of them, and each that its file speaks against costs
    /// another arrangement. On the phone a file says it in some milliseconds.
    private func hearWhoTookThem(_ frames: [String], passGen: Int) async {
        let pictures = picturesToRead
        var left = frames.filter { assetsByStableID[$0].map(Self.wantsItsCamera) == true }[...]
        var unheard = 0
        while !left.isEmpty, unheard < 3 {
            var next = left.prefix(16).makeIterator(), heard: [(id: String, said: FileOrigin)] = []
            left = left.dropFirst(16)
            await withTaskGroup(of: (id: String, said: FileOrigin).self) { lanes in
                // Two at a time, because the looking asks Photos as well.
                for id in [next.next(), next.next()].compactMap(\.self) {
                    lanes.addTask { (id, await pictures.file(id, false)) }
                }
                while let one = await lanes.next(), !Task.isCancelled {
                    heard.append(one)
                    unheard = UnopenedFiles.shared.isFileUnheard(one.id) ? unheard + 1 : 0
                    if let id = next.next() {
                        lanes.addTask { (id, await pictures.file(id, false)) }
                    }
                }
            }
            guard !Task.isCancelled, passGen == passGeneration else { return }
            var headers: [String: Bool] = [:]
            for (id, said) in heard {
                if let hasMake = said.hasMake { headers[id] = hasMake }
                if let origin = said.origin { stagedOrigins[id] = origin }
                if let clock = said.clock { stagedClocks[id] = clock }
                // An arrangement that has begun knows nothing of it, and what has been heard is
                // not asked again when the picture is read.
                if said.hasMake == false || said.origin != nil { picturesInDoubt.doubt(id) }
            }
            applyCameraMetadataUpdates(&headers)
        }
    }

    private func lookAtChapter(
        _ scan: ChapterScan, door: DoorToOpen,
        plan: ChapterPlan, passGen: Int
    ) async {
        isLookingAtChapter = true
        defer { isLookingAtChapter = false }
        let already = offeredAndLookedAt
        let failedBefore = persisted.ioFailureReasons.count
        let waitedBefore = door.waited
        var before = 0, count = 0
        func afterEach(_ since: Int) -> PassInterruption? {
            count = before + since
            let known = offeredAndLookedAt
            let waited = door.waited
            let took = waited - waitedBefore
            door.pace = took > 1 ? Double(known - already) / took : nil
            let enough = min(plan.readable, door.rules.enoughToOpen(
                posts: door.posts, arranged: door.arranged, looked: known,
                pace: door.pace, waited: waited
            ))
            noteLooked(
                done: known, of: enough,
                left: WaitEstimate.leftToLook(
                    wanted: enough - known, looked: count,
                    failed: persisted.ioFailureReasons.count - failedBefore,
                    // A chapter that makes too few posts is not the end of it.
                    untried: enough > DeviceFeedDefaults.chapterFrames
                        ? plan.readable - known : scan.line.count
                )
            )
            return nil
        }
        func lookOn() async -> PassInterruption? {
            before = count
            return await look(
                at: scan.line, readsHeaders: false, glancesAtClips: true, leavesCopies: true,
                passGen: passGen, afterEach: afterEach
            )
        }
        scan.stop = await lookOn()
        scan.hasEnded = true
        // iOS refused it behind another app. The arrangement beside it cannot be stopped, and
        // whoever is back before that is done does not wait for it.
        while scan.stop != nil, await somebodyIsBack(before: scan.line, passGen: passGen) {
            scan.putBack(notIn: persisted.checkpoint.scoredAssetIDs)
            scan.stop = nil
            scan.hasEnded = false
            scan.stop = await lookOn()
            scan.hasEnded = true
        }
    }

    /// False when the pass has ended first.
    private func somebodyIsBack(before line: LookLine, passGen: Int) async -> Bool {
        while !Task.isCancelled, passGen == passGeneration, !line.isClosed {
            if isSceneActive { return true }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return false
    }

    /// Arranges what has been looked at, again and again while the looking goes
    /// on beside it, and opens the feed on the first arrangement that will do.
    private func openTheDoor(
        _ door: DoorToOpen, on scan: ChapterScan,
        plan: ChapterPlan, passGen: Int
    ) async -> DoorOutcome {
        // Enough has been looked at since the last arrangement, or there is no more
        // to come and what it came to may do.
        func anotherIsDue() -> Bool {
            // Too hot to look at more, so what there is has to do.
            if isCoolingDown { return offeredAndLookedAt > door.arranged }
            if door.days.isWaiting {
                return scan.hasEnded
                    || door.days.areLookedAt(persisted.checkpoint.scoredAssetIDs)
            }
            let known = offeredAndLookedAt
            return known >= door.rules.nextArrangement(
                after: door.arranged, posts: door.posts, waited: door.waited
            ) || scan.hasEnded && known > max(door.arranged, door.rules.firstArrangement)
        }
        // What the heat has settled is not taken back when the phone has cooled.
        var isEnoughForTheHeat = false
        // Whether the last arrangement may open the feed once it has been read.
        func stands(nothingIsLeft: Bool) -> Bool {
            let isStandingStill = isCoolingDown || isEnoughForTheHeat
            guard door.rules.stands(
                posts: door.posts, looked: door.arranged,
                tried: persisted.checkpoint.scoredAssetIDs.count - leftOut.tried,
                waited: door.waited,
                nothingIsLeft: nothingIsLeft, isStandingStill: isStandingStill
            ) else { return false }
            if waitIsFinishing || nothingIsLeft || isStandingStill { return true }
            return door.missing.map { door.days.mayOpen(missing: $0) } ?? false
        }
        // The others, or files of any post, are still on their way out of iCloud, and while
        // somebody looks at these there is time for that. For slow reading there is too.
        func isEnoughToBeginWith(_ queue: [PostSpec]) -> Bool {
            // Asked every time: the clock leaves out what nobody asked it about.
            let waited = door.waited
            let opening = queue.prefix(openingRules.opening(of: queue))
            let read = clearedDepth(of: queue, isNew: true)
            guard waitIsFinishing, let since = door.beganToRead,
                  depthInHand(of: opening) >= min(OpeningDoor.postsToBeginWith, opening.count)
            else { return false }
            if waited >= door.rules.atTheLatest { return true }
            return waited - since > Self.patienceWithICloud / .seconds(1)
                && (read >= opening.count || !opening.allSatisfy(isOnThePhone)
                    || opening.flatMap(\.orderedAssetIDs).contains(where: mayFetchItsFile))
        }
        // Whether what the feed would open with has been read, and nothing learned
        // since speaks against it.
        func isRead(_ output: ReplayPipelineOutput) -> Bool {
            let queue = output.state.queue
            return clearedDepth(of: queue, isNew: true)
                >= min(openingRules.opening(of: queue), queue.count)
                || isEnoughToBeginWith(queue)
        }
        // From here on only words are missing, so every lane reads. If too much of
        // it is turned away, the next chapter takes up what was left.
        func finishIfItStands(nothingIsLeft: Bool) {
            guard !waitIsFinishing, stands(nothingIsLeft: nothingIsLeft) else { return }
            waitIsFinishing = true
            isEnoughForTheHeat = isCoolingDown
            door.beganToRead = door.beganToRead ?? door.waited
            scan.line.close()
            updateWaitLine()
            Task { await FirstOpenTrace.shared.mark("wait.finishing") }
        }
        func open(on output: ReplayPipelineOutput) async -> DoorOutcome {
            apply(output)
            // Somebody may have deleted one of them since it was arranged.
            trimDeletedPhotographs()
            guard clearedDepth > 0 else { return .nothingToShow }
            scan.line.close()
            openFeed()
            await FirstOpenTrace.shared.mark("reveal.open", [
                "scored": Double(persisted.checkpoint.scoredAssetIDs.count),
                "arranged": Double(door.arranged),
                "queue": Double(persisted.feedState.queue.count),
                "published": Double(posts.count),
            ])
            await FirstOpenTrace.shared.markStageTotals(
                "stage.totals.reveal",
                totals: await StageProfiler.shared.totalsSnapshot()
            )
            await tellHowPicturesCame()
            return .opened
        }
        while true {
            while !anotherIsDue() {
                // What was not enough to choose from a while ago may be by now.
                if let held = door.held, stands(nothingIsLeft: false), isRead(held) {
                    return await open(on: held)
                }
                if scan.hasEnded { break }
                try? await Task.sleep(for: .milliseconds(40))
                if Task.isCancelled || passGen != passGeneration { return .stopped }
            }
            if scan.stop != nil { return .stopped }
            let looked = offeredAndLookedAt
            let nothingIsLeft = scan.hasEnded && plan.isWholeLibrary && !scan.line.isClosed
            if !anotherIsDue(), !nothingIsLeft { return .needsMore }
            let before = persisted.checkpoint.scoredAssetIDs
            var search: Task<Void, Never>?
            var arrangement: [PostSpec] = []
            door.days.arrangeAgain()
            door.missing = nil
            door.held = nil
            waitIsFinishing = false

            applyCameraMetadataUpdates(&stagedCameraHeaders)
            // Nobody knows yet how quick a phone is that has everything looked at from before.
            let isSettled = door.arranged > 0 || door.pace == nil
            openingRules = door.rules.after(isSettled ? openingRules : nil)
            guard let output = await rebuiltFeed(
                readingThrough: DeviceFeedDefaults.openingPosts,
                orOnly: openingRules.opening(of:), asWholeFeed: true, passGen: passGen,
                placing: { queue in
                    door.arranged = looked
                    door.posts = self.openingRules.choice(in: queue)
                    let placed = OpeningOnThePhone.placing(
                        WaitStories.holdingBack(queue, told: self.photographsOnTheGlobe),
                        isHere: self.isOnThePhone,
                        hardDays: HardDays(
                            assets: self.assetsByStableID, signals: self.persisted.signals
                        )
                    )
                    self.openingPhotographs = placed
                        .prefix(self.openingRules.opening(of: placed))
                        .flatMap(\.orderedAssetIDs)
                    arrangement = placed
                    finishIfItStands(nothingIsLeft: nothingIsLeft)
                    self.updateWaitLine()
                    self.beginWaitStories(with: queue, passGen: passGen)
                    self.keepOffTheGlobe(theOpeningOf: placed)
                    if search == nil {
                        search = Task {
                            let missing = await self.lookFirst(
                                atDaysOf: placed, besides: before, in: scan
                            )
                            if door.arranged == looked { door.missing = missing }
                        }
                    }
                    return placed
                },
                // A better one can be made: its opening is read, and not this one's.
                isOutdated: {
                    finishIfItStands(nothingIsLeft: nothingIsLeft)
                    return !waitIsFinishing && anotherIsDue()
                },
                isEnough: { isEnoughToBeginWith(arrangement) }
            ) else {
                if Task.isCancelled || passGen != passGeneration { return .stopped }
                continue
            }
            await search?.value
            let queue = output.state.queue
            finishIfItStands(nothingIsLeft: nothingIsLeft)
            // Reading may have taken some of it out.
            door.posts = openingRules.choice(in: queue)
            await FirstOpenTrace.shared.mark("chapter.arranged", [
                "looked": Double(looked), "posts": Double(queue.count),
                "pace": door.pace ?? 0, "pieces": openingRules.tellsItsDays ? 0 : 1,
                "cleared": Double(clearedDepth(of: queue, isNew: true)),
                "copies": Double(openingPhotographs.count(where: isCopy)),
                "waited": door.waited,
            ])
            if waitIsFinishing, stands(nothingIsLeft: nothingIsLeft),
               isRead(output) || nothingIsLeft {
                return await open(on: output)
            }
            if isRead(output) { door.held = output }
        }
    }

    /// A better take of a moment the feed is about to open with may be among what
    /// was left out of its day.
    ///
    /// - Parameter known: what the arrangement was made of.
    /// - Returns: what is missing of the days it opens with.
    private func lookFirst(
        atDaysOf posts: [PostSpec], besides known: Set<String>,
        in scan: ChapterScan
    ) async -> Set<String> {
        let readable = readableAssets(), opening = openingRules.opening(of: posts)
        let rest = await Task.detached(priority: .userInitiated) {
            OpeningDays.rest(of: posts, assets: readable(), known: known, opening: opening)
        }.value
        scan.putFirst(rest.first.filter {
            !persisted.checkpoint.scoredAssetIDs.contains($0)
        })
        return Set(rest.missing)
    }

    /// Lets the reader in and promises them the posts they open with.
    func openFeed() {
        let opened = StreamingRevealPolicy.open(
            persisted.feedState.streamingReveal ?? StreamingRevealState(),
            assembledQueueIDs: persisted.feedState.queue.map(\.id),
            publishedDepth: clearedDepth, opensInPieces: !openingRules.tellsItsDays
        )
        persisted.feedState.streamingReveal = opened
        rememberLockedPosts(opened)
        publishPersistedState()
        arrive()
    }

    struct ChapterPlan: Sendable {
        /// All of it, in the order it is looked at. Somebody who comes back to a wait has had
        /// some of it looked at already.
        var chapter: [String]
        /// Those that nobody has looked at yet.
        var frames: [String]
        /// How many photographs of this library could be in a chapter.
        var readable: Int
        /// Whether the chapter is everything there is.
        var isWholeLibrary: Bool
    }

    /// How many were looked at. What is never to be shown is nothing to choose from, and
    /// neither is what was taken before the year the feed begins with.
    var offeredAndLookedAt: Int {
        persisted.signals.count - leftOut.looked
            - persisted.feedState.hiddenAssetIDs.count {
                persisted.signals[$0] != nil && !isLeftOut($0)
            }
    }

    /// The best occasions among the photographs that can be looked at. Those
    /// that failed are passed over, and the next best take their place.
    func chapterPlan(
        limit: Int, framesPerOccasion: Int = OpeningScanPlan.framesPerOccasion
    ) async -> ChapterPlan {
        let looked = persisted.checkpoint.scoredAssetIDs
        let readable = readableAssets()
        return await Task.detached(priority: .userInitiated) {
            let assets = readable()
            let frames = OpeningScanPlan.order(
                assets: assets, limit: limit, framesPerOccasion: framesPerOccasion
            )
            return ChapterPlan(
                chapter: frames, frames: frames.filter { !looked.contains($0) },
                readable: assets.count,
                isWholeLibrary: frames.count >= assets.count
            )
        }.value
    }

    /// The photographs worth looking at that have not failed to load, to be asked
    /// for off the main actor. `glances` failed in a moment that did for the opening.
    func readableAssets(and glances: Set<String> = []) -> @Sendable () -> [AssetRecord] {
        let assets = persisted.assets
        let failed = Set(persisted.ioFailureReasons.keys).subtracting(glances)
        let exclusions = MetadataExclusions(feedState: persisted.feedState)
        let configuration = Self.pipelineConfiguration
        return {
            MetadataPrefilter.run(
                assets: assets, exclusions: exclusions, configuration: configuration
            ).includedAssets.filter { !failed.contains($0.stableID) }
        }
    }
}
