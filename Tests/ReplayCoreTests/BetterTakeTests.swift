import Foundation
import Testing
@testable import ReplayCore

/// Several pictures of one moment, and the feed shows the one where nobody
/// looks away.
@Suite("The better take")
struct BetterTakeTests {
    private func take(
        _ id: String, of roll: Roll, worth: [String: Double] = [:]
    ) -> String? {
        let context = roll.context
        return SameShot.bestTake(
            of: id,
            among: SameShot.rivals(
                of: id, among: roll.assets.map(\.stableID), in: context
            ),
            in: context, worth: worth
        )
    }

    @Test("Of the shots of one moment, the one where they came out best")
    func theBestOfThree() {
        var roll = Roll()
        roll.add("looks away", at: 0, print: 1, faces: 2, quality: 0.41)
        roll.add("smiles", at: 4, print: 1, off: 0.2, faces: 2, quality: 0.60)
        roll.add("blinks", at: 7, print: 1, off: 0.2, faces: 2, quality: 0.48)
        #expect(take("looks away", of: roll) == "smiles")
        #expect(take("blinks", of: roll) == "smiles")
        #expect(take("smiles", of: roll) == nil)
    }

    @Test("A hair better is no better")
    func aHairBetter() {
        var roll = Roll()
        roll.add("shown", at: 0, print: 1, faces: 1, quality: 0.50)
        roll.add("a hair", at: 3, print: 1, off: 0.2, faces: 1, quality: 0.53)
        #expect(take("shown", of: roll) == nil)
    }

    @Test("A laugh is worth more than a face held still")
    func theWholePictureCounts() {
        var roll = Roll()
        roll.add("laughs", at: 0, print: 1, faces: 1, quality: 0.40)
        roll.add("poses", at: 3, print: 1, off: 0.2, faces: 1, quality: 0.50)
        #expect(take("laughs", of: roll, worth: ["laughs": 0.85, "poses": 0.70]) == nil)
        #expect(take("laughs", of: roll, worth: ["laughs": 0.85, "poses": 0.80]) == "poses")
    }

