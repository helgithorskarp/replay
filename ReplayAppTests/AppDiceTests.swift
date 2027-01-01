#if DEBUG
import Photos
import ReplayCore
import XCTest
@testable import Replay

/// Random lives with the app, thousands of events long.
///
///     REPLAY_LIBRARY=<folder> REPLAY_DICE_SECONDS=300 REPLAY_DICE_SEED=1 REPLAY_DICE_OUT=<folder>
///
/// Every seed is a small library out of the folder and a row of events, and gives the
/// same ones every time. When something breaks, the row is shortened as long as it still
/// breaks the same way, and written down with its seed. `REPLAY_DICE_ROW` plays one row
/// again, and `REPLAY_DICE_SHORTEN` is how many seconds go into shortening one. The row in
/// hand is always in `row.txt`, so that a crash has a name too, and with `REPLAY_DICE_TRACE`
/// `trace.txt` says after every event what the app is like.
@MainActor
final class AppDiceTests: XCTestCase {
    func testRandomLives() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let seconds = environment["REPLAY_DICE_SECONDS"].flatMap(Double.init),
              let library = PretendPhone.libraryFolder,
              let out = environment["REPLAY_DICE_OUT"].map({ URL(filePath: $0) })
        else { throw XCTSkip("only when somebody asks for it") }
        executionTimeAllowance = seconds * 3
        let first = environment["REPLAY_DICE_SEED"].flatMap(UInt64.init) ?? 1
        let world = try DiceWorld(folder: library)
        let patience = environment["REPLAY_DICE_SHORTEN"].flatMap(Double.init) ?? 45
        defer {
            PretendPhone.removeLibraryFile()
            DeferredFetchGate.shared.pretended = nil
        }
        let atRow = out.appending(path: "row.txt")
        let began = ContinuousClock.now
        func spent() -> Double { (ContinuousClock.now - began) / .seconds(1) }

        if let row = environment["REPLAY_DICE_ROW"], !row.isEmpty {
            let life = DiceLife(seed: first, world: world, row: try DiceEvent.row(row), at: atRow)
            let failure = await life.play()
            report(["again": failure?.words ?? "nothing broke"], to: out)
            return XCTAssertNil(failure?.words)
        }

        var spentOn: [String: Double] = [:]
        var lives = 0, events = 0, posts = 0, hearts = 0, hidden = 0, ends = 0
        var found: [String: [String: Any]] = [:]
        var seed = first
        while spent() < seconds {
            let row = DiceEvent.row(seed: seed)
            let life = DiceLife(seed: seed, world: world, row: row, at: atRow)
            let failure = await life.play()
            lives += 1
            spentOn.merge(life.seconds, uniquingKeysWith: +)
            events += life.played
            posts += life.postsSeen
            hearts += life.heartsGiven
            hidden += life.putAway
            ends += life.timesEnded
            if let failure {
                if var known = found[failure.kind] {
                    known["times"] = (known["times"] as? Int ?? 1) + 1
                    found[failure.kind] = known
                } else {
                    print("DICE seed \(seed) broke: \(failure.words)")
                    let (short, times) = await shortened(
                        Array(row.prefix(failure.at + 1)), of: seed, kind: failure.kind,
                        world: world, at: atRow, within: patience
                    )
                    found[failure.kind] = [
                        "seed": "\(seed)", "words": failure.words, "times": 1,
                        "row": DiceEvent.words(short), "again": times,
                    ]
                }
            }
            seed += 1
            say(isWhole: false)
        }
        say(isWhole: true)
        print("DICE \(events) events in \(lives) lives, \(found.count) kinds of failure")
        XCTAssertTrue(found.isEmpty, "\(found.keys.sorted())")

