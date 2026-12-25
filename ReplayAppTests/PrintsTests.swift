#if DEBUG
import ReplayCore
import XCTest
@testable import Replay

/// The prints are in memory while a feed is made and not a moment longer, and
/// what is let go of can always be read again.
@MainActor
final class PrintsTests: XCTestCase {
    private func model(completed: Bool) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        if completed { state.checkpoint.lastCompletedAt = .now }
        model.replacePersistedStateForTesting(state)
        model.fullEmbeddings = ["a": [1], "b": [2]]
        model.embeddingLoad = Task {}
        return model
    }

    func testAFinishedFeedLetsGo() {
        let model = model(completed: true)
        model.letGoOfPrints()
        XCTAssertTrue(model.fullEmbeddings.isEmpty)
        XCTAssertNil(model.embeddingLoad, "the next rebuild reads them again")
    }

    func testWhoeverStillNeedsThemKeepsThem() {
        let holds: [(AppModel) -> Void] = [
            { $0.rebuildsRunning = 1 },
            { $0.pendingIndexReason = .libraryChange },
            { $0.passLaunchInFlight = .libraryChange },
            { $0.storageIsFull = true },
        ]
        for (number, hold) in holds.enumerated() {
            let model = model(completed: true)
            hold(model)
            model.letGoOfPrints()
            XCTAssertEqual(model.fullEmbeddings.count, 2, "\(number)")
        }
        let first = model(completed: false)
        first.letGoOfPrints()
        XCTAssertEqual(first.fullEmbeddings.count, 2, "the first scan is not over")
    }

    func testAVectorStillWaitingIsWrittenBeforeTheyAreReadAgain() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "prints-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let persistence = AppPersistence(root: root)
        for number in 0..<11 {
            try await persistence.appendEmbedding(assetID: "photo-\(number)", vector: [1, 2])
        }
        let all = await persistence.loadEmbeddings()
        XCTAssertEqual(all.vectors.count, 11)
        let few = await persistence.loadEmbeddings(only: ["photo-10", "unknown"])
        XCTAssertEqual(few.vectors, ["photo-10": [1, 2]])
    }
}
#endif
