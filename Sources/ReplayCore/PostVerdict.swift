import Foundation

/// THE ONE GATE THAT LOOKS AT AN ASSEMBLED POST.
///
/// Everything upstream of here judges a PART. The prefilter judges a frame,
/// dedupe judges a pair, cohesion judges a cluster, generation judges a
/// candidate's recipe, and ranking judges a candidate against the feed around
/// it. Eight sequential repair passes in `M2Ranking` each approximate "is this
/// worth publishing" locally — the shrink pass, the two absorbs, the budget
/// wall's fold, the month merge, the coherence split, the cover repick, the
/// spread. Not one of them is ever handed the finished thing and asked the
/// plain question: *would you put this in front of him?*
///
/// The post that made the case is post 114 of the feed that shipped to his
/// phone yesterday, headlined "the start of a long run". ONE frame of a bare
/// ceiling — renovation documentation, photographed to remember where a cable
/// ran. `captionInputs.labels` was empty, there were no faces, there was no
/// scene description, and the strongest scene label read about 0.50 against a
/// roll whose median top label reads 0.830. It shipped as a solo post wearing
/// the place-first-regular register because the GEOGRAPHY qualified: the
/// coordinate said "somewhere he has been dozens of times", the place gate
/// said yes, and no gate anywhere was in a position to notice that the post
/// itself knew nothing at all.
///
/// So this runs once per assembled post and may do exactly three things:
/// publish, drop a frame, or decline. It is called at the END of
/// `FeedRanker.rank`, over the selected posts, and the placement is a finding
/// rather than a preference — see the call site. The post the reader gets does
/// not exist until every repair pass has finished rewriting it.
///
/// EVERY BAR IS THE ROLL'S OWN. Nothing here is a number about his camera
/// roll: the label bar is his roll's median top-label confidence and the
/// aesthetic bar is his roll's own bottom twentieth, both re-measured on
/// whatever library is in front of it. Measured on the reference roll they
/// come out at 0.830 and 0.338 — the warning prints both alongside the
/// population they were measured over, so the claim checks itself — and on a
/// roll where every classifier reading is weak the label bar falls with it and
/// the ceiling post is nobody's mistake.
/// That property has a test of its own, because it is the whole difference
/// between a rule that ships and a rule that is tuned to one man's
/// photographs.
///
/// ABSENCE OF EVIDENCE IS NEVER GROUNDS. A frame with no signal at all is not
/// refused and not trimmed. Mid-pass is the state every real feed is built in
/// — on his own phone only 18% of the roll had been scored when the feed was
/// assembled — and a gate that reads "unscored" as "worthless" empties the
/// feed exactly when the reader is most likely to be looking at it.
public enum PostVerdict {

    // MARK: - what the gate may say

    public enum Verdict: Equatable, Sendable {
        /// Nothing to answer for.
        case publish
        /// Ship it, but without these frames. Ids are in the post's own order.
        case trim(dropping: [String], check: String)
        /// It does not enter selection at all.
        case decline(check: String)
    }

    /// The roll's own distribution, measured once per pass.
    ///
    /// Both bars are `nil` on a library too small for the statistic to mean
    /// anything, and a nil bar disables its check outright rather than falling
    /// back to a constant. `minimumScoredFrames` is a fact about percentiles
    /// rather than a fact about photographs: a tenth percentile over fewer
    /// than thirty samples is computed from at most two frames below the bar,
    /// which is a coin toss dressed as a threshold. Thirty is the smallest
    /// population where the p10 has three samples under it.
    public struct RollBars: Equatable, Sendable {
        public static let minimumScoredFrames = 30

        /// WHERE THE AESTHETIC FLOOR SITS IN THE ROLL'S OWN DISTRIBUTION, and
        /// the one number here that was moved by measurement rather than
        /// chosen.
        ///
        /// The verdict was commissioned at the tenth percentile, and p10 is
        /// also the pipeline's own historic library-wide quality floor, so it
        /// was tried first. On the reference roll (bar 0.482) it drops twelve
        /// shipped frames from nine posts — and it costs FOUR whole moments,
        /// turns two multi-frame posts into single-frame posts (45 singles ->
        /// 47) and tips the median post size from 3 to 2. Those are his two
        /// standing complaints, paid to remove frames reading 0.43 and 0.48.
        ///
        /// The trade is intrinsic and cannot be engineered away: a frame ships
        /// in at most one post (`maximumAssetUsesPerFeed`), so every frame
        /// this check drops is the last shipped copy of itself and any moment
        /// it completed stops being told whole. The only real lever is how bad
        /// a frame has to be before that price is worth paying.
        ///
        /// At p05 (bar 0.338 on this roll) it drops six frames from five
        /// posts, and those six are exactly the ones the audit exhibited —
        /// 0.17, 0.17, 0.22, 0.25, 0.25, 0.26. The frames at 0.34 to 0.48 stay
        /// where they are, which also leaves the 25-frame Loro Parque post and
        /// the 8-frame Old Trafford post untouched. A frame in the bottom
        /// twentieth of the whole library is indefensible on any screen; a
        /// frame at the tenth is merely the weakest of a good set.
        ///
        /// P05 IS NOT FREE EITHER, and the residue is stated here rather than
        /// left for someone to rediscover. Run alone on the reference roll it
        /// still costs two whole moments (66 -> 64) and still makes one more
        /// single-frame post (45 -> 46): "November in Reykjavík" was a hero
        /// carrying one spare frame at 0.216, and a hero's floor is one, so
        /// the spare goes and the post becomes the lone photograph it always
        /// really was. That is the trade bought deliberately — six
        /// indefensible frames for two moments and one single — where p10's
        /// twelve frames for four moments, two singles and the median was not.
        public static let aestheticFloorPercentile = 0.05

        /// The median TOP scene-label confidence across every scored frame —
        /// how sure this roll's classifier usually is about what it is
        /// looking at. On the reference roll it reads 0.830; the population it
        /// was measured over travels with it in the warning.
        public let topLabelConfidenceMedian: Double?
        /// The aesthetic score at `aestheticFloorPercentile`. On the reference
        /// roll: 0.338 over 2,771 scored frames, against a shipped-frame p10
        /// of 0.659 and a shipped minimum of 0.167 — the gap between those
        /// last two numbers is the whole reason this check exists.
        public let aestheticFloor: Double?
        public let population: Int

        public init(
            topLabelConfidenceMedian: Double?,
            aestheticFloor: Double?,
            population: Int
        ) {
            self.topLabelConfidenceMedian = topLabelConfidenceMedian
            self.aestheticFloor = aestheticFloor
            self.population = population
        }

        public static func measure(signals: [String: VisionSignals]) -> RollBars {
            var confidences: [Double] = []
            var aesthetics: [Double] = []
            confidences.reserveCapacity(signals.count)
            aesthetics.reserveCapacity(signals.count)
            for signal in signals.values {
                aesthetics.append(signal.aestheticScore)
                // Measured with the SAME instrument the test below uses. A bar
                // read off `sceneLabels` alone and then applied to a value that
                // also considers a video's own frames is a bar about a
                // different population, and the clips would sit systematically
                // on one side of it.
                if let top = topLabelConfidence(signal) {
                    confidences.append(top)
                }
            }
            let enough = aesthetics.count >= minimumScoredFrames
            return RollBars(
                topLabelConfidenceMedian: enough
                    && confidences.count >= minimumScoredFrames
                    ? percentile(confidences, 0.50) : nil,
                aestheticFloor: enough
                    ? percentile(aesthetics, aestheticFloorPercentile) : nil,
                population: aesthetics.count
            )
        }
    }

    // MARK: - arms, and why they are named one by one

    /// ONE CHECK LABEL PER ARM.
    ///
    /// This gate answers eleven separate questions behind fourteen switches,
    /// and it used to decline under SIX labels. Three unrelated arms all said
    /// `utilitySolo` — the text-geometry wall, the describer's screen-smell
    /// judgment and the two-documentation-noun paperwork test — and two said
    /// `blurSolo`. So `publication-verdict.utilitySolo` in a rejection
    /// histogram named a bucket, not a rule: it could not say which of three
    /// vocabularies convicted a frame, which meant no one could ablate the
    /// right one, and a rule that cannot be attributed cannot be retired
    /// either. That is the whole of this change — the arms and their bars are
    /// untouched, the frames they refuse are the same frames, and a
    /// regenerated feed is byte-identical. Only the NAME on the refusal moved.
    ///
    /// The label is also the arm's id in `ArmTally`, so a histogram row and a
    /// firing counter are the same word.
    public struct Arm: Sendable, Hashable {
        /// The check label a decline under this arm carries, and its id in the
        /// tally. `publication-verdict.<id>` is the rejection reason.
        public let id: String
        /// The `REPLAY_DISABLE` name that takes this arm off. Several arms can
        /// share one switch — that is fine and is the point of separating the
        /// two: a switch is a unit of ABLATION, a label is a unit of BLAME.
        public let control: String
        /// Whether the arm's decision comes down to a hand-written WORD LIST.
        ///
        /// These are the arms that rot silently. A bar drifts and a
        /// numeric arm changes its firing rate; a word list simply stops
        /// matching — the describer's vocabulary moves, the prompt changes,
        /// and the list convicts nothing while every test that pins it to a
        /// fixture still passes. `wordListArmIDs` is what the harness asserts
        /// non-zero on the reference roll for exactly that reason.
        public let wordList: Bool

