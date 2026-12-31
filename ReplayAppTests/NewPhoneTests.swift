#if DEBUG
import ReplayCore
import XCTest
@testable import Replay

/// A new iPhone with the backup of the old one: the reader's file comes along, the index
/// does not, and Photos gives every photograph another identifier.
@MainActor
final class NewPhoneTests: XCTestCase {
    private var root: URL!
    private var readerURL: URL { root.appending(path: "reader-v1.json") }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "NewPhoneTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func library(on phone: String) -> [AssetRecord] {
        (0..<12).map {
            AssetRecord(
                stableID: "\(phone)-\($0)",
                creationDate: Date(timeIntervalSince1970: 1_700_000_000.217 + Double($0) * 40),
                mediaType: .photo, pixelWidth: 4_032, pixelHeight: 3_024
            )
        }
    }

    private func post(_ id: String, _ numbers: [Int]) -> PostSpec {
        PostSpec(
            id: id, archetype: .photoDump, orderedAssetIDs: numbers.map { "old-\($0)" },
            cropRects: [:], headline: "A place", subhead: "A day", trackID: "track", seed: 1,
            provenance: PostProvenance(lens: .outing, clusterID: "c-\(id)", candidateID: id),
            cohesionScore: 1
        )
    }

    private func model(_ state: PersistedReplayState) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        model.replacePersistedStateForTesting(state)
        addTeardownBlock { @MainActor in
            model.pendingSaveTask?.cancel()
            model.refillTask?.cancel()
        }
        return model
    }

    /// What the old iPhone wrote: two loved posts, one hidden post, and photographs never
    /// to be shown.
    private func oldPhone() async throws -> AppModel {
        var state = PersistedReplayState()
        state.assets = library(on: "old")
        state.checkpoint.lastCompletedAt = .now
        state.feedState.queue = [
            post("a", [0, 1, 2]), post("b", [3, 4]), post("c", [5, 6]), post("d", [7, 8]), post("e", [9]),
        ]
        let old = model(state)
        old.toggleLike(old.persisted.feedState.queue[0])
        old.toggleLike(old.persisted.feedState.queue[1])
        old.hide(post: old.persisted.feedState.queue[2])
        old.neverShowMedia(in: old.persisted.feedState.queue[2])
        XCTAssertTrue(old.persisted.feedState.readerChoices.marks.isEmpty, "no reading since")
        try await AppPersistence(root: root, library: { nil })
            .saveReader(ReaderPart(of: old.persisted))
        return old
    }

    private func movedOver() async throws -> AppModel {
        let state = try await AppPersistence(root: root, library: { nil }).load()
        XCTAssertTrue(state.assets.isEmpty)
        return model(state)
    }

    func testHeartsAndHiddenThingsComeAlong() async throws {
        let old = try await oldPhone()
        XCTAssertEqual(old.lovedPosts.map(\.id), ["b", "a"])
        let new = try await movedOver()
        await new.reconcile(with: library(on: "new"))

        XCTAssertEqual(new.lovedPosts.map(\.id), ["b", "a"])
        XCTAssertEqual(new.lovedPosts.map(\.orderedAssetIDs), [["new-3", "new-4"], ["new-0", "new-1", "new-2"]])
        XCTAssertEqual(new.hiddenItems.map(\.assetIDs), [["new-7", "new-8"], ["new-5", "new-6"]])
        XCTAssertEqual(new.hiddenItems.map(\.isStory), [false, true])
        XCTAssertTrue(new.persisted.feedState.hiddenAssetIDs.isSuperset(of: ["new-7", "new-8"]))
        XCTAssertTrue(
            new.persisted.feedState.readerChoices.mostlyRepeatsAHiddenStory(["new-5", "new-6"])
        )

        // Shown again they are shown, whenever the library is read next.
        try XCTUnwrap(new.hiddenItems.first).assetIDs.forEach { XCTAssertNotNil(new.assetsByStableID[$0]) }
        new.showAgain(new.hiddenItems[0])
        await new.reconcile(with: library(on: "new"))
        XCTAssertTrue(new.persisted.feedState.hiddenAssetIDs.isEmpty)
        XCTAssertEqual(new.hiddenItems.map(\.isStory), [true])
    }

    /// One of two photographs that are never to be shown is there and is shown again. Nobody
    /// was asked about the other, and it is hidden when it arrives.
    func testTheOneThatArrivesLaterIsStillHidden() async throws {
        _ = try await oldPhone()
        let new = try await movedOver()
        let whole = library(on: "new")
        await new.reconcile(with: whole.filter { $0.stableID != "new-8" })
        XCTAssertEqual(new.hiddenItems.map(\.assetIDs), [["new-7"], ["new-5", "new-6"]])
        new.showAgain(new.hiddenItems[0])
        await new.reconcile(with: whole)
        XCTAssertFalse(new.persisted.feedState.hiddenAssetIDs.contains("new-7"))
        XCTAssertTrue(new.persisted.feedState.hiddenAssetIDs.contains("new-8"))
        XCTAssertEqual(new.hiddenItems.filter { !$0.isStory }.map(\.assetIDs), [["new-8"]])
    }

    /// The photographs come down over hours. Whenever some are there to be arranged, the
    /// hidden ones among them are known.
    func testTheyComeAlongWhenTheLibraryArrivesInThreeParts() async throws {
        _ = try await oldPhone()
        var new = try await movedOver()
        let whole = library(on: "new")
        for part in [Array(whole[0..<4]), Array(whole[0..<8]), whole] {
            await new.reconcile(with: part)
            let here = Set(part.map(\.stableID))
            XCTAssertEqual(
                new.persisted.feedState.hiddenAssetIDs.intersection(here),
                here.intersection(["new-7", "new-8"])
            )
            // Closed and opened again in between, with the index of this iPhone.
            let persistence = AppPersistence(root: root, library: { nil })
            _ = try await persistence.load()
            try await persistence.save(new.persisted)
            new = model(try await AppPersistence(root: root, library: { nil }).load())
        }
        XCTAssertEqual(new.lovedPosts.map(\.orderedAssetIDs), [["new-3", "new-4"], ["new-0", "new-1", "new-2"]])
        XCTAssertEqual(new.hiddenItems.map(\.assetIDs), [["new-7", "new-8"], ["new-5", "new-6"]])
    }

    /// Only what somebody has looked at has other takes. Before the first feed is arranged the
    /// app looks at what is never to be shown, and it still is in no plan.
    func testWhatIsNeverToBeShownIsLookedAtBeforeAFeedIsMade() async throws {
        _ = try await oldPhone()
        let new = try await movedOver()
        await new.reconcile(with: library(on: "new"))
        XCTAssertTrue(new.persisted.checkpoint.scoredAssetIDs.isEmpty)
        let plan = await new.chapterPlan(limit: 100)
        XCTAssertEqual(plan.frames.count, 10)
        XCTAssertTrue(Set(plan.frames).isDisjoint(with: ["new-7", "new-8"]))

        _ = await new.rebuiltFeed(readingThrough: 0, passGen: new.passGeneration)
        XCTAssertEqual(new.persisted.checkpoint.scoredAssetIDs, ["new-7", "new-8"])

        // It is nothing to choose a feed from, and joins none when it comes out of iCloud.
        var state = new.persisted
        for id in ["new-1", "new-7"] {
            state.signals[id] = VisionSignals(assetID: id, aestheticScore: 0.5)
        }
        state.ioFailureReasons = [
            "new-2": AppModel.deferredFetchReason, "new-8": AppModel.deferredFetchReason,
        ]
        new.replacePersistedStateForTesting(state)
        XCTAssertEqual(new.offeredAndLookedAt, 1)
        XCTAssertEqual(new.deferredAssetCount, 1)
    }

    /// Whoever has hearts from an earlier version gets the marks with the first thing that
    /// is written, and a mark of nothing else.
    func testHeartsFromAnEarlierVersionGetTheirMarks() async throws {
        let old = try await oldPhone()
        var file = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: readerURL)) as? [String: Any]
        )
        func marks() throws -> Set<String> {
            let file = try JSONSerialization.jsonObject(with: Data(contentsOf: readerURL)) as? [String: Any]
            let choices = (file?["feedState"] as? [String: Any])?["readerChoices"] as? [String: Any]
            return Set((choices?["marks"] as? [String: Any] ?? [:]).keys)
        }
        let all = Set((0..<9).map { "old-\($0)" })
        XCTAssertEqual(try marks(), all)

        try await AppPersistence(root: root, library: { nil }).save(old.persisted)
        var feed = try XCTUnwrap(file["feedState"] as? [String: Any])
        var choices = try XCTUnwrap(feed["readerChoices"] as? [String: Any])
        choices["marks"] = nil
        feed["readerChoices"] = choices
        file["feedState"] = feed
        file["generation"] = 9
        try JSONSerialization.data(withJSONObject: file).write(to: readerURL)
        XCTAssertEqual(try marks(), [])
        let updated = AppPersistence(root: root, library: { nil })
        var state = try await updated.load()
        try await updated.saveReader(ReaderPart(of: state))
        XCTAssertEqual(try marks(), all)

        // A heart taken back takes its marks along.
        state.feedState.readerChoices.unlove(state.feedState.readerChoices.loved[0].post)
        try await updated.saveReader(ReaderPart(of: state))
        XCTAssertEqual(try marks(), all.subtracting(["old-3", "old-4"]))
    }
}
#endif
