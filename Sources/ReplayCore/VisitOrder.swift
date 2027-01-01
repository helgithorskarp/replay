import Foundation

/// The order the feed is in when somebody comes back to it.
///
/// Decided once per visit, before the first frame, and never while anybody is
/// reading: a post from this day in an earlier year, then the posts holding
/// photographs taken since they were last here, then everything they have not
/// read in the order it already had, then what they have read, longest ago
/// first. A hard day keeps its place in this and never opens the visit
/// (`HardDays`). What they read the last time stands above the post it opens on
/// (`visit`). A feed that is made anew for somebody who had read most of the old one
/// begins at its beginning instead (`FeedState.startsAgain`).
///
/// Everything here is a pure function of its arguments. No post is lost and
/// none is doubled, and the same input always gives the same order.
public enum VisitOrder {
    /// How many new posts may stand next to each other.
    public static let newPostsInARow = 3

    /// A trip told in one post is about each of its days when it is shorter than this. Half
    /// a day less than fourteen, for the night on which the clocks change.
    private static let longestTrip: TimeInterval = 13.5 * 86_400

    /// How far behind a lone picture the post may stand that goes first in its place. It is the
    /// next one or the one after that nearly always.
    private static let opensWithin = 8

    /// What was taken this long before they had a post on the screen is of the days they were
    /// living with the feed. It can join the post after that: it was taken a minute before the
    /// app was opened, or lay in iCloud until the evening.
    public static let looksBack: TimeInterval = 86_400

    // MARK: Read or not

    /// When each post in `queue` was last on screen, for the ones that were.
    ///
    /// A post is read when the telling it holds was, or when at least half of
    /// its photographs were in one telling that was. The second half matters
    /// after an update has remade the feed: the posts are new objects with new
    /// ids, and somebody who read their whole feed yesterday should not be
    /// told that none of it was.
    ///
    /// Three posts of one picture each may have become one. They count together, in
    /// however many tellings they were read. And a post made of several opens like the first
    /// of them: somebody who read that one has not seen the others.
    ///
    /// - Parameter since: what was on screen before this does not count.
    public static func readDates(
        queue: [PostSpec],
        tellingHistory: [String: [TellingRecord]],
        since: Date? = nil
    ) -> [String: Date] {
        let seen = tellingHistory.values.flatMap {
            $0.filter { record in
                record.wasSeen && (since.map { (record.seenAt ?? .distantPast) >= $0 } ?? true)
            }
        }
        guard !seen.isEmpty else { return [:] }
        var byTelling: [TellingIdentity: Date] = [:]
        var recordsByAsset: [String: [Int]] = [:]
        for (index, record) in seen.enumerated() {
            let date = record.seenAt ?? .distantPast
            let identity = TellingIdentity(seed: record.seed, opening: record.openingAssetID)
            byTelling[identity] = max(byTelling[identity] ?? .distantPast, date)
            for assetID in record.assetIDs {
                recordsByAsset[assetID, default: []].append(index)
            }
        }
        var result: [String: Date] = [:]
        for post in queue {
            guard let opening = post.orderedAssetIDs.first else { continue }
            let members = Set(post.orderedAssetIDs)
            var latest = post.madeOf?.count ?? 0 > 1
                ? nil : byTelling[TellingIdentity(seed: post.seed, opening: opening)]
            var shared: [Int: Int] = [:]
            for assetID in members {
                for index in recordsByAsset[assetID] ?? [] {
                    shared[index, default: 0] += 1
                }
            }
            for (index, count) in shared where count * 2 >= members.count {
                let date = seen[index].seenAt ?? .distantPast
                latest = max(latest ?? .distantPast, date)
            }
            let read = members.compactMap { recordsByAsset[$0] }
            if latest == nil, read.count * 2 >= members.count {
                latest = read.joined().map { seen[$0].seenAt ?? .distantPast }.max()
            }
            if let latest { result[post.id] = latest }
        }
        return result
    }

    private struct TellingIdentity: Hashable {
        let seed: UInt64
        let opening: String
    }

    // MARK: A new visit

