import Foundation

/// What a post's frames say about themselves in their own printed text, and
/// whether any of it is safe to speak.
///
/// A sign can name the place exactly, but raw OCR also produces confident
/// misreadings, slogans and interface text, so the gate refuses almost
/// everything. Its main argument is that a misread does not repeat: every token
/// of a spoken phrase must be corroborated by a read in a second picture of the
/// same post. No recognized line is printed verbatim; the output is a phrase
/// rebuilt from agreeing tokens, stripped of greeting words, capped in length
/// and re-cased, or nothing.
public enum RecognizedTextGate {
    /// Everything this post's own printed text supports saying. Every field is
    /// independently refusable and `nil`/`false` is the common answer.
    public struct Reading: Hashable, Sendable {
        /// A venue or occasion name the frames print about themselves, already
        /// trimmed, re-cased and safe to put in a sentence.
        public var placeName: String?
        /// One line, for `replay-diag`. Never shown to a reader.
        public var evidence: String

        public var isEmpty: Bool { placeName == nil }

        public static let none = Reading(placeName: nil, evidence: "")

        public init(placeName: String?, evidence: String) {
            self.placeName = placeName
            self.evidence = evidence
        }
    }

    /// One frame's worth of input.
    public struct Frame: Sendable {
        public var lines: [RecognizedTextLine]
        /// False for a screenshot, a screen recording or a synced import: text on a
        /// screen is somebody else's text. `SavedContentProvenance` decides.
        public var mayBeSpokenAbout: Bool

        public init(
            lines: [RecognizedTextLine],
            mayBeSpokenAbout: Bool = true
        ) {
            self.lines = lines
            self.mayBeSpokenAbout = mayBeSpokenAbout
        }
    }

    /// One readable line.
    struct Line {
        var frame: Int
        var tokens: [String]
        var confidence: Double
    }

    // MARK: - Tuning

    /// Direct speech needs a perfect read. A line read at 0.5 may confirm one
    /// that was read at 1.0 and is never spoken itself.
    static let speakingConfidence = 1.0
    /// Every place template keeps at most three words
    /// (`compact(_:maximumWords: 3)`), so a longer phrase would lose its end.
    static let maximumPhraseWords = 3
    /// Below this a "word" is a fragment (`ETS`, `HA`, `RLD` on its own).
    static let minimumTokenLength = 3
    /// A frame that reads out more lines than this is a document, a slide or a
    /// screen, whatever its metadata says. Signs run to a handful of lines.
    static let documentLineCount = 14

    /// Words a sign puts in front of its own name, stripped from the edges of a
    /// phrase so `WELCOME TO THE CITY MARKET` is spoken as what it names.
    static let signGreetings: Set<String> = [
        "welcome", "to", "the", "a", "an", "visit", "please", "come", "enter",
        "home", "of", "at", "in", "on", "for", "and", "or", "our", "your",
        "this", "is", "we", "you", "now", "open", "closed", "here", "hello",
        "official", "www", "com", "http", "https"
    ]

    /// A phrase is admitted as a place only when it contains a word that says what
    /// kind of place it is.
    ///
    /// Two clean reads of the same words are not enough: slogans, truncated signs
    /// and food packets also repeat. This allowlist fails closed, because a place
    /// name becomes the headline and a wrong one is worse than none.
    static let venueWords: Set<String> = [
        // Where you go.
        "market", "store", "shop", "cafe", "coffee", "teahouse", "tearoom",
        "restaurant", "grill", "kitchen", "diner", "deli", "bakery",
        "brewery", "winery", "pub", "tavern", "bistro", "canteen", "dining",
        "hotel", "motel", "inn", "lodge", "resort", "hostel", "spa", "gym",
        "theatre", "theater", "cinema", "museum", "gallery", "library",
        "university", "college", "school", "academy", "campus", "institute",
        "church", "cathedral", "temple", "abbey", "chapel",
        "stadium", "arena", "dome", "rink",
        "park", "gardens", "zoo", "aquarium", "farm", "ranch", "orchard",
        "beach", "pier", "harbour", "harbor", "marina",
        "airport", "terminal", "station", "depot",
        "plaza", "square", "mall", "centre", "center", "tower", "bridge",
        "castle", "palace", "fort", "lighthouse", "observatory",
        "studios", "village", "valley", "canyon", "falls",
        "avenue", "boulevard", "street", "road", "lane",
        "hall", "lounge", "club",
        // Left out on purpose: `works`, `way`, `stand`, `court`, `track` and
        // `trail` are common nouns before they are venues, and `world` is on more
        // shirts than gates.
        // What you go for.
        "session", "ceremony", "graduation", "festival", "fair", "carnival",
        "championship", "championships", "marathon", "expo", "convention",
        "conference", "summit", "gala", "parade", "exhibition", "concert",
        "premiere", "reunion", "retreat", "workshop", "programme"
    ]

