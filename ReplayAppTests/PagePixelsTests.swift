#if DEBUG
import ReplayCore
import SwiftUI
import UIKit
import XCTest
@testable import Replay

/// What stands on a page while photographs come, go and stay away.
///
/// The library is the folder of the simulator mirror with a few pictures of one colour
/// beside it, some of which are only in iCloud (`FolderPhotoLibrary`, `away.json`).
@MainActor
final class PagePixelsTests: XCTestCase {
    private static let folder = URL.documentsDirectory.appending(path: "test-library")
    private static let changes = URL.documentsDirectory.appending(path: "library.json")
    private static let wifi = DeferredFetchGate.Reading(
        hasUnmeteredNetwork: true, hasExternalPower: false
    )
    private static let mobile = DeferredFetchGate.Reading(
        hasUnmeteredNetwork: false, hasExternalPower: false, hasMeteredNetwork: true
    )
    private static let nothing = DeferredFetchGate.Reading(
        hasUnmeteredNetwork: false, hasExternalPower: false
    )
    private let size = CGSize(width: 300, height: 400)

    override func setUp() async throws {
        try? FileManager.default.removeItem(at: Self.folder)
        for name in ["frames", "clips"] {
            try FileManager.default.createDirectory(
                at: Self.folder.appending(path: name), withIntermediateDirectories: true
            )
        }
        DeferredFetchGate.shared.pretended = Self.nothing
        let isRead = await PhotoLibraryAdapter()
            .localDisplayImage(assetID: try photograph(.red), size: size) != nil
        try XCTSkipUnless(isRead, "only over the folder of the mirror")
    }

    override func tearDown() async throws {
        DeferredFetchGate.shared.onReturn = nil
        DeferredFetchGate.shared.onChange = nil
        DeferredFetchGate.shared.pretended = nil
        DisplayImageCache.shared.purge()
        try? FileManager.default.removeItem(at: Self.folder)
        try? FileManager.default.removeItem(at: Self.changes)
    }

    // MARK: The pretended library

    /// A photograph of one colour, under a name no other test has.
    private func photograph(_ colour: UIColor, of size: CGSize? = nil) throws -> String {
        let name = UUID().uuidString
        try image(colour, size ?? CGSize(width: 900, height: 1_200))
            .jpegData(compressionQuality: 0.9)?
            .write(to: Self.folder.appending(path: "frames/\(name).jpg"))
        return "\(name)/L0/001"
    }

    private func image(_ colour: UIColor, _ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image {
            colour.setFill()
            $0.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func inICloud(_ ids: [String], copies: Int? = nil, answer: String? = nil) throws {
        var away: [String: Any] = ["ids": ids]
        away["previews"] = copies
        away["answer"] = answer
        try JSONSerialization.data(withJSONObject: away)
            .write(to: Self.folder.appending(path: "away.json"), options: .atomic)
    }

    private func model(_ pages: [[String]], clips: Set<String> = []) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        state.feedState.queue = pages.enumerated().map { place, ids in
            PostSpec(
                id: "post-\(place)", archetype: .photoDump, orderedAssetIDs: ids,
                cropRects: [:], headline: "Harbour", subhead: "14 November 2023",
                trackID: "track", seed: 1,
                provenance: PostProvenance(
                    lens: .hero, clusterID: "\(place)", candidateID: "\(place)"
                ),
                cohesionScore: 1
            )
        }
        state.assets = pages.joined().sorted().map {
            AssetRecord(
                stableID: $0, creationDate: Date(timeIntervalSince1970: 1_700_000_000),
                coordinate: Coordinate(latitude: 12, longitude: -38),
                mediaType: clips.contains($0) ? .video : .photo, pixelWidth: 900, pixelHeight: 1_200
            )
        }
        for asset in state.assets {
            state.signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.5, textReadLongestSide: 1_024
            )
        }
        model.replacePersistedStateForTesting(state)
        model.phase = .ready
        model.setMuted(true)
        model.pageMeasured(CGSize(width: 400, height: 800), pixels: 3)
        stopAtTheEnd(model)
        return model
    }

