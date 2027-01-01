import Foundation

/// What a photograph is known by on another iPhone, where Photos gives it another
/// identifier. Kept only of photographs that the reader loved or hid.
public struct PhotographMark: Codable, Hashable, Sendable {
    var takenAt: Date
    var width, height: Int
    var kind: MediaType
    var length: Double
    /// Chosen on another iPhone and looked for on this one. One that was here and went
    /// is deleted or out of reach, and no other takes its place.
    var isSought: Bool?

    public init?(_ photograph: AssetRecord) {
        takenAt = photograph.creationDate
        guard takenAt != .distantPast else { return nil } // Without a date.
        (width, height) = (photograph.pixelWidth, photograph.pixelHeight)
        (kind, length) = (photograph.mediaType, photograph.duration)
    }

    /// The time has to agree to a thousandth of a second, as it does on two iPhones, or
    /// the next of a burst would be taken for one that has not arrived.
    func fits(_ other: AssetRecord) -> Bool {
        abs(length - other.duration) < 0.05
            && (width, height, kind) == (other.pixelWidth, other.pixelHeight, other.mediaType)
    }
}

extension FeedState {
    /// The photographs that a heart or a hide names.
    public var chosenPhotographs: Set<String> {
        hiddenAssetIDs.union(readerChoices.loved.lazy.flatMap(\.post.orderedAssetIDs))
            .union(readerChoices.hidden.lazy.flatMap(\.all))
    }

    /// Marks what the reader chose here, and gives what they chose on another iPhone
    /// the names its photographs have on this one. Asked whenever the library has been
    /// read, because on a new iPhone they arrive over hours. A library that has nothing
    /// in common with the one `known` before is on another iPhone.
    public mutating func recognise(
        in photographs: [AssetRecord], by library: [String: AssetRecord],
        before known: [String: AssetRecord]
    ) {
        var taken = chosenPhotographs
        guard !taken.isEmpty else { return readerChoices.marks = [:] }
        var marks = readerChoices.marks.filter { taken.contains($0.key) }
        if !photographs.contains(where: { known[$0.stableID] != nil }) {
            for id in marks.keys { marks[id]?.isSought = true }
        }
        let sought = marks.filter { $0.value.isSought == true && library[$0.key] == nil }
        if !sought.isEmpty {
            let found = Self.search(photographs, for: sought) { sought[$0]?.fits($1) == true }
            var one: [String: [String]] = [:]
            for (id, all) in found.sorted(by: { $0.key < $1.key }) {
                // For a heart any will do, and best one that is not chosen yet.
                one[id] = [all.first { !taken.contains($0) } ?? all[0]]
                taken.formUnion(one[id] ?? [])
            }
            rename(one, hidden: found)
        }
        readerChoices.marks = [:]
        for id in chosenPhotographs {
            readerChoices.marks[id] = library[id].flatMap(PhotographMark.init) ?? marks[id]
        }
    }

    /// The same picture is in many a library twice, and Photos offers to merge the two: one file
    /// goes, and the other stays. These are the files of it that are still there, for each that
    /// went.
    ///
    /// Both were here before, so it is known what they look like. A camera that counts whole
    /// seconds gives a whole burst one date, and no picture of it takes the place of the next.
    ///
    /// - Parameters:
    ///   - gone: what has just left the library, as it was `known` with its `signals`.
    ///   - photographs: what there is now.
    public static func heirs(
        of gone: Set<String>, among photographs: [AssetRecord],
        known: [String: AssetRecord], signals: [String: VisionSignals]
    ) -> [String: [String]] {
        let marks = gone.reduce(into: [String: PhotographMark]()) {
            $0[$1] = known[$1].flatMap(PhotographMark.init)
        }
        guard !marks.isEmpty else { return [:] }
        return search(photographs, for: marks) { id, other in
            guard !gone.contains(other.stableID),
                  let length = marks[id]?.length, abs(length - other.duration) < 0.05,
                  let look = signals[id]?.look, let its = signals[other.stableID]?.look
            else { return false }
            return look.isWithin(sameFile * sameFile, of: its)
        }
    }

    /// Two files of one picture have one print, to the last number. Of two pictures of one
    /// moment the nearest lie more than four times as far apart.
    private static let sameFile = 0.02

