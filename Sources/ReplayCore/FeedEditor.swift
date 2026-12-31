import Foundation

/// The editor: the pass that decides what a finished post keeps, what it opens
/// on, whether it runs, and what the reader meets first.
///
/// Every earlier pass asks whether frames belong together; this one asks
/// whether a frame is worth a swipe, which the aesthetic score cannot say. It
/// uses the interest head (`InterestHead.weights.json`).
///
/// Four decisions, in order, and each only ever removes or re-orders. A post
/// leaves this pass holding a subset of the frames it arrived with, so
/// nothing here can put an unjudged frame in front of the reader:
///
/// 1. `trim`     — a frame leaves when it is filler, or when the post already
///                 shows that picture. A favourite never leaves.
/// 2. `open`     — the post opens on somebody, at their best.
/// 3. `withdraw` — a post with nothing worth stopping for does not run.
/// 4. `arrange`  — the strongest posts the library has come first, chosen so
///                 that no two near each other tell the same thing.
extension FeedRanker {

    struct EditOutcome {
        var filler = 0
        var repeats = 0
        var strangers = 0
        var trimmedPosts = 0
        var reopened = 0
        var withdrawn: [Int] = []
        var pets = 0
        var fillerBar = 0.0
        var postBar = 0.0
        var strictBar = 0.0
        var looseBar = 0.0
        var repeatBars: RepeatBars?

        func report(storefront: Int) -> String {
            let bars = String(
                format: "(filler under %.2f, posts under %.2f, one picture at %.2f to %.2f)",
                fillerBar, postBar, strictBar, looseBar
            )
            return "editor: \(filler) filler frames, \(repeats) repeats and "
                + "\(strangers) plain frames that shared nothing with the rest left "
                + "\(trimmedPosts) posts, \(reopened) posts open on a better frame, "
                + "\(withdrawn.count - pets) posts with nothing to stop for did "
                + "not run, nor \(pets) more of the pet, "
                + "\(storefront) opening slots were arranged \(bars)."
        }
    }

    /// Sweep seam, on the same terms as `SequenceOverrides`: a knob costs a
    /// run instead of a rebuild, and an unset variable changes nothing.
    enum EditorOverrides {
        private static let raw = ProcessInfo.processInfo.environment
        static func double(_ name: String, _ fallback: Double) -> Double {
            raw["REPLAY_EDIT_\(name)"].flatMap(Double.init) ?? fallback
        }
    }

    /// Everything the editor reads about one frame, computed once.
    struct EditorDesk {
        let worth: [String: Double]
        let faceBar: Double
        let medianFace: Double
        let aestheticMedian: Double
        let aestheticSpread: Double
        let assetsByID: [String: AssetRecord]
        let signals: [String: VisionSignals]
        let configuration: TuningConfiguration

        init(context: RankingContext, assetsByID: [String: AssetRecord]) {
            worth = context.worthByID
            faceBar = context.faceAreaBar
            self.assetsByID = assetsByID
            signals = context.signals
            configuration = context.configuration
            var faces: [Double] = []
            var looks: [Double] = []
            for signal in context.measured.values {
                looks.append(signal.aestheticScore)
                for rect in signal.faceRects {
                    let area = rect.width * rect.height
                    if area >= context.faceAreaBar { faces.append(area) }
                }
            }
            faces.sort()
            looks.sort()
            medianFace = faces.isEmpty ? 0.02 : faces[faces.count / 2]
            let middle = looks.isEmpty ? 0.5 : looks[looks.count / 2]
            let high = looks.isEmpty ? 1 : looks[min(looks.count - 1, looks.count * 9 / 10)]
            aestheticMedian = middle
            aestheticSpread = max(0.05, high - middle)
        }

        /// A picture that has something to make up for before it may be a post
        /// by itself: nobody is in it, or no more than a speck of somebody, and
        /// it is not among the best-looking the library has, or a face is many
        /// times the size faces are here, which is somebody leaning into the
        /// lens. In a library of close portraits that is the usual size.
        func isHardToCarryAlone(_ id: String) -> Bool {
            company(id) < Self.speck ? !isLooker(id) : isInTheLens(id)
        }

        /// How many people are near, whether or not the picture's edge cuts them: each
        /// face counts up to one usual face of this library.
        func company(_ id: String) -> Double {
            (signals[id]?.faceRects ?? [])
                .map { $0.width * $0.height }.filter { $0 >= faceBar }
                .reduce(standIns(id)) { $0 + min(1, $1 / medianFace) }
        }

        func isInTheLens(_ id: String) -> Bool {
            (signals[id]?.faceRects ?? []).contains {
                $0.width * $0.height > EditorOverrides.double("LENSFACE", 16) * medianFace
            }
        }

        /// All its faces together are less than this share of one usual face.
        static let speck = 1.0 / 3

        /// How much of somebody this frame shows: each face counts up to one
        /// typical face of this roll, so a giant selfie is one person and a
        /// table of friends is five. A face cut by the frame edge is nobody.
        func presence(_ id: String) -> Double {
            guard let signal = signals[id] else { return 0 }
            return signal.faceRects.reduce(standIns(id)) { sum, rect in
                let area = rect.width * rect.height
                guard area >= faceBar, rect.x >= 0, rect.y >= 0,
                      rect.x + rect.width <= 1, rect.y + rect.height <= 1
                else { return sum }
                return sum + min(1, area / medianFace)
            }
        }

        /// Somebody to look at, and not the half of a head that a picture of
        /// something else cuts off: the face stands clear of the picture's edge.
        func showsSomebodyWhole(_ id: String) -> Bool {
            signals[id]?.faceRects.contains { rect in
                rect.width * rect.height >= faceBar
                    && min(rect.x, 1 - rect.x - rect.width) >= 0.1 * rect.width
                    && min(rect.y, 1 - rect.y - rect.height) >= 0.1 * rect.height
            } ?? false
        }

        func hasFace(_ id: String) -> Bool {
            signals[id]?.hasSomebody(filling: faceBar) ?? false
        }

        /// Whoever shows no face, where nobody does, is one usual face each.
        private func standIns(_ id: String) -> Double {
            Double(signals[id]?.peopleWithoutAFace ?? 0)
        }

        /// The interest head's word for this frame; a favourite needs none.
        func appeal(_ id: String) -> Double {
            assetsByID[id]?.isFavorite == true ? 1 : (worth[id] ?? 0)
        }

        func isClip(_ id: String) -> Bool {
            assetsByID[id]?.mediaType == .video
        }

        /// Among the best-looking tenth of this library.
        func isLooker(_ id: String) -> Bool {
            (signals[id]?.aestheticScore ?? 0) >= aestheticMedian + aestheticSpread
        }

        /// The junk probe is surer that this is clutter than the interest head
        /// is that it is worth seeing, with the question of a camera's name
        /// left out. A photographed television has a camera's name, and faces,
        /// and is still a television: read by eye, three in four of these were
        /// nothing to stop for in either of two people's libraries.
        func isDoubted(_ id: String) -> Bool {
            guard !RuleSwitches.isDisabled("rank.scrapsGo"),
                  let asset = assetsByID[id], !asset.isFavorite,
                  let signal = signals[id],
                  let junk = configuration.junkProbe?.probabilityWithoutTheHeader(
                    embedding: signal.featureVector,
                    scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
                  )
            else { return false }
            return junk >= max(0.5, (worth[id] ?? 0) + EditorOverrides.double("DOUBT", 0.15))
        }

        /// Whether a page of this is a wasted swipe. A plain picture with
        /// nothing alive in it is more often filler than not a little above
        /// the bar too, and so is a plain panorama, whoever is in it.
        func isFiller(_ id: String, bar: Double) -> Bool {
            guard let worth = worth[id] else { return false }
            guard !RuleSwitches.isDisabled("rank.scrapsGo") else { return worth < bar }
            if isDoubted(id) { return true }
            return worth < bar + ((hasLife(id) && !isPanorama(id)) || isLooker(id)
                ? 0 : EditorOverrides.double("NOBODY", 0.04))
        }

        /// A sweep of the camera. On an upright phone it is a strip, and the
        /// people in it are specks, bent where the pictures were joined.
        func isPanorama(_ id: String) -> Bool {
            guard let asset = assetsByID[id], asset.mediaType != .video else { return false }
            return asset.pixelWidth >= 2 * asset.pixelHeight
        }

        func hasLife(_ id: String) -> Bool {
            presence(id) > 0 || signals[id]?.sceneLabels.contains {
                $0.confidence >= 0.5 && ["people", "animal"].contains($0.label.lowercased())
            } ?? false
        }

        /// Saved out of an app that draws on pictures: a still exactly as large
        /// as a phone's screen, and no camera wrote it. It may be a lovely
        /// evening, and it may have a line of text across the middle.
        func isMadeOnAScreen(_ id: String) -> Bool {
            guard let asset = assetsByID[id], asset.mediaType != .video,
                  asset.provenance.headerProvenAbsent else { return false }
            return Self.phoneScreens.contains([
                min(asset.pixelWidth, asset.pixelHeight),
                max(asset.pixelWidth, asset.pixelHeight),
            ])
        }

