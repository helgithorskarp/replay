import Foundation
import ReplayCore

/// Keeping a finished feed up to date without anybody noticing the work.
///
/// Only photographs the index has never read are read. Their posts slip in
/// behind the reader (`VisitOrder.slippingIn`); nothing already in the feed is
/// ranked again, moved or taken away, except when its photographs are gone or an
/// update knows better what one of them is.
extension AppModel {
    // MARK: What changed

    /// Compares the library with what is known, and catches up if they differ.
    func checkLibrary() {
        guard persisted.checkpoint.lastCompletedAt != nil,
              photoAuthorization == .authorized || photoAuthorization == .limited,
              libraryCheck == nil
        else { return }
        let seesAll = photoAuthorization == .authorized
        libraryCheck = Task { [weak self] in
            guard let differs = await self?.libraryDiffers(), let self
            else { return }
            guard !Task.isCancelled else { return }
            libraryCheck = nil
            libraryHasNews = differs
            if !differs, persisted.checkpoint.emptySince != nil {
                persisted.checkpoint.emptySince = nil
                saveSoon()
            }
            // They had picked all there is.
            if !differs, seesAll, persisted.checkpoint.libraryFingerprint == Self.chosenLibrary {
                persisted.checkpoint.libraryFingerprint = ""
                saveSoon()
            }
            // The running pass goes on with the list it began with, for minutes.
            if differs, isIndexing { await takeOutWhatWentWhileReading() }
            var isOwed = differs || isBehind
            if !picturesNobodyGot.ids.isEmpty {
                _ = await DeferredFetchGate.shared.reading()
                picturesNobodyGot.noteFirstConnection(DeferredFetchGate.shared.now)
            }
            // Over the network there is, iCloud was asked already.
            if !isOwed, hasDeferredFetchWork,
               askedICloudAtChange != DeferredFetchGate.shared.changes {
                isOwed = someMayBeFetched(await DeferredFetchGate.shared.reading())
            }
            guard isOwed else { return fetchWhatWaits() }
            launchIndex(reason: .libraryChange)
        }
    }

    /// Whether there is something left to do that the library says nothing about.
    var isBehind: Bool {
        libraryLooksEmpty || !feedIsWhole
            || persisted.checkpoint.hasDeferredLibraryChange || knowsANewWayToAsk
            || owesTheWalls || owedWhole != nil
            // New pictures of the post that was on screen.
            || persisted.checkpoint.unrankedAssetIDs?.isEmpty == false
            // Nobody answered about it. It is on the phone, and that can be made good now.
            || lostToTheirPosts.contains {
                !isCopy($0) && !UnopenedFiles.shared.wasAskedInVain($0)
            }
            // Photos could not open it, or said nothing. That may have been the moment, so each
            // start of the app asks once more.
            || persisted.ioFailureReasons.contains {
                $0.value == Self.unopenedReason && !UnopenedFiles.shared.contains($0.key)
                    && !UnopenedFiles.shared.wasAskedInVain($0.key)
            }
    }

    /// Whether photographs, or hearts in Photos, have come or gone since the index was written,
    /// or somebody has cropped one there or put its date or its place right.
    func libraryDiffers() async -> Bool {
        let known = persisted.assets, byID = assetsByStableID
        // What was changed on another device can take its time to get here.
        let since = (persisted.checkpoint.lastCompletedAt ?? .now).addingTimeInterval(-30 * 86_400)
        let library = photoLibrary
        // Off the main actor: a hundred thousand of them is a dropped frame.
        return await Task.detached(priority: .utility) {
            guard await library.assetIdentifiers() == Set(known.map(\.stableID)) else { return true }
            guard await library.hearts() == Set(known.lazy.filter(\.isFavorite).map(\.stableID))
            else { return true }
            var news = NewsFromPhotos()
            for record in await library.fetchMetadata(changedSince: since) {
                if let before = byID[record.stableID] { news.compare(record, with: before) }
            }
            return !news.cropped.union(news.newDay).union(news.newPlace).isEmpty
        }.value
    }

    /// The system's photo chooser has closed. What was picked is wanted now.
    func selectionMayHaveChanged() {
        photoAuthorization = photoLibrary.authorizationStatus
        cancelPendingLibraryChange()
        if persisted.checkpoint.lastCompletedAt != nil {
            checkLibrary()
        } else {
            Task {
                if await photoLibrary.visibleAssetCount > 0 { launchIndex(reason: .initial) }
            }
        }
    }