    @Test("Where a smile was seen it decides, and not the face held still")
    func theOneWhoLaughs() {
        var roll = Roll()
        roll.add("blank", at: 0, print: 1, faces: 2, quality: 0.58)
        roll.add("smiles", at: 6, print: 1, off: 0.2, faces: 2, quality: 0.55)
        roll.add("laughs", at: 8, print: 1, off: 0.2, faces: 2, quality: 0.49)
        roll.add("sharper", at: 9, print: 1, off: 0.2, faces: 2, quality: 0.70)
        roll.smile("blank", FaceExpression(faces: 2, smiling: 1))
        #expect(take("blank", of: roll) == "sharper")
        roll.smile("smiles", FaceExpression(faces: 2, smiling: 2))
        roll.smile("laughs", FaceExpression(faces: 2, smiling: 2, laughing: 1))
        roll.smile("sharper", FaceExpression(faces: 2, smiling: 0))
        #expect(take("blank", of: roll) == "laughs")
        #expect(take("smiles", of: roll) == "laughs")
        #expect(take("laughs", of: roll) == nil)
        // Not at any price.
        #expect(take(
            "blank", of: roll, worth: ["blank": 0.8, "laughs": 0.6, "smiles": 0.75]
        ) == "smiles")
    }

    @Test("No laugh makes up for a face out of focus or a picture too dark to show")
    func theBlurredLaugh() {
        for (looks, quality) in [(0.75, 0.15), (0.46, 0.55)] {
            var roll = Roll()
            roll.add("crisp", at: 0, print: 1, faces: 1, aesthetic: 0.77, quality: 0.60)
            roll.add("spoiled", at: 3, print: 1, off: 0.2, faces: 1, aesthetic: looks, quality: quality)
            roll.add("nearly", at: 6, print: 1, off: 0.2, faces: 1, aesthetic: 0.70, quality: 0.40)
            roll.smile("crisp", FaceExpression(faces: 1, smiling: 1))
            roll.smile("spoiled", FaceExpression(faces: 1, smiling: 1, laughing: 1))
            roll.smile("nearly", FaceExpression(faces: 1))
            #expect(take("crisp", of: roll) == nil)
            #expect(take("spoiled", of: roll) == (quality < 0.3 ? "crisp" : nil))
            // What is only a little plainer is worth it.
            roll.smile("nearly", FaceExpression(faces: 1, smiling: 1, laughing: 1))
            #expect(take("crisp", of: roll) == "nearly")
        }
    }

    @Test("Beside a dull take without a smile the happier one is still found")
    func fromADullOneToALaugh() {
        var roll = Roll()
        roll.add("dull", at: 0, print: 1, faces: 1, aesthetic: 0.46, quality: 0.50)
        roll.add("laughs", at: 3, print: 1, off: 0.2, faces: 1, aesthetic: 0.72, quality: 0.48)
        roll.smile("dull", FaceExpression(faces: 1))
        roll.smile("laughs", FaceExpression(faces: 1, smiling: 1, laughing: 1))
        #expect(take("dull", of: roll) == "laughs")
    }

    /// They gave it with this take on the page, whatever a newer version thinks of it.
    @Test("A post with a heart keeps its takes, sharp or not, laughing or not", arguments: [false, true])
    func aPostWithAHeartKeepsItsTakes(isLoved: Bool) throws {
        var roll = Roll()
        roll.add("soft", at: 0, print: 1, aesthetic: 0.71,
                 plate: Scene(7).plate().outOfFocus(), label: "bird")
        roll.add("sharp", at: 15, print: 1, off: 0.38, aesthetic: 0.79,
                 plate: Scene(7).plate(), label: "bird")
        roll.add("still", at: 9_000, print: 2, faces: 1, quality: 0.5)
        roll.add("laughs", at: 9_003, print: 2, off: 0.2, faces: 1, quality: 0.5)
        roll.smile("still", FaceExpression(faces: 1))
        roll.smile("laughs", FaceExpression(faces: 1, smiling: 1, laughing: 1))
        let tellings = [("bird", ["soft"]), ("friend", ["still"])]
        var state = FeedState()
        if isLoved {
            for post in try roll.rank(tellings.map { (id: $0.0, frames: $0.1) }).posts {
                state.readerChoices.love(post, at: .distantPast)
            }
        }
        let feed = try roll.rank(
            tellings.map { (id: $0.0, frames: $0.1) }, feedState: state,
            takes: Set(roll.assets.map(\.stableID))
        )
        #expect(Set(feed.posts.flatMap(\.orderedAssetIDs))
            == (isLoved ? ["soft", "still"] : ["sharp", "laughs"]))
    }

    /// A bird on the water: the first press missed the focus, and the next did not.
    @Test("Of a view with nobody in it the sharp take is shown")
    func theSharpBird() throws {
        func shown(
            looks: Double = 0.79, loved: Bool = false, plate: GreyPlate? = Scene(7).plate(),
            faces: Int = 0, after seconds: Double = 15
        ) throws -> [String] {
            var roll = Roll()
            roll.add("soft", at: 0, print: 1, aesthetic: 0.71, star: loved,
                     plate: Scene(7).plate().outOfFocus(), label: "bird")
            roll.add("sharp", at: seconds, print: 1, off: 0.38, faces: faces, aesthetic: looks,
                     plate: plate, label: "bird")
            return try roll.rank([("day", ["soft"])], takes: ["soft", "sharp"])
                .posts.flatMap(\.orderedAssetIDs)
        }
        #expect(try shown() == ["sharp"])
        // It has to be the better picture for whoever looks at the whole of it as well.
        #expect(try shown(looks: 0.71) == ["soft"])
        #expect(try shown(loved: true) == ["soft"])
        #expect(try shown(plate: nil) == ["soft"])
        #expect(try shown(plate: Scene(7).plate().outOfFocus()) == ["soft"])
        // Another view has more detail too, and somebody has come into the third.
        #expect(try shown(plate: Scene(8).plate()) == ["soft"])
        #expect(try shown(faces: 2) == ["soft"])
        #expect(try shown(after: 90) == ["soft"])
    }

    /// The cloud went by between two presses, and the feed had the first of them.
    @Test("Of a dim picture the brighter take is shown, also one that had lost before")
    func theBrighterBird() throws {
        func shown(
            light: Double = 0, looks: Double = 0.78, loved: Bool = false, lost: Bool = false,
            closer: Double = 0, sharp: Bool = true, faces: Int = 0, first: Double = -50,
            after seconds: Double = 12
        ) throws -> [String] {
            var roll = Roll()
            roll.add("dim", at: 0, print: 1, aesthetic: 0.78, star: loved,
                     plate: Scene(7).plate(gain: 0.6, lift: first), label: "bird")
            let plate = Scene(7).plate(x: closer, y: closer, side: 1 - closer, gain: 0.6, lift: light)
            roll.add("bright", at: seconds, print: 1, off: 0.2, faces: faces, aesthetic: looks,
                     plate: sharp ? plate : plate.outOfFocus(), label: "bird")
            if lost { roll.lost = ["bright"] }
            return try roll.rank([("day", ["dim"])], takes: ["dim", "bright"])
                .posts.flatMap(\.orderedAssetIDs)
        }
        #expect(try shown() == ["bright"])
        #expect(try shown(lost: true) == ["bright"])
        // Of the same view it may look a hair plainer, and from elsewhere it may not.
        #expect(try shown(looks: 0.77) == ["bright"])
        #expect(try shown(looks: 0.74) == ["dim"])
        #expect(try shown(closer: 0.25) == ["bright"])
        #expect(try shown(looks: 0.77, closer: 0.25) == ["dim"])
        // Hardly brighter, out of focus, somebody else in it, or later in the day.
        #expect(try shown(light: -48) == ["dim"])
        #expect(try shown(sharp: false) == ["dim"])
        #expect(try shown(faces: 2) == ["dim"])
        #expect(try shown(after: 90) == ["dim"])
        // What was bright enough stays, and so does what somebody gave a heart.
        #expect(try shown(light: 80, first: 40) == ["dim"])
        #expect(try shown(loved: true) == ["dim"])
    }

    /// The bright one is the next picture once more, and only the pixels say so.
    @Test("A brighter take that is the next picture as well stays out, also one that had lost",
          arguments: [false, true])
    func theBrighterOneIsTheNext(lost: Bool) throws {
        func shown(nextTo place: Double, after seconds: Double = 100) throws -> [String] {
            var roll = Roll()
            let scene = Scene(7)
            roll.add("dim", at: 0, print: 1, aesthetic: 0.78,
                     plate: scene.plate(gain: 0.6, lift: -50))
            roll.add("bright", at: 50, print: 1, off: 0.4, aesthetic: 0.79,
                     plate: scene.plate(x: 0.25, y: 0.25, side: 0.75, gain: 0.6))
            roll.add("next", at: seconds, print: 1, off: seconds > 100 ? 0.45 : 1.0, aesthetic: 0.79,
                     plate: (place > 0 ? scene : Scene(8))
                         .plate(x: place, y: place, side: 1 - place, gain: 0.6))
            roll.add("other", at: 9_000, print: 2, plate: Scene(3).plate())
            if lost { roll.lost = ["bright"] }
            return try roll.rank(
                [("day", ["dim", "next", "other"])], takes: Set(roll.assets.map(\.stableID))
            ).posts.flatMap(\.orderedAssetIDs)
        }
        #expect(try shown(nextTo: 0.27) == ["dim", "other"])
        #expect(try shown(nextTo: 0) == ["bright", "next", "other"])
        // Half an hour on nothing has moved, and the later one is the repeat.
        #expect(try shown(nextTo: 0.27, after: 2_400) == ["bright", "other"])
    }

    /// A camera wrote both, so the same view two days on is another picture. That has to be
    /// known of a take that had lost as well.
    @Test("A brighter take is no copy of the same view two days on, also one that had lost",
          arguments: [false, true])
    func theBrighterOneAndAnotherDay(lost: Bool) throws {
        var roll = Roll()
        let scene = Scene(7)
        roll.add("dim", at: 0, print: 1, aesthetic: 0.78, camera: true,
                 plate: scene.plate(gain: 0.6, lift: -50))
        roll.add("bright", at: 12, print: 1, off: 0.2, aesthetic: 0.79, camera: true,
                 plate: scene.plate(gain: 0.6))
        roll.add("later", at: 172_800, print: 1, off: 0.5, aesthetic: 0.79, camera: true,
                 plate: scene.plate(gain: 0.6, lift: 5))
        roll.add("other", at: 9_000_000, print: 2, camera: true, plate: Scene(3).plate())
        if lost { roll.lost = ["bright"] }
        let feed = try roll.rank(
            [("one", ["dim"]), ("two", ["later"]), ("three", ["other"])],
            takes: Set(roll.assets.map(\.stableID))
        )
        #expect(Set(feed.posts.flatMap(\.orderedAssetIDs)) == ["bright", "later", "other"])
    }

    /// Only the pixels say that a picture left over is the view of the bright one again.
    @Test("Nobody brings the view of a brighter take in again, also of one that had lost",
          arguments: [false, true])
    func theBrighterOneIsKnownToTheEnd(lost: Bool) throws {
        func shown(leaving left: Scene) throws -> [String] {
            var roll = Roll()
            let evening = 40_000_000.0, scene = Scene(7)
            for (id, seconds, print, off, looks, plate) in [
                ("dim", 0.0, 500, 0.0, 0.78, scene.plate(gain: 0.6, lift: -50)),
                ("bright", 12, 500, 0.2, 0.79, scene.plate(gain: 0.6)),
                ("left", 100, 501, 0, 0.79, left.plate(gain: 0.6, lift: 4)),
                ("other", 2_400, 502, 0, 0.79, Scene(3).plate()),
            ] {
                roll.add(id, at: evening + seconds, print: print, off: off, faces: 1,
                         aesthetic: looks, camera: true, plate: plate, shape: (3_024, 4_032))
            }
            if lost { roll.lost = ["bright"] }
            var tellings = [("evening", ["dim", "other"])]
            for post in 0..<12 {
                let ids = (0..<2).map { "full\(post)-\($0)" }
                for (at, id) in ids.enumerated() {
                    roll.add(id, at: 90_000 * Double(post) + 4_000 * Double(at),
                             print: 11 + 2 * post + at, faces: 1, camera: true,
                             shape: (3_024, 4_032))
                }
                tellings.append((ids[0], ids))
            }
            let all = roll.assets.map(\.stableID)
            return try roll.rank(
                tellings, takes: ["dim", "bright", "left", "other"],
                worth: Dictionary(uniqueKeysWithValues: all.map { ($0, 0.7) }),
                lastPass: Dictionary(uniqueKeysWithValues: all.filter { $0 != "bright" }.map {
                    ($0, $0.hasPrefix("full") ? String($0.dropLast(2)) : "evening")
                })
            ).posts.map(\.orderedAssetIDs).filter { !$0[0].hasPrefix("full") }.flatMap { $0 }
        }
        #expect(try shown(leaving: Scene(8)).sorted() == ["bright", "left", "other"])
        #expect(try shown(leaving: Scene(7)).sorted() == ["bright", "other"])
    }

    /// The reader of heads calls somebody turned away in one and not in the other, although
    /// nobody moved.
    @Test("No brighter take costs a smile, open eyes or a face")
    func theBrighterFaces() throws {
        func shown(
            _ bright: FaceExpression?, quality: Double = 0.5, closer: Double = 0
        ) throws -> [String] {
            var roll = Roll()
            roll.add("dim", at: 0, print: 1, faces: 2, aesthetic: 0.78,
                     plate: Scene(7).plate(gain: 0.6, lift: -50), quality: 0.5)
            roll.add("bright", at: 3, print: 1, off: 0.2, faces: 2, aesthetic: 0.78,
                     plate: Scene(7).plate(x: closer, y: closer, side: 1 - closer, gain: 0.6),
                     quality: quality)
            roll.smile("dim", FaceExpression(faces: 2, smiling: 2, away: 1))
            if let bright { roll.smile("bright", bright) }
            return try roll.rank([("day", ["dim"])], takes: ["dim", "bright"])
                .posts.flatMap(\.orderedAssetIDs)
        }
        #expect(try shown(FaceExpression(faces: 2, smiling: 2, away: 1)) == ["bright"])
        #expect(try shown(FaceExpression(faces: 2, smiling: 2, away: 2)) == ["bright"])
        #expect(try shown(FaceExpression(faces: 2, smiling: 2, away: 2), closer: 0.25) == ["dim"])
        #expect(try shown(FaceExpression(faces: 2, smiling: 2, away: 1), closer: 0.25) == ["bright"])
        #expect(try shown(FaceExpression(faces: 2, smiling: 1, away: 1)) == ["dim"])
        #expect(try shown(FaceExpression(faces: 2, smiling: 2, shut: 1, away: 1)) == ["dim"])
        #expect(try shown(FaceExpression(faces: 2, smiling: 2, away: 1), quality: 0.4) == ["dim"])
        #expect(try shown(nil) == ["dim"])
    }

    @Test("A smile does not count while somebody else turns away for it, a laugh does")
    func theOtherTurnsAway() {
        var roll = Roll()
        roll.add("shown", at: 0, print: 1, faces: 2, quality: 0.50)
        roll.add("then", at: 2, print: 1, off: 0.2, faces: 2, quality: 0.50)
        roll.smile("shown", FaceExpression(faces: 2, smiling: 1))
        roll.smile("then", FaceExpression(faces: 2, smiling: 2, away: 1))
        #expect(take("shown", of: roll) == nil)
        roll.smile("then", FaceExpression(faces: 2, smiling: 2, laughing: 1, away: 1))
        #expect(take("shown", of: roll) == "then")
    }

    @Test("The better take is asked again, until there is none better")
    func theBestAndNotTheFirst() {
        var roll = Roll()
        // Nobody could say who smiles in the first: its faces decide, and the second is
        // sharpest. From there on it is known who laughs.
        roll.add("shown", at: 0, print: 1, faces: 1, quality: 0.40)
        roll.add("sharp", at: 2, print: 1, off: 0.2, faces: 1, quality: 0.60)
        roll.add("laughs", at: 4, print: 1, off: 0.2, faces: 1, quality: 0.45)
        roll.smile("sharp", FaceExpression(faces: 1))
        roll.smile("laughs", FaceExpression(faces: 1, smiling: 1, laughing: 1))
        #expect(take("shown", of: roll) == "laughs")
        // Two steps may not cost more than one of them would be allowed to.
        #expect(take(
            "shown", of: roll, worth: ["shown": 0.80, "sharp": 0.74, "laughs": 0.66]
        ) == "sharp")
    }

    @Test("A take that lost at the duplicate wall, where nobody scored it, is scored now")
    func theOneThatLostBefore() throws {
        var roll = Roll()
        roll.add("shown", at: 0, print: 1, faces: 1, quality: 0.50)
        roll.add("laughs", at: 4, print: 1, off: 0.2, faces: 1, quality: 0.50)
        roll.smile("shown", FaceExpression(faces: 1))
        roll.smile("laughs", FaceExpression(faces: 1, smiling: 1, laughing: 1))
        for (its, frames) in [(0.85, ["laughs"]), (0.60, ["shown"])] {
            #expect(try roll.rank(
                [("day", ["shown"])], takes: ["shown", "laughs"],
                worth: ["shown": 0.85], head: roll.head(saying: its)
            ).posts.map(\.orderedAssetIDs) == [frames])
        }
    }

    @Test("A take that is the next picture as well would take that one down, and stays out")
    func betweenTwoPictures() throws {
        var roll = Roll()
        roll.add("sitting", at: 0, print: 1, faces: 1, quality: 0.40)
        roll.add("getting up", at: 70, print: 1, off: 0.4, faces: 1, quality: 0.65)
        roll.add("standing", at: 140, print: 1, off: 0.733, faces: 1, quality: 0.63)
        roll.add("lunch", at: 3_000, print: 2, faces: 1, quality: 0.60)
        let day = [("day", ["sitting", "standing", "lunch"])]
        #expect(roll.repeats(in: try roll.rank(day).posts).isEmpty)
        let all = Set(roll.assets.map(\.stableID))
        let first = try roll.rank(day, takes: all)
        #expect(first.posts.map(\.orderedAssetIDs) == [["sitting", "standing", "lunch"]])
        roll.add("sitting well", at: 10, print: 1, off: -0.3, faces: 1, quality: 0.60)
        let then = try roll.rank(day, takes: all.union(["sitting well"]))
        #expect(then.posts.map(\.orderedAssetIDs) == [["sitting well", "standing", "lunch"]])
    }

    /// A day of one picture, and other takes of it. `shown` cannot fill the phone.
    private func alone(_ takes: [String], people: Int = 1) -> Roll {
        var roll = Roll()
        for (index, id) in (["shown"] + takes).enumerated() {
            roll.add(
                id, at: Double(index) * 3, print: 1, off: index == 0 ? 0 : 0.2,
                faces: people, shape: (3_000, 4_000), quality: people > 0 ? 0.5 : nil
            )
            if people > 0 { roll.smile(id, FaceExpression(faces: people, smiling: people)) }
        }
        roll.measure("shown", wide: true)
        return roll
    }

    private func shown(_ roll: Roll, _ frames: [String] = ["shown"]) throws -> RankingResult {
        try roll.rank([("day", frames)], takes: Set(roll.assets.map(\.stableID)))
    }

    @Test("A page to itself goes to the take that fills the phone", arguments: [0, 1])
    func theFullPage(people: Int) throws {
        var roll = alone(["fills", "wide as well"], people: people)
        roll.measure("fills")
        roll.measure("wide as well", wide: true)
        let result = try shown(roll)
        #expect(result.posts.map(\.orderedAssetIDs) == [["fills"]])
        #expect(result.fullerTakes == nil)
    }

    @Test("No page is worth a laugh, a smile or open eyes")
    func worthMoreThanAPage() throws {
        for (mine, its) in [
            (FaceExpression(faces: 1, smiling: 1, laughing: 1, away: 1),
             FaceExpression(faces: 1, smiling: 1)),
            (FaceExpression(faces: 1, smiling: 1), FaceExpression(faces: 1)),
            (FaceExpression(faces: 1), FaceExpression(faces: 1, shut: 1)),
            (FaceExpression(faces: 1), FaceExpression(faces: 1, away: 1)),
            (FaceExpression(faces: 0), FaceExpression(faces: 1, smiling: 1)),
        ] {
            var roll = alone(["fills"])
            roll.measure("fills")
            roll.smile("shown", mine)
            roll.smile("fills", its)
            #expect(try shown(roll).posts.map(\.orderedAssetIDs) == [["shown"]])
        }
    }

    @Test("Nor is a plainer picture, and one that shares its page has nothing to win")
    func thePageDoesNotDecideAlone() throws {
        var roll = Roll()
        for (id, looks) in [("shown", 0.80), ("fills", 0.70)] {
            roll.add(
                id, at: id == "shown" ? 0 : 3, print: 1, off: id == "shown" ? 0 : 0.2,
                aesthetic: looks, shape: (3_000, 4_000)
            )
            roll.measure(id, wide: id == "shown")
        }
        #expect(try shown(roll).posts.map(\.orderedAssetIDs) == [["shown"]])
        #expect(try shown(roll).fullerTakes == nil)

        var pair = alone(["fills"])
        pair.measure("fills")
        pair.add("below", at: 400, print: 2, shape: (4_000, 3_000))
        pair.add("above", at: 800, print: 3, shape: (4_000, 3_000))
        pair.measure("below", wide: true)
        pair.measure("above", wide: true)
        let together = try shown(pair, ["above", "below"])
        #expect(together.posts.map(\.orderedAssetIDs) == [["above", "below"]])
    }

    @Test("Nor does it bring a blurred take back, and of two sharp ones it takes its own",
          arguments: [0, 1])
    func noPageIsWorthABlur(people: Int) throws {
        var roll = Roll()
        let plate = Scene(7).plate()
        for (id, seconds, off, looks) in [
            ("soft", 0.0, 0.0, 0.71), ("soft again", 3, 0.1, 0.73), ("sharp", 15, 0.3, 0.74),
        ] {
            roll.add(id, at: seconds, print: 1, off: off, faces: people, aesthetic: looks,
                     plate: id == "sharp" ? plate : plate.outOfFocus(),
                     shape: (3_000, 4_000), quality: people > 0 ? 0.5 : nil)
            if people > 0 { roll.smile(id, FaceExpression(faces: people, smiling: people)) }
        }
        roll.measure("sharp", wide: true)
        // Whether they were measured or not: the blurred ones are not asked about either.
        #expect(try shown(roll, ["soft"]).posts.map(\.orderedAssetIDs) == [["sharp"]])
        #expect(try shown(roll, ["soft"]).fullerTakes == nil)
        roll.measure("soft")
        roll.measure("soft again")
        #expect(try shown(roll, ["soft"]).posts.map(\.orderedAssetIDs) == [["sharp"]])

        roll.add("sharp, fills", at: 18, print: 1, off: 0.3, faces: people, aesthetic: 0.735,
                 plate: plate, shape: (3_000, 4_000), quality: people > 0 ? 0.5 : nil)
        if people > 0 {
            roll.smile("sharp, fills", FaceExpression(faces: people, smiling: people))
        }
        roll.measure("sharp, fills")
        #expect(try shown(roll, ["soft"]).posts.map(\.orderedAssetIDs) == [["sharp, fills"]])
    }

    @Test("Nor does a sharp take give its place to a blurred one that is only brighter",
          arguments: [0, 1])
    func noPageIsWorthABrightBlur(people: Int) throws {
        var roll = Roll()
        let dark = Scene(7).plate(gain: 0.6, lift: -20)
        for (id, seconds, off, looks, plate) in [
            ("soft", 0.0, 0.0, 0.71, dark.outOfFocus()),
            ("bright blur", 3, 0.1, 0.73, Scene(7).plate(gain: 0.6, lift: 10).outOfFocus()),
            ("sharp", 15, 0.3, 0.74, dark),
        ] {
            roll.add(id, at: seconds, print: 1, off: off, faces: people, aesthetic: looks,
                     plate: plate, shape: (3_000, 4_000), quality: people > 0 ? 0.5 : nil)
            if people > 0 { roll.smile(id, FaceExpression(faces: people, smiling: people)) }
        }
        roll.measure("sharp", wide: true)
        #expect(try shown(roll, ["soft"]).posts.map(\.orderedAssetIDs) == [["sharp"]])
        #expect(try shown(roll, ["soft"]).fullerTakes == nil)
        roll.measure("bright blur")
        #expect(try shown(roll, ["soft"]).posts.map(\.orderedAssetIDs) == [["sharp"]])
    }

    @Test("What a crop may not lose is measured of the takes that may fill the phone")
    func whatIsMeasured() throws {
        var roll = alone(["maybe", "on its side", "never", "by far", "too many"])
        roll.add(
            "lying", at: 20, print: 1, off: 0.2, faces: 1, shape: (4_000, 3_000), quality: 0.5
        )
        roll.smile("lying", FaceExpression(faces: 1, smiling: 1))
        roll.measure("never", wide: true)
        let first = try shown(roll)
        #expect(first.posts.map(\.orderedAssetIDs) == [["shown"]])
        let asked = try #require(first.fullerTakes?["shown"])
        #expect(asked.count == 3)
        #expect(!asked.contains("never") && !asked.contains("lying"))
        func isWorthIt() -> Bool {
            FeedRanker.somethingFillsThePhone(
                in: ["shown": asked],
                assetsByID: Dictionary(
                    uniqueKeysWithValues: roll.assets.map { ($0.stableID, $0) }
                ),
                signals: roll.signals, on: .reference
            )
        }
        #expect(!isWorthIt())
        roll.measure(asked[1])
        #expect(isWorthIt())
        #expect(try shown(roll).posts.map(\.orderedAssetIDs) == [[asked[1]]])
        roll.smile(asked[1], FaceExpression(faces: 1))
        #expect(!isWorthIt())
    }

    @Test("Eyes shut lose to open ones, and a laugh with shut eyes to nothing")
    func shutEyes() {
        var roll = Roll()
        roll.add("blinks", at: 0, print: 1, faces: 1, quality: 0.50)
        roll.add("looks", at: 2, print: 1, off: 0.2, faces: 1, quality: 0.48)
        roll.smile("blinks", FaceExpression(faces: 1, shut: 1))
        roll.smile("looks", FaceExpression(faces: 1))
        #expect(take("blinks", of: roll) == "looks")
        roll.smile("blinks", FaceExpression(faces: 1, smiling: 1, laughing: 1))
        #expect(take("blinks", of: roll) == nil)
    }

    @Test("Somebody turned away gives way to a take that is no worse a picture")
    func turnedAway() {
        var roll = Roll()
        roll.add("away", at: 0, print: 1, faces: 2, aesthetic: 0.80, quality: 0.50)
        roll.add("here", at: 2, print: 1, off: 0.2, faces: 2, aesthetic: 0.83, quality: 0.52)
        roll.smile("away", FaceExpression(faces: 2, smiling: 1, away: 1))
        roll.smile("here", FaceExpression(faces: 2, smiling: 1))
        #expect(take("away", of: roll) == "here")
        #expect(take("away", of: roll, worth: ["away": 0.70, "here": 0.65]) == "here")
        #expect(take("away", of: roll, worth: ["away": 0.7, "here": 0.5]) == nil)
        #expect(take("here", of: roll) == nil)
    }

    @Test("The feed says of which takes it does not know who smiles")
    func whoIsAsked() throws {
        var roll = Roll()
        roll.add("lunch", at: 0, print: 1, faces: 2, quality: 0.50)
        roll.add("lunch, laughing", at: 5, print: 1, off: 0.2, faces: 2, quality: 0.48)
        roll.add("lunch, alone", at: 9, print: 1, off: 0.2, faces: 1, quality: 0.48)
        roll.add("boat", at: 3_000, print: 2, faces: 1, quality: 0.50)
        let tellings = [("day", ["lunch", "boat"])]
        let takes: Set = ["lunch", "lunch, laughing", "lunch, alone", "boat"]
        let first = try roll.rank(tellings, takes: takes)
        #expect(first.posts.map(\.orderedAssetIDs) == [["lunch", "boat"]])
        #expect(first.unaskedTakes == ["lunch": ["lunch", "lunch, laughing"]])
        roll.smile("lunch", FaceExpression(faces: 2))
        roll.smile("lunch, laughing", FaceExpression(faces: 2, smiling: 2, laughing: 1))
        let then = try roll.rank(tellings, takes: takes)
        #expect(then.posts.map(\.orderedAssetIDs) == [["lunch, laughing", "boat"]])
        #expect(then.unaskedTakes == nil)
    }

    @Test("Who a picture is of, and what they do")
    func counted() {
        func face(
            _ side: Double, smiles: Bool? = false, shut: Bool = false, open: Double = 0.1,
            turned: Double = 0
        ) -> FaceExpression.Face {
            FaceExpression.Face(
                box: NormalizedRect(x: 0.1, y: 0.1, width: side, height: side),
                smiles: smiles, isShut: shut, mouthOpen: open, turned: turned
            )
        }
        #expect(FaceExpression.of([]) == FaceExpression(faces: 0))
        #expect(FaceExpression.of([face(0.03, smiles: true)]).faces == 0)
        // Whoever stands far behind them does not count.
        #expect(FaceExpression.of([
            face(0.2, smiles: true, open: 0.9), face(0.18, smiles: true, shut: true),
            face(0.17, shut: true), face(0.16, open: 0.9, turned: -0.7),
            face(0.05, smiles: true),
        ]) == FaceExpression(faces: 4, smiling: 2, laughing: 1, shut: 1, away: 1))
        // Nothing is said of a picture in which one of them could not be judged.
        #expect(FaceExpression.of([face(0.2, smiles: true), face(0.2, smiles: nil)]).faces == 0)
    }

    @Test("Other people, another place or another evening are another picture")
    func notTheSameShot() {
        var roll = Roll()
        roll.add("two", at: 0, print: 1, faces: 2, quality: 0.30)
        roll.add("one of them", at: 5, print: 1, off: 0.2, faces: 1, quality: 0.90)
        roll.add("four", at: 9, print: 1, off: 0.2, faces: 4, quality: 0.90)
        roll.add("round the corner", at: 14, print: 2, faces: 2, quality: 0.90)
        roll.add("the evening after", at: 86_400, print: 1, off: 0.2, faces: 2, quality: 0.90)
        #expect(take("two", of: roll) == nil)
    }

    @Test("What somebody gave a heart stays, and so does a picture of the dog")
    func leftAlone() {
        var roll = Roll()
        roll.add("loved", at: 0, print: 1, faces: 1, star: true, quality: 0.30)
        roll.add("sharper", at: 3, print: 1, off: 0.2, faces: 1, quality: 0.80)
        roll.add("dog", at: 900, print: 2, faces: 1, label: "dog", quality: 0.10)
        roll.add("dog again", at: 903, print: 2, off: 0.2, faces: 1, label: "dog", quality: 0.50)
        #expect(take("loved", of: roll) == nil)
        #expect(take("dog", of: roll) == nil)
    }

    @Test("Neither a clip nor a small copy takes a photograph's place")
    func clipsAndCopies() {
        var roll = Roll()
        roll.add("photo", at: 0, print: 1, faces: 1, quality: 0.30)
        roll.add("clip", at: 2, print: 1, off: 0.2, faces: 1, video: true, quality: 0.80)
        roll.add("small", at: 3, print: 1, off: 0.2, faces: 1, size: 1_200, quality: 0.80)
        #expect(take("photo", of: roll) == nil)
    }

    @Test("Without the measure nothing changes")
    func notMeasured() {
        var roll = Roll()
        roll.add("shown", at: 0, print: 1, faces: 1)
        roll.add("other", at: 3, print: 1, off: 0.2, faces: 1, quality: 0.80)
        #expect(take("shown", of: roll) == nil)
    }

    @Test("The finished feed shows it, once, also when it had lost before")
    func theFeedShowsIt() throws {
        var roll = Roll()
        roll.add("lunch", at: 0, print: 1, faces: 2, quality: 0.40)
        roll.add("lunch, smiling", at: 5, print: 1, off: 0.2, faces: 2, quality: 0.62)
        roll.add("boat", at: 3_000, print: 2, faces: 1, quality: 0.50)
        roll.add("boat, too", at: 3_004, print: 2, off: 0.2, faces: 1, quality: 0.70)
        let tellings = [("day", ["lunch", "boat"])]
        let before = try roll.rank(tellings)
        #expect(before.posts.map(\.orderedAssetIDs) == [["lunch", "boat"]])
        let after = try roll.rank(tellings, takes: ["lunch, smiling", "lunch", "boat"])
        #expect(after.posts.map(\.orderedAssetIDs) == [["lunch, smiling", "boat"]])
        #expect(after.posts.first?.cropRects["lunch, smiling"] != nil)
        #expect(after.posts.first?.cropRects["lunch"] == nil)
    }

    @Test("What the reader already has in front of them does not change")
    func notUnderTheReadersEyes() throws {
        var roll = Roll()
        roll.add("lunch", at: 0, print: 1, faces: 2, quality: 0.40)
        roll.add("lunch, smiling", at: 5, print: 1, off: 0.2, faces: 2, quality: 0.62)
        roll.add("boat", at: 90_000, print: 2, faces: 1, quality: 0.50)
        let first = try roll.rank([("day", ["lunch"])])
        var state = FeedState()
        state.queue = first.posts
        let later = try roll.rank(
            [("next", ["boat"])], feedState: state,
            takes: ["lunch", "lunch, smiling", "boat"]
        )
        #expect(!later.posts.flatMap(\.orderedAssetIDs).contains("lunch, smiling"))
    }

    @Test("The faces a picture is of count, the larger the more")
    func oneNumber() throws {
        func face(_ side: Double) -> NormalizedRect {
            NormalizedRect(x: 0.1, y: 0.1, width: side, height: side)
        }
        #expect(FaceQuality.of([]) == nil)
        #expect(FaceQuality.of([(face(0.03), 0.9)]) == nil)
        #expect(FaceQuality.of([(face(0.2), 0.6), (face(0.05), 0.1)]) == 0.6)
        let two = try #require(FaceQuality.of([(face(0.3), 0.6), (face(0.2), 0.1)]))
        #expect(abs(two - 0.4) < 1e-9)
        #expect(FaceQuality.of([(face(0.2), .nan), (face(0.2), 0.5)]) == 0.5)
    }
}
