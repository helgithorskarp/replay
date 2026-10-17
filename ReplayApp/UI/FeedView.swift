import ReplayCore
import SwiftUI
import UIKit

/// One entry in the vertical pager: a story page, the still-building card,
/// or the closing card. The tail is honest: "all caught up" only exists once
/// the pass is complete — before that, the feed says more is on the way,
/// because it is.
private enum FeedPage: Hashable {
    case post(id: String)
    case loadingMore
    case fin
}

/// The single active page, observed by every cell so activation flips through
/// SwiftUI observation instead of reconfiguring cells mid-scroll.
@Observable @MainActor
private final class PagerActiveState {
    var activePostID: String?
}

struct FeedView: View {
    @Environment(AppModel.self) private var model
    @State private var visiblePostID: String?
    @State private var lastActivatedPostID: String?
    @State private var settingsPresented = false

    /// A post this view is about to select on the reader's behalf. The pager
    /// binding cannot tell a swipe from an assignment, and the reveal lock
    /// must: while the feed is still a draft, only a thumb may deepen it.
    @State private var programmaticVisiblePostID: String?

    /// Where the feed was when the READER last put it down. Core's
    /// `lastShownPositions` cannot serve here — it is a generation-time
    /// cooldown and every rebuild wipes it.
    ///
    /// WRITTEN ONLY BY A THUMB. This used to be stamped by every activation
    /// there is, including the pager's own `onAppear` and the reconciliation
    /// that follows a hide — so the value it held was, more often than not,
    /// a position the app had chosen for itself on the previous launch, and
    /// resuming to it resumed to nothing anyone had done. Read, on the other
    /// hand, exactly once per process: see `AppModel.launchOpening(in:)`.
    @AppStorage("replay.resumePostID") private var resumePostID = ""

    /// The post the pinned chrome acts on. The chrome lives above the pager so
    /// it cannot slide away with a page, which means its per-post actions have
    /// to be resolved here rather than inside a cell.
    private var currentPost: PostSpec? {
        // Three reads of a property that rebuilds the published prefix on
        // every access; the chrome asks for this on every body pass.
        let posts = model.posts
        guard let visiblePostID else { return posts.first }
        return posts.first { $0.id == visiblePostID } ?? posts.first
    }

    var body: some View {
        @Bindable var model = model
        // `model.posts` RECOMPUTES `publishedDepth` AND COPIES THE PREFIX on
        // every read, and this body read it three times per pass — including
        // the `map(\.id)` that feeds `onChange`. Nothing can mutate the model
        // between them (one body evaluation, one actor), so one read is
        // exactly equivalent. The `onAppear` below deliberately keeps reading
        // `model.posts` itself: it fires after this body has been handed off,
        // and it must see the feed as it is then, not as it was here.
        let posts = model.posts

        GeometryReader { viewport in
            ZStack {
                Color.black
                if posts.isEmpty {
                    EmptyFeedView(showSettings: { settingsPresented = true })
                } else {
                    FeedPagerView(
                        posts: posts,
                        feedComplete: model.firstPassComplete,
                        visiblePostID: $visiblePostID,
                        settingsPresented: $settingsPresented,
                        safeAreaInsets: viewport.safeAreaInsets,
                        model: model
                    )
                    .onAppear {
                        let postIDs = model.posts.map(\.id)
                        // THE FEED OPENS AT THE TOP unless the app was just
                        // here. `FeedOpenPolicy` owns the whole rule and the
                        // clock behind it; this view owns nothing but the
                        // placement. A resume target only survives if that post
                        // still exists, which the policy checks too.
                        let opening = model.launchOpening(in: postIDs)
                        let initialID = visiblePostID.flatMap {
                            postIDs.contains($0) ? $0 : nil
                        } ?? opening.postID ?? postIDs.first
                        visiblePostID = initialID
                        model.markFeedOpen(
                            postID: initialID,
                            index: initialID
                                .flatMap { postIDs.firstIndex(of: $0) } ?? -1,
                            resumed: initialID != nil
                                && initialID == opening.postID
                        )
                        if let initialID {
                            // TWO DIFFERENT LOCKS, AND THE PAGER'S APPEARANCE
                            // TAKES ONE OF THEM AND NOT THE OTHER.
                            //
                            // THE POST HE LANDS ON COUNTS AS READ, for COPY.
                            // Only `onChange` reported this, so the very first
                            // post of a session was never marked — and the
                            // caption backfill that now runs on a launch which
                            // skips the indexing pass would have been free to
                            // rewrite the words he was looking at, which is the
                            // one thing this feed promises never happens.
                            model.markPostReached(initialID)
                            // But it is NOT a page turn, for the REVEAL. The
                            // pager showing a post is not the reader choosing
                            // it, and treating it as one is what pinned
                            // `queue[0]` forever on a provisional feed: a launch
                            // and no swipe froze a local-only opening for good.
                            // See `AppModel.PostActivation`.
                            programmaticVisiblePostID = initialID
                            activatePost(
                                initialID, previousID: nil, activation: .automatic
                            )
                        }
                    }
                    .onChange(of: visiblePostID) { oldValue, newValue in
                        guard let newValue else { return }
                        // Tell the model what has been read. Copy for a post
                        // the user has already reached is frozen from here on,
                        // however much better the pending version might be.
                        model.markPostReached(newValue)
                        // A post this view PUT here (resume, "back to the top",
                        // a hide reconciling the visible page) arrives through
                        // the same binding as a swipe. Only the swipe is a read.
                        let activation: AppModel.PostActivation =
                            newValue == programmaticVisiblePostID
                                ? .automatic
                                : .readerTurn
                        programmaticVisiblePostID = nil
                        activatePost(
                            newValue, previousID: oldValue, activation: activation
                        )
                    }
                    .onChange(of: posts.map(\.id)) { oldIDs, newIDs in
                        reconcileVisiblePost(from: oldIDs, to: newIDs)
                        // A post that has left the queue cannot withdraw its
                        // own "these clips are drawn as posters" declaration —
                        // its view is already gone. This is the only place that
                        // knows the feed changed, so it is the place that
                        // retires them.
                        model.playback.prunePosterOnlyDeclarations(
                            keepingPosts: Set(newIDs)
                        )
                    }
                    .onChange(of: model.requestedVisiblePostID) { _, requested in
                        guard let requested else { return }
                        // VoiceOver's page turns come through this channel and
                        // they are READS: leaving `programmaticVisiblePostID`
                        // unset is what makes the settle below classify them as
                        // a thumb would be classified. Everything else the app
                        // asks for — back to the top, a hide reconciling — is
                        // still the machinery moving itself.
                        programmaticVisiblePostID =
                            model.requestedVisibleActivation == .readerTurn
                                ? nil
                                : requested
                        visiblePostID = requested
                        model.clearVisiblePostRequest()
                    }

                    // Pinned above the pager, so a swipe moves the photograph
                    // and nothing else. Living inside the cell was the reason
                    // the wordmark and controls slid away with each page.
                    FeedHeader(
                        isMuted: model.isMuted,
                        musicLabel: currentPost.map {
                            model.playbackMusicLabel(for: $0)
                        },
                        toggleMuted: model.toggleMuted,
                        hidePost: {
                            if let currentPost { model.hide(post: currentPost) }
                        },
                        neverShowMedia: {
                            if let currentPost { model.neverShowMedia(in: currentPost) }
                        },
                        showSettings: { settingsPresented = true }
                    )
                    .padding(.horizontal, 18)
                    .padding(.top, max(viewport.safeAreaInsets.top, 44) + 6)
                    .frame(
                        maxWidth: .infinity,
                        maxHeight: .infinity,
                        alignment: .top
                    )
                }
            }
        }
        .ignoresSafeArea()
        // THE PAGE THE COMPOSITIONS ARE FRACTIONS OF. Every composed layout
        // is solved on a reference page and re-fitted to the page it is
        // actually drawn on (`PageComposition.fitted`); this is the one line
        // that tells the model what that page is, so no phone but the
        // reference one draws its photographs stretched. Measured after
        // `ignoresSafeArea` because the pager's pages are the full bleed.
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            guard size.width > 0, size.height > 0 else { return }
            model.devicePageAspect = Double(size.width) / Double(size.height)
        }
        .sheet(isPresented: $settingsPresented) {
            SettingsView()
        }
        .sheet(item: $model.shareItem) { item in
            ShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $model.inspectorPresented) {
            DebugInspectorView()
        }
    }

    private func activatePost(
        _ id: String,
        previousID: String?,
        activation: AppModel.PostActivation = .readerTurn
    ) {
        guard lastActivatedPostID != id else { return }
        model.didShowPost(id: id, previousID: previousID, activation: activation)
        lastActivatedPostID = id
        // ONLY A READER LEAVES A PLACE TO COME BACK TO. An automatic
        // activation is the feed putting a page on screen — the pager's own
        // `onAppear`, a reconciliation after a hide — and recording one as a
        // resume target meant the next launch returned to a position nobody
        // had chosen. Worse, it was self-perpetuating: the launch placed the
        // reader somewhere, that placement stamped itself, and the position
        // survived every session whether or not it was ever read.
        guard activation == .readerTurn else { return }
        resumePostID = id
    }

    private func reconcileVisiblePost(from oldIDs: [String], to newIDs: [String]) {
        guard !newIDs.isEmpty else {
            visiblePostID = nil
            lastActivatedPostID = nil
            return
        }
        guard let visiblePostID, !newIDs.contains(visiblePostID) else { return }

        let oldIndex = oldIDs.firstIndex(of: visiblePostID) ?? 0
        let replacementID = newIDs[min(oldIndex, newIDs.count - 1)]
        programmaticVisiblePostID = replacementID
        self.visiblePostID = replacementID
        // Updating the binding normally triggers the scroll-position observer.
        // Activate synchronously as well so a removed/replaced page cannot leave
        // stale playback behind during the view reconciliation pass.
        // A page that vanished under the reader is not a page they turned.
        activatePost(
            replacementID, previousID: visiblePostID, activation: .automatic
        )
    }
}

