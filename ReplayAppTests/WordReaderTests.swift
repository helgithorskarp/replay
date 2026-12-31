import CoreGraphics
import os
import ReplayCore
import XCTest
@testable import Replay

final class WordReaderTests: XCTestCase {
    private let picture = VisionAdapter.blankPicture()!

    /// What the readers say, and how often the careful one was asked.
    private actor Readers {
        var careful: [String]?
        var quick: [String]?
        /// What it says that finds out the language by itself.
        let anyScript: [String]?
        private(set) var asked = 0
        /// Asked in the way that a stuck careful reader holds up.
        private(set) var askedBehindIt = 0

        init(careful: [String]?, quick: [String]?, anyScript: [String]? = []) {
            self.careful = careful
            self.quick = quick
            self.anyScript = anyScript
        }

        func speakAgain(_ words: [String]) { careful = words }

        /// nil is a reader that neither answers nor fails, whatever it is told.
        func answer(_ reader: TextReader) async -> [RecognizedTextLine] {
            if reader == .careful { asked += 1 }
            if reader == .quick { askedBehindIt += 1 }
            let said = switch reader {
            case .careful: careful
            case .anyScript: anyScript
            case .quick, .apart: quick
            }
            guard let words = said else {
                await Task.detached { try? await Task.sleep(for: .seconds(600)) }.value
                return []
            }
            return words.map { RecognizedTextLine(text: $0, confidence: 1) }
        }
    }

    private func reader(
        _ readers: Readers, again: Duration = .seconds(600),
        mayBeACard: PersonalDocument.Likeness = .noCard
    ) -> WordReader {
        WordReader(patience: .init(
            first: .milliseconds(300), afterwards: .milliseconds(200), again: again
        ), ask: { _, reader in await readers.answer(reader) }, mayBeACard: { _ in mayBeACard })
    }

    func testAReaderThatNeverAnswersHoldsUpOnePicture() async throws {
        let readers = Readers(careful: nil, quick: ["HARBOUR STREET"])
        let reader = reader(readers)
        let start = ContinuousClock.now
        for _ in 0..<50 {
            let words = try await reader.words(in: picture)
            XCTAssertEqual(words?.map(\.text), ["HARBOUR STREET"])
        }
        let asked = await readers.asked
        XCTAssertEqual(asked, 1)
        XCTAssertLessThan(start.duration(to: .now), .seconds(30))
        // Vision lets in one picture at a time. Behind one that never comes out, the
        // quick reader would be as silent as the careful one.
        let askedBehindIt = await readers.askedBehindIt
        XCTAssertEqual(askedBehindIt, 0)
    }

    func testASilentReaderIsAskedAgainLater() async throws {
        let readers = Readers(careful: nil, quick: ["harbour"])
        let reader = reader(readers, again: .milliseconds(400))
        _ = try await reader.words(in: picture)
        await readers.speakAgain(["Harbour Street"])
        try await Task.sleep(for: .milliseconds(500))
        let words = try await reader.words(in: picture)
        XCTAssertEqual(words?.map(\.text), ["Harbour Street"])
    }

    func testPicturesAtOnceAskASilentReaderOnce() async {
        let readers = Readers(careful: nil, quick: ["harbour"])
        let reader = reader(readers)
        let picture = picture
        await withTaskGroup(of: [String]?.self) { group in
            for _ in 0..<8 {
                group.addTask { try? await reader.words(in: picture)?.map(\.text) }
            }
            for await words in group { XCTAssertEqual(words, ["harbour"]) }
        }
        let asked = await readers.asked
        XCTAssertEqual(asked, 1)
    }

