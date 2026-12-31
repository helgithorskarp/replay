#if DEBUG
import ReplayCore
import XCTest
@testable import Replay

/// Loved as a wall, and the wall of what waits behind the one payment.
@MainActor
final class PictureWallTests: XCTestCase {
    private func post(_ id: String, _ assetIDs: [String]) -> PostSpec {
        PostSpec(
            id: id, archetype: .photoDump, orderedAssetIDs: assetIDs,
            cropRects: [:], headline: "Lisbon", subhead: "May 4, 2024",
            trackID: "track", seed: 1,
            provenance: PostProvenance(
                lens: .hero, clusterID: "cluster-\(id)", candidateID: id
            ),
            cohesionScore: 1
        )
    }

    private func model(_ posts: [PostSpec]) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        state.feedState.queue = posts
        state.assets = Set(posts.flatMap(\.orderedAssetIDs)).sorted().map {
            AssetRecord(
                stableID: $0, creationDate: Date(timeIntervalSince1970: 1_700_000_000),
                mediaType: .photo, pixelWidth: 4_032, pixelHeight: 3_024
            )
        }
        for asset in state.assets {
            state.signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.5, textReadLongestSide: 1_024
            )
        }
        model.replacePersistedStateForTesting(state)
        addTeardownBlock { @MainActor in model.pendingSaveTask?.cancel() }
        return model
    }

    // MARK: Hearts

    /// The hearts are kept, and the page must not say that there never were any.
    func testHeartsWaitForPhotographsThatMayNotBeSeen() {
        let posts = ["a", "b"].map { post($0, ["1-\($0)"]) }
        let model = model(posts)
        model.photoAuthorization = .limited
        XCTAssertFalse(model.lovedPostsAreOutOfReach, "there are none")
        for post in posts { model.toggleLike(post) }
        XCTAssertFalse(model.lovedPostsAreOutOfReach, "they are all there")
        var state = model.persisted
        state.assets = [AssetRecord(stableID: "other", creationDate: .now)]
        model.replacePersistedStateForTesting(state)
        XCTAssertEqual(model.lovedPosts, [])
        XCTAssertTrue(model.lovedPostsAreOutOfReach)
        // Deleted, or never to be shown again: nothing is waiting.
        model.photoAuthorization = .authorized
        XCTAssertFalse(model.lovedPostsAreOutOfReach)
        model.photoAuthorization = .limited
        model.persisted.feedState.hiddenAssetIDs = ["1-a", "1-b"]
        XCTAssertFalse(model.lovedPostsAreOutOfReach)
    }

    /// The reader is looking at the post, so it stays until they are back.
    func testAPostWithoutItsHeartLeavesTheWallOnlyWhenTheReaderIsBack() {
        let posts = ["a", "b", "c", "d"].map { post($0, ["1-\($0)"]) }
        let model = model(posts)
        for post in posts { model.toggleLike(post) }
        model.lovedShelf = model.lovedPosts
        model.toggleLike(posts[1])
        XCTAssertEqual(model.lovedShelf?.map(\.id), ["d", "c", "b", "a"])
        model.letGoOfUnloved()
        XCTAssertEqual(model.lovedShelf?.map(\.id), ["d", "c", "a"])
    }

    /// Changing one's mind twice changes nothing, not even the order.
    func testAHeartGivenAgainKeepsThePostWhereItStood() {
        let posts = ["a", "b", "c", "d"].map { post($0, ["1-\($0)"]) }
        let model = model(posts)
        for post in posts { model.toggleLike(post) }
        model.lovedShelf = model.lovedPosts
        model.toggleLike(posts[1])
        model.toggleLike(posts[1])
        model.letGoOfUnloved()
        XCTAssertEqual(model.lovedShelf?.map(\.id), ["d", "c", "b", "a"])
    }

    /// Deleted in Photos while the wall was open.
    func testADeletedPhotographLeavesTheOpenWall() {
        let posts = [post("a", ["1", "2"]), post("b", ["3"]), post("c", ["4"])]
        let model = model(posts)
        for post in posts { model.toggleLike(post) }
        model.lovedShelf = model.lovedPosts
        model.assetsByStableID["2"] = nil
        model.assetsByStableID["3"] = nil
        model.letGoOfUnloved()
        XCTAssertEqual(model.lovedShelf?.map(\.orderedAssetIDs), [["4"], ["1"]])
    }

    // MARK: Tiles

    private let tile = CGSize(width: 145, height: 193)

    func testATileShowsTheFirstPictureAndIsFilled() throws {
        let one = post("a", ["1", "2", "3"])
        let picture = try XCTUnwrap(model([one]).tilePicture(of: one, size: tile))
        XCTAssertEqual(picture.assetID, "1")
        XCTAssertEqual(picture.width, 145)
        XCTAssertEqual(picture.height, 193)
        XCTAssertLessThan(picture.crop.width, 1, "a wide picture is cut, never drawn with bars")
        XCTAssertEqual(picture.crop.height, 1)
    }

    /// The first picture has a row of people no tile can hold; the next one on
    /// the same page has one person.
    func testAPictureThatWouldLoseSomebodyLetsAnotherOfItsPageStandForThePost() throws {
        let one = post("a", ["1", "2"])
        let model = model([one])
        func faces(_ xs: [Double]) -> PhotoFraming {
            PhotoFraming(faces: xs.map { NormalizedRect(x: $0, y: 0.4, width: 0.1, height: 0.15) })
        }
        model.persisted.signals["1"]?.framing = faces([0.02, 0.45, 0.88])
        model.persisted.signals["2"]?.framing = faces([0.45])
        XCTAssertEqual(
            model.plannedPages(for: one).first?.assetIDs, ["1", "2"], "one page holds both"
        )
        XCTAssertEqual(model.tilePicture(of: one, size: tile)?.assetID, "2")
    }

    /// The page that asks for money has room for a few of what waits.
    func testAWallWithTooLittleRoomShowsWhoeverWaitsAndKeepsTheOrderOfTheFeed() {
        let posts = (0..<20).map { post("p\($0)", ["\($0)"]) }
        let model = model(posts)
        func shown(_ posts: [PostSpec]) -> [String] {
            model.postsForAWall(of: posts, count: 4, tile: tile).map(\.id)
        }
        XCTAssertEqual(shown(posts), ["p0", "p1", "p2", "p3"], "nobody anywhere")
        let face = NormalizedRect(x: 0.4, y: 0.3, width: 0.2, height: 0.3)
        for id in ["2", "5", "11", "12"] {
            model.persisted.signals[id]?.framing = PhotoFraming(faces: [face])
        }
        // Whoever waits further on than three walls is not looked for.
        XCTAssertEqual(shown(posts), ["p0", "p2", "p5", "p11"])
        XCTAssertEqual(shown(Array(posts.prefix(3))), ["p0", "p1", "p2"])
    }

    /// Five hundred posts are a few rows at a time, and a row costs less than
    /// a frame.
    func testATileIsWorkedOutInFarLessThanAFrame() {
        let posts = (0..<500).map { post("p\($0)", ["\($0)-1", "\($0)-2"]) }
        let model = model(posts)
        let start = ContinuousClock.now
        for post in posts { _ = model.tilePicture(of: post, size: tile) }
        XCTAssertLessThan(start.duration(to: .now) / 500, .milliseconds(1))
    }

    // MARK: The button under it

    /// On the smallest phone at the largest text the price was the part that did
    /// not fit.
    func testAPriceIsWholeOnTheButtonInEveryCurrency() {
        let ordinary = UIFont.preferredFont(
            forTextStyle: .headline, compatibleWith: .init(preferredContentSizeCategory: .large)
        )
        let largest = UIFont.preferredFont(
            forTextStyle: .headline,
            compatibleWith: .init(preferredContentSizeCategory: .accessibilityExtraLarge)
        )
        XCTAssertGreaterThan(largest.pointSize * PageButton.smallest, ordinary.pointSize)
        for price in ["$4.99", "US$4.99", "4,99 €", "1 290,00 kr.", "Rp 79.000", "TRY 199,99"] {
            let words = NSAttributedString(
                string: "Open everything for \(price)", attributes: [.font: largest]
            )
            XCTAssertLessThan(
                words.size().width * PageButton.smallest, 375 - 4 * ReplayStyle.margin, price
            )
        }
    }

    // MARK: The wall that fills its room

    func testWaitingPostsFillTheirRoomToTheLastPoint() {
        for (room, name) in [
            (CGSize(width: 440, height: 700), "the largest phone"),
            (CGSize(width: 375, height: 400), "the smallest"),
        ] {
            for posts in [1, 2, 3, 4, 7, 8, 11, 16, 59, 900] {
                let wall = PictureWall.Filling(room: room, posts: posts)
                XCTAssertLessThanOrEqual(wall.count, posts, "\(name), \(posts): a hole")
                XCTAssertLessThanOrEqual(wall.across, 4)
                let height = wall.tile.height * CGFloat(wall.rows) + PictureWall.line * CGFloat(wall.rows - 1)
                let width = wall.tile.width * CGFloat(wall.across) + PictureWall.line * CGFloat(wall.across - 1)
                XCTAssertEqual(height, room.height, accuracy: 0.01)
                XCTAssertEqual(width, room.width, accuracy: 0.01)
            }
        }
        let room = CGSize(width: 440, height: 700)
        XCTAssertEqual(PictureWall.Filling(room: room, posts: 59).across, 4)
        XCTAssertEqual(PictureWall.Filling(room: room, posts: 5).across, 2)
    }
}
#endif
