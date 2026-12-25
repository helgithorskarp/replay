import Foundation
import ReplayCore

/// The print and the grey plate of every photograph, in memory only while a
/// feed is made from them.
///
/// Five kilobytes a photograph is three hundred megabytes for sixty thousand,
/// and an app that holds that while it is away is the first one the system
/// ends. The files beside the index have it all, and a rebuild asks again.
extension AppModel {
    /// Everything there is, read once however many ask.
    func loadPrints() async {
        if embeddingLoad == nil {
            let wanted = Set(persisted.assets.map(\.stableID))
            embeddingLoad = Task { [persistence] in
                let sidecar = await persistence.loadEmbeddings(wanted: wanted)
                fullEmbeddings = sidecar.vectors
                embeddingsCouldNotBeRead = sidecar.couldNotBeRead
                plates = await persistence.loadPlates(wanted: wanted)
            }
        }
        await embeddingLoad?.value
    }

    /// Between rebuilds only the pages ask, and only about clips that may be
    /// two takes of one moment.
    private var clipsThePagesCompare: Set<String> {
        persisted.feedState.queue.reduce(into: []) { ids, post in
            let clips = post.orderedAssetIDs.filter {
                assetsByStableID[$0]?.mediaType == .video
            }
            if clips.count > 1 { ids.formUnion(clips) }
        }
    }

    func loadPrintsForThePages() {
        let clips = clipsThePagesCompare
        guard !clips.isEmpty else { return }
        Task { [persistence] in
            let sidecar = await persistence.loadEmbeddings(only: clips)
            if embeddingLoad == nil { fullEmbeddings = sidecar.vectors }
        }
    }

    /// Called when a rebuild or a pass ends. What a full iPhone could not write
    /// is kept: it is nowhere else.
    func letGoOfPrints() {
        guard embeddingLoad != nil, rebuildsRunning == 0, !isIndexing,
              pendingIndexReason == nil, passLaunchInFlight == nil,
              persisted.checkpoint.lastCompletedAt != nil, !storageIsFull
        else { return }
        let clips = clipsThePagesCompare
        fullEmbeddings = fullEmbeddings.filter { clips.contains($0.key) }
        plates = [:]
        embeddingLoad = nil
    }
}
