import CoreGraphics
import Foundation
import ReplayCore
import Vision

/// The text readers of Vision. The Mac ingest uses this very file.
///
/// Through the older form of the request, which keeps its readers and works on the
/// thread that asks. The newer form (`RecognizeTextRequest`) builds a careful reader
/// for every picture and takes it apart again, and two pictures that do so in the
/// same moment can end the app inside Apple's code. On a Mac with macOS 26 a few
/// waves of six pictures do. It also keeps a thread of the pool all tasks share
/// waiting for another task of that pool: as many readers at once as the pool has
/// threads, and the whole app stands still for good.
///
/// The older form lets in one picture at a time, whoever asks. Four lanes that wait
/// for it get on more slowly than one, so each reader has a queue of its own.
enum TextReader: Sendable {
    /// The one that counts.
    case careful
    /// Reads worse, in a tenth of the time, and also small writing that the careful
    /// one leaves out, such as the number of a card that lies further away.
    case quick
    /// The quick one through the newer form. A careful reader that never comes back
    /// keeps the older form to itself, and with it the quick one, but not this one.
    case apart
    /// The careful one once more, and this time it finds out the language by itself: the
    /// others read a card in Chinese, Japanese, Korean, Thai or Arabic as a few stray
    /// marks. It is asked only about what may be somebody's card (`mayBeACard`), because it
    /// takes as long as the careful one, and no rule but that for papers was made with it.
    case anyScript

    /// What the quick one is unsure of is among it: a strip of chevrons never reads
    /// well.
    static let minimumConfidence = 0.3

    private static let carefully = DispatchQueue(label: "replay.careful-reader")
    private static let quickly = DispatchQueue(label: "replay.quick-reader")
    private static let inTurn = OneAtATime()

    func words(in image: CGImage) async throws -> [RecognizedTextLine] {
        switch self {
        case .careful, .anyScript:
            return try await Self.read(on: Self.carefully) {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                // What the newer form reads. Every rule about words was made with it.
                request.minimumTextHeight = 1 / 32
                request.automaticallyDetectsLanguage = self == .anyScript
                return try Self.lines(
                    request, in: image,
                    atLeast: RecognizedTextReadings.minimumConfidence
                )
            }
        case .quick:
            return try await Self.read(on: Self.quickly) {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .fast
                request.usesLanguageCorrection = false
                return try Self.lines(
                    request, in: image, atLeast: Self.minimumConfidence
                )
            }
        case .apart:
            return try await Self.inTurn.run {
                var request = RecognizeTextRequest()
                request.recognitionLevel = .fast
                request.usesLanguageCorrection = false
                request.minimumTextHeightFraction = 0
                let found = try await ImageRequestHandler(image).perform(request)
                return Self.lines(
                    found.map { $0.topCandidates(1).first.map { ($0.string, $0.confidence) } },
                    atLeast: Self.minimumConfidence
                )
            }
        }
    }

    /// Finding a face takes a few thousandths of a second, and most pictures have none. Seen
    /// through the newer form, as in the scan: a careful reader that is stuck keeps the
    /// older one to itself.
    static func mayBeACard(_ image: CGImage) async throws -> PersonalDocument.Likeness {
        do {
            let handler = ImageRequestHandler(image)
            let faces = try await handler.perform(DetectFaceRectanglesRequest())
                .map(\.boundingBox)
            guard !faces.isEmpty else { return .noCard }
            return PersonalDocument.mayBeACard(
                faces: faces.map {
                    .init(x: $0.origin.x, y: $0.origin.y, width: $0.width, height: $0.height)
                },
                labels: try await handler.perform(ClassifyImageRequest()).map {
                    SceneLabel($0.identifier, confidence: Double($0.confidence))
                }
            )
        } catch {
            #if targetEnvironment(simulator)
            // Some of them find neither faces nor labels, and could then read nothing.
            return .noCard
            #else
            throw error
            #endif
        }
    }

    private static func read(
        on queue: DispatchQueue,
        _ work: @escaping @Sendable () throws -> [RecognizedTextLine]
    ) async throws -> [RecognizedTextLine] {
        // Behind a reader it runs as such, like the task it is part of.
        let isWaitedFor = Task.currentPriority >= .userInitiated
        return try await withCheckedThrowingContinuation { answer in
            queue.async(qos: isWaitedFor ? .userInitiated : .utility) {
                answer.resume(with: Result { try autoreleasepool { try work() } })
            }
        }
    }

    private static func lines(
        _ request: VNRecognizeTextRequest, in image: CGImage, atLeast confidence: Double
    ) throws -> [RecognizedTextLine] {
        try VNImageRequestHandler(cgImage: image).perform([request])
        return lines(
            (request.results ?? []).map {
                $0.topCandidates(1).first.map { ($0.string, $0.confidence) }
            },
            atLeast: confidence
        )
    }

    /// Which readings are worth keeping. The rest of a long page is not, and neither
    /// is a string that is evidence of nothing.
    private static func lines(
        _ found: [(text: String, confidence: Float)?], atLeast confidence: Double
    ) -> [RecognizedTextLine] {
        found.prefix(RecognizedTextReadings.maximumLinesPerFrame)
            .compactMap(\.self)
            .map {
                RecognizedTextLine(
                    text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines),
                    confidence: Double($0.confidence)
                )
            }
            .filter {
                $0.text.count >= RecognizedTextReadings.minimumCharacters
                    && $0.confidence >= confidence
            }
    }

    /// One after another, in the order they came.
    private actor OneAtATime {
        private var last: Task<Void, Never>?

        func run<Answer: Sendable>(
            _ work: @escaping @Sendable () async throws -> Answer
        ) async throws -> Answer {
            let before = last
            let mine = Task {
                await before?.value
                return try await work()
            }
            last = Task { _ = try? await mine.value }
            return try await mine.value
        }
    }
}