    /// All of Vision stands still for a while, and then it reads as before. Nobody has looked
    /// at the pictures that were asked about meanwhile, so none of them is unreadable.
    func testASilenceOfBothReadersCostsNoPicture() async {
        let end = ContinuousClock.now + .seconds(2)
        let reader = WordReader(patience: .init(
            first: .milliseconds(300), afterwards: .milliseconds(200),
            again: .seconds(600), altogether: .seconds(60)
        )) { _, _ in
            await Task.detached { try? await Task.sleep(until: end) }.value
            return [RecognizedTextLine(text: "Harbour Street", confidence: 1)]
        }
        let picture = picture
        await withTaskGroup(of: Int.self) { lanes in
            for _ in 0..<4 {
                lanes.addTask {
                    var unread = 0
                    for _ in 0..<10 where (try? await reader.words(in: picture)) == nil { unread += 1 }
                    return unread
                }
            }
            for await unread in lanes { XCTAssertEqual(unread, 0) }
        }
    }

    /// A refusal is an answer, and nobody asks on and on for another.
    func testAReaderThatRefusesAfterASilenceIsBelieved() async throws {
        struct NotNow: Error {}
        let asked = OSAllocatedUnfairLock(initialState: 0)
        let reader = WordReader(patience: .init(
            first: .milliseconds(300), afterwards: .milliseconds(200),
            again: .seconds(600), altogether: .seconds(60)
        )) { _, reader in
            let isLate = reader == .careful || asked.withLock { $0 += 1; return $0 == 1 }
            if isLate { await Task.detached { try? await Task.sleep(for: .seconds(600)) }.value }
            throw NotNow()
        }
        let start = ContinuousClock.now
        let words = try await reader.words(in: picture)
        XCTAssertNil(words)
        XCTAssertLessThan(start.duration(to: .now), .seconds(5))
        XCTAssertEqual(asked.withLock { $0 }, 2)
    }

    /// Where neither ever answers, nobody waits for each picture.
    func testNobodyWaitsForGoodWhenNeitherReaderAnswers() async {
        let reader = WordReader(patience: .init(
            first: .milliseconds(300), afterwards: .milliseconds(200),
            again: .seconds(600), altogether: .seconds(1)
        )) { _, _ in
            await Task.detached { try? await Task.sleep(for: .seconds(600)) }.value
            return []
        }
        let start = ContinuousClock.now
        for _ in 0..<100 {
            let words = try? await reader.words(in: picture)
            XCTAssertNil(words)
        }
        XCTAssertLessThan(start.duration(to: .now), .seconds(20))
    }