    /// The file that is still there takes the place of the one that went: no post is without it,
    /// it has its heart, and in what was put away it is put away.
    ///
    /// - Parameters:
    ///   - heirs: see `heirs(of:among:known:signals:)`.
    ///   - others: what was kept out of every post with one that was put away.
    public mutating func handOn(
        _ heirs: [String: [String]], putAway others: [String: [String]] = [:]
    ) {
        let standing = Set(queue.lazy.flatMap(\.orderedAssetIDs))
        let named = standing.union(readerChoices.loved.lazy.flatMap(\.post.orderedAssetIDs))
        let hidden = hiddenAssetIDs.union(readerChoices.hidden.lazy.flatMap(\.assetIDs))
        var taken = standing.union(hidden)
        var inFeed: [String: [String]] = [:], names: [String: [String]] = [:]
        for (id, files) in heirs.sorted(by: { $0.key < $1.key }) where named.contains(id) {
            // No picture stands in two posts of the feed. For a heart any of them will do.
            if standing.contains(id), let file = files.first(where: { !taken.contains($0) }) {
                taken.insert(file)
                inFeed[id] = [file]
            }
            names[id] = inFeed[id] ?? files.first { !hidden.contains($0) }.map { [$0] }
        }
        let seated = standing.union(inFeed.values.joined()), never = hiddenAssetIDs
        let away = heirs.reduce(into: [String: [String]]()) { away, one in
            guard hidden.contains(one.key) else { return }
            away[one.key] = one.value.first { !seated.contains($0) && !hidden.contains($0) }.map { [$0] }
        }
        rename(names, hidden: away, inFeed: inFeed)
        // One that lies in the trash can come back.
        hiddenAssetIDs.formUnion(never)
        for id in Set(heirs.keys).union(others.keys).sorted() {
            let same = heirs[id] ?? []
            let files = (same + (others[id] ?? []).filter { !same.contains($0) })
                .filter { !seated.contains($0) }
            guard !files.isEmpty else { continue }
            if never.contains(id) { hiddenAssetIDs.formUnion(files) }
            for at in readerChoices.hidden.indices {
                let choice = readerChoices.hidden[at]
                guard choice.all.contains(id) else { continue }
                // What somebody never wants to see for its own sake has its own line in Settings.
                let more = files.filter { !choice.all.contains($0) && (choice.isStory || !never.contains($0)) }
                if !more.isEmpty { readerChoices.hidden[at].keptOut = (choice.keptOut ?? []) + more }
            }
        }
    }

    /// For each mark every photograph of its moment that `isIt`.
    private static func search(
        _ photographs: [AssetRecord], for marks: [String: PhotographMark],
        _ isIt: (_ id: String, AssetRecord) -> Bool
    ) -> [String: [String]] {
        func moment(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1_000).rounded() }
        var byTime: [Double: [String]] = [:]
        for (id, mark) in marks {
            for more in [-1.0, 0, 1] { byTime[moment(mark.takenAt) + more, default: []].append(id) }
        }
        var found: [String: [String]] = [:]
        for one in photographs {
            for id in byTime[moment(one.creationDate)] ?? [] where isIt(id, one) {
                found[id, default: []].append(one.stableID)
            }
        }
        return found.mapValues { $0.sorted() }
    }

    /// Everything here that names a photograph, together. What was hidden is hidden
    /// under every name found for it, and keeps the old one: a copy can arrive later.
    private mutating func rename(
        _ names: [String: [String]], hidden found: [String: [String]],
        inFeed: [String: [String]]? = nil
    ) {
        let all = Dictionary(uniqueKeysWithValues: found.map { ($0, [$0] + $1) })
        // Not where nothing but the name was hidden: "Show again" knows only what is in
        // this library, and an old name left behind would hide it once more.
        let kept = Set(readerChoices.hidden.lazy.filter { !$0.isStory }.flatMap(\.assetIDs))
        hiddenAssetIDs = Set(hiddenAssetIDs.flatMap { (kept.contains($0) ? all : found)[$0] ?? [$0] })
        for at in readerChoices.hidden.indices {
            readerChoices.hidden[at].post.rename(all)
            readerChoices.hidden[at].keptOut = readerChoices.hidden[at].keptOut
                .map { $0.flatMap { all[$0] ?? [$0] } }
        }
        for at in readerChoices.loved.indices { readerChoices.loved[at].post.rename(names) }
        for at in queue.indices { queue[at].rename(inFeed ?? names) }
        func name(_ id: String) -> String { names[id]?[0] ?? id }
        lastShownPositions = Dictionary(lastShownPositions.map { (name($0), $1) }, uniquingKeysWith: max)
        vouchedAssetIDs = vouchedAssetIDs.map { Set($0.map(name)) }
        var history: [String: [TellingRecord]] = [:]
        for (key, var records) in tellingHistory.sorted(by: { $0.key < $1.key }) {
            for at in records.indices {
                records[at].openingAssetID = name(records[at].openingAssetID)
                records[at].assetIDs = Set(records[at].assetIDs.map(name))
            }
            let lone = key.hasPrefix("hero:") ? "hero:" + name(String(key.dropFirst(5))) : key
            history[lone, default: []] += records
        }
        tellingHistory = history
    }
}

extension PostSpec {
    /// This post with another file in the place of its first picture.
    public func opening(on id: String) -> PostSpec {
        var post = self
        if let first = orderedAssetIDs.first { post.rename([first: [id]]) }
        return post
    }

    fileprivate mutating func rename(_ names: [String: [String]]) {
        // No photograph twice in one post.
        var there = Set(orderedAssetIDs.filter { names[$0] == nil })
        for old in orderedAssetIDs {
            let new = (names[old] ?? []).filter { there.insert($0).inserted }
            guard !new.isEmpty, let at = orderedAssetIDs.firstIndex(of: old) else { continue }
            orderedAssetIDs.replaceSubrange(at...at, with: new)
            let (rect, trim) = (cropRects.removeValue(forKey: old), videoTrims.removeValue(forKey: old))
            for id in new {
                cropRects[id] = rect
                videoTrims[id] = trim
                videoTrims[id]?.assetID = id
            }
            for kind in ["hero:", FeedRanker.gathered]
            where provenance.clusterID.hasPrefix(kind + old) {
                provenance.clusterID = kind + new[0]
                    + provenance.clusterID.dropFirst(kind.count + old.count)
            }
        }
        // The posts it was made of are named after the same photographs.
        for at in (madeOf ?? []).indices { madeOf?[at].rename(names) }
    }
}