    /// Somebody gave the app a few photographs and lets it see all of them now. The few were a
    /// taste: a feed that only grew from them would go on telling a day by the one picture it
    /// knew. So they get the first feed that a new reader gets (`makeFirstChapter`), with its
    /// wait of half a minute, and the rest of the library follows behind them. What they loved,
    /// put away and have read stays, and nothing is looked at twice.
    ///
    /// Whoever only picks some more keeps the feed they have, and so does whoever had picked
    /// everything and has taken one more since.
    ///
    /// - Parameter listed: the library, where it was just read.
    /// - Returns: whether a first feed has to be made.
    @discardableResult
    func beginAgainWithAll(_ listed: [AssetRecord]? = nil) async -> Bool {
        func isDue() -> Bool {
            persisted.checkpoint.libraryFingerprint == Self.chosenLibrary
                && photoAuthorization == .authorized
                && (persisted.checkpoint.lastCompletedAt != nil
                    || persisted.feedState.streamingReveal?.isOpen == true)
        }
        // Photos can answer with nothing right after a restart. Then the pass asks again.
        guard isDue() else { return false }
        if listed == nil, await photoLibrary.visibleAssetCount <= persisted.assets.count {
            return false
        }
        var assets = listed ?? []
        if listed == nil { assets = await photoLibrary.fetchMetadata() }
        let lookedAt = persisted.checkpoint.lastCompletedAt ?? .distantFuture
        guard isDue(), assets.contains(where: {
            $0.creationDate <= lookedAt && assetsByStableID[$0.stableID] == nil
        }) else { return false }
        persisted.checkpoint.libraryFingerprint = ""
        knownFromTheFew = persisted.checkpoint.scoredAssetIDs.count
        // Their posts get other names (`takeSongsAlong`).
        let withASong = persisted.feedState.queue.filter {
            persisted.preferences.otherSongs[$0.id] != nil
        }
        persisted.checkpoint.toldWithTheirSong = (persisted.checkpoint.toldWithTheirSong ?? [])
            + withASong
        persisted.feedState.startsAgain(at: .now)
        persisted.feedState.streamingReveal = nil
        persisted.checkpoint.lastCompletedAt = nil
        persisted.checkpoint.hasDeferredLibraryChange = false
        persisted.checkpoint.unrankedAssetIDs = nil
        persisted.checkpoint.returnedAssetIDs = nil
        persisted.checkpoint.arrangedInPartAssetIDs = nil
        persisted.checkpoint.shortened = nil
        persisted.checkpoint.metInPart = nil
        revealedSpecsByID.removeAll()
        hasStableFirstFeed = false
        // Undo has no place in the new one.
        refillTask?.cancel()
        refillIsOwed = false
        justHidden = nil
        cancelShare()
        playback.suspendVideoPlayback()
        playback.transitionMusic(to: nil)
        setQueue([])
        openVisit()
        phase = .indexing
        return true
    }

    /// The songs they chose for posts of the few go along with every arrangement, for a page
    /// keeps the song it was heard with. The next one can give the post another name.
    func takeSongsOfTheFew() {
        guard let told = persisted.checkpoint.toldWithTheirSong else { return }
        takeSongsAlong(from: told)
        let feed = persisted.feedState.queue
        persisted.checkpoint.toldWithTheirSong = told.map { old in
            var post = old
            if persisted.preferences.otherSongs[old.id] == nil,
               let new = feed.first(where: { $0.tellsAll(of: old) }) { post.id = new.id }
            return post
        }
    }

    /// Before the first frame: photographs deleted since the last visit, asked
    /// only of the ones the feed would show. Bounded, because the library can
    /// be slow to answer right after a restart and the feed is not.
    func forgetPhotographsGoneFromTheFeed() async {
        let shown = Set(persisted.feedState.queue.flatMap(\.orderedAssetIDs))
        guard !shown.isEmpty else { return }
        let library = photoLibrary
        let present = await Self.answer(within: .milliseconds(400)) {
            await library.present(among: shown)
        }
        guard let present else { return }
        // Nothing there at all is a selection that was emptied, or a library
        // that could not be read. Neither is a reason to take a feed apart.
        // Where there are others it was read, and these are gone.
        if present.isEmpty, await library.visibleAssetCount == 0 {
            libraryLooksEmpty = photoAuthorization == .limited
            return
        }
        let gone = shown.subtracting(present)
        guard !gone.isEmpty else { return }
        await handOnToWhatStays(from: gone)
        persisted.assets.removeAll { gone.contains($0.stableID) }
        for id in gone { persisted.signals.removeValue(forKey: id) }
        persisted.checkpoint.scoredAssetIDs.subtract(gone)
        rebuildAssetIndex()
        let before = persisted.feedState.queue.map(\.id)
        trimDeletedPhotographs()
        goOnBehindWhatWent(from: before)
        publishPersistedState()
        saveSoon()
    }

    /// The post they left the app at is gone. They go on at the next one, as they would have
    /// with the app in front of them.
    func goOnBehindWhatWent(from before: [String]) {
        let now = persisted.feedState.queue.map(\.id)
        guard let place = launchResumePostID, !now.contains(place),
              let next = FeedPagerRules.place(of: place, in: before, now: now) else { return }
        launchResumePostID = now[next]
        UserDefaults.standard.set(now[next], forKey: Self.resumePostIDDefaultsKey)
    }

    /// What `question` answers, or nil once `limit` has passed. A fetch cannot
    /// be cancelled, so one that is late is left to finish by itself; a task
    /// group would wait for it.
    ///
    /// - Parameter stands: while it is true nobody can answer, and no time passes.
    static func answer<Value: Sendable>(
        within limit: Duration, unless stands: @escaping @Sendable () -> Bool = { false },
        _ question: @escaping @Sendable () async -> Value
    ) async -> Value? {
        let (answers, first) = AsyncStream.makeStream(of: Value?.self)
        let asking = Task { first.yield(await question()) }
        let clock = Task {
            try? await RunningTime.pass(limit, unless: stands)
            first.yield(nil)
        }
        defer {
            asking.cancel()
            clock.cancel()
        }
        for await answer in answers { return answer }
        return nil
    }

