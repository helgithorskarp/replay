import Testing
@testable import ReplayCore

@Suite
struct UnlockPolicyTests {
    private func ids(_ range: Range<Int>) -> [String] { range.map { "post-\($0)" } }

    private func free(
        _ remembered: [String], in feed: [String], hidden: Set<String> = [], whole: Bool = true
    ) -> [String] {
        UnlockPolicy.freePosts(
            remembered: remembered, feed: feed, hidden: hidden, feedIsWhole: whole
        )
    }

    private func gate(
        _ feed: [String], free known: [String]? = nil, whole: Bool = true,
        isForSale: Bool = true, isOwned: Bool = false
    ) -> UnlockPolicy.Gate {
        UnlockPolicy.gate(
            isForSale: isForSale, isOwned: isOwned, feed: feed,
            free: known ?? free([], in: feed, whole: whole)
        )
    }

    @Test
    func thePageComesAfterTheTenthPostAndCountsTheRest() {
        #expect(gate(ids(0..<214)) == .closed(readable: ids(0..<10), waiting: 204))
        #expect(gate(ids(0..<20)) == .closed(readable: ids(0..<10), waiting: 10))
    }

    @Test
    func nobodyIsAskedToPayForAHandfulOfPosts() {
        for count in 11..<20 { #expect(gate(ids(0..<count)) == .open) }
    }

    @Test
    func whileTheFeedGrowsThePageStandsAfterTheTenthPost() {
        // Or somebody could read on to the twelfth and be put back.
        #expect(gate(ids(0..<12), whole: false) == .closed(readable: ids(0..<10), waiting: 2))
        #expect(gate(ids(0..<12), free: free(ids(0..<10), in: ids(0..<12))) == .open)
    }

    @Test
    func whatWasReadInASmallFeedStaysWhenItGrows() {
        let small = free([], in: ids(0..<16))
        #expect(small == ids(0..<16))
        #expect(gate(ids(0..<18), free: free(small, in: ids(0..<18))) == .open)
        #expect(gate(ids(0..<80), free: free(small, in: ids(0..<80)))
            == .closed(readable: ids(0..<16), waiting: 64))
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
        let first = free([], in: ids(0..<50))
        let reordered = Array(ids(0..<50).reversed())
        let later = free(first, in: reordered)
        #expect(later == first)
        #expect(gate(reordered, free: later)
            == .closed(readable: ids(0..<10).reversed(), waiting: 40))
    }

    @Test
    func aPostTheNewFeedNoLongerHasGivesItsPlaceToAnother() {
        let first = ids(0..<10)
        let remade = ids(3..<60)
        #expect(gate(remade, free: free(first, in: remade)) == .closed(readable: ids(3..<13), waiting: 47))
    }

    @Test
    func aPostThatComesBackIsStillReadable() {
        let first = ids(0..<10)
        let without = free(first, in: ids(3..<60))
        let back = free(without, in: ids(0..<60))
        #expect(back == without)
        #expect(gate(ids(0..<60), free: back) == .closed(readable: ids(0..<13), waiting: 47))
    }

    @Test
    func hidingAStoryDoesNotOpenAnotherAndUndoBringsItBack() {
        let first = ids(0..<10)
        let without = ids(1..<60)
        let still = free(first, in: without, hidden: ["post-0"])
        #expect(still == first)
        #expect(gate(without, free: still) == .closed(readable: ids(1..<10), waiting: 50))
        #expect(gate(ids(0..<60), free: still) == .closed(readable: first, waiting: 50))
    }

    @Test
    func anEmptyFeedForgetsNothing() {
        #expect(free(ids(0..<10), in: []) == ids(0..<10))
    }

    @Test
    func theFirstTenFillUpWhileTheFeedIsStillGrowing() {
        let early = free([], in: ids(0..<4), whole: false)
        #expect(early == ids(0..<4))
        #expect(free(early, in: ids(0..<30)) == ids(0..<10))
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
