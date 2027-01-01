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

private struct UncheckedImage: @unchecked Sendable {
    let value: UIImage?
}

private struct UncheckedAsset: @unchecked Sendable {
    let value: AVAsset
}

private struct UncheckedLivePhoto: @unchecked Sendable {
    let value: PHLivePhoto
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
        let mayUseNetwork: Bool

        init(
            token: UUID,
            requestedAssetID: String,
            candidates: [String],
            targetSize: CGSize,
            contentMode: PHImageContentMode,
            mayUseNetwork: Bool,
            delivery: @escaping ImageDeliveryHandler,
            unavailable: @escaping @MainActor () -> Void
        ) {
            self.mayUseNetwork = mayUseNetwork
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
    // Built on first use: constructing a caching image manager is a use of the
    // photo library, and doing it at init raises the system permission alert at
    // launch, over the screen that explains the request.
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
    /// What is being fetched ahead of the reader. See `keepReady`.
    var readyRequests: [ReadyKey: UUID] = [:]
    /// Told at every rest on a page: `AppModel.keepReady` sets this then.
    var readyKeys: Set<ReadyKey> = [] {
        didSet { liveStage.look() }
    }
    /// The Live Photo in front of the reader.
    let liveStage = LiveStage()
    private var siblingFallbacks: [String: [String]] = [:]
    private var changeHandler: (@MainActor (PHAuthorizationStatus) -> Void)?

    /// Registering a change observer is itself a use of the photo library: while
    /// authorization is `.notDetermined` it raises the permission alert at once,
    /// over the screen that explains the request. So registration waits until
    /// access has been decided.
    private var isRegisteredForChanges = false

    override init() {
        super.init()
        liveStage.fetch = { [weak self] in await self?.livePhoto(assetID: $0, pixels: $1) }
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

    /// For tests: what somebody has answered, or that nobody has asked yet.
    var pretendedStatus: PHAuthorizationStatus?

    var authorizationStatus: PHAuthorizationStatus {
        pretendedStatus ?? PHPhotoLibrary.authorizationStatus(for: .readWrite)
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

    func presentLimitedLibraryPicker(
        from viewController: UIViewController,
        whenDone: @escaping @MainActor () -> Void
    ) {
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(
            from: viewController
        ) { _ in
            Task { @MainActor in whenDone() }
        }
    }

    /// Every photograph and video in reach, by identifier. The same assets
    /// `fetchMetadata` reports, without reading anything else about them.
    nonisolated func assetIdentifiers() async -> Set<String> {
        await Task.detached(priority: .utility) {
            Self.identifiers(in: PHAsset.fetchAssets(with: PHFetchOptions()))
        }.value
    }

    /// Those with a heart in Photos.
    nonisolated func hearts() async -> Set<String> {
        await Task.detached(priority: .utility) {
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "favorite == YES")
            return Self.identifiers(in: PHAsset.fetchAssets(with: options))
        }.value
    }

    /// Which of these still exist.
    nonisolated func present(among ids: Set<String>) async -> Set<String> {
        await Task.detached(priority: .userInitiated) {
            Self.identifiers(in: PHAsset.fetchAssets(
                withLocalIdentifiers: Array(ids), options: nil
            ))
        }.value
    }

    nonisolated private static func identifiers(
        in result: PHFetchResult<PHAsset>
    ) -> Set<String> {
        var ids = Set<String>(minimumCapacity: result.count)
        result.enumerateObjects { asset, _, _ in
            guard asset.mediaType == .image || asset.mediaType == .video
            else { return }
            ids.insert(asset.localIdentifier)
        }
        return ids
    }

    /// How many assets this app can see, without reading any of them.
    /// `PHFetchResult.count` is answered from the Photos index, so it is cheap
    /// enough for the grant path: a cancelled limited-access chooser still returns
    /// `.limited`, and only a count of zero tells that apart from a selection.
    nonisolated var visibleAssetCount: Int {
        PHAsset.fetchAssets(with: PHFetchOptions()).count
    }

    func setSiblingFallbacks(_ siblings: [String: [String]]) {
        siblingFallbacks = siblings
    }

    /// A single metadata pass never requests image data and remains useful for
    /// limited libraries and libraries with no location metadata.
    ///
    /// - Parameter date: only those that were changed since, in whatever way.
    nonisolated func fetchMetadata(changedSince date: Date? = nil) async -> [AssetRecord] {
        await Task.detached(priority: .userInitiated) {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            options.predicate = date.map {
                NSPredicate(format: "modificationDate > %@", $0 as NSDate)
            }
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
                // Whether a still was saved from the web is not asked here: that costs a
                // `PHAssetResource.assetResources` call per photo, too slow for a launch.
                // `provenanceProbe` asks when each photo is scored, and it resolves before
                // the asset's signals are written, so nothing sees signals without it.
                if asset.sourceType.contains(.typeCloudShared) {
                    sourceHints.insert(.shared)
                }
                if asset.sourceType.contains(.typeiTunesSynced) {
                    sourceHints.insert(.imported)
                }

                let coordinate = asset.location.map {
                    Coordinate(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)
                }
                var record = AssetRecord(
                    stableID: asset.localIdentifier,
                    creationDate: asset.creationDate ?? asset.modificationDate ?? .distantPast,
                    coordinate: coordinate,
                    timeZoneIdentifier: coordinate.map(CoreTimeZoneResolver.identifier(for:)),
                    mediaType: mediaType,
                    duration: asset.duration,
                    pixelWidth: asset.pixelWidth,
                    pixelHeight: asset.pixelHeight,
                    isFavorite: asset.isFavorite,
                    isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot),
                    burstID: asset.representsBurst ? asset.burstIdentifier : nil,
                    sourceHints: sourceHints
                )
                // That it was edited comes with the list. By whom, Photos looks up one by one,
                // so only those are asked of which it could mean something.
                if coordinate == nil, !record.isScreenshot, asset.hasAdjustments,
                   ProvenanceVerdict.isOfAChatApp(asset.adjustmentFormatIdentifier) {
                    record.wasEditedInAChatApp = true
                }
                records.append(record)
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
        mayUseNetwork: Bool = true,
        delivery: @escaping ImageDeliveryHandler,
        unavailable: @escaping @MainActor () -> Void
    ) -> UUID {
        let token = UUID()
        // The cache is asked first, so a photograph seen a moment ago does not go
        // through Photos again and show spinner, blur, then sharp. A hit is a full
        // delivery: same handler, never degraded, with the sibling verdict the pixels
        // were fetched under. No request is started, so cancelling its token does
        // nothing.
        if let cached = DisplayImageCache.shared.entry(
            assetID: assetID, targetSize: targetSize, contentMode: contentMode
        ) {
            // Delivered on the next main-actor turn, not inside this call. Every other
            // delivery is asynchronous, and handlers compare a `@State` generation the
            // caller set just before; SwiftUI may not have published it yet, and a hit
            // dropped for that reason would leave a spinner with no request behind it.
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
            mayUseNetwork: mayUseNetwork,
            delivery: delivery,
            unavailable: unavailable
        )
        imageContexts[token] = context
        requestCandidate(in: context)
        return token
    }

    /// Whether a page is already waiting for these pixels.
    func isFetching(_ assetID: String, size: CGSize) -> Bool {
        imageContexts.values.contains {
            $0.requestedAssetID == assetID && $0.targetSize == size
        }
    }

    func cancelImageRequest(_ token: UUID?) {
        guard let token, let context = imageContexts.removeValue(forKey: token) else { return }
        if let requestID = context.activeRequestID {
            imageManager.cancelImageRequest(requestID)
        }
    }

    /// The pixels Vision judges a photograph by, or the poster of a clip: out of
    /// what is on this phone, asked for in every way there is (`PictureLadder`), and
    /// from the reader's own iCloud only when the caller allows it. Nil is a picture
    /// that has to wait. Runs off the main actor: indexing must not contend with
    /// scrolling for main-thread time.
    nonisolated func pictureToJudge(
        assetID: String, longestSide: CGFloat = 512, allowNetwork: Bool
    ) async -> PictureLadder.Found? {
        guard !Task.isCancelled, let asset = fetchAsset(id: assetID) else { return nil }
        return await PictureLadder(own: max(asset.pixelWidth, asset.pixelHeight))
            .climb(mayUseNetwork: allowNetwork) { way in
                await answer(
                    way, about: asset, size: Self.size(of: asset, longestSide: longestSide)
                )
            }
    }

    /// The same, for whoever does not mind if it is only a small copy.
    nonisolated func localCGImage(
        assetID: String, longestSide: CGFloat = 512
    ) async -> CGImage? {
        await pictureToJudge(
            assetID: assetID, longestSide: longestSide, allowNetwork: false
        )?.picture
    }

    /// The photograph's own shape, this long at most.
    nonisolated private static func size(of asset: PHAsset, longestSide: CGFloat) -> CGSize {
        let ratio = max(1, CGFloat(max(asset.pixelWidth, asset.pixelHeight)) / longestSide)
        return CGSize(
            width: max(1, CGFloat(asset.pixelWidth) / ratio),
            height: max(1, CGFloat(asset.pixelHeight) / ratio)
        )
    }

    /// A photograph as large as words are read off it: the one on this phone, or else
    /// out of the reader's own iCloud when the caller allows it.
    ///
    /// Nil means "ask again when it can be had" and not "nothing is written here". The
    /// small copy is never the answer.
    nonisolated func readablePicture(
        assetID: String, longestSide: CGFloat, allowNetwork: Bool
    ) async -> ReadablePicture? {
        guard let asset = fetchAsset(id: assetID) else { return nil }
        for way in allowNetwork ? [PictureWay.local, .network] : [.local] {
            let start = ContinuousClock.now
            guard let image = await answer(
                way, about: asset, size: Self.size(of: asset, longestSide: longestSide)
            ).value, ReadablePicture.isEnough(
                max(image.width, image.height),
                of: max(asset.pixelWidth, asset.pixelHeight), wanted: longestSide
            ) else {
                if Task.isCancelled { return nil }
                continue
            }
            // Counters of their own, so that reading can be priced apart from the rest
            // of indexing, and what it fetches apart from what is here.
            await StageProfiler.shared.record(
                way == .local ? "fetch.text" : "fetch.text.network",
                duration: start.duration(to: .now), itemCount: 1
            )
            return ReadablePicture(image: image, wasFetched: way == .network)
        }
        return nil
    }

    nonisolated func localAVAsset(
        assetID: String,
        allowNetwork: Bool = false
    ) async -> AVAsset? {
        guard let asset = fetchAsset(id: assetID), asset.mediaType == .video else { return nil }
        let options = PHVideoRequestOptions()
        // Without the network an offloaded video cannot be scored. The caller says
        // whether this request may download it. A film on the phone comes as it is,
        // whatever is asked for. Out of iCloud this one has 720 lines, which is
        // enough to read and to be watched, and the fast one only 360.
        options.isNetworkAccessAllowed = allowNetwork
        options.deliveryMode = allowNetwork ? .mediumQualityFormat : .fastFormat
        options.version = .current

        let manager = imageManager
        return await LibraryRequest<UncheckedAsset>.ask(
            patience: .seconds(10), atMost: allowNetwork ? .seconds(60) : nil
        ) { hear in
            if allowNetwork {
                options.progressHandler = { @Sendable _, _, _, _ in hear(.isOnItsWay) }
            }
            // PhotoKit invokes this handler on an arbitrary queue. Spelling
            // `@Sendable` prevents Swift 6 from inheriting this adapter's
            // MainActor isolation and trapping before the callback body runs.
            let id = manager.requestAVAsset(
                forVideo: asset, options: options
            ) { @Sendable film, _, info in
                if !allowNetwork { Self.note(assetID, came: film != nil, info: info) }
                hear(.init(value: film.map(UncheckedAsset.init), isLast: true))
            }
            return { manager.cancelImageRequest(id) }
        }.value?.value
    }

    /// A Live Photo with the half that moves, if both halves are on this iPhone. It is
    /// never worth a download, and one that lost its motion in an edit has none.
    nonisolated func livePhoto(assetID: String, pixels: CGSize) async -> PHLivePhoto? {
        guard let asset = fetchAsset(id: assetID), asset.playbackStyle == .livePhoto
        else { return nil }
        let options = PHLivePhotoRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.version = .current
        let manager = imageManager
        return await LibraryRequest<UncheckedLivePhoto>.ask(patience: .seconds(5)) { hear in
            let id = manager.requestLivePhoto(
                for: asset, targetSize: pixels, contentMode: .aspectFit, options: options
            ) { @Sendable moment, info in
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                // A degraded one is a still.
                hear(.init(
                    value: isDegraded ? nil : moment.map(UncheckedLivePhoto.init),
                    isLast: !isDegraded
                ))
            }
            return { manager.cancelImageRequest(id) }
        }.value?.value
    }

    /// Both provenance facts from one `assetResources` call: the camera make
    /// (needs file bytes, so nil for an original that is in iCloud and may not be
    /// fetched) and whether the still was
    /// saved from the web (needs only the resource's type, which the Photos
    /// database always knows). A JPEG with no camera make is the usual mark of a
    /// saved picture that the file-type rule misses.
    ///
    /// A nil make means "could not tell here", never "absent": `CameraHeaderPrior`
    /// estimates it from provenance, and rules that reject on a missing header
    /// keep reading nil. A wrong `false` costs far more than a nil.
    ///
    /// Reading the header takes tens of milliseconds per original, so a caller
    /// somebody is waiting for can ask for the cheap half alone.
    ///
    /// - Parameter mayFetch: whether a photograph's file may come out of iCloud for it.
    ///   Never a film's: those are large, and name their camera at the end.
    nonisolated func provenanceProbe(
        assetID: String, readingHeader: Bool = true, mayFetch: Bool = false
    ) async -> FileOrigin {
        guard let asset = fetchAsset(id: assetID) else { return (nil, nil, nil) }
        if asset.mediaType == .video {
            guard readingHeader else { return (nil, nil, nil) }
            let make = await videoHasCameraMake(assetID: assetID)
            // A clip carries no mark. A plain one keeps its camera and its
            // date, and is known as the clip it is a copy of. Slow motion has
            // to be rendered, which loses both, and leaves only the name.
            let name = PHAssetResource.assetResources(for: asset)
                .first { $0.type == .video }?.originalFilename ?? ""
            let isOurs = make == false && ReplayMark.isNamed(name)
            return (make, isOurs ? .madeByReplay : nil, nil)
        }
        guard asset.mediaType == .image else { return (nil, nil, nil) }
        let resources = PHAssetResource.assetResources(for: asset)
        // Cameras never write PNG, WebP, GIF or BMP stills. Screenshots and Live
        // Photos are exempt.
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
        guard readingHeader else { return (nil, origin, nil) }
        let header = await stillHeader(resources, mayFetch: mayFetch)
        let name = resources.first { $0.type == .photo }?.originalFilename ?? ""
        if header?.madeByReplay == true
            || header?.hasMake == false && ReplayMark.isNamed(name) {
            origin = .madeByReplay
        }
        return (header?.hasMake, origin, header?.clock)
    }

    /// What the head of a still's file says about who made it.
    struct StillHeader: Sendable {
        var hasMake = false
        var madeByReplay = false
        /// The clock it was taken by, which a camera without a place writes too.
        var clock: Int?
    }

    /// Out of iCloud the whole file has to come for it: iOS hands over nothing before it
    /// has made all of it available. So only small ones are asked for
    /// (`AppModel.wantsItsCamera`), and nobody waits long.
    nonisolated private func stillHeader(
        _ resources: [PHAssetResource], mayFetch: Bool
    ) async -> StillHeader? {
        guard let resource = resources
            .first(where: { $0.type == .photo }) else { return nil }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = mayFetch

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
                let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
                return StillHeader(
                    hasMake: make?.isEmpty == false,
                    madeByReplay: ReplayMark.isPresent(in: properties),
                    clock: exif.flatMap(HeaderClock.minutes(exif:))
                )
            }
        }

        return await LibraryRequest<StillHeader>.ask(patience: .seconds(4)) { hear in
            let reader = HeadReader { hear(.init(value: $0, isLast: true)) }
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
            return { manager.cancelDataRequest(requestID) }
        }.value
    }

