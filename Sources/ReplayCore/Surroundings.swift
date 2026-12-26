import Foundation

/// The part of a very large library that a few new photographs can change.
///
/// Arranging 60,000 photographs takes an old phone minutes, and tonight's dinner
/// changes nothing about 2014. So new photographs are arranged with the ones taken
/// around them and with everything the feed already shows. The whole library is
/// arranged again while the phone charges.
public enum Surroundings {
    /// How many photographs on each side of a new one, in the order they were taken.
    public static let reach = 3_000
    /// A part larger than this share of the library saves too little.
    static let largestShare = 0.6

    /// The photographs to arrange, or nil when that should be all of them: the
    /// library is small, or the new ones are spread all over it.
    public static func of(
        _ new: Set<String>,
        shown: Set<String>,
        in assets: [AssetRecord],
        reach: Int = reach
    ) -> Set<String>? {
        let limit = Int(Double(assets.count) * largestShare)
        guard !new.isEmpty, reach + shown.count < limit else { return nil }
        let inOrder = assets.sorted {
            ($0.creationDate, $0.stableID) < ($1.creationDate, $1.stableID)
        }
        var part = shown.union(PageSizes.albums(in: assets))
        var taken = 0
        for index in inOrder.indices where new.contains(inOrder[index].stableID) {
            // What an earlier one already reached is not gone over again.
            let first = max(taken, index - reach)
            taken = max(taken, min(inOrder.count, index + reach + 1))
            if first < taken { part.formUnion(inOrder[first..<taken].lazy.map(\.stableID)) }
            if part.count > limit { return nil }
        }
        return part
    }
}