        // After every life, for a Mac that is too slow for the last one.
        func say(isWhole: Bool) {
            report([
                "whole": isWhole,
                "lives": lives, "events": events, "posts": posts, "hearts": hearts,
                "hidden": hidden, "ends": ends, "seconds": Int(spent()), "seed": "\(first)",
                "photographs": world.records.count, "found": found,
                "spent": spentOn.mapValues { ($0 * 10).rounded() / 10 },
            ], to: out)
        }
    }

    /// A heart the app does not write is gone when the app is killed, and the dice only
    /// sees that when nothing here writes it.
    func testAHeartThatWasNeverWrittenIsLost() async throws {
        guard let library = PretendPhone.libraryFolder else {
            throw XCTSkip("only over a folder of photographs")
        }
        let world = try DiceWorld(folder: library)
        defer {
            PretendPhone.removeLibraryFile()
            DeferredFetchGate.shared.pretended = nil
        }
        for isForgotten in [false, true] {
            PretendPhone.forgetDefaults()
            let phone = try PretendPhone()
            phone.readsNothing = true
            phone.inLibrary = Set(world.records.prefix(60).map(\.stableID))
            phone.network(wifi: true, charging: true)
            phone.writeLibrary()
            await phone.open()
            let isResting = await phone.rest(within: 90)
            XCTAssertTrue(isResting)
            let post = try XCTUnwrap(phone.post)
            phone.model.toggleLike(post)
            if isForgotten {
                phone.model.pendingReaderSave?.cancel()
                phone.model.pendingReaderSave = nil
            }
            let row = DiceEvent(kind: .killed, pick: 0, milliseconds: 0)
            let life = DiceLife(seed: 1, world: world, row: [row], at: phone.folder)
            try await life.play(row, on: phone)
            XCTAssertEqual(phone.model.isLiked(post), !isForgotten)
            try await phone.end()
            try? FileManager.default.removeItem(at: phone.folder)
        }
    }

    private func report(_ result: [String: Any], to out: URL) {
        try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            .write(to: out.appending(path: "result.json"))
    }

    /// The shortest row that still breaks in the same way, as far as there is time, and
    /// how often it did when it was played three times more.
    private func shortened(
        _ row: [DiceEvent], of seed: UInt64, kind: String, world: DiceWorld, at: URL,
        within seconds: Double
    ) async -> ([DiceEvent], String) {
        let began = ContinuousClock.now
        func hasTime() -> Bool { ContinuousClock.now - began < .seconds(seconds) }
        func breaks(_ row: [DiceEvent]) async -> Bool {
            await DiceLife(seed: seed, world: world, row: row, at: at).play()?.kind == kind
        }
        var row = row
        var size = max(1, row.count / 2)
        while hasTime() {
            var start = 0
            var hasShrunk = false
            while start < row.count, hasTime() {
                var fewer = row
                fewer.removeSubrange(start..<min(start + size, row.count))
                if await breaks(fewer) {
                    row = fewer
                    hasShrunk = true
                } else {
                    start += size
                }
            }
            if size == 1, !hasShrunk { break }
            size = max(1, size / 2)
        }
        var times = 0
        for _ in 0..<3 where await breaks(row) { times += 1 }
        return (row, "\(times) of 3")
    }
}

// MARK: - What can happen

struct DiceEvent: Equatable {
    enum Kind: String, CaseIterable {
        case swipe, back, leap, top
        case heart, unheart, loved
        case hide, undo, never, unhide, unhideAll
        case photo, photos, gone, many, changed
        case yes, no, late, wifi, noWifi, charger, ask
        case memory, song, page, year, startOver
        case away, ended, killed, nextDay, nextDayOpen
        case pause, rest

        /// What a reader has decided and expects to find again.
        var isAChoice: Bool { [.heart, .unheart, .hide, .undo, .never, .unhide].contains(self) }

        /// How often out of all of them.
        var weight: Int {
            switch self {
            case .swipe: 60
            case .back: 6
            case .heart, .pause: 10
            case .hide, .rest: 5
            case .gone: 7
            case .leap, .undo, .never, .unhide, .photo, .page: 4
            case .top, .unheart, .loved, .photos, .changed, .song, .memory: 3
            case .away, .ended, .killed, .nextDay, .nextDayOpen: 3
            case .yes, .no, .late, .wifi, .noWifi, .charger, .ask, .year: 2
            case .many, .unhideAll, .startOver: 1
            }
        }
    }

    var kind: Kind
    /// Which one: of the posts, the photographs, the years.
    var pick: Int
    /// How long somebody waits afterwards.
    var milliseconds: Int

    static func row(seed: UInt64, length: Int = 160) -> [DiceEvent] {
        var numbers = SeededNumbers(seed)
        let bag = Kind.allCases.flatMap { Array(repeating: $0, count: $0.weight) }
        // Some never wait, and some take their time.
        let hurry = numbers.below(3)
        var row = (0..<length).map { _ in
            let wait = numbers.below(10)
            return DiceEvent(
                kind: bag[numbers.below(bag.count)], pick: numbers.below(10_000),
                milliseconds: wait < 5 + hurry ? 0 : wait < 9
                    ? numbers.below(120) : numbers.below(1_200)
            )
        }
        // Nearly every other event writes the reader's file along the way. What somebody has
        // just decided must be on the disk without them, so sometimes the app is killed next.
        for at in row.indices.dropLast() where row[at].kind.isAChoice && numbers.below(5) == 0 {
            row[at + 1] = DiceEvent(kind: .killed, pick: 0, milliseconds: 0)
        }
        return row
    }

    static func words(_ row: [DiceEvent]) -> String {
        row.map { "\($0.kind.rawValue):\($0.pick):\($0.milliseconds)" }.joined(separator: " ")
    }

    static func row(_ words: String) throws -> [DiceEvent] {
        try words.split(separator: " ").map { word in
            let parts = word.split(separator: ":").map(String.init)
            guard parts.count == 3, let kind = Kind(rawValue: parts[0]),
                  let pick = Int(parts[1]), let wait = Int(parts[2])
            else { throw CocoaError(.formatting) }
            return DiceEvent(kind: kind, pick: pick, milliseconds: wait)
        }
    }
}

