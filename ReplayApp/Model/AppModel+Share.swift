import Foundation
import LinkPresentation
import ReplayCore

/// The one share being prepared.
struct ActiveShare: Equatable {
    let id = UUID()
    let postID: String
    let page: Int
    var progress = 0.0
    /// False for the first moment, so a photograph already on the phone opens
    /// the sheet without the button flickering through a ring.
    var showsProgress = false
}

/// Sending what is on screen.
extension AppModel {
    enum ShareScope: Equatable {
        /// The post as its pages, each one picture with its words.
        case post
        /// The page the reader is looking at.
        case page
        /// Every photograph and clip of the post, one by one, in order.
        case all
    }

    /// What the page on screen is, in the reader's words.
    enum SharePageKind {
        case photo, clip, page
    }

    func sharePageKind(of page: PlannedPage) -> SharePageKind {
        guard page.assetIDs.count == 1 else { return .page }
        let clip = page.clip { assetRecord(for: $0)?.mediaType == .video }
        return clip == nil ? .photo : .clip
    }

    /// What can be sent of a post of so many pages, in the order it is offered.
    static func shareScopes(for kind: SharePageKind, pages: Int) -> [ShareScope] {
        (kind == .clip ? [.page, .post] : [.post, .page]) + (pages > 1 ? [.all] : [])
    }

    /// Social apps take no more pictures than this in one post.
    static let mostSharedPages = 10

    /// The words under each page of a post: on the glass, in a picture that is sent and for
    /// VoiceOver.
    func captions(of post: PostSpec) -> [DisplayCaption] {
        post.captions(ofPages: plannedPages(for: post).map(\.assetIDs)) { assetRecord(for: $0) }
    }

    /// "5 photos and videos": everything on these pages.
    func shareWords(for pages: [PlannedPage]) -> String {
        let media = mediaCounts(of: pages.flatMap(\.assetIDs))
        return "\(media.photos + media.videos) "
            + mediaNoun(photos: media.photos, videos: media.videos)
    }

    func shareItems(
        for post: PostSpec, page index: Int, scope: ShareScope,
        pageSize: CGSize
    ) -> [ShareItem] {
        let pages = plannedPages(for: post)
        func item(_ id: String) -> ShareItem {
            assetRecord(for: id)?.mediaType == .video
                ? .clip(assetID: id) : .photo(assetID: id)
        }
        if scope == .all { return pages.flatMap(\.assetIDs).map(item) }

        guard pages.indices.contains(index) else { return [] }
        let phone = PageSize(pageSize)
        func shared(_ page: PlannedPage) -> SharedPage {
            SharedPage(pictures: page.pictures(on: phone).map(asItStands), mount: page.mount)
        }
        guard scope == .post else {
            return sharePageKind(of: pages[index]) == .page
                ? [.page(shared(pages[index]))] : pages[index].assetIDs.prefix(1).map(item)
        }
        let captions = captions(of: post)
        return zip(pages, captions).prefix(Self.mostSharedPages).map { page, caption in
            var frames: [String: TemplateFrame] = [:]
            for case let record? in page.assetIDs.map(assetRecord) {
                frames[record.stableID] = TemplateFrame(record: record, signals: persisted.signals[record.stableID])
            }
            // Then and now have a date for each page; see `PageCaption`.
            let day = post.archetype == .thenAndNow && pages.count > 1
                ? shareTitle(for: page.assetIDs.prefix(1).map(item), of: post) : nil
            return .post(SharedPost(
                page: shared(page), frames: frames,
                place: caption.place, date: day ?? caption.date, places: FeedPostCopy.places(of: captions)
            ).laidOut(from: phone))
        }
    }

    func share(_ post: PostSpec, page: Int, scope: ShareScope) {
        let items = shareItems(
            for: post, page: page, scope: scope, pageSize: ShareSheet.pageSize
        )
        let name = shareName(for: items, of: post), title = shareTitle(for: items, of: post)
        send(
            ActiveShare(postID: post.id, page: page),
            isOne: items.flatMap(\.assetIDs).count == 1,
            again: { [weak self] in self?.share(post, page: page, scope: scope) }
        ) { [exporter, photoLibrary] folder, progress in
            let files = try await exporter.export(
                items, from: photoLibrary, named: name, into: folder, progress: progress
            )
            return (files, await ShareSheet.head(title, for: files[0]))
        }
    }

