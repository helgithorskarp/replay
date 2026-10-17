import Foundation

// EVERY FEATURE HAS A FLOOR THAT CANNOT FAIL ON ANY PHONE.
//
// The owner's ruling, and the reason this file exists as one file rather than
// as three good intentions scattered through the subsystems they protect:
// **the model is a bonus layer, never a dependency, and the user is never
// asked to manage heat or storage.** Every floor below is the answer to a
// question of the form "what happens on the phone where this does not work",
// and each one was found the same way — by reading the numbers a mechanism was
// actually built on and discovering they were measured for something that has
// since been replaced, or never measured at all.
//
// They live in Core for the reason `BackgroundPassPolicy` gives in its own
// header: arithmetic kept next to the device API that motivated it is
// arithmetic no test on this Mac can see, and the bugs below all survived for
// months inside exactly that blind spot.

// MARK: - the weights on disk

/// A FOLDER IS NOT A MODEL, AND NEITHER IS ONE FILE OUT OF TWO.
///
/// `ModelStore` learned once already that the existence of a directory proves
/// nothing — a placeholder-only resource folder made `currentState()` answer
/// `.ready`, `describeIfReady` returned nil forever, and the describer was
/// silently switched off for the life of every install built without
/// `fetch-weights.sh`. The completeness test written in response asks for a
/// config, a tokenizer, and *a file whose name ends in `.safetensors`*.
///
/// That last clause is the same bug one level down. It is satisfied by:
///
/// * **One shard of a sharded model.** MLX repos ship
///   `model-00001-of-00002.safetensors` and its sibling; a transfer that
///   brought home the first and died passes the test, loads, and throws deep
///   inside the model on a missing tensor.
/// * **A truncated file of any size.** A resource copy interrupted at 40 MB of
///   a 3.09 GB bundle is a `.safetensors` by name and a corrupt archive by
///   content. The app then retries that doomed load on every single caption
///   attempt, for ever, because nothing anywhere caches a load refusal.
///
/// Both end in the same place: an install where the describer is permanently
/// `loadFailed`, the template floor is carrying the whole feed, and no state
/// anywhere says so.
///
/// ## THE TEST IS THE FILE'S OWN ARITHMETIC, NOT A NUMBER WE PICKED
///
/// A safetensors file describes its own length exactly: eight little-endian
/// bytes of header length, that many bytes of JSON, then a tensor buffer whose
/// size is the largest `data_offsets` end in the header. So the byte floor for
/// any shard is `8 + headerLength + maxEnd`, derived from the shard in hand —
/// no constant to go stale when the model is swapped, no manifest to drift.
/// Verified against the shipped 4-bit Qwen3-VL-4B bundle: header 151,659
/// bytes, largest tensor end 3,093,615,616, file size 3,093,767,283 — exact.
///
/// The shard count comes from the filenames for the same reason. `-of-00002`
/// is the archive telling us how many pieces it was cut into, and it is
/// present on every shard, so a bundle knows it is short one piece without
/// anyone having to write down how many pieces it should have. The repo's
/// `model.safetensors.index.json` is deliberately NOT consulted: the shipped
/// bundle carries one inherited from the unquantised upstream repo, naming two
/// shards that do not exist and a `total_size` of 8.88 GB against 3.09 GB of
/// actual weights. A manifest that is wrong about the model it ships beside is
/// not a completeness test, it is a second thing to be wrong.
///
/// `REPLAY_DISABLE=describe.weightBundleIsWhole` restores the shipped
/// name-only test.
public enum WeightBundle {

    /// Whether this directory holds weights that will actually load.
    public static func isWhole(at directory: URL) -> Bool {
        let fileManager = FileManager.default
        guard let names = try? fileManager.contentsOfDirectory(
            atPath: directory.path
        ) else { return false }
        let weightNames = names.filter { $0.hasSuffix(".safetensors") }
        let hasConfig = names.contains("config.json")
        let hasTokenizer = names.contains {
            $0 == "tokenizer.json" || $0 == "tokenizer_config.json"
        }
        guard !weightNames.isEmpty, hasConfig, hasTokenizer else { return false }
        guard !RuleSwitches.isDisabled("describe.weightBundleIsWhole")
        else { return true }
        guard shardSetIsComplete(names: weightNames) else { return false }
        for name in weightNames {
            guard isWholeSafetensors(
                at: directory.appendingPathComponent(name)
            ) else { return false }
        }
        return true
    }