    /// The whole feed, in the order this visit reads it.
    ///
    /// `lastVisitAt` is when the reader last left. Nil means it was never
    /// recorded, and then no post can claim to be new since.
    public static func arrange(
        queue: [PostSpec],
        assets: [String: AssetRecord],
        signals: [String: VisionSignals] = [:],
        tellingHistory: [String: [TellingRecord]],
        readThroughAt: Date? = nil,
        lastVisitAt: Date?,
        now: Date,
        deviceTimeZone: TimeZone
    ) -> [PostSpec] {
        ordered(
            queue: queue, assets: assets, signals: signals, tellingHistory: tellingHistory,
            readThroughAt: readThroughAt, lastVisitAt: lastVisitAt, now: now,
            deviceTimeZone: deviceTimeZone
        ).posts
    }

    /// The same order, and what they read in their last visit stands right above the post that
    /// the new one opens on, in the order they read it. Whoever looks for a post of yesterday
    /// turns back to it, as they would have done yesterday, and need not go through the whole
    /// feed. Never more than half of the feed stands above, and nothing does when nothing is
    /// unread: then the feed begins again.
    ///
    /// Whoever opened the app at breakfast and put it away has read one post since. That is a
    /// glance, and what they read the evening before still stands above it.
    ///
    /// - Parameter longestPause: two posts read further apart than this were read in two visits.
    /// - Returns: the feed, and the post the visit opens on.
    public static func visit(
        queue: [PostSpec],
        assets: [String: AssetRecord],
        signals: [String: VisionSignals] = [:],
        tellingHistory: [String: [TellingRecord]],
        readThroughAt: Date? = nil,
        lastVisitAt: Date?,
        longestPause: TimeInterval,
        now: Date,
        deviceTimeZone: TimeZone
    ) -> (posts: [PostSpec], opensOn: String?) {
        let (posts, read, isReadThrough) = ordered(
            queue: queue, assets: assets, signals: signals, tellingHistory: tellingHistory,
            readThroughAt: readThroughAt, lastVisitAt: lastVisitAt, now: now,
            deviceTimeZone: deviceTimeZone
        )
        let opening = posts.first?.id
        guard !isReadThrough, !RuleSwitches.isDisabled("visit.lastVisitAbove") else {
            return (posts, opening)
        }
        var above: [PostSpec] = []
        var next: Date?
        var ofThisVisit = 0
        for (date, post) in read.reversed() where post.id != opening {
            guard above.count < posts.count / 2, date > .distantPast else { break }
            if let next, next.timeIntervalSince(date) > longestPause {
                guard ofThisVisit <= aGlance else { break }
                ofThisVisit = 0
            }
            above.append(post)
            ofThisVisit += 1
            next = date
        }
        let ids = Set(above.map(\.id))
        return (above.reversed() + posts.filter { !ids.contains($0.id) }, opening)
    }

    /// The posts that somebody has on the screen who only looks in.
    private static let aGlance = 2

