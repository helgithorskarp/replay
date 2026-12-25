import CoreGraphics
import Foundation
import ReplayCore
import Vision

/// The quick text reader: it reads worse than the careful one, in a fraction of
/// the time. The Mac ingest uses this very file.
///
/// One picture at a time, on a thread of its own, and through the older form of the
/// request. The newer form keeps a thread of the pool all tasks share waiting for
/// another task of that pool. As many readers at once as the pool has threads, and
/// the whole app stands still for good (seen on a Mac with macOS 26). The older form
/// also reads small writing that the newer one leaves out, such as the number of a
/// card that lies further away.
enum QuickReader {
    private static let thread = DispatchQueue(
        label: "replay.quick-reader", qos: .userInitiated
    )

    /// What it is unsure of is among it: a strip of chevrons never reads well.
    static let minimumConfidence = 0.3

    static func words(in image: CGImage) async throws -> [RecognizedTextLine] {
        try await withCheckedThrowingContinuation { answer in
            thread.async {
                answer.resume(with: Result { try autoreleasepool { try read(image) } })
            }
        }
    }

    private static func read(_ image: CGImage) throws -> [RecognizedTextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? [])
            .prefix(RecognizedTextReadings.maximumLinesPerFrame)
            .compactMap { $0.topCandidates(1).first }
            .map {
                RecognizedTextLine(
                    text: $0.string.trimmingCharacters(in: .whitespacesAndNewlines),
                    confidence: Double($0.confidence)
                )
            }
            .filter {
                $0.text.count >= RecognizedTextReadings.minimumCharacters
                    && $0.confidence >= minimumConfidence
            }
    }
}
