#if DEBUG
import ReplayCore
import XCTest
@testable import Replay

/// Nothing the phone has read, and nothing the reader chose, is lost to a full
/// disk, a kill or a damaged file.
final class PersistenceTests: XCTestCase {
    private var root = URL(filePath: "/")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "persistence-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private var vectorsURL: URL { root.appending(path: "embeddings-v1.bin") }
    private let photos = (0..<40).map { "photo-\($0)" }

    private func size(of url: URL) throws -> Int {
        try Data(contentsOf: url).count
    }

    /// One launch as the app makes it: read the file, read again whatever has
    /// no vector, and put it back.
    private func launch(_ wanted: [String]) async throws -> Set<String> {
        let persistence = AppPersistence(root: root)
        let sidecar = await persistence.loadEmbeddings(wanted: Set(wanted))
        let again = ScanStateGuard.vectorsToReadAgain(
            scored: wanted,
            hasVector: { sidecar.vectors[$0] != nil },
            sidecarCouldNotBeRead: sidecar.couldNotBeRead
        )
        for id in again.sorted() {
            try await persistence.appendEmbedding(assetID: id, vector: vector(id))
        }
        try await persistence.save(PersistedReplayState())
        return again
    }

    private func vector(_ id: String) -> [Float] {
        (0..<16).map { Float($0) + Float(id.count) }
    }

    func testAFileTornInARecordIsReadAgainOnceAndNeverAfter() async throws {
        let first = try await launch(photos)
        XCTAssertEqual(first.count, photos.count)
        let whole = try size(of: vectorsURL)

        // The power went in the middle of the twenty-first record.
        let handle = try FileHandle(forWritingTo: vectorsURL)
        try handle.truncate(atOffset: UInt64(whole / 2 + 5))
        try handle.close()

        let second = try await launch(photos)
        XCTAssertGreaterThan(second.count, 0)
        XCTAssertLessThan(second.count, photos.count, "whole records are kept")
        let third = try await launch(photos)
        XCTAssertEqual(third, [])
        XCTAssertEqual(try size(of: vectorsURL), whole, "and the file did not grow")

        let read = await AppPersistence(root: root).loadEmbeddings()
        XCTAssertEqual(read.vectors["photo-39"], FeaturePrint(vector("photo-39")))
    }

    /// A phone that already carries the damage: good records behind a torn one.
    func testRecordsBuriedBehindATornOneAreReadAgainOnce() async throws {
        _ = try await launch(photos)
        var data = try Data(contentsOf: vectorsURL)
        let half = data.count / 2 + 5
        data = data.prefix(half) + data
        try data.write(to: vectorsURL)

        _ = try await launch(photos)
        let after = try await launch(photos)
        XCTAssertEqual(after, [])
    }

    func testAFileOfRubbishIsStartedOver() async throws {
        try Data(repeating: 0xFF, count: 3_000).write(to: vectorsURL)
        let first = try await launch(photos)
        XCTAssertEqual(first.count, photos.count)
        let second = try await launch(photos)
        XCTAssertEqual(second, [])
    }

    func testAFatFileIsWrittenAgainWithoutTheRest() async throws {
        _ = try await launch(photos)
        let whole = try size(of: vectorsURL)
        let kept = Array(photos.prefix(10))
        _ = try await launch(photos)
        XCTAssertEqual(try size(of: vectorsURL), whole, "nothing to gain yet")
        let again = try await launch(kept)
        XCTAssertEqual(again, [])
        XCTAssertLessThan(try size(of: vectorsURL), whole / 3)
        let read = await AppPersistence(root: root).loadEmbeddings()
        XCTAssertEqual(Set(read.vectors.keys), Set(kept))
    }

    /// A feed is made from prints that still lie in the file. Whatever happens to
    /// the file meanwhile, they stay what they were.
    func testPrintsInUseOutliveTheirFile() async throws {
        _ = try await launch(photos)
        let persistence = AppPersistence(root: root)
        let held = await persistence.loadEmbeddings().vectors
        func untouched() -> Bool {
            photos.allSatisfy { held[$0] == FeaturePrint(vector($0)) }
        }
        for at in 0..<20 {
            try await persistence.appendEmbedding(assetID: "new-\(at)", vector: vector("new"))
        }
        XCTAssertTrue(untouched(), "after more were written behind them")
        _ = await persistence.loadEmbeddings(wanted: Set(photos.prefix(3)))
        XCTAssertTrue(untouched(), "after the file was written again without most of them")
        _ = await persistence.wipeAllState()
        XCTAssertTrue(untouched(), "after everything was started over")
    }

