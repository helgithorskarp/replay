import CoreGraphics
import Foundation
import ReplayCore

/// Opening again. The photographs of the first page are on their way before
/// there is a page to draw them on: reading the index and laying out the feed take
/// as long as fetching them, and neither needs the other.
extension AppModel {
    /// The page the reader is on, for the next launch. The names of its photographs
    /// and their size, never a picture.
    struct LastPage: Codable {
        struct Photo: Codable {
            var id: String
            var width: Double
            var height: Double
        }

        var width: Double
        var height: Double
        var scale: Double
        var photos: [Photo]
    }

    private static let lastPageDefaultsKey = "replay.lastPage"
    /// No page draws more, and what comes after them in a plan can wait.
    private static let photographsOnAPage = 4

    /// Called at every launch, before the index has been read. The feed asks for
    /// these by name if it still opens on them, and otherwise nobody sees them.
    func fetchLastPage() {
        guard let data = UserDefaults.standard.data(forKey: Self.lastPageDefaultsKey),
              let page = try? JSONDecoder().decode(LastPage.self, from: data),
              page.width > 0, page.height > 0
        else { return }
        let glass = CGSize(width: page.width, height: page.height)
        if devicePixels == nil {
            // The same phone as last time, most likely. Without this the feed is
            // planned twice: for a page nobody has measured, and again for this one.
            pageMeasured(glass, pixels: page.scale)
        } else if devicePage != PageSize(glass) || devicePixels != page.scale {
            // Those sizes are for another glass.
            return
        }
        let status = photoLibrary.authorizationStatus
        guard status == .authorized || status == .limited else { return }
        fetchForThePage(page.photos.map {
            (assetID: $0.id, size: CGSize(width: $0.width, height: $0.height))
        })
    }

    private func fetchForThePage(_ photos: [(assetID: String, size: CGSize)]) {
        photoLibrary.fetchForThePage(photos.filter {
            fetchedForThePage.insert(ReadyKey(assetID: $0.assetID, size: $0.size)).inserted
        })
    }

    /// Called when it is known where the feed opens, before anything is drawn. For
    /// a new visit that is another page than the last one.
    func fetchOpeningPage() {
        guard devicePixels != nil else { return }
        let posts = readablePosts
        guard let id = launchOpening(in: posts.map(\.id)).postID ?? posts.first?.id
        else { return }
        fetchForThePage(
            Array(photographsToFetch(postID: id, page: carouselPage(for: id))
                .prefix(Self.photographsOnAPage))
        )
    }

    func rememberPage(_ photos: [(assetID: String, size: CGSize)]) {
        guard let devicePixels else { return }
        let page = LastPage(
            width: devicePage.width, height: devicePage.height, scale: devicePixels,
            photos: photos.prefix(Self.photographsOnAPage).map {
                .init(id: $0.assetID, width: $0.size.width, height: $0.size.height)
            }
        )
        guard let data = try? JSONEncoder().encode(page) else { return }
        UserDefaults.standard.set(data, forKey: Self.lastPageDefaultsKey)
    }
}