/// The photographs there are to choose from.
struct DiceWorld {
    struct Index: Decodable { var assets: [AssetRecord] }

    let records: [AssetRecord]
    let byID: [String: AssetRecord]

    init(folder: URL) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        records = try decoder.decode(
            Index.self, from: Data(contentsOf: folder.appending(path: "index.json"))
        ).assets
        byID = Dictionary(records.map { ($0.stableID, $0) }) { first, _ in first }
    }
}

// MARK: - One life

@MainActor
final class DiceLife {
    struct Failure {
        let words: String
        let at: Int
        var kind: String { String(words.prefix { $0 != ":" }) }
    }

    private let world: DiceWorld
    private let row: [DiceEvent]
    private let seed: UInt64
    private let at: URL
    private var numbers: SeededNumbers
    private var phone: PretendPhone!
    private var failure: String?

    private(set) var played = 0
    private(set) var postsSeen = 0
    private(set) var heartsGiven = 0
    private(set) var putAway = 0
    private(set) var timesEnded = 0
    private(set) var seconds: [String: Double] = [:]

    // What the reader did, written down here and nowhere in the app.
    private var loved: [PostSpec] = []
    private var hiddenStories: [PostSpec] = []
    private var neverShown: [PostSpec] = []
    /// The photographs of every post that was read, and when.
    private var pagesRead: [(at: Date, photographs: Set<String>)] = []
    private var read: [Set<String>] { pagesRead.map(\.photographs) }
    /// Since when it counts: whoever had read most of a feed gets a new one from its
    /// beginning (`FeedState.startsAgain`).
    private var readCountsSince: Date?
    private var pages: [String: Set<String>] = [:]
    /// Came back because somebody asked for it, and stands where they are.
    private var broughtBack: Set<String> = []
    /// The photographs of what was asked for. It can come a moment later.
    private var askedBack: Set<String> = []
    private var datesHaveChanged = false

    // What was true before the event.
    private var orderBefore: [String] = []
    private var wasFinished = false
    private var reachedBefore = 0
    private var photographsBefore: [String: [String]] = [:]
    private var promisedBefore = ""
    private var wasAway = false
    private var waitingSince: ContinuousClock.Instant?
    private var lookingSince: ContinuousClock.Instant?

    /// Nobody waits longer than this for something that does not move.
    private static let patience = 90.0

    init(seed: UInt64, world: DiceWorld, row: [DiceEvent], at: URL) {
        self.seed = seed
        self.world = world
        self.row = row
        self.at = at
        numbers = SeededNumbers(seed ^ 0xD1CE)
    }

    func play() async -> Failure? {
        do {
            PretendPhone.forgetDefaults()
            phone = try PretendPhone()
            // Reading the writing on them takes most of the time. Some do it all the same.
            phone.readsNothing = numbers.below(4) > 0
            fillLibrary()
            phone.network(wifi: numbers.below(2) == 0, charging: numbers.below(3) == 0)
            phone.writeLibrary()
            note(0)
            await phone.open()
            // Most have a feed before they do anything, and some do not wait for it.
            if numbers.below(4) > 0 { await rest() }
            check()
            for (index, event) in row.enumerated() where failure == nil {
                note(index + 1)
                before()
                let began = ContinuousClock.now
                defer {
                    seconds[event.kind.rawValue, default: 0]
                        += (ContinuousClock.now - began) / .seconds(1)
                }
                try await play(event)
                await Task.yield()
                if event.milliseconds > 0 {
                    try? await Task.sleep(for: .milliseconds(event.milliseconds))
                }
                played += 1
                trace(index, event.kind.rawValue)
                check()
                if failure != nil { return await finish(at: index) }
            }
            if failure == nil {
                await rest()
                check()
                if failure == nil { try await reopen(afterHours: 1); await rest(); check() }
            }
        } catch {
            fail("the test itself: \(error)")
        }
        return await finish(at: max(0, row.count - 1))
    }

    private func finish(at index: Int) async -> Failure? {
        postsSeen = max(postsSeen, phone?.posts.count ?? 0)
        // The next life has this process to itself.
        if let phone { try? await phone.end(); try? FileManager.default.removeItem(at: phone.folder) }
        DeferredFetchGate.shared.onChange = nil
        let last = row.indices.contains(index) ? DiceEvent.words([row[index]]) : ""
        return failure.map { Failure(words: "\($0) (event \(index), \(last))", at: index) }
    }

    private func note(_ count: Int) {
        try? "\(seed) \(DiceEvent.words(Array(row.prefix(count))))"
            .write(to: at, atomically: false, encoding: .utf8)
    }

    /// What broke first counts.
    private func fail(_ words: String) { failure = failure ?? words }

    // MARK: The library

