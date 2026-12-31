import Foundation
import Testing
@testable import ReplayCore

/// No picture twice: the rule, the plates it reads and every caller that asks.
///
/// The pictures are drawn here, so a crop is a crop of the same scene and an exposure change
/// is the same scene brighter.
@Suite("Same shot")
struct SameShotTests {
    // MARK: The rule

    @Test("Seconds apart and nearly the same print is one shot")
    func secondsApart() {
        var roll = Roll()
        roll.add("a", at: 0, print: 1)
        roll.add("b", at: 6, print: 1, off: 0.40)
        roll.add("c", at: 8, print: 2)
        #expect(SameShot.isSame("a", "b", in: roll.context))
        #expect(SameShot.isSame("b", "a", in: roll.context))
        #expect(!SameShot.isSame("a", "c", in: roll.context))
    }

    @Test("One press of the shutter is one shot, one second of saving is not")
    func onePress() {
        var roll = Roll()
        roll.add("pressed", at: 0, print: 1, faces: 2)
        roll.add("pressed again", at: 1, print: 1, off: 0.70, faces: 5)
        roll.add("sent", at: 900, print: 2, camera: false)
        roll.add("sent with it", at: 901, print: 2, off: 0.70, camera: false)
        roll.add("sent twice", at: 902, print: 2, off: 0.10, camera: false)
        #expect(SameShot.isSame("pressed", "pressed again", in: roll.context))
        #expect(!SameShot.isSame("sent", "sent with it", in: roll.context))
        #expect(SameShot.isSame("sent", "sent twice", in: roll.context))
    }

    @Test("Two films saved in one second are two, and only the last pass says so")
    func twoFilmsOfOneSecond() {
        var roll = Roll()
        roll.add("first film", at: 0, print: 1, video: true)
        roll.add("first film, cut shorter", at: 0, print: 1, off: 0.61, video: true)
        roll.add("second film", at: 0, print: 1, off: 0.78, video: true)
        roll.add("photo", at: 0, print: 1, off: 0.78)
        var context = roll.context
        #expect(SameShot.isSame("first film", "second film", in: context))
        context.filmsOfOneSecondAreMany = true
        #expect(!SameShot.isSame("first film", "second film", in: context))
        #expect(SameShot.isSame("first film", "first film, cut shorter", in: context))
        #expect(SameShot.isSame("first film", "photo", in: context))
    }

    @Test("Once more, please: within a minute a looser print is still a retake")
    func withinAMinute() {
        var roll = Roll()
        roll.add("group", at: 0, print: 1, faces: 11)
        roll.add("once more", at: 24, print: 1, off: 0.52, faces: 10)
        roll.add("without us", at: 40, print: 1, off: 0.52, faces: 5)
        roll.add("later", at: 100, print: 1, off: 0.52, faces: 11)
        #expect(SameShot.isSame("group", "once more", in: roll.context))
        #expect(!SameShot.isSame("group", "without us", in: roll.context))
        #expect(!SameShot.isSame("group", "later", in: roll.context))
    }

    @Test("Somebody walking past is nobody new, somebody stepping up is")
    func aPasserBy() {
        var roll = Roll()
        roll.add("two friends", at: 0, print: 1, faces: 2)
        roll.add("a stranger behind them", at: 11, print: 1, off: 0.52, faces: 3, far: 1)
        roll.add("a third friend", at: 22, print: 1, off: 0.52, faces: 3)
        roll.add("a crowd behind them", at: 33, print: 1, off: 0.52, faces: 4, far: 2)
        #expect(SameShot.isSame("two friends", "a stranger behind them", in: roll.context))
        #expect(!SameShot.isSame("two friends", "a third friend", in: roll.context))
        #expect(!SameShot.isSame("two friends", "a crowd behind them", in: roll.context))
    }

    /// Pressed twice within seconds, the phone held a little differently the second time.
    @Test("Everybody stands where they stood a moment ago: one picture, taken twice")
    func everybodyWhereTheyStood() {
        var roll = Roll()
        roll.add("group", at: 0, print: 1, faces: 4)
        roll.add("again", at: 3, print: 1, off: 0.62, faces: 4)
        roll.add("a nod", at: 4, print: 1, off: 0.62, faces: 4)
        roll.step("a nod", face: 3, by: 0.4)
        roll.add("a step aside", at: 5, print: 1, off: 0.62, faces: 4)
        roll.step("a step aside", face: 3, by: 0.75)
        roll.add("from the other side", at: 6, print: 1, off: 0.72, faces: 4)
        roll.add("film", at: 7, print: 1, off: 0.62, faces: 4, video: true)
        roll.add("later", at: 33, print: 1, off: 0.62, faces: 4)
        for (other, isOne) in [
            ("again", true), ("a nod", true), ("a step aside", false),
            ("from the other side", false), ("film", false), ("later", false),
        ] {
            #expect(SameShot.isSame("group", other, in: roll.context) == isOne, "\(other)")
            #expect(SameShot.isSame(other, "group", in: roll.context) == isOne, "\(other)")
        }
        // Every selfie has its face in the same place.
        roll.add("one", at: 100, print: 2, faces: 1)
        roll.add("one again", at: 103, print: 2, off: 0.62, faces: 1)
        #expect(!SameShot.isSame("one", "one again", in: roll.context))
    }

    /// The two friends have not moved, and the picture is of six people now. The clock is
    /// that of a second press.
    @Test("Whoever steps in behind two friends makes another picture, however small they are")
    func aCrowdBehindThem() {
        for people in [4, 6] {
            for (gap, off) in [(4.0, 0.62), (11, 0.46), (16, 0.52), (29, 0.69)] {
                var roll = Roll()
                roll.add("two friends", at: 0, print: 1, faces: 2)
                roll.add("crowd", at: gap, print: 1, off: off, faces: people, far: people - 2)
                #expect(!SameShot.isSame("two friends", "crowd", in: roll.context))
                #expect(!SameShot.isSame("crowd", "two friends", in: roll.context))
                let page = SameShot.Telling(frames: ["two friends", "crowd"])
                #expect(SameShot.leaving([page], in: roll.context) == [[]])
            }
        }
        // One more far behind them is somebody walking past.
        var roll = Roll()
        roll.add("two friends", at: 0, print: 1, faces: 2)
        roll.add("a stranger", at: 4, print: 1, off: 0.62, faces: 3, far: 1)
        #expect(SameShot.isSame("two friends", "a stranger", in: roll.context))
    }

    @Test("Somebody who marked both takes of a group keeps both")
    func bothTakesMarked() {
        for (first, second) in [(true, true), (true, false), (false, true), (false, false)] {
            var roll = Roll()
            roll.add("one", at: 0, print: 1, faces: 4, star: first)
            roll.add("two", at: 4, print: 1, off: 0.62, faces: 4, star: second)
            let together = SameShot.leaving([.init(frames: ["one", "two"])], in: roll.context)
            let apart = SameShot.leaving(
                [.init(frames: ["one"]), .init(frames: ["two"])], in: roll.context
            )
            if first, second {
                #expect(together == [[]])
                #expect(apart == [[], []])
            } else {
                #expect(together == [[second ? "one" : "two"]])
                #expect(apart.flatMap { $0 } == [second ? "one" : "two"])
            }
        }
    }

    @Test("A view and the panorama of it are not both on one page")
    func aPanorama() {
        var roll = Roll()
        roll.add("the bay", at: 0, print: 1)
        roll.add("all of it", at: 5, print: 1, off: 0.79, shape: (12_000, 3_900))
        roll.add("a step on", at: 5, print: 1, off: 0.79)
        roll.add("the other way", at: 6, print: 3, shape: (12_000, 3_900))
        let page = ["the bay", "all of it", "a step on", "the other way"]
        #expect(SameShot.leaving([.init(frames: page)], in: roll.context) == [["all of it"]])
    }

    @Test("Nor when the panorama was taken on the way back, if it shows that view")
    func aPanoramaLater() {
        let shore = Scene(1), wide = (12_000, 4_000)
        var roll = Roll()
        roll.add("the shore", at: 0, print: 1, camera: true,
                 plate: shore.plate(shape: (4, 3), x: 0.2, y: 0, side: 0.8))
        roll.add("all of it", at: 2_640, print: 1, off: 0.61, camera: true,
                 plate: shore.plate(shape: (3, 1), y: 0.1), shape: wide)
        roll.add("the hills behind", at: 2_700, print: 1, off: 0.62, camera: true,
                 plate: Scene(7).plate(shape: (3, 1)), shape: wide)
        roll.add("all of it next day", at: 90_000, print: 1, off: 0.61, camera: true,
                 plate: shore.plate(shape: (3, 1), y: 0.1), shape: wide)
        func gone(_ other: String) -> [Set<String>] {
            SameShot.leaving([.init(frames: ["the shore", other])], in: roll.context)
        }
        #expect(gone("all of it") == [["all of it"]])
        #expect(gone("the hills behind") == [[]])
        #expect(gone("all of it next day") == [[]])
    }

    @Test("Inside one sitting the print has to be closer the more faces it holds")
    func insideOneSitting() {
        var roll = Roll()
        roll.add("view", at: 0, print: 1)
        roll.add("view again", at: 90, print: 1, off: 0.42)
        roll.add("group", at: 1_000, print: 2, faces: 5)
        roll.add("group moved", at: 1_090, print: 2, off: 0.42, faces: 5)
        roll.add("group again", at: 1_095, print: 2, off: 0.30, faces: 5)
        roll.add("next sitting", at: 1_400, print: 2, off: 0.10, faces: 5)
        #expect(SameShot.isSame("view", "view again", in: roll.context))
        #expect(!SameShot.isSame("group", "group moved", in: roll.context))
        #expect(SameShot.isSame("group", "group again", in: roll.context))
        #expect(!SameShot.isSame("group", "next sitting", in: roll.context))
    }

