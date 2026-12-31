import Foundation

/// The animal of the house is told by season.
///
/// Whoever lives with an animal photographs it on a hundred ordinary days, and none of them
/// is an occasion. What the feed left of one season is a post: three to six good pictures,
/// each of another day.
extension FeedRanker {
    private static let picturesOfASeason = 3...6
    /// So many pictures of one day are tried as the first of a season, the best ones. A dog
    /// show has a thousand, and trying each against all the others takes seconds.
    private static let openersOfADay = 3
    /// One post in this many is about the animal of the house, all of them counted.
    private static let postsPerAnimal = 8
    /// With a collection of it in this many posts nobody wants to go through the same months
    /// again. Where the animal is a rare guest that is welcome.
    private static let postsPerCollection = 50
    /// So many posts lie between two about an animal, and ahead of the first season.
    private static let betweenAnimals = 4
    private static let aheadOfSeasons = 10
    // The bars below were read off the dogs of the test libraries. Half a step either way
    // changes up to a third of the pictures and at most one post of a feed.
    /// Nearer to another of its post, or to one the feed shows, it is the same picture again.
    private static let newInSeason = EditorOverrides.double("SEASONNEW", 0.45)
    private static let newInFeed = EditorOverrides.double("SEASONSHOWN", 0.40)
    /// Further than this from every other picture of its post it is another animal.
    private static let anotherAnimal = EditorOverrides.double("SEASONOTHER", 0.8)
    /// As sure as this Vision is of an animal whose head it sees, and not of one curled up.
    private static let seenPlainly = EditorOverrides.double("SEASONFACE", 0.5)
    /// The linear light of a dark room, and the strongest colour over the weakest in a lamp's.
    private static let dimmest = EditorOverrides.double("SEASONDIM", 0.13)
    private static let strongestCast = EditorOverrides.double("SEASONCAST", 2.3)

    /// The seasons that make a post, the best first, each with its best picture in front and
    /// the others as they were taken. `free` are pictures of the animal that nothing speaks
    /// against and no post shows, `known` those that the feed shows.
    static func seasons(
        of free: [String], beside known: [String], feed: [PostSpec], left: Leftovers
    ) -> [(name: String, pictures: [String])] {
        let choices = left.context.feedState.readerChoices, desk = left.desk
        // One with a heart is that post again, whatever the rules say today.
        let loved = choices.loved.map(\.post).filter {
            isSeason($0) && Set($0.orderedAssetIDs).isSubset(of: free)
        }
        let told = Set((feed + loved + choices.hidden.filter(\.isStory).map(\.post))
            .filter(isSeason).map { String($0.provenance.clusterID.suffix(6)) })
        let known = known + loved.flatMap(\.orderedAssetIDs)
        let day = left.day
        /// Winter begins in December, and is that of the year it ends in.
        func count(ofQuarter day: Int) -> Int {
            let noon = Date(timeIntervalSince1970: (Double(day) + 0.5) * 86_400)
            let date = ReplayMath.calendar(timeZone: .gmt).dateComponents([.year, .month], from: noon)
            return ((date.year ?? 0) * 12 + (date.month ?? 1)) / 3
        }
        func name(ofQuarter count: Int) -> String { "\(count / 4)S\(count % 4 + 1)" }
        func quarter(_ id: String) -> String { name(ofQuarter: count(ofQuarter: day(id) ?? 0)) }
        /// The quarters that a collection of the animal goes through, whoever made that one.
        let passed = Set((feed + loved).compactMap { collection($0, day: day) }
            .filter { isToldOften($0.animal, in: feed, day: day) }.flatMap { animal, days in
                (count(ofQuarter: days.lowerBound)...count(ofQuarter: days.upperBound))
                    .map { "\(animal) \(name(ofQuarter: $0))" }
            })
        // The same animal within a minute has turned its head. What somebody loves is shown,
        // whatever else shows that minute.
        func tellsItsMinuteAgain(_ id: String, _ other: String, look: Double) -> Bool {
            look <= anotherAnimal && left.between(id, other).time <= SameShot.retakeWindow
                && !left.isLoved(id) && !RuleSwitches.isDisabled("rank.oneMinuteOnePost")
        }
        let good = free.filter { id in
            isGood(id, left: left) && !known.contains {
                let look = left.distance(id, $0)
                return look < newInFeed || tellsItsMinuteAgain(id, $0, look: look)
                    || SameShot.isSame(id, $0, in: left.context.sameShot)
            }
        }.sorted(by: left.isBetter)
        var seasons: [(name: String, pictures: [String])] = []
        for (quarter, pool) in Dictionary(grouping: good, by: quarter) where !told.contains(quarter) {
            let pool = pool.filter { !desk.isClip($0) } + pool.filter(desk.isClip)
            var tried: [Int: Int] = [:]
            for opener in pool where showsItPlainly(opener, desk: desk)
                && !passed.contains("\(left.assetSubjectKeys[opener] ?? "") \(quarter)") {
                let own = day(opener) ?? 0
                guard tried[own, default: 0] < openersOfADay else { continue }
                tried[own, default: 0] += 1
                var post = [opener]
                // What is like none of these yet may be like the next one taken.
                while post.count < picturesOfASeason.upperBound, let next = pool.first(where: { id in
                    let nearest = post.map { left.distance(id, $0) }.min() ?? 0
                    return nearest >= newInSeason && nearest <= anotherAnimal
                        && !post.contains { day($0) == day(id) }
                }) { post.append(next) }
                guard post.count >= picturesOfASeason.lowerBound else { continue }
                seasons.append((
                    "subject:\(left.assetSubjectKeys[opener] ?? ""):\(quarter)",
                    [opener] + post.dropFirst().sorted { (left.date($0), $0) < (left.date($1), $1) }
                ))
                break
            }
        }
        return loved.map { ($0.provenance.clusterID, $0.orderedAssetIDs) } + seasons.sorted {
            let one = left.best(of: $0.pictures), two = left.best(of: $1.pictures)
            return one == two ? $0.name < $1.name : one > two
        }
    }

