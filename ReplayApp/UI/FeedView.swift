import ReplayCore
import SwiftUI
import UIKit

/// One entry in the vertical pager: a story page, the still-building card, or the
/// closing card. "All caught up" exists only once the pass is complete; before
/// that the feed says more is on the way.
enum FeedPage: Hashable {
    case post(id: String)
    case loadingMore
    case fin
    /// The page after the tenth post in a build that sells the rest.
    case unlock
}

/// Where one pager stands, observed by its pages and by its foot, so a turned
/// page reaches them through SwiftUI's observation instead of configuring cells
/// again in the middle of a swipe.
@Observable @MainActor
final class PagerState {
    let kind: FeedPagerView.Kind
    /// The post that plays. It follows when the pager comes to rest.
    fileprivate(set) var activePostID: String?
    /// The post under the middle of the glass, which the heart and share at the
    /// foot are about. It changes half way through a swipe, and is nil on the
    /// card at the end.
    fileprivate(set) var front: PostSpec?
    /// A heart is on its way to its button, which fills when it gets there.
    fileprivate(set) var heartIsFlying = false
    fileprivate(set) var heartsLanded = 0
    /// False while the loved posts are open over the feed. The page keeps its
    /// place and stops playing.
    fileprivate(set) var isInFront = true
    /// Where each post stands now. Taking one out renumbers every page behind
    /// it, and the pages already built are not built again for that.
    fileprivate(set) var indexByID: [String: Int] = [:]

    /// Where the last message at the foot stood.
    @ObservationIgnored var messageFrame: CGRect?
    /// The words of each page that has been on the glass.
    @ObservationIgnored private var captions: [String: CaptionButton] = [:]
    /// How far each of them has gone up.
    @ObservationIgnored private var departures: [String: PageDeparture] = [:]
    /// False while a page is on its way.
    @ObservationIgnored fileprivate(set) var isStill: () -> Bool = { true }
    /// The reader is going to another post.
    @ObservationIgnored fileprivate(set) var isTurning: () -> Bool = { false }
    /// Shows a heart where a finger was; true for a post that had none.
    @ObservationIgnored fileprivate(set) var giveHeart: (CGPoint, Bool) -> Void = { _, _ in }
    /// Shows the edge of the next post, or of the next page of this one.
    @ObservationIgnored fileprivate(set) var nudge: (Axis) async -> Bool = { _ in false }

    init(kind: FeedPagerView.Kind) { self.kind = kind }

    func isActive(_ id: String) -> Bool { isInFront && activePostID == id }

    func caption(of id: String) -> CaptionButton {
        if let known = captions[id] { return known }
        let new = CaptionButton()
        captions[id] = new
        return new
    }

    func departure(of id: String) -> PageDeparture {
        if let known = departures[id] { return known }
        let new = PageDeparture()
        departures[id] = new
        return new
    }

    /// The words under a finger, when a tap on them leads to their place on the
    /// earth.
    fileprivate func caption(
        at point: CGPoint, over look: FeedLook, in model: AppModel
    ) -> CaptionButton? {
        guard let front, isStill(), !look.isClear, message(of: look) == nil else { return nil }
        let words = caption(of: front.id)
        let page = model.carouselPage(for: front.id)
        return words.contains(point) && model.photographOnEarth(of: front, page: page) != nil ? words : nil
    }

    /// What is said over this pager, on glass of its own. The loved posts have
    /// nothing to teach, and nothing to undo but a heart that was taken away.
    func message(of look: FeedLook) -> FeedMessage? {
        let message = look.messages.current
        return switch message {
        case .place: nil
        case .sound, .song: message
        case .unloved: kind == .loved ? message : nil
        default: kind == .feed ? message : nil
        }
    }
}

