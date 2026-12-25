import Foundation

/// The ablation harness for putting every hand-written rule on trial.
///
/// `REPLAY_DISABLE=wall.documentationScene,gen.staticRetake` turns named
/// rules off for one generation, so a sweep can ask the only question that
/// justifies a rule's existence: what actually breaks without it? A rule
/// whose deletion is free — coverage up or flat, junk no worse, held-out and
/// the hybrid roll clean — has no claim to its place.
///
/// This is a diagnostics seam, not a configuration surface: the app never
/// sets it, defaults never change through it, and a rule that survives its
/// trial keeps running exactly as before. Parsed once; the loop pays a set
/// lookup per call.
///
/// **A MISSPELLED SWITCH ABLATED NOTHING, SILENTLY.** `REPLAY_DISABLE` was a
/// free-form string set: `rank.occasionClaimSpanDays` (the KNOB's name, not
/// the switch's) or `verdict.sittingTwinPost` (the CHECK LABEL, not the
/// switch) both parsed, both matched nothing, and both produced a run that
/// looked like a clean ablation and was in fact the control. A sweep that
/// reports "no change without the rule" when the rule never came off is worse
/// than no sweep: it is evidence for deleting a rule that was never tested.
///
/// So the names are a REGISTRY, and `validate()` is a hard failure in the
/// harness binaries. The app never calls it — a phone that refuses to build a
/// feed because a diagnostics variable is misspelt is a worse bug than the one
/// this closes, and nothing on the phone sets `REPLAY_DISABLE` in the first
/// place. Loudness belongs where the sweeps run.
public enum RuleSwitches {
    public static let disabled: Set<String> = {
        guard let raw = ProcessInfo.processInfo.environment["REPLAY_DISABLE"]
        else { return [] }
        return Set(
            raw.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        )
    }()

    @inline(__always)
    public static func isDisabled(_ name: String) -> Bool {
        !disabled.isEmpty && disabled.contains(name)
    }