    @Test("A post about half a year shows one moment once")
    func oneMoment() {
        var roll = Roll()
        roll.add("close", at: 0, print: 1)
        roll.add("closer", at: 17, print: 2)
        roll.add("laughing", at: 80, print: 6)
        roll.add("the tree", at: 90_000, print: 3, faces: 3)
        roll.add("the tree with others", at: 90_020, print: 4, faces: 2)
        roll.add("in spring", at: 9_000_000, print: 5)
        let halfAYear = [
            "in spring", "close", "closer", "laughing", "the tree",
            "the tree with others",
        ]
        let gone = SameShot.leaving([.init(frames: halfAYear)], in: roll.context)[0]
        #expect(gone.count == 1)
        #expect(gone.isSubset(of: ["close", "closer"]))
        // The evening itself is told with both.
        #expect(SameShot.leaving(
            [.init(frames: ["close", "closer"])], in: roll.context
        )[0].isEmpty)
        // And what the reader already holds loses nothing.
        #expect(SameShot.leaving(
            [.init(frames: halfAYear, isLocked: true)], in: roll.context
        )[0].isEmpty)
    }

    @Test("A dog asleep is one picture for an hour, two boys in one shirt are two")
    func nobodyInIt() {
        let first = Scene(1).plate(people: 11), moved = Scene(1).plate(people: 12)
        var roll = Roll()
        roll.add("asleep", at: 0, print: 1, plate: first)
        roll.add("still asleep", at: 600, print: 1, off: 0.42, plate: moved)
        roll.add("sat up", at: 700, print: 1, off: 0.50, plate: moved)
        roll.add("from the door", at: 900, print: 1, off: 0.42, plate: Scene(2).plate())
        roll.add("no plate", at: 1_000, print: 1, off: 0.42)
        roll.add("in the evening", at: 8_000, print: 1, off: 0.20, plate: moved)
        roll.add("one boy", at: 20_000, print: 2, faces: 1, plate: first)
        roll.add("his friend", at: 20_300, print: 2, off: 0.42, faces: 1, plate: moved)
        let context = roll.context
        #expect(
            SameShot.isSame("asleep", "still asleep", in: context)
                != RuleSwitches.isDisabled("shot.still")
        )
        // The last look over the feed asks this way, across posts.
        #expect(
            SameShot.Shown(["asleep"], in: context).shows("still asleep")
                != RuleSwitches.isDisabled("shot.still")
        )
        for other in ["sat up", "from the door", "no plate", "in the evening"] {
            #expect(!SameShot.isSame("asleep", other, in: context), "\(other)")
        }
        #expect(!SameShot.isSame("one boy", "his friend", in: context))
    }

    /// A shoot's set-ups are what the shoot is: the couple, then the couple and
    /// both families, in front of one wall.
    @Test("The same wall with other people in front of it is another picture")
    func aChangedCastIsAnotherPicture() {
        var roll = Roll()
        roll.add("two", at: 0, print: 1, faces: 2)
        roll.add("six", at: 60, print: 1, off: 0.20, faces: 6)
        roll.add("one more face found", at: 70, print: 1, off: 0.21, faces: 7)
        #expect(!SameShot.isSame("two", "six", in: roll.context))
        #expect(SameShot.isSame("six", "one more face found", in: roll.context))
    }

    @Test("A frame no witness can judge is never called a repeat")
    func silenceConvictsNothing() {
        var roll = Roll()
        roll.add("a", at: 0, print: nil)
        roll.add("b", at: 1, print: nil)
        #expect(!SameShot.isSame("a", "b", in: roll.context))
        #expect(!SameShot.isSame("a", "not on the roll", in: roll.context))
        #expect(SameShot.isSame("a", "a", in: roll.context))
    }

    @Test("Pixels that line up convict where the prints disagree")
    func platesInsideASitting() {
        var roll = Roll()
        roll.add("a", at: 0, print: 1, plate: Scene(1).plate())
        roll.add("closer", at: 50, print: 2, plate: Scene(1).plate(
            x: 0.12, y: 0.10, side: 0.80
        ))
        roll.add("other", at: 60, print: 3, plate: Scene(2).plate())
        #expect(SameShot.isSame("a", "closer", in: roll.context))
        #expect(!SameShot.isSame("a", "other", in: roll.context))
    }

    /// The room and its light stay, and the people in it have moved.
    @Test("Half a minute on, a frame that still lines up is the same scene")
    func theSameSceneAgain() {
        let first = Scene(1).plate(people: 11), moved = Scene(1).plate(people: 12)
        let match = PlateDesk.shared.match(first, moved)
        #expect(match.coarse >= SameShot.sceneFrame)
        #expect(match.fine >= SameShot.sceneDetail)
        #expect(match.fine < SameShot.takeDetail)
        var roll = Roll()
        roll.add("a", at: 0, print: 1, faces: 3, plate: first)
        roll.add("again", at: 20, print: 2, faces: 3, plate: moved)
        roll.add("one of them", at: 22, print: 5, faces: 1, plate: moved)
        roll.add("elsewhere", at: 25, print: 3, faces: 3, plate: Scene(2).plate(people: 11))
        roll.add("later", at: 50, print: 4, faces: 3, plate: moved)
        #expect(SameShot.isSame("a", "again", in: roll.context))
        #expect(!SameShot.isSame("a", "one of them", in: roll.context))
        #expect(!SameShot.isSame("a", "elsewhere", in: roll.context))
        #expect(!SameShot.isSame("a", "later", in: roll.context))
    }

    @Test("A file saved again months later is the same picture")
    func copiesAtAnyDate() {
        var roll = Roll()
        roll.add("source", at: 0, print: 1, plate: Scene(1).plate())
        roll.add("forwarded", at: 9_000_000, print: 1, off: 0.30, size: 1_200,
                 plate: Scene(1).plate(gain: 0.8, lift: 20))
        roll.add("lookalike", at: 8_000_000, print: 1, off: 0.30,
                 plate: Scene(2).plate())
        let context = roll.context
        #expect(SameShot.isSame("source", "forwarded", in: context))
        #expect(SameShot.isCopy("forwarded", "source", in: context))
        #expect(!SameShot.isSame("source", "lookalike", in: context))
        #expect(SameShot.outranks("source", "forwarded", in: context))
        #expect(!SameShot.outranks("forwarded", "source", in: context))
    }

    @Test("What a friend sent the day after is the same picture with its edges cut")
    func thePrintAloneKnowsWhatWasSent() {
        var roll = Roll()
        roll.add("mine", at: 0, print: 1, faces: 5, camera: true)
        roll.add("theirs", at: 44_000, print: 1, off: 0.2, faces: 5, camera: false)
        roll.add("next evening", at: 90_000, print: 1, off: 0.36, faces: 5, camera: false)
        roll.add("more of us", at: 130_000, print: 1, off: 0.2, faces: 9, camera: false)
        let context = roll.context
        #expect(SameShot.isSame("mine", "theirs", in: context))
        #expect(SameShot.Shown(["mine"], in: context).shows("theirs"))
        #expect(!SameShot.isSame("mine", "next evening", in: context))
        #expect(!SameShot.isSame("mine", "more of us", in: context))
        #expect(!SameShot.Shown(["mine"], in: context).shows("more of us"))
    }

    @Test("Two pages of one app are not copies, nor are two presses a camera dated")
    func whatLinesUpAndIsNoCopy() {
        var roll = Roll()
        roll.add("page", at: 0, print: 1, plate: Scene(1).plate())
        roll.add("next page", at: 9_000_000, print: 2, plate: Scene(1).plate())
        roll.add("today", at: 0, print: 3, camera: true, plate: Scene(3).plate())
        roll.add("a year on", at: 30_000_000, print: 3, camera: true,
                 plate: Scene(3).plate())
        roll.add("sent back", at: 31_000_000, print: 3, camera: false,
                 plate: Scene(3).plate())
        let context = roll.context
        #expect(!SameShot.isSame("page", "next page", in: context))
        #expect(!SameShot.isSame("today", "a year on", in: context))
        #expect(SameShot.isSame("today", "sent back", in: context))
        #expect(SameShot.Shown(["sent back"], in: context).shows("today"))
        #expect(!SameShot.Shown(["today"], in: context).shows("a year on"))
        #expect(context.copies(of: "sent back").map(\.stableID) == ["a year on", "today"])
    }

    @Test("Two presses seconds apart are takes, and the larger file is not a source")
    func takesAreNotCopies() {
        var roll = Roll()
        roll.add("best", at: 0, print: 1, plate: Scene(1).plate())
        roll.add("larger", at: 8, print: 1, off: 0.2, size: 5_000,
                 plate: Scene(1).plate())
        roll.add("same instant", at: 0, print: 1, size: 1_200, plate: Scene(1).plate())
        let context = roll.context
        #expect(SameShot.isSame("best", "larger", in: context))
        #expect(!SameShot.isCopy("best", "larger", in: context))
        #expect(!SameShot.outranks("larger", "best", in: context))
        #expect(SameShot.outranks("best", "same instant", in: context))
    }

    @Test("The heart goes with the picture, and the camera's own file keeps the day")
    func theLovedCopyIsNoSource() throws {
        var roll = Roll()
        roll.add("camera", at: 0, print: 1, camera: true, plate: Scene(1).plate())
        roll.add("again", at: 20, print: 1, off: 0.4, camera: true, plate: Scene(9).plate())
        roll.add("loved copy", at: 9_000_000, print: 1, off: 0.3, size: 1_600, star: true,
                 camera: false, plate: Scene(1).plate(gain: 0.9, lift: 8))
        for at in 1...3 { roll.add("t\(at)", at: 1_000 * Double(at), print: 10 + at) }
        let context = roll.context
        #expect(SameShot.outranks("camera", "loved copy", in: context))
        #expect(!SameShot.outranks("loved copy", "camera", in: context))
        // Between two takes the heart still decides.
        roll.add("loved take", at: 8, print: 1, off: 0.2, size: 1_600, star: true)
        #expect(SameShot.outranks("loved take", "camera", in: roll.context))

        // It protects the source as it did the copy, from the better telling too.
        let gone = SameShot.leaving([
            .init(frames: ["loved copy"]), .init(frames: ["camera"]),
            .init(frames: ["t1", "again", "t2", "t3"]),
        ], in: context)
        #expect(gone == [["loved copy"], [], ["again"]])
        let shown = try roll.rank([("copy", ["loved copy"])]).posts
        #expect(shown.map(\.orderedAssetIDs) == [["camera"]])
    }

    @Test("A loved copy gives way to the file it was made of, and to no other take")
    func theLovedCopyIsOfOnePicture() throws {
        let photo = Scene(1).plate(), copyOfIt = Scene(1).plate(gain: 0.95, lift: 4)
        // Three seconds before it somebody stood half a step to the left.
        let fromTheLeft = Scene(1).plate(x: 0.02, side: 0.97)
        for camera in [true, nil] {
            var roll = Roll()
            roll.add("other take", at: 0, print: 1, off: 0.4, camera: camera,
                     plate: fromTheLeft)
            roll.add("loved copy", at: 9_000_000, print: 1, size: 3_000, star: true,
                     camera: false, plate: copyOfIt)
            #expect(SameShot.isCopy("loved copy", "other take", in: roll.context))
            #expect(SameShot.outranks("loved copy", "other take", in: roll.context))
            #expect(!SameShot.outranks("other take", "loved copy", in: roll.context))
            let alone = try roll.rank([("copy", ["loved copy"])]).posts
            #expect(alone.map(\.orderedAssetIDs) == [["loved copy"]])

            roll.add("its original", at: 3, print: 1, off: 0.1, camera: camera, plate: photo)
            let shown = try roll.rank([("copy", ["loved copy"])]).posts
            #expect(shown.map(\.orderedAssetIDs) == [["its original"]])

            // Nor does it lose its seat to that take afterwards, in a longer post.
            for at in 1...3 { roll.add("t\(at)", at: 1_000 * Double(at), print: 10 + at) }
            let both = try roll.rank([
                ("copy", ["loved copy"]), ("day", ["other take", "t1", "t2", "t3"]),
            ]).posts
            #expect(both.flatMap(\.orderedAssetIDs).sorted() == ["its original", "t1", "t2", "t3"])
        }
    }

    @Test("What came in for a loved copy is not traded for a take in which they smile")
    func theHeartComesAlong() throws {
        func shown(loved: Bool) throws -> [[String]] {
            var roll = Roll()
            roll.add("original", at: 0, print: 1, faces: 1, camera: true,
                     plate: Scene(1).plate(), quality: 0.4)
            roll.add("they smile", at: 4, print: 1, off: 0.2, faces: 1, camera: true,
                     plate: Scene(1).plate(x: 0.02, side: 0.97), quality: 0.6)
            roll.add("copy", at: 9_000_000, print: 1, off: 0.1, faces: 1, size: 3_000,
                     star: loved, camera: false, plate: Scene(1).plate(gain: 0.95),
                     quality: 0.4)
            return try roll.rank(
                [("copy", ["copy"])], takes: ["original", "they smile"]
            ).posts.map(\.orderedAssetIDs)
        }
        #expect(try shown(loved: true) == [["original"]])
        #expect(try shown(loved: false) == [["they smile"]])
    }

    @Test("The original has the heart of its copy also where it stood on its own day")
    func theHeartFindsTheOriginal() throws {
        func shown(loved: Bool, _ day: [String]) throws -> [[String]] {
            var roll = Roll()
            roll.add("original", at: 0, print: 1, faces: 1, camera: true,
                     plate: Scene(1).plate(), quality: 0.4)
            roll.add("they smile", at: 4, print: 1, off: 0.2, faces: 1, camera: true,
                     plate: Scene(1).plate(x: 0.02, side: 0.97), quality: 0.6)
            roll.add("copy", at: 9_000_000, print: 1, off: 0.1, faces: 1, size: 3_000,
                     star: loved, camera: false, plate: Scene(1).plate(gain: 0.95),
                     quality: 0.4)
            for at in 1...3 { roll.add("t\(at)", at: 1_000 * Double(at), print: 10 + at) }
            return try roll.rank(
                [("copy", ["copy"]), ("day", day)], takes: ["original", "they smile"]
            ).posts.map { $0.orderedAssetIDs.sorted() }
        }
        #expect(try shown(loved: true, ["original"]) == [["original"]])
        #expect(try shown(loved: true, ["original", "t1", "t2", "t3"])
            == [["original", "t1", "t2", "t3"]])
        // Without a heart the better take still comes in.
        #expect(try shown(loved: false, ["original"]) == [["they smile"]])
    }

    @Test("Of three files of one picture the same one is shown, whichever was up")
    func threeSizesOfOnePicture() throws {
        for ids in [["a", "b", "c"], ["a", "c", "b"], ["b", "a", "c"],
                    ["b", "c", "a"], ["c", "a", "b"], ["c", "b", "a"]] {
            var roll = Roll()
            for (at, size) in [2_048, 3_024, 4_032].enumerated() {
                roll.add(ids[at], at: 9_000_000 * Double(at), print: 1, off: at == 0 ? 0 : 0.1,
                         size: size, camera: false,
                         plate: Scene(1).plate(gain: 1 - 0.03 * Double(at)))
            }
            // The first has less than a third of the pixels of the last.
            let picture = [[ids[1]]]
            let context = roll.context
            for id in ids {
                #expect(SameShot.source(of: id, in: context).id == ids[1])
                #expect(try roll.rank([("p", [id])]).posts.map(\.orderedAssetIDs) == picture)
            }
            for up in [[0, 1], [1, 2], [0, 2], [0, 1, 2]] {
                let posts = try roll.rank(up.map { (ids[$0], [ids[$0]]) }).posts
                #expect(posts.map(\.orderedAssetIDs) == picture)
            }
            // One the reader hid is no longer asked.
            var hiding = FeedState()
            hiding.hiddenAssetIDs = [ids[2]]
            for up in [[0], [1], [0, 1]] {
                let posts = try roll.rank(
                    up.map { (ids[$0], [ids[$0]]) }, feedState: hiding
                ).posts
                #expect(posts.map(\.orderedAssetIDs) == [[ids[0]]])
            }
        }
    }

    /// Whoever never wants to see a picture means the next press as well, whoever else stepped
    /// into it, and every file of it. Another table, and the same one ten minutes later with
    /// others at it, are pictures of their own.
    @Test func whatIsHiddenTakesItsOtherTakesWithIt() {
        var roll = Roll()
        roll.add("gone", at: 1_000, print: 1, faces: 1, camera: true, plate: Scene(1).plate())
        roll.add("next", at: 1_003, print: 1, off: 0.3, faces: 1, camera: true)
        roll.add("with her", at: 1_040, print: 1, off: 0.6, faces: 2, camera: true)
        roll.add("sent back", at: 9_000_000, print: 1, off: 0.1, faces: 1, size: 3_000,
                 camera: false, plate: Scene(1).plate(gain: 0.95))
        roll.add("another table", at: 1_030, print: 5, faces: 1, camera: true)
        roll.add("later", at: 1_600, print: 1, off: 0.6, faces: 2, camera: true)
        let all = roll.context
        #expect(SameShot.others(of: [["gone"], [], ["left the library"]], in: all)
            == [["next", "with her", "sent back"], [], []])
    }

    /// A friend sent the whole series. The copy looks like each of its takes, and its
    /// heart took the seat of the one that was up, under the day of saving.
    @Test("A loved copy takes nobody's seat, its original does")
    func theHeartOnACopyOfTheNextTake() throws {
        var roll = Roll()
        roll.add("take", at: 0, print: 1, off: 0.4, faces: 1, camera: false,
                 plate: Scene(1).plate(x: 0.02, side: 0.97), quality: 0.6)
        roll.add("original", at: 12, print: 1, faces: 1, camera: false,
                 plate: Scene(1).plate(), quality: 0.4)
        roll.add("copy", at: 9_000_000, print: 1, faces: 1, size: 3_000, star: true,
                 camera: false, plate: Scene(1).plate(gain: 0.95), quality: 0.4)
        #expect(SameShot.isCopy("take", "copy", in: roll.context))
        for up in [["take"], ["copy"], ["take", "copy"]] {
            let posts = try roll.rank(
                up.map { ($0, [$0]) }, takes: ["take", "original"]
            ).posts
            #expect(posts.map(\.orderedAssetIDs) == [["original"]])
        }
    }

    /// The other picture of the post is up elsewhere, and what is left is a plain one. A
    /// plain picture alone does not run, unless somebody marked it, or a copy of it.
    @Test("What was marked stays when the original has to stand alone")
    func theHeartHoldsThePost() throws {
        func shown(_ post: [String], loved: Bool) throws -> [[String]] {
            var roll = Roll()
            let day = 50_000_000.0
            roll.add("original", at: day, print: 1, camera: true, plate: Scene(1).plate())
            roll.add("copy", at: day + 3_600, print: 1, off: 0.1, size: 3_000, star: loved,
                     camera: false, plate: Scene(1).plate(gain: 0.95))
            return try besideAFullFeed(post, of: roll)
        }
        for post in [["copy", "again"], ["original", "copy"], ["copy", "original"]] {
            #expect(try shown(post, loved: true) == [["original"]])
            #expect(try shown(post, loved: false) == [])
        }
    }

    /// The one is saved a minute after it was taken, which is too soon to say that it is a
    /// copy and no other take. The other has its edges cut, and does not say of which take.
    @Test("Whichever copies somebody marked, the picture stays in the feed")
    func theHeartOfEitherCopy() throws {
        func shown(_ post: [String], marked: Set<String>) throws -> [[String]] {
            var roll = Roll()
            let day = 50_000_000.0
            roll.add("original", at: day, print: 1, camera: true, plate: Scene(1).plate())
            roll.add("soon", at: day + 60, print: 1, off: 0.1, size: 3_000,
                     star: marked.contains("soon"), camera: false,
                     plate: Scene(1).plate(gain: 0.95))
            roll.add("cut", at: day + 3_600, print: 1, off: 0.1, size: 3_000,
                     star: marked.contains("cut"), camera: false,
                     plate: Scene(1).plate(x: 0.02, side: 0.9))
            return try besideAFullFeed(post, of: roll)
        }
        for post in [["cut", "again"], ["soon", "again"], ["cut", "soon"]] {
            for marked in [["soon"], ["cut"], ["soon", "cut"]] as [Set<String>] {
                let posts = try shown(post, marked: marked)
                // Itself, or what it was made of.
                #expect(posts.count == 1 && posts.joined().contains {
                    marked.contains($0) || $0 == "original"
                }, "\(post), marked \(marked.sorted()): \(posts)")
            }
            #expect(try shown(post, marked: []) == [])
        }
    }

    /// The marked file is small and seconds from its original, so the larger one saved last
    /// comes in for it, and then leaves for the original, which is up on its own day.
    @Test("A heart that was handed on is handed on again")
    func theHeartGoesTwoSteps() throws {
        func hearts(loved: Bool) throws -> [String] {
            var roll = Roll()
            let plate = Scene(1).plate(gain: 0.95)
            roll.add("original", at: 0, print: 1, size: 3_000, camera: false,
                     plate: Scene(1).plate())
            roll.add("small", at: 7, print: 1, off: 0.1, size: 800, star: loved,
                     camera: false, plate: plate)
            roll.add("later", at: 9_000_000, print: 1, off: 0.1, size: 2_048,
                     camera: false, plate: plate)
            roll.add("other", at: 900, print: 2, camera: true)
            let (posts, assets) = try roll.lastLook([["original", "other"], ["small"]])
            #expect(posts == [["original", "other"]])
            return assets.values.filter(\.isFavorite).map(\.stableID).sorted()
        }
        #expect(try hearts(loved: true) == ["original", "small"])
        #expect(try hearts(loved: false) == [])
    }

    /// Two takes twelve seconds apart came back through a chat together, and one of the
    /// copies is marked.
    @Test("A heart goes to the take whose copy has it", arguments: [true, nil])
    func theHeartIsOfThatTake(camera: Bool?) throws {
        func left(marked: String?) throws -> [[String]] {
            var roll = Roll()
            let one = Scene(1).plate(), two = Scene(1).plate(x: 0.02, side: 0.97)
            roll.add("take 1", at: 0, print: 1, faces: 1, camera: camera, plate: one)
            roll.add("take 2", at: 12, print: 1, off: 0.1, faces: 1, camera: camera, plate: two)
            roll.add("copy 1", at: 1_800, print: 1, off: 0.02, faces: 1, size: 2_048,
                     star: marked == "copy 1", camera: false, plate: Scene(1).plate(gain: 0.95))
            roll.add("copy 2", at: 1_805, print: 1, off: 0.11, faces: 1, size: 2_048,
                     star: marked == "copy 2", camera: false,
                     plate: Scene(1).plate(x: 0.02, side: 0.97, gain: 0.95))
            let (posts, assets) = try roll.lastLook([["copy 1"], ["copy 2"]])
            return posts + [assets.values.filter(\.isFavorite).map(\.stableID).sorted()]
        }
        #expect(try left(marked: "copy 2") == [["take 2"], ["copy 2", "take 2"]])
        #expect(try left(marked: "copy 1") == [["take 1"], ["copy 1", "take 1"]])
        #expect(try left(marked: nil) == [["take 1"], []])
    }

    /// What is left of this post beside sixteen full ones. "again" is the first picture of
    /// the first of them, saved again.
    private func besideAFullFeed(_ post: [String], of roll: Roll) throws -> [[String]] {
        var roll = roll
        var worth = Dictionary(uniqueKeysWithValues: roll.assets.map { ($0.stableID, 0.1) })
        roll.add("again", at: 50_001_800, print: 11, off: 0.5, size: 3_000,
                 camera: false, plate: Scene(2).plate(gain: 0.95))
        worth["again"] = 0.6
        var tellings = [post]
        for post in 0..<16 {
            let ids = (0..<3).map { "full\(post)-\($0)" }
            for (at, id) in ids.enumerated() {
                roll.add(id, at: 90_000 * Double(post) + 4_000 * Double(at),
                         print: 11 + 3 * post + at, camera: true,
                         plate: post + at == 0 ? Scene(2).plate() : nil)
                worth[id] = 0.7
            }
            tellings.append(ids)
        }
        return try roll.rank(tellings.map { ($0[0], $0) }, worth: worth).posts
            .map(\.orderedAssetIDs).filter { !$0[0].hasPrefix("full") }
    }

    /// The original is of another year than the rest of these posts and has none. Of its
    /// two copies the one that was there first stays, and has the heart of the other.
    @Test("A marked copy that leaves hands its heart to the copy that stays")
    func theHeartOfTheCopyThatLeft() throws {
        func hearts(loved: Bool) throws -> [String] {
            var roll = Roll()
            let day = 50_000_000.0, plate = Scene(1).plate(gain: 0.95)
            roll.add("original", at: 0, print: 1, camera: true, plate: Scene(1).plate())
            roll.add("earlier", at: day, print: 1, off: 0.1, camera: false, plate: plate)
            roll.add("copy", at: day + 9_000, print: 1, off: 0.1, star: loved,
                     camera: false, plate: plate)
            for at in 0...1 {
                roll.add("other\(at)", at: day + 20_000 * Double(at), print: 2 + at, camera: true)
            }
            let (posts, assets) = try roll.lastLook([["earlier", "other0"], ["copy", "other1"]])
            #expect(posts == [["earlier", "other0"], ["other1"]])
            return assets.values.filter(\.isFavorite).map(\.stableID).sorted()
        }
        #expect(try hearts(loved: true) == ["copy", "earlier"])
        #expect(try hearts(loved: false) == [])
    }

    /// What a friend sent the next day gave its place to its original, and that was one shot
    /// with a picture of the evening before. Then the last pass found the sent ones again.
    @Test("What was taken out as a repeat does not come back at the end")
    func theRepeatStaysOut() throws {
        func shown(sweeping: Bool = true, _ sent: [String]) throws -> [[String]] {
            var roll = Roll()
            let evening = 40_000_000.0
            for (at, name) in ["two", "five"].enumerated() {
                let then = evening + 1_200 * Double(at), plate = Scene(20 + at).plate()
                roll.add(name, at: then, print: 500 + at, off: 0.5, faces: 2 + 3 * at,
                         camera: true, plate: Scene(30 + at).plate(), shape: (3_024, 4_032))
                roll.add("next \(name)", at: then + 3, print: 500 + at, faces: 2 + 3 * at,
                         camera: true, plate: plate, shape: (3_024, 4_032))
                roll.add("sent \(name)", at: then + 86_400, print: 500 + at, off: -0.15,
                         faces: 2 + 3 * at, camera: false, plate: plate, shape: (3_024, 4_032))
                roll.add("sister of \(name)", at: then + 86_460, print: 500 + at, off: -0.45,
                         faces: 2 + 3 * at, camera: false, plate: Scene(40 + at).plate(),
                         shape: (3_024, 4_032))
            }
            var tellings = [("evening", ["two", "five"]), ("next day", ["sent two", "sent five"])]
            for post in 0..<12 {
                let ids = (0..<2).map { "full\(post)-\($0)" }
                for (at, id) in ids.enumerated() {
                    roll.add(id, at: 90_000 * Double(post) + 4_000 * Double(at),
                             print: 11 + 2 * post + at, faces: 1, camera: true,
                             shape: (3_024, 4_032))
                }
                tellings.append((ids[0], ids))
            }
            let left = roll.assets.map(\.stableID).filter {
                !$0.hasPrefix("next") && (!$0.hasPrefix("s") || sent.contains($0))
            }
            return try roll.rank(
                sweeping ? tellings : tellings.filter { $0.0 != "next day" },
                worth: Dictionary(uniqueKeysWithValues: left.map { ($0, 0.7) }),
                lastPass: Dictionary(uniqueKeysWithValues: left.map {
                    ($0, $0.hasPrefix("s") ? "next day" : $0.hasPrefix("full")
                        ? String($0.dropLast(2)) : "evening")
                })
            ).posts.map(\.orderedAssetIDs).filter { !$0[0].hasPrefix("full") }
        }
        let sent = ["sent two", "sent five"], sisters = ["sister of two", "sister of five"]
        // By themselves they are good enough for the last pass.
        #expect(try shown(sweeping: false, sisters).flatMap { $0 }.contains(sisters[0]))
        for left in [sent, sent + sisters] {
            let posts = try shown(left)
            #expect(posts.map { $0.sorted() } == [["five", "two"]])
        }
    }

    /// At the duplicate wall the original gave way to the take a second later. What
    /// somebody marked months on is still the original, and it has the true day.
    @Test("A loved copy leads to its original even when that lost to another take")
    func theOriginalThatLost() throws {
        func shown(loved: Bool, plate: Bool = true) throws -> [[String]] {
            var (assets, signals) = InventedRoll.days(30, framesPerDay: 4)
            for (at, asset) in assets.enumerated() {
                signals[asset.stableID]?.featureVector = Roll.print(at + 1, off: 0)
            }
            let at = try #require(assets.firstIndex {
                signals[$0.stableID]?.faceRects.isEmpty == true
            })
            assets[at].hasCameraMetadata = true
            let original = assets[at], id = original.stableID
            func add(_ name: String, after seconds: Double, off: Double, camera: Bool) throws {
                var asset = AssetRecord(
                    stableID: name,
                    creationDate: original.creationDate.addingTimeInterval(seconds),
                    coordinate: camera ? original.coordinate : nil,
                    timeZoneIdentifier: "UTC"
                )
                asset.hasCameraMetadata = camera
                asset.isFavorite = !camera && loved
                assets.append(asset)
                var signal = try #require(signals[id])
                signal.assetID = name
                signal.aestheticScore = 0.99
                signal.featureVector = Roll.print(at + 1, off: off)
                signals[name] = signal
            }
            try add("next take", after: 1, off: 0.2, camera: true)
            try add("copy", after: 400 * 86_400, off: 0.35, camera: false)
            var input = InventedRoll.input(assets: assets, signals: signals)
            input.plates = [
                "next take": Scene(1).plate(x: 0.03, side: 0.96),
                "copy": Scene(1).plate(gain: 0.95),
            ]
            if plate { input.plates[id] = Scene(1).plate() }
            let result = ReplayPipeline.run(input)
            #expect(!result.dedupeResult.availableAssetIDs.contains(id))
            return result.state.queue.map { post in
                post.orderedAssetIDs.map { $0 == id ? "original" : $0 }
            }
        }
        let loved = try shown(loved: true).flatMap { $0 }
        #expect(loved.contains("original"))
        #expect(!loved.contains("copy") && !loved.contains("next take"))
        // Nobody marked it: what lost is not asked for, and no post moves.
        #expect(try shown(loved: false) == shown(loved: false, plate: false))
    }

    /// Somebody with a large library has marked hundreds of pictures that friends sent, and
    /// this is asked whenever the feed is arranged. Built without optimisation it takes a
    /// hundred times as long, which says nothing about a phone: a tenth of the pictures then,
    /// and no bar.
    @Test("What marked copies were made of is found quickly, and nothing else is let in")
    func manyMarkedCopies() {
        let isOptimised = !_isDebugAssertConfiguration()
        func print(_ seed: Int, off: Double = 0) -> [Double] {
            Roll.print(seed, off: off, count: 768)
        }
        var assets: [String: AssetRecord] = [:], signals: [String: VisionSignals] = [:]
        func add(_ id: String, at seconds: Double, _ print: [Double], star: Bool = false) {
            var asset = AssetRecord(
                stableID: id, creationDate: Date(timeIntervalSince1970: seconds),
                isFavorite: star
            )
            asset.hasCameraMetadata = !star
            assets[id] = asset
            signals[id] = VisionSignals(assetID: id, aestheticScore: 0.8, featureVector: print)
        }
        let marked = Scene(1).plate(), other = Scene(2).plate()
        var plates: [String: GreyPlate] = [:], lost: [String: GreyPlate] = [:]
        for at in 0..<(isOptimised ? 300 : 30) {
            add("marked-\(at)", at: 1e9 + 1_000 * Double(at), print(at), star: true)
            plates["marked-\(at)"] = marked
        }
        for at in 0..<(isOptimised ? 15_000 : 1_500) {
            add("lost-\(at)", at: 500 * Double(at), print(1_000 + at))
            lost["lost-\(at)"] = other
        }
        // What one of them was made of, a picture that only has its print, one that only
        // has its pixels, and one whose print is shorter.
        add("original", at: 77, print(7, off: 0.5))
        add("alike", at: 78, print(7, off: 0.5))
        add("aligned", at: 79, print(7, off: 0.7))
        add("short", at: 80, Array(print(8).prefix(512)))
        for id in ["original", "aligned", "short"] { lost[id] = Scene(1).plate(gain: 0.95) }
        lost["alike"] = other
        let context = SameShot.Context(
            assets: assets, signals: signals, configuration: .default, plates: plates
        )
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let admitted = context.admitting(lost)
        let seconds = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9
        #expect(Set(admitted.plates.keys).subtracting(plates.keys) == ["original", "short"])
        #expect(!isOptimised || seconds < 0.5, "\(seconds) s")
    }

    @Test("The heart decides between two takes of a view whose headers nobody has read")
    func theLovedTakeOfAnUnreadRoll() {
        var roll = Roll()
        roll.add("first", at: 0, print: 1, off: 0.4, plate: Scene(1).plate())
        roll.add("loved", at: 400, print: 1, star: true,
                 plate: Scene(1).plate(x: 0.02, side: 0.97))
        #expect(SameShot.isCopy("first", "loved", in: roll.context))
        #expect(SameShot.outranks("loved", "first", in: roll.context))
        #expect(!SameShot.outranks("first", "loved", in: roll.context))
    }

    @Test("A header nobody has read yet is no reason to take the later file")
    func anUnreadHeaderIsNoVerdict() throws {
        for size in [4_000, 3_000] {
            var roll = Roll()
            roll.add("original", at: 0, print: 1, plate: Scene(1).plate())
            roll.add("saved later", at: 9_000_000, print: 1, off: 0.1, size: size,
                     camera: true, plate: Scene(1).plate(gain: 0.95))
            #expect(SameShot.outranks("original", "saved later", in: roll.context))
            #expect(!SameShot.outranks("saved later", "original", in: roll.context))
            let shown = try roll.rank([("day", ["original"])]).posts
            #expect(shown.map(\.orderedAssetIDs) == [["original"]])
        }
    }

    @Test("Of two files no camera signed the older one is the source, unless it is tiny")
    func theLargerCopyIsNoSource() throws {
        var roll = Roll()
        roll.add("old", at: 0, print: 1, size: 2_000, camera: false, plate: Scene(1).plate())
        roll.add("enlarged", at: 9_000_000, print: 1, off: 0.1, size: 3_000, camera: false,
                 plate: Scene(1).plate(gain: 0.95))
        roll.add("from the chat", at: 0, print: 5, size: 900, camera: false,
                 plate: Scene(2).plate())
        roll.add("in full", at: 90_000, print: 5, off: 0.1, size: 4_000, camera: false,
                 plate: Scene(2).plate(gain: 0.95))
        roll.add("signed", at: 90_000, print: 7, size: 2_000, camera: true,
                 plate: Scene(3).plate())
        roll.add("wrongly dated", at: 0, print: 7, off: 0.1, size: 4_500, camera: false,
                 plate: Scene(3).plate(gain: 0.95))
        roll.add("chat 2048", at: 0, print: 8, size: 2_048, camera: false,
                 plate: Scene(4).plate())
        roll.add("full 4032", at: 90_000, print: 8, off: 0.1, size: 4_032, camera: false,
                 plate: Scene(4).plate(gain: 0.95))
        for (source, copy) in [
            ("old", "enlarged"), ("in full", "from the chat"), ("signed", "wrongly dated"),
            ("full 4032", "chat 2048"),
        ] {
            #expect(SameShot.isCopy(source, copy, in: roll.context))
            #expect(SameShot.outranks(source, copy, in: roll.context), "\(source)")
            #expect(!SameShot.outranks(copy, source, in: roll.context), "\(source)")
            let shown = try roll.rank([("copy", [copy])]).posts
            #expect(shown.map(\.orderedAssetIDs) == [[source]])
        }
    }

    @Test("A photo outranks a clip of less than half its edge, and the reverse")
    func theSharperOfAPhotoAndAClip() {
        var roll = Roll()
        roll.add("photo", at: 0, print: 1, size: 4_000)
        roll.add("small clip", at: 2, print: 1, size: 1_280, video: true)
        roll.add("full clip", at: 3, print: 1, size: 3_840, video: true)
        roll.add("starred clip", at: 4, print: 1, size: 1_280, video: true, star: true)
        let context = roll.context
        #expect(SameShot.outranks("photo", "small clip", in: context))
        #expect(!SameShot.outranks("photo", "full clip", in: context))
        #expect(!SameShot.outranks("full clip", "photo", in: context))
        #expect(SameShot.outranks("starred clip", "photo", in: context))
    }

    // MARK: The last look

    @Test("One scene on two evenings is up once, and neither post goes for it")
    func theSceneAgain() {
        let day = 86_400.0
        var roll = Roll()
        roll.add("the tree", at: 0, print: 1)
        roll.add("the tree again", at: 2 * day, print: 1, off: 0.22)
        roll.add("the party", at: 2 * day + 7_000, print: 2, faces: 3)
        roll.add("the sofa", at: 5 * day, print: 4)
        roll.add("the sofa later", at: 9 * day, print: 4, off: 0.31)
        roll.add("the two of us", at: 20 * day, print: 5, faces: 2)
        roll.add("the two of us later", at: 24 * day, print: 5, off: 0.22, faces: 2)
        let gone = SameShot.leaving([
            .init(frames: ["the tree"]),
            .init(frames: ["the party", "the tree again"]),
            .init(frames: ["the sofa"]), .init(frames: ["the sofa later"]),
            .init(frames: ["the two of us"]), .init(frames: ["the two of us later"]),
        ], in: roll.context)
        #expect(gone == [[], ["the tree again"], [], [], [], []])
        // What the reader has been given stays, and the other makes room.
        let given = SameShot.leaving([
            .init(frames: ["the tree"]),
            .init(frames: ["the party", "the tree again"], isLocked: true),
        ], in: roll.context)
        #expect(given == [["the tree"], []])
    }

    /// B is like A and like C, and A and C are nothing alike. Judged pair by
    /// pair C could give way to B and B to A, and C's picture would be gone.
    @Test("Whatever leaves, leaves for a frame that is still there")
    func nothingVanishesThroughAChain() {
        var roll = Roll()
        roll.add("a", at: 0, print: 1, aesthetic: 0.7)
        roll.add("b", at: 5, print: 1, off: 0.40, aesthetic: 0.9)
        roll.add("c", at: 10, print: 1, off: 0.78, aesthetic: 0.8)
        #expect(!SameShot.isSame("a", "c", in: roll.context))
        let everyOrder = [["a", "b", "c"], ["c", "b", "a"], ["b", "c", "a"]]
        for frames in everyOrder {
            let gone = SameShot.leaving([.init(frames: frames)], in: roll.context)[0]
            let staying = frames.filter { !gone.contains($0) }
            for id in gone {
                #expect(staying.contains { SameShot.isSame($0, id, in: roll.context) })
            }
        }
    }

    @Test("The post the reader has been given keeps its photo")
    func theNewerPostGivesWay() {
        var roll = Roll()
        roll.add("held", at: 0, print: 1, aesthetic: 0.2)
        roll.add("new", at: 4, print: 1, off: 0.1, aesthetic: 0.9, star: true)
        roll.add("new other", at: 300, print: 2)
        let gone = SameShot.leaving([
            .init(frames: ["new", "new other"]),
            .init(frames: ["held"], isLocked: true),
        ], in: roll.context)
        #expect(gone == [["new"], []])
    }

    @Test("A lone post gives way to a telling, and a bag to both")
    func whichPostGivesWay() {
        var roll = Roll()
        for (at, id) in ["lone", "told", "bagged"].enumerated() {
            roll.add(id, at: Double(at), print: 1)
        }
        for at in 1...4 { roll.add("t\(at)", at: 1_000 * Double(at), print: 10 + at) }
        let gone = SameShot.leaving([
            .init(frames: ["lone"]),
            .init(frames: ["bagged", "t1"], isBag: true),
            .init(frames: ["t2", "told", "t3", "t4"]),
        ], in: roll.context)
        #expect(gone == [["lone"], ["bagged"], []])
    }

    // MARK: The doors

    @Test("The draw spends one seat on one shot, however small the pool")
    func theDraw() {
        var roll = Roll()
        roll.add("view", at: 0, print: 1, aesthetic: 0.9)
        roll.add("view again", at: 3, print: 1, off: 0.2, aesthetic: 0.89)
        roll.add("supper", at: 4_000, print: 2, aesthetic: 0.6)
        let drawn = PostCandidateGenerator.greedySelect(
            count: 2, from: roll.assets, cluster: roll.cluster,
            archetype: .montage, variant: 0, seed: 1,
            context: roll.generation
        ).map(\.stableID)
        #expect(Set(drawn) == ["view", "supper"])
    }

    @Test("A later variant shows the best take too, though an earlier one used it")
    func laterVariantsKeepTheBestTake() {
        var roll = Roll()
        roll.add("group", at: 0, print: 1, faces: 9, aesthetic: 0.9)
        roll.add("group, half ready", at: 8, print: 1, off: 0.2, faces: 8, aesthetic: 0.6)
        roll.add("supper", at: 4_000, print: 2, aesthetic: 0.7)
        let drawn = PostCandidateGenerator.greedySelect(
            count: 2, from: Array(roll.assets.dropFirst()), takes: roll.assets,
            cluster: roll.cluster, archetype: .montage, variant: 1, seed: 1,
            context: roll.generation
        ).map(\.stableID)
        #expect(Set(drawn) == ["group", "supper"])
    }

    @Test("Four presses at one embrace are one picture, and it still has a post")
    func oneEmbrace() {
        var roll = Roll()
        for at in 0..<4 {
            roll.add("take \(at)", at: Double(at) * 3, print: 1, off: 0.05 * Double(at),
                     faces: 2, aesthetic: at == 2 ? 0.95 : 0.8)
        }
        func told(_ frames: Int) -> [[String]] {
            var cluster = roll.cluster
            cluster.assetIDs = Array(cluster.assetIDs.prefix(frames))
            return PostCandidateGenerator.generate(
                cluster: cluster, context: roll.generation
            ).map(\.orderedAssetIDs)
        }
        #expect(told(4).contains(["take 2"]))
        #expect(told(4).allSatisfy { $0.count == 1 })
    }

    @Test("The page cap keeps one take, and both ends of a pan")
    func theCap() {
        var roll = Roll()
        roll.add("a", at: 0, print: 1, aesthetic: 0.8)
        roll.add("b", at: 5, print: 1, off: 0.40, aesthetic: 0.5)
        roll.add("c", at: 10, print: 1, off: 0.78, aesthetic: 0.7)
        roll.add("clip of a", at: 1, print: 1, off: 0.05, aesthetic: 0.9,
                 size: 1_000, video: true)
        let kept = PostCandidateGenerator.capSingleMomentPosts(
            roll.assets, context: roll.generation
        ).map(\.stableID)
        #expect(kept == ["a", "c"])
    }

    @Test("A post that only shows what is already up does not ship")
    func theRefusal() throws {
        var roll = Roll()
        for at in 0..<5 { roll.add("told \(at)", at: Double(at) * 400, print: 10 + at) }
        // Another file of one of them, half a year on, alone in its post.
        roll.replacePlate(of: "told 2", with: Scene(1).plate())
        roll.add("forwarded", at: 15_000_000, print: 12, off: 0.2,
                 plate: Scene(1).plate(gain: 0.9, lift: 8))
        let ranked = try roll.rank([
            ("story", roll.assets.prefix(5).map(\.stableID)),
            ("copy", ["forwarded"]),
        ])
        #expect(ranked.posts.count == 1)
        #expect(ranked.posts.first?.orderedAssetIDs.contains("told 2") == true)
        #expect(ranked.explanations.flatMap(\.rejectedReasons)
            .contains("same-shot-already-shown"))
    }

    @Test("No shot is up twice across two posts, or beside the reader's queue")
    func theWholeFeed() throws {
        var roll = Roll()
        for at in 0..<5 { roll.add("left \(at)", at: Double(at) * 400, print: 10 + at) }
        for at in 0..<5 {
            roll.add("right \(at)", at: 12_000 + Double(at) * 400, print: 20 + at)
        }
        // A take of a frame in the other post, filed under this one: the clock
        // puts the two of them two minutes apart.
        roll.move("right 2", to: 400 * 3 + 120, print: 13, off: 0.40)
        let tellings = [
            ("trip:x:story-ch1", (0..<5).map { "left \($0)" }),
            ("trip:x:story-ch2", (0..<5).map { "right \($0)" }),
        ]
        let together = try roll.rank(tellings)
        #expect(together.posts.count == 2)
        #expect(roll.repeats(in: together.posts).isEmpty)

        let first = try roll.rank([tellings[1]])
        var state = FeedState()
        state.queue = first.posts
        let later = try roll.rank(tellings, feedState: state)
        let held = first.posts.flatMap(\.orderedAssetIDs)
        #expect(held.contains("right 2"))
        #expect(!later.posts.flatMap(\.orderedAssetIDs).contains("left 3"))
        #expect(roll.repeats(in: first.posts + later.posts).isEmpty)
    }

    @Test("The one picture of the next half hour joins the post that tells it")
    func oneWalkOnePost() throws {
        var roll = Roll()
        for at in 0..<3 {
            roll.add("walk \(at)", at: 1_400 + Double(at) * 300, print: 10 + at, faces: 1)
        }
        roll.add("on his shoulders", at: 0, print: 20, faces: 2)
        roll.add("at the bakery", at: 7_200, print: 30, faces: 2)
        roll.add("a gate", at: 900, print: 40)
        let walk = (0..<3).map { "walk \($0)" }
        let posts = try roll.join([["on his shoulders"], walk, ["at the bakery"], ["a gate"]])
        #expect(posts.count == 3)
        #expect(posts.contains { Set($0) == Set(walk + ["on his shoulders"]) })
        // Hours later is another post, and so is what shares neither people nor look.
        #expect(posts.contains(["at the bakery"]))
        #expect(posts.contains(["a gate"]))
    }

    @Test("Two lone pictures of one moment are a post of two, or the better one")
    func twoAloneInOneSitting() throws {
        var roll = Roll()
        roll.add("the sky", at: 0, print: 1, aesthetic: 0.9)
        roll.add("the sky and the road", at: 130, print: 1, off: 0.54, aesthetic: 0.6)
        roll.add("the ride", at: 40_000, print: 7, faces: 1)
        roll.add("the spray", at: 40_090, print: 8, faces: 1)
        roll.add("the harbour", at: 200_000, print: 5)
        roll.add("a ship elsewhere", at: 201_000, print: 6)
        let posts = try roll.join(roll.assets.map { [$0.stableID] })
        #expect(posts.map { Set($0) } == [
            ["the sky"], ["the ride", "the spray"], ["the harbour"], ["a ship elsewhere"],
        ])
    }

    @Test("A second telling of one outing brings somebody, or it is the first again")
    func twoTellingsWithNobodyInThem() throws {
        func told(_ faces: Int) throws -> [[String]] {
            var roll = Roll()
            for at in 0..<3 {
                roll.add("rides \(at)", at: Double(at) * 400, print: 10 + at)
                roll.add("stalls \(at)", at: 12_000 + Double(at) * 400, print: 20 + at,
                         faces: at == 0 ? faces : 0)
            }
            return try roll.join([
                (0..<3).map { "rides \($0)" }, (0..<3).map { "stalls \($0)" },
            ], events: ["the park"], worth: { $0.hasPrefix("rides") ? 0.8 : 0.6 })
        }
        #expect(try told(0) == [["rides 0", "rides 1", "rides 2"]])
        #expect(try told(2).count == 2)
    }

    @Test("When only the copy has a post, the source and its day take its place")
    func theSourceTakesItsPlace() throws {
        var roll = Roll()
        roll.add("source", at: 0, print: 1, plate: Scene(1).plate())
        roll.add("forwarded", at: 15_000_000, print: 1, off: 0.2, size: 1_200,
                 plate: Scene(1).plate(gain: 0.9, lift: 8))
        let ranked = try roll.rank([("copy", ["forwarded"])])
        let post = try #require(ranked.posts.first)
        #expect(post.orderedAssetIDs == ["source"])
        #expect(post.cropRects.keys.sorted() == ["source"])
        let copyAlone = try #require(try roll.rank(
            [("copy", ["forwarded"])], plates: false
        ).posts.first)
        #expect(copyAlone.orderedAssetIDs == ["forwarded"])
        #expect([post.headline, post.subhead]
            != [copyAlone.headline, copyAlone.subhead])
    }

    @Test("A source that nobody can open now leaves the copy its place")
    func theSourceThatIsAway() throws {
        var roll = Roll()
        roll.add("source", at: 0, print: 1, plate: Scene(1).plate())
        roll.add("copy", at: 9_000_000, print: 1, off: 0.1, camera: false, plate: Scene(1).plate(gain: 0.95))
        for (takes, shown) in [(["copy"], "copy"), (["copy", "source"], "source")] {
            #expect(try roll.rank([("copy", ["copy"])], takes: Set(takes))
                .posts.map(\.orderedAssetIDs) == [[shown]])
        }
    }

    @Test("A source is not brought in beside another take of itself")
    func theSourceIsNotASecondTake() throws {
        var roll = Roll()
        for at in 0..<5 { roll.add("told \(at)", at: Double(at) * 400, print: 10 + at) }
        roll.add("source", at: 803, print: 12, off: 0.40, plate: Scene(1).plate())
        roll.add("forwarded", at: 15_000_000, print: 12, off: 0.45, size: 1_200,
                 plate: Scene(1).plate(gain: 0.9, lift: 8))
        #expect(SameShot.isSame("told 2", "source", in: roll.context))
        #expect(!SameShot.isSame("told 2", "forwarded", in: roll.context))
        let ranked = try roll.rank([
            ("story", (0..<5).map { "told \($0)" }),
            ("copy", ["forwarded"]),
        ])
        #expect(ranked.posts.map(\.orderedAssetIDs) == [(0..<5).map { "told \($0)" }])
    }

    @Test("Three files of two pictures are a whole post of two")
    func theFloorCountsPictures() {
        var roll = Roll()
        roll.add("view", at: 0, print: 1, aesthetic: 0.9)
        roll.add("view again", at: 3, print: 1, off: 0.2, aesthetic: 0.8)
        roll.add("supper", at: 4_000, print: 2, aesthetic: 0.8)
        let posts = PostCandidateGenerator.generate(
            cluster: roll.cluster, context: roll.generation
        )
        #expect(posts.contains {
            Set($0.orderedAssetIDs) == ["view", "supper"]
        })
    }

    @Test("Two pictures of one moment run as the better one, not as a post of two")
    func secondsAreNotAStory() {
        var roll = Roll()
        roll.add("three friends", at: 0, print: 1, faces: 3, aesthetic: 0.9)
        roll.add("again", at: 1, print: 1, off: 0.2, faces: 3, aesthetic: 0.8)
        roll.add("from the side", at: 5, print: 2, faces: 3, aesthetic: 0.8)
        let posts = PostCandidateGenerator.generate(
            cluster: roll.cluster, context: roll.generation
        ).map(\.orderedAssetIDs)
        #expect(posts.contains(["three friends"]))
        #expect(posts.allSatisfy { $0.count == 1 })
    }
}