    /// A run of days out of the whole library, or a handful from all over it. Somebody
    /// with a dozen photographs, somebody with a few hundred.
    private func fillLibrary() {
        let all = world.records
        let size = [12, 30, 60, 100, 160][numbers.below(5)]
        if numbers.below(2) == 0 {
            let start = numbers.below(max(1, all.count - size))
            phone.inLibrary = Set(all[start..<min(all.count, start + size)].map(\.stableID))
        } else {
            phone.inLibrary = Set((0..<size).map { _ in all[numbers.below(all.count)].stableID })
        }
    }

    private func arrive(_ count: Int, pick: Int, today: Bool) {
        let absent = world.records.filter { !phone.inLibrary.contains($0.stableID) }
        guard !absent.isEmpty else { return }
        let start = pick % absent.count
        for record in absent[start..<min(absent.count, start + count)] {
            phone.inLibrary.insert(record.stableID)
            if today { phone.takenToday.insert(record.stableID) }
        }
        phone.writeLibrary()
        phone.model.noteLibraryChange()
    }

    // MARK: The events

    private func before() {
        orderBefore = phone.posts.map(\.id)
        photographsBefore = Dictionary(
            phone.posts.map { ($0.id, $0.orderedAssetIDs) }, uniquingKeysWith: { first, _ in first }
        )
        wasFinished = phone.model.firstPassComplete
        reachedBefore = orderBefore.firstIndex { $0 == phone.turnedTo }.map { $0 + 1 } ?? 0
        promisedBefore = promise
        wasAway = false
        phone.forgetPagesTakenAway()
        if let post = phone.post { pages[post.id] = Set(post.orderedAssetIDs) }
        postsSeen = max(postsSeen, orderBefore.count)
    }

    /// What the app has promised to leave where it is.
    private var promise: String {
        let reveal = phone.model.persisted.feedState.streamingReveal
        let places = (reveal?.revealedPostIDs ?? [])
            .map { "\(orderBefore.firstIndex(of: $0) ?? -1)" }.joined(separator: " ")
        return "promised [\(places)], seen \(reveal?.seenDepth ?? -1),"
            + " moved \(reveal?.movedPostCount ?? -1), visit \(phone.model.visitNumber),"
            + " finished \(phone.model.firstPassComplete)"
    }

    /// One event on a phone that is there already.
    func play(_ event: DiceEvent, on phone: PretendPhone) async throws {
        self.phone = phone
        try await play(event)
    }

