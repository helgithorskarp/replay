import Foundation

/// THE MODEL'S SECOND JOB.
///
/// A 4B vision model sits on the device and writes one sentence per frame.
/// Until now every one of those sentences was spent on the caption — the
/// last stage of the pipeline, after the feed's shape is already decided —
/// and the owner's standing question ("why is the huge model there") had
/// only that one answer. This is the second answer: the same sentences,
/// read as GROUPING EVIDENCE, before a post exists.
///
/// What a description knows that nothing else in the pipeline does:
///
///   - `a student sits at a round table in a classroom` and `sheep grazing
///     on sunlit grassy slope` are different KINDS of thing. Vision labels
///     both "outdoor, people" / "indoor, people" at best; the embedding puts
///     a lecture hall next to any other beige room. The sentence says it
///     outright.
///   - `at Old Trafford` names a ground. Geocoding is off by decision,
///     `namedPlaces` is empty on his device, and 74% of his roll (11,495 of
///     15,445 assets) carries no coordinate at all. For those frames a
///     recognised name is the ONLY place signal that will ever exist.
///
/// SPARSE BY CONSTRUCTION. Descriptions accrue across launches — 2 on the
/// evening container, 71 on the richest one, against 15,445 assets — so
/// every rule here must be worth having at 0.5% coverage and must be exactly
/// nothing at 0%. The tests hold both ends: `DescriptionEvidence.none` is
/// what a description-free roll builds, and every consumer takes the same
/// branch it took before this file existed when handed it.
///
/// EVIDENCE, NOT COPY — the contract `sceneDescription` carries everywhere.
/// Nothing here reaches a reader; it moves frames between clusters and stops.
public struct DescriptionEvidence: Sendable, Hashable {
    /// Asset → the singular head nouns its sentence names, best first.
    ///
    /// Heads, not phrases, and that is the whole reason recurrence is
    /// measurable at all: the describer wrote "A fluffy white dog", "a white
    /// dog", "one small white dog", "a small white dog" and "fluffy dog" for
    /// the same animal across five frames. Five phrases, one head.
    public let nounsByAsset: [String: [String]]

    /// Asset → the names its sentence RECOGNISED, as `SceneDescriptionReader`
    /// admits them (title-case runs the model wrote because it knows the
    /// thing, never all-caps pixel-spelling, never quoted text).
    public let namesByAsset: [String: [String]]

    /// The nouns this roll KEEPS COMING BACK TO.
    ///
    /// The bar is structural rather than a ratio, and deliberately: "recurs
    /// across a roll" means the thing appears on more than one day. A ratio
    /// bar has to be tuned against a description count that changes every
    /// launch (2 → 71 → thousands), and any constant that works at 71 is
    /// either noise at 5,000 or silence at 2. Distinct capture days is the
    /// same discovery shape the home-cell and place-affinity rules already
    /// use, and it is scale-free: three concert frames from one night are one
    /// occasion's content; a dog on nine different days is what this roll is
    /// about.
    public let recurringNouns: Set<String>

    /// The names this roll comes back to, by the same day test. Empty is the
    /// normal answer on a young index.
    public let recurringNames: Set<String>

    /// Asset → every content word its sentence used, with the weight this
    /// roll's own corpus gives that word.
    ///
    /// WHY A SECOND CHANNEL AND NOT JUST THE READER'S NOUNS. The reader is
    /// tuned for the caption, where the job is to pick ONE noun and never the
    /// wrong one, and it therefore throws away most of the sentence on
    /// purpose. Measured over this roll's 71 descriptions it returned 1.07
    /// usable nouns per frame, and "a man holds a small white dog outdoors on
    /// a trail" came back as `trail` — the dog gone, because a person is the
    /// grammatical subject and the animal sits in a prepositional tail. As a
    /// caption rule that is right (the post is about the man). As evidence it
    /// is a catastrophe: the dog is the single most grouping-relevant word in
    /// the sentence.
    ///
    /// So evidence reads the WHOLE sentence and lets the corpus decide what
    /// matters. No stoplist: a word's weight is `log(described / frequency)`,
    /// so a word every description uses ("with", "a", and on a roll of
    /// portraits also "person") weighs exactly zero, and a word two
    /// descriptions share out of seventy weighs a lot. That is discovered
    /// from the roll rather than written down, which is the only kind of
    /// threshold that ships to everyone: a nursery roll discounts "baby" by
    /// itself, a hiking roll discounts "trail", and neither needed naming.
    public let wordsByAsset: [String: Set<String>]