    /// The order of a visit, what of it was read, the oldest reading first, and whether that is
    /// all there is.
    private static func ordered(
        queue: [PostSpec],
        assets: [String: AssetRecord],
        signals: [String: VisionSignals],
        tellingHistory: [String: [TellingRecord]],
        readThroughAt: Date?,
        lastVisitAt: Date?,
        now: Date,
        deviceTimeZone: TimeZone
    ) -> (posts: [PostSpec], read: [(date: Date, post: PostSpec)], isReadThrough: Bool) {
        guard !RuleSwitches.isDisabled("feed.visitOrder") else { return (queue, [], true) }
        // The clock ran ahead while they read these: nobody knows when that was.
        func readDates(since: Date? = nil) -> [String: Date] {
            Self.readDates(queue: queue, tellingHistory: tellingHistory, since: since)
                .mapValues { $0 > now ? .distantPast : $0 }
        }
        // Nobody is offered a day twice, whichever feed they read it in.
        var readAt = readDates()
        let hardDays = HardDays(assets: assets, signals: signals)
        let anniversary = anniversaryPost(
            in: queue, assets: assets, hardDays: hardDays, readAt: readAt,
            now: now, deviceTimeZone: deviceTimeZone
        )
        if let readThroughAt { readAt = readDates(since: readThroughAt) }
        // A post grows with its day, and what joined it since they had it on the screen they have
        // not seen. An older picture that a post holds now is no news, or a feed that is made
        // anew would begin with what they have read. Of a clock that runs ahead every picture
        // says that it is new, and one that was on the screen is not.
        let seen = shown(in: tellingHistory)
        func hasSomethingNew(_ post: PostSpec) -> Bool {
            let date = readAt[post.id].flatMap { $0 > .distantPast ? $0 : nil }
            guard let since = date.map({ $0 - looksBack }) ?? lastVisitAt else { return false }
            return post.orderedAssetIDs.contains {
                !seen.contains($0) && (assets[$0]?.creationDate ?? .distantPast) > since
            }
        }
        // A picture they asked for is not met before it is on the screen, whatever stands beside it.
        let wanted = (tellingHistory[wantedKey] ?? []).reduce(into: Set<String>()) {
            $0.formUnion($1.assetIDs)
        }.subtracting(seen)
        var recent: [PostSpec] = []
        var unread: [PostSpec] = []
        var read: [(offset: Int, date: Date, post: PostSpec)] = []
        for (offset, post) in queue.enumerated() where post.id != anniversary {
            if hasSomethingNew(post) {
                recent.append(post)
            } else if let date = readAt[post.id], wanted.isDisjoint(with: post.orderedAssetIDs) {
                read.append((offset, date, post))
            } else {
                unread.append(post)
            }
        }
        read.sort { ($0.date, $0.offset) < ($1.date, $1.offset) }

        var result = queue.filter { $0.id == anniversary }
        result.reserveCapacity(queue.count)
        // New posts in threes with one older unread post between the groups,
        // so a weekend away does not become thirty pages of the same weekend.
        var older = unread[...]
        for start in stride(from: 0, to: recent.count, by: newPostsInARow) {
            if start > 0, let breather = older.popFirst() {
                result.append(breather)
            }
            result += recent[start..<min(start + newPostsInARow, recent.count)]
        }
        result += older
        let offered = result.isEmpty ? read.count : result.count
        result += read.map(\.post)
        let opener = opener(of: result.prefix(offered), signals: signals, hardDays: hardDays)
            ?? result.firstIndex { !hardDays.isHard($0) }
        if let opener, opener > 0 {
            result.insert(result.remove(at: opener), at: 0)
        }
        return (result, read.map { ($0.date, $0.post) }, recent.isEmpty && unread.isEmpty)
    }

    /// Where the post stands that a visit opens on. Its page is what the app shows them that day.
    /// It is no hard day, and one lone picture without a face, of today's date or not, lets the
    /// next post that shows a face go first and comes right after it.
    private static func opener(
        of posts: ArraySlice<PostSpec>, signals: [String: VisionSignals], hardDays: HardDays
    ) -> Int? {
        func showsAFace(_ post: PostSpec) -> Bool {
            post.orderedAssetIDs.contains { signals[$0]?.faceRects.isEmpty == false }
        }
        guard let first = posts.firstIndex(where: { !hardDays.isHard($0) }) else { return nil }
        let only = posts[first].orderedAssetIDs
        guard only.count == 1, signals[only[0]] != nil, !showsAFace(posts[first]),
              !RuleSwitches.isDisabled("visit.opensOnAFace") else { return first }
        return posts[first...].dropFirst().prefix(opensWithin).firstIndex {
            showsAFace($0) && !hardDays.isHard($0)
        } ?? first
    }

    /// Every photograph that was on the screen, in whichever post.
    public static func shown(in tellingHistory: [String: [TellingRecord]]) -> Set<String> {
        tellingHistory.values.reduce(into: []) { shown, records in
            for record in records where record.wasSeen { shown.formUnion(record.assetIDs) }
        }
    }

    /// Where the history keeps what somebody asked for. No occasion has this name.
    private static let wantedKey = "wanted"

