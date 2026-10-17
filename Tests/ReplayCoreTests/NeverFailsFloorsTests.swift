import Foundation
import Testing

@testable import ReplayCore

/// THE FLOORS UNDER THE BONUS LAYER, EXERCISED ON REAL FILES.
///
/// Each of these is a state that shipped: a bundle that passes every check and
/// never loads, a hot night that buys a day of silence, a full disk that eats
/// the scoring checkpoint twelve times a pass without a word. None of them
/// were reachable by a test before tonight, which is most of why they lasted.
@Suite("Never-fails floors")
struct NeverFailsFloorsTests {

    // MARK: - weights on disk

    /// A safetensors archive with `tensors` tensors of `each` bytes, written
    /// whole or cut short at `truncatedTo`.
    static func writeSafetensors(
        at url: URL,
        tensors: Int = 2,
        each: Int = 64,
        truncatedTo: Int? = nil
    ) throws {
        var header: [String: Any] = ["__metadata__": ["format": "mlx"]]
        for index in 0..<tensors {
            header["weight.\(index)"] = [
                "dtype": "F16",
                "shape": [each / 2],
                "data_offsets": [index * each, (index + 1) * each],
            ]
        }
        let headerBytes = try JSONSerialization.data(
            withJSONObject: header, options: [.sortedKeys]
        )
        var data = Data()
        var length = UInt64(headerBytes.count).littleEndian
        withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
        data.append(headerBytes)
        data.append(Data(repeating: 0, count: tensors * each))
        if let truncatedTo { data = data.prefix(truncatedTo) }
        try data.write(to: url)
    }

