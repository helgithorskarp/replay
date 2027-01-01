import Foundation

/// The shapes this library's own cameras write.
///
/// A phone's camera makes a handful of shapes, and so do the friends who send
/// photographs. A picture saved from a page, a forwarded story or a cropped
/// screenshot has whatever shape somebody cut it to. Read off the library, so
/// a roll of square pictures calls squares normal.
struct CaptureShapes: Sendable {
    /// Fewer pictures than this and there is no opinion.
    static let minimumSample = 100
    /// A shape this rare among the captures is not one the cameras make.
    static let rareShare = 0.03
    /// A shape this common among the pictures without a camera came in by the
    /// batch: a box of scanned prints, not something cut out of a page.
    static let batchShare = 0.20
    private static let tolerance = 0.02

    private let stills: [Double]
    private let everything: [Double]
    private let withoutCamera: [Double]
    /// Stills as tall and narrow as a phone's screen that no camera wrote.
    let offAScreen: [AssetRecord]
    /// Stills in which somebody looked for a camera's name and found none, by date. That an
    /// old print has none says nothing about it, so it is judged as if nobody had looked.
    private let unsigned: [AssetRecord]
    /// The afternoons on which old prints were scanned.
    private let scannings: [SavingSession]

    init(assets: [AssetRecord]) {
        let scannings = RuleSwitches.isDisabled("gen.savingSession")
            ? [] : SavingSession.all(in: assets)
        self.scannings = scannings
        offAScreen = assets.filter(Self.isOffAScreen)
        unsigned = assets.map(\.asFound)
            .filter { $0.mediaType != .video && $0.provenance.headerProvenAbsent }
            .map { SavingSession.judged($0, in: scannings) }
            .sorted { $0.creationDate < $1.creationDate }
        var stills: [Double] = []
        var everything: [Double] = []
        var withoutCamera: [Double] = []
        for asset in assets where !asset.isScreenshot {
            guard let shape = Self.shape(of: asset) else { continue }
            let origin = asset.provenance
            let isStill = asset.mediaType != .video
            if origin.isWitnessed {
                everything.append(shape)
                if isStill { stills.append(shape) }
            } else if isStill, origin.headerProvenAbsent {
                withoutCamera.append(shape)
            } else if !isStill, !origin.headerProvenAbsent,
                      !asset.sourceHints.contains(.screenRecording) {
                // Clips are read last. With locations off nothing else speaks
                // for them, and the shape a phone films in would look foreign.
                everything.append(shape)
            }
        }
        self.stills = stills.sorted()
        self.everything = everything.sorted()
        self.withoutCamera = withoutCamera.sorted()
    }

    func unsigned(within span: TimeInterval, of date: Date) -> ArraySlice<AssetRecord> {
        let first = unsigned.partitioningIndex { $0.creationDate >= date - span }
        let end = unsigned.partitioningIndex { $0.creationDate > date + span }
        return unsigned[first..<end]
    }

    /// As tall as a phone's screen and narrow like one, though no camera wrote it and
    /// nobody pressed the two buttons of a screenshot. Apps save their pages and their
    /// pictures so. The height alone says little: photographs sent and saved are often
    /// as long as some screen, and as wide as any photograph.
    static func isOffAScreen(_ asset: AssetRecord) -> Bool {
        let short = min(asset.pixelWidth, asset.pixelHeight)
        let long = max(asset.pixelWidth, asset.pixelHeight)
        return asset.mediaType != .video && !asset.isScreenshot
            && asset.provenance.headerProvenAbsent
            && short * 5 <= long * 3
            && FeedRanker.EditorDesk.phoneScreenHeights.contains(long)
    }

    /// Of one shape and one size, give or take a line of pixels.
    static func isSameFormat(_ one: AssetRecord, _ other: AssetRecord) -> Bool {
        guard let a = shape(of: one), let b = shape(of: other) else { return false }
        let long = Double(max(one.pixelWidth, one.pixelHeight))
        return abs(a - b) <= tolerance
            && abs(long - Double(max(other.pixelWidth, other.pixelHeight))) <= tolerance * long
    }