    /// The same history as if these photographs had never been on the screen, for somebody who
    /// asks to have them back. What else was shown with them stays read, and that these were
    /// asked for is written down, for the post they come back in.
    public static func wantedBack(
        _ ids: Set<String>, in tellingHistory: [String: [TellingRecord]]
    ) -> [String: [TellingRecord]] {
        guard let first = ids.min() else { return tellingHistory }
        var history = tellingHistory.compactMapValues { records in
            let left = records.compactMap { record -> TellingRecord? in
                guard record.wasSeen, !ids.isDisjoint(with: record.assetIDs) else { return record }
                var record = record
                record.assetIDs.subtract(ids)
                return record.assetIDs.isEmpty ? nil : record
            }
            return left.isEmpty ? nil : left
        }
        history[wantedKey, default: []].append(
            TellingRecord(seed: 0, openingAssetID: first, headline: "", assetIDs: ids)
        )
        return history
    }

    /// The post that is about today's date in an earlier year.
    ///
    /// One day told in one post, so its caption and the calendar agree, or else a
    /// trip of at most two weeks that has a photograph of the day. Of either an
    /// unread one comes first, then the one read longest ago. What they read in the last
    /// two weeks they remember, and a trip does not open a visit on each of its days.
    /// Nobody is reminded of a hard day by its date.
    static func anniversaryPost(
        in queue: [PostSpec],
        assets: [String: AssetRecord],
        hardDays: HardDays,
        readAt: [String: Date],
        now: Date,
        deviceTimeZone: TimeZone
    ) -> String? {
        let device = ReplayMath.calendar(timeZone: deviceTimeZone)
        let today = device.dateComponents([.year, .month, .day], from: now)
        var best: (key: (Int, Int, Date), id: String)?
        lazy var sittings = RuleSwitches.isDisabled("visit.savedDay")
            ? [] : SavingSession.all(in: assets.values)
        for post in queue {
            var days: Set<Date> = []
            var hasThisDay = false
            let evening = post.endOfItsEvening ?? .distantFuture
            var year: Int?
            for assetID in post.orderedAssetIDs {
                guard let record = assets[assetID] else {
                    hasThisDay = false
                    break
                }
                // Its day is the one its page says, wherever the phone is today.
                let zone = post.captionInputs == nil
                    ? ReplayMath.timeZone(for: record, fallback: deviceTimeZone)
                    : post.spokenTimeZone(of: record)
                let day = ReplayMath.calendar(timeZone: zone)
                    .dateComponents(
                        [.year, .month, .day], from: min(post.spokenDate(of: record), evening)
                    )
                guard let captured = day.year, captured < (today.year ?? 0),
                      year == nil || year == captured
                else {
                    hasThisDay = false
                    break
                }
                year = captured
                days.insert(device.date(from: day) ?? record.creationDate)
                hasThisDay = hasThisDay || day.month == today.month && day.day == today.day
            }
            guard hasThisDay, let first = days.min(), let last = days.max(),
                  last.timeIntervalSince(first) < longestTrip, !hardDays.isHard(post)
            else { continue }
            // A year since the scanning is no anniversary of what the old prints show.
            let pictures = post.orderedAssetIDs.compactMap { assets[$0] }
            guard !SavingSession.made(pictures, in: sittings) else { continue }
            let date = readAt[post.id]
            if let date, date >= device.startOfDay(for: now) - longestTrip { continue }
            let key = (min(days.count, 2), date == nil ? 0 : 1, date ?? .distantPast)
            if best.map({ key < $0.key }) ?? true { best = (key, post.id) }
        }
        return best?.id
    }

    // MARK: During a visit

