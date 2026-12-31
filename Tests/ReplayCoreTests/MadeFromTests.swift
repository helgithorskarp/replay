import Foundation
import Testing
@testable import ReplayCore

/// A picture that somebody made out of a photograph is not told beside it.
@Suite("Made out of a photograph")
struct MadeFromTests {
    private static let room = Scene(1).plate(shape: (3, 4))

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
    static let edits: [(String, GreyPlate)] = [
        ("another toy in the arms", room.with(Scene(5).plate(shape: (3, 4)), across: 0.35..<0.62, down: 0.38..<0.62)),
        ("a band of words", room.withWords(down: 0.6..<0.72)),
        ("cut by some per cent", Scene(1).plate(shape: (3, 4), x: 0.02, y: 0.03, side: 0.93)
            .withWords(down: 0.6..<0.72)),
        ("cut square, and words", Scene(1).plate(x: 0, y: 0.1, side: 0.75).withWords(down: 0.7..<0.82)),
        ("brighter, and a friend", Scene(1).plate(shape: (3, 4), gain: 0.9, lift: 12)
            .with(Scene(6).plate(shape: (3, 4)), across: 0.55..<1, down: 0.3..<0.8)),
    ]

    @Test("It leaves for the photograph, out of the same post and out of another", arguments: edits)
    func itLeaves(_ name: String, _ made: GreyPlate) throws {
        for header in [true, false] {
            let roll = roll(made, header: header)
            #expect(!SameShot.isSame("made", "photograph", in: roll.context))
            let mine = PlateMatcher.Ladder(try #require(made.pixels()))
            let its = PlateMatcher.Ladder(try #require(Self.room.pixels()))
            #expect(PlateParts.shares(mine, its) == PlateParts.shares(its, mine))
            #expect(try posts(roll, [["made", "photograph", "other"]]) == [["photograph", "other"]])
            #expect(try posts(roll, [["made", "other"], ["photograph"]]) == [["other"], ["photograph"]])
            #expect(try posts(roll, [["made"], ["photograph", "other"]]) == [["photograph", "other"]])
        }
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
