import Foundation

/// The sizes that websites hand their pictures out in.
///
/// A picture saved off a page has no camera's name in it and no place, and neither has
/// one that a friend sent. So that alone accuses nobody, least of all with a face in
/// front. The size tells some of them apart. Whoever makes a page scales its pictures
/// to 1200 along the long side, which is what a shared link shows, and the social
/// networks scale theirs to 1080 across, whatever the shape. Cameras, the screens of
/// phones and the messengers most people use write other sizes.
///
/// A photographer hands an album out like that as well. So a size of which a dozen came
/// on one day is somebody's day, and says nothing.
enum PageSizes {
    static let ofALink = 1_200
    static let ofANetwork = 1_080
    /// So many of one size on one day are an album.
    static let album = 12
    /// What cameras make, and what an app of the reader's own cuts their pictures to.
    private static let photographs = [1, 5.0 / 4, 4.0 / 3, 3.0 / 2, 16.0 / 9]
    /// From here on upright is the screen of a phone.
    private static let narrowestScreen = 1.9
    private static let tolerance = 0.02

    /// Whether this still has such a size and nothing that speaks for a camera.
    static func isOne(_ asset: AssetRecord) -> Bool {
        guard asset.mediaType == .photo, !asset.isScreenshot, !asset.isFavorite,
              !asset.provenance.headerAttested, asset.coordinate == nil,
              asset.pixelWidth > 0, asset.pixelHeight > 0
        else { return false }
        if max(asset.pixelWidth, asset.pixelHeight) == ofALink { return true }
        guard asset.pixelWidth == ofANetwork else { return false }
        let shape = Double(max(asset.pixelWidth, asset.pixelHeight))
            / Double(min(asset.pixelWidth, asset.pixelHeight))
        let isAScreen = asset.pixelHeight > asset.pixelWidth && shape >= narrowestScreen
        return !isAScreen && !photographs.contains { abs($0 - shape) <= tolerance }
    }

    /// The stills that came off a page: of such a size, looked at for a camera's name
    /// without finding one, and not part of an album.
    static func saved(among assets: [AssetRecord]) -> Set<String> {
        Set(batches(of: assets).filter { $0.count < album }.joined()
            .filter(\.provenance.headerProvenAbsent).map(\.stableID))
    }

    /// These posts without such pictures. A finished feed keeps its stories whatever is
    /// learned later, but a stranger is no part of them, and a feed made before anybody
    /// could tell can hold one. With a heart on it, it is no stranger.
    static func removed(
        from queue: [PostSpec], assets: [AssetRecord], choices: ReaderChoices,
        deviceTimeZone: TimeZone, configuration: TuningConfiguration
    ) -> [PostSpec] {
        let strangers = saved(among: assets)
        let shown = Set(queue.lazy.flatMap(\.orderedAssetIDs))
        guard !RuleSwitches.isDisabled("wall.savedImage"),
              !strangers.isDisjoint(with: shown)
        else { return queue }
        let byID = Dictionary(
            assets.lazy.filter { shown.contains($0.stableID) }.map { ($0.stableID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return queue.compactMap { post in
            choices.isLoved(post) ? post : post.removing(
                strangers, assets: byID, deviceTimeZone: deviceTimeZone,
                configuration: configuration
            )
        }
    }

    /// The albums. Only their number shows what they are, so whoever looks at a part of
    /// a library has to look at all of an album.
    static func albums(in assets: [AssetRecord]) -> Set<String> {
        Set(batches(of: assets).filter { $0.count >= album }.joined().map(\.stableID))
    }

    /// Those of one size on one day, whether or not their files have been read.
    private static func batches(of assets: [AssetRecord]) -> [[AssetRecord]] {
        struct Batch: Hashable { let day, long, short: Int }
        return Array(Dictionary(grouping: assets.lazy.filter(isOne)) {
            Batch(
                day: Int(($0.creationDate.timeIntervalSince1970 / 86_400).rounded(.down)),
                long: max($0.pixelWidth, $0.pixelHeight),
                short: min($0.pixelWidth, $0.pixelHeight)
            )
        }.values)
    }
}
