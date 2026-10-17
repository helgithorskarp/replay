import Foundation

/// Turns one sentence written from the pixels into ONE FACT the caption
/// engine may speak. It never returns a sentence.
///
/// The division of labour this enforces is the whole point, and it is a
/// measured one rather than a preference. Asked to write the caption itself,
/// the same vision model produced 147 outputs of which 17 echoed a line from
/// the prompt's own example and the single most common answer, eleven times,
/// was the style instruction read back: *"a little funny, never sentimental,
/// never corporate."* Asked to describe, it named an eruption glow, a Meta
/// sign, a U20 trophy and a book title, and contradicted no independent
/// signal on 160 checkable claims.
///
/// So the describer reports and this reads. What comes out is a short noun
/// phrase — "white tiger", "bowling alley", "christmas tree" — which enters
/// the pipeline through the same door a Vision label does. It reached the
/// CAPTION until 0821; the caption is a place and a date now, and this is
/// read by the editor's arms, the junk walls and the verdict instead. Every
/// guard that stands in front of a Vision label stands in front of this one.
///
/// WHY A PARSER AND NOT THE MODEL. The subject of an English sentence is at
/// its front, and a describer prompted for one plain sentence puts it there
/// every time. Measured over 669 descriptions of the delivered feed: a
/// subject was found on 93%, in 294 distinct words. Vision's entire speakable
/// vocabulary is 70 words and reaches 23% of the posts that say nothing. The
/// gap is not model capability, it is that "people, adult, outdoor, clothing"
/// is what a classifier trained on categories can say about a life.
public enum SceneDescriptionReader {
    /// What a noun IS to the sentence it came out of.
    ///
    /// THE BUG THIS FIXES, in one caption: a graduation ceremony shipped as
    /// *"stopped for the flags"*. Nothing about that sentence is factually
    /// wrong — there were flags — and it is still the worst caption in the
    /// feed, because "stopped for the X" claims the flags were the point. The
    /// reader below already falls through from people to what is behind them
    /// (":74, deliberately), and then throws away the fact that it fell
    /// through. Downstream, `M2Captions` speaks the backdrop in the SUBJECT
    /// register — "look at the", "the X got its photo taken", "stopped for
    /// the" — because a flat ranked list of nouns is all it ever receives.
    ///
    /// The 111-rewrite study's worse-than-a-date cases concentrate here. The
    /// fix is not to say less; it is to say it in the right grammar.
    ///
    /// NOTE WHAT THIS IS NOT: a face gate. "look at the newborn baby" is a
    /// subject and stays a subject. The role is a property of the sentence, not
    /// of who is in the frame.
    public enum Role: String, Codable, Hashable, Sendable {
        /// The grammatical subject: what the photograph is OF.
        case subject
        /// What the people are holding, wearing, or with — the Pogba shirt,
        /// the santa hat, the trophy. Theirs, but not them.
        case companion
        /// Where they were standing: the room, the flags, the stone building.
        case setting
    }

    /// A noun the sentence offers, and what it was doing in it.
    public struct Reading: Hashable, Sendable {
        public var phrase: String
        public var role: Role
        /// The sentence itself said this thing was at the edge of the frame —
        /// "visible", "nearby", "overhead". Still a fact about the day, still
        /// usable as a trailing detail; never the noun a caption leads with.
        /// See `positionalQualifiers`.
        public var isIncidental: Bool

        public init(
            phrase: String,
            role: Role,
            isIncidental: Bool = false
        ) {
            self.phrase = phrase
            self.role = role
            self.isIncidental = isIncidental
        }
    }

    /// Furniture and rooms: the class of noun that, when it is the best thing a
    /// sentence about PEOPLE can offer, means the sentence had nothing.
    ///
    /// Narrower than `scenery` on purpose. A stone building, a bridge and a
    /// set of flags are all settings worth naming — "posed in front of the
    /// stone arches" is a real caption. A couch is not: a photograph of people
    /// on a couch is not about the couch, and no register makes it about the
    /// couch honestly. Those posts should say the date and RAISE THEIR HAND —
    /// the refusal is a signal, not just a silence.
    static let furniture: Set<String> = [
        "room", "table", "couch", "sofa", "chair", "chairs", "bench",
        "blanket", "pillow", "cushion", "carpet", "rug", "boxes", "box",
        "counter", "countertop", "shelf", "shelves", "curtain", "curtains",
        "door", "doorway", "wall", "floor", "ceiling", "kitchen", "bathroom",
        "bedroom", "hallway", "space", "surroundings", "environment",
        "place", "location", "area", "surface", "background",
        // The devices are furniture too. Half the photographs of anyone's
        // life have a phone in someone's hand or a television behind them,
        // and "the phone made an appearance" shipped over a woman on a couch
        // with her white dog — the describer had named the dog, the woman
        // and the phone, and the phone won. The same argument as the couch:
        // no register makes a photograph of people about the phone honestly.
        "phone", "phones", "smartphone", "cellphone", "screen", "television",
        "tv", "monitor", "laptop", "computer", "tablet", "remote", "cord",
        "cable", "charger", "headphones", "earbuds",
        // Bathroom fixtures: a mirror selfie shipped headlined "the paper
        // towel, right there" — the dispenser in the corner won over the
        // person in the mirror.
        "towel", "towels", "dispenser", "sink", "faucet", "tap", "toilet",
        "urinal", "dryer", "mirror", "mirrors", "soap",
        // Storage is furniture at its most literal, and it was missing: "the
        // child and the wooden cabinet" gave a display case co-billing with
        // the boy at the table in front of it.
        "cabinet", "cabinets", "cupboard", "cupboards", "sideboard",
        "dresser", "wardrobe", "drawer", "drawers", "bookcase", "bookshelf"
    ]
    /// A marking on a thing is not the thing. The describer saw "seven young
    /// people wearing matching scarves with a 'S' logo" and the noun that
    /// reached the caption was `logo` — "just the logo, really", over nine
    /// people on the steps. These heads never become readings; the sentence's
    /// real nouns (the people, the scarves) are always standing right there.
    /// Recognised names are untouched — "Meta" arrives via `properNouns`,
    /// never as one of these generic heads.
    static let graphicMarks: Set<String> = [
        "logo", "lettering", "text", "watermark", "emblem", "insignia",
        "typography", "font", "label", "symbol", "graphic", "print",
        // A sign is what writing sits on, not a thing worth headlining:
        // "the sign, seen here" shipped over a graduation because the
        // describer called the diploma a sign — the sentence's real nouns
        // (the people, the staircase) are always standing right there.
        "sign", "signs", "signage", "banner", "poster", "plaque",
        // And the writing itself, in any script: a ferry wearing "Chinese
        // characters" headlined as "the chinese".
        "characters", "character", "writing", "letters", "script",
        "inscription"
    ]
    /// Openings the prompt asks for and does not reliably get. `tidy` in the
    /// describer strips most of these; this repeats the work because a
    /// description can also arrive from a persisted index written by an older
    /// build, and a preamble left in place turns "the image shows a lizard"
    /// into the subject "image".
    private static let preambles = [
        "the image shows", "this image shows", "the photo shows",
        "this photo shows", "the image depicts", "this image depicts",
        "in this image,", "in the image,", "in this photo,", "in the photo,",
        "the image features", "this image features", "the image captures",
        "this appears to be", "the image is", "this is an image of",
        "this is a photo of", "a close-up of", "a close up of",
        "a nighttime scene of", "a scene of", "an aerial view of",
        "a view of",
        // The 4B answering with the prompt's own field label on the front:
        // `DESCRIPTION: A Subaru with California license plate...`. Harmless
        // while punctuation was being thrown away — it was one more word in
        // the middle of a phrase — and a one-word clause ready to headline
        // the moment the colon became a boundary.
        "description:"
    ]

