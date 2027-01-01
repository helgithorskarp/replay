import Foundation

/// A post tells its day, and not only the best three pictures of it.
///
/// Every rule before this one looks at a picture by itself, or at one occasion. So a day out
/// became two posts wherever somebody had put the phone away for an hour, and what was only
/// plain stayed in the library: the way there, the table before the faces. A day is better
/// told with such pictures, unless one shows another subject or the same view again, or is one
/// more in a post that has plenty. That is what is asked here.
extension FeedRanker {
    /// Most pictures of a post that was put together here, and of one that only took in a few
    /// left over from its day.
    private static let mostOfADay = 12
    private static let mostWithLeftovers = 14
    /// Two pictures this near show one thing.
    private static let oneSubject = EditorOverrides.double("WHOLE_SUBJECT", 0.72)
    private static let anHour: TimeInterval = 3_600
    /// What a picture is worth that tells more of a day than its post says without it: a plain
    /// one beside what the post shows, and one that shows where else the day went.
    private static let plainest = EditorOverrides.double("WHOLE_BAR", 0.18)
    private static let elsewhereInTheDay = EditorOverrides.double("WHOLE_FAR", 0.30)
    /// Beside a picture is what was taken within these minutes, or looks no less like it.
    private static let aFewMinutes: TimeInterval = 300
    private static let besideIt = 0.95
    /// Nearer than this, two pictures are one to whoever scrolls, years apart too.
    private static let alreadySeen = 0.45

    /// What a day is made of: from five to five, because a night belongs to its evening.
    private struct DayBook {
        let assetsByID: [String: AssetRecord]
        let context: RankingContext
        let desk: EditorDesk
        let home: Coordinate?
        /// When the camera was at work.
        private let clock: [Date]

        init(assetsByID: [String: AssetRecord], context: RankingContext) {
            self.assetsByID = assetsByID
            self.context = context
            desk = EditorDesk(context: context, assetsByID: assetsByID)
            home = (context.placeIdentity.livedInHome ?? context.placeIdentity.homeOfASmallLibrary)?.centre
            clock = context.offered.compactMap { assetsByID[$0]?.creationDate }.sorted()
        }

        func date(_ id: String) -> Date { assetsByID[id]?.creationDate ?? .distantPast }

        func day(_ id: String) -> Int? {
            assetsByID[id].map { asset in
                var evening = asset
                evening.creationDate.addTimeInterval(-Double(OneNight.morning) * anHour)
                return evening
            }.flatMap { PlaceIdentity.localDayIndex(for: $0, deviceTimeZone: context.deviceTimeZone) }
        }

        /// The post with these pictures too, and the heading they give it.
        private func headed(_ spec: PostSpec, with more: [String]) -> PostSpec {
            var post = spec
            post.orderedAssetIDs += more
            FeedRanker.refreshCaptionAfterTrim(&post, assetsByID: assetsByID, context: context)
            return post
        }

        /// Whether a heading names one date. The hours after midnight belong to the evening, but
        /// whoever slept in between has begun another day.
        private func isOfOneDate(_ spec: PostSpec) -> Bool {
            spec.captionInputs.map(TimePlaceCaption.localDays) ?? 1 == 1
                || OneNight.isOne(spec, assetsByID: assetsByID, arrived: context.arrived)
        }

        /// Whether a post that has one date keeps it when it shows these pictures too.
        func keepsItsDate(_ spec: PostSpec, with more: [String]) -> Bool {
            !isOfOneDate(headed(spec, with: [])) || isOfOneDate(headed(spec, with: more))
        }

        /// Whether the second tells the last hours of the evening of the first. Alone they would be
        /// told with the date of the next day.
        func isTheNight(of evening: PostSpec, _ late: PostSpec) -> Bool {
            let one = headed(evening, with: []), other = headed(late, with: [])
            guard isOfOneDate(one), let start = one.captionInputs, let end = other.captionInputs,
                  TimePlaceCaption.localEnds(start).start != TimePlaceCaption.localEnds(end).start
            else { return false }
            return isOfOneDate(headed(evening, with: late.orderedAssetIDs))
        }

        /// Whether these pictures of a post alone have its date over them, and the name of its
        /// holiday. What was left of an evening after midnight would be told as the next day.
        func keepsItsWords(_ spec: PostSpec, showing ids: [String]) -> Bool {
            var part = spec
            part.orderedAssetIDs = ids
            FeedRanker.refreshCaptionAfterTrim(&part, assetsByID: assetsByID, context: context)
            guard let whole = spec.captionInputs, let own = part.captionInputs else { return true }
            return (whole.holiday == nil || whole.holiday == own.holiday)
                && TimePlaceCaption.localEnds(whole).start == TimePlaceCaption.localEnds(own).start
        }

        func look(_ id: String, _ other: String) -> Double {
            guard let one = context.signals[id]?.look, let two = context.signals[other]?.look
            else { return 2 }
            return one.distance(to: two) ?? 2
        }

        /// The time between two groups of pictures, and how near the nearest two of them look.
        func between(_ one: [String], _ two: [String]) -> (pause: TimeInterval, look: Double) {
            var pause = TimeInterval.infinity, near = 2.0
            for a in one {
                for b in two {
                    pause = min(pause, abs(date(a).timeIntervalSince(date(b))))
                    near = min(near, look(a, b))
                }
            }
            return (pause, near)
        }

        /// The longest time without a photograph between the nearest two of them. Two posts of an
        /// afternoon may both leave out an hour of it in which the camera went on.
        func silence(_ one: [String], _ two: [String]) -> TimeInterval {
            let pairs = one.flatMap { a in two.map { b in [date(a), date(b)].sorted() } }
            guard let ends = pairs.min(by: { $0[1].timeIntervalSince($0[0]) < $1[1].timeIntervalSince($1[0]) })
            else { return .infinity }
            let first = clock.partitioningIndex { $0 > ends[0] }
            let steps = [ends[0]] + clock[first...].prefix { $0 < ends[1] } + [ends[1]]
            return zip(steps, steps.dropFirst()).map { $1.timeIntervalSince($0) }.max() ?? 0
        }

        /// Whether they were at home between the two, as by night between two days out. What a
        /// second phone took there says nothing of it.
        func wereHome(between one: [String], and two: [String]) -> Bool {
            let ends = [one, two].map { ($0.map(date).min() ?? .distantPast, $0.map(date).max() ?? .distantPast) }
            let end = min(ends[0].1, ends[1].1), start = max(ends[0].0, ends[1].0)
            guard end < start else { return false }
            func phone(_ id: String) -> String { context.eventOfAsset[id].map(SessionClusterer.mark) ?? "" }
            let own = one.first.map(phone)
            return assetsByID.values.contains { asset in
                asset.creationDate > end && asset.creationDate < start && asset.coordinate != nil
                    && phone(asset.stableID) == own && !context.arrived.contains(asset.stableID)
                    && !isAway([asset.stableID])
            }
        }

