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
        let (size, scale) = devicePage
        guard size.width > 0, size.height > 0,
              let post = posts.firstIndex(where: { $0.id == postID })
        else { return }
        let here = ReadyPlan.Place(post: post, page: page)
        let plan = ReadyPlan.make(
            around: here,
            postCount: posts.count,
            pages: { plannedPages(for: posts[$0]) },
            opening: { carouselPage(for: posts[$0].id) },
            geometry: { id in
                assetRecord(for: id).map {
                    FrameGeometry(
                        width: $0.pixelWidth, height: $0.pixelHeight,
                        isVideo: $0.mediaType == .video
                    )
                }
            },
            pageWidth: Double(size.width),
            pageHeight: Double(size.height)
        )
        photoLibrary.keepReady(plan.photos.map {
            (
                assetID: $0.assetID,
                size: CGSize(width: $0.width * scale, height: $0.height * scale)
            )
        })
        playback.prepareVideos(currentAssetID: plan.playing, nextAssetID: plan.next)
    }
}
