import Foundation
import ReplayCore

/// A heart that was taken away, for as long as that may have been a slip.
struct HeartTakenAway {
    let loved: LovedPost
    /// The post whose heart was tapped. It showed this one, and maybe others.
    let from: PostSpec
    var at = ContinuousClock.now

    /// Longer than its Undo stands there for anybody. After that a heart is a new one, for
    /// the post as it is told now.
    var mayBeASlip: Bool { at.duration(to: .now) < .seconds(60) }
}

/// Hearts, and the feed of everything with a heart on it.
extension AppModel {
    func isLiked(_ post: PostSpec) -> Bool {
        _ = persistedStateRevision
        return persisted.feedState.readerChoices.hasAHeart(post, without: wasDeleted)
    }

    /// Deleted in Photos, so no post can show it and a heart does not ask for it any more. With
    /// access to some photographs only nobody knows that, nor while those of an earlier iPhone
    /// are still arriving on this one.
    func wasDeleted(_ id: String) -> Bool {
        photoAuthorization == .authorized && isGone(id)
            && persisted.checkpoint.libraryFingerprint != Self.chosenLibrary
            && !persisted.feedState.readerChoices.isStillToArrive(id)
    }

    /// The post itself is kept, not its id, so it outlives the queue it came
    /// from. No refill follows: a heart is not a request for different stories,
    /// and the ranker reads it on the next pass there is.
    func toggleLike(_ post: PostSpec) {
        // A heart belongs to the reader's small file, not to the index.
        let indexNeededSaving = indexNeedsSaving
        if isLiked(post) {
            // A copy: `wasDeleted` reads `persisted`, and that stops the app inside a change to it.
            var choices = persisted.feedState.readerChoices
            let hearts = choices.loved, ids = choices.unlove(post, without: wasDeleted)
            persisted.feedState.readerChoices = choices
            heartsTakenAway += hearts.filter { ids.contains($0.id) }
                .map { HeartTakenAway(loved: $0, from: post) }
            persisted.feedState.likedPostIDs.subtract(ids.union([post.id]))
        } else {
            // Given back a moment later to the post it was taken from, or to its own, that was a
            // slip, and it is where it was. On another post, also one that tells all of that, it
            // is a new one.
            heartsTakenAway.removeAll { !$0.mayBeASlip }
            let slips = heartsTakenAway.filter {
                post.tellsTheSameStory(as: $0.from) || post.tellsTheSameStory(as: $0.loved.post)
            }.map(\.loved)
            heartsTakenAway.removeAll { slips.contains($0.loved) }
            persisted.feedState.readerChoices.giveBack(slips)
            if slips.isEmpty { persisted.feedState.readerChoices.love(post, at: .now) }
            let loved = slips.isEmpty ? [post] : slips.map(\.post)
            persisted.feedState.likedPostIDs.formUnion(loved.map(\.id))
            keepSongs(of: loved)
            Haptics.heart()
        }
        publishPersistedState(pageGeometryChanged: false)
        indexNeedsSaving = indexNeededSaving
        saveReaderSoon()
    }

    /// Undo in Loved, wherever they have gone from there.
    func giveTheHeartBack() {
        guard let post = heartsTakenAway.last?.from, !isLiked(post) else { return }
        toggleLike(post)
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
