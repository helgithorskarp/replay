import Foundation

/// The feed tells more of the life it was given.
///
/// Every rule before this one chooses, and each is careful by itself. Together they
/// ended a whole evening as four pictures with a dozen good ones left in the library,
/// and an afternoon in a new city went untold because the week before was better. Here
/// the finished feed looks once more at what it leaves behind: a post takes in more of
/// its own occasion, and an occasion nobody told gets a post.
///
/// It only ever adds. No post goes or changes places with another, and none loses a
/// picture or opens on a different one. And it adds nothing the editor finds plain:
/// reviewers who did not know which pictures were new called most of those dull, and
/// what was clearly above the editor's bar they minded no more than what had been there.
/// A picture that an earlier look took out may be back, because its post did not run or
/// had enough of it, unless a better one of the same occasion has its seat.
extension FeedRanker {
    struct FullerFeed {
        var stills = 0
        var clips = 0
        var grown = 0
        /// How many posts of one picture got more of the same minute, and those of them
        /// that were in the feed already.
        var joined = 0
        var rejoined: [PostSpec] = []
        /// The posts of a finished feed as they are by now, and whether somebody has been to them.
        var standing: [(post: PostSpec, wasSeen: Bool)] = []
        /// Posts about occasions nobody had told.
        var told: [Int] = []
        /// What was asked here, and the occasions the reader put away. `giveBack` asks too.
        var left: Leftovers?
        var closed: Set<String> = []
        /// How many posts grew or were told before the hearts came in, which take no part
        /// in arranging the opening.
        var arranged = 0

        /// A post that stood there before, as it is from now on.
        mutating func rejoin(_ post: PostSpec) {
            if let at = rejoined.firstIndex(where: { $0.id == post.id }) {
                rejoined[at] = post
            } else {
                rejoined.append(post)
            }
            if let at = standing.firstIndex(where: { $0.post.id == post.id }) { standing[at].post = post }
        }
    }

    /// As many as a person swipes through before the next post has to be better.
    static let fullPost = 10
    private static let clipsOfAPost = 8
    /// How the id of a post that was told here begins, behind its occasion.
    static let toldLast = ":told-last:"
    /// One occasion is told at most this often.
    private static let tellingsOfAnOccasion = 3
    /// What lies closer than this is one day, also past midnight.
    private static let halfADay: TimeInterval = 12 * 3_600
    /// No more single pictures than stories, or the share of them the feed had. A feed
    /// shorter than this one has no good picture to spare.
    private static let singles = 0.5
    private static let shortFeed = 40
    /// One post in this many is about the animal of the house.
    private static let postsPerPet = 15
    /// One post in this many may be an occasion that somebody only filmed.
    private static let postsPerFilm = 8
    /// One post in this many may be of what somebody else took and sent.
    private static let postsPerGuest = 10
    /// Shorter than this a clip is a thumb on the wrong button.
    private static let shortestClip: TimeInterval = 2.5
    /// So many photographs before and behind one that was sent are asked for another take
    /// of it. With none, six, twenty-four or all of them the feeds of the test libraries
    /// are the same.
    private static let takesApart = 12
    /// Pictures of one sitting, or of one thing in the same half hour.
    private static let ofOneThing = 3
    /// A face that fills this much of a picture is what it is about.
    private static let closeFace = 0.06
    /// A second and a third press are habit. This many of one thing are not.
    private static let takesOfOneThing = 4
    private static let whileTaking: TimeInterval = 15 * 60
    /// Three are enough where the best has this `merit`. Read off the test libraries: the
    /// weakest that was wanted has .49, the best series of tools, leaves and sockets .18.
    private static let takesOfAMoment = 3
    private static let momentMerit = EditorOverrides.double("MOMENT", 0.45)
    /// How near an animal comes to itself on another day. The pets of the test libraries did
    /// so on two days in three or more, the birds met on walks on one in five.
    private static let sameAnimal = EditorOverrides.double("SAMEANIMAL", 0.65)
    /// These come along on walks and holidays. Where one looks like itself again, it does
    /// not matter where that was.
    private static let comesAlong: Set<String> = ["cat", "dog", "horse"]
    /// The least page a picture has to bring with it when it joins a post. Where it
    /// brings less it only makes the others smaller.
    static let roomOfItsOwn = 0.2
    /// So many photographs show by themselves how good one has to be, and where a feed shows
    /// hundreds, these are its bars.
    private static let enoughToGoBy = 100.0
    private static let usual = (least: 0.3, fair: 0.9, strong: 1.25)
    /// Kilometres within which pictures of one day are of one place.
    private static let samePlace = 1.0
    /// Three pictures say that somebody spent a while there, also when two of them look
    /// alike. The post shows what differs, and more than five of it are no better.
    private static let leastOfADayOut = 3
    private static let picturesOfADayOut = 5

    /// What the feed leaves in the library, and what is asked of it.
    struct Leftovers {
        private(set) var desk: EditorDesk
        private(set) var context: RankingContext
        let assetSubjectKeys: [String: String]
        let shapes: CaptureShapes
        /// Two pictures of this library nearer than this are about one thing.
        let alike: Double
        /// What the editor cuts out of a post.
        let plain: Double
        /// Clearly more than that: a third of the way to what carries one.
        let good: Double
        /// What somebody stops for. A new post has at least one of these, or a clip that
        /// is as far above other clips.
        let clear: Double
        /// What the feed's own photographs are worth by both probes: all but its very
        /// weakest, most of them, and three in four. A feed without one has no word on
        /// what the second probe alone may let in.
        private(set) var least = -Double.infinity
        private(set) var fair = Double.infinity
        private(set) var strong = Double.infinity
        /// The animals this library comes back to. One met on a walk is a picture of that
        /// day like any other.
        let companions: Set<String>
        /// Pictures of those that are another one every time, or that nobody lives with.
        private(set) var wild: Set<String> = []
        /// Every photograph that was looked at, by date.
        let taken: [(date: Date, id: String)]
        /// What the feed may show, by date.
        let moments: [(date: Date, id: String)]
        /// Everything has been looked at, a clip in iCloud by its picture at least.
        let everythingIsKnown: Bool
        /// Most clips a post may show say where or with what they were filmed, so one
        /// that says neither came from somewhere else.
        let clipsAreWitnessed: Bool
        /// Every clip, by date.
        let clips: [AssetRecord]
        /// The clips that do say so.
        let witnessedClips: [AssetRecord]
        /// Clips of a show, a game or a party.
        private(set) var isOn: Set<String> = []
        /// Those, and clips that cannot be anything saved or filmed off a screen.
        private(set) var isSomewhere: Set<String> = []
        /// Those, and clips somebody is in most of the way. A clip was judged by one
        /// frame of it, and that one is dark, far away and full of other people's heads,
        /// or the moment somebody turns round.
        private(set) var isWorthWatching: Set<String> = []
        /// What the last look took out, because the feed shows it already.
        let repeats: Set<String>
        /// Each of these pictures was given to the app by hand (`ReplayPipeline.werePicked`).
        let werePicked: Bool

        init(
            context: RankingContext, assetsByID: [String: AssetRecord],
            assetSubjectKeys: [String: String], alike: Double, posts: [[String]],
            everythingIsKnown: Bool, repeats: Set<String>
        ) {
            self.repeats = repeats
            werePicked = context.werePicked
            let desk = EditorDesk(context: context, assetsByID: assetsByID)
            self.desk = desk
            self.context = context
            self.assetSubjectKeys = assetSubjectKeys
            self.shapes = CaptureShapes(assets: context.assets)
            self.alike = alike
            self.everythingIsKnown = everythingIsKnown
            // The editor's two bars, read off everything the feed shows. Its own come down
            // for a short feed and for the few posts that new photographs make, so that
            // those keep what they have. What is added to them is as good as anywhere.
            func point(_ share: Double, of values: [Double], atMost cap: Double) -> Double {
                let sorted = values.sorted()
                return sorted.isEmpty
                    ? cap : min(cap, sorted[Int(share * Double(sorted.count - 1))])
            }
            let stills = posts.map { post in
                post.filter { !desk.isClip($0) }.compactMap { desk.worth[$0] }
            }
            let plain = point(0.35, of: stills.flatMap { $0 }, atMost: 0.40)
            let carrying = max(plain, point(0.40, of: stills.compactMap { $0.max() }, atMost: 0.52))
            self.plain = plain
            self.good = plain + (carrying - plain) / 3
            self.clear = plain + (carrying - plain) / 2
            var days: Set<Int> = []
            var met: [String: [(day: Int, id: String)]] = [:]
            let hasPets = assetSubjectKeys.values.contains { RecurringSubjectBudget.pet($0) != nil }
            for asset in context.assets where hasPets && context.signals[asset.stableID] != nil {
                guard let day = PlaceIdentity.localDayIndex(
                    for: asset, deviceTimeZone: context.deviceTimeZone
                ) else { continue }
                days.insert(day)
                if let pet = assetSubjectKeys[asset.stableID].flatMap(RecurringSubjectBudget.pet) {
                    met[pet, default: []].append((day, asset.stableID))
                }
            }
            self.companions = Set(met.filter {
                Set($0.value.map(\.day)).count >= max(4, days.count / 50)
            }.keys)
            let clips = context.assets.filter {
                $0.mediaType == .video && (
                    context.offered.contains($0.stableID)
                        || context.arrived.contains($0.stableID)
                )
            }
            self.taken = context.assets.filter {
                $0.mediaType != .video && !$0.isScreenshot && context.signals[$0.stableID] != nil
            }.map { ($0.creationDate, $0.stableID) }.sorted { $0.date < $1.date }
            self.moments = context.assets.filter {
                context.offered.contains($0.stableID) && context.signals[$0.stableID] != nil
            }.map { ($0.creationDate, $0.stableID) }.sorted { $0.date < $1.date }
            self.clips = context.assets.filter { $0.mediaType == .video }
                .sorted { $0.creationDate < $1.creationDate }
            self.witnessedClips = context.assets.filter { $0.mediaType == .video && $0.provenance.isWitnessed }
            self.clipsAreWitnessed = clips.count(where: \.provenance.isWitnessed) * 2
                > clips.count
            for clip in clips {
                // The junk probe knows a television that was filmed.
                guard let signal = desk.signals[clip.stableID], junk(clip.stableID) <= 0.25
                else { continue }
                let moments = signal.videoFrames
                func share(_ isSo: (VideoFrameSignal) -> Bool) -> Double {
                    moments.isEmpty
                        ? 0 : Double(moments.count(where: isSo)) / Double(moments.count)
                }
                let something = CoreDedupePolicy.isExperienceMoment(signal) || share {
                    $0.sceneLabels.contains {
                        $0.confidence >= 0.3
                            && SceneWords.experience.contains($0.label.lowercased())
                    }
                } >= 0.25
                let somebody = share {
                    $0.faceRects.contains { $0.width * $0.height >= desk.faceBar }
                } >= 0.75
                let isSure = junk(clip.stableID) <= 0.08
                if something { isOn.insert(clip.stableID) }
                if something || isSure { isSomewhere.insert(clip.stableID) }
                if something || isSure || somebody { isWorthWatching.insert(clip.stableID) }
            }
            let worth = Set(posts.joined()).filter { !desk.isClip($0) && desk.worth[$0] != nil }
                .map(merit).sorted()
            if !worth.isEmpty {
                /// A quarter of three photographs is the best of them, and no other would do
                /// beside it. The fewer there are, the more the usual counts, and only for
                /// letting more in.
                let known = min(1, Double(worth.count) / enoughToGoBy)
                func bar(_ share: Double, usual: Double) -> Double {
                    let own = worth[Int(share * Double(worth.count))]
                    guard everythingIsKnown, !RuleSwitches.isDisabled("full.fewSayLittle")
                    else { return own }
                    return min(own, known * own + (1 - known) * usual)
                }
                least = bar(0.03, usual: usual.least)
                fair = bar(0.15, usual: usual.fair)
                strong = bar(0.25, usual: usual.strong)
            }
            if everythingIsKnown, !RuleSwitches.isDisabled("full.wildIsNoPet") {
                let strangers = met.filter { kind, met in
                    companions.contains(kind) && !livesHere(met, kind: kind)
                }
                wild = Set(strangers.values.joined().map(\.id))
            }
        }

        /// Whether these show one animal from day to day, where the reader lives. A pet
        /// looks like itself. Wild birds only share a name.
        private func livesHere(_ met: [(day: Int, id: String)], kind: String) -> Bool {
            let ground = context.placeIdentity
            let some = stride(from: 0, to: met.count, by: max(1, met.count / 200)).map { met[$0] }
            let here = some.filter {
                guard ground.livedInHome != nil, !comesAlong.contains(kind),
                      let place = desk.assetsByID[$0.id]?.coordinate
                else { return true }
                return ground.isRegularGround(place)
            }
            var again: Set<Int> = []
            for one in here where !again.contains(one.day) && here.contains(where: {
                $0.day != one.day && distance(one.id, $0.id) <= sameAnimal
            }) { again.insert(one.day) }
            return again.count * 3 >= Set(some.map(\.day)).count
        }

        /// What speaks for a picture and nothing against it, as the two probes say it
        /// together. Neither knows by itself: a sharp picture of a shelf is interesting,
        /// and a dull wall is no junk.
        func merit(_ id: String) -> Double {
            /// Surer than one in fifty is not worth more.
            func odds(_ chance: Double) -> Double {
                let chance = min(max(chance, 0.02), 0.98)
                return log(chance / (1 - chance))
            }
            return 0.48 * odds(context.worth(of: id) ?? 0) - 0.42 * odds(junk(id))
        }

        func date(_ id: String) -> Date {
            desk.assetsByID[id]?.creationDate ?? .distantPast
        }

        /// How sure the junk probe is that this came off a screen or shows nothing,
        /// going by the picture alone.
        func junk(_ id: String) -> Double {
            guard let asset = desk.assetsByID[id], let signal = desk.signals[id]
            else { return 1 }
            return desk.configuration.junkProbe?.probabilityWithoutTheHeader(
                embedding: signal.featureVector,
                scalars: JunkProbe.assetScalars(asset: asset, signal: signal)
            ) ?? 1
        }

        func isOfAShow(_ id: String) -> Bool {
            isOn.contains(id) || desk.signals[id].map(CoreDedupePolicy.isExperienceMoment) ?? false
        }

        /// Whose picture it is has marked it. That needs no judge.
        func isLoved(_ id: String) -> Bool {
            desk.assetsByID[id]?.isFavorite == true
        }

        /// Worth having in the feed. What the first probe finds interesting only has to be
        /// better than the feed's weakest. What it finds plain, a dark street or somebody
        /// seen from behind, is welcome when both are sure enough.
        func isWelcome(_ id: String) -> Bool {
            if werePicked || isWorthWatching.contains(id) || isLoved(id) { return true }
            guard !desk.isDoubted(id) else { return false }
            return merit(id) >= (desk.isFiller(id, bar: good) ? fair : least)
        }

        /// Plain, and surely theirs: it knows where it was taken, or a camera signed it. A
        /// press photograph and a picture from a page say neither, and they are the ones that
        /// the bar for plain pictures keeps out.
        func isPlainAndOwn(_ id: String) -> Bool {
            guard let asset = desk.assetsByID[id], !isWelcome(id), !desk.isDoubted(id) else { return false }
            guard !desk.isClip(id) else {
                return isTheirFilm(id) && !RuleSwitches.isDisabled("full.plainDaysHaveClips")
            }
            return !hasArrived(id) && merit(id) >= least
                && (asset.coordinate != nil || asset.provenance.headerAttested)
        }

        /// Somebody took it again and again, and it came out well. That says more about a
        /// hedge than a judge does who has not seen the bird in it, and who likes one take
        /// a little more than the next. A judge who sees faces needs no help. A label to
        /// order by is taken four times as well, and there the junk probe has its doubts.
        func isCaredFor(_ id: String) -> Bool {
            guard !desk.isClip(id), !desk.hasFace(id), !desk.isDoubted(id), !isFromElsewhere(id),
                  desk.signals[id]?.aestheticScore ?? 0 >= desk.aestheticMedian
            else { return false }
            let own = date(id)
            let then = taken[taken.partitioningIndex { $0.date >= own - whileTaking }...]
                .prefix { $0.date <= own + whileTaking }
            guard then.count >= takesOfOneThing else { return false }
            let takes = then.filter {
                $0.id == id || distance(id, $0.id) <= SameShot.retakeDistance
            }
            return takes.count >= takesOfOneThing && takes.contains {
                context.worth(of: $0.id) ?? 0 >= plain && junk($0.id) <= 0.35
            }
        }

        /// What somebody pressed for again and again, by the best still of it. Where the take
        /// that was kept says nothing, a dark film among them, nobody had asked the others.
        /// The best of them come first.
        func pressedFor() -> [String] {
            let presses = context.assets.filter {
                !$0.isScreenshot && context.signals[$0.stableID] != nil
            }.map { (date: $0.creationDate, id: $0.stableID) }.sorted { $0.date < $1.date }
            // Of a race there are a thousand in one quarter of an hour. So each is judged
            // once, and compared with the better ones first: one take among them is enough.
            let looks = presses.map { context.signals[$0.id]?.look ?? .short([]) }
            var merits = [Double?](repeating: nil, count: presses.count)
            func value(_ at: Int) -> Double {
                if let known = merits[at] { return known }
                let own = desk.isClip(presses[at].id) ? -.infinity : merit(presses[at].id)
                merits[at] = own
                return own
            }
            func isTake(_ at: Int, of other: Int) -> Bool {
                let bar = SameShot.retakeDistance * SameShot.retakeDistance
                return looks[at].squaredDistance(to: looks[other], below: bar.nextUp) != nil
            }
            var good: [(id: String, merit: Double)] = []
            for (at, (date, id)) in presses.enumerated()
            where context.takes.contains(id) && !desk.isClip(id) {
                let first = presses.partitioningIndex { $0.date >= date - whileTaking }
                let end = presses.partitioningIndex { $0.date > date + whileTaking }
                guard !desk.hasFace(id), end - first >= takesOfAMoment, value(at) >= momentMerit,
                      !isFromElsewhere(id) else { continue }
                let own = value(at)
                let isBest = !(first..<end).contains {
                    let other = value($0)
                    return (other > own || other == own && presses[$0].id < id)
                        && isTake($0, of: at)
                }
                guard isBest else { continue }
                let takes = (first..<end).filter { isTake($0, of: at) }
                // One clean take of a job done for a customer is an accident.
                let isJunk = takes.count { junk(presses[$0].id) > 0.5 } * 2 >= takes.count
                if takes.count >= takesOfAMoment, !isJunk { good.append((id, own)) }
            }
            return good.sorted { ($1.merit, $0.id) < ($0.merit, $1.id) }.map(\.id)
        }

