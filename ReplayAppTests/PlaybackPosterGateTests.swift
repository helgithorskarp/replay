#if DEBUG
import XCTest
@testable import Replay

/// THE CELL-BOUND CLIP MUST NOT PLAY.
///
/// Since `pack.videoSharesBand` a wide clip can be one row of a band or a
/// stack, and such a cell draws the poster frame with a play badge and mounts
/// no player. Promotion, though, comes out of the post's FRAME order and knows
/// nothing about pages — so without this gate a banded clip is made active and
/// played behind a poster it can never draw into.
///
/// Every assertion here is on state `prepareVideos` sets SYNCHRONOUSLY, before
/// its PhotoKit task runs, so these are honest without a photo library.
final class PlaybackPosterGateTests: XCTestCase {
    @MainActor
    private func makeController() -> PlaybackController {
        PlaybackController(photoLibrary: PhotoLibraryAdapter())
    }

    @MainActor
    func testCellBoundClipIsNeitherPromotedNorPrepared() {
        let playback = makeController()
        playback.setPosterOnlyVideos(["banded-clip"], forPost: "post")

        playback.prepareVideos(currentAssetID: "banded-clip", nextAssetID: nil)

        XCTAssertTrue(playback.isPosterOnly("banded-clip"))
        XCTAssertNil(playback.activeVideoAssetID)
        XCTAssertNil(playback.player(for: "banded-clip"))
    }

    @MainActor
    func testFullPageClipStillPromotes() {
        let playback = makeController()
        playback.setPosterOnlyVideos(["banded-clip"], forPost: "post")

        playback.prepareVideos(currentAssetID: "full-page-clip", nextAssetID: nil)

        XCTAssertEqual(playback.activeVideoAssetID, "full-page-clip")
    }

    /// The order the feed actually produces on a cold post: the opening clip is
    /// promoted when the post becomes visible, and the page plan is declared
    /// when its view appears a moment later.
    @MainActor
    func testDeclarationArrivingAfterPromotionDemotes() {
        let playback = makeController()
        playback.prepareVideos(currentAssetID: "clip", nextAssetID: nil)
        XCTAssertEqual(playback.activeVideoAssetID, "clip")

        playback.setPosterOnlyVideos(["clip"], forPost: "post")

        XCTAssertNil(playback.activeVideoAssetID)
    }

    /// A post with nothing cell-bound in it — every photo post, and every post
    /// whose clips kept pages of their own — takes the identity path.
    @MainActor
    func testPostWithoutCellBoundClipsIsUnaffected() {
        let playback = makeController()
        playback.setPosterOnlyVideos([], forPost: "photo-post")

        playback.prepareVideos(currentAssetID: "clip", nextAssetID: "next-clip")

        XCTAssertFalse(playback.isPosterOnly("clip"))
        XCTAssertEqual(playback.activeVideoAssetID, "clip")
    }

    /// The declaration is per post, so leaving one post does not un-gate
    /// another's banded clips, and re-declaring an empty set releases only the
    /// post that emptied it.
    @MainActor
    func testDeclarationsAreScopedToTheirPost() {
        let playback = makeController()
        playback.setPosterOnlyVideos(["a-clip"], forPost: "post-a")
        playback.setPosterOnlyVideos(["b-clip"], forPost: "post-b")
        XCTAssertTrue(playback.isPosterOnly("a-clip"))
        XCTAssertTrue(playback.isPosterOnly("b-clip"))

        playback.setPosterOnlyVideos([], forPost: "post-a")

        XCTAssertFalse(playback.isPosterOnly("a-clip"))
        XCTAssertTrue(playback.isPosterOnly("b-clip"))
    }

    /// A rerank or a republish drops a post; its view never gets to withdraw
    /// its declaration. Without the prune the union keeps that clip gated for
    /// the rest of the session — and a live post that gives the same clip a
    /// page of its own would silently never play it.
    @MainActor
    func testDroppedPostReleasesItsClipsAndTheyPlayAgain() {
        let playback = makeController()
        playback.setPosterOnlyVideos(["shared-clip"], forPost: "old-post")
        playback.setPosterOnlyVideos(["b-clip"], forPost: "live-post")

        playback.prunePosterOnlyDeclarations(keepingPosts: ["live-post"])

        XCTAssertFalse(playback.isPosterOnly("shared-clip"))
        // The posts still in the feed keep every one of theirs.
        XCTAssertTrue(playback.isPosterOnly("b-clip"))

        playback.prepareVideos(currentAssetID: "shared-clip", nextAssetID: nil)
        XCTAssertEqual(playback.activeVideoAssetID, "shared-clip")
    }

    /// Un-gating alone starts nothing: the prune must not promote or play
    /// anything by itself — the next `prepareVideos` is what decides.
    @MainActor
    func testPruneDoesNotPromoteAnythingOnItsOwn() {
        let playback = makeController()
        playback.setPosterOnlyVideos(["banded-clip"], forPost: "old-post")
        playback.prepareVideos(currentAssetID: "banded-clip", nextAssetID: nil)
        XCTAssertNil(playback.activeVideoAssetID)

        playback.prunePosterOnlyDeclarations(keepingPosts: [])

        XCTAssertFalse(playback.isPosterOnly("banded-clip"))
        XCTAssertNil(playback.activeVideoAssetID)
        XCTAssertNil(playback.player(for: "banded-clip"))
    }
}
#endif
