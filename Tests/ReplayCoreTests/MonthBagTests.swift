import Testing
@testable import ReplayCore

/// What may stand in one post with a picture of another day of the month.
@Suite struct MonthBagTests {
    @Test func twoEveningsAreTwoPosts() {
        // The same dishes are on both tables.
        for subject in [nil, "plant", "food"] {
            #expect(!FeedRanker.isBaggedBySight(pictures: 2, subject: subject))
            #expect(FeedRanker.isBaggedBySight(pictures: 1, subject: subject))
        }
    }

    @Test func thePetIsOneThingAllMonth() {
        #expect(FeedRanker.isBaggedBySight(pictures: 3, subject: "dog"))
    }
}