        /// Gives a say to takes that only lost to another one, each in the occasion of the
        /// one that was kept, and answers which one that is.
        mutating func hear(_ takes: [String]) -> [String: String] {
            var kept: [String: String] = [:]
            for id in takes where context.eventOfAsset[id] == nil && context.takes.contains(id) {
                guard let other = moments.filter({
                    abs($0.date.timeIntervalSince(date(id))) <= whileTaking
                        && kept[$0.id] == nil && context.eventOfAsset[$0.id] != nil
                }).map(\.id).min(by: { (distance(id, $0), $0) < (distance(id, $1), $1) })
                else { continue }
                kept[id] = other
                context.worthByID[id] = context.worth(of: id)
                context.eventOfAsset[id] = context.eventOfAsset[other]
            }
            if !kept.isEmpty { desk = EditorDesk(context: context, assetsByID: desk.assetsByID) }
            return kept
        }

        /// A picture to open a new post on, or to join one that was finished without it.
        func isStrong(_ id: String) -> Bool {
            guard isWelcome(id), !desk.isClip(id), !desk.isInTheLens(id) else { return false }
            return werePicked || isLoved(id) || merit(id) >= strong || !desk.isFiller(id, bar: good)
        }

        /// Whether one of these pictures is reason enough for a post.
        func hasAReason(_ ids: [String]) -> Bool {
            werePicked && !ids.isEmpty || ids.contains {
                desk.appeal($0) >= (desk.isClip($0) ? clear - 0.18 : clear)
            }
        }

        /// Nothing of a camera came with it: somebody sent it, or it was saved. What its
        /// clock says is when that was.
        func hasArrived(_ id: String) -> Bool {
            guard !werePicked else { return false }
            if context.arrived.contains(id) { return true }
            guard let asset = desk.assetsByID[id], !asset.provenance.isWitnessed
            else { return false }
            return desk.isClip(id) ? clipsAreWitnessed : asset.provenance.headerProvenAbsent
        }

        /// The same in a library that hardly says so of any picture: where it was saved from,
        /// the size of a screen, or a shape that no camera and no scanner here makes.
        func isOffAPage(_ id: String) -> Bool {
            guard let asset = desk.assetsByID[id], !asset.provenance.isWitnessed else { return false }
            return asset.sourceHints.contains(.savedFromWeb) || CaptureShapes.isOffAScreen(asset)
                || asset.provenance.headerProvenAbsent && shapes.isForeign(asset) && !shapes.isPrint(asset)
        }

        /// Nobody here took it. Such pictures join a post, and only what friends sent
        /// makes one.
        func isFromElsewhere(_ id: String) -> Bool {
            !werePicked
                && (context.arrived.contains(id) || isUnwitnessed(id, shapes: shapes, desk: desk))
        }

        /// A photograph that somebody they know took and sent: it shows people, came off a
        /// phone, and the junk probe is sure of it. What was saved from a page fails one
        /// of them.
        func isFromAFriend(_ id: String) -> Bool {
            guard let asset = desk.assetsByID[id] else { return false }
            return desk.hasFace(id) && CaptureShapes.isAPhonesPhotograph(asset)
                && desk.appeal(id) >= clear && junk(id) <= 0.05
        }

        /// Whether these are only things that were saved.
        func areNobodysDay(_ ids: [String]) -> Bool {
            ids.allSatisfy(isFromElsewhere) && !ids.contains(where: isFromAFriend)
        }

        /// The best three together, which is what an occasion is judged by.
        func best(of ids: [String]) -> Double {
            ids.map(desk.appeal).sorted(by: >).prefix(3).reduce(0, +)
        }

        /// A picture that is a post by itself: people, something going on, or a view. One
        /// face, one table and one wall are not, unless the picture is a good one.
        func carriesAPost(_ id: String) -> Bool {
            guard !werePicked else { return isStrong(id) }
            guard isStrong(id), hasAReason([id]), !areNobodysDay([id]),
                  let signal = desk.signals[id]
            else { return false }
            let isSure = merit(id) >= strong
            guard isSure || junk(id) <= 0.25 else { return false }
            func shows(_ names: Set<String>, _ bar: Double) -> Bool {
                signal.sceneLabels.contains {
                    $0.confidence >= bar && names.contains($0.label.lowercased())
                }
            }
            return desk.presence(id) >= 1.5 || CoreDedupePolicy.isExperienceMoment(signal)
                || shows(["child", "baby"], 0.6)
                || isSure && shows(["people"], 0.6)
                    && (desk.presence(id) == 0 || signal.peopleWithoutAFace > 0)
                || shows(["outdoor"], 0.7) && (isSure || desk.appeal(id) >= good + 0.04)
                || desk.appeal(id) >= loneLeftoverBar
        }

        /// What is told where a feed would have nothing in it, though it would be too plain for
        /// a post of its own anywhere else: more speaks for it than against it. A dozen pictures
        /// do not say whether this phone signs what it takes, so an unsigned one counts too when
        /// the junk probe is rather sure of it.
        func isTheBestThereIs(_ id: String) -> Bool {
            guard let asset = desk.assetsByID[id], isStrong(id), merit(id) >= 0 else { return false }
            guard hasArrived(id) else { return isFit(asset) }
            return junk(id) <= 0.25
                && (CaptureShapes.isAPhonesPhotograph(asset) || shapes.isPrint(asset))
                && !isMadeOnAScreen(id, shapes: shapes, desk: desk) && !desk.isMadeOnAScreen(id)
                && !cameInWithClutter(id, shapes: shapes, desk: desk)
        }

        func isFit(_ asset: AssetRecord) -> Bool { isFit(asset, beside: []) }

        /// Whether nothing speaks against it: it is the owner's own, and what a camera saw.
        /// `told` is what the feed shows of its occasion. Without it, this says no to
        /// whatever may only join pictures of its own hour.
        func isFit(_ asset: AssetRecord, beside told: [String]) -> Bool {
            let id = asset.stableID
            guard let signal = desk.signals[id], desk.worth[id] != nil,
                  werePicked || signal.aestheticScore >= 0.3 || isWorthWatching.contains(id),
                  // A clip that was only glanced at is looked at whole before it is shown,
                  // and somebody who is about to see their first feed would wait for that.
                  !desk.isClip(id) || asset.duration >= shortestClip
                    && (everythingIsKnown || !signal.videoFrames.isEmpty),
                  werePicked || !desk.isPanorama(id),
                  !isMadeOnAScreen(id, shapes: shapes, desk: desk)
            else { return false }
            guard !werePicked else { return !cameInWithClutter(id, shapes: shapes, desk: desk) }
            let junk = junk(id)
            // What a friend sent, and what an app saved as large as the screen, look like
            // any saved picture to everything but the probe. It tells them apart when it
            // is sure.
            if hasArrived(id) || desk.isMadeOnAScreen(id), junk > 0.05 {
                // Somebody's face in the shape of a phone's photograph needs less to join what
                // the feed tells of its hour. New posts are about other hours (`stretches`).
                // Where another take of it is sure, that one was asked.
                guard junk <= 0.25, desk.hasFace(id), !desk.isMadeOnAScreen(id),
                      CaptureShapes.isAPhonesPhotograph(asset),
                      !RuleSwitches.isDisabled("full.sentPicturesJoin"),
                      told.contains(where: {
                          abs(date($0).timeIntervalSince(date(id))) <= 2 * oneThing
                      })
                else { return false }
                // Only its neighbours are looked at: a chat may be saved in one go.
                let at = taken.partitioningIndex { $0.date >= date(id) }
                let near = taken[max(0, at - takesApart)..<min(taken.count, at + takesApart)]
                guard !near.contains(where: {
                    abs($0.date.timeIntervalSince(date(id))) <= oneThing
                        && context.eventOfAsset[$0.id] == context.eventOfAsset[id]
                        && (context.offered.contains($0.id) || context.arrived.contains($0.id))
                        && isSecondLook(id, at: $0.id) && self.junk($0.id) <= 0.05
                }) else { return false }
            }
            if cameInWithClutter(id, shapes: shapes, desk: desk) { return false }
            // Lines of letters are also a name on a shirt, a monument and the labels of
            // a buffet.
            return asset.provenance.isWitnessed && junk <= 0.25
                || PostCandidateGenerator.coverIsClean(
                    asset, signal: signal, configuration: context.configuration
                )
        }

        /// The same with what these pictures are worth, which nobody asked before, and
        /// with the pixels to know them by.
        /// - Parameter marked: pictures with a heart that Photos knows nothing of.
        func knowing(_ loved: [String], marked: Dictionary<String, [String]>.Keys) -> Leftovers {
            func withHearts(_ assets: [String: AssetRecord]) -> [String: AssetRecord] {
                marked.reduce(into: assets) { $0[$1]?.isFavorite = true }
            }
            var all = self
            all.context.worthByID.merge(context.worths(of: loved)) { own, _ in own }
            all.context.sameShot = SameShot.Context(
                assets: withHearts(context.sameShot.assets), signals: context.signals,
                configuration: context.configuration,
                plates: context.sameShot.plates.merging(context.lovedPlates) { own, _ in own }
            )
            all.desk = EditorDesk(context: all.context, assetsByID: withHearts(desk.assetsByID))
            return all
        }

        /// Whether a picture with a heart may be shown. The heart answers what only guesses
        /// how interesting or how well taken it is, and not whether it came off a screen.
        func isFitWithAHeart(_ asset: AssetRecord) -> Bool {
            let id = asset.stableID
            return desk.worth[id] != nil
                && (!desk.isClip(id) || asset.duration >= shortestClip)
                && !isMadeOnAScreen(id, shapes: shapes, desk: desk)
                && (!desk.isMadeOnAScreen(id) || junk(id) <= 0.05)
        }

        /// Somebody, an animal, a show or a place under the sky: what nobody marks only to
        /// find it again.
        func showsLifeOrAPlace(_ id: String) -> Bool {
            desk.hasLife(id) || desk.signals[id]?.sceneLabels.contains {
                $0.confidence >= 0.5 && (SceneWords.nature.contains($0.label.lowercased())
                    || SceneWords.experience.contains($0.label.lowercased()))
            } ?? false
        }

        func isCompanion(_ id: String) -> Bool {
            assetSubjectKeys[id].flatMap(RecurringSubjectBudget.pet)
                .map(companions.contains) ?? false
        }

        func isAboutCompanion(_ spec: PostSpec) -> Bool {
            spec.orderedAssetIDs.count(where: isCompanion) * 2 > spec.orderedAssetIDs.count
        }

        /// The animal of the house. What is wild is no pet.
        func isThePet(_ id: String) -> Bool { isCompanion(id) && !wild.contains(id) }

        func isAboutThePet(_ spec: PostSpec) -> Bool {
            spec.orderedAssetIDs.count(where: isThePet) * 2 > spec.orderedAssetIDs.count
        }

        func distance(_ id: String, _ other: String) -> Double {
            guard let one = desk.signals[id]?.look, let two = desk.signals[other]?.look
            else { return .infinity }
            return one.distance(to: two) ?? .infinity
        }

        /// How different two pictures look, in units of what this library calls alike,
        /// and how long after one another they were taken.
        func between(_ id: String, _ other: String) -> (look: Double, time: TimeInterval) {
            (
                distance(id, other) / max(alike, 0.01),
                hasArrived(id) && hasArrived(other)
                    ? oneThing : abs(date(id).timeIntervalSince(date(other)))
            )
        }

        /// The same thing once more: the same scene whenever it was taken, minutes apart
        /// anything like it, or one clip that was saved twice.
        func isSecondLook(_ id: String, at other: String, inFilm: Bool = false) -> Bool {
            let (look, time) = between(id, other)
            let sitting = PostCandidateGenerator.sittingChainGap
            if time <= 2 * sitting, desk.isClip(id), desk.isClip(other),
               let one = desk.assetsByID[id], let two = desk.assetsByID[other],
               abs(one.duration - two.duration) < 0.05 { return true }
            if !inFilm, time > sitting / 6,
               isWorthWatching.contains(id), isWorthWatching.contains(other) {
                return look <= 0.5
            }
            return look <= (time <= sitting / 6 ? 1 : time <= oneThing ? 0.85 : 0.72)
        }

        /// Whether a clip says something new about what a photograph shows. It moves, and
        /// that is why somebody took it. Only the very same shot is a repeat.
        func isNews(_ id: String, beside other: String) -> Bool {
            desk.isClip(id) && !desk.isClip(other) && distance(id, other) >= SameShot.retakeDistance
        }

        /// A clip that is a post although no photograph of its occasion is one. It has to
        /// be their own: what others sent or an app saved tells nobody's day. And it has
        /// the page to itself, so as much is asked of it as of a photograph.
        func carriesAFilmPost(_ id: String) -> Bool {
            desk.isClip(id) && (werePicked || isTheirFilm(id) && hasSomethingGoingOn(id))
        }

        /// A clip that nobody sent and no app saved, or one that was given to the app by hand.
        func isTheirClip(_ id: String) -> Bool {
            desk.isClip(id) && (werePicked || !hasArrived(id) && !isFromElsewhere(id) && wasFilmedHere(id))
        }

        /// A clip of their own with something to see in it. What scores photographs saw one frame
        /// of it, dark, blurred or a moment too early, and what it says of that is worth more
        /// than the same said of a photograph.
        private func isTheirFilm(_ id: String) -> Bool {
            let asPhotograph = RuleSwitches.isDisabled("full.clipsHaveTheirBar")
            return isTheirClip(id)
                && desk.appeal(id) >= (asPhotograph ? plain : min(plain, Self.plainOfAClip))
                && merit(id) >= (asPhotograph ? least : min(least, Self.leastOfAClip))
                && junk(id) <= 0.25 && desk.signals[id]?.aestheticScore ?? 0 >= 0.3
        }

        /// What `plain` and `least` are for a photograph. Most of the clips between these and
        /// those are worth a stop.
        private static let plainOfAClip = EditorOverrides.double("CLIPPLAIN", 0.25)
        private static let leastOfAClip = EditorOverrides.double("CLIPLEAST", 0.2)

        /// Out of doors, a party, a game, a small child or an animal, or it has a heart.
        /// Somebody in a room is none of that, and such a clip has to be as good as three in
        /// four of the feed's photographs. A teenager is a child to Vision as well, but not
        /// as surely. Read off the films of the test libraries: a tenth lower or higher moves
        /// one of them at most.
        private func hasSomethingGoingOn(_ id: String) -> Bool {
            isLoved(id) || isOn.contains(id) || merit(id) >= strong || desk.signals[id]?.sceneLabels.contains {
                switch $0.label.lowercased() {
                case "outdoor", "baby", "animal", "recreation": $0.confidence >= 0.5
                case "child": $0.confidence >= 0.7
                default: false
                }
            } ?? false
        }

        /// Its place or its camera says so. For one that nobody has read yet its size does,
        /// when it is that of clips which say so and larger than what apps save.
        func wasFilmedHere(_ id: String) -> Bool {
            guard let asset = desk.assetsByID[id] else { return false }
            if asset.provenance.isWitnessed { return true }
            guard !asset.provenance.headerProvenAbsent,
                  min(asset.pixelWidth, asset.pixelHeight) >= Self.largerThanAppsSave
            else { return false }
            let alike = witnessedClips.count { CaptureShapes.isSameFormat($0, asset) }
            return alike > 0
                && Double(alike) >= CaptureShapes.rareShare * Double(witnessedClips.count)
        }

        /// Apps save clips of up to 1080 lines, and phones film those as well.
        private static let largerThanAppsSave = 1440

        /// One film in two files: the later one begins while the earlier is still running,
        /// and nobody films twice at once. What an app saved has the date of the saving, and
        /// so has a library that came over in one go.
        func isOneFilm(_ id: String, _ other: String) -> Bool {
            guard desk.isClip(id), desk.isClip(other), !RuleSwitches.isDisabled("full.oneFilmOnce"),
                  let one = desk.assetsByID[id], let two = desk.assetsByID[other]
            else { return false }
            let (first, second) = one.creationDate <= two.creationDate ? (one, two) : (two, one)
            return second.creationDate.timeIntervalSince(first.creationDate) < first.duration
                && wasFilmedHere(id) && wasFilmedHere(other) && !isDateOfSaving(one, two)
        }

        /// Whether a third film of another length runs at the moment these two share. A film
        /// and its cut are two. Of more the clock says when they were saved.
        private func isDateOfSaving(_ one: AssetRecord, _ two: AssetRecord) -> Bool {
            func end(_ clip: AssetRecord) -> Date { clip.creationDate.addingTimeInterval(clip.duration) }
            let from = max(one.creationDate, two.creationDate), until = min(end(one), end(two))
            guard abs(one.duration - two.duration) >= 0.05 else { return false }
            func isThird(_ clip: AssetRecord) -> Bool {
                end(clip) > from && wasFilmedHere(clip.stableID)
                    && [one, two].allSatisfy { abs($0.duration - clip.duration) >= 0.05 }
            }
            let at = clips.partitioningIndex { $0.creationDate >= from }
            return clips[at...].prefix { $0.creationDate < until }.contains(where: isThird)
                || clips[..<at].contains(where: isThird)
        }

        /// What the reader put away is not to come back as a lookalike or as its own cut.
        func isLikeOne(of hidden: Set<String>, _ id: String) -> Bool {
            hidden.contains { isSecondLook(id, at: $0) || isOneFilm(id, $0) }
        }

        /// Whether what they loved stays away because of what they hid: that picture, another take
        /// of it, or one that looks like what they `never` want to see.
        func isPutAway(_ id: String, hidden: Set<String>, never: Set<String>) -> Bool {
            hidden.contains(id) || isLikeOne(of: never, id)
                || hidden.contains { SameShot.isSame(id, $0, in: context.sameShot) }
        }