    private func play(_ event: DiceEvent) async throws {
        let model = phone.model
        let posts = phone.posts
        let pick = event.pick
        switch event.kind {
        case .swipe: phone.swipe(by: 1)
        case .back: phone.swipe(by: -1)
        case .leap: phone.swipe(by: 2 + pick % 9)
        case .top: if !posts.isEmpty { model.requestBackToTop() }
        case .heart:
            guard let post = phone.post, !model.isLiked(post) else { break }
            model.toggleLike(post)
            loved.append(post)
            heartsGiven += 1
        case .unheart:
            guard let post = phone.post, model.isLiked(post) else { break }
            model.toggleLike(post)
            loved.removeAll { post.tellsAll(of: $0, without: model.wasDeleted) }
        case .loved:
            // Loved is opened, one heart may be taken away in there, and it is closed.
            guard !posts.isEmpty else { break }
            let shelf = model.lovedPosts
            model.lovedShelf = shelf
            if pick % 3 == 0, !shelf.isEmpty {
                let post = shelf[pick % shelf.count]
                model.toggleLike(post)
                loved.removeAll { post.tellsAll(of: $0, without: model.wasDeleted) }
                // Its photographs may have left it since the heart was given.
                loved.removeAll { mine in
                    !model.persisted.feedState.readerChoices.isLoved(mine) && mine.id == post.id
                }
            }
            model.lovedShelf = nil
        case .hide:
            guard let post = phone.post else { break }
            model.hide(post: post, undoLifetime: .milliseconds(700))
            hiddenStories.append(post)
            broughtBack.remove(post.id)
            putAway += 1
        case .undo:
            guard let hidden = model.justHidden?.slot.post else { break }
            let id = hidden.id
            model.undoHide()
            hiddenStories.removeAll { $0.id == id }
            nothingElseHides(hidden.orderedAssetIDs)
            broughtBack.insert(id)
        case .never:
            guard let post = phone.post else { break }
            model.neverShowMedia(in: post)
            neverShown.append(post)
            putAway += 1
        case .unhide:
            let items = model.hiddenItems.filter { !$0.isFromBefore }
            guard !items.isEmpty else { break }
            let item = items[pick % items.count]
            askedBack.formUnion(item.assetIDs)
            model.showAgain(item)
            if item.isStory {
                hiddenStories.removeAll { "story:" + $0.id == item.id }
            } else {
                mayBeShown(item)
            }
            nothingElseHides(item.assetIDs)
            broughtBack.formUnion(Set(phone.posts.map(\.id)).subtracting(orderBefore))
        case .unhideAll:
            // What is not in the list, or from before the year, stays where it is.
            let items = model.hiddenItems.filter { !$0.isFromBefore }
            guard !items.isEmpty else { break }
            let ids = Set(items.map(\.id))
            askedBack.formUnion(items.flatMap(\.assetIDs))
            model.showAllHiddenAgain()
            hiddenStories.removeAll { ids.contains("story:" + $0.id) }
            items.filter { !$0.isStory }.forEach(mayBeShown)
            for item in items { nothingElseHides(item.assetIDs) }
            broughtBack.formUnion(Set(phone.posts.map(\.id)).subtracting(orderBefore))
        case .photo: arrive(1, pick: pick, today: true)
        case .photos: arrive(2 + pick % 12, pick: pick, today: pick % 2 == 0)
        case .many: arrive(110, pick: pick, today: false)
        case .gone:
            // Some of the post on the glass, of one that was read before, or from anywhere.
            var gone: [String] = []
            if pick % 3 == 0, let post = phone.post {
                gone = Array(post.orderedAssetIDs.prefix(1 + pick % 4))
            } else if pick % 3 == 1, !read.isEmpty {
                gone = Array(read[pick % read.count].sorted().prefix(1 + pick % 4))
            } else {
                let here = phone.inLibrary.sorted()
                if !here.isEmpty {
                    gone = (0..<(1 + pick % 5)).map { here[(pick + $0 * 7) % here.count] }
                }
            }
            phone.inLibrary.subtract(gone)
            phone.writeLibrary()
            model.noteLibraryChange()
        case .changed:
            let here = phone.inLibrary.sorted()
            guard !here.isEmpty else { break }
            phone.takenToday.formSymmetricDifference([here[pick % here.count]])
            datesHaveChanged = true
            phone.writeLibrary()
            model.noteLibraryChange()
        case .yes: phone.iCloud = nil; phone.writeLibrary()
        case .no: phone.iCloud = "fails"; phone.writeLibrary()
        case .late: phone.iCloud = "slow"; phone.writeLibrary()
        case .wifi: phone.network(wifi: true, charging: false)
        case .noWifi: phone.network(wifi: false, charging: false)
        case .charger: phone.network(wifi: true, charging: true)
        case .ask: if model.phase == .ready { _ = await model.fetchWaitingPhotos() }
        case .memory: model.giveMemoryBack()
        case .song: if let post = phone.post { model.playAnotherSong(for: post) }
        case .page:
            guard let post = phone.post else { break }
            model.recordCarouselPage(pick % post.orderedAssetIDs.count, for: post.id)
        case .year:
            guard model.phase == .ready || model.phase == .emptyLibrary else { break }
            let years = model.yearsToBeginWith
            model.begin(with: years.isEmpty || pick % 3 == 0 ? nil : years[pick % years.count])
        case .startOver:
            guard model.phase == .ready || model.phase == .emptyLibrary else { break }
            await model.startOverFromScratch()
            if !phone.posts.isEmpty || !model.lovedPosts.isEmpty || !model.hiddenItems.isEmpty {
                fail("start over left something: \(phone.posts.count) posts")
            }
            forgetTheReader()
            await model.requestPhotoPermission()
        case .away:
            wasAway = true
            await phone.leave()
            try? await Task.sleep(for: .milliseconds(pick % 600))
            phone.comeBack()
        case .ended: try await reopen(afterHours: 0.5)
        case .nextDayOpen: try await reopen(afterHours: 30)
        case .nextDay:
            await phone.leave()
            try? await Task.sleep(for: .milliseconds(pick % 600))
            phone.comeBack(afterHours: 30)
        case .killed:
            // What the reader did is on the disk in a moment, whatever else goes on.
            guard await phone.waitForItsWrite() else {
                return fail("the reader's file is never written")
            }
            try await endAndOpen()
        case .pause: try? await Task.sleep(for: .milliseconds(200 + pick % 600))
        case .rest: await rest()
        }
        phone.look()
    }

    /// What the line in the list holds comes back, and nothing else does: of a post that was
    /// partly out of reach the rest has a line of its own.
    private func mayBeShown(_ item: HiddenItem) {
        let line = item.id.replacing("#rest", with: "")
        let own = neverShown.contains { "photos:" + $0.id == line }
        neverShown = neverShown.compactMap { post in
            guard !own || "photos:" + post.id == line else { return post }
            return post.keepingOnly { !item.assetIDs.contains($0) }
        }
    }

    /// What was asked for is in the feed, also when other hidden posts had all of it.
    private func nothingElseHides(_ back: [String]) {
        guard Set(back).isSubset(of: hiddenStories.flatMap(\.orderedAssetIDs)) else { return }
        hiddenStories = hiddenStories.compactMap { $0.keepingOnly { !back.contains($0) } }
    }

    private func forgetTheReader() {
        phone.forgetThePlace()
        loved = []
        hiddenStories = []
        neverShown = []
        pagesRead = []
        broughtBack = []
        orderBefore = []
    }

