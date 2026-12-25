import Foundation

/// The shapes this library's own cameras write.
///
/// A phone's camera makes a handful of shapes, and so do the friends who send
/// photographs. A picture saved from a page, a forwarded story or a cropped
/// screenshot has whatever shape somebody cut it to. Read off the library, so
/// a roll of square pictures calls squares normal.
struct CaptureShapes: Sendable {
    /// Fewer witnessed captures than this and the library has no opinion.
    static let minimumSample = 100
    /// A shape this rare among the captures is not one the cameras make.
    static let rareShare = 0.03
    private static let tolerance = 0.02

    private let stills: [Double]
    private let everything: [Double]

    init(assets: [AssetRecord]) {
        var stills: [Double] = []
        var everything: [Double] = []
        for asset in assets where asset.provenance.isWitnessed {
            guard !asset.isScreenshot, let shape = Self.shape(of: asset) else { continue }
            everything.append(shape)
            if asset.mediaType != .video { stills.append(shape) }
        }
        self.stills = stills.sorted()
        self.everything = everything.sorted()
    }

    static func shape(of asset: AssetRecord) -> Double? {
        let long = max(asset.pixelWidth, asset.pixelHeight)
        let short = min(asset.pixelWidth, asset.pixelHeight)
        return short > 0 ? Double(long) / Double(short) : nil
    }

    /// Whether neither the still camera nor the video camera makes this shape.
    func isForeign(_ asset: AssetRecord) -> Bool { isRare(asset, among: everything) }

    /// The same for the still camera alone. A phone films in the shape of its
    /// screen and photographs in another.
    func isForeignStill(_ asset: AssetRecord) -> Bool { isRare(asset, among: stills) }

    private func isRare(_ asset: AssetRecord, among shapes: [Double]) -> Bool {
        guard shapes.count >= Self.minimumSample, let shape = Self.shape(of: asset)
        else { return false }
        func count(below value: Double) -> Int {
            var low = 0, high = shapes.count
            while low < high {
                let middle = (low + high) / 2
                if shapes[middle] < value { low = middle + 1 } else { high = middle }
            }
            return low
        }
        let near = count(below: shape + Self.tolerance) - count(below: shape - Self.tolerance)
        return Double(near) < Self.rareShare * Double(shapes.count)
    }
}

extension ProvenanceVerdict {
    /// Something beside the picture itself says it was captured: the camera's
    /// name, the other half of a Live Photo, or a place.
    var isWitnessed: Bool { attestsCapture || hasCaptureCoordinate }
}

/// ONLY THEIR OWN LIFE: the last look at where a finished post's pictures came
/// from, after the editor has settled what each post holds.
///
/// The walls before this one judge a file alone, and a saved press photograph
/// is a good photograph, so it passes them. What gives it away is the company
/// it keeps: nothing in its post was witnessed by a camera, and its shape is
/// one the reader's cameras do not make. A photograph from a friend loses its
/// header in the same way, so neither fact convicts. They only raise what is
/// asked: such a post has to be as worth stopping for as the middle post of
/// this feed. Nothing here knows what a picture shows. What each number was
/// measured on is in `TUNING.md`, "Only their own life".
extension FeedRanker {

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
            if !RuleSwitches.isDisabled("rank.ownLifePosts"), worth(ids) < middle,
               ids.allSatisfy({ isUnwitnessed($0, shapes: shapes, desk: desk) }) {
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
            if let opener = openingFrame(of: keep, desk: desk, context: context),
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

    /// No camera, no Live Photo and no place vouches for this frame, somebody
    /// looked for the camera's name and it is not there, and it has a shape
    /// the reader's cameras do not make. Three people near the lens are
    /// company whoever took the picture.
    private static func isUnwitnessed(
        _ id: String, shapes: CaptureShapes, desk: EditorDesk
    ) -> Bool {
        guard let asset = desk.assetsByID[id], let signal = desk.signals[id]
        else { return false }
        let origin = asset.provenance
        return !origin.isWitnessed && origin.headerProvenAbsent
            && shapes.isForeign(asset)
            && CoreDedupePolicy.companyFaceCount(signal) < 3
    }

    /// A still that was put together on a screen: a chat, a forwarded story
    /// with words across it, faces pasted on another picture. The junk probe
    /// has to think so more strongly than the interest head thinks it worth
    /// seeing, and the shape has to agree. A place is no witness here, because
    /// a screenshot that was edited keeps one, and for the same reason the
    /// probe is not told what a place makes us guess about an unread header.
    private static func isMadeOnAScreen(
        _ id: String, shapes: CaptureShapes, desk: EditorDesk
    ) -> Bool {
        guard let asset = desk.assetsByID[id], let signal = desk.signals[id],
              asset.mediaType == .photo, !asset.provenance.attestsCapture,
              shapes.isForeignStill(asset),
              let worth = desk.worth[id], let probe = desk.configuration.junkProbe
        else { return false }
        let absent = asset.provenance.headerProvenAbsent
        let facts = JunkProbe.assetScalars(asset: asset, signal: signal)
        guard let junk = absent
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

    /// Gives a finished post a smaller set of its own frames.
    static func reseat(
        _ order: [String], at index: Int,
        prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>],
        candidateRecipes: inout [String],
        assetsByID: [String: AssetRecord],
        context: RankingContext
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
            &prepared[index], assetsByID: assetsByID, context: context
        )
    }
}