    /// Takes photographs that no longer exist out of their posts, and a post
    /// with too little left out of the feed. The post on screen waits until
    /// the reader has left it.
    func trimDeletedPhotographs() { trimDeletedPhotographs(holding: heldDeletedPostID) }

    func trimDeletedPhotographs(holding held: String?) {
        let known = assetsByStableID
        let before = persisted.feedState.queue.count
        let choices = persisted.feedState.readerChoices
        persisted.feedState.queue = persisted.feedState.queue.compactMap { post in
            let gone = Set(post.orderedAssetIDs.filter(isGone))
            guard !gone.isEmpty, post.id != held else { return post }
            return choices.stillTold(post.removing(
                gone, assets: known, deviceTimeZone: .current,
                configuration: Self.pipelineConfiguration, wereDeleted: true
            ), of: post)
        }
        // Still among the promised ones it would keep a place, and the pages the
        // reader turns to next would not be held in theirs.
        if persisted.feedState.queue.count < before { pruneRevealAfterRemoval() }
    }

    /// Deleted, whether or not the list of the library has been read again
    /// since.
    func isGone(_ id: String) -> Bool {
        assetsByStableID[id] == nil || goneWhileReading.contains(id)
    }

    /// The library changed while it was being read for the first time. That
    /// pass goes on with the list it began with, so a photograph deleted
    /// meanwhile is only kept out of the feed; the next list is without it.
    func takeOutWhatWentWhileReading() async {
        let shown = Set(persisted.feedState.queue.flatMap(\.orderedAssetIDs))
        let asked = shown.union(goneWhileReading)
        guard !asked.isEmpty else { return }
        let present = await photoLibrary.present(among: asked)
        // Nothing there at all is a library that could not be read.
        if present.isEmpty, await photoLibrary.visibleAssetCount == 0 { return }
        // Recovered meanwhile. The next arrangement may tell them.
        let back = goneWhileReading.intersection(present)
        goneWhileReading.subtract(back)
        backWhileReading.formUnion(back)
        let gone = shown.subtracting(present)
        await handOnToWhatStays(from: gone)
        takeOut(gone)
    }

    /// Photographs that had been taken out of the library and are there again. The next
    /// arrangement brings their posts, and what was on the screen before is no news.
    func oweAgain(_ back: Set<String>) {
        owe(back)
        noteReturned(back)
    }

    func noteReturned(_ back: Set<String>) {
        let seen = back.isEmpty ? back
            : back.intersection(VisitOrder.shown(in: persisted.feedState.tellingHistory))
        guard !seen.isEmpty else { return }
        persisted.checkpoint.returnedAssetIDs =
            seen.union(persisted.checkpoint.returnedAssetIDs ?? [])
    }

    func takeOut(_ gone: Set<String>) {
        guard !gone.isSubset(of: goneWhileReading) else { return }
        goneWhileReading.formUnion(gone)
        trimDeletedPhotographs()
        publishPersistedState()
        saveSoon()
    }

    /// The post on screen, which keeps what it shows until the page is turned.
    var heldDeletedPostID: String? { isSceneActive ? onScreenPostID : nil }

    /// The page was turned away from a post whose photographs may be gone, or may not be shown
    /// any more since they were cropped.
    func letGoOfDeletedPost(_ id: String?) {
        func isRefused(_ id: String) -> Bool { !isCleared(id, isNew: false) && wasRefused(id) }
        guard let post = persisted.feedState.queue.first(where: { $0.id == id })
        else { return }
        let hasRefused = persisted.checkpoint.lastCompletedAt != nil
            && post.orderedAssetIDs.contains(where: isRefused)
        guard hasRefused || post.orderedAssetIDs.contains(where: isGone) else { return }
        trimDeletedPhotographs()
        if hasRefused { cut([post.id], isRefused) }
        publishPersistedState()
        saveSoon()
    }

    /// Photographs no post may be made of: they could not be read at all, or
    /// went while the library was being read.
    ///
    /// One that was read before and would not load just now is not among them.
    /// Its post stays, and shows it again when it can.
    var unavailableAssetIDs: Set<String> {
        Set(persisted.ioFailureReasons.keys.filter {
            persisted.signals[$0] == nil
        }).union(goneWhileReading)
    }

