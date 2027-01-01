import Foundation

/// One day is told in one post.
///
/// The library is cut into occasions before anybody chooses pictures. So two pictures of
/// one walk can end in two posts, far from each other. In the end a post of one picture goes
/// to the post it belongs with.
///
/// A day in common is not enough: its pictures may have nothing to do with each other.
/// They have to say it too. In the feeds of the test libraries the same people
/// or thing on one day had prints .52 to .77 apart, and from .81 on it was something else.
extension FeedRanker {
    /// Of one day, prints this close show the same people or thing.
    private static let sameThing = 0.78

    /// Returns the posts whose picture went into another. The earlier of two keeps its place,
    /// its opener and its id. No other post is touched, nor one that was in the feed before.
    /// A post with a heart takes in nothing, and takes back what it held.
    static func tellTogether(
        selected: inout [Int], prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>], candidateRecipes: inout [String],
        assetsByID: [String: AssetRecord], pageLaw: PageLaw, context: RankingContext
    ) -> [Int] {
        var gone = leaveOutTheNightTheyHid(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets, candidateRecipes: &candidateRecipes,
            assetsByID: assetsByID, context: context
        )
        // A first feed too: what it opens with is promised and stays as it is. Its door counts
        // what a post was made of, so nobody waits longer for it (`OpeningDoor.choice`).
        guard !context.isLeftInPieces else { return gone }
        let state = context.feedState, choices = state.readerChoices
        // Somebody gave a heart to a day told in one post, and this feed cuts it in two again.
        // The posts that show nothing but what it held are that post, with its id, its opener
        // and its words, in the place of the first. One with a heart of its own stays.
        for loved in choices.loved.map(\.post) where !RuleSwitches.isDisabled("rank.aHeartHoldsItsDay") {
            let held = Set(loved.orderedAssetIDs)
            let its = selected.filter { index in
                let spec = prepared[index].spec
                return held.isSuperset(of: spec.orderedAssetIDs)
                    && !choices.mostlyRepeatsAHiddenStory(spec.orderedAssetIDs)
                    && (spec.id == loved.id
                        || !state.likedPostIDs.contains(spec.id) && !choices.isLoved(spec))
            }
            let specs = its.map { prepared[$0].spec }
            var whole = loved
            // However little of it the feed still shows, it is that post.
            (whole.madeOf, whole.archetype) = (nil, .heroShot)
            guard its.count > 1, !state.queue.contains(where: { $0.id == loved.id }),
                  !selected.contains(where: {
                      prepared[$0].spec.id == loved.id && !its.contains($0)
                  }),
                  var spec = whole.removing(
                      held.subtracting(specs.flatMap(\.orderedAssetIDs)), assets: assetsByID,
                      deviceTimeZone: context.deviceTimeZone, configuration: context.configuration
                  ) else { continue }
            spec.archetype = loved.archetype == .heroShot ? .montage : loved.archetype
            spec.madeOf = specs.flatMap(parts)
            prepared[its[0]].candidate.archetype = spec.archetype
            reseat(
                spec.orderedAssetIDs, at: its[0], prepared: &prepared,
                descriptors: &descriptors, candidateAssetSets: &candidateAssetSets,
                candidateRecipes: &candidateRecipes, assetsByID: assetsByID, context: context
            )
            prepared[its[0]].spec = spec
            gone += its.dropFirst()
            selected.removeAll(where: its.dropFirst().contains)
        }
        // A minute says more than a day: whoever shares one with a post goes there first.
        gone += tellAMinuteOnce(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets, candidateRecipes: &candidateRecipes,
            assetsByID: assetsByID, pageLaw: pageLaw, context: context
        )
        var onATrip = false
        func date(_ id: String) -> Date { assetsByID[id]?.creationDate ?? .distantPast }
        /// The towns this person lives in, or did, or goes to all the time.
        let usual = Set(prepared.compactMap(\.spec.captionInputs).filter {
            $0.placeIsHome || $0.placeVisitDays ?? 0 >= 30
                || $0.placeVisitCount ?? 0 >= PlaceIdentity.regularPlaceVisits
        }.map(\.placeName))
        /// The days of a post that may join. A chapter, one kind of a day, a series and two
        /// years side by side are whole as they are, and what the reader has judged is judged.
        func days(_ index: Int) -> [Int] {
            let spec = prepared[index].spec
            if spec.archetype == .thenAndNow || choices.isLoved(spec)
                || context.feedState.likedPostIDs.contains(spec.id)
                || choices.mostlyRepeatsAHiddenStory(spec.orderedAssetIDs)
                // What a split left of a series is one picture of one day.
                || spec.orderedAssetIDs.count > 1 && spec.provenance.clusterID.contains("subject:")
                || [CandidateProvenance.storyMarker, CandidateProvenance.kindMarker]
                    .contains(where: spec.provenance.clusterID.contains) { return [] }
            return spec.orderedAssetIDs.compactMap { assetsByID[$0] }.compactMap {
                PlaceIdentity.localDayIndex(for: $0, deviceTimeZone: context.deviceTimeZone)
            }.sorted()
        }
        var daysOf = Dictionary(uniqueKeysWithValues: selected.map { ($0, days($0)) })

        func belong(_ id: String, _ other: String) -> Bool {
            guard let one = context.signals[id], let two = context.signals[other],
                  let look = ReplayMath.vectorDistance(one.featureVector, two.featureVector)
            else { return false }
            let minutes = abs(date(id).timeIntervalSince(date(other))) / 60
            // What was sent or saved says when that was, and not when it was taken. And one
            // that knows its place says for less than an hour where the other was taken.
            let places = [id, other].count { assetsByID[$0]?.coordinate != nil }
            if look <= sameThing || onATrip || places == 1 && minutes > 45
                || [id, other].contains(where: {
                    context.arrived.contains($0)
                        || assetsByID[$0]?.provenance.headerProvenAbsent != false
                }) { return look <= sameThing }
            // One thing going on, or a walk. Two pictures 1.21 apart are neither.
            return minutes <= 45 && look <= 1.15
                || minutes <= 180 && look <= 1.1 && [one, two].allSatisfy {
                    $0.sceneLabels.contains { $0.label == "outdoor" && $0.confidence >= 0.3 }
                }
        }
        /// What was photographed after midnight is of the evening before, as long as both
        /// together are told with its date.
        func isOneNight(_ guest: PostSpec, _ host: PostSpec) -> Bool {
            !RuleSwitches.isDisabled("full.nightGoesOn")
                && FeedRanker.isOneNight(guest, host, assetsByID: assetsByID, context: context)
        }
        /// The time between a picture that is alone and the post it belongs with. A trip is as
        /// long as a heading names its days: three visits in two years are none. And a heading
        /// says 'Christmas 2025' of one day only: two such posts, made one, would lose the name.
        func gap(_ lone: Int, _ host: Int) -> TimeInterval? {
            let guest = prepared[lone].spec, its = prepared[host].spec.orderedAssetIDs
            guard let day = daysOf[lone]?.first, let id = guest.orderedAssetIDs.first,
                  let first = daysOf[host]?.first, let last = daysOf[host]?.last,
                  guest.orderedAssetIDs.count == 1, its.count < (onATrip ? 6 : 4),
                  case let isOneDay = first == day && last == day
                      || last - first < 2 && (first - 1...last + 1).contains(day)
                      && isOneNight(guest, prepared[host].spec),
                  onATrip ? first - 1 <= day && day <= last + 1 : isOneDay,
                  let here = guest.captionInputs, let there = prepared[host].spec.captionInputs,
                  isOneDay
                      || here.holiday == nil && (there.holiday == nil || first < last)
                      && max(last, day) - min(first, day) < TimePlaceCaption.dayRangeLongest,
                  [nil, here.placeName].contains(there.placeName) || here.placeName == nil,
                  !onATrip || here.holiday != nil && here.holiday == there.holiday
                      || here.placeName != nil && here.placeName == there.placeName
                          && !usual.contains(here.placeName),
                  // The clock of an old print tells when it was scanned.
                  context.prints.contains(id) == context.isOfPrints(prepared[host].spec),
                  context.phone(of: guest) == context.phone(of: prepared[host].spec),
                  its.contains(where: { belong(id, $0) }),
                  !its.contains(where: { SameShot.isSame(id, $0, in: context.sameShot) })
            else { return nil }
            return its.map { abs(date(id).timeIntervalSince(date($0))) }.min()
        }
        // The earlier of two always stands before the other here, and a join moves nobody.
        let place = Dictionary(uniqueKeysWithValues: selected.enumerated().map { ($1, $0) })
        func pair(_ one: Int, _ two: Int) -> (gap: TimeInterval, first: Int, second: Int)? {
            let (first, second) = place[one]! < place[two]! ? (one, two) : (two, one)
            return (gap(first, second) ?? gap(second, first)).map { ($0, first, second) }
        }
        for isOff in [RuleSwitches.isDisabled("rank.oneDayOnePost"),
                      RuleSwitches.isDisabled("rank.oneTripOnePost")] {
            // Every two posts are compared once, and after a join only the one that grew is
            // compared again: a feed of many hundred posts has a million pairs.
            var pairs = isOff ? [] : selected.enumerated().flatMap { at, index in
                selected.dropFirst(at + 1).compactMap { pair(index, $0) }
            }
            while let next = pairs.indices.filter({
                context.mayTellWhole(pairs[$0].first, of: selected)
            }).min(by: {
                (pairs[$0].gap, place[pairs[$0].first]!, place[pairs[$0].second]!)
                    < (pairs[$1].gap, place[pairs[$1].first]!, place[pairs[$1].second]!)
            }) {
                let (_, index, other) = pairs.remove(at: next)
                guard let post = together(
                    prepared[index], prepared[other], assetsByID: assetsByID,
                    pageLaw: pageLaw, context: context
                ) else { continue }
                prepared[index] = post
                reseat(
                    post.spec.orderedAssetIDs, at: index, prepared: &prepared,
                    descriptors: &descriptors, candidateAssetSets: &candidateAssetSets,
                    candidateRecipes: &candidateRecipes, assetsByID: assetsByID, context: context
                )
                daysOf[index] = days(index)
                selected.removeAll { $0 == other }
                gone.append(other)
                pairs.removeAll {
                    [index, other].contains($0.first) || [index, other].contains($0.second)
                }
                pairs += selected.compactMap { $0 == index ? nil : pair(index, $0) }
            }
            onATrip = true
        }
        return gone
    }

    /// The two as one post, or nil for an emptier page or a fourth of one sitting. `inOneTown`
    /// also where the town of one is not the town of both.
    static func together(
        _ first: PreparedPost, _ second: PreparedPost, inOneTown: Bool = false, asAnOuting: Bool = false,
        assetsByID: [String: AssetRecord], pageLaw: PageLaw, context: RankingContext
    ) -> PreparedPost? {
        func date(_ id: String) -> Date { assetsByID[id]?.creationDate ?? .distantPast }
        var post = first
        let own = first.spec, guest = second.spec
        // By the clock, but never between two pictures of a page that stays.
        let pairs = [own, guest].flatMap(parts).flatMap(pageLaw.pairs)
        for id in guest.orderedAssetIDs where !post.spec.orderedAssetIDs.contains(id) {
            let order = post.spec.orderedAssetIDs
            let later = order.indices.dropFirst().first { at in
                date(order[at]) > date(id)
                    && !pairs.contains { $0.contains(order[at - 1]) && $0.contains(order[at]) }
            }
            post.spec.orderedAssetIDs.insert(
                contentsOf: pairs.first { $0.contains(id) } ?? [id], at: later ?? order.endIndex
            )
        }
        post.spec.madeOf = [own, guest].flatMap(parts)
        post.spec.cropRects.merge(guest.cropRects) { own, _ in own }
        post.spec.videoTrims.merge(guest.videoTrims) { own, _ in own }
        if own.archetype == .heroShot { post.spec.archetype = .montage }
        post.candidate.archetype = post.spec.archetype
        let events = [own, guest].flatMap { $0.provenance.eventIDs ?? [] }
        if !events.isEmpty { post.spec.provenance.eventIDs = Set(events).sorted() }
        // Under its old name the next pass looks for the new picture among those of the
        // old occasion, and drops the post wherever the feed is not locked.
        if own.provenance.clusterID != guest.provenance.clusterID {
            let cluster = RankingPolicy.mintedClusterID(own.provenance.clusterID)
            post.spec.provenance.clusterID = "occasion:\(cluster):folded"
        }
        // Nor may the heading lose the ground that one of them was named after.
        var named = post
        refreshCaptionAfterTrim(&named, assetsByID: assetsByID, context: context)
        guard asAnOuting || [own, guest].compactMap(\.captionInputs?.venueName)
            .allSatisfy({ $0 == named.spec.captionInputs?.venueName }),
              !inOneTown || [own, guest].compactMap(\.captionInputs?.placeName)
                  .allSatisfy({ $0 == named.spec.captionInputs?.placeName }) else { return nil }
        if asAnOuting {
            // A heading that said where it was goes on saying where.
            func ground(_ spec: PostSpec) -> String? {
                Self.ground(of: spec, assetsByID: assetsByID, context: context)
            }
            return ground(named.spec) == nil && (ground(own) ?? ground(guest)) != nil ? nil : post
        }
        let emptiest = [post.spec, own, guest].map {
            pageLaw.pages(of: $0).map(\.composition.fill).min() ?? 0
        }
        let stills = post.spec.orderedAssetIDs
            .compactMap { assetsByID[$0] }.filter { $0.mediaType != .video }
            .map(\.creationDate).sorted()
        let cap = context.configuration.maximumFramesPerSceneGroup
        return emptiest[0] + PagePacker.sameFill < min(emptiest[1], emptiest[2])
            || zip(stills, stills.dropFirst(cap)).contains {
                $1.timeIntervalSince($0) <= Double(cap) * PostCandidateGenerator.sittingChainGap
            } ? nil : post
    }

    /// Where a heading says that it was. Of two quarters it says the city, once the feed is
    /// arranged, so the words are asked that will stand there.
    static func ground(
        of spec: PostSpec, assetsByID: [String: AssetRecord], context: RankingContext
    ) -> String? {
        let members = spec.orderedAssetIDs.compactMap { assetsByID[$0] }
        let said = context.placeNamer.map {
            $0.withItsJourney($0.withoutHome(spec, of: members), of: members, sayingStates: false)
        } ?? spec
        return said.captionInputs?.venueName ?? said.captionInputs?.placeName
    }

    /// A post of one or two pictures that shows a minute another post shows too goes to that
    /// one. A day may have more than one post, and a chapter of a trip is whole as it is. But
    /// whoever has met two people at their table does not want to meet them there again in a
    /// post of its own. What is the same shot as one of the other post is left out.
    ///
    /// Returns the posts that went. The earlier of two keeps its place, its opener and its id.
    /// What somebody loved or was shown before is not touched.
    static func tellAMinuteOnce(
        selected: inout [Int], prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>], candidateRecipes: inout [String],
        assetsByID: [String: AssetRecord], pageLaw: PageLaw, context: RankingContext
    ) -> [Int] {
        guard !context.isLeftInPieces, !RuleSwitches.isDisabled("rank.oneMinuteOnePost")
        else { return [] }
        let state = context.feedState, choices = state.readerChoices
        func isFree(_ index: Int) -> Bool {
            let spec = prepared[index].spec
            return spec.archetype != .thenAndNow && !choices.isLoved(spec)
                && !state.likedPostIDs.contains(spec.id)
                && !choices.mostlyRepeatsAHiddenStory(spec.orderedAssetIDs)
        }
        /// The clock of what was sent or scanned says when that was.
        func moment(_ id: String) -> Date? {
            guard let asset = assetsByID[id], !context.arrived.contains(id),
                  !context.prints.contains(id), !asset.provenance.headerProvenAbsent
            else { return nil }
            return asset.creationDate
        }
        func isOfOneMinute(_ id: String, _ other: String) -> Bool {
            guard let here = moment(id), let there = moment(other),
                  abs(here.timeIntervalSince(there)) <= SameShot.retakeWindow,
                  let one = context.signals[id], let two = context.signals[other],
                  let look = ReplayMath.vectorDistance(one.featureVector, two.featureVector)
            else { return false }
            return look <= sameThing
        }
        var gone: [Int] = []
        // Only few posts are this small, and only what was taken close to one is looked at. Of
        // two that show one thing the first stays.
        for guest in selected.reversed()
        where prepared[guest].spec.orderedAssetIDs.count < 3 && isFree(guest) {
            let small = prepared[guest].spec
            guard selected.contains(guest), let host = selected.first(where: { index in
                let spec = prepared[index].spec
                return index != guest
                    && small.orderedAssetIDs.allSatisfy { id in
                        spec.orderedAssetIDs.contains { isOfOneMinute(id, $0) }
                    }
                    && isFree(index) && context.phone(of: small) == context.phone(of: spec)
            }) else { continue }
            let its = prepared[host].spec.orderedAssetIDs
            let news = small.orderedAssetIDs.filter { id in
                !its.contains { SameShot.isSame(id, $0, in: context.sameShot) }
            }
            let isFirst = selected.firstIndex(of: guest)! < selected.firstIndex(of: host)!
            // A heart in Photos keeps a picture up, whatever it looks like.
            guard context.mayTellWhole(isFirst ? guest : host, of: selected),
                  its.count + news.count <= fullPost, !small.orderedAssetIDs.contains(where: {
                assetsByID[$0]?.isFavorite == true && !news.contains($0)
            }) else { continue }
            guard !news.isEmpty else {
                selected.removeAll { $0 == guest }
                gone.append(guest)
                continue
            }
            var other = prepared[guest]
            if news.count < small.orderedAssetIDs.count {
                show(news, in: &other, assetsByID: assetsByID, context: context)
            }
            let (stays, goes) = isFirst ? (guest, host) : (host, guest)
            let (one, two) = isFirst ? (other, prepared[host]) : (prepared[host], other)
            guard let post = together(
                one, two, assetsByID: assetsByID, pageLaw: pageLaw, context: context
            ) else { continue }
            prepared[stays] = post
            reseat(
                post.spec.orderedAssetIDs, at: stays, prepared: &prepared,
                descriptors: &descriptors, candidateAssetSets: &candidateAssetSets,
                candidateRecipes: &candidateRecipes, assetsByID: assetsByID, context: context
            )
            selected.removeAll { $0 == goes }
            gone.append(goes)
        }
        return gone + tellANightWithItsEvening(
            selected: &selected, prepared: &prepared, descriptors: &descriptors,
            candidateAssetSets: &candidateAssetSets, candidateRecipes: &candidateRecipes,
            assetsByID: assetsByID, pageLaw: pageLaw, context: context
        )
    }

    /// The library is cut by the calendar. So what was photographed after midnight may stand
    /// with the next afternoon, or by itself under the next date, while another post tells the
    /// evening it belongs to. It goes there when the whole is told with the evening's date
    /// (`OneNight`) and with the town of both, and what is left of the day behind it is still a
    /// post, or there is nothing left. No post moves. Returns the posts that went.
    ///
    /// What has a heart stays as it was loved: an evening that had its night then gets it again,
    /// and nothing that was loved in one post is told in two.
    private static func tellANightWithItsEvening(
        selected: inout [Int], prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>], candidateRecipes: inout [String],
        assetsByID: [String: AssetRecord], pageLaw: PageLaw, context: RankingContext
    ) -> [Int] {
        guard !RuleSwitches.isDisabled("rank.aNightHasOnePost") else { return [] }
        let state = context.feedState, choices = state.readerChoices
        func tellsADay(_ index: Int) -> Bool {
            let spec = prepared[index].spec
            return isAboutADay(spec) && !choices.mostlyRepeatsAHiddenStory(spec.orderedAssetIDs)
        }
        func isLoved(_ index: Int) -> Bool {
            let spec = prepared[index].spec
            return choices.isLoved(spec) || state.likedPostIDs.contains(spec.id)
        }
        let loved = choices.loved.map { Set($0.post.orderedAssetIDs) }
        func date(_ id: String) -> Date { assetsByID[id]?.creationDate ?? .distantPast }
        lazy var desk = EditorDesk(context: context, assetsByID: assetsByID)
        var gone: [Int] = []
        for guest in selected where tellsADay(guest) {
            var night = smallHours(of: prepared[guest].spec, assetsByID: assetsByID, context: context)
            // The evening as it was loved, with some of this night. It gets that and no more.
            let whole = loved.first { whole in
                !whole.isDisjoint(with: night) && selected.contains {
                    $0 != guest && !whole.isDisjoint(with: prepared[$0].spec.orderedAssetIDs)
                }
            }
            if let whole { night = night.filter(whole.contains) }
            let behind = prepared[guest].spec.orderedAssetIDs.filter { !night.contains($0) }
            // Nor is the night taken from a day that it was loved with.
            guard let first = night.first,
                  !loved.contains(where: { !$0.isDisjoint(with: night) && !$0.isDisjoint(with: behind) })
            else { continue }
            let isAllOfIt = behind.isEmpty
            guard let (late, day) = isAllOfIt ? (prepared[guest], prepared[guest])
                : cut(
                    night, outOf: prepared[guest], desk: desk, assetsByID: assetsByID,
                    context: context
                )
            else { continue }
            func spots(_ ids: [String]) -> [Coordinate] {
                ids.compactMap { assetsByID[$0]?.coordinate }.filter(ReplayGeography.isValid)
            }
            /// Not everywhere has a town to name. So far away it is the end of another evening.
            func isFar(from host: PostSpec) -> Bool {
                let there = spots(host.orderedAssetIDs)
                return !there.isEmpty && spots(night).contains { spot in
                    !there.contains {
                        ReplayGeography.distanceKilometers(from: spot, to: $0)
                            <= OpeningScanPlan.occasionJumpKilometers
                    }
                }
            }
            /// Whether it leaves what has a heart as that was. A day may have been loved without
            /// the night that stands before it now.
            func isAsTheyLovedIt(_ host: Int) -> Bool {
                if let whole { return !whole.isDisjoint(with: prepared[host].spec.orderedAssetIDs) }
                return !isLoved(host) && (!isLoved(guest) || loved.contains {
                    $0.isDisjoint(with: night) && !$0.isDisjoint(with: behind)
                })
            }
            /// How long before the night the last picture of this post was taken.
            func pause(_ host: Int) -> TimeInterval? {
                let spec = prepared[host].spec
                guard host != guest, tellsADay(host), isAsTheyLovedIt(host),
                      spec.orderedAssetIDs.count + night.count <= fullPost,
                      context.phone(of: spec) == context.phone(of: late.spec), !isFar(from: spec),
                      isOneNight(late.spec, spec, assetsByID: assetsByID, context: context)
                else { return nil }
                return spec.orderedAssetIDs.map { abs(date(first).timeIntervalSince(date($0))) }.min()
            }
            let hosts = selected.compactMap { index in pause(index).map { (index: index, pause: $0) } }
                .filter { $0.pause <= OneNight.longestPause }.sorted { $0.pause < $1.pause }
            var changed: [(index: Int, post: PreparedPost)] = []
            for (host, _) in hosts where changed.isEmpty {
                changed += together(
                    prepared[host], late, inOneTown: true, assetsByID: assetsByID, pageLaw: pageLaw,
                    context: context
                ).map { [(host, $0)] } ?? []
            }
            guard !changed.isEmpty else { continue }
            if isAllOfIt {
                selected.removeAll { $0 == guest }
                gone.append(guest)
            } else {
                changed.append((guest, day))
            }
            for (index, post) in changed {
                prepared[index] = post
                reseat(
                    post.spec.orderedAssetIDs, at: index, prepared: &prepared,
                    descriptors: &descriptors, candidateAssetSets: &candidateAssetSets,
                    candidateRecipes: &candidateRecipes, assetsByID: assetsByID, context: context
                )
            }
        }
        return gone
    }

    /// Whoever hid an evening hid the night that was told with it. To the calendar that is the
    /// next day, and nobody hid that one: it is told without it. Returns the days that are
    /// nothing without it.
    private static func leaveOutTheNightTheyHid(
        selected: inout [Int], prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>], candidateRecipes: inout [String],
        assetsByID: [String: AssetRecord], context: RankingContext
    ) -> [Int] {
        let choices = context.feedState.readerChoices
        // Of an evening that went on past midnight, its pictures and their other takes.
        let hidden = choices.hidden.reduce(into: Set<String>()) { hidden, choice in
            guard choice.isStory, choice.post.endOfItsEvening != nil else { return }
            hidden.formUnion(choice.otherTakes.union(choice.assetIDs))
        }
        guard !hidden.isEmpty, !RuleSwitches.isDisabled("rank.aNightHasOnePost") else { return [] }
        lazy var desk = EditorDesk(context: context, assetsByID: assetsByID)
        var gone: [Int] = []
        for index in selected {
            let spec = prepared[index].spec, back = spec.orderedAssetIDs.filter(hidden.contains)
            // What is mostly that evening goes whole, as any other telling of it.
            guard !back.isEmpty, isAboutADay(spec), !choices.isLoved(spec),
                  !context.feedState.likedPostIDs.contains(spec.id),
                  !choices.mostlyRepeatsAHiddenStory(spec.orderedAssetIDs) else { continue }
            guard let day = cut(
                back, outOf: prepared[index], mayBeOneMoment: true, desk: desk,
                assetsByID: assetsByID, context: context
            )?.rest else {
                selected.removeAll { $0 == index }
                gone.append(index)
                continue
            }
            prepared[index] = day
            reseat(
                day.spec.orderedAssetIDs, at: index, prepared: &prepared,
                descriptors: &descriptors, candidateAssetSets: &candidateAssetSets,
                candidateRecipes: &candidateRecipes, assetsByID: assetsByID, context: context
            )
        }
        return gone
    }

    /// What a post that begins after midnight shows of that night.
    static func smallHours(
        of spec: PostSpec, assetsByID: [String: AssetRecord], context: RankingContext
    ) -> [String] {
        func date(_ id: String) -> Date { assetsByID[id]?.creationDate ?? .distantPast }
        func isInTheNight(_ id: String) -> Bool {
            assetsByID[id].flatMap {
                ReplayMath.localComponents(
                    $0.creationDate,
                    timeZone: ReplayMath.timeZone(for: $0, fallback: context.deviceTimeZone),
                    components: [.hour]
                ).hour
            }.map { $0 < OneNight.morning } ?? false
        }
        let ids = spec.orderedAssetIDs.sorted { (date($0), $0) < (date($1), $1) }
        guard var last = ids.first.map(date) else { return [] }
        return Array(ids.prefix { id in
            defer { last = date(id) }
            return isInTheNight(id) && date(id).timeIntervalSince(last) <= OneNight.longestPause
        })
    }

    /// A page of a season, a series, one kind of a day and two years side by side are about none.
    static func isAboutADay(_ spec: PostSpec) -> Bool {
        spec.archetype != .thenAndNow
            && RankingPolicy.occasionScaleLenses.contains(spec.provenance.lens)
            && !["subject:", CandidateProvenance.kindMarker, gathered, "residue"]
                .contains(where: spec.provenance.clusterID.contains)
    }

    /// These pictures of a post, and the post without them, or nil where that is none.
    static func cut(
        _ ids: [String], outOf post: PreparedPost, mayBeOneMoment: Bool = false,
        desk: @autoclosure () -> EditorDesk,
        assetsByID: [String: AssetRecord], context: RankingContext
    ) -> (part: PreparedPost, rest: PreparedPost)? {
        let state = context.feedState, choices = state.readerChoices
        let known = state.queue + choices.loved.map(\.post) + choices.hidden.map(\.post)
        let taken = Set((known + known.flatMap { $0.madeOf ?? [] }).map(\.id))
        var part = post, day = post, rest = post.spec.orderedAssetIDs.filter { !ids.contains($0) }
        show(ids, in: &part, assetsByID: assetsByID, context: context)
        // It may come back alone, and the day it leaves goes on under the old name.
        part.spec.madeOf = nil
        part.spec.id += "#night"
        while taken.contains(part.spec.id) { part.spec.id += "+" }
        if ids.contains(day.spec.orderedAssetIDs[0]), let opener = openingFrame(of: rest, desk: desk()) {
            rest = [opener] + rest.filter { $0 != opener }
        }
        if rest.count == 1 { day.spec.archetype = .heroShot }
        show(rest, in: &day, assetsByID: assetsByID, context: context)
        day.spec.madeOf = partsLeft(of: post.spec, showing: rest, assetsByID: assetsByID, context: context)
        day.candidate.archetype = day.spec.archetype
        switch PostVerdict.assess(
            post: day, signals: context.signals, context: PostVerdict.Context(
                signals: context.measured, assets: context.assets,
                faceAreaBar: context.faceAreaBar, worthByID: context.worthByID
            ), configuration: context.configuration
        ) {
        case .publish: return (part, day)
        case .decline(check: "singleMomentPost") where mayBeOneMoment,
             .trim(dropping: _, check: "singleMomentPost") where mayBeOneMoment: return (part, day)
        default: return nil
        }
    }

    /// The posts a day was made of, with no more in them than it still shows. When somebody
    /// hides what went, the day does not go with it.
    private static func partsLeft(
        of spec: PostSpec, showing rest: [String], assetsByID: [String: AssetRecord],
        context: RankingContext
    ) -> [PostSpec]? {
        let left = (spec.madeOf ?? []).compactMap { part -> PostSpec? in
            var whole = part
            // However little of it is left, it is that post.
            (whole.madeOf, whole.archetype) = (nil, .heroShot)
            let gone = Set(part.orderedAssetIDs).subtracting(rest)
            guard !gone.isEmpty else { return part }
            guard var now = whole.removing(
                gone, assets: assetsByID, deviceTimeZone: context.deviceTimeZone,
                configuration: context.configuration
            ) else { return nil }
            now.archetype = now.orderedAssetIDs.count == 1 ? .heroShot : part.archetype
            return now
        }
        return left.isEmpty || left.count == 1 && left[0].orderedAssetIDs.count == rest.count ? nil : left
    }

    /// Whether both together are told with the date of the evening one of them tells.
    private static func isOneNight(
        _ guest: PostSpec, _ host: PostSpec, assetsByID: [String: AssetRecord], context: RankingContext
    ) -> Bool {
        var both = host
        both.orderedAssetIDs += guest.orderedAssetIDs
        return OneNight.isOne(
            both.restated(with: guest.orderedAssetIDs.compactMap { assetsByID[$0] }),
            assetsByID: assetsByID, arrived: context.arrived
        )
    }

    /// The posts this one is told by. One that only got pictures back is still one post.
    static func parts(of spec: PostSpec) -> [PostSpec] {
        spec.madeOf.flatMap { $0.count > 1 ? $0 : nil } ?? [spec]
    }
}

extension RankingContext {
    /// Whether the days of a first feed stay in the posts they were cut into, as they once did.
    var isLeftInPieces: Bool {
        isFirstChapter && (opensInPieces || RuleSwitches.isDisabled("opening.tellsItsDays"))
    }

    /// Whether a post may take in others now. Somebody waits for a first feed, and whoever turns
    /// its pages quickly gets to its end before there is another. So behind what it opens with
    /// it stays as long as it was cut, and the next pass tells those days whole.
    func mayTellWhole(_ index: Int, of selected: some Sequence<Int>) -> Bool {
        !isFirstChapter || selected.prefix(DeviceFeedDefaults.openingPosts).contains(index)
    }
}
