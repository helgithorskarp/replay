import Foundation
import ReplayCore

/// The print and the grey plate of every photograph, in memory only while a
/// feed is made from them.
///
/// Five kilobytes a photograph is three hundred megabytes for sixty thousand,
/// and an app that holds that while it is away is the first one the system
/// ends. The files beside the index have it all, and a rebuild asks again.
///
/// A first scan is one long pass that lets go of nothing. What it adds is in the app's
/// own memory, so a few thousand at a time are exchanged for windows into those files,
/// which take none (`FeaturePrint`).
extension AppModel {
    /// Which of them are in the app's own memory.
    struct PrintsInMemory {
        var ids: Set<String> = []
        /// They are being exchanged, and once at a time is enough.
        var areLeaving = false
        /// Sixteen megabytes. The first posts are chosen long before that.
        static let portion = 4_000
    }

    /// Whatever a scan has put in memory is a window into its file afterwards. Nothing
    /// else changes: one that is not in the file as it is here, because the iPhone is
    /// full, stays where it is.
    func exchangePrints(of atLeast: Int = PrintsInMemory.portion) async {
        guard printsInMemory.ids.count >= atLeast, !printsInMemory.ids.isEmpty,
              !printsInMemory.areLeaving else { return }
        let leaving = printsInMemory.ids, wipes = timesWiped, load = embeddingLoad
        printsInMemory = PrintsInMemory(areLeaving: true)
        defer { printsInMemory.areLeaving = false }
        let filed = await persistence.loadEmbeddings().vectors
        let filedPlates = await persistence.loadPlates()
        var (prints, grey, staying, glances) = await Task.detached(priority: .utility) { [
            fullEmbeddings, plates, signals = persisted.signals
        ] in
            // The older windows too: each reading of the file is a map of all of it.
            let prints = Self.exchanged(fullEmbeddings, for: filed)
            let grey = Self.exchanged(plates, for: filedPlates)
            return (
                prints.values, grey.values,
                leaving.intersection(prints.staying.union(grey.staying)),
                signals.values.filter { $0.isGlance == true }.map(\.assetID)
            )
        }.value
        // Start over must not be handed back what it has just cleared, nor a phone that has
        // let go of them all since.
        guard wipes == timesWiped, load == embeddingLoad else { return }
        // Looked at meanwhile, or the whole of a clip was, ahead of the reader.
        for id in printsInMemory.ids.union(glances) {
            prints[id] = fullEmbeddings[id]
            grey[id] = plates[id]
        }
        let before = (fullEmbeddings, plates)
        (fullEmbeddings, plates) = (prints, grey)
        printsInMemory.ids.formUnion(staying)
        // Letting go of thousands takes as long as reading them.
        Task.detached { withExtendedLifetime(before) {} }
    }

    nonisolated private static func exchanged<Value: Equatable>(
        _ held: [String: Value], for filed: [String: Value]
    ) -> (values: [String: Value], staying: Set<String>) {
        var staying: Set<String> = []
        var values = held
        for (id, value) in held {
            if let window = filed[id], window == value {
                values[id] = window
            } else {
                staying.insert(id)
            }
        }
        return (values, staying)
    }

    /// Everything there is, read once however many ask.
    func loadPrints() async {
        if embeddingLoad != nil { await exchangePrints() }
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
        printsInMemory.ids = []
        embeddingLoad = nil
    }
}
