import CoreGraphics
import Foundation
import ReplayCore

/// The words in a picture, from two readers, and never waited for without end.
///
/// The careful one is the one that counts. The quick one reads every picture too:
/// it is the second pair of eyes for somebody's papers, which the careful one can
/// misread, and it stands in where the careful one gives no answer. What may be a card in
/// a script neither of them reads is read a third time, and only for that.
///
/// On some phones a reader neither answers nor fails. One picture waits for it, and
/// the ones after that do without. Later one of them asks again. When neither answers,
/// nobody has looked at the picture, so it waits until one of them does.
actor WordReader {
    typealias Ask = @Sendable (CGImage, TextReader) async throws -> [RecognizedTextLine]
    typealias Look = @Sendable (CGImage) async throws -> PersonalDocument.Likeness

    struct Patience {
        /// The first answer includes loading the model, which takes seconds.
        var first = Duration.seconds(20)
        /// Twenty times what a photograph takes on an iPhone (0.4 seconds).
        var afterwards = Duration.seconds(8)
        /// How long it may take to see whether this may be a card.
        var look = Duration.seconds(20)
        /// How long a silent reader is left alone.
        var again = Duration.seconds(60)
        /// How long a picture waits for one of them when neither answers. A pass that is
        /// silent for two minutes counts as hung.
        var altogether = Duration.seconds(60)
    }

    private struct Memory {
        var firstAsked: ContinuousClock.Instant?
        var hasAnswered = false
        /// One picture is waiting for its first answer.
        var isAwaited = false
        var leftAloneUntil: ContinuousClock.Instant?
        /// Questions it has not come back from.
        var open = 0
        /// How often it has come back from one.
        var returns = 0
    }

    /// Neither reader has looked at the picture: it was not asked, or never came back. That
    /// says nothing about the picture.
    struct NobodyLooked: Error {}

    private enum Answer {
        case words([RecognizedTextLine]), refusal, silence

        var lines: [RecognizedTextLine]? {
            if case .words(let lines) = self { lines } else { nil }
        }

        var isSilence: Bool {
            if case .silence = self { true } else { false }
        }
    }

    private let ask: Ask
    private let mayBeACard: Look
    private let patience: Patience
    private var memories: [TextReader: Memory] = [
        .careful: Memory(), .quick: Memory(), .apart: Memory(), .anyScript: Memory(),
    ]

    /// Both have been silent for longer than a picture waits. Until one of them answers, no
    /// picture waits for them.
    private var hasGivenUp = false
    private var givingUp: Task<Void, Never>?
    /// Pictures that are being read, or wait for it.
    private var waiting = 0
    /// Those of them that are read in any script. That reader stands in one line with the
    /// careful one, and may have to load first.
    private var inAnyScript = 0
    private var turnsOfOthers = 0

    init(
        patience: Patience = Patience(),
        ask: @escaping Ask = { try await $1.words(in: $0) },
        mayBeACard: @escaping Look = { try await TextReader.mayBeACard($0) }
    ) {
        self.patience = patience
        self.ask = ask
        self.mayBeACard = mayBeACard
    }

    /// nil when neither would read it. Throws when neither has looked at it. What may be a
    /// card is as unread while nobody could read it in its script.
    func words(in image: CGImage) async throws -> [RecognizedTextLine]? {
        waiting += 1
        defer {
            waiting -= 1
            // Nobody is silent whom nobody asks.
            if waiting == 0 { stopGivingUp() }
        }
        let first = await answer(from: .careful, about: image)
        let careful = first.lines
        let second = await answer(from: careful == nil ? .apart : .quick, about: image)
        let quick = second.lines
        guard !Task.isCancelled else { return nil }
        if first.isSilence, second.isSilence {
            guard await oneMayAnswerSoon() else { throw NobodyLooked() }
            return try await words(in: image)
        }
        if let quick, PersonalDocument.isWritten(in: quick) {
            return (careful ?? []) + quick
        }
        let read = careful ?? quick?.filter {
            $0.confidence >= RecognizedTextReadings.minimumConfidence
        }
        guard let read, !PersonalDocument.isOnACard(read) else { return read }
        let likeness: PersonalDocument.Likeness
        do { likeness = try await looksForACard(in: image) } catch let nobody as NobodyLooked {
            throw nobody
        } catch { return nil }
        // Behind a careful reader that is stuck this one would be stuck too. A child beside a
        // shelf does not wait for it, which could be for good.
        let isBeside = likeness == .besideOtherThings
        if likeness == .noCard || isBeside && first.isSilence { return read }
        var third = Answer.silence
        if !first.isSilence {
            inAnyScript += 1
            third = await answer(from: .anyScript, about: image)
            inAnyScript -= 1
        }
        guard !Task.isCancelled else { return nil }
        switch third {
        case .words(let words):
            return PersonalDocument.isOnACard(words, besideOtherThings: isBeside)
                ? read + words : read
        // Nobody waits for good beside a shelf. What shows nothing else does.
        case .refusal: return isBeside ? read : nil
        case .silence:
            guard isBeside else { throw NobodyLooked() }
            return read
        }
    }

    /// Asked before the third reader and not by it: most pictures are no card, and what says
    /// so has loaded nothing and says nothing about how long that reader takes.
    private func looksForACard(in image: CGImage) async throws -> PersonalDocument.Likeness {
        let (answers, first) = AsyncStream.makeStream(
            of: Result<PersonalDocument.Likeness, any Error>.self
        )
        let looking = Task {
            do { first.yield(.success(try await mayBeACard(image))) } catch {
                first.yield(.failure(error))
            }
        }
        let clock = Task {
            guard (try? await RunningTime.pass(patience.look)) != nil else { return }
            first.yield(.failure(NobodyLooked()))
        }
        defer {
            looking.cancel()
            clock.cancel()
        }
        for await answer in answers { return try answer.get() }
        throw CancellationError()
    }

    private var bothAreSilent: Bool {
        [.careful, .apart].allSatisfy { memories[$0]?.leftAloneUntil != nil }
    }

    /// False when it was no silence, or has been one for too long.
    private func oneMayAnswerSoon() async -> Bool {
        guard bothAreSilent, !hasGivenUp else { return false }
        if givingUp == nil {
            givingUp = Task {
                try? await RunningTime.pass(patience.altogether)
                guard !Task.isCancelled else { return }
                hasGivenUp = true
                for reader in [TextReader.careful, .apart] {
                    memories[reader]?.leftAloneUntil = .now + patience.again
                }
            }
        }
        try? await Task.sleep(for: .milliseconds(50))
        return true
    }

    /// A reader that is left alone is silent, and so is one that was called off.
    private func answer(from reader: TextReader, about image: CGImage) async -> Answer {
        // Until it has answered once, one picture asks and the others see what comes
        // of it.
        while let memory = memories[reader], memory.isAwaited,
              memory.leftAloneUntil == nil, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard !Task.isCancelled, let limit = limit(for: reader) else { return .silence }
        let answer = await answer(of: reader, about: image, within: limit)
        memories[reader]?.isAwaited = false
        switch answer {
        case .words:
            memories[reader]?.hasAnswered = true
            isBack(reader)
        case .silence:
            memories[reader]?.leftAloneUntil = .now + patience.again
        case .refusal:
            isBack(reader)
        case nil:
            break
        }
        return answer ?? .silence
    }

    private func isBack(_ reader: TextReader) {
        memories[reader]?.leftAloneUntil = nil
        stopGivingUp()
        hasGivenUp = false
    }

    private func stopGivingUp() {
        givingUp?.cancel()
        givingUp = nil
    }

    /// How long this picture waits for the reader, or nil when it does not ask.
    private func limit(for reader: TextReader) -> Duration? {
        guard var memory = memories[reader] else { return nil }
        let now = ContinuousClock.now
        if let until = memory.leftAloneUntil {
            // Where the careful one is silent too, the others wait for this one, and one
            // after another asks it.
            let isWaitedFor = reader == .apart && bothAreSilent && !hasGivenUp
                && !memory.isAwaited
            guard now >= until || isWaitedFor, memory.open < 2 else { return nil }
            // This picture finds out. The others go on without.
            memory.leftAloneUntil = now + patience.again
            if now >= until { memory.firstAsked = now }
        }
        let asked = memory.firstAsked ?? now
        memory.firstAsked = asked
        memory.isAwaited = !memory.hasAnswered || memory.leftAloneUntil != nil
        memories[reader] = memory
        return memory.hasAnswered
            ? patience.afterwards
            : max(patience.afterwards, patience.first - asked.duration(to: now))
    }

    /// Changes when the line it stands in has moved on, and for the careful one as long as
    /// somebody waits for the other one there.
    private func signsOfLife(of reader: TextReader) -> Int {
        func returns(_ reader: TextReader) -> Int { memories[reader]?.returns ?? 0 }
        guard [.careful, .anyScript].contains(reader) else { return returns(reader) }
        let both = returns(.careful) + returns(.anyScript)
        guard reader == .careful else { return both }
        if inAnyScript > 0 { turnsOfOthers += 1 }
        return both + turnsOfOthers
    }

    /// nil when the question was called off.
    private func answer(
        of reader: TextReader, about image: CGImage, within limit: Duration
    ) async -> Answer? {
        let (answers, first) = AsyncStream.makeStream(of: Answer.self)
        memories[reader]?.open += 1
        // The others wait for the first answer, so whoever asked first is in a hurry.
        let isFirst = memories[reader]?.hasAnswered == false
        let asking = Task(priority: isFirst ? .userInitiated : nil) {
            let answer: Answer
            do { answer = .words(try await ask(image, reader)) } catch { answer = .refusal }
            memories[reader]?.open -= 1
            memories[reader]?.returns += 1
            first.yield(answer)
        }
        // It takes one picture after another. While it comes back from those before this
        // one it is not silent, and this one's time begins when its turn has come.
        let clock = Task {
            try? await RunningTime.pass(limit) { await self.signsOfLife(of: reader) }
            first.yield(.silence)
        }
        defer {
            asking.cancel()
            clock.cancel()
        }
        for await answer in answers { return answer }
        return nil
    }
}