    /// Whether a `-of-N` family has all N of its members.
    ///
    /// Files that do not carry the convention are not evidence either way — a
    /// single consolidated `model.safetensors` is a complete bundle and must
    /// stay one, which is exactly what the shipped 4B is.
    static func shardSetIsComplete(names: [String]) -> Bool {
        var seen: [Int: Set<Int>] = [:]
        for name in names {
            guard let shard = shardOrdinal(of: name) else { continue }
            seen[shard.total, default: []].insert(shard.index)
        }
        for (total, indices) in seen {
            guard indices.allSatisfy({ $0 >= 1 && $0 <= total }),
                  indices.count == total
            else { return false }
        }
        return true
    }

    /// `model-00001-of-00002.safetensors` → (1, 2). Nil for anything that does
    /// not carry the convention.
    static func shardOrdinal(of name: String) -> (index: Int, total: Int)? {
        guard name.hasSuffix(".safetensors") else { return nil }
        let stem = String(name.dropLast(".safetensors".count))
        guard let ofRange = stem.range(of: "-of-", options: .backwards)
        else { return nil }
        let totalText = stem[ofRange.upperBound...]
        guard let total = Int(totalText), total > 0 else { return nil }
        let head = stem[..<ofRange.lowerBound]
        guard let dash = head.lastIndex(of: "-") else { return nil }
        let indexText = head[head.index(after: dash)...]
        guard let index = Int(indexText), index > 0 else { return nil }
        return (index, total)
    }

    /// Whether this one archive is at least as long as its own header says it
    /// must be. Reads the header and the file's size — never the weights.
    static func isWholeSafetensors(at url: URL) -> Bool {
        guard let required = declaredByteCount(ofSafetensorsAt: url) else {
            return false
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        guard let size, size >= 0 else { return false }
        return UInt64(size) >= required
    }

    /// `8 + headerLength + max(data_offsets.end)`, or nil when the file cannot
    /// even be read as a safetensors archive — which is itself a refusal.
    static func declaredByteCount(ofSafetensorsAt url: URL) -> UInt64? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let lengthBytes = try? handle.read(upToCount: 8),
              lengthBytes.count == 8 else { return nil }
        var headerLength: UInt64 = 0
        for (offset, byte) in lengthBytes.enumerated() {
            headerLength |= UInt64(byte) << UInt64(8 * offset)
        }
        // A sane header is kilobytes to a few megabytes. The bound is here so
        // a garbage first eight bytes cannot ask this process to allocate a
        // notional exabyte before it discovers the file is rubbish.
        guard headerLength > 0, headerLength <= 256 * 1024 * 1024 else {
            return nil
        }
        guard let headerBytes = try? handle.read(upToCount: Int(headerLength)),
              headerBytes.count == Int(headerLength) else { return nil }
        guard let header = try? JSONSerialization.jsonObject(with: headerBytes),
              let entries = header as? [String: Any] else { return nil }
        var end: UInt64 = 0
        var tensors = 0
        for (name, value) in entries where name != "__metadata__" {
            guard let entry = value as? [String: Any],
                  let offsets = entry["data_offsets"] as? [Any],
                  offsets.count == 2,
                  let last = (offsets[1] as? NSNumber)?.uint64Value
            else { return nil }
            tensors += 1
            end = max(end, last)
        }
        // A header describing no tensors is a well-formed empty archive, and
        // an empty archive is not a model.
        guard tensors > 0 else { return nil }
        return 8 + headerLength + end
    }
}

// MARK: - the memory the bonus layer needs

/// THE FLOORS UNDER THE DESCRIBER WERE MEASURED FOR A MODEL THAT IS GONE.
///
/// Two numbers gate every inference this app performs, and both were derived
/// when the shipping describer was FastVLM-0.5B at roughly 530 MB of weights.
/// The shipping describer is now a 4-bit Qwen3-VL-4B at 3,093,767,283 bytes —
/// nearly six times the weights — and neither number moved.
///
/// * `ModelResidency`'s **1.6× multiplier**. Multiplying the weights was
///   always the wrong shape: activations, the KV cache and the image encoder
///   are priced by image size and context length, which this app fixes, not by
///   how large the weights happen to be. At 0.5B the multiplier asked for
///   ~320 MB beyond the weights, which was about right by accident. At 4B it
///   asks for 1.86 GB beyond them — 4.95 GB of per-process headroom before a
///   single byte is allocated — which is more than iOS grants an ordinary app
///   on most devices that ship today. On those phones the bonus layer is not
///   degraded, it is unreachable, and nothing says so.
/// * `SceneDescriber`'s **300 MB evaluation floor**, whose own comment admits
///   it is a 0.5B number left in place deliberately because nobody had
///   measured the 4B. It is the guard standing between this app and an
///   uncatchable Metal failure inside a completion handler — three crash logs
///   off the owner's phone end exactly there — so a floor that is too LOW is
///   the dangerous direction, and this one is.
///
/// ## WHAT WAS MEASURED, ON THE SHIPPED 4B, ON HIS PHONE
///
/// From the 0819 device trace, process footprint in MiB:
///
/// * **One evaluation, isolated.** Session at uptime 519,414: feed open from
///   disk at 96 MiB, first `app.describe` at 3,277 MiB. Weights are 2,950 MiB,
///   so one evaluation's transients are ~231 MiB.
/// * **A finishing stage, twenty-four posts.** Uptime 364,705 at 198 MiB →
///   364,715 at 3,773 MiB. Growth 3,575 MiB, of which 2,950 is weights: ~625
///   MiB beyond them, with the app's own decoded heroes in flight beside the
///   model.
///
/// So the floors below are those two measurements with margin, additively —
/// the shape the transients actually have. The load floor is the larger one,
/// because a load is committing to a whole stage; the evaluation floor is the
/// smaller, because it is committing to one command buffer. Both are stated as
/// what must be free BEYOND the weights, which is the only form in which they
/// can be re-measured honestly when the model changes again.
public enum DescriberMemoryFloor {