        /// Somebody typed on it, or an app wrote on it.
        func readsWords(_ id: String) -> Bool {
            signals[id]?.recognizedText?.contains {
                $0.confidence >= 0.5 && $0.text.filter(\.isLetter).count >= 3
            } ?? false
        }

        /// Every iPhone's screen in pixels, the short side first.
        private static let phoneScreens: Set<[Int]> = [
            [640, 960], [640, 1_136], [750, 1_334], [828, 1_792],
            [1_080, 1_920], [1_080, 2_340], [1_125, 2_436], [1_170, 2_532],
            [1_179, 2_556], [1_206, 2_622], [1_242, 2_208], [1_242, 2_688],
            [1_260, 2_736], [1_284, 2_778], [1_290, 2_796], [1_320, 2_868],
        ]

        static let phoneScreenHeights = Set(phoneScreens.compactMap(\.last))

        /// The order in which frames deserve the front of a post. A plain
        /// photograph goes before one an app has drawn on, unless that is much
        /// the better picture: the first post of a feed opened on a line typed
        /// across three friends, with a clean one of them right behind it.
        func openingValue(_ id: String) -> Double {
            let p = min(max(worth[id] ?? 0.5, 0.001), 0.999)
            let look = ((signals[id]?.aestheticScore ?? aestheticMedian)
                - aestheticMedian) / aestheticSpread
            return EditorOverrides.double("PRESENCE", 1) * log2(1 + presence(id))
                + EditorOverrides.double("WORTH", 1) * log(p / (1 - p))
                + EditorOverrides.double("LOOK", 0.75) * look
                - (isMadeOnAScreen(id) && assetsByID[id]?.isFavorite != true
                    && !RuleSwitches.isDisabled("rank.plainPictureOpens") ? 1 : 0)
        }

        /// The same with somebody in it and a still picture counted on top, which is
        /// how a finished post chooses the one it opens on.
        func lead(_ id: String) -> Double {
            openingValue(id)
                + (presence(id) > 0 ? EditorOverrides.double("PERSON", 0.6) : 0)
                + (isClip(id) ? 0 : EditorOverrides.double("STILL", 1))
        }
    }

    // MARK: - What a page of loose ends is about

    /// What a photograph needs to have a post to itself when no story claims
    /// it. Among rated stills, seven in ten scored under 0.40 were dull; from
    /// 0.62 up it was one in eight, from 0.70 one in fifty.
    static var loneLeftoverBar: Double { EditorOverrides.double("STRAY", 0.62) }

    /// The interest head vouches for this photograph on its own.
    ///
    /// Three older rules decide whether a frame may be a whole page by what
    /// the classifier calls it, or by the junk probe's lower bar. They were
    /// written before anything could look at the picture itself, and a pale
    /// dog on a pale sofa comes back as `textile`, `pillow`, `sofa`. Above
    /// this bar the head has seen enough to answer for them. It does not
    /// answer for where a file came from: a frame whose origin is doubted
    /// stays doubted unless the owner's camera signed it.
    static func standsAlone(_ asset: AssetRecord, worth: Double?) -> Bool {
        asset.mediaType != .video
            && (worth ?? 0) >= loneLeftoverBar
            && !RuleSwitches.isDisabled("gen.worthVouches")
    }

    /// The things these frames are about, strongest first.
    ///
    /// Loose ends are what the lenses could not attach to an occasion, so
    /// nothing ever asked whether they belong together, and a page of them was
    /// free to put a concert beside a dog's nose. Two frames are about one
    /// thing when they were taken within an hour and a half of each other,
    /// when somebody is in both of them on one day out, when both show the
    /// same recurring subject, or one child inside one month, or when they look
    /// alike by this library's own bar. A dog across a whole quarter is a post;
    /// a painting on a wall and two friends on a roof are not. Neither are two
    /// gardens in two cities: only a pet, a look or a day with the same people
    /// joins pictures from places far apart.
    ///
    /// Nothing the app stores says who somebody is, so a face in each of two
    /// pictures is one story only while it is one day's: half a day apart at
    /// most, whatever the calendar calls it. Children are the exception: the
    /// ones a library keeps coming back to are its own. A baby is the subject of
    /// any picture it is in. An older child is somewhere else every day, so two
    /// days are one post only when both pictures are of the child and not of
    /// what it was doing: a face as large as faces are here. A baby and an older
    /// child are two children, however alike the pictures look.
    static func looseEndThings(
        _ ids: [String], desk: EditorDesk, assetSubjectKeys: [String: String],
        lookBar: Double
    ) -> [[Int]] {
        var parent = Array(ids.indices)
        func root(_ item: Int) -> Int {
            var item = item
            while parent[item] != item { item = parent[item] }
            return item
        }
        func looksAlike(_ left: String, _ right: String) -> Bool {
            guard let a = desk.signals[left]?.featureVector,
                  let b = desk.signals[right]?.featureVector,
                  let distance = ReplayMath.vectorDistance(a, b) else { return false }
            return distance <= lookBar
        }
        let peopled = ids.map { desk.presence($0) > 0 }
        func shows(_ id: String, _ names: Set<String>) -> Bool {
            desk.signals[id]?.sceneLabels.contains {
                names.contains($0.label) && $0.confidence >= 0.3
            } == true
        }
        let children = ids.map { shows($0, ["baby", "child"]) }
        let babies = ids.map { shows($0, ["baby"]) }
        let portraits = ids.indices.map { index in
            children[index] && desk.signals[ids[index]]?.faceRects.contains {
                $0.width * $0.height >= desk.medianFace
            } == true
        }
        let dayOut = 12.0 * 3_600
        func areTwoChildren(_ left: Int, _ right: Int) -> Bool {
            children[left] && children[right] && babies[left] != babies[right]
        }
        func areOneChild(_ left: Int, _ right: Int) -> Bool {
            (babies[left] && babies[right])
                || (portraits[left] && portraits[right] && !areTwoChildren(left, right))
        }
        /// Known to have stood in two places no single name covers.
        func areFarApart(_ a: AssetRecord, _ b: AssetRecord) -> Bool {
            guard let here = a.coordinate, let there = b.coordinate,
                  ReplayGeography.isValid(here), ReplayGeography.isValid(there)
            else { return false }
            return ReplayGeography.distanceKilometers(from: here, to: there)
                > PlaceNameResolver.ringKilometres
        }
        for left in ids.indices {
            for right in ids.indices.dropFirst(left + 1) {
                guard let a = desk.assetsByID[ids[left]],
                      let b = desk.assetsByID[ids[right]] else { continue }
                let apart = abs(a.creationDate.timeIntervalSince(b.creationDate))
                let subject = assetSubjectKeys[ids[left]]
                let isPet = subject.flatMap(RecurringSubjectBudget.pet) != nil
                guard (apart <= 90 * 60 && !areFarApart(a, b))
                        || (peopled[left] && peopled[right] && apart <= dayOut)
                        || (children[left] && children[right] && apart <= dayOut)
                        || (areOneChild(left, right) && apart <= 31 * 86_400)
                        || (subject != nil && subject == assetSubjectKeys[ids[right]]
                            && (isPet || !areFarApart(a, b)))
                        || (looksAlike(ids[left], ids[right])
                            && !areTwoChildren(left, right))
                else { continue }
                parent[root(right)] = root(left)
            }
        }
        func best(_ thing: [Int]) -> Double {
            thing.map { desk.appeal(ids[$0]) }.max() ?? 0
        }
        return Dictionary(grouping: ids.indices, by: root).values
            .map { $0.sorted() }
            .sorted {
                let a = best($0), b = best($1)
                return a == b ? $0[0] < $1[0] : a > b
            }
    }

    /// Photographs that share nothing with the rest of their post, neither the
    /// hour nor anybody in them, a pet or a look, and are not worth a swipe by
    /// themselves.
    ///
    /// A day is allowed to hold different things: a child on the sofa, sheep
    /// in the barn, a skyline. Read by eye those are the good pages. What does
    /// not belong is the plain picture from the other end of the same day, a
    /// classroom beside the dog. A plain frame is fine as part of a scene; on
    /// its own it has to clear what a whole post has to clear.
    static func plainStrangers(
        in ids: [String], desk: EditorDesk, assetSubjectKeys: [String: String],
        lookBar: Double
    ) -> Set<String> {
        guard ids.count > 1,
              !RuleSwitches.isDisabled("rank.strangersEarnTheirPage")
        else { return [] }
        let things = looseEndThings(
            ids, desk: desk, assetSubjectKeys: assetSubjectKeys, lookBar: lookBar
        )
        // Strongest first, so of two equal ones the stronger is the story.
        let most = things.map(\.count).max() ?? 0
        guard things.count > 1,
              let story = things.firstIndex(where: { $0.count == most })
        else { return [] }
        let bar = EditorOverrides.double("STRANGER", 0.52)
        return Set(things.enumerated().compactMap { offset, thing in
            guard offset != story, thing.count == 1 else { return nil }
            let id = ids[thing[0]]
            guard desk.worth[id] != nil, desk.appeal(id) < bar else { return nil }
            return id
        })
    }

    // MARK: - What a post keeps, and what it opens on