    /// Somebody has put the day or the place of these right in Photos. Their posts say so from
    /// now on, and stay what they were: with their heart, their song and their place.
    func tellAgain(
        newDay: Set<String>, newPlace: Set<String>, before: [String: AssetRecord] = [:]
    ) async {
        let moved = newDay.union(newPlace)
        // What was put away or cut comes back in its own words.
        let choices = persisted.feedState.readerChoices
        var told = persisted.feedState.queue + choices.loved.map(\.post) + choices.hidden.map(\.post)
        told += (persisted.checkpoint.shortened ?? []).map(\.whole) + [justHidden?.slot.post].compactMap(\.self)
        told.removeAll { moved.isDisjoint(with: $0.orderedAssetIDs) }
        guard !told.isEmpty else { return }
        let (assets, signals, known) = (persisted.assets, persisted.signals, assetsByStableID)
        let own = Set(persisted.preferences.namedPlaces.values)
        let again = await Task.detached(priority: .utility) {
            let namer = newPlace.isEmpty ? nil : Self.placeNames.map {
                PlaceNamer(
                    resolver: $0, assets: assets, signals: signals,
                    placeIdentity: .build(assets: assets, deviceTimeZone: .current),
                    pinnedNames: own, deviceTimeZone: .current
                )
            }
            return told.map { post in
                // The words are written as after a deletion, here of a picture that never was.
                var whole = post
                whole.orderedAssetIDs.append("")
                whole.madeOf = nil
                var isNamedAnew = false
                if post.archetype != .thenAndNow { whole.archetype = .heroShot }
                if let namer, let facts = post.captionInputs, !facts.placeWasRead,
                   !newPlace.isDisjoint(with: post.orderedAssetIDs),
                   !own.contains(facts.placeName ?? "") {
                    let name = namer.name(for: post.orderedAssetIDs.compactMap { known[$0] })
                    whole.captionInputs?.placeName = name.town
                    whole.captionInputs?.venueName = name.venue
                    isNamedAnew = true
                }
                guard var now = whole.removing(
                    [""], assets: known, deviceTimeZone: .current,
                    configuration: Self.pipelineConfiguration
                ) else { return post }
                let members = post.orderedAssetIDs.compactMap { known[$0] }
                let earlier = members.map { before[$0.stableID] ?? $0 }
                // Over more than a week no post says it.
                if let route = Self.route(of: post, from: earlier, to: members),
                   var inputs = now.captionInputs, inputs.spanSeconds < 8 * 86_400 {
                    inputs.route = route
                    let caption = TimePlaceCaption.write(inputs: inputs)
                    (now.headline, now.subhead) = (caption.copy.headline, caption.copy.subhead)
                    (now.captionInputs, now.captionFamily) = (inputs, caption.copy.family)
                    now.captionNamesNothing = caption.namesNothing
                }
                guard isNamedAnew, let namer else { return now }
                // What it is made of has a say in whether a land is true of all of it.
                (now.archetype, now.madeOf) = (post.archetype, post.madeOf)
                return namer.finishing(now, of: members)
            }
        }.value
        func now(_ post: PostSpec) -> PostSpec {
            var post = post
            // Of one name there can be a post and the whole of it, which says other days.
            guard let new = again.first(where: {
                $0.id == post.id && $0.orderedAssetIDs == post.orderedAssetIDs
            }) else { return post }
            (post.headline, post.subhead) = (new.headline, new.subhead)
            (post.captionInputs, post.captionFamily) = (new.captionInputs, new.captionFamily)
            post.captionNamesNothing = new.captionNamesNothing
            return post
        }
        persisted.feedState.queue = persisted.feedState.queue.map(now)
        var loved = persisted.feedState.readerChoices.loved
        for at in loved.indices { loved[at].post = now(loved[at].post) }
        persisted.feedState.readerChoices.loved = loved
        var hidden = persisted.feedState.readerChoices.hidden
        for at in hidden.indices { hidden[at].post = now(hidden[at].post) }
        persisted.feedState.readerChoices.hidden = hidden
        if let slot = justHidden?.slot { justHidden?.slot.post = now(slot.post) }
        persisted.checkpoint.shortened = persisted.checkpoint.shortened?.map {
            ShortenedPost(whole: now($0.whole), after: $0.after)
        }
    }

    /// From where to where it went, unless it begins or ends somewhere else now.
    nonisolated private static func route(
        of post: PostSpec, from before: [AssetRecord], to now: [AssetRecord]
    ) -> [String]? {
        func ends(_ members: [AssetRecord]) -> [Coordinate] {
            let stops = members.filter { $0.coordinate != nil }.sorted {
                ($0.creationDate, $0.stableID) < ($1.creationDate, $1.stableID)
            }
            return [stops.first, stops.last].compactMap { $0?.coordinate }
        }
        let (was, now) = (ends(before), ends(now))
        return was.count == now.count && zip(was, now).allSatisfy {
            ReplayGeography.distanceKilometers(from: $0, to: $1) < 1
        } ? post.captionInputs?.route : nil
    }

    /// Their posts stay up, and one that nobody can read now keeps what was known of it.
    ///
    /// - Parameter mayFetch: whether iCloud is asked as well. That is behind what is new.
    private func readAgainWhatWasChanged(mayFetch: Bool, passGen: Int) async {
        guard let all = persisted.checkpoint.changedAssetIDs else { return }
        // iCloud is asked for one once a day (`isAwaited`).
        var changed = all.filter {
            persisted.signals[$0] != nil && persisted.ioFailureReasons[$0] != Self.failedFetchReason
        }.sorted()
        if !mayFetch {
            var here: [String] = []
            for id in changed where await isOnThePhone(id) { here.append(id) }
            guard passGen == passGeneration else { return }
            changed = here
        }
        guard mayFetch || !changed.isEmpty else { return }
        // The app can be ended while they come, so nothing is forgotten before.
        let wereRead = changed.filter { !needsWords($0) }
        let known = persisted.signals.filter { all.contains($0.key) }
        persisted.checkpoint.scoredAssetIDs.subtract(changed)
        unmeasurableAssetIDs.subtract(changed)
        _ = await look(at: LookLine(changed), readsHeaders: false, passGen: passGen) { _ in nil }
        _ = await read(wereRead, again: Set(wereRead), width: { scoringWidth }, passGen: passGen)
        guard passGen == passGeneration else { return }
        // The others have never been looked at.
        let left = (persisted.checkpoint.changedAssetIDs ?? []).intersection(known.keys)
        for id in left { persisted.signals[id] = known[id] }
        persisted.checkpoint.scoredAssetIDs.formUnion(changed)
        persisted.checkpoint.changedAssetIDs = left.isEmpty ? nil : left
        clearedAssetIDs.subtract(changed)
        enforceHardExclusions()
        // One that may not be shown leaves its post, and not the post the feed.
        if !changed.isEmpty { await readTheRestOfTheFeed(passGen: passGen) }
    }

