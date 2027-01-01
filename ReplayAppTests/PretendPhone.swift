#if DEBUG
import Photos
import ReplayCore
import UIKit
import XCTest
@testable import Replay

/// Numbers from a seed, the same ones every time.
struct SeededNumbers {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    mutating func below(_ limit: Int) -> Int { Int(next() % UInt64(max(1, limit))) }
}

/// A phone with this app on it, for a test: a library that changes, a folder for what
/// the app saves, and somebody who turns the pages the way `FeedView` does. The app
/// can be left, ended and opened again, and what it knows then comes off the disk.
///
/// The library is the folder of the simulator mirror (`FolderPhotoLibrary`), which reads
/// `library.json` in the Documents folder for what is in it at the moment.
@MainActor
final class PretendPhone {
    private(set) var model: AppModel
    private(set) var folder: URL

    // The library.
    var inLibrary: Set<String> = []
    var takenToday: Set<String> = []
    /// `limited` when somebody has picked the photographs in it one by one.
    var access = "all"
    /// No photograph has writing on it. Reading takes a simulator a second for each.
    var readsNothing = false
    /// Who looks at the photographs, where it is not the app's own.
    var vision: VisionAdapter?
    /// `fails`, `slow`, or nil when iCloud answers at once.
    var iCloud: String?
    /// How many seconds it takes to list the library.
    var listing: Double?
    var naming: Double?
    /// What a friend sent them, of those in the library.
    var sent: Set<String> = []

    // The reader.
    /// The post on the glass. Nil before there is a feed.
    private(set) var page: String?
    private(set) var isAtTheEnd = false
    /// The last page somebody turned to themselves in this visit.
    private(set) var turnedTo: String?
    private var visit = 0
    private(set) var isOpen = false
    /// Where the reader was put without having asked for it.
    private(set) var pagesTakenAway: [String] = []
    /// The feed as the visit found it, before anything that came later.
    private(set) var orderOfTheVisit: [PostSpec]?
    /// The page the visit opened on. What somebody read last stands above it.
    private(set) var openedOn: String?
    /// The app goes on while nobody looks, so this is written down when the visit begins.
    private var begun: (visit: Int, queue: [PostSpec])?
    /// What was on the glass and counts as read, since somebody last asked.
    private var pagesRead: [(at: Date, post: PostSpec)] = []
    /// The app's own last write of what the reader did.
    private var lastWrite: Task<Void, Never>?

    static var libraryFolder: URL? {
        ProcessInfo.processInfo.environment["REPLAY_LIBRARY"].map { URL(filePath: $0) }
    }

    private static let libraryFile = URL.documentsDirectory.appending(path: "library.json")

    init(savedIn saved: URL? = nil) throws {
        folder = try Self.freshFolder(copyOf: saved)
        model = AppModel(photoLibrary: PhotoLibraryAdapter())
    }

