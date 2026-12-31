import Foundation

/// Lone pictures that belong together become one post.
///
/// Whoever has a small child takes a picture of it nearly every day, and each was a post of
/// its own, one after the other. So was what a week away left over beside the posts of its
/// days. A rule says which of them belong together, and one step makes the post. It stands
/// where the first of them stood and keeps that one's id, and nothing else moves.
extension FeedRanker {
    /// What a gathered post is known by. It tells no occasion: under the name of one of its
    /// days, the next pass would take it for a telling of that day.
    static let gathered = "gathered:"
    /// The first screenfuls stay as they are.
    private static let untouchedPosts = 10
    /// Nearer than this two pictures are the same one again.
    private static let sameAgain = 0.4

    /// A post of one still picture, or a small one of a journey.
    private struct Lone {
        var at: Int
        var index: Int
        var id: String
        var day: Int
        /// Where its heading says that it was taken.
        var place: String?
        var holiday: String?
    }

    /// Returns the posts whose picture went into another, and the posts that were in the feed
    /// before and took one in.
    static func gather(
        selected: inout [Int], prepared: inout [PreparedPost],
        assetsByID: [String: AssetRecord], context: RankingContext, withJourneys: Bool = true
    ) -> (gone: [Int], grown: [PostSpec]) {
        // A first feed does not wait for it, because its opening stays as it is here. And what
        // comes into a finished one is new, and has a place in front. In a month that was made
        // in spring nobody would meet it.
        guard !context.isFirstChapter else { return ([], []) }
        // A month, a kind of picture and a ground go on until the last one is known. A journey
        // that has been looked at is over.
        let isWaiting = context.isStoryByStory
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
        /// The posts about an animal that tell a time of it once more. A post with a heart is
        /// told where the feed shows it. When everything is made anew it may be gone, and then
        /// it speaks for nothing.
        func toldAgain(among new: [Int]) -> [Int] {
            let judged = new.map { prepared[$0].spec }.filter(isJudged)
            return tellEachTimeOfTheAnimalOnce(
                of: new.filter { !isJudged(prepared[$0].spec) }, in: queue + new.map { prepared[$0].spec },
                prepared: &prepared, standing: queue + judged,
                assetsByID: assetsByID, context: context, day: day
            )
        }
        guard !context.feedIsFinished else {
            let gone = withJourneys ? toldAgain(among: selected) : []
            selected.removeAll(where: Set(gone).contains)
            return (gone, [])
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
        // says 'Christmas 2025' of one day only. And the clock of an old print tells when it was
        // scanned: its child may be a grandmother now.
        var free = alone.filter { one in
            let spec = prepared[one.index].spec
            return one.at >= untouchedPosts && !isJudged(spec) && spec.captionInputs?.holiday == nil
                && !context.prints.contains(one.id)
        }
        var gone: [Int] = [], grown: [PostSpec] = []
        func take(_ group: [Lone]) {
            free.removeAll { one in group.contains { $0.index == one.index } }
        }
        /// Puts them into the one of them that comes first.
        func join(_ group: [Lone], byTheClock: Bool = false, opening: String? = nil) {
            guard let host = group.min(by: { $0.at < $1.at }) else { return }
            prepared[host.index] = together(
                prepared[host.index],
                group.filter { $0.index != host.index }.map { prepared[$0.index].spec },
                byTheClock: byTheClock, opening: opening, assetsByID: assetsByID, context: context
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

        if !isWaiting, !RuleSwitches.isDisabled("rank.childByMonth"),
           let child = SmallChild(with: free.map(\.id), context: context, day: day) {
            // A month that is told takes in what came since, unless somebody has read it.
            let read = ReplayPipeline.seenPostIDs(in: context.feedState)
            for (at, post) in queue.enumerated()
            where at >= untouchedPosts && post.provenance.clusterID.hasPrefix(gathered)
                && !read.contains(post.id) && !isJudged(post) {
                let more = child.month(
                    from: child.inOneRegion(free, with: post.orderedAssetIDs), joining: post.orderedAssetIDs
                )
                guard let first = more.first else { continue }
                var host = prepared[first.index]
                host.spec = post
                grown.append(together(
                    host, more.map { prepared[$0.index].spec },
                    assetsByID: assetsByID, context: context
                ).spec)
                gone += more.map(\.index)
                take(more)
            }
            for (kind, least) in SmallChild.least {
                var left = free.filter { child.kind($0.id) == kind }
                    .sorted { ($0.day, $0.id) < ($1.day, $1.id) }
                while let first = left.first {
                    var month = child.month(from: left, joining: [])
                    if month.count >= least {
                        let told = child.months(of: month, from: left, least: least)
                        told.forEach { join($0) }
                        month += told.joined()
                    } else {
                        month = [first]
                    }
                    left.removeAll { one in month.contains { $0.index == one.index } }
                }
            }
        }
        if !isWaiting, !RuleSwitches.isDisabled("rank.lonesOfAKind") {
            for group in lookalikes(among: free, context: context) { join(group, byTheClock: true) }
        }
        if withJourneys {
            gone += toldAgain(among: selected.filter { !gone.contains($0) })
        }
        // Clips too. What came by message says when it came, and not when that was.
        func small(withHolidays: Bool = false) -> [(post: Lone, ids: [String])] {
            selected.enumerated().compactMap { at, index in
                let spec = prepared[index].spec, ids = spec.orderedAssetIDs
                guard queue.count + at >= untouchedPosts, !gone.contains(index), ids.count <= 3,
                      spec.archetype != .thenAndNow, !isJudged(spec),
                      withHolidays || spec.captionInputs?.holiday == nil,
                      !spec.provenance.clusterID.contains("subject:"),
                      !spec.provenance.clusterID.hasPrefix(gathered),
                      !ids.contains(where: {
                          context.prints.contains($0)
                              || context.arrived.contains($0) && assetsByID[$0]?.coordinate == nil
                      }),
                      let id = ids.first, let day = day(id) else { return nil }
                return (Lone(
                    at: queue.count + at, index: index, id: id, day: day,
                    place: spec.captionInputs.flatMap(TimePlaceCaption.placeName),
                    holiday: spec.captionInputs?.holiday
                ), ids)
            }
        }
        lazy var desk = EditorDesk(context: context, assetsByID: assetsByID)
        func join(_ groups: [[Lone]]) {
            for group in groups {
                join(group, opening: openingFrame(
                    of: group.flatMap { prepared[$0.index].spec.orderedAssetIDs }, desk: desk
                ))
            }
        }
        if withJourneys, !RuleSwitches.isDisabled("rank.oneJourneyOnePost"),
           let journeys = Journeys(context.placeIdentity, configuration: context.configuration) {
            join(journeys.groups(
                small(withHolidays: true), assetsByID: assetsByID, context: context, day: day
            ))
        }
        if withJourneys, !isWaiting, !RuleSwitches.isDisabled("rank.oneGroundOnePost") {
            join(grounds(among: small(), assetsByID: assetsByID, context: context, day: day))
        }
        selected.removeAll(where: Set(gone).contains)
        return (gone, grown)
    }

    /// How sure the phone is of this word for the picture.
    private static func shows(_ id: String, _ word: String, context: RankingContext) -> Double {
        context.signals[id]?.sceneLabels.filter { $0.label == word }.map(\.confidence).max() ?? 0
    }

    /// The post with these pictures too, by the clock, and unless it is told by nothing else,
    /// behind the one it opens on, which for a journey is `opening`.
    private static func together(
        _ host: PreparedPost, _ guests: [PostSpec], byTheClock: Bool = false, opening: String? = nil,
        assetsByID: [String: AssetRecord], context: RankingContext
    ) -> PreparedPost {
        func date(_ id: String) -> Date { assetsByID[id]?.creationDate ?? .distantPast }
        var post = host
        let posts = [host.spec] + guests, parts = posts.flatMap(parts)
        for guest in guests { post.spec.cropRects.merge(guest.cropRects) { own, _ in own } }
        let first = byTheClock ? [] : [opening ?? host.spec.orderedAssetIDs[0]]
        post.spec.orderedAssetIDs = first + posts.flatMap(\.orderedAssetIDs)
            .filter { !first.contains($0) }.sorted { (date($0), $0) < (date($1), $1) }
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
        // A place only if it is the place of every one of them. On a journey the namer has asked
        // that of each, and one that does not know where it was goes by the one before it. In a
        // month it can be from anywhere.
        let places = Set((parts + [post.spec]).map {
            $0.captionInputs.flatMap(TimePlaceCaption.placeName)
        })
        if opening == nil || context.placeNamer == nil, places.count > 1,
           var inputs = post.spec.captionInputs {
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

    /// How far apart two pictures of the same people or thing on one day may be (`tellTogether`).
    private static let sameThing = 0.78

    private static func look(_ id: String, _ other: String, context: RankingContext) -> Double? {
        ReplayMath.vectorDistance(
            context.signals[id]?.featureVector ?? [], context.signals[other]?.featureVector ?? []
        )
    }

    private static func isNew(
        _ id: String, beside others: [String], context: RankingContext
    ) -> Bool {
        others.allSatisfy { look(id, $0, context: context).map { $0 >= sameAgain } ?? false }
    }

    /// Each of its pictures has another of the same thing beside it.
    private static func isTold(_ ids: [String], context: RankingContext) -> Bool {
        ids.count > 1 && ids.allSatisfy { id in
            ids.contains {
                $0 != id && look(id, $0, context: context).map { $0 <= sameThing } ?? true
            }
        }
    }

    /// What the days with others at one place left over, where somebody goes and does not live.
    ///
    /// Ten days at a club in one year can end in ten small posts, each somewhere else in the
    /// feed and under nothing but its day. Together they are that year. Every one of them shows
    /// somebody: a gull, a cottage and a sunset of one harbour are three things.
    ///
    /// At home nearly everything happens, and two pictures from there need nothing in common.
    /// The night tells the two apart: who lives somewhere also takes pictures there between ten
    /// in the evening and six, and at a club or a place of work hardly anybody does.
    private static func grounds(
        among small: [(post: Lone, ids: [String])], assetsByID: [String: AssetRecord],
        context: RankingContext, day: (String) -> Int?
    ) -> [[Lone]] {
        let least = 3, most = 8, longest = 365, reach = 0.3
        let night = 0.05, share = 0.25
        guard let homeIndex = context.placeIdentity.homeIndex else { return [] }
        let daysAtHome = context.placeIdentity.places[homeIndex].dayCount
        func isHere(_ spot: Coordinate, _ other: Coordinate) -> Bool {
            abs(spot.latitude - other.latitude) < reach / 100
                && ReplayGeography.distanceKilometers(from: spot, to: other) <= reach
        }
        func showsSomebody(_ id: String) -> Bool {
            (context.signals[id]?.faceCount ?? 0) > 0 || shows(id, "people", context: context) >= 0.3
        }
        // The others have a place in their heading already, and two journeys there are two posts.
        var spots: [(spot: Coordinate, posts: [(post: Lone, ids: [String])])] = []
        for one in small where one.post.place == nil && one.ids.contains(where: showsSomebody)
            && !isTold(one.ids, context: context) {
            let stood = one.ids.compactMap { assetsByID[$0]?.coordinate }
            guard let spot = stood.first, stood.allSatisfy({ isHere(spot, $0) }) else { continue }
            if let known = spots.firstIndex(where: { isHere($0.spot, spot) }) {
                spots[known].posts.append(one)
            } else {
                spots.append((spot, [one]))
            }
        }
        var groups: [[Lone]] = []
        for (spot, posts) in spots where posts.count > 1 {
            var days: Set<Int> = [], nights: Set<Int> = []
            for asset in context.assets {
                guard let stood = asset.coordinate, isHere(spot, stood),
                      let day = PlaceIdentity.localDayIndex(
                          for: asset, deviceTimeZone: context.deviceTimeZone
                      ) else { continue }
                days.insert(day)
                let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
                let hour = ReplayMath.localComponents(
                    asset.creationDate, timeZone: zone, components: [.hour]
                ).hour ?? 12
                if hour >= 22 || hour < 6 { nights.insert(day) }
            }
            guard Double(days.count) <= share * Double(daysAtHome),
                  Double(nights.count) < night * Double(days.count) else { continue }
            var group: [Lone] = [], ids: [String] = []
            func close() {
                if ids.count >= least, Set(group.map(\.day)).count > 1 { groups.append(group) }
                (group, ids) = ([], [])
            }
            for one in posts.sorted(by: { ($0.post.day, $0.post.id) < ($1.post.day, $1.post.id) }) {
                if let first = group.first, one.post.day - first.day > longest
                    || ids.count + one.ids.count > most { close() }
                guard one.ids.allSatisfy({ isNew($0, beside: ids, context: context) }) else { continue }
                group.append(one.post)
                ids += one.ids
            }
            close()
        }
        return groups
    }

    /// What the posts of a journey left over.
    ///
    /// Four days in a town can end in four posts of one picture, each somewhere else in the
    /// feed. Together they are what somebody shows who comes home. The pictures of a journey
    /// need nothing else in common, and at home one day has nothing to do with the next.
    /// But the same people twice are told already, and a street beside them says less.
    private struct Journeys {
        /// So many pictures are a post, and not one more page beside another.
        private static let least = 3, most = 8
        /// From one of its posts to the next, or to a day that only other posts tell.
        private static let longestPause = 3
        /// Somebody who was there on so many days around that time lived there, if only for a
        /// summer (`homeMinimumDistinctDays`).
        private static let around = 548
        /// A picture without a place was taken where they were on the days beside it.
        private static let beside = 2

        private let identity: PlaceIdentity
        private let configuration: TuningConfiguration
        /// The days with a place, and whether one was away from home.
        private var awayOnDay: [Int: Bool] = [:]
        /// The days with a place where they are at home. Whoever leaves or comes back has both.
        private var homeOnDay: Set<Int> = []

        /// Nil where nobody knows where home is: then nobody knows either what is away from it.
        init?(_ identity: PlaceIdentity, configuration: TuningConfiguration) {
            guard identity.livedInHome != nil || identity.homeOfASmallLibrary != nil else { return nil }
            self.identity = identity
            self.configuration = configuration
            for place in identity.places {
                let days = daysAway(around: place.centre)
                for day in place.dayIndices {
                    let isAway = isStrange(days, on: day)
                    awayOnDay[day] = isAway || awayOnDay[day] == true
                    if !isAway { homeOnDay.insert(day) }
                }
            }
        }

        /// The days somebody was around here, or nil where they live or go all the time.
        private func daysAway(around spot: Coordinate) -> [Int]? {
            let near = identity.places.indices.filter {
                ReplayGeography.distanceKilometers(from: identity.places[$0].centre, to: spot)
                    < configuration.tripDistanceFromHomeKilometers
            }
            guard !near.contains(where: { $0 == identity.homeIndex || identity.places[$0].isRegular })
            else { return nil }
            return near.flatMap { identity.places[$0].dayIndices }
        }

        private func isStrange(_ days: [Int]?, on day: Int) -> Bool {
            guard let days else { return false }
            return days.count { abs($0 - day) <= Self.around } < configuration.homeMinimumDistinctDays
        }

        private func isAway(_ asset: AssetRecord, on day: Int) -> Bool {
            if let spot = asset.coordinate { return isStrange(daysAway(around: spot), on: day) }
            let nearest = [-1, 1].compactMap { side in
                (0...Self.beside).lazy.map { day + side * $0 }.compactMap { day in
                    awayOnDay[day].map { $0 && !homeOnDay.contains(day) }
                }.first
            }
            return nearest.contains(true) && !nearest.contains(false)
        }

        /// Two or three pictures under the name of a holiday are a post already, and only more of
        /// that day joins them. A lone one is a day of the journey.
        private func areTwo(
            _ one: (post: Lone, ids: [String]), _ other: (post: Lone, ids: [String])
        ) -> Bool {
            one.post.holiday != other.post.holiday
                && [one, other].contains { $0.ids.count > 1 && $0.post.holiday != nil }
        }

        /// Whether a post goes on where the one before it ended. A week in one town is one stay,
        /// whatever of it other posts tell. From one town to another it is two journeys, or two
        /// ends of one that have nothing in common.
        private func goesOn(_ last: Int, _ next: Int, inOneTown: Bool) -> Bool {
            let known = (last...max(last, next)).filter { awayOnDay[$0] != nil }
            guard known.allSatisfy({ awayOnDay[$0] == true }) else { return false }
            let days = [last] + (inOneTown ? known : []) + [next]
            return zip(days, days.dropFirst()).allSatisfy { $1 - $0 <= Self.longestPause }
        }

        private func areInOneTown(_ ids: [String], _ assetsByID: [String: AssetRecord]) -> Bool {
            let spots = ids.compactMap { assetsByID[$0]?.coordinate }
            return spots.count == ids.count && spots.allSatisfy {
                ReplayGeography.distanceKilometers(from: spots[0], to: $0)
                    < configuration.tripDistanceFromHomeKilometers
            }
        }

        func groups(
            _ small: [(post: Lone, ids: [String])], assetsByID: [String: AssetRecord],
            context: RankingContext, day: (String) -> Int?
        ) -> [[Lone]] {
            // On these days two phones were in two towns, and nobody can say who went where.
            let apart = Set(context.eventOfAsset
                .filter { $0.value.contains(SessionClusterer.otherPhoneMark) }
                .compactMap { day($0.key) })
            lazy var byTheClock = assetsByID.values
                .filter { $0.coordinate != nil && !context.arrived.contains($0.stableID) }
                .sorted { ($0.creationDate, $0.stableID) < ($1.creationDate, $1.stableID) }
            /// Whether they were at home between the two, as by night between two days out.
            func wereHome(between some: [String], and others: [String]) -> Bool {
                guard let end = some.compactMap({ assetsByID[$0]?.creationDate }).max(),
                      let start = others.compactMap({ assetsByID[$0]?.creationDate }).min(), end < start
                else { return false }
                let next = byTheClock.partitioningIndex { $0.creationDate > end }
                return byTheClock[next...].prefix { $0.creationDate < start }.contains { asset in
                    day(asset.stableID).map { !apart.contains($0) && !isAway(asset, on: $0) } ?? false
                }
            }
            var groups: [(parts: [(post: Lone, ids: [String])], first: Int, last: Int)] = []
            let away = small.compactMap { post, ids -> (post: Lone, ids: [String], first: Int, last: Int)? in
                let days = ids.compactMap(day)
                guard !isTold(ids, context: context), days.count == ids.count,
                      let first = days.min(), let last = days.max(),
                      ids.allSatisfy({ id in
                          assetsByID[id].map { isAway($0, on: day(id) ?? first) } ?? false
                      }) else { return nil }
                return (post, ids, first, last)
            }.sorted { ($0.first, $0.last, $0.post.id) < ($1.first, $1.last, $1.post.id) }
            for one in away {
                let part = (post: one.post, ids: one.ids)
                // A post that stands for itself does not end the journey it lies in.
                guard let at = groups.lastIndex(where: { group in
                    let ids = group.parts.flatMap(\.ids), last = max(one.last, group.last)
                    let inOneTown = areInOneTown(ids + one.ids, assetsByID)
                    return last - group.first < TimePlaceCaption.dayRangeLongest
                        && ids.count + one.ids.count <= Self.most
                        && goesOn(group.last, one.first, inOneTown: inOneTown)
                        && (inOneTown || !(group.first...last).contains(where: apart.contains))
                        && !group.parts.contains { areTwo($0, part) }
                        && one.ids.allSatisfy { isNew($0, beside: ids, context: context) }
                        && !wereHome(between: ids, and: one.ids)
                }) else {
                    groups.append(([part], one.first, one.last))
                    continue
                }
                groups[at].parts.append(part)
                groups[at].last = max(one.last, groups[at].last)
            }
            return groups
                .filter { $0.parts.count > 1 && $0.parts.flatMap(\.ids).count >= Self.least }
                .map { $0.parts.map(\.post) }
        }
    }

    /// Which lone pictures show the small child of the house in one month.
    ///
    /// Read off the test libraries: in that of a parent most lone posts showed the same small
    /// children, and no other had three such pictures within six weeks.
    private struct SmallChild {
        /// A baby from three pictures on. Three days of a bigger child read as unrelated.
        static let least = [("baby", 3), ("child", 4)]
        /// Four lie on two pages, each as large as it was. A fifth makes a page of three, with
        /// two pictures at a quarter of their size.
        private static let most = 4
        private static let month = 31
        /// A child that lives here is there on every fourth day with pictures, and on five
        /// days at least, in the three months before and after.
        private static let around = 90, daysAtHome = 5, shareOfDays = 0.25
        /// Kilometres. Farther apart it is a journey, and each of its pictures has a place to name.
        private static let oneRegion = 50.0

        private let context: RankingContext
        private let day: (String) -> Int?
        private var days: Set<Int> = []
        private var itsDays: Set<Int> = []
        /// Where its pictures were taken, of those that know it.
        private var spots: [String: Coordinate] = [:]

        /// Nil where none of these pictures shows one, which is so for most people.
        init?(with alone: [String], context: RankingContext, day: @escaping (String) -> Int?) {
            self.context = context
            self.day = day
            guard alone.contains(where: { kind($0) != nil }) else { return nil }
            for asset in context.assets where context.offered.contains(asset.stableID) {
                guard let day = day(asset.stableID) else { continue }
                days.insert(day)
                if kind(asset.stableID) != nil {
                    itsDays.insert(day)
                    spots[asset.stableID] = asset.coordinate.flatMap {
                        ReplayGeography.isValid($0) ? $0 : nil
                    }
                }
            }
        }

        /// A baby, a bigger child, or neither.
        func kind(_ id: String) -> String? {
            let baby = shows(id, "baby", context: context), child = shows(id, "child", context: context)
            if baby >= 0.3, baby >= child { return "baby" }
            return child >= 0.6 && child > shows(id, "teen", context: context) ? "child" : nil
        }

        /// A picture from the bath or the beach may stand alone, and is not collected. These are
        /// the words the phone has for it (`supportedIdentifiers`), and of the first three the
        /// least it says is enough.
        private func isDressed(_ id: String) -> Bool {
            ["bath", "shower", "diaper"].allSatisfy { shows(id, $0, context: context) < 0.05 }
                && ["bathroom", "swimsuit", "swimming", "jacuzzi", "sunbathing"]
                .allSatisfy { shows(id, $0, context: context) < 0.15 }
        }

        /// A visitor's baby is no part of this life.
        private func livesHere(_ id: String) -> Bool {
            guard let day = day(id) else { return false }
            let near = day - Self.around...day + Self.around
            let its = itsDays.count(where: near.contains)
            return its >= Self.daysAtHome
                && Double(its) >= Self.shareOfDays * Double(days.count(where: near.contains))
        }

        /// The first of these, by the clock, that make one month with those already in it.
        func month(from alone: [Lone], joining own: [String]) -> [Lone] {
            var month: [Lone] = []
            for one in alone.sorted(by: { ($0.day, $0.id) < ($1.day, $1.id) })
            where own.count + month.count < Self.most && isDressed(one.id) && livesHere(one.id)
                && isOneMonth(own + month.map(\.id) + [one.id]) {
                month.append(one)
            }
            return month
        }

        /// Those that were taken where most of them were, or most of `own`, and of two places the
        /// one where the child is photographed more often. Who knows no place stays.
        func inOneRegion(_ month: [Lone], with own: [String] = []) -> [Lone] {
            func isNear(_ one: Coordinate, _ two: Coordinate) -> Bool {
                ReplayGeography.distanceKilometers(from: one, to: two) <= Self.oneRegion
            }
            let its = (own.isEmpty ? month.map(\.id) : own).compactMap { spots[$0] }
            let most = its.map { spot in
                (spot: spot, here: its.count { isNear($0, spot) },
                 ever: spots.values.count { isNear($0, spot) })
            }.max { ($0.here, $0.ever) < ($1.here, $1.ever) }
            guard let most, !RuleSwitches.isDisabled("rank.childInOneRegion") else { return month }
            return month.filter { spots[$0.id].map { isNear($0, most.spot) } ?? true }
        }

        /// A month as it is told: by itself where all of it was taken in one region, else one for
        /// each region that has enough. Where a region has too few of this month, those known to
        /// have been taken there next fill it up, so a week elsewhere leaves home its month. One
        /// that knows no place may be of the region where most of the month was, and of no other.
        /// Where no region has enough the month stays as it was.
        func months(of month: [Lone], from alone: [Lone], least: Int) -> [[Lone]] {
            var rest = month, told: [[Lone]] = []
            func without(_ gone: [Lone], _ all: [Lone]) -> [Lone] {
                all.filter { one in !gone.contains { $0.index == one.index } }
            }
            while !rest.isEmpty {
                let region = inOneRegion(rest), isMain = rest.count == month.count
                var here = region
                rest = without(region, rest)
                let others = without(region + told.joined(), alone)
                let near = inOneRegion(others, with: region.map(\.id))
                for isKnown in [true, false] where here.count < least && (isKnown || isMain) {
                    here = self.month(
                        from: region + near.filter { !isKnown || spots[$0.id] != nil }, joining: []
                    )
                }
                guard here.count >= least else { continue }
                told.append(here)
                rest = without(here, rest)
            }
            return told.isEmpty ? [month] : told
        }

        private func isOneMonth(_ ids: [String]) -> Bool {
            let kinds = Set(ids.map(kind)), days = ids.compactMap(day).sorted()
            guard kinds.count == 1, kinds != [nil], Set(days).count == ids.count,
                  let first = days.first, let last = days.last, last - first <= Self.month,
                  let newest = ids.last else { return false }
            return ids.dropLast().allSatisfy {
                ReplayMath.vectorDistance(
                    context.signals[newest]?.featureVector ?? [],
                    context.signals[$0]?.featureVector ?? []
                ).map { $0 >= sameAgain } ?? false
            }
        }
    }
}

extension RankingContext {
    /// The posts that stand in the feed, for whoever counts them: a gathered one is the lone
    /// pictures it was made of. Counted as one post it would leave their seats free, and the
    /// next opening would fill them with what this feed had turned away.
    var postsCounted: [PostSpec] {
        feedState.queue.flatMap { post -> [PostSpec] in
            guard post.provenance.clusterID.hasPrefix(FeedRanker.gathered) else { return [post] }
            let pairs = (post.madeOf ?? []).filter {
                $0.orderedAssetIDs.count > 1 && $0.orderedAssetIDs.allSatisfy(post.orderedAssetIDs.contains)
            }
            let paired = Set(pairs.flatMap(\.orderedAssetIDs))
            return pairs + post.orderedAssetIDs.filter { !paired.contains($0) }.map { id in
                if let part = post.madeOf?.first(where: { $0.orderedAssetIDs == [id] }) { return part }
                var lone = post
                (lone.orderedAssetIDs, lone.archetype, lone.madeOf) = ([id], .heroShot, nil)
                return lone
            }
        }
    }
}
