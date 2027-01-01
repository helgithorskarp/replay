#if DEBUG
import Darwin
import Photos
import ReplayCore
import SwiftUI
import UIKit
import XCTest
@testable import Replay

/// What somebody hears who does not see the pages, what they can press, and where their
/// cursor goes. The towns lie in the open sea.
@MainActor
final class ListenerTests: XCTestCase {
    private var heard: [String] = []
    private var wentTo: [NSObject] = []

    override func setUp() async throws {
        try XCTSkipUnless(Self.elementsAreMade(true), "no elements without a listener")
        Listener.isPretended = true
        Listener.heard = { [weak self] in self?.heard.append($0) }
        Listener.wentTo = { [weak self] in self?.wentTo.append($0) }
    }

    override func tearDown() async throws {
        Listener.isPretended = false
        Listener.heard = nil
        Listener.wentTo = nil
        DeferredFetchGate.shared.pretended = nil
        Self.elementsAreMade(false)
    }

    /// SwiftUI makes its elements only for somebody who asks for them. The tests of the
    /// interface ask in the same way.
    @discardableResult
    static func elementsAreMade(_ areMade: Bool) -> Bool {
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(library, "_AXSSetAutomationEnabled") else { return false }
        unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Void).self)(areMade ? 1 : 0)
        return true
    }

    // MARK: A phone and its pages

    private func post(
        _ id: String, _ assetIDs: [String], _ archetype: PostArchetype = .photoDump
    ) -> PostSpec {
        PostSpec(
            id: id, archetype: archetype, orderedAssetIDs: assetIDs,
            cropRects: [:], headline: "Harbour", subhead: "14 November 2023",
            trackID: "track", seed: 1,
            provenance: PostProvenance(lens: .hero, clusterID: id, candidateID: id),
            cohesionScore: 1
        )
    }

    private func model(
        _ posts: [PostSpec], edit: (inout PersistedReplayState) -> Void = { _ in }
    ) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        state.feedState.queue = posts
        state.assets = Set(posts.flatMap(\.orderedAssetIDs)).sorted().map {
            AssetRecord(
                stableID: $0, creationDate: Date(timeIntervalSince1970: 1_700_000_000),
                coordinate: Coordinate(latitude: 12, longitude: -38), mediaType: .photo
            )
        }
        for asset in state.assets {
            state.signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.5, textReadLongestSide: 1_024
            )
        }
        edit(&state)
        model.replacePersistedStateForTesting(state)
        model.phase = .ready
        addTeardownBlock { @MainActor in
            model.pendingSaveTask?.cancel()
            model.refillTask?.cancel()
            model.cancelShare()
        }
        return model
    }

    private func open(_ view: some View, of model: AppModel) throws -> UIWindow {
        let window = UIWindow(windowScene: try XCTUnwrap(PageSnapshot.scene))
        window.rootViewController = UIHostingController(rootView: view.environment(model))
        window.isHidden = false
        addTeardownBlock { @MainActor in
            window.isHidden = true
            model.playback.stop()
        }
        return window
    }

    private func until(_ isTrue: () -> Bool) async throws -> Bool {
        for _ in 0..<200 where !isTrue() { try await Task.sleep(for: .milliseconds(50)) }
        return isTrue()
    }

    /// Everything VoiceOver comes to, in its order.
    private func elements(in part: NSObject) -> [NSObject] {
        var all: [NSObject] = []
        _ = Listener.element(in: part) { all.append($0); return false }
        return all
    }

    private func labels(in part: NSObject) -> [String] {
        elements(in: part).compactMap(\.accessibilityLabel)
    }

    private func element(_ label: String, in part: NSObject) -> NSObject? {
        elements(in: part).first { $0.accessibilityLabel == label }
    }

    private func feed(in view: UIView) -> PagerCollectionView? {
        (view as? PagerCollectionView) ?? view.subviews.lazy.compactMap { self.feed(in: $0) }.first
    }

    // MARK: The wait

    /// What stands over the wait on a full phone can be read and pressed.
    func testAFullPhoneIsReadDuringTheWait() async throws {
        let model = model([post("a", ["1", "2"])])
        model.phase = .indexing
        let window = try open(OpeningView(opening: Opening()), of: model)
        let isCounted = try await until { labels(in: window).contains { $0.contains("photos") } }
        XCTAssertTrue(isCounted, "\(labels(in: window))")
        XCTAssertEqual(elements(in: window).count, 1, "one sentence for the whole wait")

        model.storageIsFull = true
        let isRead = try await until { element("Try again", in: window) != nil }
        XCTAssertTrue(isRead, "\(labels(in: window))")
        let all = labels(in: window)
        XCTAssertEqual(all.count, 3)
        XCTAssertTrue(all.first?.hasPrefix("Storage is almost full") == true, "\(all)")
        XCTAssertEqual(all.dropFirst().first, "Try again")
        XCTAssertTrue(all.last?.contains("photos") == true, "and then the line of the wait")
        XCTAssertEqual(element("Try again", in: window)?.accessibilityActivate(), true)
    }

    func testTheWaitSaysThatThePhoneIsStillFull() async throws {
        let model = model([post("a", ["1", "2"])])
        model.phase = .indexing
        model.storageIsFull = true
        let window = try open(OpeningView(opening: Opening()), of: model)
        let isThere = try await until { element("Try again", in: window) != nil }
        XCTAssertTrue(isThere, "\(labels(in: window))")
        XCTAssertEqual(element("Try again", in: window)?.accessibilityActivate(), true)
        let isAnswered = try await until { !heard.isEmpty }
        XCTAssertTrue(isAnswered)
        XCTAssertEqual(heard, ["There still isn’t enough space."])
    }

    /// A wait that ends without a feed puts the cursor on the words that say so, once.
    func testAWaitWithoutAFeedEndsOnItsWords() async throws {
        for (end, title) in [
            (AppPhase.emptyLibrary, "Nothing here yet"),
            (.failed("What Manstu saved can’t be read right now."), "Manstu couldn’t open your feed"),
        ] {
            wentTo = []
            let model = model([])
            model.phase = .indexing
            let window = try open(ReplayRootView(), of: model)
            window.makeKeyAndVisible()
            try await Task.sleep(for: .seconds(1))
            XCTAssertTrue(wentTo.isEmpty)
            model.phase = end
            let isTold = try await until { !wentTo.isEmpty }
            XCTAssertTrue(isTold, title)
            XCTAssertEqual(wentTo.first?.accessibilityLabel, title)
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(wentTo.count, 1, "once")
            window.isHidden = true
        }
    }

    /// The answer to the question for their photographs was no, or "a few" and then none.
    func testARefusalPutsTheCursorOnItsPage() async throws {
        for (end, access, title) in [
            (AppPhase.permissionDenied, PHAuthorizationStatus.denied, "Manstu needs your photos"),
            (.emptyLibrary, .limited, "No photos picked"),
        ] {
            wentTo = []
            let model = model([])
            model.phase = .needsPermission
            let window = try open(ReplayRootView(), of: model)
            window.makeKeyAndVisible()
            let isAsked = try await until { element("Make my feed", in: window) != nil }
            XCTAssertTrue(isAsked, "\(labels(in: window))")
            XCTAssertTrue(wentTo.isEmpty)
            model.photoAuthorization = access
            model.phase = end
            let isTold = try await until { !wentTo.isEmpty }
            XCTAssertTrue(isTold, title)
            XCTAssertEqual(wentTo.first?.accessibilityLabel, title)
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(wentTo.count, 1, "once")
            window.isHidden = true
        }
    }

    // MARK: The second wait

    /// They picked a few more on a page without a feed.
    func testTheEndOfTheSecondWaitIsSaid() async throws {
        for comes in [true, false] {
            (heard, wentTo) = ([], [])
            let model = model([])
            model.photoAuthorization = .limited
            model.phase = .emptyLibrary
            model.isLookingAtPhotos = true
            let window = try open(ReplayRootView(), of: model)
            window.makeKeyAndVisible()
            let isThere = try await until { element("Looking through your photos", in: window) != nil }
            XCTAssertTrue(isThere, "\(labels(in: window))")
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(heard, [], "nothing has ended")
            if comes {
                model.replacePersistedStateForTesting(self.model([post("a", ["1"])]).persisted)
                model.isLookingAtPhotos = false
                model.phase = .ready
            } else {
                model.isLookingAtPhotos = false
            }
            let isSaid = try await until { !heard.isEmpty && !wentTo.isEmpty }
            XCTAssertTrue(isSaid, "\(heard) \(wentTo.count) \(labels(in: window))")
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(heard, [comes ? "Here is a new post." : "No new post this time."])
            XCTAssertEqual(wentTo.count, 1)
            XCTAssertEqual(
                wentTo.first?.accessibilityLabel?.contains(comes ? "Harbour" : "No photos picked"), true,
                wentTo.first?.accessibilityLabel ?? "nowhere"
            )
            window.isHidden = true
        }
    }

    /// The same behind the last post, where the new one takes the place of the page.
    func testTheEndOfTheWaitBehindTheLastPostIsSaid() async throws {
        for comes in [true, false] {
            (heard, wentTo) = ([], [])
            let posts = [post("a", ["1"]), post("b", ["2"])]
            let model = model(posts)
            model.photoAuthorization = .limited
            model.isLookingAtPhotos = true
            let window = try open(ReplayRootView(), of: model)
            window.makeKeyAndVisible()
            let isThere = try await until { feed(in: window)?.contentSize.height ?? 0 > 0 }
            XCTAssertTrue(isThere)
            let pager = try XCTUnwrap(feed(in: window))
            try await Task.sleep(for: .seconds(1))
            pager.contentOffset.y = 2 * pager.bounds.height
            let look = try XCTUnwrap(look(of: pager))
            let isBehind = try await until {
                look.isOnTail && element("Looking through your photos", in: window) != nil
            }
            XCTAssertTrue(isBehind, "\(labels(in: window))")
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(heard, [], "nothing has ended")
            if comes {
                let new = self.model(posts + [post("c", ["3"])]).persisted
                model.replacePersistedStateForTesting(new)
            }
            model.isLookingAtPhotos = false
            let isSaid = try await until { !heard.isEmpty && !wentTo.isEmpty }
            XCTAssertTrue(isSaid, "\(heard) \(wentTo.count) \(labels(in: window))")
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(heard, [comes ? "Here is a new post." : "No new post this time."])
            XCTAssertEqual(wentTo.count, 1)
            XCTAssertEqual(
                wentTo.first?.accessibilityLabel?.contains(comes ? "Harbour" : "That’s the last post"), true,
                wentTo.first?.accessibilityLabel ?? "nowhere"
            )
            XCTAssertEqual(look.isOnTail, !comes)
            window.isHidden = true
        }
    }

    /// Whoever turns back from there has heard nothing end.
    func testTurningBackFromTheLastPageSaysNothing() async throws {
        let model = model([post("a", ["1"]), post("b", ["2"])])
        model.photoAuthorization = .limited
        model.isLookingAtPhotos = true
        let window = try open(ReplayRootView(), of: model)
        window.makeKeyAndVisible()
        let isThere = try await until { feed(in: window)?.contentSize.height ?? 0 > 0 }
        XCTAssertTrue(isThere)
        let pager = try XCTUnwrap(feed(in: window)), look = try XCTUnwrap(look(of: pager))
        try await Task.sleep(for: .seconds(1))
        pager.contentOffset.y = 2 * pager.bounds.height
        let isBehind = try await until { look.isOnTail }
        XCTAssertTrue(isBehind)
        pager.contentOffset.y = pager.bounds.height
        let isBack = try await until { !look.isOnTail }
        XCTAssertTrue(isBack)
        model.isLookingAtPhotos = false
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(heard, [])
    }

    /// It comes into a feed that lies under another page. Nobody is told of it there, and
    /// nobody's cursor is taken off the page they are on.
    func testAPostThatArrivesUnderAnotherPageSaysNothing() async throws {
        for cover in ["Loved", "Settings", "the share sheet"] {
            let posts = [post("a", ["1"]), post("b", ["2"])]
            let model = model(posts)
            model.photoAuthorization = .limited
            model.isLookingAtPhotos = true
            let window = try open(ReplayRootView(), of: model)
            window.makeKeyAndVisible()
            let isThere = try await until { feed(in: window)?.contentSize.height ?? 0 > 0 }
            XCTAssertTrue(isThere)
            let pager = try XCTUnwrap(feed(in: window)), look = try XCTUnwrap(look(of: pager))
            try await Task.sleep(for: .seconds(1))
            pager.contentOffset.y = 2 * pager.bounds.height
            let isBehind = try await until { look.isOnTail }
            XCTAssertTrue(isBehind)
            switch cover {
            case "Loved": model.lovedShelf = []
            case "Settings": look.messages.answered = .almostFull
            default: window.rootViewController?.present(UIViewController(), animated: false)
            }
            let isCovered = try await until {
                cover == "Loved" ? element("No loved posts", in: window) != nil
                    : window.rootViewController?.presentedViewController != nil
            }
            XCTAssertTrue(isCovered, cover)
            try await Task.sleep(for: .seconds(1.5))
            (heard, wentTo) = ([], [])
            model.replacePersistedStateForTesting(self.model(posts + [post("c", ["3"])]).persisted)
            model.isLookingAtPhotos = false
            let hasCome = try await until { !look.isOnTail }
            XCTAssertTrue(hasCome, "\(cover): the new post is there")
            try await Task.sleep(for: .seconds(3))
            XCTAssertEqual(heard, [], cover)
            XCTAssertEqual(wentTo.compactMap(\.accessibilityLabel), [], cover)
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
    }

    // MARK: A heart

    /// The button and the action on the photograph answer every time, and the photograph
    /// says that it is loved.
    func testEveryHeartIsAnsweredInWords() async throws {
        let store = UserDefaults.standard
        let keys = [
            FeedMessages.hasReadKeptKey, FeedMessages.timesKeptKey, "replay.resumePostID",
            AppModel.openingDefaultsKey,
        ]
        let before = keys.map(store.object)
        defer { for (key, value) in zip(keys, before) { store.set(value, forKey: key) } }
        keys.forEach(store.removeObject)
        store.set(true, forKey: FeedMessages.hasReadKeptKey)
        let model = model([post("a", ["1"]), post("b", ["2"])])
        let window = try open(FeedView(), of: model)
        func photograph() -> NSObject? {
            elements(in: window).first { $0.accessibilityLabel?.contains("Harbour") == true }
        }
        let isThere = try await until { photograph() != nil && element("Love", in: window) != nil }
        XCTAssertTrue(isThere, "\(labels(in: window))")
        XCTAssertEqual(photograph()?.accessibilityValue?.contains("Loved"), false)
        for (name, words, isLoved) in [
            ("Love", "Loved", true), ("Remove from Loved", "Removed from Loved", false),
            ("Love", "Loved", true),
        ] {
            heard = []
            let action = photograph()?.accessibilityCustomActions?.first { $0.name == name }
            XCTAssertEqual(action?.actionHandler?(try XCTUnwrap(action)), true, name)
            let isSaid = try await until { !heard.isEmpty }
            XCTAssertTrue(isSaid, name)
            XCTAssertEqual(heard, [words])
            let isTold = try await until {
                photograph()?.accessibilityValue?.contains("Loved") == isLoved
            }
            XCTAssertTrue(isTold, photograph()?.accessibilityValue ?? "no value")
        }
        heard = []
        XCTAssertEqual(element("Remove from Loved", in: window)?.accessibilityActivate(), true)
        let isSaid = try await until { !heard.isEmpty }
        XCTAssertTrue(isSaid, "the button as well")
        XCTAssertEqual(heard, ["Removed from Loved"])
    }

    /// The feed lies under Loved with the same post in front, and only one of the two answers.
    func testAHeartInLovedIsAnsweredOnce() async throws {
        let store = UserDefaults.standard
        let keys = [
            FeedMessages.hasReadKeptKey, FeedMessages.timesKeptKey, "replay.resumePostID",
            AppModel.openingDefaultsKey,
        ]
        let before = keys.map(store.object)
        defer { for (key, value) in zip(keys, before) { store.set(value, forKey: key) } }
        keys.forEach(store.removeObject)
        store.set(true, forKey: FeedMessages.hasReadKeptKey)
        let posts = [post("a", ["1"]), post("b", ["2"])]
        let model = model(posts)
        let window = try open(FeedView(), of: model)
        let isThere = try await until { element("Love", in: window) != nil }
        XCTAssertTrue(isThere, "\(labels(in: window))")
        model.toggleLike(posts[0])
        let isLoved = try await until { heard == ["Loved"] }
        XCTAssertTrue(isLoved, "\(heard)")
        model.lovedShelf = model.lovedPosts
        let isOpen = try await until { element("Close", in: window) != nil }
        XCTAssertTrue(isOpen, "\(labels(in: window))")
        try await Task.sleep(for: .seconds(1))

        heard = []
        XCTAssertEqual(element("Remove from Loved", in: window)?.accessibilityActivate(), true)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(heard, ["Heart removed. Undo is on the screen."])
        heard = []
        XCTAssertEqual(element("Undo", in: window)?.accessibilityActivate(), true)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(heard, ["Loved"])

        // Back in the feed it is the feed that answers.
        model.lovedShelf = nil
        let isBack = try await until { element("Close", in: window) == nil }
        XCTAssertTrue(isBack)
        try await Task.sleep(for: .seconds(1))
        heard = []
        XCTAssertEqual(element("Remove from Loved", in: window)?.accessibilityActivate(), true)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(heard, ["Removed from Loved"])
    }

    // MARK: Counts

    /// The app speaks English, and its years and days have English digits. Only what stands
    /// between the thousands is the region's.
    func testCountsHaveTheDigitsOfTheirSentence() throws {
        for (region, words) in [
            ("en_SA@numbers=arab", "1,234,567"), ("en_TH@calendar=buddhist;numbers=thai", "1,234,567"),
            ("ar_EG", "1,234,567"), ("en_IN", "12,34,567"), ("en_DE", "1.234.567"), ("en_US", "1,234,567"),
        ] {
            XCTAssertEqual(1_234_567.said(in: Locale(identifier: region)), words, region)
        }
        // No count goes round it.
        let app = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "ReplayApp")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" && !$0.path.contains("/Debug/") }
        XCTAssertGreaterThan(files.count, 50)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains(".formatted()"), file.lastPathComponent)
            XCTAssertFalse(text.contains(".formatted(.percent"), file.lastPathComponent)
        }
    }

    // MARK: Settings

    func testTheAnswerToFetchingIsSpoken() async throws {
        let model = model([post("a", ["1", "2"])]) { state in
            state.assets.append(AssetRecord(stableID: "far", creationDate: .now))
            state.ioFailureReasons["far"] = AppModel.deferredFetchReason
        }
        DeferredFetchGate.shared.pretended = .init(
            hasUnmeteredNetwork: false, hasExternalPower: true, hasEnoughBattery: true
        )
        let window = try open(SettingsView(), of: model)
        let isThere = try await until { element("Fetch over Wi‑Fi", in: window) != nil }
        XCTAssertTrue(isThere, "\(labels(in: window))")
        XCTAssertEqual(element("Fetch over Wi‑Fi", in: window)?.accessibilityActivate(), true)
        let isAnswered = try await until { !heard.isEmpty }
        XCTAssertTrue(isAnswered)
        XCTAssertEqual(
            heard, ["Connect to Wi‑Fi, not to a hotspot, with Low Data Mode off. Then try again."]
        )
        let isWritten = try await until { labels(in: window).contains(heard.first ?? "-") }
        XCTAssertTrue(isWritten, "the same words stand there")
    }

    func testAPhoneThatIsStillFullSaysSo() async throws {
        let model = model([post("a", ["1", "2"])])
        model.storageIsFull = true
        let window = try open(SettingsView(), of: model)
        let isThere = try await until { element("Try again", in: window) != nil }
        XCTAssertTrue(isThere, "\(labels(in: window))")
        XCTAssertEqual(element("Try again", in: window)?.accessibilityActivate(), true)
        let isAnswered = try await until { !heard.isEmpty }
        XCTAssertTrue(isAnswered)
        XCTAssertEqual(heard, ["There still isn’t enough space."])
    }

    // MARK: The feed

    /// The photograph has grown out of its light again, and the cursor is on it.
    func testBackFromTheEarthTheCursorIsOnThePhotograph() async throws {
        let first = post("a", ["1"]), second = post("b", ["2"])
        let model = model([first, second])
        let window = try open(FeedView(), of: model)
        let isThere = try await until {
            elements(in: window).contains { $0.accessibilityLabel?.contains("Harbour") == true }
        }
        XCTAssertTrue(isThere, "\(labels(in: window))")
        let pager = try XCTUnwrap(feed(in: window))
        let look = try XCTUnwrap(look(of: pager))
        look.showOnTheEarth(first, of: .feed, in: model)
        let visit = try XCTUnwrap(look.visit)
        let isAway = try await until { visit.stage == .standing }
        XCTAssertTrue(isAway)
        XCTAssertTrue(wentTo.isEmpty)
        visit.open()
        let isBack = try await until { look.visit == nil }
        XCTAssertTrue(isBack)
        let isOnIt = try await until { !wentTo.isEmpty }
        XCTAssertTrue(isOnIt, "nobody put the cursor back")
        XCTAssertTrue(wentTo.first?.accessibilityLabel?.contains("Harbour") == true)
        XCTAssertEqual(wentTo.count, 1)
    }

    private func look(of pager: PagerCollectionView) -> FeedLook? {
        func part(_ name: String, of whole: Any) -> Any? {
            Mirror(reflecting: whole).children.first { $0.label == name }?.value
        }
        return pager.delegate.flatMap { part("parent", of: $0) as? FeedPagerView }?.look
    }

    /// Said when the post has gone, or the next one would be read over it.
    func testAHiddenPostIsSaidWhenItHasLeft() async throws {
        let first = post("a", ["1"]), second = post("b", ["2"])
        let model = model([first, second])
        model.hide(post: first, undoLifetime: .seconds(20))
        XCTAssertEqual(heard, [], "it is still leaving")
        let isSaid = try await until { !heard.isEmpty }
        XCTAssertTrue(isSaid)
        XCTAssertEqual(heard, ["Post hidden. Undo is on the screen."])
        model.undoHide()

        heard = []
        model.hide(post: first, undoLifetime: .seconds(20))
        model.undoHide()
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(heard, [], "it is back already")
    }

    /// Nobody looks for a button they were not told of.
    func testWhatATapHasDoneIsSaidWithItsUndo() async throws {
        let store = UserDefaults.standard
        let keys = ["replay.resumePostID", AppModel.openingDefaultsKey]
        let before = keys.map(store.object)
        keys.forEach(store.removeObject)
        defer { for (key, value) in zip(keys, before) { store.set(value, forKey: key) } }
        let posts = (0..<6).map { post("p\($0)", ["\($0)"]) }
        let model = model(posts)
        posts.prefix(2).forEach(model.toggleLike)
        let window = try open(FeedView(), of: model)
        let isThere = try await until { model.onScreenPostID == "p0" }
        XCTAssertTrue(isThere)
        model.requestVisiblePost("p5")
        let isDown = try await until { model.onScreenPostID == "p5" }
        XCTAssertTrue(isDown)
        heard = []
        let name = element("\(Wordmark.name), back to the top", in: window)
        XCTAssertEqual(name?.accessibilityActivate(), true, "\(labels(in: window))")
        let isUp = try await until { model.onScreenPostID == "p0" && !heard.isEmpty }
        XCTAssertTrue(isUp)
        XCTAssertEqual(heard, ["Back at the top. Undo is on the screen."])

        model.lovedShelf = model.lovedPosts
        let isOpen = try await until { element("Loved, back to the top", in: window) != nil }
        XCTAssertTrue(isOpen, "\(labels(in: window))")
        heard = []
        let heart = element("Remove from Loved", in: window)
        XCTAssertEqual(heart?.accessibilityActivate(), true, "\(labels(in: window))")
        let isSaid = try await until { !heard.isEmpty }
        XCTAssertTrue(isSaid)
        XCTAssertEqual(heard, ["Heart removed. Undo is on the screen."])
    }

    func testPhotographsThatAreNeverShownAgainAreSaid() async throws {
        let first = post("a", ["1", "2"]), second = post("b", ["3"])
        let model = model([first, second, post("c", ["4"])])
        model.neverShowMedia(in: first)
        XCTAssertEqual(heard, [], "the question is still closing")
        let isSaid = try await until { !heard.isEmpty }
        XCTAssertTrue(isSaid)
        XCTAssertEqual(heard, ["Manstu won’t show these 2 photos again."])
        heard = []
        model.neverShowMedia(in: second)
        _ = try await until { !heard.isEmpty }
        XCTAssertEqual(heard, ["Manstu won’t show this photo again."])
    }

    /// VoiceOver moves the page after its cursor and reports no landing. Behind the last
    /// post a clip has to be quiet all the same.
    func testBehindTheLastPostNothingGoesOnPlaying() async throws {
        let model = model([post("a", ["1"]), post("b", ["2"])])
        let window = try open(FeedView(), of: model)
        let isThere = try await until { feed(in: window)?.contentSize.height ?? 0 > 0 }
        XCTAssertTrue(isThere)
        let pager = try XCTUnwrap(feed(in: window)), height = pager.bounds.height
        func active() -> String? {
            Mirror(reflecting: pager.delegate as Any).descendant("some", "activeState")
                .flatMap { $0 as? PagerState }?.activePostID
        }
        _ = try await until { active() == "a" }
        for (page, id) in [(1, "b" as String?), (2, nil), (1, "b")] {
            pager.contentOffset.y = CGFloat(page) * height
            let hasLanded = try await until { active() == id }
            XCTAssertTrue(hasLanded, "page \(page), and \(active() ?? "none") plays")
        }
    }

    func testAMessageWithAButtonWaitsForWhoeverStepsToIt() async throws {
        let messages = FeedMessages()
        for message in [FeedMessage.kept, .almostFull] {
            messages.say(message)
            try await Task.sleep(for: .seconds(5.5))
            XCTAssertEqual(messages.current, message)
            messages.dropHints()
            XCTAssertEqual(messages.current, message, "the next page of the same post")
            messages.leavePost()
            XCTAssertNil(messages.current, "the page was turned")
        }
        messages.say(.kept)
        messages.say(.hidden)
        messages.withdraw(.hidden)
        XCTAssertNil(messages.current, "the post it was about is gone")
        messages.say(.sound)
        try await Task.sleep(for: .seconds(2.5))
        XCTAssertNil(messages.current, "a hint has no button")
    }

    func testAMessageLeavesByItselfWhereNobodyListens() async throws {
        Listener.isPretended = false
        let messages = FeedMessages()
        messages.say(.kept)
        try await Task.sleep(for: .seconds(5.5))
        XCTAssertNil(messages.current)
    }

    /// "Kept in Loved" is about one post. When another takes its place without a page
    /// being turned, it goes too, and it stays while only the rest of the feed changes.
    func testWhereAHeartWentIsNotSaidOverAnotherPost() async throws {
        let store = UserDefaults.standard
        let keys = [
            FeedMessages.hasReadKeptKey, FeedMessages.timesKeptKey, "replay.resumePostID",
            AppModel.openingDefaultsKey,
        ]
        let before = keys.map(store.object)
        defer { for (key, value) in zip(keys, before) { store.set(value, forKey: key) } }
        let first = post("a", ["1"]), last = post("d", ["4"])
        let changes: [(String, Bool, (AppModel) -> Void)] = [
            ("another post went", true, { $0.neverShowMedia(in: last) }),
            ("its photographs are never shown again", false, { $0.neverShowMedia(in: first) }),
            ("a new visit", false, { $0.beginVisitIfDue(lastVisitAt: .now.addingTimeInterval(-108_000)) }),
        ]
        for (change, listens) in changes.flatMap({ [($0, true), ($0, false)] }) {
            let (name, stays, change) = change
            Listener.isPretended = listens
            defer { Listener.isPretended = true }
            keys.forEach(store.removeObject)
            let model = model([first, post("b", ["2"]), post("c", ["3"]), last])
            let window = try open(FeedView(), of: model)
            let isThere = try await until { element("Love", in: window) != nil }
            XCTAssertTrue(isThere, "\(labels(in: window))")
            let look = try XCTUnwrap(look(of: try XCTUnwrap(feed(in: window))))
            model.toggleLike(first)
            let isSaid = try await until { element("Show", in: window) != nil }
            XCTAssertTrue(isSaid, "\(labels(in: window))")
            change(model)
            try await Task.sleep(for: .seconds(2))
            let which = "\(name), \(listens ? "heard" : "seen")"
            XCTAssertEqual(look.messages.current, stays ? .kept : nil, which)
            XCTAssertEqual(element("Show", in: window) != nil, stays, which)
            XCTAssertEqual(element("Love", in: window) == nil, stays, "\(which): the post in front")
            window.isHidden = true
        }
    }

    // MARK: Share

    func testAShareThatTakesLongIsSaidAndSoIsItsEnd() async throws {
        let model = model([post("a", ["1"]), post("b", ["2"])])
        func share() {
            model.send(ActiveShare(postID: "a", page: 0), isOne: true, again: {}) { _, _ in
                try await Task.sleep(for: .seconds(60))
                throw CancellationError()
            }
        }
        share()
        XCTAssertEqual(heard, [], "most are there at once")
        let isSaid = try await until { !heard.isEmpty }
        XCTAssertTrue(isSaid)
        XCTAssertEqual(heard, ["Preparing to share"])
        model.cancelShare(unlessShowing: "a")
        XCTAssertEqual(heard.count, 1, "they are still on the post")
        model.cancelShare(unlessShowing: "b")
        XCTAssertNil(model.sharing)
        XCTAssertEqual(heard, ["Preparing to share", "Sharing cancelled"])
        model.cancelShare(unlessShowing: "b")
        XCTAssertEqual(heard.count, 2, "once")
    }

    // MARK: Then and now

    func testThenAndNowSaysTheDayOfEachPicture() async throws {
        let story = post("a", ["old", "new"], .thenAndNow)
        let model = model([story]) { state in
            state.assets = [("old", 1_400_000_000.0), ("new", 1_700_000_000)].map {
                AssetRecord(
                    stableID: $0.0, creationDate: Date(timeIntervalSince1970: $0.1),
                    coordinate: Coordinate(latitude: 12, longitude: -38), mediaType: .photo
                )
            }
        }
        XCTAssertEqual(model.plannedPages(for: story).count, 2)
        let window = try open(FeedView(), of: model)
        func value() -> String? {
            elements(in: window).first { $0.accessibilityLabel?.contains("Harbour") == true }?
                .accessibilityValue
        }
        let isThere = try await until { value() != nil }
        XCTAssertTrue(isThere, "\(labels(in: window))")
        XCTAssertTrue(value()?.contains("2014") == true, value() ?? "")
        XCTAssertTrue(value()?.contains("Page 1 of 2") == true, value() ?? "")
        let photograph = elements(in: window).first { $0.accessibilityValue == value() }
        let next = photograph?.accessibilityCustomActions?.first { $0.name == "Next page" }
        XCTAssertEqual(next?.actionHandler?(try XCTUnwrap(next)), true)
        let isTurned = try await until { value()?.contains("Page 2 of 2") == true }
        XCTAssertTrue(isTurned)
        XCTAssertTrue(value()?.contains("2023") == true, value() ?? "")
    }

    // MARK: Loved

    /// Two fingers that draw a Z close the page also while there is nothing on it.
    func testTheWayBackLeadsOutOfAnEmptyLoved() async throws {
        var closed = 0
        let window = try open(
            LovedFeedView(posts: [], look: FeedLook(), safeAreaInsets: .init()) { closed += 1 },
            of: model([])
        )
        let isThere = try await until { element("No loved posts", in: window) != nil }
        XCTAssertTrue(isThere, "\(labels(in: window))")
        for label in ["No loved posts", "Love a post to keep it here.", "Loved", "Close"] {
            let before = closed
            // Up from the cursor, as VoiceOver asks.
            var part: NSObject? = element(label, in: window)
            XCTAssertNotNil(part, label)
            while let asked = part, !asked.accessibilityPerformEscape() {
                part = asked.value(forKey: "accessibilityContainer") as? NSObject
            }
            XCTAssertEqual(closed, before + 1, label)
        }
    }
}
#endif
