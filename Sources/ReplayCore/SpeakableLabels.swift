import Foundation

/// THE WORDS VISION IS ALLOWED TO CONTRIBUTE — and, after 0821, the only
/// thing left of the caption writer's vocabulary.
///
/// Nothing here reaches a headline any more. A caption is a place and a
/// date (`TimePlaceCaption`), and no Vision label is either. What this
/// vocabulary still decides is which labels are worth CARRYING on a fact
/// sheet at all.
///
/// It used to name venues too, and that was the last label a caption could
/// print: a water park read "Pool" and a studio lot "Castle". A label now
/// only WITNESSES a named ground the photographs stood on (`PlaceNamer`),
/// and it is matched there by its own words.
///
/// Moved out of `CaptionTemplateEngine` when that file was demolished. Every
/// list below is unchanged, including its tombstones, because each one is a
/// finding paid for by looking at photographs — `art` firing on framed decor
/// behind a child, `pyrotechnics` firing on a birthday sparkler, `lake`
/// firing on the San Francisco bay. A vocabulary edit is a pixel review, not
/// a refactor.
public enum SpeakableLabels {

    /// Vision labels are useful grounding, but its broad object and media
    /// classes read like debug output when promoted directly into a headline.
    /// Prefer a concrete scene or activity, and fall back to the capture date
    /// when no such label is available.
    /// Only labels a person would plausibly write themselves may appear in
    /// copy. The previous denylist blocked a few known-bad machine labels, but
    /// a classifier's vocabulary is unbounded — real feeds surfaced "Wood
    /// processed", "Teen", and "Baby" as headline subjects. An allowlist of
    /// scene words fails closed: an unrecognized label produces date-anchored
    /// copy instead of a machine word in the user's voice.
    /// Raw machine label → the word a person would write. Identity for scene
    /// words that already read naturally; a small mapping where Vision's
    /// singular class name doesn't ("car" → "cars", "child" → "kids").
    /// "baby" and "kids" were previously banned outright, which muted the
    /// single most photographed subject on a family roll while "dog" stayed
    /// allowed; the templates read fine with both ("nothing but baby",
    /// "a lot of kids, apparently").
    public static let spoken: [String: String] = {
        var mapping: [String: String] = [:]
        for word in [
            "aurora", "beach", "birthday", "boat", "bridge", "cabin", "camping",
            "castle", "cat", "christmas", "city", "coast", "concert", "desert",
            "dog", "festival", "fireworks", "forest", "garden", "glacier",
            "harbor", "hike", "hiking", "lake", "lighthouse", "market",
            "mountain", "mountains", "museum", "ocean", "park", "picnic",
            "pool", "river", "road trip", "sea", "ski", "skiing", "snow",
            "stadium", "sunrise", "sunset", "surf", "temple", "trail", "train",
            "waterfall", "wedding", "winter", "zoo",
            // subjects and things people genuinely caption. Background-object
            // words were tried here and REMOVED after pixel review: "art"
            // fires on any framed decor behind the actual subject (a kid on
            // an iPad captioned "art szn", a family holding a diploma
            // captioned "Art"), and books/guitar/piano/flowers/cars are the
            // same shelf-and-street furniture class. A speakable word must
            // name something people point the camera AT.
            "baby", "pizza", "cake", "coffee", "breakfast", "brunch",
            "football", "soccer", "basketball", "swimming", "playground",
            "amusement park", "aquarium", "carnival", "parade",
            "puppy", "kitten"
        ] {
            mapping[word] = word
        }
        mapping["child"] = "kids"
        mapping["children"] = "kids"
        mapping["kid"] = "kids"
        mapping["horse"] = "horses"
        mapping["bird"] = "birds"
        mapping["wave"] = "waves"
        mapping["canine"] = "dog"
        mapping["feline"] = "cat"
        // Vision speaks in breeds and taxonomy where a person says the plain
        // word: on the measured roll "bichon" carries 84 confident hits that
        // never reached a caption because only "canine"/"dog" were mapped.
        // Each addition names a KIND of thing people point the camera AT. A
        // particular place is no label's to name: it needs a coordinate or a
        // printed sign.
        mapping["bichon"] = "dog"
        mapping["terrier"] = "dog"
        mapping["arena"] = "arena"
        mapping["cityscape"] = "city"
        mapping["skyscraper"] = "city"
        // `pyrotechnics` used to map to "fireworks" and it was never once
        // right. It is Vision's PARENT class, covering a firework, a bonfire
        // and the sparkler stuck in a birthday cake, and Vision names the
        // specific thing separately in the same breath. On the owner's roll
        // the label fires exactly twice at 0.5+, and both times `sparkler`
        // fires beside it at the identical confidence: the caption engine was
        // handed the right word, threw it away for the hypernym, and captioned
        // a woman smiling behind a candle on her cake "nothing but fireworks,
        // september". quality.py cannot see this — it is a true statement
        // about the classifier and a false one about the evening — and it took
        // looking at the photograph to find.
        //
        // The specific word is speakable; the parent is not. A real firework
        // carries the `fireworks` label, which maps to itself above.
        mapping["sparkler"] = "sparklers"
        mapping["flamingo"] = "flamingos"
        mapping["penguin"] = "penguins"
        mapping["sealion"] = "sea lions"
        mapping["raccoon"] = "raccoon"
        mapping["jetski"] = "jet skis"
        mapping["harbour"] = "harbor"
        return mapping
    }()

    /// Vision writes `road_trip` and `amusement-park`; a person writes
    /// neither. One normalisation, asked by every reader of the table —
    /// there were four hand-copied versions of these two lines.
    public static func readable(_ rawLabel: String) -> String {
        rawLabel
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .lowercased()
    }
}
