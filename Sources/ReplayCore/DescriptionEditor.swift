import Foundation

/// A text-only editorial pass over a post's member DESCRIPTIONS — the
/// judgment layer the rules could never be.
///
/// THE MEASUREMENT THAT JUSTIFIES IT: the 2026-08-15 audit of the shipped
/// feed found 31 confirmed defects that survived every wall, cap and budget;
/// a per-defect study found 29 of them decidable from one-sentence frame
/// descriptions alone — the squirrel in the raccoon post, the ceiling-bug
/// documentation shot inside a dog dump, the same clip shown twice, the
/// headline noun no frame supports. Rules see geometry and clocks; the
/// descriptions say what things ARE, and comparing sentences is cheap.
///
/// Deterministic on purpose. The describer (the bundled VLM) writes the
/// sentences; this pass only compares them, so it is a pure function of the
/// index — bit-identical on the Mac harness and the phone, inert until
/// descriptions exist, and stronger with every frame the sweep reaches.
public enum DescriptionEditor {
    /// One post's editorial judgment. Every field is independently refusable;
    /// empty is the common answer.
    public struct Judgment: Hashable, Sendable {
        /// Members that add a swipe, not content: near-verbatim description
        /// twins of a kept sibling. Ordered as given; never includes the
        /// post's first (cover) frame.
        public var twinFrames: [String] = []
        /// Members whose description shares no content noun with any
        /// sibling's — the documentation shot inside somebody's day.
        public var outlierFrames: [String] = []
        /// Headline proper nouns no description, label or place fact
        /// supports. Non-empty means the caption should re-derive.
        public var ungroundedNouns: [String] = []
        /// Members whose own description says they are captured screens — a
        /// chat with its text bubbles, a screenshot the metadata never
        /// admitted to. The model SEES what provenance missed: the audited
        /// feed shipped a chat capture whose headline was built from the
        /// text bubble the describer had faithfully transcribed.
        public var screenSmellFrames: [String] = []
        /// Members whose description characterises the WHOLE FRAME as blur
        /// — "Two blurred figures in a dimly lit indoor space", "A blurry
        /// photo of a person". The aesthetic head scores these 0.66-0.81 (it
        /// likes coloured light), and the audited feed opened a fourteen-page
        /// post on a smear. Bokeh never convicts: "smiling at the camera
        /// with a blurred background" keeps the blur out of its opening
        /// words, and any sentence that also says "in focus" is describing
        /// a photograph that has a subject.
        public var blurFrames: [String] = []
        public var isEmpty: Bool {
            twinFrames.isEmpty && outlierFrames.isEmpty
                && ungroundedNouns.isEmpty && screenSmellFrames.isEmpty
                && blurFrames.isEmpty
        }
    }

    /// Words that appear in nearly every describer sentence and carry no
    /// content: comparing on them makes everything a twin of everything.
    static let stopWords: Set<String> = [
        "a", "an", "the", "and", "or", "with", "of", "in", "on", "at", "to",
        "is", "are", "was", "were", "be", "being", "been", "it", "its",
        "his", "her", "their", "there", "this", "that", "these", "those",
        "two", "three", "four", "five", "several", "some", "one",
        "person", "people", "man", "woman", "men", "women", "background",
        "foreground", "visible", "wearing", "standing", "sitting", "holding",
        "front", "next", "near", "while", "small", "large", "young", "older"
    ]

