import Foundation

/// Lone pictures that belong together become one post.
///
/// Pictures of one kind of thing, taken on different days, would each be a post of one
/// picture, far from each other. A rule says which of them belong together, and one step
/// makes the post. It stands where the first of them stood and keeps that one's id, and
/// nothing else moves.
extension FeedRanker {
    /// What a gathered post is known by. It tells no occasion: under the name of one of its
    /// days, the next pass would take it for a telling of that day.
    static let gathered = "gathered:"
    /// The first screenfuls stay as they are.
    private static let untouchedPosts = 10
    /// Nearer than this two pictures are the same one again.
    private static let sameAgain = 0.4

    /// A post of one still picture.
    private struct Lone {
        var at: Int
        var index: Int
        var id: String
        var day: Int
        /// Where its heading says that it was taken.
        var place: String?
    }

    /// Returns the posts whose picture went into another, and the posts that were in the feed
    /// before and took one in.
    static func gather(
        selected: inout [Int], prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord], context: RankingContext
    ) -> (gone: [Int], grown: [PostSpec]) {
        // As `tellTogether`: a first feed does not wait for it. And what comes into a finished
        // one is new, and has a place in front. In a month that was made in spring nobody
        // would meet it.
        guard !context.isFirstChapter, !context.feedIsFinished else { return ([], []) }
        let choices = context.feedState.readerChoices, queue = context.feedState.queue
        func isJudged(_ spec: PostSpec) -> Bool {
            choices.isLoved(spec) || context.feedState.likedPostIDs.contains(spec.id)
                || choices.mostlyRepeatsAHiddenStory(spec.orderedAssetIDs)
        }
        func day(_ id: String) -> Int? {
            assetsByID[id].flatMap {
                PlaceIdentity.localDayIndex(for: $0, deviceTimeZone: context.deviceTimeZone)
            }
        }
        let alone = selected.enumerated().compactMap { at, index -> Lone? in
            let spec = prepared[index].spec
            guard spec.orderedAssetIDs.count == 1, let id = spec.orderedAssetIDs.first,
                  spec.archetype != .thenAndNow, let asset = assetsByID[id],
                  asset.mediaType != .video, let day = day(id) else { return nil }
            return Lone(
                at: queue.count + at, index: index, id: id, day: day,
                place: spec.captionInputs.flatMap(TimePlaceCaption.placeName)
            )
        }
        // A heart in Photos keeps nobody apart: its picture is as large in here. But a heading
        // says 'Christmas 2025' of one day only.
        var free = alone.filter { one in
            let spec = prepared[one.index].spec
            return one.at >= untouchedPosts && !isJudged(spec) && spec.captionInputs?.holiday == nil
        }
        var gone: [Int] = [], grown: [PostSpec] = []
        func take(_ group: [Lone]) {
            free.removeAll { one in group.contains { $0.index == one.index } }
        }
        /// Puts them into the one of them that comes first.
        func join(_ group: [Lone], byTheClock: Bool = false) {
            guard let host = group.min(by: { $0.at < $1.at }) else { return }
            prepared[host.index] = together(
                prepared[host.index],
                group.filter { $0.index != host.index }.map { prepared[$0.index].spec },
                byTheClock: byTheClock, assetsByID: assetsByID, context: context
            )
            gone += group.map(\.index).filter { $0 != host.index }
            take(group)
        }

        // One that got a heart is that post again when the feed is made anew.
        for loved in choices.loved.map(\.post)
        where loved.provenance.clusterID.hasPrefix(gathered) {
            let its = alone.filter {
                loved.orderedAssetIDs.contains($0.id)
                    && prepared[$0.index].spec.madeOf == nil && !gone.contains($0.index)
            }
            let oldest = its.min { ($0.day, $0.id) < ($1.day, $1.id) }
            if its.count > 1 { join(its, byTheClock: oldest?.id == loved.orderedAssetIDs[0]) }
        }

        if !RuleSwitches.isDisabled("rank.lonesOfAKind") {
            for group in lookalikes(among: free, context: context) { join(group, byTheClock: true) }
        }
        selected.removeAll(where: Set(gone).contains)
        return (gone, grown)
    }

    /// How sure the phone is of this word for the picture.
    private static func shows(_ id: String, _ word: String, context: RankingContext) -> Double {
        context.signals[id]?.sceneLabels.filter { $0.label == word }.map(\.confidence).max() ?? 0
    }

    /// The post with these pictures too, by the clock, and unless it is told by nothing else,
    /// behind the one it opens on.
    private static func together(
        _ host: PreparedPost, _ guests: [PostSpec], byTheClock: Bool = false,
        assetsByID: [String: AssetRecord], context: RankingContext
    ) -> PreparedPost {
        func date(_ id: String) -> Date { assetsByID[id]?.creationDate ?? .distantPast }
        var post = host
        let parts = (host.spec.madeOf ?? [host.spec]) + guests
        for guest in guests { post.spec.cropRects.merge(guest.cropRects) { own, _ in own } }
        let first = byTheClock ? [] : host.spec.orderedAssetIDs.prefix(1)
        post.spec.orderedAssetIDs = first
            + (host.spec.orderedAssetIDs.dropFirst(first.count) + guests.flatMap(\.orderedAssetIDs))
            .sorted { (date($0), $0) < (date($1), $1) }
        // What somebody met alone while this was made comes back alone, and a page that was
        // full stays a page.
        post.spec.madeOf = parts
        if post.spec.archetype == .heroShot { post.spec.archetype = .montage }
        post.candidate.archetype = post.spec.archetype
        let events = parts.flatMap { $0.provenance.eventIDs ?? [] }
        if !events.isEmpty { post.spec.provenance.eventIDs = Set(events).sorted() }
        // A stretch of time, which keeps no day from being told.
        post.spec.provenance.lens = .season
        if !post.spec.provenance.clusterID.hasPrefix(gathered) {
            post.spec.provenance.clusterID = gathered + post.spec.orderedAssetIDs[0]
        }
        refreshCaptionAfterTrim(&post, assetsByID: assetsByID, context: context)
        // A place only if it is the place of every one of them.
        let places = Set((parts + [post.spec]).map {
            $0.captionInputs.flatMap(TimePlaceCaption.placeName)
        })
        if places.count > 1, var inputs = post.spec.captionInputs {
            (inputs.placeName, inputs.venueName) = (nil, nil)
            restamp(&post, from: inputs)
        }
        return post
    }

    /// Lone pictures of one kind of thing, such as birds or cats.
    ///
    /// The look makes the group and not the calendar, or it would be a page of what a month
    /// left over. So every one looks like every other and none is the same view again, no two
    /// are of one day, and what is nearest comes together first. A flower from one town and one
    /// from another say more by themselves than three flowers of two years.
    private static func lookalikes(among alone: [Lone], context: RankingContext) -> [[Lone]] {
        let alike = 0.84, least = 3, most = 5
        // Somebody seen from behind has no face and is no thing, nor is whoever wears a diaper.
        let things = alone.filter { one in
            context.signals[one.id]?.faceCount == 0
                && ["people", "baby", "child", "adult", "crowd"]
                .allSatisfy { shows(one.id, $0, context: context) < 0.3 }
                && shows(one.id, "diaper", context: context) < 0.05
        }
        var apart: [[Int]: Double] = [:]
        var pairs: [(look: Double, one: Int, other: Int)] = []
        for one in things.indices {
            for other in things.indices.dropFirst(one + 1)
            where things[one].day != things[other].day && things[one].place == things[other].place {
                if let look = ReplayMath.vectorDistance(
                    context.signals[things[one].id]?.featureVector ?? [],
                    context.signals[things[other].id]?.featureVector ?? []
                ), look >= sameAgain, look <= alike {
                    apart[[one, other]] = look
                    pairs.append((look, one, other))
                }
            }
        }
        var groups = things.indices.map { [$0] }
        var home = Array(things.indices)
        for (look, a, b) in pairs.sorted(by: <) {
            let one = home[a], other = home[b]
            // Two groups are one when the two farthest in them are near enough.
            guard one != other, groups[one].count + groups[other].count <= most,
                  groups[one].allSatisfy({ a in
                      groups[other].allSatisfy { b in
                          apart[[min(a, b), max(a, b)]].map { $0 <= look } ?? false
                      }
                  }) else { continue }
            groups[one] += groups[other]
            for moved in groups[other] { home[moved] = one }
            groups[other] = []
        }
        return groups.filter { $0.count >= least }.map { $0.map { things[$0] } }
    }
}

extension RankingContext {
    /// The posts that stand in the feed, for whoever counts them: a gathered one is the lone
    /// pictures it was made of. Counted as one post it would leave their seats free, and the
    /// next opening would fill them with what this feed had turned away.
    var postsCounted: [PostSpec] {
        feedState.queue.flatMap { post -> [PostSpec] in
            guard post.provenance.clusterID.hasPrefix(FeedRanker.gathered) else { return [post] }
            return post.orderedAssetIDs.map { id in
                if let part = post.madeOf?.first(where: { $0.orderedAssetIDs == [id] }) { return part }
                var lone = post
                (lone.orderedAssetIDs, lone.archetype, lone.madeOf) = ([id], .heroShot, nil)
                return lone
            }
        }
    }
}