    private func stopAtTheEnd(_ model: AppModel) {
        addTeardownBlock { @MainActor in
            for task in [
                model.pendingSaveTask, model.refillTask, model.libraryChangeTask,
                model.libraryCheck, model.indexTask,
            ] { task?.cancel() }
            model.playback.stop()
        }
    }

    /// The app has been started, with everything it listens to, over this feed.
    private func started(_ pages: [[String]], clips: Set<String> = []) async -> AppModel {
        let state = model(pages, clips: clips).persisted
        let welcome = AppModel(photoLibrary: PhotoLibraryAdapter())
        welcome.persistence = AppPersistence(root: FileManager.default.temporaryDirectory
            .appending(path: "pixels-\(UUID().uuidString)"))
        welcome.photoLibrary.pretendedStatus = .notDetermined
        await welcome.start()
        welcome.photoLibrary.pretendedStatus = nil
        welcome.replacePersistedStateForTesting(state)
        welcome.phase = .ready
        welcome.setMuted(true)
        welcome.pageMeasured(CGSize(width: 400, height: 800), pixels: 3)
        stopAtTheEnd(welcome)
        return welcome
    }

    private func until(_ seconds: Double = 10, _ isTrue: () -> Bool) async throws -> Bool {
        for _ in 0..<Int(seconds * 20) where !isTrue() {
            try await Task.sleep(for: .milliseconds(50))
        }
        return isTrue()
    }

    private func isCached(_ id: String, in model: AppModel, post: String = "post-0") -> Bool {
        model.photographsToFetch(postID: post, page: 0).contains {
            $0.assetID == id && DisplayImageCache.shared.entry(
                assetID: id, targetSize: $0.size, contentMode: .aspectFit
            ) != nil
        }
    }

    // MARK: A page to look at

    @MainActor @Observable
    final class Glass {
        var width: CGFloat = 300
    }

    private struct Page: View {
        let id: String
        let glass: Glass

        var body: some View {
            PagePictureView(
                picture: PagePicture(
                    assetID: id, x: 0, y: 0, width: glass.width, height: glass.width / 0.75
                ),
                page: CGSize(width: 300, height: 400)
            )
        }
    }

    private enum Colour { case red, green, blue, none }

    private func colour(_ snapshot: PageSnapshot, at point: CGFloat? = nil) -> Colour {
        let seen = snapshot.colour(x: point ?? 100, y: point ?? 150)
        let most = max(seen.red, seen.green, seen.blue)
        guard most > 0.3 else { return .none }
        return most == seen.red ? .red : most == seen.green ? .green : .blue
    }

    /// Everything that was seen on the page, one after the other, while `steps` happen: each
    /// waits for its colour, and does something then.
    private func watch(
        _ id: String, _ model: AppModel, _ glass: Glass = Glass(),
        steps: [(until: Colour, then: () -> Void)]
    ) async throws -> [Colour] {
        var seen: [Colour] = [], left = steps[...]
        _ = try await PageSnapshot.of(
            Page(id: id, glass: glass).environment(model), size: size
        ) { snapshot in
            let now = colour(snapshot)
            if seen.last != now { seen.append(now) }
            if let step = left.first, step.until == now {
                left.removeFirst()
                step.then()
            }
            return false
        }
        return seen
    }

    // MARK: A tile of the wall

