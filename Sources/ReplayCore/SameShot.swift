import Foundation

/// No picture twice.
///
/// Two frames are one shot when a reader who has seen the first learns nothing
/// from the second: the retake a second later, the same pose from half a step
/// to the left, the still and the clip of one kiss, the copy a friend sent
/// back. Every part of the package asks `isSame`, so what one refuses another
/// does not let in.
///
/// Six witnesses, any of which is enough:
///
/// * **the clock** — about a second apart, unless the prints have nothing to do
///   with each other. A turned head moves a print a long way, and the reader
///   still sees one moment twice;
/// * **clock and print** — seconds apart and nearly the same print;
/// * **clock, print and cast** — the same sitting, a closer print, and the
///   same number of people. A changed cast is a new picture however alike the
///   room looks: a shoot's set-ups are what the shoot is;
/// * **print, plates and nobody in it** — a dog asleep on a sofa is the same
///   picture ten minutes later. With people in it, it is not: the prints of
///   two boys in one shirt are as close as two of one boy;
/// * **the plates** — the pixels themselves line up, which they do when a file
///   was saved again with a new date;
/// * **the print of a file that was sent** — closer to another than any two pictures
///   a feed shows, with the same people in it. What a friend sent the day after has
///   its edges cut, and its pixels do not line up.
///
/// A frame no witness can judge is never called a repeat.
public enum SameShot {
    /// One press of the shutter, or as good as, and how far apart two prints
    /// may be for it. Ten of eleven pairs that near were one shot by eye.
    static let onePress: TimeInterval = 1.5
    static let onePressDistance = 0.85
    /// The same of two films saved in one second. One saved twice, once cut shorter, is
    /// known by another of its moments each time, and lies up to this far from itself.
    static let savedTwiceDistance = 0.70
    /// No screen and no other photograph is this much longer than it is wide.
    static let panorama = 2.3
    /// Once more, please: within a minute, with nobody new in it, and how far
    /// apart two prints may be for that. Of 14 pairs sorted by eye that only
    /// this bar catches, ten were retakes and four the same scene from beside.
    static let retakeWindow: TimeInterval = 60
    static let retakeDistance = 0.55
    /// Detail correlation of two takes inside one sitting. Fitted against
    /// pairs sorted by eye: none that a reader would call different reached it.
    static let takeDetail: Float = 0.42
    /// The same scene half a minute on: somebody moved, so the detail lines up
    /// only here and there, but the whole frame still does. Seven pairs sorted
    /// by eye were caught by this alone. Five were retakes, and two were one
    /// thing seen again from a few steps further on.
    static let sceneWindow: TimeInterval = 30
    static let sceneDetail: Float = 0.18
    static let sceneFrame: Float = 0.80
    /// How long a scene with nobody in it stays the same scene, if the prints
    /// agree as they have to inside one sitting. One lake seen from two places
    /// has prints as close as that, and its pixels do not line up.
    static let stillWindow: TimeInterval = 3_600
    /// Detail and whole-frame correlation of two files of one picture, at any
    /// distance in time. Slides of one lecture reach .54, so this may not drop.
    static let copyDetail: Float = 0.55
    static let copyFrame: Float = 0.75
    /// How far apart the prints of two files of one picture may be.
    static let copyPrintDistance = 0.60
    /// Detail correlation of a whole file and what it was saved as, smaller, larger or
    /// brighter: 398 of 400 made for this reach it. So does one in eighty of the takes
    /// seconds apart that pass for copies.
    static let wholeFile: Float = 0.97
    /// How far apart the print of a file no camera wrote may be from that of the picture
    /// it is a copy of, whenever the two were dated. Of all the pairs six libraries show
    /// in their feeds none is closer than .35.
    static let samePrint = 0.30
    /// How much less detail the picture out of focus has than the sharp one, and how well
    /// the large things of the two agree. Of 736 pairs with one blurred take they find 300.
    /// Of 435 that are equally sharp they take 24 for such a pair, each of them one view.
    static let softness: Float = 0.90
    static let sameOutline: Float = 0.55
    /// How far apart the prints of two pictures may lie when everybody in them stands where
    /// they stood half a minute ago. Of 49 such pairs beyond the bar for a retake, people who
    /// make posts by hand showed both pictures of one.
    static let standingDistance = 0.70

    /// Everything the question needs, so a caller holding two ids can ask it.
    public struct Context: Sendable {
        public let assets: [String: AssetRecord]
        public let signals: [String: VisionSignals]
        public let configuration: TuningConfiguration
        let plates: [String: GreyPlate]
        /// Files with a plate, and which of them a camera is known to have
        /// written. Two of those with two dates are two presses, not copies.
        let files: [AssetRecord]
        let fromCamera: Set<String>
        /// Pictures that came in for a copy somebody marked, and have its heart.
        var inherited: Set<String> = []
        /// What the reader does not want to see. It is nobody's original.
        var hidden: Set<String> = []
        /// Nobody starts two films in one second: clips that say so were saved together, and
        /// are two unless they look alike (`savedTwiceDistance`). Only the last pass asks it
        /// like this. What was made before it has always taken them for one, and a feed with
        /// many clips would come out in another order.
        var filmsOfOneSecondAreMany = false
        /// Plates of what only lost to another take. The last pass asks for company there too.
        var lostPlates: [String: GreyPlate] = [:]

        /// `plates` should hold survivors of the junk walls only. Two captures
        /// of one app's screen line up as well as two takes of a sunset.
        public init(
            assets: [String: AssetRecord],
            signals: [String: VisionSignals],
            configuration: TuningConfiguration,
            plates: [String: GreyPlate] = [:]
        ) {
            self.assets = assets
            self.signals = signals
            self.configuration = configuration
            self.plates = RuleSwitches.isDisabled("shot.plates") ? [:] : plates
            files = self.plates.keys.sorted().compactMap { assets[$0] }
            fromCamera = Set(
                files.filter(\.provenance.attestsCapture).map(\.stableID)
            )
        }

        /// The same with the plates of the takes that lost.
        var withLostTakes: Context {
            Context(
                assets: assets, signals: signals, configuration: configuration,
                plates: plates.merging(lostPlates) { own, _ in own }
            )
        }