// MARK: - Two cameras

@Suite("Two cameras, two clocks")
struct CameraClocksTests {
    /// The phone's evening, and a borrowed camera eight hours fast.
    private func party(cameraAt start: Double) -> Roll {
        var roll = Roll()
        roll.add("phone 1", at: 0, print: 1, faces: 6, located: true)
        roll.add("phone 2", at: 200, print: 2, faces: 5)
        roll.add("camera 1", at: start + 230, print: 2, off: 0.45, faces: 5, size: 6_000)
        roll.add("camera 2", at: start + 500, print: 3, size: 6_000)
        roll.add("next day", at: 100_000, print: 4, faces: 3)
        return roll
    }

    @Test("The camera moves onto the phone's time, with everything it brought")
    func theCameraMoves() {
        let hours = 8 * 3_600.0
        for sign in [1.0, -1.0] {
            let roll = party(cameraAt: sign * hours)
            #expect(CameraClocks.shifts(for: roll.assets, signals: roll.signals)
                == ["camera 1": -sign * hours, "camera 2": -sign * hours])
        }
    }

    @Test("Nothing moves without a whole hour, the same people and another camera")
    func nothingElseMoves() {
        let half = party(cameraAt: 7.5 * 3_600)
        #expect(CameraClocks.shifts(for: half.assets, signals: half.signals).isEmpty)

        var others = party(cameraAt: 8 * 3_600)
        others.move("camera 1", to: 8 * 3_600 + 230, print: 9, off: 0)
        #expect(CameraClocks.shifts(for: others.assets, signals: others.signals)
            .isEmpty)

        // The phone was there the second time too.
        var back = party(cameraAt: 8 * 3_600)
        back.add("phone 3", at: 8 * 3_600 + 600, print: 5)
        #expect(CameraClocks.shifts(for: back.assets, signals: back.signals).isEmpty)
    }

    @Test("With no phone about, the camera with more files is taken at its word")
    func moreFilesWin() {
        var roll = Roll()
        roll.add("a 1", at: 0, print: 1, faces: 4)
        roll.add("b 1", at: 3 * 3_600 + 20, print: 1, off: 0.3, faces: 4, size: 6_000)
        #expect(CameraClocks.shifts(for: roll.assets, signals: roll.signals)
            == ["b 1": -3 * 3_600])
        roll.add("b 2", at: 3 * 3_600 + 60, print: 2, size: 6_000)
        #expect(CameraClocks.shifts(for: roll.assets, signals: roll.signals)
            == ["a 1": 3 * 3_600])
    }
}

