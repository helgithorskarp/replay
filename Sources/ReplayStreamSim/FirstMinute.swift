import Foundation
import ReplayCore

/// The first minute, played through at the speed of a phone.
///
///   REPLAY_SIM_FIRST_MINUTE=1    play it and stop. Everything below is optional.
///   REPLAY_SIM_LOOK=0.27         seconds a lane needs for one look
///   REPLAY_SIM_WORDS=0.15        seconds a lane needs to load a picture and measure it
///   REPLAY_SIM_READER=0.2        and the text reader, which takes one picture at a time
///   REPLAY_SIM_LANES=1           lanes that read while photographs are looked at
///   REPLAY_SIM_SMILE=0.12        seconds a lane needs to see who smiles
///   REPLAY_SIM_SMILES=8          of how many posts it is asked before the feed opens
///   REPLAY_SIM_PAGE=3            seconds the reader gives each post
///   REPLAY_SIM_POSTS=40          how far the reader goes
///   REPLAY_SIM_TURNS=<path>      a list of the seconds at which somebody reached each post,
///                                instead of `PAGE` and `POSTS`
///   REPLAY_SIM_SETTLED=4         lanes that work behind them
///   REPLAY_SIM_LOOK2, WORDS2     what a look and a reading cost there
///   REPLAY_SIM_ARRANGE2=17       seconds an arrangement takes there, and for each photograph
///   REPLAY_SIM_ARRANGE2_LOOK     that was looked at so much more
///   REPLAY_SIM_DRAG=1            how much slower the lanes are beside an arrangement
///   REPLAY_SIM_FEED=<path>       writes the feed the reader was given, for
///                                `REPLAY_GIVEN` in `replay-diag`
///
/// The rules are the app's: `OpeningScanPlan`, `OpeningDoor`, `ReadBeforeShow`,
/// `StreamingRevealPolicy`, `PassRerunSchedule`. Only time is made up, and it is on
/// the kind side: listing the library, loading the models and flying to the first
/// post are not counted, nothing read casts a doubt or is refused, and a clip is
/// glanced at in its first moment, because later ones were not kept. What it says is
/// the least a phone needs.
struct FirstMinute {
    var assets: [AssetRecord]
    var signals: [String: VisionSignals]
    var configuration: TuningConfiguration
    /// How much of the library an arrangement knows.
    enum Stage { case firstChapter, firstChapterInPieces, storyByStory, wholeLibrary }
    /// Arranges a feed from what is known, around the posts it keeps. The reader has been to
    /// the first `reached` of those, and nobody had read the `coming` ones when it opened.
    var arrange: (
        _ signals: [String: VisionSignals], _ promised: [PostSpec], _ reached: Int,
        _ coming: [String], _ stage: Stage
    ) -> ReplayPipelineOutput
    var lookSeconds: Double
    var wordSeconds: Double
    /// The text reader lets in one picture at a time, whichever lane it comes from.
    var readerSeconds: Double
    /// How many lanes read while photographs are still looked at.
    var readingLanes: Int
    var smileSeconds: Double
    /// Of how many posts somebody looks who smiles in the other takes.
    var smilingPosts: Int
    var pageSeconds: Double
    /// Nil for the one the app would choose for a phone of this pace.
    var fixedDoor: OpeningDoor?
    var drag = 1.0
    var framesAtFirst = OpeningScanPlan.framesAtFirst
    var deviceTimeZone = TimeZone.gmt
    /// When somebody reached each post, in seconds since the start.
    var turns: [Double] = []
    /// A page moves for a few moments only, and a phone that is not warm uses all of them.
    var settledLanes = DeviceFeedDefaults.visionScoringWidth
    /// What a look and a reading cost once the feed is open: they give way to the reader.
    var settledLook: Double?
    var settledWords: Double?
    /// What an arrangement takes behind the reader: so much, and so much for each photograph
    /// that was looked at. The app arranges two or three times, whenever reading taught it
    /// something.
    var settledArranging: (least: Double, perLook: Double)?

