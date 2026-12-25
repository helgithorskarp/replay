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
    /// The page after the tenth post in a build that sells the rest.
    case unlock
}

/// The single active page, observed by every cell so activation flips through
/// SwiftUI observation instead of reconfiguring cells mid-scroll.
@Observable @MainActor
private final class PagerActiveState {
    var activePostID: String?
    /// False while the loved posts are open over the feed. The page keeps its
    /// place and stops playing.
    var isInFront = true
    /// Where each post stands now. Taking one out renumbers every page behind
    /// it, and the pages already built are not built again for that.
    var indexByID: [String: Int] = [:]

    func isActive(_ id: String) -> Bool { isInFront && activePostID == id }
}

struct FeedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var displayScale
    @State private var visiblePostID: String?
    @State private var lastActivatedPostID: String?
    @State private var settingsPresented = false
    @State private var lovedPresented = false
    /// The post whose photographs the reader is being asked about.
    @State private var neverShowCandidate: PostSpec?
    @State private var look = FeedLook()
    /// See `FeedPagerView.recall`.
    @State private var recall = 0
    /// The capsule stands above the caption, which grows with the reader's
    /// text size.
    @ScaledMetric(relativeTo: .body) private var captionHeight: CGFloat = 74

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
        let posts = model.readablePosts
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
        let posts = model.readablePosts

        GeometryReader { viewport in
            ZStack {
                Color.black
                if posts.isEmpty {
                    EmptyFeedView(showSettings: { settingsPresented = true })
                } else {
                    FeedPagerView(
                        posts: posts,
                        feedComplete: model.firstPassComplete,
                        endsAtUnlock: model.waitingPostCount != nil,
                        visiblePostID: $visiblePostID,
                        safeAreaInsets: viewport.safeAreaInsets,
                        model: model
                    )
                    .onAppear {
                        model.rememberFreePosts()
                        let postIDs = model.readablePosts.map(\.id)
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
                            // NOT A PAGE TURN. The pager showing a post is not
                            // the reader choosing it, and treating it as one is
                            // what pinned `queue[0]` forever on a provisional
                            // feed: a launch and no swipe froze a local-only
                            // opening for good. See `AppModel.PostActivation`.
                            programmaticVisiblePostID = initialID
                            activatePost(
                                initialID, previousID: nil, activation: .automatic
                            )
                        }
                    }
                    .onChange(of: visiblePostID) { oldValue, newValue in
                        guard let newValue else { return }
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
                        model.rememberFreePosts()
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
                    .accessibilityHidden(lovedPresented)

                    // Pinned above the pager, so a swipe moves the photograph
                    // and nothing else. Living inside the cell was the reason
                    // the wordmark and controls slid away with each page.
                    FeedHeader(
                        isMuted: model.playback.isSpeakerOff,
                        musicLabel: currentPost.map {
                            model.playbackMusicLabel(for: $0)
                        },
                        toggleMuted: model.toggleMuted,
                        backToTop: model.requestBackToTop,
                        showLoved: { showLoved(true) },
                        showSettings: { settingsPresented = true },
                        story: look.isOnTail ? nil : currentPost.map(storyActions)
                    )
                    .pinnedAsHeader(topInset: viewport.safeAreaInsets.top)
                    .clearsForLooking()
                    .accessibilityHidden(lovedPresented)
                }

                // Outside the branch above: the story that was hidden may have
                // been the only one there was.
                if model.justHidden != nil {
                    UndoCapsule(undo: model.undoHide)
                        .padding(.horizontal, ReplayStyle.margin)
                        .padding(.bottom, ReplayStyle.captionFloor + captionHeight)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .clearsForLooking()
                        .accessibilityHidden(lovedPresented)
                        .transition(.opacity)
                }

                if lovedPresented {
                    LovedFeedView(
                        posts: model.lovedPosts,
                        look: look,
                        safeAreaInsets: viewport.safeAreaInsets,
                        close: { showLoved(false) }
                    )
                    .transition(.opacity)
                }
            }
            .environment(look)
            .animation(ReplayStyle.reducedMotion, value: model.justHidden != nil)
            // Without a notch the safe area is the status bar, and hiding the
            // one would move everything that is measured from the other.
            .statusBarHidden(look.isLooking && viewport.safeAreaInsets.top > 24)
            // The page every layout is planned for. Read inside
            // `ignoresSafeArea`: outside it this is the screen without its
            // status bar and home indicator.
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                guard size.width > 0, size.height > 0 else { return }
                model.devicePageAspect = Double(size.width) / Double(size.height)
            }
            // In here and not on the reader: a reader that ignores the safe
            // area is told that there is none, and the header needs it.
            .ignoresSafeArea()
        }
        .onChange(of: model.requestedVisiblePostID) { _, requested in
            guard let requested else { return }
            // Back to the top and Undo are the app moving, not a read.
            programmaticVisiblePostID = requested
            visiblePostID = requested
            recall += 1
            model.clearVisiblePostRequest()
        }
        // The page every layout is planned for. Read inside `ignoresSafeArea`:
        // outside it this is the screen without its status bar and home
        // indicator, which stretched the photographs of every collage and split
        // pairs that fit.
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            guard size.width > 0, size.height > 0 else { return }
            model.devicePageAspect = Double(size.width) / Double(size.height)
            model.devicePage = (size, displayScale)
        }
        .ignoresSafeArea()
        .sheet(isPresented: $settingsPresented) {
            SettingsView()
        }
        .onChange(of: settingsPresented) { _, open in
            if open { model.cancelShare() }
        }
        #if DEBUG
        .sheet(isPresented: $model.inspectorPresented) {
            DebugInspectorView()
        }
        #endif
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
///
/// The loved posts are the same pager with nothing after the last one.
struct FeedPagerView: UIViewRepresentable {
    enum Kind: String {
        case feed = "feed-page"
        case loved = "loved-page"
    }

