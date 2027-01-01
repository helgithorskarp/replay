import Foundation
import SwiftUI
import ReplayCore

/// One line of "Hidden photos and posts" in Settings.
struct HiddenItem: Identifiable, Hashable, Sendable {
    let id: String
    /// The place, or empty when none is known.
    let title: String
    let date: Date
    /// The date in the words the story itself had.
    let dateText: String
    let assetIDs: [String]
    /// A hidden story, as opposed to photographs that are never to be shown.
    let isStory: Bool
    /// From before the year the feed begins with. It cannot be in the feed, so it stays here.
    var isFromBefore = false
}

/// The story that has just been hidden, for as long as it can be undone.
struct JustHidden: Equatable {
    var slot: FeedState.Slot
    let until: ContinuousClock.Instant
    var postID: String { slot.post.id }
}

/// Taking things out of the feed, and putting them back.
extension AppModel {
    /// Longer for a reader who has to find the button by swiping to it.
    static var undoLifetime: Duration {
        UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
            ? .seconds(20) : .seconds(5)
    }

    // MARK: Hide this story

    func hide(post: PostSpec, undoLifetime: Duration = AppModel.undoLifetime) {
        guard let slot = persisted.feedState.slot(of: post.id) else { return }
        // The one before it can no longer be undone, so its slot is now empty.
        if justHidden != nil { refillIsOwed = true }
        persisted.preferences.hiddenPostIDs.insert(post.id)
        persisted.feedState.readerChoices.hide(
            HiddenChoice(post: slot.post, hiddenAt: .now, isStory: true)
        )
        persisted.feedState.queue.removeAll { $0.id == post.id }
        pruneRevealAfterRemoval()
        justHidden = JustHidden(slot: slot, until: .now + undoLifetime)
        sayWhenItHasLeft("Post hidden. Undo is on the screen.") { [weak self] in
            self?.justHidden?.postID == post.id
        }
        publishPersistedState()
        saveSoon()
        refillWhenSettled()
    }

    /// The cursor is on the page that leaves, and goes to the next one, which is read at
    /// once. Whatever was said before that would be cut off.
    private func sayWhenItHasLeft(_ words: String, if isStillSo: @escaping () -> Bool = { true }) {
        Task {
            try? await Task.sleep(for: Listener.leaving)
            if isStillSo() { Listener.say(words, first: true) }
        }
    }

    func undoHide() {
        guard let hidden = justHidden else { return }
        justHidden = nil
        forgetHiding(postID: hidden.postID)
        takeOutOfHiddenStories(hidden.slot.post)
        persisted.feedState.restore(hidden.slot)
        if persisted.feedState.streamingReveal?.revealedPostIDs
            .contains(hidden.postID) == true {
            revealedSpecsByID[hidden.postID] = hidden.slot.post
        }
        publishPersistedState()
        saveSoon()
        requestVisiblePost(hidden.postID)
        if refillIsOwed { refillWhenSettled() } else { refillTask?.cancel() }
    }

    /// Stories hidden before the post was kept with them. See
    /// `ReaderChoices.adoptHiddenStories`.
    func adoptEarlierHiddenStories() {
        let ids = persisted.preferences.hiddenPostIDs
        guard !ids.isEmpty else { return }
        var choices = persisted.feedState.readerChoices
        choices.adoptHiddenStories(
            ids: ids,
            tellingHistory: persisted.feedState.tellingHistory,
            assets: assetsByStableID,
            trackID: persisted.feedState.queue.first?.trackID ?? "",
            at: .now
        )
        guard choices != persisted.feedState.readerChoices else { return }
        persisted.feedState.readerChoices = choices
    }

    /// What was hidden is written at once and the feed without it a moment
    /// later, or not at all on a full iPhone. An app stopped in between comes
    /// back with the choice and with the story.
    func leaveOutWhatWasHidden() {
        let before = persisted.feedState.queue.count
        let indexNeededSaving = indexNeedsSaving
        enforceHardExclusions()
        if persisted.feedState.queue.count == before {
            indexNeedsSaving = indexNeededSaving
        }
    }