        /// The same with the plate of what a marked copy was made of, where that is one of
        /// `lost`, the pictures that lost to another take of their moment. What somebody
        /// marked is that picture, and the take that won is another.
        func admitting(_ lost: [String: GreyPlate]) -> Context {
            let marked = files.filter { $0.isFavorite && $0.provenance.headerProvenAbsent }
            guard !marked.isEmpty, !lost.isEmpty else { return self }
            func with(_ more: [String: GreyPlate]) -> Context {
                Context(
                    assets: assets, signals: signals, configuration: configuration,
                    plates: plates.merging(more) { own, _ in own }
                )
            }
            let all = with(lost)
            var originals: [String: GreyPlate] = [:]
            for (file, copy) in pairsAlike(
                lost.keys.sorted().compactMap { assets[$0] }, marked, in: all
            ) where originals[file.stableID] == nil && isCopy(file, copy, in: all)
                && source(among: [file, copy], in: all)?.id == file.stableID {
                originals[file.stableID] = lost[file.stableID]
            }
            return with(originals)
        }

        func isLoved(_ id: String) -> Bool {
            assets[id]?.isFavorite == true || inherited.contains(id)
        }

        /// Every other file of this picture on the roll.
        func copies(of id: String) -> [AssetRecord] {
            guard plates[id] != nil, let asset = assets[id] else { return [] }
            return files.filter {
                $0.stableID != id && !hidden.contains($0.stableID)
                    && isCopy(asset, $0, in: self)
            }
        }
    }

    // MARK: The question

    public static func isSame(
        _ a: String, _ b: String, in context: Context
    ) -> Bool {
        guard a != b else { return true }
        guard let left = context.assets[a], let right = context.assets[b]
        else { return false }
        return isSame(left, right, in: context)
    }

    static func isSame(
        _ left: AssetRecord, _ right: AssetRecord, in context: Context
    ) -> Bool {
        let a = left.stableID, b = right.stableID
        let gap = abs(left.creationDate.timeIntervalSince(right.creationDate))
        guard gap <= PostCandidateGenerator.sittingChainGap else {
            return isStillThere(a, b, after: gap, in: context)
                || isCopy(left, right, in: context)
                || hasSamePrint(left, right, in: context)
        }
        guard a != b else { return true }
        let one = context.signals[a], two = context.signals[b]
        let distance = distance(one, two)
        let quick = gap <= context.configuration.sameMomentWindow
        if quick, let distance,
           distance <= context.configuration.sameMomentPageDistance { return true }
        // Ten pictures a friend sent are saved in one second and dated by it.
        // That second is a press of a shutter only if a camera wrote it.
        let films = left.mediaType == .video && right.mediaType == .video
        let bar = films && context.filmsOfOneSecondAreMany ? savedTwiceDistance : onePressDistance
        if gap <= onePress, let distance, distance <= bar,
           !left.provenance.headerProvenAbsent, !right.provenance.headerProvenAbsent,
           !RuleSwitches.isDisabled("shot.sitting") { return true }
        let faces = (one?.faceCount ?? 0, two?.faceCount ?? 0)
        let newCast = isNewCast(one, two)
        if !newCast, let distance, !RuleSwitches.isDisabled("shot.sitting") {
            if gap <= retakeWindow, distance <= retakeDistance { return true }
            // A crowded frame's print is mostly crowd, so it has to be closer.
            let bar = max(faces.0, faces.1) <= 1
                ? context.configuration.sameMomentPageDistance
                : context.configuration.sameMomentDistance
            if distance <= bar { return true }
        }
        if gap <= sceneWindow, let distance, distance < standingDistance,
           left.mediaType != .video, right.mediaType != .video,
           !RuleSwitches.isDisabled("shot.allWhereTheyStood"),
           allStandWhereTheyStood(left, right, in: context) { return true }
        guard let first = context.plates[a], let second = context.plates[b]
        else { return false }
        let match = PlateDesk.shared.match(first, second)
        // Within seconds the pixels outvote the face count: every pair that
        // lines up and disagrees about faces was the detector blinking. Later
        // than that, the same wall with other people in front of it lines up
        // too, and is another picture.
        return isCopy(match) || ((quick || !newCast) && match.fine >= takeDetail)
            || (gap <= sceneWindow && !newCast && isOneScene(match))
    }

    /// For each of these groups the other takes of its pictures and the other files of them:
    /// what somebody means as well who puts a picture away. In a post one more face makes it
    /// another picture. Here it does not.
    static func others(of groups: [Set<String>], in context: Context) -> [Set<String>] {
        guard groups.contains(where: { !$0.isEmpty }) else { return groups }
        let roll = context.assets.values.sorted {
            ($0.creationDate, $0.stableID) < ($1.creationDate, $1.stableID)
        }
        let looks = roll.map { context.signals[$0.stableID]?.look }
        // Two pictures out of a camera on two days are no copies of each other.
        let strangers = roll.indices.filter { !context.fromCamera.contains(roll[$0].stableID) }
        func others(of asset: AssetRecord) -> Set<String> {
            guard let signals = context.signals[asset.stableID] else { return [] }
            let from = asset.creationDate.addingTimeInterval(-stillWindow)
            let until = asset.creationDate.addingTimeInterval(stillWindow)
            let hour = roll[roll.partitioningIndex { $0.creationDate >= from }...]
                .prefix { $0.creationDate <= until }
                .filter { other in
                    let gap = abs(other.creationDate.timeIntervalSince(asset.creationDate))
                    return gap <= retakeWindow
                        && distance(signals, context.signals[other.stableID]) ?? 2 <= standingDistance
                        || isSame(asset, other, in: context)
                }
            let known = context.fromCamera.contains(asset.stableID) ? strangers : Array(roll.indices)
            let files = known.lazy.filter { at in
                looks[at]?.isWithin(copyPrintDistance * copyPrintDistance, of: signals.look) == true
                    && (isCopy(asset, roll[at], in: context)
                        || hasSamePrint(asset, roll[at], in: context))
            }
            return Set(hour.map(\.stableID)).union(files.map { roll[$0].stableID })
        }
        return groups.map { group in
            group.reduce(into: Set<String>()) {
                $0.formUnion(context.assets[$1].map(others) ?? [])
            }.subtracting(group)
        }
    }