    /// Word → how many described assets used it. The denominator of the
    /// weight above, exported because it is the only way to check a weight.
    public let wordFrequency: [String: Int]

    /// Every word this roll ever saw inside a RECOGNISED NAME.
    ///
    /// A name is categorically stronger evidence than a noun and the module
    /// already says so: `properNouns` admits only the title-case runs the
    /// model wrote because it knows the thing, and the pilot corroborated
    /// four of four of those against GPS the model never saw. Two frames
    /// that both say `trafford` are not a coincidence in the way two frames
    /// that both say `water` are, and `agreement` needs to be able to tell
    /// the difference.
    public let nameWords: Set<String>

    /// How many assets carried a readable description. The denominator for
    /// every coverage claim, and the number that tells a caller whether any
    /// of this is worth consulting.
    public let describedCount: Int

    public var isEmpty: Bool { describedCount == 0 }

    /// What a roll with no descriptions builds, and what every consumer must
    /// be identity-safe against.
    public static let none = DescriptionEvidence(
        nounsByAsset: [:],
        namesByAsset: [:],
        recurringNouns: [],
        recurringNames: [],
        wordsByAsset: [:],
        wordFrequency: [:],
        nameWords: [],
        describedCount: 0
    )

    public init(
        nounsByAsset: [String: [String]],
        namesByAsset: [String: [String]],
        recurringNouns: Set<String>,
        recurringNames: Set<String>,
        wordsByAsset: [String: Set<String>],
        wordFrequency: [String: Int],
        nameWords: Set<String>,
        describedCount: Int
    ) {
        self.nounsByAsset = nounsByAsset
        self.namesByAsset = namesByAsset
        self.recurringNouns = recurringNouns
        self.recurringNames = recurringNames
        self.wordsByAsset = wordsByAsset
        self.wordFrequency = wordFrequency
        self.nameWords = nameWords
        self.describedCount = describedCount
    }

    /// What this roll's corpus thinks one word is worth as evidence.
    ///
    /// Zero for a word every description uses, and zero for a word no
    /// description used — both are "tells you nothing", and a caller may sum
    /// these without checking membership first.
    public func weight(of word: String) -> Double {
        guard describedCount > 0, let frequency = wordFrequency[word],
              frequency > 0, frequency < describedCount else { return 0 }
        return log(Double(describedCount) / Double(frequency))
    }