    /// A phrase containing one of these is a sentence, a slogan or an instruction,
    /// never a name.
    static let notNameParts: Set<String> = [
        "what", "why", "how", "when", "where", "which", "who",
        "could", "would", "should", "must", "can", "will", "shall",
        "again", "from", "than", "then", "very", "more", "less",
        "great", "best", "better", "buy", "save", "get", "sale", "free",
        "today", "tomorrow", "yesterday", "hours", "hour", "min", "mins"
    ]

    /// A school bus is no place, and neither is where it stops. A museum may be about cars,
    /// and Van Gogh drives nowhere.
    private static let vehicles: Set<String> = [
        "bus", "buses", "car", "cars", "taxi", "van", "truck", "coach", "ambulance"
    ]
    private static let whereTheyStop: Set<String> = ["park", "station", "stop", "lot", "lane"]

    /// Never a name, whatever the confidence: the vocabulary of shopfront
    /// furniture rather than of a place.
    static let notNames: Set<String> = [
        "exit", "entrance", "toilet", "toilets", "restroom", "restrooms",
        "parking", "sale", "sales", "off", "free", "new", "menu", "price",
        "prices", "total", "cash", "card", "credit", "debit", "receipt",
        "warning", "danger", "caution", "notice", "stop", "push", "pull",
        "next", "done", "back", "cancel", "delete", "settings", "search",
        "loading", "subscribe", "follow", "share", "like", "comment",
        "copyright", "reserved", "rights", "terms", "privacy", "policy"
    ]

    // MARK: - The gate

    public static func read(frames: [Frame]) -> Reading {
        let speakable = frames.filter {
            $0.mayBeSpokenAbout && $0.lines.count <= documentLineCount
        }
        guard !speakable.isEmpty else { return .none }

        // Every line worth anything, tagged with the frame it came from.
        var lines: [Line] = []
        for (index, frame) in speakable.enumerated() {
            for merged in mergedLines(of: frame.lines) {
                let tokens = tokenize(merged.text)
                guard !tokens.isEmpty else { continue }
                lines.append(
                    Line(
                        frame: index,
                        tokens: tokens,
                        confidence: merged.confidence
                    )
                )
            }
        }
        guard !lines.isEmpty else { return .none }

        guard let place = placePhrase(in: lines) else { return .none }
        return Reading(
            placeName: place.phrase, evidence: "place=\(place.phrase) [\(place.why)]"
        )
    }

    // MARK: - Rule 2: adjacency merge

    /// Consecutive single-word lines read at full confidence in one frame, in the
    /// order Vision returned them, are one sign read one word at a time, such as
    /// words on separate panels. A junk merge is harmless because the merged run
    /// still has to be corroborated.
    struct Merged {
        var text: String
        var confidence: Double
    }

    static func mergedLines(of raw: [RecognizedTextLine]) -> [Merged] {
        var out: [Merged] = []
        var run: [String] = []
        func flush() {
            if run.count >= 2 {
                out.append(
                    Merged(
                        text: run.joined(separator: " "),
                        confidence: speakingConfidence
                    )
                )
            }
            run = []
        }
        for line in raw {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // A chevron or pipe between words marks navigation or other interface text.
            // Rendered text repeats verbatim across frames, so corroboration cannot
            // refuse it, and words such as "Hub" or "Store" pass `venueWords`. The whole
            // line is refused, before tokenizing strips the separators.
            if !RuleSwitches.isDisabled("reader.navigationChain"),
               text.contains(where: { "<>|»›".contains($0) }) {
                flush()
                continue
            }
            out.append(Merged(text: text, confidence: line.confidence))
            let isSingleWord = !text.contains(" ")
            let usable = line.confidence >= speakingConfidence
                && isSingleWord
                && text.count >= minimumTokenLength
                && text.allSatisfy { $0.isLetter }
                && text == text.uppercased()
            if usable {
                run.append(text)
                if run.count == maximumPhraseWords { flush() }
            } else {
                flush()
            }
        }
        flush()
        return out
    }