    /// A COMMA IS A WALL, and until 0813 this reader walked through it.
    ///
    /// The first post of his 0813 feed said *"just the night all, really"*.
    /// The sentence under it was `teenagers pose outdoors at night, all
    /// wearing red and white scarves with "S" logo` — nine of them on the
    /// steps, matching scarves, a logo. The reader tokenised the sentence by
    /// throwing every non-letter away, so "night" (the end of one clause) and
    /// "all" (the start of the next) became adjacent words and `headPhrase`
    /// glued them into a two-word noun. No grammar of English allows that
    /// phrase; the punctuation that forbade it had already been deleted.
    ///
    /// Six of the 55 described frames in his library carried a phrase that
    /// spanned a comma — "black both", "trafford premier", "night all",
    /// "stadium 2025", "underwear flexing", "camera both". Not one names a
    /// thing, and "trafford premier" was Old Trafford being corrupted by the
    /// next clause. So punctuation is not discarded: it is replaced by a token
    /// no describer sentence can contain, which every phrase-builder stops at
    /// exactly as it stops at a preposition.
    static let clauseMark = "\u{00B6}"
    private static let clauseMarkCharacter: Character = "\u{00B6}"
    /// What ends a clause. The hyphen is deliberately absent — it is inside
    /// words the reader must keep whole ("close-up", "red-tiled").
    private static let clauseEnders: Set<Character> = [
        ",", ";", ":", ".", "!", "?", "\u{2014}", "\u{2013}"
    ]

    /// Punctuation in, boundary tokens out. Runs after preamble stripping,
    /// because the preambles are matched with their own commas in place
    /// ("in this image,").
    private static func markingClauses(_ text: String) -> String {
        guard !RuleSwitches.isDisabled("reader.commaBoundary") else {
            return text
        }
        var out = ""
        out.reserveCapacity(text.count + 8)
        for character in text {
            if clauseEnders.contains(character) {
                out += " \(clauseMark) "
            } else {
                out.append(character)
            }
        }
        return out
    }

    /// The one tokeniser. Letters, digits, hyphens — and the clause mark,
    /// which has to survive the split to be worth inserting.
    private static func tokens(_ text: Substring) -> [String] {
        text.split(whereSeparator: {
            !$0.isLetter && !$0.isNumber && $0 != "-"
                && $0 != clauseMarkCharacter
        }).map(String.init)
    }

    /// Words that say a thing was AT THE EDGE OF THE FRAME rather than in it.
    ///
    /// These sat in `adjectives` and nowhere else, which meant the reader's
    /// only response to them was to delete them — so `a woman on a couch with
    /// a dog nearby` shipped the solo-hero caption *"the dog, seen here"* over
    /// a frame whose own Vision labels contain no animal at all. The one word
    /// in the sentence that said "this is not what the photo is about" was the
    /// word thrown away.
    ///
    /// They still strip (the head of the phrase is the noun, not the
    /// qualifier). What changes is that the noun they qualified is remembered
    /// as incidental: available to a subhead detail, never the lead.
    static let positionalQualifiers: Set<String> = [
        "visible", "nearby", "overhead", "present", "apparent",
        // Distance is position wearing an adjective: "distant mountains"
        // carries its own admission that the thing is at the edge of the
        // scene, and "the distant mountains, right there" headlined a
        // photograph of a boy at a railing.
        "distant", "faraway"
    ]

    /// A clause that ends in one of these placed everything it listed behind
    /// the people: "with buildings and palm trees in the background" is not
    /// possession, however the preposition reads. The marker distributes over
    /// the whole conjunction — the describer writes it once, after the last
    /// noun, and a per-phrase scan stops at "and" long before reaching it.
    /// "What the buildings looked like" shipped over a couple posing on a
    /// street because "with" filed the backdrop as something they had.
    static let backdropMarks: Set<String> = [
        "background", "backdrop", "distance", "behind", "horizon"
    ]

    /// Where the grammatical subject ends.
    private static let verbs: Set<String> = [
        "is", "are", "was", "were", "sits", "sitting", "sit", "stands",
        "standing", "stand", "poses", "posing", "pose", "walks", "walking",
        "walk", "holds", "holding", "hold", "lies", "lying", "lie", "rests",
        "resting", "rest", "plays", "playing", "play", "performs",
        "performing", "perform", "climbs", "climbing", "climb", "rides",
        "riding", "ride", "hangs", "hanging", "hang", "looks", "looking",
        "look", "wears", "wearing", "wear", "appears", "appearing",
        "gathers", "gathered", "gather", "swims", "swimming", "swim", "runs",
        "running", "run", "leans", "leaning", "smiles", "smiling", "takes",
        "taking", "peeks", "peeking", "sleeps", "sleeping", "filled", "set",
        // Quote-introducing verbs. "a banner that reads JALFESTE..." must
        // end the phrase at the verb or the quoted OCR becomes the head.
        "reads", "read", "reading", "says", "say", "saying", "displays",
        "display", "displaying", "written", "writes", "spelling", "spells"
    ]

