import Foundation
import Testing

@testable import ReplayCore

/// What the last look lets in as a post of one picture or two waits for the end of the feed,
/// through the whole ranking.
@Suite("What is often filler waits") struct FillerWaitsTests {
    private func shot(
        _ id: String, day: Int, hour: Double = 12, favourite: Bool = false
    ) -> InventedDay.Shot {
        InventedDay.Shot(
            id: id, day: day, hour: hour, event: "e\(day)", worth: 0.8, faces: 1,
            favourite: favourite
        )
    }

    @Test func theRankingPutsItInTheLastThird() throws {
        let day = [9.0, 10, 11].map { shot("told-\(Int($0))", day: 0, hour: $0) }
        let lone = (1...4).map { shot("lone-\($0)", day: 21 + 20 * $0) }
        let story = [9.0, 11, 13].map { shot("story-\(Int($0))", day: 150, hour: $0) }
        let heart = shot("heart", day: 180, favourite: true)
        let feed = try InventedDay(isComplete: true, whole: true)
            .posts(of: day, leaving: lone + story + [heart])
        /// How far down the feed somebody meets it, from 0 to 1.
        func depth(_ id: String) -> Double? {
            feed.firstIndex { $0.contains(id) }.map { Double($0) / Double(feed.count) }
        }
        #expect(lone.allSatisfy { (depth($0.id) ?? 0) > 0.55 })
        #expect(story.allSatisfy { (depth($0.id) ?? 1) < 0.5 })
        #expect((depth("heart") ?? 1) < 0.5)
    }
}