    private static func freshFolder(copyOf saved: URL?) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "phone-\(UUID().uuidString)")
        if let saved, FileManager.default.fileExists(atPath: saved.path) {
            try FileManager.default.copyItem(at: saved, to: folder)
        } else {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return folder
    }

    /// Everything the app keeps outside its folder.
    static func forgetDefaults() {
        guard let domain = Bundle.main.bundleIdentifier else { return }
        UserDefaults.standard.removePersistentDomain(forName: domain)
    }

    // MARK: The library

    func writeLibrary() {
        var script: [String: Any] = [
            "access": access, "only": inLibrary.sorted(), "today": takenToday.sorted(),
        ]
        script["fetch"] = iCloud
        script["listing"] = listing
        script["naming"] = naming
        script["sent"] = sent.sorted()
        guard let data = try? JSONSerialization.data(withJSONObject: script) else { return }
        try? data.write(to: Self.libraryFile, options: .atomic)
    }

    static func removeLibraryFile() { try? FileManager.default.removeItem(at: libraryFile) }

    func network(wifi: Bool, charging: Bool) {
        DeferredFetchGate.shared.pretended = .init(
            hasUnmeteredNetwork: wifi, hasExternalPower: charging, hasEnoughBattery: true
        )
    }

    // MARK: The app

    /// The icon is tapped and there was no app running.
    ///
    /// - Parameter glance: after so long somebody has been on the home screen and is back.
    func open(glancingAwayAfter glance: Duration? = nil) async {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        model.persistence = AppPersistence(root: folder)
        if readsNothing { model.vision = VisionAdapter(reader: WordReader { _, _ in [] }) }
        if let vision { model.vision = vision }
        // A burst of changes is heard after a moment, and not after half a minute.
        model.libraryChangeCoalescer = LibraryChangeCoalescer(quietWindow: 0.15, maxDefer: 0.6)
        self.model = model
        begun = nil
        writeDownHowAVisitBegins(in: model)
        page = nil
        isAtTheEnd = false
        visit = 0
        isOpen = true
        model.pageMeasured(CGSize(width: 402, height: 874), pixels: 3)
        if let glance {
            let starting = Task { await model.start() }
            while !model.stateLoaded { try? await Task.sleep(for: .milliseconds(2)) }
            try? await Task.sleep(for: glance)
            model.returnToFeed()
            model.setSceneActive(true)
            await starting.value
        } else {
            await model.start()
        }
        model.setSceneActive(true)
        model.ensurePassAlive()
        look()
    }

    /// The app goes off the screen, and saves.
    func leave() async {
        isOpen = false
        model.cancelShare()
        model.setSceneActive(false)
        model.playback.leave()
        await model.checkpointNow()
    }

    /// And comes back without having been ended.
    func comeBack(afterHours hours: Double = 0) {
        if hours > 0 { model.lastActiveAt = .now.addingTimeInterval(-hours * 3_600) }
        model.returnToFeed()
        isOpen = true
        model.setSceneActive(true)
        model.ensurePassAlive()
        model.playback.enter()
        look()
    }

    /// Until what the app itself is writing of the reader is on the disk. Nothing is
    /// saved from here: that would write what the app forgot. False when the app thinks
    /// for ever that a write is still to come.
    func waitForItsWrite() async -> Bool {
        guard let write = model.pendingReaderSave ?? lastWrite else { return true }
        await write.value
        return model.pendingReaderSave != write
    }

    /// The app is gone, whatever it was doing. Only what is on the disk is left of it.
    func end() async throws {
        let old = model
        folder = try await old.persistence.cut(folder)
        old.passGeneration &+= 1
        old.timesWiped += 1
        old.pendingIndexReason = nil
        for task in [
            old.indexTask, old.libraryCheck, old.libraryChangeTask, old.refillTask,
            old.pendingSaveTask, old.pendingReaderSave, old.passWatchdogTask,
            old.passHandoffTask, old.readying,
        ] { task?.cancel() }
        old.persistence = AppPersistence(root: FileManager.default.temporaryDirectory
            .appending(path: "nobody-\(UUID().uuidString)"))
        old.stateLoaded = false
        old.playback.stop()
        lastWrite = nil
        isOpen = false
        page = nil
    }

    /// Time passes between two visits of an app that was ended.
    func pass(hours: Double) {
        UserDefaults.standard.set(
            Date.now.addingTimeInterval(-hours * 3_600).timeIntervalSince1970,
            forKey: AppModel.lastActiveAtDefaultsKey
        )
    }

    // MARK: The pager

    var posts: [PostSpec] { model.phase == .ready ? model.readablePosts : [] }
    var post: PostSpec? { posts.first { $0.id == page } }

    /// What `FeedView` does when the model has changed.
    func look() {
        defer { lastWrite = model.pendingReaderSave ?? lastWrite }
        // Nothing here is ever heard.
        model.setMuted(true)
        guard isOpen, model.phase == .ready else {
            if isOpen, model.phase != .ready { page = nil }
            return
        }
        let posts = posts
        guard !posts.isEmpty else {
            page = nil
            return
        }
        if model.isArriving {
            for id in posts[0].orderedAssetIDs { model.photographWasDrawn(id) }
            model.land()
        }
        if page == nil || visit != model.visitNumber {
            // The app was ended and is open again: that alone is the same visit.
            let isNewVisit = visit != model.visitNumber
            if isNewVisit {
                if model.firstPassComplete { orderOfTheVisit = asItBegan(posts) }
                turnedTo = nil
                // Nobody turned away from the last page of the visit before.
                page = nil
            }
            visit = model.visitNumber
            isAtTheEnd = false
            let ids = posts.map(\.id)
            let place = UserDefaults.standard.string(forKey: AppModel.resumePostIDDefaultsKey)
            show(
                model.launchOpening(in: ids).postID
                    ?? ids.first { model.visitNumber > 0 && $0 == place }
                    ?? model.openingPostID ?? ids[0],
                byHand: false
            )
            if isNewVisit { openedOn = page }
        }
        if let wanted = model.requestedVisiblePostID {
            model.clearVisiblePostRequest()
            if wanted != page, posts.contains(where: { $0.id == wanted }) {
                isAtTheEnd = false
                show(wanted, byHand: false)
                // Somebody asked to be there, and the next start opens there.
                turnedTo = wanted
                UserDefaults.standard.set(wanted, forKey: AppModel.resumePostIDDefaultsKey)
            }
        }
        if let page, !posts.contains(where: { $0.id == page }) {
            pagesTakenAway.append(page)
            let next = posts[FeedPagerRules.place(of: page, in: lastIDs, now: posts.map(\.id)) ?? 0].id
            if turnedTo == page {
                UserDefaults.standard.set(next, forKey: AppModel.resumePostIDDefaultsKey)
                turnedTo = next
            }
            show(next, byHand: false)
        }
        lastIDs = posts.map(\.id)
    }

    /// The app sets the order first, and then says that a new visit has begun.
    private func writeDownHowAVisitBegins(in model: AppModel) {
        withObservationTracking { _ = model.visitNumber } onChange: { [weak self, weak model] in
            MainActor.assumeIsolated {
                guard let self, let model, model === self.model else { return }
                self.begun = (model.visitNumber + 1, model.persisted.feedState.queue)
                Task { self.writeDownHowAVisitBegins(in: model) }
            }
        }
    }

    private func asItBegan(_ posts: [PostSpec]) -> [PostSpec] {
        guard let begun, begun.visit == model.visitNumber else { return posts }
        return begun.queue.compactMap { old in posts.first { $0.id == old.id } }
    }

    /// The feed as the pager last had it.
    private var lastIDs: [String] = []

    /// Somebody who starts over has turned no page of the new feed yet, though its first
    /// posts can be the ones they had before.
    func forgetThePlace() { turnedTo = nil }

    func forgetPagesTakenAway() { pagesTakenAway = [] }

    func takeOrderOfTheVisit() -> [PostSpec]? {
        defer { orderOfTheVisit = nil }
        return orderOfTheVisit
    }

    func takePagesRead() -> [(at: Date, post: PostSpec)] {
        defer { pagesRead = [] }
        return pagesRead
    }

    private func show(_ id: String, byHand: Bool) {
        let previous = page
        page = id
        // A page that put itself there while the feed is being made is not read before
        // somebody turns away from it.
        if byHand || !model.feedIsProvisional {
            pagesRead += posts.filter { $0.id == id || $0.id == previous }.map { (.now, $0) }
        }
        model.didShowPost(
            id: id, previousID: previous, activation: byHand ? .readerTurn : .automatic
        )
        guard byHand else { return }
        turnedTo = id
        UserDefaults.standard.set(id, forKey: AppModel.resumePostIDDefaultsKey)
    }

    /// A thumb, up or down. False when there is nowhere to go.
    @discardableResult
    func swipe(by pages: Int) -> Bool {
        let posts = posts
        guard !posts.isEmpty, let here = posts.firstIndex(where: { $0.id == page })
        else { return false }
        if isAtTheEnd, pages < 0 {
            isAtTheEnd = false
            show(posts[here].id, byHand: true)
            return true
        }
        let there = here + pages
        if there >= posts.count {
            isAtTheEnd = true
            model.didReachFeedTail()
            return true
        }
        isAtTheEnd = false
        guard there >= 0, there != here else { return false }
        show(posts[there].id, byHand: true)
        return true
    }

    // MARK: Rest

    /// Whether the app has anything left to do.
    var isAtRest: Bool {
        !model.isIndexing && model.passLaunchInFlight == nil && model.pendingIndexReason == nil
            && model.libraryCheck == nil && model.libraryChangeTask == nil
            && model.passHandoffTask == nil && model.justHidden == nil && !model.refillIsOwed
            && model.rebuildsRunning == 0 && model.pendingReaderSave == nil
            && model.phase != .indexing && model.phase != .restoring
    }

    /// Everything that moves while the app works.
    private var progress: [Int] {
        [
            model.persisted.checkpoint.scoredAssetIDs.count, model.persisted.ioFailureReasons.count,
            Int(truncatingIfNeeded: model.persistedStateRevision), posts.count, model.isIndexing ? 1 : 0,
        ]
    }

    /// Waits until it has not. False when nothing moved for `limit` seconds, or when it
    /// takes four times as long in all. A busy Mac is slow, and that is no fault.
    func rest(within limit: Double) async -> Bool {
        let began = ContinuousClock.now
        var moved = began
        var last = progress
        var still = 0
        while still < 4 {
            let now = ContinuousClock.now
            if last != progress {
                last = progress
                moved = now
            }
            guard now - moved < .seconds(limit), now - began < .seconds(limit * 4)
            else { return false }
            still = isAtRest ? still + 1 : 0
            try? await Task.sleep(for: .milliseconds(50))
            look()
        }
        return true
    }

    /// What is asked for the page is shown, or it is said that it cannot be.
    func askForThePage(within limit: Double) async -> [String] {
        guard let post else { return [] }
        var waiting = Set(post.orderedAssetIDs)
        for id in post.orderedAssetIDs {
            model.photoLibrary.requestDisplayImage(
                assetID: id, targetSize: CGSize(width: 240, height: 320)
            ) { delivery in
                if !delivery.isDegraded { waiting.remove(id) }
            } unavailable: {
                waiting.remove(id)
            }
        }
        for _ in 0..<Int(limit * 20) where !waiting.isEmpty {
            try? await Task.sleep(for: .milliseconds(50))
        }
        return waiting.sorted()
    }
}

extension AppPersistence {
    /// The files as they are at this moment, between two of its own writes, in a folder
    /// that whatever is left of the app no longer reaches.
    func cut(_ folder: URL) throws -> URL {
        let copy = folder.deletingLastPathComponent()
            .appending(path: "phone-\(UUID().uuidString)")
        if FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.copyItem(at: folder, to: copy)
            try? FileManager.default.removeItem(at: folder)
        } else {
            try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        }
        return copy
    }
}
#endif