    private func reopen(afterHours hours: Double) async throws {
        await phone.leave()
        phone.pass(hours: hours)
        try await endAndOpen(isSameVisit: hours < 6)
    }

    private func endAndOpen(isSameVisit: Bool = true) async throws {
        timesEnded += 1
        // What came in since the last look is on the screen by now.
        phone.look()
        let place = phone.turnedTo
        let wasThere = place.map { id in phone.posts.contains { $0.id == id } } ?? false
        let wasFinished = phone.model.firstPassComplete
        let stands = phone.isAtRest
        orderBefore = []
        try await phone.end()
        await phone.open()
        guard phone.model.phase != .restoring else { return fail("the app does not open") }
        // Back where they were.
        if isSameVisit, wasFinished, stands, wasThere, let place, phone.model.phase == .ready,
           phone.posts.contains(where: { $0.id == place }), phone.page != place {
            fail("the reader's place is lost: \(place) was open")
        }
    }

    /// Everything has come to rest, and what is asked for has an answer.
    private func rest() async {
        if phone.iCloud == "slow" {
            phone.iCloud = nil
            phone.writeLibrary()
        }
        guard await phone.rest(within: Self.patience) else {
            let model = phone.model
            return fail("it never comes to rest: \(model.phase), indexing \(model.isIndexing),"
                + " check \(model.libraryCheck != nil), refill \(model.refillIsOwed),"
                + " \(model.persisted.feedState.queue.count) posts made, \(model.posts.count) to be read,"
                + " \(phone.inLibrary.count) in the library, first pass over \(model.firstPassComplete)")
        }
        phone.look()
        let unanswered = await phone.askForThePage(within: 20)
        if !unanswered.isEmpty { fail("a photograph asked for never ends: \(unanswered.count)") }
        checkAtRest()
    }

    // MARK: What has to be true

    private func known(_ id: String) -> Bool { phone.model.assetsByStableID[id] != nil }

    private func trace(_ index: Int, _ event: String) {
        let environment = ProcessInfo.processInfo.environment
        guard environment["REPLAY_DICE_TRACE"] != nil, let out = environment["REPLAY_DICE_OUT"]
        else { return }
        let model = phone.model
        let left = phone.posts.count { $0.orderedAssetIDs.contains(where: model.isLeftOut) }
        let line = "\(index) \(event) | from \(model.firstYear?.ISO8601Format() ?? "first")"
            + " | \(model.phase) | posts \(phone.posts.count), \(left) from before"
            + " | epoch \(model.persisted.feedState.rulesEpoch ?? -1)"
            + " | finished \(model.firstPassComplete) | page \(phone.page ?? "none")\n"
        let file = URL(filePath: out).appending(path: "trace.txt")
        let before = (try? Data(contentsOf: file)) ?? Data()
        try? (before + Data(line.utf8)).write(to: file)
    }

    private func check() {
        phone.look()
        let model = phone.model
        let posts = phone.posts
        checkTheWaits()

        // What is loved.
        let choices = model.persisted.feedState.readerChoices
        let never = Set(neverShown.flatMap(\.orderedAssetIDs))
        let shelf = model.lovedPosts.map { Set($0.orderedAssetIDs) }
        for post in loved {
            guard choices.isLoved(post) else {
                fail("a heart is lost: \(post.id)")
                break
            }
            let visible = Set(post.orderedAssetIDs.filter { known($0) && !never.contains($0) })
            if !visible.isEmpty, !shelf.contains(where: { $0.isSuperset(of: visible) }) {
                fail("a loved post is not among the loved: \(post.id)")
            }
        }
        if choices.loved.count > loved.count {
            fail("a heart nobody gave: \(choices.loved.count) for \(loved.count)")
        }

        // What is hidden.
        for post in posts + model.lovedPosts {
            if !never.isDisjoint(with: post.orderedAssetIDs) {
                fail("a photograph that is never to be shown is shown: \(post.id)")
            }
        }
        for post in posts {
            for hidden in hiddenStories {
                if hidden.tellsTheSameStory(as: post)
                    || Set(post.orderedAssetIDs).isSubset(of: hidden.orderedAssetIDs),
                    !orderBefore.contains(post.id) || post.id == hidden.id {
                    let hiddenOnes = Set(hidden.orderedAssetIDs)
                    fail("a hidden post is shown: \(post.id) for \(hidden.id),"
                        + " \(post.orderedAssetIDs.count { hiddenOnes.contains($0) })"
                        + " of its \(post.orderedAssetIDs.count) photographs,"
                        + " and \(hiddenOnes.count) were hidden")
                }
            }
        }
        for post in model.persisted.preferences.hiddenPostIDs
        where !hiddenStories.contains(where: { $0.id == post }) {
            fail("hidden and nobody hid it: \(post)")
        }
        checkTheHiddenList()

        // The page on the glass.
        if Set(posts.map(\.id)).count != posts.count { fail("a post stands twice in the feed: ") }
        if model.phase == .ready, !posts.isEmpty {
            if phone.post == nil { fail("nothing on the glass: \(posts.count) posts") }
            if let page = phone.page, model.onScreenPostID != page {
                fail("the page on the glass is another one than the app thinks: \(page)")
            }
        }
        checkTheOrder(posts)
        noteWhatIsRead()
    }

