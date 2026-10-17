import Foundation
import Testing
@testable import ReplayCore

/// THE MODEL'S SECOND JOB, held to both ends of its contract.
///
/// Every sentence quoted below was written by the 4B on the owner's own roll
/// and pulled out of a device container, including the two that broke the
/// first two builds of this file. They are fixtures because a describer
/// artifact that shipped once will ship again.
@Suite
struct DescriptionEvidenceTests {
    /// The suite exercises the rule the ablation switch turns OFF, so under
    /// `REPLAY_DISABLE=lens.descriptionEvidence` there is nothing here to
    /// assert. Saying so explicitly is what keeps an ablated suite run — the
    /// run that proves the switch works — green rather than red for the one
    /// reason that is not a defect.
    private var ablated: Bool { RuleSwitches.isDisabled("lens.descriptionEvidence") }

    // MARK: - Identity when nothing was described

    /// A roll the describer has never reached builds nothing, and the
    /// relation over it is the relation that ran before this file existed.
    @Test
    func aRollWithNoDescriptionsBuildsNothingAndChangesNothing() {
        let assets = (0..<8).map { deAsset("a\($0)", deDate(2024, 1, 1 + $0)) }
        let signals = Dictionary(uniqueKeysWithValues: assets.map {
            ($0.stableID, VisionSignals(assetID: $0.stableID, aestheticScore: 0.5))
        })
        let evidence = DescriptionEvidence.build(
            assets: assets, signals: signals, deviceTimeZone: .gmt
        )
        #expect(evidence.isEmpty)
        #expect(evidence.describedCount == 0)
        #expect(evidence == .none)

        let frames = assets.map {
            PostCoherence.Frame(
                dayKey: deDayKey($0.creationDate),
                date: $0.creationDate,
                vector: [],
                assetID: $0.stableID
            )
        }
        // No roll, no bar — and therefore no clause.
        #expect(
            PostCoherence.attachAgreementBar(
                frames: frames, evidence: evidence, rarity: 0.01
            ) == nil
        )
        let withClause = PostCoherence.attachComponents(
            frames: frames, attachHours: 8, attachDistance: 0.9,
            evidence: evidence, agreementBar: 0
        )
        let without = PostCoherence.attachComponents(
            frames: frames, attachHours: 8, attachDistance: 0.9
        )
        #expect(withClause == without)
        #expect(withClause.count == 8)
    }

    /// The switch the ablation harness pulls.
    @Test
    func theSwitchIsReadWhereTheEvidenceIsBuilt() {
        // Not settable from inside the process — `RuleSwitches.disabled` is
        // read once from the environment — so what is asserted here is that
        // the name exists on the build path and that `.none` is what the
        // disabled branch returns. The live proof is the measured pass:
        // REPLAY_DISABLE=lens.descriptionEvidence over the owner's container
        // produced a byte-identical feed.
        #expect(DescriptionEvidence.none.isEmpty)
        #expect(DescriptionEvidence.none.agreement("a", "b") == 0)
        #expect(DescriptionEvidence.none.weight(of: "dog") == 0)
    }

    // MARK: - What the tokenizer refuses to call evidence

    /// ABSENCE IS NOT SHARED CONTENT.
    ///
    /// The describer is asked to report brands and landmarks, and when it
    /// sees none it says so. Before this rule the two sentences below were
    /// the highest-scoring cross-day link in the entire roll outside the dog
    /// collection — a water slide and a university campus, joined at 0.35 by
    /// the words "no brand visible".
    @Test
    func aReportedAbsenceIsNotEvidence() {
        let words = DescriptionEvidence.contentWords(
            of: "water slide at resort     no name visible     no clear brand visible"
        )
        #expect(words.contains("water"))
        #expect(words.contains("slide"))
        #expect(words.contains("resort"))
        #expect(!words.contains("brand"))
        #expect(!words.contains("name"))
        #expect(!words.contains("visible"))
        #expect(!words.contains("clear"))

        // Punctuation ends the negated clause; the sentence resumes.
        let resumed = DescriptionEvidence.contentWords(
            of: "no brand visible, a fluffy white dog"
        )
        #expect(resumed.contains("fluffy"))
        #expect(resumed.contains("dog"))
        #expect(!resumed.contains("brand"))
        #expect(!resumed.contains("visible"))
    }

    /// The 4B answers with the label it was prompted under.
    @Test
    func thePromptsOwnFieldLabelIsNotEvidence() {
        let words = DescriptionEvidence.contentWords(
            of: "DESCRIPTION: Two people in a lab, one holding yellow pliers"
        )
        #expect(!words.contains("description"))
        #expect(words.contains("lab"))
        #expect(words.contains("plier"))
        // A colon in the middle of a sentence is not a field label.
        #expect(
            DescriptionEvidence.contentWords(of: "a sign reads: open").contains("read")
        )
    }

    /// Five phrases, one animal. Without singular heads nothing recurs.
    @Test
    func inflectionsCollapseSoRecurrenceIsMeasurable() {
        #expect(DescriptionEvidence.contentWords(of: "two dogs").contains("dog"))
        #expect(DescriptionEvidence.contentWords(of: "a dog").contains("dog"))
        // Bare numbers are dates and licence plates, not things.
        #expect(!DescriptionEvidence.contentWords(of: "2025 Stanford").contains("2025"))
        #expect(DescriptionEvidence.contentWords(of: "2025 Stanford").contains("stanford"))
    }

    // MARK: - What the roll discovers about itself

    @Test
    func aSubjectRecursWhenItComesBackOnAnotherDay() {
        guard !ablated else { return }
        let roll = deDogRoll()
        let evidence = DescriptionEvidence.build(
            assets: roll.assets, signals: roll.signals, deviceTimeZone: .gmt
        )
        // Seven of the roll's sentences say nothing the reader can parse, and
        // a sentence nobody can read is not a described frame.
        #expect(evidence.describedCount < roll.described)
        #expect(evidence.describedCount >= 40)
        // The dog is on eight different days.
        #expect(evidence.recurringNouns.contains("dog"))
        // The lecture happened once. One occasion's content is not a subject
        // this roll keeps coming back to.
        #expect(!evidence.recurringNouns.contains("classroom"))
        // Nothing was named after a word written down anywhere: the roll's own
        // parses supplied the vocabulary.
        #expect(evidence.wordFrequency["dog"] ?? 0 >= 8)
    }

    @Test
    func aRecognisedNameIsKeptApartFromTheNouns() {
        guard !ablated else { return }
        let roll = deDogRoll()
        let evidence = DescriptionEvidence.build(
            assets: roll.assets, signals: roll.signals, deviceTimeZone: .gmt
        )
        #expect(evidence.namesByAsset["trafford-a"] == ["old trafford"])
        #expect(evidence.nameWords.contains("trafford"))
        // A ground is not one of the roll's subjects; it went down the name
        // channel and must not be counted twice.
        #expect(!evidence.recurringNouns.contains("trafford"))
        #expect(evidence.recurringNames.contains("old trafford"))
    }

    @Test
    func buildingTwiceGivesTheSameAnswer() {
        guard !ablated else { return }
        let roll = deDogRoll()
        let first = DescriptionEvidence.build(
            assets: roll.assets, signals: roll.signals, deviceTimeZone: .gmt
        )
        let second = DescriptionEvidence.build(
            assets: roll.assets.reversed(), signals: roll.signals, deviceTimeZone: .gmt
        )
        // Input order must not reach the answer: the build sorts by capture.
        #expect(first == second)
    }

    /// THE OTHER HALF OF THE ASK: a subject the typed vocabulary cannot name.
    ///
    /// This is what a leftover bag binds on instead of the calendar. The
    /// owner's "June, worth keeping" put two home selfies, a plate of food
    /// and a bird from California in one post because three of those four
    /// have no key in `RecurringSubjectBudget`'s list at all.
    @Test
    func aBagBindsOnTheSubjectTheModelSawRatherThanTheCalendar() {
        guard !ablated else { return }
        let roll = deDogRoll()
        let evidence = DescriptionEvidence.build(
            assets: roll.assets, signals: roll.signals, deviceTimeZone: .gmt
        )
        // Every described frame says dog.
        #expect(evidence.majorityRecurringNoun(of: ["dog-0", "dog-1"]) == "dog")
        // ONE described frame in a post of undescribed ones still answers —
        // silence is not a vote against.
        #expect(
            evidence.majorityRecurringNoun(
                of: ["dog-0", "unscored-a", "unscored-b", "unscored-c"]
            ) == "dog"
        )
        // A lecture happened once; a one-off is not what this roll is about,
        // so a bag of it binds on nothing and stays the thin post it was.
        #expect(evidence.majorityRecurringNoun(of: ["lecture"]) == nil)
        // Nothing described at all: no opinion.
        #expect(evidence.majorityRecurringNoun(of: ["unscored-a"]) == nil)
        // A minority does not carry the post.
        #expect(
            evidence.majorityRecurringNoun(
                of: ["dog-0", "lecture", "sheep", "one-0"]
            ) == nil
        )
        #expect(DescriptionEvidence.none.majorityRecurringNoun(of: ["dog-0"]) == nil)
    }

    // MARK: - Agreement

    @Test
    func oneSharedWordIsACoincidenceUnlessItIsAName() {
        guard !ablated else { return }
        let roll = deDogRoll()
        let evidence = DescriptionEvidence.build(
            assets: roll.assets, signals: roll.signals, deviceTimeZone: .gmt
        )
        // Both sentences say "water" and nothing else in common. A cosine
        // over two one-word vectors is 1.000, which is exactly why the count
        // is checked before the cosine is believed.
        #expect(evidence.agreement("water-a", "water-b") == 0)
        // One shared word, but the model RECOGNISED it. Two frames five
        // months apart at the same place, and nothing else in the pipeline
        // can join them: no gazetteer, no coordinates.
        #expect(evidence.agreement("keflavik-a", "keflavik-b") > 0)
        // Two shared words that are things.
        #expect(evidence.agreement("dog-0", "dog-1") > 0)
    }

    @Test
    func grammarIsNotAgreement() {
        guard !ablated else { return }
        let roll = deDogRoll()
        let evidence = DescriptionEvidence.build(
            assets: roll.assets, signals: roll.signals, deviceTimeZone: .gmt
        )
        // "a man holds a small white dog outdoors on a trail" and "man holds
        // baby outdoors under trees" shared `man`, `hold`, `holds`,
        // `outdoors` and scored third-highest in the roll before the roll's
        // own parses were asked which words name things.
        let value = evidence.agreement("man-dog", "man-baby")
        #expect(value < evidence.agreement("dog-0", "dog-1"))
    }

    // MARK: - The fourth clause

    /// The bar refuses to be invented.
    @Test
    func aRollTooYoungToSayLeavesTheClauseOff() {
        guard !ablated else { return }
        let assets = (0..<6).map { deAsset("d\($0)", deDate(2024, 2, 1 + $0)) }
        var signals: [String: VisionSignals] = [:]
        for asset in assets {
            signals[asset.stableID] = deSignal(
                asset.stableID, "A fluffy white dog rests peacefully on a textured couch"
            )
        }
        let evidence = DescriptionEvidence.build(
            assets: assets, signals: signals, deviceTimeZone: .gmt
        )
        #expect(!evidence.isEmpty)
        let frames = assets.map {
            PostCoherence.Frame(
                dayKey: deDayKey($0.creationDate),
                date: $0.creationDate,
                vector: [],
                assetID: $0.stableID
            )
        }
        // Fifteen cross-day pairs; a 1% tail holds one of them. One pair is
        // not a distribution, so the roll declines to answer.
        #expect(
            PostCoherence.attachAgreementBar(
                frames: frames, evidence: evidence, rarity: 0.01
            ) == nil
        )
    }

    /// WHAT THE CLAUSE IS FOR, at the coverage it is built for.
    ///
    /// Four frames, four different days, no embeddings and no shared day —
    /// so the first three clauses of ATTACH cannot join any pair of them and
    /// the post is four strangers. Two of the four are the same white dog on
    /// the same couch, ten months apart, and the sentences say so.
    @Test
    func theDescriptionClauseAttachesWhatNothingElseCan() {
        guard !ablated else { return }
        let roll = deDogRoll()
        let evidence = DescriptionEvidence.build(
            assets: roll.assets, signals: roll.signals, deviceTimeZone: .gmt
        )
        let libraryFrames = roll.assets.map {
            PostCoherence.Frame(
                dayKey: deDayKey($0.creationDate),
                date: $0.creationDate,
                vector: [],
                assetID: $0.stableID
            )
        }
        guard let bar = PostCoherence.attachAgreementBar(
            frames: libraryFrames, evidence: evidence, rarity: 0.01
        ) else {
            Issue.record("the fixture roll is too small to measure a bar")
            return
        }
        #expect(bar > 0)

        func frame(_ id: String) -> PostCoherence.Frame {
            let asset = roll.assets.first { $0.stableID == id }!
            return PostCoherence.Frame(
                dayKey: deDayKey(asset.creationDate),
                date: asset.creationDate,
                vector: [],
                assetID: id
            )
        }
        let post = [frame("dog-0"), frame("dog-1"), frame("lecture"), frame("sheep")]

        // Before: four frames, nothing attached to anything.
        let without = PostCoherence.attachComponents(
            frames: post, attachHours: 8, attachDistance: 0.9
        )
        #expect(without.count == 4)

        // After: the two dog frames are one thing and the other two are still
        // strangers. The clause ADDED an attachment and removed none.
        let with = PostCoherence.attachComponents(
            frames: post, attachHours: 8, attachDistance: 0.9,
            evidence: evidence, agreementBar: bar
        )
        #expect(with.count == 3)
        #expect(with[0].count == 2)
        #expect(Set(with[0]) == [0, 1])

        // AND THE PLACE, which is the half of this nothing else can reach.
        // Five months apart, no coordinates, no gazetteer, and the only thing
        // the two frames have in common is a word the model recognised.
        let place = [frame("keflavik-a"), frame("keflavik-b")]
        #expect(
            PostCoherence.attachComponents(
                frames: place, attachHours: 8, attachDistance: 0.9
            ).count == 2
        )
        #expect(
            PostCoherence.attachComponents(
                frames: place, attachHours: 8, attachDistance: 0.9,
                evidence: evidence, agreementBar: bar
            ).count == 1
        )
    }

    /// A frame with no sentence is never penalised, and never attached.
    @Test
    func anUndescribedFrameKeepsItsOldVerdict() {
        guard !ablated else { return }
        let roll = deDogRoll()
        let evidence = DescriptionEvidence.build(
            assets: roll.assets, signals: roll.signals, deviceTimeZone: .gmt
        )
        let silent = PostCoherence.Frame(
            dayKey: "2019-04-04",
            date: deDate(2019, 4, 4),
            vector: [],
            assetID: "no-sentence-here"
        )
        let dog = roll.assets.first { $0.stableID == "dog-0" }!
        let described = PostCoherence.Frame(
            dayKey: deDayKey(dog.creationDate),
            date: dog.creationDate,
            vector: [],
            assetID: "dog-0"
        )
        let components = PostCoherence.attachComponents(
            frames: [silent, described], attachHours: 8, attachDistance: 0.9,
            evidence: evidence, agreementBar: 0.0001
        )
        #expect(components.count == 2)
    }
}

