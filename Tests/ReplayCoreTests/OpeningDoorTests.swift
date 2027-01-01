import Foundation
import Testing
@testable import ReplayCore

/// When a first feed may open.
@Suite("The opening door")
struct OpeningDoorTests {
    private let door = OpeningDoor.standard
    private var plenty: Int { DeviceFeedDefaults.openingPosts * door.choice }

    @Test("A library that is looked at to the end opens on whatever it has")
    func everythingWasLookedAt() {
        #expect(door.stands(posts: 1, looked: 5, waited: 0, nothingIsLeft: true))
        #expect(door.stands(posts: 0, looked: 0, waited: 0, nothingIsLeft: true))
    }

    @Test("The first arrangement is for what comes next, unless that takes too long")
    func theFirstIsASketch() {
        let first = door.firstArrangement
        let limit = door.limit
        #expect(!door.stands(posts: 100, looked: first, waited: limit - 1, nothingIsLeft: false))
        #expect(door.stands(posts: 100, looked: first, waited: limit, nothingIsLeft: false))
        // Fewer than that is no arrangement of anything.
        #expect(!door.stands(posts: 100, looked: first - 1, waited: 99, nothingIsLeft: false))
    }

    @Test("A phone too hot to go on opens as soon as it has what it promises")
    func tooHotToGoOn() {
        func opens(_ posts: Int, looked: Int) -> Bool {
            door.stands(
                posts: posts, looked: looked, waited: 1, nothingIsLeft: false,
                isStandingStill: true
            )
        }
        #expect(opens(DeviceFeedDefaults.openingPosts, looked: 60))
        #expect(!opens(DeviceFeedDefaults.openingPosts - 1, looked: 300))
    }

    @Test("Eight posts out of eight are no choice, eight out of forty are")
    func thereHasToBeAChoice() {
        #expect(!door.stands(posts: plenty - 1, looked: 300, waited: 30, nothingIsLeft: false))
        #expect(door.stands(posts: plenty, looked: 300, waited: 30, nothingIsLeft: false))
    }

    /// Posts put together from so many of one picture, which then took in so many `more`.
    private func feed(_ parts: [Int], more: [Int: Int] = [:]) -> [PostSpec] {
        parts.enumerated().map { at, count in
            let own = (0..<max(1, count)).map { "p\(at)-\($0)" }
            var post = HardDaysTests.post(own + (0..<more[at, default: 0]).map { "p\(at)+\($0)" })
            if count > 0 { post.madeOf = own.map { HardDaysTests.post($0) } }
            return post
        }
    }

    @Test("A slow phone opens on as many posts as ever, whatever they are made of")
    func aSlowPhoneTellsNoDayWhole() {
        #expect([nil, 56, 13].allSatisfy { OpeningDoor.forAPhone(looking: $0).tellsItsDays })
        let slow = OpeningDoor.forAPhone(looking: 12.9), days = feed([4, 4, 4, 0, 0, 0, 0, 0])
        #expect(!slow.tellsItsDays)
        // Reading takes a part of the pace, and what was begun is not begun again.
        #expect(slow.after(door).tellsItsDays && !door.after(slow).tellsItsDays && !slow.after(nil).tellsItsDays)
        #expect(door.opening(of: days) == 5 && slow.opening(of: days) == 8)
        #expect(door.choice(in: days) == 17 && slow.choice(in: days) == 8)
        func coming(_ opensInPieces: Bool) -> [String] {
            StreamingRevealPolicy.open(
                StreamingRevealState(), assembledQueueIDs: (0..<12).map { "\($0)" }, publishedDepth: 3,
                opensInPieces: opensInPieces
            ).comingPostIDs
        }
        #expect(coming(false) == ["3", "4", "5", "6", "7"])
        #expect(coming(true).isEmpty)
    }

    @Test("Posts that were told together keep nobody waiting for others in their place")
    func whatWasJoinedIsStillAChoice() {
        #expect(door.choice(in: feed(Array(repeating: 0, count: 12))) == 12)
        #expect(door.choice(in: feed([3, 1, 2] + Array(repeating: 0, count: 9))) == 15)
        // Eight are promised, and seven are not eight.
        #expect(door.choice(in: feed([3, 3, 3, 3, 0, 0, 0])) == 7)
    }