    struct Outcome {
        var openedAt = 0.0
        var looked = 0
        var looksSpent = 0
        var arrangements = 0
        /// When each arrangement behind the reader began and was there.
        var rebuilds: [(from: Double, until: Double)] = []
        /// The photographs the globe opened on, in order.
        var told: [String] = []
        /// Photographs in which somebody looked who smiles, other takes of which the crop
        /// was measured, and how many posts show another one for either.
        var smiles = 0
        var crops = 0
        var happier = 0
        /// How long it said "Finishing your feed".
        var finishing = 0.0
        var opening: [PostSpec] = []
        var chapter: [String] = []
        var waits: [(post: Int, seconds: Double)] = []
        var pages: [PostSpec] = []
        /// The posts as somebody met them. One of these may leave the feed behind their back.
        var met: [PostSpec] = []
        /// When each photograph was known, and when each post was reached or promised.
        var knownAt: [String: Double] = [:]
        var promisedAt: [String: Double] = [:]
        /// When the arrangement began in which a post was promised.
        var composedAt: [String: Double] = [:]
        var endedAt = 0.0
        var reached = 0
    }

    /// Fitted to what a phone recorded: two seconds for fifteen thousand
    /// photographs with three hundred of them looked at.
    private func arrangingSeconds(looked: Int) -> Double {
        0.2 + 8e-5 * Double(assets.count) + 0.002 * Double(looked)
    }

    /// A flight, a photograph and the light falling to its date.
    private static let storySeconds = 8.7

    private enum Job {
        case look(String), inside(String), words(String), smile(String), crop(String)
    }

    /// An arrangement on its way to the reader: made, then read, then shown.
    private struct Making {
        var ready: Double
        var looked: Int
        var posts: [PostSpec]
        var startedAt: Double
        var isRead = false
        /// Arranged once more when reading its opening taught something.
        var isNamed = false
        /// Nobody waits for more than the first few posts: so many had been read by then.
        var depth = DeviceFeedDefaults.openingPosts
        /// By a photograph it shows: its other takes and itself, unasked.
        var takes: [String: [String]]
        /// By one that may leave ground around it: takes that may fill the phone.
        var fuller: [String: [String]]
        /// What the head thinks of its photographs.
        var worth: [String: Double]
        /// What it was made of, and what is missing of the days it opens with.
        var known: Set<String>
        /// The posts it was arranged around.
        var promised: Set<String>
        var missing = Set<String>()
        /// Of the whole library. The app takes this one however many posts it has.
        var isLast = false
    }