    // MARK: Reading them

    /// How many new photographs to read before the first of their posts is
    /// offered, when there are many. Each later round waits for four times as
    /// many, so a thousand photographs cost three rankings and not thirty.
    private static let firstRound = 96
    /// Below this an empty feed says it is looking, in a line; from here on the
    /// wait is long enough to be shown as one.
    static let worthAWaitScreen = 24

    /// An update knows more pictures that may not stay, and the feed may still hold some.
    var owesTheWalls: Bool { persisted.checkpoint.walls != PipelineRules.walls }

    /// The pass behind a finished feed. `isOwed` says an earlier one read
    /// photographs whose posts never got in.
    func catchUp(reason: IndexReason, passGen: Int, isOwed: Bool) async {
        persisted.checkpoint.hasDeferredLibraryChange = true
        heldBack = []
        isOwedOnDisk = false
        startPassWatchdogIfNeeded()
        defer {
            indexingProgress = nil
            isLookingAtPhotos = false
        }
        let waitingInCloud = deferredAssetCount
        takeBackWhatWaited()
        var owesTheWalls = owesTheWalls
        if savedFeedIsRetired || reason == .exclusionsChanged {
            guard await remakeFeed(passGen: passGen) else { return }
            owesTheWalls = false
        }
        await readAgainWhatWasChanged(mayFetch: false, passGen: passGen)
        await readTheRestOfTheFeed(passGen: passGen)
        await putBackWhatWasCut(passGen: passGen)
        let pending = await photographsToRead()
        if await passShouldLeave(passGen: passGen, at: "catchUp.feed") { return }
        let startingIDs = Set(persisted.feedState.queue.map(\.id))
        publishPersistedState()

        let asked = reason == .manual
        // On a charger nobody waits for it, and nothing gets warm in a hand.
        let inFull = asked || reason == .background
        let owesTheWhole = inFull
            && persisted.checkpoint.arrangedInPartAssetIDs?.isEmpty == false
        let owed = persisted.checkpoint.unrankedAssetIDs?.count ?? 0
        var hasNews = !pending.isEmpty || isOwed || owed > 0 || asked || owesTheWhole || owesTheWalls
        if hasNews {
            // What comes out of iCloud takes a while, and nobody who has a feed is told
            // to wait for it.
            let away = inICloud
            let here = pending.count { !away.contains($0.stableID) }
            if posts.isEmpty, pending.count + owed >= Self.worthAWaitScreen {
                phase = .indexing
            } else {
                isLookingAtPhotos = here > 0 || posts.isEmpty && pending.count + owed > 0
            }
            guard await read(
                pending, onThePhone: here, startingIDs: startingIDs, inFull: inFull,
                isOwed: isOwed || owed > 0 || asked || owesTheWhole || owesTheWalls,
                passGen: passGen
            ) else { return }
        }
        // Whoever has just taken a photograph has it by now.
        if !posts.isEmpty { isLookingAtPhotos = false }
        await tellWholeWhatWasMetInPart(startingIDs: startingIDs, passGen: passGen)
        await readAgainWhatWasChanged(mayFetch: true, passGen: passGen)
        if await takeWhatHasComeByItself(passGen: passGen) {
            hasNews = true
            await readAgainWhatWasChanged(mayFetch: false, passGen: passGen)
            let come = await photographsToRead()
            guard await read(
                come, onThePhone: come.count, startingIDs: startingIDs, inFull: inFull,
                isOwed: true, passGen: passGen
            ) else { return }
        }
        if hasNews, deferredAssetCount < waitingInCloud, deferredDraftIsLive {
            await redraftUnread(passGen: passGen)
        }
        // Where nothing had to be arranged.
        await lookAtWhatWasPutAway(passGen: passGen)
        if await passShouldLeave(passGen: passGen, at: "catchUp") { return }
        persisted.checkpoint.hasDeferredLibraryChange = false
        // Of some it was heard after the last arrangement that no camera took them.
        heldBack.formUnion((persisted.checkpoint.unrankedAssetIDs ?? [])
            .filter { picturesInDoubt.holdsBack($0) })
        if !hasDeferredFetchWork { persisted.checkpoint.isAskedToFetch = nil }
        persisted.checkpoint.unrankedAssetIDs = heldBack.isEmpty ? nil : heldBack
        if heldBack.isEmpty, let back = persisted.checkpoint.returnedAssetIDs {
            // Those that wait for a network come in with their posts when there is one.
            let waiting = back.intersection(outOfReachAssetIDs.union(persisted.ioFailureReasons.keys))
            persisted.checkpoint.returnedAssetIDs = waiting.isEmpty ? nil : waiting
        }
        completePass()
        let values: [String: Double] = [
            "read": Double(pending.count),
            "added": Double(
                persisted.feedState.queue.lazy
                    .filter { !startingIDs.contains($0.id) }.count
            ),
            "queue": Double(persisted.feedState.queue.count),
        ]
        await FirstOpenTrace.shared.mark("catchup.done", values)
        await tellHowPicturesCame()
        await savePersisted()
        await finishOldReadings(passGen: passGen)
    }

