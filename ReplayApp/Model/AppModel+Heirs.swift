import Foundation
import ReplayCore

/// Two files of one photograph, and one of them goes.
///
/// Many a library has a picture twice, and Photos offers to merge the two. Which one it keeps
/// is its own affair. Whoever loved that picture still has it, and every post that shows it
/// goes on showing it.
extension AppModel {
    /// For each that went the files of it that are still there. Asked while everything is still
    /// known about it.
    func heirs(of gone: Set<String>, among photographs: [AssetRecord]) async -> [String: [String]] {
        let state = persisted.feedState
        let named = gone.intersection(
            state.chosenPhotographs.union(state.queue.lazy.flatMap(\.orderedAssetIDs))
        )
        guard !named.isEmpty else { return [:] }
        let (known, signals) = (assetsByStableID, persisted.signals)
        return await Task.detached(priority: .userInitiated) {
            FeedState.heirs(of: named, among: photographs, known: known, signals: signals)
        }.value
    }

    /// What no post shows because of those among them that somebody put away.
    func keptOut(with gone: Set<String>) async -> [String: [String]] {
        let state = persisted.feedState, choices = state.readerChoices.hidden
        // One that stayed out because of another takes nothing along.
        let hidden = gone.intersection(
            state.hiddenAssetIDs.subtracting(choices.lazy.compactMap(\.keptOut).joined())
                .union(choices.lazy.flatMap(\.assetIDs))
        )
        guard !hidden.isEmpty else { return [:] }
        await loadPrints()
        let input = await makePipelineInputAside()
        return await Task.detached(priority: .userInitiated) {
            ReplayPipeline.keptOut(with: hidden, in: input)
        }.value
    }

    /// For what the feed shows, before the library has been listed again.
    func handOnToWhatStays(from gone: Set<String>) async {
        let heirs = await heirs(of: gone, among: persisted.assets)
        let files = Set(heirs.values.joined()), library = photoLibrary
        guard !files.isEmpty else { return }
        // Nobody has said that they went too.
        let there = await Self.answer(within: .milliseconds(400)) {
            await library.present(among: files)
        } ?? files
        handOn(heirs.mapValues { $0.filter(there.contains) })
    }

    func handOn(_ heirs: [String: [String]], putAway others: [String: [String]] = [:]) {
        guard !heirs.isEmpty || !others.isEmpty else { return }
        persisted.feedState.handOn(heirs, putAway: others)
        for (old, files) in heirs {
            for file in files {
                // What was read off the one stands on the other, and its page need not wait
                // until somebody has read it once more.
                if needsWords(file), !needsWords(old), var known = persisted.signals[old] {
                    known.assetID = file
                    persisted.signals[file] = known
                    persisted.ioFailureReasons.removeValue(forKey: file)
                }
                if persisted.cropHints[file] == nil, let hints = persisted.cropHints[old] {
                    persisted.cropHints[file] = hints
                }
                if shownUnmeasuredAssetIDs.contains(old) { shownUnmeasuredAssetIDs.insert(file) }
            }
        }
        for post in persisted.feedState.queue where revealedSpecsByID[post.id] != nil {
            revealedSpecsByID[post.id] = post
        }
    }
}