    /// Cuts the subject phrase short. Without it "a small white dog with long
    /// fur is lying on a couch" resolves to "long fur" — the head of the
    /// modifier rather than the head of the subject. That single rule was
    /// worth 40 of 669 descriptions on the measured roll.
    private static let cuts: Set<String> = [
        "with", "wearing", "holding", "carrying", "featuring", "showing",
        "containing", "including", "against", "beside", "near", "inside",
        "outside", "under", "over", "through", "into",
        // Subordinating conjunctions. "with a baby, while a man is pushing a
        // stroller" read straight through the comma and shipped "with the
        // baby while, of course" — a clause boundary ends the phrase exactly
        // as a preposition does.
        "while", "during", "when", "whereas", "although", "though",
        "because", "unless", "until", "after", "before", "as", "if"
    ]

    /// People. Deliberately rejected as the SUBJECT of a caption, for the
    /// same reason `speakableLabels` has no word for them: "two people" is
    /// what the classifier already says on 72 of the 102 silent posts, and
    /// saying it in better English does not make it worth reading. When the
    /// subject is people the reader falls through to WHERE they are and WHAT
    /// they are with, which is the part that is only true of that day.
    ///
    /// `baby`, `child` and `kids` are NOT here: they are the one class of
    /// person word the owner's own good captions use ("nothing but kids").
    private static let people: Set<String> = [
        "person", "people", "man", "woman", "men", "women", "boy", "girl",
        "boys", "girls", "group", "couple", "family", "someone", "individual",
        "individuals", "teen", "teenager", "teenagers", "guy", "lady",
        "crowd", "figure", "figures", "adult", "adults", "friend", "friends"
    ]

    /// The describer talking about the photograph rather than the day.
    private static let meta: Set<String> = [
        "image", "photo", "picture", "scene", "view", "closeup", "close-up",
        "shot", "background", "foreground", "camera", "selfie", "pose"
    ]

    /// True of the frame, useless as its name. A caption that says "long fur"
    /// or "a red shirt" or "a sunny day" has named a property, not a thing;
    /// this is the same class the `art` tombstone in `M2Captions` records —
    /// furniture of the picture rather than the reason it was taken.
    private static let attributes: Set<String> = [
        "fur", "hair", "eyes", "eye", "nose", "mouth", "face", "head", "hand",
        "hands", "arm", "arms", "leg", "legs", "skin", "smile", "expression",
        "collar", "leash", "shirt", "t-shirt", "tshirt", "jacket", "coat",
        "hoodie", "sweater", "sweatshirt", "jeans", "trousers", "pants",
        "dress", "shorts", "hat", "cap", "helmet", "glasses", "sunglasses",
        "scarf", "tie", "suit", "uniform", "jersey", "outfit", "clothing",
        "winter", "summer", "spring", "autumn", "fall", "season",
        "clothes", "attire", "sportswear", "garment", "sneakers", "shoes",
        "boots", "socks", "gloves", "earphones", "headphones", "watch",
        "sky", "day", "night", "morning", "evening", "afternoon",
        "light", "lighting", "sunlight", "shadow", "shadows", "colour",
        "color", "colors", "colours", "distance", "them", "it", "him", "her",
        "us", "wall", "walls", "window", "windows", "floor", "ceiling",
        "ground", "air", "weather", "sun", "clouds", "cloud", "atmosphere",
        "room", "surface", "side", "area", "setting", "top", "bottom",
        "left", "right", "middle", "front", "back", "corner", "edge"
    ]

    private static let articles: Set<String> = [
        "a", "an", "the", "this", "that", "some", "its", "his", "her",
        "their", "one", "two", "three", "four", "five", "six", "seven",
        "eight", "nine", "ten", "several", "many", "few", "another"
    ]
    /// The determiners only — the words that carry NO information at all about
    /// what the thing is, as opposed to the counts and quantifiers above.
    ///
    /// The distinction matters in exactly one place: `nounPhrase` skips these
    /// so a three-word phrase can reach its head noun. Skipping the numerals
    /// too changed "two ice cream cones" into "cream cones", which is the
    /// wrong two of its three words.
    private static let determiners: Set<String> = [
        "a", "an", "the", "this", "that", "its", "his", "her", "their"
    ]

    /// Size words carry no information about what the thing IS, so they are
    /// dropped from the two-word phrase; colours are kept, because "white
    /// tiger" and "white dog" are how a person would say it.
    private static let sizes: Set<String> = [
        "large", "small", "big", "little", "tall", "short", "long", "wide",
        "huge", "tiny", "young", "old"
    ]

    /// Prepositions that introduce WHAT SOMEONE IS DOING OR STANDING BEFORE,
    /// read before the ones that introduce the room they are in.
    ///
    /// Order is the whole fix here. Scanning left to right took the first
    /// prepositional object in the sentence, and English puts the setting
    /// first: "three people pose for a photo in front of a cabin surrounded
    /// by trees" came out as "trees", "a man is taking a selfie outdoors with
    /// trees and a bench in the background" came out as "trees", and a photo
    /// of a man and a baby at a table came out as "the table". The thing a
    /// caption should name is what the people are in front of, holding or
    /// wearing — not the furniture behind them.
    private static let strongPrepositions = [
        "in front of", "next to", "holding", "wearing", "with"
    ]
    /// Of the strong prepositions, the ones that introduce something the
    /// people HAVE rather than somewhere they ARE. Read order is unchanged —
    /// this only decides which register may speak the noun afterwards: "still
    /// wearing the santa hat" for these, "posed in front of the cabin" for
    /// `in front of` and `next to`.
    private static let possessivePrepositions: Set<String> = [
        "holding", "wearing", "with"
    ]
    private static let weakPrepositions = [
        "in", "at", "on", "near", "inside", "outside", "under", "over",
        "through", "beside", "into"
    ]

    /// Words that are not the name of a thing, in the head position.
    ///
    /// The candidate list is built by cutting at word boundaries, so a phrase
    /// can end on its adjective when the sentence continues past the cut:
    /// "a historic European town" became "the historic", "flying hot air
    /// balloons" became "the flying hot". A caption reading "look at the
    /// historic" is a bug the reader can see.
    /// Words that may never be spoken as the head of a phrase, and never
    /// spend a phrase slot on the way to one. Every entry here has shipped
    /// (or would ship) as a headline noun on a real feed: "all of us by the
    /// what" came from "in WHAT appears to be...", "with the done, of
    /// course" from a shirt whose printed text the describer quoted. The
    /// grammar words are interrogatives, relative and indefinite pronouns;
    /// the rest are irregular participles a suffix test cannot catch.
    private static let unspeakableHeads: Set<String> = [
        "what", "which", "who", "whom", "whose", "where", "when", "why",
        "how", "that", "this", "these", "those", "it", "they", "them",
        "something", "someone", "somebody", "somewhere", "anything",
        "anyone", "anywhere", "everything", "everyone", "nothing",
        "done", "gone", "been", "made", "seen", "worn", "held", "left",
        "shown", "given", "taken", "drawn", "thrown", "put", "set"
    ]