        /// Farther from home than a day at home reaches, all of them that say where they were.
        func isAway(_ ids: [String]) -> Bool {
            let spots = ids.compactMap { assetsByID[$0]?.coordinate }
            guard let home, !spots.isEmpty else { return false }
            return spots.allSatisfy {
                ReplayGeography.distanceKilometers(from: $0, to: home)
                    > context.configuration.tripDistanceFromHomeKilometers
                    && !context.placeIdentity.isRegularGround($0)
            }
        }

        func isAnimal(_ id: String, atLeast: Double = 0.5) -> Bool {
            (context.signals[id]?.sceneLabels.filter { $0.label.lowercased() == "animal" }
                .map(\.confidence).max() ?? 0) >= atLeast
        }

        func isAboutAnimals(_ ids: [String]) -> Bool { ids.count { isAnimal($0) } * 2 > ids.count }

        /// Whether two pictures show the same somebody, as far as anybody can tell: as many
        /// faces, or an animal both times.
        func isOneCast(_ id: String, _ other: String) -> Bool {
            let one = context.signals[id], two = context.signals[other]
            if one?.faceCount ?? 0 > 0, two?.faceCount ?? 0 > 0 { return !SameShot.isNewCast(one, two) }
            return isAnimal(id, atLeast: 0.3) && isAnimal(other, atLeast: 0.3)
        }

        /// How near two pictures may look before the second is the first one again. Within a
        /// breath nobody does anything else, in a minute somebody turns the head. Another
        /// subject before the same ground is another picture sooner. A second that no camera
        /// wrote says when something was saved.
        func isTheViewAgain(_ id: String, _ other: String) -> Bool {
            let saved = [id, other].contains { assetsByID[$0]?.provenance.headerProvenAbsent == true }
            let pause = saved ? 300 : max(10, abs(date(id).timeIntervalSince(date(other))))
            let least = EditorOverrides.double("WHOLE_VIEW", 0.55)
            let first = isOneCast(id, other) ? 0.80 : EditorOverrides.double("WHOLE_OTHER", 0.68)
            return look(id, other) < max(least, first - 0.18 * log10(pause / 10))
        }

        /// How good a picture is, less what makes it look like nothing.
        func value(_ id: String) -> Double {
            guard let asset = assetsByID[id], let signal = context.signals[id] else { return 0 }
            let junk = context.configuration.junkProbe?.probabilityWithoutTheHeader(
                embedding: signal.featureVector,
                scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
            ) ?? 0
            return desk.appeal(id) - 0.4 * max(0, junk - 0.15)
        }
    }

    /// Whether a post tells a day, or a few of a journey, and nobody has judged it yet. One that
    /// was put together from a month tells a day too where all of it is of that day.
    private static func mayBeCompleted(
        _ spec: PostSpec, book: DayBook, isAJourney: Bool = false, lovedOrNot: Bool = false
    ) -> Bool {
        let context = book.context, state = context.feedState, choices = state.readerChoices
        return spec.archetype != .thenAndNow
            && (isAJourney || isAboutADay(spec) || Set(spec.orderedAssetIDs.map(book.day)).count == 1)
            && (lovedOrNot || !choices.isLoved(spec) && !state.likedPostIDs.contains(spec.id))
            && !choices.mostlyRepeatsAHiddenStory(spec.orderedAssetIDs)
            && !spec.orderedAssetIDs.contains { context.prints.contains($0) || context.arrived.contains($0) }
    }