/// UIKit paging is the whole point of this wrapper: `isPagingEnabled` settles
/// every release with the same fixed-duration curve no matter how hard the
/// fling — the TikTok/Reels feel — and structurally cannot skip a page.
/// SwiftUI's `.paging` target behavior can do neither: its settle animation
/// inherits the gesture's velocity, which is exactly the "sometimes slow,
/// sometimes fast" drift this replaces. UIKit also arbitrates the vertical pan
/// against the horizontal carousels natively (a horizontal drag fails the
/// vertical pan and vice versa), retiring the CarouselDragLock /
/// CarouselAwarePaging machinery of PITFALLS #20 along with its failure modes:
/// the deceleration-window lock that pinned legitimate vertical swipes, and
/// the stuck `.distantFuture` lock when a recycled carousel never reported
/// idle.
private struct FeedPagerView: UIViewRepresentable {
    let posts: [PostSpec]
    /// Stored on the representable so appends re-invoke updateUIView when
    /// the pass finishes and the tail card flips from loading to fin.
    let feedComplete: Bool
    @Binding var visiblePostID: String?
    @Binding var settingsPresented: Bool
    let safeAreaInsets: EdgeInsets
    let model: AppModel

    func makeUIView(context: Context) -> PagerCollectionView {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        let collectionView = PagerCollectionView(
            frame: .zero,
            collectionViewLayout: layout
        )
        collectionView.isPagingEnabled = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.showsVerticalScrollIndicator = false
        collectionView.backgroundColor = .black
        collectionView.scrollsToTop = false
        context.coordinator.install(on: collectionView, parent: self)
        return collectionView
    }