    /// The same story can have been hidden once more under another id. Left hidden
    /// there, it would not come back.
    private func forgetHiding(postID: String) {
        let hidden = persisted.feedState.readerChoices.hidden.filter(\.isStory)
        let story = hidden.first { $0.id == postID }?.post
        let ids = Set(hidden.filter { story?.tellsTheSameStory(as: $0.post) == true }.map(\.id))
            .union([postID])
        persisted.preferences.hiddenPostIDs.subtract(ids)
        persisted.feedState.readerChoices.hidden.removeAll {
            $0.isStory && ids.contains($0.id)
        }
    }

    /// A post that shows only what other hidden stories have is hidden with them. Once it is
    /// asked for they have it no longer.
    private func takeOutOfHiddenStories(_ post: PostSpec) {
        let choices = persisted.feedState.readerChoices.hidden, back = Set(post.orderedAssetIDs)
        guard back.isSubset(of: choices.filter(\.isStory).flatMap(\.all)) else { return }
        persisted.feedState.readerChoices.hidden = choices.compactMap { choice in
            guard choice.isStory, !back.isDisjoint(with: choice.all) else { return choice }
            var choice = choice
            choice.keptOut?.removeAll(where: back.contains)
            guard !back.isDisjoint(with: choice.assetIDs) else { return choice }
            guard let left = choice.post.telling(
                only: { !back.contains($0) }, assets: assetsByStableID, deviceTimeZone: .current
            ) else { return nil }
            choice.post = left
            return choice
        }
        let gone = Set(choices.map(\.id))
            .subtracting(persisted.feedState.readerChoices.hidden.map(\.id))
        persisted.preferences.hiddenPostIDs.subtract(gone)
    }

    /// The feed as the pipeline should see it. While a hidden story can still
    /// be undone it has not left: a run that finishes during those five seconds
    /// would otherwise fill its slot, and Undo would have no place to put it.
    var feedStateForRanking: FeedState {
        var state = persisted.feedState
        state.hiddenPostIDs = persisted.preferences.hiddenPostIDs
        guard let justHidden else { return state }
        state.restore(justHidden.slot)
        state.hiddenPostIDs?.remove(justHidden.postID)
        state.readerChoices.hidden.removeAll {
            $0.isStory && $0.id == justHidden.postID
        }
        return state
    }

    // MARK: Never show these photos

    /// Every story with one of these photographs in it goes, not only this one.
    func neverShowMedia(in post: PostSpec) {
        sayWhenItHasLeft(neverShowWording(for: post).answer)
        // A local copy: reading `persisted` from inside a change to it is an
        // overlapping access, and those stop the app.
        let hidden = persisted.feedState.hiddenAssetIDs.union(post.orderedAssetIDs)
        persisted.feedState.hiddenAssetIDs = hidden
        persisted.feedState.readerChoices.hide(
            HiddenChoice(post: post, hiddenAt: .now, isStory: false)
        )
        persisted.feedState.queue.removeAll {
            !hidden.isDisjoint(with: $0.orderedAssetIDs)
        }
        // Undo must not bring back what has just been ruled out.
        if let slot = justHidden?.slot,
           !hidden.isDisjoint(with: slot.post.orderedAssetIDs) {
            justHidden = nil
        }
        pruneRevealAfterRemoval()
        publishPersistedState()
        saveSoon()
        refillIsOwed = true
        refillWhenSettled()
    }

    // MARK: Settings