    /// Lowercased and diacritic-folded, because the two sides of every
    /// comparison here arrive differently: describer sentences keep their
    /// accents ("Reykjavík") while the caller's grounded vocabulary is
    /// folded place-fact words ("reykjavik"). One un-folded side made every
    /// accented place name read as ungrounded.
    static func folded(_ text: String) -> String {
        text.lowercased().folding(
            options: [.diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    static func contentTokens(_ description: String) -> Set<String> {
        Set(
            folded(description)
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 3 && !stopWords.contains($0) }
        )
    }

    /// The people-words a sentence states, folded — "a man and woman"
    /// yields {man, woman}; "three people" yields {three, people}. Two
    /// sentences of one sitting whose signatures differ are describing
    /// different groupings, whatever the face detector wobbles.
    static let peopleWords: Set<String> = [
        "man", "men", "woman", "women", "boy", "boys", "girl", "girls",
        "person", "people", "group", "couple", "family", "child",
        "children", "kid", "kids", "baby", "toddler", "teen", "teenager",
        "teenagers", "two", "three", "four", "five", "six", "seven",
        "several", "crowd"
    ]

    /// Colours and documentation nouns, shared with the verdict's own
    /// lanes — one vocabulary, one meaning, wherever a sentence is judged.
    static let colourWords: Set<String> = [
        "white", "black", "grey", "gray", "red", "blue", "green",
        "yellow", "orange", "brown", "pink", "purple", "golden",
        "dark", "light", "bright"
    ]
    public static let documentationVocabulary: Set<String> = [
        "ceiling", "whiteboard", "blackboard", "projector", "screen",
        "monitor", "monitors", "keyboard", "laptop", "desktop",
        "cardboard", "box", "barcode", "label", "packaging",
        "receipt", "document", "documents", "paperwork", "invoice",
        "diagram", "equipment", "machinery", "wiring", "cables",
        "socket", "outlet", "pipes", "scaffolding", "insulation",
        // The classroom's own furniture, each from a shipped lecture
        // capture. "slide" stays out — playgrounds have slides.
        "presentation", "lecture", "projected", "projection", "toolbar",
        "slideshow", "seminar"
    ]

    /// UNDERWEAR, IN THE OWNER'S OWN WORDS.
    ///
    /// Garment nouns whose only reading is intimate clothing. Deliberately
    /// tiny, and deliberately NOT the wardrobe list: `shorts`, `vest`,
    /// `swimsuit` and their kind are what people wear at the beach and on
    /// the pitch, and a roll full of them must keep every page it earns.
    /// Nothing here describes skin, a pose or a body — only a garment the
    /// describer named.
    public static let intimateClothingVocabulary: Set<String> = [
        "underwear", "underpants", "undergarment", "undergarments",
        "briefs", "thong", "thongs", "lingerie", "panties", "knickers",
        "bra", "bras"
    ]

    /// The same class where a bare token would convict something else.
    /// `boxers` is a dog and a pair of fighters as often as it is a
    /// garment, so it is spoken only in the shapes that can be nothing
    /// else — the compound, or somebody's own pair.
    static let intimateClothingPhrases: [String] = [
        "boxer short", "boxer-short", "his boxers", "her boxers",
        "their boxers", "in boxers"
    ]

    /// Athletic wear that borrows an intimate word. A sports bra is a gym
    /// top and a roll of workouts keeps every page it earns.
    static let athleticExemptions: [String] = ["sports bra", "sport bra"]

    /// The describer says somebody in this frame is in their underwear.
    ///
    /// Two conditions, because the garment alone is not the claim: the
    /// word must be there, and a PERSON must be there with it. A drawer
    /// of folded laundry is a photograph of a drawer.
    public static func speaksIntimateClothing(_ sentence: String) -> Bool {
        var low = folded(sentence)
        for exemption in athleticExemptions {
            low = low.replacingOccurrences(of: exemption, with: "sportstop")
        }
        let tokens = Set(
            low.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 3 }
        )
        let named = !tokens.isDisjoint(with: intimateClothingVocabulary)
            || intimateClothingPhrases.contains { low.contains($0) }
        guard named else { return false }
        return !peopleSignature(sentence).isEmpty
    }

    /// The same vocabulary asked of the vision labels, for the frame whose
    /// sentence never arrived. No new taxonomy: a label convicts only when
    /// it IS one of the words above.
    public static func labelsSpeakIntimateClothing(_ labels: [String]) -> Bool {
        labels.contains { intimateClothingVocabulary.contains(folded($0)) }
    }

    /// Two sentences of one sitting saying the same thing — the cross-post
    /// door to the twin arm, shared with `PostVerdict`.
    public static func sentencesTwin(
        _ lhs: String, _ rhs: String, bar: Double
    ) -> Bool {
        similarity(contentTokens(lhs), contentTokens(rhs)) >= bar
    }

    /// Grammar words a headline is built of, which name nothing.
    static let headlineGrammar: Set<String> = [
        "here", "there", "seen", "went", "what", "this",
        "that", "from", "with", "only", "more", "most",
        "came", "kept", "still", "like", "always", "one"
    ]

    /// THE NOUN A HEADLINE ACTUALLY CLAIMS.
    ///
    /// English headlines are right-headed: "here for the metal barbell" claims
    /// a barbell, not a metal, and a witness that says "metal" must not vouch
    /// it. `nil` when the headline claims no subject at all — a bare date, a
    /// pure gesture — and silence is never evidence against a caption.
    ///
    /// One definition, two readers: the publication verdict's sitting-twin arm
    /// and the storefront's vouching guard. They used to be one copy of this
    /// in `PostVerdict` and a second would have been a second rule.
    public static func headlineSubject(_ headline: String) -> String? {
        headline.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 && !headlineGrammar.contains($0) }
            .last
    }

