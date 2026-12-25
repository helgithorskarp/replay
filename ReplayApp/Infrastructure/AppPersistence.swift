import Foundation
import ReplayCore

struct IndexCheckpoint: Codable, Hashable, Sendable {
    var libraryFingerprint = ""
    var metadataComplete = false
    var scoredAssetIDs: Set<String> = []
    var lastCompletedAt: Date?
    /// Photographs have been read, or are being read, that the feed has not
    /// been ranked with yet. Set while a catch-up works and cleared when its
    /// posts are in, so one that is cut short is picked up at the next visit.
    var hasDeferredLibraryChange = false
    /// Where the last pass stopped asking originals whether a camera wrote
    /// them, so the next one carries on instead of restarting at the front of
    /// the roll and re-failing on the same iCloud-evicted assets forever.
    /// See `AppModel.backfillCameraHeaders`.
    ///
    /// OPTIONAL ON PURPOSE: Swift's synthesized decoder throws on a missing
    /// key rather than falling back to a property's default, so a
    /// non-optional addition here would fail to decode every index already on
    /// a phone.
    var cameraHeaderCursor: Int?
    /// Which version of the camera-header READER produced the verdicts already
    /// stored on this index. See `AppModel.cameraHeaderReaderVersion`.
    ///
    /// A stored `false` is permanent — `backfillCameraHeaders` only visits
    /// assets whose verdict is still `nil`, and `CameraHeaderPrior` never
    /// overrides a stated verdict — so when the reader is FIXED there is no
    /// path by which it re-answers what the broken one got wrong. On his phone
    /// that is 54 videos, every one a `true` recorded as `false`, and four of
    /// the must clusters his feed is missing are among them. This stamp is how
    /// a reader fix reaches records that already exist: once, bounded, and only
    /// ever by clearing a verdict back to "unknown", which convicts nothing.
    ///
    /// Optional for the same decoder reason as the cursor above; a missing key
    /// reads as nil, which correctly means "written before this existed".
    var cameraHeaderReaderVersion: Int?
    /// When the feed last became a DRAFT waiting on deferred assets, and how
    /// many it was waiting on then.
    ///
    /// Both Optional for the reason above, and both exist so the draft can
    /// EXPIRE: a phone that is never on Wi-Fi and power would otherwise have
    /// its unread posts ranked again for ever — see
    /// `AppModel.redraftUnread` and `TuningConfiguration.deferredDraftLifetime`.
    /// The count is what distinguishes "the heal is under way" from "the heal
    /// is not happening": when it falls, the clock restarts.
    var deferredDraftStartedAt: Date?
    var deferredDraftAssetCount: Int?
    /// Photographs read since the feed was last ranked with all it had. A
    /// catch-up cut short leaves them here, so the next one still knows whose
    /// posts it is there to bring.
    var unrankedAssetIDs: Set<String>?
    /// One-shot stamp for `AppModel.restampCaptionsAsTimeAndPlace`: the 0821
    /// ruling made every caption a place and a date derived from the post's
    /// own persisted fact sheet, so a queue already on a phone is re-worded in
    /// one walk at load rather than waiting for the epoch to retire it.
    /// Stamped once per migration version; a nil reads as "never run", which
    /// is correct for every index that predates this.
    ///
    /// It replaces `deadFamilyReopenVersion`, whose sweep hunted the
    /// fingerprints of four dead sentence families — all of which are now gone
    /// by construction. The old key is simply ignored on decode.
    var timePlaceRestampVersion: Int?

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
        timePlaceRestampVersion = try container.decodeIfPresent(
            Int.self, forKey: .timePlaceRestampVersion
        )
    }
}

struct UserPreferences: Codable, Hashable, Sendable {
    var onboardingComplete = false
    var isMuted = false
    var namedPlaces: [String: String] = [:]
    var hiddenPostIDs: Set<String> = []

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