    /// Prepares the files and opens the system sheet. Starting a share always
    /// ends the one before it.
    ///
    /// - Parameter prepare: writes them into a folder of their own.
    func send(
        _ share: ActiveShare, isOne: Bool, again: @escaping @MainActor () -> Void,
        prepare: @escaping @MainActor (URL, @escaping ShareSource.Progress) async throws
            -> (files: [URL], head: LPLinkMetadata)
    ) {
        cancelShare()
        sharing = share
        shareTask = Task { [weak self] in
            let revealing = Task {
                try await Task.sleep(for: .milliseconds(300))
                guard let self, self.sharing?.id == share.id else { return }
                self.updateShare(share.id) { $0.showsProgress = true }
                Listener.say("Preparing to share")
            }
            defer { revealing.cancel() }
            var folder: URL?
            do {
                let made = try ShareFolder.make()
                folder = made
                let ready = try await prepare(made) { value in
                    Task { @MainActor in
                        self?.updateShare(share.id) {
                            $0.progress = max($0.progress, value)
                        }
                    }
                }
                // Never while a page is moving: the reader may be leaving.
                await ShareSheet.untilTheFeedIsFree()
                guard let self, self.sharing?.id == share.id,
                      !Task.isCancelled else { throw CancellationError() }
                self.sharing = nil
                ShareSheet.present(ready.files, head: ready.head) { ShareFolder.remove(made) }
            } catch {
                if let folder { ShareFolder.remove(folder) }
                await ShareSheet.untilTheFeedIsFree()
                // Whoever cancels takes `sharing` away first, so whatever else
                // ends a share is a failure, and is said out loud.
                guard let self, self.sharing?.id == share.id else { return }
                self.sharing = nil
                ShareSheet.explain(ShareError(ending: error), isOne: isOne, tryAgain: again)
            }
        }
    }

    func cancelShare() {
        shareTask?.cancel()
        shareTask = nil
        if sharing != nil { sharing = nil }
    }

    /// For somebody who goes on and may not know that this ends it.
    func cancelShareAloud() {
        guard sharing != nil else { return }
        cancelShare()
        Listener.say("Sharing cancelled", first: true)
    }

    /// Turning the page is the other way to say no.
    func cancelShare(unlessShowing postID: String, page: Int? = nil) {
        guard let sharing else { return }
        if let page {
            // Neighbouring posts report their own pages too.
            guard sharing.postID == postID, sharing.page != page else { return }
        } else if sharing.postID == postID {
            return
        }
        cancelShareAloud()
    }

    /// Whether the screen has to stay on: during the wait, and while files are
    /// fetched. A phone that locks itself leaves the app, and that ends a share. It also
    /// ends the looking, for which somebody waits behind the last post. A phone too hot to
    /// look at anything may go dark and cool. And a photograph is looked at for as long as
    /// its song is heard.
    var needsScreen: Bool {
        isWaiting || sharing != nil || isListenedTo && isSceneActive || readerIsAtTheEnd && isSceneActive && phase == .ready
            && lovedShelf == nil && isIndexing && !feedIsWhole && !isCoolingDown
    }

    /// A song, and the page of the post in front, in the feed or in Loved. One song may be that
    /// of every post.
    struct Listening: Equatable {
        let song: URL
        let post: String?
        let page: Int?
    }

    var listening: Listening? {
        playback.songHeard.map { song in
            Listening(song: song, post: restingOn?.postID, page: restingOn?.page)
        }
    }

    /// An iPhone that cannot see whether somebody looks at it would lock itself in the middle
    /// of the song. Nobody looks at one page for longer than this.
    func listen(to listening: Listening?, for time: Duration = .seconds(120)) async {
        func say(_ isListenedTo: Bool) {
            self.isListenedTo = isListenedTo
            UIApplication.shared.isIdleTimerDisabled = isSceneActive && needsScreen
        }
        say(listening != nil)
        guard listening != nil, (try? await Task.sleep(for: time)) != nil else { return }
        say(false)
    }

    private func updateShare(_ id: UUID, _ change: (inout ActiveShare) -> Void) {
        guard var share = sharing, share.id == id else { return }
        change(&share)
        sharing = share
    }

    /// "Manstu 2025-07-04": the day of the first photograph sent, where it was
    /// taken. `ReplayMark.isNamed` knows these names again. The day of an old print is not
    /// known, only when it was scanned.
    func shareName(for items: [ShareItem], of post: PostSpec) -> String {
        guard post.captionInputs?.savedIn == nil, let id = items.first?.assetIDs.first,
              let record = assetRecord(for: id) else { return ReplayMark.software }
        let day = toldDate(of: record, in: post).formatted(
            Date.ISO8601FormatStyle(timeZone: post.spokenTimeZone(of: record))
                .year().month().day()
        )
        return "\(ReplayMark.software) \(day)"
    }

    /// On the day the page says: a party that went on past midnight is of the day it began.
    private func toldDate(of record: AssetRecord, in post: PostSpec) -> Date {
        min(post.spokenDate(of: record), post.endOfItsEvening ?? .distantFuture)
    }

    /// "5 July 2025", or "5 photos, 5 July 2025": the head of the share sheet. Never
    /// the place, which no file carries. Of old prints what the post says, "Saved in March
    /// 2026".
    func shareTitle(for items: [ShareItem], of post: PostSpec) -> String {
        let records = items.flatMap(\.assetIDs).compactMap { assetRecord(for: $0) }
        let days = records.map { toldDate(of: $0, in: post) }
        guard let first = days.min(), let last = days.max() else { return ReplayMark.software }
        let isSaved = post.captionInputs?.savedIn != nil
        var date = isSaved ? post.caption().date : SpokenDate.span(
            first, last, timeZone: records.first.map(post.spokenTimeZone(of:)) ?? .current
        )
        guard items.count > 1 else { return date }
        if isSaved { date = date.prefix(1).lowercased() + date.dropFirst() }
        if case .post = items[0] { return "\(Self.counted(items.count, "picture")), \(date)" }
        let videos = records.count { $0.mediaType == .video }
        return "\(Self.counted(photos: records.count - videos, videos: videos)), \(date)"
    }
}
