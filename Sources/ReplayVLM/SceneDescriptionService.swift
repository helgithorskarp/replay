import CoreImage
import Foundation

/// What the app talks to. Combines the three pieces — where the weights are
/// (``ModelStore``), how much may be resident (``ModelResidency``), and what to
/// ask (``FastVLMSceneDescriber``) — behind one call that is always safe to
/// make.
///
/// The design rule is that describing is *best effort*. Every failure mode —
/// no weights yet, download in progress, model evicted under memory pressure,
/// inference error — comes back as `nil`, which the caption path already knows
/// how to handle by writing template copy. Callers never have to branch on
/// model availability, and the feed gate is never waiting on a gigabyte.
/// WHETHER THE BONUS LAYER IS THERE, AND IF NOT, WHY NOT.
///
/// Three of these four are normal, expected states with the same consequence —
/// template captions, which the feed is built to stand on. The fourth is the
/// one that had no name: an install where the weights are present, pass every
/// check the store makes, and will never load. See `availability()`.
public enum DescriberAvailability: Equatable, Sendable {
    /// Weights are on disk and have not refused. Model words are possible.
    case available
    /// No weights yet — first launch, a download in progress, a user who
    /// declined. The oldest and most ordinary state.
    case noWeights
    /// The simulator, which has no MLX-capable Metal device and aborts the
    /// process rather than failing politely.
    case unsupportedDevice
    /// The weights are present and broken. Carries the loader's own account,
    /// so a cable check reads the reason instead of "the captions are
    /// generic".
    case weightsWillNotLoad(String)
}

public struct SceneDescriptionService: Sendable {
    public static let shared = SceneDescriptionService()

    private let store: ModelStore
    private let residency: ModelResidency
    private let prompt: String

    public init(
        store: ModelStore = .fastVLM,
        residency: ModelResidency = .shared,
        prompt: String = FastVLMSceneDescriber.defaultPrompt
    ) {
        self.store = store
        self.residency = residency
        self.prompt = prompt
    }

    /// Current download/readiness state, for surfacing in settings.
    public func state() async -> ModelStore.State {
        await store.currentState()
    }

    /// True when the weights ship inside the app rather than being fetched.
    public func isBundled() async -> Bool {
        await store.isBundled
    }

    /// True when this build shipped an EMPTY weights folder — the build was
    /// made without `Tools/loop/fetch-weights.sh`. The store already treats
    /// it as absent; this exists so the fact is readable on the device
    /// instead of showing up as "the captions are generic".
    public func hasIncompleteBundle() async -> Bool {
        await store.hasIncompleteBundle
    }

    /// Whether a description would actually be produced right now.
    ///
    /// The caption path uses this to decide whether to pay for a 1024 px hero
    /// fetch at all: with no weights resident `describeIfReady` returns nil,
    /// and fetching pixels to hand to nobody is the most expensive way to do
    /// nothing. Never downloads.
    ///
    /// THE ADMISSION ARM IS PART OF THE ANSWER NOW. `availability()` says
    /// whether the weights can ever load; it says nothing about this instant,
    /// and on a hot phone every caller paid the hero fetch before
    /// `describeAndWrite`'s own admission check refused in microseconds — 167
    /// fetches handed to nobody on the 0819 trace. A refusal here is a
    /// LATER, not a no: scheduling reads `availability()` instead, which is
    /// the question about the install rather than the moment.
    public func isReady() async -> Bool {
        guard await availability() == .available else { return false }
        return FastVLMSceneDescriber.admitsInferenceNow()
    }