    /// What a finished catch-up may do to a feed that is being read.
    ///
    /// Every post already there keeps its place among the others. New posts
    /// go in after the next page the reader has not reached, three at most
    /// before a page that was already there, so nothing moves under the thumb
    /// and nothing is hidden at the far end.
    ///
    /// - Parameters:
    ///   - current: the feed as it is now.
    ///   - startingIDs: the ids it held when the catch-up began. Whatever has
    ///     left it since was put away by the reader and stays away; whatever
    ///     has come back since was brought back by the reader and stays.
    ///   - result: the feed the catch-up produced.
    ///   - visibleID: the page on screen. It never leaves under the reader.
    ///   - newAssetIDs: the photographs this catch-up read. A post comes in
    ///     because it holds one.
    ///   - shown: the photographs that were on the screen. One of them is no news, also when
    ///     its post has left the feed and it was read once more.
    ///   - returned: those of them that somebody had taken out of the library and put back. The
    ///     post of one comes back behind the rest and takes nobody's place.
    ///   - others: how many posts may come in that hold none, to stand in for
    ///     ones that left. The rest were not worth a place when the feed was
    ///     made, and one new photograph does not make them so.
    ///   - isUnread: asked of the pages of both feeds.
    public static func slippingIn(
        _ result: [PostSpec],
        into current: [PostSpec],
        startingIDs: Set<String>,
        visibleID: String?,
        newAssetIDs: Set<String>,
        shown: Set<String> = [],
        returned: Set<String> = [],
        others: Int,
        isUnread: (PostSpec) -> Bool
    ) -> [PostSpec] {
        var resultByID: [String: PostSpec] = [:]
        for post in result where resultByID[post.id] == nil {
            resultByID[post.id] = post
        }
        var keptIDs: Set<String> = []
        var heldAssets: Set<String> = []
        var kept: [PostSpec] = []
        for post in current where !keptIDs.contains(post.id) {
            let isHeld = post.id == visibleID || !startingIDs.contains(post.id)
            if isHeld {
                kept.append(post)
                heldAssets.formUnion(post.orderedAssetIDs)
            } else if let carried = resultByID[post.id] {
                // Pictures it was made without, and nothing new, are no reason to change it. When
                // a post has left, what was good in that one may stand in this one now.
                let own = Set(post.orderedAssetIDs), its = Set(carried.orderedAssetIDs)
                let gainedOnlyOldOnes = own.isStrictSubset(of: its)
                    && its.subtracting(own).isDisjoint(with: newAssetIDs)
                kept.append(gainedOnlyOldOnes && others <= 0 ? post : carried)
            } else {
                continue
            }
            keptIDs.insert(post.id)
        }

        var arrivingIDs = keptIDs.union(startingIDs)
        let arriving = result.filter { post in
            arrivingIDs.insert(post.id).inserted
                && heldAssets.isDisjoint(with: post.orderedAssetIDs)
        }
        let news = newAssetIDs.subtracting(shown)
        let putBack = returned.intersection(newAssetIDs).intersection(shown)
        // It may have left because one of its pictures did. What another post shows is no reason.
        let there = Set(kept.lazy.flatMap(\.orderedAssetIDs))
        func isBack(_ post: PostSpec) -> Bool {
            let ids = post.orderedAssetIDs
            return !putBack.isDisjoint(with: ids) && news.isDisjoint(with: ids)
                && there.isDisjoint(with: ids)
        }
        let standIns = arriving.filter {
            news.isDisjoint(with: $0.orderedAssetIDs) && !isBack($0)
        }.prefix(max(0, others))
        let ordered = arriving.filter {
            !news.isDisjoint(with: $0.orderedAssetIDs)
        } + standIns.filter(isUnread)
        // What is left of a post somebody read is not news.
        let readBefore = standIns.filter { !isUnread($0) } + arriving.filter(isBack)
        guard !ordered.isEmpty else { return kept + readBefore }

        let visible = visibleID.flatMap { id in
            kept.firstIndex { $0.id == id }
        } ?? -1
        let nextUnread = kept.indices.first { $0 > visible && isUnread(kept[$0]) }
        // With nothing left unread the page after this one is the buffer, and
        // on the last page there is no page after this one.
        let anchor = nextUnread ?? min(visible + 1, kept.count - 1)

        var feed = Array(kept.prefix(anchor + 1))
        var rest = kept.dropFirst(anchor + 1)
        for start in stride(from: 0, to: ordered.count, by: newPostsInARow) {
            if start > 0, let page = rest.popFirst() { feed.append(page) }
            feed += ordered[start..<min(start + newPostsInARow, ordered.count)]
        }
        feed += rest
        return feed + readBefore
    }
}
