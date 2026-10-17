import Foundation
import MLX
import MLXLMCommon
import ReplayCore

/// Serialises model evaluation across every caller.
///
/// Loading is already exclusive — `ModelResidency` holds one container — but
/// nothing stopped two callers *evaluating* on that container at once, and
/// there are two independent ones: the caption pass and the loading screen.
/// Concurrent evaluation multiplies the transient cost (activations, KV cache,
/// image encoder) by the number of callers on top of the resident weights,
/// which is what took the app down on the loading screen.
///
/// An actor alone is not enough: Swift actors are reentrant, so `await` inside
/// an actor method lets another call in. This holds an explicit flag and queues
/// the rest.
actor InferenceGate {
    static let shared = InferenceGate()

    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Deliberately acquire/release rather than a closure: the work involves
    /// `UserInput.Image`, which is not `Sendable` and so cannot be captured
    /// into a `@Sendable` body. This keeps evaluation in the caller's
    /// isolation domain while still serialising it.
    func acquire() async {
        while busy {
            await withCheckedContinuation { waiting.append($0) }
        }
        busy = true
    }

    func release() {
        busy = false
        if !waiting.isEmpty { waiting.removeFirst().resume() }
    }
}

public enum ModelResidencyError: LocalizedError {
    case insufficientMemory(needed: Int, available: Int)
    /// These weights have already failed to load once in this process, and
    /// nothing about them will have changed since. See `loadRefusals`.
    case loadRefusedEarlier(String)

    public var errorDescription: String? {
        switch self {
        case .insufficientMemory(let needed, let available):
            "Not enough memory for the vision model: needs about "
                + "\(needed / 1_000_000) MB, \(available / 1_000_000) MB available."
        case .loadRefusedEarlier(let message):
            "The vision model on this device will not load: \(message)"
        }
    }
}

