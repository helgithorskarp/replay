import Photos
import UIKit

/// Display images the feed has already fetched, so swiping back to a page does
/// not rebuild it from a spinner through a degraded thumbnail.
/// `startCachingImages` is only a prefetch hint; nothing can be read back
/// from it.
///
/// The key is the asset and the size asked for, so a small cell's image is
/// never handed to a full page. Sizes are rounded up to 64-pixel buckets so
/// that small layout differences still hit.
///
/// The cost limit is in bytes of decoded pixels, a twentieth of physical
/// memory between 32 and 128 MB, because memory pressure ends the largest
/// suspended app first. A memory warning empties the cache.
final class DisplayImageCache: @unchecked Sendable {
    /// The delivery a hit reproduces, in full, including which photograph's
    /// pixels these are. A sibling is not the picture that was asked for, and
    /// has to be drawn whole: the window was solved for another one (see
    /// `PicturePlace`).
    final class Entry: @unchecked Sendable {
        let image: UIImage
        let deliveredAssetID: String
        let usedSiblingFallback: Bool

        init(image: UIImage, deliveredAssetID: String, usedSiblingFallback: Bool) {
            self.image = image
            self.deliveredAssetID = deliveredAssetID
            self.usedSiblingFallback = usedSiblingFallback
        }
    }

    static let shared: DisplayImageCache = {
        let cache = DisplayImageCache()
        cache.observeMemoryWarnings()
        return cache
    }()

    private let entries = NSCache<NSString, Entry>()
    /// Whose pixels lie under which key, and for whom: an `NSCache` does not say what it
    /// holds. Some of them may have left it already.
    private var owners: [NSString: Set<String>] = [:]
    private let ownersLock = NSLock()

    private init() {
        entries.totalCostLimit = Self.costLimit()
        // A second bound, in objects. The cost estimate below is arithmetic on
        // a UIImage's own dimensions and cannot see a format that decodes
        // larger than it measures; a count keeps a wrong estimate bounded. It
        // has room for a few screens of small tiles on the wall of loved posts
        // without the feed's own pages falling out.
        entries.countLimit = 160
    }

    /// A twentieth of the device's physical memory, floored and capped. See the
    /// type comment for why this is not a constant.
    private static func costLimit() -> Int {
        let physical = ProcessInfo.processInfo.physicalMemory
        let share = Int(min(physical / 20, UInt64(Int.max)))
        return max(32 * 1_024 * 1_024, min(128 * 1_024 * 1_024, share))
    }

    private func observeMemoryWarnings() {
        // Captures nothing: the closure reaches the store through the static,
        // so there is no observer lifetime to manage and no retain cycle to
        // reason about. The cache lives for the process either way.
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            DisplayImageCache.shared.purge()
        }
    }

    func entry(
        assetID: String,
        targetSize: CGSize,
        contentMode: PHImageContentMode
    ) -> Entry? {
        entries.object(
            forKey: Self.key(
                assetID: assetID, targetSize: targetSize, contentMode: contentMode
            )
        )
    }

    func insert(
        _ image: UIImage,
        assetID: String,
        deliveredAssetID: String,
        usedSiblingFallback: Bool,
        targetSize: CGSize,
        contentMode: PHImageContentMode
    ) {
        let entry = Entry(
            image: image,
            deliveredAssetID: deliveredAssetID,
            usedSiblingFallback: usedSiblingFallback
        )
        let key = Self.key(assetID: assetID, targetSize: targetSize, contentMode: contentMode)
        ownersLock.withLock {
            if owners.count >= 4 * entries.countLimit {
                owners = owners.filter { entries.object(forKey: $0.key) != nil }
            }
            owners[key] = [assetID, deliveredAssetID]
            entries.setObject(entry, forKey: key, cost: Self.cost(of: image))
        }
    }

    /// On a library change: an edited photograph keeps its identifier and gets new pixels.
    /// Whatever is not known to be as it was goes, and so does another picture that stood in:
    /// the one that was asked for may have come down. The rest stays.
    func keep(only unchanged: Set<String>) {
        ownersLock.withLock {
            owners = owners.filter { key, ids in
                if ids.count == 1, ids.isSubset(of: unchanged) { return true }
                entries.removeObject(forKey: key)
                return false
            }
        }
    }

    /// On a memory warning, and when nothing is known of what is in it.
    func purge() {
        ownersLock.withLock {
            owners = [:]
            entries.removeAllObjects()
        }
    }

    private static func cost(of image: UIImage) -> Int {
        let scale = max(1, image.scale)
        let pixels = image.size.width * scale * image.size.height * scale
        return max(1, Int(pixels.rounded()) * 4)
    }

    /// 64-pixel buckets, rounded up. See the type comment.
    private static let sizeBucket: CGFloat = 64

    private static func key(
        assetID: String,
        targetSize: CGSize,
        contentMode: PHImageContentMode
    ) -> NSString {
        let width = bucket(targetSize.width)
        let height = bucket(targetSize.height)
        return "\(assetID)|\(width)x\(height)|\(contentMode.rawValue)" as NSString
    }

    private static func bucket(_ value: CGFloat) -> Int {
        guard value.isFinite, value > 0 else { return 0 }
        // The same box worked out twice can differ in its last digits.
        let value = max(1, value - 0.5)
        return Int((value / sizeBucket).rounded(.up)) * Int(sizeBucket)
    }
}