        /// Two clips of one minute that are as long as each other are one film as well.
        private func areAsLong(_ id: String, _ other: String) -> Bool {
            guard desk.isClip(id), desk.isClip(other), !RuleSwitches.isDisabled("full.oneFilmOnce"),
                  let one = desk.assetsByID[id], let two = desk.assetsByID[other]
            else { return false }
            return abs(one.duration - two.duration) < 0.05
        }

        /// The last look took this out, or another take of it. Whoever marked it wants to see it.
        /// A child at the table looks alike a year later, so what is no more than alike has to be
        /// of these days. The animal of the house looks alike on every one, and its seats ask for
        /// themselves. A copy of `own`, the picture that is looking for company, forbids nothing.
        func isARepeat(_ id: String, beside own: [String] = []) -> Bool {
            !isLoved(id) && !isThePet(id) && repeats.contains { gone in
                guard SameShot.isSame(id, gone, in: context.sameShot)
                    || abs(date(id).timeIntervalSince(date(gone))) <= Self.sentAgain
                    && isSecondLook(id, at: gone) else { return false }
                return !own.contains { SameShot.isSame($0, gone, in: context.sameShot) }
            }
        }

        /// How much later a friend sends the pictures of an evening.
        private static let sentAgain: TimeInterval = 3 * 86_400

        /// The feed has this already, or its scene, whenever that was.
        func isKnown(_ id: String, among shown: Set<String>) -> Bool {
            shown.contains {
                isSecondLook(id, at: $0) || SameShot.isSame(id, $0, in: context.sameShot)
            }
        }

        /// The same for a picture with a heart. The dog on another day is another moment to
        /// whoever marked it, however alike the two look, and so is another table with
        /// friends, although nobody knows when what was sent was taken.
        func isKnownByItsMoment(_ id: String, among shown: Set<String>) -> Bool {
            shown.contains {
                abs(date(id).timeIntervalSince(date($0))) <= oneThing && isSecondLook(id, at: $0)
                    || SameShot.isSame(id, $0, in: context.sameShot)
            }
        }

        /// Two pictures that were saved or scanned in one go, and are not alike. Their clock
        /// says when that was, and not that they show one thing.
        func cameTogether(_ id: String, _ other: String) -> Bool {
            hasArrived(id) && hasArrived(other) && between(id, other).look > 0.72
                && !SameShot.isSame(id, other, in: context.sameShot)
        }

        /// Those of these pictures that are another take of this one, the likest first. A
        /// file that was saved again on another day is none: it is the same picture.
        func takes(of id: String, among shown: Set<String>) -> [String] {
            shown.compactMap { other -> (isSame: Bool, look: Double, id: String)? in
                guard abs(date(id).timeIntervalSince(date(other))) <= SameShot.stillWindow
                else { return nil }
                let (look, time) = between(id, other)
                let isSame = SameShot.isSame(id, other, in: context.sameShot)
                return isSame || time <= SameShot.retakeWindow && look <= 0.7
                    ? (isSame, look, other) : nil
            }.sorted {
                $0.isSame == $1.isSame ? ($0.look, $0.id) < ($1.look, $1.id) : $0.isSame
            }.map(\.id)
        }

        /// How much of a post is about this already: one stage from five seats.
        func alreadyTold(_ id: String, in post: [String]) -> Int {
            post.count {
                let (look, time) = between(id, $0)
                return look <= 1.15 && time <= oneThing
            }
        }

        /// Stills of one sitting, a chain of pictures minutes apart.
        func sitting(of id: String, among others: [String]) -> Int {
            let times = (others.filter { !desk.isClip($0) } + [id]).map(date).sorted()
            let own = date(id)
            var chain: [Date] = []
            for time in times {
                if let last = chain.last,
                   time.timeIntervalSince(last) > PostCandidateGenerator.sittingChainGap {
                    if chain.contains(own) { break }
                    chain = []
                }
                chain.append(time)
            }
            return chain.count
        }

        /// The sittings of the library, chains of presses minutes apart: the one each
        /// photograph belongs to, and how often somebody pressed in it. Nobody pressed here
        /// for what arrived, and what a wall refused was pressed for to keep a note.
        func sittings() -> (of: [String: Int], presses: [Int]) {
            var sitting: [String: Int] = [:], presses: [Int] = [], last = Date.distantPast
            for (date, id) in taken
            where (context.offered.contains(id) || context.takes.contains(id)) && !hasArrived(id) {
                if date.timeIntervalSince(last) > PostCandidateGenerator.sittingChainGap {
                    presses.append(0)
                }
                presses[presses.count - 1] += 1
                (sitting[id], last) = (presses.count - 1, date)
            }
            return (sitting, presses)
        }

        /// What somebody pressed for twice as often as for anything `told` of the same
        /// occasion, by its best pictures, when the feed shows none of it. The print alone
        /// says it is like something told already. The presses say it is another thing.
        func pressedForLongest(
            in pool: [String], beside told: [String], shown: Set<String>,
            sittings: (of: [String: Int], presses: [Int])
        ) -> [String] {
            let (sitting, presses) = sittings
            let seen = Set(shown.compactMap { sitting[$0] })
            let most = told.compactMap { sitting[$0] }.map { presses[$0] }.max() ?? 0
            let left = Dictionary(grouping: pool.filter { id in
                sitting[id].map { !seen.contains($0) } == true && isStrong(id)
                    && (desk.signals[id]?.expression?.shut ?? 0) == 0
            }) { sitting[$0] ?? 0 }
            guard let longest = left.keys.max(by: { (presses[$0], $1) < (presses[$1], $0) }),
                  presses[longest] >= max(takesOfOneThing, 2 * most) else { return [] }
            var best: [String] = []
            for id in (left[longest] ?? []).sorted(by: isBetter)
            where best.count < ofOneThing && best.allSatisfy({ isAnotherTake(id, of: $0) })
                && !shown.contains(where: { SameShot.isSame(id, $0, in: context.sameShot) }) {
                best.append(id)
            }
            return best
        }

        /// Takes one after another out of the pool while each shows something new, the
        /// best first and the stills before the clips. `others` are the pictures of the
        /// same occasion that other posts show.
        func choose(
            from pool: [String], joining start: [String], beside others: [String],
            shown: Set<String>, asFilm: Bool = false, whatMoves: Bool = false
        ) -> [String] {
            var post = start
            func fits(_ id: String) -> Bool {
                (desk.isClip(id) || hasArrived(id) || sitting(of: id, among: post) <= ofOneThing)
                    && alreadyTold(id, in: post) < ofOneThing
                    && !(post + others).contains {
                        isSecondLook(id, at: $0, inFilm: asFilm) && !(whatMoves && isNews(id, beside: $0))
                    }
                    && !post.contains { SameShot.isSame(id, $0, in: context.sameShot) }
                    && !shown.contains { SameShot.isSame(id, $0, in: context.sameShot) }
                    && !post.contains { isOneFilm(id, $0) }
            }
            let best = pool.sorted(by: isBetter)
            for id in best.filter({ !desk.isClip($0) }) + best.filter(desk.isClip)
            where post.count < fullPost && fits(id) {
                guard !desk.isClip(id) || post.count(where: desk.isClip) < clipsOfAPost
                else { break }
                post.append(id)
            }
            return Array(post.dropFirst(start.count))
        }

        /// More of the minute a picture shows that is alone. Next to a story another take is
        /// a repeat. Next to one picture it is what makes the two a post: somebody laughs
        /// now, the others have come into it, the thing is seen from elsewhere, or it moves.
        /// Two pictures have each other, and only what moves is news to them.
        func company(
            for own: [String], shown: Set<String>, hidden: Set<String>
        ) -> [String] {
            var post = own
            var minute = own.flatMap { id -> [String] in
                let then = date(id)
                let gap = PostCandidateGenerator.sittingChainGap
                return moments[moments.partitioningIndex { $0.date >= then - gap }...]
                    .prefix { $0.date <= then + gap }.map(\.id)
            }.filter { id in
                !shown.contains(id) && (own.count == 1 || desk.isClip(id))
                    && context.prints.contains(id) == context.prints.contains(own[0])
                    && !isFromElsewhere(id) && isWelcome(id)
                    && desk.assetsByID[id].map(isFit) == true
                    && (desk.signals[id]?.expression?.shut ?? 0) == 0
                    && !isLikeOne(of: hidden, id) && !isARepeat(id, beside: own)
            }
            minute.sort(by: isBetter)
            let elsewhere = shown.subtracting(own)
            // Another post may have the best of the minute. Its second best is no company.
            while post.count < ofOneThing,
                  let next = minute.first(where: { id in
                      post.allSatisfy {
                          isAnotherTake(id, of: $0) && !isOneFilm(id, $0) && !areAsLong(id, $0)
                      }
                  }),
                  !elsewhere.contains(where: { SameShot.isSame(next, $0, in: context.sameShot) }) {
                post.append(next)
            }
            return Array(post.dropFirst(own.count))
        }

        /// For a picture that stayed alone the best one of its minute that looks alike, or lost to
        /// it, and in which somebody has come, gone or moved. Two take in only somebody new.
        mutating func anotherMoment(
            of post: [String], shown: Set<String>, hidden: Set<String>, in shot: SameShot.Context
        ) -> String? {
            let then = date(post[0]), gap = PostCandidateGenerator.sittingChainGap
            func faces(_ id: String) -> Int { SameShot.mainFaces(desk.signals[id]) }
            func isAnother(_ id: String, than own: String) -> Bool {
                !desk.isClip(own) && abs(date(id).timeIntervalSince(date(own))) <= gap
                    && distance(id, own) > SameShot.samePrint
                    && (SameShot.isSomebodyMissing(of: id, in: own, context: shot)
                        ? post.count == 1 || faces(id) > faces(own)
                        : post.count == 1 && SameShot.isSomebodyMissing(of: own, in: id, context: shot))
                    && SameShot.isAsSharp(id, as: own, in: shot)
            }
            let near = taken[taken.partitioningIndex { $0.date >= then - gap }...]
                .prefix { $0.date <= then + gap }.map(\.id).filter { id in
                    !shown.contains(id) && (context.offered.contains(id) || context.takes.contains(id))
                        // Nobody asks whose eyes are open. Of three one may have them shut.
                        && desk.signals[id]?.expression?.shut ?? 0 <= (faces(id) < 3 ? 0 : 1)
                        && post.contains { distance(id, $0) < SameShot.retakeDistance }
                        && post.allSatisfy { isAnother(id, than: $0) }
                }
            _ = hear(near)
            return near.filter { id in
                context.prints.contains(id) == context.prints.contains(post[0])
                    && (!isFromElsewhere(id) || isFromElsewhere(post[0])) && isWelcome(id)
                    && desk.assetsByID[id].map { isFit($0, beside: post) } == true
                    && !isLikeOne(of: hidden, id) && !isARepeat(id, beside: post)
            }.min(by: isBetter).flatMap { best in
                shown.contains { !post.contains($0) && SameShot.isSame(best, $0, in: shot) } ? nil : best
            }
        }

        /// Two pictures of one minute that somebody would keep both of.
        private func isAnotherTake(_ id: String, of other: String) -> Bool {
            let look = distance(id, other)
            guard id != other, look >= SameShot.retakeDistance else {
                return look > SameShot.samePrint && isAnotherFace(id, other)
                    && !SameShot.coincide(id, other, in: context.sameShot)
            }
            // In front of one wall the pixels line up whoever stands there. Within
            // seconds it was the detector that blinked.
            let gap = abs(date(id).timeIntervalSince(date(other)))
            if gap > context.configuration.sameMomentWindow,
               SameShot.isNewCast(desk.signals[id], desk.signals[other]) { return true }
            // The focus missed and the shutter pressed again: two prints, and one view,
            // unless somebody in it has moved.
            return !SameShot.linesUp(id, other, in: context.sameShot)
                && (gap > SameShot.sceneWindow || isAnotherFace(id, other)
                    || !allStandWhereTheyStood(id, other) && (hasMoved(id, other)
                        || !SameShot.differInFocus(id, other, in: context.sameShot)))
        }

        private func allStandWhereTheyStood(_ id: String, _ other: String) -> Bool {
            guard !RuleSwitches.isDisabled("shot.allWhereTheyStood"), !desk.isClip(id),
                  !desk.isClip(other), let one = desk.assetsByID[id],
                  let two = desk.assetsByID[other] else { return false }
            return SameShot.allStandWhereTheyStood(one, two, in: context.sameShot)
        }

        /// Within seconds somebody the picture is of has moved: a face in the one and none in
        /// the other within half its width. That is another moment.
        private func hasMoved(_ id: String, _ other: String) -> Bool {
            guard abs(date(id).timeIntervalSince(date(other))) <= SameShot.sceneWindow
            else { return false }
            func leaves(_ id: String, _ other: String) -> Bool {
                guard let asset = desk.assetsByID[id], let faces = desk.signals[id]?.faceRects,
                      let others = desk.signals[other]?.faceRects else { return false }
                let tall = Double(asset.pixelHeight) / Double(max(1, asset.pixelWidth))
                let largest = faces.map { $0.width * $0.height }.max() ?? 0
                let bar = max(
                    CoreDedupePolicy.companyFaceMinimumArea,
                    SameShot.mainFace * SameShot.mainFace * largest
                )
                return faces.contains { face in
                    face.width * face.height >= bar && !others.contains {
                        hypot(
                            $0.x + $0.width / 2 - face.x - face.width / 2,
                            ($0.y + $0.height / 2 - face.y - face.height / 2) * tall
                        ) <= face.width / 2
                    }
                }
            }
            return leaves(id, other) || leaves(other, id)
        }

        /// Somebody close by who smiles in one of the two and not in the other.
        private func isAnotherFace(_ id: String, _ other: String) -> Bool {
            func mood(_ id: String) -> FaceExpression? {
                guard let signal = desk.signals[id], signal.faceRects.contains(where: {
                    $0.width * $0.height >= closeFace
                }) else { return nil }
                return signal.expression
            }
            guard let one = mood(id), let two = mood(other), one.faces == two.faces
            else { return false }
            return one.smiling != two.smiling || one.laughing != two.laughing
        }

        /// Clips as a post without a still. With nothing between them to rest on, each has
        /// to look as different from the others as two photographs would.
        func film(of pool: [String], beside others: [String], shown: Set<String>) -> [String] {
            choose(
                from: pool.filter { isSomewhere.contains($0) && !shown.contains($0) },
                joining: [], beside: others, shown: shown, asFilm: true
            )
        }

        /// Every time they filmed three things or more in one go, with no pause of more than
        /// half an hour. Takes of one view are one thing, and what the junk probe is sure of, a
        /// film on television or an empty room, is none. Nobody films two things at once:
        /// where the clock says so, it is a copy, or the day everything was saved.
        func happenings() -> [[String]] {
            var goes: [[String]] = [], end = Date.distantPast
            for clip in clips where clip.duration >= shortestClip
                && clip.creationDate >= end && wasFilmedHere(clip.stableID)
                && junk(clip.stableID) < desk.configuration.junkProbeNoCameraJunkThreshold {
                if clip.creationDate.timeIntervalSince(end) > oneThing { goes.append([]) }
                goes[goes.count - 1].append(clip.stableID)
                end = clip.creationDate.addingTimeInterval(clip.duration)
            }
            return goes.filter { go in
                var views: [String] = []
                for id in go where views.count < ofOneThing
                    && views.allSatisfy({ distance(id, $0) >= leastAlike }) { views.append(id) }
                return views.count == ofOneThing
            }
        }

        /// Which of two is taken first. A photograph was looked at whole, and a clip was
        /// judged by one frame of it, so there the junk probe has its say too.
        func isBetter(_ one: String, _ other: String) -> Bool {
            func value(_ id: String) -> Double {
                desk.isClip(id) ? merit(id) : desk.appeal(id)
            }
            let a = value(one), b = value(other)
            return a == b ? one < other : a > b
        }
    }

