import Foundation

/// What a post's frames say about themselves in their own printed text, and
/// whether any of it is safe to speak.
///
/// THE PROBLEM THIS SOLVES. The owner's caption brief is one sentence: captions
/// should be *"SUPER CRISP, CLEAN, pointing out stuff IN THE PICTURES right,
/// AND LOCATION — like NAME OLD TRAFFORD, see that we are GRADUATING FROM
/// STANFORD"*. Nothing else in the pipeline can do that. Geocoding is off by
/// decision; `namedPlaces` — the only source `CaptionInputs.placeName` has ever
/// had — is empty on his device, so ten written place templates have never
/// fired; and the classifier's speakable vocabulary is 70 common nouns, which
/// is why the Old Trafford post shipped as "went to the arena". The stadium
/// names itself, on its own ring boards, five times, at confidence 1.0.
///
/// THE PROBLEM THIS CREATES. Raw OCR is a liar with a straight face. Every one
/// of these is a confidence-1.0 line off this roll: `Hally Potter`, `LOVIS
/// STADIUM`, `MAKE AMBRICA`, `srom Old Traitore`, `NORMAL CANOPY CONTEOL`.
/// Printing any of them is worse than printing the date. So the gate's job is
/// not to extract text, it is to REFUSE almost all of it — and the measured
/// yield is exactly that shape: over the 200 shipped posts, text of some kind
/// on 86, a phrase this gate will speak on far fewer.
///
/// THE ADMISSION ARGUMENT, in one line: *a misread does not repeat*. Vision
/// mangles a word differently each time it sees it — `VAM MUSIC` once, `LOVIS
/// STADIUM` once, `Premier ® Leaque` once. Real signage is printed several
/// times in one occasion (six ring boards, three menu cards, a gate read from
/// two angles) and comes back the SAME. So nothing is spoken on the strength
/// of one read, ever. Every token of every spoken phrase must be corroborated
/// by a second, independent read of the same characters somewhere else in the
/// same post.
///
/// WHAT IS NEVER PRINTED: any line, verbatim, from `VisionSignals.recognizedText`.
/// What comes out of here is a phrase rebuilt from tokens that several 1.0
/// reads agree on, stripped of its greeting words, capped at four words and
/// re-cased — or, far more often, nothing at all.
public enum RecognizedTextGate {
    /// Everything this post's own printed text supports saying. Every field is
    /// independently refusable and `nil`/`false` is the common answer.
    public struct Reading: Hashable, Sendable {
        /// A venue/occasion name the frames print about themselves — "Theatre
        /// of Dreams", "Super Nintendo World", "Stanford Dining". Already
        /// trimmed, re-cased and safe to put in a sentence.
        public var placeName: String?
        /// The owner's own name is printed in one of these frames. Read as a
        /// PREDICATE, never as text: the matched string is thrown away and the
        /// caption says "my name, in print", so a garbled read of a name that
        /// is already known cannot put a garbled string on screen.
        public var ownerNameInFrame: Bool
        /// One line, for `replay-diag` and for the WHAT-LANDED table. Never
        /// shown to a reader.
        public var evidence: String

        public var isEmpty: Bool { placeName == nil && !ownerNameInFrame }

        public static let none = Reading(
            placeName: nil, ownerNameInFrame: false, evidence: ""
        )

        public init(placeName: String?, ownerNameInFrame: Bool, evidence: String) {
            self.placeName = placeName
            self.ownerNameInFrame = ownerNameInFrame
            self.evidence = evidence
        }
    }

    /// One frame's worth of input.
    public struct Frame: Sendable {
        public var lines: [RecognizedTextLine]
        /// What the describer wrote about the same pixels, when a model was
        /// resident. Used only to corroborate; absent is the normal case and
        /// costs nothing, because repetition carries admission by itself.
        public var sceneDescription: String?
        /// False for a screenshot, a screen recording or a synced import.
        /// Text on a screen is somebody else's text — the measured cases are a
        /// Word document's title bar, a lecture slide, a Telemundo promo and
        /// an England U20 press photo. `SavedContentProvenance` already owns
        /// this decision for the describer; this asks it the same question.
        public var mayBeSpokenAbout: Bool

