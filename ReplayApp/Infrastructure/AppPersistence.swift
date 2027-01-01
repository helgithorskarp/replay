import Foundation
import ReplayCore
import UIKit

struct IndexCheckpoint: Codable, Hashable, Sendable {
    var libraryFingerprint = ""
    var metadataComplete = false
    var scoredAssetIDs: Set<String> = []
    var lastCompletedAt: Date?
    /// Photographs have been read, or are being read, that the feed has not
    /// been ranked with yet. Set while a catch-up works and cleared when its
    /// posts are in, so one that is cut short is picked up at the next visit.
    var hasDeferredLibraryChange = false
    /// Where the last pass stopped asking originals whether a camera wrote them,
    /// so the next one carries on instead of failing on the same iCloud-evicted
    /// assets again. See `AppModel.backfillCameraHeaders`.
    ///
    /// Optional on purpose: the synthesized decoder throws on a missing key
    /// rather than using a property's default.
    var cameraHeaderCursor: Int?
    /// Which version of the camera-header reader produced the stored answers.
    /// See `AppModel.cameraHeaderReaderVersion`.
    ///
    /// A stored `false` is permanent, since the backfill only visits assets whose
    /// answer is nil and `CameraHeaderPrior` never overrides a stated one. This
    /// stamp lets a fixed reader reach old records: once, and only by clearing an
    /// answer back to unknown, which rejects nothing. Nil means written before
    /// the stamp existed.
    var cameraHeaderReaderVersion: Int?
    /// When the feed last became a draft waiting on deferred assets, and how many
    /// it was waiting on. The draft has to expire, or a phone that is never on
    /// Wi-Fi and power keeps its unread posts ranked again for ever; a falling
    /// count restarts the clock. See `AppModel.redraftUnread` and
    /// `TuningConfiguration.deferredDraftLifetime`.
    var deferredDraftStartedAt: Date?
    var deferredDraftAssetCount: Int?
    /// Photographs read since the feed was last ranked with all it had. A
    /// catch-up cut short leaves them here, so the next one still knows whose
    /// posts it is there to bring.
    var unrankedAssetIDs: Set<String>?
    /// Those of them that were on the screen, had left the library and are there again.
    var returnedAssetIDs: Set<String>?
    /// Photographs whose posts came in while only the part of a very large library
    /// around them was arranged (`Surroundings`). The next run on a charger
    /// arranges all of it, and then they have been part of a whole feed.
    var arrangedInPartAssetIDs: Set<String>?
    /// Which ways of asking for a picture the photographs that wait in iCloud were
    /// asked for in. With a new one they are asked for once more, without the network
    /// (`AppModel.askAgainOnThePhone`). Nil is before there was a second way.
    var waysOfAsking: Int?
    /// Photographs that were judged by the small copy the phone keeps of them, because
    /// they are only in iCloud, and clips by their poster (`AppModel+Reach`).
    var copies: Set<String>?
    /// One-shot stamp for `AppModel.restampCaptionsAsTimeAndPlace`, which words a
    /// stored queue again at load, from each post's own fact sheet. Nil reads as
    /// never run.
    var timePlaceRestampVersion: Int?
    /// What the finished feed has been gone over for (`PipelineRules.walls`). Nil is
    /// before there was a count.
    var walls: Int?
    /// Posts that have lost pictures nobody has read yet (`AppModel+Shortened`). Nil is none.
    var shortened: [ShortenedPost]?
    /// How many of the library no pass will ever look at, as the last one that finished
    /// left them: recordings of the screen, what has no date.
    var neverLookedAt: Int?
    /// Photographs that were cropped or turned in Photos, until they have been read again.
    var changedAssetIDs: Set<String>?
    /// When iCloud was asked for a photograph in vain. It is asked again a day later.
    var didNotComeAt: [String: Date]?
    /// The same while nothing came at all, so that nobody knows whose fault it was
    /// (`PicturesNobodyGot`). A new program asks for them once a day as well.
    var nobodyGotAt: [String: Date]?
    /// Somebody has tapped "Fetch over Wi-Fi", and it is not done yet.
    var isAskedToFetch: Bool?
    /// Met while the library was looked at for the first time, and not told whole yet.
    var metInPart: MetInPart?
    /// Posts of the few photographs somebody had picked first, each with a song they chose for
    /// it, until the feed of all of them is made (`AppModel.beginAgainWithAll`).
    var toldWithTheirSong: [PostSpec]?
    /// When the library was first found empty. Nil while there is something in it.
    var emptySince: Date?
    /// Something speaks against these pictures of the feed, and nobody has settled it
    /// (`PicturesInDoubt`).
    var inDoubt: Set<String>?