    /// Posts that are pieces of one outing become one. The one that stands first keeps its
    /// place, its opener and its id. Returns the posts that went.
    ///
    /// Whoever opens the app in the middle of a day has a post of it already. That one takes in
    /// what is told of the day now, for as long as nobody has been to it. What was seen stays as
    /// it was, but for the last hours of its own evening.
    static func tellTheOuting(
        selected: inout [Int], prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>], candidateRecipes: inout [String],
        fuller: inout FullerFeed, beyondTheDay: Bool = false, inItsJourney: Bool = false,
        assetsByID: [String: AssetRecord], pageLaw: PageLaw, context: RankingContext
    ) -> [Int] {
        guard !context.isLeftInPieces, !RuleSwitches.isDisabled("rank.oneOutingOnePost"),
              !inItsJourney || !RuleSwitches.isDisabled("rank.journeyTakesItsDay") else { return [] }
        let book = DayBook(assetsByID: assetsByID, context: context)
        struct Piece {
            /// No two have the same, and one that has taken another in is a new one.
            let number: Int
            /// Nil for one that stands in the feed already.
            var index: Int?
            var spec: PostSpec
            /// Somebody has been to it.
            var wasSeen: Bool
            var days: ClosedRange<Int>
            var isAway: Bool
            var isAboutAnimals: Bool
            var showsFaces: Bool
            /// It has taken in a picture of the day before or after.
            var hasReached = false
            /// What several days of a journey left over (`gather`).
            var isAJourney = false
            var ids: [String] { spec.orderedAssetIDs }
        }
        var count = 0
        func piece(
            _ spec: PostSpec, index: Int?, wasSeen: Bool = false, holdsAJourney: Bool = false
        ) -> Piece? {
            let ids = spec.orderedAssetIDs, days = ids.compactMap(book.day)
            guard let first = days.min(), let last = days.max() else { return nil }
            let isAway = book.isAway(ids), isAJourney = inItsJourney && index != nil && isAway
                && first < last && last - first < TimePlaceCaption.dayRangeLongest
                && (holdsAJourney || spec.provenance.clusterID.contains(gathered))
            guard mayBeCompleted(spec, book: book, isAJourney: isAJourney) else { return nil }
            count += 1
            return Piece(
                number: count, index: index, spec: spec, wasSeen: wasSeen,
                days: first...last, isAway: isAway,
                isAboutAnimals: book.isAboutAnimals(ids), showsFaces: ids.contains(where: book.desk.hasFace),
                isAJourney: isAJourney
            )
        }
        var pieces = selected.compactMap { piece(prepared[$0].spec, index: $0) }
        let near = Set(pieces.flatMap { $0.days.lowerBound - 1...$0.days.upperBound + 1 })
        pieces = fuller.standing.filter { $0.post.orderedAssetIDs.contains { book.day($0).map(near.contains) == true } }
            .compactMap { piece($0.post, index: nil, wasSeen: $0.wasSeen) } + pieces
        /// A heading says "Christmas 2025" of one day only.
        func namesItsDay(_ piece: Piece) -> Bool {
            piece.spec.captionInputs?.holiday != nil && piece.days.count == 1
        }
        /// More may come of a day that is not over, and then its first picture is of that.
        func isOver(_ piece: Piece) -> Bool {
            piece.ids.allSatisfy { context.referenceDate.timeIntervalSince(book.date($0)) >= 24 * anHour }
        }
        /// A picture that stayed alone goes to the day of the journey beside it. A post that
        /// stands in the feed is told: it would take in one of every new day.
        func mayReach(_ one: Piece, _ two: Piece) -> Bool {
            beyondTheDay && one.index != nil && one.isAway && two.isAway
                && isOver(one) && isOver(two)
                && !one.hasReached && !two.hasReached && !one.wasSeen
                && !namesItsDay(one) && !namesItsDay(two)
                && min(one.ids.count, two.ids.count) == 1 && one.ids.count + two.ids.count >= 4
        }
        /// A weekend is one story. A day of a longer journey is one by itself, unless the post of
        /// the journey shows some of it too.
        func isOneStory(_ journey: Piece, _ day: Piece) -> Bool {
            journey.isAJourney && !day.isAJourney && journey.days.overlaps(day.days)
                && !namesItsDay(day)
                && (journey.days.count <= 3 || !Set(journey.ids.compactMap(book.day))
                    .isDisjoint(with: day.ids.compactMap(book.day)))
        }
        /// The days away from home that each post of the feed tells.
        let stays = !inItsJourney ? [] : (selected.map { prepared[$0].spec } + fuller.standing.map(\.post))
            .filter { book.isAway($0.orderedAssetIDs) }
            .map { (id: $0.id, days: Set($0.orderedAssetIDs.compactMap(book.day))) }
        /// Two small posts of one town, two days apart at most, are one stay when no other post
        /// tells of it.
        func isAShortStay(_ one: Piece, _ two: Piece) -> Bool {
            guard inItsJourney, !RuleSwitches.isDisabled("rank.shortStayIsOnePost"),
                  one.index != nil, one.isAway, two.isAway, isOver(one), isOver(two),
                  !namesItsDay(one), !namesItsDay(two),
                  one.ids.count + two.ids.count <= mostOfAShortStay else { return false }
            let first = min(one.days.lowerBound, two.days.lowerBound)
            let last = max(one.days.upperBound, two.days.upperBound)
            guard last - first <= 3,
                  let town = ground(of: one.spec, assetsByID: assetsByID, context: context),
                  town == ground(of: two.spec, assetsByID: assetsByID, context: context),
                  !book.wereHome(between: one.ids, and: two.ids) else { return false }
            return !stays.contains { stay in
                stay.id != one.spec.id && stay.id != two.spec.id
                    && stay.days.contains { first - 2...last + 2 ~= $0 }
            }
        }
        /// Days apart at most, of any two that become one.
        let longestReach = 2
        func pause(_ one: Piece, _ two: Piece) -> TimeInterval? {
            let small = min(one.ids.count, two.ids.count), both = one.ids.count + two.ids.count
            let isAStay = isAShortStay(one, two), reach = isAStay ? longestReach : 1
            guard !inItsJourney || isAStay
                    || one.index != nil && (isOneStory(one, two) || isOneStory(two, one)),
                  two.index != nil, both <= (small <= 3 ? mostWithLeftovers : mostOfADay),
                  one.days.lowerBound - reach <= two.days.upperBound,
                  two.days.lowerBound - reach <= one.days.upperBound,
                  context.phone(of: one.spec) == context.phone(of: two.spec)
            else { return nil }
            let (pause, look) = book.between(one.ids, two.ids)
            if isAStay { return pause }
            if one.wasSeen {
                return two.ids.count <= 3 && pause <= OneNight.longestPause
                    && book.isTheNight(of: one.spec, two.spec) ? pause : nil
            }
            if one.days.overlaps(two.days) {
                if one.isAway, two.isAway {
                    return pause <= 3 * anHour || small <= 2 && pause <= 6 * anHour || look < oneSubject
                        ? pause : nil
                }
                guard one.isAboutAnimals == two.isAboutAnimals,
                      one.showsFaces || two.showsFaces || look < 1 else { return nil }
                return pause <= anHour || look < sameSceneOfADay
                    || pause <= goesOnFor * anHour && book.silence(one.ids, two.ids) <= anHour
                    || small <= 2 && pause <= 6 * anHour && !one.isAboutAnimals
                        && one.showsFaces && two.showsFaces ? pause : nil
            }
            return mayReach(one, two) && pause <= 1.5 * 24 * anHour
                && !book.wereHome(between: one.ids, and: two.ids) ? pause : nil
        }
        /// The two as one post. Pictures that somebody has seen do not get smaller for others.
        func joined(_ host: Piece, _ guest: Int) -> PreparedPost? {
            var first = prepared[host.index ?? guest]
            if host.index == nil {
                first.spec = host.spec
                first.candidate.captionInputs = host.spec.captionInputs ?? first.candidate.captionInputs
            }
            func room(_ spec: PostSpec) -> Double {
                pageLaw.pages(of: spec).reduce(0) { $0 + $1.composition.fill }
            }
            guard let post = together(
                first, prepared[guest], asAnOuting: true,
                assetsByID: assetsByID, pageLaw: pageLaw, context: context
            ), !host.wasSeen || room(post.spec) - room(host.spec)
                >= roomOfItsOwn * Double(prepared[guest].spec.orderedAssetIDs.count) else { return nil }
            return post
        }
        /// Whether a day that said where it was still says so under the heading of its journey.
        func keepsWhere(_ day: PostSpec, in journey: PostSpec) -> Bool {
            let own = ground(of: day, assetsByID: assetsByID, context: context)
            return own == nil || own == ground(of: journey, assetsByID: assetsByID, context: context)
        }
        var gone: [Int] = [], refused = Set<[String]>()
        // All of them are gone through again after each that was joined, and nearly all are
        // years apart. So their days are compared before a post is touched, and what was found
        // of two posts is kept.
        var found: [SIMD2<Int>: TimeInterval?] = [:]
        while true {
            var next: (pause: TimeInterval, one: Int, two: Int)?
            let left = selected.lazy.filter { !gone.contains($0) }
            let firsts = pieces.map(\.days.lowerBound), lasts = pieces.map(\.days.upperBound)
            for one in pieces.indices
            where pieces[one].index.map({ context.mayTellWhole($0, of: left) }) ?? true {
                let first = firsts[one] - longestReach, last = lasts[one] + longestReach
                for two in pieces.indices.dropFirst(one + 1)
                where firsts[two] <= last && lasts[two] >= first
                    && !refused.contains([pieces[one].spec.id, pieces[two].spec.id]) {
                    let both = SIMD2(pieces[one].number, pieces[two].number)
                    let itsPause = found[both] ?? pause(pieces[one], pieces[two])
                    found[both] = .some(itsPause)
                    if let itsPause, itsPause < next?.pause ?? .infinity { next = (itsPause, one, two) }
                }
            }
            guard let next, let guest = pieces[next.two].index else { break }
            let host = pieces[next.one], other = pieces[next.two]
            let isReach = !inItsJourney
                && (!host.days.overlaps(other.days) || !book.keepsItsDate(host.spec, with: other.ids))
            guard !isReach || mayReach(host, other), var post = joined(host, guest),
                  !inItsJourney || keepsWhere(host.isAJourney ? other.spec : host.spec, in: post.spec)
            else { refused.insert([host.spec.id, other.spec.id]); continue }
            if let index = host.index {
                prepared[index] = post
                reseat(
                    post.spec.orderedAssetIDs, at: index, prepared: &prepared,
                    descriptors: &descriptors, candidateAssetSets: &candidateAssetSets,
                    candidateRecipes: &candidateRecipes, assetsByID: assetsByID, context: context
                )
                post = prepared[index]
            } else {
                refreshCaptionAfterTrim(&post.spec, assetsByID: assetsByID, context: context)
                fuller.rejoin(post.spec)
            }
            gone.append(guest)
            refused = refused.filter { !$0.contains(host.spec.id) }
            pieces.remove(at: next.two)
            guard var whole = piece(
                post.spec, index: host.index, wasSeen: host.wasSeen, holdsAJourney: inItsJourney
            ) else { pieces.remove(at: next.one); continue }
            whole.hasReached = host.hasReached || other.hasReached || isReach
            pieces[next.one] = whole
        }
        selected.removeAll(where: Set(gone).contains)
        return gone
    }

    /// What a clip is worth above what its one frame says, when it looks no nearer than this to
    /// anything in the post.
    private static let ofTheOtherFrames = EditorOverrides.double("WHOLE_CLIP", 0.1)
    private static let anotherView = 0.9
    private static let surelyMeant = EditorOverrides.double("WHOLE_DOUBT", 0.35)
    /// Two posts of one stay may have so many pictures together to be one. A day with more is
    /// a story by itself.
    private static let mostOfAShortStay = Int(EditorOverrides.double("WHOLE_STAY", 6))
    /// So many hours apart two posts are still of one happening when the camera never rested.
    private static let goesOnFor = EditorOverrides.double("WHOLE_ON", 3)
    /// Of one day, pictures nearer than this show the same scene.
    private static let sameSceneOfADay = EditorOverrides.double("WHOLE_SCENE", 0.62)

    /// Every post takes in what is left of its day and belongs to it. The fuller it is, the
    /// better and the newer a picture has to be. Returns how many stills and clips came in.
    static func completeTheDays(
        selected: [Int], prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>], candidateRecipes: inout [String],
        gone: Set<String>, fuller: inout FullerFeed,
        assetsByID: [String: AssetRecord], pageLaw: PageLaw, context: RankingContext
    ) -> (posts: Int, pictures: Int) {
        guard !context.isLeftInPieces, let left = fuller.left,
              !RuleSwitches.isDisabled("full.tellsItsDay") else { return (0, 0) }
        let book = DayBook(assetsByID: assetsByID, context: context)
        let hidden = Set(context.feedState.readerChoices.hidden.flatMap(\.all))
        // What stands in the feed was asked when it was made. Until somebody has been to it, it
        // takes in what came since.
        let since = fuller.standing.isEmpty ? [] : context.isStoryByStory ? context.offered
            : context.newAssetIDs.intersection(context.photographedSince())
        let standing = since.isEmpty ? [] : fuller.standing.filter { !$0.wasSeen }.map(\.post)
        let posts = selected.map { (index: Int?.some($0), spec: prepared[$0].spec) }
            + standing.map { (index: nil, spec: $0) }
        var shown = Set((context.postsCounted + fuller.rejoined + posts.map(\.spec)).flatMap(\.orderedAssetIDs))
            .union(hidden)

        // What is behind the opening of a first feed gets its day in the next pass (`mayTellWhole`).
        let reach = context.isFirstChapter ? DeviceFeedDefaults.openingPosts : posts.count
        var hosts: [Int: [Int]] = [:]
        for (at, post) in posts.enumerated().prefix(reach) where mayBeCompleted(post.spec, book: book) {
            for day in Set(post.spec.orderedAssetIDs.compactMap(book.day)) { hosts[day, default: []].append(at) }
        }
        /// The pictures shown on the days around one, which it may not repeat.
        var shownOf: [Int: [String]] = [:]
        for id in shown { if let day = book.day(id) { shownOf[day, default: []].append(id) } }

        var pools: [Int: [String]] = [:]
        for asset in context.assets
        where context.offered.contains(asset.stableID) || context.arrived.contains(asset.stableID) {
            let id = asset.stableID
            guard !shown.contains(id), !gone.contains(id), let day = book.day(id), let itsDay = hosts[day],
                  let event = context.eventOfAsset[id], !fuller.closed.contains(event),
                  !left.isLikeOne(of: hidden, id), !left.isARepeat(id), !book.desk.isDoubted(id)
            else { continue }
            // What another phone took in another town meanwhile is not of this day.
            let near = itsDay.filter {
                (posts[$0].index != nil || since.contains(id))
                    && context.phone(of: posts[$0].spec) == SessionClusterer.mark(of: event)
            }.map {
                at -> (post: Int, pause: TimeInterval, look: Double) in
                let (pause, look) = book.between([id], posts[at].spec.orderedAssetIDs)
                return (at, pause, look)
            }.min { $0.pause / anHour + 2 * $0.look < $1.pause / anHour + 2 * $1.look }
            guard let near else { continue }
            let own = posts[near.post].spec.orderedAssetIDs, isLikeIt = near.look <= oneSubject
            guard left.isFit(asset, beside: own),
                  isLikeIt || near.pause <= aFewMinutes || !left.isFromElsewhere(id),
                  isLikeIt || near.pause <= anHour || book.isAway([id] + own),
                  near.pause <= 3 * anHour || own.count == 1 || book.value(id) >= 0.5
            else { continue }
            pools[near.post, default: []].append(id)
        }

        var outcome = (posts: 0, pictures: 0)
        for (at, its) in posts.enumerated() {
            guard var pool = pools[at] else { continue }
            // A page that was full stays a page, and when the others are deleted this is the
            // post it was.
            var founder = its.spec
            if founder.madeOf == nil { founder.madeOf = [founder] }
            let own = founder.orderedAssetIDs
            var post = own
            func spec(_ more: [String]) -> PostSpec {
                grown(founder, by: more, assetsByID: assetsByID, context: context)
            }
            func room(_ more: [String]) -> Double {
                pageLaw.pages(of: spec(more)).reduce(0) { $0 + $1.composition.fill }
            }
            /// Whether its heading says where it was. A picture from elsewhere would take that
            /// away, and one that does not say so may wait for another that does.
            func saysWhere(_ more: [String]) -> Bool {
                var whole = spec(more)
                refreshCaptionAfterTrim(&whole, assetsByID: assetsByID, context: context, founders: own)
                return ground(of: whole, assetsByID: assetsByID, context: context) != nil
            }
            let hadAPlace = saysWhere([])
            var waiting: [String] = []
            /// How much it would add to this post, or nil where it does not belong in it.
            func news(of id: String, to post: [String]) -> Double? {
                let looks = post.map {
                    (look: book.look(id, $0), pause: abs(book.date(id).timeIntervalSince(book.date($0))))
                }
                let isBeside = looks.contains { $0.pause <= aFewMinutes || $0.look <= besideIt }
                // What came after a post was made is told however full that is.
                let bar = (isBeside ? plainest : elsewhereInTheDay)
                    + (post.count <= 4 || its.index == nil && context.feedIsFinished ? 0
                        : post.count <= 7 ? 0.15 : 0.30)
                // One frame says little of a clip. Where it shows something else than all of
                // these it is given that much, if they filmed it themselves. An accident looks like
                // nothing else either, and there the junk probe has its doubts.
                let isAnotherScene = left.isTheirClip(id) && looks.allSatisfy { $0.look >= anotherView }
                    && left.junk(id) <= surelyMeant && !RuleSwitches.isDisabled("full.clipsHaveTheirBar")
                let value = book.value(id) + (isAnotherScene ? ofTheOtherFrames : 0), day = book.day(id) ?? 0
                guard value >= bar,
                      !(post + (day - 1...day + 1).flatMap { shownOf[$0] ?? [] }).contains(where: {
                          book.isTheViewAgain(id, $0) || left.isOneFilm(id, $0)
                              || SameShot.isSame(id, $0, in: left.context.sameShot)
                      }) else { return nil }
                let ofTheScene = looks.count { $0.look < oneSubject && $0.pause < aFewMinutes }
                guard ofTheScene < 3,
                      post.count < 5 || ofTheScene == 0 && looks.count(where: { $0.look < 0.7 }) < 3,
                      post.count < 8 || looks.allSatisfy({ $0.look >= 0.8 }) else { return nil }
                return value + 0.8 * min(1, looks.map(\.look).min() ?? 1)
            }
            while post.count < mostOfADay {
                var best: (news: Double, id: String)?
                for id in pool {
                    guard let news = news(of: id, to: post) else { continue }
                    if news > best?.news ?? -1 || news == best?.news && id < best?.id ?? "" {
                        best = (news, id)
                    }
                }
                guard let best else { break }
                pool.removeAll { $0 == best.id }
                // What the feed shows, of whatever day, it does not show again.
                guard !shown.contains(where: { book.look(best.id, $0) < alreadySeen }) else { continue }
                // It brings more to look at, and does not only make the others smaller.
                let more = post.filter { !own.contains($0) }
                guard room(more + [best.id]) - room(more) >= roomOfItsOwn,
                      book.keepsItsDate(founder, with: more + [best.id]) else { continue }
                if hadAPlace, !saysWhere(more + [best.id]) { waiting.append(best.id); continue }
                post.append(best.id)
                pool += waiting
                waiting = []
                shown.insert(best.id)
                if let day = book.day(best.id) { shownOf[day, default: []].append(best.id) }
            }
            let more = post.filter { !own.contains($0) }
            guard !more.isEmpty else { continue }
            if let index = its.index {
                prepared[index].spec = spec(more)
                prepared[index].candidate.archetype = prepared[index].spec.archetype
                reseat(
                    prepared[index].spec.orderedAssetIDs, at: index, prepared: &prepared,
                    descriptors: &descriptors, candidateAssetSets: &candidateAssetSets,
                    candidateRecipes: &candidateRecipes, assetsByID: assetsByID, context: context,
                    founders: own
                )
            } else {
                var whole = spec(more)
                refreshCaptionAfterTrim(&whole, assetsByID: assetsByID, context: context, founders: own)
                fuller.rejoin(whole)
            }
            outcome.posts += 1
            outcome.pictures += more.count
        }
        return outcome
    }

    /// The post with these pictures too, in the order they were taken, behind the picture it
    /// opens on.
    static func grown(
        _ spec: PostSpec, by more: [String], assetsByID: [String: AssetRecord], context: RankingContext
    ) -> PostSpec {
        func date(_ id: String) -> Date { assetsByID[id]?.creationDate ?? .distantPast }
        var spec = spec
        for id in more {
            let at = spec.orderedAssetIDs.indices.dropFirst().first { date(spec.orderedAssetIDs[$0]) > date(id) }
            spec.orderedAssetIDs.insert(id, at: at ?? spec.orderedAssetIDs.endIndex)
            guard let asset = assetsByID[id], asset.mediaType == .video else { continue }
            spec.videoTrims[id] = PostCandidateGenerator.bestVideoTrim(for: asset, signal: context.signals[id])
        }
        if !more.isEmpty, spec.archetype == .heroShot { spec.archetype = .montage }
        return spec
    }
}