    /// The pixels of the two lie on top of each other, whenever they were taken.
    static func linesUp(_ a: String, _ b: String, in context: Context) -> Bool {
        guard let first = context.plates[a], let second = context.plates[b]
        else { return false }
        let match = PlateDesk.shared.match(first, second)
        return isCopy(match) || match.fine >= takeDetail
    }

    /// They do so as well as those of two files of one picture.
    static func coincide(_ a: String, _ b: String, in context: Context) -> Bool {
        guard let first = context.plates[a], let second = context.plates[b]
        else { return false }
        return isCopy(PlateDesk.shared.match(first, second))
    }

    /// One view twice, and out of focus in one of the two. Its detail cannot line up
    /// then. What is large lies where it lay, and only the detail is less.
    static func differInFocus(_ a: String, _ b: String, in context: Context) -> Bool {
        guard let first = context.plates[a]?.pixels(),
              let second = context.plates[b]?.pixels() else { return false }
        let one = first.crispness, two = second.crispness
        return min(one, two) <= softness * max(one, two)
            && first.outline.likeness(to: second.outline) >= sameOutline
    }

    /// As much detail as the other has, or nearly.
    static func isAsSharp(_ a: String, as b: String, in context: Context) -> Bool {
        guard let first = context.plates[a]?.pixels(),
              let second = context.plates[b]?.pixels() else { return false }
        return first.crispness >= softness * second.crispness
    }

    private static func hasSamePrint(
        _ a: AssetRecord, _ b: AssetRecord, in context: Context
    ) -> Bool {
        guard a.provenance.headerProvenAbsent || b.provenance.headerProvenAbsent,
              let one = context.signals[a.stableID],
              let two = context.signals[b.stableID],
              one.look.isWithin(samePrint * samePrint, of: two.look)
        else { return false }
        return !isNewCast(one, two)
    }

    private static func isStillThere(
        _ a: String, _ b: String, after gap: TimeInterval, in context: Context
    ) -> Bool {
        guard gap <= stillWindow, !RuleSwitches.isDisabled("shot.still"),
              let one = context.signals[a], let two = context.signals[b],
              one.faceCount == 0, two.faceCount == 0,
              let first = context.plates[a], let second = context.plates[b],
              isWithin(
                  context.configuration.sameMomentPageDistance,
                  one.featureVector, two.featureVector
              )
        else { return false }
        return isOneScene(PlateDesk.shared.match(first, second))
    }

    private static func isOneScene(_ match: PlateMatch) -> Bool {
        match.coarse >= sceneFrame && match.fine >= sceneDetail
    }

    /// The one was made of the other. A copy lines up with the takes beside its original
    /// too, only not to the last leaf. One with its edges cut says nothing about which.
    private static func isWholeFile(
        _ a: String, of b: String, in context: Context
    ) -> Bool {
        guard let first = context.plates[a], let second = context.plates[b]
        else { return false }
        return PlateDesk.shared.match(first, second).fine >= wholeFile
    }

    /// Two files of one picture, and nothing was cut off or taken a second later.
    static func isMade(_ a: String, of b: String, in context: Context) -> Bool {
        isCopy(a, b, in: context) && isWholeFile(a, of: b, in: context)
    }

    /// Two files of one picture: saved again later, or with the same date to
    /// the instant.
    ///
    /// Two presses seconds apart can line up as well as two files do. They are
    /// takes, and the better take stays, not the larger file. And the prints
    /// have to agree before the pixels are asked: two pages of one app line up
    /// as well as two files of one photo, and only the prints tell them apart.
    static func isCopy(
        _ a: AssetRecord, _ b: AssetRecord, in context: Context
    ) -> Bool {
        let gap = abs(a.creationDate.timeIntervalSince(b.creationDate))
        guard gap == 0 || gap > PostCandidateGenerator.sittingChainGap
                && !(context.fromCamera.contains(a.stableID)
                    && context.fromCamera.contains(b.stableID)),
              let first = context.plates[a.stableID],
              let second = context.plates[b.stableID],
              let one = context.signals[a.stableID]?.look,
              let two = context.signals[b.stableID]?.look,
              // Nearly all are far apart, and that is seen without opening them up.
              one.isWithin(copyPrintDistance * copyPrintDistance * 1.000_001, of: two),
              isWithin(copyPrintDistance, one.values, two.values)
        else { return false }
        return isCopy(PlateDesk.shared.match(first, second))
    }

    static func isCopy(_ a: String, _ b: String, in context: Context) -> Bool {
        guard let left = context.assets[a], let right = context.assets[b]
        else { return false }
        return isCopy(left, right, in: context)
    }

    /// The pairs of these files whose prints may be as near as those of two copies, and
    /// none that are is missing. A large library has millions of pairs, so each print is
    /// opened once.
    private static func pairsAlike(
        _ many: [AssetRecord], _ few: [AssetRecord], in context: Context
    ) -> [(AssetRecord, AssetRecord)] {
        func print(_ file: AssetRecord) -> [Float] {
            context.signals[file.stableID]?.featureVector.map { Float($0) } ?? []
        }
        let prints = few.map(print)
        return many.flatMap { file in
            let own = print(file)
            return few.indices.filter { mayBeCopies(own, prints[$0]) }.map { (file, few[$0]) }
        }
    }

    /// Says no only when `isWithin` does. It counts in steps of sixteen numbers and leaves
    /// out what is over, which makes no two prints look further apart than they are.
    private static func mayBeCopies(_ one: [Float], _ two: [Float]) -> Bool {
        let steps = min(one.count, two.count) / 16
        // A little more than the bar, for what short numbers lose in the sum.
        let bar = Float(copyPrintDistance * copyPrintDistance * 1.001)
        return steps > 0 && one.withUnsafeBytes { one in
            two.withUnsafeBytes { two in
                var sums = SIMD16<Float>.zero
                for at in 0..<steps {
                    let from = at * MemoryLayout<SIMD16<Float>>.size
                    let apart = one.loadUnaligned(fromByteOffset: from, as: SIMD16<Float>.self)
                        - two.loadUnaligned(fromByteOffset: from, as: SIMD16<Float>.self)
                    sums += apart * apart
                    if at % 4 == 3, sums.sum() > bar { return false }
                }
                return sums.sum() <= bar
            }
        }
    }

