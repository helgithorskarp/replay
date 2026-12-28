import Foundation
import ReplayCore

/// What the earth knows of the feed, and the picture of it that can be sent.
extension AppModel {
    /// Sends a picture of the last page: the earth with every place of this
    /// feed lit, and the numbers under it. No place is named.
    func shareTheEarth() {
        cancelShare()
        let posts = readablePosts, records = assetsByStableID, library = library
        let count = photosLookedAt
        shareTask = Task {
            let survey = await LibrarySurvey.of(posts, in: records)
            let since = await Task.detached(priority: .userInitiated) {
                LibrarySurvey.noun(for: library, calendar: .current)
            }.value
            let words = EarthPicture.Words(
                posts: Self.counted(self.posts.count, "post"),
                places: survey.places.count,
                photographs: "\(count.formatted()) \(since)"
            )
            guard let picture = await EarthPicture.draw(survey, words: words),
                  !Task.isCancelled, let folder = try? ShareFolder.make() else { return }
            let file = await Task.detached(priority: .userInitiated) {
                try? ExportService.write(picture, at: folder.appending(path: ReplayMark.software))
            }.value
            guard let file else { return ShareFolder.remove(folder) }
            let head = await ShareSheet.head(EarthPicture.title, for: file)
            await ShareSheet.untilTheFeedIsFree()
            guard !Task.isCancelled else { return ShareFolder.remove(folder) }
            ShareSheet.present([file], head: head) { ShareFolder.remove(folder) }
        }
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