    /// A sentence stands behind a headline's claim when it says the same noun.
    public static func sentenceVouches(_ sentence: String, subject: String) -> Bool {
        sentence.lowercased().contains(subject)
    }

    /// How many documentation nouns a sentence carries.
    public static func documentationHits(_ sentence: String) -> Int {
        contentTokens(sentence).intersection(documentationVocabulary).count
    }

    public static func peopleSignature(_ sentence: String) -> Set<String> {
        Set(
            folded(sentence)
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { peopleWords.contains($0) }
        )
    }

    /// Token Jaccard similarity of two descriptions' content words.
    static func similarity(_ lhs: Set<String>, _ rhs: Set<String>) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        let intersection = lhs.intersection(rhs).count
        let union = lhs.union(rhs).count
        return union == 0 ? 0 : Double(intersection) / Double(union)
    }

    /// The sentence characterises the WHOLE FRAME as blur: the word sits in
    /// its opening three words ("A blurry photo…", "Two blurred figures…"),
    /// not in a bokeh clause later on, and nothing is said to be in focus.
    public static func isWholeFrameBlur(_ sentence: String) -> Bool {
        let low = folded(sentence)
        guard !low.contains("in focus") else { return false }
        return low
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .prefix(3)
            .contains { $0.hasPrefix("blur") }
    }

    /// The describer's own admission that the frame shows nothing readable —
    /// the second signal a blur conviction requires.
    public static func saysNothingIsReadable(_ sentence: String) -> Bool {
        let low = folded(sentence)
        return low.contains("indistinct")
            || low.contains("impossible to identify")
            || low.contains("abstract")
            || low.contains("no recognizable")
            || low.contains("no readable")
    }

    /// The full judgment for one post.
    ///
    /// - Parameters:
    ///   - orderedMemberIDs: the post's frames in page order; the first is
    ///     the cover and is never trimmed.
    ///   - descriptions: stableID -> the describer's sentence, for whichever
    ///     members the sweep has reached.
    ///   - headline: the caption line to ground-check, or nil.
    ///   - groundedVocabulary: every word the caption may legitimately have
    ///     drawn from somewhere other than a description — labels, place
    ///     names, venue names, month/season words — lowercased by the caller.
    public static func judge(
        orderedMemberIDs: [String],
        descriptions: [String: String],
        headline: String? = nil,
        groundedVocabulary: Set<String> = [],
        captureDates: [String: Date] = [:],
        faceCounts: [String: Int] = [:]
    ) -> Judgment {
        var judgment = Judgment()
        let described = orderedMemberIDs.compactMap { id -> (String, Set<String>)? in
            guard let sentence = descriptions[id] else { return nil }
            let tokens = contentTokens(sentence)
            return tokens.isEmpty ? nil : (id, tokens)
        }

        // TWIN TRIM. "All three frames are a hand holding the same piece of
        // breaded fried food" — the audit's words for a shipped post. Two
        // sentences that say the same thing are the same picture to the
        // reader, whatever the pixels' distance says (a resize moves a
        // SigLIP vector further than a person moves between shutter
        // presses; a sentence does not move at all). The first occurrence
        // stays; later near-verbatim members trim. 0.8 is deliberately
        // high: "a white dog on a grey couch" and "a white dog asleep in
        // its bed by the window" share the dog and survive each other.
        if !RuleSwitches.isDisabled("editor.twinFrames"),
           described.count >= 2 {
            // TWO BARS, SPLIT BY THE CLOCK. Across sittings 0.8 stays the
            // verbatim bar — "a white dog on a grey couch" months apart is
            // the dog living its life. INSIDE one sitting the question
            // flips: two frames seconds apart whose sentences agree on
            // half their content words are one beat photographed twice —
            // measured on the audited feed, the flagged same-moment pairs
            // sit at 0.42-0.76 while genuinely-different beats of the same
            // sitting top out at 0.29. The 180s gap is the sitting law's
            // own chain gap.
            var kept: [(String, Set<String>, Date?)] = []
            for (id, tokens) in described {
                let when = captureDates[id]
                let twinOf = kept.contains { other, others, otherWhen in
                    let sameSitting = when.flatMap { w in
                        otherWhen.map { abs(w.timeIntervalSince($0)) <= 180 }
                    } ?? false
                    // A DIFFERENT GROUPING IS A DIFFERENT PHOTO. The
                    // boys-only shot and the everyone shot from one
                    // doorstep session describe near-identically ("group
                    // in red scarves outside a building") — the face
                    // detector is the witness the sentences can't be: two
                    // or more faces of difference means somebody joined or
                    // left the frame, and the sitting tier stands down.
                    // Two-or-more faces of difference, or half again as
                    // many: 2-vs-3 is the parents' photo and the photo the
                    // third person joined (different pictures), while
                    // 4-vs-5 on one doorstep is the detector wobbling on a
                    // crowd. The describer breaks the tie: a real
                    // regrouping changes the people WORDS ("young men" vs
                    // "young people", "a man and woman" vs "three
                    // people"), while wobble leaves both sentences saying
                    // "a man and woman holding a small white dog".
                    let facesDiffer = faceCounts[id].flatMap { mine in
                        faceCounts[other].map { other in
                            let hi = max(mine, other), lo = min(mine, other)
                            return hi - lo >= 2
                                || (lo >= 1 && Double(hi) / Double(lo) >= 1.5)
                        }
                    } == true
                    if facesDiffer,
                       peopleSignature(descriptions[id] ?? "")
                           != peopleSignature(descriptions[other] ?? "") {
                        return false
                    }
                    let bar = sameSitting
                        && !RuleSwitches.isDisabled("editor.sittingTwins")
                        ? 0.4 : 0.8
                    return similarity(tokens, others) >= bar
                }
                if id != orderedMemberIDs.first, twinOf {
                    judgment.twinFrames.append(id)
                } else {
                    kept.append((id, tokens, when))
                }
            }
        }

        // OUTLIER TRIM. The ceiling-bug shot inside a dog day, the computer
        // classroom opening "nothing but dog": a member whose sentence
        // shares NOT ONE content noun with any sibling's is documentation
        // that wandered in. Demands four described members so a two-scene
        // post (dinner + fireworks) cannot convict its own second half, and
        // never touches the cover.
        if !RuleSwitches.isDisabled("editor.outlierFrames"),
           described.count >= 4 {
            // A shared colour is not shared meaning: the ceiling-bug shot
            // and the white dog both say "white", and that word alone must
            // not vouch documentation into somebody's day.
            let colours = Self.colourWords
            // AND ISOLATION ALONE IS NOT A VERDICT. The first cut of this
            // rule was measured killing the sea lion from a waterfront
            // walk, the glowing stage figure from a concert, and a smiling
            // baby from a city trip — every one a different BEAT of a real
            // experience, which is what a good post is made of. What
            // separates the ceiling-bug shot, the classroom page and the
            // QR-labelled box from those is that documentation SOUNDS like
            // documentation: its sentences name surfaces, equipment and
            // packaging, not moments. An isolated frame is cut only when
            // its own sentence carries that vocabulary.
            let documentation = Self.documentationVocabulary
            for (id, tokens) in described where id != orderedMemberIDs.first {
                guard !tokens.isDisjoint(with: documentation) else { continue }
                let meaningful = tokens.subtracting(colours)
                let alone = described.allSatisfy { other in
                    other.0 == id
                        || meaningful.isDisjoint(with: other.1.subtracting(colours))
                }
                if alone { judgment.outlierFrames.append(id) }
            }
        }
        // …AND THE COVER, WHEN THE REST OF THE POST AGREES WITHOUT IT. The
        // cover exemption and the four-member floor together left a lecture
        // slide LEADING a three-frame dog post: "somewhere in september"
        // opened on projected Icelandic coursework, then a terrier, then the
        // terrier's nose. Both guards exist for good reasons — a cover trim
        // reshapes the post, and a trio must not convict its own second
        // scene — so this narrower door demands what neither original case
        // could show: the documentation-smelling frame is alone AND every
        // remaining sibling shares meaning with another sibling. A
        // dinner+fireworks+slide trio still convicts nobody (dinner and
        // fireworks are strangers too); the slide over two dog frames
        // convicts, because the dogs agree.
        if !RuleSwitches.isDisabled("editor.docCoverAndTrio"),
           described.count >= 3 {
            // People words are the "white" of nouns: the slide says "a
            // person presenting" and the couch shot says "a person's arm",
            // and that shared word must not vouch coursework into a dog
            // day. Colours and people are both subtracted before meaning is
            // compared.
            let unmeaning = Self.colourWords.union(Self.peopleWords)
            let documentation = Self.documentationVocabulary
            for (id, tokens) in described {
                guard !judgment.outlierFrames.contains(id),
                      !tokens.isDisjoint(with: documentation)
                else { continue }
                let isCover = id == orderedMemberIDs.first
                // Only the two doors the original arm leaves shut.
                guard isCover || described.count == 3 else { continue }
                let meaningful = tokens.subtracting(unmeaning)
                let siblings = described.filter { $0.0 != id }
                guard siblings.count >= 2,
                      siblings.allSatisfy({
                          meaningful.isDisjoint(
                              with: $0.1.subtracting(unmeaning)
                          )
                      }),
                      siblings.allSatisfy({ sibling in
                          siblings.contains {
                              $0.0 != sibling.0
                                  && !sibling.1.subtracting(unmeaning)
                                      .isDisjoint(
                                          with: $0.1.subtracting(unmeaning)
                                      )
                          }
                      })
                else { continue }
                judgment.outlierFrames.append(id)
            }
        }

        // SCREEN SMELL. Provenance metadata misses re-saves and transfers;
        // the model does not — it writes "a screenshot of a chat" because
        // that is what the pixels are. High-precision phrasing only: the
        // word "screenshot"/"screen recording" outright, or a chat named
        // together with its furniture (bubbles, messages). A photo OF
        // someone texting at a table says neither.
        if !RuleSwitches.isDisabled("editor.screenSmell") {
            for (id, sentence) in orderedMemberIDs.compactMap({
                id -> (String, String)? in
                descriptions[id].map { (id, $0.lowercased()) }
            }) {
                // App chrome burned into pixels is the same conviction from
                // the other side: a Reels music sticker, a Snapchat caption
                // bar with a username, branded subtitles. The describer
                // transcribes them faithfully — the audited feed carried
                // "Beat it / Michael Ja…" in a zoo post and "Sveinar" across
                // a party photo. An app's bare NAME is not enough: the first
                // cut of this arm trimmed footballers whose kits carry
                // "TikTok" sponsorship from a real stadium afternoon. Chrome
                // is FURNITURE (sticker, caption bar, username, watermark) —
                // only the furniture words convict, and both audited defects
                // already say them.
                let says = sentence.contains("screenshot")
                    || sentence.contains("screen recording")
                    || sentence.contains("screen capture")
                    || sentence.contains("music sticker")
                    || sentence.contains("caption bar")
                    || sentence.contains("username")
                    || sentence.contains("watermark")
                    || sentence.contains("burned-in")
                    || sentence.contains("subtitle")
                    // A filter's TEXT BAND is chrome by the same rule as the
                    // caption bar: "a Snapchat filter overlay reading
                    // 'Exposed'" and "a filter text overlay reading 'Vakna
                    // eyþór'" are a sender's typed words burned into pixels,
                    // and both rode a formal evening they never attended. An
                    // overlay is the furniture word — a dog-ears filter with
                    // no text band says neither.
                    || sentence.contains("filter overlay")
                    || sentence.contains("text overlay")
                    || sentence.contains("overlay reading")
                    || (sentence.contains("chat")
                        && (sentence.contains("bubble")
                            || sentence.contains("message")))
                if says { judgment.screenSmellFrames.append(id) }
            }
        }

        // WHOLE-FRAME BLUR, CONVICTED ONLY ON DOUBLE EVIDENCE. The first
        // cut of this arm trimmed 83 frames and the eyes found half of
        // them readable — a laughing baby, a concert crowd, a classroom —
        // because the describer reaches for "blurry" at the smallest
        // softness. So a trim needs the sentence to open on blur AND to
        // say the frame shows nothing: "indistinct", "impossible to
        // identify", "abstract", "no recognizable". "A blurry photo of a
        // young child, mouth open" stays; "Two blurred figures … with
        // indistinct background details" goes. Bokeh ("in focus",
        // late-sentence "blurred background") never convicts.
        if !RuleSwitches.isDisabled("editor.blurFrames") {
            for id in orderedMemberIDs {
                guard let sentence = descriptions[id],
                      isWholeFrameBlur(sentence),
                      saysNothingIsReadable(sentence)
                else { continue }
                judgment.blurFrames.append(id)
            }
        }

        // GROUNDING. "stetson, unmistakably" over Stanford scarves: the
        // model hallucinated a proper noun and the caption asserted it with
        // confidence. A capitalised headline word (not sentence-initial)
        // must appear in SOME evidence — a member description, a label, a
        // place fact — or the caption re-derives. Common words pass freely;
        // only name-shaped tokens are held to it.
        if !RuleSwitches.isDisabled("editor.groundedNames"),
           let headline, !described.isEmpty {
            let evidence = described.reduce(into: groundedVocabulary) {
                $0.formUnion($1.1)
            }
            let words = headline.split(separator: " ")
            for (index, word) in words.enumerated() {
                let trimmed = word.trimmingCharacters(
                    in: CharacterSet.alphanumerics.inverted
                )
                guard trimmed.count >= 4,
                      let first = trimmed.first, first.isUppercase,
                      index > 0 || words.count == 1
                else { continue }
                if !evidence.contains(folded(trimmed)) {
                    judgment.ungroundedNouns.append(trimmed)
                }
            }
        }
        return judgment
    }
}