    /// How much two sentences agree, 0...1.
    ///
    /// A cosine over the corpus-weighted words, which is the standard shape
    /// and matters here for one specific reason: it normalises by sentence
    /// length. The describer writes eight words for one frame and twenty-two
    /// for the next, and an unnormalised overlap would call the long sentence
    /// similar to everything.
    ///
    /// Returns 0 whenever either frame has no description, which is the
    /// common case and never an error — a caller must read it as "no
    /// opinion", never as "these disagree".
    /// ONE SHARED WORD IS A COINCIDENCE, AND A COSINE CANNOT SAY SO.
    ///
    /// Measured, and the worst link the vocabulary filter left behind:
    /// *"water slide at resort"* and *"man in navy puffer jacket stands near
    /// water, cloudy sky, industrial building behind"* scored **1.000** —
    /// a perfect match, the highest possible — because after filtering both
    /// sentences reduced to the single word `water` and two identical
    /// one-word vectors point the same way by definition. Nothing is wrong
    /// with the arithmetic; a one-word sentence simply has no direction to
    /// disagree in, and normalising by length turns that poverty into
    /// certainty.
    ///
    /// So a link needs more than one word to stand on — UNLESS the one word
    /// is a name the model recognised, which is the whole point of keeping
    /// `nameWords` apart. `trafford` twice is not a coincidence; `water`
    /// twice is.
    public func agreement(_ lhs: String, _ rhs: String) -> Double {
        guard lhs != rhs,
              let left = wordsByAsset[lhs], let right = wordsByAsset[rhs],
              !left.isEmpty, !right.isEmpty else { return 0 }
        var shared = 0.0
        var sharedWords = 0
        var sharedName = false
        for word in left where right.contains(word) {
            let value = weight(of: word)
            shared += value * value
            sharedWords += 1
            if nameWords.contains(word) { sharedName = true }
        }
        guard sharedWords >= 2 || sharedName else { return 0 }
        guard shared > 0 else { return 0 }
        let leftNorm = left.reduce(0.0) { $0 + pow(weight(of: $1), 2) }
        let rightNorm = right.reduce(0.0) { $0 + pow(weight(of: $1), 2) }
        guard leftNorm > 0, rightNorm > 0 else { return 0 }
        return ReplayMath.clamp01(shared / (leftNorm * rightNorm).squareRoot())
    }