    /// THE RULE: A FIELD ADDED TO A PERSISTED TYPE MAY NEVER COST A USER
    /// THEIR INDEX. AN INSTALL IS A NO-OP TO STATE.
    ///
    /// This is PREVENTION, not a post-mortem, and the difference matters
    /// enough to write down. It was built while chasing the 0813 install that
    /// reset the owner's index (3,266 signals → 2,046, 71 scene descriptions
    /// → 4). DECODE WAS NOT THE CAUSE: the exact pre-wipe bytes off his phone
    /// are checked in at `Tests/ReplayCoreTests/Fixtures/`, and they decode
    /// whole and complete against the very commits that shipped that install —
    /// every asset, every signal, every post. Whatever reset that index, it
    /// was not this file refusing to read. Do not re-derive the wrong cause
    /// from the existence of this initialiser; the open leads are recorded in
    /// the run notes, and the decisive device-side check is whether
    /// `index-v1.json.unreadable` exists in the container (it only can if
    /// `load()` quarantined).
    ///
    /// What the investigation DID establish is that the hazard is real and was
    /// unguarded. There is no version field on this struct — the file is
    /// called `index-v1` and nothing reads the `1` — so the synthesized
    /// decoder throws on ANY missing non-Optional key, ANYWHERE in the graph:
    /// `PostSpec`, `VisionSignals`, `ClusterCandidate`, a nested
    /// `NormalizedRect`. `load()` answers a throw by quarantining the file and
    /// handing back a virgin state, so one strict field in one nested type
    /// would reindex every phone that already had a roll. Measured on that
    /// fixture by deleting each distinct key in turn: 106 of its 211 keys were
    /// load-bearing that way — 106 standing chances to wipe an install — and
    /// with the tolerant decoders in this file and `Models.swift`, 0 are. The
    /// convention that was supposed to prevent it — "add only Optionals" — was
    /// written in a comment and enforced by nothing; it is enforced by
    /// `DeviceIndexDecodeTests` now.
    ///
    /// So the graph is decoded SECTION BY SECTION, each in its own failure
    /// domain. A section that will not decode falls back to its empty value
    /// and the others survive, which turns the blast radius of a schema
    /// change from "the reader's whole library" into "the one section that
    /// changed" — and every section here except `preferences` and the
    /// reader's feed choices is DERIVED, so rebuilding it is invisible.
    ///
    /// What this does NOT do is paper over the loss. A section that is gone
    /// has to be rebuilt, and the checkpoint is the thing that decides
    /// whether it ever will be, so it is reconciled below rather than
    /// trusted. Corruption of the file as a whole — not an object, truncated,
    /// unreadable bytes — still throws from the container call above and
    /// still lands in `load()`'s recovery, which is where a genuinely
    /// unreadable index belongs.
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

        // SCORED MEANS "ITS SIGNALS ARE ON DISK", AND THAT HAS TO STAY TRUE.
        //
        // `scoredAssetIDs` is the plan's only memory of what it can skip. If
        // the signals went and the checkpoint stayed, every one of those
        // assets would be skipped by every future pass while having nothing
        // to contribute to a post — a roll that shrinks silently and can
        // never heal, which is strictly worse than the reindex this whole
        // initialiser exists to avoid. Clearing the checkpoint costs one pass
        // and gets everything back.
        //
        // `cropHints` deliberately does NOT do this. A missing hint is a
        // fallback crop on a page, not a missing memory, and rescoring the
        // library to recover framing would be paying the reindex to avoid a
        // rounding error.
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
    /// Provenance earned at the scoring moment (deepfix R2). Journalled with
    /// the signal so a force-quit between the score and the next rerun save
    /// cannot produce a scored-but-provenance-less asset on resume — the one
    /// gap the deleted calibration sweep used to paper over, and a gap the
    /// camera header had on every path until now. Optional: old journals
    /// decode as absent, nothing migrates.
    var hasCameraMake: Bool? = nil
    /// Written by versions before `origin`; still read from their journals.
    var savedFromWeb: Bool? = nil
    var origin: SourceHint? = nil
}

