import Foundation
import Testing
@testable import ReplayCore

/// A picture that somebody made out of a photograph is not told beside it.
@Suite("Made out of a photograph")
struct MadeFromTests {
    private static let room = Scene(1).plate(shape: (3, 4))
    /// Light and dark lie otherwise here than in what is put over it.
    private static let hall = Scene(2).plate(shape: (3, 4))

    /// The photograph, and `made` three and a half minutes later, too far apart in look and time
    /// for a copy.
    private func roll(
        _ made: GreyPlate, photograph: GreyPlate = room, header: Bool = true,
        star: Bool = false, after seconds: Double = 219
    ) -> Roll {
        var roll = Roll()
        roll.add("photograph", at: 0, print: 1, faces: 1, camera: header, plate: photograph,
                 shape: (3_024, 4_032))
        roll.add("made", at: seconds, print: 1, off: 0.7, faces: 1, star: star, camera: false,
                 plate: made, shape: (1_086, 1_448))
        roll.add("other", at: 400, print: 9, camera: true, plate: Scene(9).plate(shape: (3, 4)))
        return roll
    }

    private func posts(_ roll: Roll, _ tellings: [[String]]) throws -> [[String]] {
        try roll.lastLook(tellings).0
    }

    /// What people do to a photograph.
    static let edits: [(String, GreyPlate, GreyPlate)] = [
        ("another toy in the arms", room.with(Scene(5).plate(shape: (3, 4)), across: 0.35..<0.62, down: 0.38..<0.62), room),
        ("a band of words", room.withWords(down: 0.6..<0.72), room),
        ("cut by some per cent", Scene(1).plate(shape: (3, 4), x: 0.02, y: 0.03, side: 0.93)
            .withWords(down: 0.6..<0.72), room),
        ("cut square, and words", Scene(1).plate(x: 0, y: 0.1, side: 0.75).withWords(down: 0.7..<0.82), room),
        ("brighter, and a friend", Scene(1).plate(shape: (3, 4), gain: 0.9, lift: 12)
            .with(Scene(6).plate(shape: (3, 4)), across: 0.55..<1, down: 0.3..<0.8), room),
        // As a whole these two are no longer alike.
        ("a dark band over what was bright", hall.withWords(down: 0.6..<0.8), hall),
        ("a friend over what was dark", hall.with(Scene(6).plate(shape: (3, 4)), across: 0.5..<1, down: 0.4..<1), hall),
    ]

