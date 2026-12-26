import CoreGraphics
import Foundation
import ReplayCore
import Vision

/// The words in a picture, from two readers, and never waited for without end.
///
/// The careful one is the one that counts. The quick one reads every picture too:
/// it is the second pair of eyes for somebody's papers, which the careful one can
/// misread, and it stands in where the careful one gives no answer.
///
/// On some phones a reader neither answers nor fails. One picture waits for it, and
/// the ones after that do without. Later one of them asks again.
actor WordReader {
    enum Reader { case careful, quick }
    typealias Ask = @Sendable (CGImage, Reader) async throws -> [RecognizedTextLine]

    struct Patience {
        /// The first answer includes loading the model, which takes seconds.
        var first = Duration.seconds(20)
        /// Twenty times what a photograph takes on an iPhone (0.4 seconds).
        var afterwards = Duration.seconds(8)
        /// How long a silent reader is left alone.
        var again = Duration.seconds(60)
    }

    private struct Memory {
        var firstAsked: ContinuousClock.Instant?
        var hasAnswered = false
        /// One picture is waiting for its first answer.
        var isAwaited = false
        var leftAloneUntil: ContinuousClock.Instant?
        /// Questions it has not come back from. Each keeps a thread.
        var open = 0
    }

    private enum Answer { case words([RecognizedTextLine]), refusal, silence }

    private let ask: Ask
    private let patience: Patience
    private var memories: [Reader: Memory] = [.careful: Memory(), .quick: Memory()]

    init(patience: Patience = Patience(), ask: @escaping Ask = WordReader.vision) {
        self.patience = patience
        self.ask = ask
    }

    /// nil when neither would read it.
    func words(in image: CGImage) async -> [RecognizedTextLine]? {
        let careful = await words(in: image, from: .careful)
        let quick = await words(in: image, from: .quick)
        guard !Task.isCancelled else { return nil }
        if let quick, PersonalDocument.isWritten(in: quick) {
            return (careful ?? []) + quick
        }
        return careful ?? quick?.filter {
            $0.confidence >= RecognizedTextReadings.minimumConfidence
        }
    }

    private func words(
        in image: CGImage, from reader: Reader
    ) async -> [RecognizedTextLine]? {
        // Until it has answered once, one picture asks and the others see what comes
        // of it. Each that asks keeps a thread of the pool all tasks share, and as
        // many silent questions as it has threads would stop the whole app, the clock
        // that ends the waiting among it.
        while let memory = memories[reader], memory.isAwaited,
              memory.leftAloneUntil == nil, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard !Task.isCancelled, let limit = limit(for: reader) else { return nil }
        let answer = await answer(of: reader, about: image, within: limit)
        memories[reader]?.isAwaited = false
        switch answer {
        case .words(let lines):
            memories[reader]?.hasAnswered = true
            memories[reader]?.leftAloneUntil = nil
            return lines
        case .silence:
            memories[reader]?.leftAloneUntil = .now + patience.again
            return nil
        case .refusal, nil:
            return nil
        }
    }

    /// How long this picture waits for the reader, or nil when it does not ask.
    private func limit(for reader: Reader) -> Duration? {
        guard var memory = memories[reader] else { return nil }
        let now = ContinuousClock.now
        if let until = memory.leftAloneUntil {
            guard now >= until, memory.open < 2 else { return nil }
            // This picture finds out. The others go on without.
            memory.leftAloneUntil = now + patience.again
            memory.firstAsked = now
        }
        let asked = memory.firstAsked ?? now
        memory.firstAsked = asked
        memory.isAwaited = !memory.hasAnswered
        memories[reader] = memory
        return memory.hasAnswered
            ? patience.afterwards
            : max(patience.afterwards, patience.first - asked.duration(to: now))
    }

    /// nil when the question was called off.
    private func answer(
        of reader: Reader, about image: CGImage, within limit: Duration
    ) async -> Answer? {
        let (answers, first) = AsyncStream.makeStream(of: Answer.self)
        memories[reader]?.open += 1
        // The others wait for the first answer, so whoever asked first is in a hurry.
        let isFirst = memories[reader]?.hasAnswered == false
        let asking = Task(priority: isFirst ? .userInitiated : nil) {
            let answer: Answer
            do { answer = .words(try await ask(image, reader)) } catch { answer = .refusal }
            memories[reader]?.open -= 1
            first.yield(answer)
        }
        // In steps: iOS can stop the app in between, and that is not the reader's
        // silence.
        let clock = Task {
            for _ in 0..<10 { try? await Task.sleep(for: limit / 10) }
            first.yield(.silence)
        }
        defer {
            asking.cancel()
            clock.cancel()
        }
        for await answer in answers { return answer }
        return nil
    }

    static let vision: Ask = { image, reader in
        switch reader {
        case .careful:
            var request = RecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            return lines(from: try await ImageRequestHandler(image).perform(request))
        case .quick:
            return try await QuickReader.words(in: image)
        }
    }

    /// Which readings are worth keeping.
    private static func lines(
        from observations: [RecognizedTextObservation]
    ) -> [RecognizedTextLine] {
        var lines: [RecognizedTextLine] = []
        // The rest of a longer page is not stored. The Mac ingest reads the same
        // constant.
        for observation in observations.prefix(RecognizedTextReadings.maximumLinesPerFrame) {
            guard let candidate = observation.topCandidates(1).first else {
                continue
            }
            let text = candidate.string
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // Below half confidence the string is not evidence of anything
            // even as corroboration, and storing it only grows the checkpoint.
            guard text.count >= RecognizedTextReadings.minimumCharacters,
                  Double(candidate.confidence)
                    >= RecognizedTextReadings.minimumConfidence else { continue }
            lines.append(
                RecognizedTextLine(
                    text: text, confidence: Double(candidate.confidence)
                )
            )
        }
        return lines
    }
}
