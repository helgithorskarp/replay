import Foundation
import ReplayCore

/// The things every run needs once.
struct World: @unchecked Sendable {
    var configuration: TuningConfiguration
    let places: PlaceNameResolver?
    let songs: [MusicTrack]
    /// What `LibraryMaker` makes good photographs with, when it is to make any.
    var liking: [Double] = []
    var songIDs: Set<String> { Set(songs.map(\.id)) }
}

/// One phone: a library, its feed, and what its owner does with it.
struct Life {
    let world: World
    var maker: LibraryMaker
    var library: RandomLibrary
    var state = FeedState()
    var hiddenPostIDs: Set<String> = []
    var lastVisit: Date?
    var log: [String] = []
    /// What was on screen, kept apart from the feed's own memory.
    var read: [(photographs: Set<String>, at: Date)] = []
    /// The stories that were on screen.
    var readStories: Set<String> = []
    var checks: Checks
    var slowest = (seconds: 0.0, photographs: 0)
    let page: PageSize
    /// What stood in the feed when somebody last put something away. It stays.
    var stood: Set<String> = []
    /// How many posts the feed was made with: as many may stand in for ones that left.
    var feedLength = 0
    /// Its owner gave the app a few photographs by hand.
    let wasPicked: Bool

    init(seed: UInt64, strangeness: Strangeness, atMost most: Int, world: World) {
        self.world = world
        var dice = Dice(seed ^ 0xABCD)
        maker = LibraryMaker(seed: seed, strangeness: strangeness, liking: world.liking)
        wasPicked = !world.liking.isEmpty && seed % 4 == 1
        let size = LibraryMaker.size(&dice, atMost: wasPicked ? min(most, 40) : most)
        let now = Date(timeIntervalSince1970: dice.between(1_500_000_000, 1_800_000_000))
        library = maker.library(of: size, now: now)
        if wasPicked { for at in library.assets.indices { library.assets[at].isScreenshot = false } }
        checks = Checks(library)
        page = dice.pick(Checks.phones)
    }

    var known: [String: AssetRecord] {
        Dictionary(library.assets.map { ($0.stableID, $0) }, uniquingKeysWith: { one, _ in one })
    }

    mutating func fail(_ kind: String, _ detail: String) {
        checks.fail(kind, detail + "  [\(log.joined(separator: ", "))]")
    }

    // MARK: Ranking

    func input(_ state: FeedState, isFinished: Bool, only part: Set<String>? = nil) -> ReplayPipelineInput {
        var state = state
        state.hiddenPostIDs = hiddenPostIDs
        let assets = part.map { part in library.assets.filter { part.contains($0.stableID) } } ?? library.assets
        let sample = CalibrationSampler.sample(
            assets: library.assets, size: DeviceFeedDefaults.calibrationSampleSize,
            seed: DeviceFeedDefaults.calibrationSampleSeed
        )
        var input = ReplayPipelineInput(
            assets: assets, signals: library.signals, fullEmbeddings: library.embeddings,
            referenceDate: library.now, deviceTimeZone: library.deviceTimeZone,
            musicTracks: world.songs, feedState: state, configuration: world.configuration,
            seed: DeviceFeedDefaults.feedSeed, visionScoringComplete: true,
            calibration: sample.isEmpty ? nil : CalibrationPopulation(assets: sample, allSignals: library.signals),
            retainedQueueIsLocked: isFinished, retainedQueueIsFinished: isFinished,
            placeNames: world.places, page: page
        )
        input.wereChosen = wasPicked
        return input
    }

    mutating func run(_ input: ReplayPipelineInput) -> ReplayPipelineOutput {
        let start = ProcessInfo.processInfo.systemUptime
        let output = ReplayPipeline.run(input)
        let took = ProcessInfo.processInfo.systemUptime - start
        if took > slowest.seconds { slowest = (took, library.assets.count) }
        for error in output.pipelineErrors { fail("pipeline error", error) }
        return output
    }