    /// Asked of a whole roll for every picture that is up, so it stops as soon
    /// as it knows.
    private static func isWithin(
        _ bar: Double, _ one: [Double], _ two: [Double]
    ) -> Bool {
        guard one.count >= 16, two.count >= 16 else { return false }
        let count = min(one.count, two.count)
        var left = bar * bar, at = 0
        while at < count, left >= 0 {
            let stop = min(at + 64, count)
            while at < stop {
                let apart = one[at] - two[at]
                left -= apart * apart
                at += 1
            }
        }
        return left >= 0
    }

    private static func isCopy(_ match: PlateMatch) -> Bool {
        match.fine >= copyDetail && match.coarse >= copyFrame
    }

    /// Two people more or fewer, or half as many again: somebody walked in.
    /// One face of difference in a group is the detector blinking.
    static func isNewCast(_ a: Int, _ b: Int) -> Bool {
        let few = min(a, b), many = max(a, b)
        return many - few >= 2 || (few >= 1 && 2 * many >= 3 * few)
    }

    /// How large a face has to be beside the largest one, edge by edge, to be
    /// somebody the picture is of. Eighteen pairs of takes differed by one face
    /// and agreed about these: all eighteen were one picture.
    static let mainFace = 0.6

    /// The same question of two frames. One face too many is a new cast only if
    /// it is as near as the others: somebody walking past behind two friends
    /// does not make a second picture of them. Two more are company.
    static func isNewCast(_ a: VisionSignals?, _ b: VisionSignals?) -> Bool {
        let all = (a?.faceCount ?? 0, b?.faceCount ?? 0)
        return isNewCast(all.0, all.1)
            && (abs(all.0 - all.1) != 1 || mainFaces(a) != mainFaces(b))
    }

    /// Two people or more, and each of them is where they were in the other picture: a face
    /// lies within half its width of one over there, and the other way round. One person
    /// alone proves nothing, for every selfie has its face in the same place. Whoever stepped
    /// in behind them makes another picture of it, and two that somebody marked stay two.
    static func allStandWhereTheyStood(
        _ left: AssetRecord, _ right: AssetRecord, in context: Context
    ) -> Bool {
        guard !isNewCast(context.signals[left.stableID], context.signals[right.stableID]),
              !context.isLoved(left.stableID) || !context.isLoved(right.stableID)
        else { return false }
        func stay(_ here: AssetRecord, _ there: AssetRecord) -> Bool {
            let faces = context.signals[here.stableID]?.faceRects ?? []
            let others = context.signals[there.stableID]?.faceRects ?? []
            let tall = Double(here.pixelHeight) / Double(max(1, here.pixelWidth))
            let bar = (faces.map { $0.width * $0.height }.max() ?? 0) * mainFace * mainFace
            let people = faces.filter { $0.width * $0.height >= bar }
            return people.count >= 2 && people.allSatisfy { face in
                others.contains {
                    hypot(
                        $0.x + $0.width / 2 - face.x - face.width / 2,
                        ($0.y + $0.height / 2 - face.y - face.height / 2) * tall
                    ) <= face.width / 2
                }
            }
        }
        return stay(left, right) && stay(right, left)
    }

    /// Whether other people stand in the second picture, or somebody has moved, however alike
    /// the two look. A camera held a little aside or closer moves everybody by as much, and
    /// one held askew turns them all. So one picture is laid on the other by every face and
    /// by every two, and it counts who is left over. Of two people nobody can say whether one
    /// stood up or the horizon leans: there only coming closer or going apart is a move.
    static func showsOthersOrAMove(
        _ left: AssetRecord, _ right: AssetRecord, in context: Context
    ) -> Bool {
        typealias Face = (x: Double, y: Double, width: Double)
        func people(_ asset: AssetRecord) -> [Face] {
            let faces = context.signals[asset.stableID]?.faceRects ?? []
            let tall = Double(asset.pixelHeight) / Double(max(1, asset.pixelWidth))
            let bar = max(
                leastFace, (faces.map { $0.width * $0.height }.max() ?? 0) * mainFace * mainFace
            )
            return faces.filter { $0.width * $0.height >= bar }.map {
                ($0.x + $0.width / 2, ($0.y + $0.height / 2) * tall, $0.width)
            }
        }
        let both = [people(left), people(right)].sorted { $0.count < $1.count }
        let few = both[0], many = both[1]
        let gap = abs(left.creationDate.timeIntervalSince(right.creationDate))
        guard gap > onePress, !few.isEmpty else { return false }
        let isNew = isNewCast(few.count, many.count)
            && isNewCast(context.signals[left.stableID], context.signals[right.stableID])
        if isNew, gap > context.configuration.sameMomentWindow { return true }
        guard isNew || few.count == many.count && few.count >= 2 else { return false }

        func middle(_ people: [Face]) -> Double { people.map(\.width).sorted()[people.count / 2] }
        /// None, and those that bring a second face as well onto one that is as far away.
        func turns(_ own: Face, _ its: Face, _ closer: Double) -> [Double] {
            [0] + few.flatMap { one in
                many.compactMap { two -> Double? in
                    let from = (x: (one.x - own.x) * closer, y: (one.y - own.y) * closer)
                    let to = (x: two.x - its.x, y: two.y - its.y)
                    let long = hypot(from.x, from.y), wide = hypot(to.x, to.y)
                    guard long > 0, wide > 0,
                          abs(long - wide) <= max(one.width * closer, two.width) / 2
                    else { return nil }
                    let turn = atan2(from.x * to.y - from.y * to.x, from.x * to.x + from.y * to.y)
                    return abs(turn) <= mostAskew ? turn : nil
                }
            }
        }
        var fewest = Int.max, step = Double.infinity
        for closer in [1, middle(many) / middle(few)] {
            for own in few {
                for its in many {
                    for turn in turns(own, its, closer) {
                        let (sine, cosine) = (sin(turn), cos(turn))
                        /// How far apart these two are then, in widths of the larger face.
                        func apart(_ one: Face, _ two: Face) -> Double {
                            let x = (one.x - own.x) * closer, y = (one.y - own.y) * closer
                            return hypot(
                                two.x - its.x - x * cosine + y * sine,
                                two.y - its.y - x * sine - y * cosine
                            ) / max(one.width * closer, two.width)
                        }
                        let mine = few.filter { one in many.allSatisfy { apart(one, $0) > 0.5 } }
                        let theirs = many.filter { two in few.allSatisfy { apart($0, two) > 0.5 } }
                        let alone = isNew ? mine.count : max(mine.count, theirs.count)
                        guard alone > 0 else { return false }
                        let far = mine.count == 1 && theirs.count == 1
                            ? apart(mine[0], theirs[0]) : .infinity
                        if (alone, far) < (fewest, step) { (fewest, step) = (alone, far) }
                    }
                }
            }
        }
        // Within seconds a face more is mostly one that was not found before, and so are two
        // that seem to have changed places. Whoever moved is still close by.
        return isNew || fewest == 1 && step <= farthestStep
    }