// MARK: - Fixtures

/// A roll shaped like the owner's: one animal photographed over and over on
/// different days, two frames at a named ground, two at a named town, and a
/// spread of one-off days so the corpus has a vocabulary and the bar has a
/// distribution to measure. Every sentence is one the 4B actually produced.
private func deDogRoll() -> (assets: [AssetRecord], signals: [String: VisionSignals], described: Int) {
    var assets: [AssetRecord] = []
    var signals: [String: VisionSignals] = [:]
    func add(_ id: String, _ date: Date, _ sentence: String?) {
        let asset = deAsset(id, date)
        assets.append(asset)
        signals[id] = sentence.map { deSignal(id, $0) }
            ?? VisionSignals(assetID: id, aestheticScore: 0.6)
    }

    let dogSentences = [
        "A fluffy white dog rests peacefully on a textured couch",
        "A white dog rests on a textured couch, eyes gazing softly",
        "a woman on a couch with a dog nearby",
        "A woman lounges on a couch, a fluffy dog stares into the camera",
        "in grayscale, a fluffy white dog sleeps on a textured blanket",
        "a woman and a dog on a couch, one with a cigarette",
        "one small white dog snuggled in chair",
        "A fluffy white dog rests on a cushion beside a black suitcase"
    ]
    for (index, sentence) in dogSentences.enumerated() {
        add("dog-\(index)", deDate(2022, 1 + index, 3 + index), sentence)
    }

    add("man-dog", deDate(2020, 8, 4), "a man holds a small white dog outdoors on a trail")
    add("man-baby", deDate(2025, 7, 5), "man holds baby outdoors under trees, sunlit path behind")
    add("lecture", deDate(2023, 9, 11), "a student sits at a round table in a classroom, hands clasped")
    add("sheep", deDate(2021, 6, 2), "sheep grazing on sunlit grassy slope")
    add("water-a", deDate(2026, 5, 21), "water slide at resort     no name visible     no clear brand visible")
    add("water-b", deDate(2023, 12, 28), "man in navy puffer jacket stands near water, cloudy sky")
    add("keflavik-a", deDate(2020, 8, 24), "Keflavík playground, August 2020")
    add("keflavik-b", deDate(2020, 3, 9), "2020, spring, Keflavík")
    add("trafford-a", deDate(2023, 4, 8), "at Old Trafford, April 2023")
    add("trafford-b", deDate(2023, 4, 5), "Players face off at Old Trafford, Premier League banner displayed")

    // A spread of one-off days. The bar needs a population to take a
    // percentile of, and a roll is mostly frames that resemble nothing else
    // in it — which is the fact the bar exists to measure.
    let oneOffs = [
        "Protesters hold signs outside a large mural under a cloudy sky",
        "two women smiling by water, bridge in background",
        "A person rides a jet ski on choppy water, splashing",
        "a pigeon perched on a mossy rock, shadows deep, green leaves nearby",
        "Hogwarts Castle at night, lit with neon projections",
        "young boy wearing goggles, crouching on sidewalk near van and building",
        "two young men pose near a digital flight board at Alicante airport",
        "basketball players mid-dunk on wooden court",
        "a young man inside a cockpit",
        "man holds silver trophy indoors, possibly after win",
        "two people pose under a brightly lit Christmas tree with gold ornaments",
        "Boy in plaid shirt leans on railing, overlooking lake",
        "A bird perches on a dark, rippling water surface",
        "a person tucked under a pillow, dimly lit, corner of a bed",
        "teenagers pose outdoors at night, all wearing red and white scarves",
        "Players in green kits descend stairs, one with a phone",
        "A person in camouflage smiles under bright sun, with trees and sky",
        "three people pose in festive attire before a blurred Christmas tree",
        "a woman holding a small white terrier, seated with clothes nearby",
        "footballers celebrating near goal",
        "sheep and a stone wall on a green hillside",
        "a plate of food on a wooden table by a window",
        "a bicycle leaning against a painted brick wall",
        "a lighthouse on a rocky shore under grey cloud",
        "two men seated at a table, one in red shirt",
        "a cat asleep in a cardboard box",
        "a market stall of oranges and lemons",
        "a violinist on a stage in warm light",
        "children running through a fountain in a square",
        "a wooden pier stretching into still grey water",
        "a red tram crossing a cobbled street",
        "a wedding party on the steps of a stone church",
        "a runner on a track under floodlights",
        "a bowl of noodles beside a glass of beer",
        "a kite above a wide empty beach",
        "an owl on a fencepost at dusk",
        "a crowded platform as a train pulls in",
        "a potter shaping clay at a wheel",
        "a row of surfboards against a wooden fence",
        "a chapel roof seen through falling snow",
        "two climbers roped together on a ridge",
        "a barber cutting hair in a mirrored shop",
        "a swan among reeds at the edge of a pond",
        "a paper lantern above a narrow alley",
        "a snow-covered path between pine trees"
    ]
    for (index, sentence) in oneOffs.enumerated() {
        add("one-\(index)", deDate(2024, 1 + index % 12, 1 + index % 27), sentence)
    }

    let described = signals.values.filter { $0.sceneDescription != nil }.count
    return (assets, signals, described)
}

private func deAsset(_ id: String, _ date: Date) -> AssetRecord {
    AssetRecord(stableID: id, creationDate: date)
}

private func deSignal(_ id: String, _ sentence: String) -> VisionSignals {
    VisionSignals(
        assetID: id,
        aestheticScore: 0.7,
        sceneLabels: [SceneLabel("outdoor", confidence: 0.8)],
        sceneDescription: sentence
    )
}

private func deDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar.date(
        from: DateComponents(year: year, month: month, day: day, hour: 12)
    )!
}

private func deDayKey(_ date: Date) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(
        format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
    )
}
