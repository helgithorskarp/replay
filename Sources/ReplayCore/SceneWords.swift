import Foundation

/// The words Apple's classifier can say.
///
/// `VNClassifyImageRequest` answers from a fixed list of about 1,300 names.
/// Several rules were written from memory and waited for names that are not on
/// it: `sunset` and `sunrise` (it says `sunset_sunrise`), `night_club`
/// (`nightclub`), `stage`, `festival`, `party`. A rule like that never fires,
/// and nothing notices, because a synthetic test hands it the same wrong word.
///
/// So the words more than one rule asks for live here, spelled the way the
/// classifier spells them, and `SceneWordsTests` holds every one of them
/// against the classifier's own list.
enum SceneWords {
    /// A show, a party, a ceremony: dark, blurred, loud, and exactly what
    /// people keep.
    static let experience: Set<String> = [
        "ballet", "carnival", "celebration", "ceremony", "circus", "concert",
        "crowd", "dancing", "deejay", "disco_ball", "dragon_parade",
        "fireworks", "graduation", "karaoke", "nightclub", "orchestra",
        "parade", "performance", "wedding",
    ]

    /// Somebody is performing, and a screen in the picture is part of it.
    static let show: Set<String> = [
        "ballet", "concert", "crowd", "deejay", "nightclub", "orchestra",
        "performance",
    ]

    /// Worth looking at with nobody in it.
    static let striking: Set<String> = [
        "aurora", "balloon_hotair", "beach", "canyon", "concert", "coral_reef",
        "fireworks", "geyser", "glacier", "iceberg", "lightning", "mountain",
        "ocean", "rainbow", "sand_dune", "snow", "sunset_sunrise", "volcano",
        "waterfall", "wedding",
    ]

    /// Land, sea and sky: what a document or a screenshot never looks like.
    static let nature: Set<String> = [
        "aurora", "beach", "blue_sky", "canyon", "cave", "cliff", "cloudy",
        "coral_reef", "creek", "desert", "forest", "geyser", "glacier",
        "grass", "hill", "iceberg", "island", "jungle", "lake", "land",
        "lightning", "liquid", "mountain", "night_sky", "ocean", "outdoor",
        "plant", "rainbow", "river", "rocks", "sand", "sand_dune", "shore",
        "sky", "snow", "storm", "sunset_sunrise", "tree", "underwater",
        "volcano", "water", "water_body", "waterfall", "waterways", "wetland",
    ]

    /// Any sign at all that a camera was pointed at the world.
    static let anyScene: Set<String> = nature.union(experience).union([
        "adult", "animal", "baby", "building", "canine", "child", "cityscape",
        "dog", "foliage", "food", "people",
    ])

    /// `disco_ball` as somebody writes it, small and with a space. Asked for every label of
    /// every picture, and most have nothing to change.
    static func spoken(_ label: String) -> String {
        if label.utf8.allSatisfy({ (97...122).contains($0) || $0 == 32 }) { return label }
        guard label.utf8.allSatisfy({ $0 < 128 }) else {
            return label
                .lowercased()
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
        }
        return String(decoding: label.utf8.map { letter in
            switch letter {
            case 65...90: letter + 32
            case UInt8(ascii: "_"), UInt8(ascii: "-"): 32
            default: letter
            }
        }, as: UTF8.self)
    }

    /// The animal somebody lives with, under one name per kind.
    ///
    /// Not only dogs and cats: a library with a horse, a rabbit or a parrot in
    /// it repeats itself in exactly the same way, and deserves the same yearly
    /// collection. The classifier wanders between the names of small animals
    /// from one frame to the next (its parent of `rabbit` is `rodent`), so
    /// those share one.
    static func companion(_ label: String) -> String? {
        let name = label.lowercased()
        switch name {
        case "canine", "dog", "puppy": return "dog"
        case "cat", "adult_cat", "feline", "kitten": return "cat"
        case "horse", "donkey": return "horse"
        case "rabbit", "rodent", "hamster", "gerbil", "chinchilla", "rat",
             "ferret", "hedgehog": return "rabbit"
        case "bird", "parrot", "parakeet", "cockatoo", "poultry": return "bird"
        case "fish", "goldfish", "koi": return "fish"
        case "reptile", "lizard", "gecko", "iguana", "chameleon", "snake",
             "tortoise", "turtle": return "reptile"
        case "cow", "goat", "llama", "pig", "sheep": return name
        default: break
        }
        // The classifier often answers with a breed. A terrier on the sofa
        // must not slip a limit that a labrador meets.
        return ["terrier", "hound", "retriever", "sheepdog", "poodle",
                "spaniel", "shepherd", "bulldog"].contains(where: name.hasSuffix)
            ? "dog" : nil
    }

    static let companions: Set<String> = [
        "bird", "cat", "cow", "dog", "fish", "goat", "horse", "llama", "pig",
        "rabbit", "reptile", "sheep",
    ]
}