    /// The phone keeps 360 by 480 pixels of a photograph that is in iCloud. That does for a
    /// tile a third of the glass wide, and nobody pays for more of it on a train.
    func testATileAsksForNoMoreThanTheCopyThePhoneKeeps() async throws {
        let id = try photograph(.blue)
        let model = model([[id]])
        let post = try XCTUnwrap(model.persisted.feedState.queue.first)
        let scale = UITraitCollection.current.displayScale
        // Of the largest phone, three across.
        let tile = CGSize(width: 438 / scale, height: 584 / scale)
        func isThere(_ width: CGFloat, _ height: CGFloat) -> Bool {
            DisplayImageCache.shared.entry(
                assetID: id, targetSize: CGSize(width: width, height: height),
                contentMode: .aspectFit
            ) != nil
        }
        DisplayImageCache.shared.purge()
        let seen = try await PageSnapshot.of(
            WallTile(post: post, size: tile).environment(model), size: tile
        ) { self.colour($0, at: 20) == .blue }
        XCTAssertEqual(colour(seen, at: 20), .blue)
        XCTAssertTrue(isThere(360, 480))
        XCTAssertFalse(isThere(438, 584))
    }

    /// Two across, for whoever reads the largest letters, or a single one: the copy would be
    /// drawn twice as large as it is.
    func testALargeTileIsAsSharpAsBefore() async throws {
        let id = try photograph(.blue)
        let model = model([[id]])
        let post = try XCTUnwrap(model.persisted.feedState.queue.first)
        let scale = UITraitCollection.current.displayScale
        let tile = CGSize(width: 660 / scale, height: 880 / scale)
        DisplayImageCache.shared.purge()
        _ = try await PageSnapshot.of(
            WallTile(post: post, size: tile).environment(model), size: tile
        ) { self.colour($0, at: 20) == .blue }
        XCTAssertNotNil(DisplayImageCache.shared.entry(
            assetID: id, targetSize: CGSize(width: 660, height: 880), contentMode: .aspectFit
        ))
    }

    // MARK: What changed in the library

    func testAChangeOfTheLibraryTakesOnlyWhatChanged() {
        let cache = DisplayImageCache.shared
        cache.purge()
        func put(_ id: String, from other: String? = nil) {
            cache.insert(
                image(.red, CGSize(width: 10, height: 10)), assetID: id,
                deliveredAssetID: other ?? id, usedSiblingFallback: other != nil,
                targetSize: size, contentMode: .aspectFit
            )
        }
        func isThere(_ id: String) -> Bool {
            cache.entry(assetID: id, targetSize: size, contentMode: .aspectFit) != nil
        }
        put("same")
        put("edited")
        put("stands-in", from: "edited")
        put("nobody-knows")
        put("away", from: "same")
        cache.keep(only: ["same", "stands-in", "away"])
        XCTAssertTrue(isThere("same"), "nothing happened to it")
        XCTAssertFalse(isThere("edited"))
        XCTAssertFalse(isThere("stands-in"), "these are the pixels of the edited one")
        XCTAssertFalse(isThere("nobody-knows"))
        XCTAssertFalse(isThere("away"), "it may be here now, and this is another picture")

        cache.keep(only: ["same"])
        XCTAssertTrue(isThere("same"), "and not the next time either")
        cache.purge()
        XCTAssertFalse(isThere("same"))
    }

    /// Another picture of the moment stood in for one that could not be fetched. The change
    /// may be the photograph itself, come down to the phone.
    func testWhatStoodInMakesRoomForThePhotographAfterAChange() async throws {
        let id = try photograph(.blue), retake = try photograph(.green)
        let model = model([[id]])
        model.photoLibrary.setSiblingFallbacks([id: [retake]])
        try inICloud([id], answer: "fails")
        let before = try await watch(id, model, steps: [])
        XCTAssertEqual(before.last, .green)
        try inICloud([])
        DisplayImageCache.shared.keep(only: [id, retake])
        let after = try await watch(id, model, steps: [])
        XCTAssertEqual(after.filter { $0 != .none }, [.blue])
    }

