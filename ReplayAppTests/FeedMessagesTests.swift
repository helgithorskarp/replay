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
        for stays in [FeedMessage.hidden, .unloved, .wentUp, .almostFull] {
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

    /// The next heart that is taken away has its Undo for as long as the first one had.
    func testWhatIsDoneAgainCanBeUndoneForAsLongAgain() async throws {
        let twice: [(FeedMessage, FeedMessages)] = [(.unloved, .init()), (.wentUp, .init())]
        twice.forEach { $1.say($0) }
        try await Task.sleep(for: .seconds(3))
        twice.forEach { $1.say($0) }
        try await Task.sleep(for: .seconds(3))
        for (message, messages) in twice { XCTAssertEqual(messages.current, message) }
        try await Task.sleep(for: .milliseconds(2_500))
        for (message, messages) in twice { XCTAssertNil(messages.current, message.words) }
    }

    /// A heart is taken away in Loved, and there it is said, whatever the feed underneath
    /// still has to say. None of its posts lost one.
    func testAHeartTakenAwayIsSaidInLovedOnly() {
        let look = FeedLook(), feed = PagerState(kind: .feed), loved = PagerState(kind: .loved)
        look.messages.say(.hidden)
        XCTAssertNil(loved.message(of: look))
        look.messages.say(.unloved)
        XCTAssertEqual(loved.message(of: look), .unloved)
        XCTAssertNil(feed.message(of: look))
        look.messages.withdraw(.unloved)
        XCTAssertEqual(feed.message(of: look), .hidden)
    }

    /// Only what can be pressed takes a finger away from the photograph.
    func testAHintHasNoButton() {
        for message in [FeedMessage.song, .sound, .hold, .swipe, .top] { XCTAssertNil(message.action) }
        for message in [FeedMessage.hidden, .unloved, .wentUp, .almostFull, .kept] {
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
        for message in [
            FeedMessage.hidden, .unloved, .wentUp, .almostFull, .kept, .song, .sound, .hold, .swipe, .top
        ] {
            let host = UIHostingController(
                rootView: FeedMessageCapsule(message: message, song: song)
                    .dynamicTypeSize(.large)
            )
            let size = host.sizeThatFits(in: CGSize(width: room, height: 400))
            XCTAssertLessThanOrEqual(size.width, room, message.words)
            XCTAssertEqual(size.height, ReplayStyle.button, accuracy: 0.5, message.words)
        }
    }

    /// The way back to a hidden post would lie on "Back to the top", and take its taps.
    func testNoMessageStandsOnTheButtonsBehindTheLastPost() async throws {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        model.replacePersistedStateForTesting(state)
        let scene = try XCTUnwrap(PageSnapshot.scene)
        let look = FeedLook(), pager = PagerState(kind: .feed)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: FeedFoot(pager: pager).environment(model).environment(look).ignoresSafeArea()
        )
        window.isHidden = false
        defer { window.isHidden = true }
        func place(_ message: FeedMessage) async throws -> CGRect {
            pager.messageFrame = nil
            look.messages.withdraw(message)
            try await Task.sleep(for: .milliseconds(400))
            look.messages.say(message)
            for _ in 0..<100 where pager.messageFrame == nil {
                try await Task.sleep(for: .milliseconds(20))
            }
            return try XCTUnwrap(pager.messageFrame)
        }
        let height = window.bounds.height
        let line = height - ReplayStyle.footCentre
        let onAPost = try await place(.hidden)
        XCTAssertEqual(onAPost.midY, line, accuracy: 1, "in the place of the words")

        look.isOnTail = true
        for message in [FeedMessage.hidden, .almostFull] {
            let atTheEnd = try await place(message)
            // Two rows of buttons, where only some of the photographs were picked.
            XCTAssertLessThan(
                atTheEnd.maxY, height - ReplayStyle.pageButtonFloor - ReplayStyle.pageButton,
                message.words
            )
            XCTAssertGreaterThan(atTheEnd.minY, ReplayStyle.headerFloor, message.words)
            look.messages.withdraw(message)
        }
    }

    /// The feed redraws whenever the library behind it moves on, and an open menu that says
    /// the same is left alone. Its rows act on the post that stands there now.
    func testAnOpenMenuActsOnThePostThatStandsThere() async throws {
        let scene = try XCTUnwrap(PageSnapshot.scene)
        var hidden: [String] = []
        func header(_ post: String, never: String = "Never show this photo") -> some View {
            FeedHeader(
                isMuted: false, toggleMuted: {}, showLoved: {}, showSettings: {},
                story: .init(
                    anotherSong: nil, neverShowTitle: never,
                    hide: { hidden.append(post) }, neverShow: {}
                )
            )
        }
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: AnyView(header("a")))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func button() -> UIButton? {
            func find(_ view: UIView) -> UIButton? {
                if let button = view as? UIButton, button.menu != nil { return button }
                return view.subviews.lazy.compactMap(find).first
            }
            return find(host.view)
        }
        func rows(of menu: UIMenu) -> [UIAction] {
            menu.children.flatMap { ($0 as? UIMenu).map(rows) ?? [$0 as? UIAction].compactMap(\.self) }
        }
        func open() -> [UIAction] {
            var seen: [UIAction] = []
            button()?.contextMenuInteraction?.updateVisibleMenu { seen = rows(of: $0); return $0 }
            return seen
        }
        for _ in 0..<100 where button() == nil { try await Task.sleep(for: .milliseconds(20)) }
        try XCTUnwrap(button()).performPrimaryAction()
        for _ in 0..<100 where open().isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(500))
        let first = open()
        XCTAssertEqual(first.count, 4)
        for post in ["b", "c"] {
            host.rootView = AnyView(header(post))
            try await Task.sleep(for: .milliseconds(300))
        }
        let hide = try XCTUnwrap(first.first { $0.title == "Hide this post" })
        hide.performWithSender(nil, target: nil)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(hidden, ["c"])

        host.rootView = AnyView(header("d", never: "Never show these photos"))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(open().contains { $0.title == "Never show these photos" })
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

    /// On a clip a tap is about its sound, but not up where the menu was a moment ago.
    func testAFingerWhereTheMenuWasLooksForTheMenu() {
        let look = FeedLook()
        let menu = CGPoint(x: 390, y: ReplayStyle.wordmarkCentre), middle = CGPoint(x: 200, y: 480)
        XCTAssertFalse(look.isLookedFor(at: menu), "it is there, and answers itself")
        look.leaveTop()
        XCTAssertTrue(look.isLookedFor(at: menu))
        XCTAssertFalse(look.isLookedFor(at: middle))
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
