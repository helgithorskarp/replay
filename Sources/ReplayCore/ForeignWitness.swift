import Foundation

/// The witness doctrine at roll scale: the owner's lived names are spoken
/// by their camera-born photographs, and a provenance-suspect frame whose
/// sentence names ONLY entities no attested frame ever speaks is acquired
/// fandom, not lived life. Shared by the junk wall (where it qualifies the
/// probe's pixel-read rescue) and the publication verdict (where it closes
/// the plural of "never a lone card": a post consisting entirely of
/// headerless, GPS-less frames whose names nobody attested).
public enum ForeignWitness {
    /// Whether this roll's probed capture-sized photos overwhelmingly carry
    /// a camera header — the same attestation-norm gate the wall uses. On a
    /// roll without the norm (a scanned album, a messenger export) the
    /// doctrine stands down entirely.
    ///
    /// A COUNT CANNOT RANK EVIDENCE. The gate demanded 50 probed frames
    /// before it would look at the rate at all, and mid-pass on the device
    /// that stood the whole stack down at once: 45 probed capture-sized
    /// photos, 45 of them camera-true, and `attestedNamePhrases`, the
    /// acquired lane and the probe's pixel-read rescue qualification all
    /// went quiet together while press saves the Mac kills shipped into the
    /// feed. 45-of-45 is far stronger evidence of a >=60% true rate than the
    /// 30-of-50 the absolute count waved through.
    public static func headerIsNorm(assets: [AssetRecord]) -> Bool {
        let large = assets.filter {
            $0.mediaType == .photo && !$0.isScreenshot
                && max($0.pixelWidth, $0.pixelHeight) >= 2400
        }
        let probed = large.filter { $0.provenance.headerWasRead }
        return headerIsNorm(
            attested: probed.filter { $0.provenance.headerAttested }.count,
            probed: probed.count
        )
    }

    /// The arming test over the two counts alone, so every copy of the norm
    /// asks the one question the rate bar always meant: is this roll's TRUE
    /// camera-header rate above 60%, and not merely its point estimate?
    public static func headerIsNorm(attested: Int, probed: Int) -> Bool {
        if RuleSwitches.isDisabled("wall.evidenceArmsTheNorm") {
            return headerIsNormByCount(attested: attested, probed: probed)
        }
        return trueRateLowerBound(attested: attested, probed: probed) > 0.6
    }

    /// The absolute-count gate, kept whole so the ablation sweep can price
    /// the bound against what it replaced.
    static func headerIsNormByCount(attested: Int, probed: Int) -> Bool {
        probed >= 50 && attested * 10 >= probed * 6
    }

    /// Wilson score lower bound on the true rate, z = 1.96 (95%):
    ///
    ///     L = (p + z²/2n − z·√(p(1−p)/n + z²/4n²)) / (1 + z²/n),   p = k/n
    ///
    /// The bar keeps its meaning — 60% — and the sample size stops being a
    /// separate magic number, because the bound already refuses a sample too
    /// small to know anything. Measured on the cases that decided this:
    /// 45/45 → L = 0.921, arms (the mid-pass device roll). 30/50, the old
    /// gate's exact boundary → L = 0.462, refuses; a point estimate sitting
    /// ON the bar is not evidence of clearing it. 5/5 → L = 0.566, refuses.
    /// An all-true sample collapses to L = n/(n + z²) = n/(n + 3.8416), so
    /// the smallest perfect roll that can arm is n = 6 (L = 0.610). That is
    /// the only absolute floor left, and the bound derives it rather than
    /// asserting it.
    ///
    /// The bound cuts BOTH ways and the cost is named here rather than
    /// discovered later: the rate a roll must show to arm now moves with the
    /// sample it is read off — 0.740 at n = 50, 0.700 at n = 100, 0.670 at
    /// n = 200, 0.631 at n = 1000 — so a fifty-frame roll sitting between
    /// 60% and 74% true, which the old gate armed on a coin flip, stands the
    /// doctrine down. That is the bar being MEASURED, not lowered: the wall
    /// convicts a headerless frame on the claim that this roll's cameras
    /// attest, and a claim the sample cannot support is not a conviction.
    /// On a real roll the probed sample runs to thousands and the band
    /// closes to the last percent.
    static func trueRateLowerBound(attested: Int, probed: Int) -> Double {
        guard probed > 0 else { return 0 }
        let n = Double(probed)
        let p = Double(max(0, min(attested, probed))) / n
        let z = 1.96
        let z2 = z * z
        let centre = p + z2 / (2 * n)
        let spread = z * (p * (1 - p) / n + z2 / (4 * n * n)).squareRoot()
        return (centre - spread) / (1 + z2 / n)
    }

