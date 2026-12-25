import ReplayCore
import SwiftUI

/// A photograph the earth opens on while the first feed is being made: one page
/// with the words of its post, and the place it was taken at.
struct OpeningPicture: Identifiable {
    /// Better first. A face is what somebody is glad to see again.
    enum Subject: Int, Comparable {
        case person, animal, scene

        static func < (a: Subject, b: Subject) -> Bool { a.rawValue < b.rawValue }
    }

    let id: String
    let assetID: String
    let subject: Subject
    /// Of the lights on the earth. Nil without a place, and it opens from the
    /// middle of the earth.
    let light: Int?

    /// The next one to show: people first, then animals, then places, and never
    /// back to a light that has only just been left while there is another.
    static func next(
        of pictures: [OpeningPicture], shown: Set<String>, lately: [Int]
    ) -> OpeningPicture? {
        let left = pictures.filter { !shown.contains($0.assetID) }
        let elsewhere = left.filter { picture in
            picture.light.map { !lately.suffix(4).contains($0) } ?? true
        }
        // `min` takes the first of equals, and the feed has put the best first.
        return elsewhere.min { $0.subject < $1.subject }
            ?? left.min { $0.subject < $1.subject }
    }
}

extension AppModel {
    /// One picture of every story the globe may tell.
    func openingPictures(on globe: GlobeModel) -> [OpeningPicture] {
        formingPosts.compactMap { post in
            let face = post.orderedAssetIDs.filter(mayOpenOnTheEarth).max {
                (visionSignals[$0]?.aestheticScore ?? 0)
                    < (visionSignals[$1]?.aestheticScore ?? 0)
            }
            guard let face else { return nil }
            return OpeningPicture(
                id: post.id, assetID: face, subject: openingSubject(of: face),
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

    private func openingSubject(of id: String) -> OpeningPicture.Subject {
        guard let signals = visionSignals[id] else { return .scene }
        if !signals.faceRects.isEmpty || signals.framing?.people.isEmpty == false {
            return .person
        }
        return signals.framing?.animals.isEmpty == false ? .animal : .scene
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