    @Test("It leaves for the photograph, out of the same post and out of another", arguments: edits)
    func itLeaves(_ name: String, _ made: GreyPlate, _ photograph: GreyPlate) throws {
        for header in [true, false] {
            let roll = roll(made, photograph: photograph, header: header)
            #expect(!SameShot.isSame("made", "photograph", in: roll.context))
            let mine = PlateParts.Side(try #require(made.pixels()))
            let its = PlateParts.Side(try #require(photograph.pixels()))
            #expect(PlateParts.shares(mine, its) == PlateParts.shares(its, mine))
            #expect(try posts(roll, [["made", "photograph", "other"]]) == [["photograph", "other"]])
            #expect(try posts(roll, [["made", "other"], ["photograph"]]) == [["other"], ["photograph"]])
            #expect(try posts(roll, [["made"], ["photograph", "other"]]) == [["photograph", "other"]])
        }
    }

    /// Whoever never wants to see a photograph again does not want to see it written on either.
    @Test("What was put away takes with it what was made out of it, and what it was made out of", arguments: edits)
    func itGoesWithThePhotograph(_ name: String, _ made: GreyPlate, _ photograph: GreyPlate) throws {
        let roll = roll(made, photograph: photograph)
        #expect(SameShot.others(of: [["photograph"], ["made"], ["other"]], in: roll.context)
            == [["made"], ["photograph"], []])
    }

    /// It may have lost to the first one long before, and then nobody has its pixels at hand.
    @Test("It leaves too for a photograph that the last look brings in as the better take",
          arguments: [false, true])
    func itLeavesForTheBetterTake(lost: Bool) throws {
        var roll = Roll()
        roll.add("first", at: 0, print: 1, faces: 1, camera: true,
                 plate: Scene(1).plate(shape: (3, 4), x: 0.05, side: 1.1, people: 32),
                 shape: (3_024, 4_032), quality: 0.4)
        roll.add("photograph", at: 4, print: 1, off: 0.2, faces: 1, camera: true,
                 plate: Self.room, shape: (3_024, 4_032), quality: 0.6)
        roll.add("made", at: 223, print: 1, off: 0.87, faces: 1, camera: false,
                 plate: Self.edits[0].1, shape: (1_086, 1_448))
        roll.add("other", at: 9_000, print: 9, camera: true, plate: Scene(9).plate(shape: (3, 4)))
        if lost { roll.lost = ["photograph"] }
        let shown = try roll.rank(
            [("day", ["first", "made", "other"])], takes: Set(roll.assets.map(\.stableID))
        ).posts.flatMap(\.orderedAssetIDs)
        #expect(shown == ["photograph", "other"])
    }

    /// A dozen other days, and an evening of which nobody told more than what was made.
    @Test("It leaves too for a photograph that only the last pass brings in")
    func itLeavesForWhatComesLast() throws {
        func evening(star: Bool = false, liked: Bool = false) throws -> [[String]] {
            var roll = Roll()
            let start = 40_000_000.0
            for (id, seconds, seed, plate) in [
                ("photograph", 0.0, 1, Self.room), ("other", 2_400, 502, Scene(3).plate(shape: (3, 4))),
                ("more", 4_800, 503, Scene(4).plate(shape: (3, 4))),
            ] {
                roll.add(id, at: start + seconds, print: seed, faces: 1, camera: true, plate: plate,
                         shape: (3_024, 4_032))
            }
            roll.add("made", at: start + 219, print: 1, off: 0.94, faces: 1, star: star, camera: false,
                     plate: Self.edits[0].1, shape: (1_536, 2_048))
            var tellings = [("evening", ["made"])]
            for post in 0..<12 {
                let ids = (0..<2).map { "full\(post)-\($0)" }
                for (at, id) in ids.enumerated() {
                    roll.add(id, at: 90_000 * Double(post) + 4_000 * Double(at), print: 11 + 2 * post + at,
                             faces: 1, camera: true, shape: (3_024, 4_032))
                }
                tellings.append((ids[0], ids))
            }
            let all = roll.assets.map(\.stableID)
            let hearts = liked ? Set(try roll.rank(tellings).posts.map(\.id)) : []
            return try roll.rank(
                tellings, feedState: FeedState(likedPostIDs: hearts), takes: Set(all),
                worth: Dictionary(uniqueKeysWithValues: all.map { ($0, 0.7) }),
                lastPass: Dictionary(uniqueKeysWithValues: all.map {
                    ($0, $0.hasPrefix("full") ? String($0.dropLast(2)) : "evening")
                })
            ).posts.map { $0.orderedAssetIDs.sorted() }.filter { !$0[0].hasPrefix("full") }
        }
        #expect(try evening() == [["more", "other", "photograph"]])
        #expect(try evening(star: true) == [["made", "more", "other", "photograph"]])
        #expect(try evening(liked: true).flatMap { $0 }.contains("made"))
    }

    @Test("When only it is told it stays")
    func aloneItStays() throws {
        let roll = roll(Self.edits[0].1)
        #expect(try posts(roll, [["made", "other"]]) == [["made", "other"]])
    }

    @Test("What was made and is not told does not come in behind the photograph")
    func itStaysOut() throws {
        let roll = roll(Self.edits[0].1)
        #expect(SameShot.madeOut(of: ["photograph"], in: roll.context) == ["made"])
        #expect(SameShot.madeOut(of: ["made", "other"], in: roll.context).isEmpty)
    }

    @Test("A heart keeps what it is on, in Photos and in the app")
    func heartsStay() throws {
        let told = [["made", "photograph", "other"]]
        #expect(try posts(roll(Self.edits[0].1, star: true), told) == told)
        let roll = roll(Self.edits[0].1)
        #expect(try roll.lastLook(told) { FeedState(likedPostIDs: [$0[0].id]) }.0 == told)
        #expect(try roll.lastLook(told) {
            var state = FeedState()
            state.readerChoices.love($0[0], at: Date(timeIntervalSince1970: 0))
            return state
        }.0 == told)
    }

    @Test("What the reader has seen stays, and one made of it does not come beside it")
    func theQueueStays() throws {
        let roll = roll(Self.edits[0].1)
        let made = try #require(try roll.rank([("made", ["made"])]).posts.first)
        #expect(try roll.lastLook([["photograph"]]) { _ in FeedState(queue: [made]) }.0 == [["photograph"]])
        let photograph = try #require(try roll.rank([("photograph", ["photograph"])]).posts.first)
        #expect(try roll.lastLook([["made", "other"]]) { _ in FeedState(queue: [photograph]) }.0 == [["other"]])
    }

    /// All of these agree tile by tile, and only the clock, the camera or the app tells.
    @Test("Two that a camera signed, two of one app and two of another day are never one")
    func neverAsked() throws {
        let told = [["made", "photograph"]], made = Self.edits[0].1
        var takes = Roll()
        takes.add("photograph", at: 0, print: 1, faces: 1, camera: true, plate: Self.room)
        takes.add("made", at: 219, print: 1, off: 0.7, faces: 1, camera: true, plate: made)
        #expect(try posts(takes, told) == told)
        var pages = roll(made, header: false)
        pages.know("photograph", screenshot: true)
        pages.know("made", screenshot: true)
        #expect(try posts(pages, told) == told)
        #expect(try posts(roll(made, after: 7 * 3_600), told) == told)
        // Without a camera's name on either nobody can say that the one with the words was first.
        var words = roll(made, header: false)
        words.know("photograph", words: 3)
        #expect(try posts(words, told) == told)
    }

    @Test("Two pictures in one frame, and two groups before one view, are two pictures")
    func framesAreNoPhotographs() throws {
        let frame = Scene(20).plate(shape: (3, 4))
        func framed(_ seed: Int) -> GreyPlate {
            frame.with(Scene(seed).plate(shape: (3, 4)), across: 0.25..<0.75, down: 0.25..<0.75)
        }
        let told = [["made", "photograph"]]
        #expect(try posts(roll(framed(21), photograph: framed(22), header: false), told) == told)
        // Half of all their tiles are the same, and none in the middle has to be.
        let shares = PlateParts.shares(
            .init(try #require(framed(21).pixels())), .init(try #require(framed(22).pixels()))
        )
        #expect(shares.alike > 0.4 && shares.middle < 0.2)
        // A step to the side and a step back.
        let first = Scene(1).plate(shape: (3, 4), people: 31)
        let second = Scene(1).plate(shape: (3, 4), x: 0.05, side: 1.1, people: 32)
        #expect(try posts(roll(second, photograph: first, header: false), told) == told)
    }
}

private extension GreyPlate {
    /// The same picture with this part of another in its place.
    func with(_ other: GreyPlate, across: Range<Double>, down: Range<Double>) -> GreyPlate {
        let mine = pixels()!, its = other.pixels()!
        return GreyPlate(width: mine.width, height: mine.height, grey: mine.values.indices.map { at in
            let x = Double(at % mine.width) / Double(mine.width)
            let y = Double(at / mine.width) / Double(mine.height)
            return UInt8((across.contains(x) && down.contains(y) ? its : mine).values[at])
        })!
    }

    /// A dark band with bright letters.
    func withWords(down: Range<Double>) -> GreyPlate {
        let mine = pixels()!
        return GreyPlate(width: mine.width, height: mine.height, grey: mine.values.indices.map { at in
            let x = at % mine.width, y = at / mine.width
            guard down.contains(Double(y) / Double(mine.height)) else { return UInt8(mine.values[at]) }
            return (x * 7 + y * 3) % 5 < 2 && x > 12 && x < mine.width - 12 ? 235 : 40
        })!
    }
}