// MARK: - The matcher and the file it reads

@Suite("Grey plates")
struct GreyPlateTests {
    @Test("A crop, a zoom and a change of light still line up")
    func sameScene() throws {
        let whole = Scene(3).plate()
        let others = [
            Scene(3).plate(x: 0.06, y: 0.04),
            Scene(3).plate(x: 0.15, y: 0.15, side: 0.70),
            Scene(3).plate(gain: 0.7, lift: 30),
            Scene(3).plate(shape: (3, 4), x: 0.125, side: 0.75),
        ]
        for other in others {
            let match = PlateDesk.shared.match(whole, other)
            #expect(match.coarse >= SameShot.copyFrame)
            #expect(match.fine >= SameShot.copyDetail)
            #expect(PlateDesk.shared.match(other, whole) == match)
        }
    }

    @Test("Different scenes, and frames with nothing in them, do not")
    func otherScenes() throws {
        for (a, b) in [(1, 2), (2, 3), (3, 4), (4, 5), (5, 6)] {
            let match = PlateDesk.shared.match(Scene(a).plate(), Scene(b).plate())
            #expect(match.fine < SameShot.takeDetail)
        }
        let black = Scene(1).plate(gain: 0, lift: 6)
        let grey = Scene(2).plate(gain: 0, lift: 120)
        #expect(PlateDesk.shared.match(black, grey).fine < SameShot.takeDetail)
        #expect(PlateDesk.shared.match(black, Scene(1).plate()).fine
            < SameShot.takeDetail)
    }

    /// More pictures than the desk has places for. An answer does not depend on what was
    /// asked before, nor on whether the plates were still open.
    @Test("The desk says the same whatever it has put away meanwhile")
    func asOnAnEmptyDesk() {
        let plates = (0..<60).map { Scene($0 % 20).plate(x: 0.01 * Double($0 / 20)) }
        let pairs = (0..<60).map { ($0, ($0 + 20) % 60) } + (0..<40).map { ($0, $0 + 7) }
        let desk = PlateDesk()
        let first = pairs.map { desk.match(plates[$0.0], plates[$0.1]) }
        #expect(first.prefix(20).allSatisfy { $0.fine >= SameShot.takeDetail })
        #expect(pairs.map { desk.match(plates[$0.0], plates[$0.1]) } == first)
        #expect(pairs.reversed().map { pair in
            let desk = PlateDesk()
            return desk.match(plates[pair.1], plates[pair.0])
        } == first.reversed())
        let cleared = PlateDesk()
        #expect(pairs.map {
            cleared.clearBench()
            return cleared.match(plates[$0.0], plates[$0.1])
        } == first)
    }

    @Test("A plate is small, keeps its shape and comes back out of its bytes")
    func roundTrip() throws {
        #expect(GreyPlate.size(ofPicture: 3_024, by: 4_032)! == (72, 96))
        #expect(GreyPlate.size(ofPicture: 0, by: 10) == nil)
        let plate = Scene(4).plate(shape: (3, 4))
        #expect(plate.encoded.count < 4_000)
        let pixels = try #require(GreyPlate(encoded: plate.encoded).pixels())
        #expect((pixels.width, pixels.height) == (72, 96))
        #expect(GreyPlate(encoded: plate.encoded) == plate)
    }

    @Test("Every tone survives to within its rounding, noise included")
    func tones() throws {
        var state: UInt64 = 7
        let noise = (0..<(96 * 64)).map { _ -> UInt8 in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return UInt8(truncatingIfNeeded: state >> 40)
        }
        let ramp: [UInt8] = (0..<(96 * 64)).map { at in
            let column = at % 96
            return UInt8(column * 255 / 95)
        }
        let black = [UInt8](repeating: 0, count: 96 * 64)
        let white = [UInt8](repeating: 255, count: 96 * 64)
        for grey: [UInt8] in [noise, ramp, black, white] {
            let plate = try #require(GreyPlate(width: 96, height: 64, grey: grey))
            let back = try #require(plate.pixels())
            #expect(zip(back.values, grey).allSatisfy { abs($0 - Float($1)) <= 3 })
        }
        #expect(GreyPlate(width: 96, height: 64, grey: ramp.dropLast()) == nil)
        #expect(GreyPlate(width: 96, height: 4, grey: ramp) == nil)
    }

    @Test("Bytes that are not a plate, or half of one, are no plate at all")
    func tornPlates() {
        let whole = Scene(4).plate().encoded
        #expect(GreyPlate(encoded: Data([1, 2, 3])).pixels() == nil)
        #expect(GreyPlate(encoded: Data()).pixels() == nil)
        for cut in stride(from: 0, to: whole.count - 2, by: 97) {
            #expect(GreyPlate(encoded: whole.prefix(cut)).pixels() == nil)
        }
        #expect(GreyPlate(encoded: Data([9]) + whole.dropFirst()).pixels() == nil)
        let garbage = Data([1, 96, 96] + [UInt8](repeating: 0xFF, count: 4_000))
        #expect(GreyPlate(encoded: garbage).pixels() == nil)
    }

    @Test("Records come back, the last one of an id wins, a torn end is found")
    func records() throws {
        func record(_ id: String, _ bytes: [UInt8]) throws -> Data {
            try #require(SidecarRecords.record(id: id, payload: Data(bytes), unit: 2))
        }
        var file = try record("one", [1, 2]) + record("two", [3, 4, 5, 6])
        file += try record("one", [7, 8])
        let whole = file.count
        #expect(SidecarRecords.read(file, unit: 2).intact == whole)
        let third = try record("three", [9, 9, 9, 9])
        for cut in 1..<third.count {
            let read = SidecarRecords.read(file + third.prefix(cut), unit: 2)
            #expect(read.intact == whole)
            #expect(read.payloads == [
                "one": Data([7, 8]), "two": Data([3, 4, 5, 6]),
            ])
        }
        #expect(SidecarRecords.record(id: "", payload: Data([1])) == nil)
        #expect(SidecarRecords.record(id: "odd", payload: Data([1]), unit: 2) == nil)
        #expect(SidecarRecords.record(id: "none", payload: Data()) == nil)
    }

    @Test("A harness finds the plates beside a snapshot or where it is told to look")
    func sidecar() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("plates-\(UUID().uuidString)")
        let elsewhere = folder.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(
            at: elsewhere, withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: folder) }
        let snapshot = folder.appendingPathComponent("roll.json")
        let plate = Scene(5).plate()
        let record = try #require(
            SidecarRecords.record(id: "a", payload: plate.encoded)
        )
        let none = ShippedInputs.plateSidecar(besides: snapshot, environment: [:])
        #expect(none.value?.isEmpty == true && !none.isShipped)
        try record.write(to: elsewhere.appendingPathComponent("roll.plates.bin"))
        #expect(ShippedInputs.plateSidecar(
            besides: snapshot, environment: ["REPLAY_PLATES": elsewhere.path]
        ).value == ["a": plate])
        try record.write(to: folder.appendingPathComponent(GreyPlate.sidecarName))
        #expect(ShippedInputs.plateSidecar(besides: snapshot, environment: [:])
            .value == ["a": plate])
    }
}