enum PersistenceError: LocalizedError {
    case invalidContainer
    /// THE FAILURE THIS APP HAD NO WORD FOR.
    ///
    /// Refused BEFORE the write rather than reported after it: an atomic write
    /// that runs out of room part-way leaves a half-written temporary beside a
    /// good snapshot, and the failure the caller sees is indistinguishable
    /// from an encoding error. Refusing first makes the state nameable — see
    /// `StorageFloor` — and leaves the last good index exactly where it was.
    case insufficientStorage(needed: Int64, available: Int64)

    var errorDescription: String? {
        switch self {
        case .invalidContainer:
            "Replay can’t reach its own storage on this iPhone."
        case .insufficientStorage(let needed, let available):
            "Not enough storage to save your feed: needs about "
                + "\(needed / 1_000_000) MB, \(available / 1_000_000) MB free."
        }
    }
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

    /// `root` is for tests; the app's own folder is the default.
    init(fileManager: FileManager = .default, root: URL? = nil) {
        self.fileManager = fileManager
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

    /// An index that cannot be read costs a reindex, not the app.
    ///
    /// This used to rethrow, and a throw here is terminal: `AppModel.start()`
    /// turns it into `.failed`, which draws `FailureView` — three lines of text
    /// and **no control of any kind**. The screen tells the reader a rebuild
    /// will happen and then offers no way to make one happen. The only exits
    /// were deleting the app or reinstalling it.
    ///
    /// The ways to get here are not exotic. There is **no version field** on
    /// `PersistedReplayState` — the file is called `index-v1` and nothing reads
    /// the `1` — so the synthesized decoder throws on any missing non-Optional
    /// key. The convention that keeps that from happening ("add only
    /// Optionals") is documented at the top of this file and enforced by
    /// nothing: the first non-Optional field anyone adds bricks every install
    /// that already exists. A truncated write from a force-quit does the same.
    ///
    /// So: keep the unreadable file aside — it is the only forensic copy, and
    /// throwing it away would delete the evidence of whatever broke it — drop
    /// the sidecars that are now meaningless without it, and hand back a virgin
    /// state. The user pays one reindex. Nothing else in the app has to know.
    func load() throws -> PersistedReplayState {
        // Half a save that a kill left behind, as big as the index itself.
        try? fileManager.removeItem(at: nextStateURL)
        var state: PersistedReplayState
        var indexWasRead = false
        var journalIsMeaningless = false
        if fileManager.fileExists(atPath: stateURL.path) {
            // READ AND DECODE ARE NOT THE SAME FAILURE, AND ONLY ONE OF THEM
            // MEANS THE FILE IS BAD.
            //
            // Reading the bytes is done OUTSIDE the recovery `catch` and the
            // error is rethrown untouched. A read can fail for reasons that
            // have nothing to do with the contents and are gone by the next
            // launch — and one of them is routine: this file is written
            // `completeUntilFirstUserAuthentication`, so a background pass that
            // wakes after a reboot and before the first unlock CANNOT read it.
            // Quarantining on that would have destroyed a perfectly good index
            // on a schedule, which is worse than the terminal screen this
            // recovery exists to remove.
            //
            // Failing loud here costs nothing: `start()` shows the failure and
            // the file is untouched, so the next launch simply works.
            let data = try Data(contentsOf: stateURL, options: .mappedIfSafe)
            do {
                state = try IndexFile.read(data)
                    ?? decoder.decode(PersistedReplayState.self, from: data)
                indexWasRead = true
            } catch {
                // The bytes were readable and are not a `PersistedReplayState`.
                // THAT is a bad file.
                quarantineUnreadableState()
                journalIsMeaningless = true
                state = PersistedReplayState()
            }
        } else {
            state = PersistedReplayState()
        }
        // A journal written against a state we could not read describes assets
        // that no longer exist here; replaying it is at best noise. It is only
        // replayed when the snapshot it belongs to survived — and when it is,
        // a read failure still throws, so a transient one leaves the journal on
        // disk for the next launch instead of being silently discarded by the
        // very next `save()`.
        if !journalIsMeaningless {
            try replayVisionJournal(into: &state)
        }
        let readerPart = try reader.load(decoder: decoder)
        readerPart?.restore(into: &state, indexSurvived: indexWasRead)
        generation = state.generation
        leaveOutOfBackup(stateURL)
        if readerPart == nil, indexWasRead {
            // The first launch with a file of its own: out of the index and
            // into it, before anything can go wrong with either.
            try? saveReader(ReaderPart(of: state))
        }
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
        try reader.save(part, encoder: encoder)
    }

    /// Moves the unreadable snapshot out of the way and clears what depended on
    /// it. Every step is best-effort: a recovery path that can itself throw is
    /// not a recovery path.
    private func quarantineUnreadableState() {
        // ONE COPY, NOT ONE PER LAUNCH. The name used to carry a
        // `timeIntervalSince1970` stamp, which is a non-monotonic clock at
        // one-second granularity — so repeated failures either piled up full
        // 13 MB copies for ever (nothing anywhere deletes them, including
        // Start Over) or, if the wall clock ever stepped backwards, collided
        // and fell through to the unconditional delete below, destroying the
        // one forensic copy this whole path exists to keep.
        try? fileManager.removeItem(at: quarantineURL)
        try? fileManager.moveItem(at: stateURL, to: quarantineURL)
        leaveOutOfBackup(quarantineURL)
        // If the move still failed, leave the original ALONE. Deleting it was
        // the old fallback and it threw away the evidence; a file that fails to
        // decode is re-quarantined harmlessly next launch, and this process
        // already has its virgin state.
        guard !fileManager.fileExists(atPath: stateURL.path) else { return }
        // THE EMBEDDINGS ARE MOVED, NOT DELETED. The old justification —
        // "keeping them would leave vectors for assets with no signals" — does
        // not hold: the sidecar is keyed by stable asset id and is consulted by
        // id, so a reindex matches what survived and ignores what it cannot
        // place. Hard-deleting it threw away 1,768 full-fidelity feature prints
        // that nothing can regenerate without re-running Vision over the whole
        // roll, and it did so on the same untyped failure that could just be a
        // file the phone declined to read this once.
        //
        // The journal IS deleted: it is a list of deltas against a snapshot
        // that is now gone, it is small, and replaying it against a virgin
        // state describes assets that do not exist there.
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
        try saveReader(ReaderPart(of: state))
        // The atomic main snapshot now contains every in-memory delta. If a
        // crash occurs before removal, replaying duplicate journal records is
        // harmless because they are keyed by stable asset id.
        visionJournalBuffer.removeAll(keepingCapacity: true)
        visionJournalBatch.landed()
        try? fileManager.removeItem(at: visionJournalURL)
        // The embedding sidecar is standalone (never merged into the JSON
        // snapshot); a save is simply a good moment to land buffered vectors.
        try? embeddings.flush()
        try? plates.flush()
    }

    private func saveIndex(_ state: PersistedReplayState) throws {
        let directory = stateURL.deletingLastPathComponent()
        try ensureDirectory(directory)
        var state = state
        state.generation = generation + 1
        // ASK THE DISK BEFORE COMMITTING TENS OF MEGABYTES TO IT.
        //
        // A full disk was a silent loss: the checkpoint discarded, the pass
        // carrying on as if it had been written, and the next launch reading
        // the library again from wherever the last good write happened to be.
        // The file there now is the best guess at the size of the next one, and
        // once that one is written its own size settles it.
        //
        // The floor is a share of the payload rather than a fixed reserve
        // (`StorageFloor`), because a 300-asset roll's index is a few hundred
        // kilobytes and has no business demanding the same slack as a
        // 15,000-asset one.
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
    }

    // MARK: - Grey plates

    /// Photos with no plate are judged by clock and print, so a file that did
    /// not open costs one session some repeats and never a rescan.
    func loadPlates(wanted: Set<String> = []) -> [String: GreyPlate] {
        try? plates.flush()
        return (plates.load(wanted: wanted) ?? [:]).mapValues(GreyPlate.init(encoded:))
    }

    func appendPlate(assetID: String, plate: GreyPlate) throws {
        try plates.append(id: assetID, payload: plate.encoded)
    }

    // MARK: - Embedding sidecar (P5)

    /// What one read of the sidecar found, and whether the file could be read
    /// at all.
    ///
    /// The second half is not bookkeeping. A signal with no vector reads the
    /// same whether its record was lost or the file simply did not open this
    /// launch, and a photo with no vector is read again. Only the reader can
    /// tell the two apart, and only at the moment it looks. See
    /// `ScanStateGuard.vectorsToReadAgain`.
    struct EmbeddingSidecar: Sendable {
        var vectors: [String: [Float]] = [:]
        var couldNotBeRead = false
    }

    /// Full-fidelity Vision feature prints, stored as float16 outside the JSON
    /// snapshot, one record per photo.
    ///
    /// `only` is for somebody who wants a few of them.
    func loadEmbeddings(
        wanted: Set<String> = [], only: Set<String>? = nil
    ) -> EmbeddingSidecar {
        // Read more than once in a launch, so what is waiting goes in first.
        try? embeddings.flush()
        guard var records = embeddings.load(wanted: wanted) else {
            return EmbeddingSidecar(couldNotBeRead: true)
        }
        if let only { records = records.filter { only.contains($0.key) } }
        return EmbeddingSidecar(vectors: records.mapValues { payload in
            payload.withUnsafeBytes { bytes in
                (0..<bytes.count / 2).map {
                    Float(bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Float16.self))
                }
            }
        })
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
        origin: SourceHint? = nil
    ) throws {
        visionJournalBuffer.append(
            VisionCheckpointDelta(
                assetID: assetID,
                signal: signal,
                cropHint: cropHint,
                failureReason: failureReason,
                hasCameraMake: hasCameraMake,
                origin: origin
            )
        )
        guard visionJournalBatch.isDue(visionJournalBuffer.count) else { return }
        try flushVisionJournal()
    }

