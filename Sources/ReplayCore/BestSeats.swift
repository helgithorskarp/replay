import Foundation

/// The best pictures of an occasion get the seats.
///
/// A story is drawn for variety: a scene it does not hold yet counts for more than
/// any difference in quality, and a scene it holds is capped. So a tree trunk can
/// have a page while the best portrait of the same hour is in no post at all. This
/// looks at a finished post once more, beside everything its occasions left over.
///
/// Nothing is taken from another post, and only a picture that is alone gets company:
/// the others who were there. Everywhere else a picture comes in only when it is
/// clearly better, by the reading that decides what a post opens on. A second look at
/// one that stays only ever takes the seat of a face in the lens.
extension FeedRanker {
    struct BestSeats {
        var covers = 0
        var seats = 0
        var pages = 0
        var pairs: Set<Int> = []
        /// The pictures that gave up their seats and pages.
        var gone: Set<String> = []
    }

    /// By how much another take has to lead the opener, and another picture the one
    /// that leaves. In the units of `EditorDesk.lead`, where a clearly visible face
    /// is worth about one.
    private static let coverMargin = 0.5
    private static let seatMargin = 0.75
    /// The interest head likes a picture this much better than it likes most: then it
    /// needs no word from the labels to be let in.
    private static let goodEnoughForASeat = 0.52
    /// Further than this from every other picture of its post, a picture shows where
    /// else the day went.
    private static let elsewhereKilometers = 1.0

