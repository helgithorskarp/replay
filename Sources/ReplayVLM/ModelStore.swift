import Foundation
import HuggingFace
import ReplayCore

/// Owns the on-disk copy of a model's weights.
///
/// The weights are downloaded, never bundled: ~1.3 GB inside the app binary
/// would be paid by every user at install, including the ones who never scroll
/// far enough to need a caption, and it would make swapping in a smaller
/// quantisation an app update rather than a config change.
///
/// The contract that matters to the rest of the app is
/// ``readyDirectory`` returning `nil`. **A missing model is a normal state, not
/// an error state.** It is what happens on first launch, while downloading,
/// after a failure, and on a device where the user declined the download — so
/// the caption path treats it as "use templates" rather than as something to
/// report or retry in a loop. Nothing here is allowed to block the feed gate.
public actor ModelStore {
    public enum State: Sendable, Equatable {
        case absent
        case downloading(fractionCompleted: Double)
        case ready(URL)
        /// Carries a message rather than an `Error` so the state stays
        /// `Equatable` and cheap to diff for UI.
        case failed(String)
    }

    /// The describer's weights, shipped inside the app.
    ///
    /// This carried no `bundledName` and could not safely be given one: the
    /// only bundled directory the project knew about was
    /// `ReplayApp/Resources/FastVLM.model`, and since a bundle wins outright
    /// in `currentState` a `bundledName` would have silently revived Apple's
    /// research-licensed FastVLM weights — "Research Purposes... excluding
    /// any commercial product" — in place of the LFM download. So the note
    /// stood and the model stayed a 480 MB Wi-Fi transfer that begins AFTER
    /// the first feed exists.
    ///
    /// That download is the whole reason the describer reached nobody: on the
    /// owner's 2026-08-04 run, eleven of the twelve model captions landed at
    /// feed position 187 or later, behind the reader, and there is no
    /// evidence in his index that a description ever reached a caption at
    /// all. Bundling removes every failure mode a transfer has — no hosting,
    /// no throttled CDN, no waiting on Wi-Fi, no first-run window where the
    /// captions are worse, and it works offline on first launch.
    ///
    /// `LFM2.5-VL-450M-8bit` is 536 MB on disk. That is the price, paid by
    /// every install including the ones that never scroll far enough to need
    /// it, and it is the trade this makes deliberately: the alternative is a
    /// feature that measurably does not arrive.
    ///
    /// The FastVLM directory is deleted from the repository in the same
    /// change, so the name below cannot resolve to it.
    public static let fastVLM = ModelStore(
        repoID: FastVLMSceneDescriber.defaultModelID,
        bundledName: bundledDirectoryName
    )

    /// The folder name inside the app bundle. The weights are not committed
    /// to git — 536 MB of binary would be — so `Tools/loop/fetch-weights.sh`
    /// places them and the Xcode target copies the folder as a resource. A
    /// missing folder is a normal state: `bundled` resolves to nil, the store
    /// falls back to the download path, and captions degrade to templates.
    public static let bundledDirectoryName = "Qwen3-VL-4B-Instruct-4bit"

    public let repoID: String
    private let root: URL
    /// Weights shipped inside the app, when present.
    ///
    /// This is the shipping arrangement: a 4-bit FastVLM is ~530 MB, small
    /// enough to live in the app itself, and bundling removes every failure
    /// mode a download has — no hosting, no throttled CDN, no waiting on
    /// Wi-Fi, no first-run window where captions are worse. It works offline
    /// on first launch. The download path below is kept because the *next*
    /// model may be too large to bundle, and because a model that can be
    /// fetched can also be updated without an app release.
    private let bundled: URL?
    /// A bundled directory that exists but holds no model.
    ///
    /// Kept as a separate fact rather than folded into `bundled` so the
    /// difference between "this build ships no weights" and "this build ships
    /// an EMPTY weights folder" is visible in Settings and in a cable check,
    /// instead of being discovered as a caption complaint months later.
    public let bundledDirectoryIsIncomplete: Bool
    private var state: State = .absent
    /// The in-flight download, so concurrent callers join it rather than
    /// starting a second 1.3 GB transfer.
    private var inFlight: Task<URL, Error>?

    public init(repoID: String, root: URL? = nil, bundledName: String? = nil) {
        self.repoID = repoID
        self.root = root ?? Self.defaultRoot(for: repoID)
        let bundledDirectory = bundledName.flatMap {
            Bundle.main.url(forResource: $0, withExtension: nil)
        }
        // A FOLDER IS NOT A MODEL, and this one is a folder REFERENCE.
        //
        // The 536 MB of weights are not committed to git, so the checkout
        // carries `ReplayApp/Resources/LFM2.5-VL-450M-8bit/PLACEHOLDER.md` to
        // keep the Xcode folder reference resolvable — which means the
        // directory ships in the app bundle whether or not
        // `Tools/loop/fetch-weights.sh` was ever run. Taking its existence as
        // proof of weights is how the describer was switched off, silently,
        // in every build made without that script: `Bundle.main.url` was
        // non-nil, so `isBundled` was true, so `currentState()` answered
        // `.ready` on a directory holding one markdown file. Then
        // `describeIfReady` returned nil forever (`try?` swallowed the load
        // failure), `startVisionModelDownloadIfNeeded` never fired because it
        // guards `case .absent`, Settings offered no download because the
        // model was "bundled", and the loading screen fell back to its
        // Vision-tag template on every launch for the life of the install.
        //
        // So the bundled copy is held to exactly the completeness test the
        // downloaded copy has always been held to. An incomplete bundle is
        // `.absent`: the download path revives, Settings offers it, and the
        // caption path degrades to templates — all behaviour that already
        // existed and is already exercised.
        self.bundled = bundledDirectory.flatMap {
            Self.isComplete(at: $0) ? $0 : nil
        }
        self.bundledDirectoryIsIncomplete =
            bundledDirectory != nil && bundledDirectory != self.bundled
    }

    /// True when usable weights ship with the app and cannot be removed.
    ///
    /// False for a placeholder-only directory — otherwise Settings hides the
    /// download from the one user who needs it most.
    public var isBundled: Bool { bundled != nil }

    /// True when the app shipped a weights folder with no weights in it.
    /// Purely diagnostic: the store already behaves as if nothing were
    /// bundled.
    public var hasIncompleteBundle: Bool { bundledDirectoryIsIncomplete }

    /// Application Support, which is backed up and not user-visible. Weights
    /// are re-downloadable, so this is marked excluded from backup below.
    private static func defaultRoot(for repoID: String) -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base
            .appendingPathComponent("ReplayModels", isDirectory: true)
            .appendingPathComponent(
                repoID.replacingOccurrences(of: "/", with: "__"),
                isDirectory: true
            )
    }

    /// Wi-Fi only, and yielding to anything the user is actually waiting on.
    ///
    /// The download starts by itself, so it has to be a good citizen: several
    /// hundred megabytes pulled over cellular without being asked is a real
    /// cost to someone on a metered plan, and captions are not worth it.
    /// `allowsExpensiveNetworkAccess = false` excludes cellular and personal
    /// hotspots; `allowsConstrainedNetworkAccess = false` respects Low Data
    /// Mode. If neither is available the transfer simply waits.
    private static var transferConfiguration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.allowsExpensiveNetworkAccess = false
        configuration.allowsConstrainedNetworkAccess = false
        configuration.waitsForConnectivity = true
        configuration.networkServiceType = .background
        return configuration
    }

    public func currentState() -> State {
        // The bundle wins outright — but only a bundle that passed the same
        // completeness test as a download (see `init`). A placeholder-only
        // folder is not bundled weights and never reaches here.
        if let bundled { return .ready(bundled) }
        if case .absent = state, isComplete {
            state = .ready(root)
        }
        return state
    }

    /// The directory to load from, or `nil` when there is nothing to load.
    ///
    /// Never starts a download. Callers on the caption path use this so that a
    /// missing model degrades to template copy instantly instead of stalling
    /// behind a transfer.
    public func readyDirectory() -> URL? {
        if case .ready(let url) = currentState() { return url }
        return nil
    }

    /// A snapshot is only usable if the weights *and* the tokenizer arrived.
    /// A partial directory loads and then fails deep inside the model, which
    /// is far harder to diagnose than a missing one.
    private var isComplete: Bool { Self.isComplete(at: root) }

    /// The same test, applied to any directory — the downloaded copy and the
    /// bundled one. One definition, because the bug was having two.
    ///
    /// The test itself lives in Core as `WeightBundle.isWhole`, for the reason
    /// its header gives: a name-only check ("something ends in .safetensors")
    /// passes one shard of two and passes a file truncated at any point, and
    /// both of those produce an install whose describer is permanently
    /// `loadFailed` while every state this store can report says `.ready`.
    /// Kept here it would be covered by nothing; kept in Core it is covered by
    /// `swift test` on the Mac, against the real shipped bundle.
    static func isComplete(at directory: URL) -> Bool {
        WeightBundle.isWhole(at: directory)
    }

    /// Downloads the weights if they are not already present.
    ///
    /// Safe to call repeatedly and from anywhere: an existing download is
    /// joined rather than duplicated, and a completed one returns immediately.
    @discardableResult
    public func prepare(
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        if let bundled { return bundled }
        if let url = readyDirectory() { return url }
        if let inFlight { return try await inFlight.value }

        let task = Task<URL, Error> { [root, repoID] in
            try FileManager.default.createDirectory(
                at: root,
                withIntermediateDirectories: true
            )
            let client = HubClient(session: URLSession(configuration: Self.transferConfiguration))
            let url = try await client.downloadSnapshot(
                of: Repo.ID(stringLiteral: repoID),
                to: root
            ) { p in
                progress?(p.fractionCompleted)
            }
            var resource = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? resource.setResourceValues(values)
            return url
        }
        inFlight = task
        state = .downloading(fractionCompleted: 0)

        do {
            let url = try await task.value
            inFlight = nil
            state = isComplete ? .ready(root) : .failed("incomplete download")
            if case .failed(let message) = state {
                throw ModelStoreError.incomplete(message)
            }
            return url
        } catch {
            inFlight = nil
            state = .failed(error.localizedDescription)
            throw error
        }
    }

    /// Removes the weights. The model is re-downloadable, so this is the
    /// honest way to give the user their gigabyte back.
    public func delete() throws {
        // Nothing to reclaim: bundled weights are part of the app binary and
        // removing them would only break captions until the next reinstall.
        guard bundled == nil else { return }
        inFlight?.cancel()
        inFlight = nil
        try? FileManager.default.removeItem(at: root)
        state = .absent
    }
}

public enum ModelStoreError: LocalizedError {
    case incomplete(String)

    public var errorDescription: String? {
        switch self {
        case .incomplete(let message):
            "Model download did not complete: \(message)"
        }
    }
}