    init() {}

    /// Every field defaults rather than throws. See the rule at
    /// `PersistedReplayState.init(from:)`: the checkpoint is the record of
    /// what has already been paid for, and losing it to a missing key costs
    /// the reader the entire scoring pass it describes.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        libraryFingerprint = try container.decodeIfPresent(
            String.self, forKey: .libraryFingerprint
        ) ?? ""
        metadataComplete = try container.decodeIfPresent(
            Bool.self, forKey: .metadataComplete
        ) ?? false
        scoredAssetIDs = try container.decodeIfPresent(
            Set<String>.self, forKey: .scoredAssetIDs
        ) ?? []
        lastCompletedAt = try container.decodeIfPresent(
            Date.self, forKey: .lastCompletedAt
        )
        hasDeferredLibraryChange = try container.decodeIfPresent(
            Bool.self, forKey: .hasDeferredLibraryChange
        ) ?? false
        cameraHeaderCursor = try container.decodeIfPresent(
            Int.self, forKey: .cameraHeaderCursor
        )
        cameraHeaderReaderVersion = try container.decodeIfPresent(
            Int.self, forKey: .cameraHeaderReaderVersion
        )
        deferredDraftStartedAt = try container.decodeIfPresent(
            Date.self, forKey: .deferredDraftStartedAt
        )
        deferredDraftAssetCount = try container.decodeIfPresent(
            Int.self, forKey: .deferredDraftAssetCount
        )
        unrankedAssetIDs = try container.decodeIfPresent(
            Set<String>.self, forKey: .unrankedAssetIDs
        )
        returnedAssetIDs = try container.decodeIfPresent(
            Set<String>.self, forKey: .returnedAssetIDs
        )
        arrangedInPartAssetIDs = try container.decodeIfPresent(
            Set<String>.self, forKey: .arrangedInPartAssetIDs
        )
        waysOfAsking = try container.decodeIfPresent(
            Int.self, forKey: .waysOfAsking
        )
        copies = try container.decodeIfPresent(Set<String>.self, forKey: .copies)
        timePlaceRestampVersion = try container.decodeIfPresent(
            Int.self, forKey: .timePlaceRestampVersion
        )
        walls = try container.decodeIfPresent(Int.self, forKey: .walls)
        shortened = (try? container.decodeIfPresent([ShortenedPost].self, forKey: .shortened))
            ?? nil
        neverLookedAt = try container.decodeIfPresent(Int.self, forKey: .neverLookedAt)
        changedAssetIDs = try container.decodeIfPresent(Set<String>.self, forKey: .changedAssetIDs)
        didNotComeAt = try container.decodeIfPresent([String: Date].self, forKey: .didNotComeAt)
        nobodyGotAt = try container.decodeIfPresent([String: Date].self, forKey: .nobodyGotAt)
        isAskedToFetch = try container.decodeIfPresent(Bool.self, forKey: .isAskedToFetch)
        metInPart = (try? container.decodeIfPresent(MetInPart.self, forKey: .metInPart)) ?? nil
        toldWithTheirSong = (try? container.decodeIfPresent(
            [PostSpec].self, forKey: .toldWithTheirSong
        )) ?? nil
        emptySince = try container.decodeIfPresent(Date.self, forKey: .emptySince)
        inDoubt = try container.decodeIfPresent(Set<String>.self, forKey: .inDoubt)
    }
}

struct MetInPart: Codable, Hashable, Sendable {
    var postIDs: Set<String>
    /// When the last new visit began since. Nil is still the visit they were met in.
    var visitBeganAt: Date?
}