    private static func isToldOften(
        _ animal: String, in feed: [PostSpec], day: (String) -> Int?
    ) -> Bool {
        !RuleSwitches.isDisabled("rank.oneTimeOfTheAnimal")
            && feed.count { collection($0, day: day)?.animal == animal } * postsPerCollection > feed.count
    }

    /// Which animal a collection is of, and its first and last day. Nil for any other post.
    static func collection(
        _ spec: PostSpec, day: (String) -> Int?
    ) -> (animal: String, days: ClosedRange<Int>)? {
        guard let name = spec.provenance.clusterID.firstMatch(of: /subject:([^:]+)/)?.output.1,
              SceneWords.companion(String(name)) != nil else { return nil }
        let days = spec.orderedAssetIDs.compactMap(day)
        guard let first = days.min(), let last = days.max(), first < last else { return nil }
        return (String(name), first...last)
    }

    /// Two collections of one animal that go through the same months are one post, or somebody
    /// meets the same year on the same sofa twice. It keeps as many pictures as each of them
    /// had: the best, and none that looks like another. One that the reader has stays as it
    /// is, and the other is not told. Returns the posts that went.
    static func tellEachTimeOfTheAnimalOnce(
        of selected: [Int], in feed: [PostSpec], prepared: inout [PreparedPost], standing: [PostSpec],
        assetsByID: [String: AssetRecord], context: RankingContext, day: (String) -> Int?
    ) -> [Int] {
        let desk = EditorDesk(context: context, assetsByID: assetsByID)
        func look(_ one: String, _ other: String) -> Double {
            ReplayMath.vectorDistance(
                desk.signals[one]?.featureVector ?? [], desk.signals[other]?.featureVector ?? []
            ) ?? 2
        }
        let told = standing.compactMap { collection($0, day: day) }
        var gone: [Int] = [], groups: [(animal: String, days: ClosedRange<Int>, posts: [Int])] = []
        // A season was asked before it became one.
        for index in selected where !isSeason(prepared[index].spec) {
            guard let (animal, days) = collection(prepared[index].spec, day: day),
                  isToldOften(animal, in: feed, day: day) else { continue }
            if told.contains(where: { $0.animal == animal && $0.days.overlaps(days) }) {
                gone.append(index)
            } else if let its = groups.firstIndex(where: { $0.animal == animal && $0.days.overlaps(days) }) {
                groups[its].posts.append(index)
            } else {
                groups.append((animal, days, [index]))
            }
        }
        for posts in groups.map(\.posts) where posts.count > 1 {
            // The one that comes first in the feed, and what it opens on.
            let host = posts[0]
            let all = posts.flatMap { prepared[$0].spec.orderedAssetIDs }
            var kept = [prepared[host].spec.orderedAssetIDs[0]]
            for id in all.sorted(by: { (desk.appeal($0), $1) > (desk.appeal($1), $0) })
            where kept.count < picturesOfASeason.upperBound && !kept.contains(id)
                && kept.allSatisfy({ look($0, id) >= newInSeason && day($0) != day(id) }) {
                kept.append(id)
            }
            for guest in posts.dropFirst() {
                prepared[host].spec.cropRects.merge(prepared[guest].spec.cropRects) { own, _ in own }
                prepared[host].spec.videoTrims.merge(prepared[guest].spec.videoTrims) { own, _ in own }
            }
            func date(_ id: String) -> Date { assetsByID[id]?.creationDate ?? .distantPast }
            prepared[host].spec.orderedAssetIDs = kept.prefix(1)
                + kept.dropFirst().sorted { (date($0), $0) < (date($1), $1) }
            refreshCaptionAfterTrim(&prepared[host], assetsByID: assetsByID, context: context)
            gone += posts.dropFirst()
        }
        return gone
    }

