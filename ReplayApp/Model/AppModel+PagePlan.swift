import Foundation
import ReplayCore

/// The pages of the feed, planned for the whole feed at once.
extension AppModel {
    /// The pages of one post, in the shapes the packer chose and the templates
    /// the library chose.
    func plannedPages(for post: PostSpec) -> [PlannedPage] {
        _ = persistedStateRevision
        if let cached = feedPagePlan?[post.id] { return cached }
        // A PUBLISHED POST THE PLAN HAS NEVER HEARD OF MEANS THE FEED GREW.
        //
        // This used to fall straight through to the one-post fallback below,
        // which is a fresh anti-repetition ledger — correct for a preview,
        // wrong for a post that has neighbours, and permanently wrong, because
        // nothing would ever plan it in company again. That was survivable
        // while every depth change threw the plan away; now that a deeper
        // prefix keeps it (see the publish in the indexing loop), the growth
        // has to be planned here instead. The composer is a left-to-right fold
        // over `posts`, so replanning a longer prefix reproduces the existing
        // pages exactly and adds the new ones with the ledger they belong to.
        if feedPagePlan == nil || posts.contains(where: { $0.id == post.id }) {
            rebuildFeedPagePlan()
            if let cached = feedPagePlan?[post.id] { return cached }
        }
        if let planned = strayPagePlans[post] { return planned }
        // A post the reader can see that is not in the published queue — one
        // they loved in an earlier feed — still has to draw. It gets the same
        // packing and a fresh ledger, which is exactly one post's worth of
        // anti-repetition and honest about it.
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
            // THE 768-d PRINT, never `persisted.signals[id].featureVector`.
            // The packer refuses to put two frames of one continuous take on
            // one page and the bar it uses (`sameMomentPageDistance`) was
            // fitted in the device's own embedding space; the compact 64-d
            // fallback is a different geometry, at 8% of the resolution, and
            // reading it here would apply a bar that means nothing in it. A
            // frame with no print carries no opinion, which is the same
            // answer this call gave before the argument existed.
            vector: { [fullEmbeddings] id in
                fullEmbeddings[id].map { $0.map(Double.init) }
            }
        ).first ?? []
    }

    /// What one photograph brings to the template solver: its shape, the crop
    /// hints the device already computed for it, and the colour it averages to.
    ///
    /// The hints have been persisted for every asset since long before this and
    /// had never been drawn: every display path was aspect-fit. This is the
    /// read that puts them on screen.
    func templateFrame(for id: String) -> TemplateFrame? {
        guard let record = assetsByStableID[id] else { return nil }
        return TemplateFrame(
            aspect: Double(max(1, record.pixelWidth))
                / Double(max(1, record.pixelHeight)),
            // The boxes live on the SIGNAL, not on the hint — the hint has
            // only ever carried their centre — so they are read here and
            // handed across. Empty for any frame scored before they were
            // persisted, which is "never asked", not "no subject".
            hint: persisted.cropHints[id].map {
                TemplateCropHint(
                    $0, salientRects: persisted.signals[id]?.salientRects ?? []
                )
            },
            meanLinearRGB: persisted.signals[id]?.meanLinearRGB
        )
    }
}