    var hiddenItems: [HiddenItem] {
        _ = persistedStateRevision
        let choices = persisted.feedState.readerChoices.hidden
        var items = choices.compactMap { choice -> HiddenItem? in
            var ids = choice.assetIDs.filter { assetsByStableID[$0] != nil }
            if ids.isEmpty {
                // Deleted, and another take of it stays out all the same.
                ids = Array((choice.keptOut ?? []).filter { assetsByStableID[$0] != nil }.prefix(1))
            }
            guard !ids.isEmpty else { return nil }
            let caption = choice.post.caption()
            return HiddenItem(
                id: (choice.isStory ? "story:" : "photos:") + choice.id,
                title: caption.place ?? "",
                date: choice.post.captionInputs?.startDate
                    ?? ids.compactMap { assetsByStableID[$0]?.creationDate }.min()
                    ?? choice.hiddenAt,
                dateText: caption.date,
                assetIDs: ids,
                isStory: choice.isStory,
                isFromBefore: ids.allSatisfy(isLeftOut)
            )
        }
        // Photographs hidden by a version that wrote down only their ids.
        let known = Set(choices.filter { !$0.isStory }.flatMap(\.all))
        let earlier = persisted.feedState.hiddenAssetIDs.subtracting(known)
            .compactMap { assetsByStableID[$0] }
            .sorted { $0.creationDate > $1.creationDate }
        for isFromBefore in [false, true] {
            let earlier = earlier.filter { isLeftOut($0) == isFromBefore }
            guard let newest = earlier.first, let oldest = earlier.last else { continue }
            items.append(HiddenItem(
                id: Self.earlierPhotosID + (isFromBefore ? ":before" : ""),
                title: "",
                date: newest.creationDate,
                dateText: SpokenDate.span(oldest.creationDate, newest.creationDate),
                assetIDs: earlier.map(\.stableID),
                isStory: false,
                isFromBefore: isFromBefore
            ))
        }
        return items
    }

    func showAgain(_ item: HiddenItem) {
        guard !item.isFromBefore else { return }
        bringBack([forgetHiding(item)].compactMap(\.self))
    }

    /// The post that was hidden with it, if one was.
    private func forgetHiding(_ item: HiddenItem) -> PostSpec? {
        let choices = persisted.feedState.readerChoices.hidden
        let choice = choices.first {
            $0.isStory == item.isStory
                && item.id == ($0.isStory ? "story:" : "photos:") + $0.id
        }
        if item.isStory {
            guard let choice else { return nil }
            if justHidden?.postID == choice.id { justHidden = nil }
            forgetHiding(postID: choice.id)
        } else {
            persisted.feedState.readerChoices.hidden.removeAll {
                !$0.isStory && $0.id == choice?.id
            }
            // What is out of reach is not in the list. Nobody asked for it, so it stays
            // hidden, under a name of its own: this one is in the feed again.
            if var rest = choice, let left = rest.post.keepingOnly({ isMissing($0, in: item) }) {
                rest.post = left
                rest.post.id += "#rest"
                rest.keptOut = nil
                persisted.feedState.readerChoices.hidden.append(rest)
            }
            // A photograph can have been hidden with two different stories.
            let stillHidden = persisted.feedState.readerChoices.hidden.filter { !$0.isStory }
            persisted.feedState.hiddenAssetIDs.subtract(
                (choice?.all ?? Set(item.assetIDs)).subtracting(stillHidden.flatMap(\.all))
            )
        }
        guard let post = choice?.post, let shown = item.assetIDs.first,
              !post.orderedAssetIDs.contains(where: { assetsByStableID[$0] != nil })
        else { return choice?.post }
        return post.opening(on: shown)
    }

    /// Not one of these, nor the name one of them had on an earlier iPhone.
    private func isMissing(_ id: String, in item: HiddenItem) -> Bool {
        let here = item.assetIDs.compactMap { assetsByStableID[$0] }
        var one = FeedState(hiddenAssetIDs: [id])
        one.readerChoices.marks = persisted.feedState.readerChoices.marks
        one.recognise(in: here, by: assetsByStableID, before: assetsByStableID)
        return !item.assetIDs.contains(id) && one.hiddenAssetIDs.contains(id)
    }

    /// All that the list offers. What is out of reach is not in it, and nobody was asked
    /// about that.
    func showAllHiddenAgain() {
        justHidden = nil
        bringBack(hiddenItems.filter { !$0.isFromBefore }.compactMap(forgetHiding))
    }

    private static let earlierPhotosID = "photos:earlier"