    /// Camera headers older photographs still lack because their originals were
    /// in iCloud. The feed does not wait for them: they count the next time it
    /// is ranked.
    private func finishOldReadings(passGen: Int) async {
        var headers: [String: Bool] = [:]
        await backfillCameraHeaders(into: &headers)
        // Where the asking stopped is worth keeping and not worth writing the
        // whole index for: it goes with the next save, or on the way out.
        let hasLearned = !headers.isEmpty || !stagedOrigins.isEmpty
        applyCameraMetadataUpdates(&headers)
        if await passShouldLeave(passGen: passGen, at: "catchUp.old") { return }
        if hasLearned { await savePersisted() }
    }

    /// A finished feed's old readings give way to whatever is asked for next.
    var oldReadingsShouldYield: Bool {
        persisted.checkpoint.lastCompletedAt != nil && pendingIndexReason != nil
    }

    /// Unread photographs worth reading, in the order of `FetchOrder`. The whole library
    /// is gone through for them, beside the thread that scrolls the feed.
    private func photographsToRead() async -> [AssetRecord] {
        let assets = persisted.assets
        let looked = persisted.checkpoint.scoredAssetIDs
        let exclusions = MetadataExclusions(feedState: persisted.feedState)
        let configuration = Self.pipelineConfiguration
        let waiting = inICloud, inVain = askedForBefore
        let inDoubt = picturesNobodyGot.ids
        let told = persisted.feedState.queue.map { post in
            post.orderedAssetIDs.compactMap { assetsByStableID[$0]?.creationDate }
        }
        return await Task.detached(priority: .userInitiated) {
            FetchOrder.sorted(
                MetadataPrefilter.run(
                    assets: assets, exclusions: exclusions, configuration: configuration
                ).includedAssets.filter { !looked.contains($0.stableID) },
                waiting: waiting, inVain: inVain, inDoubt: inDoubt, told: told
            )
        }.value
    }

    /// Those that nobody could get before, as far as is known because of that.
    private var inICloud: Set<String> {
        askedForBefore.union(persisted.ioFailureReasons.keys)
    }

    /// Reads them two at a time and ranks what they make. False when the pass
    /// was abandoned; what it read is kept and the next one carries on.
    ///
    /// - Parameter here: so many at the front do not have to come out of iCloud first.
    private func read(
        _ pending: [AssetRecord], onThePhone here: Int, startingIDs: Set<String>,
        inFull: Bool, isOwed: Bool, passGen: Int
    ) async -> Bool {
        func isWorthArranging() -> Bool {
            isOwed || pending.map(\.stableID).contains {
                persisted.signals[$0] != nil && persisted.ioFailureReasons[$0] == nil
            }
        }
        var nextRound = Self.firstRound
        let newAssetIDs = Set(pending.map(\.stableID))
            .union(persisted.checkpoint.unrankedAssetIDs ?? [])
            .union(inFull ? persisted.checkpoint.arrangedInPartAssetIDs ?? [] : [])
            .union(untoldToday)
        persisted.checkpoint.unrankedAssetIDs = newAssetIDs
        waitEstimate = WaitEstimate()
        waitIsFinishing = false
        waitSaidFinishing = false
        updateWaitLine()
        let stop = await look(
            at: LookLine(pending.map(\.stableID)), readsHeaders: true, passGen: passGen
        ) { count in
            noteLooked(done: count, of: pending.count)
            // Somebody has just taken a photograph, and the others can take an hour.
            if libraryHasNews, count > here { return .atBoundary }
            guard count == nextRound || count == here, count < pending.count
            else { return nil }
            if count == nextRound { nextRound *= 4 }
            applyCameraMetadataUpdates(&stagedCameraHeaders)
            guard isWorthArranging() else { return nil }
            return await putIn(
                newAssetIDs, startingIDs: startingIDs,
                libraryIsRead: false, inFull: inFull, passGen: passGen
            ) ? nil : .atBoundary
        }
        // Before any way out: a photograph with its labels and without its
        // provenance would be ranked as if nobody had asked.
        applyCameraMetadataUpdates(&stagedCameraHeaders)
        if await passShouldLeave(passGen: passGen, at: "catchUp.read") {
            return false
        }
        guard stop == nil else {
            await savePersisted()
            return false
        }
        guard isWorthArranging() else { return true }
        waitIsFinishing = true
        updateWaitLine()
        return await putIn(
            newAssetIDs, startingIDs: startingIDs,
            libraryIsRead: true, inFull: inFull, passGen: passGen
        )
    }

    /// What was taken within a day and no post tells. One good picture may have been too little
    /// for a post when it came, and with what comes now it is not.
    private var untoldToday: [String] {
        let told = Set(persisted.feedState.queue.flatMap(\.orderedAssetIDs))
        let since = Date.now.addingTimeInterval(-VisitOrder.looksBack)
        return persisted.assets.lazy.filter { $0.creationDate > since }
            .map(\.stableID).filter { !told.contains($0) }
    }