    /// The posts the feed has before this pass adds any.
    private static func postsStanding(in context: RankingContext) -> [PostSpec] {
        RuleSwitches.isDisabled("rank.barKnowsTheFeed") ? [] : context.postsCounted
    }

    static func editPosts(
        selected: inout [Int],
        prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>],
        candidateRecipes: inout [String],
        assetsByID: [String: AssetRecord],
        assetSubjectKeys: [String: String] = [:],
        strictBar: Double? = nil,
        looseBar: Double?,
        context: RankingContext
    ) -> EditOutcome {
        var outcome = EditOutcome()
        guard !RuleSwitches.isDisabled("rank.editor"), !context.worthByID.isEmpty
        else { return outcome }
        let desk = EditorDesk(context: context, assetsByID: assetsByID)

        // The filler bar is the lower of two readings: the score below which a frame
        // is more often filler than not, and the bottom quarter of what this feed is
        // about to show. The first keeps a strong library from losing good frames to
        // a quota; the second keeps a plain library from losing half its pages.
        //
        // What stands in the feed already is a part of it. Measured without it, the few
        // posts that come behind a finished feed would be a short feed of their own, and
        // run where the same posts did not run when the feed was made.
        let floor = context.configuration.minimumShrunkenStoryAssets
        let standing = postsStanding(in: context).map(\.orderedAssetIDs)
        let inStories = (standing + selected.map { prepared[$0].spec.orderedAssetIDs })
            .filter { $0.count > floor }
            .joined()
            .compactMap { desk.worth[$0] }
            .sorted()
        let quarter = inStories.isEmpty ? 0 : inStories[
            Int(Double(inStories.count - 1) * EditorOverrides.double("FILLERQ", 0.35))
        ]
        let plainBar = EditorOverrides.double("FILLER", 0.40)
        let fillerBar = min(plainBar, quarter)
        outcome.fillerBar = fillerBar

        let bars = RuleSwitches.isDisabled("rank.editorRepeats")
            ? nil
            : repeatBars(selected: selected, prepared: prepared, strictBar: strictBar,
                         looseBar: looseBar, context: context)
        outcome.strictBar = bars?.strict ?? 0
        outcome.looseBar = bars?.loose ?? 0
        outcome.repeatBars = bars

        for index in selected {
            let ids = prepared[index].spec.orderedAssetIDs
            var keep = ids
            if ids.count > 1 {
                let collection = prepared[index].candidate.clusterID.contains("subject:")
                let draw = ids.enumerated().sorted {
                    let left = $0.element, right = $1.element
                    let leftLoved = assetsByID[left]?.isFavorite == true
                    let rightLoved = assetsByID[right]?.isFavorite == true
                    if leftLoved != rightLoved { return leftLoved }
                    let leftDoubted = desk.isDoubted(left)
                    if leftDoubted != desk.isDoubted(right) { return !leftDoubted }
                    let a = desk.openingValue(left), b = desk.openingValue(right)
                    return a == b ? $0.offset < $1.offset : a > b
                }.map(\.element)
                var seated: [String] = []
                var dull: [String] = []
                var alike: [String] = []
                // Nobody in it and no picture that could stand alone: a walk
                // past some buildings is told in as few as a story takes.
                let trims = !RuleSwitches.isDisabled("rank.scrapsGo")
                let quiet = trims && ids.allSatisfy {
                    desk.presence($0) == 0 && desk.appeal($0) < loneLeftoverBar
                }
                let most = collection && !RuleSwitches.isDisabled("rank.editorCollections")
                    ? max(6, 2 * (bars?.usual ?? floor)) : quiet ? floor : .max
                // A story that has two real pictures needs no plain ones,
                // however plain the library is.
                let scrapBar = trims
                    && draw.filter { !desk.isFiller($0, bar: plainBar) }.count >= 2
                    ? plainBar : fillerBar
                for id in collection ? varied(draw, bars: bars, desk: desk) : draw {
                    // A collection is the same subject again and again, which
                    // is charming for as long as it is short.
                    if seated.count >= most, assetsByID[id]?.isFavorite != true {
                        outcome.repeats += 1
                        continue
                    }
                    let loved = assetsByID[id]?.isFavorite == true
                    if loved || seated.isEmpty {
                        seated.append(id)
                    } else if bars != nil, seated.contains(where: {
                        SameShot.isSame(id, $0, in: context.sameShot)
                    }) {
                        // The same picture twice is never worth a page, so
                        // this one does not come back to make up a number.
                        outcome.repeats += 1
                    } else if desk.isFiller(id, bar: scrapBar) {
                        dull.append(id)
                    } else if !collection, let bars, seated.contains(where: {
                        repeatsPicture(id, $0, seated: seated.count,
                                       bars: bars, desk: desk)
                    }) {
                        // Another look from another time may come back to
                        // keep a story whole; one from the same sitting is
                        // the reader's "I just saw this".
                        if seated.contains(where: {
                            isSameSitting(id, $0, desk: desk)
                                && repeatsPicture(id, $0, seated: seated.count,
                                                  bars: bars, desk: desk)
                        }) {
                            outcome.repeats += 1
                        } else {
                            alike.append(id)
                        }
                    } else {
                        seated.append(id)
                    }
                }
                // What comes back to keep a story a story is the best of what
                // left: another look at the same thing, then a plain frame.
                // A frame that is truly nothing does not come back for that,
                // and past two pictures only somebody does: a short story is
                // better than one that ends on nothing. Two pictures of one
                // moment are no story yet.
                let least = min(floor, ids.count)
                let hopeless = fillerBar * EditorOverrides.double("HOPELESS", 0.75)
                func mayReturn(_ id: String) -> Bool {
                    let worth = desk.worth[id] ?? 0
                    guard trims else {
                        return seated.count < 2 || worth >= hopeless
                    }
                    guard worth >= hopeless, !desk.isDoubted(id), !desk.isPanorama(id)
                    else { return false }
                    return seated.count < 2 || desk.presence(id) > 0
                        || PostVerdict.isOneMoment(
                            seated, signals: context.signals, assetsByID: assetsByID,
                            configuration: context.configuration
                        )
                }
                while seated.count < least {
                    if !alike.isEmpty {
                        seated.append(alike.removeFirst())
                    } else if let next = dull.firstIndex(where: mayReturn) {
                        seated.append(dull.remove(at: next))
                    } else { break }
                }
                let kept = Set(seated)
                keep = ids.filter { kept.contains($0) }
                outcome.filler += dull.count
                outcome.repeats += alike.count
                if !collection {
                    let apart = plainStrangers(
                        in: keep, desk: desk, assetSubjectKeys: assetSubjectKeys,
                        lookBar: looseBar
                            ?? context.configuration.coherenceAttachDistance
                    )
                    keep.removeAll { apart.contains($0) }
                    outcome.strangers += apart.count
                }
                // Two looks at one moment were enough beside a third picture
                // and the exit refuses them alone: the better one carries it.
                if trims, keep.count < ids.count, PostVerdict.isOneMoment(
                    keep, signals: context.signals, assetsByID: assetsByID,
                    configuration: context.configuration
                ) {
                    keep = openingFrame(of: keep, desk: desk)
                        .map { [$0] } ?? keep
                }
            }
            let opener = RuleSwitches.isDisabled("rank.editorOpener")
                ? keep.first
                : openingFrame(of: keep, desk: desk)
            var order = keep
            if let opener, opener != keep.first,
               let at = keep.firstIndex(of: opener) {
                order.remove(at: at)
                order.insert(opener, at: 0)
                outcome.reopened += 1
            }
            guard order != ids else { continue }
            if keep.count != ids.count { outcome.trimmedPosts += 1 }
            reseat(
                order, at: index, prepared: &prepared, descriptors: &descriptors,
                candidateAssetSets: &candidateAssetSets,
                candidateRecipes: &candidateRecipes,
                assetsByID: assetsByID, context: context
            )
        }

        // A post runs on its best frame: if nobody would stop for the best thing in
        // it, showing the post does not help.
        guard !RuleSwitches.isDisabled("rank.editorWithdraws") else { return outcome }
        func best(of ids: [String]) -> Double {
            ids.map { id in
                assetsByID[id]?.isFavorite == true ? 1
                    : desk.isDoubted(id) ? 0 : (desk.worth[id] ?? 1)
            }.max() ?? 1
        }
        let best = selected.map { best(of: prepared[$0].spec.orderedAssetIDs) }
        let ranked = (standing.map(best(of:)) + best).sorted()
        let share = ranked.isEmpty ? 0 : ranked[
            Int(Double(ranked.count - 1) * EditorOverrides.double("POSTQ", 0.40))
        ]
        let longFeedBar = min(EditorOverrides.double("POST", 0.52), share)
        // A short feed is not made better by being shorter. Under forty posts
        // the bar slides down towards the one a single frame has to clear, so
        // a small library keeps its plain posts and still never runs one that
        // is nothing but filler.
        let length = min(1, Double(ranked.count) / 40)
        let postBar = longFeedBar <= outcome.fillerBar
            ? longFeedBar
            : outcome.fillerBar + (longFeedBar - outcome.fillerBar) * length
        outcome.postBar = postBar
        outcome.withdrawn = zip(selected, best).filter { index, value in
            value < bar(for: prepared[index].spec, postBar: postBar, desk: desk)
        }.map(\.0)
        let gone = Set(outcome.withdrawn)
        selected.removeAll { gone.contains($0) }
        let pets = petPostsOverShare(
            selected, prepared: prepared, desk: desk, assetSubjectKeys: assetSubjectKeys,
            retained: context.postsCounted,
            look: looseBar ?? context.configuration.coherenceAttachDistance,
            same: outcome.strictBar
        )
        selected.removeAll { pets.contains($0) }
        outcome.withdrawn += pets.sorted()
        outcome.pets = pets.count
        return outcome
    }

    /// Which moments these pictures were taken at. A post answers for these and for no
    /// others, whatever it was made for: the passes behind selection take pictures out
    /// of it. Without an event map the candidate's own word stands.
    static func momentsShown(
        _ ids: [String], claim: [String]?, context: RankingContext
    ) -> Set<String> {
        guard !context.eventOfAsset.isEmpty else { return Set(claim ?? []) }
        return Set(ids.compactMap { context.eventOfAsset[$0] })
    }

    private static func momentsShown(
        in item: PreparedPost, context: RankingContext
    ) -> Set<String> {
        momentsShown(
            item.spec.orderedAssetIDs, claim: item.candidate.deliveredEventIDs,
            context: context
        )
    }

    /// The last cut is made: a post claims the moments it still shows. The next pass
    /// over this library reads the claim, and may tell what no post shows any more.
    static func claimWhatIsShown(
        selected: [Int], prepared: inout [PreparedPost], context: RankingContext
    ) {
        guard !RuleSwitches.isDisabled("rank.lostMomentsHeardAgain") else { return }
        for index in selected {
            guard let claim = prepared[index].spec.provenance.eventIDs else { continue }
            let shown = momentsShown(
                prepared[index].spec.orderedAssetIDs, claim: claim, context: context
            )
            let kept = claim.filter(shown.contains)
            if !kept.isEmpty { prepared[index].spec.provenance.eventIDs = kept }
        }
    }

    /// The pet's share is a share of what the reader gets. The passes behind the
    /// editor take out many more posts and hardly ever the pet, so it is asked
    /// once more when nothing else will leave.
    static func withdrawPets(
        selected: inout [Int], prepared: [PreparedPost],
        assetsByID: [String: AssetRecord], assetSubjectKeys: [String: String],
        looseBar: Double?, strictBar: Double, context: RankingContext
    ) -> [Int] {
        guard !context.worthByID.isEmpty else { return [] }
        let desk = EditorDesk(context: context, assetsByID: assetsByID)
        let pets = petPostsOverShare(
            selected, prepared: prepared, desk: desk, assetSubjectKeys: assetSubjectKeys,
            retained: context.postsCounted,
            look: looseBar ?? context.configuration.coherenceAttachDistance,
            same: strictBar
        )
        selected.removeAll { pets.contains($0) }
        return pets.sorted()
    }

    /// Two kinds of telling get another hearing when the editor is done.
    ///
    /// A moment no post shows. A post is chosen for all its pictures, and then loses the
    /// ones that have nothing to do with the rest, or falls as a whole, while every other
    /// telling of what it lost was refused because it counted as told. Or a story was
    /// refused for one picture that another post shows. The best telling is cut to the
    /// pictures of that moment and clears the bar every post clears.
    ///
    /// And the seat of a lone picture that does not run goes to the best one the cap on
    /// lone pictures turned away. The cap is spent in ranking order, before anybody
    /// asks whether a picture is worth stopping for. In a library of single pictures it
    /// was full of plain ones that this editor then took out, while better ones had
    /// been refused. Only a picture that can stand alone takes such a seat.
    ///
    /// Neither tells what the feed tells already, and neither brings a pet, which has a
    /// share of its own.
    static func seatTheNext(
        selected: inout [Int], unedited: [Int], edit: EditOutcome,
        turnedAway: Set<Int>, chosen: [Int: [String]] = [:], tellings: [Int] = [],
        prepared: inout [PreparedPost], descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>], candidateRecipes: inout [String],
        assetsByID: [String: AssetRecord], assetSubjectKeys: [String: String],
        context: RankingContext
    ) -> [Int] {
        func isLone(_ index: Int) -> Bool {
            prepared[index].spec.orderedAssetIDs.count == 1
        }
        let gone = Set(edit.withdrawn)
        let retained = context.feedState.queue
        var shown = selected.flatMap { prepared[$0].spec.orderedAssetIDs }
            + retained.flatMap(\.orderedAssetIDs)
        var told = selected.reduce(into: Set(retained.flatMap {
            momentsShown($0.orderedAssetIDs, claim: $0.provenance.eventIDs, context: context)
        })) { $0.formUnion(momentsShown(in: prepared[$1], context: context)) }
        func isNew(_ id: String) -> Bool {
            guard let asset = assetsByID[id],
                  assetSubjectKeys[id].flatMap(RecurringSubjectBudget.pet) == nil
            else { return false }
            return !shown.contains { other in
                other == id || assetsByID[other].map {
                    SameShot.isSame(asset, $0, in: context.sameShot)
                } == true
            }
        }

        var heard: [Int] = []
        if edit.postBar > 0, !RuleSwitches.isDisabled("rank.lostMomentsHeardAgain") {
            let desk = EditorDesk(context: context, assetsByID: assetsByID)
            /// This telling of the moment as it could run: the opener first, no plain
            /// picture, none twice.
            func cut(_ index: Int, to moment: String) -> [String] {
                let draw = prepared[index].spec.orderedAssetIDs.filter {
                    context.eventOfAsset[$0] == moment
                        && !desk.isFiller($0, bar: edit.postBar) && isNew($0)
                }.sorted {
                    let a = desk.openingValue($0), b = desk.openingValue($1)
                    return a == b ? $0 < $1 : a > b
                }
                var kept: [String] = []
                for id in draw where !kept.contains(where: { other in
                    SameShot.isSame(id, other, in: context.sameShot)
                        || edit.repeatBars.map {
                            repeatsPicture(
                                id, other, seated: kept.count, bars: $0, desk: desk
                            )
                        } == true
                }) { kept.append(id) }
                guard let opener = openingFrame(of: kept, desk: desk) else { return [] }
                return PostVerdict.isOneMoment(
                    kept, signals: context.signals, assetsByID: assetsByID,
                    configuration: context.configuration
                ) ? [opener] : [opener] + prepared[index].spec.orderedAssetIDs.filter {
                    $0 != opener && kept.contains($0)
                }
            }
            func best(_ ids: [String]) -> Double {
                ids.map { desk.isDoubted($0) ? 0 : desk.appeal($0) }.max() ?? 0
            }
            // The post that was chosen for a moment and lost it.
            var hosts: [String: Int] = [:]
            for index in unedited + chosen.keys.filter({ !unedited.contains($0) }).sorted() {
                for id in chosen[index] ?? [] {
                    guard let moment = context.eventOfAsset[id], hosts[moment] == nil
                    else { continue }
                    hosts[moment] = index
                }
            }
            // A lone picture nobody chose is a matter of the cap, and needs a seat below.
            var offers: [String: [Int]] = [:]
            let running = Set(selected)
            for index in tellings where !running.contains(index) && !gone.contains(index) {
                for moment in momentsShown(in: prepared[index], context: context)
                where !told.contains(moment) && (hosts[moment] != nil || !isLone(index)) {
                    offers[moment, default: []].append(index)
                }
            }
            for (moment, offered) in offers.sorted(by: { $0.key < $1.key }) {
                var winner: (index: Int, order: [String], worth: Double)?
                for index in offered where !heard.contains(index) {
                    let order = cut(index, to: moment)
                    let worth = best(order)
                    var spec = prepared[index].spec
                    spec.orderedAssetIDs = order
                    guard !order.isEmpty,
                          worth >= bar(for: spec, postBar: edit.postBar, desk: desk),
                          winner.map({
                              worth == $0.worth
                                  ? order.count > $0.order.count : worth > $0.worth
                          }) ?? true
                    else { continue }
                    winner = (index, order, worth)
                }
                guard let winner else { continue }
                reseat(
                    winner.order, at: winner.index, prepared: &prepared,
                    descriptors: &descriptors, candidateAssetSets: &candidateAssetSets,
                    candidateRecipes: &candidateRecipes, assetsByID: assetsByID,
                    context: context
                )
                // It runs where the post that lost it stands or stood, or comes last.
                let host = hosts[moment]
                let before = Set(unedited.prefix { $0 != host } + (host.map { [$0] } ?? []))
                let at = selected.lastIndex(where: before.contains).map { $0 + 1 } ?? 0
                selected.insert(winner.index, at: at)
                shown += winner.order
                told.insert(moment)
                heard.append(winner.index)
            }
        }

        var seats = unedited.filter { gone.contains($0) && isLone($0) }
        guard !turnedAway.isEmpty, !seats.isEmpty else { return heard }
        func worth(_ index: Int) -> Double {
            prepared[index].spec.orderedAssetIDs.first
                .flatMap { context.worthByID[$0] } ?? 0
        }
        let taken = Set(selected)
        var seated: [Int: Int] = [:]
        for index in turnedAway.sorted(by: {
            worth($0) == worth($1) ? $0 < $1 : worth($0) > worth($1)
        }) where isLone(index) && !taken.contains(index) && !gone.contains(index) {
            guard let seat = seats.first,
                  let id = prepared[index].spec.orderedAssetIDs.first,
                  let asset = assetsByID[id],
                  standsAlone(asset, worth: context.worthByID[id])
            else { continue }
            let events = momentsShown(in: prepared[index], context: context)
            guard told.isDisjoint(with: events), isNew(id) else { continue }
            seated[seat] = index
            seats.removeFirst()
            shown.append(id)
            told.formUnion(events)
        }
        guard !seated.isEmpty else { return heard }
        for (seat, index) in seated.sorted(by: { $0.key < $1.key }) {
            let before = Set(unedited.prefix { $0 != seat }.map { seated[$0] ?? $0 })
            let at = selected.lastIndex(where: before.contains).map { $0 + 1 } ?? 0
            selected.insert(index, at: at)
        }
        return heard + seated.values.sorted()
    }

    /// What the best picture of this post has to be worth for it to run.
    static func bar(
        for spec: PostSpec, postBar: Double, desk: EditorDesk
    ) -> Double {
        guard spec.orderedAssetIDs.count == 1, let only = spec.orderedAssetIDs.first
        else { return postBar }
        // A clip alone on its page has to hold the reader without a second
        // picture: of the lone clips two people's feeds ever showed, 7 in 10
        // were plain. It needs what a still needs and a little more.
        if desk.isClip(only) {
            return min(0.60, postBar + EditorOverrides.double("LONECLIP", 0.12))
        }
        // A leftover standing alone was nobody's story to begin with.
        if PostCandidateGenerator.isAggregateCluster(spec.provenance.clusterID) {
            return min(loneLeftoverBar, postBar + 0.10)
        }
        // The same again for a picture that is hard to carry alone, and for the
        // one picture of a day or a journey, unless it is of two people: it was
        // taken as a part of something, and not picked out of the whole library
        // like a picture that stands for itself. In a short feed this follows the
        // post bar down, to nothing.
        return !RuleSwitches.isDisabled("rank.lonePictureCarries")
            && (desk.isHardToCarryAlone(only)
                || (spec.provenance.lens != .hero && desk.presence(only) < 1.5))
            ? min(loneLeftoverBar, postBar + 0.8 * max(0, postBar - 0.40)) : postBar
    }

    /// What is left alone is asked again. The passes behind the editor take
    /// pictures out of posts, and a single survivor was let through as part of
    /// something that is gone. Two or more are still the event they were let
    /// through as.
    static func withdrawLeftAlone(
        selected: inout [Int], approved: [Int: [String]], takes: [String: String],
        postBar: Double, prepared: [PreparedPost], assetsByID: [String: AssetRecord],
        context: RankingContext
    ) -> [Int] {
        guard postBar > 0, !RuleSwitches.isDisabled("rank.editorLooksAgain")
        else { return [] }
        let desk = EditorDesk(context: context, assetsByID: assetsByID)
        let gone = selected.filter { index in
            let spec = prepared[index].spec
            guard let before = approved[index], before.count > 1,
                  spec.orderedAssetIDs.count == 1, let only = spec.orderedAssetIDs.first,
                  assetsByID[only]?.isFavorite != true, let worth = context.worth(of: only)
            else { return false }
            // The take in which they laugh came for the sake of the post, not to end it.
            let given = takes[only].flatMap { context.worthByID[$0] } ?? 0
            return max(worth, given) < bar(for: spec, postBar: postBar, desk: desk)
        }
        let leaving = Set(gone)
        selected.removeAll { leaving.contains($0) }
        return gone
    }

    /// A pet gets about one post in ten. People photograph a pet every week,
    /// each picture good, and one post a month still lets it fill a large part of
    /// the feed. What goes first is the plainest and most like the rest: every
    /// sofa evening is a good picture, and all of them are one picture. An evening
    /// from the months a collection of the pet already tells goes before one from
    /// any other time, and where all it has is a picture that collection shows, it
    /// goes whatever the share is.
    ///
    /// Not touched: a post that opens on somebody with the pet or comes from a
    /// journey, which counts for half; a favourite; a collection; and any feed that
    /// would drop under forty posts, since someone whose library is mostly their
    /// cat came to see the cat.
    private static func petPostsOverShare(
        _ posts: [Int],
        prepared: [PreparedPost], desk: EditorDesk,
        assetSubjectKeys: [String: String], retained: [PostSpec],
        look: Double, same: Double
    ) -> Set<Int> {
        guard !RuleSwitches.isDisabled("rank.petShare"),
              !assetSubjectKeys.isEmpty else { return [] }
        func pet(_ spec: PostSpec) -> (key: String, alone: Bool)? {
            let ids = spec.orderedAssetIDs
            var frames: [String: Int] = [:]
            for id in ids {
                if let key = assetSubjectKeys[id].flatMap(RecurringSubjectBudget.pet) {
                    frames[key, default: 0] += 1
                }
            }
            guard let most = frames.max(by: {
                $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value
            }), most.value * 2 > ids.count else { return nil }
            return (most.key, spec.provenance.lens != .trip
                && !(ids.first.map(desk.showsSomebodyWhole) ?? false))
        }
        func isCollection(_ spec: PostSpec) -> Bool {
            spec.provenance.clusterID.contains("subject:")
        }
        /// From the first picture of a post to the last.
        func span(_ spec: PostSpec) -> ClosedRange<Date>? {
            let dates = spec.orderedAssetIDs.compactMap { desk.assetsByID[$0]?.creationDate }
            guard let first = dates.min(), let last = dates.max() else { return nil }
            return first...last
        }
        /// The months each collection of the pet tells, by post.
        var chapters: [String: [Int: ClosedRange<Date>]] = [:]
        var shown: [String: Int] = [:]
        var shared: [String: Int] = [:]
        var byPet: [String: [Int]] = [:]
        /// Every picture of the pet the feed would show, by post.
        var album: [String: [Int: [[Double]]]] = [:]
        func paste(_ spec: PostSpec, of key: String, as post: Int) {
            album[key, default: [:]][post] = spec.orderedAssetIDs.compactMap {
                desk.signals[$0]?.featureVector
            }
            if isCollection(spec) { chapters[key, default: [:]][post] = span(spec) }
        }
        for (place, spec) in retained.enumerated() {
            guard let post = pet(spec) else { continue }
            paste(spec, of: post.key, as: -1 - place)
            if post.alone { shown[post.key, default: 0] += 1 }
            else { shared[post.key, default: 0] += 1 }
        }
        var total = retained.count
        for index in posts {
            total += 1
            guard let post = pet(prepared[index].spec) else { continue }
            paste(prepared[index].spec, of: post.key, as: index)
            if post.alone { byPet[post.key, default: []].append(index) }
            else { shared[post.key, default: 0] += 1 }
        }
        var over: Set<Int> = []
        for (key, mine) in byPet {
            let already = shown[key] ?? 0
            let company = shared[key] ?? 0
            let others = total - mine.count - already - company
            let allowed = max(40 - others - company, others / 10 - company / 2)
                - already
            var open = mine.filter { index in
                let spec = prepared[index].spec
                return !isCollection(spec)
                    && !spec.orderedAssetIDs.contains {
                        desk.assetsByID[$0]?.isFavorite == true
                    }
            }
            guard !open.isEmpty, var shows = album[key] else { continue }
            /// By frame of an open post, how near each other post comes to it.
            let near = Dictionary(uniqueKeysWithValues: open.map { index in
                (index, (shows[index] ?? []).map { print in
                    shows.compactMapValues { prints in
                        prints.compactMap { ReplayMath.vectorDistance(print, $0) }.min()
                    }
                })
            })
            /// The collections that tell the time this post is from.
            let telling = Dictionary(uniqueKeysWithValues: open.map { index in
                (index, (chapters[key] ?? [:]).filter { _, months in
                    span(prepared[index].spec).map {
                        months.contains($0.lowerBound) && months.contains($0.upperBound)
                    } ?? false
                }.map(\.key))
            })
            func isTold(_ index: Int) -> Bool { telling[index]?.isEmpty == false }
            /// What its pictures are worth, every one a swipe, and how far the most
            /// unusual one is from anything else the feed shows of the pet.
            func value(_ index: Int) -> Double {
                let ids = prepared[index].spec.orderedAssetIDs
                let worth = ids.map(desk.appeal).reduce(0, +) / Double(max(1, ids.count))
                let unusual = (near[index] ?? []).map { distances in
                    min(look, distances.filter {
                        $0.key != index && shows[$0.key] != nil
                    }.values.min() ?? look)
                }.max() ?? look
                return worth + 0.75 * unusual - (isTold(index) ? 0.1 : 0)
            }
            func isShownAlready(_ index: Int) -> Bool {
                guard isTold(index), let pictures = near[index], !pictures.isEmpty
                else { return false }
                return pictures.allSatisfy { distances in
                    telling[index]?.contains {
                        (distances[$0] ?? .infinity) < min(same, look)
                    } == true
                }
            }
            let again = open.filter(isShownAlready).prefix(max(0, total - 40))
            for index in again { shows[index] = nil }
            over.formUnion(again)
            open.removeAll { again.contains($0) }
            let excess = min(open.count, mine.count - again.count - allowed)
            for _ in 0..<max(0, excess) {
                guard let least = open.indices.min(by: { a, b in
                    let left = value(open[a]), right = value(open[b])
                    return left == right ? open[a] > open[b] : left < right
                }) else { break }
                let index = open.remove(at: least)
                shows[index] = nil
                over.insert(index)
            }
        }
        return over
    }

    /// The frame a post opens on, and never one that may not anchor a page.
    /// Somebody in it counts, and so does a still, because a photograph is what
    /// the page shows before a clip has loaded. Neither decides alone: a small
    /// face in a dull corner does not open a post about something else.
    static func openingFrame(
        of ids: [String], desk: EditorDesk
    ) -> String? {
        guard ids.count > 1 else { return ids.first }
        func eligible(_ id: String, clean: Bool) -> Bool {
            guard let asset = desk.assetsByID[id], let signal = desk.signals[id]
            else { return false }
            guard PostCandidateGenerator.pageAnchorVerdict(
                asset: asset, signal: signal, configuration: desk.configuration,
                worth: desk.worth[id]
            ).eligible else { return false }
            return !clean || PostCandidateGenerator.coverIsClean(
                asset, signal: signal, configuration: desk.configuration
            )
        }
        var field = ids.filter { eligible($0, clean: true) }
        if field.isEmpty { field = ids.filter { eligible($0, clean: false) } }
        if field.isEmpty { return ids.first }
        let vouched = field.filter { !desk.isDoubted($0) }
        if !vouched.isEmpty { field = vouched }
        return field.enumerated().max {
            let a = desk.lead($0.element), b = desk.lead($1.element)
            return a == b ? $0.offset > $1.offset : a < b
        }?.element
    }

    /// A collection's frames in the order they earn a place: the best first,
    /// then whichever is best once its likeness to the ones already chosen is
    /// charged against it.
    private static func varied(
        _ draw: [String], bars: RepeatBars?, desk: EditorDesk
    ) -> [String] {
        guard let loose = bars?.loose, loose > 0, draw.count > 2 else { return draw }
        var left = draw
        var order = [left.removeFirst()]
        var nearest = [String: Double]()
        while !left.isEmpty {
            let last = desk.signals[order[order.count - 1]]?.featureVector ?? []
            var best = (position: 0, value: -Double.infinity)
            for (position, id) in left.enumerated() {
                let distance = ReplayMath.vectorDistance(
                    desk.signals[id]?.featureVector ?? [], last
                ) ?? .infinity
                let closest = min(nearest[id] ?? .infinity, distance)
                nearest[id] = closest
                let loved = desk.assetsByID[id]?.isFavorite == true ? 1.0 : 0
                let value = loved + (desk.worth[id] ?? 0.5)
                    - 0.6 * max(0, 1 - closest / loose)
                if value > best.value { best = (position, value) }
            }
            order.append(left.remove(at: best.position))
        }
        return order
    }

    struct RepeatBars { let strict: Double; let loose: Double; let usual: Int }

    /// The lowest loose bar any library has given. One that gives less is full of
    /// something else: the same screen over and over, or every picture in many copies.
    /// Whether two pictures are the same one again does not depend on how many more of
    /// them there are.
    static let leastAlike = 0.70

    /// How alike two frames of this library have to be before a reader calls
    /// them one picture. Strict is the distance almost no two unrelated frames
    /// come within; loose is the roll's own "these belong together". The price
    /// of a page rises from one to the other as a post grows past the length
    /// posts here usually are.
    ///
    /// A library of a hundred photographs has too few pairs to have an opinion
    /// about its own tail, and it repeats itself as much as any other. It
    /// borrows the most careful reading any library so far has given, so it
    /// is trimmed the least, never not at all. So does one that gives a lower one; see
    /// `leastAlike`.
    static func repeatBars(
        selected: [Int], prepared: [PreparedPost],
        strictBar known: Double? = nil, looseBar: Double?, context: RankingContext
    ) -> RepeatBars? {
        guard let strict = known ?? strictBar(
            of: libraryFrames(context: context).all, configuration: context.configuration
        ) else { return nil }
        let loose = looseBar.map { max($0, leastAlike) } ?? max(strict, 0.71)
        let lengths = (postsStanding(in: context) + selected.map { prepared[$0].spec })
            .map(\.orderedAssetIDs.count)
            .filter { $0 > 1 }.sorted()
        guard !lengths.isEmpty else { return nil }
        return RepeatBars(
            strict: strict, loose: max(strict, loose),
            usual: max(
                context.configuration.minimumShrunkenStoryAssets,
                lengths[lengths.count / 2]
            )
        )
    }

    /// The strict one of the two, off all pictures of the library (`libraryFrames`): asked
    /// once for a feed. Nil where there are no two.
    static func strictBar(
        of frames: [PostCoherence.Frame], configuration: TuningConfiguration
    ) -> Double? {
        let pairs = Double(frames.count) * Double(frames.count - 1) / 2
        guard pairs > 0 else { return nil }
        let rarity = min(configuration.coherenceAttachRarity, max(0.001, 101 / pairs))
        return max(0.56, PostCoherence.attachDistanceBar(
            frames: frames, rarity: rarity, samplePairs: 100_000
        ) ?? 0)
    }

    private static func isSameSitting(
        _ a: String, _ b: String, desk: EditorDesk
    ) -> Bool {
        guard let left = desk.assetsByID[a], let right = desk.assetsByID[b]
        else { return false }
        return abs(left.creationDate.timeIntervalSince(right.creationDate))
            <= PostCandidateGenerator.sittingChainGap
    }

    private static func repeatsPicture(
        _ a: String, _ b: String, seated: Int, bars: RepeatBars, desk: EditorDesk
    ) -> Bool {
        guard let left = desk.assetsByID[a], let right = desk.assetsByID[b],
              let lhs = desk.signals[a]?.featureVector,
              let rhs = desk.signals[b]?.featureVector,
              lhs.count >= 16, lhs.count == rhs.count,
              let distance = ReplayMath.vectorDistance(lhs, rhs)
        else { return false }
        let near = abs(left.creationDate.timeIntervalSince(right.creationDate))
            <= PostCandidateGenerator.sittingChainGap
        let price = min(1, max(0, Double(seated - bars.usual) / Double(bars.usual)))
        let rising = bars.strict + (bars.loose - bars.strict) * price
        let bar: Double
        let otherPeople = PostCandidateGenerator.castChanged(
            left, right, signals: desk.signals
        )
        // The whole group in front of the view has small faces, and is not the
        // picture of one of them at the same spot.
        let smallGroups = otherPeople
            && left.mediaType != .video && right.mediaType != .video
            && [a, b].allSatisfy { desk.signals[$0]?.faceRects.isEmpty == false }
        if smallGroups || (desk.hasFace(a) && desk.hasFace(b)) {
            // A different set of people is a different picture whatever the
            // room looks like, so faces hold a pair to the strictest reading.
            if otherPeople {
                bar = min(bars.strict, 0.40)
            } else {
                bar = near ? rising : min(bars.strict, 0.45)
            }
        } else if left.mediaType == .video, right.mediaType == .video {
            // Two clips can never share a page, so a second look at one thing
            // always costs a whole swipe, however far apart they were shot.
            bar = rising
        } else {
            bar = near ? rising : bars.strict
        }
        return distance < bar
    }

    // MARK: - What the reader meets first

    /// Takes the posts the publication verdict will refuse out of `selected`,
    /// and returns them.
    ///
    /// The publication gate runs after the order is settled, and taking a post out
    /// of a finished order closes the gap and can put two look-alikes that were a
    /// screenful apart next to each other.
    static func refusedStepAside(
        selected: inout [Int], prepared: [PreparedPost], context: RankingContext
    ) -> [Int] {
        guard !RuleSwitches.isDisabled("rank.refusedStepAside") else { return [] }
        let ruling = PostVerdict.rule(
            on: selected.map { prepared[$0] }, signals: context.measured,
            configuration: context.configuration, assets: context.assets,
            faceAreaBar: context.faceAreaBar, worthByID: context.worthByID
        )
        var refused: [Int] = []
        for (index, verdict) in zip(selected, ruling.verdicts) {
            if case .decline = verdict { refused.append(index) }
        }
        let aside = Set(refused)
        selected.removeAll { aside.contains($0) }
        return refused
    }

    /// The whole feed, strongest posts first, chosen one at a time so that no two
    /// near each other are the same day, the same place, the same subject, the
    /// same picture or the same shape. A post is weaker the closer it stands to
    /// one it resembles, never banned outright past a screenful, so a library that
    /// is mostly one thing still fills its feed. What the reader has already
    /// been given is read as neighbours and never moved.
    ///
    /// The order posts are found in says little about how good they are, so none
    /// of it is left standing: a good post behind a hundred others is a post
    /// nobody meets.
    ///
    /// Returns how many slots it decided, and the posts the feed is better without
    /// (`behindTheRest`). It ends early where everything left tells a day the last
    /// screenful has told, and those keep the order they had.
    static func arrangeStorefront(
        selected: inout [Int],
        prepared: [PreparedPost],
        assetsByID: [String: AssetRecord],
        assetSubjectKeys: [String: String],
        pageLaw: PageLaw,
        context: RankingContext
    ) -> (slots: Int, gone: [Int]) {
        guard !RuleSwitches.isDisabled("rank.storefront"),
              !context.worthByID.isEmpty else { return (0, []) }
        guard selected.count >= 3 else { return (0, []) }
        let desk = EditorDesk(context: context, assetsByID: assetsByID)
        let lookBar = max(0, context.configuration.openerSameLookDistance)
        let window = max(1, context.configuration.occasionSpacingPositions)
        let babies = RecurringSubjectBudget.babyFrames(
            assets: context.assets, signals: context.signals
        )

        /// What a post is about, as far as its frames keep showing it: the
        /// subject its first page shows, and any a third of it carries.
        func subjects(of ids: [String]) -> Set<String> {
            var carried: [String: Int] = [:]
            for id in ids {
                if let key = assetSubjectKeys[id] { carried[key, default: 0] += 1 }
                if babies.contains(id) { carried["baby", default: 0] += 1 }
            }
            var found = Set(carried.filter { $0.value * 3 >= ids.count }.keys)
            if let first = ids.first {
                if let key = assetSubjectKeys[first] { found.insert(key) }
                if babies.contains(first) { found.insert("baby") }
            }
            return found
        }

        func card(_ spec: PostSpec) -> StorefrontCard {
            let ids = spec.orderedAssetIDs
            let opener = ids.first ?? ""
            let frames = Set(ids).count
            // Everything the reader will swipe through, up to a handful: one
            // plain frame inside an opening story is seen by everybody.
            let top = ids.map { desk.worth[$0] ?? 0.5 }
                .sorted(by: >).prefix(Int(EditorOverrides.double("BODY", 6)))
            let body = top.reduce(0, +) / Double(max(1, top.count))
            let presence = desk.presence(opener)
            let people = presence > 0
            // How well the first picture is made, against this library's own.
            let look = ((desk.signals[opener]?.aestheticScore ?? desk.aestheticMedian)
                - desk.aestheticMedian) / desk.aestheticSpread
            var days: Set<String> = []
            var month = ""
            for (offset, id) in ids.enumerated() {
                guard let asset = assetsByID[id] else { continue }
                let zone = ReplayMath.timeZone(for: asset, fallback: context.deviceTimeZone)
                let parts = ReplayMath.localComponents(
                    asset.creationDate, timeZone: zone, components: [.year, .month, .day]
                )
                let stamp = "\(parts.year ?? 0)-\(parts.month ?? 0)"
                days.insert("\(stamp)-\(parts.day ?? 0)")
                if offset == 0 { month = stamp }
            }
            return StorefrontCard(
                appeal: 0.45 * (desk.worth[opener] ?? 0.5) + 0.31 * body
                    + (frames < 2 ? 0 : EditorOverrides.double("DEPTH", 0.06)
                        * min(1, Double(frames) / EditorOverrides.double("FULL", 3)))
                    + (people ? EditorOverrides.double("PEOPLE", 0.06) : 0)
                    // Friends together stop a reader more surely than one face.
                    + EditorOverrides.double("COMPANY", 0.05) * min(2, log2(1 + presence))
                    + EditorOverrides.double("SHINE", 0.08) * min(1.5, max(-1.5, look)),
                solo: frames == 1, clip: desk.isClip(opener), peopled: people,
                together: desk.presence(opener) >= 1.5,
                alone: pageLaw.arrivingPage(of: spec).count == 1,
                pages: pageLaw.pageCount(of: spec),
                fill: pageLaw.arrivingFill(of: spec),
                collection: spec.provenance.clusterID.contains("subject:")
                    || spec.provenance.clusterID.hasPrefix("month:")
                    || spec.provenance.clusterID.hasPrefix("quarter:"),
                days: days, events: Set(spec.provenance.eventIDs ?? []), month: month,
                place: spec.captionNamesNothing == true ? "" : spec.headline,
                subjects: subjects(of: ids),
                cover: context.signals[opener]?.featureVector ?? []
            )
        }

        let cards = selected.map { card(prepared[$0].spec) }
        let earlier = context.feedState.queue.map(card)
        /// More than half its pictures show a pet, however unsure the label is. That is
        /// somebody of theirs, and how many such posts there may be is settled already
        /// (`petPostsOverShare`).
        func isOfAPet(_ ids: [String]) -> Bool {
            ids.filter { id in
                (desk.signals[id]?.sceneLabels ?? []).contains {
                    SceneWords.companion($0.label) != nil
                }
            }.count * 2 > ids.count
        }
        // Halfway through a scan nobody knows yet what this library has to offer.
        let behind = RuleSwitches.isDisabled("feed.endsWhileGood")
            || context.evidenceFraction < 1
            ? [] : behindTheRest(zip(selected, cards).map { index, card in
                let ids = prepared[index].spec.orderedAssetIDs
                return LastingPost(
                    appeal: card.appeal,
                    company: ids.map(desk.company).reduce(0, +) / Double(max(1, ids.count)),
                    stays: ids.contains {
                        guard let asset = assetsByID[$0] else { return false }
                        return asset.isFavorite || asset.creationDate
                            > context.referenceDate.addingTimeInterval(-stillNew)
                    } || RankingPolicy.isKindTelling(prepared[index].candidate.clusterID)
                        || isOfAPet(ids)
                )
            }, after: context.postsCounted.map { card($0).appeal }, isFinished: context.feedIsFinished)
        let order = storefrontOrder(
            cards, after: earlier.suffix(window),
            slots: selected.count, window: window, lookBar: lookBar, without: behind,
            from: (earlier.count + cards.count) * 2 / 3 - earlier.count
        )
        let gone = behind.subtracting(order).sorted().map { selected[$0] }
        let placed = Set(order).union(behind)
        var left = selected.indices.filter { !placed.contains($0) }
        var arranged = order
        // One or two that found no place between them do not come after the last posts.
        if !left.isEmpty, left.count < 4, order.count > window {
            arranged.insert(contentsOf: left, at: order.count - 2)
            left = []
        }
        selected = (arranged + left).map { selected[$0] }
        return (arranged.count, gone)
    }

    /// How many posts at the top are asked to open on a large picture. The first
    /// pictures are what a reader judges the feed by.
    static let postsOpeningLarge = 3

    /// How many posts at the top are where a stranger makes up their mind. A lone picture
    /// gives up `lonePictureWaits` of its appeal there.
    static let postsOfStories = 10
    static let lonePictureWaits = 0.15

    /// Which cards come first, in order. Everything it weighs is on the cards,
    /// so the rule can be read, and tested, without a library.
    ///
    /// The cards in `behind` leave when the order is made and before the feed is given
    /// its end, so the posts in front of them stand as if they were still there. One
    /// that earned a place before `end` keeps it.
    static func storefrontOrder(
        _ cards: [StorefrontCard], after earlier: [StorefrontCard],
        slots: Int, window: Int, lookBar: Double, without behind: Set<Int> = [],
        from end: Int = 0
    ) -> [Int] {
        var shown = earlier
        // The best first, so that a slot is settled after a few looks and not
        // after all of them.
        var remaining = cards.indices.sorted {
            cards[$0].appeal == cards[$1].appeal
                ? $0 < $1 : cards[$0].appeal > cards[$1].appeal
        }
        var waiting: [String: Int] = [:]
        for card in cards {
            for thing in card.things { waiting[thing, default: 0] += 1 }
        }
        let pets = waiting.keys.filter { RecurringSubjectBudget.pet($0) != nil }.sorted()
        // Of the posts of one day the strongest is met first. Whichever comes
        // first keeps the others away for a screenful.
        var weaker: [Int: [Int]] = [:]
        var owes = [Int](repeating: 0, count: cards.count)
        var byDay: [String: [Int]] = [:]
        for index in remaining where !cards[index].collection {
            for day in cards[index].days {
                for stronger in byDay[day] ?? [] {
                    weaker[stronger, default: []].append(index)
                    owes[index] += 1
                }
                byDay[day, default: []].append(index)
            }
        }
        var chosen: [Int] = []
        while chosen.count < slots {
            let slot = StorefrontSlot(
                after: shown, window: window, lookBar: lookBar,
                waiting: waiting, pets: pets, left: remaining.count
            )
            func pick(inTurn: Bool) -> (position: Int, value: Double)? {
                var best: (position: Int, value: Double)?
                for (position, index) in remaining.enumerated()
                where !inTurn || owes[index] == 0 {
                    let card = cards[index]
                    // The very first post is one occasion, with somebody in it,
                    // told in a few swipes.
                    if shown.isEmpty, card.solo || card.clip || !card.peopled
                        || card.collection || card.pages > 6 { continue }
                    func leads(_ value: Double) -> Bool {
                        guard let best else { return true }
                        return value == best.value
                            ? index < remaining[best.position] : value > best.value
                    }
                    let worth = slot.worth(of: card)
                    guard leads(worth), let value = slot.value(
                        of: card, worth: worth, toBeat: best?.value ?? -.infinity
                    ), leads(value), !slot.repeatsPicture(of: card) else { continue }
                    best = (position, value)
                }
                return best
            }
            var best = pick(inTurn: true) ?? pick(inTurn: false)
            if best == nil, chosen.isEmpty {
                // Nobody in the whole library: the strongest post opens.
                best = remaining.isEmpty
                    ? nil : (position: 0, value: cards[remaining[0]].appeal)
            }
            guard let pick = best else { break }
            let taken = remaining.remove(at: pick.position)
            chosen.append(taken)
            shown.append(cards[taken])
            for thing in cards[taken].things { waiting[thing, default: 0] -= 1 }
            for index in weaker[taken] ?? [] { owes[index] -= 1 }
        }
        chosen = chosen.enumerated()
            .filter { $0.offset < end || !behind.contains($0.element) }.map(\.element)
        remaining.removeAll(where: behind.contains)
        if slots >= cards.count {
            finish(&chosen, remaining, cards: cards, window: window, lookBar: lookBar)
        }
        return chosen
    }

    /// The end of a feed that is arranged to the last post.
    ///
    /// The strongest of the second half with somebody in it closes the feed: people
    /// together before somebody alone, and those who have the page to themselves before
    /// three small pictures of them. The strongest of the others stands before it.
    /// Strongest first would end on the two plainest pictures there are, and by the last
    /// third a long feed has few good ones left to choose from. What found no place,
    /// since the last screenful tells the same day, goes in above them, as far down as
    /// it stands clear of that day.
    private static func finish(
        _ chosen: inout [Int], _ left: [Int], cards: [StorefrontCard],
        window: Int, lookBar: Double
    ) {
        /// No post in a screenful of this place tells its day, or shows its picture.
        func standsClear(_ place: Int, in order: [Int]) -> Bool {
            let post = cards[order[place]]
            return (max(0, place - window)...min(order.count - 1, place + window))
                .allSatisfy { at in
                    let other = cards[order[at]]
                    return at == place || (post.days.isDisjoint(with: other.days)
                        && post.events.isDisjoint(with: other.events)
                        && (ReplayMath.vectorDistance(post.cover, other.cover) ?? .infinity)
                            >= lookBar)
                }
        }
        /// Moves one post down to where `behind` others follow it. Those it passes
        /// close up by a place. If that brought two of one day too near each other, they
        /// were a place short of it before, and a feed of two screenfuls, where that is
        /// so of every day, had no end at all.
        func close(with index: Int, behind: Int) -> Bool {
            var order = chosen.filter { $0 != index }
            let place = order.count - behind
            order.insert(index, at: place)
            guard standsClear(place, in: order) else { return false }
            chosen = order
            return true
        }
        // Nothing leaves the first screenful for the end. A pet is this far down because
        // it was seen often enough by now, and a clip shows nobody until it plays.
        let closers = chosen.dropFirst(max(window, chosen.count / 2))
            .filter { index in
                !cards[index].clip
                    && cards[index].subjects.allSatisfy { RecurringSubjectBudget.pet($0) == nil }
            }
            .sorted { cards[$0].appeal > cards[$1].appeal }
        let together = closers.filter { cards[$0].together }
        let last = (together.filter { cards[$0].alone }
            + together.filter { !cards[$0].alone }
            + closers.filter { cards[$0].peopled && !cards[$0].together })
            .first { close(with: $0, behind: 0) }
        if let last {
            _ = closers.first {
                $0 != last && cards[$0].subjects.isDisjoint(with: cards[last].subjects)
                    && close(with: $0, behind: 1)
            }
        }
        for index in left {
            for place in stride(from: chosen.count - 2, to: window, by: -1) {
                var order = chosen
                order.insert(index, at: place)
                if standsClear(place, in: order) { chosen = order; break }
            }
        }
    }

    /// One place in the feed, and what stands before it.
    private struct StorefrontSlot {
        /// The last screenful, the nearest first.
        let neighbours: [StorefrontCard]
        let window: Int
        let lookBar: Double
        /// How many posts still to come show each thing.
        let waiting: [String: Int]
        let left: Int
        /// How many posts stand before it.
        let place: Int
        /// What is owed of lone pictures and of each pet, see `owed`.
        private var lone = 0.0
        private var pets: [(key: String, owed: Double)] = []

        init(
            after shown: [StorefrontCard], window: Int, lookBar: Double,
            waiting: [String: Int], pets: [String], left: Int
        ) {
            place = shown.count
            neighbours = shown.suffix(window).reversed()
            self.window = window
            self.lookBar = lookBar
            self.waiting = waiting
            self.left = left
            lone = owed(StorefrontCard.lone, met: neighbours.count { $0.solo })
            self.pets = pets.map { key in
                (key, owed(key, met: neighbours.count { $0.subjects.contains(key) }))
            }
        }

        /// How much of a thing the last screenful owes the reader, against its
        /// share of what is left. Without it, what is not wanted now is what the
        /// end of the feed is made of.
        private func owed(_ thing: String, met: Int) -> Double {
            (Double(waiting[thing] ?? 0) / Double(max(1, left)) * Double(neighbours.count)
                - Double(met)) / Double(window)
        }

        /// How far apart the posts that show a thing would stand if what is left
        /// of them were spread evenly over what is left of the feed. Nearer than
        /// that, another one is a repeat; further away it is only its turn. The
        /// first two screenfuls show how much there is, so there a repeat is one
        /// for longer, whatever the library is full of.
        private func stride(of thing: String) -> Double {
            let even = Double(left) / Double(max(1, waiting[thing] ?? 0))
            return min(Double(window), max(2, even, Double(2 * window - place)))
        }

        /// A post's appeal at this place, before its neighbours are asked.
        func worth(of card: StorefrontCard) -> Double {
            var value = card.appeal
            // A long story is a long wait for the next one, and the opening is
            // where the reader finds out how much there is here.
            value -= 0.03 * Double(min(6, max(0, card.pages - 5)))
            // A name says more than a date, but only between equals.
            if !card.place.isEmpty { value += 0.03 }
            // A wide picture alone leaves most of the page empty.
            if place < postsOpeningLarge { value -= 0.3 * max(0, 0.6 - card.fill) }
            // Lone pictures and stories, and the pet, all through the feed. But one more lone
            // picture tells a stranger less than a post of several does.
            if place < postsOfStories, !RuleSwitches.isDisabled("feed.opensWithStories") {
                if card.solo { value -= lonePictureWaits }
            } else {
                value += (card.solo ? 0.2 : -0.2) * lone
            }
            for pet in pets where card.subjects.contains(pet.key) { value += 0.6 * pet.owed }
            return value
        }

        /// The same less what its neighbours have already said, or nil when it is
        /// the same day as one of them or falls behind the best so far.
        func value(of card: StorefrontCard, worth: Double, toBeat: Double) -> Double? {
            var value = worth
            for (back, prior) in neighbours.enumerated() {
                guard value >= toBeat else { return nil }
                if !card.events.isDisjoint(with: prior.events)
                    || !card.days.isDisjoint(with: prior.days) { return nil }
                func near(_ thing: String) -> Double {
                    max(0, 1 - Double(back) / stride(of: thing))
                }
                if !card.place.isEmpty, card.place == prior.place {
                    value -= 0.32 * near(card.place)
                }
                if card.month == prior.month { value -= 0.10 * near(card.month) }
                // In one order: a set has another one at every start, and with it the
                // last digit of the value, which decides between two equals.
                for subject in card.subjects.intersection(prior.subjects).sorted() {
                    // The same dog is the same dog. Another child, another table
                    // or something green behind two people is hardly noticed.
                    value -= near(subject) * (RecurringSubjectBudget.pet(subject) == nil
                        ? 0.08 : 0.6)
                }
                if back == 0 {
                    if card.solo, prior.solo { value -= 0.08 }
                    if card.clip, prior.clip { value -= 0.06 }
                    if !card.peopled, !prior.peopled { value -= 0.10 }
                }
            }
            return value
        }

        func repeatsPicture(of card: StorefrontCard) -> Bool {
            neighbours.contains {
                (ReplayMath.vectorDistance(card.cover, $0.cover) ?? .infinity) < lookBar
            }
        }
    }

    /// What the storefront knows about one post.
    struct StorefrontCard {
        var appeal: Double
        var solo: Bool
        var clip: Bool
        var peopled: Bool
        /// The first picture is of two people or more.
        var together = false
        /// The first page is one picture.
        var alone = true
        var pages = 1
        /// How much of the first page its pictures cover.
        var fill = 1.0
        var collection = false
        var days: Set<String>
        var events: Set<String>
        var month: String
        var place: String
        var subjects: Set<String>
        var cover: [Double]

        static let lone = "\u{1f}lone"
        /// Everything about this post that another one may repeat.
        var things: Set<String> {
            subjects.union([place, month] + (solo ? [Self.lone] : []))
        }
    }
}