    static func makeBundle(
        _ name: String,
        weights: [String],
        truncate: String? = nil
    ) throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("replay-weights-\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true
        )
        try Data("{}".utf8).write(
            to: directory.appendingPathComponent("config.json")
        )
        try Data("{}".utf8).write(
            to: directory.appendingPathComponent("tokenizer.json")
        )
        for weight in weights {
            try writeSafetensors(
                at: directory.appendingPathComponent(weight),
                truncatedTo: weight == truncate ? 40 : nil
            )
        }
        return directory
    }

    @Test("a whole single-file bundle is whole")
    func consolidatedBundlePasses() throws {
        let directory = try Self.makeBundle(
            "single", weights: ["model.safetensors"]
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(WeightBundle.isWhole(at: directory))
    }

    @Test("a bundle truncated mid-archive is refused")
    func truncatedBundleIsRefused() throws {
        let directory = try Self.makeBundle(
            "truncated",
            weights: ["model.safetensors"],
            truncate: "model.safetensors"
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        // The shipped test asked only whether a name ended in `.safetensors`,
        // which this file does. It loads, throws deep inside the model, and
        // the install is permanently `loadFailed` with every state reporting
        // `.ready`.
        #expect(!WeightBundle.isWhole(at: directory))
    }

    @Test("one shard of two is not a model")
    func missingShardIsRefused() throws {
        let directory = try Self.makeBundle(
            "shard", weights: ["model-00001-of-00002.safetensors"]
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(!WeightBundle.isWhole(at: directory))
    }

    @Test("both shards of two are")
    func completeShardSetPasses() throws {
        let directory = try Self.makeBundle(
            "shards",
            weights: [
                "model-00001-of-00002.safetensors",
                "model-00002-of-00002.safetensors",
            ]
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(WeightBundle.isWhole(at: directory))
    }

    @Test("a shard set with a truncated member is refused")
    func truncatedShardIsRefused() throws {
        let directory = try Self.makeBundle(
            "shards-cut",
            weights: [
                "model-00001-of-00002.safetensors",
                "model-00002-of-00002.safetensors",
            ],
            truncate: "model-00002-of-00002.safetensors"
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(!WeightBundle.isWhole(at: directory))
    }

    @Test("a placeholder-only folder is still refused, as it always was")
    func placeholderFolderIsRefused() throws {
        let directory = try Self.makeBundle("empty", weights: [])
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(!WeightBundle.isWhole(at: directory))
    }

    @Test("shard ordinals are read off the filename, not a manifest")
    func shardOrdinalParsing() {
        #expect(
            WeightBundle.shardOrdinal(of: "model-00001-of-00002.safetensors")
                .map { [$0.index, $0.total] } == [1, 2]
        )
        #expect(WeightBundle.shardOrdinal(of: "model.safetensors") == nil)
        #expect(WeightBundle.shardOrdinal(of: "config.json") == nil)
        // A lone consolidated file is a complete set by construction.
        #expect(WeightBundle.shardSetIsComplete(names: ["model.safetensors"]))
    }

    /// THE ONE THAT MATTERS MOST: the check must not refuse the weights this
    /// app actually ships. Skipped where the bundle is absent — the repository
    /// carries a folder reference, not 2.9 GB of binary — so this passes on a
    /// clean checkout and proves the shipping case on a machine that has run
    /// `Tools/loop/fetch-weights.sh`.
    @Test("the shipped 4B bundle passes the stricter test")
    func shippedBundleStillLoads() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ReplayApp/Resources/Qwen3-VL-4B-Instruct-4bit")
        let weights = root.appendingPathComponent("model.safetensors")
        guard FileManager.default.fileExists(atPath: weights.path) else { return }
        #expect(WeightBundle.isWhole(at: root))
        // And the byte floor is the file's own arithmetic, exactly.
        let declared = WeightBundle.declaredByteCount(ofSafetensorsAt: weights)
        let size = (try? weights.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        #expect(declared == size.map(UInt64.init))
    }

    // MARK: - the memory the model needs

    @Test("the load floor is additive and re-derived for the shipped 4B")
    func loadFloorIsMeasuredNotMultiplied() {
        let weights = DescriberMemoryFloor.measuredWeightBytes
        let needed = DescriberMemoryFloor.loadRequirementBytes(
            weightBytes: weights
        )
        // Strictly below what the retired 1.6x multiplier demanded — that is
        // the band of devices the bonus layer was being denied to.
        #expect(needed < Int(Double(weights) * 1.6))
        // And strictly above the measured peak: the 0819 finishing stage grew
        // the process 625 MiB beyond the weights.
        #expect(needed > weights + 625 * 1_048_576)
    }

    @Test("the evaluation floor is above the measured transient envelope")
    func evaluationFloorCoversTheMeasurement() {
        // One isolated evaluation on the shipped 4B measured 231 MiB of
        // transients; the retired floor was 300 MB, which is 286 MiB.
        #expect(DescriberMemoryFloor.evaluationReserveBytes > 231 * 1_048_576)
        #expect(DescriberMemoryFloor.evaluationReserveBytes > 300 * 1_000_000)
        #expect(!DescriberMemoryFloor.admitsEvaluation(
            availableBytes: 300 * 1_048_576
        ))
        #expect(DescriberMemoryFloor.admitsEvaluation(
            availableBytes: 1_024 * 1_048_576
        ))
    }

    @Test("a platform with no jetsam limit admits, as it always has")
    func macAdmits() {
        #expect(DescriberMemoryFloor.admitsLoad(
            weightBytes: DescriberMemoryFloor.measuredWeightBytes,
            availableBytes: nil
        ))
        #expect(DescriberMemoryFloor.admitsEvaluation(availableBytes: nil))
    }

    // MARK: - the disk the index needs

    @Test("a full volume refuses the write before it starts")
    func storageFloorRefuses() {
        // The owner's index is 34 MB.
        let payload = 34 * 1_000_000
        #expect(!StorageFloor.admitsWrite(
            payloadBytes: payload, availableBytes: 20 * 1_000_000
        ))
        #expect(StorageFloor.admitsWrite(
            payloadBytes: payload, availableBytes: 200 * 1_000_000
        ))
        // The floor is a share of the payload, not a fixed reserve: a small
        // roll must not be held to a large roll's slack.
        #expect(StorageFloor.admitsWrite(
            payloadBytes: 400_000, availableBytes: 1_000_000
        ))
    }

    @Test("a volume that declines to answer is not a refusal")
    func unknownCapacityAdmits() {
        #expect(StorageFloor.admitsWrite(
            payloadBytes: 34 * 1_000_000, availableBytes: nil
        ))
    }
}