    // MARK: Putting their posts in

    /// Ranks what is known now and slips the new posts in, each of them read
    /// first (`ReadBeforeShow`). Of a very large library only what lies around the
    /// new photographs is ranked, unless `inFull`. False when the pass was abandoned.
    private func putIn(
        _ newAssetIDs: Set<String>, startingIDs: Set<String>,
        libraryIsRead: Bool, inFull: Bool, isLast: Bool = false, passGen: Int
    ) async -> Bool {
        let place = slippingIn(startingIDs: startingIDs, newAssetIDs: newAssetIDs)
        let part = inFull ? nil : await surroundings(of: newAssetIDs)
        // What has to come out of iCloud first takes minutes when it is a lot. Then the
        // first of their posts get in, and each of the others as soon as it is read.
        let isALot = newAssetIDs.count { isCopy($0) && needsWords($0) } > Self.firstRound
        /// As they were told, before any of them was put in its place.
        var told: [PostSpec] = []
        guard let output = await rebuiltFeed(
            readingThrough: isALot ? DeviceFeedDefaults.openingPosts : .max,
            libraryIsRead: libraryIsRead, near: part,
            settled: Set(persisted.feedState.queue.map(\.id)), passGen: passGen,
            // Placed before they are read, so only posts that get in are.
            placing: {
                told = $0
                return place($0, self.persisted.feedState.queue)
            }
        ) else { return false }
        // And once more: the reader has turned pages meanwhile.
        apply(output, placing: place)
        let feed = Dictionary(grouping: persisted.feedState.queue, by: \.id)
        heldBack = told.reduce(into: []) { waiting, post in
            guard let now = feed[post.id]?.first else { return }
            waiting.formUnion(newAssetIDs.intersection(post.orderedAssetIDs)
                .subtracting(now.orderedAssetIDs).filter { !wasRefused($0) })
        }
        // What came with them stays new as long as they wait. Else a later picture of the
        // same day that did get in would make them old (`photographedSince`).
        if !heldBack.isEmpty { heldBack.formUnion(newAssetIDs.filter { !wasRefused($0) }) }
        if isALot {
            await readTheRestOfTheFeed(passGen: passGen)
            if await passShouldLeave(passGen: passGen, at: "catchUp.rest") { return false }
            // Some of them were taken by no camera, which nobody knew before.
            if !isLast, !picturesInDoubt.isEmpty {
                return await putIn(
                    newAssetIDs, startingIDs: startingIDs, libraryIsRead: libraryIsRead,
                    inFull: inFull, isLast: true, passGen: passGen
                )
            }
        }
        rememberWhatWasLeftOut(of: newAssetIDs)
        if part == nil {
            persisted.checkpoint.arrangedInPartAssetIDs = nil
        } else {
            persisted.checkpoint.arrangedInPartAssetIDs = newAssetIDs
                .union(persisted.checkpoint.arrangedInPartAssetIDs ?? [])
        }
        // The last one is saved with the stamp that finishes the pass, a moment
        // from now. The index is written whole every time.
        if !libraryIsRead { await savePersisted() }
        return true
    }

    /// The part of the library to arrange for these photographs, or nil for all.
    private func surroundings(of new: Set<String>) async -> Set<String>? {
        let assets = persisted.assets
        let shown = Set(persisted.feedState.queue.flatMap(\.orderedAssetIDs))
        return await Task.detached(priority: .utility) {
            Surroundings.of(new, shown: shown, in: assets)
        }.value
    }

    /// The post the reader is at: the one on screen, the last one when they
    /// are behind it, or the one the feed will open on.
    func readerPlace(in queue: [PostSpec]) -> String? {
        readerIsAtTheEnd
            ? queue.last?.id
            : onScreenPostID ?? UserDefaults.standard
                .string(forKey: Self.resumePostIDDefaultsKey)
    }

    /// How a finished run's posts join the feed somebody is holding.
    func slippingIn(
        startingIDs: Set<String>, newAssetIDs: Set<String> = []
    ) -> ([PostSpec], [PostSpec]) -> [PostSpec] {
        { [self] result, current in
            // Of the arriving ones too: what is left of a post somebody has read is
            // not news either.
            let readAt = VisitOrder.readDates(
                queue: current + result,
                tellingHistory: persisted.feedState.tellingHistory,
                since: persisted.feedState.readThroughAt
            )
            return VisitOrder.slippingIn(
                result,
                into: current,
                startingIDs: startingIDs,
                visibleID: readerPlace(in: current),
                newAssetIDs: newAssetIDs,
                shown: VisitOrder.shown(in: persisted.feedState.tellingHistory),
                returned: persisted.checkpoint.returnedAssetIDs ?? [],
                // As many as have left. An empty feed takes what there is.
                others: current.isEmpty
                    ? result.count
                    : (feedLength ?? current.count) - current.count,
                isUnread: { readAt[$0.id] == nil }
            )
        }
    }