    /// The weights of the shipped describer, as measured on disk, for the
    /// comments above to be checkable and for a future model to have something
    /// to be compared against rather than a claim to inherit.
    public static let measuredWeightBytes = 3_093_767_283

    /// What must be free beyond the weights before a load is committed.
    ///
    /// 768 MiB: the 625 MiB peak measured across a real finishing stage, with
    /// margin. Against the shipped 4B this asks for ~3.69 GB where the
    /// retired multiplier asked for ~4.95 GB — the difference is the band of
    /// devices that could always have carried the bonus layer and were being
    /// refused by arithmetic nobody had re-derived.
    public static let loadReserveBytes = 768 * 1_048_576

    /// What must be free before ONE evaluation's command buffer is committed.
    ///
    /// 512 MiB against a measured 231 MiB of transients: above anything a
    /// single evaluation has been observed to need, below the multi-post stage
    /// figure where the app's own decoded frames dominate. The number it
    /// replaces — 300 MB, or 286 MiB — left 55 MiB of margin over the
    /// measurement on a path whose failure mode is the process dying with no
    /// error anyone can catch.
    public static let evaluationReserveBytes = 512 * 1_048_576

    /// Per-process bytes required before loading weights of this size.
    public static func loadRequirementBytes(weightBytes: Int) -> Int {
        max(0, weightBytes) + loadReserveBytes
    }

    /// Whether a load may proceed. `availableBytes` is nil where the platform
    /// has no per-process jetsam limit worth modelling (the Mac harness), and
    /// nil admits — the same contract the shipped check had.
    public static func admitsLoad(weightBytes: Int, availableBytes: Int?) -> Bool {
        guard weightBytes > 0, let availableBytes else { return true }
        return availableBytes >= loadRequirementBytes(weightBytes: weightBytes)
    }

    /// Whether one evaluation may commit a command buffer.
    public static func admitsEvaluation(availableBytes: Int?) -> Bool {
        guard let availableBytes else { return true }
        return availableBytes >= evaluationReserveBytes
    }
}

// MARK: - the disk the index needs

/// THE INDEX IS WRITTEN TWELVE TIMES A PASS AND CHECKED NEVER.
///
/// `AppPersistence.save` writes the whole snapshot atomically — 34 MB on the
/// owner's roll — and every caller in the App reaches it through `try? await
/// persistence.save(...)`. On a phone with no room left, that is twelve places
/// per pass where the entire scoring checkpoint is silently discarded: the
/// pass keeps running, the trace says nothing, and the next launch resumes
/// from whatever the last successful write happened to be. A user in that
/// state re-scans their library on every launch for ever and is never told
/// why.
///
/// An atomic write needs the new copy to exist beside the old one before the
/// rename, so the requirement is the payload PLUS room to land it, expressed
/// as a share of the payload rather than as an absolute reserve — a 300-asset
/// roll's index is a few hundred kilobytes and has no business demanding the
/// same slack as a 15,000-asset one.
public enum StorageFloor {

    /// Bytes that must be free to land an atomic write of this size.
    public static func requirementBytes(payloadBytes: Int) -> Int64 {
        let payload = Int64(max(0, payloadBytes))
        return payload + payload / 2
    }

    /// Whether the write may be attempted. `availableBytes` is nil when the
    /// volume declines to answer, and an unanswerable question is not a
    /// refusal: the write proceeds and fails honestly if it must.
    public static func admitsWrite(
        payloadBytes: Int,
        availableBytes: Int64?
    ) -> Bool {
        guard let availableBytes else { return true }
        return availableBytes >= requirementBytes(payloadBytes: payloadBytes)
    }
}
