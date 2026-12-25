import Foundation

/// The ablation harness for putting hand-written rules on trial.
///
/// `REPLAY_DISABLE=wall.documentationScene,gen.staticRetake` turns named rules
/// off for one generation, to see what breaks without them. A diagnostics
/// seam, not a configuration surface: the app never sets it and defaults never
/// change through it. Parsed once.
///
/// The names are a registry, and `validate()` fails hard in the harness
/// binaries, because a misspelled switch ablates nothing and the unchanged run
/// reads as "this rule is free". The app never calls it: a phone that will not
/// build a feed over a misspelt diagnostics variable would be worse.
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

    /// Every switch name the tree asks about.
    ///
    /// Regenerate after adding or retiring a rule. This is a mechanical
    /// transcription of the source, and `RuleSwitchRegistryTests` re-derives it
    /// from the tree and fails on drift in either direction:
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
    /// The rule budget rests on this count: adding a switch requires retiring one.
    /// See `TUNING.md`, "The rule budget".
    public static let knownNames: Set<String> = [
        // editor (11): one question, "would anybody stop on this photograph", asked
        // wherever a frame earns or loses its place: which frames a story draws, what
        // a post keeps, what it opens on, whether it runs, and what the reader meets
        // first. See `TUNING.md`, "The editor".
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
        // caption (5): a caption is a place and a date, so these guard only the place
        // vote, how `PlaceIdentity` relates places, and how dates are worded.
        "caption.datesSayTheirDays", "caption.placeFollowsTheCut",
        "caption.placeNameNeedsMemberMajority", "caption.placeRelation",
        "caption.townByPull",
        // dedupe (2)
        "dedupe.fileCopies", "dedupe.videoCopies",
        // feed (1): the order of a new visit. It moves no post in or out, so no
        // score depends on it.
        "feed.visitOrder",
        // gen (33): `kindPartitionDrawFloor` and `kindWholePartitionPacing` are seams
        // on the kind-split redesign, exempt from the budget. They retire with it.
        "gen.bagsAreYourOwnFilm",
        "gen.chapterMergeCorroborates", "gen.chaptersOwnTheirCluster",
        "gen.clipRetakeCut", "gen.dayPoolsItsFrames", "gen.eliteClipStandsAlone",
        "gen.heroAwaitsSiblings", "gen.kindPartitionDrawFloor",
        "gen.kindSittingGuard", "gen.kindSplit",
        "gen.kindWholePartitionPacing",
        "gen.landmarkNeedsEvidence", "gen.loneCardAwaitsVision",
        "gen.momentSlots", "gen.murkyCloseup", "gen.openerIsChosen",
        // `oneMintingLaw` switches the one-telling law: ablated, trip and occasion
        // chapter paths behave differently (two typed entry floors, no uncut-pool
        // kinds, ship-on-one, no ride-along, no trip corroboration). `mergeKeepsKinds`
        // keeps its own name so it can be ablated alone.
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
        // pack (4): video-alone is law, so no switch permits a clip in a shared cell.
        "pack.oneTakePerPage", "pack.opensOnAPicture", "pack.splitEarns",
        "pack.wideClipSolo",
        // plan (2)
        "plan.finishStartedMoments", "plan.momentComplete",
        // provenance (1)
        "provenance.cameraHeaderPrior",
        // own life (2): which posts and pictures are not the reader's own. See
        // `TUNING.md`, "Only their own life".
        "rank.ownLifeFrames", "rank.ownLifePosts",
        // rank (62): `foldFindsRoom` answers one question, "has the target room for
        // these frames?", including the archetype refusal.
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
        // shot (5): the witnesses `SameShot` adds to clock and print, and the camera
        // whose clock was set to another time zone.
        "shot.oneMoment", "shot.plates", "shot.sitting", "shot.still",
        "shot.twoCameraClocks",
        // stream (4)
        "stream.lockIsAPromise", "stream.retirementResetsTheReader",
        "stream.rulesEpoch", "stream.shownOutlivesTwin",
        // template (5)
        "template.breathingSeam", "template.cardsKeepTheMargin",
        "template.roundedSlots",
        "template.subjectsFitTheSlot", "template.sceneryMaySpanTheSlot",
        // verdict (9): repeats inside one post are handled by the draw, the page cap
        // and the last look.
        "verdict", "verdict.acquiredSolo",
        "verdict.intimateSoloStandsDown", "verdict.namelessSolo",
        "verdict.singleMomentPost",
        "verdict.sittingTwinPosts",
        "verdict.trimKeepsTheLastTelling",
        "verdict.utilitySolo", "verdict.worstFrame",
        // wall (23)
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
    /// actionable. A prefix match alone wins: `rank.occasionClaimSpanDays` answers
    /// `rank.occasionClaimSpan`. Only when nothing shares a prefix does it list the
    /// namespace. No edit distance: the likely mistakes (a knob's name or a check
    /// label typed for a switch's) are prefix relationships, and a confident wrong
    /// suggestion reads as authoritative.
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

    /// Call this first in a diagnostics binary's `main`, before any work: an
    /// unknown name means the run about to happen is not the run that was asked
    /// for.
    ///
    /// Returns nil when the environment is clean, otherwise the message to print
    /// before exiting non-zero. Returning rather than exiting keeps it testable.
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

/// Hot-path environment flags, read once per process. Every access to
/// `ProcessInfo`'s `environment` bridges the whole environ block into a fresh
/// dictionary, too costly in ranking's inner loops. These diagnostics seams
/// are only ever set before launch.
public enum EnvironmentFlags {
    public static let noLookalike =
        ProcessInfo.processInfo.environment["REPLAY_NO_LOOKALIKE"] != nil
    public static let eventHeroStrict =
        ProcessInfo.processInfo.environment["REPLAY_EVENT_HERO_STRICT"] != nil
    public static let noResidue =
        ProcessInfo.processInfo.environment["REPLAY_NO_RESIDUE"] != nil
    public static let noMomentCap =
        ProcessInfo.processInfo.environment["REPLAY_NO_MOMENTCAP"] != nil
    // Day-scoped depth ablates through `REPLAY_DISABLE=rank.dayScopedDepth`.
    /// Read inside `evaluateCandidate` for every candidate, so it is hoisted here.
    public static let headlineAdjacencySkip =
        ProcessInfo.processInfo.environment["REPLAY_HEADLINE_ADJACENCY_SKIP"] != nil
}