    /// The least of a picture a face fills whose place is sure, and how far somebody moves
    /// between two takes, in widths of that face. Shoulder to shoulder two are further apart.
    private static let leastFace = 0.0025
    private static let farthestStep = 1.25
    /// Half way to lying on its side. Beyond that three people fit onto their own reflection.
    private static let mostAskew = Double.pi / 4

    static func mainFaces(_ signal: VisionSignals?) -> Int {
        let edges = (signal?.faceRects ?? []).map { ($0.width * $0.height).squareRoot() }
        let bar = (edges.max() ?? 0) * mainFace
        return edges.count { $0 >= bar }
    }

    private static func distance(
        _ a: VisionSignals?, _ b: VisionSignals?
    ) -> Double? {
        // Narrow vectors put every frame of a day on top of each other.
        guard let one = a?.featureVector, one.count >= 16,
              let two = b?.featureVector, two.count >= 16
        else { return nil }
        return ReplayMath.vectorDistance(one, two)
    }

    // MARK: Which one stays

    /// Whether `a` takes `b`'s place for a reason a score cannot outvote: it is
    /// the source `b` was copied from, or the favourite of two takes, or one is a clip
    /// and the other a photo and `a` has at least twice the edge.
    static func outranks(_ a: String, _ b: String, in context: Context) -> Bool {
        guard let left = context.assets[a], let right = context.assets[b]
        else { return false }
        if isCopy(left, right, in: context) {
            return source(among: [left, right], in: context)?.id == a
        }
        if context.isLoved(a) != context.isLoved(b) { return context.isLoved(a) }
        return (left.mediaType == .video) != (right.mediaType == .video)
            && max(left.pixelWidth, left.pixelHeight)
                > 2 * max(right.pixelWidth, right.pixelHeight)
    }

    /// The other takes of a shot that could stand in its place: a photograph of the
    /// same people in the same moment. A picture with an animal in it has none, for
    /// the person behind the dog is not what it is of.
    static func rivals(
        of id: String, among others: [String], in context: Context
    ) -> [String] {
        guard let asset = context.assets[id], asset.mediaType != .video,
              !context.isLoved(id), let signal = context.signals[id],
              signal.faceQuality != nil, !showsAnAnimal(signal)
        else { return [] }
        return others.filter { other in
            guard other != id, let take = context.assets[other],
                  take.mediaType != .video,
                  let its = context.signals[other], its.faceQuality != nil,
                  !isNewCast(signal, its), mainFaces(signal) == mainFaces(its),
                  !showsAnAnimal(its),
                  // The small copy a friend sent back is not the better take.
                  max(take.pixelWidth, take.pixelHeight) * 2
                      >= max(asset.pixelWidth, asset.pixelHeight)
            else { return false }
            return isSame(asset, take, in: context)
        }
    }

    /// What a smile may cost of the whole picture, in the units of `worth`. From one
    /// second to the next `worth` differs by nearly half of this on average.
    static let smileIsWorth = 0.1

    /// Of the other takes of a shot, the one in which the same people clearly
    /// came out better. Everybody has several pictures of one moment and shows
    /// the one where they laugh and nobody looks away.
    ///
    /// A smile decides, where one was seen (`FaceExpression`). Otherwise the faces
    /// do, and what they gain has to outweigh what the whole picture loses
    /// (`worth`, what the feed would give each of them).
    ///
    /// - Parameter rivals: from `rivals(of:among:in:)`.
    static func betterTake(
        of id: String, among rivals: [String], in context: Context,
        worth: [String: Double] = [:]
    ) -> String? {
        guard let signal = context.signals[id], let quality = signal.faceQuality
        else { return nil }
        let smiles = !RuleSwitches.isDisabled("rank.happierTake")
        let better = rivals.compactMap { other -> (id: String, mood: Int, sum: Double)? in
            guard let its = context.signals[other], let faces = its.faceQuality
            else { return nil }
            let gain = faces - quality
            let loss = (worth[id] ?? 0) - (worth[other] ?? 0)
            if smiles, let mine = signal.expression, let theirs = its.expression,
               mine.isComparable(to: theirs) {
                guard !mine.isHappier(than: theirs) else { return nil }
                // As happy, no worse a picture, and somebody looks this way again.
                let looksHere = theirs.mood == mine.mood && theirs.away < mine.away
                    && gain >= 0 && its.aestheticScore >= signal.aestheticScore
                if theirs.isHappier(than: mine) || looksHere {
                    guard loss <= smileIsWorth else { return nil }
                    return (other, theirs.mood - mine.mood, gain - loss)
                }
            }
            guard gain >= FaceQuality.clearlyBetter, gain > loss else { return nil }
            return (other, 0, gain - loss)
        }
        return better.max {
            ($0.mood, $0.sum, $1.id) < ($1.mood, $1.sum, $0.id)
        }?.id
    }

    /// The take to show of a shot: from one to a better one, until in none of the rest
    /// anybody came out better. The first may have been picked by its faces alone, and
    /// says nothing about who laughs in the others.
    static func bestTake(
        of id: String, among rivals: [String], in context: Context,
        worth: [String: Double] = [:]
    ) -> String? {
        var shown = id, left = rivals
        while let next = betterTake(of: shown, among: left, in: context, worth: worth) {
            left.removeAll { $0 == next }
            // Many small steps may not cost what one is not allowed to.
            guard shown == id || (worth[id] ?? 0) - (worth[next] ?? 0) <= smileIsWorth
            else { continue }
            shown = next
        }
        return shown == id ? nil : shown
    }