    static func shape(of asset: AssetRecord) -> Double? {
        let long = max(asset.pixelWidth, asset.pixelHeight)
        let short = min(asset.pixelWidth, asset.pixelHeight)
        return short > 0 ? Double(long) / Double(short) : nil
    }

    /// The shape of every phone's sensor, and of what a messenger makes of its
    /// photographs, or upright and as tall as the screen it was taken on. Pages and
    /// newspapers cut theirs to other ones.
    static func isAPhonesPhotograph(_ asset: AssetRecord) -> Bool {
        guard asset.mediaType != .video, let shape = shape(of: asset) else { return false }
        return abs(shape - 4.0 / 3) <= tolerance
            || abs(shape - 16.0 / 9) <= tolerance && asset.pixelHeight > asset.pixelWidth
    }

    /// Whether each of these was cut to a shape that no phone's camera makes and hardly any
    /// picture that was taken here has. However few those are, it is an opinion: this is never
    /// all that is said against a picture.
    static func isCut(among assets: [AssetRecord]) -> (AssetRecord) -> Bool {
        let own = assets.filter {
            $0.mediaType != .video && !$0.isScreenshot && $0.provenance.isWitnessed
        }.compactMap(shape).sorted()
        return { asset in
            guard asset.mediaType != .video, !isAPhonesPhotograph(asset),
                  let shape = shape(of: asset) else { return false }
            let near = own.partitioningIndex { $0 > shape + tolerance }
                - own.partitioningIndex { $0 >= shape - tolerance }
            return Double(near) <= rareShare * Double(own.count)
        }
    }

    /// Whether neither camera makes this shape, nor a scanner.
    func isForeign(_ asset: AssetRecord) -> Bool {
        guard let share = Self.share(of: asset, among: everything) else { return false }
        return share < Self.rareShare
            && (Self.share(of: asset, among: withoutCamera) ?? 0) < Self.batchShare
    }

    /// Whether it is an old print out of a box. Its shape is the paper's, however few of them
    /// there are. What else was saved that afternoon is none.
    func isPrint(_ asset: AssetRecord) -> Bool {
        scannings.contains { $0.isPrint(asset) }
    }

    /// Whether the still camera does not make this shape. A phone films in the
    /// shape of its screen and photographs in another.
    func isForeignStill(_ asset: AssetRecord) -> Bool {
        Self.share(of: asset, among: stills).map { $0 < Self.rareShare } ?? false
    }

    private static func share(of asset: AssetRecord, among shapes: [Double]) -> Double? {
        guard shapes.count >= minimumSample, let shape = shape(of: asset)
        else { return nil }
        func count(below value: Double) -> Int {
            var low = 0, high = shapes.count
            while low < high {
                let middle = (low + high) / 2
                if shapes[middle] < value { low = middle + 1 } else { high = middle }
            }
            return low
        }
        let near = count(below: shape + tolerance) - count(below: shape - tolerance)
        return Double(near) / Double(shapes.count)
    }
}

extension ProvenanceVerdict {
    /// Something beside the picture itself says it was captured: the camera's
    /// name, the other half of a Live Photo, or a place.
    var isWitnessed: Bool { attestsCapture || hasCaptureCoordinate }
}

/// Only the reader's own life: the last look at where a finished post's
/// pictures came from, after the editor has settled what each post holds.
///
/// The earlier walls judge a file alone, and a saved press photograph passes
/// them. What gives it away is its company: nothing in its post was witnessed
/// by a camera, and its shape is one the reader's cameras do not make. A
/// friend's photograph loses its header the same way, so for a post of several
/// neither fact convicts; they only raise the bar, and it has to be as worth
/// stopping for as the middle post of this feed. One such picture by itself has
/// nothing left to speak for it, and a press photograph is always good to look
/// at, so its worth is no answer.
extension FeedRanker {

    /// Two pictures this close in time belong to the same hours.
    private static let sameHours: TimeInterval = 3 * 3_600

    struct OwnLifeOutcome {
        var screenFrames = 0
        var unwitnessedPosts = 0
        var withdrawn: [Int] = []

