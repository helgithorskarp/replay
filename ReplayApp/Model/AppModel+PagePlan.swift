import Foundation
import ReplayCore

/// The pages of the feed, planned for the whole feed at once.
extension AppModel {
    /// The pages of one post, in the shapes the packer chose and the templates
    /// the library chose.
    func plannedPages(for post: PostSpec) -> [PlannedPage] {
        _ = persistedStateRevision
        if let cached = feedPagePlan?[post.id] { return cached }
        // A published post that the plan does not hold means the feed grew, so the
        // plan is made again: planned alone, the post would start a fresh
        // anti-repetition ledger. The composer is a left-to-right fold over `posts`,
        // so a longer prefix reproduces the existing pages and adds the new ones.
        if feedPagePlan == nil || posts.contains(where: { $0.id == post.id }) {
            rebuildFeedPagePlan()
            if let cached = feedPagePlan?[post.id] { return cached }
        }
        if let planned = strayPagePlans[post] { return planned }
        // A post that is not in the published queue, such as a loved one from an
        // earlier feed, still has to draw. It gets the same packing and a fresh ledger.
        var composer = FeedPageComposer()
        composer.beginPost()
        let planned = pagePlan(for: post, composer: &composer)
        strayPagePlans[post] = planned
        return planned
    }

    func rebuildFeedPagePlan() {
        var composer = FeedPageComposer()
        var plan: [String: [PlannedPage]] = [:]
        for post in posts {
            composer.beginPost()
            plan[post.id] = pagePlan(for: post, composer: &composer)
        }
        feedPagePlan = plan
    }

    func pagePlan(
        for post: PostSpec, composer: inout FeedPageComposer
    ) -> [PlannedPage] {
        var assetsForPost: [String: AssetRecord] = [:]
        for id in post.orderedAssetIDs {
            if let record = assetsByStableID[id] { assetsForPost[id] = record }
        }
        return FeedPagePlanner.plan(
            posts: [post],
            assetsByID: assetsForPost,
            templateFrame: templateFrame(for:),
            pageAspect: devicePageAspect,
            composer: &composer,
            // The full 768-d print, not the compact 64-d vector in the signals:
            // `sameMomentPageDistance` was fitted in the device's embedding space and
            // means nothing in the other. A frame with no print carries no opinion.
            vector: { [fullEmbeddings] id in
                fullEmbeddings[id].map { $0.map(Double.init) }
            }
        ).first ?? []
    }

    /// What one photograph brings to the template solver: its shape, the crop hints
    /// computed for it, and its average colour.
    func templateFrame(for id: String) -> TemplateFrame? {
        guard let record = assetsByStableID[id] else { return nil }
        return TemplateFrame(
            aspect: Double(max(1, record.pixelWidth))
                / Double(max(1, record.pixelHeight)),
            // The boxes live on the signal (the hint carries only their centre), so they
            // are handed across here. Empty for a frame scored before boxes were stored.
            hint: persisted.cropHints[id].map {
                TemplateCropHint(
                    $0, salientRects: persisted.signals[id]?.salientRects ?? []
                )
            },
            meanLinearRGB: persisted.signals[id]?.meanLinearRGB
        )
    }
}
