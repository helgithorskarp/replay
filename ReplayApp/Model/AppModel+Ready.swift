import CoreGraphics
import ReplayCore

/// The one owner of what is fetched ahead of the reader.
extension AppModel {
    /// The reader rests on this page of this post. The one door: a page turn
    /// inside a post and a turn to another post both come through here, so
    /// neither can throw out what the other asked for.
    func keepReady(postID: String, page: Int) {
        restingOn = (postID, page)
        let posts = lovedShelf ?? posts
        guard let devicePixels,
              let post = posts.firstIndex(where: { $0.id == postID })
        else { return }
        let here = ReadyPlan.Place(post: post, page: page)
        let plan = ReadyPlan.make(
            around: here,
            postCount: posts.count,
            pages: { plannedPages(for: posts[$0]) },
            opening: { carouselPage(for: posts[$0].id) },
            isVideo: { assetRecord(for: $0)?.mediaType == .video },
            on: devicePage
        )
        photoLibrary.keepReady(plan.photos.map {
            (
                assetID: $0.assetID,
                size: CGSize(width: $0.width * devicePixels, height: $0.height * devicePixels)
            )
        })
        // Behind the earth a clip is made ready and does not run yet.
        playback.prepareVideos(
            currentAssetID: isArriving ? nil : plan.playing,
            nextAssetID: isArriving ? plan.playing : plan.next
        )
    }
}