/// What a day still has to tell when its post stands in front of the reader already.
///
/// While a library is read for the first time the posts somebody has reached stay as they
/// are, whatever is found out about their days. The rest of such a day used to come as a
/// second post, twenty posts later, that looked much like the first. It comes now only where
/// it shows something else. Anything less waits until the feed is made anew.
///
/// The same goes for what a promised post takes in. Somebody may come to that post before the
/// feed it was made for is up, and then they see it without its company
/// (`StreamingRevealPolicy.withoutCompany`), which is no post of its own either.
extension FeedRanker {
    /// So many pictures nobody has seen the like of make a post of a day that was told. Two do
    /// where there are no others.
    private static let anotherScene = 3

    /// Returns the posts that wait.
    static func holdBackWhatWasTold(
        selected: inout [Int], prepared: [PreparedPost], fuller: inout FullerFeed,
        assetsByID: [String: AssetRecord], context: RankingContext
    ) -> [Int] {
        let state = context.feedState, queue = state.queue
        guard state.streamingReveal?.isOpen == true, !queue.isEmpty, !context.isFirstChapter,
              !context.feedIsFinished, !RuleSwitches.isDisabled("rank.toldDaysWait") else { return [] }
        let book = DayBook(assetsByID: assetsByID, context: context)
        var toldOf: [Int: [String]] = [:]
        for id in queue.flatMap(\.orderedAssetIDs) {
            if let day = book.day(id) { toldOf[day, default: []].append(id) }
        }
        let choices = context.feedState.readerChoices
        func waits(_ spec: PostSpec) -> Bool {
            let ids = spec.orderedAssetIDs
            guard spec.archetype != .thenAndNow, !choices.isLoved(spec),
                  !ids.contains(where: { assetsByID[$0]?.isFavorite == true }) else { return false }
            let days = ids.compactMap(book.day)
            guard !days.isEmpty, days.allSatisfy({ toldOf[$0] != nil }) else { return false }
            let seen = Set(days).flatMap { toldOf[$0] ?? [] }
            return ids.count { id in !seen.contains { book.look(id, $0) < oneSubject } }
                < min(anotherScene, max(2, ids.count))
        }
        for var post in fuller.rejoined {
            guard let before = queue.first(where: { $0.id == post.id }), let parts = post.madeOf
            else { continue }
            let seen = Set(before.orderedAssetIDs)
            post.madeOf = parts.filter { !seen.isDisjoint(with: $0.orderedAssetIDs) || !waits($0) }
            if post.madeOf != parts { fuller.rejoin(post) }
        }
        let waiting = selected.filter { waits(prepared[$0].spec) }
        selected.removeAll(where: Set(waiting).contains)
        return waiting
    }
}