    func updateUIView(_ uiView: PagerCollectionView, context: Context) {
        context.coordinator.update(parent: self)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDelegateFlowLayout {
        private weak var collectionView: PagerCollectionView?
        private var dataSource: UICollectionViewDiffableDataSource<Int, FeedPage>?
        private var parent: FeedPagerView?
        private var pages: [FeedPage] = []
        /// The post ids of `pages`, in the same order. `pages` is exactly
        /// these plus one tail card, so an index into either is an index into
        /// the other — and every scroll decision in this file is an id-to-index
        /// lookup that has no business walking an enum to make it.
        private var pageIDs: [String] = []
        private var lastPosts: [PostSpec] = []
        private let activeState = PagerActiveState()
        private var hasLaidOut = false
        /// The last id this coordinator itself wrote into the binding (or
        /// scrolled to). SwiftUI delivers binding writes asynchronously, so an
        /// `updateUIView` can arrive carrying a *stale* `visiblePostID`; only
        /// a value that differs from this record is a real external command
        /// (back-to-top, reconciliation) worth scrolling for. Without the
        /// guard, a stale echo mid-carousel-swipe yanked the feed to another
        /// reel.
        private var lastKnownID: String?
        /// A republish that moved a page the reader can already see, held back
        /// because their thumb owned the offset when it landed. It is applied
        /// the moment they come to rest.
        private var deferredStructuralUpdate = false
        /// The page an animated scroll of this coordinator's own is travelling
        /// to. Mid-flight the offset names neither the page it left nor the one
        /// it is going to, so the anchor has to be read from here instead.
        private var pendingScrollTargetID: String?
        /// The id `settle` overwrote in the binding. The write is delivered
        /// asynchronously, so the very next update can still carry the page the
        /// reader just left — the one value that matches neither this
        /// coordinator's record nor the offset, and is still not a command.
        private var supersededBindingID: String?
        /// WHETHER THIS FEED HAS EVER BEEN PUT SOMEWHERE. Until it has, a
        /// command is a PLACEMENT and not a journey.
        ///
        /// The launch restore arrives through `followExternalCommand` like any
        /// other command, and that path animates — so a resumed session opened
        /// on post 0 and then scrolled itself, visibly, in front of the reader,
        /// down to wherever it had decided to resume. An initial position is
        /// not a movement: there is nothing to move FROM. After the first
        /// placement (or the reader's first landing) every later command
        /// travels exactly as before, which is what "back to the top" is for.
        private var hasPlacedInitialPage = false

        func install(on collectionView: PagerCollectionView, parent: FeedPagerView) {
            self.collectionView = collectionView
            self.parent = parent
            collectionView.delegate = self

            let registration = UICollectionView.CellRegistration<
                PagerPageCell, FeedPage
            > { [weak self] cell, _, page in
                guard let self, let parent = self.parent else { return }
                cell.backgroundConfiguration = .clear()
                cell.contentConfiguration = UIHostingConfiguration {
                    FeedPageCellView(
                        page: page,
                        // The generation the SNAPSHOT was built from, not
                        // whatever the last `updateUIView` carried. A page can
                        // only be dequeued for an id the snapshot holds, and
                        // `lastPosts` is the array that produced it; reading
                        // ahead of the snapshot draws a black page for a post
                        // whose removal has not been applied yet.
                        posts: self.lastPosts,
                        activeState: self.activeState,
                        settingsPresented: parent.$settingsPresented,
                        safeAreaInsets: parent.safeAreaInsets
                    )
                    .environment(parent.model)
                    .ignoresSafeArea()
                }
                .margins(.all, 0)
            }
            dataSource = UICollectionViewDiffableDataSource<Int, FeedPage>(
                collectionView: collectionView
            ) { collectionView, indexPath, page in
                collectionView.dequeueConfiguredReusableCell(
                    using: registration,
                    for: indexPath,
                    item: page
                )
            }
            collectionView.onLayoutSizeChange = { [weak self] in
                self?.boundsChanged()
            }
            update(parent: parent)
        }

        // THE FEED SNAPPED BACK TO A POST HE HAD ALREADY READ, ON EVERY
        // PUBLISH.
        //
        // `visiblePostID` is written at SETTLE and nowhere else, so between
        // two landings it names the page the reader LEFT. The correction below
        // bypassed both of its own guards whenever the page list changed and
        // drove `setContentOffset` at exactly that stale page — and mid-first-
        // pass every publish changes the page list (the published prefix grows
        // and the tail re-ranks), so scrolling down replayed posts already
        // seen and scrolling up was undone, continuously, for the whole pass.
        //
        // THE LAW: the OFFSET is the truth about where the reader is; a
        // binding written at settle is not. A republished feed holds the page
        // the reader is on by its ID, whatever index that id moved to, and the
        // binding is followed only when it names a page that is neither this
        // coordinator's own record nor what the offset shows — back to the
        // top, or a hide reconciling the visible page.
        //
        // A live gesture is never interrupted: a feed that moved an index the
        // reader can already see waits for them to land. Growth at the end
        // moves nothing visible and applies immediately, which is what the
        // whole first pass is made of.
        //
        // VERIFYING BY HAND — nothing short of hosting a collection view can
        // stage a live gesture against a streaming feed, so the seam that is
        // testable without one is `FeedPagerRules`, and the rest is eyes:
        //  1. Launch onto an unindexed roll and swipe steadily down through
        //     the first pass. No page may reappear behind the thumb, and no
        //     upward swipe may be undone.
        //  2. Rest on one post for a minute mid-pass. The photograph must not
        //     change under it and the words must not be replaced.
        //  3. Park on the "more stories on the way" card while the pass runs.
        //     The offset is held, so the first appended story arrives under
        //     the reader and the spinner slides below it. Nothing jumps.
        //  4. Hide the story on screen. The feed lands on its replacement
        //     once, with no second jump.
        //  5. Press "Back to the top" from the closing card mid-pass. It must
        //     still TRAVEL — publishes land during the journey, and none of
        //     them may turn it into a cut.
        //  6. Background the app on a deep post and relaunch inside the resume
        //     window. The feed must APPEAR on that post, with no scroll of any
        //     kind visible; relaunch again after the window and it must appear
        //     at the top. (`REPLAY_DISABLE=feed.opensAtTheTop` resumes always.)
        //  7. `REPLAY_DISABLE=feed.anchorHoldsThePage` restores every
        //     behaviour above to the snap-back it replaces.
        func update(parent: FeedPagerView) {
            self.parent = parent
            let tail: FeedPage = parent.feedComplete ? .fin : .loadingMore
            let newIDs = Self.postIDs(of: parent.posts)
            let newPages = newIDs.map { FeedPage.post(id: $0) } + [tail]
            let structureChanged = newPages != pages
            let anchorHolds = !RuleSwitches.isDisabled("feed.anchorHoldsThePage")

            if anchorHolds, structureChanged, scrollIsInMotion,
               !FeedPagerRules.isPureAppend(oldIDs: pageIDs, newIDs: newIDs) {
                deferredStructuralUpdate = true
                return
            }

            // Read where the reader is BEFORE the apply moves the indices out
            // from under the question.
            let anchor = anchorHolds ? currentAnchor() : nil
            let parkedOnTail = anchorHolds
                ? false
                : legacyParkedOnTail(structureChanged: structureChanged)

            applySnapshot(
                newPages: newPages,
                newIDs: newIDs,
                posts: parent.posts,
                structureChanged: structureChanged,
                restatingAcrossStructure: anchorHolds
            )
            deferredStructuralUpdate = false

            guard anchorHolds else {
                if !parkedOnTail {
                    syncScrollPosition(structureChanged: structureChanged)
                }
                return
            }
            if structureChanged { restoreOffset(to: anchor) }
            followExternalCommand()
        }

        /// The ids that become pages, first occurrence wins.
        ///
        /// A diffable snapshot TRAPS on a duplicate identifier — one bad
        /// persisted queue and the app dies on launch, forever. Core holds the
        /// uniqueness invariant at the append; the view refuses to bet the
        /// process on it. First occurrence matches how `postIndex(for:)`
        /// resolves an id.
        private static func postIDs(of posts: [PostSpec]) -> [String] {
            var seen = Set<String>()
            seen.reserveCapacity(posts.count)
            return posts.compactMap { seen.insert($0.id).inserted ? $0.id : nil }
        }

        /// Same id, different post. A structural apply reconfigures nothing on
        /// its own — the diff sees an identifier it already has and leaves the
        /// cell alone — so a post whose words were rewritten by the same
        /// publish that grew the feed kept drawing the old ones until it
        /// happened to be recycled.
        private static func restatedPages(
            newPosts: [PostSpec],
            oldPosts: [PostSpec]
        ) -> [FeedPage] {
            guard !oldPosts.isEmpty else { return [] }
            var previous = [String: Int](minimumCapacity: oldPosts.count)
            for (index, post) in oldPosts.enumerated() where previous[post.id] == nil {
                previous[post.id] = index
            }
            var seen = Set<String>()
            return newPosts.compactMap { post in
                guard let index = previous[post.id], oldPosts[index] != post else {
                    return nil
                }
                return seen.insert(post.id).inserted ? FeedPage.post(id: post.id) : nil
            }
        }

        private func applySnapshot(
            newPages: [FeedPage],
            newIDs: [String],
            posts: [PostSpec],
            structureChanged: Bool,
            restatingAcrossStructure: Bool
        ) {
            // Same ids, new content (a remixed post): rebuild those cells.
            let restated: [FeedPage]
            if structureChanged {
                restated = restatingAcrossStructure
                    ? Self.restatedPages(newPosts: posts, oldPosts: lastPosts)
                    : []
            } else {
                // THE FEED IS ASKED FOR ITS IDENTITY BEFORE ITS CONTENTS.
                //
                // The zip below is a deep elementwise walk of every post in
                // the feed — every caption, every crop rect, every trim — and
                // it ran inside `updateUIView`, which is not a republish
                // notification: it runs on every body pass of `FeedView`, and
                // the body runs on every page turn, every settle, every sheet
                // toggle. For a feed that had not changed at all it walked
                // everything and found nothing, under the reader's thumb.
                //
                // `AppModel.posts` is cached and hands back the SAME buffer
                // until the model actually moves, and `Array.==` is O(1) on
                // identical buffers — so the overwhelmingly common case (the
                // feed is exactly what it was a moment ago) is now a pointer
                // comparison. When the buffers differ the equality still
                // short-circuits at the first difference, where the zip could
                // not. The zip itself is unchanged and still answers both
                // questions at once: nothing to reconfigure IS nothing
                // changed. (Where those two disagreed — a queue holding a
                // duplicate id, so the arrays differ in length but `zip` finds
                // no mismatch — the old code applied a snapshot that
                // reconfigured an empty set, which draws nothing.)
                restated = posts == lastPosts
                    ? []
                    : zip(posts, lastPosts)
                        .filter { $0.0 != $0.1 }
                        .map { FeedPage.post(id: $0.0.id) }
            }
            // Cells read the feed through `lastPosts`, so it has to name the
            // generation the snapshot is about to install before the apply
            // configures a single one of them.
            lastPosts = posts
            if structureChanged {
                pages = newPages
                pageIDs = newIDs
                var snapshot = NSDiffableDataSourceSnapshot<Int, FeedPage>()
                snapshot.appendSections([0])
                snapshot.appendItems(newPages)
                if !restated.isEmpty { snapshot.reconfigureItems(restated) }
                dataSource?.apply(snapshot, animatingDifferences: false)
            } else if !restated.isEmpty, var snapshot = dataSource?.snapshot() {
                snapshot.reconfigureItems(restated)
                dataSource?.apply(snapshot, animatingDifferences: false)
            }
        }

        private func applyDeferredUpdateIfNeeded() {
            guard deferredStructuralUpdate, let parent else { return }
            deferredStructuralUpdate = false
            update(parent: parent)
        }

        // MARK: Scroll position

        /// A thumb or a fling owns the offset. Everything else is the feed's.
        ///
        /// This and not `readerOwnsScroll` is what may hold a snapshot back,
        /// because only motion ever lands: a finger that touches and lifts
        /// without panning fires no `scrollViewDidEndDragging`, so a snapshot
        /// deferred on a stationary touch has no arrival to wait for and the
        /// feed would freeze under a resting thumb until the next publish.
        private var scrollIsInMotion: Bool {
            guard let collectionView else { return false }
            return collectionView.isDragging || collectionView.isDecelerating
        }

        /// Wider: a finger resting on a page owns it too, before it has moved.
        /// A stationary touch can be scrolled UNDER — the anchor keeps the same
        /// page beneath it, and the pan reads its starting offset when it
        /// recognizes, not when the finger landed — but it must never be
        /// scrolled AGAINST.
        private var readerOwnsScroll: Bool {
            guard let collectionView else { return false }
            return collectionView.isTracking || scrollIsInMotion
        }

        /// The page the reader is on and the index it sat at when the question
        /// was asked. The index is half the answer: an apply that leaves it
        /// alone moved nothing the reader can see, and re-writing the offset
        /// anyway is not free — it ENDS a scroll in progress. Comparing the new
        /// index against the live offset instead made every republish during a
        /// "back to the top" travel cancel it, and mid-pass a republish lands
        /// during every travel.
        private struct ScrollAnchor {
            let id: String
            let index: Int
        }

        /// `nil` means the reader is on the tail card or rubber-banding past
        /// it — neither is a post, and both mean the offset itself is the
        /// answer and must be left alone.
        private func currentAnchor() -> ScrollAnchor? {
            guard hasLaidOut, let collectionView else { return nil }
            let height = collectionView.bounds.height
            guard height > 0 else { return nil }
            // Mid-flight the offset names neither the page it left nor the one
            // it is going to; the destination is where the reader is.
            if let pendingScrollTargetID,
               let index = pageIDs.firstIndex(of: pendingScrollTargetID) {
                return ScrollAnchor(id: pendingScrollTargetID, index: index)
            }
            let page = offsetPage(height: height, in: collectionView)
            guard pageIDs.indices.contains(page) else { return nil }
            return ScrollAnchor(id: pageIDs[page], index: page)
        }

        /// The page on screen, read from the offset.
        private func onScreenPostID() -> String? {
            if let pendingScrollTargetID { return pendingScrollTargetID }
            return currentAnchor()?.id
        }

        private func offsetPage(
            height: CGFloat,
            in collectionView: UICollectionView
        ) -> Int {
            Int((collectionView.contentOffset.y / height).rounded())
        }

        private func scroll(
            to index: Int,
            id: String,
            animated: Bool,
            height: CGFloat,
            in collectionView: UICollectionView
        ) {
            lastKnownID = id
            pendingScrollTargetID = animated ? id : nil
            if !animated { activeState.activePostID = id }
            collectionView.setContentOffset(
                CGPoint(x: 0, y: CGFloat(index) * height),
                animated: animated
            )
        }

        /// Put the page the reader was looking at back under their eyes at
        /// whatever index the republished feed gave it. A no-op when the index
        /// held, which is every append and most republishes.
        private func restoreOffset(to anchor: ScrollAnchor?) {
            guard let collectionView, hasLaidOut else { return }
            let height = collectionView.bounds.height
            guard height > 0, let anchor else { return }
            guard let index = pageIDs.firstIndex(of: anchor.id) else {
                // The page under the reader left the feed — hidden, or a
                // rebuild dropped it. That is the only case where the binding
                // gets to say where the feed goes: `reconcileVisiblePost` has
                // already chosen the replacement.
                guard let fallbackID = parent?.visiblePostID,
                      let fallbackIndex = pageIDs.firstIndex(of: fallbackID),
                      fallbackIndex != offsetPage(height: height, in: collectionView)
                else { return }
                scroll(
                    to: fallbackIndex,
                    id: fallbackID,
                    animated: false,
                    height: height,
                    in: collectionView
                )
                return
            }
            // Two ways a page stops being where the reader left it, and the
            // offset can only report one of them: an apply that moved the
            // page's index, and an apply that moved the offset out from under
            // a page that never moved. Mid-travel the offset reports neither —
            // it names a point between two pages — so a journey in flight is
            // re-aimed only by a moved index, and re-aimed rather than cut.
            let travelling = pendingScrollTargetID != nil
            let moved = index != anchor.index
                || (!travelling
                    && index != offsetPage(height: height, in: collectionView))
            guard moved else { return }
            scroll(
                to: index,
                id: anchor.id,
                animated: travelling,
                height: height,
                in: collectionView
            )
        }

        private func followExternalCommand() {
            guard let collectionView, let parent, hasLaidOut else { return }
            let height = collectionView.bounds.height
            guard height > 0 else { return }
            let superseded = supersededBindingID
            supersededBindingID = nil
            guard let targetID = parent.visiblePostID,
                  let index = pageIDs.firstIndex(of: targetID)
            else { return }
            let onScreenID = onScreenPostID()
            guard FeedPagerRules.isExternalCommand(
                target: targetID,
                lastKnownID: lastKnownID,
                onScreenID: onScreenID
            ) else {
                if targetID == onScreenID {
                    // The feed is already where it was asked to be — which is
                    // the whole of opening at the top — so it has been placed.
                    hasPlacedInitialPage = true
                    activeState.activePostID = targetID
                    lastKnownID = targetID
                }
                return
            }
            // The page the reader just left is not a destination.
            guard targetID != superseded else { return }
            // Never fight a live touch: the settle handler reports where the
            // user actually lands and the binding follows.
            guard !readerOwnsScroll else { return }
            let animated = hasPlacedInitialPage
            hasPlacedInitialPage = true
            scroll(
                to: index,
                id: targetID,
                animated: animated,
                height: height,
                in: collectionView
            )
        }

        /// A user parked on the tail card while more stories stream in must not
        /// be yanked back to the last story on the append — the offset they
        /// hold becomes the first appended story, which is exactly what they
        /// were waiting for. Only `feed.anchorHoldsThePage` disabled reaches
        /// this; with it on, a tail card yields no anchor and the offset is
        /// held by the same rule that holds every other page.
        private func legacyParkedOnTail(structureChanged: Bool) -> Bool {
            guard structureChanged, hasLaidOut, let collectionView else {
                return false
            }
            let height = collectionView.bounds.height
            guard height > 0 else { return false }
            let current = Int((collectionView.contentOffset.y / height).rounded())
            guard pages.indices.contains(current) else { return false }
            if case .post = pages[current] { return false }
            return true
        }

        /// Today's correction, kept whole for the ablation: it is what
        /// `REPLAY_DISABLE=feed.anchorHoldsThePage` restores.
        private func syncScrollPosition(structureChanged: Bool) {
            guard let collectionView, let parent, hasLaidOut else { return }
            let height = collectionView.bounds.height
            guard height > 0 else { return }
            guard let targetID = parent.visiblePostID,
                  let index = pages.firstIndex(of: .post(id: targetID))
            else { return }
            // A binding value the coordinator itself reported is an echo, not
            // a command — and it may be stale (SwiftUI delivers binding writes
            // asynchronously). Scrolling on it mid-gesture teleported the
            // feed. Structural changes still fall through: the page layout
            // moved under the offset and must be re-pinned.
            if targetID == lastKnownID && !structureChanged { return }
            let currentPage = Int((collectionView.contentOffset.y / height).rounded())
            guard index != currentPage else {
                activeState.activePostID = targetID
                lastKnownID = targetID
                return
            }
            // Never fight a live touch: the settle handler reports where the
            // user actually lands and the binding follows. A structural change
            // (post removed/replaced under the user) still corrects instantly.
            let userOwnsScroll = collectionView.isTracking
                || collectionView.isDragging
                || collectionView.isDecelerating
            if userOwnsScroll && !structureChanged { return }

            lastKnownID = targetID
            let offset = CGPoint(x: 0, y: CGFloat(index) * height)
            if structureChanged {
                collectionView.setContentOffset(offset, animated: false)
                activeState.activePostID = targetID
            } else {
                collectionView.setContentOffset(offset, animated: true)
            }
        }

        private func boundsChanged() {
            guard let collectionView else { return }
            let height = collectionView.bounds.height
            guard height > 0 else { return }
            let anchorID = hasLaidOut
                ? activeState.activePostID
                : parent?.visiblePostID
            hasLaidOut = true
            // Writing the offset outright ends any travel in progress, and an
            // unfinished journey reports no arrival.
            pendingScrollTargetID = nil
            guard let anchorID,
                  let index = pageIDs.firstIndex(of: anchorID)
            else { return }
            // Writing the offset outright at first layout IS the placement, and
            // it is the cheapest one there is — before the first draw, with no
            // animation to see.
            hasPlacedInitialPage = true
            collectionView.contentOffset = CGPoint(x: 0, y: CGFloat(index) * height)
            activeState.activePostID = anchorID
            lastKnownID = anchorID
        }

        // MARK: UICollectionViewDelegateFlowLayout

        func collectionView(
            _ collectionView: UICollectionView,
            layout collectionViewLayout: UICollectionViewLayout,
            sizeForItemAt indexPath: IndexPath
        ) -> CGSize {
            let size = collectionView.bounds.size
            guard size.width > 0, size.height > 0 else {
                return CGSize(width: 1, height: 1)
            }
            return size
        }

        // MARK: Settling

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            settle(scrollView)
        }

        func scrollViewDidEndDragging(
            _ scrollView: UIScrollView,
            willDecelerate decelerate: Bool
        ) {
            if !decelerate { settle(scrollView) }
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            settle(scrollView)
        }

        /// A hand on the glass ends whatever this coordinator had in flight:
        /// UIKit stops the animation without ever reporting that it arrived.
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            pendingScrollTargetID = nil
            supersededBindingID = nil
        }

