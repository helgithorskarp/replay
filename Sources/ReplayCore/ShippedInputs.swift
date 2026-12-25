import Foundation

/// The files and the library sidecars the SHIPPED pipeline is handed, loaded
/// once here so every offline entry point is handed the same ones.
///
/// PARITY IS PERMANENT, AND THIS IS THE HALF OF IT THAT IS NOT A CONSTANT.
/// `DeviceFeedDefaults` already owns the bare numbers two worlds must agree
/// on. These are the *inputs* they have to agree on, and they drifted exactly
/// the way the numbers did: `replay-diag` learned to default to the model the
/// app bundles (`2c87b92` and the probe comment beside it), `replay-stream-sim`
/// copied that paragraph and retyped the path, and `replay-eval` — the binary
/// this project's own docs call the 9/9 gate — never learned it at all. So the
/// gate scored the reference roll at must 301/360 with 150 junk frames while
/// the phone scored 337/360 with 24: a ten-point, six-times-the-junk
/// measurement of a pipeline nobody ships, produced by the tool whose whole
/// job is to say whether the shipped pipeline is well.
///
/// The rule is the same one `DeviceFeedDefaults` states: declared once,
/// referenced by name, never retyped. Every loader here follows one contract —
/// the DEFAULT is what the app bundles, the environment variable is an
/// override, and a failure is LOUD, because the alternative is a
/// plausible-looking number that is wrong.
///
/// Paths are repo-relative, so the harness's working directory is the tree
/// root. That is already every loop script's assumption (see the run ledgers);
/// naming it here at least makes the assumption checkable.
public enum ShippedInputs {
    /// What the app loads out of its own bundle at launch.
    public static let bundledJunkProbePath = "ReplayApp/Resources/JunkProbe.weights.json"
    public static let bundledInterestHeadPath = "ReplayApp/Resources/InterestHead.weights.json"
    public static let bundledGazetteerPath = "ReplayApp/Resources/ReplayGazetteer.bin"

    /// One banner shape for all of them, because the loop reads these lines
    /// with its eyes and a run that silently lost its probe looks exactly like
    /// a run that kept it.
    public struct Loaded<Value> {
        public var value: Value?
        public var banner: String
        public var isShipped: Bool
    }

