import Foundation

/// The one gate that looks at an assembled post.
///
/// Everything upstream judges a part: a frame, a pair, a cluster, a
/// candidate's recipe, a candidate against the feed around it. This runs once
/// per finished post, at the end of `FeedRanker.rank` after every repair pass
/// has rewritten it, and may publish, drop frames, or decline. It catches what
/// no part-level rule can, such as a lone frame of a bare ceiling that ships
/// because its location qualified.
///
/// Every bar is measured on the library in front of it: the median top-label
/// confidence and the aesthetic floor. So a library where every classifier
/// reading is weak has correspondingly low bars.
///
/// Absence of evidence is never grounds. A frame with no signal is neither
/// refused nor trimmed, because feeds are built while most of the library is
/// still unscored.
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

    /// The library's own distribution, measured once per pass. Both bars are nil
    /// on a library too small for a percentile to mean anything, and a nil bar
    /// disables its check: below `minimumScoredFrames` a low percentile rests on
    /// one or two frames.
    public struct RollBars: Equatable, Sendable {
        public static let minimumScoredFrames = 30

        /// Where the aesthetic floor sits in the library's own distribution.
        ///
        /// A frame ships in at most one post (`maximumAssetUsesPerFeed`), so each one
        /// dropped here is lost, along with any moment only it told. The fifth
        /// percentile removes frames that are indefensible on any screen; the tenth
        /// would also remove the merely weakest of a good set.
        public static let aestheticFloorPercentile = 0.05

        /// The median top scene-label confidence across scored frames: how sure the
        /// classifier usually is on this library.
        public let topLabelConfidenceMedian: Double?
        /// The aesthetic score at `aestheticFloorPercentile`.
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
                // Measured with the same function the test below uses, so the bar and the
                // values compared with it come from one population (videos included).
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

    /// One check label per arm, so a rejection histogram names the rule that
    /// fired and each can be switched off and judged on its own. The label is also
    /// the arm's id in `ArmTally`.
    public struct Arm: Sendable, Hashable {
        /// The check label a decline under this arm carries, and its id in the
        /// tally. `publication-verdict.<id>` is the rejection reason.
        public let id: String
        /// The `REPLAY_DISABLE` name that takes this arm off. Several labels can
        /// share one switch.
        public let control: String

        public init(id: String, control: String) {
            self.id = id
            self.control = control
        }
    }

    /// Every arm this gate can decline or trim under, in the order they are
    /// asked. `MintVerdictAgreementTests` holds a post for each.
    public static let arms: [Arm] = [
        Arm(id: "namelessSolo", control: "verdict.namelessSolo"),
        Arm(id: "acquiredSolo", control: "verdict.acquiredSolo"),
        Arm(id: "utilitySolo", control: "verdict.utilitySolo"),
        Arm(id: "singleMomentPost", control: "verdict.singleMomentPost"),
        Arm(id: "sittingTwinPost", control: "verdict.sittingTwinPosts"),
        Arm(id: "worstFrame", control: "verdict.worstFrame"),
    ]

    /// Per-arm firing counters. An arm is counted when its own test passes, also when
    /// it only trims a frame, so a rule that has stopped matching shows as zero.
    public struct ArmTally: Sendable, Equatable {
        public private(set) var firings: [String: Int] = [:]

        public init() {}

        mutating func fire(_ arm: String, times: Int = 1) {
            guard times > 0 else { return }
            firings[arm, default: 0] += times
        }

        public var isEmpty: Bool { firings.isEmpty }

        public subscript(arm: String) -> Int { firings[arm] ?? 0 }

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
        /// Which arm fired and how often, including arms a mercy overruled.
        public var arms: ArmTally
        /// Nil when nothing was refused and no arm fired.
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

    /// Everything the gate needs besides the post, measured once per pass.
    ///
    /// The mint and the exit have to be one judge: a lifted part is judged at the
    /// mint with the same context the exit uses, so that no part is minted and
    /// then refused. Without `assetsByID` the favourite mercy and the
    /// single-moment arm cannot work, and without `shapes` the acquired-solo arm
    /// cannot. `RollBars.measure` walks every signal, so it is built once, not per
    /// part. `MintVerdictAgreementTests` pins this.
    public struct Context: Sendable {
        public let bars: RollBars
        public let assetsByID: [String: AssetRecord]
        public let shapes: SavedContentProvenance.CameraShapes?
        public let faceAreaBar: Double
        /// The interest head's score per frame; empty where there is none.
        public let worthByID: [String: Double]

        /// `assets` is the whole library, not only the feed's frames: the camera
        /// shapes are a statistic over every attested file. Empty stands those arms
        /// down.
        public init(
            signals: [String: VisionSignals],
            assets: [AssetRecord] = [],
            faceAreaBar: Double = CoreDedupePolicy.companyFaceMinimumArea,
            worthByID: [String: Double] = [:]
        ) {
            self.worthByID = worthByID
            self.bars = RollBars.measure(signals: signals)
            self.assetsByID = Dictionary(
                assets.map { ($0.stableID, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            self.shapes = assets.isEmpty
                ? nil
                : SavedContentProvenance.CameraShapes(assets: assets)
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
            faceAreaBar: context.faceAreaBar,
            worthByID: context.worthByID
        )
    }

    /// The single-post entry point with no context. It measures the bars from
    /// `signals`, a pass over the library, and arms that need the library stand
    /// down. Use the `Context` overload inside loops and `rule(on:)` for a whole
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
        /// The library's frame-scale bar for "somebody is in this frame" (see
        /// `RankingContext.faceAreaBar`). The default is the ceiling that bar is
        /// capped at, the strictest form of the question.
        faceAreaBar: Double = CoreDedupePolicy.companyFaceMinimumArea,
        worthByID: [String: Double] = [:]
    ) -> Verdict {
        // The counting overload with the counts discarded; `inout` cannot carry a
        // default.
        var tally = ArmTally()
        return assess(
            post: post, signals: signals, bars: bars,
            configuration: configuration, assetsByID: assetsByID,
            shapes: shapes,
            faceAreaBar: faceAreaBar, worthByID: worthByID, tally: &tally
        )
    }

    /// The same gate, recording which arm fired. The decisions are the same; the
    /// tally is written beside the verdict, never consulted by it.
    public static func assess(
        post: PreparedPost,
        signals: [String: VisionSignals],
        bars: RollBars,
        configuration: TuningConfiguration,
        assetsByID: [String: AssetRecord] = [:],
        shapes: SavedContentProvenance.CameraShapes? = nil,
        faceAreaBar: Double = CoreDedupePolicy.companyFaceMinimumArea,
        worthByID: [String: Double] = [:],
        tally: inout ArmTally
    ) -> Verdict {
        guard !RuleSwitches.isDisabled("verdict") else { return .publish }
        // The frames the page draws, so a post showing one photograph twice is judged
        // as a single-frame post.
        var seen: Set<String> = []
        let frames = post.spec.orderedAssetIDs.filter { seen.insert($0).inserted }
        guard !frames.isEmpty else { return .publish }

        if frames.count == 1 {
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
            // Asked last: `FeedRanker.tellMore` overrules it for what somebody pressed for
            // again and again, and a page of writing has to be refused by then.
            if !standsAlone(frames[0], assetsByID: assetsByID, worthByID: worthByID),
               declinesAsNamelessSolo(
                   post: post, frame: frames[0], signals: signals, bars: bars
               ) {
                tally.fire("namelessSolo")
                return .decline(check: "namelessSolo")
            }
            return .publish
        }
        // A post that is refused does not take a good picture down with it. This is the
        // strongest of `ids` that could have the post to itself: worth a page alone, and
        // let through by every question above. A comparison is never halved.
        func bestAlone(of ids: [String]) -> String? {
            guard post.spec.archetype != .thenAndNow else { return nil }
            return ids.filter { id in
                guard standsAlone(id, assetsByID: assetsByID, worthByID: worthByID)
                else { return false }
                var alone = post
                alone.spec.orderedAssetIDs = [id]
                var unheard = ArmTally()
                return assess(
                    post: alone, signals: signals, bars: bars,
                    configuration: configuration, assetsByID: assetsByID,
                    shapes: shapes, faceAreaBar: faceAreaBar,
                    worthByID: worthByID, tally: &unheard
                ) == .publish
            }.max {
                let a = worthByID[$0] ?? 0, b = worthByID[$1] ?? 0
                return a == b ? $0 > $1 : a < b
            }
        }
        // One moment is not a story. Generation refuses this at the mint, but a post
        // can arrive at this shape later (folds, absorbs, the coherence split, the
        // month merge). A single frame never reaches this arm, `thenAndNow` is exempt
        // because its subject is one thing seen twice, and a favourite anywhere spares
        // the post.
        if !RuleSwitches.isDisabled("verdict.singleMomentPost"),
           frames.count >= 2,
           post.spec.archetype != .thenAndNow,
           !frames.contains(where: { assetsByID[$0]?.isFavorite == true }),
           isOneMoment(frames, signals: signals, assetsByID: assetsByID,
                       configuration: configuration) {
            tally.fire("singleMomentPost")
            if let best = bestAlone(of: frames) {
                return .trim(
                    dropping: frames.filter { $0 != best }, check: "singleMomentPost"
                )
            }
            return .decline(check: "singleMomentPost")
        }
        return worstFrameVerdict(
            post: post, frames: frames, signals: signals,
            bars: bars, configuration: configuration,
            assetsByID: assetsByID, faceAreaBar: faceAreaBar,
            bestAlone: bestAlone, tally: &tally
        )
    }

    /// Whether the whole post is one moment. Two arms:
    ///
    /// The pair arm reads the clock alone. Two frames within one sitting
    /// (`sittingChainGap`) are a retake, which embeddings do not reliably show. It
    /// is limited to a pair because a sitting may give a post up to three frames.
    ///
    /// The blob arm, above a pair, uses complete linkage over
    /// `isSameMomentOnPage`: every pair must agree on both clock and embedding, so
    /// a brisk sequence does not chain into one moment. A pair without embeddings
    /// is never called a repeat.
    static func isOneMoment(
        _ frames: [String],
        signals: [String: VisionSignals],
        assetsByID: [String: AssetRecord],
        configuration: TuningConfiguration
    ) -> Bool {
        guard frames.count >= 2 else { return false }
        var dated: [(Date, [Double]?)] = []
        dated.reserveCapacity(frames.count)
        for id in frames {
            guard let asset = assetsByID[id] else { return false }
            dated.append((asset.creationDate, signals[id]?.featureVector))
        }
        if dated.count == 2 {
            // A photoshoot is not one moment. This gate deletes what it convicts, so the
            // pair arm applies the same cast test the mint uses.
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

    /// Every verdict for one assembly, with the bars measured once. `assets` is the
    /// whole library, since the camera shapes are a statistic over every attested
    /// file. Empty stands the acquisition arm down.
    public static func rule(
        on posts: [PreparedPost],
        signals: [String: VisionSignals],
        configuration: TuningConfiguration,
        assets: [AssetRecord] = [],
        /// See `assess`. Passed from generation through the ranker so every stage asks
        /// "is somebody in this" at one bar.
        faceAreaBar: Double = CoreDedupePolicy.companyFaceMinimumArea,
        worthByID: [String: Double] = [:]
    ) -> Ruling {
        let context = Context(
            signals: signals, assets: assets, faceAreaBar: faceAreaBar,
            worthByID: worthByID
        )
        let bars = context.bars
        let assetsByID = context.assetsByID
        let shapes = context.shapes
        // One sitting, one hero. Two solo posts minted from one burst are invisible to
        // the within-post arms, so they are judged here, where every post is in view.
        // The frame with more faces stays, then the better-looking one.
        var sittingTwinDeclines: Set<Int> = []
        if !RuleSwitches.isDisabled("verdict.sittingTwinPosts") {
            struct SoloCard {
                let index: Int
                let assetID: String
                let date: Date
                let faces: Int
                let aesthetic: Double
            }
            let solos: [SoloCard] = posts.enumerated().compactMap { index, post in
                var seen: Set<String> = []
                let frames = post.spec.orderedAssetIDs.filter { seen.insert($0).inserted }
                guard frames.count == 1, let only = frames.first,
                      let asset = assetsByID[only], !asset.isFavorite
                else { return nil }
                return SoloCard(
                    index: index,
                    assetID: only,
                    date: asset.creationDate,
                    faces: signals[only]?.faceCount ?? 0,
                    aesthetic: signals[only]?.aestheticScore ?? 0
                )
            }
            for i in solos.indices {
                for j in solos.indices where j > i {
                    let a = solos[i], b = solos[j]
                    guard !sittingTwinDeclines.contains(a.index),
                          !sittingTwinDeclines.contains(b.index),
                          abs(a.date.timeIntervalSince(b.date)) <= 60
                    else { continue }
                    // Two solo posts inside one sitting whose cast changed between them are two
                    // set-ups of a photoshoot, not one moment twice. The same law as at the mint
                    // decides it, from the same stored face geometry.
                    if let assetA = assetsByID[a.assetID],
                       let assetB = assetsByID[b.assetID],
                       PostCandidateGenerator.castChanged(
                           assetA, assetB,
                           signals: signals
                       ) {
                        continue
                    }
                    // People came or went between the two frames, so they are two pictures. A
                    // difference in face count spares on its own.
                    let hi = max(a.faces, b.faces), lo = min(a.faces, b.faces)
                    let facesDiffer = hi - lo >= 2
                        || (lo >= 1 && Double(hi) / Double(lo) >= 1.5)
                    if facesDiffer { continue }
                    let dropA: Bool
                    if a.faces != b.faces {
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
                faceAreaBar: faceAreaBar,
                worthByID: worthByID,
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
        var warning: String?
        if declined > 0 || trimmedPosts > 0 || !tally.isEmpty {
            let breakdown = declinedByCheck.sorted { $0.key < $1.key }
                .map { "\($0.key) \($0.value)" }
                .joined(separator: ", ")
            // The gate runs after the greedy selection, the first moment a finished post
            // exists, so a declined slot is not refilled and the feed gets shorter.
            let barsNote = "the roll's own bars, over \(bars.population) scored"
                + " frames: aesthetic floor"
                + (bars.aestheticFloor.map { String(format: " %.3f", $0) }
                    ?? " unmeasurable")
                + ", median top label"
                + (bars.topLabelConfidenceMedian
                    .map { String(format: " %.3f", $0) } ?? " unmeasurable")
            // The decline breakdown counts posts refused; the tally counts arms that
            // fired, trims included.
            let armNote = tally.isEmpty
                ? " No arm fired."
                : " Arms fired: \(tally.report)."
            warning = "publication verdict: \(declined) of \(posts.count)"
                + " assembled posts were declined"
                + (breakdown.isEmpty ? "" : " (\(breakdown))")
                + " and \(trimmedPosts) were trimmed of \(droppedFrames)"
                + " frame(s). The feed ships \(declined) post(s) SHORTER —"
                + " this gate runs after selection is closed, so a declined"
                + " post is not replaced.\(armNote) \(barsNote)."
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

    /// See `FeedRanker.standsAlone`.
    private static func standsAlone(
        _ id: String, assetsByID: [String: AssetRecord], worthByID: [String: Double]
    ) -> Bool {
        assetsByID[id].map {
            FeedRanker.standsAlone($0, worth: worthByID[id])
        } ?? false
    }

    // MARK: - check 1: namelessSolo

    /// A whole page given to a photograph nothing can name.
    ///
    /// All must hold: one frame, no face, no caption label, and a top label less
    /// confident than this library's median. The `labels` clause spares a
    /// landscape whose confidence is low but whose sheet can still say something
    /// true. The interest head can overrule, since it has looked at the picture and
    /// a caption is only a day and a place.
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
              let top = topLabelConfidence(signal)
        else { return false }
        return top < bar
    }

    // MARK: - checks 1b/1c: the two solo arms

    /// Why the next two checks live here and not at the junk wall.
    ///
    /// The learned keep-probe can rescue a frame, which skips every later
    /// provenance and text-geometry wall. Letting provenance overrule that rescue
    /// everywhere would remove many real photographs, because old headerless
    /// small-format pictures are common. The defect is real only when such a frame
    /// gets a whole page alone, with no company to vouch for it, and this gate is
    /// the only one that knows a post is a solo.

    /// Whether a picture is no page by itself for where it came from or what is written on
    /// it, whatever it looks like.
    static func isNoPageAlone(
        _ frame: String, signals: [String: VisionSignals], asset: AssetRecord?,
        shapes: SavedContentProvenance.CameraShapes, configuration: TuningConfiguration
    ) -> Bool {
        !RuleSwitches.isDisabled("verdict") && (
            declinesAsAcquiredSolo(frame: frame, signals: signals, asset: asset, shapes: shapes)
                || declinesAsUtilitySolo(frame: frame, signals: signals, configuration: configuration)
        )
    }

    /// A whole page given to a file this library's cameras did not write.
    ///
    /// `SavedContentProvenance` answers from provenance: a stated screenshot,
    /// screen recording or web save, or a header read as absent on a shape no
    /// camera here produced. Read it before using this arm beyond solo posts.
    ///
    /// A photograph sent by a friend has the same provenance and is a real memory,
    /// so somebody in frame at real scale (`CoreDedupePolicy.hasCompanyInFrame`)
    /// spares it. A face printed on a picture is far smaller than that. The mercy
    /// rebuts an inference only, never a stated screenshot.
    private static func declinesAsAcquiredSolo(
        frame: String,
        signals: [String: VisionSignals],
        asset: AssetRecord?,
        shapes: SavedContentProvenance.CameraShapes?
    ) -> Bool {
        guard !RuleSwitches.isDisabled("verdict.acquiredSolo"),
              let asset,
              // No usable shapes means a library too small to have a camera vocabulary, so
              // the arm stands down rather than guess.
              let shapes, shapes.isUsable,
              SavedContentProvenance.verdict(for: asset, shapes: shapes) == .saved,
              // No signal is no evidence, as in `namelessSolo`.
              let signal = signals[frame]
        else { return false }
        // Mercy rebuts an inference, never a stated screenshot, recording or web
        // save. A headerless file with a real face keeps its page, because a sent
        // portrait and a saved press picture cannot be told apart here (pinned by
        // `airDroppedPhotographOfPeopleSurvives`).
        if asset.provenance.statesAcquisition { return true }
        return !CoreDedupePolicy.hasCompanyInFrame(signal)
    }

    /// A whole page given to a written surface: a slide, a whiteboard, a screen, a
    /// page of text.
    ///
    /// Only the text-and-screen rules of `CoreDedupePolicy.junkAttribution` count
    /// (`utilityVision.*`, `semantic.textOrDocument`,
    /// `semantic.photographedScreen`), not the subject-based ones, which would make
    /// this a semantic wall. `namelessSolo` cannot catch a slide with a lecturer in
    /// front of it, because the post names something. The same company clause
    /// spares a friend at a whiteboard.
    static func declinesAsUtilitySolo(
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

    /// The frame that should never have been in the post: below the library's
    /// aesthetic floor. The post is trimmed when it can still stand afterwards and
    /// declined when it cannot. See `RollBars.aestheticFloorPercentile`.
    private static func worstFrameVerdict(
        post: PreparedPost,
        frames: [String],
        signals: [String: VisionSignals],
        bars: RollBars,
        configuration: TuningConfiguration,
        assetsByID: [String: AssetRecord] = [:],
        faceAreaBar: Double = CoreDedupePolicy.companyFaceMinimumArea,
        bestAlone: ([String]) -> String?,
        tally: inout ArmTally
    ) -> Verdict {
        var doomed: [String] = []
        // Repeats are not asked about here. This gate sees one post, and a
        // picture the feed shows twice is mostly shown in two of them:
        // `FeedRanker.takeDownRepeats` looks at every post at once, last.
        if !RuleSwitches.isDisabled("verdict.worstFrame"),
           let bar = bars.aestheticFloor {
            let beforeTheFloor = doomed.count
            // Only frames the roll has actually looked at can be convicted.
            doomed.append(contentsOf: frames.filter { id in
                guard let signal = signals[id], !doomed.contains(id)
                else { return false }
                // A dark clip of friends is not a bad photograph. A clip that is alive
                // (`clipIsAlive`: company in frame, inside an experience) is spared, matching
                // the mercy of the junk wall's own floor, because its score comes from one
                // sampled frame of something that moves. Behind `rank.aliveClipsWinSeats`.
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
        guard !doomed.isEmpty else { return .publish }
        let left = frames.filter { !doomed.contains($0) }
        guard left.count >= archetypeFloor(post.spec.archetype, configuration: configuration)
        else {
            guard let best = bestAlone(left) else { return .decline(check: "worstFrame") }
            return .trim(dropping: frames.filter { $0 != best }, check: "worstFrame")
        }
        return .trim(dropping: doomed, check: "worstFrame")
    }

    /// How few frames an archetype can be and still be itself. A hero is one
    /// photograph, a then-and-now is a pair, and everything else is a story that
    /// needs what the profile says.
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