    /// Other photographs of a view with nobody in it, from the same moment.
    static func views(
        of id: String, among others: [String], in context: Context
    ) -> [String] {
        func isView(_ id: String) -> AssetRecord? {
            guard let asset = context.assets[id], asset.mediaType != .video,
                  let signal = context.signals[id], signal.faceCount == 0,
                  !showsAnAnimal(signal)
            else { return nil }
            return asset
        }
        guard let asset = isView(id), !context.isLoved(id) else { return [] }
        return others.filter { other in
            guard other != id, let take = isView(other),
                  max(take.pixelWidth, take.pixelHeight) * 2
                      >= max(asset.pixelWidth, asset.pixelHeight)
            else { return false }
            return isSame(asset, take, in: context)
        }
    }

    /// How much less a picture may be worth, and how much plainer it may look, to take
    /// another's page because it fills the phone.
    static let pageIsWorth = 0.05

    /// Those of these takes that nobody would call the worse picture, the best first.
    /// `isKnown` is false while nobody has looked who smiles in one of the two.
    static func equals(
        of id: String, among takes: [String], in context: Context,
        worth: [String: Double] = [:]
    ) -> [(id: String, isKnown: Bool)] {
        guard let mine = context.signals[id] else { return [] }
        typealias Equal = (id: String, isKnown: Bool, mood: Int, sum: Double)
        return takes.compactMap { other -> Equal? in
            guard other != id, let its = context.signals[other] else { return nil }
            let loss = (worth[id] ?? 0) - (worth[other] ?? 0)
            let gain = (its.faceQuality ?? 0) - (mine.faceQuality ?? 0)
            guard loss <= pageIsWorth, gain >= -FaceQuality.clearlyBetter,
                  mine.aestheticScore - its.aestheticScore <= pageIsWorth
            else { return nil }
            guard mine.faceQuality != nil else { return (other, true, 0, gain - loss) }
            guard let one = mine.expression, let two = its.expression
            else { return (other, false, 0, gain - loss) }
            guard two.isAsHappy(as: one) else { return nil }
            return (other, true, two.balance - one.balance, gain - loss)
        }
        .sorted { ($0.mood, $0.sum, $1.id) > ($1.mood, $1.sum, $0.id) }
        .map { ($0.id, $0.isKnown) }
    }

    private static func showsAnAnimal(_ signal: VisionSignals) -> Bool {
        signal.sceneLabels.contains {
            $0.confidence >= 0.2 && SceneWords.companion($0.label) != nil
        }
    }

    /// The file that others were made of.
    struct Source {
        let id: String
        /// Somebody marked one of the others, and this one came in as the same picture. So
        /// it has that heart, which nobody has to ask about again.
        var hasTheirHeart = false
    }

    /// Of all the files of this picture on the roll, the one the others were made of.
    static func source(of id: String, in context: Context) -> Source {
        guard let asset = context.assets[id],
              let found = source(among: [asset] + context.copies(of: id), in: context),
              found.id != id else { return Source(id: id) }
        guard let marked = context.assets[found.id], marked.isFavorite else { return found }
        // Seconds from its original other takes look like it too. From one of those the
        // heart leads to the copy, and only from there to what that was made of.
        return source(among: [marked] + context.copies(of: found.id), in: context) ?? found
    }

    /// Of several files of one picture: the one a camera signed, when nobody signed the
    /// others, else the one that existed first, for a picture saved again carries the day
    /// it was saved. What has less than a third of the pixels of the largest came through a
    /// chat, and is not the one to show. Whoever marked one of them meant the picture, so a
    /// heart moves to the file it was made of, and to no other take. All are asked at once:
    /// two by two, the old small, the middle and the new large one beat each other in turn.
    static func source(among files: [AssetRecord], in context: Context) -> Source? {
        func area(_ file: AssetRecord) -> Int { file.pixelWidth * file.pixelHeight }
        let marked = files.filter(\.isFavorite)
        var left = marked.isEmpty ? files : files.filter { file in
            file.isFavorite || marked.contains {
                isWholeFile(file.stableID, of: $0.stableID, in: context)
            }
        }
        // A header nobody has read yet may well be there.
        if left.contains(where: \.provenance.attestsCapture) {
            left.removeAll(where: \.provenance.headerProvenAbsent)
        }
        let largest = left.map(area).max() ?? 0
        return left.filter { area($0) * 3 >= largest }.min {
            if $0.creationDate != $1.creationDate { return $0.creationDate < $1.creationDate }
            if area($0) != area($1) { return area($0) > area($1) }
            if $0.isFavorite != $1.isFavorite { return $0.isFavorite }
            return $0.stableID < $1.stableID
        }.map { Source(id: $0.stableID, hasTheirHeart: !marked.isEmpty && !$0.isFavorite) }
    }

    /// The score the duplicate wall already picks its keeper by.
    static func worth(_ id: String, in context: Context) -> Double {
        let signal = context.signals[id]
        return (signal?.aestheticScore ?? 0.5)
            + min(0.09, Double(signal?.faceCount ?? 0) * 0.03)
    }

    // MARK: What is already up

    /// The frames a feed shows, filed by sitting, so asking whether a picture
    /// is already up costs a few comparisons and not a walk over the feed.
    struct Shown {
        let context: Context
        private var ids: Set<String> = []
        private var sittings: [Int: [AssetRecord]] = [:]
        private var frames: [AssetRecord] = []
        /// What a camera is not known to have written: the only frames that
        /// can be copies of one it did.
        private var loose: [AssetRecord] = []
        private var all: [AssetRecord] = []

        init(_ frames: some Sequence<String> = [], in context: Context) {
            self.context = context
            for id in frames { insert(id) }
        }

        mutating func insert(_ id: String) {
            guard let asset = context.assets[id], ids.insert(id).inserted
            else { return }
            sittings[Self.sitting(asset), default: []].append(asset)
            frames.append(asset)
            guard context.plates[id] != nil else { return }
            all.append(asset)
            if !context.fromCamera.contains(id) { loose.append(asset) }
        }

        func contains(_ id: String) -> Bool { ids.contains(id) }

