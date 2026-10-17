import Foundation
import Testing
@testable import ReplayCore

/// Synthetic observations verify the union of text rectangles and OCR readings.
@Suite
struct TextEvidenceUnionTests {
    private func signals(
        textRegionCount: Int?,
        read: [(String, Double)]?
    ) -> VisionSignals {
        VisionSignals(
            assetID: "asset",
            aestheticScore: 0.5,
            textRegionCount: textRegionCount,
            recognizedText: read.map {
                $0.map { RecognizedTextLine(text: $0.0, confidence: $0.1) }
            },
            textReadLongestSide: 512
        )
    }

    @Test
    func aReadingWithoutRectanglesIsStillEvidence() {
        #expect(
            signals(
                textRegionCount: 0,
                read: [("NORTHHAVEN", 1.0), ("GARDEN", 1.0)]
            ).hasTextEvidence
        )
        #expect(
            signals(
                textRegionCount: 0,
                read: [("Cobalt", 1.0), ("Studio", 1.0), ("DESK", 1.0)]
            ).hasTextEvidence
        )
        #expect(
            signals(
                textRegionCount: 0,
                read: [("00000042", 1.0), ("Example Price", 0.5), ("$12.34", 1.0)]
            ).hasTextEvidence
        )
    }

    @Test
    func rectanglesWithoutAReadingAreStillEvidence() {
        #expect(signals(textRegionCount: 4, read: nil).hasTextEvidence)
        #expect(signals(textRegionCount: 4, read: []).hasTextEvidence)
    }

    @Test
    func aFrameWithNeitherIsNotEvidence() {
        #expect(!signals(textRegionCount: 0, read: nil).hasTextEvidence)
        #expect(!signals(textRegionCount: 0, read: []).hasTextEvidence)
    }

    @Test
    func unknownIsNotEvidence() {
        #expect(!signals(textRegionCount: nil, read: nil).hasTextEvidence)
        #expect(signals(textRegionCount: nil, read: [("DEMO", 1.0)]).hasTextEvidence)
    }

    @Test
    func droppingTheReadingHalfLosesIndependentEvidence() {
        var roll: [VisionSignals] = []
        roll += (0..<40).map { _ in signals(textRegionCount: 0, read: nil) }
        roll += (0..<30).map { _ in
            signals(textRegionCount: 0, read: [("DEMO", 1.0)])
        }
        roll += (0..<50).map { _ in signals(textRegionCount: 3, read: nil) }

        let union = roll.filter(\.hasTextEvidence).count
        let rectanglesOnly = roll.filter { ($0.textRegionCount ?? 0) > 0 }.count
        #expect(union == 80)
        #expect(rectanglesOnly == 50)
        #expect(union - rectanglesOnly == 30)
    }
}
