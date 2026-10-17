import Foundation

/// Reads the labelled line out of what the vision model actually said.
///
/// THE PARSER IS A WALL AND NOBODY KNEW IT WAS THERE. The prompt asks for
/// `DESCRIPTION:` and the code that read the answer required the line, once
/// trimmed of spaces, to *begin* with that exact word. A model that answers
/// `**DESCRIPTION:** two people on a beach` — markdown emphasis being the
/// single most common instruction-tuned habit there is — clears the prefix
/// not at all, so a nine-second look at a photograph came back as a nil and
/// the post shipped words nobody had looked at. The owner's 0816 device trace
/// is that failure 18 times out of 19, at thermal `fair`, with the weights
/// resident and the GPU busy for ~9 s a call.
///
/// So the label match is separated from the model call, made tolerant of the
/// decoration no prompt can forbid, and put where a test can reach it without
/// linking Metal. The strict reading is kept exactly as it was, one
/// `REPLAY_DISABLE=captions.tolerantWriterLabels` away, because a wall that
/// cannot be put back is not a measurement.
///
/// IT READ THREE LABELS UNTIL 0821 — `HEADLINE` and `SUBHEAD` beside the
/// sentence, because the same look wrote the feed's copy. The words died; the
/// wall did not, because the sentence it protects is the evidence the editor
/// and the junk walls stand on.
public enum WriterAnswer {
    /// The field, untidied. `description` still faces the describer's own
    /// `tidy` — length floor, preamble strip, degeneration guard.
    public struct Parsed: Sendable, Equatable {
        public var description: String?

        public init(description: String? = nil) {
            self.description = description
        }

        /// Whether the answer carried the label at all — the shape that
        /// produced an empty index and reads, from the caller, exactly like a
        /// model that said nothing.
        public var isEmpty: Bool { description == nil }
    }

    public static let descriptionLabel = "DESCRIPTION"

    public static func parse(_ raw: String) -> Parsed {
        if RuleSwitches.isDisabled("captions.tolerantWriterLabels") {
            return strict(raw)
        }
        return tolerant(raw)
    }

    // MARK: - The reading that shipped

    /// Line must begin with the bare uppercase label and a colon. Preserved
    /// verbatim, including the last-line-wins overwrite, so the ablation
    /// compares against the thing that actually ran.
    static func strict(_ raw: String) -> Parsed {
        var parsed = Parsed()
        for line in raw.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.uppercased().hasPrefix("\(descriptionLabel):")
            else { continue }
            parsed.description = String(
                trimmed.dropFirst(descriptionLabel.count + 1)
            ).trimmingCharacters(in: .whitespaces)
        }
        return parsed
    }

    // MARK: - The reading that survives a model with opinions about markdown

    /// Decoration a label can be wearing when it arrives: emphasis, bullets,
    /// numbering, quotes, heading marks.
    private static let decoration = Set("*_`#>-–—•·.)]}\"'“”‘’ \t0123456789")
    /// What can sit between the label and its value.
    private static let separators = Set("*_`:-–— \t")
    /// Decoration and whitespace that belong to the page rather than to the
    /// sentence, at either end of a value.
    private static let valueEdges = CharacterSet(
        charactersIn: "*_`#>-–—•· \t\n\r\"'“”‘’"
    )

    static func tolerant(_ raw: String) -> Parsed {
        let hits = labelHits(in: raw)
        guard !hits.isEmpty else { return Parsed() }
        var parsed = Parsed()
        for (index, hit) in hits.enumerated() {
            // The value runs to the next label that starts after this one, so
            // a whole answer on one line reads as well as three lines do.
            let end = index + 1 < hits.count ? hits[index + 1].labelStart : raw.endIndex
            guard hit.valueStart <= end else { continue }
            // The value runs up to the NEXT label, which means it also runs up
            // to whatever decoration that label is wearing — the bullet and
            // the emphasis that open its line belong to it, not to this value.
            let value = String(raw[hit.valueStart..<end])
                .trimmingCharacters(in: valueEdges)
            guard !value.isEmpty else { continue }
            // First occurrence wins: a model that restates the format at the
            // end of its answer must not overwrite the answer.
            if hit.label == descriptionLabel, parsed.description == nil {
                parsed.description = value
            }
        }
        return parsed
    }

    private struct LabelHit {
        var label: String
        /// Where the label word itself begins — the boundary for the previous
        /// field's value.
        var labelStart: String.Index
        /// Where the value begins, past the separator.
        var valueStart: String.Index
    }

    /// Every place a label speaks as a label. Two shapes qualify, and nothing
    /// else does: at the head of a line under any amount of decoration, or
    /// anywhere at all when a colon follows it immediately. The second is what
    /// reads a single-line answer; the first is what reads `**DESCRIPTION**`
    /// with no colon at all. Requiring one of the two is what keeps the word
    /// "description" inside a sentence from cutting that sentence in half.
    private static func labelHits(in raw: String) -> [LabelHit] {
        var hits: [LabelHit] = []
        for label in [descriptionLabel] {
            var searchFrom = raw.startIndex
            while let found = raw.range(
                of: label, options: [.caseInsensitive], range: searchFrom..<raw.endIndex
            ) {
                searchFrom = found.upperBound
                let colonFollows = found.upperBound < raw.endIndex
                    && raw[found.upperBound] == ":"
                if colonFollows || startsItsLine(raw, at: found.lowerBound) {
                    var cursor = found.upperBound
                    while cursor < raw.endIndex, separators.contains(raw[cursor]) {
                        cursor = raw.index(after: cursor)
                    }
                    hits.append(
                        LabelHit(
                            label: label, labelStart: found.lowerBound, valueStart: cursor
                        )
                    )
                    break
                }
            }
        }
        return hits.sorted { $0.labelStart < $1.labelStart }
    }

    /// True when only decoration and whitespace stand between the label and
    /// the start of its line.
    private static func startsItsLine(_ raw: String, at index: String.Index) -> Bool {
        var cursor = index
        while cursor > raw.startIndex {
            let previous = raw.index(before: cursor)
            let character = raw[previous]
            if character.isNewline { return true }
            guard decoration.contains(character) else { return false }
            cursor = previous
        }
        return true
    }
}