        /// Every other frame up there that is the same shot as this one.
        func twins(of id: String) -> [String] {
            guard let asset = context.assets[id] else { return [] }
            var found = Set(frames.filter {
                $0.stableID != id && hasSamePrint(asset, $0, in: context)
            }.map(\.stableID))
            for other in files(against: id)
            where other.stableID != id && isCopy(asset, other, in: context) {
                found.insert(other.stableID)
            }
            for other in besides(asset)
            where !found.contains(other.stableID) && isSame(asset, other, in: context) {
                found.insert(other.stableID)
            }
            return found.sorted()
        }

        /// Asked of thousands of pictures nobody chose, so one twin is enough, and the
        /// questions that cost nothing come before the pixels.
        func shows(_ id: String) -> Bool {
            guard !ids.contains(id) else { return true }
            guard let asset = context.assets[id] else { return false }
            return besides(asset).contains { isSame(asset, $0, in: context) }
                || frames.contains {
                    $0.stableID != id && hasSamePrint(asset, $0, in: context)
                }
                || files(against: id).contains {
                    $0.stableID != id && isCopy(asset, $0, in: context)
                }
        }

        /// Those that can be a copy of it, or it of them.
        private func files(against id: String) -> [AssetRecord] {
            context.fromCamera.contains(id) ? loose : all
        }

        /// Those of its sitting and the ones around that.
        private func besides(_ asset: AssetRecord) -> [AssetRecord] {
            let id = asset.stableID, at = Self.sitting(asset)
            // With nobody in it a scene is itself for longer than a sitting.
            let reach = context.signals[id]?.faceCount == 0
                ? Int(stillWindow / PostCandidateGenerator.sittingChainGap) : 1
            return ((at - reach)...(at + reach)).flatMap { sittings[$0] ?? [] }
                .filter { $0.stableID != id }
        }

        private static func sitting(_ asset: AssetRecord) -> Int {
            Int((asset.creationDate.timeIntervalSinceReferenceDate
                / PostCandidateGenerator.sittingChainGap).rounded(.down))
        }
    }

    // MARK: The last look

    /// One post as the last look sees it.
    struct Telling {
        /// In page order; the first is the cover.
        var frames: [String]
        /// Already in front of the reader. It never loses a frame.
        var isLocked = false
        /// A month's or a subject's bag, which holds what no telling claimed.
        var isBag = false
    }

    /// Which frames leave which post so that no shot is up twice.
    ///
    /// Frames are taken best claim first, and one stays only if nothing that
    /// already stayed is the same shot. So whatever leaves, leaves for a frame
    /// that is certainly still there: judged pair by pair, B could give way to
    /// A after C had given way to B, and C's picture would be gone.
    static func leaving(
        _ tellings: [Telling], in context: Context
    ) -> [Set<String>] {
        struct Claim {
            let post: Int
            let id: String
            let place: Int
            var rank: [Double]
        }
        var all = Shown(in: context)
        var home: [String: Int] = [:]
        for (post, telling) in tellings.enumerated() {
            for id in telling.frames where home[id] == nil {
                home[id] = post
                all.insert(id)
            }
        }
        var claims: [Claim] = []
        for (post, telling) in tellings.enumerated() {
            for (place, id) in telling.frames.enumerated() where home[id] == post {
                let twins = all.twins(of: id)
                // The file the others were made of, or the next best if that is not up.
                let copies = twins.filter { isCopy(id, $0, in: context) }
                var source = copies.isEmpty ? id : Self.source(of: id, in: context).id
                if source != id, !copies.contains(source) {
                    let up = ([id] + copies).compactMap { context.assets[$0] }
                    source = Self.source(among: up, in: context)?.id ?? id
                }
                // A clip gives way to the sharper photo of the same second
                // only on its own page. Between posts the better telling wins.
                let outranked = twins.contains { other in
                    guard home[other] != post || place != 0 else { return false }
                    return copies.contains(other)
                        ? other == source
                        : home[other] == post && outranks(other, id, in: context)
                }
                // Whichever file has the heart, the picture is loved.
                let isLoved = ([id] + twins).contains {
                    context.isLoved($0) && ($0 == id || isCopy(id, $0, in: context)
                        && isWholeFile(id, of: $0, in: context))
                }
                claims.append(Claim(post: post, id: id, place: place, rank: [
                    telling.isLocked ? 1 : 0,
                    isLoved ? 1 : 0,
                    outranked ? 0 : 1,
                    telling.frames.count > 1 ? 1 : 0,
                    telling.isBag ? 0 : 1,
                    place == 0 ? 1 : 0,
                    -Double(telling.frames.count),
                    worth(id, in: context),
                ]))
            }
        }
        claims.sort {
            $0.rank == $1.rank
                ? ($0.post, $0.place) < ($1.post, $1.place)
                : $1.rank.lexicographicallyPrecedes($0.rank)
        }
        let manyDays = tellings.map { isAboutManyDays($0.frames, in: context) }
        var staying = Shown(in: context)
        var kept = [[String]](repeating: [], count: tellings.count)
        var leaving = [Set<String>](repeating: [], count: tellings.count)
        for claim in claims {
            let post = claim.post
            if !tellings[post].isLocked,
               staying.shows(claim.id) || kept[post].contains(where: {
                   isPanoramaOfIt($0, claim.id, in: context)
                       || manyDays[post] && isOneMoment($0, claim.id, in: context)
               }) {
                leaving[post].insert(claim.id)
            } else {
                staying.insert(claim.id)
                kept[post].append(claim.id)
            }
        }
        for (post, id) in scenesAgain(tellings, kept: kept, in: context) {
            leaving[post].insert(id)
        }
        return leaving
    }

    /// A photo and, seconds later, the panorama of the same view. On one page
    /// they are that view twice. Later on the walk they are if the pixels say so too.
    private static func isPanoramaOfIt(
        _ a: String, _ b: String, in context: Context
    ) -> Bool {
        guard !RuleSwitches.isDisabled("shot.sitting"),
              let left = context.assets[a], let right = context.assets[b],
              isPanorama(left) != isPanorama(right),
              let one = context.signals[a], let two = context.signals[b],
              isWithin(onePressDistance, one.featureVector, two.featureVector)
        else { return false }
        let gap = abs(left.creationDate.timeIntervalSince(right.creationDate))
        return gap <= context.configuration.sameMomentWindow
            || gap <= stillWindow && !isNewCast(one, two) && coincide(a, b, in: context)
    }

