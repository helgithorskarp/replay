import ReplayCore
import SwiftUI

/// A photograph the earth opens on while the first feed is being made: one page
/// with the words of its post, and the place it was taken at.
struct OpeningPicture: Identifiable {
    let id: String
    let assetID: String
    /// How glad somebody would be to see it (`WaitStories.gladness`).
    let gladness: Double
    /// Of the lights on the earth. Nil without a place, and it opens from the
    /// middle of the earth.
    let light: Int?

    /// The next one to show: the one to be gladdest of, and never back to a light
    /// that has only just been left while there is another.
    static func next(
        of pictures: [OpeningPicture], shown: Set<String>, lately: [Int]
    ) -> OpeningPicture? {
        let left = pictures.filter { !shown.contains($0.assetID) }
        let elsewhere = left.filter { picture in
            picture.light.map { !lately.suffix(4).contains($0) } ?? true
        }
        return elsewhere.max { $0.gladness < $1.gladness }
            ?? left.max { $0.gladness < $1.gladness }
    }
}

extension AppModel {
    /// One picture of every story the globe may tell.
    func openingPictures(on globe: GlobeModel) -> [OpeningPicture] {
        formingPosts.compactMap { post in
            let face = post.orderedAssetIDs.filter(mayOpenOnTheEarth).max {
                gladness(of: $0) < gladness(of: $1)
            }
            guard let face else { return nil }
            return OpeningPicture(
                id: post.id, assetID: face, gladness: gladness(of: face),
                light: light(of: face, on: globe)
            )
        }
    }

    /// The post with nothing in it but this picture, so that its page is laid out
    /// by the feed's own rules and wears the post's own words.
    func openingPost(of picture: OpeningPicture) -> PostSpec? {
        guard var post = formingPosts.first(where: { $0.id == picture.id })
        else { return nil }
        post.orderedAssetIDs = [picture.assetID]
        return post
    }

    func light(of assetID: String, on globe: GlobeModel) -> Int? {
        guard let place = assetRecord(for: assetID)?.coordinate,
              ReplayGeography.isValid(place)
        else { return nil }
        return globe.clusterIndex(near: place.latitude, longitude: place.longitude)
    }

    /// Shown to whoever is looking, before its owner has seen the feed: never a
    /// screen or a page of text, and only something Vision could name.
    private func mayOpenOnTheEarth(_ id: String) -> Bool {
        guard assetRecord(for: id)?.isScreenshot != true, isReadAndClear(id),
              let signals = visionSignals[id], !signals.isUtility,
              !CoreDedupePolicy.recordsAScreen(signals),
              (signals.textRegionCoverage ?? 0) <= 0.04
        else { return false }
        return !signals.faceRects.isEmpty || !signals.sceneLabels.isEmpty
    }
}