        public init(
            lines: [RecognizedTextLine],
            sceneDescription: String? = nil,
            mayBeSpokenAbout: Bool = true
        ) {
            self.lines = lines
            self.sceneDescription = sceneDescription
            self.mayBeSpokenAbout = mayBeSpokenAbout
        }
    }

    /// One readable line, with the ORIGINAL observations it was built from.
    ///
    /// The provenance is what keeps corroboration honest. A merged run and the
    /// single-word observations it was merged from are one reading of one sign,
    /// so they must not be allowed to vouch for each other — without this,
    /// `SUPER` `NINTENDO` `WORLD` corroborates itself three times over and the
    /// whole argument collapses into "Vision said it once".
    struct Line {
        var frame: Int
        var tokens: [String]
        var confidence: Double
        var sources: Set<Int>
    }

    // MARK: - Tuning, all of it measured

    /// Direct speech needs a perfect read. 0.5 lines are admitted only as
    /// CORROBORATION of a 1.0 line, never as the source of one.
    static let speakingConfidence = 1.0
    static let corroboratingConfidence = 0.5
    /// Three words, because that is what the caption path can carry: every
    /// place template runs its input through `compact(_:maximumWords: 3)`, so
    /// a four-word phrase would reach the reader with its last word missing.
    static let maximumPhraseWords = 3
    /// Below this a "word" is a fragment (`ETS`, `HA`, `RLD` on its own).
    static let minimumTokenLength = 3
    /// A frame that reads out more lines than this is a document, a slide or a
    /// screen, whatever its provenance metadata says. The signage frames on
    /// this roll run 2–8 confident lines; the Word document, the lecture slide
    /// and the study notes run far more.
    static let documentLineCount = 14

    /// Words a sign puts in front of its own name. Stripped from the edges of
    /// a phrase so `WELCOME TO THE THEATRE OF DREAMS` can be spoken as what it
    /// names rather than as what it shouts.
    static let signGreetings: Set<String> = [
        "welcome", "to", "the", "a", "an", "visit", "please", "come", "enter",
        "home", "of", "at", "in", "on", "for", "and", "or", "our", "your",
        "this", "is", "we", "you", "now", "open", "closed", "here", "hello",
        "official", "www", "com", "http", "https"
    ]

