import Foundation

/// The sound a post asks for, read from its pictures: how lively, how glad, how warm
/// and how late it was.
///
/// Only the order between posts matters. `MusicSequencePlanner` compares where a post
/// stands among the posts with where a song stands among the songs.
enum PostMood {
    /// `words` holds what Vision saw in each picture, the surest first.
    static func mood(
        words: [[String]],
        features: ClusterFeatures,
        season: Season
    ) -> MusicMoodVector {
        func share(_ group: Set<String>) -> Double {
            guard !words.isEmpty else { return 0 }
            let hits = words.count { !group.isDisjoint(with: $0.prefix(wordsRead)) }
            return Double(hits) / Double(words.count)
        }
        let lively = share(Self.lively)
        let tender = share(Self.tender)
        let open = share(Self.open)
        // Vision calls a wreath a celebration, on a grave too.
        let pictures = words.map(HardDays.Picture.init(words:))
        let isHard = pictures.contains(where: \.isAtAGrave) || HardDays.isHard(pictures)
        let festive = share(Self.festive)
        let histogram = features.localHourHistogram
        let night = Double(
            [0, 1, 2, 3, 22, 23].reduce(0) {
                $0 + (histogram.indices.contains($1) ? histogram[$1] : 0)
            }
        ) / Double(max(1, histogram.reduce(0, +)))

        // A dance floor gets livelier with the hour. A supper, a bandaged hand and a
        // sleeping child get quieter, and most songs of the night are for dancing.
        let nightOut = night * min(1, lively + festive)
        let nightIn = night - nightOut

        return MusicMoodVector(
            // A stadium, a dance floor or a ski slope is lively at any hour; a baby
            // asleep and an empty beach are not, however many pictures were taken.
            energy: isHard ? 0 : ReplayMath.clamp01(
                0.34 + 0.34 * lively + 0.12 * festive + 0.12 * nightOut
                    + 0.12 * min(1, features.pace / 8) + 0.10 * features.videoShare
                    - 0.18 * tender - 0.12 * open - 0.20 * nightIn
            ),
            valence: isHard ? 0 : ReplayMath.clamp01(
                0.40 + 0.20 * features.peopleDensity + 0.18 * festive + 0.12 * tender
                    + 0.10 * lively + 0.10 * open * (1 - night)
            ),
            warmth: ReplayMath.clamp01(
                (season == .winter ? 0.34 : 0.62) + 0.18 * tender + 0.16 * open * (1 - night)
                    - 0.12 * lively
            ),
            night: ReplayMath.clamp01(night)
        )
    }

    /// Vision names a thing by what it is and by what kind of thing that is, so the
    /// telling word is seldom the first.
    private static let wordsRead = 8

    private static let lively: Set<String> = [
        "acrobat", "airshow", "amusement_park", "arena", "athletics", "ballgames",
        "baseball", "basketball", "bellydance", "bleachers", "bodyboard", "bowling",
        "boxing", "breakdancing", "bullfighting", "bungee", "carnival", "cheerleading",
        "circus", "concert", "crowd", "cycling", "dancing", "deejay", "disco_ball",
        "diving", "dragon_parade", "drum", "entertainer", "fairground", "fencing_sport",
        "ferris_wheel", "firecracker", "fireworks", "football", "formula_one_car",
        "go_kart", "grand_prix", "gymnastics", "hockey", "ice_skating", "jetski",
        "karaoke", "kickboxing", "kiteboarding", "martial_arts", "motocross",
        "motorsport", "music", "nascar", "nightclub", "paintball", "parade",
        "parasailing", "performance", "polo", "pyrotechnics", "rafting", "rink",
        "rock_climbing", "rodeo", "rollercoaster", "rollerskating", "rugby",
        "scoreboard", "singer", "skateboarding", "skatepark", "skating", "skiing",
        "skydiving", "snowboarding", "snowmobile", "soccer", "softball",
        "speakers_music", "sport", "squash_sport", "stadium", "sumo", "surfing",
        "tennis", "trampoline", "volleyball", "wakeboarding", "waterpolo", "watersport",
        "windsurfing", "winter_sport", "workout", "wrestling",
    ]
    private static let tender: Set<String> = [
        "adult_cat", "baby", "bed", "bedding", "bride", "candle", "canine", "cat", "child",
        "crib", "dog", "feline", "fireplace", "groom", "hammock", "hamster", "high_chair",
        "kitten", "pacifier", "pillow", "rabbit", "stroller", "stuffed_animals",
    ]
    private static let open: Set<String> = [
        "aurora", "beach", "blue_sky", "canyon", "celestial_body", "cliff", "cloudy",
        "desert", "forest", "garden", "glacier", "harbour", "hill", "iceberg", "island",
        "jungle", "lake", "land", "moon", "mountain", "night_sky", "ocean", "rainbow",
        "river", "sand_dune", "shore", "sky", "snow", "sunset_sunrise", "trail",
        "vineyard", "volcano", "water_body", "waterfall", "wetland",
    ]
    private static let festive: Set<String> = [
        "balloon", "birthday_cake", "bride", "carnival", "celebration", "ceremony",
        "christmas_decoration", "christmas_tree", "easter_egg", "fireworks", "gift",
        "graduation", "groom", "jack_o_lantern", "medal", "parade", "santa_claus",
        "sparkler", "sparkling_wine", "trophy", "wedding", "wedding_cake", "wedding_dress",
    ]
}
