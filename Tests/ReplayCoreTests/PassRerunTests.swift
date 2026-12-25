import Foundation
import Testing

@testable import ReplayCore

/// What the scan does to a reader who is already in the feed.
@Suite("Rebuilds behind the reader")
struct PassRerunTests {

    /// Every rebuild a scan of this size makes, as the counts it fires at.
    static func rerunPoints(assets: Int) -> [Int] {
        var points: [Int] = []
        var nextRerunAt = PassRerunSchedule.first
        for completed in 1...assets {
            guard PassRerunSchedule.shouldRerun(
                completed: completed, nextRerunAt: nextRerunAt, readerPressure: false
            ) else { continue }
            points.append(completed)
            nextRerunAt = PassRerunSchedule.advanced(
                nextRerunAt: nextRerunAt, completed: completed
            )
        }
        return points
    }

    @Test("a big roll is rebuilt about ten times, a small one at least once")
    func scheduleIsGeometric() {
        let points = Self.rerunPoints(assets: 13_632)
        #expect(points.first == PassRerunSchedule.first)
        #expect((8...12).contains(points.count))
        #expect(Self.rerunPoints(assets: 100_000).count < 18)
        #expect(Self.rerunPoints(assets: 400).count == 1)
    }

    @Test("a reader who outruns the feed still forces a rebuild")
    func readerPressureOutranksEveryBackoff() {
        #expect(PassRerunSchedule.shouldRerun(
            completed: 5_001, nextRerunAt: 9_000, readerPressure: true
        ))
        #expect(!PassRerunSchedule.shouldRerun(
            completed: 5_001, nextRerunAt: 9_000, readerPressure: false
        ))
        // A forced rebuild does not move the appointment it jumped ahead of.
        #expect(PassRerunSchedule.advanced(
            nextRerunAt: 9_000, completed: 5_001
        ) == 9_000)
    }

    @Test("an epoch retirement puts the reader back at the top")
    func retirementResetsTheReader() {
        var state = StreamingRevealState()
        state.isOpen = true
        state.seenDepth = 190
        state.revealedPostIDs = (0..<214).map { "post:\($0)" }
        let after = StreamingRevealPolicy.afterQueueRetirement(state)
        #expect(after?.seenDepth == 0)
        #expect(after?.revealedPostIDs.isEmpty == true)
        // The feed does not close under the reader.
        #expect(after?.isOpen == true)
        // And the evaporation is counted where evaporations are counted.
        #expect(after?.prunedPostCount == 214)
    }
}