    /// `gone` are pictures that gave their seat to a better one of their own occasion, and
    /// `repeats` those that the last look took out. No other take of these comes in either.
    /// `inVain` are occasions with a heart that are known to get no post: no place is kept for them.
    static func tellMore(
        selected: inout [Int],
        prepared: inout [PreparedPost],
        descriptors: inout [StoryDescriptor],
        candidateAssetSets: inout [Set<String>],
        candidateRecipes: inout [String],
        assetsByID: [String: AssetRecord],
        assetSubjectKeys: [String: String],
        looseBar: Double?,
        gone: Set<String>,
        repeats: Set<String> = [],
        inVain: Set<String> = [],
        pageLaw: PageLaw,
        context: RankingContext
    ) -> FullerFeed {
        let start = (selected, prepared, descriptors, candidateAssetSets, candidateRecipes, context)
        var outcome = FullerFeed()
        var context = context
        context.sameShot.filmsOfOneSecondAreMany = true
        // Not before everything has been looked at does an occasion get a post that
        // nobody told: the pictures still missing may be the ones that tell it. And a
        // first feed opens when there is enough to choose from, which these are not.
        let isComplete = context.telling != nil && context.evidenceFraction >= 1
            && !context.isFirstChapter
        let posts = context.postsCounted.map(\.orderedAssetIDs)
            + selected.map { prepared[$0].spec.orderedAssetIDs }
        // A library nothing was told of is measured by itself, and the best of it is its feed.
        let yardstick = posts.isEmpty && isComplete && !RuleSwitches.isDisabled("last.neverNothing")
            ? [context.offered.sorted()] : posts
        guard !RuleSwitches.isDisabled("rank.fullerFeed"), !yardstick.isEmpty,
              !context.worthByID.isEmpty, !context.offered.isEmpty
        else { return outcome }
        var left = Leftovers(
            context: context,
            assetsByID: context.hidden.reduce(into: assetsByID) { $0[$1.stableID] = $1 },
            assetSubjectKeys: assetSubjectKeys,
            alike: max(
                looseBar ?? context.configuration.coherenceAttachDistance, leastAlike
            ),
            posts: yardstick, everythingIsKnown: isComplete, repeats: repeats
        )
        let choices = context.feedState.readerChoices
        /// Pictures that are the best take of their moment, and those of them to be told.
        var bestTakes: Set<String> = []
        var pressed: [String] = []
        var kept: [String: String] = [:]
        if isComplete, !RuleSwitches.isDisabled("full.bestTake") {
            let takes = left.pressedFor()
            bestTakes = Set(takes)
            // A page of writing is pressed for as well. It is no post by itself, so it is no
            // moment for the post of its hour either.
            pressed = takes.reduce(into: []) { best, id in
                if !left.isKnown(id, among: Set(best)) { best.append(id) }
            }.filter {
                !PostVerdict.declinesAsUtilitySolo(
                    frame: $0, signals: context.signals, configuration: context.configuration
                )
            }
            kept = left.hear(pressed + (context.feedState.queue + choices.loved.map(\.post)).filter {
                $0.provenance.clusterID.contains(toldLast)
            }.flatMap(\.orderedAssetIDs))
            context = left.context
        }
        let desk = left.desk

        // What the reader hid counts as told: it does not come back in another post, and
        // neither does what looks like it.
        let hidden = Set(choices.hidden.flatMap(\.assetIDs))
        var shown = Set(posts.joined()).union(hidden)
        var told: [String: [String]] = [:]
        for id in shown {
            if let event = context.eventOfAsset[id] { told[event, default: []].append(id) }
        }
        /// Occasions the reader put away, whole or by their pictures.
        let closed = hidden.isEmpty ? [] : occasions(of: hidden, left: left)
        (outcome.left, outcome.closed) = (left, closed)
        /// The same without what was hidden.
        let visible = told.mapValues { $0.filter { !hidden.contains($0) } }
        /// Those that get no post now.
        var shut = closed
        func show(_ ids: [String]) {
            shown.formUnion(ids)
            for id in ids {
                if let event = context.eventOfAsset[id] { told[event, default: []].append(id) }
            }
        }
        func pictures(of event: String, except own: [String] = []) -> [String] {
            (told[event] ?? []).filter { !own.contains($0) }
        }
        var pools: [String: [String]] = [:]
        var pets: [String: [String]] = [:]
        /// Photographs that nothing speaks against, and nothing for them but that they
        /// may have been taken again and again.
        var plain: [String: [String]] = [:]
        var wild: [String: [String]] = [:]
        /// What nobody thinks much of, of an occasion the feed says nothing about.
        var humble: [String: [String]] = [:]
        /// All of their own of such an occasion that say where they were taken.
        var present: [String: [String]] = [:]
        for asset in context.assets
        where context.offered.contains(asset.stableID)
            || context.arrived.contains(asset.stableID) {
            let id = asset.stableID
            guard !shown.contains(id), !gone.contains(id),
                  let event = context.eventOfAsset[id] else { continue }
            let isWelcome = left.isWelcome(id), isPlainFilm = desk.isClip(id) && left.isPlainAndOwn(id)
            guard isWelcome || told[event] == nil && (!desk.isClip(id) || isPlainFilm),
                  left.isFit(asset, beside: visible[event] ?? []),
                  !left.isLikeOne(of: hidden, id), !left.isARepeat(id)
            else { continue }
            if left.wild.contains(id) { wild[event, default: []].append(id) }
            switch (isWelcome, left.isCompanion(id)) {
            case (true, true): pets[event, default: []].append(id)
            case (true, false): pools[event, default: []].append(id)
            case (false, false) where !isPlainFilm: plain[event, default: []].append(id)
            case (false, _): break
            }
            // The animal of the house has seats of its own, and none for a plain picture.
            if !isWelcome, !left.isThePet(id), left.isPlainAndOwn(id) {
                humble[event, default: []].append(id)
            }
            if told[event] == nil, !desk.isClip(id), asset.coordinate != nil,
               !left.hasArrived(id), !left.isThePet(id) {
                present[event, default: []].append(id)
            }
        }
        // Where hardly any picture names its camera, a missing name says nothing.
        let stills = context.assets.filter { $0.mediaType != .video }
        let areSigned = stills.count(where: \.provenance.isWitnessed) * 2 >= stills.count
        /// What was sent or saved is no picture of their own day, whoever is in it. It stands
        /// with others that came the same way, or has a post of its own.
        func isTheirs(_ id: String) -> Bool {
            areSigned ? !left.hasArrived(id) : !left.isOffAPage(id)
        }
        // What was only filmed is asked other questions, further down, and a picture that somebody
        // sent makes no day of it.
        humble = humble.filter { event, pool in
            (pool + (pools[event] ?? [])).contains {
                !desk.isClip($0) && isTheirs($0) && !left.isFromElsewhere($0)
            }
        }

        /// All of the animals of this library that may be shown and are not.
        let animals = pets.values.flatMap(\.self)
        /// The same, by the occasion they belong to.
        let animalsOfTheDay = pets

        /// The post with these pictures too, in the order they were taken, behind the
        /// picture it opens on.
        func grown(_ spec: PostSpec, by more: [String]) -> PostSpec {
            FeedRanker.grown(spec, by: more, assetsByID: desk.assetsByID, context: context)
        }
        /// The pictures a grown post had before.
        var founders: [Int: [String]] = [:]
        func grow(_ index: Int, by more: [String]) {
            let own = founders[index] ?? prepared[index].spec.orderedAssetIDs
            if founders[index] == nil { outcome.grown += 1 }
            founders[index] = own
            prepared[index].spec = grown(prepared[index].spec, by: more)
            prepared[index].candidate.archetype = prepared[index].spec.archetype
            show(more)
            outcome.clips += more.count(where: desk.isClip)
            outcome.stills += more.count { !desk.isClip($0) }
            reseat(
                prepared[index].spec.orderedAssetIDs, at: index,
                prepared: &prepared, descriptors: &descriptors,
                candidateAssetSets: &candidateAssetSets,
                candidateRecipes: &candidateRecipes,
                assetsByID: assetsByID, context: context, founders: own
            )
        }

        var tellings: [String: Int] = [:]
        for post in posts {
            for event in Set(post.compactMap { context.eventOfAsset[$0] }) {
                tellings[event, default: 0] += 1
            }
        }
        /// A page of what a season left over is about no occasion, unless all of it is of one,
        /// and neither is a collection.
        func isOfOneOccasion(_ spec: PostSpec) -> Bool {
            let cluster = spec.provenance.clusterID
            return spec.archetype != .thenAndNow
                && RankingPolicy.occasionScaleLenses.contains(spec.provenance.lens)
                && !["subject:", "-kind", gathered].contains(where: cluster.contains)
                && (!cluster.contains("residue")
                    || Set(spec.orderedAssetIDs.map { context.eventOfAsset[$0] ?? $0 }).count == 1)
        }
        /// The same for one that stays: a post that mostly repeats what was hidden goes in the
        /// end, and nothing it takes in may save it.
        func tellsADay(_ spec: PostSpec) -> Bool {
            isOfOneOccasion(spec) && !choices.mostlyRepeatsAHiddenStory(spec.orderedAssetIDs)
        }
        let never = Set(choices.hidden.filter { !$0.isStory }.flatMap(\.assetIDs))
        /// What they loved comes back, and not with it what they hid: no such picture, no other
        /// take of one, and nothing that looks like one they never want to see.
        func isPutAway(_ id: String, _ left: Leftovers) -> Bool {
            left.isPutAway(id, hidden: hidden, never: never)
        }
        /// The posts that tell an occasion and may take in more of it. More of a page that is
        /// about none is only a longer page.
        var hosts: [String: [Int]] = [:]
        for index in selected {
            let spec = prepared[index].spec
            // A post with a heart stays the one that was given it, with what it had taken
            // in by then.
            if let loved = choices.loved.first(where: { $0.post.tellsTheSameStory(as: spec) }) {
                let before = loved.post.orderedAssetIDs
                let more = before.filter {
                    !shown.contains($0) && (context.offered.contains($0)
                        || context.arrived.contains($0) || kept[$0] != nil)
                        && !isPutAway($0, left)
                }
                if !more.isEmpty, Set(spec.orderedAssetIDs).isSubset(of: before) {
                    grow(index, by: more)
                }
                continue
            }
            guard tellsADay(spec) else { continue }
            for event in Set(spec.orderedAssetIDs.compactMap { context.eventOfAsset[$0] }) {
                hosts[event, default: []].append(index)
            }
        }

        let judge = PostVerdict.Context(
            signals: context.measured, assets: context.assets,
            faceAreaBar: context.faceAreaBar, worthByID: context.worthByID
        )
        /// A feed has an end, and life goes on behind it.
        let free = context.configuration.maximumFeedPosts - posts.count
        let most = max(free, context.postsBehindAFullFeed - selected.count)
        let since = most > free ? context.photographedSince() : []
        var new: [(index: Int, value: Double)] = []
        /// The occasions of which nothing is told yet and somebody loved something. Their turn
        /// comes last, and a feed that is nearly full keeps a place for each.
        var promised: Set<String> = context.heartsAreNotes || RuleSwitches.isDisabled("heart.keepsItsPlace")
            ? [] : Set(context.assets.lazy.filter { $0.isFavorite }.compactMap {
                context.eventOfAsset[$0.stableID] ?? context.loved[$0.stableID]
            }.filter { told[$0] == nil && !shut.contains($0) && !inVain.contains($0) })
        /// Somebody went without because of those places.
        var wasTurnedAway = false
        func hasRoom(for ids: [String]) -> Bool {
            if new.count + (ids.contains(where: left.isLoved) ? 0 : promised.count) < free
                || new.count < most && !since.isDisjoint(with: ids) { return true }
            wasTurnedAway = wasTurnedAway || new.count < free
            return false
        }
        /// Which hearts make no post is only known at the end. When places are still free then
        /// that others wanted, all of this is told once more without keeping them. A heart that
        /// nobody has looked at yet, because it lies in iCloud, can still be told.
        func withoutPlacesInVain() -> FullerFeed? {
            guard wasTurnedAway, new.count < free else { return nil }
            let givenBack = promised.subtracting(context.assets.lazy.filter {
                $0.isFavorite && context.signals[$0.stableID] == nil
            }.compactMap { context.eventOfAsset[$0.stableID] ?? context.loved[$0.stableID] })
            guard !givenBack.isEmpty else { return nil }
            (selected, prepared, descriptors, candidateAssetSets, candidateRecipes, _) = start
            return tellMore(
                selected: &selected, prepared: &prepared, descriptors: &descriptors,
                candidateAssetSets: &candidateAssetSets, candidateRecipes: &candidateRecipes,
                assetsByID: assetsByID, assetSubjectKeys: assetSubjectKeys, looseBar: looseBar,
                gone: gone, repeats: repeats, inVain: inVain.union(givenBack), pageLaw: pageLaw,
                context: start.5
            )
        }
        /// The new posts of an occasion.
        var born: [String: [Int]] = [:]
        /// Those of `pressed` whose turn has come.
        var asked: Set<String> = []
        /// What a feed that would be empty tells.
        var best: Set<String> = []
        /// Generation knows the take that was kept. Its post shows the better one.
        func post(_ event: String, _ ids: [String]) -> PreparedPost? {
            guard ids.count == 1, let known = kept[ids[0]], let asset = assetsByID[ids[0]]
            else { return context.telling?(event, ids) }
            guard var post = context.telling?(event, [known]) else { return nil }
            post.spec.cropRects[ids[0]] = CropPlanner.resolvedRect(from: CropPlanner.hint(
                for: asset, signal: context.signals[ids[0]],
                frame: PostCandidateGenerator.frameKind(for: post.spec.archetype)
            ))
            FeedRanker.show(ids, in: &post, assetsByID: assetsByID, context: context)
            return post
        }
        /// Makes a post of these, the best of them first and the others as they came.
        func tell(_ event: String, _ whole: [String]) {
            let isAsked = whole.count == 1 && asked.contains(whole[0])
            let isCaredFor = isAsked || whole.count == 1 && left.isCaredFor(whole[0])
            guard hasRoom(for: whole), !shut.contains(event),
                  isCaredFor || left.hasAReason(whole), !left.areNobodysDay(whole)
            else { return }
            let stills = whole.filter { !desk.isClip($0) }
            let openers = isCaredFor || stills.isEmpty ? whole : stills.filter(left.isStrong)
            guard let opener = openingFrame(of: openers, desk: desk),
                  let post = post(event, [opener] + whole.filter { $0 != opener }.sorted {
                      left.date($0) == left.date($1) ? $0 < $1 : left.date($0) < left.date($1)
                  })
            else { return }
            switch PostVerdict.assess(
                post: post, signals: context.signals, context: judge,
                configuration: context.configuration
            ) {
            case .publish, .decline(check: "singleMomentPost"),
                 .trim(dropping: _, check: "singleMomentPost"):
                add(post, to: event)
            case .decline(check: "acquiredSolo") where best.contains(whole[0]),
                 .decline(check: "namelessSolo") where best.contains(whole[0]):
                add(post, to: event)
            // That nothing in it has a name says little where somebody pressed again.
            case .decline(check: "namelessSolo") where isAsked: add(post, to: event)
            // The judge wants a face close by. Friends send each other from head to foot.
            case .decline(check: "acquiredSolo") where left.isFromAFriend(whole[0]):
                add(post, to: event)
            case .decline where left.werePicked: add(post, to: event)
            case .decline: return
            case .trim(let dropping, _):
                // What is left is another post, and has to be one by itself.
                let kept = whole.filter { !dropping.contains($0) }
                if kept.count > 1, kept.count < whole.count { tell(event, kept) }
            }
        }
        func add(_ post: PreparedPost, to event: String) {
            let ids = post.spec.orderedAssetIDs
            show(ids)
            promised.remove(event)
            born[event, default: []].append(prepared.count)
            tellings[event, default: 0] += 1
            new.append((prepared.count, left.best(of: ids)))
            prepared.append(post)
            descriptors.append(storyDescriptor(
                assetIDs: ids, lens: post.candidate.lens,
                assetsByID: assetsByID, signals: context.signals
            ))
            candidateAssetSets.append(Set(ids))
            candidateRecipes.append(recipeSignature(ids))
        }
        if isComplete {
            // A post that was told here once and was given a heart is that post again. One that
            // was gathered is so once each of its pictures has a seat.
            let given = choices.loved.map(\.post).flatMap { loved -> [[String]] in
                loved.provenance.clusterID.hasPrefix(gathered) ? loved.orderedAssetIDs.map { [$0] }
                    : loved.provenance.clusterID.contains(toldLast) ? [loved.orderedAssetIDs] : []
            }
            for ids in given where new.count < free && ids.allSatisfy({
                (context.offered.contains($0) || kept[$0] != nil) && !shown.contains($0)
                    && !isPutAway($0, left)
            }) {
                if let event = context.eventOfAsset[ids[0]], let post = post(event, ids) {
                    add(post, to: event)
                }
            }
            tellStretches(of: pools, told: told)
        }
        func tellStretches(of pools: [String: [String]], told: [String: [String]]) {
            for (event, pool) in stretches(of: pools, left: left, told: told)
            where tellings[event] ?? 0 < tellingsOfAnOccasion {
                var whole = left.choose(
                    from: pool, joining: [], beside: pictures(of: event), shown: shown
                )
                if whole.allSatisfy(desk.isClip) {
                    whole = left.film(of: pool, beside: pictures(of: event), shown: shown)
                }
                // The clock of what was sent says when that was, so the evening it shows
                // can be told already.
                if whole.allSatisfy(left.isFromElsewhere) {
                    whole.removeAll { left.isKnown($0, among: shown) }
                }
                if isWorthTelling(whole, left: left) { tell(event, whole) }
            }
        }

        var reach = isComplete ? TimeInterval.infinity : 2 * oneThing
        /// Posts take in more of their own occasion. Each picture goes to the telling it
        /// was taken in the middle of, as long as that one has room. What a new post left
        /// over it left for a reason, and no other post is about it, unless both are about
        /// one show.
        func takeIn(_ isWanted: (String) -> Bool, ofAShow: Bool = false, whatMoves: Bool = false) {
            var joining: [Int: [String]] = [:]
            for (event, pool) in pools {
                let homes = (hosts[event] ?? []).filter {
                    let spec = prepared[$0].spec
                    return spec.orderedAssetIDs.count < fullPost
                        && (!ofAShow || spec.orderedAssetIDs.contains(where: left.isOfAShow))
                }
                for id in pool where !homes.isEmpty && !shown.contains(id) && isWanted(id) {
                    func away(_ index: Int) -> TimeInterval {
                        prepared[index].spec.orderedAssetIDs.map {
                            abs(left.date($0).timeIntervalSince(left.date(id)))
                        }.min() ?? .infinity
                    }
                    // What only joins its own hour needs a home that shows it.
                    let isBound = desk.assetsByID[id].map(left.isFit) != true
                    var home: (index: Int, away: TimeInterval)?
                    for host in homes {
                        let away = away(host)
                        if away < home?.away ?? (isBound ? 2 * oneThing : reach) {
                            home = (host, away)
                        }
                    }
                    guard let home,
                          ofAShow || !(born[event] ?? []).contains(where: { away($0) < home.away })
                    else { continue }
                    joining[home.index, default: []].append(id)
                }
            }
            for index in selected {
                guard let pool = joining[index] else { continue }
                let own = prepared[index].spec.orderedAssetIDs
                let events = Set(own.compactMap { context.eventOfAsset[$0] })
                var more = left.choose(
                    from: pool, joining: own,
                    beside: events.flatMap { pictures(of: $0, except: own) }, shown: shown,
                    whatMoves: whatMoves
                )
                let before = room(prepared[index].spec)
                while !more.isEmpty,
                      room(grown(prepared[index].spec, by: more)) - before
                          < roomOfItsOwn * Double(more.count) {
                    more.removeLast()
                }
                if !more.isEmpty { grow(index, by: more) }
            }
        }
        func room(_ spec: PostSpec) -> Double {
            pageLaw.pages(of: spec).reduce(0) { $0 + $1.composition.fill }
        }
        takeIn { left.isStrong($0) || left.isWorthWatching.contains($0) || left.isLoved($0) }

        // The clips of a show that no post has room for are a post of their own, or go
        // to another telling of the show.
        if isComplete {
            for (event, pool) in pools.sorted(by: { $0.key < $1.key })
            where tellings[event] ?? 0 < tellingsOfAnOccasion {
                let film = left.film(of: pool, beside: pictures(of: event), shown: shown)
                if film.count >= ofOneThing { tell(event, film) }
            }
        }
        takeIn({ left.isOn.contains($0) }, ofAShow: true)

        // Of an occasion that has one picture to stop for, that one is enough, as long
        // as the feed stays one of stories and has not shown the scene before.
        var seats = 0
        /// The weakest of those that got a seat.
        var lastSeated: String?
        if isComplete, new.count < most {
            let feed = context.postsCounted + (selected + new.map(\.index)).map { prepared[$0].spec }
            let lone = Double(feed.count { $0.orderedAssetIDs.count == 1 })
            let before = Double(max(1, feed.count - new.count))
            let share = max(singles, lone / before)
            seats = max(shortFeed - feed.count, share < 1
                ? Int((share * Double(feed.count) - lone) / (1 - share)) : .max)
            let candidates = pools.merging(plain, uniquingKeysWith: +).flatMap { event, pool in
                told[event] != nil ? [] : pool.filter {
                    left.carriesAPost($0) || left.isCaredFor($0)
                }.map { (event: event, id: $0) }
            }.sorted { left.isBetter($0.id, $1.id) }
            for (event, id) in candidates
            where seats > 0 && told[event] == nil && hasRoom(for: [id])
                && !left.isKnown(id, among: shown) {
                let count = new.count
                tell(event, [id])
                seats -= new.count - count
                if new.count > count { lastSeated = id }
            }
        }

        // The animal of the house is photographed every week, each picture a good one and
        // most of them the same one. Its posts begin with what looks least like the
        // pictures of it that the feed shows.
        let ahead = new.count
        if isComplete, !pets.isEmpty {
            let feed = context.postsCounted + (selected + new.map(\.index)).map { prepared[$0].spec }
            var seats = feed.count / postsPerPet - feed.count(where: left.isAboutCompanion)
            /// Those of the animal of the house. What is wild takes none of them, whenever
            /// it was told.
            var own = feed.count / postsPerPet - feed.count(where: left.isAboutThePet)
            pets = pets.filter { told[$0.key] == nil }
            var known: [String] = []
            /// How far each picture that is left is from the nearest one known.
            var nearest: [String: Double] = [:]
            func know(_ ids: [String]) {
                known += ids
                for id in pets.values.joined() {
                    nearest[id] = ids.reduce(nearest[id] ?? 2) { min($0, left.between(id, $1).look) }
                }
            }
            if own > 0 { know(shown.filter(left.isCompanion)) }
            while own > 0 {
                if seats <= 0 {
                    pets = pets.mapValues { $0.filter { !left.wild.contains($0) } }
                }
                var next: (event: String, news: Double)?
                for (event, pool) in pets.sorted(by: { $0.key < $1.key }) {
                    let news = pool.map { (nearest[$0] ?? 2) + 0.5 * desk.appeal($0) }.max() ?? 0
                    if news > next?.news ?? 0 { next = (event, news) }
                }
                guard let next, let pool = pets.removeValue(forKey: next.event) else { break }
                let whole = left.choose(
                    from: pool, joining: [], beside: known, shown: shown
                )
                let count = new.count
                tell(next.event, whole)
                for post in new[count...] {
                    seats -= 1
                    if left.isAboutThePet(prepared[post.index].spec) { own -= 1 }
                    know(prepared[post.index].spec.orderedAssetIDs.filter(left.isCompanion))
                }
            }
        }
        seats -= new.count - ahead
        /// More of its own minute for a post that has hardly anything, or only another moment.
        func company(for spec: PostSpec, in shot: SameShot.Context? = nil) -> [String] {
            guard spec.orderedAssetIDs.count < ofOneThing, spec.archetype != .thenAndNow,
                  !choices.loved.contains(where: { $0.post.tellsTheSameStory(as: spec) }),
                  !choices.mostlyRepeatsAHiddenStory(spec.orderedAssetIDs)
            else { return [] }
            guard let shot else { return left.company(for: spec.orderedAssetIDs, shown: shown, hidden: hidden) }
            defer { context = left.context }
            return left.anotherMoment(of: spec.orderedAssetIDs, shown: shown, hidden: hidden, in: shot).map { [$0] } ?? []
        }
        /// The best take of a moment is shown alone: the same flowers from a step further
        /// back are no company.
        func isABestTake(_ spec: PostSpec) -> Bool {
            spec.orderedAssetIDs.count == 1 && bestTakes.contains(spec.orderedAssetIDs[0])
        }
        // The posts at the top were made before the rest had been looked at.
        for spec in context.feedState.queue where isComplete && !isABestTake(spec) {
            let more = company(for: spec)
            guard !more.isEmpty else { continue }
            show(more)
            outcome.rejoined.append(
                grown(spec, by: more).restated(with: more.compactMap { assetsByID[$0] })
            )
        }
        func accompany(_ posts: [Int]) {
            for index in posts {
                let more = company(for: prepared[index].spec)
                guard !more.isEmpty else { continue }
                grow(index, by: more)
                outcome.joined += 1
            }
        }
        accompany(selected + new.map(\.index))
        outcome.joined += outcome.rejoined.count
        outcome.told = new.sorted {
            $0.value == $1.value ? $0.index < $1.index : $0.value > $1.value
        }.map(\.index)
        weave(
            outcome.told, into: &selected,
            prepared: prepared, assetsByID: assetsByID, context: context,
            isAboutCompanion: left.isAboutCompanion
        )
        if isComplete {
            // Behind all of that, so that none of it moves: moments by their best take, and what
            // is wild. Each joins the post of its hour, or is told where nothing of that hour is.
            let before = new.count
            let lengths = prepared.map(\.spec.orderedAssetIDs.count)
            asked = Set(pressed.filter { id in
                assetsByID[id].map(left.isFit) == true && !gone.contains(kept[id] ?? id)
                    && !left.isThePet(id)
                    && !left.isKnown(id, among: shown) && !left.isARepeat(id)
            })
            for id in asked { wild[context.eventOfAsset[id] ?? "", default: []].append(id) }
            let (everyPool, everyReach) = (pools, reach)
            (pools, reach) = (wild, 2 * oneThing)
            takeIn { asked.contains($0) || left.isStrong($0) }
            let candidates = pools.flatMap { event, pool in Set(pool).map { (event: event, id: $0) } }
                .filter { asked.contains($0.id) || left.carriesAPost($0.id) }
                .sorted { left.isBetter($0.id, $1.id) }
            for (event, id) in candidates where told[event] == nil && !left.isKnown(id, among: shown)
                && shown.allSatisfy({ abs(left.date($0).timeIntervalSince(left.date(id))) > reach }) {
                let isFree = asked.contains(id) && !RuleSwitches.isDisabled("full.takesNeedNoSeat")
                let count = new.count
                if isFree || seats > 0 { tell(event, [id]) }
                if !isFree { seats -= new.count - count }
            }
            // Now, or the next run would find it and change a post that somebody has seen.
            accompany(prepared.indices.filter {
                let spec = prepared[$0].spec
                return $0 >= lengths.count
                    ? !isABestTake(spec) : spec.orderedAssetIDs.count > lengths[$0]
            })
            outcome.told += new[before...]
                .sorted { ($1.value, $0.index) < ($0.value, $1.index) }.map(\.index)
            weave(
                Array(outcome.told.suffix(new.count - before)), into: &selected,
                prepared: prepared, assetsByID: assetsByID, context: context,
                isAboutCompanion: left.isAboutCompanion
            )
            (pools, reach) = (everyPool, everyReach)
        }

        // From here on everything has its pictures and its place, so what comes in now
        // moves nothing and takes nobody's seat. What was told as often as one occasion
        // may be shows enough of itself.
        if !RuleSwitches.isDisabled("full.filmIsNoRepeat") {
            takeIn({ id in
                desk.isClip(id) && left.wasFilmedHere(id)
                    && (left.isWorthWatching.contains(id) || left.merit(id) >= left.fair)
                    && context.eventOfAsset[id].flatMap { tellings[$0] } ?? 0 < tellingsOfAnOccasion
            }, whatMoves: true)
        }
        // What a day was photographed for joins the post of that day next to it in time.
        if isComplete, !RuleSwitches.isDisabled("full.pressedForLongest") {
            let sittings = left.sittings()
            for (event, pool) in pools.sorted(by: { $0.key < $1.key }) where told[event] != nil {
                var more = left.pressedForLongest(
                    in: pool, beside: pictures(of: event), shown: shown, sittings: sittings
                )
                guard let first = more.first else { continue }
                func away(_ index: Int) -> TimeInterval {
                    prepared[index].spec.orderedAssetIDs.map {
                        abs(left.date($0).timeIntervalSince(left.date(first)))
                    }.min() ?? .infinity
                }
                let homes = ((hosts[event] ?? []) + (born[event] ?? [])).filter {
                    prepared[$0].spec.orderedAssetIDs.count < fullPost
                }
                guard let home = homes.min(by: { (away($0), $0) < (away($1), $1) }) else { continue }
                let spec = prepared[home].spec
                more = Array(more.prefix(fullPost - spec.orderedAssetIDs.count))
                while !more.isEmpty, room(grown(spec, by: more)) - room(spec)
                    < roomOfItsOwn * Double(more.count) { more.removeLast() }
                if !more.isEmpty { grow(home, by: more) }
            }
        }

        /// An occasion nobody told, by several of their own plain photographs. None of them
        /// is much alone, and together they tell a day.
        func tellPlainDays() -> [(index: Int, value: Double)] {
            guard isComplete, !RuleSwitches.isDisabled("full.plainDays") else { return [] }
            let before = new.count
            let days = pools.merging(humble, uniquingKeysWith: +)
                .filter { humble[$0.key] != nil && told[$0.key] == nil }
            for (event, pool) in stretches(of: days, left: left, told: told) {
                let whole = left.choose(from: pool, joining: [], beside: [], shown: shown)
                if isWorthTelling(whole, left: left) { tell(event, whole) }
            }
            accompany(new[before...].map(\.index))
            defer { new.removeSubrange(before...) }
            return Array(new[before...])
        }
        // Made before the films, or one clip takes the day its photographs would have told.
        // They get their seats and places behind them, so that a film loses neither.
        let plainFirst = !RuleSwitches.isDisabled("full.plainDaysFirst")
        let known = (shown: shown, told: told)
        var plainDays = plainFirst ? tellPlainDays() : []
        var ofPlainDays = shown.subtracting(known.shown)

        /// How many more posts may open on a clip because nobody told their occasion.
        func filmSeats() -> Int {
            let feed = context.postsCounted + selected.map { prepared[$0].spec }
            let films = feed.count {
                $0.provenance.clusterID.contains(toldLast)
                    && $0.orderedAssetIDs.first.map(desk.isClip) == true
            }
            return max(shortFeed - feed.count, feed.count / postsPerFilm - films)
        }
        /// An occasion somebody only filmed is a post about its best clip, with a count of
        /// its own beside the single photographs.
        func tellWhatWasOnlyFilmed() -> [Int] {
            guard isComplete, !RuleSwitches.isDisabled("full.filmAlone") else { return [] }
            var seats = filmSeats()
            let before = new.count
            let clips = pools.flatMap { event, pool in
                told[event] != nil ? [] : pool.filter(left.carriesAFilmPost).map { (event: event, id: $0) }
            }.sorted { left.isBetter($0.id, $1.id) }
            for (event, id) in clips
            where seats > 0 && told[event] == nil
                && !left.isKnown(id, among: shown.subtracting(ofPlainDays)) {
                let count = new.count
                tell(event, [id])
                seats -= new.count - count
            }
            let born = new[before...].map(\.index)
            for index in born {
                let more = company(for: prepared[index].spec)
                if !more.isEmpty { grow(index, by: more) }
            }
            return born
        }
        let behind = new.count
        var films = tellWhatWasOnlyFilmed()
        if !plainFirst { plainDays = tellPlainDays() }
        func seatPlainDays() {
            for day in plainDays where hasRoom(for: prepared[day.index].spec.orderedAssetIDs) {
                new.append(day)
            }
        }
        seatPlainDays()
        // Where the feed is full, a day that finds no seat keeps no film away from its own.
        while plainFirst, new.count < behind + films.count + plainDays.count {
            plainDays = Array(new[(behind + films.count)...])
            new.removeSubrange(behind...)
            (shown, told) = known
            plainDays.forEach { show(prepared[$0.index].spec.orderedAssetIDs) }
            ofPlainDays = shown.subtracting(known.shown)
            films = tellWhatWasOnlyFilmed()
            seatPlainDays()
        }
        weave(
            films, into: &selected,
            prepared: prepared, assetsByID: assetsByID, context: context,
            isAboutCompanion: left.isAboutCompanion
        )
        outcome.told += films

        // Last of all, and moving nothing.
        let last = new[(behind + films.count)...]
            .sorted { ($1.value, $0.index) < ($0.value, $1.index) }.map(\.index)
        weave(
            last, into: &selected,
            prepared: prepared, assetsByID: assetsByID, context: context,
            isAboutCompanion: left.isAboutCompanion
        )
        outcome.told += last

        // A picture in a collection tells itself and not its day: the dog on the sofa is not
        // the birthday that was that afternoon. What else such a day holds is told like that
        // of any other, behind everything, so that nothing moves for it. One picture needs a seat
        // that is free, or to be better than one that got a seat.
        if isComplete, !RuleSwitches.isDisabled("last.collectionTellsItself") {
            func isCollection(_ spec: PostSpec) -> Bool {
                left.subject(collectedIn: spec) != nil
                    || spec.provenance.clusterID.contains("residue") && !isOfOneOccasion(spec)
            }
            // Whoever put a collection away has not put its days away, and neither has who put
            // away a year of flowers.
            let away = Set(choices.hidden.filter {
                !isCollection($0.post) && !$0.post.provenance.clusterID.hasPrefix("gathered:")
            }.flatMap(\.assetIDs))
            let collectedAway = hidden.subtracting(away)
            shut = occasions(of: away, left: left)
            let collected = Set((context.feedState.queue + selected.map { prepared[$0].spec })
                .filter(isCollection).flatMap(\.orderedAssetIDs)).subtracting(hidden).union(collectedAway)
            let days = Set(collected.compactMap { context.eventOfAsset[$0] }).union(closed.subtracting(shut))
            // Its own subject went with it: on those days nothing more of that is told.
            let putAway = Dictionary(grouping: choices.hidden.map(\.post), by: left.subject(collectedIn:))
                .compactMap { subject, posts in subject.map {
                    (name: $0, days: occasions(of: Set(posts.flatMap(\.orderedAssetIDs)), left: left))
                } }
            func wentWithIt(_ id: String) -> Bool {
                putAway.contains {
                    $0.days.contains(context.eventOfAsset[id] ?? "") && RecurringSubjectBudget.mayJoin(
                        id, clusterID: $0.name, assetSubjectKeys: assetSubjectKeys, signals: context.signals
                    )
                }
            }
            func isUntold(_ event: String) -> Bool { collected.isSuperset(of: told[event] ?? []) }
            let open = pools.filter { days.contains($0.key) }
                .mapValues { $0.filter { !shown.contains($0) && !wentWithIt($0) } }.filter { !$0.value.isEmpty }
            let before = new.count
            tellStretches(of: open, told: told.mapValues { $0.filter { !collected.contains($0) } }
                .filter { !$0.value.isEmpty })
            for (event, id) in open.flatMap({ event, pool in pool.map { (event: event, id: $0) } })
                .filter({ left.carriesAPost($0.id) }).sorted(by: { left.isBetter($0.id, $1.id) })
            where (seats > 0 || lastSeated.map { left.isBetter(id, $0) } ?? false)
                && isUntold(event) && !left.isKnown(id, among: shown) {
                let count = new.count
                tell(event, [id])
                seats -= new.count - count
            }
            let born = new[before...].map(\.index)
            for index in born {
                let more = company(for: prepared[index].spec).filter { !wentWithIt($0) }
                if !more.isEmpty { grow(index, by: more) }
            }
            weave(
                born, into: &selected,
                prepared: prepared, assetsByID: assetsByID, context: context,
                isAboutCompanion: left.isAboutCompanion
            )
            outcome.told += born
        }

        /// The feed when what is alone here has been told with its day or its kind, after this.
        func inTheEnd() -> (selected: [Int], prepared: [PreparedPost]) {
            var (staying, posts, stories) = (selected, prepared, descriptors)
            var (sets, recipes) = (candidateAssetSets, candidateRecipes)
            _ = tellTogether(
                selected: &staying, prepared: &posts, descriptors: &stories,
                candidateAssetSets: &sets, candidateRecipes: &recipes,
                assetsByID: assetsByID, pageLaw: pageLaw, context: context
            )
            // A journey counts as the posts it is made of: whoever travels a lot would have
            // fewer of their dog otherwise.
            _ = gather(
                selected: &staying, prepared: &posts, assetsByID: assetsByID, context: context,
                withJourneys: false
            )
            return (staying, posts)
        }

        // The animal of the house by season, between all the others.
        if isComplete, !context.isStoryByStory, !RuleSwitches.isDisabled("last.petBySeason") {
            let up = context.feedState.queue
            let born = seasons(
                of: animals.filter {
                    !shown.contains($0) && !left.wild.contains($0) && !left.isFromElsewhere($0)
                        && !closed.contains(context.eventOfAsset[$0] ?? "")
                },
                beside: shown.filter(left.isCompanion),
                feed: up + selected.map { prepared[$0].spec }, left: left
            ).compactMap { name, pictures -> PreparedPost? in
                guard var post = post(context.eventOfAsset[pictures[0]] ?? "", pictures),
                      case .publish = PostVerdict.assess(
                          post: post, signals: context.signals, context: judge,
                          configuration: context.configuration
                      ) else { return nil }
                // It is about no occasion, so no later step may look for one in it.
                (post.spec.provenance.clusterID, post.spec.provenance.eventIDs) = (name, nil)
                (post.candidate.clusterID, post.candidate.eventIDs) = (name, nil)
                return post
            }
            if !born.isEmpty {
                // Some pictures that are alone are about to join another post, of their day or of
                // their kind. Without them two posts are closer to each other than they look here.
                let (staying, posts) = inTheEnd()
                // The best of them comes first.
                for (post, place) in zip(born, placesForTheAnimal(
                    born.count, in: up + staying.map { posts[$0].spec }, behind: up.count, left: left
                )) where hasRoom(for: post.spec.orderedAssetIDs) {
                    let next = staying.dropFirst(place - up.count).first
                    selected.insert(prepared.count, at: next.flatMap(selected.firstIndex) ?? selected.endIndex)
                    outcome.told.append(prepared.count)
                    add(post, to: context.eventOfAsset[post.spec.orderedAssetIDs[0]] ?? "")
                }
            }
        }

        outcome.arranged = outcome.grown + outcome.told.count

        // A day at a large ground, such as a zoo, that nothing else tells. What is worth
        // seeing there is often far away. Whoever looks at one picture sees no reason to
        // stop for it, and the junk probe takes it for something off a television.
        // That they were there is known, and it is the reason. One ground has three days
        // told in all, or one post in forty, those with the most to show.
        if isComplete, !RuleSwitches.isDisabled("full.dayOut"), let places = context.placeNamer {
            let before = new.count
            let most = max(tellingsOfAnOccasion, selected.count / shortFeed)
            var days: [String: Int] = [:]
            for index in selected {
                guard let inputs = prepared[index].spec.captionInputs,
                      let place = TimePlaceCaption.placeName(inputs: inputs) else { continue }
                days[place, default: 0] += 1
            }
            for (event, pool) in present.sorted(by: {
                $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count
            }) where told[event] == nil && !shut.contains(event)
                && pool.count >= leastOfADayOut && hasRoom(for: pool) {
                let whole = Array(
                    left.choose(from: pool, joining: [], beside: [], shown: shown).prefix(picturesOfADayOut)
                )
                guard whole.count > 1,
                      let ground = places.dayOut(whole.compactMap { assetsByID[$0] }),
                      days[ground, default: 0] < most,
                      let opener = openingFrame(of: whole, desk: desk),
                      let post = post(event, [opener] + whole.filter { $0 != opener }.sorted {
                          left.date($0) == left.date($1) ? $0 < $1 : left.date($0) < left.date($1)
                      }),
                      case .publish = PostVerdict.assess(
                          post: post, signals: context.signals, context: judge,
                          configuration: context.configuration
                      )
                else { continue }
                days[ground, default: 0] += 1
                add(post, to: event)
            }
            let born = new[before...].map(\.index)
            weave(
                born, into: &selected,
                prepared: prepared, assetsByID: assetsByID, context: context,
                isAboutCompanion: left.isAboutCompanion
            )
            outcome.told += born
        }

        // Counted before the hearts come, which take no seat from anything.
        let seatsForAnEvening = filmSeats()

        // Behind everything else comes what somebody gave a heart in Photos and no post
        // shows. It joins the post of its hour or is one, and because it comes last, every
        // other post stays what and where it is.
        //
        // A heart in the app is one for every picture of its post. A feed that is made anew
        // may tell that day another way, with other takes, and still shows all of them.
        let chosen: [String: [String]] = !isComplete || context.feedIsFinished
                || RuleSwitches.isDisabled("heart.keepsItsPictures") ? [:]
            : choices.loved.map(\.post).filter(tellsADay).map(\.orderedAssetIDs)
                .reduce(into: [:]) { posts, ids in
                    for id in ids where posts[id].map({ $0.count < ids.count }) ?? true {
                        posts[id] = ids
                    }
                }
        // Told in one post with what they hid, such a day goes in the end. It goes now, and what
        // they loved of it is told again.
        let days = Set(chosen.keys.compactMap { context.eventOfAsset[$0] })
        let leaving = selected.filter { index in
            let ids = prepared[index].spec.orderedAssetIDs
            return choices.mostlyRepeatsAHiddenStory(ids)
                && ids.contains { context.eventOfAsset[$0].map(days.contains) ?? false }
        }
        selected.removeAll(where: leaving.contains)
        shown.subtract(
            Set(leaving.flatMap { prepared[$0].spec.orderedAssetIDs }).subtracting(hidden)
        )
        /// At the very end what is still alone gets the other moment of its minute.
        func addAnotherMoment() {
            guard isComplete, !RuleSwitches.isDisabled("full.anotherMoment") else { return }
            var shot = context.sameShot
            shot.learn(shot.lostPlates)
            // A finished feed stays as its reader knows it.
            for old in context.feedState.queue where !context.feedIsFinished {
                let at = outcome.rejoined.firstIndex { $0.id == old.id }
                let spec = at.map { outcome.rejoined[$0] } ?? old, more = company(for: spec, in: shot)
                guard !more.isEmpty else { continue }
                show(more)
                let post = grown(spec, by: more).restated(with: more.compactMap { assetsByID[$0] })
                if let at { outcome.rejoined[at] = post } else { outcome.rejoined.append(post) }
                outcome.joined += 1
            }
            // One that is about to be told with its day or its month would stay out of it.
            lazy var end = inTheEnd()
            for index in selected {
                let spec = prepared[index].spec, more = company(for: spec, in: shot)
                guard !more.isEmpty, end.selected.contains(index),
                      end.prepared[index].spec.orderedAssetIDs == spec.orderedAssetIDs else { continue }
                grow(index, by: more)
                outcome.joined += 1
            }
        }
        let hearts = !isComplete || RuleSwitches.isDisabled("heart.opensWalls")
            ? [] : context.assets.filter {
                let id = $0.stableID, isChosen = chosen[id] != nil
                return ($0.isFavorite || isChosen) && !shown.contains(id)
                    && (context.offered.contains(id) || context.arrived.contains(id)
                        || context.loved[id] != nil || isChosen && context.takes.contains(id))
            }
        /// Whoever films three things in one go was somewhere, also where a look at single
        /// frames finds each of them plain. When the feed shows nothing of that hour, the best of
        /// them only have to be better than its weakest picture. This comes behind the hearts:
        /// what somebody loved has a post of its own, and joins none of these.
        func tellHappenings() {
            guard isComplete, !RuleSwitches.isDisabled("full.happening") else { return }
            let before = new.count
            let goes = left.happenings().map { go in
                (hours: (left.date(go[0]) - 2 * oneThing)...(left.date(go[go.count - 1]) + 2 * oneThing),
                 clips: go.filter { id in
                     context.offered.contains(id) && !gone.contains(id) && left.merit(id) >= left.least
                         && !desk.isDoubted(id) && assetsByID[id].map(left.isFit) == true
                         && !left.isThePet(id) && !left.isLikeOne(of: hidden, id) && !left.isARepeat(id)
                 })
            }.sorted { left.best(of: $0.clips) > left.best(of: $1.clips) }
            var seats = seatsForAnEvening
            for (hours, clips) in goes where seats > 0 {
                // What was sent only came in that hour, and shows nothing of it. A clip in the
                // format of their own phone is theirs, also before anybody has read its file.
                let isTold = shown.contains {
                    hours.contains(left.date($0))
                        && (!areSigned || left.wasFilmedHere($0) || !left.hasArrived($0))
                }
                // What is filmed every week, and what goes on after a break, is told once.
                let news = clips.filter { !left.isKnown($0, among: shown) }
                guard !isTold, let lead = news.filter({ left.hasAReason([$0]) }).min(by: left.isBetter),
                      let event = context.eventOfAsset[lead],
                      tellings[event] ?? 0 < tellingsOfAnOccasion
                else { continue }
                let others = left.choose(from: news, joining: [lead], beside: [], shown: shown, asFilm: true)
                let count = new.count
                tell(event, [lead] + others.prefix(ofOneThing - 1))
                seats -= new.count - count
            }
            let born = new[before...]
                .sorted { ($1.value, $0.index) < ($0.value, $1.index) }.map(\.index)
            weave(
                born, into: &selected,
                prepared: prepared, assetsByID: assetsByID, context: context,
                isAboutCompanion: left.isAboutCompanion
            )
            outcome.told += born
        }
        /// The posts that tell something of what they loved, and how much. The dog's season and
        /// then and now are about no day, and take in nothing of one.
        func tellers(of its: Set<String>, beside born: [Int]) -> [(index: Int, held: Int)] {
            (selected + born).compactMap { index in
                let held = its.intersection(prepared[index].spec.orderedAssetIDs).count
                return held > 0 && tellsADay(prepared[index].spec) ? (index, held) : nil
            }
        }
        /// Whether this is the day behind the night they loved. It gives that back to the evening,
        /// and takes nothing of it.
        func isTheDayAfter(_ its: Set<String>, _ index: Int) -> Bool {
            let own = prepared[index].spec
            let night = smallHours(of: own, assetsByID: assetsByID, context: context)
            return night.count < own.orderedAssetIDs.count && !its.isDisjoint(with: night)
                && its.isDisjoint(with: Set(own.orderedAssetIDs).subtracting(night))
        }
        /// They loved one post. Where the new feed tells it in two, the one with most of it takes
        /// the rest: out of a post that has two pictures without them, and else all of that one.
        func keepWhatTheyLovedInOnePost(beside born: [Int]) {
            guard !RuleSwitches.isDisabled("heart.keepsItsPost") else { return }
            for ids in Set(chosen.values).sorted(by: { $0.lexicographicallyPrecedes($1) }) {
                let its = tellers(of: Set(ids), beside: born)
                guard let host = its.filter({ !isTheDayAfter(Set(ids), $0.index) })
                    .max(by: { ($0.held, $1.index) < ($1.held, $0.index) })?.index
                else { continue }
                for (donor, _) in its where donor != host && selected.contains(donor) {
                    let own = prepared[donor].spec
                    var rest = own.orderedAssetIDs.filter { !ids.contains($0) }
                    let back = own.orderedAssetIDs.filter(ids.contains)
                    // They loved the night with its evening. The one that is left is the next day.
                    let isADay = rest.count == 1 && Set(back) == Set(
                        smallHours(of: own, assetsByID: assetsByID, context: context)
                    ) && cut(
                        back, outOf: prepared[donor], desk: desk,
                        assetsByID: assetsByID, context: context
                    ) != nil
                    if rest.count == 1, !isADay { rest = [] }
                    let more = own.orderedAssetIDs.filter { !rest.contains($0) }
                    let whole = prepared[host].spec.orderedAssetIDs + more
                    guard whole.count <= fullPost, whole.count(where: desk.isClip) <= clipsOfAPost,
                          !choices.loved.contains(where: { own.tellsAll(of: $0.post) })
                    else { continue }
                    if rest.isEmpty {
                        selected.removeAll { $0 == donor }
                        outcome.told.removeAll { $0 == donor }
                    } else {
                        // A post opens on a photograph where it has one.
                        if desk.isClip(rest[0]),
                           let still = rest.firstIndex(where: { !desk.isClip($0) }) {
                            rest.insert(rest.remove(at: still), at: 0)
                        }
                        hold(rest, in: &prepared[donor].spec, assetsByID: assetsByID)
                        if isADay {
                            prepared[donor].spec.archetype = .heroShot
                            prepared[donor].candidate.archetype = .heroShot
                        }
                        reseat(
                            rest, at: donor,
                            prepared: &prepared, descriptors: &descriptors,
                            candidateAssetSets: &candidateAssetSets,
                            candidateRecipes: &candidateRecipes,
                            assetsByID: assetsByID, context: context
                        )
                    }
                    grow(host, by: more)
                }
            }
        }
        var read = ReplayPipeline.seenPostIDs(in: context.feedState)
        if context.feedIsFinished {
            read.formUnion(VisitOrder.readDates(
                queue: context.feedState.queue, tellingHistory: context.feedState.tellingHistory,
                since: context.feedState.readThroughAt
            ).keys)
        }
        /// What the reader has been to, or chose or put away, keeps its pictures.
        func mayChange(_ spec: PostSpec) -> Bool {
            !read.contains(spec.id) && !choices.mostlyRepeatsAHiddenStory(spec.orderedAssetIDs)
                && !choices.loved.contains { $0.post.tellsTheSameStory(as: spec) }
        }
        /// The posts that stand in a finished feed, as they are by now.
        func standing() -> [PostSpec] {
            guard context.feedIsFinished else { return [] }
            return context.feedState.queue.map { old in outcome.rejoined.first { $0.id == old.id } ?? old }
        }
        func withWhatStands() -> FullerFeed {
            outcome.standing = standing().map { ($0, read.contains($0.id)) }
            // While the library is read nobody touches what somebody has been to. What stands
            // further down was promised, and may get more of its day until they come to it.
            if context.isStoryByStory, !RuleSwitches.isDisabled("rank.promisedPostsGrow") {
                let reached = context.feedState.streamingReveal?.reachedPostIDs ?? []
                outcome.standing = context.feedState.queue.filter { !reached.contains($0.id) }.map { old in
                    (outcome.rejoined.first { $0.id == old.id } ?? old, false)
                }
            }
            return outcome
        }
        /// The same with these pictures too. As what `giveBack` brings: when they are deleted,
        /// this is the post it was.
        func rejoin(_ spec: PostSpec, with more: [String]) {
            var post = grown(spec, by: more).restated(with: more.compactMap { assetsByID[$0] })
            if spec.madeOf == nil, spec.orderedAssetIDs.count
                < context.configuration.minimumShrunkenStoryAssets { post.madeOf = [spec] }
            show(more)
            outcome.rejoin(post)
        }
        /// Somebody opens the app in the middle of a party, and the post of the day is made of
        /// what there was by then. What they photograph after that is told however soon it came:
        /// in that post while nobody has been to it, and else in a post of its own. What is too
        /// little for one joins the post they know, because no other will tell it.
        func tellTheRestOfTheDay() {
            guard isComplete, context.feedIsFinished, !RuleSwitches.isDisabled("full.dayGoesOn")
            else { return }
            // Whoever picks photographs one by one wants each of them told, older ones too.
            let late = context.werePicked
                ? context.newAssetIDs
                : context.newAssetIDs.intersection(context.photographedSince())
            let before = new.count
            // An occasion that a post of this run tells has given it what there is. The
            // animal of the house and the birds of a walk belong to the day as well.
            for (event, pool) in pools.merging(animalsOfTheDay, uniquingKeysWith: +)
                .sorted(by: { $0.key < $1.key })
            where told[event] != nil && hosts[event] == nil && born[event] == nil
                && !shut.contains(event) {
                var rest = pool.filter {
                    late.contains($0) && !shown.contains($0) && !left.hasArrived($0)
                }
                guard !rest.isEmpty else { continue }
                /// Until when a post tells it that may take in more.
                func end(of spec: PostSpec) -> Date? {
                    guard tellsADay(spec),
                          !choices.loved.contains(where: { $0.post.tellsTheSameStory(as: spec) })
                    else { return nil }
                    return spec.orderedAssetIDs.filter {
                        context.eventOfAsset[$0] == event && !left.hasArrived($0)
                    }.map(left.date).max()
                }
                let last = standing().filter { end(of: $0) != nil }.max {
                    (end(of: $0) ?? .distantPast, $0.id) < (end(of: $1) ?? .distantPast, $1.id)
                }
                // Its words name one place, so what was taken elsewhere is told apart.
                let around = last?.orderedAssetIDs.compactMap { assetsByID[$0]?.coordinate } ?? []
                let here = rest.filter { id in
                    guard let spot = assetsByID[id]?.coordinate, !around.isEmpty else { return true }
                    return around.contains {
                        ReplayGeography.distanceKilometers(from: spot, to: $0) <= samePlace
                    }
                }
                /// Pictures that somebody has seen do not get smaller for one more.
                func joinTheLast(isKnown: Bool) -> Bool {
                    guard let last else { return false }
                    let own = last.orderedAssetIDs
                    var more = left.choose(
                        from: here.filter {
                            left.isStrong($0) || left.isWorthWatching.contains($0) || left.isLoved($0)
                        },
                        joining: own, beside: pictures(of: event, except: own), shown: shown
                    )
                    while isKnown, !more.isEmpty, room(grown(last, by: more)) - room(last)
                        < roomOfItsOwn * Double(more.count) { more.removeLast() }
                    guard !more.isEmpty else { return false }
                    rejoin(last, with: more)
                    // What a full post has no page for is told behind it.
                    let isFull = own.count + more.count >= fullPost
                    rest.removeAll { isFull ? more.contains($0) : here.contains($0) }
                    return true
                }
                let hasJoined = last.map(mayChange) == true && joinTheLast(isKnown: false)
                let count = new.count
                let whole = left.choose(
                    from: rest, joining: [], beside: pictures(of: event), shown: shown
                )
                // An animal alone gets no post here: those have seats of their own.
                if tellings[event] ?? 0 < tellingsOfAnOccasion, !whole.allSatisfy(left.isCompanion),
                   isWorthTelling(whole, left: left) {
                    tell(event, whole)
                }
                if !hasJoined, new.count == count { _ = joinTheLast(isKnown: true) }
            }
            let behind = new[before...]
                .sorted { ($1.value, $0.index) < ($0.value, $1.index) }.map(\.index)
            weave(
                behind, into: &selected,
                prepared: prepared, assetsByID: assetsByID, context: context,
                isAboutCompanion: left.isAboutCompanion
            )
            outcome.told += behind
        }
        /// To a calendar the last hours of a party are another day, and what was photographed in
        /// them is often too little for a post of its own. It joins the post that tells the
        /// evening, as does what is left of the evening a post that begins after midnight, as
        /// long as the whole is told with the evening's date (`OneNight`).
        func tellTheRestOfTheNight() {
            guard isComplete, !RuleSwitches.isDisabled("full.nightGoesOn") else { return }
            // Beside a feed that stands only what came since is told.
            let since = context.feedIsFinished
                ? context.newAssetIDs.intersection(context.photographedSince()) : nil
            let open = pools.filter { !closed.contains($0.key) && !shut.contains($0.key) }
            let rest = open.values.joined().filter {
                since?.contains($0) != false && !shown.contains($0) && !left.hasArrived($0)
                    && (left.isStrong($0) || left.isWorthWatching.contains($0) || left.isLoved($0))
            }.map { (id: $0, date: left.date($0)) }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
            /// What is left of the evening past midnight that this post tells a part of.
            func ofTheSameNight(as spec: PostSpec) -> [String] {
                let own = spec.orderedAssetIDs.map(left.date)
                guard let first = own.min(), let last = own.max(), !choices.isLoved(spec),
                      own.count < fullPost, tellsADay(spec), let zones = spec.captionInputs?.captionZones
                else { return [] }
                // One that ends earlier in the day is too far from midnight, and most do.
                let clock = last.timeIntervalSince1970 + Double(zones.end.secondsFromGMT(for: last))
                let hour = clock / 3_600 - (clock / 86_400).rounded(.down) * 24
                guard hour < Double(OneNight.morning) || hour >= 24 - OneNight.longestPause / 3_600
                else { return [] }
                func away(_ date: Date) -> TimeInterval {
                    max(first.timeIntervalSince(date), date.timeIntervalSince(last), 0)
                }
                let start = rest.partitioningIndex { $0.date >= first - halfADay }
                let near = rest[start...].prefix { $0.date <= last + halfADay }
                    .sorted { (away($0.date), $0.id) < (away($1.date), $1.id) }
                var whole = spec, found: [String] = []
                // The first round finds the other side of midnight, the second this one.
                for _ in 0..<2 {
                    for (id, _) in near where !found.contains(id) && !shown.contains(id) {
                        // Hours away it is another part of the day.
                        guard let asset = assetsByID[id], whole.orderedAssetIDs.contains(where: {
                            abs(left.date($0).timeIntervalSince(left.date(id))) <= OneNight.longestPause
                        }) else { continue }
                        let next = grown(whole, by: [id]).restated(with: [asset])
                        guard isOneNight(next) else { continue }
                        whole = next
                        found.append(id)
                    }
                }
                return found
            }
            func isOneNight(_ spec: PostSpec) -> Bool {
                OneNight.isOne(spec, assetsByID: assetsByID, arrived: context.arrived)
            }
            // The app may have been opened in the middle of the night. Then the evening stands in
            // the feed, and no post of this run tells it.
            let posts = selected.map { (spec: prepared[$0].spec, index: Int?.some($0)) }
                + standing().filter { !choices.mostlyRepeatsAHiddenStory($0.orderedAssetIDs) }
                    .map { (spec: $0, index: nil) }
            // Each goes to the nearest of the posts that could take it.
            var homes: [String: (post: Int, away: TimeInterval)] = [:]
            for (at, post) in posts.enumerated() {
                for id in ofTheSameNight(as: post.spec) {
                    let away = post.spec.orderedAssetIDs.map {
                        abs(left.date($0).timeIntervalSince(left.date(id)))
                    }.min() ?? .infinity
                    if away < homes[id]?.away ?? .infinity { homes[id] = (at, away) }
                }
            }
            for (at, its) in Dictionary(grouping: homes.keys, by: { homes[$0]!.post })
                .sorted(by: { $0.key < $1.key }) {
                let (spec, index) = posts[at], own = spec.orderedAssetIDs
                let events = Set((own + its).compactMap { context.eventOfAsset[$0] })
                var more = left.choose(
                    from: its.sorted(), joining: own,
                    beside: events.sorted().flatMap { pictures(of: $0, except: own) }, shown: shown
                )
                // Without the picture between two others the pause between them may be too long.
                while !more.isEmpty {
                    let next = grown(spec, by: more).restated(with: more.compactMap { assetsByID[$0] })
                    if isOneNight(next), room(next) - room(spec) >= roomOfItsOwn * Double(more.count) {
                        break
                    }
                    more.removeLast()
                }
                guard !more.isEmpty else { continue }
                if let index { grow(index, by: more) } else { rejoin(spec, with: more) }
            }
        }
        /// Somebody with their horse is a picture of that somebody. It waited among those of the
        /// animal, which have few seats, and where it found none the whole occasion was missing.
        /// Now it is told like a picture of anybody, behind everything that has a place. The dog
        /// with half a sofa of people behind it stays a picture of the dog: the phone has to be
        /// as sure of somebody as where one picture carries a post.
        func tellWhoIsWithTheAnimal() {
            guard isComplete, !RuleSwitches.isDisabled("full.whoIsWithTheAnimal") else { return }
            let before = new.count
            func isOpen(_ id: String) -> Bool { !shown.contains(id) && desk.showsSomebodyWhole(id) }
            let both = animalsOfTheDay.filter { !closed.contains($0.key) }.mapValues {
                $0.filter { id in
                    isOpen(id) && desk.signals[id]?.sceneLabels.contains {
                        $0.label.lowercased() == "people" && $0.confidence >= 0.6
                    } == true
                }
            }.filter { !$0.value.isEmpty }
            tellStretches(of: pools.filter { both[$0.key] != nil }.mapValues { $0.filter(isOpen) }
                .merging(both, uniquingKeysWith: +), told: told)
            let alone = both.keys.sorted().flatMap { event in
                (both[event] ?? []).map { (event: event, id: $0) }
            }.filter { left.carriesAPost($0.id) }.sorted { left.isBetter($0.id, $1.id) }
            for (event, id) in alone
            where (seats > 0 || lastSeated.map { left.isBetter(id, $0) } ?? false)
                && told[event] == nil && !left.isKnown(id, among: shown) {
                let count = new.count
                tell(event, [id])
                seats -= new.count - count
            }
            let born = new[before...].map(\.index)
            for index in born {
                let more = company(for: prepared[index].spec).filter(desk.showsSomebodyWhole)
                if !more.isEmpty { grow(index, by: more) }
            }
            weave(
                born, into: &selected,
                prepared: prepared, assetsByID: assetsByID, context: context,
                isAboutCompanion: left.isAboutCompanion
            )
            outcome.told += born
        }
        /// Somebody has a dozen photographs, or gave the app a handful to see what it does.
        /// The robin in them is no post beside a hundred others, and better than nothing. Of
        /// what they picked by hand every occasion is told, however much one is like another.
        func tellTheBestThereIs() {
            guard isComplete, left.werePicked || posts.isEmpty && new.isEmpty,
                  !RuleSwitches.isDisabled("last.bestThereIs") else { return }
            best = context.offered.filter {
                !shown.contains($0) && !gone.contains($0) && !left.isARepeat($0)
                    && !left.isLikeOne(of: hidden, $0) && context.eventOfAsset[$0] != nil
                    && (left.werePicked || left.isTheBestThereIs($0))
            }
            let before = new.count
            let days = Dictionary(grouping: best.sorted()) { context.eventOfAsset[$0] ?? "" }
            for (event, pool) in days.sorted(by: {
                (left.best(of: $1.value), $0.key) < (left.best(of: $0.value), $1.key)
            }) where told[event] == nil {
                tell(event, left.choose(from: pool, joining: [], beside: [], shown: shown))
            }
            let born = new[before...].map(\.index)
            weave(
                born, into: &selected,
                prepared: prepared, assetsByID: assetsByID, context: context,
                isAboutCompanion: left.isAboutCompanion
            )
            outcome.told += born
        }
        guard !hearts.isEmpty else {
            keepWhatTheyLovedInOnePost(beside: [])
            tellHappenings()
            tellTheRestOfTheDay()
            tellTheRestOfTheNight()
            tellWhoIsWithTheAnimal()
            tellTheBestThereIs()
            if let whole = withoutPlacesInVain() { return whole }
            addAnotherMoment()
            return withWhatStands()
        }
        let all = left.knowing(hearts.map(\.stableID), marked: chosen.keys), before = new.count
        // A season of the dog is about no hour, and takes in nothing of the day it touches.
        let open = Set(hosts.values.joined()).union(outcome.told.filter { index in
            !prepared[index].spec.provenance.clusterID.contains("subject:")
                && !choices.loved.contains { $0.post.tellsTheSameStory(as: prepared[index].spec) }
        }), firstLoved = prepared.count
        /// Where the feed shows another take of the shot, the one with the heart stands. The
        /// post keeps its name and its place.
        func takeThePlace(_ id: String) {
            var takes = all.takes(of: id, among: shown)
            // Two takes stood beside each other in the post they loved, and may again.
            if let its = chosen[id] { takes.removeAll(where: its.contains) }
            guard let other = takes.first, hidden.isDisjoint(with: takes),
                  !takes.contains(where: all.isLoved) else { return }
            let gone = Set(takes.filter {
                $0 == other || SameShot.isSame($0, id, in: all.context.sameShot)
            })
            /// The post with this take in it. More of the same shot beside it goes, and where
            /// another post shows more of it nothing changes, or the feed has it twice.
            /// A post that is only being made now may always take back what they loved.
            func changed(_ spec: PostSpec, isNew: Bool) -> PostSpec? {
                guard gone.isSubset(of: spec.orderedAssetIDs), isNew && chosen[id] != nil
                        ? !choices.mostlyRepeatsAHiddenStory(spec.orderedAssetIDs) : mayChange(spec)
                else { return nil }
                let first = spec.orderedAssetIDs.first(where: gone.contains)
                var order = spec.orderedAssetIDs.compactMap {
                    $0 == first ? id : gone.contains($0) ? nil : $0
                }
                guard !choices.mostlyRepeatsAHiddenStory(order) else { return nil }
                // A post opens on a photograph where it has one.
                if order[0] == id, desk.isClip(id),
                   let still = order.firstIndex(where: { !desk.isClip($0) }) {
                    order.insert(order.remove(at: still), at: 0)
                }
                var post = spec
                if order.count == 1 { post.archetype = .heroShot }
                hold(order, in: &post, assetsByID: assetsByID)
                measure(id, for: &post, assetsByID: assetsByID, context: context)
                shown.subtract(gone)
                show([id])
                return post
            }
            for index in selected + new[outcome.told.count...].map(\.index) {
                let own = prepared[index].spec.orderedAssetIDs
                guard let post = changed(prepared[index].spec, isNew: true) else { continue }
                founders[index] = founders[index] ?? own
                prepared[index].spec = post
                prepared[index].candidate.archetype = post.archetype
                // What belongs beside it is found now, or the next opening would find it.
                grow(index, by: company(for: post))
                return
            }
            for spec in context.feedState.queue {
                guard let post = changed(outcome.rejoined.first { $0.id == spec.id } ?? spec, isNew: false)
                else { continue }
                let more = company(for: post)
                show(more)
                outcome.rejoin(
                    grown(post, by: more).restated(with: ([id] + more).compactMap { assetsByID[$0] })
                )
                return
            }
        }
        let inOrder = hearts.sorted { all.isBetter($0.stableID, $1.stableID) }
        // What a post they loved showed goes back to the post that tells most of it by now.
        // Where none tells any of it, the one they loved is told again, also of a day that they
        // hid another post of.
        let returning = inOrder.filter {
            chosen[$0.stableID] != nil && all.isFitWithAHeart($0) && !isPutAway($0.stableID, all)
        }.map(\.stableID)
        returning.forEach(takeThePlace)
        func isMissing(_ id: String) -> Bool {
            !shown.contains { $0 == id || SameShot.isSame(id, $0, in: all.context.sameShot) }
        }
        func tellers(of its: Set<String>) -> [(index: Int, held: Int)] {
            tellers(of: its, beside: new[before...].map(\.index))
                .filter { !isTheDayAfter(its, $0.index) }
        }
        let waitingAbove = Set((context.feedState.queue + outcome.rejoined).flatMap(\.orderedAssetIDs))
        for ids in returning.compactMap({ chosen[$0] })
        where waitingAbove.isDisjoint(with: ids) && tellers(of: Set(ids)).isEmpty {
            let its = ids.filter { returning.contains($0) && isMissing($0) }
            guard let event = its.lazy.compactMap({ context.eventOfAsset[$0] }).first,
                  let post = context.telling?(event, its)
                      ?? context.telling?(event, its.filter { context.eventOfAsset[$0] != nil })
            else { continue }
            add(post, to: event)
        }
        for id in returning where isMissing(id) {
            let open = tellers(of: Set(chosen[id] ?? [])).filter { index, _ in
                let own = prepared[index].spec.orderedAssetIDs
                return own.count < fullPost
                    && (!desk.isClip(id) || own.count(where: desk.isClip) < clipsOfAPost)
            }
            guard let post = open.max(by: { ($0.held, $1.index) < ($1.held, $0.index) })
            else { continue }
            grow(post.index, by: [id])
        }
        keepWhatTheyLovedInOnePost(beside: new[before...].map(\.index))
        /// Those of a day that is told, and that no page has room for.
        var waiting: [String] = []
        /// Makes a post of these, the best of them first and the others as they came.
        @discardableResult
        func tellApart(_ ids: [String]) -> Bool {
            guard let first = ids.first, let event = context.eventOfAsset[first] ?? context.loved[first],
                  hasRoom(for: ids), let post = context.telling?(event, [first] + ids.dropFirst().sorted {
                      (left.date($0), $0) < (left.date($1), $1)
                  }) else { return false }
            add(post, to: event)
            return true
        }
        for asset in inOrder where !shown.contains(asset.stableID) {
            let id = asset.stableID
            guard let event = context.eventOfAsset[id] ?? context.loved[id],
                  !shut.contains(event), all.isFitWithAHeart(asset),
                  !context.heartsAreNotes || chosen[id] != nil || all.showsLifeOrAPlace(id),
                  !hidden.contains(where: { all.isSecondLook(id, at: $0) })
            else { continue }
            // What is only like it, minutes away, is no other take of it. It may stand beside
            // that one, and is no post of its own.
            let takes = all.takes(of: id, among: shown)
            let others = shown.filter { !all.cameTogether(id, $0) }
            let isAlike = all.isKnownByItsMoment(id, among: others)
            if isAlike, desk.isClip(id) || !takes.isEmpty
                || shown.contains(where: { SameShot.isSame(id, $0, in: all.context.sameShot) }) {
                takeThePlace(id)
                continue
            }
            func away(_ other: String) -> TimeInterval {
                abs(left.date(other).timeIntervalSince(asset.creationDate))
            }
            // Three of one thing tell it, also with a heart on every one of them.
            let hour = others.filter { away($0) <= 2 * oneThing }
            guard desk.isClip(id) || all.hasArrived(id)
                    || all.sitting(of: id, among: Array(hour)) <= ofOneThing,
                  all.alreadyTold(id, in: Array(hour)) < ofOneThing else { continue }
            /// The posts that tell something of the same day, the nearest first. What came from
            /// elsewhere is no picture of the day, so it only counts posts of its own kind.
            let near = ((selected + new[before...].map(\.index)).map { (index: $0 as Int?, spec: prepared[$0].spec) }
                + standing().map { (nil, $0) }).enumerated().compactMap { order, post in
                    post.spec.orderedAssetIDs.contains(where: isTheirs) != isTheirs(id) ? nil
                        : post.spec.orderedAssetIDs.map(away).min().map {
                            (index: post.index, spec: post.spec, away: $0, order: order)
                        }
                }.filter { $0.away <= halfADay }.sorted { ($0.away, $0.order) < ($1.away, $1.order) }
            // With twenty hearts on a wedding it is still one wedding.
            let isToldEnough = tellingsOfAnOccasion <= near.count
                + (context.feedIsFinished ? 0 : context.feedState.queue.count {
                    $0.orderedAssetIDs.contains { away($0) <= halfADay }
                })
            /// Whether the nearest whose pages have room for these too took them in.
            func join(_ more: [String]) -> Bool {
                guard let (index, spec, _, _) = near.first(where: { index, spec, distance, _ in
                    let whole = spec.orderedAssetIDs + more
                    return index.map { open.contains($0) || $0 >= firstLoved } ?? (mayChange(spec) && tellsADay(spec))
                        && (distance <= 2 * oneThing || isToldEnough)
                        && whole.count <= fullPost
                        && (!more.contains(where: desk.isClip)
                            || whole.count(where: desk.isClip) <= clipsOfAPost)
                        && room(grown(spec, by: more)) - room(spec)
                            >= roomOfItsOwn * Double(more.count)
                }) else { return false }
                guard let index else {
                    rejoin(spec, with: more)
                    return true
                }
                // As what `giveBack` brings: when it is deleted, this is the post it was.
                let isShort = spec.madeOf == nil
                    && spec.orderedAssetIDs.count < context.configuration.minimumShrunkenStoryAssets
                grow(index, by: more)
                if isShort { prepared[index].spec.madeOf = [spec] }
                return true
            }
            if join([id]) {
                continue
            } else if isAlike {
                continue
            } else if isToldEnough {
                // One more makes the others smaller where two or three more fill a page.
                waiting.append(id)
                let its = waiting.filter { away($0) <= halfADay && isTheirs($0) == isTheirs(id) }
                for count in 2...3 where its.count >= count {
                    let more = Array(its.suffix(count))
                    guard join(more) else { continue }
                    waiting.removeAll(where: more.contains)
                    break
                }
            } else {
                tellApart([id])
            }
        }
        // Nobody makes a finished feed again, so what no post has room for makes one more, up to
        // a full one for each day.
        while context.feedIsFinished, let first = waiting.first {
            func isNear(_ id: String) -> Bool {
                abs(left.date(id).timeIntervalSince(left.date(first))) <= halfADay
            }
            let its = waiting.filter { isNear($0) && isTheirs($0) == isTheirs(first) }
            let told = (standing() + new[before...].map { prepared[$0.index].spec })
                .map(\.orderedAssetIDs)
                .filter { $0.contains(where: isNear) && $0.allSatisfy { assetsByID[$0]?.isFavorite == true } }
            tellApart(Array(its.prefix(max(0, clipsOfAPost - told.joined().count))))
            waiting.removeAll(where: its.contains)
        }
        let marked = new[before...].map(\.index)
        weave(
            marked, into: &selected,
            prepared: prepared, assetsByID: assetsByID, context: context,
            isAboutCompanion: left.isAboutCompanion
        )
        outcome.told += marked
        tellHappenings()
        tellTheRestOfTheDay()
        tellTheRestOfTheNight()
        tellWhoIsWithTheAnimal()
        tellTheBestThereIs()
        if let whole = withoutPlacesInVain() { return whole }
        addAnotherMoment()
        return withWhatStands()
    }