    private static let adjectives: Set<String> = [
        "historic", "flying", "hot", "cold", "colorful", "colourful",
        "illuminated", "wrapped", "decorated", "modern", "ornate",
        "glittering", "blurry", "prominent", "various", "matching",
        "distinctive", "beautiful", "scenic", "traditional", "vintage",
        "wooden", "metal", "metallic", "plastic", "concrete", "glass",
        "red", "blue", "green", "yellow", "white", "black", "gray", "grey",
        "brown", "orange", "purple", "pink", "golden", "silver", "dark",
        "light", "bright", "clear", "open", "closed", "empty", "full",
        "several", "some", "many", "other", "another", "same", "different",
        "outdoor", "indoor", "upper", "lower", "central", "main",
        "striped", "plaid", "floral", "patterned", "checkered", "spotted",
        "fluffy", "curly", "shiny", "rusty", "worn", "casual", "formal",
        // Predicate adjectives the describer parks AFTER the noun: "with a
        // distant ship visible", "a police car visible in the background".
        // Without them the head of the phrase is the modifier and the feed
        // ships "the ship visible came too".
        "visible", "nearby", "overhead", "present", "apparent",
        // Participles the sentence cut left stranded as heads: "about the
        // dimly lit" shipped once.
        "lit", "unlit", "sunlit", "backlit", "framed", "parked", "seated",
        // Predicatives the VLM parks after its noun: "his expression
        // neutral", "curtains partially drawn", "the door ajar".
        "neutral", "bare", "plain", "ajar", "still", "alone",
        // Light words the clause wall stranded on their own. "both in dim,
        // indoor lighting" used to reach through the comma to "lighting";
        // with the wall in place the fragment is the single word "dim", and
        // it became the leading reading of that frame. "The dim" is not a
        // thing anyone photographed.
        "dim", "dimly", "deep"
    ]

    /// Furniture, rooms and scenery. Not banned — a couch really is the
    /// subject of some photographs — but ranked BELOW anything else the
    /// sentence offers, because as a prepositional object it is almost always
    /// what happens to be behind the person.
    private static let scenery: Set<String> = [
        "room", "table", "couch", "sofa", "chair", "chairs", "bench",
        "blanket", "pillow", "cushion", "carpet", "rug", "boxes", "box",
        "trees", "tree", "grass", "bush", "bushes", "sidewalk", "pavement",
        "street", "road", "path", "pathway", "space", "event", "building",
        "buildings", "house", "kitchen", "bathroom", "bedroom", "hallway",
        "counter", "countertop", "shelf", "shelves", "curtain", "curtains",
        "door", "doorway", "fence", "lawn", "yard", "garden", "parking",
        "backdrop", "banner", "banners", "sign", "signs", "poster", "wall",
        "event", "convention", "gathering", "occasion", "venue", "place",
        "location", "surroundings", "environment"
    ]

    /// The thing this photograph is of, in at most two words, or `nil`.
    ///
    /// `nil` is the common and correct answer for a description that is
    /// entirely about people and their clothes, and callers must treat it as
    /// "no subject", never as an error.
    public static func subject(of description: String) -> String? {
        readings(of: description).first(where: { !$0.isIncidental })?.phrase
    }

    /// The best noun this sentence offers that the feed has not just used.
    ///
    /// Spacing must never buy variety with accuracy. The first build did:
    /// with "baby" spoken four posts earlier, a photograph of a man and a
    /// baby at a table came out as "the table got its photo taken", and a
    /// sleeping dog came out as "the gray couch". So the preference is
    /// ordered — an unused real subject, then a REPEATED real subject, and
    /// only then the furniture. Saying "baby" twice in a feed is a smaller
    /// failure than calling a photograph of a baby a table.
    public static func subject(
        of description: String,
        avoiding: Set<String>
    ) -> String? {
        let all = readings(of: description)
            .filter { !$0.isIncidental }
            .map(\.phrase)
        let solid = all.filter { !isScenery($0) }
        return solid.first(where: { !avoiding.contains($0) })
            ?? solid.first
            ?? all.first(where: { !avoiding.contains($0) })
            ?? all.first
    }

    static func isScenery(_ phrase: String) -> Bool {
        guard let head = phrase.split(separator: " ").last.map(String.init)
        else { return false }
        return scenery.contains(head) || scenery.contains(singular(head))
    }

    /// Crude but sufficient: the stoplists are written in the singular and
    /// the describer writes both. "uniform" was blocked and "uniforms" was
    /// not, so a photograph of Old Trafford came out as "the red uniforms".
    static func singular(_ word: String) -> String {
        if word.hasSuffix("ies"), word.count > 4 {
            return String(word.dropLast(3)) + "y"
        }
        if word.hasSuffix("ves"), word.count > 4 {
            return String(word.dropLast(3)) + "f"
        }
        if word.hasSuffix("es"), word.count > 3,
           word.hasSuffix("ches") || word.hasSuffix("shes")
            || word.hasSuffix("sses") || word.hasSuffix("xes") {
            return String(word.dropLast(2))
        }
        if word.hasSuffix("s"), !word.hasSuffix("ss"), word.count > 3 {
            return String(word.dropLast())
        }
        return word
    }

    /// Everything nameable in the sentence, best first.
    ///
    /// A feed needs this, not just the head noun. The owner's roll opens 23
    /// posts on the same white maltese, so a writer that can only say the
    /// grammatical subject says "white dog" twenty times — measured, the
    /// first build of the describer branch produced six verbatim copies of
    /// "the white dog, front and centre" and twenty posts sharing a headline.
    /// The rest of the sentence is where those posts differ: a santa hat, a
    /// gray blanket, a dog bed, a person's lap. The queue-aware pass asks for
    /// a noun no recent post used, and that is what makes twenty dog posts
    /// read as twenty different afternoons rather than one repeated.
    public static func subjects(of description: String) -> [String] {
        readings(of: description).map(\.phrase)
    }

    /// True when the sentence is about PEOPLE and the nouns below are what the
    /// reader fell through to.
    ///
    /// Read straight off the grammatical subject rather than off the face
    /// count: a photograph can hold six faces and still be a sentence about a
    /// trophy, and the register a caption should use is a property of the
    /// sentence.
    public static func peopleAreSubject(of description: String) -> Bool {
        let words = subjectRegion(of: description)
        return words.contains { people.contains($0) || people.contains(singular($0)) }
    }