    /// EVERY SWITCH NAME THE TREE ACTUALLY ASKS ABOUT.
    ///
    /// Regenerate after adding or retiring a rule — this is a mechanical
    /// transcription of the source, never a hand-curated list, and
    /// `RuleSwitchRegistryTests` re-derives it from the tree and fails on any
    /// drift in either direction (a name here that nothing asks about is a
    /// DEAD switch, and that is a finding too):
    ///
    ///     python3 -c "$(cat <<'PY'
    ///     import re, os
    ///     names = set()
    ///     for root, _, files in os.walk('Sources'):
    ///         for f in files:
    ///             if f.endswith('.swift'):
    ///                 t = open(os.path.join(root, f)).read()
    ///                 names |= set(re.findall(r'isDisabled\(\s*"([^"]+)"\s*\)', t))
    ///     print(len(names)); print('\n'.join(sorted(names)))
    ///     PY
    ///     )"
    ///
    /// THE RULE BUDGET LIVES ON THIS COUNT. From 2026-08-20, adding switch
    /// N+1 requires retiring one — see `TUNING.md`, "The rule budget". The
    /// number below is the ledger that makes the budget checkable at a glance
    /// rather than an intention nobody can audit. The families that judged or
    /// protected a written sentence are gone with the model that wrote it.
    public static let knownNames: Set<String> = [
        // editor (9) — SPENT AGAINST THE TWENTY-SEVEN THAT LEFT WITH THE MODEL
        // (1224). One question, "would anybody stop on this photograph", asked
        // wherever a frame earns or loses its place: which frames a story
        // draws, what a post keeps, what it opens on, whether it runs, and
        // what the reader meets first. Measurements: `TUNING.md`, "The editor".
        "interest.scenery",
        "rank.editor", "rank.editorCollections", "rank.editorOpener",
        "rank.editorLooksAgain", "rank.editorRepeats", "rank.editorWithdraws", "rank.interestQuality",
        "rank.plainPictureOpens", "rank.storefront", "rank.subjectByPrint",
        // assembly (8)
        "assembly.carouselExemption", "assembly.heroAspect",
        "assembly.interestFloor", "assembly.interestFloorLone",
        "assembly.interestFloorOpener", "assembly.multiFrameExemption",
        "assembly.unsureFloorRelief", "assembly.unsureLastResort",
        // bg (1)
        "bg.finishesAnInterruptedFirstPass",
        // caption (3) — TWENTY-FIVE RETIRED IN ONE NIGHT (0821), with the
        // writer they ablated. `CaptionTemplateEngine`, `CaptionValidator`,
        // `FeedCaptionVariety`, `CaptionResolver` and the speakability oracle
        // are gone: a caption is a place and a date, so there is no register
        // ladder to ablate, no claim window to widen, no family to space and
        // no observation to prefer over flatness.
        //
        // This is the rule budget's largest single repayment. Nothing may be
        // spent against it without saying so here. The names wave (1224) spent
        // nothing: three rules in — which town (`townByPull`), a re-cut post
        // is asked again (`placeFollowsTheCut`), a few days said as days
        // (`datesSayTheirDays`) — and three out, `claimAtTheNamesScale`,
        // `gen.oneLandmarkPerPost` and `gen.venueIsNotTheShirt`. The other two
        // here guard the vote and the relation `PlaceIdentity` computes.
        "caption.datesSayTheirDays", "caption.placeFollowsTheCut",
        "caption.placeNameNeedsMemberMajority", "caption.placeRelation",
        "caption.townByPull",
        // dedupe (2)
        "dedupe.fileCopies", "dedupe.videoCopies",
        // feed (1) — the order of a new visit. It moves no post in or out, so
        // no roll's score depends on it.
        "feed.visitOrder",
        // gen (30) — `kindPartitionDrawFloor` and `kindWholePartitionPacing`
        // are SEAMS ON THE KIND-SPLIT REDESIGN, the budget's one exemption:
        // they exist to measure the repaired mint against the mint it
        // replaced, and they retire with kind-split rather than on their own.
        "gen.bagsAreYourOwnFilm",
        "gen.chapterMergeCorroborates", "gen.chaptersOwnTheirCluster",
        "gen.clipRetakeCut", "gen.dayPoolsItsFrames", "gen.eliteClipStandsAlone",
        "gen.heroAwaitsSiblings", "gen.kindPartitionDrawFloor",
        "gen.kindSittingGuard", "gen.kindSplit",
        "gen.kindWholePartitionPacing",
        "gen.landmarkNeedsEvidence", "gen.loneCardAwaitsVision",
        "gen.momentSlots", "gen.murkyCloseup", "gen.openerIsChosen",
        // `oneMintingLaw` is the ONE-TELLING-LAW master seam: ablated, the trip
        // and occasion chapter paths behave as the two forked loops did (the
        // two typed entry floors, no uncut-pool kinds, ship-on-one, no
        // ride-along, no trip corroboration). It retires with the fork it
        // prices. `mergeKeepsKinds` keeps its own name because a later run
        // still has to be able to ask it alone.
        "gen.mergeKeepsKinds", "gen.oneMintingLaw",
        "gen.pauseUndeniable", "gen.peopledDayJudgedShare",
        "gen.photoshootLaw", "gen.poolProbeVeto",
        "gen.recapProportional", "gen.retakeNeedsDeadTime",
        "gen.sameShotDraw",
        "gen.sceneLengthJustification", "gen.scrapsNeverLead",
        "gen.staticRetake", "gen.strayPosts", "gen.worthVouches",
        "gen.subSceneChapters", "gen.subSceneGates",
        "gen.tripsCorroborate",
        // generation (2)
        "generation.bagAnchor", "generation.eventClaimHonesty",
        // layout (3)
        "layout.momentPacking", "layout.packedOpener", "layout.pagePacking",
        // pack (3) — `pack.videoSharesBand` retired 0821; `pack.videoSoloOnly`
        // and `pack.pageBudget` retired 0822 with the reel itself. All three
        // were one mechanism: a clip allowed into a full-width row, a switch
        // that allowed it, and a page ceiling whose only remedy was to allow
        // it. Video-alone is law now — `PageShape.admits` takes no parameter
        // that could permit a clip in a cell — so none of the three had a page
        // left to move. They pay the budget for the vocabulary's own rules.
        "pack.oneTakePerPage", "pack.opensOnAPicture", "pack.splitEarns",
        "pack.wideClipSolo",
        // plan (2)
        "plan.finishStartedMoments", "plan.momentComplete",
        // provenance (1)
        "provenance.cameraHeaderPrior",
        // own life (2) — paid for out of the eighteen the model's leaving still
        // had to its credit after the editor. Which posts and pictures are not
        // the reader's own: `TUNING.md`, "Only their own life".
        "rank.ownLifeFrames", "rank.ownLifePosts",
        // rank (55) — `foldNeedsRoom` retired INTO `foldFindsRoom`: both
        // arms answer one question ("has the target room for these frames?"),
        // the archetype refusal being the degenerate case where the answer is
        // structurally no, and one switch that ablates the whole answer is
        // worth more than two that each ablate half of it.
        "rank.absorbAcrossOccasions", "rank.absorbStranded",
        "rank.aggregateLensHonesty", "rank.aliveClipsWinSeats",
        "rank.bagsYieldToTellings",
        "rank.beatBudget", "rank.budgetWall", "rank.christmasEveExempt",
        "rank.clipLifeIsTheWholeClip",
        "rank.closingReserve", "rank.clusterUseLimit",
        "rank.coherenceBarFromRoll", "rank.coherenceClockIsTheOccasion",
        "rank.coherenceDayDisjointPart",
        "rank.coherenceSplit", "rank.copyGivesWayToSource", "rank.coverRepick",
        "rank.coversPreferCleanFrames", "rank.dayScopedDepth",
        "rank.depthCeiling", "rank.feedAssetUseLimit",
        "rank.foldFindsRoom", "rank.foldHonesty", "rank.foldKeepsKinds",
        "rank.foldKeepsTheEra",
        "rank.formPricedInSelection", "rank.globalSequence",
        "rank.hiddenStoryBarsSiblings",
        "rank.looseEndsAreOneThing",
        "rank.kindsShipWholeOrNotAtAll", "rank.lockIsTheSeenPrefix",
        "rank.mintedFollowsVerdict", "rank.monthBagBindsBeyondCalendar",
        "rank.monthBagHonesty",
        "rank.monthMerge", "rank.monthTellingSurvivesCoherence",
        "rank.nearDuplicateMedia", "rank.occasionAlreadyTold",
        "rank.occasionClaimSpan", "rank.openerGuard",
        "rank.openerGuardClusterSpacing", "rank.openerQualityFirst",
        "rank.openerSpacing", "rank.openerSpacingAfford",
        "rank.openerSpacingFallback", "rank.openingPrefersPeople",
        "rank.recurringSubjectBudget", "rank.sameShotSweep", "rank.semanticEventCooldown",
        "rank.budgetByPrint", "rank.petShare", "rank.refusedStepAside",
        "rank.sequenceBySubject",
        "rank.spreadByForm", "rank.spreadRepetition", "rank.staticReelSinks",
        "rank.strangersEarnTheirPage",
        "rank.storefrontNamers",
        "rank.tellingsDoNotInterleave",
        "rank.thenAndNowCap",
        "rank.tripIsOccasion", "rank.verdictAtTheMint",
        // reader (2)
        "reader.navigationChain", "reader.theBillIsNotTheVenue",
        // shot (4) — the three witnesses `SameShot` added to clock and print,
        // and the camera whose clock was set to another time zone.
        "shot.oneMoment", "shot.plates", "shot.sitting", "shot.still",
        "shot.twoCameraClocks",
        // stream (4)
        "stream.lockIsAPromise", "stream.retirementResetsTheReader",
        "stream.rulesEpoch", "stream.shownOutlivesTwin",
        // template (3) — `template.videoSlots` retired 0822 with the reel: no
        // page the packer can plan holds both a clip and a neighbour, so a
        // switch about whether the LIBRARY would compose one had nothing to
        // compose.
        "template.breathingSeam", "template.cardsKeepTheMargin",
        "template.roundedSlots",
        "template.subjectsFitTheSlot", "template.sceneryMaySpanTheSlot",
        // verdict (9) — `sameMomentFrames` RETIRED: it found repeats inside one
        // post after the seats were spent, and the draw, the page cap and the
        // last look now do it for the whole feed. `pixelTwins` RETIRED 0822
        // (zero fires on all four rolls, identical feeds ablated); it pays for
        // `gen.photoshootLaw`.
        "verdict", "verdict.acquiredSolo",
        "verdict.intimateSoloStandsDown", "verdict.namelessSolo",
        "verdict.singleMomentPost",
        "verdict.sittingTwinPosts",
        "verdict.trimKeepsTheLastTelling",
        "verdict.utilitySolo", "verdict.worstFrame",
        // wall (21)
        "wall.aestheticFloor", "wall.bigFaceGuard",
        "wall.clipJunkNeedsEvidence", "wall.contentFaces",
        "wall.corroboration", "wall.definiteUtilitySubject",
        "wall.documentCorroborates", "wall.documentationDefersToVerdict",
        "wall.evidenceArmsTheNorm", "wall.metadataSuspects",
        "wall.noCameraTier", "wall.personalDocument",
        "wall.photographedScreen", "wall.pictureOnAMount",
        "wall.probedForeign",
        "wall.savedImage", "wall.screenCardGrid",
        "wall.screenRecordedClip", "wall.screenshotFaceGuard",
        "wall.screenshotWords", "wall.semanticUtility",
        "wall.utilityJunkClass", "wall.utilityVision",
        // vision (1)
        "vision.textReadRepeatsCorroborate",
    ]