    // MARK: - Rules 1, 3, 4: what may be spoken as a place

    struct Admitted {
        var phrase: String
        var why: String
    }

    static func placePhrase(in lines: [Line]) -> Admitted? {
        // Which lines each token appears in.
        var occurrences: [String: [Int]] = [:]
        for (index, line) in lines.enumerated() {
            for token in Set(line.tokens) {
                occurrences[token, default: []].append(index)
            }
        }

        // A poster, ticket or flyer names a venue that is not where the photograph was
        // taken. Such paper uses promoter words (appearing, presents, tickets,
        // admission) that a venue's own sign does not, so nothing read from a frame
        // with them is spoken as a place.
        var billFrames: Set<Int> = []
        if !RuleSwitches.isDisabled("reader.theBillIsNotTheVenue") {
            let promoter: Set<String> = [
                "appearing", "presents", "presenting", "tickets", "ticket",
                "admission", "admit", "thru", "showtime", "showtimes",
                "doors", "tonight", "performance", "performances"
            ]
            // Dated print is also refused: a month word and a plausible year in one
            // frame mark a bill, a ticket or a front page. Both are required, since
            // "MAY" alone is a word and "2020" alone can be a street number.
            let months: Set<String> = [
                "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep",
                "sept", "oct", "nov", "dec", "january", "february", "march",
                "april", "may", "june", "july", "august", "september",
                "october", "november", "december"
            ]
            var monthFrames: Set<Int> = []
            var yearFrames: Set<Int> = []
            for line in lines {
                if line.tokens.contains(where: promoter.contains) {
                    billFrames.insert(line.frame)
                }
                if line.tokens.contains(where: months.contains) {
                    monthFrames.insert(line.frame)
                }
                if line.tokens.contains(where: {
                    $0.count == 4 && Int($0).map((1900...2099).contains)
                        == true
                }) {
                    yearFrames.insert(line.frame)
                }
            }
            billFrames.formUnion(monthFrames.intersection(yearFrames))
        }

        // What is written twice in one picture is a shirt or a wrapper as often as a gate.
        func independent(_ candidates: [Int], of line: Line) -> Bool {
            candidates.contains { lines[$0].frame != line.frame }
        }

        func corroborated(_ token: String, in line: Line) -> Bool {
            // The same characters read a second time, in another picture.
            if independent(occurrences[token] ?? [], of: line) { return true }
            // Or the same word cut short by the frame edge (`RLD` for `WORLD`). A
            // crop leaves a shared run at one end; a misread usually does not.
            for (other, indices) in occurrences where other != token {
                let long = other.count > token.count ? other : token
                let short = other.count > token.count ? token : other
                guard short.count >= minimumTokenLength,
                      long.hasPrefix(short) || long.hasSuffix(short) else {
                    continue
                }
                if independent(indices, of: line) { return true }
            }
            return isCutOff(token, in: line)
        }

        // Or the sign ran out of the other picture inside this word, right behind the
        // word before it. The letter at the edge is half a letter and may be read as any
        // (`CITY MAF` for `CITY MARKET`), but never without a doubt.
        func isCutOff(_ token: String, in line: Line) -> Bool {
            guard let place = line.tokens.firstIndex(of: token), place > 0,
                  isWordShaped(line.tokens[place - 1]),
                  !signGreetings.contains(line.tokens[place - 1])
            else { return false }
            return lines.contains { other in
                guard other.frame != line.frame, other.confidence < speakingConfidence,
                      let last = other.tokens.last, last.count >= minimumTokenLength
                else { return false }
                return last.count < token.count && token.hasPrefix(last.dropLast())
                    && other.tokens.dropLast().last == line.tokens[place - 1]
            }
        }

        var best: Admitted?
        for line in lines {
            // Rule 1 — direct speech comes off a perfect read, never a 0.5.
            guard line.confidence >= speakingConfidence else { continue }
            // A bill's frame is refused whole: the name line and the
            // promoter line are different lines of one piece of paper.
            guard !billFrames.contains(line.frame) else { continue }
            // Rule 4 — shape. What is not a word is dropped, not fatal: the
            // ampersand in `R&D CITY LIBRARY` should cost the abbreviation,
            // not the library.
            let kept = line.tokens.filter(isWordShaped)
            // Rule 3 — every surviving token needs a second, independent read.
            guard !kept.isEmpty,
                  kept.allSatisfy({ corroborated($0, in: line) }) else {
                continue
            }
            guard let phrase = namePhrase(kept) else { continue }
            let words = phrase.split(separator: " ").count
            if best == nil || words > best!.phrase.split(separator: " ").count {
                let support = kept
                    .map { "\($0)x\((occurrences[$0] ?? []).count)" }
                    .joined(separator: ",")
                best = Admitted(phrase: display(phrase), why: support)
            }
        }
        return best
    }