    /// The first minute: a first chapter is looked at and shown, and the rest
    /// of the library arrives behind it. What was shown keeps its place.
    mutating func openEarly() {
        let assets = MetadataPrefilter.run(
            assets: library.assets, configuration: world.configuration
        ).includedAssets
        let order = OpeningScanPlan.order(assets: assets, limit: maker.dice.pick([12, 60, 400]))
        let chapter = Set(order)
        if chapter.count != order.count || !chapter.isSubset(of: assets.map(\.stableID)) {
            fail("opening plan is wrong", "\(order.count) of \(assets.count)")
        }
        log.append("opened on \(order.count)")
        var early = input(FeedState(), isFinished: false)
        early.signals = early.signals.filter { chapter.contains($0.key) }
        early.fullEmbeddings = early.fullEmbeddings.filter { chapter.contains($0.key) }
        // The app draws its sample only once somebody has a feed to read.
        early.calibration = nil
        early.isFirstChapter = true
        // A slow phone, in every third life. No throw of the dice, or all that follows is another.
        early.opensInPieces = order.count % 3 == 0
        var opened = run(early).state
        // The reader turned the pages that were read by then. Behind them the feed keeps what
        // it opened with, though nobody had read it.
        let read = maker.dice.pick([1, 5, 20]), ids = opened.queue.map(\.id)
        let reveal = StreamingRevealPolicy.recordSeen(
            state: StreamingRevealPolicy.open(
                StreamingRevealState(), assembledQueueIDs: ids, publishedDepth: read,
                opensInPieces: early.opensInPieces
            ), depth: read, assembledQueueIDs: ids, publishedDepth: read,
            configuration: world.configuration, libraryIsComplete: false
        )
        let kept = opened.queue.filter { reveal.keptPostIDs.contains($0.id) }
        opened.queue = kept
        opened.streamingReveal = reveal
        var whole = input(opened, isFinished: false)
        whole.retainedQueueIsLocked = true
        let output = run(whole)
        let feed = output.state.queue
        let loved = Set(library.assets.filter(\.isFavorite).map(\.stableID))
        let junk = Set(output.decisions.filter {
            if case .junk = $0.disposition { true } else { false }
        }.map(\.assetID))
        for (place, post) in kept.enumerated() {
            let now = feed.indices.contains(place) && feed[place].id == post.id ? feed[place].orderedAssetIDs : []
            let isShown = reveal.revealedPostIDs.contains(post.id)
            let more = Set(now).subtracting(post.orderedAssetIDs)
            // One that nobody has read may take in more of its day, or a take with a heart, and
            // it loses what only the whole library shows to be junk.
            let good = post.orderedAssetIDs.filter { !junk.contains($0) }
            if now == post.orderedAssetIDs || !isShown && (Set(now).isSuperset(of: good)
                || !loved.isDisjoint(with: more)) { continue }
            let said = output.decisions.filter { post.orderedAssetIDs.contains($0.assetID) }
                .map { "\($0.assetID) \($0.disposition)" }
            fail("\(isShown ? "shown" : "coming") post changed while the library was read",
                 "\(place) of \(kept.count) \(post.id) \(post.orderedAssetIDs) now \(now) \(said)")
            break
        }
        var now = Checks(library)
        now.feed(feed, songs: world.songIDs, drawing: false)
        for failure in now.failures.prefix(6) { checks.fail(failure, "  [\(log.joined(separator: ", "))]") }
        log = []
    }

    /// The first feed, twice from the same photographs in another order.
    mutating func begin() {
        log.append("begin \(library.assets.count)")
        let one = run(input(FeedState(), isFinished: false))
        var turned = input(FeedState(), isFinished: false)
        turned.assets = turned.assets.reversed()
        if let sample = turned.calibration {
            turned.calibration = CalibrationPopulation(assets: sample.assets.reversed(), signals: sample.signals)
        }
        let other = run(turned)
        if one.state.queue != other.state.queue {
            let at = zip(one.state.queue, other.state.queue).firstIndexOfDifference
            // Where the two runs part, which is where to look.
            let stage = one.sessions != other.sessions ? "sessions"
                : one.dedupeResult.decisions.sorted { $0.assetID < $1.assetID }
                    != other.dedupeResult.decisions.sorted { $0.assetID < $1.assetID } ? "dedupe"
                : one.events != other.events ? "events"
                : one.lensClusters != other.lensClusters ? "lenses"
                : one.cohesiveClusters != other.cohesiveClusters ? "cohesion"
                : one.candidates != other.candidates ? "candidates" : "ranking"
            fail("another feed from the same library", "in \(stage), at \(at) of \(one.state.queue.count)/\(other.state.queue.count)")
        }
        state = state.carryingPipelineResult(one.state)
        feedLength = state.queue.count
        inspect(drawing: true, asRanked: true)
        arrange()
    }

