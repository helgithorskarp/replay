import Foundation

/// Which posts are about a hard day: at a grave, or in a ward.
///
/// They belong in the feed like any other day. But nobody is to meet one unasked: the
/// app never opens on it, a new feed does not begin with it, the wait does not show it
/// and its song is a quiet one. Nothing in the app says why.
///
/// Read from the words Vision wrote down, and it is sparing with them. Of 24,000 pictures
/// in eighteen libraries it calls eleven a grave: nine from 0.4 up, one under snow at
/// 0.23, one wrongly at 0.11. The wards have 0.36 and more, and guesses less than 0.3.
public struct HardDays: Sendable {
    static let surenessOfAGrave = 0.2
    static let surenessOfCare = 0.3
    /// A burial is mostly photographed by its people. A post that holds a grave is of a
    /// hard day, whoever else is on it, when one in so many pictures of the hour around
    /// it is a grave. An old stone behind a church is one of many more.
    static let picturesToAGrave = 6
    /// Flowers and a chapel say nothing of a grave, and a picture taken beside them does.
    /// Not where somebody is seen, and not where a grave is one picture of many: an old
    /// stone behind a church does not make a hard day of a wedding.
    static let hourAtAGrave: TimeInterval = 3_600
    /// Seconds after it, it is the same grave once more.
    static let anotherTake: TimeInterval = 10
    /// In a short feed it is the first half.
    static let postsBefore = 20

    /// Not a wheelchair and not a crutch, which are an ordinary happy day to many. Nor
    /// a wreath, which hangs on doors before Christmas.
    private static let care: Set<String> = ["ambulance", "hospital", "stretcher", "syringe"]

    struct Picture {
        var isAtAGrave: Bool
        var isOfCare: Bool
        var showsSomebody: Bool
        var showsABaby: Bool

        init(words: some Sequence<String>) {
            let words = Set(words)
            isAtAGrave = words.contains("grave")
            isOfCare = !words.isDisjoint(with: HardDays.care)
            showsABaby = words.contains("baby")
            showsSomebody = showsABaby || words.contains("people")
        }

        init(_ signal: VisionSignals?) {
            self.init(words: (signal?.sceneLabels ?? []).lazy.filter {
                $0.confidence >= ($0.label == "grave" ? surenessOfAGrave : surenessOfCare)
            }.map(\.label))
            if signal?.faceRects.isEmpty == false || signal?.framing?.people.isEmpty == false {
                showsSomebody = true
            }
        }

        /// On its own: a grave, or a ward with nobody in it.
        var isHard: Bool { isAtAGrave || isOfCare && !showsSomebody }
    }

    /// Whether a fourth of these pictures are of a hard day.
    ///
    /// A ward with a baby in it is the best day there is. And colleagues photograph each
    /// other: it takes a ward with nobody in it, or no more pictures with people than without.
    static func isHard(_ pictures: [Picture]) -> Bool {
        func isAFourth(_ count: Int) -> Bool { count > 0 && count * 4 >= pictures.count }
        if isAFourth(pictures.count(where: \.isAtAGrave)) { return true }
        guard !pictures.contains(where: \.showsABaby),
              isAFourth(pictures.count(where: \.isOfCare)) else { return false }
        return pictures.contains { $0.isOfCare && !$0.showsSomebody }
            || pictures.count(where: \.showsSomebody) * 2 <= pictures.count
    }

    private let assets: [String: AssetRecord]
    private let signals: [String: VisionSignals]
    /// When somebody stood at a grave, in order.
    private let atAGrave: [Date]
    /// When any picture was taken, in order. Not asked for in a library without a grave.
    private let taken: [Date]

    public init(assets: [String: AssetRecord], signals: [String: VisionSignals]) {
        self.assets = assets
        self.signals = signals
        atAGrave = signals.compactMap { id, signal in
            signal.sceneLabels.contains {
                $0.label == "grave" && $0.confidence >= Self.surenessOfAGrave
            } ? assets[id]?.creationDate : nil
        }.sorted()
        taken = atAGrave.isEmpty
            ? [] : signals.keys.compactMap { assets[$0]?.creationDate }.sorted()
    }

    func isHard(_ post: PostSpec) -> Bool { isHard(post.orderedAssetIDs) }

    /// The one question that the song, the visit, a new feed and the wait ask of a post.
    func isHard(_ pictures: [String]) -> Bool {
        pictures.contains { isAtAGrave($0, oneIn: Self.picturesToAGrave) && isOfAGrave($0) }
            || Self.isHard(pictures.map(picture))
    }

    func picture(_ id: String) -> Picture {
        var picture = Picture(signals[id])
        if !picture.showsSomebody, isAtAGrave(id, oneIn: 4) || isAnotherTake(id) {
            picture.isAtAGrave = true
        }
        return picture
    }

    /// A grave by its own words, or another take of one.
    private func isOfAGrave(_ id: String) -> Bool {
        let picture = Picture(signals[id])
        return picture.isAtAGrave || !picture.showsSomebody && isAnotherTake(id)
    }

    private func isAnotherTake(_ id: String) -> Bool {
        count(atAGrave, around: id, within: Self.anotherTake) > 0
    }

    /// Whether one in so many pictures of the hour around this one is a grave.
    private func isAtAGrave(_ id: String, oneIn share: Int) -> Bool {
        let graves = count(atAGrave, around: id, within: Self.hourAtAGrave)
        return graves > 0
            && graves * share >= count(taken, around: id, within: Self.hourAtAGrave)
    }

    private func count(_ dates: [Date], around id: String, within reach: TimeInterval) -> Int {
        guard !dates.isEmpty, let date = assets[id]?.creationDate else { return 0 }
        return dates.partitioningIndex { $0 > date.addingTimeInterval(reach) }
            - dates.partitioningIndex { $0 >= date.addingTimeInterval(-reach) }
    }

    /// What the pictures of these posts are worth, and those of a hard day nothing at
    /// all, so that the wait shows none (`WaitStories.gladness`).
    func worth(_ worth: [String: Double], in posts: [PostSpec]) -> [String: Double] {
        var worth = worth
        for post in posts {
            let isHard = isHard(post)
            for id in post.orderedAssetIDs where isHard || picture(id).isHard {
                worth[id] = -.infinity
            }
        }
        return worth
    }

    /// The same for a new feed that was put in another order after it was ranked.
    public func later(_ feed: [PostSpec]) -> [PostSpec] {
        Self.later(feed, behind: 0, isHard: isHard)
    }

    /// A new feed with its hard days behind the first twenty posts, or behind the first
    /// half of a short one. Everything keeps its order but for the places they left.
    ///
    /// - Parameter shown: how many posts stand before these already.
    static func later<Post>(
        _ order: [Post], behind shown: Int, isHard: (Post) -> Bool
    ) -> [Post] {
        guard !RuleSwitches.isDisabled("rank.hardDaysLater") else { return order }
        let before = min(postsBefore, (shown + order.count + 1) / 2) - shown
        var opening: [Post] = []
        var hard: [Post] = []
        var rest = order[...]
        while opening.count < before, let post = rest.popFirst() {
            if isHard(post) { hard.append(post) } else { opening.append(post) }
        }
        return opening + hard + rest
    }
}