// MARK: - Fixtures

/// A made-up scene: forty soft and hard shapes at places a seed picks. Any
/// window of it can be photographed at any size.
struct Scene {
    private var shapes: [(x: Double, y: Double, r: Double, tone: Double, hard: Bool)]

    init(_ seed: Int) {
        var state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 | 1
        func next() -> Double {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Double(state >> 11) / Double(UInt64(1) << 53)
        }
        shapes = (0..<40).map { _ in
            (next(), next(), 0.03 + 0.12 * next(), 200 * next() - 100, next() > 0.4)
        }
    }

    func plate(
        shape: (Int, Int) = (1, 1), x: Double = 0, y: Double = 0,
        side: Double = 1, gain: Double = 1, lift: Double = 0, people: Int? = nil
    ) -> GreyPlate {
        // A room seen softly, and what stood in it at that moment.
        var scene = shapes
        if let people {
            scene = shapes.map { ($0.x, $0.y, $0.r * 2, $0.tone * 0.6, false) }
            scene += Scene(people).shapes.map {
                ($0.x, $0.y, $0.r * 0.2, $0.tone, true)
            }
        }
        let long = GreyPlate.longEdge
        let width = long * shape.0 / max(shape.0, shape.1)
        let height = long * shape.1 / max(shape.0, shape.1)
        // Three looks a pixel each way, as a reduced photograph would have.
        let fine = 3
        // `side` is the long edge of the window, in scenes.
        let step = side / Double(long * fine)
        var bytes = [UInt8](repeating: 0, count: width * height)
        for row in 0..<height {
            for column in 0..<width {
                var total = 0.0
                for look in 0..<(fine * fine) {
                    let px = x + (Double(column * fine + look % fine) + 0.5) * step
                    let py = y + (Double(row * fine + look / fine) + 0.5) * step
                    var tone = 128.0
                    for shape in scene {
                        let away = ((px - shape.x) * (px - shape.x)
                            + (py - shape.y) * (py - shape.y)).squareRoot() / shape.r
                        tone += shape.tone
                            * (shape.hard ? (away < 1 ? 1 : 0) : max(0, 1 - away))
                    }
                    total += min(255, max(0, tone * gain + lift))
                }
                bytes[row * width + column] = UInt8(total / Double(fine * fine))
            }
        }
        return GreyPlate(width: width, height: height, grey: bytes)!
    }
}