    mutating func inspect(drawing: Bool = false, asRanked: Bool = false) {
        var now = Checks(library)
        now.feed(state.queue, songs: world.songIDs, drawing: drawing, asRanked: asRanked)
        for failure in now.failures.prefix(6) {
            checks.fail(failure, "  [\(log.joined(separator: ", "))]")
        }
        for post in state.queue {
            if hiddenPostIDs.contains(post.id) || state.readerChoices.mostlyRepeatsAHiddenStory(post.orderedAssetIDs) {
                fail("hidden post is back", post.id)
            }
            if !state.hiddenAssetIDs.isDisjoint(with: post.orderedAssetIDs) {
                fail("hidden photograph is back", post.id)
            }
            let new = post.orderedAssetIDs.filter { !stood.contains($0) }
            if new.contains(where: { id in state.hiddenAssetIDs.contains { isOneShot($0, id) } }) {
                fail("another take of a hidden photograph", post.id)
            }
            for choice in state.readerChoices.hidden where choice.isStory && new.count == post.orderedAssetIDs.count {
                let again = new.count { id in choice.assetIDs.contains { $0 == id || isOneShot($0, id) } }
                if again * 2 >= new.count { fail("hidden post is back in other takes", post.id) }
            }
        }
    }

    /// Two takes of one shot that can be compared.
    func isOneShot(_ one: String, _ other: String) -> Bool {
        guard one != other, let shot = library.shot[one], shot == library.shot[other]
        else { return false }
        return [one, other].allSatisfy { id in
            library.signals[id].map { $0.featureVector.count == 64 && $0.featureVector.contains { $0 != 0 } } == true
        }
    }

    /// Read before, by the photographs and not by what the app wrote down: at least half of
    /// them were on the screen, in one post or in several.
    func wasRead(_ post: PostSpec) -> Bool {
        let own = Set(post.orderedAssetIDs)
        let seen = read.reduce(into: Set<String>()) { $0.formUnion($1.photographs.intersection(own)) }
        return seen.count * 2 >= own.count
    }

    /// Not read, and no story that was read either: of one that got other photographs since,
    /// both answers are right.
    func isNew(_ post: PostSpec) -> Bool { !wasRead(post) && !readStories.contains(post.id) }

    /// Holds something of the days since they met it that was never on the screen, and stands
    /// with the new ones.
    func hasGrown(_ post: PostSpec) -> Bool {
        let own = Set(post.orderedAssetIDs)
        let met = read.filter { !$0.photographs.isDisjoint(with: own) }.map(\.at).min() ?? .distantFuture
        let seen = read.reduce(into: Set<String>()) { $0.formUnion($1.photographs) }
        return own.contains {
            !seen.contains($0) && (known[$0]?.creationDate ?? .distantPast) > met - VisitOrder.looksBack
        }
    }

    /// Taken on this date in another year. A day more or less, for the clocks of other places.
    func isOfThisDay(_ post: PostSpec) -> Bool {
        let calendar = SpokenDate.calendar(library.deviceTimeZone), now = library.now
        return post.orderedAssetIDs.compactMap { known[$0]?.creationDate }.contains { date in
            let years = calendar.component(.year, from: now) - calendar.component(.year, from: date)
            guard years > 0, let day = calendar.date(byAdding: .year, value: years, to: date) else { return false }
            return abs(day.timeIntervalSince(now)) < 2 * 86_400
        }
    }

    /// A visit on some day: the order it is read in, and the post it opens on.
    mutating func arrange() {
        let before = state.queue
        let visit = VisitOrder.visit(
            queue: before, assets: known, signals: library.signals, tellingHistory: state.tellingHistory,
            readThroughAt: state.readThroughAt, lastVisitAt: lastVisit,
            longestPause: world.configuration.feedResumeWindow, now: library.now, deviceTimeZone: library.deviceTimeZone
        )
        let after = visit.posts
        if after.map(\.id).sorted() != before.map(\.id).sorted() { fail("a visit loses a post", "") }
        // What they read the last time, and nothing else, stands above the opening.
        let opening = after.firstIndex { $0.id == visit.opensOn } ?? 0
        if let post = after.prefix(opening).first(where: isNew) { fail("unread post above the opening", post.id) }
        if opening * 2 > after.count { fail("most of the feed stands above the opening", "\(opening) of \(after.count)") }
        // Only this day in another year may stand in front although it was read. A lone picture
        // of it lets a post with a face go first and comes right behind that.
        let behind = after.dropFirst(opening + 1)
        let isReminded = behind.first.map { $0.orderedAssetIDs.count == 1 && isOfThisDay($0) } == true
        var sawRead = false
        for post in behind.dropFirst(isReminded ? 1 : 0) {
            if wasRead(post), !hasGrown(post) { sawRead = true } else if sawRead, isNew(post) {
                fail("read post before an unread one", post.id)
                break
            }
        }
        state.queue = after
    }