    /// The factory-reset: every file gone, every buffer dropped, a virgin
    /// state returned. This keeps NOTHING — not preferences, not exclusions,
    /// not hidden media — because its purpose is re-living the first launch
    /// exactly.
    func wipeAllState() -> PersistedReplayState {
        visionJournalBuffer.removeAll(keepingCapacity: false)
        visionJournalBatch.landed()
        embeddings.remove(includingSetAside: true)
        plates.remove(includingSetAside: true)
        reader.remove()
        generation = 0
        // The whole folder and not a list of names: a file added later must not
        // survive a wipe because nobody remembered to add it here.
        try? fileManager.removeItem(at: stateURL.deletingLastPathComponent())
        return PersistedReplayState()
    }

    /// Refuses a write the volume cannot land, by name.
    ///
    /// `volumeAvailableCapacityForImportantUsage` rather than plain free
    /// space: it is the one iOS answer that accounts for purgeable content the
    /// system will reclaim for a write it considers important, which is
    /// exactly what a user's index is. A volume that declines to answer is not
    /// a refusal — the write proceeds and fails honestly if it must.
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

    #if DEBUG
    /// The screens that speak about a full iPhone, without filling one.
    private static let pretendsToBeFull =
        ProcessInfo.processInfo.environment["REPLAY_DISK_FULL"] == "1"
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
        for line in data.split(separator: 0x0A) {
            // A process kill can leave one partial trailing record. Completed
            // lines remain valid; the partial asset is intentionally rescored.
            guard let delta = try? decoder.decode(
                VisionCheckpointDelta.self,
                from: Data(line)
            ) else { continue }
            state.checkpoint.scoredAssetIDs.insert(delta.assetID)
            if let signal = delta.signal {
                state.signals[delta.assetID] = signal
                state.ioFailureReasons.removeValue(forKey: delta.assetID)
            } else {
                state.signals.removeValue(forKey: delta.assetID)
            }
            if let cropHint = delta.cropHint {
                state.cropHints[delta.assetID] = cropHint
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
            }
            if let failureReason = delta.failureReason {
                state.ioFailureReasons[delta.assetID] = failureReason
            } else {
                state.ioFailureReasons.removeValue(forKey: delta.assetID)
            }
        }
    }
}