    /// Both were given up, and a minute later one picture after another finds out that they
    /// read again. Those that go on without asking are not unreadable for that.
    func testNobodySaysOfAPictureThatWasNotAskedAboutThatItIsUnreadable() async throws {
        let isStill = OSAllocatedUnfairLock(initialState: true)
        let reader = WordReader(patience: .init(
            first: .milliseconds(200), afterwards: .milliseconds(200),
            again: .milliseconds(600), altogether: .milliseconds(200)
        )) { _, _ in
            let time = Duration.milliseconds(isStill.withLock { $0 } ? 600_000 : 100)
            await Task.detached { try? await Task.sleep(for: time) }.value
            return [RecognizedTextLine(text: "Harbour Street", confidence: 1)]
        }
        let picture = picture
        _ = try? await reader.words(in: picture)
        isStill.withLock { $0 = false }
        try await Task.sleep(for: .milliseconds(700))
        let unreadable = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    do { return try await reader.words(in: picture) == nil } catch { return false }
                }
            }
            return await group.reduce(into: 0) { $0 += $1 ? 1 : 0 }
        }
        XCTAssertEqual(unreadable, 0)
    }

    /// A pass is called off while both are silent, and nobody asks for a while. Whoever does
    /// so next finds them well again.
    func testNobodyIsGivenUpWhileNobodyWaits() async throws {
        let isStill = OSAllocatedUnfairLock(initialState: true)
        let reader = WordReader(patience: .init(
            first: .milliseconds(200), afterwards: .milliseconds(200),
            again: .seconds(600), altogether: .seconds(2)
        )) { _, _ in
            while isStill.withLock({ $0 }) {
                await Task.detached { try? await Task.sleep(for: .milliseconds(20)) }.value
            }
            return [RecognizedTextLine(text: "Harbour Street", confidence: 1)]
        }
        let picture = picture
        let pass = Task { try? await reader.words(in: picture) }
        try await Task.sleep(for: .seconds(1))
        pass.cancel()
        _ = await pass.value
        isStill.withLock { $0 = false }
        try await Task.sleep(for: .seconds(3))
        let words = try? await reader.words(in: picture)
        XCTAssertEqual(words?.map(\.text), ["Harbour Street"])
    }

    /// One picture after another, whoever asks: the last of four waits for the others, and
    /// that is not the reader's silence.
    func testAReaderIsSlowOnlyFromWhenItIsAPicturesTurn() async {
        actor Line {
            var last: Task<Void, Never>?
            func stand(for time: Duration) async {
                let before = last
                let mine = Task.detached {
                    await before?.value
                    try? await Task.sleep(for: time)
                }
                last = mine
                await mine.value
            }
        }
        let line = Line()
        let reader = WordReader(patience: .init(
            first: .seconds(20), afterwards: .seconds(2), again: .seconds(600)
        )) { _, reader in
            if reader == .careful { await line.stand(for: .milliseconds(800)) }
            return [RecognizedTextLine(text: "\(reader)", confidence: 1)]
        }
        let picture = picture
        await withTaskGroup(of: String?.self) { group in
            for _ in 0..<12 {
                group.addTask { try? await reader.words(in: picture)?.first?.text }
            }
            for await words in group { XCTAssertEqual(words, "careful") }
        }
    }

    /// Whoever asked first may be called off, and then nobody hears its answer.
    func testAPictureThatWasCalledOffHoldsUpNobody() async throws {
        let readers = Readers(careful: nil, quick: ["harbour"])
        let reader = reader(readers)
        let picture = picture
        let first = Task { try? await reader.words(in: picture) }
        try await Task.sleep(for: .milliseconds(50))
        first.cancel()
        let start = ContinuousClock.now
        let words = try await reader.words(in: picture)
        XCTAssertEqual(words?.map(\.text), ["harbour"])
        XCTAssertLessThan(start.duration(to: .now), .seconds(10))
    }

    /// The published test number of a card that does not exist.
    func testAPaperIsKnownWhenOnlyTheQuickReaderSawIt() async throws {
        let card = reader(Readers(
            careful: ["EXAMPLE BANK"], quick: ["EXAMPLE", "4111 1111 1111 1111"]
        ))
        let cardWords = try await card.words(in: picture) ?? []
        XCTAssertTrue(PersonalDocument.isWritten(in: cardWords))

        let street = reader(Readers(careful: ["Harbour Street"], quick: ["HARB0UR"]))
        let streetWords = try await street.words(in: picture)
        XCTAssertEqual(streetWords?.map(\.text), ["Harbour Street"])
    }

    /// A drawing of a card of nobody, as Vision reads it with the language given and without.
    func testACardIsKnownInAScriptTheOthersDoNotRead() async throws {
        let id = ["居民身份证", "姓名 李海", "出生1990年3月7日", "住址 幸福路十八号"]
        let card = reader(
            Readers(careful: ["1990 €8"], quick: ["1990"], anyScript: id), mayBeACard: .nothingElse
        )
        let words = try await card.words(in: picture)
        XCTAssertEqual(words?.map(\.text), ["1990 €8"] + id)
        let signals = VisionSignals(
            assetID: "card", aestheticScore: 0.6, recognizedText: words, textReadLongestSide: 1_600
        )
        XCTAssertFalse(ReadBeforeShow.isCleared(signals))

        // Of everything else the words stay those that every other rule was made with.
        let street = reader(Readers(
            careful: ["2024"], quick: ["2024"], anyScript: ["幸福路", "2024年3月7日", "茶", "米"]
        ), mayBeACard: .nothingElse)
        let streetWords = try await street.words(in: picture)
        XCTAssertEqual(streetWords?.map(\.text), ["2024"])
        let noCard = reader(Readers(careful: ["2024"], quick: [], anyScript: nil))
        let ordinaryWords = try await noCard.words(in: picture)
        XCTAssertEqual(ordinaryWords?.map(\.text), ["2024"])
    }

    /// What the others read on it are a few stray marks, and they say nothing of a card.
    func testWhatMayBeACardStaysUnreadWhileNobodyCanReadIt() async throws {
        struct NotNow: Error {}
        let refusing = WordReader(ask: { _, reader in
            if reader == .anyScript { throw NotNow() }
            return [RecognizedTextLine(text: "1990 €8", confidence: 1)]
        }, mayBeACard: { _ in .nothingElse })
        let words = try await refusing.words(in: picture)
        XCTAssertNil(words)

        // Asked as the app asks: twice, and the second time the first question still stands.
        for readers in [
            Readers(careful: ["1990 €8"], quick: ["1990"], anyScript: nil),
            Readers(careful: nil, quick: ["1990"], anyScript: nil),
        ] {
            let app = VisionAdapter(reader: reader(readers, mayBeACard: .nothingElse))
            do {
                let words = try await app.readWords(in: picture)
                XCTFail("shown with \(words?.map(\.text) ?? [])")
            } catch {}
        }
    }

    /// The day somebody passed their test stands on the sign beside them. And a child beside a
    /// shelf is shown on a phone where one of the readers never answers.
    func testPeopleBesideASignOrAShelfAreShown() async throws {
        let sign = ["海辺自動車学校", "運転免許証", "合格おめでとう", "2024年7月4日"]
        let id = ["運転免許証", "昭和63年7月4日生", "第123456789012号", "海野 花子"]
        for (written, words) in [(sign, ["2024"]), (id, ["2024"] + id)] {
            let reader = reader(
                Readers(careful: ["2024"], quick: [], anyScript: written),
                mayBeACard: .besideOtherThings
            )
            let read = try await reader.words(in: picture)
            XCTAssertEqual(read?.map(\.text), words)
        }
        let stuck = reader(
            Readers(careful: nil, quick: ["BOOKS"], anyScript: nil), mayBeACard: .besideOtherThings
        )
        let halfStuck = reader(
            Readers(careful: ["BOOKS"], quick: [], anyScript: nil), mayBeACard: .besideOtherThings
        )
        struct NotNow: Error {}
        let refusing = WordReader(ask: { _, reader in
            if reader == .anyScript { throw NotNow() }
            return [RecognizedTextLine(text: "BOOKS", confidence: 1)]
        }, mayBeACard: { _ in .besideOtherThings })
        for reader in [stuck, halfStuck, refusing] {
            for _ in 0..<2 {
                let read = try await reader.words(in: picture)
                XCTAssertEqual(read?.map(\.text), ["BOOKS"])
            }
        }
    }

    /// Pictures that are no card come first, for longer than a reader may take to load. They
    /// load nothing, and the first card has the whole of that time.
    func testTheFirstCardMayWaitUntilItsReaderIsLoaded() async throws {
        let id = ["居民身份证", "出生1990年3月7日"].map {
            RecognizedTextLine(text: $0, confidence: 1)
        }
        let small = picture.width / 2
        let noCard = try XCTUnwrap(
            picture.cropping(to: CGRect(x: 0, y: 0, width: small, height: small))
        )
        let reader = WordReader(patience: .init(
            first: .seconds(4), afterwards: .milliseconds(400), again: .seconds(600)
        ), ask: { image, reader in
            guard reader == .anyScript else { return [] }
            if image.width == small { return [] }
            await Task.detached { try? await Task.sleep(for: .milliseconds(1_500)) }.value
            return id
        }, mayBeACard: { $0.width != small ? .nothingElse : .noCard })
        _ = try await reader.words(in: noCard)
        try await Task.sleep(for: .seconds(4))
        _ = try await reader.words(in: noCard)
        let words = try await reader.words(in: picture)
        XCTAssertEqual(words, id)
    }

    /// The two stand in one line. While a card waits for its reader to load, nobody takes the
    /// careful one for silent and does with the words of the quick one, which would stay.
    func testOrdinaryPicturesKeepTheirCarefulWordsWhileACardIsRead() async throws {
        actor Line {
            var last: Task<Void, Never>?
            func stand(for time: Duration) async {
                let before = last
                let mine = Task.detached {
                    await before?.value
                    try? await Task.sleep(for: time)
                }
                last = mine
                await mine.value
            }
        }
        let line = Line(), picture = picture
        let small = picture.width / 2
        let card = try XCTUnwrap(
            picture.cropping(to: CGRect(x: 0, y: 0, width: small, height: small))
        )
        let reader = WordReader(patience: .init(
            first: .seconds(6), afterwards: .milliseconds(500), again: .seconds(600)
        ), ask: { _, reader in
            if reader == .careful { await line.stand(for: .milliseconds(20)) }
            if reader == .anyScript { await line.stand(for: .seconds(2)) }
            return [RecognizedTextLine(text: "\(reader)", confidence: 1)]
        }, mayBeACard: { $0.width == small ? .nothingElse : .noCard })
        _ = try await reader.words(in: picture)
        async let ofTheCard = reader.words(in: card)
        try await Task.sleep(for: .milliseconds(300))
        await withTaskGroup(of: String?.self) { group in
            for _ in 0..<8 {
                group.addTask { try? await reader.words(in: picture)?.first?.text }
            }
            for await words in group { XCTAssertEqual(words, "careful") }
        }
        _ = try await ofTheCard
    }

    /// Black on black loads nothing.
    func testThereAreWordsInThePictureThatLoadsTheReader() async throws {
        let picture = try XCTUnwrap(VisionAdapter.pictureOfWords())
        guard let words = try? await TextReader.careful.words(in: picture)
        else { throw XCTSkip("Vision reads nothing on this simulator") }
        XCTAssertFalse(words.isEmpty)
    }

    /// Asked for real, in waves: that is how two careful readers met, built and taken
    /// apart in the same moment, and the app was gone. And more at once than the pool
    /// of all tasks has threads, which must not keep each other waiting for good.
    func testManyReadersAtOnceAllAnswer() async throws {
        let picture = try XCTUnwrap(VisionAdapter.pictureOfWords())
        let all = expectation(description: "every reader came back")
        Task {
            for reader in [TextReader.careful, .quick, .apart] {
                for _ in 0..<2 {
                    await withTaskGroup(of: Void.self) { group in
                        for _ in 0..<12 {
                            group.addTask { _ = try? await reader.words(in: picture) }
                        }
                    }
                }
            }
            all.fulfill()
        }
        await fulfillment(of: [all], timeout: 180)
    }

    /// The careful reader is at work on many pictures, and the one that stands in for
    /// it does not wait for them.
    func testTheReaderApartDoesNotWaitForTheCarefulOne() async throws {
        let picture = try XCTUnwrap(VisionAdapter.pictureOfWords())
        guard (try? await TextReader.careful.words(in: picture)) != nil,
              (try? await TextReader.apart.words(in: picture)) != nil
        else { throw XCTSkip("Vision reads nothing on this simulator") }
        let queue = Task {
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<12 {
                    group.addTask { _ = try? await TextReader.careful.words(in: picture) }
                }
            }
            return ContinuousClock.now
        }
        try await Task.sleep(for: .milliseconds(100))
        _ = try? await TextReader.apart.words(in: picture)
        let came = ContinuousClock.now
        let lastCareful = await queue.value
        XCTAssertLessThan(came, lastCareful)
    }
}