/// A day that turns is told in as many posts as it has parts.
///
/// The rules before this one keep an occasion to three posts, and fold what is more into another
/// post of the same day. On a wedding from morning to night that made one post of the dressing
/// and the dancing, and another of the church between the two. Where a post has become too full,
/// its day is laid out by the clock once more and cut where it really turned: somebody went
/// to another town, or put the phone away for long, or what came after a pause looks like nothing
/// before it. No picture comes or goes. The first feed is asked too, because what somebody has
/// read there stays as it is. It comes last: whatever joins posts would join the parts again.
extension FeedRanker {
    /// A post this full is looked at, and one with more than the second of them is too long
    /// even where the day never turned.
    static let tooFull = Int(EditorOverrides.double("PARTS_FROM", Double(mostOfADay + 1)))
    private static let muchTooFull = mostWithLeftovers
    /// So many pictures are a post by themselves. A day has a part for every so many.
    private static let leastOfAPart = 4
    private static let usualPart = Int(EditorOverrides.double("PARTS_USUAL", 7))
    private static let mostPartsOfADay = 6
    /// Kilometres to another town, after half an hour without a photograph.
    private static let anotherTown = EditorOverrides.double("PARTS_FAR", 10)
    private static let onTheWay = 0.5
    /// Hours of rest that part a day in one place, and those that do where it also looks
    /// different from then on.
    private static let longRest = 4.0
    private static let shortRest = EditorOverrides.double("PARTS_REST", 1.25)
    private static let anotherLook = EditorOverrides.double("PARTS_LOOK", 0.75)

