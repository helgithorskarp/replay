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

    /// A post long enough to fill the window by itself must not push out the opening of the
    /// next one.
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
            shape: ids.count == 1 ? .full : .stack, assetIDs: ids, firstFrameIndex: 0,
            composition: PageComposition(
                name: "", rects: ids.map { _ in .full }, crops: ids.map { _ in .full }
            )
        )
    }

    private func plan(_ post: Int, _ page: Int, _ pages: [[PlannedPage]]) -> ReadyPlan {
        ReadyPlan.make(
            around: Place(post: post, page: page),
            postCount: pages.count,
            pages: { pages[$0] },
            opening: { _ in 0 },
            isVideo: { $0.hasPrefix("clip") },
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
        // A clip among photographs plays where it stands.
        let shared = plan(0, 0, [[page("a", "clip b"), page("c", "clip d")]])
        #expect(shared.playing == "clip b" && shared.next == "clip d")
        #expect(shared.photos.map(\.assetID) == ["a", "clip b", "c", "clip d"])
    }

    /// What is fetched ahead is what the page will ask for, or it is fetched twice.
    @Test
    func aPictureIsFetchedAtTheSizeItsPageWants() throws {
        let one = page("a")
        let photo = try #require(plan(0, 0, [[one]]).photos.first)
        let picture = try #require(one.pictures(pageWidth: 400, pageHeight: 900).first)
        let size = picture.fetchedSize(pageWidth: 400, pageHeight: 900)
        #expect(photo.width == size.width && photo.height == size.height)
    }

    /// A crop makes a picture larger than its box, and never costs more pixels
    /// than the page has.
    @Test
    func aCroppedPictureNeverCostsMorePixelsThanThePage() {
        func picture(_ width: Double, _ height: Double, keeping share: Double) -> PagePicture {
            PagePicture(
                assetID: "a", x: 0, y: 0, width: width, height: height,
                crop: NormalizedRect(x: 0, y: 0, width: share, height: 1)
            )
        }
        let small = picture(200, 300, keeping: 0.8)
            .fetchedSize(pageWidth: 440, pageHeight: 956)
        #expect(small.width == 250 && small.height == 300)
        for share in [0.9, 0.6, 0.35] {
            let filling = picture(440, 956, keeping: share)
            let size = filling.fetchedSize(pageWidth: 440, pageHeight: 956)
            #expect(size.width * size.height <= 440 * 956 * 1.0001)
            let shape = filling.drawnWidth / filling.drawnHeight
            #expect(abs(size.width / size.height - shape) < 1e-9)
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