/// Enforces the project's single-resident model policy.
///
/// Replay is expected to grow more on-device models over time (scene
/// description today, others later). Weights are the dominant memory cost —
/// FastVLM-0.5B alone is well over half the jetsam budget on a 4 GB device —
/// so two resident models is not a tuning problem, it is a crash.
///
/// The rule is therefore structural rather than advisory: **this actor owns the
/// only reference to a loaded model, and loading a second one evicts the
/// first.** Peak memory stays at roughly one model no matter how many models
/// ship, which turns every future model into a disk cost instead of a memory
/// cost. Retrofitting this after several models are wired in would be a
/// rewrite, so it exists before the first one.
public actor ModelResidency {
    public static let shared = ModelResidency()

    /// A loaded model plus the identity of what was loaded, so a request for
    /// the same model reuses it and a request for a different one evicts.
    private struct Resident {
        let key: String
        let container: ModelContainer
    }

    private var resident: Resident?

    /// Set once, on first load. MLX's buffer cache will otherwise happily grow
    /// to fill available memory, which reads as a leak and gets the app
    /// jettisoned on a device long before it would on a Mac.
    private var didConfigureCache = false

    /// WEIGHTS THAT HAVE ALREADY REFUSED TO LOAD, AND WHY.
    ///
    /// A truncated bundle, a shard that never arrived, a format this build of
    /// MLX cannot read: all of them throw out of `load()` and all of them will
    /// throw again, identically, every time they are asked, because nothing
    /// about a file on disk changes between two calls a second apart. Until
    /// now the app asked anyway — the caption path calls this on every post,
    /// so a broken bundle bought a multi-second doomed load, a 1024 px hero
    /// fetch to hand to nobody, and a swallowed `try?`, for the life of the
    /// install. Three subsystems (`isReady`, the background schedule, the bar's
    /// bloom reservation) all went on reporting the describer as available
    /// while it had never once produced a word.
    ///
    /// Deliberately NOT populated by `insufficientMemory`. That refusal is a
    /// statement about this instant — a phone that is short of headroom now
    /// usually is not in a minute — and caching it would turn one busy moment
    /// into a permanent loss of the bonus layer, which is the exact failure
    /// this map exists to end.
    ///
    /// Cleared by `forget(_:)` when the weights themselves are replaced.
    ///
    /// `REPLAY_DISABLE=describe.loadRefusalSticks` restores the shipped
    /// retry-for-ever behaviour.
    private var loadRefusals: [String: String] = [:]

    public init() {}

    /// Whether `key` is the currently resident model.
    public func isResident(_ key: String) -> Bool {
        resident?.key == key
    }

    /// Why these weights will not load, or nil if they have never been asked
    /// or have never refused. The named degraded state, readable without
    /// attempting anything.
    public func loadRefusal(for key: String) -> String? {
        loadRefusals[key]
    }

    /// Forgets a refusal, because the thing it was about is gone: a delete, a
    /// re-download, a new bundle. A refusal outliving its weights would be the
    /// same permanence bug pointing the other way.
    public func forget(_ key: String) {
        loadRefusals.removeValue(forKey: key)
    }

    /// Returns the container for `key`, loading it — and evicting any other
    /// resident model — only if it is not already the resident one.
    ///
    /// `load` is only invoked on a miss, so callers can pass an expensive
    /// closure unconditionally.
    public func container(
        for key: String,
        requiring bytes: Int = 0,
        load: @Sendable () async throws -> ModelContainer
    ) async throws -> ModelContainer {
        if let resident, resident.key == key {
            return resident.container
        }

        // THE CHEAPEST REFUSAL OF ALL: one we already paid for. Asked before
        // the eviction, because evicting a perfectly good resident model to
        // make room for one that is known not to load is how a broken bundle
        // takes the WORKING describer down with it.
        if let reason = loadRefusals[key] {
            throw ModelResidencyError.loadRefusedEarlier(reason)
        }

        // Evict before loading, never after: holding the outgoing model while
        // the incoming one allocates is the peak this whole type exists to
        // prevent.
        evict()
        configureCacheIfNeeded()

        // Refusing to load is a supported outcome — captions fall back to
        // templates — whereas being jettisoned mid-inference is not, because
        // iOS kills the process rather than returning an error we can catch.
        // So the check happens here, before a single byte is allocated.
        try Self.requireHeadroom(for: bytes)

        do {
            let container = try await load()
            resident = Resident(key: key, container: container)
            return container
        } catch {
            // A THROW FROM THE LOADER IS A FACT ABOUT THE FILES, not about the
            // moment. Recorded so the next several thousand callers do not each
            // re-derive it at multi-second expense; see `loadRefusals`.
            if !RuleSwitches.isDisabled("describe.loadRefusalSticks") {
                loadRefusals[key] = String(describing: error)
            }
            throw error
        }
    }

    /// Drops the resident model and returns its memory.
    ///
    /// Call when the feed goes idle, on memory pressure, and before any other
    /// heavy pass (notably Vision indexing) so the two never overlap.
    public func evict() {
        guard resident != nil else { return }
        resident = nil
        MLX.Memory.clearCache()
    }

    /// Bytes this process may still allocate before iOS terminates it.
    ///
    /// Deliberately **not** total device RAM or free system memory: neither
    /// says anything about what *this app* is permitted to use. Only
    /// `os_proc_available_memory` reports the real per-process jetsam
    /// headroom, and it already accounts for what we have allocated so far.
    static func availableMemory() -> Int? {
        #if os(iOS) || os(tvOS) || os(visionOS)
        let available = os_proc_available_memory()
        return available > 0 ? available : nil
        #else
        // macOS has no per-process jetsam limit worth modelling; the harness
        // runs against many gigabytes of headroom.
        return nil
        #endif
    }

    /// Weights are not the whole cost. Activations, the KV cache and the image
    /// encoder all allocate on top of them, and the app's own working set —
    /// decoded frames, caches — is already resident.
    ///
    /// This was `1.6 × weightBytes`, a margin measured when the describer was
    /// a 0.5B. `DescriberMemoryFloor` carries the re-derivation for the
    /// shipped 4B, the device measurements it comes from, and the argument for
    /// why the reserve is additive rather than multiplicative: the transients
    /// are priced by image size and context length, both of which this app
    /// fixes, and not by how large the weights happen to be.
    static func requireHeadroom(for bytes: Int) throws {
        guard bytes > 0, let available = availableMemory() else { return }
        guard DescriberMemoryFloor.admitsLoad(
            weightBytes: bytes,
            availableBytes: available
        ) else {
            throw ModelResidencyError.insufficientMemory(
                needed: DescriberMemoryFloor.loadRequirementBytes(
                    weightBytes: bytes
                ),
                available: available
            )
        }
    }

    private func configureCacheIfNeeded() {
        guard !didConfigureCache else { return }
        didConfigureCache = true
        // Headroom for activations and KV cache without letting the buffer
        // cache itself become the thing that gets us killed.
        MLX.Memory.cacheLimit = 64 * 1024 * 1024
    }
}