    private func checkTheWaits() {
        let model = phone.model
        let now = ContinuousClock.now
        waitingSince = phone.isOpen && (model.phase == .indexing || model.phase == .restoring)
            ? waitingSince ?? now : nil
        lookingSince = phone.isOpen && model.isLookingAtPhotos ? lookingSince ?? now : nil
        for since in [waitingSince, lookingSince].compactMap(\.self)
        where now - since > .seconds(Self.patience * 4) && phone.iCloud != "slow" {
            fail("a wait does not end: \(model.phase)")
        }
        if case .failed = model.phase { fail("the app says it failed: \(model.phase)") }
    }

    private func checkTheHiddenList() {
        let items = phone.model.hiddenItems
        for (posts, isStory) in [(hiddenStories, true), (neverShown, false)] {
            for post in posts where post.orderedAssetIDs.contains(where: known) {
                guard let item = items.first(where: { item in
                    item.isStory == isStory
                        && !Set(item.assetIDs).isDisjoint(with: post.orderedAssetIDs)
                }) else {
                    fail("something hidden is not in the list: \(post.id)")
                    continue
                }
                if item.dateText.isEmpty, item.title.isEmpty {
                    fail("something hidden has no name in the list: \(post.id)")
                }
            }
        }
    }

    /// A visit opens on what nobody has read, and what was read last stands above that. What
    /// comes later goes in where the reader has not been, except what they know already: that
    /// goes to the end. And nothing changes places under them.
    private func checkTheOrder(_ posts: [PostSpec]) {
        let model = phone.model
        if let began = phone.takeOrderOfTheVisit() {
            broughtBack = []
            askedBack = []
            orderBefore = []
            if model.persisted.feedState.readThroughAt != readCountsSince {
                readCountsSince = model.persisted.feedState.readThroughAt
                let since = readCountsSince ?? .distantPast
                pagesRead.removeAll { $0.at <= since }
            }
            let above = began.firstIndex { $0.id == phone.openedOn } ?? 0
            checkReadComesLast(
                Array(began.dropFirst(above)), all: true, "a read post stands before an unread one"
            )
            for post in began.prefix(above)
            where read.allSatisfy({ $0.isDisjoint(with: post.orderedAssetIDs) }) {
                fail("nobody has read what stands above the first page of a visit: \(post.id),"
                    + " and the app thinks \(theAppHasRead(post.id))")
            }
        }
        guard model.phase == .ready, model.firstPassComplete else { return }
        // A feed in the making takes a new shape beyond the pages somebody turned to.
        if wasFinished, !orderBefore.isEmpty {
            checkReadComesLast(posts, all: false, "a read post comes in before an unread one")
        }
        let ids = posts.map(\.id)
        // What is left of a post with a deleted photograph has a place of its own.
        let whole = posts.filter { photographsBefore[$0.id] == $0.orderedAssetIDs }.map(\.id)
        var stayed = Set(whole).intersection(orderBefore).subtracting(broughtBack)
        guard wasFinished else {
            // While the feed is being made, what the reader has turned to stands still.
            let reached = orderBefore.prefix(reachedBefore).filter(stayed.contains)
            if !ids.filter(stayed.contains).starts(with: reached) {
                fail("the feed in the making moved a page that was read:"
                    + " \(places(of: ids, stayed)), read to \(reachedBefore), before \(promisedBefore), after \(promise)")
            }
            return phone.forgetPagesTakenAway()
        }
        // While nobody was looking, what nobody has read was arranged once more.
        if wasAway {
            let known = VisitOrder.readDates(
                queue: posts, tellingHistory: model.persisted.feedState.tellingHistory
            )
            stayed = stayed.filter { known[$0] != nil }
        }
        if orderBefore.filter(stayed.contains) != ids.filter(stayed.contains) {
            fail("the feed changed its order under the reader: \(places(of: ids, stayed)),"
                + " on \(phone.page.flatMap(orderBefore.firstIndex) ?? -1), rest \(phone.isAtRest)")
        }
        for page in phone.pagesTakenAway
        where !hiddenStories.contains(where: { $0.id == page })
            && !neverShown.contains(where: { $0.id == page })
            && ids.contains(page) == false && mayStay(page) {
            fail("the page on the glass was taken away: \(page), \(whatIsKnown(ofPage: page))")
        }
        phone.forgetPagesTakenAway()
    }

    /// Where these posts stood before, in the order they have now.
    private func places(of ids: [String], _ stayed: Set<String>) -> String {
        ids.filter(stayed.contains)
            .map { id in "\(orderBefore.firstIndex(of: id) ?? -1)" }.joined(separator: " ")
    }

