import Foundation

/// What the reader kept and what they put away.
///
/// These are the only things in the app nobody can recompute, so each one
/// carries the whole post rather than its id. A post's id is derived from how
/// it was made: the day the rules change, the queue is remade, every id in it
/// is new, and a list of ids points at nothing.
///
/// Kept together in one value because they are saved, moved and wiped
/// together. Decoding never throws: an entry that cannot be read costs that
/// entry and no other.
public struct ReaderChoices: Codable, Hashable, Sendable {
    /// Newest first.
    public var loved: [LovedPost]
    /// Newest first. Stories and photographs both; see `HiddenChoice.isStory`.
    public var hidden: [HiddenChoice]
    /// What the photographs of both are known by on another iPhone, by identifier.
    public var marks: [String: PhotographMark] = [:]

    public init(loved: [LovedPost] = [], hidden: [HiddenChoice] = []) {
        self.loved = loved
        self.hidden = hidden
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        loved = container.readable(.loved)
        hidden = container.readable(.hidden)
        marks = container.readable(.marks)
    }

    // MARK: Loved

    /// By id, or by the same photographs: a remade feed gives the same story a
    /// new id, and the heart belongs to the story.
    public func isLoved(_ post: PostSpec) -> Bool {
        loved.contains { $0.post.tellsTheSameStory(as: post) }
    }

    /// Whether the heart is on this post when it is on the screen: its own, or one that was
    /// given to a post whose photographs are all in this one. A remade feed may tell the same
    /// day with more of it around them.
    public func hasAHeart(_ post: PostSpec) -> Bool {
        hasAHeart(post, without: { _ in false })
    }

    /// - Parameter isDeleted: what somebody has deleted in Photos can be in no post, and the heart
    ///   is on the one that shows all the others.
    public func hasAHeart(_ post: PostSpec, without isDeleted: (String) -> Bool) -> Bool {
        loved.contains { post.tellsAll(of: $0.post, without: isDeleted) }
    }

    /// One of an earlier iPhone, of which nobody knows yet whether it comes to this one.
    public func isStillToArrive(_ id: String) -> Bool { marks[id]?.isSought == true }

    public mutating func love(_ post: PostSpec, at date: Date) {
        guard !isLoved(post) else { return }
        loved.insert(LovedPost(post: post, lovedAt: date), at: 0)
    }

    /// Hearts that somebody took away and gives again: each is where it was.
    public mutating func giveBack(_ hearts: [LovedPost]) {
        for heart in hearts where !isLoved(heart.post) {
            loved.insert(heart, at: loved.firstIndex { $0.lovedAt < heart.lovedAt } ?? loved.endIndex)
        }
    }

    /// Takes back every heart that shows on this post: its own, and those of the posts that lie
    /// whole in it. One tap puts it out. Returns the ids they were kept under, which may not be
    /// `post.id`.
    @discardableResult
    public mutating func unlove(
        _ post: PostSpec, without isDeleted: (String) -> Bool = { _ in false }
    ) -> Set<String> {
        let gone = loved.filter { post.tellsAll(of: $0.post, without: isDeleted) }
        loved.removeAll(where: gone.contains)
        return Set(gone.map(\.id))
    }

    /// The loved posts as they can be shown now. A photograph that has left the
    /// library, or that the reader asked never to see, drops out of its post;
    /// a post with nothing left drops out of the list. The stored post is not
    /// touched, so access that comes back brings the photographs back.
    public func readableLoved(showing isShowable: (String) -> Bool) -> [PostSpec] {
        loved.compactMap { $0.post.keepingOnly(isShowable) }
    }

    // MARK: Hidden

    public mutating func hide(_ choice: HiddenChoice) {
        hidden.removeAll { $0.id == choice.id && $0.isStory == choice.isStory }
        hidden.insert(choice, at: 0)
    }

    /// Stories hidden by a version that wrote down only their ids.
    ///
    /// An id names one making of a story, so once the feed has been made again
    /// it hides nothing and the story is back. Its photographs are still known:
    /// an id ends in the seed the post was made with, and every telling is kept
    /// under that seed. An id nothing is known about stays an id.
    public mutating func adoptHiddenStories(
        ids: Set<String>,
        tellingHistory: [String: [TellingRecord]],
        assets: [String: AssetRecord],
        trackID: String,
        at date: Date
    ) {
        let kept = Set(hidden.lazy.filter(\.isStory).map(\.id))
        let missing = ids.subtracting(kept)
        guard !missing.isEmpty else { return }
        var tellings: [UInt64: (key: String, record: TellingRecord)] = [:]
        for key in tellingHistory.keys.sorted() {
            // The last one written is the one that was on screen.
            for record in tellingHistory[key] ?? [] {
                tellings[record.seed] = (key, record)
            }
        }
        for id in missing.sorted() {
            guard let seed = Self.seed(inPostID: id),
                  let telling = tellings[seed]
            else { continue }
            let photographs = telling.record.assetIDs.sorted {
                (assets[$0]?.creationDate ?? .distantFuture, $0)
                    < (assets[$1]?.creationDate ?? .distantFuture, $1)
            }
            let day = photographs.first.flatMap { assets[$0]?.creationDate }
            hidden.append(HiddenChoice(
                post: PostSpec(
                    id: id, archetype: .photoDump,
                    orderedAssetIDs: photographs, cropRects: [:],
                    headline: day.map { SpokenDate.day($0) } ?? "", subhead: "",
                    trackID: trackID, seed: seed,
                    provenance: PostProvenance(
                        lens: .outing, clusterID: telling.key, candidateID: id
                    ),
                    cohesionScore: 1
                ),
                hiddenAt: date, isStory: true
            ))
        }
    }