    func play(posts wanted: Int = 40) -> Outcome {
        var outcome = Outcome()
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        let readable = MetadataPrefilter.run(
            assets: assets, configuration: configuration
        ).includedAssets.filter { signals[$0.stableID] != nil }
        func isClip(_ id: String) -> Bool { byID[id]?.mediaType == .video }

        var line = OpeningScanPlan.order(
            assets: readable, limit: DeviceFeedDefaults.chapterFrames,
            framesPerOccasion: framesAtFirst
        )
        var asked = Set<String>()
        var known: [String: VisionSignals] = [:]
        var glanced = Set<String>()
        var order: [String] = []
        var words = Set<String>()
        var wordsAsked = Set<String>()
        var toRead: [String] = []
        var smiled = Set<String>()
        var measured = Set<String>()
        var toAsk: [Job] = []
        var insideAsked = Set<String>()

        var readerIsFree = 0.0
        var lanes: [(until: Double, job: Job)?] = Array(
            repeating: nil, count: DeviceFeedDefaults.visionScoringWidth
        )
        var now = 0.0
        var making: Making?
        // Read, and not enough to choose from. Time alone can make it do.
        var held: Making?
        var arrangedAt = 0
        var arrangedPosts = 0
        /// The app arranges once more at the end of a pass, whatever is new by then.
        var isOfAFirstFeed = true
        var queue: [PostSpec] = []
        /// When the arrangement began that made this queue.
        var queueBegan = 0.0
        /// What was known when the last one behind the reader began.
        var knownBefore = Set<String>()
        var isOpen = false
        // Only the words of the opening are missing.
        var isFinishing = false
        var days = OpeningDays()
        // What the globe tells meanwhile, which then leaves the opening.
        var stories: [PostSpec] = []
        var storyWorth: [String: Double] = [:]
        var storyAt = Double.infinity
        var told = Set<String>()
        var resumesAt = 0.0
        var reveal = StreamingRevealState()
        var reader = 0
        var turnsAt = Double.infinity
        var stuckSince: Double?
        var lookedBefore = 0
        var nextRerun = PassRerunSchedule.first

        var door: OpeningDoor {
            fixedDoor ?? .forAPhone(
                looking: now > 1 ? Double(known.count) / now : nil
            )
        }

        func cleared(_ posts: [PostSpec]) -> Int {
            posts.firstIndex { !$0.orderedAssetIDs.allSatisfy(words.contains) } ?? posts.count
        }
        func read(_ posts: some Sequence<PostSpec>) {
            for id in posts.flatMap(\.orderedAssetIDs) where wordsAsked.insert(id).inserted {
                toRead.append(id)
            }
        }
        var trips: [[String]] = []
        var plan = StoryPlan(assets: [], trips: [], deviceTimeZone: deviceTimeZone)
        /// Whether what comes next can be told better than when it was arranged.
        func knowsMore() -> Bool {
            plan.knowsMore(
                about: queue.dropFirst(reader + 1).prefix(StoryPlan.postsAhead),
                looked: Set(known.keys).subtracting(glanced), than: knownBefore
            )
        }
        /// The library again, the stories in front of the reader first.
        func planAnew() {
            line = plan.order(
                looked: asked.subtracting(glanced),
                ahead: queue.dropFirst(reader).flatMap(\.orderedAssetIDs)
            )
            insideAsked.formUnion(line)
        }
        /// What the last arrangement asked of a phone as quick as this.
        var rules = OpeningDoor.standard
        func arrange(around promised: [PostSpec]) {
            outcome.arrangements += 1
            if !isOpen { rules = door.after(outcome.arrangements > 1 ? rules : nil) }
            days.arrangeAgain()
            held = nil
            var took = arrangingSeconds(looked: known.count) * (isOpen ? 1.5 : 1)
            if isOpen, let settledArranging {
                took = settledArranging.least + settledArranging.perLook * Double(known.count)
            }
            let isAll = line.isEmpty && known.count == asked.count
            let ready = isOpen && !isAll ? plan.ready(
                looked: Set(known.keys), told: queue.flatMap(\.orderedAssetIDs)
            ) : Set(known.keys)
            let began = clock()
            defer {
                if !isOpen {
                    print(String(
                        format: "arranged: %d looked at, %d posts, %.2f s of processor at %.1f s",
                        known.count, making?.posts.count ?? 0,
                        Double(clock() - began) / Double(CLOCKS_PER_SEC), now
                    ))
                }
            }
            let output = self.arrange(
                known.filter { ready.contains($0.key) }, promised,
                queue.prefix(reader + 1).count { post in promised.contains { $0.id == post.id } },
                reveal.comingPostIDs, isOpen ? isAll ? .wholeLibrary : .storyByStory
                    : rules.tellsItsDays ? .firstChapter : .firstChapterInPieces
            )
            trips = output.lensClusters.filter { $0.lens == .trip }.map(\.assetIDs)
            if isOpen { knownBefore = Set(known.keys) }
            isOfAFirstFeed = !isOpen
            making = Making(
                ready: now + took, looked: known.count,
                posts: output.state.queue, startedAt: now,
                takes: output.rankingResult.unaskedTakes ?? [:],
                fuller: output.rankingResult.fullerTakes ?? [:],
                worth: output.rankingResult.worth ?? [:],
                known: Set(known.keys), promised: Set(reveal.revealedPostIDs)
            )
            making?.isLast = isOpen && isAll
            if isOpen { outcome.rebuilds.append((now, now + took)) }
            arrangedPosts = rules.choice(in: making?.posts ?? [])
            arrangedAt = known.count
        }
        /// The other takes of what the first posts show.
        func first(
            _ takes: [String: [String]], of made: Making
        ) -> [String: [String]] {
            let shown = Set(made.posts.prefix(min(smilingPosts, made.depth)).flatMap(\.orderedAssetIDs))
            return takes.filter { shown.contains($0.key) }
        }
        func gladness(of id: String) -> Double {
            known[id].map {
                WaitStories.gladness(of: $0, worth: storyWorth[id], isClip: isClip(id))
            } ?? -1
        }
        func look(at id: String, _ signal: VisionSignals?) {
            known[id] = signal
            outcome.knownAt[id] = now
            if !smiled.contains(id) { known[id]?.expression = nil }
            if !measured.contains(id) { known[id]?.framing = nil }
        }
        func measure(_ id: String) {
            measured.insert(id)
            known[id]?.framing = signals[id]?.framing
        }
        func open(on made: Making) {
            isOpen = true
            queue = made.posts
            outcome.met = Array(queue.prefix(1))
            queueBegan = made.startedAt
            reveal = StreamingRevealPolicy.open(
                reveal, assembledQueueIDs: queue.map(\.id),
                publishedDepth: cleared(queue), opensInPieces: !rules.tellsItsDays
            )
            outcome.openedAt = now
            outcome.looked = made.looked
            outcome.looksSpent = known.count
            outcome.finishing = isFinishing ? now - outcome.finishing : 0
            outcome.opening = queue
            outcome.chapter = order
            lookedBefore = known.count
            turnsAt = turns.count > 1 ? max(now + 0.7, turns[1]) : now + 0.7 + pageSeconds
            // The pass starts over at a lower priority.
            resumesAt = now + 1
            plan = StoryPlan(assets: readable, trips: trips, deviceTimeZone: deviceTimeZone)
            knownBefore = Set(known.keys)
            planAnew()
        }

        while true {
            for lane in lanes.indices {
                guard let busy = lanes[lane], busy.until <= now else { continue }
                lanes[lane] = nil
                switch busy.job {
                case .look(let id):
                    look(at: id, isClip(id) ? signals[id].map(Self.glance) : signals[id])
                    if isClip(id) { glanced.insert(id) }
                    order.append(id)
                case .inside(let id):
                    look(at: id, signals[id])
                    glanced.remove(id)
                case .words(let id):
                    words.insert(id)
                    if glanced.remove(id) != nil { look(at: id, signals[id]) }
                    measure(id)
                case .smile(let id):
                    smiled.insert(id)
                    known[id]?.expression = signals[id]?.expression
                    outcome.smiles += 1
                case .crop(let id):
                    measure(id)
                    outcome.crops += 1
                }
            }
            let nothingIsLeft = line.isEmpty && known.count == asked.count
            let published = cleared(queue)

            while !isOpen, storyAt <= now {
                storyAt = stories.isEmpty ? .infinity : now + Self.storySeconds
                guard !stories.isEmpty else { break }
                let story = stories.removeFirst()
                if let face = story.orderedAssetIDs.max(by: {
                    gladness(of: $0) < gladness(of: $1)
                }) {
                    told.insert(face)
                    outcome.told.append(face)
                }
            }
            if !isOpen, let made = making, made.ready <= now, !made.isRead {
                if stories.count < WaitStories.few {
                    storyWorth = made.worth
                    stories = WaitStories.tellable(
                        made.posts, told: told, gladness: gladness
                    )
                    // The first one is told as soon as it is read, and there is time to
                    // read the others while it stands.
                    if stories.isEmpty {
                        storyAt = .infinity
                    } else if storyAt == .infinity {
                        storyAt = now + wordSeconds + 2 * readerSeconds
                    }
                }
                making?.posts = WaitStories.holdingBack(made.posts, told: told)
                if made.posts.count > WaitStories.kept * 2 {
                    let first = Set((making?.posts ?? []).prefix(WaitStories.kept)
                        .flatMap(\.orderedAssetIDs))
                    stories.removeAll { !first.isDisjoint(with: $0.orderedAssetIDs) }
                }
            }

            if var made = making, made.ready <= now {
                if !isOpen {
                    let opening = made.posts.prefix(rules.opening(of: made.posts))
                    if !made.isRead {
                        made.depth = rules.opening(of: made.posts)
                        making?.depth = made.depth
                        making?.isRead = true
                        making?.isNamed = cleared(made.posts) >= opening.count
                        read(opening)
                        toAsk = Set(first(made.takes, of: made).values.joined())
                            .subtracting(smiled).sorted().map(Job.smile)
                            + Set(first(made.fuller, of: made).values.joined())
                            .subtracting(measured).sorted().map(Job.crop)
                        let more = OpeningDays.rest(
                            of: made.posts, assets: readable, known: made.known,
                            opening: made.depth
                        )
                        making?.missing = Set(more.missing)
                        let first = Set(more.first)
                        line = more.first.filter { !asked.contains($0) }
                            + line.filter { !first.contains($0) }
                    }
                    // One that does not know the last photographs is not read to its end for them.
                    let knowsAll = nothingIsLeft && made.looked == known.count
                    let stands = door.stands(
                        posts: rules.choice(in: made.posts), looked: made.looked, waited: now,
                        nothingIsLeft: knowsAll
                    )
                    if !isFinishing, stands,
                       knowsAll || days.mayOpen(missing: making?.missing ?? []) {
                        isFinishing = true
                        outcome.finishing = now
                        line = []
                    }
                    let inHand = cleared(made.posts)
                    if isFinishing, now >= door.atTheLatest,
                       (OpeningDoor.postsToBeginWith..<made.depth).contains(inHand) {
                        made.depth = inHand
                        making?.depth = inHand
                        wordsAsked.subtract(toRead)
                        toRead = []
                    }
                    let isAsked = first(made.takes, of: made).values.joined()
                        .allSatisfy(smiled.contains)
                        && first(made.fuller, of: made).values.joined()
                        .allSatisfy(measured.contains)
                    let isRead = inHand >= min(opening.count, made.depth) && isAsked
                    let isHappier = isRead
                        && (first(made.takes, of: made).contains { shown, others in
                            guard let mine = known[shown]?.expression else { return false }
                            return others.contains {
                                known[$0]?.expression?.maySpeak(against: mine) == true
                            }
                        } || FeedRanker.somethingFillsThePhone(
                            in: first(made.fuller, of: made), assetsByID: byID,
                            signals: known, on: .reference
                        ))
                    if isRead, making?.isNamed == false || isHappier {
                        making?.isNamed = true
                        making?.ready = now + arrangingSeconds(looked: made.looked)
                        if isHappier {
                            let again = self.arrange(
                                known.filter { made.known.contains($0.key) }, [], 0,
                                [], rules.tellsItsDays ? .firstChapter : .firstChapterInPieces
                            )
                            let posts = WaitStories.holdingBack(
                                again.state.queue, told: told
                            )
                            outcome.happier = zip(made.posts, posts).prefix(8)
                                .count { $0.orderedAssetIDs != $1.orderedAssetIDs }
                            making?.posts = posts
                            making?.takes = [:]
                            making?.fuller = [:]
                            read(posts.prefix(made.depth))
                        }
                    } else if isRead {
                        // Not the copy from before it was read: that one does not know
                        // yet what is missing of its days.
                        held = making
                        making = nil
                        if door.stands(
                            posts: rules.choice(in: made.posts), looked: made.looked, waited: now,
                            nothingIsLeft: knowsAll
                        ), isFinishing, let ready = held {
                            open(on: ready)
                        }
                    }
                } else {
                    // What the reader got to meanwhile stays, and what this one made
                    // of the same photographs gives way.
                    let promised = Set(reveal.revealedPostIDs)
                    let late = queue.filter {
                        promised.contains($0.id) && !made.promised.contains($0.id)
                    }
                    var next = StreamingRevealPolicy.keeping(
                        reached: late,
                        in: StreamingRevealPolicy.withoutCompany(
                            forReached: queue, in: made.posts, state: reveal
                        ),
                        state: reveal
                    )
                    if !late.isEmpty {
                        next = StreamingRevealPolicy.spaced(
                            next, behind: reveal.keptPostIDs.count,
                            window: configuration.occasionSpacingPositions
                        )
                    }
                    if next.count < published, !made.isLast {
                        making = nil
                    } else if cleared(next) >= min(next.count, published + (published < queue.count ? 0 : 1)) {
                        // Whoever stands at a post stays there when one behind them leaves.
                        let here = queue[reader].id
                        queue = next
                        reader = queue.firstIndex { $0.id == here } ?? min(reader, queue.count - 1)
                        queueBegan = made.startedAt
                        making = nil
                        planAnew()
                    } else {
                        read(next.prefix(cleared(next) + 2))
                    }
                }
            }

            if !isOpen, making == nil, let ready = held, door.stands(
                posts: rules.choice(in: ready.posts), looked: ready.looked, waited: now,
                nothingIsLeft: false
            ), days.mayOpen(missing: ready.missing) {
                outcome.finishing = now
                isFinishing = true
                open(on: ready)
            }

            if isOpen, now >= turnsAt {
                let published = cleared(queue)
                if reader + 1 < published {
                    if let since = stuckSince {
                        outcome.waits.append((reader + 1, now - since))
                        stuckSince = nil
                    }
                    reader += 1
                    outcome.met.append(queue[reader])
                    turnsAt = turns.count > outcome.met.count
                        ? max(now, turns[outcome.met.count]) : now + (turns.isEmpty ? pageSeconds : 1e6)
                    reveal = StreamingRevealPolicy.recordSeen(
                        state: reveal, depth: reader + 1,
                        assembledQueueIDs: queue.map(\.id), publishedDepth: published,
                        configuration: configuration, libraryIsComplete: false
                    )
                } else if published == queue.count, nothingIsLeft, making == nil,
                          arrangedAt == known.count {
                    break
                } else if stuckSince == nil {
                    stuckSince = now
                }
                if turns.isEmpty, reader + 1 >= wanted { break }
            }
            if !turns.isEmpty, isOpen, nothingIsLeft, making == nil, arrangedAt == known.count,
               outcome.met.count >= turns.count
                   || cleared(queue) == queue.count && reader + 1 >= queue.count {
                break
            }

            // A better one is due: what is still unread of this one can wait.
            let isDue = known.count > arrangedAt && (nothingIsLeft || (days.isWaiting
                ? days.areLookedAt(Set(known.keys))
                : known.count >= door.nextArrangement(
                    after: arrangedAt, posts: arrangedPosts, waited: now
                )))
            if !isOpen, !isFinishing, let made = making, made.isRead, isDue {
                wordsAsked.subtract(toRead)
                toRead = []
                toAsk = []
                making = nil
            }
            if making == nil {
                if !isOpen {
                    if isDue { arrange(around: []) }
                } else if now >= resumesAt,
                          known.count > arrangedAt || !line.isEmpty || isOfAFirstFeed {
                    let since = known.count - lookedBefore
                    let isWanted = known.count >= arrangedAt + PassRerunSchedule.worthAnother
                        && (queue.count - reader <= PassRerunSchedule.postsInHand || knowsMore())
                    if PassRerunSchedule.shouldRerun(
                        completed: since, nextRerunAt: nextRerun, readerPressure: isWanted
                    ) || nothingIsLeft {
                        nextRerun = PassRerunSchedule.advanced(
                            nextRerunAt: nextRerun, completed: since
                        )
                        let held = Set(reveal.keptPostIDs)
                        arrange(around: queue.filter { held.contains($0.id) })
                    }
                }
            }

            let isResumed = isOpen && now >= resumesAt
            if isResumed, making.map({ $0.ready > now }) ?? true, toRead.isEmpty {
                read(queue.prefix(reader + 24).dropFirst(cleared(queue)).prefix(2))
            }
            let width = isOpen ? settledLanes : lanes.count
            let isClose = isOpen && cleared(queue) - reader <= 8
            let readers = isOpen ? (isClose ? width : 1)
                : isFinishing ? width : min(width, readingLanes)
            while !isOpen || isResumed {
                let busy = lanes.compactMap { $0 }
                guard busy.count < width, let lane = lanes.firstIndex(where: { $0 == nil })
                else { break }
                let reading = busy.count {
                    switch $0.job {
                    case .words, .smile, .crop: true
                    case .look, .inside: false
                    }
                }
                var job: Job?
                if !toRead.isEmpty || !toAsk.isEmpty, reading < readers || line.isEmpty {
                    job = toRead.isEmpty
                        ? toAsk.removeFirst() : .words(toRead.removeFirst())
                }
                while job == nil, !line.isEmpty {
                    let id = line.removeFirst()
                    if asked.insert(id).inserted {
                        job = insideAsked.contains(id) && isClip(id) ? .inside(id) : .look(id)
                    } else if glanced.contains(id) {
                        job = .inside(id)
                    }
                }
                guard let job else { break }
                let looks = Double(DeviceFeedDefaults.clipSamples)
                let lookSeconds = isOpen ? settledLook ?? self.lookSeconds : self.lookSeconds
                let wordSeconds = isOpen ? settledWords ?? self.wordSeconds : self.wordSeconds
                let took: Double = switch job {
                case .look: lookSeconds
                case .inside: lookSeconds * looks
                case .words(let id): isClip(id)
                    ? (wordSeconds + lookSeconds) * looks : wordSeconds
                case .smile: smileSeconds
                case .crop: wordSeconds
                }
                let isBesideOne = making.map { $0.ready > now } ?? false
                let slower = (isOpen ? 1.5 : 1) * (isBesideOne ? drag : 1)
                var done = now + took * slower
                if case .words(let id) = job {
                    done = max(done, readerIsFree) + readerSeconds * slower
                        * (isClip(id) ? looks : 1)
                    readerIsFree = done
                }
                lanes[lane] = (done, job)
            }

            for id in reveal.revealedPostIDs where outcome.promisedAt[id] == nil {
                outcome.promisedAt[id] = now
                outcome.composedAt[id] = queueBegan
            }
            var next = min(turnsAt > now ? turnsAt : .infinity, resumesAt > now ? resumesAt : .infinity)
            if let ready = making?.ready, ready > now { next = min(next, ready) }
            if !isOpen { next = min(next, storyAt, door.nextStep(after: now) ?? .infinity) }
            for lane in lanes { next = min(next, lane?.until ?? .infinity) }
            guard next < 3_600 else { break }
            now = next
        }
        if let since = stuckSince { outcome.waits.append((reader + 1, now - since)) }
        outcome.pages = turns.isEmpty
            ? Array(queue.prefix(max(reader + 1, 12))) : outcome.met + queue.dropFirst(reader + 1)
        outcome.reached = turns.isEmpty ? reader + 1 : outcome.met.count
        outcome.endedAt = now
        return outcome
    }

    /// What one look at the picture that stands for a clip says about it.
    static func glance(_ signal: VisionSignals) -> VisionSignals {
        guard let first = signal.videoFrames.first else { return signal }
        var glance = signal
        glance.aestheticScore = first.aestheticScore
        glance.isUtility = first.isUtility
        glance.faceRects = first.faceRects
        glance.sceneLabels = first.sceneLabels
        glance.textRegionCount = first.textRegionCount
        glance.textRegionCoverage = first.textRegionCoverage
        glance.videoFrames = []
        return glance
    }
}
