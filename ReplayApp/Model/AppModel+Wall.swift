import CoreGraphics
import ReplayCore

/// One post on a wall: its first picture, cut to a tile.
extension AppModel {
    /// The picture that stands for a post. Only when the first one would lose
    /// somebody at this shape does another of the same first page take its
    /// place, because that page is what the tile grows into.
    func tilePicture(of post: PostSpec, size: CGSize) -> PagePicture? {
        guard let first = post.orderedAssetIDs.first else { return nil }
        let aspect = Double(size.width / max(1, size.height))
        var chosen = first
        var window = tileWindow(of: first, aspect: aspect)
        if !window.keepsEverybody {
            let page = plannedPages(for: post).first?.assetIDs ?? []
            for other in page where other != first {
                let its = tileWindow(of: other, aspect: aspect)
                guard its.keepsEverybody else { continue }
                (chosen, window) = (other, its)
                break
            }
        }
        return PagePicture(
            assetID: chosen, x: 0, y: 0,
            width: Double(size.width), height: Double(size.height), crop: window.rect
        )
    }

    /// The next `count` posts of these for a wall that has no room for more.
    /// Of three times as many, those that show somebody go before the others, and
    /// they stand in the order of the feed.
    func postsForAWall(of posts: [PostSpec], count: Int, tile: CGSize) -> [PostSpec] {
        let near = posts.prefix(count * 3)
        guard near.count > count else { return Array(near) }
        let aspect = Double(tile.width / max(1, tile.height))
        let somebody = near.indices.filter {
            guard let id = tilePicture(of: near[$0], size: tile)?.assetID else { return false }
            return tileWindow(of: id, aspect: aspect).showsSomebody(of: tileFrame(of: id, aspect: aspect))
        }
        let others = Set(near.indices).subtracting(somebody).sorted()
        return (somebody + others).prefix(count).sorted().map { near[$0] }
    }

    private func tileWindow(of id: String, aspect: Double) -> TileWindow {
        TileWindow(of: tileFrame(of: id, aspect: aspect), aspect: aspect)
    }

    private func tileFrame(of id: String, aspect: Double) -> TemplateFrame {
        guard let record = assetRecord(for: id) else { return TemplateFrame(aspect: aspect) }
        return TemplateFrame(record: record, signals: persisted.signals[id])
    }

    /// The loved posts that still have their heart, in the order they stand in,
    /// without the photographs that were deleted meanwhile. Asked on the wall and
    /// never while the reader is inside a post: what they are looking at does not
    /// move.
    func letGoOfUnloved() {
        guard let shelf = lovedShelf else { return }
        let loved = Dictionary(lovedPosts.map { ($0.id, $0) }) { first, _ in first }
        let left = shelf.compactMap { loved[$0.id] }
        if left.map(\.orderedAssetIDs) != shelf.map(\.orderedAssetIDs) { lovedShelf = left }
    }

    /// Whether an open Loved holds a photograph that is no longer in the library.
    var lovedShelfHasAHole: Bool {
        _ = persistedStateRevision
        return lovedShelf?.contains {
            $0.orderedAssetIDs.contains { assetsByStableID[$0] == nil }
        } == true
    }

    /// Nothing can be drawn where a deleted photograph was, so it leaves an open Loved at
    /// once, wherever the reader is in there. A heart taken away waits until they are out.
    func letGoOfDeleted() {
        lovedShelf = lovedShelf?.compactMap { post in
            post.keepingOnly { assetsByStableID[$0] != nil }
        }
    }

    /// Somebody is back on the wall from one of its posts. That post leaves the screen a
    /// moment later than they do: when Loved was closed meanwhile, the clip that plays by
    /// now is the feed's.
    func cameBackToTheWall() {
        guard lovedShelf != nil else { return }
        cancelShare()
        playback.suspendVideoPlayback()
    }
}