    /// `post:<story>:<shape>:<seed>`, with `#part2` behind it for a story told
    /// in parts.
    private static func seed(inPostID id: String) -> UInt64? {
        id.prefix { $0 != "#" }.split(separator: ":").last.flatMap { UInt64($0) }
    }

    /// Whether these photographs mostly tell what the reader has hidden.
    ///
    /// Measured against the NEW post, because that is what the reader would be
    /// looking at: one photograph out of a hidden day is that day again, while
    /// a whole day that happens to contain one hidden portrait is not.
    ///
    /// All hidden stories count together. A night told in three posts is hidden with
    /// three touches, and a fourth post made of all of them is that night again.
    public func mostlyRepeatsAHiddenStory(_ assetIDs: [String]) -> Bool {
        let known = hidden.reduce(into: Set<String>()) { known, choice in
            guard choice.isStory else { return }
            known.formUnion(choice.all)
            known.formUnion(choice.otherTakes)
        }
        return !known.isEmpty && !assetIDs.isEmpty
            && assetIDs.count(where: known.contains) * 2 >= assetIDs.count
    }

    /// What is left of a post, or nil when it lost photographs and the others mostly tell
    /// a story the reader has hidden. Beside more of its own it was allowed to show some
    /// of that. One that lost nothing stays, whatever it shows.
    public func stillTold(_ left: PostSpec?, of whole: PostSpec) -> PostSpec? {
        guard let left, left.orderedAssetIDs.count < whole.orderedAssetIDs.count
        else { return left }
        return mostlyRepeatsAHiddenStory(left.orderedAssetIDs) ? nil : left
    }
}

/// A post with a heart on it, whole.
public struct LovedPost: Codable, Hashable, Identifiable, Sendable {
    public var post: PostSpec
    public var lovedAt: Date
    public var id: String { post.id }

    public init(post: PostSpec, lovedAt: Date) {
        self.post = post
        self.lovedAt = lovedAt
    }
}

/// Something the reader put away: one story, or the photographs of one.
public struct HiddenChoice: Codable, Hashable, Identifiable, Sendable {
    public var post: PostSpec
    public var hiddenAt: Date
    /// `true` for "Hide this post", `false` for "Never show these photos".
    public var isStory: Bool
    public var id: String { post.id }
    public var assetIDs: [String] { post.orderedAssetIDs }
    /// What no post shows because of a picture of it that has left the library since: its other
    /// takes. Another file of it is among its pictures. See `FeedState.handOn(_:putAway:)`.
    public var keptOut: [String]?
    /// Its pictures, and what stays out with them.
    public var all: Set<String> { Set(assetIDs).union(keptOut ?? []) }
    /// The other takes of its photographs in this library. A feed made of them is that story
    /// again. Worked out for each run and written down nowhere.
    var otherTakes: Set<String> = []

    private enum CodingKeys: String, CodingKey { case post, hiddenAt, isStory, keptOut }

    public init(post: PostSpec, hiddenAt: Date, isStory: Bool) {
        self.post = post
        self.hiddenAt = hiddenAt
        self.isStory = isStory
    }
}

extension ReaderChoices {
    /// The songs that belong to posts with a heart, by the post that wears it now
    /// (`PostSpec.tellsAll`, as for a song that was chosen). Each goes to one post: to the one
    /// that tells the same story where there is one. A feed made anew deals all others again.
    func songs(
        of posts: [PostSpec], without isDeleted: (String) -> Bool = { _ in false }
    ) -> [String: String] {
        var songs: [String: String] = [:], left: [PostSpec] = []
        for heart in loved.map(\.post) {
            let its = posts.filter { $0.tellsTheSameStory(as: heart) }
            for post in its where songs[post.id] == nil { songs[post.id] = heart.trackID }
            if its.isEmpty { left.append(heart) }
        }
        let places = left.isEmpty ? [:] : Dictionary(
            posts.indices.flatMap { at in posts[at].orderedAssetIDs.map { ($0, [at]) } },
            uniquingKeysWith: +
        )
        for heart in left {
            // Whoever tells all of it has the first of them that is still there.
            guard let id = heart.orderedAssetIDs.first(where: { !isDeleted($0) }),
                  let post = places[id]?.lazy.map({ posts[$0] }).first(where: {
                      songs[$0.id] == nil && $0.tellsAll(of: heart, without: isDeleted)
                  })
            else { continue }
            songs[post.id] = heart.trackID
        }
        return songs
    }
}

