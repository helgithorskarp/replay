@preconcurrency import AVFoundation
import ImageIO
@preconcurrency import Photos
@preconcurrency import PhotosUI
import ReplayCore
import UIKit

struct ImageDelivery: @unchecked Sendable {
    let requestedAssetID: String
    let deliveredAssetID: String
    let image: UIImage
    let isDegraded: Bool
    let usedSiblingFallback: Bool
}

enum ScrollDirection {
    case forward
    case backward
    case stationary
}

private struct UncheckedImage: @unchecked Sendable {
    let value: UIImage?
}

private struct UncheckedAsset: @unchecked Sendable {
    let value: AVAsset?
}

private final class OneShotGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !claimed else { return false }
        claimed = true
        return true
    }
}

/// PhotoKit I/O only. Filtering, dedupe, and sibling choice policy are supplied
/// by ReplayCore; this adapter enforces the offline and identity contracts.
@MainActor
final class PhotoLibraryAdapter: NSObject {
    typealias ImageDeliveryHandler = @MainActor (ImageDelivery) -> Void

    private final class ImageContext {
        let token: UUID
        let requestedAssetID: String
        let candidates: [String]
        let targetSize: CGSize
        let contentMode: PHImageContentMode
        let delivery: ImageDeliveryHandler
        let unavailable: @MainActor () -> Void
        var candidateIndex = 0
        var activeRequestID: PHImageRequestID?
        /// Local candidates are tried first; when every one of them comes back
        /// empty the same list is walked once more with iCloud allowed.
        var allowsNetwork = false

        init(
            token: UUID,
            requestedAssetID: String,
            candidates: [String],
            targetSize: CGSize,
            contentMode: PHImageContentMode,
            delivery: @escaping ImageDeliveryHandler,
            unavailable: @escaping @MainActor () -> Void
        ) {
            self.token = token
            self.requestedAssetID = requestedAssetID
            self.candidates = candidates
            self.targetSize = targetSize
            self.contentMode = contentMode
            self.delivery = delivery
            self.unavailable = unavailable
        }
    }

    // PhotoKit image managers and PHAsset fetches are documented thread-safe.
    // Keeping this handle nonisolated lets the Vision scoring path fetch
    // pixels without ever occupying the main actor, which owns scrolling.
    //
    // Built on first use rather than at init: constructing a caching image
    // manager is a use of the photo library, so doing it eagerly raised the
    // system permission alert the instant the app launched — on top of the
    // screen whose whole job is to explain the request before it is made.
    // Nothing asks this adapter for pixels until access has been granted.
    private let imageManagerLock = NSLock()
    nonisolated(unsafe) private var storedImageManager: PHCachingImageManager?

    nonisolated private var imageManager: PHCachingImageManager {
        imageManagerLock.lock()
        defer { imageManagerLock.unlock() }
        if let storedImageManager { return storedImageManager }
        let manager = PHCachingImageManager()
        storedImageManager = manager
        return manager
    }
    private var imageContexts: [UUID: ImageContext] = [:]
    private var cachedAssetIDs: Set<String> = []
    private var siblingFallbacks: [String: [String]] = [:]
    private var changeHandler: (@MainActor (PHAuthorizationStatus) -> Void)?

    /// Registering a change observer is itself a use of the photo library, so
    /// doing it while authorization is `.notDetermined` makes iOS raise the
    /// permission alert immediately — before the user has tapped anything, and
    /// straight over the screen that exists to explain what is being asked for.
    /// Registration is therefore deferred until access has actually been
    /// decided.
    private var isRegisteredForChanges = false

    override init() {
        super.init()
        #if DEBUG
        OfflineTimeZoneResolver.assertFallbackContract()
        #endif
        registerForChangesIfPermitted()
    }

    deinit {
        if isRegisteredForChanges {
            PHPhotoLibrary.shared().unregisterChangeObserver(self)
        }
    }

    func registerForChangesIfPermitted() {
        guard !isRegisteredForChanges else { return }
        switch authorizationStatus {
        case .authorized, .limited:
            PHPhotoLibrary.shared().register(self)
            isRegisteredForChanges = true
        default:
            break
        }
    }

    var authorizationStatus: PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    func observeChanges(_ handler: @escaping @MainActor (PHAuthorizationStatus) -> Void) {
        changeHandler = handler
    }

    func requestAuthorization() async -> PHAuthorizationStatus {
        let current = authorizationStatus
        guard current == .notDetermined else { return current }
        let granted = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
        // Now that access is decided, observing changes can no longer surprise
        // the user with an alert.
        registerForChangesIfPermitted()
        return granted
    }