        private func settle(_ scrollView: UIScrollView) {
            pendingScrollTargetID = nil
            // A landing is a placement by any definition; from here on a
            // command is a journey.
            hasPlacedInitialPage = true
            // A feed that changed shape under the thumb was held back for this
            // moment: the reader has landed, and the page they landed on is the
            // anchor the new shape is hung on. Every exit from here is a
            // landing, including the ones that find nothing to record.
            defer { applyDeferredUpdateIfNeeded() }
            let height = scrollView.bounds.height
            guard height > 0, !pages.isEmpty else { return }
            let index = max(
                0,
                min(
                    pages.count - 1,
                    Int((scrollView.contentOffset.y / height).rounded())
                )
            )
            // The fin card keeps the last story's MUSIC — it plays the feed out
            // like credits, and `visiblePostID` is written only for posts, so
            // nothing here stops the track. The LOADING card is different:
            // settling on it is the reader running out of feed, the one signal
            // the rerun scheduler must never miss.
            if case .loadingMore = pages[index] {
                parent?.model.didReachFeedTail()
            }
            if case let .post(id) = pages[index] {
                activeState.activePostID = id
                lastKnownID = id
                if parent?.visiblePostID != id {
                    supersededBindingID = parent?.visiblePostID
                    parent?.visiblePostID = id
                }
            } else {
                // AND THE CLIP STOPS. A tail card is not a post: leaving the
                // last one ACTIVE kept its video decoding, looping and — once
                // the reader had tapped for sound — talking over "you're all
                // caught up" (his 0822 verdict, point 5). Clearing the active
                // post is what lets `PostTemplate` re-arm when the reader
                // swipes back, and the explicit suspend is what actually
                // silences the player, because nothing in this app acts on a
                // post becoming INACTIVE.
                activeState.activePostID = nil
                parent?.model.playback.suspendVideoPlayback()
            }
        }
    }
}