        public init(id: String, control: String, wordList: Bool = false) {
            self.id = id
            self.control = control
            self.wordList = wordList
        }
    }

    /// Every arm this gate can decline or trim under, in the order they are
    /// asked. Adding an arm without adding it here is how the attribution hole
    /// opened the first time.
    public static let arms: [Arm] = [
        Arm(id: "namelessSolo", control: "verdict.namelessSolo"),
        Arm(id: "acquiredSolo", control: "verdict.acquiredSolo"),
        Arm(id: "utilitySolo", control: "verdict.utilitySolo"),
        Arm(id: "intimateSolo", control: "verdict.intimateSoloStandsDown",
            wordList: true),
        Arm(id: "screenSmellSolo", control: "editor.screenSmell", wordList: true),
        Arm(id: "blurSolo", control: "editor.blurFrames", wordList: true),
        Arm(id: "openingBlurSolo", control: "editor.blurFrames", wordList: true),
        Arm(id: "paperworkSolo", control: "editor.docCoverAndTrio", wordList: true),
        Arm(id: "acquiredSet", control: "verdict.acquiredSet", wordList: true),
        Arm(id: "singleMomentPost", control: "verdict.singleMomentPost"),
        Arm(id: "sittingTwinPost", control: "verdict.sittingTwinPosts"),
        Arm(id: "twinFrames", control: "editor.twinFrames", wordList: true),
        Arm(id: "outlierFrames", control: "editor.outlierFrames", wordList: true),
        Arm(id: "screenSmellFrames", control: "editor.screenSmell", wordList: true),
        Arm(id: "blurFrames", control: "editor.blurFrames", wordList: true),
        Arm(id: "sameMomentFrames", control: "verdict.sameMomentFrames"),
        Arm(id: "worstFrame", control: "verdict.worstFrame"),
    ]

    /// The arms whose decision is a hand-written word list, and which the
    /// reference roll must therefore be able to show FIRING. Zero is a finding.
    public static var wordListArmIDs: [String] {
        arms.filter(\.wordList).map(\.id).sorted()
    }

    /// PER-ARM FIRING COUNTERS: what this gate DID, not only what it refused.
    ///
    /// A decline count answers "how many posts were refused". It cannot answer
    /// "did the intimate-clothing vocabulary match anything at all this pass",
    /// because an arm can match and still not decline — a favourite spares the
    /// blur, paperwork and intimate arms, and the editor arms doom a frame the
    /// archetype floor then keeps. So an arm is counted when its OWN TEST
    /// passes, before any mercy: that is the number that goes to zero when a
    /// word list quietly stops matching the describer's current vocabulary,
    /// and it is the only number that can.
    public struct ArmTally: Sendable, Equatable {
        public private(set) var firings: [String: Int] = [:]

        public init() {}

        mutating func fire(_ arm: String, times: Int = 1) {
            guard times > 0 else { return }
            firings[arm, default: 0] += times
        }

        mutating func absorb(_ other: ArmTally) {
            for (arm, count) in other.firings { fire(arm, times: count) }
        }

        public var isEmpty: Bool { firings.isEmpty }

        public subscript(arm: String) -> Int { firings[arm] ?? 0 }

        /// The word-list arms that fired NOTHING this pass. On a real roll
        /// with descriptions this is the dead-rule list; on a roll the
        /// describer never touched it is simply everything, which is why the
        /// caller has to know whether descriptions were present before
        /// reading it as a verdict.
        public var silentWordListArms: [String] {
            PostVerdict.wordListArmIDs.filter { firings[$0] == nil }
        }

        /// `arm N, arm N` in a stable order, for a warning line.
        public var report: String {
            firings.sorted { $0.key < $1.key }
                .map { "\($0.key) \($0.value)" }
                .joined(separator: ", ")
        }
    }

    /// One pass's worth of verdicts, plus the counts the diag has to surface.
    public struct Ruling: Sendable {
        public var verdicts: [Verdict]
        public var declined: Int
        public var trimmedPosts: Int
        public var droppedFrames: Int
        /// Which ARM did it, and how often — including the arms that fired and
        /// were then overruled by a mercy. See `ArmTally`.
        public var arms: ArmTally
        /// `nil` when the gate refused nothing AND no arm fired — a warning
        /// that fires on every pass is a warning nobody reads, and a pass in
        /// which nothing happened has nothing to say.
        public var warning: String?

        public init(
            verdicts: [Verdict],
            declined: Int,
            trimmedPosts: Int,
            droppedFrames: Int,
            arms: ArmTally = ArmTally(),
            warning: String?
        ) {
            self.verdicts = verdicts
            self.declined = declined
            self.trimmedPosts = trimmedPosts
            self.droppedFrames = droppedFrames
            self.arms = arms
            self.warning = warning
        }
    }

    // MARK: - the gate

    /// EVERYTHING THE GATE NEEDS BESIDES THE POST, measured once per pass.
    ///
    /// THE MINT AND THE EXIT ARE ONE JUDGE, and this type is what makes that
    /// true rather than intended. A lifted part is judged here at the mint —
    /// "a part that would decline is never lifted" — because on the measured
    /// feed 10 of 17 end-of-line declines were parts minted and then shot,
    /// each a lost slot and an orphaned frame. But the mint called the
    /// three-argument convenience, which defaults `assetsByID`, `shapes` and
    /// `attestedNames` away, and the consequences were not "slightly weaker":
    ///
    ///  * **THE FAVOURITE MERCY INVERTED.** Four arms spare a starred frame
    ///    (`blurSolo`, `openingBlurSolo`, `paperworkSolo`, `intimateSolo`) by
    ///    asking `assetsByID[frame]?.isFavorite`. With an empty dictionary
    ///    that reads `nil`, the mercy never applies, and a favourited frame
    ///    was REFUSED at the mint that the exit would have spared. The owner's
    ///    star is the one input the pipeline is never allowed to overrule; it
    ///    was being overruled precisely where nobody could see it.
    ///  * **THREE ARMS RAN DEAD.** `acquiredSolo` needs `shapes`, `acquiredSet`
    ///    needs `attestedNames`, and `sameMomentFrames`/`aliveClip` want the
    ///    roll's `faceAreaBar`; without them the mint waved through exactly
    ///    the parts the exit exists to refuse.
    ///  * **THE BARS WERE RE-MEASURED PER PART.** `RollBars.measure` walks
    ///    every signal in the library, and it sat inside a per-part loop.
    ///
    /// So the context is built once, by one initialiser, and both callers pass
    /// the same one. `PostVerdictAgreementTests` pins the property.
    public struct Context: Sendable {
        public let bars: RollBars
        public let assetsByID: [String: AssetRecord]
        public let shapes: SavedContentProvenance.CameraShapes?
        public let attestedNames: Set<String>
        public let faceAreaBar: Double