    private static func isPanorama(_ asset: AssetRecord) -> Bool {
        let edges = (Double(asset.pixelWidth), Double(asset.pixelHeight))
        return asset.mediaType != .video
            && max(edges.0, edges.1) >= panorama * max(1, min(edges.0, edges.1))
    }

    // MARK: The same scene on another day

    /// How near two prints have to be for a scene with nobody in it to be the
    /// same picture whatever the day. In two whole libraries the pairs that
    /// were are .22 apart, and from .31 up they show one subject in two moods.
    static let againDistance = 0.25

    /// What two posts both show, though not from one sitting. Neither post
    /// goes for it if one of them can spare the picture: the longer one gives
    /// it up, and between equals the better picture stays.
    private static func scenesAgain(
        _ tellings: [Telling], kept: [[String]], in context: Context
    ) -> [(post: Int, id: String)] {
        guard !RuleSwitches.isDisabled("shot.sceneAgain") else { return [] }
        var left = kept.map(\.count)
        let scenes = kept.enumerated().flatMap { post, ids in
            ids.compactMap { id -> (post: Int, id: String, print: [Double])? in
                guard let signal = context.signals[id], signal.faceCount == 0,
                      signal.featureVector.count >= 16,
                      context.assets[id]?.mediaType != .video else { return nil }
                return (post, id, signal.featureVector)
            }
        }
        var gone: [Bool] = Array(repeating: false, count: scenes.count)
        for one in scenes.indices {
            for two in scenes.indices.dropFirst(one + 1)
            where !gone[one] && !gone[two] && scenes[one].post != scenes[two].post
                && isWithin(againDistance, scenes[one].print, scenes[two].print) {
                /// What it costs to take this one down, dearest first.
                func price(_ at: Int) -> [Double] {
                    let (post, id, _) = scenes[at]
                    return [
                        tellings[post].isLocked ? 1 : 0,
                        context.isLoved(id) ? 1 : 0,
                        left[post] == 1 ? 1 : 0,
                        worth(id, in: context),
                    ]
                }
                let leaves = price(one).lexicographicallyPrecedes(price(two)) ? one : two
                guard !tellings[scenes[leaves].post].isLocked else { continue }
                gone[leaves] = true
                left[scenes[leaves].post] -= 1
            }
        }
        return scenes.indices.filter { gone[$0] }.map { (scenes[$0].post, scenes[$0].id) }
    }

    // MARK: One moment in a post about many days

    /// A post that reaches this far is about a season or a dog, not about an
    /// evening.
    static let manyDays: TimeInterval = 2 * 86_400

    private static func isAboutManyDays(
        _ frames: [String], in context: Context
    ) -> Bool {
        let dates = frames.compactMap { context.assets[$0]?.creationDate }
        guard let first = dates.min(), let last = dates.max() else { return false }
        return last.timeIntervalSince(first) > manyDays
    }

    /// Two close-ups of a dog, seconds apart, are the story of that evening.
    /// In a post about half a year they are one picture shown twice, however
    /// little their prints agree. A minute later the dog is laughing, and that
    /// is another picture there too. So is the same tree with other people in
    /// front of it, and what the owner marked stays.
    private static func isOneMoment(
        _ a: String, _ b: String, in context: Context
    ) -> Bool {
        guard !RuleSwitches.isDisabled("shot.oneMoment"),
              let left = context.assets[a], let right = context.assets[b],
              left.mediaType != .video, right.mediaType != .video,
              !context.isLoved(a) || !context.isLoved(b),
              abs(left.creationDate.timeIntervalSince(right.creationDate))
                <= sceneWindow
        else { return false }
        return !isNewCast(context.signals[a], context.signals[b])
    }
}

private extension GreyPixels {
    /// How much a pixel differs from its neighbours, for what it differs from those four
    /// further on: a dark or a flat picture is not a blurred one.
    var crispness: Float {
        var near: Float = 0, far: Float = 1
        for y in 1..<(height - 4) {
            for at in (y * width + 1)..<((y + 1) * width - 4) {
                let here = values[at]
                near += abs(
                    4 * here - values[at - 1] - values[at + 1]
                        - values[at - width] - values[at + width]
                )
                far += abs(values[at + 4] - here) + abs(values[at + 4 * width] - here)
            }
        }
        return near / far
    }

    /// The picture at a quarter of its size, with the light around each place taken out.
    var outline: GreyPixels {
        func mean(_ from: GreyPixels, _ across: Range<Int>, _ down: Range<Int>) -> Float {
            let columns = across.clamped(to: 0..<from.width)
            let rows = down.clamped(to: 0..<from.height)
            return rows.reduce(0) { sum, y in
                columns.reduce(sum) { $0 + from.values[y * from.width + $1] }
            } / Float(columns.count * rows.count)
        }
        func made(_ tone: (Int, Int) -> Float) -> GreyPixels {
            let width = width / 4, height = height / 4
            return GreyPixels(width: width, height: height, values: (0..<width * height).map {
                tone($0 % width, $0 / width)
            })
        }
        let small = made { x, y in mean(self, 4 * x..<4 * x + 4, 4 * y..<4 * y + 4) }
        return made { x, y in
            small.values[y * small.width + x] - mean(small, x - 3..<x + 4, y - 3..<y + 4)
        }
    }

    /// The best correlation of two outlines, moved by up to an eighth of their length.
    func likeness(to other: GreyPixels) -> Float {
        var best: Float = 0
        for dy in -3...3 {
            for dx in -3...3 {
                var shared: Float = 0, mine: Float = 0, its: Float = 0, count = 0
                for y in stride(from: max(0, dy), to: min(height, other.height + dy), by: 1) {
                    for x in stride(from: max(0, dx), to: min(width, other.width + dx), by: 1) {
                        let one = values[y * width + x]
                        let two = other.values[(y - dy) * other.width + x - dx]
                        shared += one * two
                        mine += one * one
                        its += two * two
                        count += 1
                    }
                }
                guard 10 * count >= 6 * max(values.count, other.values.count) else { continue }
                best = max(best, shared / max(1, mine * its).squareRoot())
            }
        }
        return best
    }
}