    /// WHY THERE ARE NO MODEL WORDS, IN A FORM SOMETHING CAN ACT ON.
    ///
    /// `isReady` used to be `store.currentState() == .ready`, which asks one
    /// question — *are there weights on disk* — and was read by three callers
    /// as the answer to a different one: *will asking the model produce
    /// anything*. On a device whose bundle is truncated or short a shard those
    /// two answers disagree for ever, and the app believed the wrong one:
    ///
    /// * the background schedule kept asking iOS for a charger window every
    ///   two hours to run a bloom that could not bloom;
    /// * the loading bar reserved a band of its denominator for storefront
    ///   captions that were never going to be written, so it landed short;
    /// * every caption attempt paid a 1024 px hero fetch and a multi-second
    ///   doomed load before falling back to the template it was always going
    ///   to use.
    ///
    /// So the failure has a name now, and `weightsWillNotLoad` is a state the
    /// app can report and schedule around rather than a silence it re-derives
    /// thousands of times. The template floor is untouched by all of this: a
    /// describer that is unavailable for any of these reasons produces `nil`,
    /// and `nil` has always meant template copy, which is a perfectly good
    /// caption.
    public func availability() async -> DescriberAvailability {
        #if targetEnvironment(simulator)
        return .unsupportedDevice
        #else
        guard let directory = await store.readyDirectory() else {
            return .noWeights
        }
        let key = FastVLMSceneDescriber.residencyKey(for: .directory(directory))
        if let reason = await residency.loadRefusal(for: key) {
            return .weightsWillNotLoad(reason)
        }
        return .available
        #endif
    }

    /// Describes the image if — and only if — the weights are already on disk.
    ///
    /// Never downloads and never throws. `nil` means "write a template
    /// caption", which is a perfectly good caption, not a failure.
    public func describeIfReady(imageAt url: URL) async -> String? {
        guard let describer = await readyDescriber() else { return nil }
        return try? await describer.describe(imageAt: url)
    }

    /// The device path — the app already holds a decoded frame.
    public func describeIfReady(image: CIImage) async -> String? {
        await describeReportingIfReady(image: image)?.description
    }

    /// `describeIfReady` with the account of what happened. `nil` still means
    /// exactly one thing — there is no describer to ask — and every other
    /// outcome comes back named in the report.
    public func describeReportingIfReady(image: CIImage) async -> SceneWriting? {
        guard let describer = await readyDescriber() else { return nil }
        return await describer.describeReporting(image: image).writing
    }

    /// The shipping look, reporting.
    ///
    /// A `nil` here means one thing and one thing only: there is no describer
    /// — no weights on disk, or the simulator. Every other ending, including
    /// the ones that used to arrive as a swallowed throw, comes back as a
    /// `SceneWriting` whose report names it. The `try?` two lines up was the
    /// device's whole account of a nine-second failure.
    ///
    /// It used to take a fact sheet, because the same call wrote the feed's
    /// words from it. Nothing writes now; the look buys a sentence.
    public func describeAndWriteReportingIfReady(
        image: CIImage
    ) async -> SceneWriting? {
        guard let describer = await readyDescriber() else { return nil }
        return await describer.describeAndWriteReporting(image: image).writing
    }

    private func readyDescriber() async -> FastVLMSceneDescriber? {
        // The simulator has no MLX-capable Metal device, and MLX does not
        // fail politely there: `mlx::core::metal::Device()` aborts the whole
        // process the moment anything touches the allocator. That abort took
        // the app down in a loop on the indexing screen, which describes a
        // frame as part of its normal display. Declining here is the graceful
        // path the callers already handle — captions fall back to templates,
        // the showcase falls back to its assembled sentence.
        #if targetEnvironment(simulator)
        return nil
        #else
        guard let directory = await store.readyDirectory() else { return nil }
        return FastVLMSceneDescriber(
            source: .directory(directory),
            residency: residency,
            prompt: prompt
        )
        #endif
    }

    /// Starts (or joins) the weight download. Call from an explicit user
    /// action or a background moment — never from the caption path.
    @discardableResult
    public func prepare(
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        let url = try await store.prepare(progress: progress)
        // FRESH WEIGHTS DESERVE A FRESH ATTEMPT. A cached load refusal is a
        // fact about the files that were there; a completed download replaces
        // them, and a refusal outliving its weights is the same permanence bug
        // pointing the other way.
        await residency.forget(
            FastVLMSceneDescriber.residencyKey(for: .directory(url))
        )
        return url
    }

    /// Releases the resident model. Call when the feed goes idle, on memory
    /// pressure, and before the Vision indexing pass so the two never overlap.
    public func releaseMemory() async {
        await residency.evict()
    }

    /// Deletes the downloaded weights.
    public func deleteDownloadedModel() async throws {
        if let directory = await store.readyDirectory() {
            await residency.forget(
                FastVLMSceneDescriber.residencyKey(for: .directory(directory))
            )
        }
        await residency.evict()
        try await store.delete()
    }
}
