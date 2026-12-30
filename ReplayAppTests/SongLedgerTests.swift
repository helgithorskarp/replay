#if DEBUG
import XCTest
@testable import Replay

/// What must be true of the song of a page, whatever somebody does. Every story is a feed,
/// a few songs, and somebody who turns pages, asks for other songs and changes their files.
final class SongLedgerTests: XCTestCase {
    func testTheSongsOfManyStories() {
        let stories = 20_000
        var told = Told()
        for seed in 0..<stories {
            var story = SongStory(seed: UInt64(seed))
            story.play(steps: 30, into: &told)
        }
        print("songs of \(stories) stories: \(told.counts.sorted { $0.key < $1.key })")
        XCTAssertEqual(told.broken.count, 0, told.broken.prefix(5).joined(separator: "\n"))
        // The stories did meet what they are there for.
        for name in ["page turned", "page come back to", "another song", "another song did not open",
                     "song in front broke", "first own song", "last own song gone", "gave way"] {
            XCTAssertGreaterThan(told.counts[name] ?? 0, 1_000, name)
        }
    }

    /// Some songs leave the app. The posts that had one of the others go on with it.
    func testAPostKeepsItsSongWhenOthersLeaveTheApp() {
        var changed = 0, kept = 0, changedWithTen = 0
        for seed in 0..<20_000 {
            var dice = Dice(state: UInt64(seed))
            let count = dice.roll(2...30)
            let songs = (0..<count).map { "app-\($0)" }
            let left = Set(songs.filter { _ in dice.roll(0...9) == 0 })
            let stay = songs.filter { !left.contains($0) }
            guard !stay.isEmpty else { continue }
            let posts = (0..<dice.roll(3...40)).map { "post-\($0)" }
            var ledger = SongLedger()
            ledger.playable = stay
            // As a feed is given its songs: no two pages side by side have the same.
            for (place, post) in posts.enumerated() {
                let before = place > 0 ? ledger.given[posts[place - 1]] : nil
                ledger.given[post] = songs.filter { $0 != before }.randomElement(using: &dice)
            }
            ledger.next = SongStory.turns(songs, playable: stay)
            var place = dice.roll(0...(posts.count - 1))
            for _ in 0..<60 {
                let post = posts[place]
                let song = ledger.song(of: post, in: posts)
                ledger.turn(to: post, playing: song)
                if let own = ledger.given[post], !left.contains(own) {
                    kept += song == own ? 1 : 0
                    changed += song == own ? 0 : 1
                    if stay.count >= 10, song != own { changedWithTen += 1 }
                }
                place = dice.roll(0...9) == 0 ? dice.roll(0...(posts.count - 1))
                    : min(max(place + (dice.roll(0...3) == 0 ? -1 : 1), 0), posts.count - 1)
            }
        }
        print("songs that stay when others leave: \(kept) kept, \(changed) changed")
        XCTAssertGreaterThan(kept, 100_000)
        XCTAssertEqual(changedWithTen, 0)
        XCTAssertLessThan(Double(changed) / Double(kept + changed), 0.01)
    }

    /// The page between two with one song has left. The one turned to gives way, and one that
    /// somebody asked for does not.
    func testTwoPagesWithOneSongMeet() {
        for wasAskedFor in [false, true] {
            var ledger = SongLedger()
            ledger.playable = ["a", "b", "c"]
            ledger.next = SongStory.turns(["a", "b", "c"], playable: ["a", "b", "c"])
            if wasAskedFor { ledger.chosen["one"] = ["c", "a"] }
            for (post, song) in [("one", "a"), ("two", "b"), ("three", "a")] {
                ledger.turn(to: post, playing: song)
            }
            XCTAssertEqual(ledger.song(of: "three", in: ["one", "three"]), "a", "it plays")
            let song = ledger.song(of: "one", in: ["one", "three"])
            XCTAssertEqual(song == "a", wasAskedFor)
        }
    }

    /// Of three songs the one that comes next is damaged. The one sent away does not return.
    func testAnotherSongGoesOnBehindADamagedOne() {
        var ledger = SongLedger()
        let row = ["before", "here", "after"]
        ledger.playable = ["a", "b", "c"]
        ledger.next = SongStory.turns(["a", "b", "c"], playable: ledger.playable)
        ledger.given = ["before": "c", "here": "a", "after": "c"]
        ledger.turn(to: "here", playing: ledger.song(of: "here", in: row))
        XCTAssertEqual(ledger.another(for: "here", in: row), "b")
        ledger.playable = ["a", "c"]
        ledger.next = SongStory.turns(["a", "b", "c"], playable: ledger.playable)
        XCTAssertEqual(ledger.again(in: row), "c")
        XCTAssertEqual(ledger.chosen["here"], ["a", "c"])
        // Nothing else is left.
        ledger.playable = ["a"]
        ledger.next = SongStory.turns(["a", "b", "c"], playable: ledger.playable)
        XCTAssertEqual(ledger.again(in: row), "a")
        XCTAssertNil(ledger.another(for: "here", in: row))
    }
}