extension PostSpec {
    /// The same post, or another making of it from exactly the same
    /// photographs.
    public func tellsTheSameStory(as other: PostSpec) -> Bool {
        if id == other.id { return true }
        guard orderedAssetIDs.count == other.orderedAssetIDs.count,
              !orderedAssetIDs.isEmpty
        else { return false }
        return Set(orderedAssetIDs) == Set(other.orderedAssetIDs)
    }

    /// The same story, or one that shows every photograph of it that was not deleted, and at
    /// least one.
    public func tellsAll(
        of other: PostSpec, without isDeleted: (String) -> Bool = { _ in false }
    ) -> Bool {
        if tellsTheSameStory(as: other) { return true }
        let shown = other.orderedAssetIDs.filter(orderedAssetIDs.contains)
        return !shown.isEmpty && other.orderedAssetIDs.allSatisfy { shown.contains($0) || isDeleted($0) }
    }

    /// This new post, unless it has the id of one they loved and none of its photographs. A feed
    /// that is made anew can name another part of that day so. It would wear the heart, and with
    /// one of its own there would be two of one id in Loved.
    func named(besides loved: [LovedPost], in standing: Set<String>) -> PostSpec {
        var post = self
        while loved.contains(where: {
            $0.id == post.id && Set($0.post.orderedAssetIDs).isDisjoint(with: orderedAssetIDs)
        }) || post.id != id && standing.contains(post.id) {
            post.id += "#anew"
        }
        return post
    }

    /// The post without the photographs that fail the test, or nil when none
    /// are left.
    public func keepingOnly(_ isShowable: (String) -> Bool) -> PostSpec? {
        let kept = orderedAssetIDs.filter(isShowable)
        guard !kept.isEmpty else { return nil }
        guard kept.count != orderedAssetIDs.count else { return self }
        var post = self
        post.orderedAssetIDs = kept
        let ids = Set(kept)
        post.cropRects = cropRects.filter { ids.contains($0.key) }
        post.videoTrims = videoTrims.filter { ids.contains($0.key) }
        return post
    }
}

extension PlaceNamer {
    /// The last word on where a post and each of its pages were: at the end of every arrangement,
    /// and for a post of which somebody has put a picture in its place in Photos.
    public func finishing(_ post: PostSpec, of members: [AssetRecord]) -> PostSpec {
        knowingItsTowns(withItsJourney(withoutHome(post, of: members), of: members), of: members)
    }
}

extension FeedState {
    /// Where a post stood, so it can be put back exactly there.
    public struct Slot: Hashable, Sendable {
        public var post: PostSpec
        let index: Int
        /// The post in front of it. An index alone is wrong as soon as anything
        /// else has been added or removed.
        let predecessorID: String?
        let revealIndex: Int?
    }

    public func slot(of postID: String) -> Slot? {
        guard let index = queue.firstIndex(where: { $0.id == postID }) else {
            return nil
        }
        return Slot(
            post: queue[index],
            index: index,
            predecessorID: index > 0 ? queue[index - 1].id : nil,
            revealIndex: streamingReveal?.revealedPostIDs.firstIndex(of: postID)
        )
    }

    /// Puts a post into the queue right after another one, or at the front when
    /// that one is not there. What the reader has reached grows with it, or the
    /// next assembly would see a post out of its place and move it.
    public mutating func insert(_ post: PostSpec, after predecessorID: String?) {
        let reached = predecessorID.flatMap { id in
            streamingReveal?.revealedPostIDs.firstIndex(of: id)
        }
        restore(Slot(
            post: post, index: 0, predecessorID: predecessorID,
            revealIndex: reached.map { $0 + 1 }
        ))
    }

    /// Puts a removed post back where it stood. Does nothing if it is already
    /// in the queue.
    public mutating func restore(_ slot: Slot) {
        guard !queue.contains(where: { $0.id == slot.post.id }) else { return }
        let afterPredecessor = slot.predecessorID.flatMap { id in
            queue.firstIndex { $0.id == id }
        }.map { $0 + 1 }
        queue.insert(
            slot.post, at: afterPredecessor ?? min(slot.index, queue.count)
        )
        guard let revealIndex = slot.revealIndex, var reveal = streamingReveal
        else { return }
        reveal.revealedPostIDs.insert(
            slot.post.id, at: min(revealIndex, reveal.revealedPostIDs.count)
        )
        streamingReveal = reveal
    }
}
