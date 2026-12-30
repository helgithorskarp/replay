import CoreGraphics
import ReplayCore

/// The one owner of what is fetched ahead of the reader.
extension AppModel {
    /// The reader rests on this page of this post. The one door: a page turn
    /// inside a post and a turn to another post both come through here, so
    /// neither can throw out what the other asked for.
    func keepReady(postID: String, page: Int) {
        restingOn = (postID, page)
        guard let plan = readyPlan(postID: postID, page: page) else { return }
        let photos = inPixels(plan)
        photoLibrary.keepReady(photos)
        // Behind the earth a clip is made ready and does not run yet.
        playback.prepareVideos(
            currentAssetID: isArriving ? nil : plan.playing,
            nextAssetID: isArriving ? plan.playing : plan.next
        )
        if lovedShelf == nil { rememberPage(photos) }
    }

    /// The library has changed, and what was fetched for this page and the next may be gone.
    func fetchAheadAgain() {
        guard let restingOn else { return }
        let photos = photographsToFetch(postID: restingOn.postID, page: restingOn.page)
        if !photos.isEmpty { photoLibrary.keepReady(photos) }
    }

    /// There is a network again. A clip that stands there as its poster comes over Wi-Fi
    /// only, and none begins behind the last page or the wall.
    func askAgainForThePage() {
        guard DeferredFetchGate.shared.lastKnownReading.hasUnmeteredNetwork else { return }
        if let restingOn, playback.activeVideoAssetID != nil {
            keepReady(postID: restingOn.postID, page: restingOn.page)
        } else {
            fetchAheadAgain()
        }
    }

    /// What `keepReady` would fetch there, the most urgent first.
    func photographsToFetch(
        postID: String, page: Int
    ) -> [(assetID: String, size: CGSize)] {
        readyPlan(postID: postID, page: page).map(inPixels) ?? []
    }

    private func inPixels(_ plan: ReadyPlan) -> [(assetID: String, size: CGSize)] {
        let pixels = devicePixels ?? 1
        return plan.photos.map {
            (
                assetID: $0.assetID,
                size: CGSize(width: $0.width * pixels, height: $0.height * pixels)
            )
        }
    }

    /// Nil as long as nobody has measured the page: a size that is guessed would
    /// be fetched for nothing.
    private func readyPlan(postID: String, page: Int) -> ReadyPlan? {
        let posts = lovedShelf ?? posts
        guard devicePixels != nil,
              let post = posts.firstIndex(where: { $0.id == postID })
        else { return nil }
        return ReadyPlan.make(
            around: ReadyPlan.Place(post: post, page: page),
            postCount: posts.count,
            pages: { plannedPages(for: posts[$0]) },
            opening: { carouselPage(for: posts[$0].id) },
            isVideo: { assetRecord(for: $0)?.mediaType == .video },
            on: devicePage
        )
    }
}