extension GreyPlate {
    /// The same picture with the focus missed: every pixel is the mean of those around it.
    func outOfFocus(by reach: Int = 2) -> GreyPlate {
        let sharp = pixels()!
        var grey: [UInt8] = []
        for y in 0..<sharp.height {
            for x in 0..<sharp.width {
                var sum: Float = 0, count: Float = 0
                for row in max(0, y - reach)...min(sharp.height - 1, y + reach) {
                    for column in max(0, x - reach)...min(sharp.width - 1, x + reach) {
                        sum += sharp.values[row * sharp.width + column]
                        count += 1
                    }
                }
                grey.append(UInt8(sum / count))
            }
        }
        return GreyPlate(width: sharp.width, height: sharp.height, grey: grey)!
    }
}

struct Roll {
    private(set) var assets: [AssetRecord] = []
    private(set) var signals: [String: VisionSignals] = [:]
    private var plates: [String: GreyPlate] = [:]
    /// Those that lost to another take before anybody scored them.
    var lost: Set<String> = []
    private static let start = Date(timeIntervalSince1970: 1_600_000_000)

    /// `off` is the distance between this frame's print and the seed's own, and
    /// `far` how many of the faces are in the background.
    mutating func add(
        _ id: String, at seconds: Double, print seed: Int?, off: Double = 0,
        faces: Int = 0, far: Int = 0, aesthetic: Double = 0.8, size: Int = 4_000,
        video: Bool = false, star: Bool = false, located: Bool = false,
        camera: Bool? = nil, plate: GreyPlate? = nil, shape: (Int, Int)? = nil,
        label: String = "harbour", quality: Double? = nil
    ) {
        var asset = AssetRecord(
            stableID: id,
            creationDate: Self.start.addingTimeInterval(seconds),
            coordinate: located ? Coordinate(latitude: 1, longitude: 1) : nil,
            mediaType: video ? .video : .photo,
            duration: video ? 5 : 0,
            pixelWidth: shape?.0 ?? size, pixelHeight: shape?.1 ?? size * 3 / 4,
            isFavorite: star
        )
        asset.hasCameraMetadata = camera
        assets.append(asset)
        signals[id] = VisionSignals(
            assetID: id, aestheticScore: aesthetic,
            faceRects: (0..<faces).map {
                let near = $0 < faces - far ? 1 : 0.4
                return NormalizedRect(
                    x: 0.1 * Double($0), y: 0.3, width: 0.08 * near, height: 0.1 * near
                )
            },
            sceneLabels: [SceneLabel(label, confidence: 0.85)],
            featureVector: seed.map { Self.print($0, off: off) } ?? [],
            faceQuality: quality
        )
        plates[id] = plate
    }