    /// Reads every description in the library once.
    ///
    /// Cost is one parse per described asset per pass — 71 sentences on the
    /// richest container the owner has produced, against a pipeline that
    /// scores 3,266 signals. It is not a hot path and it is not cached; a
    /// cache would be a staleness trap for a field that gains entries on
    /// every launch.
    public static func build(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        deviceTimeZone: TimeZone
    ) -> DescriptionEvidence {
        guard !RuleSwitches.isDisabled("lens.descriptionEvidence") else {
            return .none
        }
        // Capture order, so every list this returns is deterministic and
        // reads chronologically without a second sort.
        let ordered = assets.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        var nounsByAsset: [String: [String]] = [:]
        var namesByAsset: [String: [String]] = [:]
        var daysByNoun: [String: Set<String>] = [:]
        var daysByName: [String: Set<String>] = [:]
        var rawWordsByAsset: [String: Set<String>] = [:]
        var contentVocabulary: Set<String> = []
        var nameWords: Set<String> = []
        var described = 0

        for asset in ordered {
            guard let description = signals[asset.stableID]?.sceneDescription,
                  !description.isEmpty else { continue }
            let readings = SceneDescriptionReader.readings(of: description)
            // A degenerate sentence reads as no readings at all, and a
            // sentence the reader can make nothing of is not a described
            // asset for coverage purposes either.
            guard !readings.isEmpty else { continue }
            described += 1
            let day = dayKey(for: asset, deviceTimeZone: deviceTimeZone)

            rawWordsByAsset[asset.stableID] = contentWords(of: description)
            // THE ROLL TEACHES ITSELF WHICH WORDS NAME THINGS.
            //
            // A bag of words attaches on whatever two sentences happen to
            // share, and what they most often share is grammar. Measured:
            // *"a man holds a small white dog outdoors on a trail"* linked to
            // *"man holds baby outdoors under trees"* at 0.31 — third-highest
            // cross-day link in the roll — on `man`, `hold`, `holds`,
            // `outdoors`. Nothing in that link is a thing; a dog is not a
            // baby, and the two frames are five years apart.
            //
            // The parser already answers this and nobody was asking it. Every
            // word it ever puts inside a reading phrase or a recognised name,
            // ANYWHERE in this roll, is a word that names or qualifies a
            // thing here — `dog`, `couch`, `fluffy`, `white`, `trafford`,
            // `playground`. Verbs, pronouns and prepositions never land in
            // one. So the vocabulary of evidence is the union of the roll's
            // own parses, which is discovered rather than written down, grows
            // with coverage, and needs no part-of-speech tagger on a phone.
            for reading in readings {
                for word in contentWords(of: reading.phrase) {
                    contentVocabulary.insert(word)
                }
            }

            let names = SceneDescriptionReader.properNouns(in: description)
            for name in names {
                for word in contentWords(of: name) {
                    contentVocabulary.insert(word)
                    nameWords.insert(word)
                }
            }
            var nameHeads: Set<String> = []
            var keptNames: [String] = []
            for name in names where !keptNames.contains(name) {
                keptNames.append(name)
                daysByName[name, default: []].insert(day)
                if let head = name.split(separator: " ").last.map(String.init) {
                    nameHeads.insert(head)
                }
            }
            if !keptNames.isEmpty { namesByAsset[asset.stableID] = keptNames }

            var nouns: [String] = []
            for reading in readings {
                // The sentence itself said this was at the edge of the frame.
                // A thing "visible in the background" is not what the day was
                // about and must not tie two days together.
                guard !reading.isIncidental else { continue }
                guard let raw = reading.phrase.split(separator: " ").last
                    .map(String.init) else { continue }
                let head = SceneDescriptionReader.singular(raw.lowercased())
                // A recognised name already went through the name channel;
                // "trafford" is not one of this roll's subjects.
                guard !nameHeads.contains(head), !nameHeads.contains(raw) else {
                    continue
                }
                // Furniture and scenery are the class the reader itself
                // demotes, and as grouping evidence they are worse than
                // useless: "couch" and "sky" tie together every indoor
                // evening and every outdoor afternoon this roll ever had.
                guard !SceneDescriptionReader.isFurniture(head),
                      !SceneDescriptionReader.isScenery(head) else { continue }
                guard head.count >= 3, !nouns.contains(head) else { continue }
                nouns.append(head)
                daysByNoun[head, default: []].insert(day)
            }
            if !nouns.isEmpty { nounsByAsset[asset.stableID] = nouns }
        }

        // The vocabulary is a property of the WHOLE roll, so it can only be
        // applied once every sentence has been read.
        var wordsByAsset: [String: Set<String>] = [:]
        var wordFrequency: [String: Int] = [:]
        for (assetID, raw) in rawWordsByAsset {
            let words = raw.intersection(contentVocabulary)
            guard !words.isEmpty else { continue }
            wordsByAsset[assetID] = words
            for word in words { wordFrequency[word, default: 0] += 1 }
        }

        return DescriptionEvidence(
            nounsByAsset: nounsByAsset,
            namesByAsset: namesByAsset,
            recurringNouns: Set(daysByNoun.filter { $0.value.count >= 2 }.keys),
            recurringNames: Set(daysByName.filter { $0.value.count >= 2 }.keys),
            wordsByAsset: wordsByAsset,
            wordFrequency: wordFrequency,
            nameWords: nameWords,
            describedCount: described
        )
    }