struct UserPreferences: Codable, Hashable, Sendable {
    var onboardingComplete = false
    var isMuted = false
    var namedPlaces: [String: String] = [:]
    var hiddenPostIDs: Set<String> = []
    /// For each post with another song: the ones sent away there, in order, and
    /// last the one that plays instead.
    var otherSongs: [String: [String]] = [:]

    init() {}

    /// Preferences are the only thing here the reader typed, tapped or chose,
    /// and the only thing nothing in the app can recompute. Every field
    /// defaults rather than throws, whether it is missing or unreadable; see
    /// the rule at `PersistedReplayState.init(from:)`.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func flag(_ key: CodingKeys, _ fallback: Bool) -> Bool {
            ((try? container.decodeIfPresent(Bool.self, forKey: key)) ?? nil) ?? fallback
        }
        onboardingComplete = flag(.onboardingComplete, false)
        isMuted = flag(.isMuted, false)
        namedPlaces = container.readable(.namedPlaces)
        hiddenPostIDs = container.readable(.hiddenPostIDs)
        otherSongs = container.readable(.otherSongs)
    }
}

struct PersistedReplayState: Codable, Sendable {
    var feedState = FeedState()
    var assets: [AssetRecord] = []
    var signals: [String: VisionSignals] = [:]
    var cropHints: [String: CropHint] = [:]
    var ioFailureReasons: [String: String] = [:]
    var decisions: [AssetDecision] = []
    var sessions: [Session] = []
    var clusters: [ClusterCandidate] = []
    var rankingExplanations: [RankingBreakdown] = []
    var checkpoint = IndexCheckpoint()
    var preferences = UserPreferences()
    /// Goes up by one with every save of the index. See `ReaderPart`.
    var generation = 0

    init() {}

    /// A field added to a persisted type must never cost a user their index:
    /// installing an update changes nothing in the state.
    ///
    /// There is no version field, and the synthesized decoder throws on any
    /// missing non-Optional key anywhere in the graph, which `load()` answers by
    /// setting the file aside and starting over. So the graph is decoded section
    /// by section: one that will not decode falls back to empty and the others
    /// survive. Everything but `preferences` and the reader's feed choices is
    /// derived and can be rebuilt, and the checkpoint is reconciled below so that
    /// it is. A file that is not an object at all still throws from the container
    /// call and reaches `load()`'s recovery.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var lostSections: [String] = []
        func section<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            do {
                return try container.decodeIfPresent(T.self, forKey: key) ?? fallback
            } catch {
                lostSections.append(key.stringValue)
                return fallback
            }
        }
        preferences = section(.preferences, UserPreferences())
        feedState = section(.feedState, FeedState())
        assets = section(.assets, [])
        signals = section(.signals, [:])
        cropHints = section(.cropHints, [:])
        ioFailureReasons = section(.ioFailureReasons, [:])
        decisions = section(.decisions, [])
        sessions = section(.sessions, [])
        clusters = section(.clusters, [])
        rankingExplanations = section(.rankingExplanations, [])
        checkpoint = section(.checkpoint, IndexCheckpoint())
        generation = section(.generation, 0)

        // Scored has to mean that the signals are on disk. `scoredAssetIDs` is the
        // only memory of what a pass may skip, so signals lost under a surviving
        // checkpoint would never be rebuilt. `cropHints` is left out on purpose: a
        // missing hint only means a fallback crop, not worth scoring the library
        // again.
        if lostSections.contains("signals") {
            checkpoint.scoredAssetIDs = []
        }
    }
}

private struct VisionCheckpointDelta: Codable, Sendable {
    let assetID: String
    let signal: VisionSignals?
    let cropHint: CropHint?
    let failureReason: String?
    /// Provenance found while scoring. Journalled with the signal, so a
    /// force-quit before the next save cannot leave an asset scored but without
    /// provenance. Optional, so old journals still decode.
    var hasCameraMake: Bool? = nil
    /// Written by versions before `origin`; still read from their journals.
    var savedFromWeb: Bool? = nil
    var origin: SourceHint? = nil
    var clock: Int? = nil
    /// See `IndexCheckpoint.inDoubt`. Nil is no.
    var isInDoubt: Bool? = nil
}

