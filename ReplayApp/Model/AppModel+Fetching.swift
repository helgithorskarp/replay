import ReplayCore
import UIKit

/// Photographs nobody has looked at yet, because the phone has no picture of them at
/// all. They come down from the reader's own iCloud behind a finished feed.
///
/// What comes is a small picture, as large as the judge wants it, and of a clip its
/// poster. The larger one is only fetched for what a post is made of
/// (`AppModel+Reach`).
extension AppModel {
    // MARK: May it

    /// Whether a pass may download from the reader's own iCloud. Never the first one,
    /// and never on a metered network.
    nonisolated static func passMayFetch(
        reason: IndexReason,
        waiting: Int,
        hasFinishedAPass: Bool,
        isOpen: Bool,
        isFull: Bool = false,
        reading: DeferredFetchGate.Reading
    ) -> Bool {
        waiting > 0 && hasFinishedAPass
            && mayFetch(reason: reason, isOpen: isOpen, isFull: isFull, reading: reading)
    }

    /// By itself only on a charger, or while Replay is open on a phone that can spare
    /// it, and never where there is no room to write down what is learned: every start
    /// would download it again. Somebody who asks for it has decided that for themselves,
    /// but never which network it is.
    nonisolated static func mayFetch(
        reason: IndexReason?, isOpen: Bool, isFull: Bool = false,
        reading: DeferredFetchGate.Reading
    ) -> Bool {
        guard reading.hasUnmeteredNetwork else { return false }
        return reason == .manual || reason == .fetchWaiting
            || !isFull && (reading.hasExternalPower || (isOpen && reading.canSpareIt))
    }

    /// Whom the running pass works for, or the next one would. A tap on "Fetch over Wi-Fi"
    /// holds until it is done, whatever began the pass. On a full phone it holds for the pass
    /// it began: nothing can be kept there, and every start would download the same again.
    var whoAsks: IndexReason? {
        let isByItself = [nil, .initial, .libraryChange].contains(passRunningReason)
        return isByItself && persisted.checkpoint.isAskedToFetch == true && !storageIsFull
            ? .fetchWaiting : passRunningReason
    }

    /// Whether the running pass may go on downloading. Any of it can end in the middle
    /// of one: Wi-Fi, the charger or the battery. What was left then waits for the next
    /// pass: a permission that came back halfway would count the photos skipped meanwhile
    /// as broken. Nobody is skipped while the reader looks at another app
    /// (`waitToBeInFront`).
    func mayStillFetch(
        _ reading: DeferredFetchGate.Reading = DeferredFetchGate.shared.lastKnownReading,
        isOpen: Bool? = nil
    ) -> Bool {
        func may(isOpen: Bool) -> Bool {
            Self.mayFetch(
                reason: whoAsks, isOpen: isOpen, isFull: storageIsFull,
                reading: reading
            )
        }
        let isOpen = isOpen ?? self.isOpen
        // Nobody comes back in the night.
        if indexingAllowsNetworkFetch, !may(isOpen: isOpen || passRunningReason != .background) {
            indexingAllowsNetworkFetch = false
        }
        return indexingAllowsNetworkFetch && may(isOpen: isOpen)
    }