    /// New photographs, or a gap somebody made: ranked behind a finished feed.
    mutating func catchUp(new: Set<String>, inPart: Bool) {
        let before = state.queue
        let ids = Set(before.map(\.id))
        let shown = Set(before.flatMap(\.orderedAssetIDs))
        let part = inPart ? Surroundings.of(new, shown: shown, in: library.assets, reach: 40) : nil
        var next = input(state, isFinished: true, only: part)
        next.newAssetIDs = new
        let output = run(next)
        let visible = maker.dice.chance(0.7) ? before.isEmpty ? nil : maker.dice.pick(before).id : nil
        state = state.carryingPipelineResult(output.state)
        // What the app takes out again before it places anything.
        let library = known
        let result = state.queue.filter { post in
            post.orderedAssetIDs.allSatisfy { library[$0] != nil && !state.hiddenAssetIDs.contains($0) }
        }
        let readAt = VisitOrder.readDates(
            queue: before + result, tellingHistory: state.tellingHistory, since: state.readThroughAt
        )
        state.queue = VisitOrder.slippingIn(
            result, into: before, startingIDs: ids, visibleID: visible, newAssetIDs: new,
            others: before.isEmpty ? result.count : feedLength - before.count,
            isUnread: { readAt[$0.id] == nil }
        )
        feedLength = state.queue.count
        let kept = state.queue.filter { ids.contains($0.id) }.map(\.id)
        if kept != before.map(\.id) {
            fail("a catch-up moves or loses a post", "\(before.count) to \(kept.count)")
        }
        let lastUnread = state.queue.lastIndex(where: isNew) ?? -1
        for (place, post) in state.queue.enumerated()
        where place < lastUnread && !ids.contains(post.id) && wasRead(post)
            && new.isDisjoint(with: post.orderedAssetIDs) {
            fail("read post comes back as new", post.id)
        }
    }

    // MARK: What people do

