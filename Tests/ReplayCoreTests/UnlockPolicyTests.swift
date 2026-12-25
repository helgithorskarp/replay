import Testing
@testable import ReplayCore

@Suite
struct UnlockPolicyTests {
    private func ids(_ range: Range<Int>) -> [String] { range.map { "post-\($0)" } }

    private func gate(
        _ feed: [String], free: [String]? = nil, isForSale: Bool = true, isOwned: Bool = false
    ) -> UnlockPolicy.Gate {
        UnlockPolicy.gate(
            isForSale: isForSale, isOwned: isOwned, feed: feed,
            free: free ?? UnlockPolicy.freePosts(remembered: [], feed: feed, hidden: [])
        )
    }

    @Test
    func thePageComesAfterTheTenthPostAndCountsTheRest() {
        #expect(gate(ids(0..<214)) == .closed(readable: ids(0..<10), waiting: 204))
        #expect(gate(ids(0..<11)) == .closed(readable: ids(0..<10), waiting: 1))
    }

    @Test
    func aFeedOfTenOrFewerIsNeverAskedToPay() {
        for count in 0...10 {
            #expect(gate(ids(0..<count)) == .open)
            // Not even when none of its posts is one of the remembered ten.
            #expect(gate(ids(0..<count), free: ["elsewhere"]) == .open)
        }
    }

    @Test
    func theSwitchAndThePurchaseBothOpenEverything() {
        #expect(gate(ids(0..<214), isForSale: false) == .open)
        #expect(gate(ids(0..<214), isOwned: true) == .open)
    }

    @Test
    func theFirstTenStayReadableWhenTheFeedChangesItsOrder() {
        let first = UnlockPolicy.freePosts(remembered: [], feed: ids(0..<50), hidden: [])
        let reordered = Array(ids(0..<50).reversed())
        let later = UnlockPolicy.freePosts(remembered: first, feed: reordered, hidden: [])
        #expect(later == first)
        #expect(gate(reordered, free: later)
            == .closed(readable: ids(0..<10).reversed(), waiting: 40))
    }

    @Test
    func aPostTheNewFeedNoLongerHasGivesItsPlaceToAnother() {
        let first = ids(0..<10)
        let remade = ids(3..<60)
        let free = UnlockPolicy.freePosts(remembered: first, feed: remade, hidden: [])
        #expect(gate(remade, free: free) == .closed(readable: ids(3..<13), waiting: 47))
    }

    @Test
    func aPostThatComesBackIsStillReadable() {
        let first = ids(0..<10)
        let without = UnlockPolicy.freePosts(remembered: first, feed: ids(3..<60), hidden: [])
        let back = UnlockPolicy.freePosts(remembered: without, feed: ids(0..<60), hidden: [])
        #expect(back == without)
        #expect(gate(ids(0..<60), free: back) == .closed(readable: ids(0..<13), waiting: 47))
    }

    @Test
    func hidingAStoryDoesNotOpenAnotherAndUndoBringsItBack() {
        let first = ids(0..<10)
        let without = ids(1..<60)
        let free = UnlockPolicy.freePosts(
            remembered: first, feed: without, hidden: ["post-0"])
        #expect(free == first)
        #expect(gate(without, free: free) == .closed(readable: ids(1..<10), waiting: 50))
        #expect(gate(ids(0..<60), free: free) == .closed(readable: first, waiting: 50))
    }

    @Test
    func anEmptyFeedForgetsNothing() {
        #expect(UnlockPolicy.freePosts(remembered: ids(0..<10), feed: [], hidden: [])
            == ids(0..<10))
    }

    @Test
    func theFirstTenFillUpWhileTheFeedIsStillGrowing() {
        let early = UnlockPolicy.freePosts(remembered: [], feed: ids(0..<4), hidden: [])
        #expect(early == ids(0..<4))
        #expect(UnlockPolicy.freePosts(remembered: early, feed: ids(0..<30), hidden: [])
            == ids(0..<10))
    }

    @Test
    func onlyARefundTakesThePurchaseAway() {
        for remembered in [true, false] {
            #expect(UnlockPolicy.isOwned(remembered: remembered, evidence: .bought))
            #expect(!UnlockPolicy.isOwned(remembered: remembered, evidence: .takenBack))
            #expect(UnlockPolicy.isOwned(remembered: remembered, evidence: .none) == remembered)
        }
    }
}