/// What the stories came to, and where one went wrong.
struct Told {
    var counts: [String: Int] = [:]
    var broken: [String] = []
}

struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var bits = state
        bits = (bits ^ (bits >> 30)) &* 0xBF58_476D_1CE4_E5B9
        bits = (bits ^ (bits >> 27)) &* 0x94D0_49BB_1331_11EB
        return bits ^ (bits >> 31)
    }
    mutating func roll(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &self) }
}

/// One person, their feed and their songs.
struct SongStory {
    private let seed: UInt64
    private var dice: Dice
    private var posts: [String]
    private var here: Int
    /// The app's songs, and which one the feed gave each post.
    private let app: [String]
    private var tracks: [String: String] = [:]
    /// The files they brought, and whether each would open.
    private var files: [String: Bool] = [:]
    private var order: [String] = []
    private var known: Set<String> = []
    private var dealt: [String: String] = [:]
    private var chosen: [String: [String]] = [:]
    private var ledger = SongLedger()
    /// What each page has played since the app was opened.
    private var played: [String: String] = [:]
    private var log: [String] = []

    init(seed: UInt64) {
        self.seed = seed
        dice = Dice(state: seed &* 7_919)
        posts = (0..<dice.roll(3...40)).map { "post-\($0)" }
        here = dice.roll(0...(posts.count - 1))
        app = (0..<dice.roll(1...12)).map { "app-\($0)" }
        for post in posts {
            // Now and then it is one that has left the app.
            tracks[post] = dice.roll(0...9) == 0 ? "app-gone" : app.randomElement(using: &dice)
        }
        if dice.roll(0...1) == 0 {
            for _ in 0..<dice.roll(1...12) { add() }
        }
    }

