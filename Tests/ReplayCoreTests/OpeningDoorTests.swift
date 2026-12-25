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

    @Test("Eight posts out of eight are no choice, eight out of thirty-two are")
    func thereHasToBeAChoice() {
        #expect(!door.stands(posts: plenty - 1, looked: 300, waited: 30, nothingIsLeft: false))
        #expect(door.stands(posts: plenty, looked: 300, waited: 30, nothingIsLeft: false))
    }

    @Test("Who has waited longer is given less to choose from, never less than was promised")
    func thereIsALimit() {
        let promised = DeviceFeedDefaults.openingPosts
        #expect(door.wanted(after: 0) == promised * 4)
        #expect(door.wanted(after: 45) == promised * 3)
        #expect(door.wanted(after: 55) == promised * 2)
        #expect(door.wanted(after: 600) == promised * 2)

        #expect(door.stands(posts: promised * 3, looked: 300, waited: 45, nothingIsLeft: false))
        #expect(!door.stands(posts: promised * 3 - 1, looked: 300, waited: 54, nothingIsLeft: false))
        #expect(door.stands(posts: promised * 2, looked: 300, waited: 55, nothingIsLeft: false))
        #expect(!door.stands(posts: promised * 2 - 1, looked: 300, waited: 600, nothingIsLeft: false))

        var tireless = door
        tireless.lessChoiceAfter = Array(stride(from: 1, to: 100, by: 1))
        #expect(tireless.wanted(after: 600) == promised)
    }

    @Test("One that was too small may do later, and nobody has to ask in between")
    func theNextStep() {
        #expect(door.nextStep(after: 0) == door.patience)
        #expect(door.nextStep(after: door.patience) == 45)
        #expect(door.nextStep(after: 45) == 55)
        #expect(door.nextStep(after: 55) == nil)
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
        // One that is resumed has had its patience tried already.
        var resumed = OpeningClock(at: 7, waited: door.patience)
        #expect(resumed.waited(at: 8) == door.patience + 1)
    }

    @Test("A quick phone looks further before it opens, but not past the chapter")
    func quickPhones() {
        #expect(!door.stands(posts: plenty, looked: 300, waited: 5, nothingIsLeft: false))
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
        #expect(next(after: 240, posts: 14, waited: door.limit) == 240 * 16 / 14)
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
            posts: plenty, arranged: 200, looked: 300, pace: 60, waited: 5
        ) == chapter)
        #expect(door.enoughToOpen(
            posts: 1, arranged: 200, looked: 210, pace: 14, waited: 20
        ) == chapter)
    }

    @Test("A slow phone counts to what it will have when less is asked")
    func enoughOnASlowPhone() {
        // At 55 seconds it has looked at 275, and 16 posts take 200 of them.
        #expect(door.enoughToOpen(
            posts: 0, arranged: 0, looked: 50, pace: 5, waited: 10
        ) == 275)
        // It has 24 posts by 45 seconds, and opens as soon as it may.
        #expect(door.enoughToOpen(
            posts: 16, arranged: 160, looked: 200, pace: 5, waited: 35
        ) == 250)
        // Past the last step only the posts are missing.
        #expect(door.enoughToOpen(
            posts: 12, arranged: 180, looked: 200, pace: 4, waited: 60
        ) == 240)
        // As many as the first arrangement takes, however slow.
        #expect(door.enoughToOpen(
            posts: 0, arranged: 0, looked: 10, pace: 1, waited: 10
        ) == 200)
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