    @Test("A feed of longer posts opens when as much of it is read as of one with short ones")
    func longerPostsAreFewerToRead() {
        #expect(door.opening(of: feed(Array(repeating: 0, count: 12))) == 8)
        #expect(door.opening(of: feed([0, 0, 3, 0, 0, 0, 0, 0, 0])) == 6)
        #expect(door.opening(of: feed([4, 4, 4, 0, 0, 0, 0, 0])) == 5)
        #expect(door.opening(of: feed([2, 0])) == 8)
    }

    @Test("Nobody waits for the pictures that a day took in")
    func whatADayTookInIsReadToo() {
        let days = [1] + Array(repeating: 0, count: 9)
        #expect(door.opening(of: feed(days)) == 8)
        #expect(door.opening(of: feed(days, more: [0: 1])) == 7)
        #expect(door.opening(of: feed(days, more: [0: 2])) == 6)
        #expect(door.opening(of: feed(days, more: [0: 9])) == 5)
        // It counts as one to choose from all the same.
        #expect(door.choice(in: feed(days, more: [0: 9])) == 10)
    }

    @Test("Who has waited longer is given less to choose from, never less than was promised")
    func thereIsALimit() {
        let promised = DeviceFeedDefaults.openingPosts
        let first = door.lessChoiceAfter[0]
        #expect(door.wanted(after: 0) == plenty)
        #expect(door.wanted(after: first) == plenty - promised)
        #expect(door.wanted(after: door.limit) == plenty - 2 * promised)
        #expect(door.wanted(after: 600) == plenty - 2 * promised)

        func opens(on posts: Int, after waited: TimeInterval) -> Bool {
            door.stands(posts: posts, looked: 300, waited: waited, nothingIsLeft: false)
        }
        #expect(opens(on: plenty - promised, after: first))
        #expect(!opens(on: plenty - promised - 1, after: door.limit - 1))
        #expect(opens(on: plenty - 2 * promised, after: door.limit))
        #expect(!opens(on: plenty - 2 * promised - 1, after: 600))

        var tireless = door
        tireless.lessChoiceAfter = Array(stride(from: 1, to: 100, by: 1))
        #expect(tireless.wanted(after: 600) == promised)
    }

    @Test("One that was too small may do later, and nobody has to ask in between")
    func theNextStep() {
        #expect(door.nextStep(after: 0) == door.patience)
        #expect(door.nextStep(after: door.patience) == door.lessChoiceAfter[0])
        #expect(door.nextStep(after: door.lessChoiceAfter[0]) == door.limit)
        #expect(door.nextStep(after: door.limit) == door.atTheLatest)
        #expect(door.nextStep(after: door.atTheLatest) == nil)
    }

    @Test("A slow phone settles for less while a quick one still looks")
    func slowPhones() {
        let quick = OpeningDoor.forAPhone(looking: 11)
        let slow = OpeningDoor.forAPhone(looking: 5)
        for waited in stride(from: 0.0, to: 120, by: 5) {
            #expect(quick.wanted(after: waited) == door.wanted(after: waited))
            #expect(slow.wanted(after: waited) <= quick.wanted(after: waited))
        }
        // About what such a phone has made after fifty seconds.
        func opens(_ door: OpeningDoor) -> Bool {
            door.stands(posts: 24, looked: 260, waited: 50, nothingIsLeft: false)
        }
        #expect(opens(slow))
        #expect(!opens(quick))
        // Nobody knows yet how quick it is.
        #expect(OpeningDoor.forAPhone(looking: nil).lessChoiceAfter == door.lessChoiceAfter)
    }

    @Test("Time spent somewhere else is not time waited")
    func theClockStandsStillWhileTheAppDoes() {
        var clock = OpeningClock(at: 100)
        var now = 100.0
        for _ in 0..<200 {
            now += 0.05
            _ = clock.waited(at: now)
        }
        #expect(abs(clock.waited - 10) < 0.001)
        // Nobody asks while the last words are read, and that is waiting too.
        now += 6
        #expect(abs(clock.waited(at: now) - 16) < 0.001)
        // Two minutes in another app.
        #expect(clock.waited(at: now + 120) < 27)
        // Photos answers nobody for a minute, and the phone is not slow for that.
        var stands = OpeningClock(at: 0), at = 0.0
        for step in 0..<1_500 {
            at += 0.05
            _ = stands.waited(at: at, isStanding: (100..<1_300).contains(step))
        }
        #expect(abs(stands.waited - 15) < 0.001)
        // One that is resumed has had its patience tried already.
        var resumed = OpeningClock(at: 7, waited: door.patience)
        #expect(resumed.waited(at: 8) == door.patience + 1)
    }