/// The two questions the pager answers before a republished feed is allowed to
/// touch the screen. Both are pure and both are about ids, so they can be
/// exercised without hosting a collection view — which is why they live out
/// here rather than inside the coordinator that asks them.
enum FeedPagerRules {
    /// True when every page already on screen keeps its index: the feed only
    /// grew past the end of what the reader can see. This is what the whole
    /// first pass is made of (the published prefix deepens), and it is the one
    /// shape of change that may be applied under a moving thumb, because
    /// nothing under the thumb moves.
    static func isPureAppend(oldIDs: [String], newIDs: [String]) -> Bool {
        newIDs.starts(with: oldIDs)
    }

    /// A binding value is a COMMAND — back to the top, a hide reconciling the
    /// visible page — only when it disagrees with both records of where the
    /// feed already is: what this coordinator last put there, and what the
    /// offset says is on screen. Anything else is an echo, and echoes arrive
    /// stale: `visiblePostID` is written at settle, so between two landings it
    /// names the page the reader left.
    static func isExternalCommand(
        target: String,
        lastKnownID: String?,
        onScreenID: String?
    ) -> Bool {
        target != lastKnownID && target != onScreenID
    }
}

/// A recycled hosting view keeps drawing the previous post until the next
/// SwiftUI commit — on-device that's whole seconds of the wrong memory inside
/// the new page while thumbnails stream from iCloud. Dropping the
/// configuration on reuse guarantees a recycled cell can never show another
/// post's pixels, at the cost of rebuilding one hosting view per page turn.
final class PagerPageCell: UICollectionViewCell {
    override func prepareForReuse() {
        super.prepareForReuse()
        contentConfiguration = nil
    }
}

/// Invalidates the page size and re-pins the current page whenever the pager's
/// bounds change (first layout, rotation) so cells always match the viewport.
final class PagerCollectionView: UICollectionView {
    var onLayoutSizeChange: (() -> Void)?
    private var lastLayoutSize = CGSize.zero

    override func layoutSubviews() {
        if bounds.size != lastLayoutSize {
            lastLayoutSize = bounds.size
            collectionViewLayout.invalidateLayout()
            super.layoutSubviews()
            onLayoutSizeChange?()
        } else {
            super.layoutSubviews()
        }
    }
}