    /// The names in `REPLAY_DISABLE` that no rule in this tree answers to.
    ///
    /// Sorted, so a harness prints them in a stable order and two runs of the
    /// same typo produce the same line.
    public static var unknownDisabledNames: [String] {
        disabled.subtracting(knownNames).sorted()
    }

    /// The nearest registered names to a misspelling, so the message is
    /// actionable rather than merely correct.
    ///
    /// A prefix match ALONE when there is one — `rank.occasionClaimSpanDays`
    /// answers `rank.occasionClaimSpan` and nothing else, because burying the
    /// right answer in four namespace neighbours is how a good message becomes
    /// noise. Only when nothing shares a prefix does it fall back to the
    /// namespace, which is at least a list of real names to scan.
    ///
    /// No edit distance: a suggestion that is confidently wrong reads as
    /// authoritative, and both failures this was built for — the KNOB's name
    /// and the CHECK LABEL typed where the switch's was meant — are prefix
    /// relationships, not typos.
    public static func suggestions(for name: String, limit: Int = 5) -> [String] {
        let prefixed = knownNames.filter {
            $0.hasPrefix(name) || name.hasPrefix($0)
        }
        if !prefixed.isEmpty { return Array(prefixed.sorted().prefix(limit)) }
        let namespace = name.split(separator: ".").first.map(String.init) ?? name
        return Array(
            knownNames.filter { $0.hasPrefix(namespace + ".") }
                .sorted().prefix(limit)
        )
    }