enum PersistenceError: Error {
    case invalidContainer
    /// Refused before the write, not reported after it: an atomic write that runs
    /// out of room part-way leaves a half-written temporary beside a good
    /// snapshot. See `StorageFloor`.
    case insufficientStorage(needed: Int64, available: Int64)
}

/// A single, versioned Codable snapshot keeps Core storage-agnostic and makes
/// interrupted indexing atomic: readers see either the old complete file or the
/// newly replaced one. Image data is never persisted here.
actor AppPersistence {
    static let shared = AppPersistence()

    private let fileManager: FileManager
    private let stateURL: URL
    /// Where the index is written before it takes the place of the last one.
    private let nextStateURL: URL
    private let visionJournalURL: URL
    /// Where an index that would not decode is kept. Named here rather than
    /// built inline so `wipeAllState` and the recovery path cannot drift.
    private let quarantineURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var visionJournalBuffer: [VisionCheckpointDelta] = []
    private var visionJournalBatch = WriteBatch(size: 4)
    private var embeddings: SidecarFile
    /// The small grey picture of each photo that `SameShot` compares.
    private var plates: SidecarFile
    private var reader: ReaderFile
    /// The number on the last index written or read.
    private var generation = 0
    /// Posts that were hidden and are not in that index. See `ReaderPart.broughtBack`.
    private var hiddenOutsideIndex: Set<String> = []

    private let library: @Sendable () async -> Set<String>?
    private let somebodyScrolls: @Sendable () -> Bool
    private let quiet: Duration
    /// The end of the pass after which the deleted photos were last taken out.
    private var takenOutAfter: Date?
    private(set) var takingOut: Task<Void, Never>?

    /// `root` and what follows it are for tests; the app's own are the defaults.
    init(
        fileManager: FileManager = .default, root: URL? = nil, quiet: Duration = .seconds(5),
        somebodyScrolls: @escaping @Sendable () -> Bool = AppPersistence.mainThreadScrolls,
        library: @escaping @Sendable () async -> Set<String>? = AppPersistence.wholeLibrary
    ) {
        self.fileManager = fileManager
        (self.library, self.somebodyScrolls, self.quiet) = (library, somebodyScrolls, quiet)
        let root = root ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appending(path: "Replay", directoryHint: .isDirectory)
            ?? URL(filePath: NSTemporaryDirectory()).appending(path: "Replay", directoryHint: .isDirectory)
        stateURL = root.appending(path: "index-v1.json")
        nextStateURL = root.appending(path: "index-v1.next.json")
        quarantineURL = root.appending(path: "index-v1.json.unreadable")
        visionJournalURL = root.appending(path: "vision-checkpoint-v1.jsonl")
        reader = ReaderFile(root: root, fileManager: fileManager)
        embeddings = SidecarFile(
            url: root.appending(path: "embeddings-v1.bin"),
            unit: MemoryLayout<Float16>.size,
            fileManager: fileManager
        )
        plates = SidecarFile(
            url: root.appending(path: GreyPlate.sidecarName), fileManager: fileManager
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        self.decoder = decoder
    }

    /// An index that cannot be read costs a reindex, not the app. A throw here
    /// ends in a failure screen with no way to rebuild.
    ///
    /// The unreadable file is kept aside as the only evidence of what broke it,
    /// the journal that depended on it is dropped, and a fresh state is returned.
    func load() throws -> PersistedReplayState {
        // Half a save that a kill left behind, as big as the index itself.
        try? fileManager.removeItem(at: nextStateURL)
        var state: PersistedReplayState
        var indexWasRead = false
        var journalIsMeaningless = false
        if fileManager.fileExists(atPath: stateURL.path) {
            // Reading and decoding fail differently. The bytes are read outside the
            // recovery `catch`: a read can fail for reasons that pass, for example a
            // background wake before the first unlock, and setting the file aside then
            // would throw away a good index. Failing here leaves it untouched for the
            // next launch.
            let data = try Data(contentsOf: stateURL, options: .mappedIfSafe)
            do {
                state = try IndexFile.read(data)
                    ?? decoder.decode(PersistedReplayState.self, from: data)
                indexWasRead = true
            } catch {
                // The bytes were readable and are not a `PersistedReplayState`.
                // That is a bad file.
                quarantineUnreadableState()
                journalIsMeaningless = true
                state = PersistedReplayState()
            }
        } else {
            state = PersistedReplayState()
        }
        // A journal written against a state that could not be read is not replayed.
        // Otherwise a read failure throws, so the journal stays on disk for the next
        // launch instead of being discarded by the next `save()`.
        if !journalIsMeaningless {
            try replayVisionJournal(into: &state)
        }
        let readerPart = try reader.load(decoder: decoder)
        readerPart?.restore(into: &state, indexSurvived: indexWasRead)
        hiddenOutsideIndex = Set(state.feedState.readerChoices.hidden.map(\.id))
            .union((readerPart?.broughtBack ?? []).map(\.post.id))
        generation = state.generation
        leaveOutOfBackup(stateURL)
        if readerPart == nil, indexWasRead {
            // The first launch with a file of its own: out of the index and
            // into it, before anything can go wrong with either.
            try? saveReader(ReaderPart(of: state))
        }
        takeOutDeletedSoon(after: state.checkpoint.lastCompletedAt, isEmpty: state.assets.isEmpty)
        return state
    }

    /// The small half of a save: what the reader did, and nothing that can be
    /// made again.
    ///
    /// Takes the part and not the whole state. Holding on to the state while it
    /// is written would make the next photograph read copy every signal there is.
    func saveReader(_ part: ReaderPart) throws {
        try ensureDirectory(stateURL.deletingLastPathComponent())
        var part = part
        part.generation = generation
        hiddenOutsideIndex.formUnion(part.feedState.readerChoices.hidden.map(\.id))
        part.keepWhatCameBack(of: hiddenOutsideIndex)
        // What was read of the photographs up to here goes with it. A page whose
        // words are not on disk is kept back at the next launch, and somebody who
        // was on it would be sent to the first one.
        defer { try? flushVisionJournal() }
        try reader.save(part, encoder: encoder)
    }

    /// Moves the unreadable snapshot out of the way and clears what depended on
    /// it. Every step is best-effort: a recovery path that can itself throw is
    /// not a recovery path.
    private func quarantineUnreadableState() {
        // One copy under a fixed name, so repeated failures do not pile up files as
        // large as the index.
        try? fileManager.removeItem(at: quarantineURL)
        try? fileManager.moveItem(at: stateURL, to: quarantineURL)
        leaveOutOfBackup(quarantineURL)
        // If the move failed, the original is left alone; it is set aside again at
        // the next launch.
        guard !fileManager.fileExists(atPath: stateURL.path) else { return }
        // The embeddings and plates are set aside, not deleted: they are keyed by
        // asset id, so a reindex can match what survived, and only a new pass over
        // the library could make them again.
        //
        // The journal is deleted: it is a list of changes to a snapshot that is gone.
        embeddings.setAside()
        plates.setAside()
        try? fileManager.removeItem(at: visionJournalURL)
        visionJournalBuffer.removeAll(keepingCapacity: false)
        visionJournalBatch.landed()
    }

    /// The index, and the reader's part beside it. When there is no room for the
    /// index there is nearly always room for the part, so it is written anyway.
    func save(_ state: PersistedReplayState) throws {
        do {
            try saveIndex(state)
        } catch {
            try? saveReader(ReaderPart(of: state))
            throw error
        }
        // The atomic main snapshot now contains every in-memory delta. If a
        // crash occurs before removal, replaying duplicate journal records is
        // harmless because they are keyed by stable asset id.
        visionJournalBuffer.removeAll(keepingCapacity: true)
        visionJournalBatch.landed()
        try saveReader(ReaderPart(of: state))
        try? fileManager.removeItem(at: visionJournalURL)
        // The embedding sidecar is standalone (never merged into the JSON
        // snapshot); a save is simply a good moment to land buffered vectors.
        try? embeddings.flush()
        try? plates.flush()
        takeOutDeletedSoon(after: state.checkpoint.lastCompletedAt, isEmpty: state.assets.isEmpty)
    }

    private func saveIndex(_ state: PersistedReplayState) throws {
        let directory = stateURL.deletingLastPathComponent()
        try ensureDirectory(directory)
        var state = state
        state.generation = generation + 1
        // Room is checked before committing to a large write, so a full disk is an
        // error rather than a silently lost checkpoint. The size of the file there
        // now is the first estimate of the next one. The floor is a share of the
        // payload (`StorageFloor`), so a small library does not need the slack of a
        // large one.
        try? fileManager.removeItem(at: nextStateURL)
        let earlier = try? fileManager.attributesOfItem(atPath: stateURL.path)[.size] as? Int
        try requireStorage(for: earlier ?? 0, at: directory)
        do {
            // Whole beside the old one, then in its place in one step.
            let length = try IndexFile.write(state, to: nextStateURL)
            try requireStorage(for: length, at: directory, alreadyWritten: length)
            guard rename(nextStateURL.path, stateURL.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? fileManager.removeItem(at: nextStateURL)
            throw error
        }
        leaveOutOfBackup(stateURL)
        generation = state.generation
        hiddenOutsideIndex.subtract(state.feedState.queue.map(\.id))
    }

    // MARK: - Deleted photos

    /// Every photo there is, or nil when nobody can say: with access to some of them a
    /// deleted one looks like one out of reach.
    static let wholeLibrary: @Sendable () async -> Set<String>? = {
        let photos = await PhotoLibraryAdapter()
        guard await photos.authorizationStatus == .authorized else { return nil }
        return await photos.assetIdentifiers()
    }

    /// A finger on the feed, or the feed still gliding.
    static let mainThreadScrolls: @Sendable () -> Bool = {
        CFRunLoopCopyCurrentMode(CFRunLoopGetMain())?.rawValue as String?
            == RunLoop.Mode.tracking.rawValue
    }

    /// The print and the grey copy of a deleted photo leave their files, a moment
    /// after a start with a finished feed and after every finished pass.
    ///
    /// - Parameter isEmpty: whether the index has let go of every photo too. A library that is
    ///   not ready looks empty, and then nothing goes.
    private func takeOutDeletedSoon(after pass: Date?, isEmpty: Bool) {
        guard let pass, pass != takenOutAfter else { return }
        takenOutAfter = pass
        takingOut?.cancel()
        takingOut = Task(priority: .utility) {
            do { repeat { try await Task.sleep(for: quiet) } while try await !takeOutDeleted(isEmpty: isEmpty) }
            // A full iPhone, most likely. The next save asks again.
            catch { if !Task.isCancelled { takenOutAfter = nil } }
        }
    }

    /// False when somebody scrolls, and it has to be tried again.
    private func takeOutDeleted(isEmpty: Bool) async throws -> Bool {
        guard !somebodyScrolls() else { return false }
        guard let all = await library(), isEmpty || !all.isEmpty else { return true }
        do {
            try embeddings.keepOnly(all, unless: somebodyScrolls)
            try plates.keepOnly(all, unless: somebodyScrolls)
            return true
        } catch is CancellationError { return false }
    }

    // MARK: - Grey plates

    /// Photos with no plate are judged by clock and print, so a file that did
    /// not open costs one session some repeats and never a rescan.
    func loadPlates(wanted _: Set<String> = []) -> [String: GreyPlate] {
        try? plates.flush()
        return (plates.load() ?? [:]).mapValues(GreyPlate.init(encoded:))
    }

    func appendPlate(assetID: String, plate: GreyPlate) throws {
        try plates.append(id: assetID, payload: plate.encoded)
    }

    // MARK: - Embedding sidecar

    /// What one read of the sidecar found, and whether the file could be read at
    /// all. A signal with no vector looks the same whether its record was lost or
    /// the file did not open this launch, and only the reader can tell which. See
    /// `ScanStateGuard.vectorsToReadAgain`.
    struct EmbeddingSidecar: Sendable {
        var vectors: [String: FeaturePrint] = [:]
        var couldNotBeRead = false
    }

    /// Full-fidelity Vision feature prints, stored as float16 outside the JSON
    /// snapshot, one record per photo.
    ///
    /// `only` is for somebody who wants a few of them. `wanted` decides nothing: with
    /// access to some photos it is not all that may be kept.
    func loadEmbeddings(
        wanted _: Set<String> = [], only: Set<String>? = nil
    ) -> EmbeddingSidecar {
        // Read more than once in a launch, so what is waiting goes in first.
        try? embeddings.flush()
        guard var records = embeddings.load() else {
            return EmbeddingSidecar(couldNotBeRead: true)
        }
        if let only { records = records.filter { only.contains($0.key) } }
        return EmbeddingSidecar(vectors: records.mapValues(FeaturePrint.init(halves:)))
    }

    func appendEmbedding(assetID: String, vector: [Float]) throws {
        try embeddings.append(
            id: assetID,
            payload: vector.map { Float16($0) }.withUnsafeBytes { Data($0) }
        )
    }

    /// Appends tiny analysis deltas instead of rewriting a growing 50k-asset
    /// JSON snapshot for every thumbnail. Four-item batches bound force-quit
    /// replay to at most three completed assets.
    func appendVisionCheckpoint(
        assetID: String,
        signal: VisionSignals?,
        cropHint: CropHint?,
        failureReason: String?,
        hasCameraMake: Bool? = nil,
        origin: SourceHint? = nil,
        clock: Int? = nil,
        isInDoubt: Bool = false
    ) throws {
        visionJournalBuffer.append(
            VisionCheckpointDelta(
                assetID: assetID,
                signal: signal,
                cropHint: cropHint,
                failureReason: failureReason,
                hasCameraMake: hasCameraMake,
                origin: origin,
                clock: clock,
                isInDoubt: isInDoubt ? true : nil
            )
        )
        guard visionJournalBatch.isDue(visionJournalBuffer.count) else { return }
        try flushVisionJournal()
    }

    /// The factory reset: every file and buffer is dropped, preferences,
    /// exclusions and hidden media included, so the next launch is a first one.
    func wipeAllState() -> PersistedReplayState {
        visionJournalBuffer.removeAll(keepingCapacity: false)
        visionJournalBatch.landed()
        embeddings.remove(includingSetAside: true)
        plates.remove(includingSetAside: true)
        reader.remove()
        generation = 0
        hiddenOutsideIndex = []
        takingOut?.cancel()
        takenOutAfter = nil
        // The whole folder and not a list of names: a file added later must not
        // survive a wipe because nobody remembered to add it here.
        try? fileManager.removeItem(at: stateURL.deletingLastPathComponent())
        return PersistedReplayState()
    }

    /// Refuses, by name, a write the volume cannot take. The important-usage
    /// capacity counts purgeable content the system would reclaim for the write.
    /// A volume that gives no answer is not a refusal.
    private func requireStorage(
        for payloadBytes: Int, at directory: URL, alreadyWritten: Int = 0
    ) throws {
        #if DEBUG
        if Self.pretendsToBeFull {
            throw PersistenceError.insufficientStorage(
                needed: Int64(payloadBytes), available: 0
            )
        }
        #endif
        // A URL remembers its answers, and this one is asked twice in one save.
        var directory = directory
        directory.removeAllCachedResourceValues()
        let available = (try? directory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        ))?.volumeAvailableCapacityForImportantUsage
            .map { $0 + Int64(alreadyWritten) }
        guard !StorageFloor.admitsWrite(
            payloadBytes: payloadBytes,
            availableBytes: available
        ) else { return }
        throw PersistenceError.insufficientStorage(
            needed: StorageFloor.requirementBytes(payloadBytes: payloadBytes),
            available: available ?? 0
        )
    }

    /// Whether what a pass learns can be written down. The journal leaves room for the
    /// reader's own file, and does not count what iOS might clear away.
    func hasRoomForTheJournal() -> Bool {
        (try? requireRoomForTheReader(besides: 0, at: visionJournalURL)) != nil
    }

    #if DEBUG
    /// The screens that speak about a full iPhone, without filling one.
    private static var pretendsToBeFull: Bool { PhoneState.told("REPLAY_DISK_FULL") == "1" }
    #endif

    private func ensureDirectory(_ directory: URL) throws {
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [
                .protectionKey:
                    FileProtectionType.completeUntilFirstUserAuthentication
            ]
        )
    }

    private func flushVisionJournal() throws {
        guard !visionJournalBuffer.isEmpty else { return }
        visionJournalBatch.failed(with: visionJournalBuffer.count)
        #if DEBUG
        if Self.pretendsToBeFull {
            throw PersistenceError.insufficientStorage(needed: 1, available: 0)
        }
        #endif
        try ensureDirectory(visionJournalURL.deletingLastPathComponent())
        // Asked before the work, which on a full iPhone grows with every photograph.
        try requireRoomForTheReader(besides: 0, at: visionJournalURL)
        var batch = Data()
        for delta in visionJournalBuffer {
            batch.append(try encoder.encode(delta))
            batch.append(0x0A)
        }
        if !fileManager.fileExists(atPath: visionJournalURL.path) {
            try Data().write(
                to: visionJournalURL,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            leaveOutOfBackup(visionJournalURL)
        }
        let handle = try FileHandle(forWritingTo: visionJournalURL)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        do {
            try handle.write(contentsOf: batch)
            try handle.synchronize()
        } catch {
            // Half a line would swallow the first photo of the next batch.
            try? handle.truncate(atOffset: end)
            throw error
        }
        visionJournalBuffer.removeAll(keepingCapacity: true)
        visionJournalBatch.landed()
    }

    private func replayVisionJournal(into state: inout PersistedReplayState) throws {
        guard fileManager.fileExists(atPath: visionJournalURL.path) else { return }
        let data = try Data(contentsOf: visionJournalURL)
        // The half line a kill left would swallow the next one written.
        if let last = data.last, last != 0x0A,
           let handle = try? FileHandle(forWritingTo: visionJournalURL) {
            let whole = data.lastIndex(of: 0x0A).map { $0 + 1 } ?? 0
            try? handle.truncate(atOffset: UInt64(whole))
            try? handle.close()
        }
        // Provenance replay needs the record, and records live in an array;
        // one index built up front instead of a scan per delta.
        var recordIndexByID: [String: Int] = [:]
        recordIndexByID.reserveCapacity(state.assets.count)
        for (index, record) in state.assets.enumerated() {
            recordIndexByID[record.stableID] = index
        }
        // Behind a finished feed whatever the index has never seen anything of is owed its
        // post: the pass that looked at it was ended before it told anybody.
        var owed: Set<String> = []
        var inDoubt = state.checkpoint.inDoubt ?? []
        defer {
            state.checkpoint.inDoubt = inDoubt.isEmpty ? nil : inDoubt
            if state.checkpoint.lastCompletedAt != nil, !owed.isEmpty {
                state.checkpoint.unrankedAssetIDs =
                    owed.union(state.checkpoint.unrankedAssetIDs ?? [])
            }
        }
        for line in data.split(separator: 0x0A) {
            // A process kill can leave one partial trailing record. Completed
            // lines remain valid; the partial asset is intentionally rescored.
            guard let delta = try? decoder.decode(
                VisionCheckpointDelta.self,
                from: Data(line)
            ) else { continue }
            state.checkpoint.scoredAssetIDs.insert(delta.assetID)
            if let signal = delta.signal {
                if state.signals[delta.assetID] == nil { owed.insert(delta.assetID) }
                state.signals[delta.assetID] = signal
                state.ioFailureReasons.removeValue(forKey: delta.assetID)
            } else {
                state.signals.removeValue(forKey: delta.assetID)
            }
            if let cropHint = delta.cropHint {
                state.cropHints[delta.assetID] = cropHint
            }
            // The last line of a picture is the one that holds.
            if delta.isInDoubt == true {
                inDoubt.insert(delta.assetID)
            } else {
                inDoubt.remove(delta.assetID)
            }
            if let index = recordIndexByID[delta.assetID] {
                if let hasMake = delta.hasCameraMake {
                    state.assets[index].hasCameraMetadata = hasMake
                }
                if delta.savedFromWeb == true {
                    state.assets[index].sourceHints.insert(.savedFromWeb)
                }
                if let origin = delta.origin {
                    state.assets[index].sourceHints.insert(origin)
                }
                state.assets[index].hear(clock: delta.clock)
            }
            if let failureReason = delta.failureReason {
                state.ioFailureReasons[delta.assetID] = failureReason
            } else {
                state.ioFailureReasons.removeValue(forKey: delta.assetID)
            }
        }
    }
}