private struct FeedPageCellView: View {
    let page: FeedPage
    let posts: [PostSpec]
    let activeState: PagerActiveState
    @Binding var settingsPresented: Bool
    let safeAreaInsets: EdgeInsets

    var body: some View {
        switch page {
        case let .post(id):
            if let index = posts.firstIndex(where: { $0.id == id }) {
                PostPage(
                    post: posts[index],
                    isActive: activeState.activePostID == id,
                    settingsPresented: $settingsPresented,
                    safeAreaInsets: safeAreaInsets
                )
                // Explicit per-post identity: without it a recycled cell's
                // SwiftUI tree keeps the previous post's @State (carousel
                // position, loaded images) because PostPage is structurally
                // identical across posts.
                .id(id)
                // Positional identifier lets UI tests assert exactly which
                // page is on screen after a gesture.
                .accessibilityIdentifier("feed-page-\(index)")
            } else {
                Color.black
            }
        case .loadingMore:
            LoadingMorePageView(safeAreaInsets: safeAreaInsets)
                .accessibilityIdentifier("feed-page-loading-more")
        case .fin:
            FinPageView(safeAreaInsets: safeAreaInsets)
                .accessibilityIdentifier("feed-page-fin")
        }
    }
}

/// The truthful tail while indexing still runs behind the feed: more stories
/// are genuinely on the way, and saying "all caught up" here was a lie the
/// first streamed feed actually told.
private struct LoadingMorePageView: View {
    @Environment(AppModel.self) private var model
    let safeAreaInsets: EdgeInsets

    var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 0) {
                Spacer()
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
                    .padding(.bottom, 26)
                FeedEndCard(
                    title: "More stories on the way",
                    detail: "Your library is still being explored.\nNew posts appear below as they're ready."
                )
                Spacer()
            }
            .padding(.bottom, max(safeAreaInsets.bottom, 20))
        }
    }
}

/// An honest ending beats an unnoticed loop of repeats: the queue is finite by
/// design, and the closing card owns a full page so paging stays uniform.
private struct FinPageView: View {
    @Environment(AppModel.self) private var model
    let safeAreaInsets: EdgeInsets

    var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 0) {
                Spacer()
                FeedEndCard(
                    title: "You're all caught up",
                    detail: "\(model.posts.count) stories from your library.\nNew photos join the next rebuild."
                )
                Spacer()
                Button {
                    model.requestBackToTop()
                } label: {
                    Label("Back to the top", systemImage: "arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 13)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .accessibilityHint("Scrolls back to the first story")
                .padding(.bottom, max(safeAreaInsets.bottom, 20) + 34)
            }
        }
    }
}

/// The end-of-feed mark. Shared with the intro, whose last page is the same
/// card — a rule, a statement, a quiet detail. The italic serif "fin." this
/// replaces was the one piece of the old display face still standing.
struct FeedEndCard: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(.white.opacity(0.85))
                .frame(width: 34, height: 2)
                .padding(.bottom, 22)

            Text(title)
                .font(.system(size: 27, weight: .heavy))
                .tracking(-0.9)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)

            Text(detail)
                .font(.system(size: 13.5))
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
                .padding(.top, 10)
        }
        .padding(.horizontal, 34)
        .accessibilityElement(children: .combine)
    }
}

/// THE ONE SCREEN IN THE APP YOU COULD NOT LEAVE.
///
/// `FeedHeader` is the only thing that can open Settings, Settings is the only
/// thing that can re-open the limited-library chooser, and `FeedHeader` is
/// drawn in the `else` branch of `FeedView` — the branch this view is NOT in.
/// So a reader whose selection produced no posts had no route to any control
/// in the app: not to the chooser, not to Start Over, not to anything. With
/// `PHPhotoLibraryPreventAutomaticLimitedAccessAlert = true` in the Info.plist,
/// iOS does not offer its own way back either, so the only exits were the iOS
/// Settings app and deleting the app.
///
/// "Check again" was not an exit: `.manual` clears `hasStableFirstFeed` and
/// `lastCompletedAt`, so it re-runs the whole roll and lands back here.
///
/// The escape hatch is unconditional, because every branch of this view is a
/// state the reader may need to leave — and when the library is limited, the
/// chooser is offered directly, since re-choosing is the actual fix for the
/// case the copy already names ("in this selection").
private struct EmptyFeedView: View {
    @Environment(AppModel.self) private var model
    let showSettings: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            if model.isIndexing {
                ProgressView()
                    .controlSize(.large)
                Text("Finding your first story")
                    .font(.title3.bold())
                Text(model.indexingStatus)
                    .foregroundStyle(.secondary)
            } else if model.emptyFeedIsAwaitingDownload {
                // "No stories yet" would be a lie here. This is a phone whose
                // photographs are all in iCloud — a fresh restore, before the
                // Photos app has rebuilt its local renditions — and the app
                // has nothing to read. An empty feed is worse than a slow
                // one, so the download is offered rather than performed.
                Image(systemName: "icloud.and.arrow.down")
                    .font(.system(size: 42))
                Text("Your photos are in iCloud")
                    .font(.title2.bold())
                Text(
                    "Replay found no photos stored on this iPhone. Connect to Wi‑Fi and it can fetch them from your iCloud."
                )
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                Button("Fetch over Wi‑Fi") {
                    Task { await model.indexLibrary(reason: .manual) }
                }
                .buttonStyle(.borderedProminent)
            } else {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 42))
                Text("No stories yet")
                    .font(.title2.bold())
                Text("Replay couldn’t find enough available moments in this selection.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Check again") {
                    Task { await model.indexLibrary(reason: .manual) }
                }
                .buttonStyle(.borderedProminent)
            }

            // The way out. Never inside a branch: whichever of the three
            // states put the reader here, they need to be able to leave it.
            VStack(spacing: 10) {
                if model.photoAuthorization == .limited {
                    Button("Choose photos") {
                        model.presentLimitedLibraryPicker()
                    }
                    .buttonStyle(.bordered)
                }
                Button("Settings", action: showSettings)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 6)
        }
        .padding(36)
    }
}

private struct PostPage: View {
    @Environment(AppModel.self) private var model
    let post: PostSpec
    let isActive: Bool
    @Binding var settingsPresented: Bool
    let safeAreaInsets: EdgeInsets
    @State private var selectedMediaIndex = 0
    @State private var heartBurstID = 0
    @State private var heartBurstVisible = false
    @State private var soundBadgeID = 0
    @State private var soundBadgeVisible = false
    @State private var soundHintID = 0
    @State private var soundHintVisible = false

    /// The clip this page is PLAYING — never merely a clip the page shows.
    ///
    /// Two page-blind readings used to live in these four lines.
    /// `selectedMediaIndex` is a PAGE index (it is bound to the page carousel),
    /// and it stopped coinciding with a frame index the moment the packer began
    /// putting more than one frame on a page, so indexing the post's FRAME
    /// order with it named the wrong asset from page 1 onward. And a clip in a
    /// band or a stack is drawn as a frozen poster, so arming the tap-for-sound
    /// affordances over one offers sound for a picture that never moves. The
    /// drawn page plan answers both.
    private var visibleVideoAssetID: String? {
        let pages = PostLayout.pages(post, model: model)
        guard pages.indices.contains(selectedMediaIndex) else { return nil }
        let page = pages[selectedMediaIndex]
        guard page.playsFullPage, let id = page.assetIDs.first else { return nil }
        return model.assetRecord(for: id)?.mediaType == .video ? id : nil
    }