    /// `aside` are posts that take no part here and come back to the feed later:
    /// what they show is shown.
    static func seatTheBest(
        selected: [Int],
        aside: [Int] = [],
        prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>],
        candidateRecipes: inout [String],
        assetsByID: [String: AssetRecord],
        strictBar: Double? = nil,
        looseBar: Double?,
        postBar: Double,
        pageLaw: PageLaw,
        context: RankingContext
    ) -> BestSeats {
        var outcome = BestSeats()
        let seating = !RuleSwitches.isDisabled("rank.bestTakesTheSeat")
        let lastPages = !RuleSwitches.isDisabled("rank.plainPageGoes")
        guard seating || lastPages,
              !context.worthByID.isEmpty, !context.offered.isEmpty,
              let bars = repeatBars(
                  selected: selected, prepared: prepared, strictBar: strictBar,
                  looseBar: looseBar, context: context
              )
        else { return outcome }
        let desk = EditorDesk(context: context, assetsByID: assetsByID)
        let shapes = CaptureShapes(assets: context.assets)
        let sitting = PostCandidateGenerator.sittingChainGap
        let plainBar = EditorOverrides.double("FILLER", 0.40)

        func date(_ id: String) -> Date { assetsByID[id]?.creationDate ?? .distantPast }
        func distance(_ a: String, _ b: String) -> Double {
            ReplayMath.vectorDistance(
                context.signals[a]?.featureVector ?? [],
                context.signals[b]?.featureVector ?? []
            ) ?? .infinity
        }
        func isClean(_ id: String) -> Bool {
            guard let asset = assetsByID[id], let signal = context.signals[id]
            else { return false }
            return PostCandidateGenerator.coverIsClean(
                asset, signal: signal, configuration: context.configuration
            )
        }
        var shown = Set(context.feedState.queue.flatMap(\.orderedAssetIDs))
        for index in aside { shown.formUnion(prepared[index].spec.orderedAssetIDs) }
        // Who tells an occasion, and which of its pictures nobody shows.
        var tellings: [String: [Int]] = [:]
        for index in selected {
            shown.formUnion(prepared[index].spec.orderedAssetIDs)
            for event in Set(prepared[index].spec.orderedAssetIDs
                .compactMap { context.eventOfAsset[$0] }) {
                tellings[event, default: []].append(index)
            }
        }
        var left: [Int: [String]] = [:]
        for asset in context.assets where context.offered.contains(asset.stableID)
            && !shown.contains(asset.stableID) {
            let id = asset.stableID
            guard let event = context.eventOfAsset[id], let hosts = tellings[event],
                  let signal = context.signals[id], desk.worth[id] != nil,
                  !desk.isDoubted(id), !desk.isMadeOnAScreen(id),
                  !isMadeOnAScreen(id, shapes: shapes, desk: desk),
                  !isUnwitnessed(id, shapes: shapes, desk: desk),
                  desk.appeal(id) >= goodEnoughForASeat
                    || PostCandidateGenerator.pageAnchorVerdict(
                        asset: asset, signal: signal,
                        configuration: context.configuration, worth: desk.worth[id]
                    ).eligible,
                  asset.provenance.isWitnessed || isClean(id)
            else { continue }
            // It belongs to the telling it was taken in the middle of.
            var home: (index: Int, away: TimeInterval)?
            for host in hosts {
                for other in prepared[host].spec.orderedAssetIDs {
                    let away = abs(date(other).timeIntervalSince(asset.creationDate))
                    if away < home?.away ?? .infinity { home = (host, away) }
                }
            }
            if let home { left[home.index, default: []].append(id) }
        }
        /// Nobody shows this picture yet, except perhaps the one it takes over from.
        func isNew(_ id: String, but leaving: String) -> Bool {
            guard let asset = assetsByID[id] else { return false }
            return !shown.contains { other in
                other != leaving && assetsByID[other].map {
                    SameShot.isSame(asset, $0, in: context.sameShot)
                } == true
            }
        }

        /// The same scene again, or the same minutes from a step to the side.
        func isSecondLook(_ id: String, at other: String) -> Bool {
            let apart = distance(id, other)
            return apart <= context.configuration.sceneGroupDistance
                || (apart <= bars.loose
                    && abs(date(id).timeIntervalSince(date(other))) <= sitting)
                || isTwin(id, other)
        }
        /// Taken in the same few seconds, with nobody new in it.
        func isTwin(_ id: String, _ other: String) -> Bool {
            id != other && abs(date(id).timeIntervalSince(date(other)))
                <= context.configuration.sameMomentWindow
                && !SameShot.isNewCast(context.signals[id], context.signals[other])
        }
        func isElsewhere(_ id: String, from ids: [String]) -> Bool {
            guard let here = assetsByID[id]?.coordinate else { return false }
            let others = ids.filter { $0 != id }.compactMap { assetsByID[$0]?.coordinate }
            return !others.isEmpty && others.allSatisfy {
                ReplayMath.haversineKilometers(here, $0) > elsewhereKilometers
            }
        }
        /// The photographs of a post taken in one go with this one.
        func sittingOf(_ id: String, in ids: [String]) -> [String] {
            guard !desk.isClip(id) else { return [] }
            let stills = ids.filter { $0 != id && !desk.isClip($0) }
                .sorted { date($0) < date($1) }
            var chain: [String] = []
            var edge = date(id)
            for other in stills.reversed() where date(other) <= date(id) {
                guard edge.timeIntervalSince(date(other)) <= sitting else { break }
                chain.append(other)
                edge = date(other)
            }
            edge = date(id)
            for other in stills where date(other) > date(id) {
                guard date(other).timeIntervalSince(edge) <= sitting else { break }
                chain.append(other)
                edge = date(other)
            }
            return chain
        }
        /// What a post loses with a picture. An animal in it counts for something too,
        /// a face pressed into the lens against it, and so does another picture of the
        /// same minutes that stays.
        func stake(_ id: String, in ids: [String]) -> Double {
            let twin = ids.contains { isTwin(id, $0) }
            return desk.lead(id)
                + (desk.hasLife(id) ? 0.3 : 0)
                - (twin ? 1.25 : 0)
                - (desk.isInTheLens(id) ? 1 : 0)
        }

        for index in selected {
            var pool = seating ? left[index] ?? [] : []
            let spec = prepared[index].spec
            guard spec.archetype != .thenAndNow,
                  !prepared[index].candidate.clusterID.contains("subject:")
            else { continue }
            var ids = spec.orderedAssetIDs
            pool.sort {
                let a = desk.lead($0), b = desk.lead($1)
                return a == b ? $0 < $1 : a > b
            }
            func isLoved(_ id: String) -> Bool { assetsByID[id]?.isFavorite == true }
            func swap(_ old: String, for new: String, why: String) {
                PostGenerationTrace.log(
                    spec.provenance.clusterID,
                    "seats \(why): \(new.prefix(8)) "
                        + String(format: "%.2f", desk.lead(new))
                        + " for \(old.prefix(8)) "
                        + String(format: "%.2f", desk.lead(old))
                        + String(format: " apart %.2f", distance(old, new))
                        + " after \(Int(date(new).timeIntervalSince(date(old)))) s"
                )
                shown.remove(old)
                shown.insert(new)
                pool.removeAll { $0 == new }
            }

            // The take of the first moment that makes the best cover.
            if let cover = ids.first, !isLoved(cover),
               let take = pool.first(where: { id in
                   isClean(id) && desk.appeal(id) >= desk.appeal(cover) - 0.05
                       && abs(date(id).timeIntervalSince(date(cover))) <= sitting
                       && !SameShot.isNewCast(
                           context.signals[id], context.signals[cover]
                       )
                       && distance(id, cover) <= bars.loose
                       && !ids.dropFirst().contains { isSecondLook(id, at: $0) }
                       && isNew(id, but: cover)
               }), desk.lead(take) >= desk.lead(cover) + coverMargin {
                ids[0] = take
                swap(cover, for: take, why: "cover")
                outcome.covers += 1
            }

            func pages(_ ids: [String]) -> [[String]] {
                var drawn = spec
                drawn.orderedAssetIDs = ids
                return pageLaw.pages(of: drawn).map(\.assetIDs)
            }
            // Three friends side by side, and minutes earlier the whole table. Only the
            // first had a post, because no second telling of an occasion may run. A view
            // nobody stands in keeps its page to itself.
            if ids.count == 1, let one = ids.first, !desk.isClip(one),
               SameShot.mainFaces(context.signals[one]) > 0,
               let other = pool.first(where: { id in
                   !desk.isClip(id) && !desk.isInTheLens(id) && desk.appeal(id) >= postBar
                       && SameShot.mainFaces(context.signals[id])
                           > SameShot.mainFaces(context.signals[one])
                       && SameShot.isNewCast(context.signals[id], context.signals[one])
                       && abs(date(id).timeIntervalSince(date(one))) <= oneThing
                       && !isSecondLook(id, at: one) && isNew(id, but: "")
               }) {
                PostGenerationTrace.log(
                    spec.provenance.clusterID,
                    "seats company: \(other.prefix(8)) beside \(one.prefix(8))"
                )
                ids.append(other)
                shown.insert(other)
                pool.removeAll { $0 == other }
                if prepared[index].spec.archetype == .heroShot {
                    prepared[index].spec.archetype = .montage
                    prepared[index].candidate.archetype = .montage
                }
                outcome.pairs.insert(index)
            } else if ids.count > 1, !RankingPolicy.isKindTelling(
                prepared[index].candidate.clusterID
            ) {
                var changes = ids.count / 2
                for id in pool {
                    guard changes > 0 else { break }
                    let when = date(id)
                    let like = ids.filter { isSecondLook(id, at: $0) }
                    // Two people again before the view the post opens on, and another
                    // two: better than one face pressed into the lens.
                    let besideTheCover = like == [ids[0]] && desk.presence(id) >= 1.5
                    guard like.count <= 1, like.first != ids[0] || besideTheCover
                    else { continue }
                    // Variety stays: no more than half the pictures, or two, are of as
                    // many people.
                    let company = desk.presence(id) > 0 ? ids.filter {
                        desk.presence($0) > 0 && !like.contains($0)
                            && !SameShot.isNewCast(
                                context.signals[id], context.signals[$0]
                            )
                    }.count : 0
                    guard company < max(2, ids.count / 2) else { continue }
                    // One sitting keeps its few pictures: a further one takes the
                    // place of one of them.
                    let taken = sittingOf(id, in: ids)
                    let isFull = taken.count
                        >= context.configuration.maximumFramesPerSceneGroup
                    let events = Dictionary(grouping: ids) { context.eventOfAsset[$0] }
                    let event = context.eventOfAsset[id]
                    let leaver = (like.isEmpty ? Array(ids.dropFirst())
                        : besideTheCover ? ids.dropFirst().filter(desk.isInTheLens) : like)
                        .filter { old in
                            guard !isFull || (old != ids[0] && taken.contains(old))
                            else { return false }
                            let own = context.eventOfAsset[old]
                            return desk.appeal(old) < loneLeftoverBar
                                && (desk.isFiller(old, bar: plainBar)
                                    || !desk.isClip(old)
                                    && (own == event || (events[own]?.count ?? 0) > 1))
                        }
                        .min {
                            let a = stake($0, in: ids), b = stake($1, in: ids)
                            return a == b ? $0 < $1 : a < b
                        }
                    guard let leaver,
                          desk.lead(id) >= stake(leaver, in: ids) + seatMargin,
                          let at = ids.firstIndex(of: leaver),
                          isNew(id, but: leaver) else { continue }
                    var next = ids
                    next.remove(at: at)
                    let place = next.indices.dropFirst().first { date(next[$0]) > when }
                    next.insert(id, at: place ?? next.count)
                    // A better picture is not worth a page more to swipe.
                    guard pages(next).count <= pages(ids).count else { continue }
                    ids = next
                    swap(leaver, for: id, why: "seat")
                    outcome.seats += 1
                    changes -= 1
                }
            }
            // A plain picture nobody is in has a corner of a page, never one to itself.
            // A longer story does not end on the least of its pictures alone either.
            if lastPages, ids.count > 1 {
                let drawn = pages(ids)
                let alone = Set(drawn.filter { $0.count == 1 }.joined())
                let ending = drawn.last?.count == 1 ? drawn.last?.first : nil
                let least = ids.min { desk.lead($0) < desk.lead($1) }
                for id in ids.dropFirst().reversed() where alone.contains(id)
                    && !isLoved(id) && desk.presence(id) == 0 {
                    let trails = id == ending && id == least && ids.count > 3
                        && !desk.hasLife(id) && !desk.isLooker(id)
                        && desk.appeal(id) < loneLeftoverBar
                        && !isElsewhere(id, from: ids)
                    guard trails || desk.isFiller(id, bar: plainBar)
                    else { continue }
                    let rest = ids.filter { $0 != id }
                    // The only picture that knows where it was names the post.
                    guard assetsByID[id]?.coordinate == nil
                        || rest.contains(where: { assetsByID[$0]?.coordinate != nil })
                    else { continue }
                    // One picture has to be a post by itself, and one that nothing
                    // vouches for is refused as such. Two looks at one moment are a
                    // post only beside a third.
                    let holds = rest.count > 1
                        ? !PostVerdict.isOneMoment(
                            rest, signals: context.signals, assetsByID: assetsByID,
                            configuration: context.configuration
                        )
                        : assetsByID[rest[0]]?.provenance.isWitnessed == true
                            && desk.appeal(rest[0]) >= loneLeftoverBar
                            && !desk.isClip(rest[0]) && !desk.isHardToCarryAlone(rest[0])
                    guard holds else { break }
                    // The other pages stay as they are drawn.
                    guard pages(rest) == pages(ids).filter({ $0 != [id] })
                    else { continue }
                    PostGenerationTrace.log(
                        spec.provenance.clusterID, "seats page: \(id.prefix(8)) goes"
                    )
                    ids = rest
                    shown.remove(id)
                    outcome.pages += 1
                }
            }
            guard ids != spec.orderedAssetIDs else { continue }
            outcome.gone.formUnion(Set(spec.orderedAssetIDs).subtracting(ids))
            show(ids, in: &prepared[index], assetsByID: assetsByID, context: context)
            reseat(
                ids, at: index, prepared: &prepared, descriptors: &descriptors,
                candidateAssetSets: &candidateAssetSets,
                candidateRecipes: &candidateRecipes,
                assetsByID: assetsByID, context: context
            )
        }
        return outcome
    }
}
