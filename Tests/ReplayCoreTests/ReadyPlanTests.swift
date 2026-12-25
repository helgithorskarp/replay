import Testing
@testable import ReplayCore

@Suite("What is kept ready")
struct ReadyPlanTests {
    private typealias Place = ReadyPlan.Place

    private func places(_ post: Int, _ page: Int, _ pages: [Int], left: [Int: Int] = [:]) -> [Place] {
        ReadyPlan.places(
            around: Place(post: post, page: page),
            postCount: pages.count,
            pageCount: { pages[$0] },
            opening: { left[$0] ?? 0 }
        )
    }

    /// The case that was broken: a post long enough to fill the window by
    /// itself pushed out the opening of the one after it.
    @Test
    func theNextPostIsReadyHoweverLongThisOneIs() {
        for page in 0..<9 {
            let list = places(1, page, [3, 9, 1, 4])
            #expect(list.first == Place(post: 1, page: page))
            #expect(list.prefix(3).contains(Place(post: 2, page: 0)))
            #expect(list.contains(Place(post: 3, page: 0)))
            #expect(list.contains(Place(post: 0, page: 0)))
            #expect(list.count <= 7)
            #expect(Set(list).count == list.count)
        }
    }

    @Test
    func theEndsOfTheFeedAndOfAPostAskForNothingBeyondThem() {
        #expect(places(0, 0, [1]) == [Place(post: 0, page: 0)])
        #expect(places(2, 1, [1, 1, 2]) == [
            Place(post: 2, page: 1), Place(post: 2, page: 0), Place(post: 1, page: 0),
        ])
        // A post left on a page it no longer has opens on its last one.
        #expect(places(0, 0, [1, 2], left: [1: 5]).last == Place(post: 1, page: 1))
    }

    private func page(_ ids: String...) -> PlannedPage {
        PlannedPage(
            shape: ids.count == 1 ? .full : .tiles, assetIDs: ids, firstFrameIndex: 0, fill: 1
        )
    }

    private func plan(_ post: Int, _ page: Int, _ pages: [[PlannedPage]]) -> ReadyPlan {
        ReadyPlan.make(
            around: Place(post: post, page: page),
            postCount: pages.count,
            pages: { pages[$0] },
            opening: { _ in 0 },
            geometry: {
                FrameGeometry(width: 300, height: 400, isVideo: $0.hasPrefix("clip"))
            },
            pageWidth: 400, pageHeight: 900
        )
    }

    @Test
    func clipsFollowTheSameList() {
        let feed = [[page("clip a"), page("b"), page("c"), page("clip d")], [page("clip e")]]
        // The page itself, and the one a thumb reaches first.
        #expect(plan(0, 0, feed).playing == "clip a")
        #expect(plan(0, 0, feed).next == "clip e")
        #expect(plan(0, 1, feed).playing == nil)
        #expect(plan(0, 2, feed).next == "clip d")
        // A clip in a cell is a still, and gets no player.
        let grid = plan(0, 0, [[page("clip a", "clip b", "c", "d")]])
        #expect(grid.playing == nil && grid.next == nil)
        #expect(grid.photos.map(\.assetID) == ["clip a", "clip b", "c", "d"])
    }

    @Test
    func aPhotographIsAskedForAtTheSizeItIsDrawn() throws {
        let whole = plan(0, 0, [[page("a")]]).photos[0]
        #expect(whole.width == 400)
        #expect(abs(whole.height - 400 * 4 / 3) < 1e-6)

        // Drawn whole and larger than its window, so more pixels than the slot.
        var composer = FeedPageComposer()
        composer.beginPost()
        var cut = page("a", "b", "c", "d")
        cut.composition = composer.compose(
            Array(repeating: TemplateFrame(aspect: 0.75), count: 4)
        )
        let composition = try #require(cut.composition)
        for (index, photo) in plan(0, 0, [[cut]]).photos.enumerated() {
            let rect = composition.rects[index], crop = composition.crops[index]
            #expect(abs(photo.width * crop.width - rect.width * 400) < 1e-6)
            #expect(abs(photo.height * crop.height - rect.height * 900) < 1e-6)
        }
    }
}

@Suite("How fast photographs are read")
struct ScanPaceTests {
    @Test
    func aHotOrSavingPhoneReadsOneAtATime() {
        #expect(ScanPace.width(full: 4, isHot: false, isSavingPower: false) == 4)
        #expect(ScanPace.width(full: 4, isHot: true, isSavingPower: false) == 1)
        #expect(ScanPace.width(full: 2, isHot: false, isSavingPower: true) == 1)
        #expect(ScanPace.width(full: 0, isHot: true, isSavingPower: true) == 0)
    }
}
