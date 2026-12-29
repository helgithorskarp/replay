import Foundation
import Testing
@testable import ReplayCore

/// In many families every picture comes by chat, and no camera's name comes with it. One
/// with somebody's face in it joins a post of its sitting on the word that is enough for a
/// picture a camera signed.
@Suite("A picture somebody sent joins its day")
struct SentPictureJoinsTests {
    private let day = [
        InventedDay.Shot(id: "kite", hour: 12, event: "roof", worth: 0.8, faces: 1),
        InventedDay.Shot(id: "string", hour: 12.7, event: "roof", worth: 0.75, faces: 1),
    ]
    private let sent = InventedDay.Shot(
        id: "sent", hour: 12.3, event: "roof", worth: 0.7, faces: 1, signed: false,
        size: (1200, 1600), junk: 0.18
    )

    private func joins(_ change: (inout InventedDay.Shot) -> Void = { _ in }) throws -> Bool {
        var sent = sent
        change(&sent)
        let posts = try InventedDay().posts(of: day, leaving: [sent])
        #expect(posts[0].contains("kite") && posts[0].contains("string"))
        return posts[0].contains("sent")
    }

    @Test func aFaceIsEnoughBesideItsDay() throws {
        #expect(try joins())
        #expect(try joins { $0.junk = 0.04 })
    }

    /// A post of pictures that were all sent takes it in as well.
    @Test func itJoinsOthersThatWereSent() throws {
        var kite = day[0], string = day[1]
        kite.signed = false
        string.signed = false
        let posts = try InventedDay(arrived: ["kite", "string", "sent"])
            .posts(of: [kite, string], leaving: [sent])
        #expect(posts.map(Set.init) == [["kite", "string", "sent"]])
    }

    /// Nobody in it, or the probe is not that sure: it may be a page like any other.
    @Test func withoutAFaceTheProbeHasToBeSure() throws {
        #expect(try !joins { $0.faces = 0 })
        #expect(try !joins { $0.junk = 0.3 })
    }

    /// What was cut to another shape than a phone's, or is as large as a screen, came off
    /// a page, whoever smiles in it.
    @Test func aFaceOffAPageStaysAway() throws {
        #expect(try !joins { $0.size = (1080, 1080) })
        #expect(try !joins { $0.size = (1170, 2532) })
    }

    /// Alone it is a page of a chat, and makes no post.
    @Test func itMakesNoPost() throws {
        var sent = sent
        sent.day = 9
        sent.event = "elsewhere"
        #expect(try InventedDay().posts(of: day, leaving: [sent]).allSatisfy { !$0.contains("sent") })
    }

    /// Nor does it make one with others, neither of an occasion nobody told nor of the
    /// evening of a day whose noon was. What a camera signed there is told without it.
    @Test func noNewPostIsMadeOfIt() throws {
        for (day, event) in [(9, "elsewhere"), (0, "roof")] {
            var one = sent, two = sent
            (one.day, one.event, one.hour) = (day, event, 18)
            (two.id, two.day, two.event, two.hour) = ("two", day, event, 18.3)
            func new(_ shots: [InventedDay.Shot]) throws -> [[String]] {
                try InventedDay(isComplete: true).posts(of: self.day, leaving: shots)
                    .filter { !$0.contains("kite") }
            }
            #expect(try new([one, two]).isEmpty)
            for worth in [0.5, 0.6, 0.7] {
                let own = InventedDay.Shot(id: "own", day: day, hour: 18.2, event: event, worth: worth)
                #expect(try new([one, two, own]) == new([own]))
            }
        }
    }

    /// The noon it belongs to is told in a post of its own, or was put away. The evening
    /// of that day is another hour.
    @Test func itJoinsOnlyWhatIsOfItsHour() throws {
        var noon = day[0], first = day[0], second = day[1], sent = sent
        (noon.id, noon.hour, sent.hour) = ("noon", 12, 12.6)
        (first.id, first.hour) = ("first", 20)
        (second.id, second.hour) = ("second", 20.5)
        for isComplete in [false, true] {
            #expect(try InventedDay(queued: [noon], isComplete: isComplete)
                .posts(of: [first, second], leaving: [sent]) == [["noon"], ["first", "second"]])
            #expect(try InventedDay(hidden: ["noon"], isComplete: isComplete)
                .posts(of: [first, second], leaving: [noon, sent]) == [["first", "second"]])
        }
    }

    /// The surer take of the same picture was asked already. A blurred one does not come in
    /// for it by another door.
    @Test func aWorseTakeDoesNotComeInForABetterOne() throws {
        var other = sent
        other.id = "other"
        other.hour += 0.001
        // Plainer than anything the feed shows, so it was asked and turned away.
        other.worth = 0.05
        func joins(besideOneOf junk: Double) throws -> Bool {
            other.junk = junk
            return try InventedDay(alike: ["sent", "other"])
                .posts(of: day, leaving: [sent, other])[0].contains("sent")
        }
        #expect(try joins(besideOneOf: 0.2))
        #expect(try !joins(besideOneOf: 0.02))
    }

    /// Two thousand faces of one chat, saved in a few minutes or all in one: whether each
    /// may join is asked of its neighbours and not of all the others. Counted is what the
    /// processor does for this test, so that a busy Mac makes no difference.
    @Test func aWholeChatIsQuick() throws {
        func work(junk: Double, minutes: Double) throws -> UInt64 {
            let chat = (0..<2000).map { n -> InventedDay.Shot in
                var shot = sent
                (shot.id, shot.junk) = ("chat\(n)", junk)
                shot.hour += minutes / 60 * Double(n) / 2000
                return shot
            }
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            _ = try InventedDay(isComplete: true).posts(of: day, leaving: chat)
            return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start
        }
        for minutes in [0.0, 24] {
            // The probe is sure of these, and nothing has to be asked.
            let without = try work(junk: 0.04, minutes: minutes)
            let with = try work(junk: 0.2, minutes: minutes)
            #expect(with < without * 5)
        }
    }
}