    /// A NAME THAT MODIFIES A PRODUCT IS THAT PRODUCT'S BRAND.
    ///
    /// One step out from the wardrobe, off a measured miss: "A young man
    /// sips a Starbucks iced coffee with a green straw" reached the feed as
    /// **"evidence: starbucks and the green straw"** — the first
    /// brand-in-headline the owner's roll has ever shipped, in a slot the
    /// same roll's OFF build spent on the honest "starred at the time".
    /// The sentence itself says what the name is: it MODIFIES the drink.
    ///
    /// Two conditions, both from the sentence's own grammar, because either
    /// alone convicts a place. The name must sit in ATTRIBUTIVE position —
    /// introduced by a determiner ("a Starbucks…", "the Coca-Cola…") rather
    /// than by a locative preposition, and followed by more of its own noun
    /// phrase — AND a product word must stand inside it. "a cup at Old
    /// Trafford" fails the first (the ground is introduced by "at"); "the
    /// Reykjavík harbour" fails the second and keeps its name. Only a name
    /// worn BY a thing the frame is holding is refused.
    static func isProductBranding(_ name: String, in sentence: String) -> Bool {
        let product: Set<String> = [
            "cup", "cups", "mug", "mugs", "bottle", "bottles", "can", "cans",
            "carton", "cartons", "tumbler", "tumblers", "straw", "straws",
            "packaging", "wrapper", "wrappers", "packet", "packets", "jar",
            "jars", "tin", "tins", "container", "containers", "carrier",
            "coffee", "latte", "espresso", "drink", "drinks", "soda",
            "milkshake", "smoothie", "meal", "burger", "fries", "pizza",
            "receipt", "receipts", "menu", "napkin", "napkins", "sticker",
            "stickers",
            // THE MACHINE WEARS ITS MAKER'S NAME TOO, off round 14's
            // "one for the jcb snowplow" — the first brand this roll has
            // ever put in a HEADLINE, from the sentence "A JCB snowplow is
            // parked on a snow-covered road at night". The OFF build kept
            // the same words in the SUBHEAD, under "Reykjavík delivered",
            // which is the right place for a fact about a machine.
            //
            // Vehicles and working plant only. A maker's name on the side
            // of a digger says exactly what "Starbucks" on a cup says: that
            // the thing in the frame was made by somebody, which is a fact
            // about the object and never about the day. Nothing here is a
            // place word — `harbour`, `stadium`, `park` and their kind stay
            // out, so "the Reykjavík harbour" keeps its name.
            "snowplow", "snowplough", "plow", "plough", "digger", "diggers",
            "excavator", "excavators", "bulldozer", "loader", "forklift",
            "tractor", "tractors", "crane", "cranes", "machine", "machines",
            "machinery", "engine", "engines", "generator", "compressor",
            "truck", "trucks", "lorry", "lorries", "van", "vans", "bus",
            "buses", "trailer", "trailers", "vehicle", "vehicles",
            "scooter", "scooters", "motorcycle", "motorcycles", "moped",
            // THE BODY STYLE IS A PRODUCT WORD TOO, off round 15's
            // "california and audi suv" — the same maker's-mark argument
            // the snowplow made, missing only the noun the sentence
            // actually used ("A white Audi SUV with California license
            // plate…"). `car` and `cars` stay OUT on purpose: a car park
            // is a place, and "the Reykjavík car park" must keep its name.
            "suv", "suvs", "sedan", "sedans", "hatchback", "hatchbacks",
            "coupe", "coupes", "minivan", "minivans", "pickup", "pickups"
        ]
        let determiners: Set<String> = [
            "a", "an", "the", "this", "that", "these", "those",
            "his", "her", "their", "its", "my", "our", "some", "another"
        ]
        let words = sentence.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let nameWords = name.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard let first = nameWords.first, let last = nameWords.last,
              let index = words.lastIndex(of: last),
              // The name must MODIFY something: its phrase carries on past it.
              index + 1 < words.count
        else { return false }
        let start = index - (nameWords.count - 1)
        guard start >= 1, words[start] == first else { return false }
        // A COLOUR DOES NOT BREAK THE PHRASE. "a white Audi SUV" is the
        // same grammar as "the Coca-Cola bottle" with a colour word
        // wedged in, and the determiner test — written against sentences
        // where the name came first — read "white" and gave up. Only
        // colours are stepped over, and only two of them: a locative
        // preposition still stops the walk dead, so "a cup at Old
        // Trafford" fails here exactly as before.
        var determiner = start - 1
        var skipped = 0
        while determiner >= 1, skipped < 2,
              DescriptionEditor.colourWords.contains(words[determiner]) {
            determiner -= 1
            skipped += 1
        }
        guard determiners.contains(words[determiner]) else { return false }
        let window = words[index...min(words.count - 1, index + 4)]
        return window.contains { product.contains($0) }
    }