        var report: String {
            "own life: \(screenFrames) pictures made on a screen left their posts, "
                + "\(unwitnessedPosts) posts of saved pictures did not run."
        }
    }

    static func keepTheirOwnLife(
        selected: inout [Int],
        prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>],
        candidateRecipes: inout [String],
        assetsByID: [String: AssetRecord],
        context: RankingContext
    ) -> OwnLifeOutcome {
        var outcome = OwnLifeOutcome()
        guard !context.worthByID.isEmpty else { return outcome }
        let shapes = CaptureShapes(assets: context.assets)
        let desk = EditorDesk(context: context, assetsByID: assetsByID)
        func worth(_ ids: [String]) -> Double {
            ids.map { desk.worth[$0] ?? 1 }.max() ?? 1
        }
        let bests = selected.map { worth(prepared[$0].spec.orderedAssetIDs) }.sorted()
        let middle = bests.isEmpty ? 0 : bests[bests.count / 2]

        var gone: Set<Int> = []
        for index in selected {
            let ids = prepared[index].spec.orderedAssetIDs
            guard !ids.contains(where: { assetsByID[$0]?.isFavorite == true })
            else { continue }
            if isNobodysLife(ids, isWeak: worth(ids) < middle, shapes: shapes, desk: desk) {
                outcome.unwitnessedPosts += 1
                gone.insert(index)
                continue
            }
            var keep = ids
            if !RuleSwitches.isDisabled("rank.ownLifeFrames") {
                keep = ids.filter { !isMadeOnAScreen($0, shapes: shapes, desk: desk) }
                outcome.screenFrames += ids.count - keep.count
            }
            guard !keep.isEmpty else { gone.insert(index); continue }
            guard keep.count < ids.count else { continue }
            // Two looks at one moment were enough beside a third picture and
            // are not a post by themselves: the exit would refuse both. The
            // better one carries it alone.
            if PostVerdict.isOneMoment(
                keep, signals: context.signals, assetsByID: assetsByID,
                configuration: context.configuration
            ) {
                keep = openingFrame(of: keep, desk: desk)
                    .map { [$0] } ?? keep
            }
            if let opener = openingFrame(of: keep, desk: desk),
               let at = keep.firstIndex(of: opener), at > 0 {
                keep.remove(at: at)
                keep.insert(opener, at: 0)
            }
            reseat(
                keep, at: index, prepared: &prepared, descriptors: &descriptors,
                candidateAssetSets: &candidateAssetSets,
                candidateRecipes: &candidateRecipes,
                assetsByID: assetsByID, context: context
            )
        }
        outcome.withdrawn = selected.filter(gone.contains)
        selected.removeAll(where: gone.contains)
        return outcome
    }

    /// Whether nothing says that a post of these is the reader's own life.
    private static func isNobodysLife(
        _ ids: [String], isWeak: Bool, shapes: CaptureShapes, desk: EditorDesk
    ) -> Bool {
        guard !RuleSwitches.isDisabled("rank.ownLifePosts") else { return false }
        let alone = ids.count == 1
        return (alone || isWeak) && ids.allSatisfy { isUnwitnessed($0, shapes: shapes, desk: desk) }
            || !alone && ids.allSatisfy { cameInWithClutter($0, shapes: shapes, desk: desk) }
    }

    /// The same of posts that stand, when something was heard about where their pictures came
    /// from, with what else the last passes ask of that: what was made out of another picture
    /// of the feed leaves for it, and one that is left alone has to be a page (`PostVerdict`).
    ///
    /// - Parameter feed: all there is, which says how good a post is here.
    static func leavingForTheirOrigin(
        _ posts: [[String]], of feed: [[String]], loved: Set<String>, context: RankingContext
    ) -> Set<String> {
        let assetsByID = Dictionary(
            context.assets.map { ($0.stableID, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let made = SameShot.madeOut(of: Set(feed.joined()), in: context.sameShot).subtracting(loved)
        let shapes = CaptureShapes(assets: context.assets)
        let desk = EditorDesk(context: context, assetsByID: assetsByID)
        let cameras = SavedContentProvenance.CameraShapes(assets: context.assets)
        func worth(_ ids: [String]) -> Double { ids.map { desk.worth[$0] ?? 1 }.max() ?? 1 }
        let bests = feed.filter { !$0.isEmpty }.map(worth).sorted()
        let middle = bests.isEmpty ? 0 : bests[bests.count / 2]
        return posts.reduce(into: []) { gone, post in
            var stays = post.filter { !made.contains($0) }
            if loved.isDisjoint(with: stays) {
                if !desk.worth.isEmpty, isNobodysLife(
                    stays, isWeak: worth(stays) < middle, shapes: shapes, desk: desk
                ) { stays = [] }
                if !desk.worth.isEmpty, !RuleSwitches.isDisabled("rank.ownLifeFrames") {
                    stays.removeAll { isMadeOnAScreen($0, shapes: shapes, desk: desk) }
                }
                if stays.count == 1, PostVerdict.isNoPageAlone(
                    stays[0], signals: context.signals, asset: assetsByID[stays[0]],
                    shapes: cameras, configuration: context.configuration
                ) { stays = [] }
            }
            gone.formUnion(Set(post).subtracting(stays))
        }
    }

    /// No camera, no Live Photo and no place vouches for this frame, somebody
    /// looked for the camera's name and it is not there, and it has a shape
    /// the reader's cameras do not make, nor the scanner. Three people near the lens are
    /// company whoever took the picture, and a baby is somebody's own.
    static func isUnwitnessed(
        _ id: String, shapes: CaptureShapes, desk: EditorDesk
    ) -> Bool {
        guard let asset = desk.assetsByID[id], let signal = desk.signals[id]
        else { return false }
        let origin = asset.provenance
        return !origin.isWitnessed && origin.headerProvenAbsent
            && shapes.isForeign(asset) && !shapes.isPrint(asset)
            && CoreDedupePolicy.companyFaceCount(signal) < 3
            && !signal.sceneLabels.contains { $0.label == "baby" && $0.confidence >= 0.3 }
    }

    /// A still in a shape the reader's cameras do not make, from the same hours as
    /// clutter of the same shape and size. A game or a website hands out one
    /// format, and some of its pictures look like a beach at night and claim a
    /// camera; the one that gave itself away speaks for the rest. Several have to
    /// agree: one cropped photograph may well share its shape with a joke.
    static func cameInWithClutter(
        _ id: String, shapes: CaptureShapes, desk: EditorDesk
    ) -> Bool {
        guard let asset = desk.assetsByID[id], asset.mediaType != .video,
              shapes.isForeign(asset), let probe = desk.configuration.junkProbe
        else { return false }
        return shapes.unsigned(within: sameHours, of: asset.creationDate).contains { other in
            guard other.stableID != id, CaptureShapes.isSameFormat(asset, other),
                  let signal = desk.signals[other.stableID],
                  let junk = probe.probability(
                    embedding: signal.featureVector,
                    scalars: JunkProbe.assetScalars(asset: other, signal: signal)
                  )
            else { return false }
            return junk >= desk.configuration.junkProbeNoCameraJunkThreshold
        }
    }

    /// An app hands out its pictures by the handful: the steps of a collage, the
    /// pages of one chat. Two faces pasted on nothing look like a portrait, and an
    /// app's arrow over a photograph is not a word. The pictures saved in the same few
    /// minutes give them away: they came off a screen as well, and at least half of
    /// them are clutter more than they are worth seeing. By itself such a picture may
    /// be a friend's photograph, a line typed across the one beside it says nothing
    /// about it, and one silly page does not spoil an evening saved in one go. Where a
    /// good photograph from anywhere else falls in those minutes too, something was
    /// going on and not only an app.
    private static func cameOffAScreen(
        _ id: String, shapes: CaptureShapes, desk: EditorDesk
    ) -> Bool {
        guard let asset = desk.assetsByID[id], CaptureShapes.isOffAScreen(asset),
              let probe = desk.configuration.junkProbe else { return false }
        func isFromThoseMinutes(_ other: AssetRecord) -> Bool {
            other.stableID != id
                && abs(other.creationDate.timeIntervalSince(asset.creationDate))
                    <= PostCandidateGenerator.sittingChainGap
        }
        func isClutter(_ other: AssetRecord) -> Bool? {
            guard let signal = desk.signals[other.stableID],
                  let junk = probe.probability(
                    embedding: signal.featureVector,
                    scalars: JunkProbe.assetScalars(asset: other, signal: signal)
                  )
            else { return nil }
            return junk >= max(0.5, desk.worth[other.stableID] ?? 0)
        }
        let company = shapes.offAScreen.filter(isFromThoseMinutes)
        let clutter = company.count { isClutter($0) == true }
        return clutter > 0 && clutter * 2 >= company.count
            && !desk.assetsByID.values.contains {
                $0.mediaType != .video && !$0.isScreenshot && isFromThoseMinutes($0)
                    && !CaptureShapes.isOffAScreen($0) && isClutter($0) == false
            }
    }

    /// A still that was put together on a screen: a chat, a forwarded story
    /// with words across it, faces pasted on another picture. The junk probe
    /// has to think so more strongly than the interest head thinks it worth
    /// seeing, and the shape has to agree. Words on a picture exactly as large
    /// as a phone's screen settle it, however good the evening was: nobody's
    /// camera wrote either. A place is no witness here, because
    /// a screenshot that was edited keeps one, and for the same reason the
    /// probe is not told what a place makes us guess about an unread header.
    static func isMadeOnAScreen(
        _ id: String, shapes: CaptureShapes, desk: EditorDesk
    ) -> Bool {
        if desk.isMadeOnAScreen(id), desk.readsWords(id) { return true }
        if cameOffAScreen(id, shapes: shapes, desk: desk) { return true }
        guard let asset = desk.assetsByID[id], let signal = desk.signals[id],
              asset.mediaType != .video, !asset.provenance.attestsCapture,
              shapes.isForeignStill(asset),
              let worth = desk.worth[id], let probe = desk.configuration.junkProbe
        else { return false }
        let absent = asset.provenance.headerProvenAbsent
        let facts = JunkProbe.assetScalars(asset: asset, signal: signal)
        // The missing name of a camera says nothing against somebody's portrait on an old
        // print. A view among them may be a wallpaper, and there it still counts.
        let isPortrait = signal.faceCount > 0 && shapes.isPrint(asset)
        guard let junk = absent && !isPortrait
            ? probe.probability(embedding: signal.featureVector, scalars: facts)
            : probe.probabilityWithoutTheHeader(
                embedding: signal.featureVector, scalars: facts
            ),
            junk >= 0.5
        else { return false }
        // A header nobody could read is not a missing one, unless the picture
        // itself looks like a screen. Until then only filler goes.
        let known = absent || signal.sceneLabels.contains {
            $0.confidence >= 0.20
                && CoreDedupePolicy.normalizedLabel($0.label) == "screenshot"
        }
        return worth < (known ? junk : min(junk, 0.5))
    }

    /// Gives a finished post a smaller set of its own frames, or, with `founders` as
    /// those it had, a larger one.
    static func reseat(
        _ order: [String], at index: Int,
        prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>],
        candidateRecipes: inout [String],
        assetsByID: [String: AssetRecord],
        context: RankingContext,
        founders: [String] = []
    ) {
        let kept = Set(order)
        prepared[index].spec.orderedAssetIDs = order
        prepared[index].spec.cropRects = prepared[index].spec.cropRects
            .filter { kept.contains($0.key) }
        prepared[index].spec.videoTrims = prepared[index].spec.videoTrims
            .filter { kept.contains($0.key) }
        candidateAssetSets[index] = kept
        candidateRecipes[index] = recipeSignature(order)
        descriptors[index] = storyDescriptor(
            assetIDs: order, lens: prepared[index].candidate.lens,
            assetsByID: assetsByID, signals: context.signals
        )
        refreshCaptionAfterTrim(
            &prepared[index], assetsByID: assetsByID, context: context,
            founders: founders
        )
    }
}