    /// The video half of `provenanceProbe`. It asks for the original at high
    /// quality, strictly local, and answers only for a real file: `.fastFormat`
    /// may return a transcode and `.current` returns the edit, and either can lose
    /// the QuickTime make, which would read as a confident `false`. A rendition's
    /// silence is not evidence about the original.
    nonisolated func videoHasCameraMake(assetID: String) async -> Bool? {
        guard let asset = fetchAsset(id: assetID), asset.mediaType == .video
        else { return nil }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.version = .original

        let manager = imageManager
        let delivered = await LibraryRequest<UncheckedAsset>.ask(patience: .seconds(10)) { hear in
            let id = manager.requestAVAsset(
                forVideo: asset, options: options
            ) { @Sendable film, _, _ in
                hear(.init(value: film.map(UncheckedAsset.init), isLast: true))
            }
            return { manager.cancelImageRequest(id) }
        }
        // Not a file on disk: a composition or a rendered variant. We did not
        // read the original, so we know nothing about the original.
        guard let urlAsset = delivered.value?.value as? AVURLAsset else { return nil }
        guard var items = try? await urlAsset.load(.metadata) else { return nil }
        // `AVAsset.metadata` is one format, the common one. An iPhone writes its
        // make into the QuickTime metadata keyspace, so every available format is
        // asked.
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
            // Every candidate is missing locally. With "Optimize iPhone Storage" that
            // is routine, and without a fetch the frame would sit on a spinner for good.
            // So the list is walked once more with the network allowed.
            //
            // This differs from indexing, which sweeps the whole library: here a person
            // is looking at one photograph, at display size, and cannot see it.
            guard context.mayUseNetwork, !context.allowsNetwork else {
                if imageContexts.removeValue(forKey: context.token) != nil {
                    context.unavailable()
                }
                return
            }
            context.allowsNetwork = true
            context.candidateIndex = 0
            Task {
                await showTheCopy(in: context)
                requestCandidate(in: context)
            }
            return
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
                        // Only the finished frame is cached; a degraded delivery is a placeholder.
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

    /// The small copy the phone keeps of a photograph that is in iCloud, until a
    /// better picture has come. On a train that may be never, and it is soft on a
    /// whole page, but it is the photograph. PhotoKit does not offer it by itself: asked
    /// for a page, it says that the photograph is in iCloud and nothing more.
    private func showTheCopy(in context: ImageContext) async {
        guard let copy = await displayImage(
            .small, assetID: context.requestedAssetID, size: context.targetSize,
            // Somebody is looking at the page, so it is there at once or not at all.
            patience: .milliseconds(500)
        ), imageContexts[context.token] === context else { return }
        context.delivery(ImageDelivery(
            requestedAssetID: context.requestedAssetID,
            deliveredAssetID: context.requestedAssetID,
            image: copy, isDegraded: true, usedSiblingFallback: false
        ))
    }

    /// The finished picture as a page draws it, if it is on this iPhone.
    nonisolated func localDisplayImage(assetID: String, size: CGSize) async -> UIImage? {
        await displayImage(
            .local, assetID: assetID, size: size, patience: PictureWay.local.patience
        )
    }

    nonisolated private func displayImage(
        _ way: PictureWay, assetID: String, size: CGSize, patience: Duration
    ) async -> UIImage? {
        guard let asset = fetchAsset(id: assetID) else { return nil }
        return await LibraryRequest<UncheckedImage>.ask(patience: patience) { hear in
            ask(way, about: asset, size: size, hear) { UncheckedImage(value: $0) }
        }.value?.value
    }

    /// What PhotoKit has to say about a picture in one of the ways there are to ask,
    /// up to its last word.
    ///
    /// - Parameter size: how large the picture is wanted. A `way` can ask for less.
    nonisolated private func answer(
        _ way: PictureWay, about asset: PHAsset, size: CGSize
    ) async -> LibraryRequest<CGImage>.Outcome {
        let heard = await LibraryRequest<CGImage>.largest(
            patience: way.patience, atMost: way.atMost,
            of: max(asset.pixelWidth, asset.pixelHeight)
        ) { hear in
            ask(way, about: asset, size: size, hear) { $0.uprightCGImage }
        }
        if way == .local, asset.mediaType != .video, heard.gaveUp, heard.value == nil {
            UnopenedFiles.shared.note(asset.localIdentifier, came: false, reason: .failed)
        }
        return heard
    }

    /// What PhotoKit says about an original on this phone, besides handing it over.
    nonisolated private static func note(_ id: String, came: Bool, info: [AnyHashable: Any]?) {
        guard (info?[PHImageCancelledKey] as? Bool) != true else { return }
        let error = info?[PHImageErrorKey] as? NSError
        let isInICloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
        UnopenedFiles.shared.note(id, came: came, reason: error == nil && !isInICloud
            ? nil : ShareError(nothingCame: error, isInICloud: isInICloud))
    }

    /// Puts one question to PhotoKit, and returns how to take it back.
    nonisolated private func ask<Value>(
        _ way: PictureWay, about asset: PHAsset, size: CGSize,
        _ hear: @escaping @Sendable (LibraryRequest<Value>.Answer) -> Void,
        as value: @escaping @Sendable (UIImage) -> Value?
    ) -> @Sendable () -> Void {
        let wanted = max(size.width, size.height)
        let scale = wanted > 0 ? way.side(of: wanted) / wanted : 1
        let options = offlineImageOptions(deliveryMode: way.deliveryMode)
        options.resizeMode = way.resizeMode
        options.isNetworkAccessAllowed = way == .network
        if way == .network {
            options.progressHandler = { @Sendable _, _, _, _ in hear(.isOnItsWay) }
        }
        // Only this mode goes on after a picture that is not the best there is.
        let goesOn = way.deliveryMode == .opportunistic
        let manager = imageManager
        // The poster of a clip says nothing about its film.
        let assetID = way == .local && asset.mediaType != .video ? asset.localIdentifier : nil
        let id = manager.requestImage(
            for: asset,
            targetSize: CGSize(width: size.width * scale, height: size.height * scale),
            contentMode: .aspectFit,
            options: options
        ) { @Sendable image, info in
            if let assetID { Self.note(assetID, came: image != nil, info: info) }
            let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
            hear(.init(
                value: image.flatMap(value),
                isLast: !goesOn || !isDegraded || isCancelled
                    || info?[PHImageErrorKey] != nil
            ))
        }
        return { manager.cancelImageRequest(id) }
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

    /// A `PHAsset` handle per local identifier, so drawing a page does not run a
    /// Photos database query per frame while the reader is scrolling.
    ///
    /// A library change is the only event that can retire a handle (`handlesUnchanged`).
    /// A miss falls through to the query.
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
        // A reader works a few posts at a time. Starting again after a few hundred
        // costs one query and keeps a long scroll from holding the whole library.
        if cachedAssets.count + assets.count > 600 { cachedAssets.removeAll(keepingCapacity: true) }
        for asset in assets { cachedAssets[asset.localIdentifier] = asset }
    }

    nonisolated func invalidateAssetCache() {
        assetCacheLock.lock()
        defer { assetCacheLock.unlock() }
        cachedAssets.removeAll(keepingCapacity: true)
    }

    /// Which of these photographs are what they were before the change. The others get
    /// their new handle, or none if they are gone.
    nonisolated private func handlesUnchanged(by change: PHChange) -> Set<String> {
        assetCacheLock.lock()
        let handles = cachedAssets
        assetCacheLock.unlock()
        var unchanged = Set(handles.keys)
        for (id, asset) in handles {
            guard let details = change.changeDetails(for: asset) else { continue }
            let now = details.objectWasDeleted ? nil : details.objectAfterChanges
            if now == nil || details.assetContentChanged { unchanged.remove(id) }
            assetCacheLock.lock()
            cachedAssets[id] = now
            assetCacheLock.unlock()
        }
        return unchanged
    }

    nonisolated private func fetchAsset(id: String) -> PHAsset? {
        if let cached = cachedAsset(id: id) { return cached }
        let fetched = PHAsset.fetchAssets(
            withLocalIdentifiers: [id], options: nil
        ).firstObject
        if let fetched { storeAssets([fetched]) }
        return fetched
    }

    /// Looks these up in one query, away from the main thread, so that asking
    /// for their pixels does not cost it a query apiece.
    nonisolated func warmHandles(_ ids: [String]) async {
        let missing = ids.filter { cachedAsset(id: $0) == nil }
        guard !missing.isEmpty else { return }
        await Task.detached(priority: .userInitiated) { [self] in
            let result = PHAsset.fetchAssets(withLocalIdentifiers: missing, options: nil)
            var found: [PHAsset] = []
            result.enumerateObjects { asset, _, _ in found.append(asset) }
            storeAssets(found)
        }.value
    }
}

extension PhotoLibraryAdapter: PHPhotoLibraryChangeObserver {
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        // Most changes are a favourite, an album or a download of our own, and what was
        // fetched ahead of the reader stays. A selection that was narrowed names nothing
        // that left it, so there everything goes.
        if status == .authorized {
            DisplayImageCache.shared.keep(only: handlesUnchanged(by: changeInstance))
        } else {
            invalidateAssetCache()
            DisplayImageCache.shared.purge()
        }
        Task { @MainActor [weak self] in
            self?.changeHandler?(status)
        }
    }
}

private extension PictureWay {
    var deliveryMode: PHImageRequestOptionsDeliveryMode {
        switch self {
        case .local, .network: .highQualityFormat
        case .preview, .small: .opportunistic
        case .thumb, .grid: .fastFormat
        }
    }

    /// A small one is taken as it is kept, which may be larger than it was asked for.
    var resizeMode: PHImageRequestOptionsResizeMode {
        switch self {
        case .small, .grid: .none
        case .local, .preview, .thumb, .network: .fast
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
        ).firstObject else { throw ShareError.gone }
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
        return .failure(ShareError(
            nothingCame: info?[PHImageErrorKey] as? NSError,
            isInICloud: (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
        ))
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
