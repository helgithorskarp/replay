import Photos
import UIKit

/// THE CACHE THIS APP DID NOT HAVE.
///
/// Not "a cache that was too small", not "a cache with the wrong policy" —
/// none at all. Every photograph the feed drew went to PhotoKit, every time,
/// including the one the reader had been looking at four seconds ago: swipe
/// down, swipe back, and the page you just left rebuilds from a spinner
/// through a degraded thumbnail to the real frame. `PHCachingImageManager`'s
/// `startCachingImages` is a PREFETCH hint for a moving window, not a store the
/// app can read from — a request still round-trips through Photos and still
/// arrives opportunistically, degraded first.
///
/// So the pixels are kept here, on the way past.
///
/// ## THE KEY IS THE ASSET AND THE SIZE IT WAS ASKED FOR
///
/// The same photograph is drawn at genuinely different sizes on the same feed —
/// full-bleed, one cell of a six-up page, a band — and handing a cell's
/// thumbnail to a full page would be the soft-image defect with extra steps.
/// Sizes are bucketed to 64 pixels so that the small measurement differences a
/// layout produces (a safe-area inset, a rounding) still hit, and rounded UP so
/// a hit is never asked to fill more than it was fetched for by more than one
/// bucket.
///
/// ## WHAT IT COSTS, AND WHO SAYS SO
///
/// `totalCostLimit` is charged in bytes of decoded pixels and derived from the
/// device's own memory rather than from a number typed here, because this app
/// is not the only thing in its process worth memory: the describer is 536 MB
/// resident when it runs, and jetsam takes the largest suspended app first. A
/// twentieth of physical memory, floored at 32 MB and capped at 128 MB, is
/// roughly a dozen full-screen frames on any phone the app supports — the
/// reader's own neighbourhood, which is the whole of what this is for. NSCache
/// evicts under system pressure by itself; `purge()` is the explicit answer to
/// a memory warning, which is the moment holding photographs is indefensible.
final class DisplayImageCache: @unchecked Sendable {
    /// The delivery a hit reproduces, in full — including WHICH asset's pixels
    /// these are. A sibling fallback is not the frame that was asked for, and
    /// a cache that forgot that would re-introduce the crop defect it is drawn
    /// through (see `AssetImageView`).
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

    private init() {
        entries.totalCostLimit = Self.costLimit()
        // A second bound, in objects. The cost estimate below is arithmetic on
        // a UIImage's own dimensions and cannot see a format that decodes
        // larger than it measures; a count keeps a wrong estimate bounded.
        entries.countLimit = 64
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
        entries.setObject(
            entry,
            forKey: Self.key(
                assetID: assetID, targetSize: targetSize, contentMode: contentMode
            ),
            cost: Self.cost(of: image)
        )
    }

    /// Everything, now. Two callers: a memory warning, and a library change —
    /// an edited photograph keeps its identifier and gets new pixels, so an
    /// entry that outlived the edit would draw the version the user just
    /// replaced.
    func purge() {
        entries.removeAllObjects()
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
        return Int((value / sizeBucket).rounded(.up)) * Int(sizeBucket)
    }
}
