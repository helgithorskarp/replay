#if DEBUG
import AVFoundation
import ReplayCore
import SwiftUI
import XCTest
@testable import Replay

/// What the feed says, whose turn it is, and when the top stands.
@MainActor
final class FeedMessagesTests: XCTestCase {
    func testOnlyTheMostImportantMessageSpeaks() {
        let messages = FeedMessages()
        messages.say(.swipe)
        XCTAssertEqual(messages.current, .swipe)
        messages.say(.hidden)
        messages.say(.sound)
        XCTAssertEqual(messages.current, .hidden, "the way back comes before everything")
        messages.withdraw(.hidden)
        XCTAssertEqual(messages.current, .sound)
        messages.withdraw(.swipe)
        XCTAssertEqual(messages.current, .sound, "one that waits can leave unheard")
        messages.withdraw(.sound)
        XCTAssertNil(messages.current)
    }

    func testAMessageGivesThePlaceBackByItself() async throws {
        let messages = FeedMessages()
        messages.say(.hold)
        messages.say(.sound)
        XCTAssertEqual(messages.current, .sound)
        try await Task.sleep(for: .seconds(2.3))
        XCTAssertEqual(messages.current, .hold, "and the one behind it has its whole time")
        messages.withdraw(.hold)
        messages.say(.hidden)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(messages.current, .hidden, "Undo stands as long as there is one")
    }

    /// Nothing said about one post stands on the next.
    func testMessagesLeaveWithTheirPost() {
        let messages = FeedMessages()
        messages.say(.kept)
        messages.say(.hold)
        messages.dropHints()
        XCTAssertEqual(messages.current, .kept, "the next page of the same post")
        messages.leavePost()
        XCTAssertNil(messages.current)
        for stays in [FeedMessage.hidden, .almostFull] {
            messages.say(stays)
            messages.leavePost()
            XCTAssertEqual(messages.current, stays, "it is not about the post")
            messages.withdraw(stays)
        }
    }

    /// Once ever, and again at the next two hearts while nobody could read it.
    func testWhereAHeartGoesIsSaidUntilItWasRead() async throws {
        let store = UserDefaults.standard
        let keys = [FeedMessages.hasReadKeptKey, FeedMessages.timesKeptKey]
        let before = keys.map(store.object)
        defer { for (key, value) in zip(keys, before) { store.set(value, forKey: key) } }
        func forget() { keys.forEach(store.removeObject) }

        forget()
        let messages = FeedMessages()
        for heart in 1...3 {
            XCTAssertTrue(messages.sayKept(), "heart \(heart)")
            messages.leavePost()
        }
        XCTAssertFalse(messages.sayKept(), "three times is enough")

        forget()
        XCTAssertTrue(messages.sayKept())
        try await Task.sleep(for: FeedMessages.reading + .milliseconds(100))
        messages.leavePost()
        XCTAssertFalse(messages.sayKept(), "it has been read")
    }

    /// The name of a song is an answer to a finger and never comes by itself.
    func testASongSaysItsNameOnlyWhenAsked() {
        let messages = FeedMessages()
        let first = song("One"), second = song("Two")
        messages.hears(first)
        XCTAssertNil(messages.current, "it began with the post")

        messages.awaitSong(insteadOf: first)
        messages.hears(first)
        XCTAssertNil(messages.current, "the old one is still playing")
        messages.hears(nil)
        messages.hears(second)
        XCTAssertEqual(messages.current, .song)
        XCTAssertEqual(messages.song, second)
        messages.hears(nil)
        XCTAssertNil(messages.current, "nothing is playing any more")

        messages.awaitSong(insteadOf: nil)
        messages.dropHints()
        messages.hears(first)
        XCTAssertNil(messages.current, "a turned page plays its own song")
    }

    /// Over a clip the speaker answers with the clip. The song of the photograph
    /// beside it begins by itself later, and does not say its name.
    func testASongAfterAClipDoesNotSayItsName() async {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        let look = FeedLook()
        model.playback.enter()
        await model.playback.putClipForTesting(AVPlayer(), id: "clip")
        model.playback.setMuted(true)
        model.toggleClipSound()
        XCTAssertTrue(model.playback.isClipHeard)
        model.toggleMuted(naming: look)
        XCTAssertTrue(model.playback.isSpeakerOff)
        model.toggleMuted(naming: look)
        XCTAssertTrue(model.playback.isClipHeard)
        look.messages.hears(song("One"))
        XCTAssertNil(look.messages.current)

        model.toggleClipSound()
        model.playback.setMuted(true)
        model.toggleMuted(naming: look)
        XCTAssertFalse(model.playback.isClipHeard)
        look.messages.hears(song("One"))
        XCTAssertEqual(look.messages.current, .song, "here the song is the answer")
        model.playback.setMuted(true)
    }