    /// THE WORD THAT MAKES A PHRASE A PLACE.
    ///
    /// This list is the difference between a caption and an embarrassment, and
    /// it was written by reading what the first build shipped. Corroboration
    /// and shape alone — two perfect reads of the same two words — admitted
    /// `Great Again` off a MAGA cap, `Studio Car From` off a truncated
    /// placard, `What Could` off a rush-week sign, `Maggi Mix` off a food
    /// packet and `Tech Old` off nothing recognisable. Every one of those is
    /// twice-read, correctly transcribed, and not the name of anywhere.
    ///
    /// So a phrase is admitted as a PLACE only when it contains a word that
    /// says what kind of place it is. This is an allowlist, in the same spirit
    /// and for the same reason as `SpeakableLabels.spoken`: an open vocabulary
    /// fails open, and a caption that fails open is a caption that lies — and
    /// after 0821 a place name IS the caption, so an open vocabulary here
    /// fails open straight onto the headline. It fails closed instead — the cost is real (the Magnum p.i.
    /// placard and the Met Police dog van both go unspoken) and it is the
    /// right cost.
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
        "studios", "world", "village", "valley", "canyon", "falls",
        "avenue", "boulevard", "street", "road", "lane",
        "hall", "lounge", "club",
        // NOT here, and each for a reason: `works` admitted "Display Finished
        // Works" off a Google workshop instruction; `way`, `stand`, `court`,
        // `track` and `trail` are common nouns before they are venues.
        // What you go for.
        "session", "ceremony", "graduation", "festival", "fair", "carnival",
        "championship", "championships", "marathon", "expo", "convention",
        "conference", "summit", "gala", "parade", "exhibition", "concert",
        "premiere", "reunion", "retreat", "workshop", "programme"
    ]

    /// A word that is in a phrase means the phrase is a sentence, a slogan or
    /// an instruction — never a name. Each one is off a measured false
    /// positive.
    static let notNameParts: Set<String> = [
        "what", "why", "how", "when", "where", "which", "who",
        "could", "would", "should", "must", "can", "will", "shall",
        "again", "from", "than", "then", "very", "more", "less",
        "great", "best", "better", "buy", "save", "get", "sale", "free",
        "today", "tomorrow", "yesterday", "hours", "hour", "min", "mins"
    ]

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

    public static func read(
        frames: [Frame],
        ownerNames: [String] = []
    ) -> Reading {
        let speakable = frames.filter {
            $0.mayBeSpokenAbout && $0.lines.count <= documentLineCount
        }
        guard !speakable.isEmpty else { return .none }

        // Every line worth anything, tagged with the frame it came from and
        // the original observations behind it.
        var lines: [Line] = []
        var nextSource = 0
        for (index, frame) in speakable.enumerated() {
            let base = nextSource
            nextSource += frame.lines.count
            for merged in mergedLines(of: frame.lines, firstSourceID: base) {
                let tokens = tokenize(merged.text)
                guard !tokens.isEmpty else { continue }
                lines.append(
                    Line(
                        frame: index,
                        tokens: tokens,
                        confidence: merged.confidence,
                        sources: merged.sources
                    )
                )
            }
        }
        guard !lines.isEmpty else { return .none }

        let owner = ownerName(in: lines, ownerNames: ownerNames)
        let place = placePhrase(
            in: lines,
            descriptions: speakable.compactMap(\.sceneDescription)
        )
        guard place != nil || owner else { return .none }
        var evidence: [String] = []
        if let place { evidence.append("place=\(place.phrase) [\(place.why)]") }
        if owner { evidence.append("owner-name matched") }
        return Reading(
            placeName: place?.phrase,
            ownerNameInFrame: owner,
            evidence: evidence.joined(separator: "; ")
        )
    }

    // MARK: - Rule 2: adjacency merge

    /// Consecutive single-word 1.0 lines in one frame, in the order Vision
    /// returned them, are one sign read one word at a time.
    ///
    /// The gate on the Universal Studios post is literally three observations —
    /// `SUPER`, `NINTENDO`, `WORLD` — because the words are on three separate
    /// panels. Without this the post can only ever say "super", which is not a
    /// place, and with a naive version of it the cover frame's `PUP` `TIC`
    /// `HASE` `ETS` merges into nonsense. What separates them is not this
    /// function: it is that the merged run still has to survive corroboration
    /// below, and no other frame of that post ever says `HASE` again.
    struct Merged {
        var text: String
        var confidence: Double
        var sources: Set<Int>
    }

    static func mergedLines(
        of raw: [RecognizedTextLine],
        firstSourceID: Int
    ) -> [Merged] {
        var out: [Merged] = []
        var run: [String] = []
        var runSources: Set<Int> = []
        func flush() {
            if run.count >= 2 {
                out.append(
                    Merged(
                        text: run.joined(separator: " "),
                        confidence: speakingConfidence,
                        sources: runSources
                    )
                )
            }
            run = []
            runSources = []
        }
        for (offset, line) in raw.enumerated() {
            let id = firstSourceID + offset
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // A chevron or pipe between words is navigation — "UT Hub >
            // Store > New Item" off a game's transfer screen, a kiosk
            // breadcrumb, a wayfinding arrow. Interface text defeats the
            // admission argument above twice over: machine-rendered pixels
            // repeat VERBATIM across frames (a misread does not repeat, but
            // a UI never misreads itself), and navigation names itself in
            // place metaphors — "Hub", "Store", "Home" — that walk straight
            // through `venueWords`. `tokenize` used to strip the separators,
            // destroying the one piece of evidence that the line was never a
            // sign. Refused entirely: wayfinding points at places, it is not
            // a place. Shipped as "made it to Hub Store Newitem", 2026-08-15.
            if !RuleSwitches.isDisabled("reader.navigationChain"),
               text.contains(where: { "<>|»›".contains($0) }) {
                flush()
                continue
            }
            out.append(
                Merged(text: text, confidence: line.confidence, sources: [id])
            )
            let isSingleWord = !text.contains(" ")
            let usable = line.confidence >= speakingConfidence
                && isSingleWord
                && text.count >= minimumTokenLength
                && text.allSatisfy { $0.isLetter }
                && text == text.uppercased()
            if usable {
                run.append(text)
                runSources.insert(id)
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

    static func placePhrase(
        in lines: [Line],
        descriptions: [String]
    ) -> Admitted? {
        // Which lines each token appears in. Distinct LINES rather than
        // distinct frames: the ring boards repeat six times inside one
        // photograph, and that is the strongest signage evidence on the roll.
        var occurrences: [String: [Int]] = [:]
        for (index, line) in lines.enumerated() {
            for token in Set(line.tokens) {
                occurrences[token, default: []].append(index)
            }
        }
        let describedTokens = Set(descriptions.flatMap(tokenize))

        // THE BILL ADVERTISES; THE SIGN JUST STANDS THERE. A framed gig
        // poster on a themed bar's wall read out "APPEARING AT THE CAVERN
        // CLUB LIVERPOOL / JAN. 4 THRU 18 - 1962" — perfectly transcribed,
        // twice corroborated, and eight hundred miles from Liverpool. What
        // no venue's own signage does is SELL the appearance: bills carry
        // promoter vocabulary (appearing, presents, tickets, thru,
        // admission) that a nameplate never wears. A frame whose confident
        // lines speak that vocabulary is a poster, a ticket or a flyer, and
        // nothing read out of that frame may be spoken as where the
        // photograph was taken. Fails closed, like every rule here: the
        // cost is a venue read off its own marquee's "TONIGHT" line going
        // unspoken, and the gazetteer still names what the GPS can prove.
        var billFrames: Set<Int> = []
        if !RuleSwitches.isDisabled("reader.theBillIsNotTheVenue") {
            let promoter: Set<String> = [
                "appearing", "presents", "presenting", "tickets", "ticket",
                "admission", "admit", "thru", "showtime", "showtimes",
                "doors", "tonight", "performance", "performances"
            ]
            // …and the paper DATES itself, which is the signature Vision
            // actually delivers: the measured poster's "APPEARING" and
            // "THRU" both died in transcription ("TS:"), but "JAN. 4 …
            // 1962" survived as `jan` beside `1962`. A month word AND a
            // plausible year in one frame's readable lines is dated print —
            // a gig bill, a ticket, a front page — and no venue hangs a
            // full date on its own nameplate. Both tokens are required:
            // "MAY" alone is a word, "2020" alone is a street number.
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

        func independent(_ candidates: [Int], of line: Line) -> Bool {
            candidates.contains { lines[$0].sources.isDisjoint(with: line.sources) }
        }

        func corroborated(_ token: String, in line: Line) -> Bool {
            // The same characters read a second time, by an observation that
            // is not part of this one.
            if independent(occurrences[token] ?? [], of: line) { return true }
            // Or the same word cut short by the frame edge: `RLD` for `WORLD`,
            // `STANFOR` for `STANFORD`. A shared run at one end is the shape a
            // crop makes; it is not the shape a misread makes — `LOVIS` for
            // `LEVIS` and `AMBRICA` for `AMERICA` share no such run.
            for (other, indices) in occurrences where other != token {
                let long = other.count > token.count ? other : token
                let short = other.count > token.count ? token : other
                guard short.count >= minimumTokenLength,
                      long.hasPrefix(short) || long.hasSuffix(short) else {
                    continue
                }
                if independent(indices, of: line) { return true }
            }
            // Or the describer, reading the same pixels with a different model,
            // wrote the word out. This is the second reader the
            // `quotesAreEvidence = false` tombstone in `SceneDescriptionReader`
            // asks for by name. Absent on a device with no model resident, and
            // absent in the offline snapshot — the rules above carry admission
            // on their own, this only ever adds.
            return describedTokens.contains(token)
        }

        var best: Admitted?
        for line in lines {
            // Rule 1 — direct speech comes off a perfect read, never a 0.5.
            guard line.confidence >= speakingConfidence else { continue }
            // A bill's frame is refused whole: the name line and the
            // promoter line are different lines of one piece of paper.
            guard !billFrames.contains(line.frame) else { continue }
            // Rule 4 — shape. What is not a word is dropped, not fatal: the
            // ampersand in `R&DE STANFORD DINING` should cost the abbreviation,
            // not the university.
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

    /// Rule 4, the shape rejects, each one written against a measured line.
    static func isWordShaped(_ token: String) -> Bool {
        // Function words are kept whatever their length, or `THEATRE OF
        // DREAMS` loses its middle and comes out "theatre dreams".
        if signGreetings.contains(token) { return true }
        guard token.count >= minimumTokenLength else { return false }
        let letters = token.filter(\.isLetter).count
        let digits = token.filter(\.isNumber).count
        // `16/200 VAC`, `400 HZ`, `21 27 32`, `KOREA REP. 20`: a token with as
        // many digits as letters is a measurement, a price or a scoreline.
        guard digits < letters else { return false }
        // `R&DE`, `www.met.police.uk`, `Premier ® Leaque`: anything that is not
        // a letter, a digit or an in-word hyphen/apostrophe means the read
        // picked up furniture.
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
        // ONE WORD IS NOT ENOUGH, and this is the rule that costs the most.
        // It refuses `MORABITO` (a 49ers owner's name off the ring of honour,
        // which would have shipped as "Morabito, documented"), `WEMBLEY` and
        // `POGBA`. A single corroborated word is too easy to find and too easy
        // to be wrong about; two words that agree twice are a name.
        guard words.count >= 2 else { return nil }
        // Interior function words are free ("Theatre OF Dreams") but a phrase
        // that is MOSTLY them is a sentence, not a name.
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
        // A past participle is a thing being DONE, not a thing being named:
        // "finished", "completed", "closed", "reserved". Five characters so
        // that "Red Rock" survives its own last two letters, and venue words
        // are exempt because "Dining" is a real venue word ending in -ing.
        guard !words.contains(where: {
            $0.count >= 5 && $0.hasSuffix("ed") && !venueWords.contains($0)
        }) else { return nil }
        // And it has to say what kind of place it is. See `venueWords`.
        guard words.contains(where: venueWords.contains) else { return nil }
        let joined = words.joined(separator: " ")
        guard joined.count >= 6, joined.count <= 34 else { return nil }
        return joined
    }

    /// How a person would write it: `THEATRE OF DREAMS` -> `Theatre of Dreams`.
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

    // MARK: - Rule 5: the owner's own name

    /// Whether one of these frames prints the owner's name.
    ///
    /// This is the only rule that admits a 0.5 line, and it is the safest one
    /// in the file, because the OCR string is a QUESTION and not an ANSWER: the
    /// name is already known, the read is only asked whether it agrees, and
    /// nothing read is ever printed. OCR may substitute Latin letters for
    /// Icelandic thorn and eth; matching compares that reading with a name
    /// supplied by the owner rather than treating the OCR as a public caption.
    ///
    /// The surname carries the match. Icelandic patronymics are long and
    /// unmistakable; a first name alone is not evidence of anything.
    static func ownerName(
        in lines: [Line],
        ownerNames: [String]
    ) -> Bool {
        for name in ownerNames {
            let parts = tokenize(name)
            guard parts.count >= 2, let surname = parts.last,
                  surname.count >= 6 else { continue }
            let others = parts.dropLast()
            for line in lines where line.confidence >= corroboratingConfidence {
                guard line.tokens.contains(where: {
                    similarity($0, surname) >= 0.85
                }) else { continue }
                let second = others.contains { part in
                    part.count >= 3 && line.tokens.contains {
                        similarity($0, part) >= 0.8
                    }
                }
                if second { return true }
            }
        }
        return false
    }

    // MARK: - Text plumbing

    /// Lowercased, diacritic-folded, Icelandic letters spelled out. Vision has
    /// no Icelandic model at all (`supportedRecognitionLanguages` carries no
    /// `is-*`), so it reads Icelandic in Latin script with substitutions, and
    /// the fold has to meet it halfway.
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

    /// 1 - (edit distance / longer length).
    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        if lhs == rhs { return 1 }
        let a = Array(lhs), b = Array(rhs)
        if a.isEmpty || b.isEmpty { return 0 }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                current[j] = min(
                    previous[j] + 1,
                    current[j - 1] + 1,
                    previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                )
            }
            swap(&previous, &current)
        }
        return 1 - Double(previous[b.count]) / Double(max(a.count, b.count))
    }
}
