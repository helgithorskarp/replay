// SIMULATOR MIRROR ONLY — see `simmirror.py`. A drop-in for
// `PhotoLibraryAdapter` whose photo library is a folder on the Mac: the asset
// records out of a persisted index, and one JPEG per asset. The app above this
// file is the shipping app, unedited.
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

private struct FolderIndex: Decodable {
    let assets: [AssetRecord]
}

@MainActor
final class PhotoLibraryAdapter: NSObject {
    typealias ImageDeliveryHandler = @MainActor (ImageDelivery) -> Void

    nonisolated static let folder = URL(fileURLWithPath: "__REPLAY_LIBRARY__")

    nonisolated private static let records: [AssetRecord] = {
        guard let data = try? Data(
            contentsOf: folder.appendingPathComponent("index.json")
        ), let index = try? JSONDecoder().decode(FolderIndex.self, from: data)
        else { return [] }
        return index.assets
    }()

    private var pending: Set<UUID> = []
    private var siblingFallbacks: [String: [String]] = [:]

    /// `REPLAY_ACCESS=ask|denied|limited` walks the permission screens.
    nonisolated private static let access =
        ProcessInfo.processInfo.environment["REPLAY_ACCESS"] ?? ""
    private var hasAsked = false

    var authorizationStatus: PHAuthorizationStatus {
        switch Self.access {
        case "ask" where !hasAsked: .notDetermined
        case "denied": .denied
        case "limited": .limited
        default: .authorized
        }
    }

    func registerForChangesIfPermitted() {}
    func observeChanges(_ handler: @escaping @MainActor (PHAuthorizationStatus) -> Void) {}
    func requestAuthorization() async -> PHAuthorizationStatus {
        hasAsked = true
        return authorizationStatus
    }
    func presentLimitedLibraryPicker(from viewController: UIViewController) {}
    nonisolated var visibleAssetCount: Int { Self.records.count }
    func setSiblingFallbacks(_ siblings: [String: [String]]) {
        siblingFallbacks = siblings
    }
    nonisolated func fetchMetadata() async -> [AssetRecord] { Self.records }

    nonisolated private static func image(
        for assetID: String, longestSide: CGFloat
    ) -> CGImage? {
        let name = assetID.split(separator: "/").first.map(String.init) ?? assetID
        let url = folder.appendingPathComponent("frames/\(name).jpg")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide
        ] as CFDictionary)
    }

    @discardableResult
    func requestDisplayImage(
        assetID: String,
        targetSize: CGSize,
        contentMode: PHImageContentMode = .aspectFit,
        delivery: @escaping ImageDeliveryHandler,
        unavailable: @escaping @MainActor () -> Void
    ) -> UUID {
        let token = UUID()
        pending.insert(token)
        if let cached = DisplayImageCache.shared.entry(
            assetID: assetID, targetSize: targetSize, contentMode: contentMode
        ) {
            Task { @MainActor in
                delivery(ImageDelivery(
                    requestedAssetID: assetID,
                    deliveredAssetID: cached.deliveredAssetID,
                    image: cached.image,
                    isDegraded: false,
                    usedSiblingFallback: cached.usedSiblingFallback
                ))
            }
            return token
        }
        let candidates = [assetID]
            + (siblingFallbacks[assetID] ?? []).filter { $0 != assetID }
        let longest = max(targetSize.width, targetSize.height)
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) {
                () -> (String, UIImage)? in
                for id in candidates {
                    if let image = Self.image(for: id, longestSide: longest) {
                        return (id, UIImage(cgImage: image))
                    }
                }
                return nil
            }.value
            guard let self, self.pending.remove(token) != nil else { return }
            guard let (id, image) = found else { return unavailable() }
            DisplayImageCache.shared.insert(
                image, assetID: assetID, deliveredAssetID: id,
                usedSiblingFallback: id != assetID,
                targetSize: targetSize, contentMode: contentMode
            )
            delivery(ImageDelivery(
                requestedAssetID: assetID, deliveredAssetID: id, image: image,
                isDegraded: false, usedSiblingFallback: id != assetID
            ))
        }
        return token
    }

    func cancelImageRequest(_ token: UUID?) {
        if let token { pending.remove(token) }
    }
    func updateCachingWindow(
        orderedAssetIDs: [String], currentIndex: Int,
        targetSize: CGSize, direction: ScrollDirection
    ) {}
    func stopAllCaching() {}

    nonisolated func localCGImage(
        assetID: String, siblingIDs: [String] = [],
        longestSide: CGFloat = 512, allowNetwork: Bool = false
    ) async -> (deliveredAssetID: String, image: CGImage)? {
        for id in [assetID] + siblingIDs {
            if let image = Self.image(for: id, longestSide: longestSide) {
                return (id, image)
            }
        }
        return nil
    }
    nonisolated func localHighResolutionCGImage(
        assetID: String, longestSide: CGFloat
    ) async -> CGImage? {
        Self.image(for: assetID, longestSide: longestSide)
    }
    nonisolated func localAVAsset(
        assetID: String, allowNetwork: Bool = false
    ) async -> AVAsset? {
        // `frames/<asset uuid>.mov` beside the poster, for a library whose
        // clips should move.
        let name = assetID.split(separator: "/").first.map(String.init) ?? assetID
        let clip = Self.folder.appendingPathComponent("frames/\(name).mov")
        return FileManager.default.fileExists(atPath: clip.path)
            ? AVURLAsset(url: clip) : nil
    }
    nonisolated func provenanceProbe(
        assetID: String
    ) async -> (hasMake: Bool?, savedFromWeb: Bool?) { (nil, nil) }
    nonisolated func hasCameraMake(assetID: String) async -> Bool? { nil }
    nonisolated func videoHasCameraMake(assetID: String) async -> Bool? { nil }
    nonisolated func invalidateAssetCache() {}
}