    /// Rule 4: the shape rejects.
    static func isWordShaped(_ token: String) -> Bool {
        // Function words are kept whatever their length, or `HOUSE OF BOOKS`
        // loses its middle.
        if signGreetings.contains(token) { return true }
        guard token.count >= minimumTokenLength else { return false }
        let letters = token.filter(\.isLetter).count
        let digits = token.filter(\.isNumber).count
        // A token with as many digits as letters is a measurement, a price or a
        // score.
        guard digits < letters else { return false }
        // Any character other than a letter, a digit or an in-word hyphen or
        // apostrophe means the read picked up its surroundings.
        guard token.allSatisfy({
            $0.isLetter || $0.isNumber || $0 == "-" || $0 == "'"
        }) else { return false }
        return !notNames.contains(token)
    }

    /// The name inside a sign, or nil.
    static func namePhrase(_ tokens: [String]) -> String? {
        var words = tokens
        while let first = words.first, signGreetings.contains(first) {
            words.removeFirst()
        }
        while let last = words.last, signGreetings.contains(last) {
            words.removeLast()
        }
        // At least two words. A single corroborated word, such as a surname on a
        // banner, is too easy to find and too easy to be wrong about.
        guard words.count >= 2 else { return nil }
        // Interior function words are free ("House of Books") but a phrase
        // that is mostly them is a sentence, not a name.
        let content = words.filter { !signGreetings.contains($0) }
        guard content.count >= 2 else { return nil }
        if words.count > maximumPhraseWords {
            words = Array(words.suffix(maximumPhraseWords))
            while let first = words.first, signGreetings.contains(first) {
                words.removeFirst()
            }
            guard words.count >= 2 else { return nil }
        }
        // A slogan, an instruction or a truncation is not a name, however many
        // times it is read correctly.
        guard !words.contains(where: notNameParts.contains) else { return nil }
        guard !zip(words, words.dropFirst() + ["stop"]).contains(where: {
            vehicles.contains($0) && whereTheyStop.contains($1)
        }) else { return nil }
        // A past participle ("finished", "closed", "reserved") describes something
        // done rather than naming it. The length floor keeps "Red"; venue words are
        // exempt.
        guard !words.contains(where: {
            $0.count >= 5 && $0.hasSuffix("ed") && !venueWords.contains($0)
        }) else { return nil }
        // And it has to say what kind of place it is. See `venueWords`.
        guard words.contains(where: venueWords.contains) else { return nil }
        let joined = words.joined(separator: " ")
        guard joined.count >= 6, joined.count <= 34 else { return nil }
        return joined
    }

    /// How a person would write it: `HOUSE OF BOOKS` -> `House of Books`.
    static func display(_ phrase: String) -> String {
        let small: Set<String> = ["of", "the", "and", "in", "at", "on", "for", "a", "an"]
        return phrase
            .split(separator: " ")
            .enumerated()
            .map { index, word -> String in
                let lower = word.lowercased()
                if index > 0, small.contains(lower) { return lower }
                return lower.prefix(1).uppercased() + lower.dropFirst()
            }
            .joined(separator: " ")
    }

    // MARK: - Text plumbing

    /// Lowercased and diacritic-folded, with Icelandic letters spelled out.
    /// Vision has no Icelandic model, so it reads Icelandic in Latin script with
    /// substitutions and the fold has to meet it halfway.
    static func tokenize(_ text: String) -> [String] {
        let expanded = text
            .replacingOccurrences(of: "Þ", with: "Th")
            .replacingOccurrences(of: "þ", with: "th")
            .replacingOccurrences(of: "Ð", with: "D")
            .replacingOccurrences(of: "ð", with: "d")
            .replacingOccurrences(of: "Æ", with: "Ae")
            .replacingOccurrences(of: "æ", with: "ae")
        return expanded
            .folding(
                options: [.diacriticInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
            .lowercased()
            .split(whereSeparator: {
                !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "'"
            })
            .map(String.init)
            .filter { !$0.isEmpty }
    }
}