    /// What a nursery sends, told behind the feed of the reader's own pictures, so that none
    /// of those gives up its seat, its opener or its company. A delivery is one occasion;
    /// `told` are the posts of such pictures that stand there. What the reader `marked`, in
    /// Photos or by loving its post, comes before all others and always has a seat. From
    /// `nextWeek` on one more comes without any.
    static func tellGuests(
        _ deliveries: [CaptureEvent], marked: Set<String>, loved: [PostSpec], beside told: [PostSpec],
        up: Set<String>, nextWeek: Date?, in result: inout RankingResult, context: RankingContext
    ) {
        let own = context.feedState.queue + result.posts
        guard !own.isEmpty, let telling = context.telling else { return }
        var context = context
        context.worthByID.merge(context.worths(of: deliveries.flatMap(\.assetIDs))) { own, _ in own }
        // Without the hearts the others are told as they would be, each in its turn.
        let left = Leftovers(
            context: context, assetsByID: (context.assets + context.hidden)
                .reduce(into: [:]) { $0[$1.stableID] = $1.withoutItsHeart },
            assetSubjectKeys: [:],
            alike: max(context.configuration.coherenceAttachDistance, leastAlike),
            posts: own.map(\.orderedAssetIDs), everythingIsKnown: true, repeats: []
        )
        let desk = left.desk
        let put = context.feedState.readerChoices.hidden, hidden = Set(put.flatMap(\.assetIDs))
        let never = Set(put.filter { !$0.isStory }.flatMap(\.assetIDs))
        let judge = PostVerdict.Context(
            signals: context.signals, assets: context.assets,
            faceAreaBar: context.faceAreaBar, worthByID: context.worthByID
        )
        /// Many of these are a meal, a room or somebody else's child. One that is alone
        /// has to be a good picture of somebody.
        func isGoodAlone(_ id: String) -> Bool {
            guard let asset = desk.assetsByID[id], let signal = desk.signals[id] else { return false }
            let side = Double(min(asset.pixelWidth, asset.pixelHeight))
            return left.merit(id) >= left.fair && signal.aestheticScore >= desk.aestheticMedian
                && signal.faceRects.contains { $0.width * Double(asset.pixelWidth) >= side / 10 }
        }
        /// Nothing of that is asked of what is `marked` or was picked by hand, nor what the
        /// verdict thinks of it.
        func post(_ event: CaptureEvent, _ ids: [String], marked: Bool = false) -> PreparedPost? {
            let marked = marked || left.werePicked
            guard marked || (ids.count == 1 ? isGoodAlone(ids[0]) : isWorthTelling(ids, left: left))
                    && left.hasAReason(ids) && !left.areNobodysDay(ids),
                  let opener = openingFrame(of: marked ? ids : ids.filter(left.isStrong), desk: desk),
                  let post = telling(event.id, [opener] + ids.filter { $0 != opener }.sorted {
                      (left.date($0), $0) < (left.date($1), $1)
                  }) else { return nil }
            switch marked ? .publish : PostVerdict.assess(
                post: post, signals: context.signals, context: judge,
                configuration: context.configuration
            ) {
            case .publish, .decline(check: "singleMomentPost"), .decline(check: "acquiredSolo"),
                 .decline(check: "namelessSolo"), .trim(dropping: _, check: "singleMomentPost"):
                return post
            default: return nil
            }
        }
        var shown = Set((own + told).flatMap(\.orderedAssetIDs)).union(hidden)
        let seats = left.werePicked ? deliveries.count
            : max(shortFeed - own.count, own.count / postsPerGuest) - told.count
        var born: [PreparedPost] = [], chosen: [PreparedPost] = []
        let waiting = deliveries.map { event in
            // The rooms and faces of a nursery look alike all year. What was hidden of one day puts
            // away what they love of another only where it is the same picture.
            let ids = event.assetIDs.filter { !left.isLikeOne(of: hidden, $0) }
            return (event: event, hers: event.assetIDs.filter {
                marked.contains($0) && !left.isPutAway($0, hidden: hidden, never: never)
                    && desk.assetsByID[$0].map(left.isFitWithAHeart) == true
                    && (!context.heartsAreNotes || left.showsLifeOrAPlace($0))
            }.sorted { (left.merit($1), $0) < (left.merit($0), $1) }, pool: ids.filter {
                left.isWelcome($0) && desk.assetsByID[$0].map(left.isFit) == true
            }.sorted(by: left.isBetter))
        }.sorted {
            // In a finished feed what has just come goes before what no seat was left for.
            context.feedIsFinished ? $0.event.startDate > $1.event.startDate
                : (left.best(of: $1.pool), $0.event.id) < (left.best(of: $0.pool), $1.event.id)
        }
        /// What was up until now keeps its place, however many seats there are.
        func wasUp(_ event: CaptureEvent) -> Bool { !up.isDisjoint(with: event.assetIDs) }
        var free = seats - waiting.count { !$0.hers.isEmpty || wasUp($0.event) }
        for (event, hers, pool) in waiting where !hers.isEmpty || wasUp(event) || free > 0
            || born.isEmpty && chosen.isEmpty && nextWeek.map({ event.startDate >= $0 }) == true {
            let new = pool.filter { !left.isKnownByItsMoment($0, among: shown) }
            let best = left.choose(from: new, joining: hers, beside: [], shown: shown)
            let all = hers + best.prefix(max(0, ofOneThing - hers.count))
            guard var post = (all.count > max(1, hers.count) ? post(event, all) : nil) ?? (hers.isEmpty
                ? new.lazy.compactMap { post(event, [$0]) }.first
                : post(event, Array(hers.prefix(fullPost)), marked: true)) else { continue }
            // One that the reader loves is that post again, whatever joined it.
            if let id = loved.first(where: { $0.orderedAssetIDs.contains(where: hers.contains) })?.id,
               !(own + told + chosen.map(\.spec)).contains(where: { $0.id == id }) { post.spec.id = id }
            if hers.isEmpty { born.append(post) } else { chosen.append(post) }
            if hers.isEmpty, !wasUp(event) { free -= 1 }
            shown.formUnion(post.spec.orderedAssetIDs)
        }
        born = chosen + born
        // Behind the head, and two of the reader's own between two of these while there are any.
        let window = max(1, context.configuration.occasionSpacingPositions)
        let head = max(1, window - context.feedState.queue.count)
        let step = max(2, (result.posts.count - head) / (born.count + 1))
        var place = head + step
        for post in born {
            result.posts.insert(post.spec, at: min(place, result.posts.count))
            place += step + 1
        }
        result.mintedCandidates = (result.mintedCandidates ?? []) + born.map(\.candidate)
        result.selectedCandidateIDs += born.map(\.candidate.id)
        result.worth?.merge(context.worths(of: born.flatMap(\.spec.orderedAssetIDs))) { own, _ in own }
    }