    /// A name spoken as BRANDING — "a Puma logo", "the FUN88 sponsor", "a
    /// Nike hoodie", "Puma underwear with the brand name visible" — is a
    /// fact about a garment, not about whose life this is, and must not
    /// enter the attested index.
    static func isBranding(_ name: String, in sentence: String) -> Bool {
        let garment: Set<String> = [
            "logo", "logos", "sponsor", "sponsors", "sponsorship",
            "jersey", "jerseys", "shirt", "shirts", "kit", "kits",
            "gear", "uniform", "uniforms", "hoodie", "hoodies", "cap",
            "hat", "jacket", "brand", "branding", "emblem", "badge",
            "sleeve", "sleeves", "underwear", "waistband", "sock",
            "socks", "shoe", "shoes", "sneaker", "sneakers", "boots",
            "tracksuit", "shorts", "sweatshirt", "sweater", "bag",
            "backpack", "scarf", "scarves", "top", "tee", "mask",
            "masks", "costume", "costumes",
            // The wardrobe the first list forgot, each off a measured miss:
            // "a black Nike beanie", "a bright yellow safety vest", and the
            // swoosh itself ("a white logo that appears to be the Nike
            // swoosh" — the brand's mark named at the far edge of the
            // window, with the beanie four words earlier).
            "beanie", "beanies", "vest", "vests", "swoosh", "hats", "caps",
            "polo", "polos", "jumper", "jumpers", "glove", "gloves",
            "headband", "headbands"
        ]
        let words = sentence.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let nameWords = name.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        guard let last = nameWords.last,
              let index = words.lastIndex(of: last) else { return false }
        let window = words[max(0, index - 4)...min(words.count - 1, index + 4)]
        return window.contains { garment.contains($0) }
    }

    /// Every non-branding proper-noun phrase spoken by an attested frame's
    /// sentence, lowercased. Empty when the roll has no attestation norm.
    public static func attestedNamePhrases(
        assets: [AssetRecord],
        signals: [String: VisionSignals]
    ) -> Set<String> {
        guard headerIsNorm(assets: assets) else { return [] }
        var phrases: Set<String> = []
        // The file's own vouch — a camera header, or the Live Photo pairing
        // only a capture pipeline makes. STATED evidence only: a name index
        // built partly from the roll's own guesses would vouch for exactly
        // the frames it is meant to test.
        for asset in assets where asset.provenance.attestsCapture {
            guard let sentence = signals[asset.stableID]?.sceneDescription
            else { continue }
            for name in SceneDescriptionReader.properNouns(in: sentence)
            where !isBranding(name, in: sentence) {
                phrases.insert(name.lowercased())
            }
        }
        return phrases
    }

    /// True when a provenance-suspect frame's sentence names entities no
    /// attested frame speaks. WHOLE PHRASES, not tokens: "Newcastle United"
    /// must not be vouched by "united" out of the owner's Manchester United
    /// photographs, and a lone attested "United" must not vouch it either —
    /// containment only travels through multi-word phrases. A frame with no
    /// named entities never fires.
    ///
    /// THE HEADER READING IS THE CALLER'S. This used to demand
    /// `hasCameraMetadata == false` of the record itself, which is a reading
    /// no phone can satisfy for four fifths of a roll — so the wall stamped a
    /// forged `false` onto a copy of the record to get in. Both callers want
    /// the same NAME test and different HEADER tests: the wall qualifies a
    /// rescue and may lean on the roll's prior, the publication verdict
    /// convicts a whole post and may not. One argument, spelled at each call
    /// site by `ProvenanceVerdict`, and no record is ever fabricated.
    public static func speaksOnlyUnattestedNames(
        _ asset: AssetRecord,
        headerless: Bool,
        sentence: String?,
        attested: Set<String>
    ) -> Bool {
        guard !attested.isEmpty,
              headerless,
              !asset.provenance.hasCaptureCoordinate,
              let sentence
        else { return false }
        let names = SceneDescriptionReader.properNouns(in: sentence)
        guard !names.isEmpty else { return false }
        return !names.contains { name in
            let low = name.lowercased()
            let lowWords = low.split(separator: " ").count
            return attested.contains { phrase in
                if phrase == low { return true }
                if phrase.split(separator: " ").count >= 2,
                   low.contains(phrase) { return true }
                if lowWords >= 2, phrase.contains(low) { return true }
                return false
            }
        }
    }
}
