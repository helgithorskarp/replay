import Foundation

/// EVERY KNOB SWEEPABLE, WITHOUT A HAND-MIRRORED TABLE.
///
/// `replay-diag` grew a `REPLAY_CFG_<name>` line per knob — one hand-written
/// `intKnob("x") { configuration.x = $0 }` for each — and the table stopped at
/// about half of `TuningConfiguration`. The 97 knobs nobody transcribed were
/// not "not worth sweeping": they were unreachable, which is a different thing
/// and is invisible from the sweep script's side. Worse, three binaries kept
/// three DIFFERENT partial copies of the table, so the same environment
/// produced three different configurations depending on which harness ran.
///
/// The overlay retires the table. `TuningConfiguration` is `Codable`, so the
/// general form is three steps with no per-knob code at all: encode the
/// configuration, merge a sparse JSON object over it, decode the result. A
/// knob added tomorrow is sweepable the moment it exists.
///
///     REPLAY_CFG_JSON='{"occasionDayDisjointTellings":2}' replay-diag …
///     REPLAY_CFG_JSON='{"rankingWeights":{"depthRhythm":0.4}}' replay-diag …
///     REPLAY_CFG_JSON=sweep/arm-7.json replay-diag …
///
/// **AN UNKNOWN KEY IS A HARD FAILURE**, for the same reason a misspelled
/// `REPLAY_DISABLE` is. `{"occasionDayDisjointTelling": 2}` (singular) would
/// otherwise decode to the default configuration and produce a sweep point
/// that silently re-measures the baseline — and a sweep whose arms quietly
/// collapse onto the control is how a knob gets called flat. The keys are
/// checked against the ENCODED configuration, so the check needs no list to
/// maintain either.
public enum TuningOverlay {
    public enum Failure: Error, CustomStringConvertible {
        case unreadable(String)
        case notAnObject
        case unknownKeys([String])
        case decodeFailed(String)

        public var description: String {
            switch self {
            case .unreadable(let path):
                return "REPLAY_CFG_JSON: cannot read \(path)"
            case .notAnObject:
                return "REPLAY_CFG_JSON: the overlay must be a JSON object of"
                    + " knob names, e.g. {\"maximumFeedPosts\": 200}"
            case .unknownKeys(let keys):
                return "REPLAY_CFG_JSON: \(keys.count) key(s) name no field of"
                    + " TuningConfiguration — this run would have silently been"
                    + " the baseline: " + keys.joined(separator: ", ")
            case .decodeFailed(let reason):
                return "REPLAY_CFG_JSON: the merged configuration would not"
                    + " decode (\(reason)). A knob's TYPE is probably wrong —"
                    + " an Int knob given 0.5, or a Bool given 1."
            }
        }
    }

    /// The overlay source: inline JSON when the value starts with `{`,
    /// otherwise a path (tilde expanded). Sweep arms are files; one-off runs
    /// are inline, and guessing between them from the first character is
    /// unambiguous because no path starts with a brace.
    public static func text(from raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") { return trimmed }
        let path = NSString(string: trimmed).expandingTildeInPath
        guard let data = FileManager.default.contents(atPath: path),
              let text = String(data: data, encoding: .utf8)
        else { throw Failure.unreadable(path) }
        return text
    }

    /// Every key path present in `overlay` but absent from `base`, in dotted
    /// form, sorted. Recursive, so a typo inside `rankingWeights` is caught at
    /// the depth it was made rather than swallowed by the parent key existing.
    static func unknownKeys(
        overlay: [String: Any],
        base: [String: Any],
        prefix: String = ""
    ) -> [String] {
        var unknown: [String] = []
        for (key, value) in overlay {
            let path = prefix.isEmpty ? key : "\(prefix).\(key)"
            guard let existing = base[key] else {
                unknown.append(path)
                continue
            }
            if let nested = value as? [String: Any],
               let nestedBase = existing as? [String: Any] {
                unknown.append(contentsOf: unknownKeys(
                    overlay: nested, base: nestedBase, prefix: path
                ))
            }
        }
        return unknown.sorted()
    }

    /// Object-wise merge: a nested object merges field by field, anything else
    /// replaces. An array knob is replaced whole on purpose — a sweep that
    /// half-replaced a list would be describing a configuration nobody could
    /// write down.
    static func merged(base: [String: Any], overlay: [String: Any]) -> [String: Any] {
        var result = base
        for (key, value) in overlay {
            if let nested = value as? [String: Any],
               let nestedBase = result[key] as? [String: Any] {
                result[key] = merged(base: nestedBase, overlay: nested)
            } else {
                result[key] = value
            }
        }
        return result
    }

    /// `configuration` with the sparse overlay applied.
    ///
    /// An EMPTY overlay must return the configuration unchanged — that is the
    /// property the whole mechanism rests on, because every sweep arm is this
    /// round trip plus one field, and a round trip that quietly rounded a
    /// Double would put a phantom difference into every arm. `TuningOverlayTests`
    /// asserts it on the real default.
    public static func apply(
        _ overlayText: String,
        to configuration: TuningConfiguration
    ) throws -> TuningConfiguration {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let baseData = try encoder.encode(configuration)
        guard let base = try JSONSerialization.jsonObject(with: baseData)
                as? [String: Any]
        else { throw Failure.notAnObject }
        guard let overlay = try? JSONSerialization.jsonObject(
            with: Data(overlayText.utf8)
        ) as? [String: Any] else { throw Failure.notAnObject }
        let unknown = unknownKeys(overlay: overlay, base: base)
        guard unknown.isEmpty else { throw Failure.unknownKeys(unknown) }
        let mergedData = try JSONSerialization.data(
            withJSONObject: merged(base: base, overlay: overlay),
            options: [.sortedKeys]
        )
        do {
            return try JSONDecoder().decode(
                TuningConfiguration.self, from: mergedData
            )
        } catch {
            throw Failure.decodeFailed(String(describing: error))
        }
    }

    /// The knob names an overlay may use, for a harness that wants to print
    /// them. Top level only: nested weight groups print as their group name,
    /// which is how they are written in an overlay.
    public static func knobNames(
        of configuration: TuningConfiguration = .default
    ) -> [String] {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(configuration),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any]
        else { return [] }
        return dictionary.keys.sorted()
    }
}