    /// The occasions these pictures belong to. The library no longer counts what the
    /// reader hid to any, so there the hour it was taken says which.
    private static func occasions(of ids: Set<String>, left: Leftovers) -> Set<String> {
        let events = left.context.eventOfAsset
        var known = Set(ids.compactMap { events[$0] })
        let strays = ids.filter { events[$0] == nil && left.desk.assetsByID[$0] != nil }.map(left.date)
        guard !strays.isEmpty else { return known }
        for asset in left.context.assets {
            guard let event = events[asset.stableID], !known.contains(event) else { continue }
            let date = left.date(asset.stableID)
            if strays.contains(where: { abs($0.timeIntervalSince(date)) <= oneThing }) {
                known.insert(event)
            }
        }
        return known
    }

    /// The occasions nobody told, and the evening of a day whose morning was: what is
    /// left an hour or more from every picture its day shows. The best of them come first.
    private static func stretches(
        of pools: [String: [String]], left: Leftovers, told: [String: [String]]
    ) -> [(event: String, pictures: [String])] {
        pools.sorted { $0.key < $1.key }.flatMap { event, pool -> [(String, [String])] in
            guard let told = told[event]?.map(left.date) else { return [(event, pool)] }
            var stretches: [[String]] = []
            for id in pool.sorted(by: { (left.date($0), $0) < (left.date($1), $1) })
            where told.allSatisfy({ abs($0.timeIntervalSince(left.date(id))) > 2 * oneThing }) {
                if let last = stretches.last?.last,
                   left.date(id).timeIntervalSince(left.date(last)) <= 2 * oneThing {
                    stretches[stretches.count - 1].append(id)
                } else {
                    stretches.append([id])
                }
            }
            return stretches.map { (event, $0) }
        }
        .map { (event: $0.0, pictures: $0.1, value: left.best(of: $0.1)) }
        .sorted {
            $0.value == $1.value
                ? ($0.event, $0.pictures[0]) < ($1.event, $1.pictures[0]) : $0.value > $1.value
        }
        .map { ($0.event, $0.pictures) }
    }