        /// `assets` is the whole library, not the feed's frames: the solo
        /// acquisition arm reads the roll's own camera SHAPES, which is a
        /// statistic over every attested file and not over the ones that
        /// happened to ship. Empty stands those arms down rather than
        /// measuring a distribution from a sample that is already the answer.
        public init(
            signals: [String: VisionSignals],
            assets: [AssetRecord] = [],
            faceAreaBar: Double = CoreDedupePolicy.companyFaceMinimumArea
        ) {
            self.bars = RollBars.measure(signals: signals)
            self.assetsByID = Dictionary(
                assets.map { ($0.stableID, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            self.shapes = assets.isEmpty
                ? nil
                : SavedContentProvenance.CameraShapes(assets: assets)
            // The witness index for the acquired-set lane, built once per
            // ruling — empty stands the lane down, exactly like `shapes`.
            self.attestedNames = assets.isEmpty
                    || RuleSwitches.isDisabled("verdict.acquiredSet")
                ? Set<String>()
                : ForeignWitness.attestedNamePhrases(
                    assets: assets, signals: signals
                )
            self.faceAreaBar = faceAreaBar
        }
    }

    /// The single-post entry point, on a context the caller built once.
    public static func assess(
        post: PreparedPost,
        signals: [String: VisionSignals],
        context: Context,
        configuration: TuningConfiguration
    ) -> Verdict {
        assess(
            post: post,
            signals: signals,
            bars: context.bars,
            configuration: configuration,
            assetsByID: context.assetsByID,
            shapes: context.shapes,
            attestedNames: context.attestedNames,
            faceAreaBar: context.faceAreaBar
        )
    }

    /// The single-post entry point with no roll context at all. Measures the
    /// roll's bars from `signals`, so it costs a pass over the library, and
    /// every arm that needs the library stands down — use the `Context`
    /// overload from anything inside a loop, and `rule(on:)` for a whole
    /// assembly.
    public static func assess(
        post: PreparedPost,
        signals: [String: VisionSignals],
        configuration: TuningConfiguration
    ) -> Verdict {
        assess(
            post: post,
            signals: signals,
            bars: RollBars.measure(signals: signals),
            configuration: configuration
        )
    }

    public static func assess(
        post: PreparedPost,
        signals: [String: VisionSignals],
        bars: RollBars,
        configuration: TuningConfiguration,
        assetsByID: [String: AssetRecord] = [:],
        shapes: SavedContentProvenance.CameraShapes? = nil,
        attestedNames: Set<String> = [],
        /// The roll's own frame-scale bar for "somebody is in this frame".
        /// See `RankingContext.faceAreaBar`; the default is the ceiling that
        /// bar is capped at, so an un-threaded caller asks the strictest form
        /// of the same question rather than a different one.
        faceAreaBar: Double = CoreDedupePolicy.companyFaceMinimumArea
    ) -> Verdict {
        // The counting overload, with the counts thrown away. `inout` cannot
        // carry a default, and every existing caller wants the verdict alone.
        var tally = ArmTally()
        return assess(
            post: post, signals: signals, bars: bars,
            configuration: configuration, assetsByID: assetsByID,
            shapes: shapes, attestedNames: attestedNames,
            faceAreaBar: faceAreaBar, tally: &tally
        )
    }

    /// The same gate, recording WHICH ARM fired. Identical decisions — the
    /// tally is written beside the verdict, never consulted by it.
    public static func assess(
        post: PreparedPost,
        signals: [String: VisionSignals],
        bars: RollBars,
        configuration: TuningConfiguration,
        assetsByID: [String: AssetRecord] = [:],
        shapes: SavedContentProvenance.CameraShapes? = nil,
        attestedNames: Set<String> = [],
        faceAreaBar: Double = CoreDedupePolicy.companyFaceMinimumArea,
        tally: inout ArmTally
    ) -> Verdict {
        guard !RuleSwitches.isDisabled("verdict") else { return .publish }
        // The frames the page actually draws. `withDistinctFrames` guarantees
        // this downstream; asking the distinct question here means a post that
        // ships one photograph twice is judged as the single-frame post it is.
        var seen: Set<String> = []
        let frames = post.spec.orderedAssetIDs.filter { seen.insert($0).inserted }
        guard !frames.isEmpty else { return .publish }

        if frames.count == 1 {
            if declinesAsNamelessSolo(
                post: post, frame: frames[0], signals: signals, bars: bars
            ) {
                tally.fire("namelessSolo")
                return .decline(check: "namelessSolo")
            }
            if declinesAsAcquiredSolo(
                frame: frames[0], signals: signals,
                asset: assetsByID[frames[0]], shapes: shapes
            ) {
                tally.fire("acquiredSolo")
                return .decline(check: "acquiredSolo")
            }
            if declinesAsUtilitySolo(
                frame: frames[0], signals: signals, configuration: configuration
            ) {
                tally.fire("utilitySolo")
                return .decline(check: "utilitySolo")
            }
            // A MAN IN HIS UNDERWEAR IS NOT A POSTER.
            //
            // Round 15 held the install on one photograph: a full-bleed
            // hero at slot 29 of the opening stretch, "A shirtless man
            // wearing black Puma underwear and a black watch standing on a
            // bed in a room with a mounted TV…". His own camera wrote it,
            // with GPS, so every provenance wall rightly passed it — the
            // defect was never the frame, it was the SEAT. The same
            // photograph rides four-up inside a May telling in the ablated
            // build, where it is context and reads as one, and that is
            // where it belongs. So the solo lane refuses it and nothing
            // else does: the frame stays in the library, stays groupable,
            // and only the whole-page billing is withdrawn.
            //
            // Words only — the describer's garment noun, or a vision label
            // that IS one of those words. No skin, no pose, no body: those
            // would be a new taxonomy, and this is one vocabulary asked in
            // one more place. A favourite is spared exactly as the blur and
            // paperwork arms spare one: a starred frame is the owner saying
            // he wants this page.
            //
            // THE VOCABULARY IS COUNTED BEFORE THE MERCY. A favourited frame
            // whose sentence says "underwear" is the arm WORKING and being
            // overruled; a pass in which the words never matched at all is the
            // arm dead. Only the first of those two should ever be quiet, and
            // a counter placed after the favourite test could not tell them
            // apart. Same shape for every word-list arm below.
            if !RuleSwitches.isDisabled("verdict.intimateSoloStandsDown"),
               DescriptionEditor.speaksIntimateClothing(
                   signals[frames[0]]?.sceneDescription ?? ""
               ) || DescriptionEditor.labelsSpeakIntimateClothing(
                   (signals[frames[0]]?.sceneLabels ?? []).map(\.label)
               ) {
                tally.fire("intimateSolo")
                if assetsByID[frames[0]]?.isFavorite != true {
                    return .decline(check: "intimateSolo")
                }
            }
            // The describer's own sentence as provenance: a solo whose one
            // frame it calls a screenshot or a chat capture is junk the
            // metadata missed — the audited feed gave a whole page to a
            // chat capture and built the headline from its text bubble.
            if let sentence = signals[frames[0]]?.sceneDescription {
                let judgment = DescriptionEditor.judge(
                    orderedMemberIDs: [frames[0]],
                    descriptions: [frames[0]: sentence]
                )
                // ITS OWN LABEL. This said `utilitySolo` and so did the
                // text-geometry arm above it and the paperwork arm below it:
                // three vocabularies, one word in the histogram, and no way to
                // tell which of them was doing the work.
                if !judgment.screenSmellFrames.isEmpty {
                    tally.fire("screenSmellSolo")
                    return .decline(check: "screenSmellSolo")
                }
                // A solo whose ONE frame the describer calls whole-frame
                // blur is a full page showing nothing: "here more than
                // once, Hveragerði" shipped over a smear no one could
                // read. A full page carries a lower bar than a trim — the
                // double-evidence conviction always declines, and a plain
                // opening-blur sentence declines too when the frame holds
                // no face (a blurry frame OF someone is a moment; a blurry
                // frame of nobody is a wasted page). A favourite stays.
                //
                // TWO ARMS, TWO LABELS: the double-evidence conviction and
                // the plain opening-blur sentence are different evidence at
                // different bars, and both said `blurSolo`.
                let sparedByAStar = assetsByID[frames[0]]?.isFavorite == true
                if !judgment.blurFrames.isEmpty {
                    tally.fire("blurSolo")
                    if !sparedByAStar { return .decline(check: "blurSolo") }
                }
                if DescriptionEditor.isWholeFrameBlur(sentence),
                   (signals[frames[0]]?.faceCount ?? 0) == 0 {
                    tally.fire("openingBlurSolo")
                    if !sparedByAStar {
                        return .decline(check: "openingBlurSolo")
                    }
                }
                // A full page of paperwork: a solo whose sentence
                // carries two or more documentation nouns and no face
                // is the REHAU ceiling, the projector slide — the
                // outlier arm's vocabulary, applied where there are no
                // siblings to be an outlier FROM.
                if DescriptionEditor.documentationHits(sentence) >= 2,
                   (signals[frames[0]]?.faceCount ?? 0) == 0 {
                    tally.fire("paperworkSolo")
                    if !sparedByAStar {
                        return .decline(check: "paperworkSolo")
                    }
                }
            }
            return .publish
        }
        // NEVER A LONE CARD, IN THE PLURAL. The download-session middle
        // band survives the wall "carrying the flag" on the structural
        // promise that assembly never gives it a lone card — but two
        // flagged frames dodge that as a pair: a saved Newcastle portrait
        // and the transfer-announcement photo shipped together as
        // "evidence of newcastle united". A post whose EVERY frame is
        // headerless and GPS-less, where any described member speaks only
        // names no attested frame ever vouched, is the save binge shipping
        // as a post. A favourite anywhere spares it, and a roll without
        // the attestation norm never arms (the index arrives empty).
        if !RuleSwitches.isDisabled("verdict.acquiredSet"),
           !attestedNames.isEmpty,
           frames.count >= 2,
           frames.allSatisfy({ id in
               guard let asset = assetsByID[id] else { return false }
               // Photos must be PROVEN headerless; a video may ride at
               // unread, because video headers are the class the reader earns
               // last (and the harness cannot earn at all) — but a single
               // attested frame of either kind re-classes the whole set, and
               // an unread header never convicts alone: the set still needs
               // its proven-headerless photos and its unattested names.
               let provenance = asset.provenance
               let headerless = asset.mediaType == .video
                   ? !provenance.headerAttested
                   : provenance.headerProvenAbsent
               return headerless
                   && !provenance.hasCaptureCoordinate
                   && !asset.isFavorite
           }),
           frames.contains(where: {
               assetsByID[$0]?.provenance.headerProvenAbsent == true
           }),
           frames.contains(where: { id in
               guard let asset = assetsByID[id] else { return false }
               // THE CONVICTING READING OF THE HEADER, spelled here because
               // the wall's rescue qualification hands the same witness a
               // LENIENT one. A gate that refuses a whole page may lean on
               // read evidence only; that difference used to be hidden inside
               // `ForeignWitness` and worked around by forging a record.
               return ForeignWitness.speaksOnlyUnattestedNames(
                   asset,
                   headerless: asset.provenance.headerProvenAbsent,
                   sentence: signals[id]?.sceneDescription,
                   attested: attestedNames
               )
           }) {
            tally.fire("acquiredSet")
            return .decline(check: "acquiredSet")
        }
        // ONE MOMENT IS NOT A STORY (wave G, G2) — the cross-cutting arm.
        //
        // Generation refuses this shape at the mint, where the cluster's hero
        // lane still catches the better frame. But a post can ARRIVE at this
        // shape after generation is over: the budget wall folds, the two
        // absorbs re-home frames, the coherence split cuts an island out of a
        // bag, and the month merge repackages. None of those paths re-asks the
        // question, and the five confessed pairs on his live queue prove
        // nothing downstream was asking it.
        //
        // A HERO IS EXEMPT BY CONSTRUCTION (one frame never reaches here), and
        // so is `thenAndNow`, whose whole subject IS one thing seen twice.
        // A favourite anywhere spares the post: the owner outranks the clock.
        if !RuleSwitches.isDisabled("verdict.singleMomentPost"),
           frames.count >= 2,
           post.spec.archetype != .thenAndNow,
           !frames.contains(where: { assetsByID[$0]?.isFavorite == true }),
           isOneMoment(frames, signals: signals, assetsByID: assetsByID,
                       configuration: configuration,
                       faceAreaBar: faceAreaBar) {
            tally.fire("singleMomentPost")
            return .decline(check: "singleMomentPost")
        }
        return worstFrameVerdict(
            post: post, frames: frames, signals: signals,
            bars: bars, configuration: configuration,
            assetsByID: assetsByID, faceAreaBar: faceAreaBar,
            tally: &tally
        )
    }

    /// IS THIS WHOLE POST ONE MOMENT? Two arms, because the class has two
    /// shapes and only one of them is visible to pixels.
    ///
    /// **THE PAIR ARM — the clock alone.** Two frames that never leave one
    /// sitting are the confessed sin: all five of the posts that admitted it
    /// in their own headlines on his live queue ("one moment, two frames",
    /// "twice, for safety", "the second one is barely different") are bursts
    /// of TWO spanning 24–57 seconds. Pixels cannot reach them — measured,
    /// those five pairs sit 0.54–0.90 apart in the 768-d space against a
    /// same-day baseline median of 0.805, and every earlier attempt to catch
    /// this class with a distance is recorded in this tree as a zero-fire. The
    /// clock can (AUC 0.958 against the print's 0.946 on exactly this
    /// question). The bar is `sittingChainGap`, the codebase's own fitted
    /// answer to "still the same beat", and the arm is deliberately restricted
    /// to a PAIR: L1 licenses a sitting to give a post up to three frames, and
    /// a rule here that convicted three would be legislating against a law the
    /// feed is already scored on.
    ///
    /// **THE BLOB ARM — complete linkage over `isSameMomentOnPage`.** Above a
    /// pair the question is different: not "is this a retake" but "is this
    /// post a single photograph told three ways". Complete rather than single
    /// linkage on purpose — single linkage chains, and a brisk seven-minute
    /// run collapses one pair at a time into "one moment", which is a real
    /// sequence convicted for being shot fast. Every pair must agree, on both
    /// the clock AND the embedding, which is the joint test absorption already
    /// obeys at 87% owner agreement. A frame the vector space cannot judge is
    /// never called a repeat, so an unjudgeable pair spares the post.
    static func isOneMoment(
        _ frames: [String],
        signals: [String: VisionSignals],
        assetsByID: [String: AssetRecord],
        configuration: TuningConfiguration,
        faceAreaBar: Double = CoreDedupePolicy.companyFaceMinimumArea
    ) -> Bool {
        guard frames.count >= 2 else { return false }
        var dated: [(Date, [Double]?)] = []
        dated.reserveCapacity(frames.count)
        for id in frames {
            guard let asset = assetsByID[id] else { return false }
            dated.append((asset.creationDate, signals[id]?.featureVector))
        }
        if dated.count == 2 {
            // A SHOOT IS NOT ONE MOMENT (H1). The pair arm reads the clock
            // alone, which is right for a shutter fired twice at one picture
            // and wrong for the two set-ups of a photoshoot — and this gate
            // DELETES what it convicts, because nothing replaces a decline.
            // The cast test is the same one the mint uses.
            let pair = frames.compactMap { assetsByID[$0] }
            if pair.count == 2, PostCandidateGenerator.isPhotoshoot(
                pair,
                signals: signals,
                placeKilometres: configuration.occasionMergeMaximumKilometers
            ) {
                return false
            }
            return abs(dated[0].0.timeIntervalSince(dated[1].0))
                <= PostCandidateGenerator.sittingChainGap
        }
        for left in 0..<(dated.count - 1) {
            for right in (left + 1)..<dated.count {
                guard CoreDedupePolicy.isSameMomentOnPage(
                    lhsDate: dated[left].0,
                    lhsVector: dated[left].1,
                    rhsDate: dated[right].0,
                    rhsVector: dated[right].1,
                    configuration: configuration
                ) else { return false }
            }
        }
        return true
    }

    /// Every verdict for one assembly, with the bars measured once.
    /// `assets` is the whole library, not the feed's frames: the two solo
    /// provenance arms below read the roll's own camera SHAPES, which is a
    /// statistic over every attested file and not over the ones that happened
    /// to ship. Empty stands the acquisition arm down rather than measuring a
    /// distribution from a sample that is already the answer.
    public static func rule(
        on posts: [PreparedPost],
        signals: [String: VisionSignals],
        configuration: TuningConfiguration,
        assets: [AssetRecord] = [],
        /// See `assess`. Handed over from generation through the ranker so
        /// every stage asks "is somebody in this" at one bar.
        faceAreaBar: Double = CoreDedupePolicy.companyFaceMinimumArea
    ) -> Ruling {
        let context = Context(
            signals: signals, assets: assets, faceAreaBar: faceAreaBar
        )
        let bars = context.bars
        let assetsByID = context.assetsByID
        let shapes = context.shapes
        let attestedNames = context.attestedNames
        // ONE SITTING, ONE HERO. The within-post twin arms cannot see two
        // SOLO posts minted from one shutter-burst — the bolt-cutter pair
        // shipped as two heroes twelve slots apart, wearing two captions of
        // which one named an object that is not in the frame. Judged here
        // because this is the one gate that sees every assembled post at
        // once. TRUTH PICKS THE SURVIVOR: a bare-date caption is never
        // wrong, so when the named caption's own noun appears in neither
        // sentence, the date-captioned twin is the one that stays.
        var sittingTwinDeclines: Set<Int> = []
        if !RuleSwitches.isDisabled("verdict.sittingTwinPosts") {
            struct SoloCard {
                let index: Int
                /// OPTIONAL since 0822. The card used to require a banked
                /// sentence, which made the whole arm STAND DOWN on any roll
                /// the describer had not reached — the morning after the
                /// caption cut, his own Start Over rescan shipped SEVEN solo
                /// twin pairs (2–40 s apart) because no solo had a sentence
                /// yet and none ever became a card. Text is evidence when it
                /// exists; its absence must not be an alibi.
                let sentence: String?
                let assetID: String
                let date: Date
                let faces: Int
                let aesthetic: Double
                let namesNothing: Bool
                let headline: String
            }
            let solos: [SoloCard] = posts.enumerated().compactMap { index, post in
                var seen: Set<String> = []
                let frames = post.spec.orderedAssetIDs.filter { seen.insert($0).inserted }
                guard frames.count == 1, let only = frames.first,
                      let asset = assetsByID[only], !asset.isFavorite
                else { return nil }
                return SoloCard(
                    index: index,
                    sentence: signals[only]?.sceneDescription,
                    assetID: only,
                    date: asset.creationDate,
                    faces: signals[only]?.faceCount ?? 0,
                    aesthetic: signals[only]?.aestheticScore ?? 0,
                    namesNothing: post.spec.captionNamesNothing ?? false,
                    headline: post.spec.headline
                )
            }
            for i in solos.indices {
                for j in solos.indices where j > i {
                    let a = solos[i], b = solos[j]
                    guard !sittingTwinDeclines.contains(a.index),
                          !sittingTwinDeclines.contains(b.index),
                          abs(a.date.timeIntervalSince(b.date)) <= 180
                    else { continue }
                    // THE SHOOT MERCY (H1). Two solo posts inside one sitting
                    // whose CAST changed between them are not one moment
                    // minted twice — they are two set-ups of one photoshoot,
                    // and declining either deletes a shot. His January family
                    // pair (three faces, then four, fifty-seven seconds
                    // apart) was convicted here: the old face mercy asked for
                    // a 1.5x ratio and three-to-four is 1.33. The law that
                    // decides this at the mint decides it here, from the same
                    // stored face geometry, so the gate and the mint cannot
                    // disagree about what a shoot is. The right answer is
                    // still the merged post upstream; this only stops the
                    // backstop from taking a shot out when the merge missed.
                    if let assetA = assetsByID[a.assetID],
                       let assetB = assetsByID[b.assetID],
                       PostCandidateGenerator.castChanged(
                           assetA, assetB,
                           signals: signals
                       ) {
                        continue
                    }
                    // Text convicts alone at 0.4. Below that, the CLOCK
                    // does: two lone-frame posts whose frames are under a
                    // minute apart are one moment minted twice by
                    // construction — the bolt-cutter pair sat 8 seconds
                    // apart while its two sentences hallucinated different
                    // tools (J=0.29). A weak semantic overlap (0.2) keeps
                    // two genuinely different portraits from one minute
                    // apart safe, and the regroup mercy below still
                    // arbitrates people.
                    // THREE CONVICTIONS, ONE LADDER. With two sentences in
                    // hand the text convicts alone at 0.4, or corroborates
                    // the clock at 0.2 under a minute — unchanged. With
                    // either sentence missing the CLOCK convicts alone, but
                    // only inside the tight window where two lone posts are
                    // one moment BY CONSTRUCTION (≤ 60 s; the seven morning
                    // pairs sat 2–40 s apart). Between 60 and 180 s with no
                    // text the arm stands down — that is a gap two genuine
                    // portraits can honestly own, and silence must not
                    // convict what it cannot read.
                    let gap = abs(a.date.timeIntervalSince(b.date))
                    let convicted: Bool
                    if let sa = a.sentence, let sb = b.sentence {
                        let textTwin = DescriptionEditor.sentencesTwin(
                            sa, sb, bar: 0.4
                        )
                        let momentTwin = !textTwin && gap <= 60
                            && DescriptionEditor.sentencesTwin(sa, sb, bar: 0.2)
                        convicted = textTwin || momentTwin
                    } else {
                        convicted = gap <= 60
                    }
                    guard convicted else { continue }
                    // The regroup mercy, exactly as the within-post tier
                    // applies it. Without two sentences the people signature
                    // cannot be read, so a face-count difference spares on
                    // its own — mercy widens when evidence narrows, never
                    // the conviction.
                    let hi = max(a.faces, b.faces), lo = min(a.faces, b.faces)
                    let facesDiffer = hi - lo >= 2
                        || (lo >= 1 && Double(hi) / Double(lo) >= 1.5)
                    if facesDiffer {
                        if let sa = a.sentence, let sb = b.sentence {
                            if DescriptionEditor.peopleSignature(sa)
                                != DescriptionEditor.peopleSignature(sb) {
                                continue
                            }
                        } else {
                            continue
                        }
                    }
                    // Truth picks the survivor: keep the pair member whose
                    // caption the sentences can stand behind.
                    // Vouched by the OTHER take's sentence, never its
                    // own: "the metal barbell" came from its own frame's
                    // hallucination and must not testify for itself. Two
                    // independent looks at one instant either agree on a
                    // noun or the noun is not trusted.
                    // English headlines are right-headed: "here for the
                    // metal barbell" claims a barbell, and "metal" in the
                    // witness must not vouch it. The extraction and the
                    // vouching test live in `DescriptionEditor` so the
                    // storefront guard asks the identical question.
                    func vouched(_ card: SoloCard, by witness: SoloCard) -> Bool {
                        guard !card.namesNothing,
                              let head = DescriptionEditor.headlineSubject(card.headline),
                              let testimony = witness.sentence
                        else { return true }
                        return DescriptionEditor.sentenceVouches(
                            testimony, subject: head
                        )
                    }
                    // With sentences, truth picks the survivor as before.
                    // Without, the opener law does: life first, then quality
                    // — the same (faces, aesthetic) pair G6 opens posts with.
                    let dropA: Bool
                    if a.sentence != nil, b.sentence != nil {
                        dropA = !vouched(a, by: b) && vouched(b, by: a)
                    } else if a.faces != b.faces {
                        dropA = a.faces < b.faces
                    } else {
                        dropA = a.aesthetic < b.aesthetic
                    }
                    sittingTwinDeclines.insert(dropA ? a.index : b.index)
                }
            }
        }
        var verdicts: [Verdict] = []
        verdicts.reserveCapacity(posts.count)
        var declinedByCheck: [String: Int] = [:]
        var trimmedPosts = 0
        var droppedFrames = 0
        var tally = ArmTally()
        tally.fire("sittingTwinPost", times: sittingTwinDeclines.count)
        for (postIndex, post) in posts.enumerated() {
            if sittingTwinDeclines.contains(postIndex) {
                verdicts.append(.decline(check: "sittingTwinPost"))
                declinedByCheck["sittingTwinPost", default: 0] += 1
                continue
            }
            let verdict = assess(
                post: post, signals: signals, bars: bars,
                configuration: configuration,
                assetsByID: assetsByID, shapes: shapes,
                attestedNames: attestedNames,
                faceAreaBar: faceAreaBar,
                tally: &tally
            )
            switch verdict {
            case .publish:
                break
            case .decline(let check):
                declinedByCheck[check, default: 0] += 1
            case .trim(let dropping, _):
                trimmedPosts += 1
                droppedFrames += dropping.count
            }
            verdicts.append(verdict)
        }
        let declined = declinedByCheck.values.reduce(0, +)
        // HOW MANY POSTS WERE DESCRIBED AT ALL, because it is the difference
        // between "the word lists are dead" and "there were no words". Every
        // word-list arm reads `sceneDescription`, and on a roll the describer
        // never reached they are all silent for a reason that is not rot.
        let describedPosts = posts.filter { post in
            post.spec.orderedAssetIDs.contains {
                (signals[$0]?.sceneDescription?.isEmpty == false)
            }
        }.count
        var warning: String?
        if declined > 0 || trimmedPosts > 0 || !tally.isEmpty {
            let breakdown = declinedByCheck.sorted { $0.key < $1.key }
                .map { "\($0.key) \($0.value)" }
                .joined(separator: ", ")
            // THE FEED GETS SHORTER, AND THE WARNING SAYS SO. An earlier
            // draft of this sentence promised the slot went "to the next-best
            // candidate rather than being lost" — which is what a gate placed
            // BEFORE selection would do, and is not what this one does. The
            // gate runs after the greedy loop, because that is the first
            // moment the finished post exists (see the call site). Measured on
            // the reference roll: 129 posts in, 125 out. A warning that
            // describes a cost the run did not pay is worse than no warning.
            let barsNote = "the roll's own bars, over \(bars.population) scored"
                + " frames: aesthetic floor"
                + (bars.aestheticFloor.map { String(format: " %.3f", $0) }
                    ?? " unmeasurable")
                + ", median top label"
                + (bars.topLabelConfidenceMedian
                    .map { String(format: " %.3f", $0) } ?? " unmeasurable")
            // WHICH ARM, AND WHICH ARM SAID NOTHING. The decline breakdown
            // above counts POSTS REFUSED; the tally counts ARMS THAT FIRED,
            // including the ones a favourite then overruled and the editor
            // arms whose frames the archetype floor kept. The two disagree by
            // design, and the gap is the mercy budget.
            //
            // The silent list is the point. Eight of this gate's arms decide
            // on a hand-written word list, and a word list does not degrade
            // gracefully — it matches or it does not. When the describer's
            // vocabulary moves, or a prompt changes, the list stops convicting
            // and every fixture test still passes. A zero here on a roll with
            // descriptions is a dead rule, made visible on the pass it died.
            let armNote = tally.isEmpty
                ? " No arm fired."
                : " Arms fired: \(tally.report)."
            let silent = tally.silentWordListArms
            let silentNote = (silent.isEmpty || describedPosts == 0)
                ? (describedPosts == 0
                    ? " No post carried a description, so the word-list arms"
                        + " could not have fired."
                    : "")
                : " SILENT word-list arm(s) over \(describedPosts) described"
                    + " post(s): \(silent.joined(separator: ", "))."
            warning = "publication verdict: \(declined) of \(posts.count)"
                + " assembled posts were declined"
                + (breakdown.isEmpty ? "" : " (\(breakdown))")
                + " and \(trimmedPosts) were trimmed of \(droppedFrames)"
                + " frame(s). The feed ships \(declined) post(s) SHORTER —"
                + " this gate runs after selection is closed, so a declined"
                + " post is not replaced.\(armNote)\(silentNote) \(barsNote)."
        }
        return Ruling(
            verdicts: verdicts,
            declined: declined,
            trimmedPosts: trimmedPosts,
            droppedFrames: droppedFrames,
            arms: tally,
            warning: warning
        )
    }

    // MARK: - check 1: namelessSolo

    /// A whole full-bleed page given to a photograph nothing can name.
    ///
    /// Five conditions, and the conjunction is deliberately narrow because the
    /// cost of a false refusal is a lost memory. The post must be ONE frame,
    /// that frame must hold no face, no model description and no caption
    /// label, and the classifier must be less sure about it than it usually is
    /// about this roll. A fjord passes on its label confidence; a portrait
    /// passes on its face; a described plate of food passes on its sentence.
    ///
    /// THE `labels` CLAUSE IS WHAT MAKES IT SAFE, and it was added because the
    /// commissioned rule without it declined a real post. Measured on the
    /// reference feed: the confidence test alone refuses "Vogar, 2024" — a
    /// landscape hero whose top label reads 0.57 against the 0.830 median but
    /// whose sheet carries `outdoor, land, hill` and can therefore say
    /// something true. With the clause the check refuses four posts, and all
    /// four carry an EMPTY sheet: "From Keflavík" (0.49), "Hveragerði in
    /// September" (0.70), "Old Trafford" (0.72) and "From Universal City"
    /// (0.73). Every one of them is a lone frame headlined by its coordinate,
    /// which is exactly the ceiling post's failure.
    ///
    /// WHAT IT COSTS, run alone on the reference roll: the feed goes 129 -> 125
    /// posts and 45 -> 41 single-frame posts, and two whole moments go with it
    /// (66 -> 64). Those two are moments where the declined frame was the only
    /// AVAILABLE one the roll had — `maximumAssetUsesPerFeed` is 1, so every
    /// refusal here is the last shipped copy of itself. Four fewer lone
    /// nameless pages against two moments that were only ever one frame of a
    /// moment: that is the whole trade, and it is his own standing complaint
    /// about single-frame posts on the winning side of it.
    private static func declinesAsNamelessSolo(
        post: PreparedPost,
        frame: String,
        signals: [String: VisionSignals],
        bars: RollBars
    ) -> Bool {
        guard !RuleSwitches.isDisabled("verdict.namelessSolo"),
              let bar = bars.topLabelConfidenceMedian,
              // No signal is no evidence. See the type's own note on mid-pass.
              let signal = signals[frame]
        else { return false }
        let inputs = post.candidate.captionInputs
        guard inputs.labels.isEmpty,
              faceCount(signal) == 0,
              signal.sceneDescription == nil,
              inputs.sceneDescription == nil,
              let top = topLabelConfidence(signal)
        else { return false }
        return top < bar
    }

    /// The ablation names for the two solo arms, carried here so the loop and
    /// the tests read one list rather than two string literals that drift.
    public static let soloArmSwitchNames = [
        "verdict.acquiredSolo", "verdict.utilitySolo",
        "verdict.intimateSoloStandsDown",
    ]

    // MARK: - checks 1b/1c: the two solo arms, and why they are HERE

    /// WHY BOTH OF THE NEXT TWO CHECKS LIVE IN THIS FILE AND NOT AT THE WALL.
    ///
    /// The owner's 0814 feed leaked two frames that no wall should have
    /// passed: a saved picture of a racing driver (post 11, "from november
    /// 12") and a photograph of a lecture slide (post 81, "a monday in
    /// september"). Both were traced through the shipped pipeline against his
    /// own evening index, and they are ONE defect wearing two hats.
    ///
    /// The junk wall convicts both. `isSavedMediaWithoutContext` returns true
    /// for the driver — 1200x1199 against a library whose median photo is
    /// 2531 long, no GPS on a roll where 89% of big photos carry it, no
    /// capture within three hours, two session companions — and
    /// `junkAttribution` returns `semantic.textOrDocument` for the lecture,
    /// whose text geometry covers 0.488 of the frame against a 0.22 bar.
    /// Neither wall ever ran. The learned probe scored the driver 0.2268 and
    /// the lecture 0.2171 against a keep bar of 0.30, and the rescue clause
    /// `continue`s: a vouch from the probe is final, and every provenance and
    /// text-geometry wall downstream of it is skipped.
    ///
    /// THE OBVIOUS FIX IS WRONG, and it was measured before it was rejected.
    /// Letting provenance overrule the probe's rescue outright moves 51 frames
    /// on this roll, 37 of them SHIPPED — and they are his dogs (`animal,
    /// canine, dog` at 0.055 and 0.053), his landscapes (`outdoor, land,
    /// grass` at 0.011 to 0.079), his people. His headerless small-format
    /// frames are overwhelmingly old real photographs, exactly as
    /// `SavedContentProvenance` has always warned, and a rule that convicts
    /// them to catch one press photograph is the blanket wall the doctrine
    /// forbids.
    ///
    /// What is true of the driver and the lecture and NOT of the dogs is that
    /// each was given a WHOLE PAGE ALONE. That is the narrowest place the
    /// defect is real: inside a six-frame day the probe's rescue costs one
    /// frame among five that vouch for it, and a solo has no company to check
    /// it. This gate is the only one that knows a post is a solo, so this is
    /// where the two arms go. Measured on the reference feed: 38 solo posts,
    /// of which these two arms decline 6 — and every multi-frame post on the
    /// feed is untouched by construction.

    /// A whole page given to a file this library's own cameras did not write.
    ///
    /// `SavedContentProvenance` already owns the question and answers it from
    /// provenance alone: a stated screenshot or screen-recording or web-saved
    /// still, or — the arm that catches the driver — a file whose header names
    /// no camera AND whose pixel shape is one no attested frame in this
    /// library was ever produced at. THE FIRST CONJUNCT IS THE ONE DOING THE
    /// WORK, and the honest number is now written where it is measured: the
    /// shape test convicts 413 of the 419 headerless stills on this roll, so
    /// what makes `.saved` rare is how rarely the OS STATES that a file has no
    /// camera header — nil, the answer for 14,504 of these assets, never
    /// reaches the test at all. Read `SavedContentProvenance.verdict` before
    /// leaning on this arm any harder than the solo confinement below.
    ///
    /// THE COMPANY CLAUSE IS WHAT MAKES IT SAFE. A photograph a friend sent
    /// him is acquired by exactly the same provenance and is a real memory,
    /// and what separates it from a press save is that somebody is IN it at
    /// real frame scale. The driver's one face fills 0.69% of the frame — it
    /// is a face ON the photograph, not company in the room — which is the
    /// distinction `CoreDedupePolicy.hasCompanyInFrame` already draws for the
    /// walls, reused here rather than restated. Safe in the sense of
    /// FALSE-NEGATIVE: the doc on that function carries the measurement, and
    /// face size does not predict provenance at all on this roll. The clause
    /// buys mercy, not evidence, which is why it is allowed to rebut a shape
    /// INFERENCE and would have no business rebutting a stated screenshot.
    ///
    /// Measured on his evening feed: 7 of the 38 solo posts read `.saved`, and
    /// the company clause spares 2 of them ("april 1, 2026" and "starred at
    /// the time", both carrying a real-sized face). Five decline, and the two
    /// this run can name from their own signals are the driver and a 629x880
    /// `recreation, sport, ballgames` frame headlined "Manchester City Centre
    /// in April" — the same saved-football class the owner has complained
    /// about twice.
    private static func declinesAsAcquiredSolo(
        frame: String,
        signals: [String: VisionSignals],
        asset: AssetRecord?,
        shapes: SavedContentProvenance.CameraShapes?
    ) -> Bool {
        guard !RuleSwitches.isDisabled("verdict.acquiredSolo"),
              let asset,
              // No shapes is a library too small to have a camera vocabulary,
              // and the whole point of the instrument is that it is measured
              // rather than assumed. It stands down; it does not guess.
              let shapes, shapes.isUsable,
              SavedContentProvenance.verdict(for: asset, shapes: shapes) == .saved,
              // No signal is no evidence, exactly as in `namelessSolo`: a
              // mid-pass frame nobody has looked at cannot be convicted of
              // having nobody in it.
              let signal = signals[frame]
        else { return false }
        // MERCY REBUTS AN INFERENCE, NEVER A STATED SCREENSHOT — this arm's
        // own doc has said so from the start, and the clause did not enforce
        // it: a Snapchat chat screenshot took a whole page because the
        // mirror selfie in it read as company. A stated screenshot, screen
        // recording or web-save gets no mercy at all. Stated-headerless
        // stops here: a goalkeeper press save and a friend's sent portrait
        // are byte-for-byte the same provenance with one real-scale face
        // each (the pinned airDroppedPhotographOfPeopleSurvives doctrine),
        // and only the DESCRIBER can tell "a goalkeeper in kit" from "a man
        // at a table" — that separation belongs to the editor lane, not to a
        // face-count guess.
        //
        // The third hand-copy of the stated-acquisition disjunction lived on
        // these five lines; it reads `ProvenanceVerdict` now.
        if asset.provenance.statesAcquisition { return true }
        return !CoreDedupePolicy.hasCompanyInFrame(signal)
    }

    /// A whole page given to a written surface — a slide, a whiteboard, a
    /// screen, a page of text.
    ///
    /// The roll's own utility vocabulary decides, not a list typed here.
    /// `CoreDedupePolicy.junkAttribution` is the pipeline's existing name for
    /// "which wall condemns this frame, and why", and this arm admits only its
    /// text-and-screen family: the `utilityVision.*` rules and
    /// `semantic.textOrDocument` and `semantic.photographedScreen`. It
    /// deliberately does NOT admit `semantic.utilityTopLabel(...)` or
    /// `semantic.documentationScene`, which convict on what the SUBJECT is
    /// rather than on writing and screens, and which fire on 404 frames of
    /// this roll against 15 for the text rule — a solo arm resting on those
    /// would be a semantic wall in a gate's clothing.
    ///
    /// WHY `namelessSolo` COULD NOT CATCH IT. That check requires an empty
    /// caption sheet and a below-median top label, and the lecture frame has
    /// neither: `people` and `adult` both read 0.871 against this roll's 0.835
    /// median, because there is a lecturer standing in front of the slide. It
    /// is not a post that names nothing — it is a post that names the wrong
    /// thing. Utility is a different question from anonymity and needs its own
    /// arm, which is the owner's point 11 in one sentence.
    ///
    /// The company clause is the same one the acquisition arm uses and does
    /// the same job: the lecturer's face fills 0.23% of the frame, so nobody
    /// is in the room with the camera — while a photograph of a friend at a
    /// whiteboard, or the owner in front of his own slide, keeps its page.
    ///
    /// Measured on his evening feed: 1 of the 38 solo posts declines here, and
    /// it is "a monday in september" — the lecture.
    private static func declinesAsUtilitySolo(
        frame: String,
        signals: [String: VisionSignals],
        configuration: TuningConfiguration
    ) -> Bool {
        guard !RuleSwitches.isDisabled("verdict.utilitySolo"),
              let signal = signals[frame],
              let rule = CoreDedupePolicy.junkAttribution(
                  signal, configuration: configuration
              ),
              rule.hasPrefix("utilityVision.")
                  || rule == "semantic.textOrDocument"
                  || rule == "semantic.photographedScreen"
        else { return false }
        return !CoreDedupePolicy.hasCompanyInFrame(signal)
    }

    // MARK: - check 2: worstFrame

    /// The frame that should never have been in the post.
    ///
    /// The audit found 0.17 and 0.22 aesthetics riding inside shipped posts,
    /// against a shipped-frame p10 of 0.659. These are not merely the weakest
    /// of a good set; they are frames the roll itself puts in its bottom
    /// twentieth. A post is trimmed of them when it can still stand up
    /// afterwards and declined when it cannot, because a story that is only a
    /// story because of its worst frame is not a story.
    ///
    /// Measured on the reference feed at the shipped bar: five posts trimmed,
    /// six frames dropped (0.17, 0.17, 0.22, 0.25, 0.25, 0.26), none declined.
    /// See `RollBars.aestheticFloorPercentile` for what the wider bar cost and
    /// why it was not kept.
    private static func worstFrameVerdict(
        post: PreparedPost,
        frames: [String],
        signals: [String: VisionSignals],
        bars: RollBars,
        configuration: TuningConfiguration,
        assetsByID: [String: AssetRecord] = [:],
        faceAreaBar: Double = CoreDedupePolicy.companyFaceMinimumArea,
        tally: inout ArmTally
    ) -> Verdict {
        // THE EDITOR SPEAKS FIRST, because its convictions are about what
        // frames ARE, not how they score. A described member that repeats a
        // sibling's sentence verbatim, or shares meaning with nobody in the
        // post, is a swipe without content whatever its aesthetic — the
        // measured audit put 24 of 31 shipped defects in exactly these two
        // shapes (the three identical schnitzels, the ceiling-bug shot
        // inside a dog day, the same clip on two pages). Inert until the
        // sweep describes; deterministic, so the Mac and the phone agree.
        var doomed: [String] = []
        if !RuleSwitches.isDisabled("verdict.editorTrims") {
            let descriptions = frames.reduce(into: [String: String]()) {
                if let sentence = signals[$1]?.sceneDescription {
                    $0[$1] = sentence
                }
            }
            if !descriptions.isEmpty {
                let judgment = DescriptionEditor.judge(
                    orderedMemberIDs: frames,
                    descriptions: descriptions,
                    captureDates: frames.reduce(into: [String: Date]()) {
                        if let asset = assetsByID[$1] {
                            $0[$1] = asset.creationDate
                        }
                    },
                    faceCounts: frames.reduce(into: [String: Int]()) {
                        if let signal = signals[$1] {
                            $0[$1] = signal.faceCount
                        }
                    }
                )
                // FOUR VOCABULARIES, FOUR COUNTERS. All four doom under the
                // single label `worstFrame`, which is right — the post is
                // trimmed, not refused for being any one thing — but it left
                // the four word lists indistinguishable in every histogram the
                // project has. Counted here, before the mercies below, so a
                // list that has quietly stopped matching the describer's
                // current vocabulary reads as the zero it is.
                tally.fire("twinFrames", times: judgment.twinFrames.count)
                tally.fire("outlierFrames", times: judgment.outlierFrames.count)
                tally.fire(
                    "screenSmellFrames", times: judgment.screenSmellFrames.count
                )
                tally.fire("blurFrames", times: judgment.blurFrames.count)
                doomed.append(contentsOf: judgment.twinFrames)
                doomed.append(contentsOf: judgment.outlierFrames)
                // Screen-smell dooms the COVER too — a chat capture is junk
                // wherever it sits, and unlike a twin there is nothing to
                // keep. A solo whose one frame smells of screens declines
                // via the archetype floor below.
                doomed.append(contentsOf: judgment.screenSmellFrames.filter {
                    !doomed.contains($0)
                })
                // Whole-frame blur dooms the cover for the same reason: a
                // smear that OPENS a post is the defect at its worst — the
                // audited feed led a fourteen-page post with one. Two
                // mercies, both measured: a favourited frame is a chosen
                // memory, and a frame the face detector can READ is not a
                // smear whatever the sentence says — "a blurry close-up of
                // a person's face with indistinct background" was a
                // readable portrait, and true smears detect zero faces.
                doomed.append(contentsOf: judgment.blurFrames.filter {
                    !doomed.contains($0)
                        && assetsByID[$0]?.isFavorite != true
                        && (signals[$0]?.faceCount ?? 0) == 0
                })
            }
        }
        // ONE MOMENT, ONE FRAME PER POST — the same measured joint test
        // absorption already obeys (87% owner-agreement inside the window
        // and under the distance), finally asked of the frames a post was
        // BORN with: the corridor portrait stacked beside its own twin on
        // one page, the arms-out zoom pair closing a post, walked in at
        // generation where nothing ever re-checked them.
        if !RuleSwitches.isDisabled("verdict.sameMomentFrames") {
            var keptMoments: [(Date, [Double]?)] = []
            for id in frames where !doomed.contains(id) {
                guard let asset = assetsByID[id] else {
                    keptMoments.append((.distantPast, nil))
                    continue
                }
                let vector = signals[id]?.featureVector
                if id != frames.first,
                   asset.isFavorite != true,
                   keptMoments.contains(where: {
                       CoreDedupePolicy.isSameMomentOnPage(
                           lhsDate: asset.creationDate,
                           lhsVector: vector,
                           rhsDate: $0.0,
                           rhsVector: $0.1,
                           configuration: configuration
                       )
                   }) {
                    tally.fire("sameMomentFrames")
                    doomed.append(id)
                } else {
                    keptMoments.append((asset.creationDate, vector))
                }
            }
        }
        // `pixelTwins` RETIRED 0822, and it paid for `gen.photoshootLaw`
        // under the rule budget. A second pixel pass sat here looking for two
        // files of one exposure at `dedupeDistance`. It could never find one:
        // `sameMomentFrames` immediately above asks `isSameMomentOnPage`,
        // whose own pixel arm is the SAME bar with a clock beside it, and it
        // runs first — so every frame this pass could have convicted is
        // already in `doomed` when it looks. Measured rather than reasoned:
        // the arm fires ZERO times on all four reference rolls (device2,
        // device3, library-bloom, lib300), and `REPLAY_DISABLE=
        // verdict.pixelTwins` returns a feed identical post-for-post and
        // frame-for-frame on all four.
        if !RuleSwitches.isDisabled("verdict.worstFrame"),
           let bar = bars.aestheticFloor {
            let beforeTheFloor = doomed.count
            // Only frames the roll has actually looked at can be convicted.
            doomed.append(contentsOf: frames.filter { id in
                guard let signal = signals[id], !doomed.contains(id)
                else { return false }
                // …AND A DARK CLIP OF YOUR FRIENDS IS NOT A BAD PHOTOGRAPH.
                //
                // The junk wall's own aesthetic floor has carried this mercy
                // since it was written — it exempts experience moments, and
                // it exempts two faces outright, in a comment that says *"a
                // dark, noisy frame of your friends is not a bad photo of a
                // landscape; it is the photo"*. This floor, the second copy
                // of the same question, carried none of it, and a roll where
                // one stage spares a frame so a later stage can convict it on
                // the identical number has not decided anything.
                //
                // The owner's clip is what the disagreement cost: 8.8 seconds
                // at Levi's, two faces at the roll's own frame scale, his
                // friend mid-scream, **aesthetic 0.099** against this roll's
                // 0.317 floor. It cleared the junk wall on the two-face
                // mercy, won its seat back at the fold, and died here — the
                // last wall in the pipeline, on the first number the owner
                // said to ignore.
                //
                // Narrower than the wall's mercy on purpose. Not every
                // two-face frame and not every experience label: a CLIP that
                // is alive (`clipIsAlive` — company in frame, inside an
                // experience), which is the class the owner named and the
                // only one where the score being read is one sampled frame of
                // something that moves. Behind `rank.aliveClipsWinSeats`.
                if let asset = assetsByID[id],
                   CoreDedupePolicy.clipIsAlive(
                       asset, signal: signal, faceBar: faceAreaBar
                   ) {
                    return false
                }
                return signal.aestheticScore < bar
            })
            tally.fire("worstFrame", times: doomed.count - beforeTheFloor)
        }
        // THE EDITOR JUDGES THE PAGE THAT SHIPS, NOT THE PAGE THAT ARRIVED.
        //
        // Measured on "somewhere in september": at the verdict the lecture
        // slide was the COVER of a four-frame post whose fourth member the
        // editor doomed — and the trim itself minted the exact slide+dog+dog
        // trio the editor convicts on sight, one line too late to be seen.
        // Every trim changes what the survivors are to each other (a new
        // cover, a new majority, a newly-alone outlier), so the editor runs
        // again over the survivors until nothing new falls. Bounded by the
        // frame count: each round dooms at least one frame or stops.
        if !RuleSwitches.isDisabled("verdict.editorTrims"),
           !RuleSwitches.isDisabled("verdict.editorConverges") {
            var stable = false
            while !stable {
                stable = true
                let survivors = frames.filter { !doomed.contains($0) }
                guard survivors.count >= 2 else { break }
                let descriptions = survivors
                    .reduce(into: [String: String]()) {
                        if let sentence = signals[$1]?.sceneDescription {
                            $0[$1] = sentence
                        }
                    }
                guard !descriptions.isEmpty else { break }
                let judgment = DescriptionEditor.judge(
                    orderedMemberIDs: survivors,
                    descriptions: descriptions,
                    captureDates: survivors.reduce(into: [String: Date]()) {
                        if let asset = assetsByID[$1] {
                            $0[$1] = asset.creationDate
                        }
                    },
                    faceCounts: survivors.reduce(into: [String: Int]()) {
                        if let signal = signals[$1] {
                            $0[$1] = signal.faceCount
                        }
                    }
                )
                // The same mercies as the first pass, arm for arm — and the
                // same four counters, because a convergence round is the arm
                // firing again on a post the trim has re-shaped, which is
                // exactly the work this loop was added to do.
                tally.fire("twinFrames", times: judgment.twinFrames.count)
                tally.fire("outlierFrames", times: judgment.outlierFrames.count)
                tally.fire(
                    "screenSmellFrames", times: judgment.screenSmellFrames.count
                )
                tally.fire("blurFrames", times: judgment.blurFrames.count)
                var round = judgment.twinFrames + judgment.outlierFrames
                round.append(contentsOf: judgment.screenSmellFrames)
                round.append(contentsOf: judgment.blurFrames.filter {
                    assetsByID[$0]?.isFavorite != true
                        && (signals[$0]?.faceCount ?? 0) == 0
                })
                for id in round where !doomed.contains(id) {
                    doomed.append(id)
                    stable = false
                }
            }
        }
        guard !doomed.isEmpty else { return .publish }
        let survivors = frames.count - doomed.count
        guard survivors >= archetypeFloor(post.spec.archetype, configuration: configuration)
        else { return .decline(check: "worstFrame") }
        return .trim(dropping: doomed, check: "worstFrame")
    }

    /// How few frames an archetype can be and still be itself.
    ///
    /// A hero IS one photograph. A then-and-now IS a pair — halve it and the
    /// only claim it makes disappears. Everything else is a story and needs
    /// whatever the profile says a story needs, which is where the number
    /// comes from rather than from here.
    static func archetypeFloor(
        _ archetype: PostArchetype,
        configuration: TuningConfiguration
    ) -> Int {
        switch archetype {
        case .heroShot: return 1
        case .thenAndNow: return 2
        default: return max(2, configuration.minimumStoryAssets)
        }
    }

    // MARK: - check 3: registerEarned

    /// May this post's copy reach for a register that claims the day MATTERED?
    ///
    /// "the start of a long run", "before this was the usual", "where the habit
    /// started" — `M2Captions.placeRelation`'s `place-first-regular` list, and
    /// its neighbours `place-once` and `place-first`. Every one of them is a
    /// sentence about significance, and significance is the one thing a
    /// coordinate cannot establish. The ceiling post wore that register on the
    /// strength of a GPS fix alone.
    ///
    /// The test is the plainest possible: the post must know something about
    /// what is IN it. A label, a face, or a sentence the model wrote from the
    /// pixels. Any one of the three earns the register; none of the three and
    /// the writer should fall back to what it can actually see, which is the
    /// date.
    ///
    /// PURE, AND NOT YET WIRED. The construction of `CaptionInputs` and the
    /// register ladder both live in files this change does not own
    /// (`M2PostGeneration`, `M2Captions`). The call site is
    /// `M2Captions.placeRelation` — the guard at the top of the momentous
    /// branches, beside the existing `allowSingleFrame` firewall. It is
    /// exposed now so the caption layer can consult it without waiting, and so
    /// the ranker's decline and the writer's refusal agree about what "this
    /// post names nothing" means.
    public static func momentousRegisterAllowed(_ inputs: CaptionInputs) -> Bool {
        guard !RuleSwitches.isDisabled("verdict.registerEarned") else { return true }
        return !inputs.labels.isEmpty
            || inputs.peopleCount > 0
            || inputs.sceneDescription != nil
    }

    // MARK: - reading a signal

    /// How sure the classifier is about its best guess for this frame.
    ///
    /// `sceneLabels` is stored sorted by confidence (`VisionSignals.init`), so
    /// the first is the best. A clip's own frames are considered too: a video
    /// can carry an empty top-level label list while its sampled frames are
    /// certain, and refusing a clip for a list it never populated would be the
    /// gate misreading its own inputs.
    static func topLabelConfidence(_ signal: VisionSignals) -> Double? {
        var best = signal.sceneLabels.first?.confidence
        for frame in signal.videoFrames {
            guard let candidate = frame.sceneLabels.first?.confidence else { continue }
            best = max(best ?? candidate, candidate)
        }
        return best
    }

    /// Faces anywhere in the frame — including inside a clip, for the same
    /// reason as above: a video of people has no `faceRects` of its own.
    static func faceCount(_ signal: VisionSignals) -> Int {
        max(
            signal.faceCount,
            signal.videoFrames.map(\.faceRects.count).max() ?? 0
        )
    }

    /// Nearest-rank percentile over an unsorted sample. Matches the convention
    /// the rest of the pipeline reports its p10/p50/p90 in.
    static func percentile(_ values: [Double], _ fraction: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let index = min(sorted.count - 1, max(0, Int(Double(sorted.count) * fraction)))
        return sorted[index]
    }
}
