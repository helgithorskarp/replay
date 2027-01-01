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
    public static let knownNames: Set<String> = [
        // events (1), places (2): which phone, which town, whose clock.
        "events.twoThreads", "places.homeClock", "places.zeroIsNone",
        // editor (19): one question, "would anybody stop on this photograph", asked
        // wherever a frame earns or loses its place: which frames a story draws, what
        // a post keeps, what it opens on, whether it runs, and what the reader meets
        // first.
        "interest.scenery",
        "rank.bestTakesTheSeat", "rank.editor", "rank.editorCollections", "rank.editorOpener",
        "rank.editorLooksAgain", "rank.editorRepeats", "rank.editorWithdraws",
        "rank.barKnowsTheFeed", "rank.interestQuality",
        "rank.lonePictureCarries", "rank.lonesOfAKind",
        "rank.oneGroundOnePost", "rank.oneJourneyOnePost",
        "rank.oneTimeOfTheAnimal",
        "rank.plainPageGoes", "rank.plainPictureOpens",
        "rank.scrapsGo", "rank.storefront", "rank.subjectByPrint",
        // assembly (8)
        "assembly.carouselExemption", "assembly.heroAspect",
        "assembly.interestFloor", "assembly.interestFloorLone",
        "assembly.interestFloorOpener", "assembly.multiFrameExemption",
        "assembly.unsureFloorRelief", "assembly.unsureLastResort",
        // bg (1)
        "bg.finishesAnInterruptedFirstPass",
        // caption (14): a caption is a place and a date, so these guard only the place
        // vote, how `PlaceIdentity` relates places, how dates are worded, and which day
        // and which feast are known well enough to be named.
        "caption.correctedClock", "caption.eveningGoesOn", "caption.feastShown",
        "caption.futureIsNoDate", "caption.journey", "caption.offsetZone", "caption.savedDay", "caption.smallHome",
        "caption.datesSayTheirDays", "caption.placeFollowsTheCut",
        "caption.placeNameNeedsMemberMajority", "caption.placeRelation",
        "caption.townByPull", "caption.townNextDoor",
        // days (1): when a day ends, for a trip's chapters and for the last split.
        "days.endInTheNight",
        // dedupe (2)
        "dedupe.fileCopies", "dedupe.videoCopies",
        // feed (3): what the feed begins with, where it ends, and the order of a new visit,
        // which moves no post in or out, so no score depends on it.
        "feed.endsWhileGood", "feed.opensWithStories", "feed.visitOrder",
        // full (23): what the last pass adds behind everything else.
        "full.bestTake", "full.dayOut", "full.takesNeedNoSeat", "full.wildIsNoPet",
        "full.anotherMoment", "full.clipsHaveTheirBar", "full.plainDaysHaveClips",
        "full.dayGoesOn", "full.nightGoesOn", "full.sentPicturesJoin",
        "full.fewSayLittle", "full.filmAlone", "full.filmIsNoRepeat", "full.happening", "full.oneFilmOnce",
        "full.fillerWaits", "full.likesStandApart", "full.tellsItsDay", "full.whoIsWithTheAnimal",
        "full.plainDays", "full.plainDaysFirst", "full.pressedForLongest", "full.whatWasPicked",
        // last (4): what comes when all of that has its place, and moves none of it.
        "last.bestThereIs", "last.collectionTellsItself", "last.neverNothing", "last.petBySeason",
        // opening (3): when a first feed opens, and on what. It touches no finished feed.
        "opening.slowPhone", "opening.tellsItsDays", "opening.wholeDays",
        // foreign (2): what a missing camera's name says.
        "foreign.enough", "foreign.unopenedAreOwn",
        // gen (36): `kindPartitionDrawFloor` and `kindWholePartitionPacing` are seams
        // on the kind-split redesign, exempt from the budget. They retire with it.
        "gen.bagsAreYourOwnFilm",
        "gen.chapterMergeCorroborates", "gen.chaptersOwnTheirCluster",
        "gen.clipRetakeCut", "gen.dayPoolsItsFrames", "gen.eliteClipStandsAlone",
        "gen.heroAwaitsSiblings", "gen.kindPartitionDrawFloor",
        "gen.kindSittingGuard", "gen.kindSplit",
        "gen.kindWholePartitionPacing",
        "gen.landmarkNeedsEvidence", "gen.loneCardAwaitsVision",
        "gen.momentSlots", "gen.murkyCloseup", "gen.oneThingTakenAgain", "gen.openerIsChosen",
        // `oneMintingLaw` switches the one-telling law: ablated, trip and occasion
        // chapter paths behave differently (two typed entry floors, no uncut-pool
        // kinds, ship-on-one, no ride-along, no trip corroboration). `mergeKeepsKinds`
        // keeps its own name so it can be ablated alone.
        "gen.mergeKeepsKinds", "gen.oneMintingLaw",
        "gen.pauseUndeniable", "gen.peopledDayJudgedShare",
        "gen.photoshootLaw", "gen.poolProbeVeto",
        "gen.recapProportional", "gen.retakeNeedsDeadTime",
        "gen.sameShotDraw", "gen.savingSession",
        "gen.sceneLengthJustification", "gen.scrapsNeverLead",
        "gen.staticRetake", "gen.strayPosts", "gen.worthVouches",
        "gen.subSceneChapters", "gen.subSceneGates",
        "gen.tripsCorroborate", "gen.twoGoodPictures",
        // generation (1)
        "generation.eventClaimHonesty",
        // heart (7)
        "heart.choosesTheTake", "heart.keepsItsPictures", "heart.keepsItsPlace",
        "heart.keepsItsPost", "heart.onDrawings", "heart.onNotes", "heart.opensWalls",
        // layout (2)
        "layout.momentPacking", "layout.pagePacking",
        // pack (1), papers (2)
        "pack.opensOnAPicture", "papers.anyScript", "papers.titles",
        // page (2): how a photograph alone on its page comes to rest. No feed depends on it.
        "page.panoramaGlides", "page.stillSettles",
        // people (1): somebody stands in for faces where a library's faces do not show.
        "people.standIn",
        // plan (2)
        "plan.finishStartedMoments", "plan.momentComplete",
        // probe (1), visit (2): scans of old prints, see `SavingSession`.
        "probe.savingSession", "visit.lastVisitAbove",
        "visit.opensOnAFace", "visit.savedDay",
        // provenance (6)
        "provenance.cameraHeaderPrior", "provenance.chosenByHand",
        "provenance.livePhotoIsSigned", "provenance.lostHeaders",
        "provenance.placeIsWitness", "provenance.putOnTop",
        // own life (2): which posts and pictures are not the reader's own.
        "rank.ownLifeFrames", "rank.ownLifePosts",
        // rank (78): `foldFindsRoom` answers one question, "has the target room for
        // these frames?", including the archetype refusal.
        "rank.aNightHasOnePost", "rank.absorbAcrossOccasions", "rank.absorbStranded",
        "rank.aggregateLensHonesty", "rank.aliveClipsWinSeats",
        "rank.bagsYieldToTellings",
        "rank.beatBudget", "rank.budgetWall", "rank.childByMonth", "rank.childInOneRegion", "rank.christmasEveExempt",
        "rank.clipLifeIsTheWholeClip",
        "rank.clusterUseLimit",
        "rank.coherenceBarFromRoll", "rank.coherenceClockIsTheOccasion",
        "rank.coherenceDayDisjointPart",
        "rank.coherenceSplit", "rank.coverRepick",
        "rank.coversPreferCleanFrames", "rank.dayScopedDepth",
        "rank.depthCeiling", "rank.feedAssetUseLimit",
        "rank.foldFindsRoom", "rank.foldHonesty", "rank.foldKeepsKinds",
        "rank.foldKeepsTheEra", "rank.givenAreGuests",
        "rank.formPricedInSelection", "rank.fullerFeed", "rank.globalSequence",
        "rank.aHeartHoldsItsDay", "rank.happierTake", "rank.hardDaysLater",
        "rank.hiddenStoryBarsSiblings",
        "rank.looseEndsAreOneThing", "rank.lostMomentsHeardAgain",
        "rank.oneDayOnePost", "rank.oneMinuteOnePost", "rank.oneOutingOnePost", "rank.oneThingOnePost",
        "rank.fullDayInParts", "rank.journeyTakesItsDay", "rank.shortStayIsOnePost",
        "rank.oneTripOnePost",
        "rank.kindsShipWholeOrNotAtAll", "rank.lockIsTheSeenPrefix",
        "rank.mintedFollowsVerdict", "rank.monthBagBindsBeyondCalendar",
        "rank.monthBagHonesty",
        "rank.monthMerge", "rank.monthTellingSurvivesCoherence",
        "rank.nearDuplicateMedia", "rank.occasionAlreadyTold",
        "rank.occasionBeforeShape", "rank.occasionClaimSpan", "rank.openerGuard",
        "rank.openerGuardClusterSpacing", "rank.openerKeepsItsWorth", "rank.openerQualityFirst",
        "rank.openerSpacing", "rank.openerSpacingAfford",
        "rank.openingPrefersPeople",
        "rank.promisedPostsGrow",
        "rank.recurringSubjectBudget", "rank.sameShotSweep", "rank.semanticEventCooldown",
        "rank.budgetByPrint", "rank.petShare", "rank.refusedStepAside",
        "rank.sequenceBySubject",
        "rank.splitComesBack",
        "rank.spreadByForm", "rank.spreadRepetition", "rank.staticReelSinks",
        "rank.strangersEarnTheirPage",
        "rank.storefrontNamers",
        "rank.tellingsDoNotInterleave",
        "rank.thenAndNowCap",
        "rank.toldDaysWait",
        "rank.tripIsOccasion", "rank.verdictAtTheMint",
        // reader (2)
        "reader.navigationChain", "reader.theBillIsNotTheVenue",
        // shot (9): the witnesses `SameShot` adds to clock and print, and the camera
        // whose clock was set to another time zone.
        "shot.allWhereTheyStood", "shot.hiddenTakes", "shot.madeOutOf", "hide.onePicture",
        "shot.oneMoment", "shot.plates", "shot.sceneAgain", "shot.sitting", "shot.still",
        "shot.twoCameraClocks",
        // sizes (4): what makes an album of pictures in the size of a page.
        "sizes.albumsByPause", "sizes.albumsInADay", "sizes.finishedAlbums",
        "sizes.heartsCount",
        // stream (7)
        "stream.keepsItsDistance", "stream.lockIsAPromise", "stream.retirementResetsTheReader",
        "stream.rulesEpoch", "stream.shownOutlivesTwin",
        "stream.shownOutlivesWalls", "stream.unreadOutlivesTwin",
        // verdict (8): repeats inside one post are handled by the draw, the page cap
        // and the last look.
        "verdict", "verdict.acquiredSolo", "verdict.namelessSolo",
        "verdict.singleMomentPost",
        "verdict.sittingTwinPosts",
        "verdict.trimKeepsTheLastTelling",
        "verdict.utilitySolo", "verdict.worstFrame",
        // wall (28)
        "wall.aestheticFloor", "wall.bigFaceGuard",
        "wall.clipJunkNeedsEvidence", "wall.contentFaces",
        "wall.aLineIsNoPicture", "wall.aTieConvictsNoTrain", "wall.corroboration", "wall.definiteUtilitySubject",
        "wall.documentCorroborates", "wall.documentationDefersToVerdict",
        "wall.evidenceArmsTheNorm", "wall.lettered", "wall.letteredClip", "wall.metadataSuspects",
        "wall.misreadPapers",
        "wall.noCameraTier", "wall.personalDocument",
        "wall.photographedScreen", "wall.pictureOnAMount",
        "wall.probedForeign",
        "wall.savedImage", "wall.screenCardGrid",
        "wall.screenRecordedClip", "wall.screenshotFaceGuard",
        "wall.screenshotWords", "wall.semanticUtility", "wall.sizeIsOfItsTime",
        "wall.utilityJunkClass", "wall.utilityVision",
        // takes (3): which of several takes of one moment is shown.
        "takes.brightBeforeDim", "takes.sharpBeforeHappy", "takes.sharpWithoutFaces",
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
