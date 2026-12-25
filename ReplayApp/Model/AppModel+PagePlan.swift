import Foundation
import ReplayCore

/// The pages of a post: which photographs share one, and where each stands.
extension AppModel {
    /// Planned when somebody first asks, and kept until the feed changes or more
    /// is known about its photographs. A post is planned by itself, so a feed of
    /// any length costs a swipe the same.
    func plannedPages(for post: PostSpec) -> [PlannedPage] {
        _ = persistedStateRevision
        if let known = pagePlans[post] { return known }
        var records: [String: AssetRecord] = [:]
        for id in post.orderedAssetIDs { records[id] = assetsByStableID[id] }
        let pages = FeedPagePlanner.pages(
            of: post, on: devicePage, assetsByID: records
        ) { [persisted] id in
            records[id].map { TemplateFrame(record: $0, signals: persisted.signals[id]) }
        }
        pagePlans[post] = pages
        return pages
    }
}