    mutating func move(_ id: String, to seconds: Double, print seed: Int, off: Double) {
        let at = assets.firstIndex { $0.stableID == id }!
        assets[at].creationDate = Self.start.addingTimeInterval(seconds)
        signals[id]!.featureVector = Self.print(seed, off: off)
    }

    mutating func smile(_ id: String, _ expression: FaceExpression) {
        signals[id]!.expression = expression
    }

    /// What a crop may not lose. With `wide` somebody stands from edge to edge, so
    /// that the picture cannot fill the phone.
    mutating func measure(_ id: String, wide: Bool = false) {
        signals[id]!.framing = PhotoFraming(
            people: wide ? [NormalizedRect(x: 0.02, y: 0.25, width: 0.96, height: 0.7)] : []
        )
    }

    /// One of its people moves, in widths of their own face.
    mutating func step(_ id: String, face: Int, by widths: Double) {
        let old = signals[id]!.faceRects[face]
        signals[id]!.faceRects[face] = NormalizedRect(
            x: old.x + widths * old.width, y: old.y, width: old.width, height: old.height
        )
    }

    mutating func know(_ id: String, words: Int? = nil, screenshot: Bool = false) {
        signals[id]!.textRegionCount = words
        assets[assets.firstIndex { $0.stableID == id }!].isScreenshot = screenshot
    }