    /// The next in their order, and for one that is not among them an order of the post's own.
    static func turns(
        _ songs: [String], playable: [String]
    ) -> (String, String, Set<String>) -> String? {
        { song, post, without in
            let place = songs.firstIndex(of: song)
                ?? post.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 9_973 }
            return songs.indices.lazy.map { songs[(place + $0 + 1) % songs.count] }
                .first { $0 != song && !without.contains($0) && playable.contains($0) }
        }
    }

    private var own: [String] { order.filter { !known.contains($0) } }
    private var playable: [String] { own.isEmpty ? app : own }

    private mutating func tell() {
        let (playable, areOwn) = (playable, !own.isEmpty)
        ledger.playable = playable
        ledger.next = Self.turns(areOwn ? order : app, playable: playable)
        ledger.chosen = [:]
        ledger.given = areOwn ? [:] : tracks
        for (post, songs) in chosen {
            let songs = songs.filter { $0.hasPrefix("own") == areOwn }
            if !songs.isEmpty { ledger.chosen[post] = songs }
        }
        guard areOwn else { return }
        for post in posts {
            if dealt[post].map(order.contains) != true { dealt[post] = order.randomElement(using: &dice) }
            ledger.given[post] = dealt[post]
        }
    }

    private mutating func write(_ post: String) {
        guard let songs = ledger.chosen[post], let last = songs.last else { return }
        let areOwn = last.hasPrefix("own")
        chosen[post] = (chosen[post] ?? []).filter { $0.hasPrefix("own") != areOwn }
            + songs.filter { $0.hasPrefix("own") == areOwn }
    }

    private mutating func add() {
        let name = "own-\(dice.roll(0...30))"
        guard files[name] == nil else { return }
        files[name] = dice.roll(0...4) > 0
        order = (order + [name]).sorted()
        known.remove(name)
    }

    /// The player opens the song of the page in front, and asks again while it does not open.
    private mutating func open() {
        while let song = ledger.heard[posts[here]], files[song] == false {
            known.insert(song)
            tell()
            guard ledger.again(in: posts) != nil else { return }
            write(posts[here])
        }
    }

    private mutating func turn(to place: Int) {
        here = place
        tell()
        ledger.turn(to: posts[here], playing: ledger.song(of: posts[here], in: posts))
        open()
    }

    mutating func play(steps: Int, into told: inout Told) {
        func count(_ name: String) { told.counts[name, default: 0] += 1 }
        turn(to: here)
        played[posts[here]] = ledger.heard[posts[here]]
        for _ in 0..<steps {
            let (post, wasOwn) = (posts[here], !own.isEmpty)
            let before = ledger.heard[post]
            var mayChange = false
            func broke(_ law: String) {
                told.broken.append("story \(seed), \(law): \(before ?? "-") on \(post), then "
                    + "\(ledger.heard[posts[here]] ?? "-") on \(posts[here]); \(playable); \(log.suffix(8))")
            }
            let step = dice.roll(0...19)
            log.append("\(step)")
            switch step {
            case 0...9:
                let isJump = step == 9
                let to = isJump ? dice.roll(0...(posts.count - 1)) : here + (step < 6 ? 1 : -1)
                guard posts.indices.contains(to), to != here else { continue }
                let earlier = played[posts[to]]
                let isNext = abs(to - here) == 1
                turn(to: to)
                let now = ledger.heard[posts[to]]
                count("page turned")
                if let earlier, playable.contains(earlier) {
                    count("page come back to")
                    if now != earlier {
                        // Both pages had it written down.
                        if isNext, earlier == before { count("gave way") } else { broke("d") }
                    }
                }
                if isNext, playable.count > 1, now == before {
                    let beside = [to - 1, to + 1].filter(posts.indices.contains)
                        .compactMap { played[posts[$0]] ?? ledger.chosen[posts[$0]]?.last }
                    let wasAskedFor = (ledger.chosen[posts[to]]?.count ?? 0) > 1
                        && ledger.chosen[posts[to]]?.last == now
                    if wasAskedFor {
                        count("same song, asked for" + (playable.count > 2 ? "" : ", two songs"))
                    } else if playable.count == 2, beside.count == 2 {
                        count("same song, two songs and both pages beside it heard")
                    } else { broke("b") }
                }
                played[posts[to]] = now
                told.counts["questions", default: 0] += 1
                check().forEach(broke)
                continue
            case 10...12:
                mayChange = true
                tell()
                let next = ledger.another(for: post, in: posts)
                if next == nil {
                    if playable.count > 1 { broke("c, no other") }
                    break
                }
                count("another song")
                write(post)
                if files[next!] == false { count("another song did not open") }
                open()
                if ledger.heard[post] == before, playable.contains(where: { $0 != before }) {
                    broke("c")
                }
            case 13:
                guard let before, files[before] != nil else { continue }
                files[before] = false
                mayChange = true
                count("song in front broke")
                open()
            case 14:
                // Damaged ones are found when it is their turn, and repaired ones are there again.
                guard let file = order.randomElement(using: &dice), file != before else { continue }
                files[file]?.toggle()
                if files[file] == true { known.remove(file) }
            case 15:
                guard let file = order.randomElement(using: &dice) else { continue }
                files[file] = nil
                order.removeAll { $0 == file }
                mayChange = file == before
            case 16:
                add()
                // The first one is played at once, and it may not open.
                mayChange = !wasOwn
            case 17:
                guard posts.count > 3 else { continue }
                var place = dice.roll(0...(posts.count - 1))
                if place == here { place = (here + 1) % posts.count }
                posts.remove(at: place)
                if place < here { here -= 1 }
            case 18:
                // A heart keeps the song.
                if chosen[post] == nil, let before { chosen[post] = [before] }
            default:
                ledger = SongLedger()
                known = []
                played = [:]
                turn(to: dice.roll(0...(posts.count - 1)))
                played[posts[here]] = ledger.heard[posts[here]]
                told.counts["questions", default: 0] += 1
                check().forEach(broke)
                continue
            }
            tell()
            _ = ledger.again(in: posts)
            write(post)
            open()
            if wasOwn == own.isEmpty {
                mayChange = true
                count(wasOwn ? "last own song gone" : "first own song")
            }
            if ledger.heard[post] != before, !mayChange { broke("a") }
            played[post] = ledger.heard[post]
            told.counts["questions", default: 0] += 1
            check().forEach(broke)
        }
    }

    /// The same question twice has the same answer, whoever else is asked about in between.
    private mutating func check() -> [String] {
        tell()
        guard let song = ledger.heard[posts[here]], playable.contains(song),
              ledger.song(of: posts[here], in: posts) == song
        else { return ["the page in front plays something else"] }
        let near = Array(posts[max(0, here - 3)..<min(posts.count, here + 4)])
        let first = near.map { ledger.song(of: $0, in: posts) }
        let again = near.reversed().map { ledger.song(of: $0, in: posts) }
        return (first != again.reversed() ? ["e"] : []) + (first.contains(nil) ? ["a silent page"] : [])
    }
}
#endif