    private func song(_ title: String, by artist: String? = "Somebody") -> FeedSong {
        FeedSong(
            id: title, title: title, artist: artist,
            url: URL(filePath: "/\(title).m4a")
        )
    }

    /// Only what can be pressed takes a finger away from the photograph.
    func testAHintHasNoButton() {
        for message in [FeedMessage.song, .sound, .hold, .swipe, .top] { XCTAssertNil(message.action) }
        for message in [FeedMessage.hidden, .almostFull, .kept] {
            XCTAssertNotNil(message.action)
        }
    }

    /// Every message stands beside the capsule on the narrowest phone, at every
    /// size that is not an accessibility one, on one line.
    func testEveryMessageFitsBesideTheCapsule() {
        let room = 375 - 2 * ReplayStyle.margin - ReplayStyle.capsule.width - 14
        let song = song(
            "A song with a very long name of its own", by: "And everybody who plays on it"
        )
        for message in [FeedMessage.hidden, .almostFull, .kept, .song, .sound, .hold, .swipe, .top] {
            let host = UIHostingController(
                rootView: FeedMessageCapsule(message: message, song: song)
                    .dynamicTypeSize(.large)
            )
            let size = host.sizeThatFits(in: CGSize(width: room, height: 400))
            XCTAssertLessThanOrEqual(size.width, room, message.words)
            XCTAssertEqual(size.height, ReplayStyle.button, accuracy: 0.5, message.words)
        }
    }

    func testTheTopLeavesAndComesBack() async throws {
        let look = FeedLook()
        XCTAssertTrue(look.showsTop, "on the first post after opening")
        look.leaveTop()
        XCTAssertFalse(look.showsTop)
        look.toggleTop()
        XCTAssertTrue(look.showsTop)
        look.toggleTop()
        XCTAssertFalse(look.showsTop)
        look.isOnTail = true
        XCTAssertTrue(look.showsTop, "where there is no photograph")
        look.isOnTail = false
        XCTAssertFalse(look.showsTop)
        look.topStands = true
        XCTAssertTrue(look.showsTop, "always for whoever would have to look for it")
    }

    func testATapOnAClipShowsTheTopForAMoment() async throws {
        let look = FeedLook()
        look.leaveTop()
        look.glanceAtTop(for: .milliseconds(200))
        XCTAssertTrue(look.showsTop)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(look.showsTop)

        look.glanceAtTop(for: .milliseconds(200))
        look.keepTop()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(look.showsTop, "a finger on the menu means to stay")

        look.glanceAtTop(for: .milliseconds(200))
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(look.showsTop, "it was there before the tap and stays")
    }

    /// Out to the edge, a moment there, and all the way home.
    func testANudgeEndsWhereItBegan() {
        XCTAssertEqual(PageNudge.progress(at: 0), 0, accuracy: 0.001)
        XCTAssertEqual(PageNudge.progress(at: 0.64), 1, accuracy: 0.01)
        XCTAssertEqual(PageNudge.progress(at: 1.5), 0, accuracy: 0.01)
        for time in stride(from: 0.0, through: 1.5, by: 0.05) {
            XCTAssertTrue((-0.001...1.001).contains(PageNudge.progress(at: time)), "\(time)")
        }
    }

    /// A finger that only rests on the glass drags nothing, and the page goes
    /// home from wherever it was caught.
    func testAFingerEndsANudgeAndThePageGoesHome() async throws {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        let page = UIScrollView(frame: CGRect(x: 0, y: 0, width: 200, height: 400))
        page.contentSize = CGSize(width: 200, height: 1_200)
        page.contentInsetAdjustmentBehavior = .never
        window.addSubview(page)
        window.isHidden = false
        defer { window.isHidden = true }

        let nudge = PageNudge()
        async let isWhole = nudge.run(on: page, by: CGPoint(x: 0, y: 40))
        let isOnItsWay = await holds { page.contentOffset.y > 5 }
        XCTAssertTrue(isOnItsWay)
        nudge.stop()
        let wasWhole = await isWhole
        XCTAssertFalse(wasWhole, "it says that somebody ended it")
        let caught = page.contentOffset.y
        XCTAssertLessThan(caught, 41)
        let isHome = await holds { page.contentOffset.y == 0 }
        XCTAssertTrue(isHome, "caught at \(caught), left at \(page.contentOffset.y)")
    }