    mutating func replacePlate(of id: String, with plate: GreyPlate) {
        plates[id] = plate
    }

    var context: SameShot.Context { context(plates: true) }

    private func context(plates used: Bool) -> SameShot.Context {
        var context = SameShot.Context(
            assets: Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) }),
            signals: signals, configuration: .default,
            plates: used ? plates.filter { !lost.contains($0.key) } : [:]
        )
        if used { context.lostPlates = plates.filter { lost.contains($0.key) } }
        return context
    }

    var cluster: ClusterCandidate { cluster("all", assets.map(\.stableID)) }

    var generation: PostGenerationContext {
        PostGenerationContext(
            assets: assets, signals: signals, configuration: .default,
            sameShot: context
        )
    }

    func repeats(in posts: [PostSpec]) -> [String] {
        let context = context
        let shown = posts.flatMap(\.orderedAssetIDs)
        return shown.indices.flatMap { a in
            shown.indices.filter { b in
                a < b && SameShot.isSame(shown[a], shown[b], in: context)
            }.map { shown[a] + " / " + shown[$0] }
        }
    }

    func rank(
        _ tellings: [(id: String, frames: [String])],
        feedState: FeedState = FeedState(), plates: Bool = true,
        takes: Set<String> = [], worth: [String: Double] = [:], head: JunkProbe? = nil,
        lastPass events: [String: String]? = nil
    ) throws -> RankingResult {
        let prepared = try PostMaterializer.prepare(
            candidates: tellings.map { candidate($0.id, $0.frames) },
            tracks: [Self.track]
        )
        var configuration = TuningConfiguration.default
        configuration.openingCount = 0
        configuration.maximumFeedPosts = 40
        configuration.maximumHeroFraction = 0.9
        configuration.worthinessProbe = head
        if events != nil { configuration.junkProbe = self.head(saying: 0.02) }
        @Sendable func tell(_ event: String, _ ids: [String]) -> PreparedPost? {
            try? PostMaterializer.prepare(
                candidates: [candidate(event + FeedRanker.toldLast + ids[0], ids)],
                tracks: [Self.track]
            ).first
        }
        return FeedRanker.rank(prepared, context: RankingContext(
            assets: assets, signals: signals,
            clusters: tellings.map { cluster(Self.home($0.id), $0.frames) },
            feedState: feedState,
            referenceDate: Self.start.addingTimeInterval(60_000_000),
            configuration: configuration,
            faceAreaBar: events == nil ? 0 : 0.003,
            eventOfAsset: events ?? [:],
            worthByID: worth,
            sameShot: context(plates: plates),
            offered: Set((events ?? [:]).keys),
            takes: takes,
            telling: events == nil ? nil : tell
        ))
    }

    /// A head that gives every picture of this roll the same score.
    func head(saying worth: Double) -> JunkProbe {
        let id = assets[0].stableID
        let length = signals[id]!.featureVector.count
            + JunkProbe.assetScalars(asset: assets[0], signal: signals[id]!).count
        return JunkProbe(
            weights: Array(repeating: 0, count: length), bias: log(worth / (1 - worth))
        )
    }

    /// These posts after the last look, and the records it hands on.
    func lastLook(
        _ tellings: [[String]], reader: ([PostSpec]) -> FeedState = { _ in FeedState() }
    ) throws -> ([[String]], [String: AssetRecord]) {
        var prepared = try PostMaterializer.prepare(
            candidates: tellings.map { candidate($0[0], $0) }, tracks: [Self.track]
        )
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        var selected = Array(prepared.indices)
        let repeats = FeedRanker.takeDownRepeats(
            selected: &selected, prepared: &prepared, assetsByID: byID,
            context: RankingContext(
                assets: assets, signals: signals, clusters: [],
                feedState: reader(prepared.map(\.spec)), sameShot: context
            )
        )
        return (
            selected.map { prepared[$0].spec.orderedAssetIDs },
            repeats.handingOnHearts(to: byID)
        )
    }

    /// What is left of these posts when each thing has one.
    func join(
        _ tellings: [[String]], events: [String]? = nil,
        worth: (String) -> Double = { _ in 0.7 }
    ) throws -> [[String]] {
        var prepared = try PostMaterializer.prepare(
            candidates: tellings.map { candidate($0[0], $0, events: events) },
            tracks: [Self.track]
        )
        let context = RankingContext(
            assets: assets, signals: signals, clusters: [], faceAreaBar: 0.005,
            worthByID: Dictionary(uniqueKeysWithValues: assets.map {
                ($0.stableID, worth($0.stableID))
            }),
            sameShot: context
        )
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        var selected = Array(prepared.indices)
        var descriptors = prepared.map {
            FeedRanker.storyDescriptor(
                assetIDs: $0.spec.orderedAssetIDs, lens: .outing,
                assetsByID: byID, signals: signals
            )
        }
        var sets = prepared.map { Set($0.spec.orderedAssetIDs) }
        var recipes = prepared.map(\.candidate.id)
        _ = FeedRanker.joinLoneMoments(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &sets, candidateRecipes: &recipes,
            assetsByID: byID, looseBar: 0.7, context: context
        )
        return selected.map { prepared[$0].spec.orderedAssetIDs }
    }

    private static let track = MusicTrack(
        id: "t", filename: "t.m4a", moodTags: ["warm"], bpm: 100,
        energy: 0.5, valence: 0.5, loopable: true, license: "generated"
    )

    /// Chapters name their own trip; anything else is an outing by itself.
    private static func home(_ id: String) -> String {
        id.contains(":") ? id : "outing:event-\(id)"
    }

    private func cluster(_ id: String, _ frames: [String]) -> ClusterCandidate {
        ClusterCandidate(
            id: id, assetIDs: frames, lens: .outing, confidence: 0.9,
            features: ClusterFeatures(span: 3_600), cohesionScore: 0.9
        )
    }

    private func candidate(
        _ id: String, _ frames: [String], events: [String]? = nil
    ) -> PostCandidate {
        let dates = assets.filter { frames.contains($0.stableID) }.map(\.creationDate)
        return PostCandidate(
            id: id, clusterID: Self.home(id), lens: .outing,
            archetype: frames.count > 1 ? .montage : .heroShot,
            orderedAssetIDs: frames,
            cropHints: Dictionary(uniqueKeysWithValues: frames.map {
                ($0, CropHint(frame: .fullBleed9x16))
            }),
            captionInputs: CaptionInputs(
                startDate: dates.min()!, endDate: dates.max()!, season: .summer,
                labels: ["harbour"], assetCount: frames.count
            ),
            musicMood: MusicMoodVector(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0),
            cohesionScore: 0.9, noveltySeed: ReplayMath.stableSeed(id),
            eventIDs: events
        )
    }

    /// Two unit vectors at angle t are 2 sin(t/2) apart.
    static func print(_ seed: Int, off: Double, count: Int = 32) -> [Double] {
        let home = unit(seed, count), away = unit(seed + 1_000, count)
        let along = zip(home, away).reduce(0) { $0 + $1.0 * $1.1 }
        let square = normalized(zip(away, home).map { $0 - along * $1 })
        let angle = 2 * asin(off / 2)
        return zip(home, square).map { cos(angle) * $0 + sin(angle) * $1 }
    }

    private static func unit(_ seed: Int, _ count: Int) -> [Double] {
        var state = UInt64(truncatingIfNeeded: seed) &* 2_654_435_761 &+ 1
        return normalized((0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(UInt64(1) << 53) - 0.5
        })
    }

    private static func normalized(_ vector: [Double]) -> [Double] {
        let length = vector.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return vector.map { $0 / length }
    }
}