struct FeedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @State private var visiblePostID: String?
    /// The visit the pager was last placed for.
    @State private var placedVisit: Int?
    @State private var lastActivatedPostID: String?
    /// A post that came by itself into a feed still being made. It is read once it has
    /// stood in front for a moment, also when the feed was finished meanwhile.
    @State private var unreadPostID: String?
    @State private var settingsPresented = false
    /// The post whose photographs the reader is being asked about.
    @State private var neverShowCandidate: PostSpec?
    @State private var look = FeedLook()
    /// See `FeedPagerView.recall`.
    @State private var recall = 0
    /// A post this view is about to select on the reader's behalf. The pager
    /// binding cannot tell a swipe from an assignment, and the reveal lock
    /// must: while the feed is still a draft, only a thumb may deepen it.
    @State private var programmaticVisiblePostID: String?
    /// Where they were when they tapped the name.
    @State private var leftForTheTop: String?

    /// Where the feed was when the reader last put it down. Core's
    /// `lastShownPositions` cannot serve, because it is a generation-time cooldown
    /// that every rebuild wipes.
    ///
    /// Written only for a reader's own turn: activations the app makes would turn a
    /// position nobody chose into a resume target. Read once per process, see
    /// `AppModel.launchOpening(in:)`.
    @AppStorage("replay.resumePostID") private var resumePostID = ""

    private var lovedPresented: Bool { model.lovedShelf != nil }

    /// The post the pinned chrome acts on. The chrome lives above the pager so
    /// it cannot slide away with a page, which means its per-post actions have
    /// to be resolved here rather than inside a cell.
    private var currentPost: PostSpec? {
        // One read of the property, since the chrome asks on every body pass.
        let posts = model.readablePosts
        guard let visiblePostID else { return posts.first }
        // Never the first post for an unknown one: "Hide" would act on it.
        return posts.first { $0.id == visiblePostID }
    }

    var body: some View {
        @Bindable var model = model
        // One read for the whole body pass; nothing can change the model in between.
        // `onAppear` below reads again, because it fires after this body has been
        // handed off and must see the feed as it is then.
        let posts = model.readablePosts

        RoomReader { viewport in
            ZStack {
                Color.black
                if posts.isEmpty || model.phase == .emptyLibrary {
                    EmptyFeedView(showSettings: { settingsPresented = true })
                        .onAppear {
                            // The song and the clip belonged to a post, and there is no
                            // speaker here to turn them off with. With Loved open over
                            // it, they are Loved's.
                            if !lovedPresented {
                                model.playback.transitionMusic(to: nil)
                                model.playback.suspendVideoPlayback()
                            }
                            // Undo shows the same post, and it has to begin again.
                            lastActivatedPostID = nil
                        }
                } else {
                    FeedPagerView(
                        posts: posts,
                        feedComplete: model.feedIsWhole,
                        endsAtUnlock: model.isWorthAsking,
                        isInFront: !lovedPresented,
                        recall: recall,
                        look: look,
                        isAway: look.visit != nil,
                        visiblePostID: $visiblePostID,
                        safeAreaInsets: viewport.safeAreaInsets,
                        model: model
                    )
                    .onAppear {
                        // Asked here once: what this view remembers from the
                        // last visit still reads as it was until the update
                        // that is clearing it has finished.
                        let isNewVisit = placedVisit != model.visitNumber
                        if isNewVisit {
                            placedVisit = model.visitNumber
                            lastActivatedPostID = nil
                            // It was asked about a post of the last visit.
                            neverShowCandidate = nil
                            look.showTop()
                        }
                        model.rememberFreePosts()
                        let postIDs = model.readablePosts.map(\.id)
                        // The feed opens at the top unless the app was just here.
                        // `FeedOpenPolicy` owns that rule and its clock. A resume target
                        // counts only if the post still exists.
                        let opening = model.launchOpening(in: postIDs)
                        let keptID = isNewVisit ? nil : visiblePostID
                        let initialID = keptID.flatMap {
                            postIDs.contains($0) ? $0 : nil
                        } ?? opening.postID
                            // See `AppModel.openVisit`.
                            ?? postIDs.first { model.visitNumber > 0 && $0 == resumePostID }
                            ?? model.openingPostID
                        visiblePostID = initialID
                        model.markFeedOpen(
                            postID: initialID,
                            index: initialID
                                .flatMap { postIDs.firstIndex(of: $0) } ?? -1,
                            resumed: initialID != nil
                                && initialID == opening.postID
                        )
                        if let initialID {
                            // Not a page turn: showing a post is not the reader choosing it.
                            // Treating it as a choice would pin the first post of a
                            // provisional feed for good. See `AppModel.PostActivation`.
                            programmaticVisiblePostID = initialID
                            activatePost(
                                initialID, previousID: nil, activation: .automatic
                            )
                        }
                    }
                    .onChange(of: visiblePostID) { oldValue, newValue in
                        guard let newValue else { return }
                        // A post this view put here (resume, "back to the top",
                        // a hide reconciling the visible page) arrives through
                        // the same binding as a swipe. Only the swipe is a read.
                        let activation: AppModel.PostActivation =
                            newValue == programmaticVisiblePostID
                                ? .automatic
                                : .readerTurn
                        programmaticVisiblePostID = nil
                        // They have gone on from there.
                        if activation == .readerTurn { look.messages.withdraw(.wentUp) }
                        activatePost(
                            newValue, previousID: oldValue, activation: activation
                        )
                    }
                    .onChange(of: posts.map(\.id)) { oldIDs, newIDs in
                        model.rememberFreePosts()
                        reconcileVisiblePost(from: oldIDs, to: newIDs)
                    }
                    .task(id: lovedPresented || model.isArriving ? nil : visiblePostID) {
                        guard let visiblePostID, !lovedPresented, !model.isArriving,
                              (try? await Task.sleep(for: .seconds(1))) != nil,
                              unreadPostID == visiblePostID, !look.isOnTail else { return }
                        model.didShowPost(id: visiblePostID, activation: .automatic, hasRested: true)
                    }
                    .accessibilityHidden(lovedPresented || look.visit != nil)
                    // A new visit is a new pager, placed at its first page
                    // rather than scrolled there. Outside everything above, so
                    // all of it begins again.
                    .id(model.visitNumber)

                    PlaceOnEarth(
                        kind: .feed,
                        front: lovedPresented ? nil : posts.first { $0.id == visiblePostID }?.id
                    )
                    .id(model.visitNumber)

                    // Pinned above the pager, so a swipe moves the photograph and
                    // nothing else.
                    FeedHeader(
                        isMuted: model.playback.isSpeakerOff,
                        toggleMuted: { model.toggleMuted(naming: look) },
                        song: model.songHeard,
                        backToTop: goToTheTop,
                        showLoved: { showLoved(true) },
                        showSettings: { settingsPresented = true },
                        story: look.isOnTail ? nil : currentPost.map(storyActions)
                    )
                    .pinnedAsHeader()
                    .accessibilityHidden(lovedPresented)
                }

                if let shelf = model.lovedShelf {
                    LovedFeedView(
                        posts: shelf,
                        look: look,
                        safeAreaInsets: viewport.safeAreaInsets,
                        close: { showLoved(false) }
                    )
                    .transition(.opacity)
                }
            }
            .environment(look)
            .animation(ReplayStyle.appearing, value: model.justHidden != nil)
            // The clock comes and goes with the top. Without a notch the safe
            // area is the status bar, and hiding the one would move everything
            // that is measured from the other.
            .statusBarHidden(
                !look.showsTop && !look.isArriving && !ReplayStyle.keepsItsClock
            )
            // In here and not on the reader: a reader that ignores the safe
            // area is told that there is none, and the pages of words need it.
            .ignoresSafeArea()
        }
        .onChange(of: voiceOver || switchControl || typeSize.isAccessibilitySize, initial: true) {
            look.topStands = $1
        }
        .onChange(of: model.isArriving, initial: true) { look.isArriving = $1 }
        .onChange(of: model.justHidden != nil) { _, canUndo in
            canUndo ? look.messages.say(.hidden) : look.messages.withdraw(.hidden)
        }
        .task(id: model.storageIsFull && !model.isWaiting) {
            if Listener.isSlow, !model.storageIsFull { look.messages.withdraw(.almostFull) }
            // Once, when it becomes true, and never over the first glance.
            guard model.storageIsFull, !model.isWaiting,
                  await look.rest(for: .seconds(2)) else { return }
            look.messages.sayAlmostFull()
        }
        .onChange(of: look.messages.answered) { _, message in
            guard let message else { return }
            look.messages.answered = nil
            look.messages.withdraw(message)
            switch message {
            case .hidden:
                // It may have waited behind this one, and they leave the top again.
                look.messages.withdraw(.wentUp)
                model.undoHide()
            case .almostFull: settingsPresented = true
            case .unloved: model.giveTheHeartBack()
            case .wentUp:
                guard model.readablePosts.contains(where: { $0.id == leftForTheTop }) else { break }
                model.requestVisiblePost(leftForTheTop)
            case .kept:
                FeedLesson.learnt(FeedMessages.hasReadKeptKey)
                showLoved(true)
            case .song, .sound, .hold, .swipe, .top, .place: break
            }
        }
        .onChange(of: model.songHeard) { look.messages.hears($1) }
        .onChange(of: secondWait) { was, _ in
            if let was { sayHowItEnded(was) }
        }
        .onChange(of: model.requestedVisiblePostID) { _, requested in
            guard let requested else { return }
            // Back to the top and Undo are the app moving, not a read.
            programmaticVisiblePostID = requested
            visiblePostID = requested
            // And yet somebody asked to be there.
            resumePostID = requested
            recall += 1
            // Undo can be quicker than the pager is gone, which then never appears
            // anew and would leave the only post without its song.
            if lastActivatedPostID == nil {
                activatePost(requested, previousID: nil, activation: .automatic)
            }
            model.clearVisiblePostRequest()
        }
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
        .alert(
            neverShowCandidate.map { model.neverShowWording(for: $0).question } ?? "",
            isPresented: Binding(
                get: { neverShowCandidate != nil },
                set: { if !$0 { neverShowCandidate = nil } }
            ),
            presenting: neverShowCandidate
        ) { post in
            Button("Never show", role: .destructive) { model.neverShowMedia(in: post) }
            Button("Cancel", role: .cancel) {}
        } message: { post in
            Text(model.neverShowWording(for: post).explanation)
        }
    }

    /// Where somebody stands who waits for a post, once there has been a feed or an answer.
    private var secondWait: SecondWait? {
        if model.phase == .emptyLibrary { return model.isLookingAtPhotos ? .withoutAFeed : nil }
        guard look.isOnTail, !model.isWorthAsking else { return nil }
        return model.isWaitedForAtTheEnd || !model.feedIsWhole ? .behindTheLastPost : nil
    }

    /// The page has changed without a word, and the cursor was on what has gone. Said when
    /// it stands. A post that came behind the last one is said by the pager, which shows it.
    private func sayHowItEnded(_ wait: SecondWait) {
        Task {
            try? await Task.sleep(for: Listener.leaving)
            guard secondWait == nil, !lovedPresented, !look.isCovered, model.showsTheFeed else { return }
            let isThere = model.phase == .ready && !look.isOnTail
            guard !isThere || wait == .withoutAFeed else { return }
            Listener.say(isThere ? SecondWait.brought : SecondWait.broughtNothing, first: true)
            Listener.goTo(in: { ReplayRootView.window }) {
                // The name of the app is a heading too, and up here a button.
                isThere ? $0.accessibilityTraits.contains(.image)
                    : $0.accessibilityTraits.contains(.header) && !$0.accessibilityTraits.contains(.button)
                        && $0.accessibilityLabel != Wordmark.name
            }
        }
    }

    /// The name in the corner is touched out of curiosity too. Whoever was further down than a
    /// swipe or two is told what happened, and can go back.
    private func goToTheTop() {
        if let visiblePostID, model.isFarFromTheOpening(visiblePostID) {
            leftForTheTop = visiblePostID
            look.messages.sayWithUndo(.wentUp)
        }
        model.requestBackToTop()
    }

    private func storyActions(for post: PostSpec) -> FeedHeader.StoryActions {
        FeedHeader.StoryActions(
            anotherSong: model.canPlayAnotherSong ? {
                look.messages.awaitSong(insteadOf: model.songHeard)
                model.playAnotherSong(for: post)
            } : nil,
            neverShowTitle: model.neverShowWording(for: post).menuTitle,
            hide: { model.hide(post: post) },
            neverShow: { neverShowCandidate = post }
        )
    }

    /// The feed stays where it is underneath, silent, and takes the sound back
    /// when it is uncovered.
    private func showLoved(_ isShown: Bool) {
        model.cancelShare()
        model.playback.suspendVideoPlayback()
        // The way out stands up there.
        if isShown { look.showTop() }
        withAnimation(ReplayStyle.reducedMotion) {
            model.lovedShelf = isShown ? model.lovedPosts : nil
        }
        if !isShown {
            // The feed can have lost its last post meanwhile, and then there is
            // nothing under Loved for a song to belong to.
            let post = model.phase == .emptyLibrary ? nil : currentPost
            model.playback.transitionMusic(
                to: post.flatMap { model.song(for: $0, in: model.posts)?.url }
            )
        }
    }

    private func activatePost(
        _ id: String,
        previousID: String?,
        activation: AppModel.PostActivation = .readerTurn
    ) {
        guard lastActivatedPostID != id else { return }
        // Everywhere else `didShowPost` calls it read at once.
        unreadPostID = activation == .automatic && model.feedIsProvisional ? id : nil
        model.didShowPost(id: id, previousID: previousID, activation: activation)
        lastActivatedPostID = id
        // Only a reader leaves a place to come back to. Recording an automatic
        // activation would make the next launch resume to a position nobody chose,
        // and each launch would record it again.
        guard activation == .readerTurn else { return }
        resumePostID = id
    }

    private func reconcileVisiblePost(from oldIDs: [String], to newIDs: [String]) {
        guard !newIDs.isEmpty else {
            visiblePostID = nil
            lastActivatedPostID = nil
            return
        }
        // For one that was in neither feed the pager knows where they are.
        guard let visiblePostID, !newIDs.contains(visiblePostID),
              let place = FeedPagerRules.place(of: visiblePostID, in: oldIDs, now: newIDs)
        else { return }
        let replacementID = newIDs[place]
        // They are still where they were, and the story there is this one now.
        // The old place no longer exists, and the next launch would take that
        // for having none.
        if resumePostID == visiblePostID { resumePostID = replacementID }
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

/// The waits after the first one, and how they end for whoever listens.
private enum SecondWait {
    case withoutAFeed, behindTheLastPost

    static let brought = "Here is a new post."
    static let broughtNothing = "No new post this time."
}

/// A UIKit paging collection view: `isPagingEnabled` settles every release on the
/// same curve however hard the fling and cannot skip a page, whereas SwiftUI's
/// `.paging` settle inherits the gesture's velocity. UIKit also arbitrates the
/// vertical pan against the horizontal carousels, so no drag lock is needed.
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
    var feedComplete = true
    var endsAtUnlock = false
    var isInFront = true
    /// Counts the app's own requests for a page. A new count is a command even
    /// when it names the page last read: that is where "Back to the top" goes
    /// from the card after a feed of one story.
    var recall = 0
    let look: FeedLook
    /// The photograph in front has closed into its light, or still opens out of it.
    let isAway: Bool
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
        private var activeState = PagerState(kind: .feed)
        /// The page `PagerState.front` was read from.
        private var frontIndex: Int?
        /// The feed changed, and the reader's page is put back under their eyes.
        private var isPuttingBack = false
        /// The page a finger is uncovering.
        private var uncoveredID: String?
        private var foot: PagerFoot?
        private let pageNudge = PageNudge()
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
        /// Until the feed has been placed once, a command is a placement and not a
        /// journey: the launch restore must not scroll visibly from the top to the
        /// resumed post. Later commands, such as "Back to the top", animate.
        private var hasPlacedInitialPage = false
        private var lastRecall = 0
        /// The app has asked for a page and has not been taken there yet.
        private var isOwedACommand: Bool { parent.map { $0.recall != lastRecall } ?? false }
        private var lookGestures: FeedLookGestures?
        /// Further than this, a command crossfades instead of flying past
        /// every photograph in between.
        private static let longestJourney = 3

        /// Tells the pinned parts which post is under the middle of the glass.
        /// Called on every step of a scroll and does nothing on nearly all.
        ///
        /// Going on sends the top away and going back brings it, but only when
        /// somebody goes: a feed that changes around its reader does neither.
        private func followFront(anew: Bool = false) {
            guard hasLaidOut, let collectionView, let parent,
                  collectionView.bounds.height > 0, !pages.isEmpty else { return }
            followDeparture(in: collectionView)
            let index = min(max(0, offsetPage(
                height: collectionView.bounds.height, in: collectionView
            )), pages.count - 1)
            guard anew || index != frontIndex else { return }
            if !anew, !isPuttingBack, let frontIndex {
                parent.look.messages.leavePost()
                if index < frontIndex {
                    if !parent.look.showsTop { FeedLesson.learnt(FeedLesson.hasBroughtTheTopKey) }
                    parent.look.showTop()
                } else if scrollIsInMotion, parent.kind == .feed {
                    // Over the loved posts it is the way out, and stays.
                    parent.look.leaveTop()
                }
            }
            frontIndex = index
            let id = pageIDs.indices.contains(index) ? pageIDs[index] : nil
            let post = id.flatMap { id in lastPosts.first { $0.id == id } }
            // The post that was loved went without a page being turned. The words about it
            // go with it, whether a clock would end them or not.
            if parent.kind == .feed, activeState.front?.id != id {
                parent.look.messages.withdraw(.kept)
            }
            if activeState.front != post { activeState.front = post }
            // Loved opens over the feed with a pager of its own, and says
            // nothing about the card the feed is waiting on.
            if parent.kind == .feed, parent.look.isOnTail != (id == nil) {
                parent.look.isOnTail = id == nil
            }
        }

        /// Tells the page at the top of the glass how far it has gone, and the one
        /// below it that it has not begun to.
        private func followDeparture(in collectionView: UICollectionView) {
            let height = collectionView.bounds.height, offset = collectionView.contentOffset.y
            let first = Int((offset / height).rounded(.down))
            for index in [first, first + 1] where pageIDs.indices.contains(index) {
                activeState.departure(of: pageIDs[index])
                    .follow(max(0, offset - CGFloat(index) * height))
            }
        }

        /// Nothing moves, or the page has as good as landed.
        private var isStill: Bool {
            guard let collectionView, collectionView.bounds.height > 0 else { return false }
            if !scrollIsInMotion, pendingScrollTargetID == nil { return true }
            let height = collectionView.bounds.height, offset = collectionView.contentOffset.y
            return abs(offset - (offset / height).rounded() * height) < 8
        }

        /// The foot's buttons, for a finger that is not turning the page: a
        /// heart given while the photographs move could go to the wrong one, and
        /// share stands where the way back from the earth was a moment ago.
        private func isAButton(at point: CGPoint) -> Bool {
            guard let parent, !parent.look.isClear, parent.look.visit == nil, isStill
            else { return false }
            if activeState.front != nil, isAtTheCapsule(point) { return true }
            return activeState.message(of: parent.look)?.action != nil
                && activeState.messageFrame?.contains(point) == true
        }

        /// Where the heart and share stand, whether or not they can be pressed now.
        private func isAtTheCapsule(_ point: CGPoint) -> Bool {
            guard let page = collectionView?.bounds.size else { return false }
            let line = page.height - ReplayStyle.footCentre, size = ReplayStyle.capsule
            let capsule = CGRect(
                x: page.width - ReplayStyle.margin - size.width,
                y: line - size.height / 2, width: size.width, height: size.height
            )
            // A finger that just misses a button did not mean the photograph.
            return capsule.insetBy(dx: -8, dy: -8).contains(point)
        }

        private func nudge(_ axis: Axis) async -> Bool {
            guard let collectionView, hasLaidOut, !readerOwnsScroll,
                  pendingScrollTargetID == nil else { return false }
            switch axis {
            case .vertical:
                let next = (frontIndex ?? 0) + 1
                let ground = groundAbove(next)
                return await pageNudge.run(on: collectionView, by: CGPoint(x: 0, y: 40)) {
                    [weak collectionView] in
                    collectionView?.cellForItem(at: IndexPath(item: next, section: 0))
                        .map { PageNudge.Coming(page: $0, ground: ground) }
                }
            case .horizontal:
                let middle = CGPoint(x: collectionView.bounds.midX, y: collectionView.bounds.midY)
                guard let carousel = collectionView.indexPathForItem(at: middle)
                    .flatMap(collectionView.cellForItem)?.firstScrollView
                else { return false }
                return await pageNudge.run(on: carousel, by: CGPoint(x: 28, y: 0))
            }
        }

        /// How much bare ground the first page of a post has above its pictures.
        private func groundAbove(_ index: Int) -> CGFloat {
            guard let model = parent?.model, pageIDs.indices.contains(index),
                  let post = lastPosts.first(where: { $0.id == pageIDs[index] })
            else { return 0 }
            let pictures = model.plannedPages(for: post).first?.pictures(on: model.devicePage)
            return CGFloat(pictures?.map(\.y).min() ?? 0)
        }

        private func giveHeart(at point: CGPoint, isNew: Bool) {
            guard isNew else { foot?.giveHeart(at: point, landed: nil); return }
            activeState.heartIsFlying = true
            foot?.giveHeart(at: point) { [activeState] in
                activeState.heartIsFlying = false
                activeState.heartsLanded += 1
            }
        }

        func install(on collectionView: PagerCollectionView, parent: FeedPagerView) {
            self.collectionView = collectionView
            self.parent = parent
            lastRecall = parent.recall
            activeState = PagerState(kind: parent.kind)
            activeState.isStill = { [weak self] in self?.isStill ?? true }
            activeState.isTurning = { [weak self] in self?.scrollIsInMotion ?? false }
            activeState.giveHeart = { [weak self] in self?.giveHeart(at: $0, isNew: $1) }
            activeState.nudge = { [weak self] in await self?.nudge($0) ?? false }
            collectionView.delegate = self
            lookGestures = FeedLookGestures(
                pager: collectionView,
                look: parent.look,
                isOnPost: { [weak self] in self?.activeState.activePostID != nil },
                didTouch: { [weak self] in
                    self?.parent?.look.touched()
                    self?.pageNudge.stop()
                },
                didLetGo: { [weak self] in self?.applyDeferredUpdateIfNeeded() }
            )
            parent.model.movesAPage[parent.kind] = { [weak self] in
                self?.lookGestures?.isScrolling ?? false
            }

            collectionView.addGestureRecognizer(CaptionPress { [weak self] point in
                // At the accessibility sizes the room of the words reaches under
                // the heart and share, also while they are only coming back.
                guard let self, let parent = self.parent, !isAtTheCapsule(point)
                else { return nil }
                return activeState.caption(at: point, over: parent.look, in: parent.model)
            } tapped: { [weak self] in
                guard let parent = self?.parent, let front = self?.activeState.front else { return }
                parent.look.showOnTheEarth(front, of: parent.kind, in: parent.model)
            })

            let registration = UICollectionView.CellRegistration<
                PagerPageCell, FeedPage
            > { [weak self] cell, _, page in
                guard let self, let parent = self.parent else { return }
                cell.backgroundConfiguration = .clear()
                cell.contentConfiguration = UIHostingConfiguration {
                    FeedPageCellView(
                        page: page,
                        // The generation the snapshot was built from, not
                        // whatever the last `updateUIView` carried. A page can
                        // only be dequeued for an id the snapshot holds, and
                        // `lastPosts` is the array that produced it; reading
                        // ahead of the snapshot draws a black page for a post
                        // whose removal has not been applied yet.
                        posts: self.lastPosts,
                        pager: self.activeState,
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
            NotificationCenter.default.addObserver(
                self, selector: #selector(landBeforeLeaving),
                name: UIApplication.didEnterBackgroundNotification, object: nil
            )
            collectionView.onLayoutSizeChange = { [weak self] in
                self?.boundsChanged()
            }
            let foot = PagerFoot(content: UIHostingConfiguration {
                FeedFoot(pager: activeState)
                    .environment(parent.model)
                    .environment(parent.look)
                    .ignoresSafeArea()
            }.margins(.all, 0).makeContentView()) { [weak self] in
                self?.isAButton(at: $0) == true
            }
            self.foot = foot
            collectionView.foot = foot
            update(parent: parent)
        }

        // `visiblePostID` is written only when a swipe settles, so between two
        // landings it names the page the reader left. During the first pass every
        // publish changes the page list, so the offset, not the binding, says where
        // the reader is: a republished feed keeps the reader's page by its ID. The
        // binding is followed only when it matches neither this coordinator's record
        // nor the offset (back to the top, or a hide). A live gesture is never
        // interrupted; what changes further down applies at once.
        // `REPLAY_DISABLE=feed.anchorHoldsThePage` turns this off.
        func update(parent: FeedPagerView) {
            if self.parent?.isAway == true, !parent.isAway, parent.isInFront { returnTheCursor() }
            self.parent = parent
            if activeState.isInFront != parent.isInFront {
                activeState.isInFront = parent.isInFront
            }
            let tail: [FeedPage] = parent.kind == .loved
                ? []
                : [parent.endsAtUnlock
                    ? .unlock
                    : parent.feedComplete ? .fin : .loadingMore]
            let newIDs = Self.postIDs(of: parent.posts)
            let newPages = newIDs.map { FeedPage.post(id: $0) } + tail
            let structureChanged = newPages != pages
            let anchorHolds = !RuleSwitches.isDisabled("feed.anchorHoldsThePage")

            if anchorHolds, structureChanged,
               scrollIsInMotion || parent.look.isLooking,
               !FeedPagerRules.keeps(
                   pageIDs, through: parent.look.isLooking ? pageIDs.count : comingPage,
                   in: newIDs
               ) {
                deferredStructuralUpdate = true
                return
            }

            // Read where the reader is before the apply moves the indices out
            // from under the question.
            let anchor = anchorHolds ? currentAnchor() : nil
            let cardOnScreen = anchorHolds && structureChanged && isAtTheCard
            let earlierIDs = pageIDs
            let wasJustUnlocked = pages.last == .unlock && tail != [.unlock]
            let curtain = cardOnScreen
                ? collectionView?.snapshotView(afterScreenUpdates: false) : nil
            let parkedOnTail = anchorHolds
                ? false
                : legacyParkedOnTail(structureChanged: structureChanged)

            isPuttingBack = true
            applySnapshot(
                newPages: newPages,
                newIDs: newIDs,
                posts: parent.posts,
                structureChanged: structureChanged,
                restatingAcrossStructure: anchorHolds
            )
            if structureChanged, !cardOnScreen { restoreOffset(to: anchor, from: earlierIDs) }
            isPuttingBack = false
            deferredStructuralUpdate = false
            defer { followFront(anew: true) }

            guard anchorHolds else {
                if !parkedOnTail {
                    syncScrollPosition(structureChanged: structureChanged)
                }
                return
            }
            if cardOnScreen {
                staySeated(
                    earlierIDs: earlierIDs, wasJustUnlocked: wasJustUnlocked,
                    curtain: curtain
                )
                return
            }
            followExternalCommand()
        }

        /// From "Back to the photo" or the page behind the last post, which has gone, to the
        /// photo.
        private func returnTheCursor() {
            Listener.goTo(in: { [weak self] in
                guard let self, let collectionView, let index = currentAnchor()?.index else { return nil }
                return collectionView.cellForItem(at: IndexPath(item: index, section: 0))
            }) { $0.accessibilityTraits.contains(.image) }
        }

        /// Whether the reader is parked on the card behind the last post.
        private var isAtTheCard: Bool {
            guard hasLaidOut, pendingScrollTargetID == nil,
                  !pageIDs.isEmpty, let collectionView,
                  collectionView.bounds.height > 0
            else { return false }
            // Whoever goes on swiping there pulls it up, and there is nothing under it yet.
            let page = collectionView.contentOffset.y / collectionView.bounds.height
            return (scrollIsInMotion ? page : page.rounded()) >= CGFloat(pageIDs.count)
        }

        /// The feed changed while the reader waited at its end. A story that
        /// arrived takes the card's place, fades in over it and starts to
        /// play; if none did, the card stays where they are looking.
        private func staySeated(
            earlierIDs: [String], wasJustUnlocked: Bool, curtain: UIView?
        ) {
            guard let collectionView else { return }
            let arrival = wasJustUnlocked
                ? FeedPagerRules.firstNew(after: earlierIDs, in: pageIDs)
                : FeedPagerRules.arrival(atTheEndOf: earlierIDs, in: pageIDs)
            collectionView.layoutIfNeeded()
            guard arrival != nil || !scrollIsInMotion else { return }
            collectionView.contentOffset = CGPoint(
                x: 0,
                y: CGFloat(arrival ?? pageIDs.count)
                    * collectionView.bounds.height
            )
            guard let arrival else { return }
            let id = pageIDs[arrival]
            // The swipe under way ends here, and until the story is all there none begins.
            collectionView.panGestureRecognizer.isEnabled = false
            Task { [weak collectionView] in
                try? await Task.sleep(for: .seconds(ReplayStyle.arrivalSeconds))
                collectionView?.panGestureRecognizer.isEnabled = true
            }
            if let curtain, let superview = collectionView.superview {
                curtain.frame = collectionView.frame
                curtain.isUserInteractionEnabled = false
                superview.insertSubview(curtain, aboveSubview: collectionView)
                UIView.animate(
                    withDuration: UIAccessibility.isReduceMotionEnabled
                        ? ReplayStyle.reducedArrivalSeconds
                        : ReplayStyle.arrivalSeconds,
                    delay: 0,
                    options: [.curveEaseInOut, .allowUserInteraction]
                ) {
                    curtain.alpha = 0
                } completion: { _ in
                    curtain.removeFromSuperview()
                }
            }
            activeState.activePostID = id
            lastKnownID = id
            supersededBindingID = parent?.visiblePostID
            // The binding is SwiftUI's, and this runs inside its update.
            Task { @MainActor [weak self] in
                self?.parent?.visiblePostID = id
            }
            guard !wasJustUnlocked else {
                return UIAccessibility.post(notification: .screenChanged, argument: nil)
            }
            // Whoever listens is on what lies over the feed.
            guard let parent, parent.isInFront, !parent.look.isCovered else { return }
            Listener.say(SecondWait.brought, first: true)
            returnTheCursor()
        }

        /// The ids that become pages, first occurrence wins.
        ///
        /// A diffable snapshot traps on a duplicate identifier — one bad
        /// persisted queue and the app dies on launch, forever. Core holds the
        /// uniqueness invariant at the append; the view refuses to bet the
        /// process on it. First occurrence matches how `postIndex(for:)`
        /// resolves an id.
        private static func postIDs(of posts: [PostSpec]) -> [String] {
            var seen = Set<String>()
            seen.reserveCapacity(posts.count)
            return posts.compactMap { seen.insert($0.id).inserted ? $0.id : nil }
        }

        /// A structural apply leaves a cell alone when the diff already knows its
        /// identifier, so a post rewritten by the same publish that grew the feed
        /// would keep its old words until the cell was recycled.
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
                // Compare the arrays before walking them. This runs on every body pass of
                // `FeedView`, and `Array.==` is O(1) when both sides share a buffer, which
                // `AppModel.posts` does until the model changes. The `zip` then finds the
                // posts to reconfigure; if there are none, nothing changed.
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

        /// A thumb or a fling owns the offset.
        ///
        /// Only motion may hold a snapshot back, because only motion lands: a finger
        /// that touches and lifts without panning fires no end of drag, and a snapshot
        /// deferred for it would never be applied.
        private var scrollIsInMotion: Bool {
            guard let collectionView else { return false }
            return collectionView.isDragging || collectionView.isDecelerating
        }

        /// Wider: a finger resting on a page owns it too, before it has moved.
        /// A stationary touch can be scrolled under — the anchor keeps the same
        /// page beneath it, and the pan reads its starting offset when it
        /// recognizes, not when the finger landed — but it must never be
        /// scrolled against.
        private var readerOwnsScroll: Bool {
            guard let collectionView else { return false }
            return collectionView.isTracking || scrollIsInMotion
        }

        /// The page the reader is on and its index at the time of asking. An apply that
        /// leaves the index alone moves nothing on screen, and writing the offset anyway
        /// would end a scroll in progress, such as a travel back to the top.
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

        /// The last page of which anything can be seen.
        private var comingPage: Int {
            guard let collectionView, collectionView.bounds.height > 0 else { return 0 }
            let page = collectionView.contentOffset.y / collectionView.bounds.height
            return Int(page.rounded(.up))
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
        private func restoreOffset(to anchor: ScrollAnchor?, from earlierIDs: [String]) {
            guard let collectionView, hasLaidOut else { return }
            let height = collectionView.bounds.height
            guard height > 0, let anchor else { return }
            guard let index = pageIDs.firstIndex(of: anchor.id) else {
                // The page under the reader left the feed — hidden, or a
                // rebuild dropped it. That is the only case where the binding
                // gets to say where the feed goes: `reconcileVisiblePost` has
                // already chosen the replacement. When it names no page either, the
                // one that stands here now is where they landed, for the song, the
                // clip and the menu too.
                let named = parent?.visiblePostID
                guard let landed = named.flatMap({
                    $0 == supersededBindingID ? nil : pageIDs.firstIndex(of: $0)
                }) ?? FeedPagerRules.place(of: anchor.id, in: earlierIDs, now: pageIDs)
                else { return }
                let id = pageIDs[landed]
                scroll(to: landed, id: id, animated: false, height: height, in: collectionView)
                // The binding is SwiftUI's, and this can run inside its update.
                Task { @MainActor [weak self] in
                    guard let self, let parent, lastKnownID == id,
                          parent.visiblePostID.map(pageIDs.contains) != true else { return }
                    parent.visiblePostID = id
                }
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
            // A button pressed while the page was still on its way is answered
            // when it has landed. See `settle`.
            if isOwedACommand, scrollIsInMotion { return }
            let superseded = supersededBindingID
            supersededBindingID = nil
            let isRecalled = isOwedACommand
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
            guard isRecalled || !readerOwnsScroll else { return }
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
            } else {
                move()
            }
            hasPlacedInitialPage = true
        }

        /// A reader parked on the card while stories stream in keeps the offset, so the
        /// first appended story arrives under them. Reached only with
        /// `feed.anchorHoldsThePage` disabled; otherwise a tail card yields no anchor
        /// and the offset is held like any other page.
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

        /// The correction used when `feed.anchorHoldsThePage` is disabled.
        private func syncScrollPosition(structureChanged: Bool) {
            guard let collectionView, let parent, hasLaidOut else { return }
            let height = collectionView.bounds.height
            guard height > 0 else { return }
            guard let targetID = parent.visiblePostID,
                  let index = pages.firstIndex(of: .post(id: targetID))
            else { return }
            // A value the coordinator reported itself is an echo, possibly a stale
            // one, and scrolling to it mid-gesture would move the reader.
            // Structural changes still go through, because the pages moved.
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
            followFront(anew: true)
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

        /// The pinned parts follow at once. VoiceOver moves the page to follow
        /// its cursor and reports no landing: whatever is lined up with the
        /// screen has landed.
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            followFront()
            let height = scrollView.bounds.height
            if scrollIsInMotion, height > 0, parent?.kind == .feed {
                let next = comingPage
                if pageIDs.indices.contains(next), pageIDs[next] != uncoveredID {
                    uncoveredID = pageIDs[next]
                    parent?.model.readerTurns(to: pageIDs[next])
                }
            }
            // Behind the last post there is a page as well, and no post on it.
            let anchor = currentAnchor(), page = anchor?.index ?? pageIDs.count
            guard Listener.isHere, !scrollIsInMotion, height > 0,
                  pendingScrollTargetID == nil, hasPlacedInitialPage,
                  pages.indices.contains(page), anchor?.id != activeState.activePostID,
                  abs(scrollView.contentOffset.y - CGFloat(page) * height) < 1
            else { return }
            Task { [weak self] in
                guard let self, let collectionView, !readerOwnsScroll,
                      currentAnchor()?.id == anchor?.id else { return }
                settle(collectionView)
            }
        }

        /// A hand on the glass ends whatever this coordinator had in flight:
        /// UIKit stops the animation without ever reporting that it arrived. A
        /// journey that was asked for and has not begun ends the same way.
        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            pendingScrollTargetID = nil
            if let parent { lastRecall = parent.recall }
            supersededBindingID = nil
            parent?.look.messages.leavePost()
            // A photograph that is still opening leaves with its own words.
            parent?.look.visit?.hasTheWords = false
            foot?.finishHeart()
        }

        /// Leaving the app stops a page turn where it is and reports no
        /// arrival, so it lands here on the page it was nearest to. So does a
        /// page of a post on its way sideways.
        @objc private func landBeforeLeaving() {
            guard let collectionView, hasLaidOut else { return }
            for case let turning? in collectionView.visibleCells.map(\.firstScrollView)
            where turning.contentSize.width > turning.bounds.width + 1 {
                let width = turning.bounds.width
                let page = (turning.contentOffset.x / width).rounded()
                turning.setContentOffset(CGPoint(x: page * width, y: 0), animated: false)
            }
            let height = collectionView.bounds.height
            guard height > 0, !pages.isEmpty else { return }
            let index = pendingScrollTargetID.flatMap(pageIDs.firstIndex(of:))
                ?? min(max(0, offsetPage(height: height, in: collectionView)), pages.count - 1)
            let target = CGFloat(index) * height
            guard abs(collectionView.contentOffset.y - target) > 0.5 else { return }
            collectionView.setContentOffset(CGPoint(x: 0, y: target), animated: false)
            settle(collectionView)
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
            // Whatever they asked for meanwhile comes after it, and the page they
            // land on does not take its place in the binding.
            let isOwed = isOwedACommand
            defer {
                applyDeferredUpdateIfNeeded()
                if isOwed, isOwedACommand { followExternalCommand() }
            }
            let height = scrollView.bounds.height
            guard height > 0, !pages.isEmpty else { return }
            let index = max(
                0,
                min(
                    pages.count - 1,
                    Int((scrollView.contentOffset.y / height).rounded())
                )
            )
            // The closing card keeps the last story's music, because
            // `visiblePostID` is written only for posts. Settling on either card
            // means the reader has run out of feed, which a running first pass
            // must hear of, so that what arrives next lands here.
            if case let .post(id) = pages[index] {
                // Here and not only in `didShowPost`, which the binding reaches
                // one update later: long enough for a sheet to open.
                parent?.model.cancelShare(unlessShowing: id)
                // Back from the card behind it nothing has changed for the binding. The loved
                // posts have no such card, and whoever turns them still stands where they were.
                if parent?.kind == .feed { parent?.model.readerIsAtTheEnd = false }
                activeState.activePostID = id
                lastKnownID = id
                if !isOwed, parent?.visiblePostID != id {
                    supersededBindingID = parent?.visiblePostID
                    parent?.visiblePostID = id
                }
            } else {
                // The clip stops: a tail card is not a post. Clearing the active
                // post lets `PostTemplate` re-arm when the reader swipes back, and
                // the explicit suspend silences the player, since nothing acts on a
                // post becoming inactive.
                activeState.activePostID = nil
                parent?.model.didReachFeedTail()
                parent?.model.cancelShareAloud()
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
    /// The page a reader waiting behind the last post is given when the feed
    /// grows: the first one that was not there before and comes after the last
    /// one that was. Nil when nothing did.
    static func arrival(atTheEndOf old: [String], in new: [String]) -> Int? {
        let known = Set(old)
        let last = new.lastIndex { known.contains($0) } ?? -1
        return last + 1 < new.count ? last + 1 : nil
    }

    /// Where somebody who has just bought the rest goes on. The ten free posts
    /// can stand anywhere in the feed by now, even at its very end, so this is
    /// the first page they could not read before and not what follows the last.
    static func firstNew(after old: [String], in new: [String]) -> Int? {
        let known = Set(old)
        return new.firstIndex { !known.contains($0) }
    }

    /// Where somebody goes on whose post has left: behind the last one above it that
    /// is still there. By its old number they would miss one for each that left above.
    static func place(of id: String, in old: [String], now new: [String]) -> Int? {
        guard !new.isEmpty, let index = old.firstIndex(of: id) else { return nil }
        let above = old[..<index].last(where: Set(new).contains).flatMap(new.firstIndex) ?? -1
        return min(above + 1, new.count - 1)
    }

    /// True when every page down to this one stays where it is. This is what the whole
    /// first pass is made of: the posts somebody has reached are kept, and behind them
    /// more come or others. It is the one shape of change that may be applied under a
    /// moving thumb, because nothing under the thumb moves, and it has to be: whoever
    /// flicks on before a page has landed would go on along the old feed.
    static func keeps(_ oldIDs: [String], through page: Int, in newIDs: [String]) -> Bool {
        newIDs.starts(with: oldIDs.prefix(max(0, page) + 1))
    }

    /// A binding value is a command — back to the top, a hide reconciling the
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

/// A recycled hosting view keeps drawing the previous post until the next SwiftUI
/// commit, which can take seconds while thumbnails come from iCloud. Dropping the
/// configuration on reuse means a cell never shows another post's pixels.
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
    /// Stands still over the pages, wherever they have moved to.
    var foot: PagerFoot? {
        didSet { foot.map(addSubview) }
    }
    private var lastLayoutSize = CGSize.zero

    override func layoutSubviews() {
        defer {
            if let foot {
                foot.frame = bounds
                if subviews.last !== foot { bringSubviewToFront(foot) }
            }
        }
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
    let posts: [PostSpec]
    let pager: PagerState
    let safeAreaInsets: EdgeInsets

    var body: some View {
        switch page {
        case let .post(id):
            if let post = posts.first(where: { $0.id == id }) {
                let index = pager.indexByID[id] ?? 0
                PostPage(
                    post: post, position: index + 1,
                    isActive: pager.isActive(id), pager: pager
                )
                // Explicit per-post identity: without it a recycled cell's
                // SwiftUI tree keeps the previous post's @State (carousel
                // position, loaded images) because PostPage is structurally
                // identical across posts.
                .id(id)
                // Positional identifier lets UI tests assert exactly which
                // page is on screen after a gesture.
                .accessibilityIdentifier("\(pager.kind.rawValue)-\(index)")
            } else {
                Color.black
            }
        case .loadingMore:
            LoadingMorePageView()
                .accessibilityIdentifier("feed-page-loading-more")
        case .fin:
            FinPageView()
                .accessibilityIdentifier("feed-page-fin")
        case .unlock:
            if let store = model.purchases {
                UnlockPageView(
                    store: store,
                    waiting: model.waitingPosts,
                    feedComplete: model.feedIsWhole
                )
                .accessibilityIdentifier("feed-page-unlock")
            }
        }
    }
}