    /// Returns the posts that went and the ones that are new. What somebody met half told stands
    /// in the feed, and changes there.
    static func tellInParts(
        selected: inout [Int], prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>], candidateRecipes: inout [String],
        fuller: inout FullerFeed, assetsByID: [String: AssetRecord], context: RankingContext
    ) -> (gone: [Int], born: [Int]) {
        let met = context.feedState.queue.filter { context.metInPart.contains($0.id) }.compactMap { old in
            standing(fuller.rejoined.first { $0.id == old.id } ?? old, among: prepared)
        }
        guard !RuleSwitches.isDisabled("rank.fullDayInParts"),
              !met.isEmpty || selected.contains(where: { prepared[$0].spec.orderedAssetIDs.count >= tooFull })
        else { return ([], []) }
        let book = DayBook(assetsByID: assetsByID, context: context)
        let choices = context.feedState.readerChoices, hearts = choices.loved.map(\.post)
        /// Where it is among the prepared ones, if it does not stand in the feed.
        typealias Told = (at: Int?, post: PreparedPost)
        // By day. The pictures of another phone are a day of their own, and so are those of an animal.
        var posts: [String: [Told]] = [:]
        for one in met.map({ (at: nil, post: $0) }) + selected.map({ (at: $0, post: prepared[$0]) }) as [Told]
        where mayBeCompleted(one.post.spec, book: book, lovedOrNot: true) {
            let spec = one.post.spec, days = Set(spec.orderedAssetIDs.compactMap(book.day))
            guard days.count == 1, let day = days.first,
                  !context.feedState.likedPostIDs.contains(spec.id) || hearts.contains(where: { $0.id == spec.id })
            else { continue }
            let isAnimal = book.isAboutAnimals(spec.orderedAssetIDs)
            posts["\(day) \(context.phone(of: spec)) \(isAnimal)", default: []].append(one)
        }
        var gone: [Int] = [], born: [Int] = []
        func isTooFull(_ one: Told) -> Bool { one.post.spec.orderedAssetIDs.count >= tooFull }
        /// Whether one that was met tells the same hours as another, and the two are more than
        /// one post can show. Nobody wants to see those hours twice.
        func isBraided(_ its: [Told]) -> Bool {
            let hours = its.map { $0.post.spec.orderedAssetIDs.map(book.date) }.map { ($0.min() ?? .distantPast)...($0.max() ?? .distantPast) }
            return its.map(\.post.spec.orderedAssetIDs.count).reduce(0, +) >= tooFull && its.indices.contains { one in
                its[one].at == nil && hours.indices.contains { $0 != one && hours[$0].overlaps(hours[one]) }
            }
        }
        for (_, all) in posts.sorted(by: { $0.key < $1.key }) where all.contains(where: isTooFull) || isBraided(all) {
            // A post of the hours after midnight alone has the next date over it. It stays as it
            // is, and the rest of the day is cut without it.
            let day = all.flatMap(\.post.spec.orderedAssetIDs)
            let its = all.filter { book.keepsItsWords($0.post.spec, showing: day) }, isBraided = isBraided(its)
            guard its.contains(where: isTooFull) || isBraided else { continue }
            // A day at one ground with a name is one, however long the queues there were. A state
            // is no ground.
            let grounds = Set(its.map(\.post.spec.captionInputs?.venueName).map { name in
                context.placeNamer?.isAState(name) == true ? nil : name
            })
            let ids = Set(its.flatMap(\.post.spec.orderedAssetIDs))
                .sorted { (book.date($0), $0) < (book.date($1), $1) }
            let old = its.map(\.post), told = old.map { Set($0.spec.orderedAssetIDs) }
            // A heart is on photographs. A post that only has the id of a loved one is not loved.
            let loved = told.filter { ids in hearts.contains { Set($0.orderedAssetIDs) == ids } }
            guard grounds.count > 1 || grounds.contains(nil) || isBraided,
                  case let turned = parts(of: ids, forAsManyAs: its.count, book: book),
                  case let cut = keepingWhatIsLoved(
                      turned.parts, hearts: hearts, standing: loved, book: book
                  ) { part in
                      old.indices.allSatisfy {
                          told[$0].isDisjoint(with: part) || book.keepsItsWords(old[$0].spec, showing: part)
                      }
                  },
                  // As many posts as before are better where each is one part now, or one was too long.
                  cut.count > 1, cut.count > its.count || cut.count == its.count
                      && (turned.isAll || told.contains { $0.count > muchTooFull }) || isBraided,
                  Set(cut.map { Set($0) }) != Set(told),
                  Set(loved).isSubset(of: cut.map { Set($0) }),
                  // One heart on two parts holds together what lies between them. Before that is
                  // longer than any post was, the day stays as it is.
                  cut.allSatisfy({ part in
                      part.count <= max(muchTooFull, told.map(\.count).max() ?? 0) || loved.contains(Set(part))
                  }) else { continue }
            let parts = withoutWhatWasHidden(cut, choices: choices, book: book)
            // Each part goes on in the post that shows most of it, and the others are new. Those
            // that stand in the feed come first. Only what somebody loved goes on under the id
            // that they loved it by.
            let shared = parts.indices.flatMap { part in
                told.indices.map { (part: part, from: $0, count: told[$0].intersection(parts[part]).count) }
            }.filter { $0.count > 0 }.sorted {
                (its[$0.from].at == nil ? 0 : 1, $1.count, $0.part, $0.from)
                    < (its[$1.from].at == nil ? 0 : 1, $0.count, $1.part, $1.from)
            }
            var home: [Int: Int] = [:]
            for isLoved in [true, false] {
                for one in shared where home[one.part] == nil && !home.values.contains(one.from) {
                    let loved = hearts.filter { $0.id == old[one.from].spec.id }.map {
                        Set($0.orderedAssetIDs).intersection(ids)
                    }
                    if loved.isEmpty != isLoved, loved.allSatisfy({ !$0.isEmpty && $0.isSubset(of: parts[one.part]) }) {
                        home[one.part] = one.from
                    }
                }
            }
            // One that stands in the feed can not leave it here.
            guard its.indices.allSatisfy({ its[$0].at != nil || home.values.contains($0) }) else { continue }
            var whole: [Int] = []
            for (number, part) in parts.enumerated() {
                guard let from = home[number] ?? shared.first(where: { $0.part == number })?.from else { continue }
                let isNew = home[number] == nil
                if !isNew, told[from] == Set(part) {
                    its[from].at.map { whole.append($0) }
                    continue
                }
                var post = isNew
                    ? anotherPart(of: old[from], showing: part, from: number + 1, among: prepared, context: context)
                    : old[from]
                let events = Set(part.compactMap { context.eventOfAsset[$0] }).sorted()
                if !events.isEmpty { (post.spec.provenance.eventIDs, post.candidate.eventIDs) = (events, events) }
                if old[from].spec.archetype == .heroShot {
                    (post.spec.archetype, post.candidate.archetype) = (.montage, .montage)
                }
                post.spec.madeOf = nil
                post.spec.layout = nil
                for other in old {
                    post.spec.cropRects.merge(other.spec.cropRects) { own, _ in own }
                    post.spec.videoTrims.merge(other.spec.videoTrims) { own, _ in own }
                }
                let isAsLoved = hearts.contains { part.starts(with: $0.orderedAssetIDs) }
                let first = isAsLoved ? part[0] : isNew ? nil : post.spec.orderedAssetIDs.first
                let opener = first.flatMap { part.contains($0) ? $0 : nil }
                    ?? openingFrame(of: part, desk: book.desk) ?? part[0]
                let order = [opener] + part.filter { $0 != opener }
                guard isNew || its[from].at != nil else {
                    post.spec.orderedAssetIDs = order
                    post.spec.cropRects = post.spec.cropRects.filter { part.contains($0.key) }
                    post.spec.videoTrims = post.spec.videoTrims.filter { part.contains($0.key) }
                    refreshCaptionAfterTrim(&post.spec, assetsByID: assetsByID, context: context)
                    fuller.rejoin(post.spec)
                    continue
                }
                let index = isNew ? prepared.count : its[from].at ?? prepared.count
                if isNew {
                    prepared.append(post)
                    descriptors.append(descriptors[0])
                    candidateAssetSets.append([])
                    candidateRecipes.append("")
                    born.append(index)
                }
                whole.append(index)
                prepared[index] = post
                reseat(
                    order, at: index, prepared: &prepared,
                    descriptors: &descriptors, candidateAssetSets: &candidateAssetSets,
                    candidateRecipes: &candidateRecipes, assetsByID: assetsByID, context: context
                )
            }
            let those = its.compactMap(\.at), place = (selected.firstIndex(where: those.contains) ?? 0) + 1
            selected.insert(contentsOf: whole.filter { !those.contains($0) }, at: min(place, selected.count))
            gone += those.filter { !whole.contains($0) }
            selected.removeAll(where: gone.contains)
            func start(_ at: Int) -> Date { prepared[at].spec.orderedAssetIDs.map(book.date).min() ?? .distantPast }
            setApart(
                selected.filter { prepared[$0].spec.orderedAssetIDs.allSatisfy { book.day($0) == book.day(ids[0]) } }
                    .sorted { (start($0), $0) < (start($1), $1) },
                in: &selected, window: max(1, context.configuration.occasionSpacingPositions)
            )
        }
        return (gone, born)
    }

    /// The pictures of a day, in the order they were taken, cut where the day turned. The
    /// clearest turns come first, and every part keeps enough for a post. Also whether it is
    /// cut at all of them.
    private static func parts(
        of ids: [String], forAsManyAs posts: Int, book: DayBook
    ) -> (parts: [[String]], isAll: Bool) {
        /// Hours without a photograph before this one.
        let rests = [0] + zip(ids, ids.dropFirst()).map { book.silence([$0], [$1]) / anHour }
        /// How clearly the day turns at this picture, or nil.
        func turn(at place: Int) -> Double? {
            let before = ids[..<place], after = ids[place...], rest = rests[place]
            func spot(_ id: String) -> Coordinate? { book.assetsByID[id]?.coordinate }
            if rest >= onTheWay, let start = before.reversed().lazy.compactMap(spot).first,
               let end = after.lazy.compactMap(spot).first,
               ReplayGeography.distanceKilometers(from: start, to: end) >= anotherTown { return 24 + rest }
            if rest >= longRest { return rest }
            let isAnotherLook = before.suffix(leastOfAPart).allSatisfy { one in
                after.prefix(leastOfAPart).allSatisfy { book.look(one, $0) >= anotherLook }
            }
            return rest >= shortRest && isAnotherLook ? rest : nil
        }
        var cuts = [0, ids.count]
        let most = min(mostPartsOfADay, max(2, posts, ids.count / usualPart))
        let turns = ids.indices.dropFirst().compactMap { at in turn(at: at).map { (at: at, by: $0) } }
        for next in turns.sorted(by: { ($1.by, $0.at) < ($0.by, $1.at) }) where cuts.count <= most {
            let trial = (cuts + [next.at]).sorted()
            if zip(trial, trial.dropFirst()).allSatisfy({ $1 - $0 >= leastOfAPart }) { cuts = trial }
        }
        // What never turned and is more than anybody swipes through parts where it rested most.
        // Whoever looks on the same evening keeps what they get, so nobody waits for its end.
        while cuts.count <= mostPartsOfADay,
              let long = zip(cuts, cuts.dropFirst()).first(where: { $1 - $0 > muchTooFull }) {
            let places = Array(long.0 + leastOfAPart...long.1 - leastOfAPart)
            // Of rests much alike one that leaves two posts and not three.
            let clear = places.filter { place in places.allSatisfy { rests[$0] <= 2 * rests[place] } }
            let halves = clear.filter { max($0 - long.0, long.1 - $0) <= muchTooFull }
            guard let widest = (halves.isEmpty ? clear : halves).max(by: { rests[$0] < rests[$1] }) else { break }
            cuts = (cuts + [widest]).sorted()
        }
        return (zip(cuts, cuts.dropFirst()).map { Array(ids[$0..<$1]) }, turns.allSatisfy { cuts.contains($0.at) })
    }

    /// The same parts, but what somebody loved of this day is one of them, as they loved it. Two
    /// or three pictures are one only where they stand as a post already, and otherwise the day
    /// is not cut between them. What is too little then for a post, or would have other words
    /// over it than now, goes to the part nearest to it that nobody loved. Nothing where none is.
    private static func keepingWhatIsLoved(
        _ parts: [[String]], hearts: [PostSpec], standing: [Set<String>], book: DayBook,
        keepsWords: ([String]) -> Bool
    ) -> [[String]] {
        guard parts.count > 1 else { return parts }
        var loved: [[String]] = [], rest = parts
        // One heart may lie within another. What stands in this feed goes first.
        for heart in hearts.filter({ standing.contains(Set($0.orderedAssetIDs)) }) + hearts
        where Set(heart.orderedAssetIDs.compactMap(book.day)).count == 1 {
            let theirs = heart.orderedAssetIDs.filter(Set(rest.joined()).contains)
            let touched = rest.indices.filter { !Set(theirs).isDisjoint(with: rest[$0]) }
            guard let first = touched.first, let last = touched.last,
                  Set(loved.joined()).isDisjoint(with: heart.orderedAssetIDs) else { continue }
            if theirs.count < leastOfAPart, !standing.contains(Set(theirs)) {
                rest.replaceSubrange(first...last, with: [Array(rest[first...last].joined())])
            } else {
                rest = rest.map { $0.filter { !theirs.contains($0) } }.filter { !$0.isEmpty }
                loved.append(theirs)
            }
        }
        while let odd = rest.firstIndex(where: { $0.count < leastOfAPart || !keepsWords($0) }) {
            let few = rest.remove(at: odd)
            let pauses = rest.map { book.between($0, few).pause }
            if let near = pauses.indices.min(by: { pauses[$0] < pauses[$1] }) {
                rest[near] = (rest[near] + few).sorted { (book.date($0), $0) < (book.date($1), $1) }
            } else if few.count < leastOfAPart, let own = loved.firstIndex(where: { !standing.contains(Set($0)) }) {
                loved[own] += few
            } else {
                return []
            }
        }
        func start(_ part: [String]) -> Date { part.map(book.date).min() ?? .distantPast }
        return (loved + rest).sorted { start($0) < start($1) }
    }

    /// What was hidden may stand among much else, but it is not back by itself. Where a part shows
    /// hardly anything else, what was not hidden is a part, or goes to the one nearest to it.
    private static func withoutWhatWasHidden(
        _ parts: [[String]], choices: ReaderChoices, book: DayBook
    ) -> [[String]] {
        func isHidden(_ id: String) -> Bool { choices.mostlyRepeatsAHiddenStory([id]) }
        var few: [[String]] = []
        var parts = parts.compactMap { part -> [String]? in
            guard choices.mostlyRepeatsAHiddenStory(part) else { return part }
            let rest = part.filter { !isHidden($0) }
            if rest.count < leastOfAPart, !rest.isEmpty { few.append(rest) }
            return rest.count < leastOfAPart ? nil : rest
        }
        for rest in few {
            let pauses = parts.map { book.between($0, rest).pause }
            guard let near = pauses.indices.min(by: { pauses[$0] < pauses[$1] }) else { return few }
            parts[near] = (parts[near] + rest).sorted { (book.date($0), $0) < (book.date($1), $1) }
        }
        return parts
    }

    /// A post of the feed as the ranking knows one, with the music of a post of its occasion.
    private static func standing(_ spec: PostSpec, among prepared: [PreparedPost]) -> PreparedPost? {
        let events = Set(spec.provenance.eventIDs ?? [])
        guard let inputs = spec.captionInputs,
              var post = prepared.first(where: { !events.isDisjoint(with: $0.candidate.eventIDs ?? []) })
                  ?? prepared.first else { return nil }
        post.candidate.id = spec.provenance.candidateID
        post.candidate.clusterID = spec.provenance.clusterID
        post.candidate.lens = spec.provenance.lens
        post.candidate.archetype = spec.archetype
        post.candidate.eventIDs = spec.provenance.eventIDs
        post.candidate.captionInputs = inputs
        post.candidate.noveltySeed = spec.seed
        post.spec = spec
        return post
    }

    /// Puts other posts between those of one day, given by the clock, the one that stood first in front of the
    /// others. In a short feed they begin sooner, or they would all stand at its end. The last
    /// post stays the last. Where there is too little else they follow each other by the clock.
    private static func setApart(_ day: [Int], in selected: inout [Int], window: Int) {
        guard day.count > 1, let first = selected.firstIndex(where: day.contains) else { return }
        let others = selected.filter { !day.contains($0) }, gaps = day.count - 1
        let room = others.count - 1, isAlone = room < gaps
        let head = isAlone ? min(first, others.count) : min(first, max(0, room - 3 * gaps))
        let span = isAlone ? 0 : min(room - head, window * gaps)
        let order = isAlone ? day : [selected[first]] + day.filter { $0 != selected[first] }
        selected = others
        for (turn, index) in order.enumerated().reversed() {
            selected.insert(index, at: head + turn * span / gaps)
        }
    }

    /// A post for a part of the day that has none. Two posts with one id end the app, and under
    /// the id of one that was loved or hidden this would wear its heart, or go with it.
    private static func anotherPart(
        of post: PreparedPost, showing ids: [String], from first: Int, among others: [PreparedPost],
        context: RankingContext
    ) -> PreparedPost {
        let choices = context.feedState.readerChoices
        let standing = Set(others.map(\.spec.id) + context.feedState.queue.map(\.id))
            .union(choices.hidden.map(\.post.id)).union(context.feedState.hiddenPostIDs ?? [])
        var number = first
        func name() -> String { "\(post.candidate.id)#turn\(number)" }
        while standing.contains("post:\(name())") || choices.loved.contains(where: {
            $0.id == "post:\(name())" && !Set($0.post.orderedAssetIDs).isSubset(of: ids)
        }) { number += 1 }
        var part = post
        part.candidate.id = name()
        part.candidate.orderedAssetIDs = ids
        part.candidate.noveltySeed &+= UInt64(100 + number)
        part.candidate.layout = nil
        part.spec.id = "post:\(part.candidate.id)"
        part.spec.seed = part.candidate.noveltySeed
        part.spec.provenance.candidateID = part.candidate.id
        part.spec.provenance.clusterID += ":turn-\(number)"
        return part
    }
}
