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
            let next = door.nextArrangement(after: looked)
            #expect(next > looked)
            looked = next
            made += 1
        }
        #expect((5...8).contains(made))
        #expect(looked == DeviceFeedDefaults.chapterFrames)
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
}
