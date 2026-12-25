import Foundation
import Testing

@testable import ReplayCore

@Suite("Which events hold these photographs")
struct MembershipIndexTests {
    @Test("The index answers exactly what walking every list answers, in the same order")
    func sameAsTheWalk() {
        var generator = ReplaySeededGenerator(seed: 7)
        let lists = (0..<60).map { _ in
            (0..<generator.index(upperBound: 9)).map { _ in
                "asset-\(generator.index(upperBound: 80))"
            }
        }
        let index = MembershipIndex(lists)
        for _ in 0..<200 {
            let ids = Set((0..<generator.index(upperBound: 6)).map { _ in
                "asset-\(generator.index(upperBound: 90))"
            })
            let walked = lists.indices.filter { !ids.isDisjoint(with: lists[$0]) }
            #expect(index.positions(holding: ids) == walked)
        }
    }

    @Test("Changing the events changes what the index says")
    func theIndexFollowsTheEvents() {
        func event(_ id: String, _ ids: [String]) -> CaptureEvent {
            CaptureEvent(
                id: id, assetIDs: ids, startDate: .distantPast, endDate: .distantPast,
                localDayKey: "2024-05-01"
            )
        }
        var context = PostGenerationContext(assets: [], signals: [:])
        #expect(context.eventIndex.tellable == 0)
        context.events = [event("a", ["1", "2", "3"]), event("b", ["4"])]
        #expect(context.eventIndex.tellable == 1)
        #expect(context.eventIndex.holders.positions(holding: ["4", "9"]) == [1])
    }
}