    var body: some View {
        ZStack {
            PostTemplate(
                post: post,
                selectedIndex: $selectedMediaIndex,
                isActive: isActive
            )
            .onTapGesture(count: 2) {
                if !model.isLiked(post) {
                    model.toggleLike(post)
                }
                heartBurstID += 1
                withAnimation(.spring(duration: 0.32, bounce: 0.5)) {
                    heartBurstVisible = true
                }
            }
            // Registered after the double-tap so a like never also toggles
            // sound. Only meaningful while a video page is on screen.
            .onTapGesture {
                guard visibleVideoAssetID != nil else { return }
                model.playback.toggleVideoAudio()
                soundHintVisible = false
                soundBadgeID += 1
                withAnimation(.spring(duration: 0.3, bounce: 0.4)) {
                    soundBadgeVisible = true
                }
            }
            .onChange(of: visibleVideoAssetID) { _, newValue in
                guard isActive, newValue != nil,
                      !model.playback.videoAudioEnabled else { return }
                soundHintID += 1
                withAnimation(.spring(duration: 0.35)) {
                    soundHintVisible = true
                }
            }

            if soundBadgeVisible {
                Image(
                    systemName: model.playback.videoAudioEnabled
                        ? "speaker.wave.2.fill"
                        : "speaker.slash.fill"
                )
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white)
                .padding(22)
                .background(.black.opacity(0.4), in: Circle())
                .transition(.scale(scale: 0.6).combined(with: .opacity))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .task(id: soundBadgeID) {
                    try? await Task.sleep(for: .milliseconds(900))
                    withAnimation(.easeOut(duration: 0.25)) {
                        soundBadgeVisible = false
                    }
                }
            }

            if soundHintVisible {
                VStack {
                    Spacer()
                    HStack(spacing: 7) {
                        Image(systemName: "speaker.slash.fill")
                            .font(.caption.weight(.bold))
                        Text("Tap for sound")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.45), in: Capsule())
                    .padding(.bottom, 190)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .task(id: soundHintID) {
                    try? await Task.sleep(for: .milliseconds(1_600))
                    withAnimation(.easeOut(duration: 0.35)) {
                        soundHintVisible = false
                    }
                }
            }

            if heartBurstVisible {
                Image(systemName: "heart.fill")
                    .font(.system(size: 104))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .task(id: heartBurstID) {
                        try? await Task.sleep(for: .milliseconds(650))
                        withAnimation(.easeOut(duration: 0.22)) {
                            heartBurstVisible = false
                        }
                    }
            }

            ProtectedOverlay(
                post: post,
                selectedMediaIndex: selectedMediaIndex,
                settingsPresented: $settingsPresented,
                safeAreaInsets: safeAreaInsets
            )
        }
        .background(.black)
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "\(post.headline). \(post.subhead). \(post.archetype.accessibilityName)."
        )
        .accessibilityScrollAction { edge in
            switch edge {
            case .top, .bottom:
                model.accessibilityPage(from: post.id, edge: edge)
            case .leading, .trailing:
                break
            }
        }
    }
}

private struct ProtectedOverlay: View {
    @Environment(AppModel.self) private var model
    let post: PostSpec
    let selectedMediaIndex: Int
    @Binding var settingsPresented: Bool
    let safeAreaInsets: EdgeInsets

    private var topInset: CGFloat {
        max(safeAreaInsets.top, 48) + 8
    }

    /// Two lines of copy sit much lower than the five-element stack they
    /// replaced, which put them straight through the home indicator. The
    /// floor has to be explicit now rather than inherited from text height.
    private var bottomInset: CGFloat {
        max(safeAreaInsets.bottom, 20) + 26
    }

    /// Segments count PAGES, not frames. A tiled page puts four frames on one
    /// page and a grid six, so a twelve-frame dump shows two or three segments
    /// and not twelve. The count comes from the packer, which needs the
    /// frames' dimensions, which the asset store holds.
    private var mediaCount: Int {
        PostLayout.pageCount(post, model: model)
    }

    var body: some View {
        ZStack {
            FeedScrims()

            VStack(spacing: 0) {
                // The wordmark and global controls are pinned by `FeedView`;
                // only per-post chrome belongs inside a page.
                if mediaCount > 1 {
                    CarouselSegments(
                        selectedIndex: min(selectedMediaIndex, mediaCount - 1),
                        count: mediaCount
                    )
                    .padding(.horizontal, 18)
                    .padding(.top, topInset + 46)
                    .allowsHitTesting(false)
                }

                Spacer(minLength: 24)

                HStack(alignment: .bottom, spacing: 14) {
                    // Display-only copy must not claim touches: a swipe that
                    // starts on the caption belongs to the carousel beneath,
                    // not to the vertical pager behind everything.
                    PostCopyView(
                        post: post,
                        selectedMediaIndex: selectedMediaIndex
                    )
                    .allowsHitTesting(false)

                    FeedActionRail(post: post)
                }
                .padding(.leading, 18)
                .padding(.trailing, 14)
                .padding(.bottom, bottomInset)
            }
        }
        .foregroundStyle(.white)
    }
}

/// The exact scrim pair every feed page draws over its media. Shared with the
/// intro screen, whose miniature pages must be pixel-for-pixel this feed.
struct FeedScrims: View {
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [.black.opacity(0.52), .black.opacity(0.16), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 178)
            Spacer()
            // Shorter and softer than before: there are two lines of copy
            // down there now, not five, so the scrim can stop eating a
            // third of the photograph.
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black.opacity(0.16), location: 0.42),
                    .init(color: .black.opacity(0.46), location: 0.74),
                    .init(color: .black.opacity(0.72), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 250)
        }
        .allowsHitTesting(false)
    }
}

struct FeedHeader: View {
    let isMuted: Bool
    /// The bundled tracks declare CC-BY, so attribution has to stay reachable
    /// even though the credit line is no longer printed over the photograph.
    let musicLabel: String?
    let toggleMuted: () -> Void
    let hidePost: () -> Void
    let neverShowMedia: () -> Void
    let showSettings: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            // Set in SF, tight and heavy. The italic serif it replaces is the
            // single most common face an AI reaches for over a photograph, and
            // it said nothing about a camera roll.
            // Two shadows, not one: a tight dark halo that survives a white
            // screenshot behind it, plus a soft drop for depth. A single soft
            // shadow disappears the moment the photo underneath is bright.
            Text("Replay")
                .font(.system(size: 17, weight: .heavy))
                .tracking(-0.55)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.55), radius: 1.5)
                .shadow(color: .black.opacity(0.45), radius: 7, y: 2)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button(action: toggleMuted) {
                        Image(
                            systemName: isMuted
                                ? "speaker.slash.fill"
                                : "speaker.wave.2.fill"
                        )
                        .font(.footnote.weight(.bold))
                        .frame(width: 40, height: 40)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel(isMuted ? "Unmute Replay" : "Mute Replay")

                    Menu {
                        if let musicLabel {
                            Section("Now playing") {
                                Text(musicLabel)
                            }
                        }
                        Button("Hide this story", systemImage: "eye.slash", action: hidePost)
                        Button(
                            "Never show these photos",
                            systemImage: "hand.raised",
                            role: .destructive,
                            action: neverShowMedia
                        )
                        Divider()
                        Button("Settings", systemImage: "gearshape", action: showSettings)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.footnote.weight(.black))
                            .frame(width: 40, height: 40)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("More actions")
                }
            }
        }
    }
}

private struct PostCopyView: View {
    @Environment(AppModel.self) private var model
    let post: PostSpec
    let selectedMediaIndex: Int

