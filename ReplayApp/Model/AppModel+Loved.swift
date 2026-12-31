import Foundation
import ReplayCore

/// Hearts, and the feed of everything with a heart on it.
extension AppModel {
    func isLiked(_ post: PostSpec) -> Bool {
        _ = persistedStateRevision
        return persisted.feedState.readerChoices.hasAHeart(post)
    }

    /// The post itself is kept, not its id, so it outlives the queue it came
    /// from. No refill follows: a heart is not a request for different stories,
    /// and the ranker reads it on the next pass there is.
    func toggleLike(_ post: PostSpec) {
        // A heart belongs to the reader's small file, not to the index.
        let indexNeededSaving = indexNeedsSaving
        if isLiked(post) {
            let ids = persisted.feedState.readerChoices.unlove(post)
            persisted.feedState.likedPostIDs.subtract(ids.union([post.id]))
        } else {
            persisted.feedState.readerChoices.love(post, at: .now)
            persisted.feedState.likedPostIDs.insert(post.id)
            keepSongs(of: [post])
            Haptics.heart()
        }
        publishPersistedState(pageGeometryChanged: false)
        indexNeedsSaving = indexNeededSaving
        saveReaderSoon()
    }

    /// Newest heart first, without the photographs that are no longer in the
    /// library or that the reader asked never to see.
    var lovedPosts: [PostSpec] {
        _ = persistedStateRevision
        let hidden = persisted.feedState.hiddenAssetIDs
        // The feed's own copy of a post it still has, so its pages look the
        // same in both places.
        let current = Dictionary(posts.map { ($0.id, $0) }) { first, _ in first }
        return persisted.feedState.readerChoices.loved.compactMap {
            $0.post.telling(only: {
                assetsByStableID[$0] != nil && !hidden.contains($0)
            }, assets: assetsByStableID, deviceTimeZone: .current)
        }.map { post in
            guard let shown = current[post.id],
                  shown.orderedAssetIDs == post.orderedAssetIDs else { return post }
            return shown
        }
    }

    /// Takes over hearts that were saved without their post. Those posts can only be
    /// found in the saved queue, so this runs before the queue is replaced.
    func adoptEarlierHearts() {
        let liked = persisted.feedState.likedPostIDs
        guard !liked.isEmpty else { return }
        for post in persisted.feedState.queue.reversed()
        where liked.contains(post.id) {
            persisted.feedState.readerChoices.love(post, at: .now)
        }
    }
}