    private static func expanded(_ path: String) -> URL {
        URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)
    }

    /// The learned junk probe, defaulting to the weights the app bundles.
    ///
    /// `REPLAY_PROBE` overrides the path; `REPLAY_PROBE=""` runs without it,
    /// which is the only honest way to price what the probe buys.
    public static func junkProbe(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Loaded<JunkProbe> {
        let override = environment["REPLAY_PROBE"]
        let path = override ?? bundledJunkProbePath
        guard !path.isEmpty else {
            return Loaded(
                value: nil,
                banner: "probe: DISABLED by REPLAY_PROBE=\"\" — not the shipped pipeline",
                isShipped: false
            )
        }
        let url = expanded(path)
        guard let data = try? Data(contentsOf: url),
              let probe = try? JSONDecoder().decode(JunkProbe.self, from: data) else {
            return Loaded(
                value: nil,
                banner: """
                    probe: FAILED to load \(url.path)
                    probe: *** RUNNING WITHOUT THE JUNK PROBE — THIS IS NOT THE \
                    SHIPPED PIPELINE. Expect must ~83% and junk ~150. Do not \
                    compare this run to any gate. ***
                    """,
                isShipped: false
            )
        }
        return Loaded(
            value: probe,
            banner: "probe: \(probe.weights.count)-d  \(probe.provenance)  "
                + "[\(override == nil ? "bundled" : "REPLAY_PROBE")]",
            isShipped: true
        )
    }

    /// The interest head, same default-and-override contract as the probe:
    /// `REPLAY_WORTHINESS` names another file, and an empty value runs without.
    public static func interestHead(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Loaded<JunkProbe> {
        let override = environment["REPLAY_WORTHINESS"]
        let path = override ?? bundledInterestHeadPath
        guard !path.isEmpty else {
            return Loaded(
                value: nil,
                banner: "interest: DISABLED by REPLAY_WORTHINESS=\"\" — not the shipped pipeline",
                isShipped: false
            )
        }
        let url = expanded(path)
        guard let head = TunedProfile.probe(at: url) else {
            return Loaded(
                value: nil,
                banner: "interest: FAILED to load \(url.path) — RUNNING WITHOUT IT, "
                    + "which is not the shipped pipeline",
                isShipped: false
            )
        }
        return Loaded(
            value: head,
            banner: "interest: \(head.weights.count)-d  \(head.provenance)  "
                + "[\(override == nil ? "bundled" : "REPLAY_WORTHINESS")]",
            isShipped: override == nil
        )
    }

    /// The offline gazetteer, same default-and-override contract as the probe.
    public static func placeNames(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Loaded<PlaceNameResolver> {
        let override = environment["REPLAY_GAZETTEER"]
        let path = override ?? bundledGazetteerPath
        guard !path.isEmpty else {
            return Loaded(
                value: nil,
                banner: "gazetteer: DISABLED by REPLAY_GAZETTEER=\"\"",
                isShipped: false
            )
        }
        let url = expanded(path)
        guard let resolver = try? PlaceNameResolver(contentsOf: url) else {
            return Loaded(
                value: nil,
                banner: """
                    gazetteer: FAILED to load \(url.path)
                    gazetteer: *** RUNNING WITHOUT PLACE NAMES — THIS IS NOT THE \
                    SHIPPED PIPELINE. Place and venue captions will not name places.
                    """,
                isShipped: false
            )
        }
        return Loaded(
            value: resolver,
            banner: "gazetteer: loaded "
                + "[\(override == nil ? "bundled" : "REPLAY_GAZETTEER")]",
            isShipped: true
        )
    }

    /// THE EMBEDDING SPACE THE DEVICE RUNS IN.
    ///
    /// Without the sidecar every distance comes from the 64-d compact fallback
    /// and every threshold conclusion is about the wrong geometry. `replay-diag`
    /// and `replay-stream-sim` each carried their own copy of this decoder;
    /// this is the copy.
    ///
    /// Format, as a device pull writes it and `replay-ingest` re-writes it:
    /// uint16 id length, id bytes, uint16 dimension, then that many float16
    /// values, repeated to the end of the file.
    public static func embeddingSidecar(data: Data) -> [String: [Float]] {
        var vectors: [String: [Float]] = [:]
        var offset = 0
        func readUInt16() -> Int? {
            guard offset + 2 <= data.count else { return nil }
            let value = Int(data[offset]) | (Int(data[offset + 1]) << 8)
            offset += 2
            return value
        }
        while offset < data.count {
            guard let idLength = readUInt16(),
                  offset + idLength <= data.count,
                  let id = String(
                    data: data.subdata(in: offset..<(offset + idLength)),
                    encoding: .utf8
                  ) else { break }
            offset += idLength
            guard let dimension = readUInt16(),
                  offset + dimension * 2 <= data.count else { break }
            let vectorData = data.subdata(in: offset..<(offset + dimension * 2))
            offset += dimension * 2
            var vector = [Float](repeating: 0, count: dimension)
            vectorData.withUnsafeBytes { bytes in
                let halves = bytes.bindMemory(to: Float16.self)
                for index in 0..<dimension { vector[index] = Float(halves[index]) }
            }
            vectors[id] = vector
        }
        return vectors
    }

    /// Where a snapshot's sidecar lives, in the order the loop writes them:
    /// `embeddings-v1.bin` beside the file (a device pull), or
    /// `<stem>.embeddings.bin` (an ingest run that names its libraries).
    public static func embeddingSidecarCandidates(besides snapshot: URL) -> [URL] {
        [
            snapshot.deletingLastPathComponent()
                .appendingPathComponent("embeddings-v1.bin"),
            snapshot.deletingPathExtension().appendingPathExtension("embeddings.bin")
        ]
    }

    /// The sidecar beside a snapshot, plus the banner naming which file it came
    /// from — or an empty map and a banner saying the run is in the compact
    /// space, which is a fact worth printing rather than inferring.
    public static func embeddingSidecar(
        besides snapshot: URL
    ) -> Loaded<[String: [Float]]> {
        let candidates = embeddingSidecarCandidates(besides: snapshot)
        guard let url = candidates.first(where: {
            FileManager.default.fileExists(atPath: $0.path)
        }), let data = try? Data(contentsOf: url) else {
            return Loaded(
                value: [:],
                banner: "sidecar: none beside \(snapshot.lastPathComponent) — "
                    + "distances come from the 64-d compact fallback",
                isShipped: false
            )
        }
        let vectors = embeddingSidecar(data: data)
        // WHICH SPACE THESE VECTORS ARE IN, said out loud. See
        // `FeaturePrintPin`: a revision bump re-bases every fitted distance and
        // every probe coefficient in the tree, and the only symptom would be a
        // feed that got quietly worse.
        let revision = FeaturePrintPin.banner(for: url)
        return Loaded(
            value: vectors,
            banner: "sidecar: \(vectors.count) full embeddings from \(url.lastPathComponent)"
                + (revision.map { "\n  \($0)" } ?? ""),
            isShipped: true
        )
    }

    /// The grey plates `SameShot` compares, read from the same file the phone
    /// writes: `plates-v1.bin` beside the snapshot (a device pull) or
    /// `<stem>.plates.bin` (made by `Tools/loop/plates.sh`). `REPLAY_PLATES`
    /// names a folder to look in instead, for a snapshot whose own folder is
    /// not to be written to.
    public static func plateSidecar(
        besides snapshot: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Loaded<[String: GreyPlate]> {
        let stem = snapshot.deletingPathExtension().lastPathComponent
        let folder = environment["REPLAY_PLATES"].map(expanded)
            ?? snapshot.deletingLastPathComponent()
        let found = [GreyPlate.sidecarName, "\(stem).plates.bin"]
            .map { folder.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        guard let found, let data = try? Data(contentsOf: found) else {
            return Loaded(
                value: [:],
                banner: "plates: none for \(snapshot.lastPathComponent) — "
                    + "repeats are judged by clock and print alone",
                isShipped: false
            )
        }
        let plates = GreyPlate.plates(from: data)
        return Loaded(
            value: plates,
            banner: "plates: \(plates.count) from \(found.lastPathComponent)",
            isShipped: true
        )
    }

    /// The pinned statistical population every distribution-calibrated
    /// threshold is derived from — the app pins one unconditionally, so a
    /// harness that pins nothing is deriving its thresholds from a different
    /// population than the phone. `REPLAY_CAL_SAMPLE=0` restores the unpinned
    /// behaviour for anyone measuring what the pin costs.
    public static func calibration(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Loaded<CalibrationPopulation> {
        let size = environment["REPLAY_CAL_SAMPLE"].flatMap(Int.init)
            ?? DeviceFeedDefaults.calibrationSampleSize
        guard size > 0 else {
            return Loaded(
                value: nil,
                banner: "calibration NOT pinned (REPLAY_CAL_SAMPLE=0): "
                    + "thresholds come from the live inputs",
                isShipped: false
            )
        }
        let seed = UInt64(environment["REPLAY_CAL_SEED"] ?? "")
            ?? DeviceFeedDefaults.calibrationSampleSeed
        let sampled = CalibrationSampler.sample(assets: assets, size: size, seed: seed)
        let scored = sampled.filter { signals[$0.stableID] != nil }.count
        return Loaded(
            value: CalibrationPopulation(assets: sampled, allSignals: signals),
            banner: "calibration pinned: \(sampled.count) sampled, \(scored) scored",
            isShipped: true
        )
    }

    /// The zone the phone runs in, named rather than `.current`.
    ///
    /// `.current` is the zone of whatever Mac the harness happens to be on, and
    /// it is the zone every frame without capture metadata of its own falls
    /// back to: running the identical library from California re-dated those
    /// frames a day backwards and produced two headlines `quality.py` called
    /// false. `REPLAY_DEVICE_TZ` overrides.
    public static func deviceTimeZone(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> TimeZone {
        environment["REPLAY_DEVICE_TZ"].flatMap(TimeZone.init(identifier:))
            ?? DeviceFeedDefaults.homeTimeZone
    }

    /// `REPLAY_REF_DATE=<epoch seconds>` pins "now". Two runs of the same
    /// binary hours apart are not comparable without it: recency, anniversary
    /// and forgotten-age all move with the clock.
    public static func referenceDate(
        default fallback: Date,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Date {
        environment["REPLAY_REF_DATE"]
            .flatMap(Double.init)
            .map(Date.init(timeIntervalSince1970:)) ?? fallback
    }

    /// The owner's own name(s), the offline stand-in for the Photos "Me"
    /// person. Enables exactly one caption register and nothing else.
    public static func ownerNames(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String] {
        (environment["REPLAY_OWNER_NAME"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