    /// Every nameable thing in the sentence, best first, each carrying what it
    /// was doing there. `subjects(of:)` is this with the roles thrown away, and
    /// the order is identical — the roles are added information, never a
    /// re-ranking.
    /// A LOOPING MODEL IS NOT A WITNESS. The 4B, rarely, degenerates into a
    /// repetition loop mid-sentence — "Sheepaepaepaepaep…" persisted as a
    /// description on 0809 and the writer riffed "sheep poop" off it onto
    /// the top of his feed. Three symptoms, any one damning: a single
    /// implausibly long "word", one word marching down the sentence, or a
    /// short character cycle stuttered many times in a row. Checked at the
    /// describer before a sentence persists AND here before one is read, so
    /// a loop already sitting in an index cannot keep speaking.
    public static func looksDegenerate(_ text: String) -> Bool {
        let words = text.split(separator: " ")
        if words.contains(where: { $0.count > 26 }) { return true }
        var run = 1
        for (a, b) in zip(words, words.dropFirst()) {
            run = a.lowercased() == b.lowercased() ? run + 1 : 1
            if run >= 4 { return true }
        }
        // A cycle of 2–6 characters repeated five-plus times back to back
        // ("aepaepaepaepaep"). Inside a purely periodic region every block
        // equals the next whatever the phase, so one aligned scan per
        // period is enough.
        let chars = Array(text)
        for period in 2...8 where chars.count >= period * 5 {
            var cycles = 1
            var index = period
            while index + period <= chars.count {
                if Array(chars[index..<index + period])
                    == Array(chars[(index - period)..<index]) {
                    cycles += 1
                    if cycles >= 5 { return true }
                } else {
                    cycles = 1
                }
                index += period
            }
        }
        return false
    }

    public static func readings(of description: String) -> [Reading] {
        guard !looksDegenerate(description) else { return [] }
        var out: [Reading] = []
        var seen: Set<String> = []
        // Read text and proper nouns first. These are the only tokens in the
        // whole pipeline that name a thing only THAT day had — a sign, a
        // trophy, a band, a street — and lowercasing the sentence to parse it
        // was throwing them away. Measured over the delivered feed the
        // describer read a proper noun or a piece of visible text on 38 of
        // 669 frames, including the one photograph in this feed that is
        // literally a Meta sign and shipped captioned "this one got starred".
        for name in properNouns(in: description) {
            let head = name.split(separator: " ").last.map(String.init) ?? name
            guard seen.insert(head.lowercased()).inserted else { continue }
            // A name the model produced because it RECOGNISED the thing — Meta,
            // Big Ben, England U20 — is what the photograph is of, whatever
            // grammatical slot it landed in.
            out.append(Reading(phrase: name, role: .subject))
        }
        var plain: [Reading] = []
        var demoted: [Reading] = []
        // The third tier, below even the furniture: what the sentence put at
        // the edge of the frame. See `positionalQualifiers`.
        var incidental: [Reading] = []
        let demotePositional =
            !RuleSwitches.isDisabled("reader.positionalDemotion")
        for (candidate, role, positional) in rawSubjects(of: description) {
            let head = candidate.split(separator: " ").last.map(String.init)
                ?? candidate
            // A marking is not a subject — see `graphicMarks`.
            if graphicMarks.contains(head) || graphicMarks.contains(singular(head)) {
                continue
            }
            // Two phrases sharing a head noun are the same thing said twice
            // ("white dog", "small dog"); keep the first.
            guard seen.insert(head).inserted else { continue }
            // The same thing said shorter, immediately after its own phrase:
            // "white dog" then "dog". One subject can own twenty posts on
            // this roll and the branch that speaks it knows twelve sentences,
            // so a second legal wording of the RIGHT noun is what the
            // queue-aware pass should reach for before it reaches for a
            // different noun -- and long before it reaches for the couch.
            let edge = positional && demotePositional
            var forms = [
                Reading(phrase: candidate, role: role, isIncidental: edge)
            ]
            // Three, not four: the shortest and most common subject on this
            // roll is "dog".
            if candidate.contains(" "), head.count >= 3 {
                forms.append(
                    Reading(phrase: head, role: role, isIncidental: edge)
                )
            }
            if edge {
                incidental += forms
            } else if isScenery(candidate) {
                demoted += forms
            } else {
                plain += forms
            }
        }
        out += plain
        out += demoted
        out += incidental
        return Array(out.prefix(8))
    }

