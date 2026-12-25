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

    private func tileWindow(of id: String, aspect: Double) -> TileWindow {
        guard let record = assetRecord(for: id) else {
            return TileWindow(of: TemplateFrame(aspect: aspect), aspect: aspect)
        }
        return TileWindow(
            of: TemplateFrame(
                record: record, signals: persisted.signals[id], hint: persisted.cropHints[id]
            ),
            aspect: aspect
        )
    }

    /// The loved posts that still have their heart, in the order they stand in.
    /// Asked when the reader is back at the wall and never while they are
    /// inside a post: what they are looking at does not move.
    func letGoOfUnloved() {
        guard let shelf = lovedShelf else { return }
        let loved = Set(lovedPosts.map(\.id))
        let left = shelf.filter { loved.contains($0.id) }
        if left.count != shelf.count { lovedShelf = left }
    }
}