    /// Every word in the sentence that could carry meaning, normalised.
    ///
    /// Three things are dropped, and each one is a thing that cannot be
    /// evidence for anybody rather than a preference about this roll:
    ///
    /// **Short tokens and bare numbers.** Every article, preposition and
    /// pronoun English has is under three characters, so no stoplist is
    /// needed to say so; and the describer stamps years and licence plates
    /// into its sentences, where "2023" twice is a date agreement the
    /// pipeline already knows far better than this does.
    ///
    /// **The prompt's own field label.** The 4B answers with the label it was
    /// asked under — `DESCRIPTION: three people in a mall` — often enough
    /// that `description` reached a corpus frequency of 4 in 55 and became
    /// one of the heavier words in the roll. Any single word followed by a
    /// colon at the very front of a sentence is a field label and not
    /// something anybody photographed; the reader strips the same thing as a
    /// preamble.
    ///
    /// **What the sentence says is NOT there.** MEASURED, and the worst
    /// false link in the first build: *"water slide at resort, no name
    /// visible, no clear brand visible"* attached to *"2025 Stanford, no
    /// brand visible"* at 0.35 — the highest-scoring cross-day link outside
    /// the dog collection — because both frames were told to report brands
    /// and both reported none. Absence is never shared content: two
    /// photographs that both lack a logo have nothing whatever in common,
    /// and a describer prompted for anything it does not see will manufacture
    /// this agreement on every roll it ever runs on. A clause opened by a
    /// negator contributes no words, and ends at the next punctuation or the
    /// next negator (the model writes them in runs, unpunctuated).
    static func contentWords(of description: String) -> Set<String> {
        var out: Set<String> = []
        var current = ""
        var negated = false
        var wordIndex = 0
        func flush(boundary: Character?) {
            let word = current
            current = ""
            let wasNegated = negated
            // Punctuation ends the clause the negator opened. A space does
            // not: the model writes absence reports in unpunctuated runs
            // ("no name visible   no clear brand visible").
            if let boundary, boundary != " ", !boundary.isWhitespace {
                negated = false
            }
            guard !word.isEmpty else { return }
            wordIndex += 1
            // Only the FIRST word can be a field label, and only when a colon
            // follows it immediately.
            if wordIndex == 1, boundary == ":" { return }
            if negators.contains(word) {
                negated = true
                return
            }
            guard !wasNegated, word.count >= 3 else { return }
            guard word.contains(where: { $0.isLetter }) else { return }
            guard !word.allSatisfy({ $0.isNumber }) else { return }
            out.insert(SceneDescriptionReader.singular(word))
        }
        for character in description.lowercased() {
            if character.isLetter || character.isNumber {
                current.append(character)
            } else {
                flush(boundary: character)
            }
        }
        flush(boundary: nil)
        return out
    }

    /// Words after which the sentence is reporting an absence.
    private static let negators: Set<String> = [
        "no", "not", "without", "nothing", "none", "never", "nor"
    ]

    /// THE ONE RECURRING SUBJECT A GROUP OF FRAMES IS MAJORITY ABOUT, or nil.
    ///
    /// Deliberately the same shape as the question `RecurringSubjectBudget`
    /// asks of Vision's labels — majority of the frames that can answer, and
    /// nil when they cannot — so a caller can put the two side by side and
    /// mean the same thing by both. The difference is only the vocabulary:
    /// that one may answer from a list somebody typed (dog, cat, pet, food,
    /// plant), this one from whatever this roll's sentences keep returning
    /// to. A trophy. A playground. A baby. A lecture hall.
    ///
    /// SPARSE AND SILENT. Frames with no sentence are not counted in the
    /// majority and are not evidence against one: a post of twelve frames
    /// where the single described frame says "dog" answers `dog`, which is
    /// the whole point of a rule that has to earn its keep at 0.36%
    /// coverage. `nil` when no frame was described, when none of the nouns
    /// recur, or when the described frames disagree.
    public func majorityRecurringNoun(of assetIDs: [String]) -> String? {
        guard !isEmpty else { return nil }
        var counts: [String: Int] = [:]
        var described = 0
        for assetID in assetIDs {
            guard let nouns = nounsByAsset[assetID] else { continue }
            described += 1
            for noun in Set(nouns) where recurringNouns.contains(noun) {
                counts[noun, default: 0] += 1
            }
        }
        guard described > 0,
              // Deterministic on ties: count, then noun order.
              let dominant = counts.max(by: {
                  $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value
              }),
              dominant.value * 2 >= described
        else { return nil }
        return dominant.key
    }


    private static func dayKey(
        for asset: AssetRecord,
        deviceTimeZone: TimeZone
    ) -> String {
        let zone = ReplayMath.timeZone(for: asset, fallback: deviceTimeZone)
        let parts = ReplayMath.localComponents(
            asset.creationDate,
            timeZone: zone,
            components: [.year, .month, .day]
        )
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }
}