    /// What peeps out is the next photograph and not the ground above it, and the
    /// page stands where it belongs as soon as somebody touches the glass.
    func testANudgeShowsThePhotographOfTheNextPage() async throws {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        let pager = UIScrollView(frame: CGRect(x: 0, y: 0, width: 200, height: 400))
        pager.contentSize = CGSize(width: 200, height: 1_200)
        pager.contentInsetAdjustmentBehavior = .never
        let next = UIView(frame: CGRect(x: 0, y: 400, width: 200, height: 400))
        pager.addSubview(next)
        window.addSubview(pager)
        window.isHidden = false
        defer { window.isHidden = true }

        func rise() -> CGFloat { -next.layer.sublayerTransform.m42 }
        let nudge = PageNudge()
        func lift() -> Task<Bool, Never> {
            Task {
                await nudge.run(on: pager, by: CGPoint(x: 0, y: 40)) {
                    PageNudge.Coming(page: next, ground: 90)
                }
            }
        }
        let whole = lift()
        let isRaised = await holds { rise() == 90 }
        XCTAssertTrue(isRaised)
        XCTAssertTrue(next.clipsToBounds, "or its ground would cover the page in front")
        let wentAllTheWay = await whole.value
        XCTAssertTrue(wentAllTheWay)
        XCTAssertEqual(rise(), 0)

        let held = lift()
        _ = await holds { rise() == 90 }
        nudge.stop()
        _ = await held.value
        XCTAssertEqual(rise(), 0, "it eases there")
    }

    private static let cut = NormalizedRect(x: 0.1, y: 0, width: 0.6, height: 1)

    private func picture(_ id: String, _ crop: NormalizedRect) -> PagePicture {
        PagePicture(assetID: id, x: 0, y: 0, width: 440, height: 956, crop: crop)
    }

    private func holds(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    /// One lesson on a page, and none for what the reader has done already.
    func testThePageTeachesTheNextThingOnly() {
        let whole = picture("a", .full), cut = picture("a", Self.cut)
        let up = FeedLesson.hasTurnedAPageKey, sideways = FeedLesson.hasTurnedSidewaysKey
        func next(_ page: Int, _ pages: [[PagePicture]], at position: Int, _ known: Set<String>)
            -> FeedLesson.Lesson? {
            FeedLesson.next(on: page, of: pages, at: position, knows: known.contains)
        }
        XCTAssertEqual(next(0, [[whole], [whole]], at: 1, []), .up)
        XCTAssertEqual(next(0, [[whole], [whole]], at: 2, [up]), .sideways)
        XCTAssertNil(next(1, [[whole], [whole]], at: 2, [up]), "they are already going sideways")
        XCTAssertNil(next(0, [[whole]], at: 2, [up]))
        let top = FeedLesson.hasBroughtTheTopKey, hold = FeedLesson.hasHeldKey
        let place = FeedLesson.hasSeenAPlaceKey
        XCTAssertNil(
            next(0, [[cut]], at: 5, [up, sideways, top, place]), "not before the sixth post"
        )
        XCTAssertEqual(next(0, [[cut]], at: 6, [up, sideways]), .hold)
        XCTAssertNil(next(0, [[cut]], at: 6, [up, sideways, hold, top, place]))
        XCTAssertNil(next(0, [[whole]], at: 4, [up, sideways, top]), "the top has just been said")
        XCTAssertEqual(next(0, [[whole]], at: 5, [up, sideways, top]), .place)
        XCTAssertEqual(next(0, [[whole]], at: 5, [up, sideways]), .top, "one after the other")
        XCTAssertNil(next(0, [[whole]], at: 3, [up, sideways]))
        XCTAssertEqual(next(0, [[whole]], at: 4, [up, sideways]), .top)
    }

    func testOnlyAPictureThatIsCutIsWorthHolding() {
        let cut = Self.cut
        XCTAssertFalse(FeedLesson.hidesPartOfItself([picture("a", .full)]))
        XCTAssertTrue(FeedLesson.hidesPartOfItself([picture("a", cut)]))
        XCTAssertFalse(
            FeedLesson.hidesPartOfItself([picture("a", cut), picture("b", cut)]),
            "a hold opens a picture only when it is alone on its page"
        )
    }
}
#endif