    /// Text the model reports SEEING, and names it capitalises mid-sentence.
    ///
    /// Two forms, both taken from the original casing:
    ///   * quoted — `a sign that reads "MagicMasters.pr"`, `the words
    ///     "BOGGAN BANGER"`, `a banner that reads "JÄLFESTE DISKFLOKKUR"`
    ///   * capitalised runs away from the sentence start — `Meta 1 Hacker
    ///     Way`, `Big Ben`, `the England U20 World Cup`, `a Tesla concept car`
    ///
    /// The prompt forbids guessing names and the pilot found none: every
    /// proper noun it produced was a brand, a landmark or read text, and the
    /// four riskiest were checked against GPS the model never saw and were
    /// right. That is the evidence this rests on, and it is thinner than the
    /// evidence behind a Vision label — which is why nothing built from one
    /// has ever been allowed to speak without corroboration, and why, after
    /// 0821, none of it reaches the reader's words at all.
    static func properNouns(in description: String) -> [String] {
        var out: [String] = []
        // QUOTED TEXT IS NOT READ. It was, and it shipped a lie.
        //
        // The describer reports text it sees in the frame, and on a photograph
        // of three men in front of an Icelandic political party's banner
        // (SJÁLFSTÆÐISFLOKKURINN) it reported `a banner that reads "JÄLFESTE
        // DISKFLOKKUR"`. The caption became "the jälfeste diskflokkur, front
        // and centre" -- confident, specific, and a word that does not exist.
        // It read "I AM MUSIC" off a concert banner correctly in the same
        // pass, so the failure is not systematic; it is unpredictable, and
        // caption truth is not a thing to spend on an average.
        //
        // What survives is the model's WORLD KNOWLEDGE -- names it
        // capitalises because it recognises the thing, not because it is
        // spelling out pixels: Meta, Big Ben, Tesla, England U20. Those are
        // the ones the pilot corroborated against GPS the model never saw,
        // four for four. To reinstate read text, corroborate it: Vision's
        // `RecognizeTextRequest` is not run anywhere in this repo and would
        // give an independent second reading of the same pixels.
        let quotesAreEvidence = false
        if quotesAreEvidence {
        var quoted = false
        var current = ""
        for character in description {
            if character == "\"" || character == "\u{201C}" || character == "\u{201D}" {
                if quoted {
                    let trimmed = current.trimmingCharacters(in: .whitespaces)
                    if trimmed.count >= 3, trimmed.count <= 28,
                       trimmed.contains(where: \.isLetter) {
                        out.append(trimmed.lowercased())
                    }
                    current = ""
                }
                quoted.toggle()
                continue
            }
            if quoted { current.append(character) }
        }
        }
        // Capitalised runs, skipping the first word of each sentence.
        let words = description.split(separator: " ").map(String.init)
        var run: [String] = []
        var atSentenceStart = true
        for word in words {
            let bare = word.trimmingCharacters(
                in: CharacterSet(charactersIn: ".,;:\"'()")
            )
            let isCapitalised = bare.first.map { $0.isUppercase } ?? false
                || (bare.allSatisfy { $0.isUppercase || $0.isNumber } && bare.count > 1)
            // A NAME ENDS WHERE ITS CLAUSE DOES. "Players face off at Old
            // Trafford, Premier League banner displayed" ran the capitalised
            // run straight through the comma and named the ground "old
            // trafford premier league". The comma is trimmed off the token to
            // test its capitalisation, so it has to be read before it is lost.
            let endsClause = !RuleSwitches.isDisabled("reader.commaBoundary")
                && word.trimmingCharacters(
                    in: CharacterSet(charactersIn: "\"'()\u{201C}\u{201D}")
                ).last.map { clauseEnders.contains($0) } == true
            if isCapitalised, !atSentenceStart, bare.count >= 2,
               !properNounStopwords.contains(bare.lowercased()) {
                run.append(bare)
                if endsClause, let name = properNoun(run) {
                    out.append(name)
                    run = []
                } else if endsClause {
                    run = []
                }
            } else if !run.isEmpty {
                if let name = properNoun(run) { out.append(name) }
                run = []
            }
            atSentenceStart = word.hasSuffix(".") || word.hasSuffix("!")
                || word.hasSuffix("?")
        }
        if !run.isEmpty, let name = properNoun(run) { out.append(name) }
        return out
    }

    /// A capitalised run is only a name if it still reads as one after the
    /// stopwords around it are gone.
    ///
    /// "I AM MUSIC" on a concert banner became the run `["AM", "MUSIC"]` --
    /// the `i` is a stopword because the pronoun is capitalised in ordinary
    /// English -- and the feed shipped "there is an am music in this one". A
    /// name that begins with a two-letter fragment is the residue of a
    /// filtered word, not a name.
    private static func properNoun(_ run: [String]) -> String? {
        guard let first = run.first else { return nil }
        if run.count == 1, first.count < 4 { return nil }
        if first.count < 3 { return nil }
        // ALL CAPS is the model spelling out pixels, not recognising a thing:
        // it is how "JÄLFESTE DISKFLOKKUR" (a misread of an Icelandic party
        // banner) and "AM MUSIC" reached headlines. Title case is the model
        // naming something it knows -- Meta, Big Ben, England U20 -- which is
        // the class the pilot corroborated against GPS four times for four.
        if run.allSatisfy({ token in
            token.allSatisfy { !$0.isLetter || $0.isUppercase }
        }) { return nil }
        let name = run.joined(separator: " ").lowercased()
        guard name.count >= 3, name.count <= 28 else { return nil }
        return name
    }

    /// Capitalised words that are not names: nationalities and weekday/month
    /// words the model capitalises out of habit, plus "I".
    private static let properNounStopwords: Set<String> = [
        "i", "a", "an", "the", "christmas", "easter", "halloween",
        "january", "february", "march", "april", "may", "june", "july",
        "august", "september", "october", "november", "december",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
        "sunday", "english", "american", "european", "asian", "african",
        "santa", "vs"
    ]

    /// The words the sentence puts before its verb — its grammatical subject,
    /// whatever that turns out to be.
    static func subjectRegion(of description: String) -> [String] {
        var text = description
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        for preamble in preambles where text.hasPrefix(preamble) {
            text = String(text.dropFirst(preamble.count))
                .trimmingCharacters(in: .whitespaces)
            break
        }
        var words = tokens(markingClauses(text)[...])
        guard !words.isEmpty else { return [] }
        // A FRONTED CLAUSE IS NOT THE SUBJECT.
        //
        // The wall the comma builds stands behind the subject in "at Old
        // Trafford, April 2023" and in FRONT of it in "in grayscale, a fluffy
        // white dog sleeps on a textured blanket" — where the first build of
        // this rule kept the scene-setting fragment and lost the dog. English
        // puts the grammatical subject immediately before the main verb, so a
        // verb on the far side of a boundary means everything up to that
        // boundary was preamble and the sentence has not started yet.
        while let mark = words.firstIndex(of: clauseMark),
              let verb = words.firstIndex(where: { verbs.contains($0) }),
              verb > mark {
            words = Array(words[(mark + 1)...])
        }
        guard !words.isEmpty else { return [] }
        // THE SUBJECT ENDS AT THE VERB, OR AT A MODIFIER, OR AFTER SIX WORDS —
        // and the six is the guess of last resort rather than the first rule.
        //
        // A describer sentence with no verb in it is a caption, not a clause:
        // "a panoramic view of a historic European city with red-tiled roofs,
        // a large body of water, and a prominent castle in the background".
        // Cutting that at six words gives "a panoramic view of a historic",
        // the `of` split then leaves "a historic", and the head is an
        // adjective — so the whole sentence reads as nameless and the post
        // ships the month. The modifier boundary the sentence actually offers
        // ("with") ends the subject at "city", which is what it is of.
        let verbIndex = words.firstIndex(where: { verbs.contains($0) })
        let cutIndex = words.firstIndex(where: { cuts.contains($0) })
        var subject = Array(
            words[..<(verbIndex ?? cutIndex ?? min(6, words.count))]
        )
        if let cut = subject.firstIndex(where: { cuts.contains($0) }) {
            subject = Array(subject[..<cut])
        }
        // And at the first clause boundary, whatever the verb search found on
        // the far side of it: "at Old Trafford, April 2023" has no verb at
        // all, so the six-word guess reached across the comma into the date.
        if let mark = subject.firstIndex(of: clauseMark) {
            subject = Array(subject[..<mark])
        }
        // "a crowd of people", "a school of clownfish": the head is after the
        // "of", not before it.
        if let of = subject.firstIndex(of: "of") {
            subject = Array(subject[(of + 1)...])
        }
        return subject
    }