    private var count: Int {
        post.archetype == .heroShot ? min(1, post.orderedAssetIDs.count) : post.orderedAssetIDs.count
    }

    /// THE DATE RUNG THE PIPELINE ALREADY CHOSE, and not a fourth calendar.
    ///
    /// `TimePlaceCaption` writes both halves of a post's copy and its structure
    /// IS the answer to which line each fact goes on: a post with a place
    /// headlines the place and subheads the rung, and a post with none
    /// headlines the rung and leaves the subhead empty. So the place is
    /// `post.headline` exactly when `post.subhead` is non-empty, and the rung
    /// is whichever of the two carries it.
    ///
    /// This view used to re-derive the date from the assets' own creation
    /// dates in the capture timezone — a second calendar, in a second face,
    /// answering a question `dateRung` already answers off `memberLocalYearMonths`
    /// with the member-honesty ladder behind it. Two derivations of one fact
    /// is two facts as soon as one of them is wrong, and the ladder is the one
    /// that was tested.
    private var rung: String { post.subhead.isEmpty ? post.headline : post.subhead }

    /// The PLACE, or nothing — see `FeedPostCopy`: a date-led post prints one
    /// line, because the eyebrow has already said the date.
    private var place: String? { post.subhead.isEmpty ? nil : post.headline }

    private var dateLine: String {
        let frames = "\(count) \(count == 1 ? "frame" : "frames")"
        guard !rung.isEmpty else { return frames }
        return "\(rung)  ·  \(frames)"
    }

    var body: some View {
        FeedPostCopy(dateLine: dateLine, place: place)
    }
}

/// THE TWO-LINE COPY BLOCK OF A FEED PAGE — extracted so the intro screen's
/// miniature pages draw copy through the identical view, and since 0821 the
/// only voice in the product that is not a photograph.
///
/// The words behind it are a TIME and a PLACE and nothing a model made up.
///
/// THE 30pt SERIF LASTED ONE NIGHT. It was drawn to be "a place name in a
/// quiet serif over a full-bleed photograph — a magazine's opening spread",
/// and the owner met it on his phone and wrote: "place name too big, i dont
/// like it… location becomes a minimal line in the same quiet register as JUL
/// 5, 2025 · 4 FRAMES. Date-led posts too — no giant serif date. Everything as
/// minimal as the eyebrow." A 37pt display line is a claim about importance,
/// and the important thing on a memory page is the photograph.
///
/// So the lockup is two quiet lines, and the second one is often not there:
///
///   EYEBROW  11pt SF semibold, uppercase, tracked 1.6, white at 78%.
///            Unchanged through three lockups, because this voice was always
///            right. It carries the DATE — the rung `TimePlaceCaption` chose,
///            which is member-honest by construction — and the frame count.
///   PLACE    17pt New York semibold. Present and quiet, clearly subordinate
///            to the picture: a serif at a caption's size reads as a
///            photographer's pencil on the back of a print rather than as a
///            headline. Two lines, scaling down before it truncates, because
///            a place name cut in half is worse than a small one.
///
/// AND NEVER TWO LINES SAYING ONE FACT. A date-led post — one the pipeline
/// could name no place for — prints NOTHING here: the eyebrow has already said
/// the date, and printing it again in a second face is the defect the caption
/// cut left behind (`TimePlaceCaption`'s own closing note, answered here).
///
/// The scrim and the shared shadow are untouched: legibility was already paid
/// for, and a smaller line over the same ground is only ever easier to read.
struct FeedPostCopy: View {
    let dateLine: String
    /// The place, or `nil` for a post that has none — which prints one line.
    let place: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(dateLine)
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.6)
                .textCase(.uppercase)
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)

            // A FIXED 17pt AND NOT A TEXT STYLE, for one reason: every guard in
            // `PageMetrics` that keeps a seam out of the copy is derived from
            // this line's height, and a line that resizes with the reader's
            // type setting would move a guard the composer already solved
            // against. It is the same choice the wordmark and the eyebrow
            // beside it make; the whole chrome is drawn in page points.
            if let place, !place.isEmpty {
                Text(place)
                    .font(.system(size: 17, weight: .semibold, design: .serif))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
        }
        .shadow(color: .black.opacity(0.7), radius: 6, y: 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Story-style position segments: instantly readable, no counter arithmetic.
/// Wide carousels collapse to a dot row so segments never become slivers.
struct CarouselSegments: View {
    let selectedIndex: Int
    let count: Int

    var body: some View {
        Group {
            if count <= 12 {
                HStack(spacing: 4) {
                    ForEach(0..<count, id: \.self) { index in
                        Capsule()
                            .fill(
                                index == selectedIndex
                                    ? .white
                                    : .white.opacity(0.32)
                            )
                            .frame(height: 3)
                    }
                }
            } else {
                HStack(spacing: 5) {
                    ForEach(0..<count, id: \.self) { index in
                        Circle()
                            .fill(
                                index == selectedIndex
                                    ? .white
                                    : .white.opacity(0.32)
                            )
                            .frame(
                                width: index == selectedIndex ? 6 : 4.5,
                                height: index == selectedIndex ? 6 : 4.5
                            )
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .animation(.snappy(duration: 0.22), value: selectedIndex)
        .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Photo \(selectedIndex + 1) of \(count). Swipe left or right.")
    }
}

private struct FeedActionRail: View {
    @Environment(AppModel.self) private var model
    let post: PostSpec

    /// Two actions, no captions under them. Remix is gone entirely, and the
    /// labels went with it: a heart and a share glyph need no explaining, and
    /// the words were costing the photograph a strip down its whole right edge.
    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(spacing: 14) {
                FeedActionButton(
                    label: model.isLiked(post) ? "Liked" : "Like",
                    systemImage: model.isLiked(post) ? "heart.fill" : "heart",
                    tint: model.isLiked(post)
                        ? Color(red: 1, green: 0.24, blue: 0.40)
                        : .white
                ) {
                    model.toggleLike(post)
                }

                FeedActionButton(
                    label: "Share",
                    systemImage: "square.and.arrow.up"
                ) {
                    Task { await model.exportAndShare(post) }
                }
                .disabled(model.exportingPostID != nil)
                .opacity(model.exportingPostID != nil ? 0.5 : 1)
            }
        }
    }
}

struct FeedActionButton: View {
    let label: String
    let systemImage: String
    var tint: Color = .white
    let action: () -> Void
    @State private var bounce = 0

    var body: some View {
        Button {
            bounce += 1
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 19, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(tint)
                .symbolEffect(.bounce, value: bounce)
                .frame(width: 46, height: 46)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }
}

private extension PostArchetype {
    var accessibilityName: String {
        switch self {
        case .tripRecap: "trip recap"
        case .montage: "montage"
        case .photoDump: "photo dump"
        case .heroShot: "hero photo"
        case .thenAndNow: "then and now"
        case .seasonRecap: "season recap"
        }
    }

    var feedTitle: String {
        switch self {
        case .tripRecap: "Trip recap"
        case .montage: "Highlight reel"
        case .photoDump: "Photo carousel"
        case .heroShot: "Standout"
        case .thenAndNow: "Then & now"
        case .seasonRecap: "Season recap"
        }
    }

    var feedSymbol: String {
        switch self {
        case .tripRecap: "map.fill"
        case .montage: "rectangle.stack.fill"
        case .photoDump: "square.stack.3d.up.fill"
        case .heroShot: "sparkles"
        case .thenAndNow: "arrow.left.arrow.right"
        case .seasonRecap: "calendar"
        }
    }
}