    /// Whether these few pictures are something that happened. Food on a table, a wall
    /// and a tool are pictures too, and four of them are still not an outing.
    private static func isWorthTelling(_ ids: [String], left: Leftovers) -> Bool {
        let telling = ids.count { id in
            guard let signal = left.desk.signals[id] else { return false }
            return left.desk.hasLife(id)
                || PostCandidateGenerator.namesSomethingToLookAt(signal)
                || signal.sceneLabels.contains {
                    $0.confidence >= 0.5 && SceneWords.nature.contains($0.label.lowercased())
                }
        }
        return ids.count > 1 && telling * 2 >= ids.count
    }

    /// Spreads new posts over the feed behind its first screenful, the best of them
    /// first, each away from other posts of the same day. What was there keeps its order,
    /// and the last post stays the last.
    private static func weave(
        _ new: [Int], into selected: inout [Int], from start: Int = 0,
        prepared: [PreparedPost], assetsByID: [String: AssetRecord], context: RankingContext,
        isAboutCompanion: (PostSpec) -> Bool
    ) {
        guard !new.isEmpty else { return }
        let window = max(1, context.configuration.occasionSpacingPositions)
        /// One or two posts have no last word to keep.
        let ending = selected.count > 2 ? 1 : 0
        let head = min(
            selected.count - ending, max(start, window - context.feedState.queue.count, 0)
        )
        let tail = selected.count - head
        let daysOf = Dictionary(uniqueKeysWithValues: Set(selected + new).map { index in
            (index, Set(prepared[index].spec.orderedAssetIDs.compactMap {
                assetsByID[$0].flatMap {
                    PlaceIdentity.localDayIndex(for: $0, deviceTimeZone: context.deviceTimeZone)
                }
            }))
        })
        func days(_ index: Int) -> Set<Int> { daysOf[index] ?? [] }
        /// How much a post at this place would repeat what is around it.
        func crowding(_ index: Int, at place: Int) -> Int {
            let own = days(index)
            let isPet = isAboutCompanion(prepared[index].spec)
            var sum = 0
            for near in max(0, place - window)..<min(selected.count, place + window) {
                let steps = near < place ? place - near : near - place + 1
                let other = prepared[selected[near]].spec
                if !own.isDisjoint(with: days(selected[near])) { sum += window - steps + 2 }
                if steps <= 2, other.headline == prepared[index].spec.headline { sum += 2 }
                if steps <= 5, isPet, isAboutCompanion(other) { sum += 4 }
            }
            return sum
        }
        for (turn, index) in new.enumerated() {
            let last = selected.count - ending
            let ideal = min(last, head + turn + (turn + 1) * tail / (new.count + 1))
            let places = (max(head, ideal - 4)...min(last, ideal + 4)).sorted {
                abs($0 - ideal) == abs($1 - ideal) ? $0 < $1 : abs($0 - ideal) < abs($1 - ideal)
            }
            let quietest = places.map { ($0, crowding(index, at: $0)) }
                .min { $0.1 < $1.1 }?.0
            selected.insert(index, at: quietest ?? ideal)
        }
    }

