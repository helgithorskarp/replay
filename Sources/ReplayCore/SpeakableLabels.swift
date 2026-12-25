import Foundation

/// The words Vision is allowed to contribute to a fact sheet.
///
/// Nothing here reaches a headline: a caption is a place and a date
/// (`TimePlaceCaption`). This vocabulary decides which labels are worth
/// carrying, and a label can only witness a named ground the photographs stood
/// on (`PlaceNamer`), matched there by its own words.
///
/// A change to these lists is a review of pictures, not a refactor: the omitted
/// entries are omitted because a label fired on the wrong things.
public enum SpeakableLabels {

    /// Only labels a person would plausibly write may appear in copy. An allowlist
    /// of scene words fails closed, where a denylist cannot keep up with a
    /// classifier's vocabulary. Each maps a raw label to the word a person would
    /// write: identity for scene words that read naturally, a small mapping where
    /// Vision's singular class name does not ("car" to "cars", "child" to "kids").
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
            // words are left out: "art" fires on any framed decor behind the
            // subject, and books, guitar, piano, flowers and cars are the same
            // shelf-and-street furniture. A speakable word names something
            // people point the camera at.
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
        // Vision speaks in breeds and taxonomy where a person says the plain word
        // ("bichon" for "dog"). Each addition names a kind of thing people point a
        // camera at. A particular place needs a coordinate or a printed sign.
        // printed sign.
        mapping["bichon"] = "dog"
        mapping["terrier"] = "dog"
        mapping["arena"] = "arena"
        mapping["cityscape"] = "city"
        mapping["skyscraper"] = "city"
        // `pyrotechnics` is not mapped to "fireworks": it is Vision's parent class,
        // covering a bonfire and the sparkler on a birthday cake as well, and Vision
        // names the specific thing separately. The specific word is speakable and the
        // parent is not; a real firework carries the `fireworks` label.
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