    private static func rawSubjects(
        of description: String
    ) -> [(phrase: String, role: Role, incidental: Bool)] {
        var text = description
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        for preamble in preambles where text.hasPrefix(preamble) {
            text = String(text.dropFirst(preamble.count))
                .trimmingCharacters(in: .whitespaces)
            break
        }
        let words = tokens(markingClauses(text)[...])
        guard !words.isEmpty else { return [] }
        var found: [(phrase: String, role: Role, incidental: Bool)] = []

        let subject = subjectRegion(of: description)
        if let head = headPhrase(subject) {
            found.append((head.phrase, .subject, head.positional))
        }

        // Everything the sentence puts them in, on, with or in front of — the
        // cabin, the bowling alley, the santa hat. When the grammatical
        // subject was people this is the only source; when it was not, these
        // are the alternatives a repeat can reach for.
        var scan = Substring(words.joined(separator: " "))
        var weakScan = scan
        while true {
            var best: (Range<Substring.Index>, String)?
            for marker in strongPrepositions {
                guard let range = scan.range(of: " \(marker) ") else { continue }
                if best == nil || range.lowerBound < best!.0.lowerBound {
                    best = (range, marker)
                }
            }
            guard let (range, marker) = best else { break }
            let tail = tokens(scan[range.upperBound...]).prefix(6)
            let phrase = nounPhrase(tail)
            // Read to the end of the clause before deciding the role: a
            // backdrop marker there ("...in the background") makes every
            // noun the clause listed a setting, whatever the preposition
            // said. See `backdropMarks`.
            let clauseTail = tokens(scan[range.upperBound...])
                .prefix(while: { $0 != clauseMark })
                .prefix(12)
            let backdrop = clauseTail.contains { backdropMarks.contains($0) }
            if !(phrase.headless
                    && !RuleSwitches.isDisabled("reader.headNounOrNothing")),
               let head = headPhrase(phrase.words) {
                found.append((
                    head.phrase,
                    !backdrop && possessivePrepositions.contains(marker)
                        ? .companion : .setting,
                    head.positional || phrase.positional || backdrop
                ))
            }
            scan = scan[range.upperBound...]
        }
        // Then the settings: the room, the street, the field.
        while true {
            var best: Range<Substring.Index>?
            for marker in weakPrepositions {
                guard let range = weakScan.range(of: " \(marker) ") else { continue }
                if best == nil || range.lowerBound < best!.lowerBound {
                    best = range
                }
            }
            guard let range = best else { break }
            let tail = tokens(weakScan[range.upperBound...]).prefix(6)
            let phrase = nounPhrase(tail)
            if !(phrase.headless
                    && !RuleSwitches.isDisabled("reader.headNounOrNothing")),
               let head = headPhrase(phrase.words) {
                found.append((
                    head.phrase, .setting, head.positional || phrase.positional
                ))
            }
            weakScan = weakScan[range.upperBound...]
        }
        return found
    }

    /// The best noun this sentence offers, with its role — the queue-aware
    /// version of `readings(of:)`, ordered by the same preference
    /// `subject(of:avoiding:)` uses so the two can never disagree about which
    /// word gets spoken.
    public static func reading(
        of description: String,
        avoiding: Set<String>
    ) -> Reading? {
        // An incidental noun is never the lead. It stays in `readings(of:)`
        // for a detail slot, but a caption that leads with what the sentence
        // itself called "nearby" is the graduation-flags bug wearing a
        // different noun.
        let all = readings(of: description).filter { !$0.isIncidental }
        let solid = all.filter { !isScenery($0.phrase) }
        return solid.first(where: { !avoiding.contains($0.phrase) })
            ?? solid.first
            ?? all.first(where: { !avoiding.contains($0.phrase) })
            ?? all.first
    }

    /// True when the best thing this sentence can say about a photograph of
    /// people is a piece of furniture.
    ///
    /// A caption should not narrate the couch. The post says the date instead
    /// and sets its nothing-to-say flag, which is the signal the hero-refusal
    /// work reads — a post that cannot be spoken about is evidence about the
    /// post, not just an empty caption slot.
    public static func isFurniture(_ phrase: String) -> Bool {
        guard let head = phrase.split(separator: " ").last.map(String.init)
        else { return false }
        return furniture.contains(head) || furniture.contains(singular(head))
    }

    /// The noun phrase at the front of a prepositional tail.
    ///
    /// Stops at a participle as well as at a preposition: "in front of a
    /// cabin surrounded by trees" ran past its own head and resolved to
    /// "trees", which is the scenery behind the thing the sentence was
    /// pointing at. Three words is the whole phrase a caption can use.
    private static func nounPhrase(
        _ tail: some Sequence<String>
    ) -> (words: [String], positional: Bool, headless: Bool) {
        var out: [String] = []
        var positional = false
        var headless = false
        let words = Array(tail)
        for (index, word) in words.enumerated() {
            // A CLAUSE BOUNDARY ENDS THE PHRASE, exactly as a preposition
            // does. "at night, all wearing..." is where "night all" came from.
            if word == clauseMark { break }
            // A PARTICIPLE JOINING TWO BARE NOUNS IS A COMPOUND, NOT A
            // CLAUSE. "a pedestrian crossing sign" broke at "crossing" and
            // the caption spoke "the pedestrian" over a signal icon with
            // nobody in the frame. The next word decides: a determiner or
            // preposition after the participle is a clause ("overlooking
            // the bay") and still breaks; a bare noun after it is the
            // compound's head arriving.
            let compoundParticiple = isParticiple(word)
                && !out.isEmpty
                && index + 1 < words.count
                && {
                    let next = words[index + 1]
                    return next != clauseMark
                        && !determiners.contains(next)
                        && !cuts.contains(next)
                        && !verbs.contains(next)
                        && !weakPrepositions.contains(next)
                        && next != "and" && next != "of" && next != "by"
                        && !isParticiple(next)
                }()
            if cuts.contains(word) || verbs.contains(word)
                || weakPrepositions.contains(word)
                || word == "and" || word == "of" || word == "by"
                || (isParticiple(word) && !compoundParticiple) { break }
            // Scanned for even past the three-word budget, because "with a
            // small brown dog nearby" spends the budget before the qualifier
            // arrives and the qualifier is the whole point.
            if positionalQualifiers.contains(word) { positional = true }
            // AN ARTICLE DOES NOT SPEND THE PHRASE'S THREE WORDS.
            //
            // "holding a small white dog" is the whole reason: the budget went
            // on `a`, `small`, `white` and the head noun never arrived, so the
            // phrase ended on an adjective and `headPhrase` refused it. The
            // owner's most photographed subject — one small white dog — was
            // unreadable after any preposition for exactly that. Three words
            // is the phrase a caption can use, and a determiner is not one of
            // them; it is also dropped from the output, which `headPhrase`
            // already had to do for itself.
            if determiners.contains(word), out.isEmpty { continue }
            // A grammar word is not a thing. Skipped, not appended, so "in
            // what appears to be a hall" reads as nothing here and the
            // sentence's real nouns get their own readings later.
            if unspeakableHeads.contains(word) { continue }
            // Full, but still reading: only the phrase stops at three words.
            if out.count == 3 {
                // THE BUDGET MAY DROP A QUALIFIER. IT MAY NOT DROP THE HEAD.
                //
                // "wearing a bright orange life vest" spends the three words on
                // `bright orange life` and throws `vest` away, and `headPhrase`
                // — which only ever looks at the words it was handed — reads
                // `life` as the noun. The owner's feed shipped "the orange
                // life, seen here" and "the yellow high-visibility — 2023":
                // compound heads amputated, the orphan modifier spoken as if it
                // were a thing.
                //
                // The tell is mechanical and needs no list: a word the budget
                // dropped that would itself have been accepted as a head means
                // the head was still arriving. The reading is refused outright
                // rather than repaired, because the repair is a guess about
                // which modifier to spend — and the ladder below has other true
                // things to say about the same photograph.
                if couldHead(word) { headless = true }
                continue
            }
            out.append(word)
        }
        return (out, positional, headless)
    }