    private static func isSeason(_ spec: PostSpec) -> Bool {
        spec.provenance.clusterID.range(of: #"^subject:.*:\d+S[1-4]$"#, options: .regularExpression) != nil
    }

    /// Better than most of what the feed shows, and in good light.
    private static func isGood(_ id: String, left: Leftovers) -> Bool {
        guard left.desk.isClip(id) ? left.merit(id) >= left.fair : left.isStrong(id) else { return false }
        guard !left.isLoved(id), let signal = left.desk.signals[id],
              let light = signal.meanLinearRGB, light.count == 3 else { return true }
        // A meadow is green, and no lamp made it so.
        let isOutside = signal.sceneLabels.contains { $0.label == "outdoor" && $0.confidence >= 0.5 }
        return 0.2126 * light[0] + 0.7152 * light[1] + 0.0722 * light[2] >= dimmest
            && (isOutside || light.max()! <= strongestCast * light.min()!)
    }

    private static func showsItPlainly(_ id: String, desk: EditorDesk) -> Bool {
        !desk.isClip(id) && desk.signals[id]?.sceneLabels.contains {
            $0.confidence >= seenPlainly && SceneWords.companion($0.label) != nil
        } ?? false
    }

    /// Where so many more posts about the animal stand in this feed, or fewer: no more than
    /// its share, away from every other animal, as evenly as those allow, in front of the
    /// last post and behind the first ten and the first `up`, which the reader has.
    static func placesForTheAnimal(
        _ count: Int, in feed: [PostSpec], behind up: Int, left: Leftovers
    ) -> [Int] {
        let animals = feed.indices.filter { left.isAboutCompanion(feed[$0]) }
        let first = max(up, aheadOfSeasons), last = feed.count - (feed.count - up > 2 ? 1 : 0)
        /// Between one animal and the next, and how many go there.
        var gaps = zip([nil] + animals, animals + [nil]).map { before, after in
            (from: max(first, before.map { $0 + 1 + betweenAnimals } ?? first),
             room: min(last, after.map { $0 - betweenAnimals } ?? last), posts: 0)
        }.filter { $0.from <= $0.room }
        gaps = gaps.map { ($0.from - betweenAnimals, $0.room - $0.from + 2 * betweenAnimals, 0) }
        let share = (feed.count - postsPerAnimal * feed.count(where: left.isAboutThePet)) / (postsPerAnimal - 1)
        for _ in 0..<max(0, min(count, share)) {
            func space(_ at: Int) -> Int { gaps[at].room / (gaps[at].posts + 2) }
            guard let widest = gaps.indices.max(by: { (space($0), $1) < (space($1), $0) }),
                  space(widest) >= betweenAnimals else { break }
            gaps[widest].posts += 1
        }
        return gaps.flatMap { gap in
            (0..<gap.posts).map { gap.from + ($0 + 1) * gap.room / (gap.posts + 1) }
        }
    }
}

extension FeedRanker.Leftovers {
    func day(_ id: String) -> Int? {
        desk.assetsByID[id].flatMap {
            PlaceIdentity.localDayIndex(for: $0, deviceTimeZone: context.deviceTimeZone)
        }
    }

    /// What a collection is of, `subject:dog`. What was cut out of one and shows a single day
    /// is about that day, whatever its name says.
    func subject(collectedIn spec: PostSpec) -> String? {
        guard Set(spec.orderedAssetIDs.compactMap(day)).count > 1 else { return nil }
        return spec.provenance.clusterID.firstMatch(of: /subject:[^:]+/).map { String($0.output) }
    }
}
