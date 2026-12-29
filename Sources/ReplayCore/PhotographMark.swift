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
            .union(readerChoices.hidden.lazy.flatMap(\.assetIDs))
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
            let found = Self.search(photographs, for: sought)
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

    /// For each mark every photograph it can be.
    private static func search(
        _ photographs: [AssetRecord], for marks: [String: PhotographMark]
    ) -> [String: [String]] {
        func moment(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1_000).rounded() }
        var byTime: [Double: [String]] = [:]
        for (id, mark) in marks {
            for more in [-1.0, 0, 1] { byTime[moment(mark.takenAt) + more, default: []].append(id) }
        }
        var found: [String: [String]] = [:]
        for one in photographs {
            for id in byTime[moment(one.creationDate)] ?? [] where marks[id]?.fits(one) == true {
                found[id, default: []].append(one.stableID)
            }
        }
        return found.mapValues { $0.sorted() }
    }

    /// Everything here that names a photograph, together. What was hidden is hidden
    /// under every name found for it, and keeps the old one: a copy can arrive later.
    private mutating func rename(_ names: [String: [String]], hidden found: [String: [String]]) {
        let all = Dictionary(uniqueKeysWithValues: found.map { ($0, [$0] + $1) })
        // Not where nothing but the name was hidden: "Show again" knows only what is in
        // this library, and an old name left behind would hide it once more.
        let kept = Set(readerChoices.hidden.lazy.filter { !$0.isStory }.flatMap(\.assetIDs))
        hiddenAssetIDs = Set(hiddenAssetIDs.flatMap { (kept.contains($0) ? all : found)[$0] ?? [$0] })
        for at in readerChoices.hidden.indices { readerChoices.hidden[at].post.rename(all) }
        for at in readerChoices.loved.indices { readerChoices.loved[at].post.rename(names) }
        for at in queue.indices { queue[at].rename(names) }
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