    /// An update has changed the rules, or the reader the year it begins with, so the
    /// whole feed is made again from what is already known about the photographs, and
    /// shown when it is done.
    func remakeFeed(passGen: Int) async -> Bool {
        waitIsFinishing = true
        updateWaitLine()
        persisted.feedState.startsAgain(at: .now)
        persisted.checkpoint.shortened = nil
        // In the order of a new visit whatever the hour: there is no old place
        // in a new feed to go back to.
        let lastVisitAt = lastActiveAt
        // Without Wi-Fi nobody can read what lies in iCloud only, and the new feed is made
        // without it. Unless that is written down its posts never come. The network may come
        // or go while the feed is made, so it is asked before and after.
        rememberWhatWasLeftOut()
        // Its first posts are read before it opens, the others behind it. Of a large library
        // one arrangement takes long enough, and there would be up to five.
        var opening: ArraySlice<PostSpec> = []
        var readingSince: ContinuousClock.Instant?
        guard let output = await rebuiltFeed(
            readingThrough: DeviceFeedDefaults.openingPosts, passGen: passGen,
            placing: {
                let ordered = self.inVisitOrder($0, lastVisitAt: lastVisitAt)
                let readAt = VisitOrder.readDates(
                    queue: ordered, tellingHistory: self.persisted.feedState.tellingHistory,
                    since: self.persisted.feedState.readThroughAt
                )
                // Posts that were read go to the end, which brings a hard day forward.
                let placed = OpeningOnThePhone.placing(
                    ordered,
                    isHere: { !self.isSceneActive || self.isOnThePhone($0) },
                    isRead: { readAt[$0.id] != nil },
                    hardDays: HardDays(
                        assets: self.assetsByStableID, signals: self.persisted.signals
                    )
                )
                opening = placed.prefix(DeviceFeedDefaults.openingPosts)
                readingSince = readingSince ?? .now
                return placed
            },
            // As on the very first open, nobody waits longer than that for what is in iCloud.
            // A night has the time.
            isEnough: {
                self.isSceneActive
                    && readingSince.map { .now - $0 > Self.patienceWithICloud } == true
                    && self.depthInHand(of: opening)
                        >= min(OpeningDoor.postsToBeginWith, opening.count)
            },
            patience: 2
        ) else { return false }
        let old = persisted.feedState.queue
        apply(output)
        // Every day has been told anew.
        persisted.checkpoint.metInPart = nil
        takeSongsAlong(from: old)
        rememberWhatWasLeftOut()
        openVisit()
        await savePersisted()
        return true
    }

    /// Photographs came down from iCloud after the feed was finished without
    /// them. While nobody is looking, everything unread is ranked once more
    /// with all of them; what was read stays as it was.
    func redraftUnread(passGen: Int) async {
        guard !isSceneActive else { return }
        let left = leftAt
        let queue = persisted.feedState.queue
        let readAt = VisitOrder.readDates(
            queue: queue, tellingHistory: persisted.feedState.tellingHistory,
            since: persisted.feedState.readThroughAt
        )
        // Whoever turned back to what they read yesterday still has the post this visit opened on
        // behind it, and what stands between the two. Whoever has not turned a page yet is at the
        // one on the screen, and nobody has written that down.
        let places = [
            UserDefaults.standard.string(forKey: Self.resumePostIDDefaultsKey),
            UserDefaults.standard.stringArray(forKey: Self.openingDefaultsKey)?.first,
            onScreenPostID,
        ].compactMap(\.self)
        let place = queue.last { places.contains($0.id) }?.id
        let kept = queue.filter { readAt[$0.id] != nil || places.contains($0.id) }
        let keptIDs = Set(kept.map(\.id))
        guard let output = await rebuiltFeed(
            readingThrough: .max, around: kept, settled: keptIDs, passGen: passGen
        ) else { return }
        // Somebody came back while it worked, if only for a moment, and read on or began a
        // new visit. They keep the feed they have, which already holds the new photographs.
        guard !isSceneActive, leftAt == left, !Task.isCancelled else { return }
        apply(output) { result, current in
            Self.redrafted(result, keeping: keptIDs, place: place, in: current)
        }
    }

    /// The reader comes back to `place` or before it. What stood before it stays there, what was
    /// ranked anew follows it, and what they have read comes after that.
    static func redrafted(
        _ result: [PostSpec], keeping keptIDs: Set<String>, place: String?,
        in current: [PostSpec]
    ) -> [PostSpec] {
        let end = current.firstIndex { $0.id == place }.map { $0 + 1 } ?? 0
        let before = keptIDs.intersection(current.prefix(end).map(\.id))
        return result.filter { before.contains($0.id) }
            + result.filter { !keptIDs.contains($0.id) }
            + result.filter { keptIDs.contains($0.id) && !before.contains($0.id) }
    }
}

/// What somebody has done in Photos to pictures the app knows. An album is none of it.
struct NewsFromPhotos: Sendable {
    /// Those with a heart now, and those that were cropped or turned.
    var marked: Set<String> = [], cropped: Set<String> = []
    var newDay: Set<String> = [], newPlace: Set<String> = []
    /// Those that the list before did not have.
    var arrived: Set<String> = []

    mutating func compare(_ now: AssetRecord, with known: AssetRecord) {
        let id = now.stableID
        if now.isFavorite, !known.isFavorite { marked.insert(id) }
        if (now.pixelWidth, now.pixelHeight) != (known.pixelWidth, known.pixelHeight) {
            cropped.insert(id)
        }
        // The index keeps no more than a thousandth of a second.
        if abs(now.creationDate.timeIntervalSince(known.creationDate)) > 1 { newDay.insert(id) }
        if now.coordinate != known.coordinate { newPlace.insert(id) }
    }
}