    mutating func step() {
        let what = maker.dice.int(0...9)
        switch what {
        case 0, 1:
            let before = Set(library.assets.map(\.stableID))
            let count = maker.dice.pick([1, 2, 8, 30])
            log.append("new \(count)")
            let start = library.now.addingTimeInterval(-maker.dice.pick([0, 3_600, 86_400, 86_400 * 700]))
            maker.addOccasion(to: &library, startingAt: start, atMost: library.assets.count + count)
            let new = Set(library.assets.map(\.stableID)).subtracting(before)
            catchUp(new: new, inPart: maker.dice.chance(0.5))
        case 2:
            let share = maker.dice.pick([0.02, 0.2, 0.9, 1])
            log.append("deleted \(share)")
            let gone = Set(library.assets.map(\.stableID).filter { _ in maker.dice.chance(share) })
            library.deleted += library.assets.filter { gone.contains($0.stableID) }
            library.assets.removeAll { gone.contains($0.stableID) }
            for id in gone { library.signals[id] = nil; library.embeddings[id] = nil }
            let left = known
            // As the app does it.
            state.queue = state.queue.compactMap { post in
                state.readerChoices.stillTold(post.removing(
                    gone, assets: left, deviceTimeZone: library.deviceTimeZone,
                    configuration: world.configuration, wereDeleted: true
                ), of: post)
            }
            for post in state.queue { if post.orderedAssetIDs.contains(where: gone.contains) {
                fail("deleted photograph still shown", post.id)
            } }
        case 3:
            guard !state.queue.isEmpty else { return }
            log.append("heart")
            state.readerChoices.love(maker.dice.pick(state.queue), at: library.now)
        case 4:
            guard !state.queue.isEmpty else { return }
            log.append("hide")
            let post = maker.dice.pick(state.queue)
            hiddenPostIDs.insert(post.id)
            state.readerChoices.hide(HiddenChoice(post: post, hiddenAt: library.now, isStory: true))
            state.queue.removeAll { $0.id == post.id }
            stood = Set(state.queue.flatMap(\.orderedAssetIDs))
            catchUp(new: [], inPart: false)
        case 5:
            guard !state.queue.isEmpty else { return }
            log.append("never show")
            let post = maker.dice.pick(state.queue)
            state.hiddenAssetIDs.formUnion(post.orderedAssetIDs)
            state.readerChoices.hide(HiddenChoice(post: post, hiddenAt: library.now, isStory: false))
            state.queue.removeAll { !state.hiddenAssetIDs.isDisjoint(with: $0.orderedAssetIDs) }
            stood = Set(state.queue.flatMap(\.orderedAssetIDs))
            catchUp(new: [], inPart: false)
        case 6, 7:
            let depth = maker.dice.pick([1, 3, 10, 500])
            log.append("read \(depth), another day")
            let posts = state.queue.prefix(depth)
            state = TellingHistory.markSeen(postIDs: Set(posts.map(\.id)), at: library.now, in: state)
            read += posts.map { (Set($0.orderedAssetIDs), library.now) }
            readStories.formUnion(posts.map(\.id))
            lastVisit = library.now
            library.now += maker.dice.pick([7, 26, 24 * 90, 24 * 365]) * 3_600
            arrange()
        case 8:
            log.append("new rules")
            state.rulesEpoch = PipelineRules.epoch - 1
            stood = []
            let reading = state.readThroughAt
            state.startsAgain(at: library.now)
            if state.readThroughAt != reading {
                // Most of it was read, and what is read counts from here on.
                read = []
                readStories = []
            }
            let before = state
            let output = run(input(state, isFinished: true))
            state = state.carryingPipelineResult(output.state)
            if state.readerChoices != before.readerChoices || state.hiddenAssetIDs != before.hiddenAssetIDs {
                fail("an update loses a choice", "")
            }
            arrange()
        default:
            log.append("saved and loaded")
            saveAndLoad()
        }
        inspect(drawing: maker.dice.chance(0.3))
        for loved in state.readerChoices.loved {
            let library = known
            let there = loved.post.orderedAssetIDs.contains { library[$0] != nil }
            let shown = state.readerChoices.readableLoved { library[$0] != nil }.contains { $0.id == loved.id }
            if there != shown { fail("heart lost", loved.id) }
        }
    }

    mutating func saveAndLoad() {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        decoder.dateDecodingStrategy = .millisecondsSince1970
        do {
            let loaded = try decoder.decode(FeedState.self, from: encoder.encode(state))
            if loaded.queue.map(\.orderedAssetIDs) != state.queue.map(\.orderedAssetIDs)
                || loaded.queue.map(\.id) != state.queue.map(\.id) {
                fail("order changed by a save", "")
            }
            for (one, other) in zip(loaded.queue, state.queue) where one.caption() != other.caption() {
                fail("words changed by a save", "\(one.caption()) \(other.caption())")
            }
            if loaded.readerChoices.loved.map(\.id) != state.readerChoices.loved.map(\.id)
                || loaded.readerChoices.hidden.map(\.id) != state.readerChoices.hidden.map(\.id)
                || loaded.tellingHistory.count != state.tellingHistory.count {
                fail("choice lost by a save", "")
            }
            state = loaded
        } catch { fail("feed cannot be saved", "\(error)") }
        do {
            let assets = try decoder.decode([AssetRecord].self, from: encoder.encode(library.assets))
            let signals = try decoder.decode([String: VisionSignals].self, from: encoder.encode(library.signals))
            if assets.count != library.assets.count || signals.count != library.signals.count {
                fail("photographs lost by a save", "")
            }
            library.assets = assets
            library.signals = signals
        } catch { fail("library cannot be saved", "\(error)") }
        // A feed that comes back from disk is not ranked into another one.
        let before = state.queue.map(\.id)
        let again = run(input(state, isFinished: true)).state.queue.map(\.id)
        if Array(again.prefix(before.count)) != before { fail("order changed by a load", "") }
    }
}

private extension Zip2Sequence where Sequence1.Element: Equatable, Sequence1.Element == Sequence2.Element {
    var firstIndexOfDifference: Int {
        var index = 0
        for (one, other) in self { if one != other { return index }; index += 1 }
        return index
    }
}