    /// A pass that may only download while the app is in front stands still behind another
    /// one. It would run through the rest of the library without a network, and all of that
    /// would wait for another pass.
    func waitToBeInFront() async {
        while !mayStillFetch(), indexingAllowsNetworkFetch, !Task.isCancelled {
            // What was on its way when they left is asked for once more after this pass.
            askedICloudAtChange = nil
            notePassHeartbeat()
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// On screen, or under a message that covers it for a moment.
    var isOpen: Bool { !isInBackground() }

    // MARK: By itself

    /// Fetches what waits as soon as the phone can spare it: after a pass that was not
    /// allowed to, and when Wi-Fi comes, the phone is charged or has cooled down.
    ///
    /// Once for every such change. What still waits after a pass that did ask iCloud was
    /// not given out, and asking again at once would go on for as long as the app is
    /// open.
    func fetchWhatWaits() {
        guard isOpen, !storageIsFull, persisted.checkpoint.lastCompletedAt != nil,
              photoAuthorization == .authorized || photoAuthorization == .limited,
              !isIndexing, passLaunchInFlight == nil
        else { return }
        guard hasDeferredFetchWork,
              askedICloudAtChange != DeferredFetchGate.shared.changes,
              someMayBeFetched(DeferredFetchGate.shared.lastKnownReading)
        else { return askForOneThatNobodyGot() }
        launchIndex(reason: .libraryChange)
    }

    /// iCloud was silent when the app was open the last time, and nobody can tell whether the
    /// phone is somewhere else now. The newest is asked for, once in every program. If it comes
    /// the others are due at once, and if not they wait as they did. One that has come to the
    /// phone by itself says nothing about iCloud, so the next one is asked for.
    private func askForOneThatNobodyGot() {
        guard Self.mayFetch(
            reason: whoAsks ?? .libraryChange, isOpen: true,
            reading: DeferredFetchGate.shared.lastKnownReading
        ) else { return }
        let waiting = picturesNobodyGot.takeHearsay().filter(didNotCome)
            .compactMap { assetsByStableID[$0] }.filter { $0.mediaType != .video }
            .sorted { ($0.creationDate, $0.stableID) > ($1.creationDate, $1.stableID) }
        guard !waiting.isEmpty else { return }
        let pictures = picturesToRead
        Task {
            var someAreHere = false
            for id in waiting.map(\.stableID) {
                guard let picture = await Self.whileThereIsWiFi({
                    await pictures.photograph(id, true)
                }) else { break }
                if picture.wasFetched {
                    noteThatICloudAnswers()
                    return fetchWhatWaits()
                }
                someAreHere = true
            }
            if someAreHere, !isIndexing, passLaunchInFlight == nil {
                launchIndex(reason: .libraryChange)
            }
        }
    }

    /// What was begun on Wi-Fi ends with it.
    nonisolated private static func whileThereIsWiFi(
        _ ask: @escaping @Sendable () async -> ReadablePicture?
    ) async -> ReadablePicture? {
        await withTaskGroup(of: ReadablePicture?.self) { group in
            group.addTask(operation: ask)
            group.addTask {
                while !Task.isCancelled,
                      await DeferredFetchGate.shared.lastKnownReading.hasUnmeteredNetwork {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }

    /// What is learned can be written down again, so what was given up for it is due.
    func roomCameBack() {
        askedICloudAtChange = nil
        fetchWhatWaits()
    }

    /// None of the library was on the phone, and now it may come. That is a first feed
    /// like any other, so it is made like one: of the best days there are, and not of the
    /// newest photographs.
    func beginAgainIfNothingWasHere() {
        guard persisted.feedState.queue.isEmpty, !indexingAllowsNetworkFetch || mayStillFetch(),
              deferredAssetCount >= Self.worthAWaitScreen else { return }
        persisted.checkpoint.lastCompletedAt = nil
        persisted.checkpoint.shortened = nil
        persisted.feedState.streamingReveal = nil
        hasStableFirstFeed = false
        putBackWhatNobodyLookedAt()
    }

    /// Whether a pass that nobody asked for would bring some of what waits.
    func someMayBeFetched(_ reading: DeferredFetchGate.Reading) -> Bool {
        someCanBeRead(over: reading) || Self.passMayFetch(
            reason: whoAsks ?? .libraryChange,
            waiting: awaitedAssetCount,
            hasFinishedAPass: persisted.checkpoint.lastCompletedAt != nil,
            isOpen: isOpen, isFull: storageIsFull, reading: reading
        )
    }

    /// Whether they come as soon as there is Wi-Fi. A phone that has little battery left,
    /// or saves it, waits for the charger, and a full one until somebody asks.
    var joinByThemselves: Bool {
        guard !storageIsFull else { return false }
        let reading = DeferredFetchGate.shared.lastKnownReading
        return reading.hasExternalPower || reading.canSpareIt
    }

    // MARK: What did not come

    /// One download that fails is that photograph's fault. This many in a row, and
    /// it is the connection: Wi-Fi without internet, or iCloud not answering.
    nonisolated static let failedFetchesInARow = 8

    /// Whether a photograph that was waiting in iCloud came.
    ///
    /// Asking on would take hours and use up every photograph's one try, after
    /// which nobody asks for them again. Those that have not been asked for go on
    /// waiting for the next pass.
    ///
    /// One that did not come the last time either says nothing: a file that is
    /// damaged never comes, and a handful of those would stop every pass before
    /// it reached the others.
    func noteFetch(of id: String, came: Bool) {
        if came { noteThatICloudAnswers() } else if !saysSomething(id) { return }
        fetchesFailedInARow = came ? 0 : fetchesFailedInARow + 1
        if fetchesFailedInARow >= Self.failedFetchesInARow { indexingAllowsNetworkFetch = false }
    }

    /// Nothing came when iCloud was asked the last time, or nothing any more, and it is still
    /// the same network. The next try starts from the beginning, and another network has one.
    var iCloudDidNotAnswer: Bool {
        let gate = DeferredFetchGate.shared, inDoubt = picturesNobodyGot.ids
        guard !isIndexing, gate.lastKnownReading.hasUnmeteredNetwork else { return false }
        // They stay in doubt behind a pass that asked for nothing, until something comes.
        if inDoubt.contains(where: {
            picturesNobodyGot.isInDoubt($0, over: gate.now) && speaksOfICloud($0)
        }) { return true }
        // So many in a row are the connection, unless all of them were put off before.
        return askedICloudAtChange == gate.changes
            && (picturesNobodyGot.isAnswered || inDoubt.isEmpty)
            && (fetchesFailedInARow >= Self.failedFetchesInARow || fetchesToRead.connectionIsDead)
    }

    /// Whether iCloud is silent when this one does not come. One that was put off for a day did
    /// not come while others did, and may be broken. A film is large and can be too slow. Of a
    /// clip nobody has looked at only the poster was asked for, and that is a small picture.
    private func speaksOfICloud(_ id: String) -> Bool {
        persisted.ioFailureReasons[id] != nil && persisted.checkpoint.didNotComeAt?[id] == nil
            && !(assetsByStableID[id]?.mediaType == .video && isCopy(id))
    }

    /// Behind the lock screen iCloud answers nobody, and when the app wakes up all the
    /// answers are late at once. That is no photograph's fault, and it says nothing about
    /// the connection.
    var wasJustAsleep: Bool {
        isLeftAlone || wokeUpAt.map { ContinuousClock.now - $0 < .seconds(60) } ?? false
    }

    /// What was asked for in vain waits like the rest a day later, and when somebody asks
    /// again. Without it only their second tap asked for anything.
    func waitAgainForWhatDidNotCome(atOnce: Bool = true) {
        for id in persisted.ioFailureReasons.keys
        where didNotCome(id) && (atOnce || isAwaited(id)) {
            persisted.ioFailureReasons[id] = Self.deferredFetchReason
        }
    }

    /// iCloud was asked for it in vain, and somebody still wants to look at it or read it.
    func didNotCome(_ id: String) -> Bool {
        persisted.ioFailureReasons[id] == Self.failedFetchReason && isStillToBeRead(id)
            && assetsByStableID[id].map(Self.isTooLongToFetch) != true
    }

    /// Never yet, or not since it was cropped in Photos.
    func isStillToBeRead(_ id: String) -> Bool {
        needsWords(id) || persisted.checkpoint.changedAssetIDs?.contains(id) == true
    }

    /// Whether the next pass that may would ask iCloud for it.
    func isAwaited(_ id: String) -> Bool {
        if persisted.ioFailureReasons[id] == Self.deferredFetchReason { return true }
        let asked = persisted.checkpoint.didNotComeAt?[id] ?? .distantPast
        return didNotCome(id) && Date.now.timeIntervalSince(asked) > 86_400
            && !picturesNobodyGot.isInDoubt(id, over: DeferredFetchGate.shared.now)
    }

    /// iCloud was asked for it and did not give it out.
    func noteInVain(_ id: String) {
        if picturesNobodyGot.noteFailure(of: id, over: DeferredFetchGate.shared.now) {
            putOffForADay(id)
        }
        persisted.checkpoint.nobodyGotAt = picturesNobodyGot.askedAt
    }

    func putOffForADay(_ id: String) {
        persisted.checkpoint.didNotComeAt = (persisted.checkpoint.didNotComeAt ?? [:])
            .merging([id: .now]) { $1 }
    }

    /// To find out takes no network.
    func isOnThePhone(_ id: String) async -> Bool {
        assetsByStableID[id]?.mediaType == .video
            ? await picturesToRead.film(id, false) != nil
            : await picturesToRead.photograph(id, false) != nil
    }

    /// What lay in iCloud only may have come to the phone since, because somebody opened it in
    /// Photos. To find out takes no network, so some are asked about in every pass, behind what
    /// is new. True when some have.
    func takeWhatHasComeByItself(passGen: Int) async -> Bool {
        var hasCome = false
        let away = persisted.ioFailureReasons.filter {
            $0.value == Self.deferredFetchReason || $0.value == Self.failedFetchReason
        }.keys.sorted().shuffled().prefix(200)
        let start = ContinuousClock.now
        for id in away where ContinuousClock.now - start < .seconds(5) && !libraryHasNews {
            let isHere = await isOnThePhone(id)
            guard !Task.isCancelled, passGen == passGeneration else { return false }
            guard isHere else { continue }
            persisted.ioFailureReasons[id] = nil
            persisted.checkpoint.copies?.remove(id)
            hasCome = true
            if persisted.signals[id] == nil {
                persisted.checkpoint.scoredAssetIDs.remove(id)
            } else if needsWords(id) { owe([id]) }
        }
        if hasCome {
            isOwedOnDisk = false
            await writeDownWhatIsOwed()
        }
        return hasCome
    }
}

/// In which order photographs come down. There can be thousands, and the reader may have
/// closed the app before the last one.
enum FetchOrder {
    /// Days of one post that are this close belong together, and so do those between
    /// them: a trip has days without a photograph.
    static let daysOfOneOccasion = 3

    /// Those that are on the phone, then what was taken on the days the feed already
    /// tells of, then all else, then what was asked for in vain, and at the end what nobody
    /// got when nothing came at all. The newest first each time.
    ///
    /// - Parameter told: for every post, when its photographs were taken.
    static func sorted(
        _ pending: [AssetRecord], waiting: Set<String>, inVain: Set<String> = [],
        inDoubt: Set<String> = [], told: [[Date]], calendar: Calendar = .current
    ) -> [AssetRecord] {
        let days = waiting.isEmpty ? [] : days(of: told, calendar: calendar)
        func turn(_ record: AssetRecord) -> Int {
            guard waiting.contains(record.stableID) else { return 0 }
            if inDoubt.contains(record.stableID) { return 4 }
            if inVain.contains(record.stableID) { return 3 }
            return days.contains(calendar.startOfDay(for: record.creationDate)) ? 1 : 2
        }
        return pending.map { (turn($0), $0) }.sorted {
            if $0.0 != $1.0 { return $0.0 < $1.0 }
            return ($0.1.creationDate, $0.1.stableID) > ($1.1.creationDate, $1.1.stableID)
        }.map(\.1)
    }

    private static func days(of told: [[Date]], calendar: Calendar) -> Set<Date> {
        var all: Set<Date> = []
        for post in told {
            var last: Date?
            for day in Set(post.map { calendar.startOfDay(for: $0) }).sorted() {
                all.insert(day)
                if let last, let apart = calendar.dateComponents([.day], from: last, to: day).day,
                   apart <= daysOfOneOccasion {
                    for step in 1..<max(1, apart) {
                        calendar.date(byAdding: .day, value: step, to: last)
                            .map { _ = all.insert(calendar.startOfDay(for: $0)) }
                    }
                }
                last = day
            }
        }
        return all
    }
}
