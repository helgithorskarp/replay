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

    @Test("The first arrangement is for what comes next, never for the reader")
    func theFirstIsASketch() {
        #expect(!door.stands(
            posts: 100, looked: door.firstArrangement, waited: 60, nothingIsLeft: false
        ))
    }

    @Test("Eight posts out of eight are no choice, eight out of two dozen are")
    func thereHasToBeAChoice() {
        #expect(!door.stands(posts: plenty - 1, looked: 300, waited: 60, nothingIsLeft: false))
        #expect(door.stands(posts: plenty, looked: 300, waited: 60, nothingIsLeft: false))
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
            let next = door.nextArrangement(after: looked, posts: 0)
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
        #expect(door.nextArrangement(after: 380, posts: plenty - 1) == 380 + 380 / 12)
        #expect(door.nextArrangement(after: 240, posts: plenty * 5 / 6) == 240 * plenty / (plenty * 5 / 6))
        // Far from it, or only waiting for the patience of a quick phone.
        #expect(door.nextArrangement(after: 240, posts: 3) == 320)
        #expect(door.nextArrangement(after: 240, posts: plenty) == 320)
    }

    @Test("How much is still to come follows what has been learned")
    func enough() {
        let chapter = DeviceFeedDefaults.chapterFrames
        // Nothing is known yet, on a slow phone.
        #expect(door.enoughToOpen(
            posts: 0, arranged: 0, looked: 60, inThisRun: 60, waited: door.patience
        ) == chapter / 2)
        // Half as many posts as are wanted take twice the photographs.
        #expect(door.enoughToOpen(
            posts: plenty / 2, arranged: 200, looked: 210, inThisRun: 210, waited: 60
        ) == 400)
        // A quick phone looks at all of it.
        #expect(door.enoughToOpen(
            posts: plenty, arranged: 200, looked: 300, inThisRun: 300, waited: 5
        ) == chapter)
        #expect(door.enoughToOpen(
            posts: 1, arranged: 200, looked: 210, inThisRun: 210, waited: 60
        ) == chapter)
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