    var kind = Kind.feed
    let posts: [PostSpec]
    /// Stored on the representable so appends re-invoke updateUIView when
    /// the pass finishes and the tail card flips from loading to fin.
    let feedComplete: Bool
    let endsAtUnlock: Bool
    @Binding var visiblePostID: String?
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
    final class Coordinator: NSObject, UICollectionViewDelegateFlowLayout,
        UIScrollViewAccessibilityDelegate {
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
        private var lastRecall = 0
        private var lookGestures: FeedLookGestures?
        /// Further than this, a command crossfades instead of flying past
        /// every photograph in between.
        private static let longestJourney = 3

        func install(on collectionView: PagerCollectionView, parent: FeedPagerView) {
            self.collectionView = collectionView
            self.parent = parent
            lastRecall = parent.recall
            collectionView.delegate = self
            lookGestures = FeedLookGestures(
                pager: collectionView,
                look: parent.look,
                isOnPost: { [weak self] in self?.activeState.activePostID != nil },
                holdClip: { [weak self] in self?.parent?.model.playback.holdClip($0) },
                didLetGo: { [weak self] in self?.applyDeferredUpdateIfNeeded() }
            )

            let registration = UICollectionView.CellRegistration<
                PagerPageCell, FeedPage
            > { [weak self] cell, _, page in
                guard let self, let parent = self.parent else { return }
                cell.backgroundConfiguration = .clear()
                cell.contentConfiguration = UIHostingConfiguration {
                    FeedPageCellView(
                        page: page,
                        kind: parent.kind,
                        // The generation the SNAPSHOT was built from, not
                        // whatever the last `updateUIView` carried. A page can
                        // only be dequeued for an id the snapshot holds, and
                        // `lastPosts` is the array that produced it; reading
                        // ahead of the snapshot draws a black page for a post
                        // whose removal has not been applied yet.
                        posts: self.lastPosts,
                        activeState: self.activeState,
                        safeAreaInsets: parent.safeAreaInsets
                    )
                    .environment(parent.model)
                    .environment(parent.look)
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
            let tail: FeedPage = parent.endsAtUnlock
                ? .unlock
                : parent.feedComplete ? .fin : .loadingMore
            let newIDs = Self.postIDs(of: parent.posts)
            let newPages = newIDs.map { FeedPage.post(id: $0) } + tail
            let structureChanged = newPages != pages
            let anchorHolds = !RuleSwitches.isDisabled("feed.anchorHoldsThePage")

            if anchorHolds, structureChanged,
               scrollIsInMotion || parent.look.isLooking,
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
            if structureChanged {
                restoreOffset(to: anchor)
                if anchor == nil { landOnArrivedPost() }
            }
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
                activeState.indexByID = Dictionary(
                    uniqueKeysWithValues: newIDs.enumerated().map { ($1, $0) }
                )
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

        /// A reader waiting on the card at the end has a story slide in under
        /// them when the feed grows. No scroll happened, so nothing else will
        /// say that they are on it.
        private func landOnArrivedPost() {
            guard activeState.activePostID == nil, !readerOwnsScroll,
                  pendingScrollTargetID == nil, currentAnchor() != nil
            else { return }
            // Settling writes the binding, which a view update may not do.
            Task { [weak self] in
                guard let self, let collectionView, !readerOwnsScroll else { return }
                settle(collectionView)
            }
        }

        private func followExternalCommand() {
            guard let collectionView, let parent, hasLaidOut else { return }
            let height = collectionView.bounds.height
            guard height > 0 else { return }
            let superseded = supersededBindingID
            supersededBindingID = nil
            let isRecalled = parent.recall != lastRecall
            lastRecall = parent.recall
            guard let targetID = parent.visiblePostID,
                  let index = pageIDs.firstIndex(of: targetID)
            else { return }
            let onScreenID = onScreenPostID()
            guard FeedPagerRules.isExternalCommand(
                target: targetID,
                lastKnownID: lastKnownID,
                onScreenID: onScreenID
            ) || (isRecalled && targetID != onScreenID) else {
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
            guard isRecalled || targetID != superseded else { return }
            // Never fight a live touch: the settle handler reports where the
            // user actually lands and the binding follows.
            guard !readerOwnsScroll else { return }
            let distance = abs(index - offsetPage(height: height, in: collectionView))
            let isNear = distance <= Self.longestJourney
                && !UIAccessibility.isReduceMotionEnabled
            let move = {
                self.scroll(
                    to: index,
                    id: targetID,
                    animated: self.hasPlacedInitialPage && isNear,
                    height: height,
                    in: collectionView
                )
            }
            if hasPlacedInitialPage, !isNear {
                collectionView.crossfade(move)
                parent.look.isOnTail = false
            } else {
                move()
            }
            hasPlacedInitialPage = true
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

        /// Spoken after a three-finger swipe, in place of "Page 3 of 104".
        func accessibilityScrollStatus(for scrollView: UIScrollView) -> String? {
            guard let id = currentAnchor()?.id,
                  let index = pageIDs.firstIndex(of: id) else { return nil }
            return "Post \(index + 1) of \(pageIDs.count)"
        }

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

        /// VoiceOver moves the page to follow its cursor and reports no
        /// landing. Whatever is lined up with the screen has landed.
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard UIAccessibility.isVoiceOverRunning, !scrollIsInMotion,
                  pendingScrollTargetID == nil, hasPlacedInitialPage,
                  let anchor = currentAnchor(), anchor.id != activeState.activePostID,
                  abs(scrollView.contentOffset.y
                      - CGFloat(anchor.index) * scrollView.bounds.height) < 1
            else { return }
            Task { [weak self] in
                guard let self, let collectionView, !readerOwnsScroll,
                      currentAnchor()?.id == anchor.id else { return }
                settle(collectionView)
            }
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
                // Here and not only in `didShowPost`, which the binding reaches
                // one update later: long enough for a sheet to open.
                parent?.model.cancelShare(unlessShowing: id)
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
                parent?.look.isOnTail = true
                activeState.activePostID = nil
                parent?.model.cancelShare()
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
        layer.removeAllAnimations()
        layer.sublayerTransform = CATransform3DIdentity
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
    @Environment(AppModel.self) private var model
    let page: FeedPage
    let kind: FeedPagerView.Kind
    let posts: [PostSpec]
    let activeState: PagerActiveState
    let safeAreaInsets: EdgeInsets

    var body: some View {
        switch page {
        case let .post(id):
            if let post = posts.first(where: { $0.id == id }) {
                let index = activeState.indexByID[id] ?? 0
                PostPage(
                    post: post,
                    position: index + 1,
                    canHide: kind == .feed,
                    isActive: activeState.isActive(id),
                    safeAreaInsets: safeAreaInsets
                )
                // Explicit per-post identity: without it a recycled cell's
                // SwiftUI tree keeps the previous post's @State (carousel
                // position, loaded images) because PostPage is structurally
                // identical across posts.
                .id(id)
                // Positional identifier lets UI tests assert exactly which
                // page is on screen after a gesture.
                .accessibilityIdentifier("\(kind.rawValue)-\(index)")
            } else {
                Color.black
            }
        case .loadingMore:
            LoadingMorePageView(safeAreaInsets: safeAreaInsets)
                .accessibilityIdentifier("feed-page-loading-more")
        case .fin:
            FinPageView(safeAreaInsets: safeAreaInsets)
                .accessibilityIdentifier("feed-page-fin")
        case .unlock:
            if let store = model.purchases {
                UnlockPageView(
                    store: store,
                    waiting: model.waitingPostCount ?? 0,
                    feedComplete: model.firstPassComplete,
                    safeAreaInsets: safeAreaInsets
                )
                .accessibilityIdentifier("feed-page-unlock")
            }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let post: PostSpec
    /// Counted from one, for VoiceOver.
    let position: Int
    let canHide: Bool
    let isActive: Bool
    let safeAreaInsets: EdgeInsets
    @State private var selectedMediaIndex = 0
    @State private var heartBurstID = 0
    @State private var heartBurstVisible = false
    @State private var clipTaps = 0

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
                // Never takes a heart away: the second double tap means the
                // same as the first.
                if model.isLiked(post) {
                    Haptics.heart()
                } else {
                    model.toggleLike(post)
                }
                heartBurstID += 1
                withAnimation(
                    reduceMotion
                        ? ReplayStyle.chrome
                        : .spring(duration: 0.32, bounce: 0.5)
                ) {
                    heartBurstVisible = true
                }
            }
            // Registered after the double-tap so a like never also toggles
            // sound. Only meaningful while a video page is on screen.
            .onTapGesture {
                guard visibleVideoAssetID != nil else { return }
                model.toggleClipSound()
                clipTaps += 1
            }

            ClipSoundBadge(
                clipID: isActive ? visibleVideoAssetID : nil,
                hasSound: model.playback.clipHasSound,
                isHeard: model.playback.isClipHeard,
                taps: clipTaps
            )

            if heartBurstVisible {
                Image(systemName: "heart.fill")
                    .font(.system(size: 104))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .scale(scale: 0.4).combined(with: .opacity)
                    )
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
                safeAreaInsets: safeAreaInsets
            )
            .clearsForLooking()
        }
        .background(.black)
        .clipped()
        .accessibilityElement(children: .contain)
    }
}

private struct ProtectedOverlay: View {
    @Environment(AppModel.self) private var model
    let post: PostSpec
    let selectedMediaIndex: Int
    let safeAreaInsets: EdgeInsets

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
                    .padding(.horizontal, ReplayStyle.margin)
                    .padding(.top, ReplayStyle.headerFloor(safeArea: safeAreaInsets.top) + 8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }

                Spacer(minLength: 24)

                HStack(alignment: .bottom, spacing: 14) {
                    // Display-only copy must not claim touches: a swipe that
                    // starts on the caption belongs to the carousel beneath,
                    // not to the vertical pager behind everything.
                    PostCopyView(post: post)
                    .allowsHitTesting(false)
                    // Already in the sentence VoiceOver reads for the post.
                    .accessibilityHidden(true)

                    FeedActionRail(
                        post: post,
                        page: max(0, min(selectedMediaIndex, mediaCount - 1))
                    )
                }
                .padding(.horizontal, ReplayStyle.margin)
                .padding(.bottom, ReplayStyle.captionFloor)
            }
        }
        .foregroundStyle(.white)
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
    /// The intro has nothing to put in the menu.
    var showsMenu = true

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
                        .font(ReplayStyle.headerGlyph)
                        .frame(width: ReplayStyle.button, height: ReplayStyle.button)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel(isMuted ? "Unmute Replay" : "Mute Replay")

                    if showsMenu {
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
                                .font(ReplayStyle.headerGlyph)
                                .frame(width: ReplayStyle.button, height: ReplayStyle.button)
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
}

/// The caption's two facts, as the pipeline chose them. A post with a place
/// carries the place in its headline and the date beneath it; one without
/// carries the date in its headline and nothing beneath.
private struct PostCopyView: View {
    let post: PostSpec

    var body: some View {
        if post.subhead.isEmpty {
            FeedPostCopy(place: nil, date: post.headline)
        } else {
            FeedPostCopy(place: post.headline, date: post.subhead)
        }
    }
}

/// Story-style position segments: instantly readable, no counter arithmetic.
/// Wide carousels collapse to a dot row so segments never become slivers.
struct CarouselSegments: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: selectedIndex)
        .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Photo \(selectedIndex + 1) of \(count). Swipe left or right.")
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