    func testAFileThatDoesNotOpenAsksForNothingAndIsNotTouched() async throws {
        _ = try await launch(photos)
        let whole = try size(of: vectorsURL)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000], ofItemAtPath: vectorsURL.path
        )
        let locked = await AppPersistence(root: root).loadEmbeddings()
        XCTAssertTrue(locked.couldNotBeRead)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: vectorsURL.path
        )
        XCTAssertEqual(try size(of: vectorsURL), whole)
        let again = try await launch(photos)
        XCTAssertEqual(again, [])
    }

    /// Zeros in the place of a file that went away would hide everything
    /// written behind them.
    func testAFileTakenAwayStartsAgainFromNothing() async throws {
        let persistence = AppPersistence(root: root)
        _ = await persistence.loadEmbeddings()
        for id in photos.prefix(8) {
            try await persistence.appendEmbedding(assetID: id, vector: vector(id))
        }
        try FileManager.default.removeItem(at: vectorsURL)
        for id in photos.suffix(8) {
            try await persistence.appendEmbedding(assetID: id, vector: vector(id))
        }
        let read = await AppPersistence(root: root).loadEmbeddings()
        XCTAssertEqual(Set(read.vectors.keys), Set(photos.suffix(8)))
    }

    /// A kill in the middle of a line of the journal costs that line only.
    func testAHalfWrittenJournalLineDoesNotSwallowTheNext() async throws {
        let journal = root.appending(path: "vision-checkpoint-v1.jsonl")
        func note(_ ids: ArraySlice<String>, with persistence: AppPersistence) async throws {
            for id in ids {
                try await persistence.appendVisionCheckpoint(
                    assetID: id, signal: nil, cropHint: nil, failureReason: "x"
                )
            }
        }
        try await note(photos[0..<4], with: AppPersistence(root: root))
        let half = try Data(contentsOf: journal).dropLast(6)
        try half.write(to: journal)

        let again = AppPersistence(root: root)
        let first = try await again.load()
        XCTAssertEqual(first.checkpoint.scoredAssetIDs, Set(photos[0..<3]))
        try await note(photos[4..<8], with: again)
        let last = try await AppPersistence(root: root).load()
        XCTAssertEqual(last.checkpoint.scoredAssetIDs, Set(photos[0..<3] + photos[4..<8]))
    }

    /// A full iPhone and a whole library: the tries have to thin out.
    func testAWriteThatKeepsFailingIsTriedLessAndLessOften() {
        var batch = WriteBatch(size: 4)
        var tries = 0
        for waiting in 1...15_000 where batch.isDue(waiting) {
            tries += 1
            batch.failed(with: waiting)
        }
        XCTAssertLessThan(tries, 15)
        batch.landed()
        XCTAssertTrue(batch.isDue(4))
        XCTAssertFalse(batch.isDue(3))
    }

    // MARK: What the reader chose

    private var indexURL: URL { root.appending(path: "index-v1.json") }
    private var readerURL: URL { root.appending(path: "reader-v1.json") }
    private var earlierURL: URL { root.appending(path: "reader-v1.earlier.json") }

    private func post(_ id: String) -> PostSpec {
        PostSpec(
            id: id, archetype: .heroShot, orderedAssetIDs: ["asset-\(id)"],
            cropRects: [:], headline: "Kitchen", subhead: "May 2, 2024",
            trackID: "track", seed: 1,
            provenance: PostProvenance(
                lens: .hero, clusterID: "cluster-\(id)", candidateID: "candidate-\(id)"
            ),
            cohesionScore: 1
        )
    }

    private func stateWithChoices() -> PersistedReplayState {
        var state = PersistedReplayState()
        state.feedState.queue = [post("one"), post("two")]
        state.feedState.likedPostIDs = ["one"]
        state.feedState.hiddenAssetIDs = ["asset-hidden"]
        state.feedState.excludedDateRanges = [
            DateRange(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 9))
        ]
        state.feedState.lastShownPositions = ["asset-one": 0]
        state.feedState.rulesEpoch = 3
        var reveal = StreamingRevealState()
        reveal.isOpen = true
        reveal.seenDepth = 1
        state.feedState.streamingReveal = reveal
        state.preferences.isMuted = true
        state.preferences.onboardingComplete = true
        state.preferences.hiddenPostIDs = ["gone"]
        return state
    }

    private func assertChoicesSurvive(
        _ state: PersistedReplayState, line: UInt = #line
    ) {
        let kept = stateWithChoices()
        XCTAssertEqual(state.feedState.likedPostIDs, kept.feedState.likedPostIDs, line: line)
        XCTAssertEqual(state.feedState.hiddenAssetIDs, kept.feedState.hiddenAssetIDs, line: line)
        XCTAssertEqual(
            state.feedState.excludedDateRanges, kept.feedState.excludedDateRanges, line: line
        )
        XCTAssertEqual(state.preferences, kept.preferences, line: line)
    }

    func testChoicesOutliveAnIndexThatCannotBeRead() async throws {
        try await AppPersistence(root: root).save(stateWithChoices())
        try Data("not an index".utf8).write(to: indexURL)
        let state = try await AppPersistence(root: root).load()
        assertChoicesSurvive(state)
        XCTAssertTrue(state.feedState.queue.isEmpty)
        XCTAssertNil(state.feedState.streamingReveal, "it described posts that are gone")
    }

    func testAPageTurnWritesOnlyTheSmallFile() async throws {
        let persistence = AppPersistence(root: root)
        var state = stateWithChoices()
        try await persistence.save(state)
        let index = try Data(contentsOf: indexURL)
        state.feedState.streamingReveal?.seenDepth = 2
        state.feedState.likedPostIDs.insert("two")
        try await persistence.saveReader(ReaderPart(of: state))
        XCTAssertEqual(try Data(contentsOf: indexURL), index)
        XCTAssertFalse(String(decoding: try Data(contentsOf: readerURL), as: UTF8.self)
            .contains("candidate-one"), "no post is written with it")

        let next = try await AppPersistence(root: root).load()
        XCTAssertEqual(next.feedState.streamingReveal?.seenDepth, 2)
        XCTAssertEqual(next.feedState.likedPostIDs, ["one", "two"])
        XCTAssertEqual(next.feedState.queue.map(\.id), ["one", "two"])
        XCTAssertEqual(next.feedState.rulesEpoch, 3)
    }

    /// Somebody quick is on a page the moment it has been read, and the app is
    /// gone before enough others were read to fill a batch.
    func testThePageSomebodyIsOnHasBeenReadAfterAKill() async throws {
        let persistence = AppPersistence(root: root)
        let state = stateWithChoices()
        try await persistence.save(state)
        try await persistence.appendVisionCheckpoint(
            assetID: "just-read", signal: nil, cropHint: nil, failureReason: "read"
        )
        try await persistence.saveReader(ReaderPart(of: state))
        let next = try await AppPersistence(root: root).load()
        XCTAssertEqual(next.ioFailureReasons["just-read"], "read")
        XCTAssertTrue(next.checkpoint.scoredAssetIDs.contains("just-read"))
    }

    /// An index from before the file existed.
    func testTheFirstLaunchMovesTheChoicesOver() async throws {
        try await AppPersistence(root: root).save(stateWithChoices())
        var old = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? [String: Any]
        )
        old["generation"] = nil
        try JSONSerialization.data(withJSONObject: old).write(to: indexURL)
        try FileManager.default.removeItem(at: readerURL)

        assertChoicesSurvive(try await AppPersistence(root: root).load())
        try FileManager.default.removeItem(at: indexURL)
        assertChoicesSurvive(try await AppPersistence(root: root).load())
    }

    func testADamagedFileFallsBackToTheOneBeforeIt() async throws {
        let persistence = AppPersistence(root: root)
        var state = stateWithChoices()
        try await persistence.save(state)
        state.feedState.likedPostIDs.insert("two")
        try await persistence.saveReader(ReaderPart(of: state))
        try Data(contentsOf: readerURL).prefix(40).write(to: readerURL)
        try FileManager.default.removeItem(at: indexURL)

        let again = AppPersistence(root: root)
        let recovered = try await again.load()
        assertChoicesSurvive(recovered)
        // The damaged copy must not become the good one at the next write.
        try await again.saveReader(ReaderPart(of: recovered))
        try Data("{".utf8).write(to: readerURL)
        assertChoicesSurvive(try await AppPersistence(root: root).load())
    }

    /// A kill at each step between two writes leaves a whole copy.
    func testAKillBetweenTheStepsOfAWriteLosesNothing() async throws {
        let persistence = AppPersistence(root: root)
        try await persistence.save(stateWithChoices())
        try FileManager.default.removeItem(at: indexURL)
        let nextURL = root.appending(path: "reader-v1.next.json")
        try FileManager.default.moveItem(at: readerURL, to: nextURL)
        assertChoicesSurvive(try await AppPersistence(root: root).load())
        try FileManager.default.moveItem(at: nextURL, to: earlierURL)
        assertChoicesSurvive(try await AppPersistence(root: root).load())
    }

    func testAnIndexSavedAfterTheSmallFileWins() async throws {
        let persistence = AppPersistence(root: root)
        var state = stateWithChoices()
        try await persistence.save(state)
        let stale = try Data(contentsOf: readerURL)
        state.feedState.likedPostIDs = ["one", "two"]
        try await persistence.save(state)
        try stale.write(to: readerURL)
        let next = try await AppPersistence(root: root).load()
        XCTAssertEqual(next.feedState.likedPostIDs, ["one", "two"])
    }

    /// The feed opened, the small file said so, and the app was gone before the
    /// posts were on disk. The next launch has to make them again.
    func testAFeedThatNeverReachedTheIndexIsNotTakenForOpen() async throws {
        let persistence = AppPersistence(root: root)
        try await persistence.save(PersistedReplayState())
        try await persistence.saveReader(ReaderPart(of: stateWithChoices()))
        let next = try await AppPersistence(root: root).load()
        assertChoicesSurvive(next)
        XCTAssertTrue(next.feedState.queue.isEmpty)
        XCTAssertNotEqual(next.feedState.streamingReveal?.isOpen, true)
    }

    /// No room for tens of megabytes is not no room for a heart.
    func testAHeartIsKeptWhenTheIndexCannotBeWritten() async throws {
        // A folder where the index belongs: every write to it fails.
        try FileManager.default.createDirectory(at: indexURL, withIntermediateDirectories: true)
        do {
            try await AppPersistence(root: root).save(stateWithChoices())
            XCTFail("the index cannot have been written")
        } catch {}
        try FileManager.default.removeItem(at: indexURL)
        assertChoicesSurvive(try await AppPersistence(root: root).load())
    }

    /// Valid JSON that is not a reader's part must not read as "nothing chosen".
    func testAFileWithoutTheChoicesIsNotTakenForAnEmptyOne() async throws {
        let persistence = AppPersistence(root: root)
        try await persistence.save(stateWithChoices())
        var more = stateWithChoices()
        more.feedState.likedPostIDs.insert("two")
        try await persistence.saveReader(ReaderPart(of: more))
        try Data(#"{"generation":9}"#.utf8).write(to: readerURL)
        assertChoicesSurvive(try await AppPersistence(root: root).load())
    }

    func testOneBadEntryCostsOneEntry() async throws {
        try await AppPersistence(root: root).save(stateWithChoices())
        var file = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: readerURL)) as? [String: Any]
        )
        var feed = try XCTUnwrap(file["feedState"] as? [String: Any])
        feed["likedPostIDs"] = ["one", 7]
        let ranges = try XCTUnwrap(feed["excludedDateRanges"] as? [Any])
        feed["excludedDateRanges"] = ["nonsense"] + ranges
        file["feedState"] = feed
        var preferences = try XCTUnwrap(file["preferences"] as? [String: Any])
        preferences["namedPlaces"] = "nowhere"
        file["preferences"] = preferences
        try JSONSerialization.data(withJSONObject: file).write(to: readerURL)
        assertChoicesSurvive(try await AppPersistence(root: root).load())
    }

    func testOnlyTheChoicesGoIntoTheBackup() async throws {
        let persistence = AppPersistence(root: root)
        try await persistence.appendVisionCheckpoint(
            assetID: "a", signal: nil, cropHint: nil, failureReason: "x"
        )
        for id in photos {
            try await persistence.appendEmbedding(assetID: id, vector: vector(id))
            try await persistence.appendVisionCheckpoint(
                assetID: id, signal: nil, cropHint: nil, failureReason: "x"
            )
        }
        let journal = root.appending(path: "vision-checkpoint-v1.jsonl")
        func isLeftOut(_ url: URL) throws -> Bool? {
            var url = url
            url.removeAllCachedResourceValues()
            return try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        }
        XCTAssertEqual(try isLeftOut(journal), true)
        for _ in 0..<2 {
            try await persistence.save(stateWithChoices())
            XCTAssertEqual(try isLeftOut(indexURL), true)
        }
        XCTAssertEqual(try isLeftOut(vectorsURL), true)
        XCTAssertEqual(try isLeftOut(readerURL), false)
    }

    func testStartingOverLeavesNothing() async throws {
        let persistence = AppPersistence(root: root)
        try await persistence.save(stateWithChoices())
        _ = await persistence.wipeAllState()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        // And the next save finds its feet without it.
        try await persistence.save(stateWithChoices())
        try await persistence.appendEmbedding(assetID: "a", vector: [1, 2])
        let next = AppPersistence(root: root)
        let restored = try await next.load()
        XCTAssertEqual(restored.feedState.likedPostIDs, stateWithChoices().feedState.likedPostIDs)
    }
}
#endif