    private func whatIsKnown(ofPage page: String) -> String {
        let state = phone.model.persisted
        return (pages[page] ?? []).sorted().map { id in
            let signal = state.signals[id]
            return "\(signal == nil ? "never read" : "read"),"
                + " cleared \(ReadBeforeShow.isCleared(signal)),"
                + " \(state.ioFailureReasons[id] ?? "no failure"),"
                + " taken \(phone.model.assetsByStableID[id]?.creationDate.ISO8601Format() ?? "?"),"
                + " left out \(phone.model.isLeftOut(id)),"
                + " shown elsewhere \(phone.posts.contains { $0.orderedAssetIDs.contains(id) })"
        }.joined(separator: "; ")
            + "; the feed begins \(phone.model.firstYear?.ISO8601Format() ?? "with the first"),"
            + " \(phone.model.phase), \(phone.posts.count) posts"
    }

    private func mayStay(_ id: String) -> Bool {
        // Hidden with another post, or gone from the library when the app was away. What was
        // taken today is moved back when the pretend library gets something later, and can
        // then lie before the year the feed begins with.
        guard let photographs = pages[id] else { return false }
        let never = Set(neverShown.flatMap(\.orderedAssetIDs))
        return never.isDisjoint(with: photographs) && photographs.isSubset(of: phone.inLibrary)
            && !photographs.contains(where: phone.model.isLeftOut)
    }

    /// Of `all` the posts, or of those that came in just now, before the ones that were
    /// there. New ones may stand behind a read one: they come in threes, with a page
    /// between them, and that can be one the reader knows.
    private func checkReadComesLast(_ posts: [PostSpec], all: Bool, _ words: String) {
        let old = Set(orderBefore)
        var first: String?
        for post in posts where !broughtBack.contains(post.id)
            && !askedBack.isSuperset(of: post.orderedAssetIDs) {
            let photographs = Set(post.orderedAssetIDs)
            // With one new photograph in it, it comes in as something new.
            let isKnown = read.contains {
                all ? $0.intersection(photographs).count * 2 > photographs.count
                    : photographs.isSubset(of: $0)
            }
            if isKnown, all || !old.contains(post.id) {
                first = first ?? post.id
            } else if let first, all || old.contains(post.id),
                      read.allSatisfy({ $0.isDisjoint(with: photographs) }) {
                fail("\(words): \(first) before \(post.id),"
                    + " at \(posts.firstIndex { $0.id == post.id } ?? -1) of \(posts.count),"
                    + " and the app thinks \(theAppHasRead(first)) and \(theAppHasRead(post.id)),"
                    + " \(whereItWas(first))")
                return
            }
        }
    }

    /// The posts that had its photographs before, by their places.
    private func whereItWas(_ id: String) -> String {
        guard let post = phone.posts.first(where: { $0.id == id }) else { return "nowhere" }
        let places = orderBefore.enumerated().filter { _, old in
            !Set(photographsBefore[old] ?? []).isDisjoint(with: post.orderedAssetIDs)
        }
        return "made of the posts at \(places.map(\.offset))"
    }

    private func theAppHasRead(_ id: String) -> String {
        let state = phone.model.persisted.feedState
        return VisitOrder.readDates(queue: state.queue, tellingHistory: state.tellingHistory)[id]
            .map { "read \(Int(-$0.timeIntervalSinceNow)) s ago" } ?? "unread"
    }

    private func noteWhatIsRead() {
        pagesRead += phone.takePagesRead().map { ($0.at, Set($0.post.orderedAssetIDs)) }
    }

    /// What holds when nothing is left to do.
    private func checkAtRest() {
        let model = phone.model
        let library = Set(model.persisted.assets.map(\.stableID))
        if library != phone.inLibrary, !model.libraryLooksEmpty {
            fail("the library is not what the app thinks: \(library.count) known,"
                + " \(phone.inLibrary.count) there")
        }
        for post in phone.posts where post.id != phone.page {
            if !post.orderedAssetIDs.allSatisfy(phone.inLibrary.contains) {
                fail("a deleted photograph is shown: \(post.id)")
            }
        }
        // Looked at, refused or waiting: nobody has forgotten one.
        guard model.firstPassComplete else {
            if model.phase == .ready { fail("the first pass stopped half way: ") }
            return
        }
        let wanted = MetadataPrefilter.run(
            assets: model.persisted.assets,
            exclusions: MetadataExclusions(feedState: model.persisted.feedState),
            configuration: AppModel.pipelineConfiguration
        ).includedAssets
        let forgotten = wanted.filter {
            !model.persisted.checkpoint.scoredAssetIDs.contains($0.stableID)
                && model.persisted.ioFailureReasons[$0.stableID] == nil
        }
        if !forgotten.isEmpty { fail("photographs nobody looked at: \(forgotten.count)") }
        if !model.feedIsWhole {
            fail("posts are held back for ever: \(model.posts.count) of"
                + " \(model.persisted.feedState.queue.count)")
        }
    }
}
#endif
