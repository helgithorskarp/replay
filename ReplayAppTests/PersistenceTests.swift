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

    /// Photographs read again are in the file again. Nobody loses theirs over it: with
    /// access to ten of them, the others may be allowed again tomorrow.
    func testAFatFileIsWrittenAgainWithEveryPhotographOnce() async throws {
        _ = try await launch(photos)
        let whole = try Data(contentsOf: vectorsURL)
        _ = try await launch(photos)
        XCTAssertEqual(try size(of: vectorsURL), whole.count, "nothing to gain yet")
        try (whole + whole + whole).write(to: vectorsURL)
        let again = try await launch(Array(photos.prefix(10)))
        XCTAssertEqual(again, [])
        XCTAssertEqual(try size(of: vectorsURL), whole.count)
        let read = await AppPersistence(root: root).loadEmbeddings()
        XCTAssertEqual(Set(read.vectors.keys), Set(photos))
    }

    // MARK: Deleted photographs

    private var platesURL: URL { root.appending(path: GreyPlate.sidecarName) }

    /// Forty photographs read, and the feed made of them finished.
    private func finishAFeed(at end: Date = Date(timeIntervalSince1970: 1_000)) async throws {
        let persistence = AppPersistence(root: root, library: { nil })
        for id in photos {
            try await persistence.appendEmbedding(assetID: id, vector: vector(id))
            try await persistence.appendPlate(
                assetID: id, plate: GreyPlate(encoded: Data(repeating: 7, count: 40))
            )
        }
        try await persistence.save(finished(at: end))
    }

    private func finished(at end: Date) -> PersistedReplayState {
        var state = stateWithChoices()
        state.checkpoint.lastCompletedAt = end
        return state
    }

    /// The photographs the two files speak of, byte for byte.
    private func inTheFiles() throws -> [Set<String>] {
        try [vectorsURL, platesURL].map { url in
            let data = try Data(contentsOf: url)
            return Set(photos.filter { id in
                data.range(of: Data([UInt8(id.utf8.count), 0]) + Data(id.utf8)) != nil
            })
        }
    }

    func testADeletedPhotographIsGoneAfterTheNextStart() async throws {
        try await finishAFeed()
        for url in [vectorsURL, platesURL] {
            try Data(contentsOf: url).write(to: url.appendingPathExtension("unreadable"))
        }
        let left = Set(photos.dropFirst())
        let next = AppPersistence(root: root, quiet: .zero, library: { left })
        _ = try await next.load()
        await next.takingOut?.value
        XCTAssertEqual(try inTheFiles(), [left, left])
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains {
            $0.hasSuffix(".unreadable") || $0.hasSuffix(".next")
        })
        let vectors = await next.loadEmbeddings().vectors
        XCTAssertEqual(vectors["photo-7"], FeaturePrint(vector("photo-7")))
        // What is read later goes behind it as ever.
        try await next.appendEmbedding(assetID: "photo-0", vector: vector("photo-0"))
        let again = await next.loadEmbeddings().vectors
        XCTAssertEqual(Set(again.keys), Set(photos))
    }

    func testADeletedPhotographIsGoneAfterTheNextPass() async throws {
        try await finishAFeed()
        let library = Library(Set(photos))
        let app = AppPersistence(root: root, quiet: .zero, library: { await library.all })
        _ = try await app.load()
        await app.takingOut?.value
        await library.delete("photo-3")
        try await app.save(finished(at: Date(timeIntervalSince1970: 2_000)))
        await app.takingOut?.value
        let left = Set(photos).subtracting(["photo-3"])
        XCTAssertEqual(try inTheFiles(), [left, left])
    }

    /// Access to some photographs, an answer nobody got, or a feed still being made.
    func testNothingIsTakenOutWhileTheLibraryIsNotKnown() async throws {
        try await finishAFeed()
        let limited = AppPersistence(root: root, quiet: .zero, library: { nil })
        _ = try await limited.load()
        await limited.takingOut?.value
        XCTAssertEqual(try inTheFiles(), [Set(photos), Set(photos)])

        try await limited.save(stateWithChoices())
        let making = AppPersistence(root: root, quiet: .zero, library: { ["photo-1"] })
        _ = try await making.load()
        let task = await making.takingOut
        XCTAssertNil(task)
    }

    /// A library that answers with nothing may only be out of reach. Once the index has let go
    /// of the last photograph nothing of them stays.
    func testTheCopiesGoWithTheLastPhotograph() async throws {
        try await finishAFeed()
        let app = AppPersistence(root: root, quiet: .zero, library: { [] })
        var state = finished(at: Date(timeIntervalSince1970: 2_000))
        state.assets = [AssetRecord(stableID: photos[0], creationDate: .now)]
        try await app.save(state)
        await app.takingOut?.value
        XCTAssertEqual(try inTheFiles(), [Set(photos), Set(photos)])

        state.assets = []
        state.checkpoint.lastCompletedAt = Date(timeIntervalSince1970: 3_000)
        try await app.save(state)
        await app.takingOut?.value
        XCTAssertEqual(try inTheFiles(), [[], []])
    }

    func testNothingIsWrittenWhileSomebodyScrolls() async throws {
        try await finishAFeed()
        let before = try [vectorsURL, platesURL].map { try Data(contentsOf: $0) }
        let left = Set(photos.dropFirst())
        let finger = Finger()
        let next = AppPersistence(
            root: root, quiet: .milliseconds(1), somebodyScrolls: { finger.isDown }, library: { left }
        )
        _ = try await next.load()
        while finger.asked < 20 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(try [vectorsURL, platesURL].map { try Data(contentsOf: $0) }, before)
        finger.isDown = false
        await next.takingOut?.value
        XCTAssertEqual(try inTheFiles(), [left, left])
    }

    func testWhatCouldNotBeTakenOutIsTriedAgain() async throws {
        try await finishAFeed()
        let left = Set(photos.dropFirst())
        let next = AppPersistence(root: root, quiet: .zero, library: { left })
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        let state = try await next.load()
        await next.takingOut?.value
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        XCTAssertEqual(try inTheFiles(), [Set(photos), Set(photos)])
        try await next.save(state)
        await next.takingOut?.value
        XCTAssertEqual(try inTheFiles(), [left, left])
    }

    /// A feed is made from prints that still lie in the file. Whatever happens to
    /// the file meanwhile, they stay what they were.
    func testPrintsInUseOutliveTheirFile() async throws {
        _ = try await launch(photos)
        let few = Set(photos.prefix(3))
        let persistence = AppPersistence(root: root, quiet: .zero, library: { few })
        let held = await persistence.loadEmbeddings().vectors
        func untouched() -> Bool {
            photos.allSatisfy { held[$0] == FeaturePrint(vector($0)) }
        }
        for at in 0..<20 {
            try await persistence.appendEmbedding(assetID: "new-\(at)", vector: vector("new"))
        }
        XCTAssertTrue(untouched(), "after more were written behind them")
        try await persistence.save(finished(at: .now))
        await persistence.takingOut?.value
        let left = await persistence.loadEmbeddings().vectors
        XCTAssertEqual(Set(left.keys), few)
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

    /// What the head of a file said about its clock is not asked again, so it has to be
    /// there after a kill.
    func testTheClockOfAFileIsThereAfterAKill() async throws {
        let persistence = AppPersistence(root: root)
        var state = stateWithChoices()
        state.assets = [AssetRecord(stableID: "a", creationDate: .now)]
        try await persistence.save(state)
        try await persistence.appendVisionCheckpoint(
            assetID: "a", signal: nil, cropHint: nil, failureReason: nil,
            hasCameraMake: true, origin: .scanned, clock: 540
        )
        try await persistence.saveReader(ReaderPart(of: state))
        let next = try await AppPersistence(root: root).load()
        XCTAssertEqual(next.assets.first?.headerClock, 540)
        XCTAssertEqual(next.assets.first?.sourceHints, [.scanned], "nor that a scanner signed it")
    }

    /// That a chat app edited it came with the library, that no camera signed it with the
    /// file. Both are there at the next start, and nothing else of the index has changed.
    func testWhatWasPutOnTopIsKnownAfterAKill() async throws {
        let persistence = AppPersistence(root: root)
        var state = stateWithChoices()
        state.assets = ["a", "b"].map { AssetRecord(stableID: $0, creationDate: .now) }
        state.assets[0].wasEditedInAChatApp = true
        try await persistence.save(state)
        for id in ["a", "b"] {
            try await persistence.appendVisionCheckpoint(
                assetID: id, signal: nil, cropHint: nil, failureReason: nil, hasCameraMake: false
            )
        }
        try await persistence.saveReader(ReaderPart(of: state))
        let next = try await AppPersistence(root: root).load()
        XCTAssertEqual(next.assets.map(\.wasEditedInAChatApp), [true, nil])
        XCTAssertEqual(next.assets.map(\.provenance.statesAcquisition), [true, false])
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

    // MARK: Two files, one truth

    /// The app with eight posts, the third of them hidden if so wanted.
    private func eight(hiding: Bool, finished: Bool) -> PersistedReplayState {
        var state = PersistedReplayState()
        state.feedState.queue = (1...8).map { post("p\($0)") }
        state.feedState.rulesEpoch = 3
        if finished {
            state.checkpoint.lastCompletedAt = Date(timeIntervalSince1970: 5)
        } else {
            var reveal = StreamingRevealState()
            reveal.isOpen = true
            reveal.revealedPostIDs = state.feedState.queue.map(\.id)
            state.feedState.streamingReveal = reveal
        }
        if hiding { hide(in: &state) }
        return state
    }

    private func hide(in state: inout PersistedReplayState) {
        let third = state.feedState.queue.remove(at: 2)
        state.feedState.streamingReveal?.revealedPostIDs.removeAll { $0 == third.id }
        state.preferences.hiddenPostIDs = [third.id]
        state.feedState.readerChoices.hide(
            HiddenChoice(post: third, hiddenAt: Date(timeIntervalSince1970: 1), isStory: true)
        )
    }

    private func showAgain(in state: inout PersistedReplayState) {
        let third = state.feedState.readerChoices.hidden.removeFirst().post
        state.preferences.hiddenPostIDs = []
        state.feedState.insert(third, after: "p2")
    }

    /// Saves `change` on a phone where, from the `step`th on, nothing can be made or moved,
    /// with or without room for the index and for the small file, and starts the app again.
    private func afterAFullDisk(
        from old: PersistedReplayState, _ change: (inout PersistedReplayState) -> Void,
        check: (PersistedReplayState, _ smallFileFits: Bool, String) -> Void
    ) async throws {
        for step in 0...8 {
            for indexFits in [true, false] {
                for smallFileFits in [true, false] {
                    try? FileManager.default.removeItem(at: root)
                    try await AppPersistence(root: root).save(old)
                    nonisolated(unsafe) let disk = FullDisk()
                    let app = AppPersistence(fileManager: disk, root: root, library: { nil })
                    var state = try await app.load()
                    change(&state)
                    // A folder in the place of the file that is written first.
                    let blocked = [
                        indexFits ? nil : "index-v1.next.json", smallFileFits ? nil : "reader-v1.next.json",
                    ].compactMap { $0 }.map { root.appending(path: $0) }
                    for url in blocked {
                        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    }
                    disk.stepsLeft = step
                    disk.keeps = Set(blocked.map(\.path))
                    try? await app.save(state)
                    try? await app.saveReader(ReaderPart(of: state))
                    for url in blocked { try? FileManager.default.removeItem(at: url) }
                    check(
                        try await AppPersistence(root: root, library: { nil }).load(), smallFileFits,
                        "step \(step), index \(indexFits), small file \(smallFileFits)"
                    )
                }
            }
        }
    }

    func testAFeedThatWasThereIsShownWhateverOfItsEndCouldBeSaved() async throws {
        try await afterAFullDisk(from: eight(hiding: false, finished: false)) { state in
            state.checkpoint.lastCompletedAt = Date(timeIntervalSince1970: 5)
            state.feedState.streamingReveal = nil
        } check: { state, _, when in
            XCTAssertEqual(state.feedState.queue.count, 8, when)
            XCTAssertTrue(
                state.checkpoint.lastCompletedAt != nil
                    || state.feedState.streamingReveal?.isOpen == true, when
            )
        }
    }

    func testAPostShownAgainIsInTheFeedOrStillHidden() async throws {
        for finished in [true, false] {
            try await afterAFullDisk(from: eight(hiding: true, finished: finished)) { state in
                showAgain(in: &state)
            } check: { state, _, when in
                let isThere = state.feedState.queue.map(\.id) == (1...8).map { "p\($0)" }
                let isHidden = state.feedState.readerChoices.hidden.map(\.id) == ["p3"]
                XCTAssertNotEqual(isThere, isHidden, when)
                XCTAssertEqual(state.feedState.queue.count, isThere ? 8 : 7, when)
                if let reveal = state.feedState.streamingReveal {
                    XCTAssertEqual(reveal.revealedPostIDs, state.feedState.queue.map(\.id), when)
                }
            }
        }
    }

    func testAPostHiddenOnAFullPhoneIsHiddenOrStillThere() async throws {
        try await afterAFullDisk(from: eight(hiding: false, finished: true)) { state in
            hide(in: &state)
        } check: { state, _, when in
            let isThere = state.feedState.queue.contains { $0.id == "p3" }
            let isHidden = state.feedState.readerChoices.hidden.map(\.id) == ["p3"]
            XCTAssertTrue(isThere || isHidden, when)
        }
    }

    /// Hidden, shown again and hidden again with room for the small file only, over
    /// several starts, and once the index is saved the small file lets go of the post.
    func testAPostShownAgainStaysOverSeveralStarts() async throws {
        try await AppPersistence(root: root).save(eight(hiding: true, finished: true))
        func app() -> AppPersistence { AppPersistence(root: root, library: { nil }) }
        var state = try await app().load()
        showAgain(in: &state)
        for _ in 0..<3 {
            let next = app()
            _ = try await next.load()
            try await next.saveReader(ReaderPart(of: state))
            state = try await app().load()
            XCTAssertEqual(state.feedState.queue.map(\.id), (1...8).map { "p\($0)" })
            XCTAssertTrue(state.feedState.readerChoices.hidden.isEmpty)
        }
        let last = app()
        _ = try await last.load()
        try await last.save(state)
        XCTAssertFalse(String(decoding: try Data(contentsOf: readerURL), as: UTF8.self)
            .contains("candidate-p3"))
        // Arranged without it later, it is not put back.
        state.feedState.queue.removeAll { $0.id == "p3" }
        try await last.save(state)
        let after = try await app().load()
        XCTAssertEqual(after.feedState.queue.count, 7)
    }

    /// Hidden while the last step of the write failed, and shown again before the next.
    func testAChoiceTakenBackIsNotOverruledByAHalfWrittenOne() async throws {
        nonisolated(unsafe) let disk = FullDisk()
        let app = AppPersistence(fileManager: disk, root: root, library: { nil })
        let shown = eight(hiding: false, finished: true)
        try await app.save(shown)
        disk.stepsLeft = 1
        try? await app.saveReader(ReaderPart(of: eight(hiding: true, finished: true)))
        disk.stepsLeft = .max
        try await app.saveReader(ReaderPart(of: shown))
        let next = try await AppPersistence(root: root).load()
        XCTAssertTrue(next.feedState.readerChoices.hidden.isEmpty)
        XCTAssertEqual(next.feedState.queue.count, 8)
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

private actor Library {
    private(set) var all: Set<String>
    init(_ all: Set<String>) { self.all = all }
    func delete(_ id: String) { all.remove(id) }
}

private final class Finger: @unchecked Sendable {
    private let lock = NSLock()
    private var down = true, times = 0
    var isDown: Bool {
        get { lock.withLock { times += 1; return down } }
        set { lock.withLock { down = newValue } }
    }
    var asked: Int { lock.withLock { times } }
}

/// A disk on which so many files can still be moved or folders made, and no more.
private final class FullDisk: FileManager {
    var stepsLeft = Int.max
    /// What nothing can take away.
    var keeps: Set<String> = []

    private func step() throws {
        guard stepsLeft > 0 else { throw POSIXError(.ENOSPC) }
        stepsLeft -= 1
    }

    override func moveItem(at source: URL, to target: URL) throws {
        try step()
        try super.moveItem(at: source, to: target)
    }

    override func createDirectory(
        at url: URL, withIntermediateDirectories: Bool, attributes: [FileAttributeKey: Any]? = nil
    ) throws {
        try step()
        try super.createDirectory(
            at: url, withIntermediateDirectories: withIntermediateDirectories, attributes: attributes
        )
    }

    override func removeItem(at url: URL) throws {
        guard !keeps.contains(url.path) else { throw POSIXError(.ENOSPC) }
        try super.removeItem(at: url)
    }
}
#endif
