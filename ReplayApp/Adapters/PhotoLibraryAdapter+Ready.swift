import UIKit

/// A photograph being fetched ahead of the reader, and the size it is for.
struct ReadyKey: Hashable {
    let assetID: String
    let width: Int
    let height: Int

    init(assetID: String, size: CGSize) {
        self.assetID = assetID
        width = Int(size.width.rounded())
        height = Int(size.height.rounded())
    }
}

extension PhotoLibraryAdapter {
    /// Fetches these ahead of the reader, in this order, and gives up on
    /// whatever was being fetched and is no longer wanted.
    ///
    /// They take the same road as a photograph on screen and land in the same
    /// cache under the same size, so the page that draws them finds them there.
    /// One that is in iCloud comes over Wi-Fi only: nobody has asked for its page yet.
    func keepReady(_ wanted: [(assetID: String, size: CGSize)]) {
        let keys = Set(wanted.map { ReadyKey(assetID: $0.assetID, size: $0.size) })
        for (key, token) in readyRequests where !keys.contains(key) {
            cancelImageRequest(token)
            readyRequests.removeValue(forKey: key)
        }
        readyKeys = keys
        Task {
            await warmHandles(wanted.map(\.assetID))
            startFetchingAhead(wanted)
        }
    }

    private func startFetchingAhead(_ wanted: [(assetID: String, size: CGSize)]) {
        let isOnWiFi = DeferredFetchGate.shared.lastKnownReading.hasUnmeteredNetwork
        for (assetID, size) in wanted {
            let key = ReadyKey(assetID: assetID, size: size)
            // The reader may have moved on while the photographs were looked up.
            guard readyKeys.contains(key), readyRequests[key] == nil,
                  !isFetching(assetID, size: size),
                  DisplayImageCache.shared.entry(
                      assetID: assetID, targetSize: size, contentMode: .aspectFit
                  ) == nil
            else { continue }
            readyRequests[key] = requestDisplayImage(
                assetID: assetID,
                targetSize: size,
                mayUseNetwork: isOnWiFi
            ) { [weak self] delivery in
                guard !delivery.isDegraded else { return }
                self?.readyRequests.removeValue(forKey: key)
                // Unpacked here and not in the frame that first draws it.
                Task {
                    guard let ready = await delivery.image.byPreparingForDisplay()
                    else { return }
                    DisplayImageCache.shared.insert(
                        ready,
                        assetID: assetID,
                        deliveredAssetID: delivery.deliveredAssetID,
                        usedSiblingFallback: delivery.usedSiblingFallback,
                        targetSize: size,
                        contentMode: .aspectFit
                    )
                }
            } unavailable: { [weak self] in
                self?.readyRequests.removeValue(forKey: key)
            }
        }
    }

    func stopFetchingAhead() { keepReady([]) }

    /// The same for the first page of a launch, without the main actor: it is
    /// reading the index and laying out the feed meanwhile.
    nonisolated func fetchForThePage(_ wanted: [(assetID: String, size: CGSize)]) {
        for (assetID, size) in wanted {
            Task.detached(priority: .userInitiated) {
                guard DisplayImageCache.shared.entry(
                    assetID: assetID, targetSize: size, contentMode: .aspectFit
                ) == nil,
                    let image = await self.localDisplayImage(assetID: assetID, size: size),
                    let ready = await image.byPreparingForDisplay()
                else { return }
                DisplayImageCache.shared.insert(
                    ready, assetID: assetID, deliveredAssetID: assetID,
                    usedSiblingFallback: false, targetSize: size, contentMode: .aspectFit
                )
            }
        }
    }
}