    @Test("A quick phone looks further before it opens, but not past the chapter")
    func quickPhones() {
        #expect(!door.stands(posts: plenty, looked: 300, waited: door.patience - 1, nothingIsLeft: false))
        #expect(door.stands(
            posts: plenty, looked: DeviceFeedDefaults.chapterFrames, waited: 5,
            nothingIsLeft: false
        ))
    }

    @Test("A thin library does not wait for a choice it will never have")
    func thinLibraries() {
        let far = DeviceFeedDefaults.chapterFrames
        let promised = DeviceFeedDefaults.openingPosts
        #expect(door.stands(posts: promised, looked: far, waited: 60, nothingIsLeft: false))
        #expect(!door.stands(posts: promised - 1, looked: far, waited: 60, nothingIsLeft: false))
    }

    @Test("A library that makes fewer than eight posts opens on them, and not at its last photograph")
    func fewPosts() {
        let far = DeviceFeedDefaults.chapterFrames
        func opens(on posts: Int, of looked: Int, after waited: TimeInterval) -> Bool {
            door.stands(posts: posts, looked: looked, waited: waited, nothingIsLeft: false)
        }
        #expect(opens(on: 5, of: far, after: 90))
        #expect(opens(on: 1, of: far * 2, after: 400))
        // Its best days are looked at first, and there may be more on the next one.
        #expect(!opens(on: 5, of: far - 1, after: 400))
        #expect(!opens(on: 5, of: far, after: 89))
        #expect(!opens(on: 0, of: far * 2, after: 400))
        // Where most of them are in iCloud and there is no Wi-Fi, few are looked at, and the best
        // days had their turn all the same.
        func opens(on posts: Int, tried: Int, after waited: TimeInterval) -> Bool {
            door.stands(posts: posts, looked: 300, tried: tried, waited: waited, nothingIsLeft: false)
        }
        #expect(opens(on: 6, tried: far, after: 90))
        #expect(!opens(on: 6, tried: far - 1, after: 400))
        #expect(!opens(on: 6, tried: far, after: 89))
        #expect(!opens(on: 0, tried: far, after: 400))
    }

    /// Without Wi-Fi an app that is new on the phone finds a hundred small copies among the first
    /// eight hundred photographs. It tried the whole library before it told of them.
    @Test("Where nearly all lie in iCloud the few that are here make the first posts")
    func fewAreHere() {
        let far = DeviceFeedDefaults.chapterFrames, promised = DeviceFeedDefaults.openingPosts
        func opens(on posts: Int, tried: Int, after waited: TimeInterval = 20) -> Bool {
            door.stands(posts: posts, looked: 100, tried: tried, waited: waited, nothingIsLeft: false)
        }
        #expect(opens(on: promised, tried: far))
        #expect(!opens(on: promised, tried: far, after: 19))
        #expect(!opens(on: promised, tried: far - 1))
        #expect(!opens(on: promised - 1, tried: far))
        #expect(door.fewest(tried: far) == 0)
        #expect(door.fewest(tried: far - 1) == door.firstArrangement)
    }

    @Test("What is still to come is counted truly when a whole chapter made too few posts")
    func enoughOfAThinLibrary() {
        let far = DeviceFeedDefaults.chapterFrames
        // As much as this phone looks at until nobody waits for a choice any more.
        #expect(door.enoughToOpen(
            posts: 5, arranged: far, looked: far + 100, pace: 10, waited: 60
        ) == far + 400)
        // Without a single post there is no end but the last photograph.
        #expect(door.enoughToOpen(
            posts: 0, arranged: far, looked: far + 100, pace: 10, waited: 60
        ) > 100_000)
    }

    @Test("Arrangements are few, however slow the library is to fill a feed")
    func arrangementsAreSpaced() {
        var looked = 0
        var made = 0
        while looked < DeviceFeedDefaults.chapterFrames {
            let next = door.nextArrangement(after: looked, posts: 0, waited: 0)
            #expect(next > looked)
            looked = next
            made += 1
        }
        #expect((5...8).contains(made))
        #expect(looked == DeviceFeedDefaults.chapterFrames)
        // Where there are few, the same few are not arranged once more.
        for few in 1...24 { #expect(door.nextArrangement(after: few, posts: 0, waited: 0) == few + 8) }
        #expect(door.nextArrangement(after: 2, posts: 1, waited: 0) == 10)
    }

    @Test("The next arrangement comes when there should be enough posts")
    func nextArrangementAims() {
        // Nearly there: a little more, not a third.
        func next(after looked: Int, posts: Int, waited: Double = 20) -> Int {
            door.nextArrangement(after: looked, posts: posts, waited: waited)
        }
        #expect(next(after: 380, posts: plenty - 1) == 380 + 380 / 12)
        #expect(next(after: 240, posts: plenty * 5 / 6) == 240 * plenty / (plenty * 5 / 6))
        // Far from it, or only waiting for the patience of a quick phone.
        #expect(next(after: 240, posts: 3) == 320)
        #expect(next(after: 240, posts: plenty) == 320)
        // Fewer are enough later, and are there sooner.
        #expect(next(after: 240, posts: 20, waited: door.limit) == 240 * 24 / 20)
    }

    @Test("How much is still to come follows what has been learned")
    func enough() {
        let chapter = DeviceFeedDefaults.chapterFrames
        // Nothing is known yet, not even how quick this phone is.
        #expect(door.enoughToOpen(
            posts: 0, arranged: 0, looked: 3, pace: nil, waited: 0.5
        ) == chapter / 2)
        // Half as many posts as are wanted take twice the photographs, and this
        // phone has looked at them before anybody asks for less.
        #expect(door.enoughToOpen(
            posts: plenty / 2, arranged: 200, looked: 280, pace: 14, waited: 20
        ) == 400)
        // A quick phone looks at all of it.
        #expect(door.enoughToOpen(
            posts: plenty, arranged: 200, looked: 300, pace: 200, waited: 1
        ) == chapter)
        #expect(door.enoughToOpen(
            posts: 1, arranged: 200, looked: 210, pace: 14, waited: 20
        ) == chapter)
    }

    @Test("A slow phone counts to what it will have when less is asked")
    func enoughOnASlowPhone() {
        // Of what it has looked at by 60 seconds, 32 posts take a little more.
        #expect(door.enoughToOpen(
            posts: 0, arranged: 0, looked: 50, pace: 5, waited: 10
        ) == 320)
        // It has 32 posts by 60 seconds, and opens as soon as it may.
        #expect(door.enoughToOpen(
            posts: 16, arranged: 160, looked: 200, pace: 5, waited: 35
        ) == 325)
        // Past the last step only the posts are missing.
        #expect(door.enoughToOpen(
            posts: 12, arranged: 180, looked: 200, pace: 4, waited: door.limit
        ) == 360)
        // As many as the first arrangement takes, however slow.
        #expect(door.enoughToOpen(
            posts: 0, arranged: 0, looked: 10, pace: 1, waited: 10
        ) == 240)
    }

    @Test("A better take of what the feed opens with is waited for, once")
    func daysAreLookedAtToTheEnd() {
        var days = OpeningDays()
        // Nothing was left out of its days: it opens at once.
        let atOnce = days.mayOpen(missing: [])
        #expect(atOnce)
        #expect(!days.isWaiting)

        // Two were. The next arrangement is due when both have been looked at.
        let withTwoMissing = days.mayOpen(missing: ["a", "b"])
        #expect(!withTwoMissing)
        #expect(days.isWaiting)
        #expect(!days.areLookedAt(["a", "x"]))
        #expect(days.areLookedAt(["a", "b", "x"]))
        // The arrangement that lacked them still does.
        let askedAgain = days.mayOpen(missing: ["a", "b"])
        #expect(!askedAgain)

        // The next may open with other days. It is not held up for them.
        days.arrangeAgain()
        #expect(!days.isWaiting)
        let theNext = days.mayOpen(missing: ["c"])
        #expect(theNext)
    }

    @Test("Arrangements that nothing was awaited for do not use up the wait")
    func daysAreStillWaitedForLater() {
        var days = OpeningDays()
        days.arrangeAgain()
        let opens = days.mayOpen(missing: ["a"])
        #expect(!opens)
    }
}
