import Foundation

/// One thing, one post.
///
/// A picture has a post to itself because a lens put it forward alone, or
/// because the editor cut its chapter down to it. Neither asks whether the
/// minutes around it are already in the feed. So the story that opens the feed
/// came back forty places later as the one picture its next chapter had left,
/// and two pictures of one moment ran as two posts with the same words.
///
/// A lone picture goes to the telling of its half hour. Two that are alone and
/// one moment are a post of two if they look it, and otherwise the better one.
extension FeedRanker {
    /// A pause this long ends one thing and begins the next.
    static let oneThing: TimeInterval = 30 * 60

    /// Returns the posts that gave their picture away or gave way, and those that
    /// now hold two pictures of one moment. Each of these two had earned a post,
    /// which is more than the exit knows when it takes such a pair for a retake.
    static func joinLoneMoments(
        selected: inout [Int],
        prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>],
        candidateRecipes: inout [String],
        assetsByID: [String: AssetRecord],
        looseBar: Double?,
        context: RankingContext
    ) -> (gone: [Int], pairs: Set<Int>) {
        guard !RuleSwitches.isDisabled("rank.oneThingOnePost") else { return ([], []) }
        let desk = EditorDesk(context: context, assetsByID: assetsByID)
        let sitting = PostCandidateGenerator.sittingChainGap
        let look = looseBar ?? context.configuration.coherenceAttachDistance

        func distance(_ a: String, _ b: String) -> Double? {
            ReplayMath.vectorDistance(
                context.signals[a]?.featureVector ?? [],
                context.signals[b]?.featureVector ?? []
            )
        }
        /// How long before or after the nearest picture of `host` this one was
        /// taken, if the two are one thing.
        func gap(_ id: String, _ host: Int) -> TimeInterval? {
            guard let date = assetsByID[id]?.creationDate,
                  context.prints.contains(id) == context.isOfPrints(prepared[host].spec)
            else { return nil }
            var nearest: (gap: TimeInterval, id: String)?
            for other in prepared[host].spec.orderedAssetIDs {
                guard let then = assetsByID[other]?.creationDate else { continue }
                let gap = abs(date.timeIntervalSince(then))
                if gap < nearest?.gap ?? .infinity { nearest = (gap, other) }
            }
            guard let nearest, nearest.gap <= oneThing else { return nil }
            // A bag keeps its frames; it has only told this if it shows it.
            if nearest.gap <= sitting { return nearest.gap }
            guard !isBag(host) else { return nil }
            let alike = distance(id, nearest.id).map { $0 <= look } ?? false
            return alike || (desk.presence(id) > 0 && desk.presence(nearest.id) > 0)
                ? nearest.gap : nil
        }
        func isAlone(_ index: Int) -> Bool {
            prepared[index].spec.orderedAssetIDs.count == 1
        }
        func isBag(_ index: Int) -> Bool {
            !isAlone(index)
                && RankingPolicy.isAggregateBag(RankingPolicy.mintedClusterID(
                    prepared[index].spec.provenance.clusterID
                ))
        }
        // Half of a partition is no telling, and a pair of years is full.
        let open = selected.filter { index in
            let spec = prepared[index].spec
            return !spec.orderedAssetIDs.isEmpty && spec.archetype != .thenAndNow
                && !RankingPolicy.isKindTelling(prepared[index].candidate.clusterID)
        }
        var pairs: [(gap: TimeInterval, lone: Int, host: Int)] = []
        for lone in open where isAlone(lone) {
            let id = prepared[lone].spec.orderedAssetIDs[0]
            for host in open where host != lone && (!isAlone(host) || lone < host)
                && context.phone(of: prepared[lone].spec) == context.phone(of: prepared[host].spec) {
                if let gap = gap(id, host) { pairs.append((gap, lone, host)) }
            }
        }
        pairs.sort { ($0.gap, $0.lone, $0.host) < ($1.gap, $1.lone, $1.host) }

        var pairsOfOneMoment: Set<Int> = []
        var home: [Int: Int] = [:]
        func whereabouts(_ index: Int) -> Int {
            var index = index
            while let next = home[index] { index = next }
            return index
        }
        for pair in pairs {
            var lone = whereabouts(pair.lone), host = whereabouts(pair.host)
            guard lone != host else { continue }
            if !isAlone(lone) { swap(&lone, &host) }
            guard isAlone(lone), let id = prepared[lone].spec.orderedAssetIDs.first
            else { continue }
            let loved = assetsByID[id]?.isFavorite == true
            var frames = prepared[host].spec.orderedAssetIDs
            if isBag(host) {
                if !loved { home[lone] = host }
                continue
            }
            // The same shot is the last look's to take down.
            guard !frames.contains(where: {
                SameShot.isSame(id, $0, in: context.sameShot)
            }), frames.count < max(4, context.configuration.montageMaximumFrames)
            else { continue }
            let isOneMoment = frames.count == 1 && PostVerdict.isOneMoment(
                frames + [id], signals: context.signals, assetsByID: assetsByID,
                configuration: context.configuration
            )
            if isOneMoment, distance(id, frames[0]).map({
                $0 <= context.configuration.openerSameLookDistance
            }) ?? true {
                let otherIsLoved = assetsByID[frames[0]]?.isFavorite == true
                guard !loved || !otherIsLoved else { continue }
                if loved != otherIsLoved
                    ? loved : desk.openingValue(id) > desk.openingValue(frames[0]) {
                    swap(&lone, &host)
                }
                home[lone] = host
                continue
            }
            let opener = openingFrame(of: [frames[0], id], desk: desk)
            if opener == id {
                frames.insert(id, at: 0)
            } else if let date = assetsByID[id]?.creationDate,
                      let after = frames.indices.dropFirst().first(where: {
                          (assetsByID[frames[$0]]?.creationDate ?? date) > date
                      }) {
                frames.insert(id, at: after)
            } else {
                frames.append(id)
            }
            take(lone, into: host, prepared: &prepared)
            show(
                frames, in: &prepared[host], assetsByID: assetsByID, context: context
            )
            reseat(
                frames, at: host, prepared: &prepared, descriptors: &descriptors,
                candidateAssetSets: &candidateAssetSets,
                candidateRecipes: &candidateRecipes,
                assetsByID: assetsByID, context: context
            )
            home[lone] = host
            if isOneMoment { pairsOfOneMoment.insert(host) }
        }
        let again = sameSideAgain(
            open.filter { home[$0] == nil && !isAlone($0) && !isBag($0) },
            prepared: prepared, desk: desk
        )
        let gone = selected.filter { home[$0] != nil || again.contains($0) }
        selected.removeAll { home[$0] != nil || again.contains($0) }
        return (gone, pairsOfOneMoment)
    }

    /// A long day is told by its sides: who came, what they saw. Two tellings
    /// of one outing with nobody in either are one side, and the plainer one
    /// is what the better one left over.
    private static func sameSideAgain(
        _ tellings: [Int], prepared: [PreparedPost], desk: EditorDesk
    ) -> Set<Int> {
        var sights: [String: [Int]] = [:]
        for index in tellings {
            let spec = prepared[index].spec
            guard let events = spec.provenance.eventIDs, events.count == 1,
                  spec.orderedAssetIDs.allSatisfy({ desk.signals[$0]?.faceCount == 0 })
            else { continue }
            sights[events[0] + " " + spec.headline, default: []].append(index)
        }
        func appeal(_ index: Int) -> Double {
            let best = prepared[index].spec.orderedAssetIDs
                .map { desk.appeal($0) }.sorted(by: >).prefix(3)
            return best.reduce(0, +) / Double(max(1, best.count))
        }
        var plainer: Set<Int> = []
        for same in sights.values where same.count > 1 {
            let best = same.max {
                let a = appeal($0), b = appeal($1)
                return a == b ? $0 > $1 : a < b
            }
            plainer.formUnion(same.filter { index in
                index != best && !prepared[index].spec.orderedAssetIDs.contains {
                    desk.assetsByID[$0]?.isFavorite == true
                }
            })
        }
        return plainer
    }

    /// What the host has to know about a frame from another post to draw it,
    /// and to be recognised as the telling of both.
    private static func take(
        _ lone: Int, into host: Int, prepared: inout [PreparedPost]
    ) {
        let guest = prepared[lone].spec
        prepared[host].spec.cropRects.merge(guest.cropRects) { own, _ in own }
        prepared[host].spec.videoTrims.merge(guest.videoTrims) { own, _ in own }
        let events = Set(prepared[host].spec.provenance.eventIDs ?? [])
            .union(guest.provenance.eventIDs ?? [])
        if !events.isEmpty { prepared[host].spec.provenance.eventIDs = events.sorted() }
        let cluster = prepared[host].spec.provenance.clusterID
        if cluster != guest.provenance.clusterID,
           RankingPolicy.mintedClusterID(cluster) == cluster {
            prepared[host].spec.provenance.clusterID = "occasion:\(cluster):folded"
        }
        if prepared[host].spec.archetype == .heroShot {
            prepared[host].spec.archetype = .montage
            prepared[host].candidate.archetype = .montage
        }
    }
}