    func presentLimitedLibraryPicker(from viewController: UIViewController) {
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: viewController)
    }

    /// How many assets this app can actually see, without reading a single
    /// one of them. `PHFetchResult.count` is answered from the Photos index,
    /// so this is cheap enough to ask on the grant path — unlike
    /// `fetchMetadata()`, which enumerates every asset and calls
    /// `PHAssetResource.assetResources(for:)` on each still.
    ///
    /// It exists because a cancelled limited-access chooser still returns
    /// `.limited`, and the grant path had no way to tell "the user chose
    /// photos" from "the user backed out", so it started a full indexing pass
    /// over nothing.
    nonisolated var visibleAssetCount: Int {
        PHAsset.fetchAssets(with: PHFetchOptions()).count
    }

    func setSiblingFallbacks(_ siblings: [String: [String]]) {
        siblingFallbacks = siblings
    }

    /// A single metadata pass never requests image data and remains useful for
    /// limited libraries and libraries with no location metadata.
    nonisolated func fetchMetadata() async -> [AssetRecord] {
        await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            let result = PHAsset.fetchAssets(with: options)
            var records: [AssetRecord] = []
            records.reserveCapacity(result.count)

            result.enumerateObjects { asset, _, _ in
                let mediaType: MediaType
                switch asset.mediaType {
                case .video:
                    mediaType = .video
                case .image where asset.mediaSubtypes.contains(.photoLive):
                    mediaType = .livePhoto
                case .image:
                    mediaType = .photo
                default:
                    return
                }

                var sourceHints: Set<SourceHint> = []
                if asset.mediaSubtypes.contains(.videoScreenRecording) {
                    sourceHints.insert(.screenRecording)
                }
                // The PNG/WebP/GIF saved-from-web sniff used to run HERE — a
                // synchronous `PHAssetResource.assetResources` round-trip per
                // plain photo, ~43 ms each, 107 measured seconds of a launch
                // spent convicting 68 files while the CPU idled at 3%. It now
                // rides the per-asset provenance probe at each photo's scoring
                // moment (`provenanceProbe`), where the same resources call is
                // already being paid for the camera header. The invariant that
                // makes the move safe: provenance resolves BEFORE the asset's
                // signals are written, so no consumer can ever observe
                // signals-without-provenance. See deepfix/R2-dead-time.md §2.
                if asset.sourceType.contains(.typeCloudShared) {
                    sourceHints.insert(.shared)
                }
                if asset.sourceType.contains(.typeiTunesSynced) {
                    sourceHints.insert(.imported)
                }

                let coordinate = asset.location.map {
                    Coordinate(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
                }
                records.append(
                    AssetRecord(
                        stableID: asset.localIdentifier,
                        creationDate: asset.creationDate ?? asset.modificationDate ?? .distantPast,
                        coordinate: coordinate,
                        timeZoneIdentifier: coordinate.map(OfflineTimeZoneResolver.identifier(for:)),
                        mediaType: mediaType,
                        duration: asset.duration,
                        pixelWidth: asset.pixelWidth,
                        pixelHeight: asset.pixelHeight,
                        isFavorite: asset.isFavorite,
                        isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot),
                        burstID: asset.representsBurst ? asset.burstIdentifier : nil,
                        sourceHints: sourceHints
                    )
                )
            }
            return records
        }.value
    }

    /// Starts an opportunistic display-size request. Every callback is tagged
    /// with both requested and actually delivered identifiers. A nil final
    /// result advances through Core-provided local siblings.
    @discardableResult
    func requestDisplayImage(
        assetID: String,
        targetSize: CGSize,
        contentMode: PHImageContentMode = .aspectFit,
        delivery: @escaping ImageDeliveryHandler,
        unavailable: @escaping @MainActor () -> Void
    ) -> UUID {
        let token = UUID()
        // THE MEMORY IS ASKED FIRST. Everything below this line is a round trip
        // through Photos that ends in an opportunistic delivery — a degraded
        // thumbnail, then the frame — and paying it for a photograph the reader
        // saw four seconds ago is the whole of the spinner-then-blur-then-sharp
        // complaint. A hit is a FULL delivery: same handler, same shape, never
        // degraded, and carrying the sibling verdict the pixels were fetched
        // under. No request is started, so the token names nothing and
        // cancelling it is the no-op it should be.
        if let cached = DisplayImageCache.shared.entry(
            assetID: assetID, targetSize: targetSize, contentMode: contentMode
        ) {
            // ON THE NEXT TURN, NOT THIS ONE, and that is deliberate rather
            // than incidental. Every delivery this app has ever made arrives
            // asynchronously (PhotoKit's callback is hopped onto the main actor
            // below), and its handlers are written against that: they compare a
            // `@State` generation stamped by the caller a line or two earlier,
            // and a callback running INSIDE that same call would be reading a
            // value SwiftUI has not necessarily published yet. A hit that lost
            // that comparison would be dropped with no request in flight to
            // replace it — a spinner that never ends, which is the exact defect
            // this cache exists to remove. One main-actor turn costs nothing
            // against the round trip it replaces.
            Task { @MainActor in
                delivery(
                    ImageDelivery(
                        requestedAssetID: assetID,
                        deliveredAssetID: cached.deliveredAssetID,
                        image: cached.image,
                        isDegraded: false,
                        usedSiblingFallback: cached.usedSiblingFallback
                    )
                )
            }
            return token
        }
        let candidates = [assetID] + (siblingFallbacks[assetID] ?? []).filter { $0 != assetID }
        let context = ImageContext(
            token: token,
            requestedAssetID: assetID,
            candidates: candidates,
            targetSize: targetSize,
            contentMode: contentMode,
            delivery: delivery,
            unavailable: unavailable
        )
        imageContexts[token] = context
        requestCandidate(in: context)
        return token
    }

    func cancelImageRequest(_ token: UUID?) {
        guard let token, let context = imageContexts.removeValue(forKey: token) else { return }
        if let requestID = context.activeRequestID {
            imageManager.cancelImageRequest(requestID)
        }
    }

    /// Keeps only the visible post's media and a three-item window in PhotoKit's
    /// display-size cache. Behind-window assets are stopped immediately.
    func updateCachingWindow(
        orderedAssetIDs: [String],
        currentIndex: Int,
        targetSize: CGSize,
        direction: ScrollDirection
    ) {
        guard !orderedAssetIDs.isEmpty else {
            stopAllCaching()
            return
        }

        let lower: Int
        let upper: Int
        switch direction {
        case .forward:
            lower = max(0, currentIndex - 1)
            upper = min(orderedAssetIDs.count - 1, currentIndex + 3)
        case .backward:
            lower = max(0, currentIndex - 3)
            upper = min(orderedAssetIDs.count - 1, currentIndex + 1)
        case .stationary:
            lower = max(0, currentIndex - 3)
            upper = min(orderedAssetIDs.count - 1, currentIndex + 3)
        }

        let desiredIDs = Set(orderedAssetIDs[lower...upper])
        let startIDs = desiredIDs.subtracting(cachedAssetIDs)
        let stopIDs = cachedAssetIDs.subtracting(desiredIDs)
        let options = offlineImageOptions(deliveryMode: .fastFormat)

        if !startIDs.isEmpty {
            imageManager.startCachingImages(
                for: fetchAssets(ids: Array(startIDs)),
                targetSize: targetSize,
                contentMode: .aspectFit,
                options: options
            )
        }
        if !stopIDs.isEmpty {
            imageManager.stopCachingImages(
                for: fetchAssets(ids: Array(stopIDs)),
                targetSize: targetSize,
                contentMode: .aspectFit,
                options: options
            )
        }
        cachedAssetIDs = desiredIDs
    }

    func stopAllCaching() {
        imageManager.stopCachingImagesForAllAssets()
        cachedAssetIDs.removeAll()
    }

    /// High-quality, downscaled local pixels for Vision. Offloaded iCloud data
    /// produces nil and is recorded/degraded by the caller; network is never
    /// enabled. Runs off the main actor: indexing must not contend with
    /// scrolling for main-thread time.
    nonisolated func localCGImage(
        assetID: String,
        siblingIDs: [String] = [],
        longestSide: CGFloat = 512,
        allowNetwork: Bool = false
    ) async -> (deliveredAssetID: String, image: CGImage)? {
        for identifier in [assetID] + siblingIDs where !Task.isCancelled {
            guard let asset = fetchAsset(id: identifier) else { continue }
            let ratio = max(1, CGFloat(max(asset.pixelWidth, asset.pixelHeight)) / longestSide)
            let size = CGSize(
                width: max(1, CGFloat(asset.pixelWidth) / ratio),
                height: max(1, CGFloat(asset.pixelHeight) / ratio)
            )
            // Which delivery path served each asset, and what each one
            // cost. The pass's dominant term has only ever been estimated
            // by subtraction (75 min − Vision − Core ⇒ "the fetch is
            // probably 60%"); these three counters replace that guess with
            // a measurement the next device run records for free.
            let localStart = ContinuousClock.now
            if let image = await requestSingleImage(asset: asset, targetSize: size)?.cgImage {
                await StageProfiler.shared.record(
                    "fetch.local",
                    duration: localStart.duration(to: .now),
                    itemCount: 1
                )
                return (identifier, image)
            }
            // With "Optimize iPhone Storage" the original is not on disk. A
            // local thumbnail is tried first; when even that is absent the
            // asset used to be recorded as permanently unavailable, which on a
            // real device silently excluded a quarter of the library from the
            // feed. Indexing is a background pass, so it may fetch the asset
            // from the user's own iCloud — no third party is involved and the
            // pixels are already theirs. Feed rendering stays strictly local,
            // where a network stall would show as a gray frame mid-scroll.
            let thumbStart = ContinuousClock.now
            if let image = await requestSingleImage(
                asset: asset,
                targetSize: size,
                deliveryMode: .fastFormat
            )?.cgImage {
                await StageProfiler.shared.record(
                    "fetch.thumb",
                    duration: thumbStart.duration(to: .now),
                    itemCount: 1
                )
                return (identifier, image)
            }
            if allowNetwork {
                let networkStart = ContinuousClock.now
                if let image = await requestSingleImage(
                    asset: asset,
                    targetSize: size,
                    deliveryMode: .highQualityFormat,
                    allowNetwork: true
                )?.cgImage {
                    await StageProfiler.shared.record(
                        "fetch.network",
                        duration: networkStart.duration(to: .now),
                        itemCount: 1
                    )
                    return (identifier, image)
                }
            }
        }
        return nil
    }

    /// The best rendering of an asset that is ALREADY ON THIS PHONE, for
    /// reading text off it.
    ///
    /// Strictly one request, strictly `highQualityFormat`, strictly no
    /// network: an evicted original comes back nil rather than as a cached
    /// thumbnail, and nil is the honest answer — it means "ask again when the
    /// original is local", not "this photograph has nothing written on it".
    /// The `fastFormat` fallback `localCGImage` uses is deliberately absent
    /// here: a 320 px cached thumbnail reads worse than the 512 px derivative
    /// Vision already scored, so upgrading to it would be a downgrade.
    ///
    /// The caller compares the delivered size against what it asked for —
    /// PhotoKit may hand back a smaller local rendition, and a read is only
    /// an upgrade if the pixels actually arrived.
    nonisolated func localHighResolutionCGImage(
        assetID: String,
        longestSide: CGFloat
    ) async -> CGImage? {
        guard let asset = fetchAsset(id: assetID) else { return nil }
        let ratio = max(
            1, CGFloat(max(asset.pixelWidth, asset.pixelHeight)) / longestSide
        )
        let size = CGSize(
            width: max(1, CGFloat(asset.pixelWidth) / ratio),
            height: max(1, CGFloat(asset.pixelHeight) / ratio)
        )
        let start = ContinuousClock.now
        guard let image = await requestSingleImage(
            asset: asset,
            targetSize: size,
            deliveryMode: .highQualityFormat
        )?.cgImage else { return nil }
        // Its own counter: this is the one fetch added to the indexing pass
        // by the high-resolution text read, and the next device pass has to
        // be able to price it without subtraction.
        await StageProfiler.shared.record(
            "fetch.text",
            duration: start.duration(to: .now),
            itemCount: 1
        )
        return image
    }

    nonisolated func localAVAsset(
        assetID: String,
        allowNetwork: Bool = false
    ) async -> AVAsset? {
        guard let asset = fetchAsset(id: assetID), asset.mediaType == .video else { return nil }
        let options = PHVideoRequestOptions()
        // Indexing may pull an offloaded video from the user's own iCloud —
        // otherwise every Optimize-Storage video fails scoring and the feed
        // silently loses all motion. Feed playback stays local-only.
        options.isNetworkAccessAllowed = allowNetwork
        options.deliveryMode = .fastFormat
        options.version = .current

        return await withCheckedContinuation { continuation in
            let gate = OneShotGate()
            // PhotoKit invokes this handler on an arbitrary queue. Spelling
            // `@Sendable` prevents Swift 6 from inheriting this adapter's
            // MainActor isolation and trapping before the callback body runs.
            imageManager.requestAVAsset(forVideo: asset, options: options) { @Sendable avAsset, _, _ in
                guard gate.claim() else { return }
                continuation.resume(returning: UncheckedAsset(value: avAsset))
            }
        }.value
    }

    /// Whether the asset's original carries a camera "Make" header — the
    /// signal that separates a photographed moment from a saved meme or a
    /// news screenshot, which arrives as a JPEG with no EXIF and slides
    /// straight past the PNG-extension rule. Measured on the labelled roll:
    /// 789 reachable assets have no Make and 88.6% of them are junk, 621 of
    /// them JPEGs — exactly the saved-content posts the owner named.
    ///
    /// Local bytes only, head of the file only: EXIF lives in the first few
    /// kilobytes, so chunks feed an incremental image source and the request
    /// is cancelled the moment properties resolve (or a 256 KB budget runs
    /// out). `nil` means "could not determine here" — the probe reads that
    /// as unknown, never as absent — `CameraHeaderPrior` estimates the value
    /// from provenance the Photos database can answer for itself, and every
    /// rule that CONVICTS on a missing header keeps reading nil. That is why
    /// the video path below would rather say nothing than say the wrong
    /// thing: a `nil` here costs a fraction of what a wrong `false` costs.
    /// Both provenance facts from the one `assetResources` round-trip the
    /// header read already makes: the camera make (needs bytes, nil for
    /// evicted originals) and the saved-from-web verdict (needs only the
    /// resource's UTI, which lives in the Photos database and therefore
    /// ALWAYS resolves — the half that must be deterministic on first
    /// attempt is the half that cannot fail).
    ///
    /// The header is the dear half, tens of milliseconds an original, so a
    /// caller somebody is waiting for can ask for the cheap half alone.
    nonisolated func provenanceProbe(
        assetID: String, readingHeader: Bool = true
    ) async -> (hasMake: Bool?, origin: SourceHint?) {
        guard let asset = fetchAsset(id: assetID) else { return (nil, nil) }
        if asset.mediaType == .video {
            guard readingHeader else { return (nil, nil) }
            return (await videoHasCameraMake(assetID: assetID), nil)
        }
        guard asset.mediaType == .image else { return (nil, nil) }
        let resources = PHAssetResource.assetResources(for: asset)
        // The sniff, verbatim from the metadata pass it used to live in:
        // cameras never write PNG/WebP/GIF stills; screenshots and Live
        // Photos are exempt exactly as before.
        var origin: SourceHint?
        if !asset.mediaSubtypes.contains(.photoLive),
           !asset.mediaSubtypes.contains(.photoScreenshot) {
            if let uti = resources
                .first(where: { $0.type == .photo })?
                .uniformTypeIdentifier
                .lowercased(),
               uti.contains("png") || uti.contains("webp")
                || uti.contains("gif") || uti.contains("bmp") {
                origin = .savedFromWeb
            }
        }
        guard readingHeader else { return (nil, origin) }
        let header = await stillHeader(asset: asset, resources: resources)
        let name = resources.first { $0.type == .photo }?.originalFilename ?? ""
        if header?.madeByReplay == true
            || header?.hasMake == false && ReplayMark.isNamed(name) {
            origin = .madeByReplay
        }
        return (header?.hasMake, origin)
    }

    nonisolated func hasCameraMake(assetID: String) async -> Bool? {
        guard let asset = fetchAsset(id: assetID) else { return nil }
        if asset.mediaType == .video {
            return await videoHasCameraMake(assetID: assetID)
        }
        guard asset.mediaType == .image else { return nil }
        return await stillHeader(
            asset: asset,
            resources: PHAssetResource.assetResources(for: asset)
        )?.hasMake
    }

    /// What the head of a still's file says about who made it.
    struct StillHeader: Sendable {
        var hasMake = false
        var madeByReplay = false
    }

    nonisolated private func stillHeader(
        asset: PHAsset,
        resources: [PHAssetResource]
    ) async -> StillHeader? {
        guard let resource = resources
            .first(where: { $0.type == .photo }) else { return nil }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false

        final class HeadReader: @unchecked Sendable {
            private let lock = NSLock()
            private var data = Data()
            private var finished = false
            var requestID: PHAssetResourceDataRequestID?
            let resume: (StillHeader?) -> Void
            init(resume: @escaping (StillHeader?) -> Void) { self.resume = resume }

            /// Returns true when the request should be cancelled.
            func append(_ chunk: Data) -> Bool {
                lock.lock(); defer { lock.unlock() }
                guard !finished else { return true }
                data.append(chunk)
                if let verdict = Self.parse(data) {
                    finished = true
                    resume(verdict)
                    return true
                }
                if data.count >= 256 * 1024 {
                    finished = true
                    resume(nil)
                    return true
                }
                return false
            }

            func complete(error: Error?) {
                lock.lock(); defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                if error != nil {
                    resume(nil)
                } else {
                    // The whole file arrived without a parse: definitive.
                    resume(Self.parse(data) ?? StillHeader())
                }
            }

            /// nil = not enough bytes to answer yet; the head of a JPEG or
            /// HEIC parses long before the pixels arrive.
            static func parse(_ data: Data) -> StillHeader? {
                guard data.count >= 4 * 1024 else { return nil }
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                          as? [CFString: Any]
                else { return nil }
                // Properties resolved with no TIFF Make: the header is
                // readable and the camera field is genuinely absent.
                let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
                let make = tiff?[kCGImagePropertyTIFFMake] as? String
                return StillHeader(
                    hasMake: make?.isEmpty == false,
                    madeByReplay: ReplayMark.isPresent(in: properties)
                )
            }
        }

        return await withCheckedContinuation { continuation in
            let gate = OneShotGate()
            let reader = HeadReader { verdict in
                guard gate.claim() else { return }
                continuation.resume(returning: verdict)
            }
            let manager = PHAssetResourceManager.default()
            let requestID = manager.requestData(
                for: resource,
                options: options,
                dataReceivedHandler: { @Sendable chunk in
                    if reader.append(chunk), let id = reader.requestID {
                        manager.cancelDataRequest(id)
                    }
                },
                completionHandler: { @Sendable error in
                    reader.complete(error: error)
                }
            )
            reader.requestID = requestID
        }
    }

    /// The video half of `hasCameraMake`, and the reason it is its own method.
    ///
    /// It used to reuse `localAVAsset`, which is built for Vision scoring and
    /// therefore asks PhotoKit for `.fastFormat` of `.current`. Both words
    /// matter: `.fastFormat` lets PhotoKit hand back a **transcode** rather
    /// than the file the camera wrote, and `.current` hands back the **edit**
    /// — an `AVComposition` assembled from a render, with no source container
    /// at all. Neither carries the QuickTime `mdta` make. The old code then
    /// read "no make" off that rendition and recorded a confident `false`.
    ///
    /// Measured against a full AVFoundation read of the same originals on the
    /// Mac: of the **308** videos his phone claims to have read, **54 are
    /// wrong — 17.5% — every one of them `true` recorded as `false`, and not
    /// one wrong the other way**. (This said "54 of 153, 35%" until the
    /// verifier checked it against the script's own output: 153 is the count
    /// whose ORIGINAL carries a header, which is a different denominator and
    /// doubles the apparent error rate.) That asymmetry is the signature — a
    /// transcode can only lose a header, never invent one — and it is
    /// expensive, because a wrong
    /// `false` is the one input this whole design cannot repair: the prior
    /// deliberately never overrides a stated verdict. Four of the must
    /// clusters his feed is missing are 4K videos condemned this way.
    ///
    /// So: ask for the ORIGINAL, at high quality, still strictly local, and
    /// refuse to answer unless what came back is a real file. Anything that
    /// is not an `AVURLAsset` is a rendition, and a rendition's silence is
    /// not evidence about the original.
    nonisolated func videoHasCameraMake(assetID: String) async -> Bool? {
        guard let asset = fetchAsset(id: assetID), asset.mediaType == .video
        else { return nil }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.version = .original

        let delivered: UncheckedAsset = await withCheckedContinuation { continuation in
            let gate = OneShotGate()
            imageManager.requestAVAsset(
                forVideo: asset, options: options
            ) { @Sendable avAsset, _, _ in
                guard gate.claim() else { return }
                continuation.resume(returning: UncheckedAsset(value: avAsset))
            }
        }
        // Not a file on disk: a composition or a rendered variant. We did not
        // read the original, so we know nothing about the original.
        guard let urlAsset = delivered.value as? AVURLAsset else { return nil }
        guard var items = try? await urlAsset.load(.metadata) else { return nil }
        // `AVAsset.metadata` is one format — the common one. An iPhone writes
        // its make into the QuickTime metadata keyspace, so every available
        // format is asked. Measured over 911 of his own video originals on the
        // Mac the two readings never disagree, which is the point: this costs
        // nothing and removes a whole class of container-dependent misses.
        if let formats = try? await urlAsset.load(.availableMetadataFormats) {
            for format in formats {
                items += (try? await urlAsset.loadMetadata(for: format)) ?? []
            }
        }
        return items.contains { item in
            let identifier = item.identifier?.rawValue.lowercased() ?? ""
            let commonKey = item.commonKey?.rawValue.lowercased() ?? ""
            return identifier.hasSuffix(".make") || commonKey == "make"
        }
    }

    private func requestCandidate(in context: ImageContext) {
        guard imageContexts[context.token] === context else { return }
        if context.candidateIndex >= context.candidates.count {
            // Every candidate is missing locally. With "Optimize iPhone
            // Storage" that is routine — the original lives in the user's own
            // iCloud — and refusing to fetch it did not avoid a stall, it
            // produced a permanent one: the frame sat on a black spinner
            // forever and survived relaunches, because nothing about the
            // asset changes between launches. A brief spinner while their own
            // photo downloads is the better failure. Only once, and only after
            // local has been exhausted, so the scrolling path is untouched.
            //
            // KEPT WHEN INDEXING WENT LOCAL-ONLY, and the two are not the
            // same case. Indexing is a sweep over the whole roll that nobody
            // asked for asset by asset — thousands of downloads, unbounded in
            // the roll size, to produce thumbnails the user never sees. This
            // is one photograph, at display size, that a person is looking at
            // right now and cannot see. The bound is the reader's thumb, not
            // the library.
            //
            // In practice the local-first index makes this rarer, not more
            // common: the first feed is assembled only from assets that had
            // local pixels at index time, so the frames it ships are by
            // construction the ones this path never needs. What reaches here
            // is an asset iOS evicted AFTER it was scored — which is exactly
            // the case the permanent-spinner bug was about.
            guard !context.allowsNetwork else {
                if imageContexts.removeValue(forKey: context.token) != nil {
                    context.unavailable()
                }
                return
            }
            context.allowsNetwork = true
            context.candidateIndex = 0
        }

        let candidateID = context.candidates[context.candidateIndex]
        guard let asset = fetchAsset(id: candidateID) else {
            context.candidateIndex += 1
            requestCandidate(in: context)
            return
        }

        let options = offlineImageOptions(deliveryMode: .opportunistic)
        options.isNetworkAccessAllowed = context.allowsNetwork
        context.activeRequestID = imageManager.requestImage(
            for: asset,
            targetSize: context.targetSize,
            contentMode: context.contentMode,
            options: options
        ) { [weak self, weak context] image, info in
            let boxedImage = UncheckedImage(value: image)
            let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
            let hasError = info?[PHImageErrorKey] != nil
            Task { @MainActor in
                guard let self, let context,
                      self.imageContexts[context.token] === context,
                      context.candidates[photoSafe: context.candidateIndex] == candidateID,
                      !isCancelled
                else { return }

                if let image = boxedImage.value {
                    context.delivery(
                        ImageDelivery(
                            requestedAssetID: context.requestedAssetID,
                            deliveredAssetID: candidateID,
                            image: image,
                            isDegraded: isDegraded,
                            usedSiblingFallback: candidateID != context.requestedAssetID
                        )
                    )
                    if !isDegraded {
                        // Only the finished frame is kept. A degraded delivery
                        // is the placeholder this cache exists to stop showing
                        // twice, so caching one would be caching the defect.
                        DisplayImageCache.shared.insert(
                            image,
                            assetID: context.requestedAssetID,
                            deliveredAssetID: candidateID,
                            usedSiblingFallback:
                                candidateID != context.requestedAssetID,
                            targetSize: context.targetSize,
                            contentMode: context.contentMode
                        )
                        self.imageContexts.removeValue(forKey: context.token)
                    }
                } else if !isDegraded || hasError {
                    context.candidateIndex += 1
                    self.requestCandidate(in: context)
                }
            }
        }
    }

    nonisolated private func requestSingleImage(
        asset: PHAsset,
        targetSize: CGSize,
        deliveryMode: PHImageRequestOptionsDeliveryMode = .highQualityFormat,
        allowNetwork: Bool = false
    ) async -> UIImage? {
        let options = offlineImageOptions(deliveryMode: deliveryMode)
        options.isNetworkAccessAllowed = allowNetwork
        return await withCheckedContinuation { continuation in
            let gate = OneShotGate()
            imageManager.requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFit,
                options: options
            ) { image, _ in
                guard gate.claim() else { return }
                continuation.resume(returning: UncheckedImage(value: image))
            }
        }.value
    }

    nonisolated private func offlineImageOptions(
        deliveryMode: PHImageRequestOptionsDeliveryMode
    ) -> PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = deliveryMode
        options.resizeMode = .fast
        options.version = .current
        return options
    }

    /// A `PHAsset` handle per local identifier, so drawing a page does not run
    /// a Photos database query per frame.
    ///
    /// `fetchAsset(id:)` is called once for every frame a page displays, and a
    /// six-up templated page therefore ran six synchronous
    /// `PHAsset.fetchAssets(withLocalIdentifiers:)` queries — inside the
    /// hosting view that SwiftUI rebuilds from scratch on every page turn
    /// (`FeedView.PagerPageCell.prepareForReuse`), i.e. while the reader's
    /// thumb is on the glass. 23% of his feed carries such a page, which is
    /// the shape of "sometimes laggy".
    ///
    /// Handles are invalidated wholesale on any library change, which is the
    /// only event that can retire one. A miss falls through to the original
    /// query, so behaviour is unchanged — only repetition is removed.
    private let assetCacheLock = NSLock()
    nonisolated(unsafe) private var cachedAssets: [String: PHAsset] = [:]

    nonisolated private func cachedAsset(id: String) -> PHAsset? {
        assetCacheLock.lock()
        defer { assetCacheLock.unlock() }
        return cachedAssets[id]
    }

    nonisolated private func storeAssets(_ assets: [PHAsset]) {
        guard !assets.isEmpty else { return }
        assetCacheLock.lock()
        defer { assetCacheLock.unlock() }
        for asset in assets { cachedAssets[asset.localIdentifier] = asset }
    }

    nonisolated func invalidateAssetCache() {
        assetCacheLock.lock()
        defer { assetCacheLock.unlock() }
        cachedAssets.removeAll(keepingCapacity: true)
    }

    nonisolated private func fetchAsset(id: String) -> PHAsset? {
        if let cached = cachedAsset(id: id) { return cached }
        let fetched = PHAsset.fetchAssets(
            withLocalIdentifiers: [id], options: nil
        ).firstObject
        if let fetched { storeAssets([fetched]) }
        return fetched
    }

    private func fetchAssets(ids: [String]) -> [PHAsset] {
        // THE HITS ARE ALREADY IN HAND. Both callers are the caching window,
        // which slides by one or two IDs per page turn and then hands the
        // WHOLE window back as a start/stop set — so all but the new edge was
        // fetched moments ago and is sitting in `cachedAssets`. Querying the
        // window wholesale made every page turn pay a `fetchAssets` over ~7
        // identifiers to learn ~1 thing, on the main actor, while his thumb
        // was on the glass. The stop set is worse: those handles are by
        // definition ones we have already held.
        //
        // Both callers pass the result straight to `startCachingImages` /
        // `stopCachingImages` from a `Set`, so ORDER carries no meaning here
        // and serving hits first cannot change behaviour. A miss falls through
        // to the same query it always used.
        var assets: [PHAsset] = []
        assets.reserveCapacity(ids.count)
        var misses: [String] = []
        for id in ids {
            if let cached = cachedAsset(id: id) {
                assets.append(cached)
            } else {
                misses.append(id)
            }
        }
        guard !misses.isEmpty else { return assets }
        let result = PHAsset.fetchAssets(
            withLocalIdentifiers: misses, options: nil
        )
        var fetched: [PHAsset] = []
        fetched.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in fetched.append(asset) }
        // The caching window already batches the neighbourhood the reader is
        // about to enter; keeping those handles is what turns the per-frame
        // query into a hit rather than a miss.
        storeAssets(fetched)
        assets.append(contentsOf: fetched)
        return assets
    }
}

