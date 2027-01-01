import Foundation
import ReplayCore
import UIKit

/// What the earth knows of the feed, and the picture of it that can be sent.
extension AppModel {
    /// Sends a picture of the last page: the earth with every place of this
    /// feed lit, and the numbers under it. No place is named.
    func shareTheEarth() {
        let posts = readablePosts, records = assetsByStableID, library = library
        let count = photosLookedAt, told = Self.counted(self.posts.count, "post")
        send(
            ActiveShare(postID: "earth", page: 0), isOne: true,
            again: { [weak self] in self?.shareTheEarth() }
        ) { folder, _ in
            let survey = await LibrarySurvey.of(posts, in: records)
            let since = await Task.detached(priority: .userInitiated) {
                LibrarySurvey.noun(for: library, calendar: SpokenDate.calendar())
            }.value
            let words = EarthPicture.Words(
                posts: told,
                places: survey.places.count,
                photographs: "\(count.formatted()) \(since)"
            )
            guard let picture = await EarthPicture.draw(survey, words: words)
            else { throw ShareError.failed }
            let file = try await Task.detached(priority: .userInitiated) {
                try ExportService.write(picture, at: folder.appending(path: ReplayMark.software))
            }.value
            return ([file], ShareSheet.head(EarthPicture.title, picture: EarthPicture.small(picture)))
        }
    }
}

extension EarthPicture {
    /// For the head of the share sheet, which makes a square of whatever it gets and would
    /// cut through the words under the earth. They stand beside it there.
    static func small(_ picture: CGImage) -> UIImage? {
        let side = picture.width
        // The middle of the earth is 256 points down.
        return picture.cropping(to: CGRect(
            x: 0, y: Int(256 * scale) - side / 2, width: side, height: side
        )).map(UIImage.init(cgImage:))
    }
}

extension LibrarySurvey {
    /// Of the photographs in these posts and nothing else.
    static func of(
        _ posts: [PostSpec], in records: [String: AssetRecord]
    ) async -> LibrarySurvey {
        await Task.detached(priority: .userInitiated) {
            let ids = Set(posts.flatMap(\.orderedAssetIDs))
            return LibrarySurvey(records: ids.compactMap { records[$0] })
        }.value
    }
}