    /// Shown again means the reader will meet it: right after the post they are
    /// on, where nothing they have already passed has to move.
    private func bringBack(_ posts: [PostSpec]) {
        var predecessor = readerPlace(in: persisted.feedState.queue)
        // Of a feed that is still being made only what was promised stays.
        let promised = feedIsProvisional ? persisted.feedState.streamingReveal?.revealedPostIDs : nil
        if let promised, !promised.contains(where: { $0 == predecessor }) { predecessor = promised.last }
        for post in posts {
            let queue = persisted.feedState.queue
            // Another post may have taken one in meanwhile, and no picture stands in two.
            let standing = Set(queue.lazy.flatMap(\.orderedAssetIDs))
            guard let post = post.telling(only: {
                // Of one that runs over the chosen year only what is from then on.
                assetsByStableID[$0] != nil && !isLeftOut($0) && !standing.contains($0)
                    && !persisted.feedState.hiddenAssetIDs.contains($0)
            }, assets: assetsByStableID, deviceTimeZone: .current),
                !queue.contains(where: { $0.tellsTheSameStory(as: post) })
            else { continue }
            takeOutOfHiddenStories(post)
            persisted.feedState.insert(post, after: predecessor)
            if let promised {
                if promised.isEmpty, predecessor == nil {
                    persisted.feedState.streamingReveal?.revealedPostIDs = [post.id]
                }
                // The arrangement that is running does not know it.
                revealedSpecsByID[post.id] = post
            }
            predecessor = post.id
        }
        applyCropHintsAndHardFilters()
        publishPersistedState()
        saveSoon()
        refillIsOwed = true
        refillWhenSettled()
    }

    // MARK: The refill

    /// Asks the pipeline for new stories once the reader has stopped choosing.
    /// Never while something can still be undone, and once for all of it.
    private func refillWhenSettled() {
        refillTask?.cancel()
        refillTask = Task { [weak self] in
            let quiet: Duration = .seconds(1)
            let wait = self?.justHidden.map {
                max(quiet, ContinuousClock.now.duration(to: $0.until))
            }
            try? await Task.sleep(for: wait ?? quiet)
            guard !Task.isCancelled, let self else { return }
            justHidden = nil
            refillIsOwed = false
            refillCount += 1
            await rerankCurrentIndex()
        }
    }
}

/// "photo", "videos", "photos and videos": the true noun for so many of each.
func mediaNoun(photos: Int, videos: Int) -> String {
    switch (photos, videos) {
    case (1, 0): "photo"
    case (0, 1): "video"
    case (0, _): "videos"
    case (_, 0): "photos"
    default: "photos and videos"
    }
}

/// What "Never show" says, with the true number and the true noun.
struct NeverShowWording: Equatable {
    let menuTitle: String
    let question: String
    let explanation: String
    /// Said to whoever does not see that they are gone.
    let answer: String

    init(photos: Int, videos: Int) {
        let count = photos + videos
        let noun = mediaNoun(photos: photos, videos: videos)
        let these = count == 1 ? "this" : "these"
        menuTitle = "Never show \(these) \(noun)"
        answer = "Manstu won’t show \(count == 1 ? "this" : "these \(count)") \(noun) again."
        question = count == 1
            ? "Never show this \(noun)?"
            : "Never show these \(count) \(noun)?"
        explanation = count == 1
            ? "It stays in your photo library. Manstu just stops using it."
            : "They stay in your photo library. Manstu just stops using them."
    }
}

extension AppModel {
    func neverShowWording(for post: PostSpec) -> NeverShowWording {
        let media = mediaCounts(in: post)
        return NeverShowWording(photos: media.photos, videos: media.videos)
    }

    func mediaCounts(in post: PostSpec) -> (photos: Int, videos: Int) {
        mediaCounts(of: post.orderedAssetIDs)
    }

    func mediaCounts(of ids: [String]) -> (photos: Int, videos: Int) {
        let videos = ids.count { assetRecord(for: $0)?.mediaType == .video }
        return (ids.count - videos, videos)
    }
}