    /// One or two pictures that only the last look let in are filler as often as not. Three
    /// are a story like any other. So when everything is put together, whatever is still that
    /// small waits for the last third of the feed, and nobody meets one every few posts from
    /// the first screenful on. None is left out, and one that somebody loves does not wait.
    /// In a small library they may be half of all there is. Then they begin as early as it
    /// takes to keep something else between them. At last what is alike goes apart.
    static func letFillerWait(
        in selected: inout [Int], prepared: [PreparedPost],
        assetsByID: [String: AssetRecord], context: RankingContext
    ) {
        guard !RuleSwitches.isDisabled("full.fillerWaits") else { return }
        let loved = Set(context.feedState.readerChoices.loved.flatMap(\.post.orderedAssetIDs))
        var filler = selected.filter { index in
            let spec = prepared[index].spec
            return spec.provenance.clusterID.contains(toldLast) && spec.orderedAssetIDs.count < 3
                && !spec.orderedAssetIDs.contains {
                    loved.contains($0) || assetsByID[$0]?.isFavorite == true
                }
        }
        func isAboutCompanion(_ spec: PostSpec) -> Bool {
            spec.orderedAssetIDs.count { id in
                (context.signals[id]?.sceneLabels ?? []).contains {
                    SceneWords.companion($0.label) != nil
                }
            } * 2 > spec.orderedAssetIDs.count
        }
        var start = 0
        selected.removeAll(where: filler.contains)
        // While the library is read there is always more to come. They wait for the end of
        // it as long as the reader has others in front of them.
        if context.isStoryByStory, selected.count >= PassRerunSchedule.postsInHand {
            filler = []
        } else if !filler.isEmpty {
            start = min(selected.count * 2 / 3, selected.count - filler.count)
            weave(
                filler, into: &selected, from: start,
                prepared: prepared, assetsByID: assetsByID, context: context,
                isAboutCompanion: isAboutCompanion
            )
        }
        keepApart(
            filler: Set(filler), from: start, in: &selected, prepared: prepared,
            assetsByID: assetsByID, loved: loved, context: context,
            isAboutCompanion: isAboutCompanion
        )
    }

    /// Two posts that open on pictures much alike, or tell one day, are the same post again to
    /// whoever meets them one after the other. Spread evenly, a lone picture can land beside
    /// its like, and so can what the storefront had no place for, which stands right before the
    /// last two. So a lone picture goes a few places up or down, and those three go further, as
    /// does any post of a short feed, if the feed then repeats itself clearly less. The first
    /// ten posts and the last two stay, and nothing passes a post with a heart.
    private static func keepApart(
        filler: Set<Int>, from start: Int, in selected: inout [Int], prepared: [PreparedPost],
        assetsByID: [String: AssetRecord], loved: Set<String>, context: RankingContext,
        isAboutCompanion: (PostSpec) -> Bool
    ) {
        let window = max(1, context.configuration.occasionSpacingPositions)
        let queue = context.feedState.queue
        let given = queue.suffix(window).count
        let first = given + max(0, postsOfStories - queue.count)
        let last = given + selected.count - 3
        guard !RuleSwitches.isDisabled("full.likesStandApart"), first < last else { return }
        /// Also when a lone picture has come in between them.
        let closers = selected.filter { !filler.contains($0) }.suffix(2)
        let isShort = queue.count + selected.count <= 2 * window
        let posts = (queue.suffix(window) + selected.map { prepared[$0].spec }).map { spec in
            (
                days: Set(spec.orderedAssetIDs.compactMap {
                    assetsByID[$0].flatMap {
                        PlaceIdentity.localDayIndex(for: $0, deviceTimeZone: context.deviceTimeZone)
                    }
                }),
                cover: spec.orderedAssetIDs.first
                    .flatMap { context.signals[$0]?.featureVector } ?? [],
                headline: spec.headline, isPet: isAboutCompanion(spec),
                isLoved: spec.orderedAssetIDs.contains {
                    loved.contains($0) || assetsByID[$0]?.isFavorite == true
                }
            )
        }
        var known: [Int: Double] = [:]
        /// How far apart two posts are to the eye, and 0 when they tell one day.
        func distance(_ a: Int, _ b: Int) -> Double {
            let pair = min(a, b) * posts.count + max(a, b)
            if let distance = known[pair] { return distance }
            let distance = posts[a].days.isDisjoint(with: posts[b].days)
                ? ReplayMath.vectorDistance(posts[a].cover, posts[b].cover) ?? .infinity : 0
            known[pair] = distance
            return distance
        }
        /// How much two posts repeat each other this many places apart: one day and one picture
        /// for a screenful, two that look alike for three posts.
        func echo(_ a: Int, _ b: Int, after steps: Int) -> Double {
            var sum = 0.0
            if distance(a, b) < context.configuration.openerSameLookDistance {
                sum = 24
            } else if steps <= 3, distance(a, b) < 0.70 {
                sum = 12
            }
            if steps <= 2, posts[a].headline == posts[b].headline { sum += 2 }
            if steps <= 5, posts[a].isPet, posts[b].isPet { sum += 2 }
            return sum / Double(steps)
        }
        /// All of that between the posts of a stretch and whatever is within a screenful of it.
        func echoes(in order: [Int], over stretch: ClosedRange<Int>) -> Double {
            var sum = 0.0
            for a in max(0, stretch.lowerBound - window)...stretch.upperBound {
                for b in max(a + 1, stretch.lowerBound)..<min(order.count, a + window + 1) {
                    sum += echo(order[a], order[b], after: b - a)
                }
            }
            return sum
        }
        /// What the post at this place alone repeats.
        func repeats(at place: Int, in order: [Int]) -> Double {
            (max(0, place - window)...min(order.count - 1, place + window)).reduce(0) {
                $1 == place ? $0 : $0 + echo(order[place], order[$1], after: abs($1 - place))
            }
        }
        var order = Array(posts.indices)
        /// Less than two look-alikes no longer three posts apart is nothing anybody sees.
        let seen = 3.9
        // What helps most is moved first, and then the feed is looked at anew.
        for _ in selected {
            var best = (order: order, gain: seen, steps: 0)
            let end = order.firstIndex { $0 >= given && closers.contains(selected[$0 - given]) }
            for place in first...(last + 1) {
                let index = selected[order[place] - given], isFiller = filler.contains(index)
                guard isFiller || !closers.contains(index) && (isShort || place > last - 3),
                      repeats(at: place, in: order) > seen else { continue }
                let reach = isFiller ? 4 : 2 * window
                for other in first...last where other != place {
                    let steps = abs(other - place)
                    if steps > reach || isFiller && other < given + start { continue }
                    // Only a lone picture may come in between the last two.
                    if !isFiller, let end, other >= end { continue }
                    let stretch = min(place, other)...max(place, other)
                    guard !stretch.contains(where: { posts[order[$0]].isLoved }) else { continue }
                    var tried = order
                    tried.insert(tried.remove(at: place), at: other)
                    let gain = echoes(in: order, over: stretch) - echoes(in: tried, over: stretch)
                    // Of places that help as much the nearest: everything between moves too.
                    if gain > best.gain + 0.001
                        || steps < best.steps && gain > best.gain - 0.001 {
                        best = (tried, gain, steps)
                    }
                }
            }
            guard best.order != order else { break }
            order = best.order
        }
        selected = order.dropFirst(given).map { selected[$0 - given] }
    }
}
