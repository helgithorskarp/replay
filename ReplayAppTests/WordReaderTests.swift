import CoreGraphics
import ReplayCore
import XCTest
@testable import Replay

final class WordReaderTests: XCTestCase {
    private let picture = VisionAdapter.blankPicture()!

    /// What the two readers say, and how often the careful one was asked.
    private actor Readers {
        var careful: [String]?
        var quick: [String]?
        private(set) var asked = 0

        init(careful: [String]?, quick: [String]?) {
            self.careful = careful
            self.quick = quick
        }

        func speakAgain(_ words: [String]) { careful = words }

        /// nil is a reader that neither answers nor fails, whatever it is told.
        func answer(_ reader: WordReader.Reader) async -> [RecognizedTextLine] {
            if reader == .careful { asked += 1 }
            guard let words = reader == .careful ? careful : quick else {
                await Task.detached { try? await Task.sleep(for: .seconds(600)) }.value
                return []
            }
            return words.map { RecognizedTextLine(text: $0, confidence: 1) }
        }
    }

    private func reader(
        _ readers: Readers, again: Duration = .seconds(600)
    ) -> WordReader {
        WordReader(patience: .init(
            first: .milliseconds(300), afterwards: .milliseconds(200), again: again
        )) { _, reader in await readers.answer(reader) }
    }

    func testAReaderThatNeverAnswersHoldsUpOnePicture() async {
        let readers = Readers(careful: nil, quick: ["HARBOUR STREET"])
        let reader = reader(readers)
        let start = ContinuousClock.now
        for _ in 0..<50 {
            let words = await reader.words(in: picture)
            XCTAssertEqual(words?.map(\.text), ["HARBOUR STREET"])
        }
        let asked = await readers.asked
        XCTAssertEqual(asked, 1)
        XCTAssertLessThan(start.duration(to: .now), .seconds(30))
    }

    func testASilentReaderIsAskedAgainLater() async throws {
        let readers = Readers(careful: nil, quick: ["harbour"])
        let reader = reader(readers, again: .milliseconds(400))
        _ = await reader.words(in: picture)
        await readers.speakAgain(["Harbour Street"])
        try await Task.sleep(for: .milliseconds(500))
        let words = await reader.words(in: picture)
        XCTAssertEqual(words?.map(\.text), ["Harbour Street"])
    }

    /// A reader that is silent keeps its thread. Asked by as many pictures at once
    /// as a phone has threads for tasks, it would stop every task of the app.
    func testPicturesAtOnceAskASilentReaderOnce() async {
        let readers = Readers(careful: nil, quick: ["harbour"])
        let reader = reader(readers)
        let picture = picture
        await withTaskGroup(of: [String]?.self) { group in
            for _ in 0..<8 {
                group.addTask { await reader.words(in: picture)?.map(\.text) }
            }
            for await words in group { XCTAssertEqual(words, ["harbour"]) }
        }
        let asked = await readers.asked
        XCTAssertEqual(asked, 1)
    }

    /// Whoever asked first may be called off, and then nobody hears its answer.
    func testAPictureThatWasCalledOffHoldsUpNobody() async throws {
        let readers = Readers(careful: nil, quick: ["harbour"])
        let reader = reader(readers)
        let picture = picture
        let first = Task { await reader.words(in: picture) }
        try await Task.sleep(for: .milliseconds(50))
        first.cancel()
        let start = ContinuousClock.now
        let words = await reader.words(in: picture)
        XCTAssertEqual(words?.map(\.text), ["harbour"])
        XCTAssertLessThan(start.duration(to: .now), .seconds(10))
    }

    /// The published test number of a card that does not exist.
    func testAPaperIsKnownWhenOnlyTheQuickReaderSawIt() async {
        let card = reader(Readers(
            careful: ["EXAMPLE BANK"], quick: ["EXAMPLE", "4111 1111 1111 1111"]
        ))
        let cardWords = await card.words(in: picture) ?? []
        XCTAssertTrue(PersonalDocument.isWritten(in: cardWords))

        let street = reader(Readers(careful: ["Harbour Street"], quick: ["HARB0UR"]))
        let streetWords = await street.words(in: picture)
        XCTAssertEqual(streetWords?.map(\.text), ["Harbour Street"])
    }

    /// Black on black loads nothing.
    func testThereAreWordsInThePictureThatLoadsTheReader() async throws {
        let picture = try XCTUnwrap(VisionAdapter.pictureOfWords())
        guard let words = try? await QuickReader.words(in: picture)
        else { throw XCTSkip("Vision reads nothing on this simulator") }
        XCTAssertFalse(words.isEmpty)
    }

    /// Asked for real, many at once: more readers than the shared pool has threads
    /// must not keep each other waiting for good.
    func testManyQuickReadersAtOnceAllAnswer() async {
        let picture = picture
        let all = expectation(description: "every reader came back")
        Task {
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<40 {
                    group.addTask { _ = try? await QuickReader.words(in: picture) }
                }
            }
            all.fulfill()
        }
        await fulfillment(of: [all], timeout: 120)
    }
}