extension PhotoLibraryAdapter: PHPhotoLibraryChangeObserver {
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        // A library change is the one event that can retire a `PHAsset`
        // handle — an edit, a delete, or a narrowed limited selection. Drop
        // them all rather than reason about which; refilling is one batch
        // query on the next caching window.
        invalidateAssetCache()
        // The same argument applies to the pixels: an edited photograph keeps
        // its identifier, so a display image that outlived the edit draws the
        // version the user just replaced.
        DisplayImageCache.shared.purge()
        Task { @MainActor [weak self] in
            self?.changeHandler?(status)
        }
    }
}

private extension Collection {
    subscript(photoSafe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Sharing

/// One PhotoKit request that can be waited for, and stopped.
private final class PhotoRequest<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, any Error>?
    private var requestID: PHImageRequestID?
    private var isOver = false

    func begin(
        _ continuation: CheckedContinuation<Value, any Error>,
        manager: PHImageManager,
        request: () -> PHImageRequestID
    ) {
        lock.lock()
        if isOver {
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.continuation = continuation
        lock.unlock()
        // Outside the lock: PhotoKit may answer before this returns.
        let id = request()
        lock.lock()
        requestID = id
        let cancelledMeanwhile = isOver
        lock.unlock()
        if cancelledMeanwhile { manager.cancelImageRequest(id) }
    }

    func finish(_ result: Result<Value, any Error>) {
        lock.lock()
        isOver = true
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(with: result)
    }

    func cancel(manager: PHImageManager) {
        lock.lock()
        let id = requestID
        lock.unlock()
        finish(.failure(CancellationError()))
        if let id { manager.cancelImageRequest(id) }
    }
}

/// The only full size requests in the app, and the only ones besides the photo
/// on screen that may always use the network: somebody asked for this file.
extension PhotoLibraryAdapter: ShareSource {
    nonisolated func sharedPhoto(
        assetID: String, progress: @escaping ShareSource.Progress
    ) async throws -> Data {
        let options = shareOptions(progress: progress)
        return try await wait(for: assetID) { manager, asset, request in
            manager.requestImageDataAndOrientation(
                for: asset, options: options
            ) { @Sendable data, _, _, info in
                request.finish(Self.outcome(data, info: info))
            }
        }
    }

    nonisolated func sharedClip(
        assetID: String, progress: @escaping ShareSource.Progress
    ) async throws -> SharedClip {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.version = .current
        options.progressHandler = { @Sendable value, _, _, _ in progress(value) }
        return try await wait(for: assetID) { manager, asset, request in
            manager.requestAVAsset(
                forVideo: asset, options: options
            ) { @Sendable video, mix, info in
                request.finish(Self.outcome(
                    video.map { SharedClip(asset: $0, audioMix: mix) },
                    info: info
                ))
            }
        }
    }

    nonisolated func sharedPicture(
        assetID: String, longestSide: Double,
        progress: @escaping ShareSource.Progress
    ) async throws -> CGImage {
        let options = shareOptions(progress: progress)
        options.resizeMode = .exact
        let side = CGFloat(longestSide.rounded(.up))
        return try await wait(for: assetID) { manager, asset, request in
            manager.requestImage(
                for: asset, targetSize: CGSize(width: side, height: side),
                contentMode: .aspectFit, options: options
            ) { @Sendable image, info in
                let result = Self.outcome(image?.uprightCGImage, info: info)
                // Offline, PhotoKit can answer with the small copy it has.
                // That is not this photograph. A clip's poster has no other
                // size, so it is taken as it comes.
                if case let .success(picture) = result, asset.mediaType == .image {
                    let whole = max(asset.pixelWidth, asset.pixelHeight)
                    let wanted = min(side, CGFloat(whole))
                    guard CGFloat(max(picture.width, picture.height))
                        > wanted * 0.9
                    else { return request.finish(.failure(ShareError.inCloud)) }
                }
                request.finish(result)
            }
        }
    }

    nonisolated private func shareOptions(
        progress: @escaping ShareSource.Progress
    ) -> PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.version = .current
        options.progressHandler = { @Sendable value, _, _, _ in progress(value) }
        return options
    }

    nonisolated private func wait<Value: Sendable>(
        for assetID: String,
        start: @escaping (PHImageManager, PHAsset, PhotoRequest<Value>)
            -> PHImageRequestID
    ) async throws -> Value {
        guard let asset = PHAsset.fetchAssets(
            withLocalIdentifiers: [assetID], options: nil
        ).firstObject else { throw ShareError.failed }
        let manager = PHImageManager.default()
        let request = PhotoRequest<Value>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                request.begin(continuation, manager: manager) {
                    start(manager, asset, request)
                }
            }
        } onCancel: {
            request.cancel(manager: manager)
        }
    }

    nonisolated private static func outcome<Value: Sendable>(
        _ value: Value?, info: [AnyHashable: Any]?
    ) -> Result<Value, any Error> {
        if (info?[PHImageCancelledKey] as? Bool) == true {
            return .failure(CancellationError())
        }
        let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
        if let value, !isDegraded { return .success(value) }
        let error = info?[PHImageErrorKey] as? NSError
        let isRemote = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
        return .failure(
            isRemote || error.map(Self.isAboutTheNetwork) == true
                ? ShareError.inCloud : ShareError.failed
        )
    }

    nonisolated private static func isAboutTheNetwork(_ error: NSError) -> Bool {
        if error.domain == PHPhotosErrorDomain {
            return [
                PHPhotosError.networkAccessRequired.rawValue,
                PHPhotosError.networkError.rawValue,
            ].contains(error.code)
        }
        if error.domain == NSURLErrorDomain || error.domain.contains("Cloud")
            || error.domain.hasPrefix("CK") { return true }
        return (error.userInfo[NSUnderlyingErrorKey] as? NSError)
            .map(isAboutTheNetwork) ?? false
    }
}

private extension UIImage {
    /// PhotoKit usually bakes the rotation in, but does not promise to.
    var uprightCGImage: CGImage? {
        guard imageOrientation != .up else { return cgImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.preferredRange = .extended
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(at: .zero)
        }.cgImage
    }
}