    /// HARNESS-ONLY LOUDNESS. Call this first in a diagnostics binary's
    /// `main`, before any work: an unknown name means the run about to happen
    /// is not the run that was asked for, and every number it produces would
    /// be filed against an ablation that never occurred.
    ///
    /// Returns nil when the environment is clean; otherwise the message the
    /// caller should print before exiting non-zero. Returning rather than
    /// exiting keeps this testable — `exit` inside a library is a function no
    /// test can call twice.
    public static func validationFailure() -> String? {
        let unknown = unknownDisabledNames
        guard !unknown.isEmpty else { return nil }
        var lines = [
            "REPLAY_DISABLE: \(unknown.count) name(s) match no rule in this tree.",
            "Nothing would have been ablated, and this run would have been the",
            "control wearing an ablation's label. Refusing to start.",
            "",
        ]
        for name in unknown {
            let near = suggestions(for: name)
            lines.append(
                "  unknown: \(name)"
                    + (near.isEmpty
                        ? "   (no registered name shares its namespace)"
                        : "   did you mean: \(near.joined(separator: ", "))")
            )
        }
        lines.append("")
        lines.append(
            "  \(knownNames.count) switches are registered; see"
                + " RuleSwitches.knownNames."
        )
        return lines.joined(separator: "\n")
    }
}

/// Hot-path environment flags, read once per process. `ProcessInfo`'s
/// `environment` is not cached — every access bridges the whole POSIX
/// environ block into a fresh dictionary, and two of these flags used to be
/// read inside ranking's inner loops (201,466 evaluations per pass for the
/// lookalike flag alone). Reading at first use keeps the semantics of the
/// old code for any flag set before launch, which is the only way these
/// diagnostics seams are ever set.
public enum EnvironmentFlags {
    public static let noLookalike =
        ProcessInfo.processInfo.environment["REPLAY_NO_LOOKALIKE"] != nil
    public static let eventHeroStrict =
        ProcessInfo.processInfo.environment["REPLAY_EVENT_HERO_STRICT"] != nil
    public static let noResidue =
        ProcessInfo.processInfo.environment["REPLAY_NO_RESIDUE"] != nil
    public static let noMomentCap =
        ProcessInfo.processInfo.environment["REPLAY_NO_MOMENTCAP"] != nil
    // `dayScopedDepth` (REPLAY_DAY_DEPTH) lived here and was set by nothing —
    // not the app, not the harness, not a test — while the comment above the
    // code it gated described the fix as shipped. Day-scoped depth is now the
    // default and ablates through `REPLAY_DISABLE=rank.dayScopedDepth` like
    // every other rule, which is the seam that gets exercised. A flag only the
    // reader believes is on is worse than no flag.
    /// The third flag that was read inside `evaluateCandidate`, and by far the
    /// most expensive: ~99,000 evaluations per pass on the reference roll, each
    /// one bridging the entire environ block. It was 60% of a 15k pipeline's
    /// samples. Hoisting it here is what the enum exists for.
    public static let headlineAdjacencySkip =
        ProcessInfo.processInfo.environment["REPLAY_HEADLINE_ADJACENCY_SKIP"] != nil
}