    /// Somebody rests on a post, and Photos tells of a change.
    func testWhatWasFetchedAheadIsFetchedAgainAfterAChange() async throws {
        let ids = [try photograph(.red), try photograph(.green)]
        let model = await started([[ids[0]], [ids[1]]])
        model.keepReady(postID: "post-0", page: 0)
        let isReady = try await until { ids.allSatisfy { self.isCached($0, in: model) } }
        XCTAssertTrue(isReady)
        // Nobody could say what changed.
        try await Task.sleep(for: .milliseconds(300))
        DisplayImageCache.shared.purge()
        try Data(#"{"hidden": ["another"]}"#.utf8).write(to: Self.changes)
        // The app that hosts the tests has a library too. It hears of the change in another
        // moment of the same second, and throws out what is in the cache by then.
        var wereBack: Set<String> = []
        let isBack = try await until {
            wereBack.formUnion(ids.filter { self.isCached($0, in: model) })
            return wereBack.count == ids.count
        }
        XCTAssertTrue(isBack, "without a page being turned")
    }

    // MARK: What is sharp stays

    func testASmallCopyNeverTakesThePlaceOfAPhotograph() {
        func lands(_ width: CGFloat, _ isFinished: Bool, _ held: (CGFloat, Bool)?) -> Bool {
            PagePictureView.lands(
                width: width, isFinished: isFinished,
                over: held.map { (width: $0.0, isFinished: $0.1, isSibling: false) }
            )
        }
        XCTAssertTrue(lands(120, false, nil), "better than nothing")
        XCTAssertTrue(lands(480, false, (120, false)))
        XCTAssertFalse(lands(120, false, (480, false)))
        XCTAssertFalse(lands(480, false, (1_200, true)))
        XCTAssertFalse(lands(1_200, false, (900, true)), "a blurred one of the same size")
        XCTAssertTrue(lands(900, true, (1_200, true)), "it was edited, or its page is smaller")
        XCTAssertTrue(lands(1_200, true, (480, false)))
    }

    func testAnotherPictureIsShownOnlyWhereThePhotographIsNotSharp() {
        func lands(over isFinished: Bool, _ isSibling: Bool) -> Bool {
            PagePictureView.lands(
                width: 900, isFinished: true, isSibling: true,
                over: (width: 480, isFinished: isFinished, isSibling: isSibling)
            )
        }
        XCTAssertFalse(lands(over: true, false))
        XCTAssertTrue(lands(over: false, false), "over the small copy, as before")
        XCTAssertTrue(lands(over: true, true), "over another one that stood in")
        XCTAssertTrue(PagePictureView.lands(
            width: 900, isFinished: true, over: (width: 900, isFinished: true, isSibling: true)
        ), "and the photograph itself over that")
    }

    func testAPageThatIsAskedForAgainStaysSharp() async throws {
        let id = try photograph(.blue)
        let model = model([[id]]), glass = Glass()
        PageSnapshot.store(
            .red, as: id, page: size, pixels: CGSize(width: 900, height: 1_200),
            at: PagePicture(assetID: id, x: 0, y: 0, width: 300, height: 400)
        )
        try inICloud([id], copies: 200, answer: "fails")
        let seen = try await watch(id, model, glass, steps: [(.red, {
            DisplayImageCache.shared.purge()
            glass.width = 240
        })])
        XCTAssertEqual(seen.filter { $0 != .none }, [.red], "the small copy is blue")
    }

    func testAnotherPictureNeverTakesThePlaceOfASharpOne() async throws {
        let id = try photograph(.blue), retake = try photograph(.green)
        let model = model([[id]]), glass = Glass()
        model.photoLibrary.setSiblingFallbacks([id: [retake]])
        PageSnapshot.store(
            .red, as: id, page: size, pixels: CGSize(width: 900, height: 1_200),
            at: PagePicture(assetID: id, x: 0, y: 0, width: 300, height: 400)
        )
        try inICloud([id], answer: "fails")
        let seen = try await watch(id, model, glass, steps: [(.red, {
            DisplayImageCache.shared.purge()
            glass.width = 240
        })])
        XCTAssertEqual(seen.filter { $0 != .none }, [.red], "the retake is green")
    }

    // MARK: The network comes back

    func testTheGateCountsEveryReturnOnce() {
        let gate = DeferredFetchGate.shared
        var told = 0
        gate.onReturn = { told += 1 }
        let before = gate.returns.count
        func after(_ reading: DeferredFetchGate.Reading) -> Int {
            gate.pretended = reading
            XCTAssertEqual(told, gate.returns.count - before)
            return told
        }
        XCTAssertEqual(after(Self.mobile), 1)
        var charging = Self.mobile
        charging.hasExternalPower = true
        XCTAssertEqual(after(charging), 1, "a charger is no network")
        XCTAssertEqual(after(Self.wifi), 2, "what mobile data may not fetch")
        XCTAssertEqual(after(Self.mobile), 2, "that is less, not more")
        XCTAssertEqual(after(Self.nothing), 2)
        XCTAssertEqual(after(Self.wifi), 3, "one step, though both are new")
    }

    func testAPageThatSaysNotDownloadedAsksWhenTheNetworkIsBack() async throws {
        let id = try photograph(.green)
        let model = model([[id]])
        try inICloud([id], answer: "fails")
        var polls = 0
        let seen = try await PageSnapshot.of(
            Page(id: id, glass: Glass()).environment(model), size: size
        ) { snapshot in
            polls += 1
            if polls == 25 {
                XCTAssertEqual(self.colour(snapshot), .none)
                XCTAssertTrue(MissingPictures.shared.ids.contains(id), "and VoiceOver knows")
                try? self.inICloud([id])
                DeferredFetchGate.shared.pretended = Self.mobile
            }
            return self.colour(snapshot) == .green
        }
        XCTAssertGreaterThanOrEqual(polls, 25)
        XCTAssertEqual(colour(seen), .green)
        XCTAssertFalse(MissingPictures.shared.ids.contains(id))
    }

    func testAClipComesWhenWiFiDoes() async throws {
        let name = UUID().uuidString, id = "\(name)/L0/001"
        _ = try await LivePair.make(
            in: Self.folder.appending(path: "clips"), named: name,
            size: CGSize(width: 360, height: 480), seconds: 1
        )
        try inICloud([id])
        let model = await started([[id]], clips: [id])
        model.keepReady(postID: "post-0", page: 0)
        XCTAssertEqual(model.playback.activeVideoAssetID, id)
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(model.playback.clipHasSound, "only its poster is here")

        DeferredFetchGate.shared.pretended = Self.mobile
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(model.playback.clipHasSound, "a film never comes over mobile data")

        DeferredFetchGate.shared.pretended = Self.wifi
        let hasCome = try await until { model.playback.clipHasSound }
        XCTAssertTrue(hasCome)
    }

    func testNoClipBeginsBehindTheLastPageWhenWiFiComes() async throws {
        let id = "\(UUID().uuidString)/L0/001"
        let model = await started([[id]], clips: [id])
        model.keepReady(postID: "post-0", page: 0)
        model.playback.suspendVideoPlayback()
        DeferredFetchGate.shared.pretended = Self.wifi
        XCTAssertNil(model.playback.activeVideoAssetID)
    }

    func testVoiceOverSaysWhatThePageSays() {
        XCTAssertEqual(PostSpeech.value(page: 0, pages: 1, isMissing: false), "")
        XCTAssertEqual(PostSpeech.value(page: 0, pages: 1, isMissing: true), "Not downloaded")
        XCTAssertEqual(PostSpeech.value(page: 1, pages: 3, isMissing: false), "Page 2 of 3")
        XCTAssertEqual(
            PostSpeech.value(page: 1, pages: 3, isMissing: true), "Page 2 of 3, Not downloaded"
        )
        XCTAssertEqual(
            PostSpeech.value(page: 1, pages: 3, isLoved: true, isMissing: true),
            "Page 2 of 3, Loved, Not downloaded"
        )
    }
}
#endif