    /// Whether this word would survive `headPhrase`'s head test — the same
    /// refusals, asked of one word instead of the tail of a phrase. Hoisted so
    /// the budget-truncation guard above and the head test itself cannot drift
    /// apart about what a noun is.
    private static func couldHead(_ word: String) -> Bool {
        guard word.count >= 3,
              word.allSatisfy({ $0.isLetter || $0 == "-" }),
              !positionalQualifiers.contains(word),
              !isAdverb(word), !isParticiple(word)
        else { return false }
        for candidate in [word, singular(word)] {
            guard !people.contains(candidate), !meta.contains(candidate),
                  !attributes.contains(candidate), !articles.contains(candidate),
                  !adjectives.contains(candidate), !sizes.contains(candidate),
                  !unspeakableHeads.contains(candidate)
            else { return false }
        }
        return true
    }

    /// A participle the noun phrase must stop at ("surrounded", "overlooking",
    /// "decorated"), and not a short word that merely ends in those letters.
    ///
    /// `red` ends in "ed". So the rule cut "in red stadium seats" to nothing at
    /// its first word and a photograph of a crowd in a stand shipped the date.
    /// Colour words are exactly the modifier the reader is built to KEEP —
    /// "white tiger" and "white dog" are how a person says it — and every one
    /// of them is already listed as an adjective, so the two rules only had to
    /// be told about each other.
    private static func isParticiple(_ word: String) -> Bool {
        guard word.count >= 5, !adjectives.contains(word) else { return false }
        return word.hasSuffix("ed") || word.hasSuffix("ing")
    }

    /// "-ly" is an adverb almost everywhere it appears in a VLM sentence
    /// ("partially drawn", "casually dressed") — and an adverb is never a
    /// thing. The exceptions are the nouns English spells the same way.
    private static let lyNouns: Set<String> = [
        "family", "butterfly", "jelly", "assembly", "lily", "belly",
        "holly", "dolly", "rally", "monopoly", "anomaly", "italy"
    ]

    private static func isAdverb(_ word: String) -> Bool {
        word.count >= 5 && word.hasSuffix("ly")
            && !lyNouns.contains(word) && !lyNouns.contains(singular(word))
    }

    /// The head noun, plus one qualifying word when that word says what kind
    /// of thing it is.
    private static func headPhrase(
        _ input: [String]
    ) -> (phrase: String, positional: Bool)? {
        var words = input
        var positional = false
        // A TRAILING MODIFIER IS NOT A HEAD, and dropping one is the same act
        // as dropping a trailing article — which this loop already did.
        //
        // "a person holding a smartphone outdoors" ended on `outdoors`, whose
        // stem is a listed adjective, and the whole sentence was refused. The
        // noun is one word to the left and it was already in hand. Refusing is
        // still the answer when there is nothing to the left ("a historic",
        // "the flying hot"): the loop simply runs out and the guard below
        // returns nil exactly as it used to.
        while let last = words.last,
              articles.contains(last) || last == "and" || last == "or"
                || adjectives.contains(last) || sizes.contains(last)
                || adjectives.contains(singular(last))
                || isAdverb(last) {
            // Stripped, but not forgotten: `nearby` leaves and the noun it
            // was standing next to carries the mark out of the sentence.
            if positionalQualifiers.contains(last) { positional = true }
            words.removeLast()
        }
        guard let head = words.last, head.count >= 3 else { return nil }
        let stem = singular(head)
        for word in [head, stem] {
            guard !people.contains(word), !meta.contains(word),
                  !attributes.contains(word), !articles.contains(word),
                  !adjectives.contains(word), !sizes.contains(word),
                  !unspeakableHeads.contains(word), !isAdverb(word)
            else { return nil }
        }
        guard head.allSatisfy({ $0.isLetter || $0 == "-" }) else { return nil }
        if words.count >= 2 {
            let previous = words[words.count - 2]
            // A PARTICIPLE IS A VERB WEARING AN ADJECTIVE'S CLOTHES. With the
            // clause wall in place the reader could finally see the whole
            // first fragment of "baby sucking thumb, wall background" and
            // offered "sucking thumb". "Look at the sucking thumb" is not
            // English, and the qualifier slot is for what KIND of thing the
            // head is — white dog, police car, stone building.
            let participleLead = !RuleSwitches.isDisabled("reader.participleLead")
                && isParticiple(previous)
            if !articles.contains(previous), !sizes.contains(previous),
               !cuts.contains(previous), !participleLead, previous.count >= 3,
               previous.allSatisfy({ $0.isLetter || $0 == "-" }),
               !["and", "or"].contains(previous) {
                return ("\(previous) \(head)", positional)
            }
        }
        return (head, positional)
    }
}
