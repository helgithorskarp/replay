import AVFoundation
import Foundation
import ReplayCore

/// Photographs whose originals are only in iCloud.
///
/// On a phone that saves space that is most of a large library. The phone keeps a
/// small copy of each (`PictureLadder`), and they are judged by it like all others. But
/// nobody can read off it whether something is somebody's papers, so before one is
/// shown a larger picture is fetched, over Wi-Fi only. Without Wi-Fi the feed is made of
/// the photographs that are here. The others wait with everything that is known about
/// them, and their posts come in when there is a network (`takeBackWhatWaited`).
extension AppModel {
    // MARK: Looking

    /// Goes up when `PictureWay` learns a way to ask that may bring what was not
    /// found before.
    nonisolated static let waysOfAsking = 1

    /// Whether some of the photographs that wait were never asked for in all the ways
    /// there are now.
    var knowsANewWayToAsk: Bool {
        hasDeferredFetchWork
            && (persisted.checkpoint.waysOfAsking ?? 0) < Self.waysOfAsking
    }

    /// Puts the photographs that wait back among those to look at, once for every new
    /// way of asking. It needs no network, so it waits for none.
    ///
    /// - Returns: how many.
    func askAgainOnThePhone() -> Int {
        defer { persisted.checkpoint.waysOfAsking = Self.waysOfAsking }
        return knowsANewWayToAsk ? putBackWhatNobodyLookedAt() : 0
    }

    /// - Returns: how many.
    @discardableResult
    func putBackWhatNobodyLookedAt() -> Int {
        putBack { id, reason in
            reason == Self.deferredFetchReason
                || reason == Self.unopenedReason && UnopenedFiles.shared.isPartUnheard(id)
        }.count
    }

    /// Only those that Photos said nothing about.
    ///
    /// - Parameter toAnybody: and nothing to anybody else at the time.
    @discardableResult
    func putBackWhatPhotosDidNotSay(toAnybody: Bool = false) -> [String] {
        putBack { id, reason in
            reason == Self.unopenedReason && UnopenedFiles.shared.isPartUnheard(id)
                && !(toAnybody && UnopenedFiles.shared.wasAskedInVain(id))
        }
    }

    private func putBack(_ isMeant: (_ id: String, _ reason: String) -> Bool) -> [String] {
        var again: [String] = []
        for (id, reason) in persisted.ioFailureReasons
        where persisted.signals[id] == nil && isMeant(id, reason) {
            guard persisted.checkpoint.scoredAssetIDs.remove(id) != nil else { continue }
            again.append(id)
            // They count as waiting until they have been found. A feed that was never
            // finished leaves out whatever has a reason, and has to forget it.
            if persisted.checkpoint.lastCompletedAt == nil {
                persisted.ioFailureReasons.removeValue(forKey: id)
            }
        }
        return again
    }

    /// Which ways brought how many pictures, how large they were, and how many
    /// megabytes came over Wi-Fi meanwhile, for whatever reason.
    func tellHowPicturesCame() async {
        guard var line = PictureWays.shared.newLine() else { return }
        let received = DeferredFetchGate.receivedOverWiFi
        // It starts at zero again after four gigabytes.
        if let received, let before = receivedWhenTold {
            line["wifi.mb"] = Double(received &- before) / 1_000_000
        }
        receivedWhenTold = received
        await FirstOpenTrace.shared.mark("pictures.came", line)
    }

    /// One was looked at. Without a network that brings a larger picture of it, it goes
    /// on waiting.
    func noteLooked(at id: String, isCopy: Bool) {
        // That Photos was silent about the original does not say where it is. It is asked for
        // again before the photograph is shown.
        guard isCopy, !UnopenedFiles.shared.isUnheard(id) else {
            persisted.checkpoint.copies?.remove(id)
            return
        }
        rememberCopy(id)
        if needsWords(id), UnopenedFiles.shared.contains(id) {
            persisted.ioFailureReasons[id] = Self.unopenedReason
        } else if needsWords(id), !mayFetchToRead {
            persisted.ioFailureReasons[id] = Self.deferredFetchReason
        }
    }

    private func rememberCopy(_ id: String) {
        // In place: thousands of them come one by one.
        if persisted.checkpoint.copies == nil { persisted.checkpoint.copies = [] }
        persisted.checkpoint.copies?.insert(id)
    }

    func isCopy(_ id: String) -> Bool {
        persisted.checkpoint.copies?.contains(id) == true
    }

    /// Whether nothing of this post has to come out of iCloud before it is shown.
    func isOnThePhone(_ post: PostSpec) -> Bool {
        !post.orderedAssetIDs.contains { isCopy($0) && needsWords($0) }
    }

    // MARK: Waiting

    /// Whether a picture that words can be read off may come out of iCloud now. That is
    /// only asked for photographs a post is about to be shown with, a few hundred of
    /// the thousands there are.
    var mayFetchToRead: Bool {
        DeferredFetchGate.shared.lastKnownReading.hasUnmeteredNetwork
            && !fetchesToRead.connectionIsDead
    }

    /// It was judged by its small copy, and nobody has read it.
    func waitsToBeRead(_ id: String) -> Bool {
        persisted.signals[id] != nil && needsWords(id)
    }

    /// Nobody can read one that is somewhere else or does not open.
    nonisolated static let reasonsOfThoseAway: Set<String> = [
        deferredFetchReason, failedFetchReason, unopenedReason,
    ]

    /// Photographs no post is made of, because nobody could read them before it is
    /// shown.
    var outOfReachAssetIDs: Set<String> {
        var away = Set(persisted.ioFailureReasons.lazy
            .filter { Self.reasonsOfThoseAway.contains($0.value) && self.waitsToBeRead($0.key) }
            .map(\.key))
        if !mayFetchToRead, let copies = persisted.checkpoint.copies {
            away.formUnion(copies.lazy.filter(waitsToBeRead))
        }
        return away
    }

    /// The feed goes on without them, and they count as waiting until it has them.
    ///
    /// - Parameter ids: those it was made of. Nil is all.
    func rememberWhatWasLeftOut(of ids: Set<String>? = nil) {
        for id in outOfReachAssetIDs
        where persisted.ioFailureReasons[id] == nil && ids?.contains(id) != false {
            persisted.ioFailureReasons[id] = Self.deferredFetchReason
        }
    }

    /// There is a network, and those that were left out for the lack of one are
    /// photographs like any others. A finished feed owes them their posts.
    ///
    /// - Returns: which.
    @discardableResult
    func takeBackWhatWaited() -> Set<String> {
        guard mayFetchToRead else { return [] }
        let takesAll = mayTakeBack(over: DeferredFetchGate.shared.lastKnownReading)
        // These were chosen already, and every pass asks for them once.
        let ofPosts = lostToTheirPosts
        let back = Set(persisted.ioFailureReasons.filter { id, reason in
            ofPosts.contains(id)
                ? assetsByStableID[id].map(Self.isTooLongToFetch) != true
                    && (reason != Self.failedFetchReason || isAwaited(id))
                : takesAll && reason == Self.deferredFetchReason && waitsToBeRead(id)
        }.keys)
        for id in back { persisted.ioFailureReasons.removeValue(forKey: id) }
        if persisted.checkpoint.lastCompletedAt != nil { owe(back) }
        return back
    }

    /// The next arrangement brings their posts.
    func owe(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        persisted.checkpoint.unrankedAssetIDs =
            ids.union(persisted.checkpoint.unrankedAssetIDs ?? [])
    }

    /// Of one that was known and came to be read the journal does not say that it is owed its
    /// post. The index does, and is written when the first of them is here: the app can be ended
    /// any time.
    func writeDownWhatIsOwed() async {
        guard !isOwedOnDisk, persisted.checkpoint.lastCompletedAt != nil,
              persisted.checkpoint.unrankedAssetIDs?.isEmpty == false else { return }
        isOwedOnDisk = true
        await savePersisted()
    }

    /// Behind a finished feed they wait for a phone that can spare it, for the charger or
    /// for somebody who asks, as Settings says. A feed that is being made, or made anew,
    /// takes what it can get.
    private func mayTakeBack(over reading: DeferredFetchGate.Reading) -> Bool {
        let isFinished = persisted.checkpoint.lastCompletedAt != nil && !savedFeedIsRetired
            && passRunningReason != .exclusionsChanged
        return isFinished
            ? Self.mayFetch(
                reason: whoAsks, isOpen: true, isFull: storageIsFull, reading: reading
            )
            : reading.hasUnmeteredNetwork
    }

    /// Whether a pass could take some back.
    func someCanBeRead(over network: DeferredFetchGate.Reading) -> Bool {
        mayTakeBack(over: network) && persisted.ioFailureReasons.contains {
            isAwaited($0.key) && waitsToBeRead($0.key)
        }
    }

    // MARK: Whether a camera took it

    /// Whether it is worth fetching a photograph's file to see if a camera wrote it.
    ///
    /// A picture that was sent or saved names none, and that is most of what gives it
    /// away. A place says as much as the file does, and so does the other half of a Live
    /// Photo larger than a screen. Of those with neither, the large ones were nearly all
    /// taken by a camera, and they are the ones that cost something. What is left is about
    /// one shown photograph in five, and that keeps nearly as much out of the feed as asking
    /// for all.
    nonisolated static func wantsItsCamera(_ record: AssetRecord) -> Bool {
        let origin = record.provenance
        return record.mediaType != .video && !origin.headerWasRead
            && !origin.hasCaptureCoordinate && !origin.statesAcquisition
            && record.pixelWidth * record.pixelHeight < ProvenanceVerdict.asLargeAsACamera
    }

    /// Whether its file may come out of iCloud now.
    func mayFetchItsFile(_ id: String) -> Bool {
        mayFetchToRead && !filesToRead.connectionIsDead && !askedForTheirFile.contains(id)
            && assetsByStableID[id].map(Self.wantsItsCamera) == true
    }

    /// Of these photographs, those that were read before and that nobody will ask when it
    /// is their turn, because there is nothing left to read.
    func unjudged(among ids: [String]) -> Set<String> {
        guard mayFetchToRead else { return [] }
        return Set(ids.filter { !needsWords($0) && mayFetchItsFile($0) })
    }

    /// - Parameter came: whether the file said anything.
    func noteFile(of id: String, came: Bool) {
        askedForTheirFile.insert(id)
        filesToRead.note(came: came)
        if came { noteThatICloudAnswers() }
    }

    /// The phone is asked first, so only what comes after that came out of iCloud, and nothing
    /// else says that iCloud answers. `readablePicture` asks for a picture in the same order.
    nonisolated static func hereOrOutOfICloud<Answer>(
        mayFetch: Bool, isThere: (Answer) -> Bool, _ ask: (_ mayFetch: Bool) async -> Answer
    ) async -> (answer: Answer, iCloudWasAsked: Bool) {
        let here = await ask(false)
        guard mayFetch, !isThere(here) else { return (here, false) }
        return (await ask(true), true)
    }

    /// The picture its words would have been read off did not come.
    ///
    /// - Parameter wasAsked: iCloud was, and had nothing. Otherwise nobody could ask it.
    func letItWait(_ id: String, wasAsked: Bool) {
        // That Photos was silent about it says nothing of iCloud.
        let isUnheard = UnopenedFiles.shared.isUnheard(id)
        if !isUnheard { rememberCopy(id) }
        guard !isUnheard, !UnopenedFiles.shared.contains(id) else {
            persisted.ioFailureReasons[id] = Self.unopenedReason
            return
        }
        // The Wi-Fi may have gone while it was on its way. That says nothing about it.
        guard wasAsked, DeferredFetchGate.shared.lastKnownReading.hasUnmeteredNetwork else {
            // Nobody will ever fetch a film of an hour, so nobody waits for it.
            let isHopeless = assetsByStableID[id].map(Self.isTooLongToFetch) == true
            persisted.ioFailureReasons[id] =
                isHopeless ? Self.failedFetchReason : Self.deferredFetchReason
            return
        }
        persisted.ioFailureReasons[id] = Self.failedFetchReason
        noteInVain(id)
        // A film is large, and that one does not come says nothing about the others. Nor does
        // one that did not come before.
        guard assetsByStableID[id]?.mediaType != .video, saysSomething(id) else { return }
        fetchesToRead.note(came: false)
    }

    func noteFetchedToRead() {
        fetchesToRead.note(came: true)
        noteThatICloudAnswers()
    }

    /// Whether it says anything about the connection that this one did not come. One that did
    /// not come before may be damaged, unless nothing else comes either.
    func saysSomething(_ id: String) -> Bool {
        !askedForBefore.contains(id) || !picturesNobodyGot.isAnswered
    }

    /// What failed when nothing came is asked for again right behind this pass.
    func noteThatICloudAnswers() {
        let (atFault, again) = picturesNobodyGot
            .noteAnswer(over: DeferredFetchGate.shared.now)
        atFault.forEach(putOffForADay)
        if persisted.checkpoint.nobodyGotAt != nil { persisted.checkpoint.nobodyGotAt = nil }
        if again { askedICloudAtChange = nil }
    }
}

/// Pictures that did not come out of iCloud, and whose fault that was.
///
/// Wi-Fi without internet looks like any other, and iCloud can be silent for an evening. A
/// photograph is put off for a day when others came in the same pass over the same connection,
/// or when it did not come the second time either: over another one, or a day later. The charger
/// makes no other connection. It is worth asking once more, and nobody is blamed for that.
struct PicturesNobodyGot {
    typealias Moment = DeferredFetchGate.Moment

    private struct Try {
        /// The last time. Nil is that of an earlier program, until this one has heard of its first.
        var asked: Moment?
        /// The first time.
        var at: Date
        var isOfThisPass = true
    }

    /// Something came since the pass began.
    private(set) var isAnswered = false
    /// Those that failed while nothing came.
    private var inDoubt: [String: Try] = [:]
    /// An earlier program got none of several, and this one has not asked for anything yet.
    private var isHearsay = false
    /// Did not come while others did, or was put off by an earlier program. Such a file may be
    /// broken, and says nothing about iCloud.
    private var mayBeBroken: Set<String> = []
    /// The others that did not come since something last did, and over which connection the last
    /// of them was asked for.
    private var inVain: (ids: Set<String>, over: Int?) = ([], nil)
    /// The connection over which something came last.
    private var cameOver: Int?

    var ids: Set<String> { Set(inDoubt.keys) }

    /// When each was asked for. That is what the next program knows of them.
    var askedAt: [String: Date]? { inDoubt.isEmpty ? nil : inDoubt.mapValues(\.at) }

    init(askedAt: [String: Date]? = nil, putOffAt: [String: Date]? = nil) {
        mayBeBroken = Set(putOffAt.map { Array($0.keys) } ?? [])
        inDoubt = (askedAt ?? [:]).mapValues { Try(at: $0, isOfThisPass: false) }
        isHearsay = inDoubt.count > 1
    }

    /// Of these one is worth asking for, to learn about the others. Only the first time.
    mutating func takeHearsay() -> Set<String> {
        defer { isHearsay = false }
        return isHearsay ? ids : []
    }

    /// Nobody can tell whether it is the one an earlier program asked over. It counts as that
    /// one, or every start of the app would ask again.
    mutating func noteFirstConnection(_ now: Moment) {
        for id in ids where inDoubt[id]?.asked == nil { inDoubt[id]?.asked = now }
    }

    mutating func beginPass() {
        isAnswered = false
        for id in ids { inDoubt[id]?.isOfThisPass = false }
    }

    /// Something came, so nobody is in doubt any more.
    ///
    /// - Returns: those that failed in the same pass and over the same connection, which is
    ///   their own fault, and whether others are worth asking for again.
    mutating func noteAnswer(over now: Moment) -> (atFault: [String], again: Bool) {
        isAnswered = true
        (inVain.ids, cameOver) = ([], now.connection)
        defer { inDoubt = [:] }
        let atFault = inDoubt
            .filter { $0.value.isOfThisPass && $0.value.asked?.connection == now.connection }.keys
        mayBeBroken.formUnion(atFault)
        return (Array(atFault), atFault.count < inDoubt.count)
    }

    /// - Parameter isFilm: a film is large and can be too slow. That one does not come says nothing
    ///   about iCloud.
    /// - Returns: whether it is the photograph's own fault.
    mutating func noteFailure(
        of id: String, isFilm: Bool = false, over moment: Moment, at now: Date = .now
    ) -> Bool {
        isHearsay = false
        if mayBeBroken.contains(id) {
            inVain.ids.remove(id)
        } else if !isFilm {
            inVain = (inVain.ids.union([id]), moment.connection)
            if isAnswered { mayBeBroken.insert(id) }
        }
        let isTheSecondTime = inDoubt[id].map {
            ($0.asked ?? moment).connection != moment.connection || !Self.isToday($0, at: now)
        } == true
        if isAnswered || isTheSecondTime {
            inDoubt[id] = nil
            return true
        }
        inDoubt[id] = Try(asked: moment, at: inDoubt[id]?.at ?? now)
        return false
    }

    /// Those that say that iCloud is silent. Where nothing has come over this connection, one is
    /// enough. Where something has, it takes as many in a row as end a pass.
    func silentOnes(over now: Moment) -> Set<String> {
        let enough = cameOver == now.connection ? FetchesToRead.failedInARow : 1
        return inVain.over == now.connection && inVain.ids.count >= enough ? inVain.ids : []
    }

    /// Nothing has changed since it was asked for, so asking again now would tell nobody anything.
    func isInDoubt(_ id: String, over moment: Moment, at now: Date = .now) -> Bool {
        inDoubt[id].map { ($0.asked ?? moment) == moment && Self.isToday($0, at: now) } == true
    }

    private static func isToday(_ its: Try, at now: Date) -> Bool {
        now.timeIntervalSince(its.at) < 86_400
    }
}

/// What came of the pictures that were fetched to be read since a pass began.
struct FetchesToRead {
    /// One that does not come is that photograph's fault. This many in a row, and it is
    /// the connection. Each of them can take as long as anybody waits.
    static let failedInARow = 4

    private var failed = 0

    mutating func note(came: Bool) { failed = came ? 0 : failed + 1 }

    var connectionIsDead: Bool { failed >= Self.failedInARow }
}

/// What a file says of itself: whether a camera made it, where it came from, and the clock
/// it was taken by.
typealias FileOrigin = (hasMake: Bool?, origin: SourceHint?, clock: Int?)
typealias FileAnswer = (answer: FileOrigin, iCloudWasAsked: Bool)

/// Where reading gets its pictures. A value, so that a test can be a phone whose
/// photographs are in iCloud.
struct PicturesToRead: Sendable {
    /// Nil where only a small copy can be had.
    var photograph: @Sendable (_ id: String, _ mayFetch: Bool) async -> ReadablePicture?
    var film: @Sendable (_ id: String, _ mayFetch: Bool) async -> AVAsset?
    /// What a crop may not lose, and who smiles, can be seen on the small copy too.
    var copy: @Sendable (_ id: String, _ longestSide: CGFloat) async -> CGImage?
    /// What its file says about where it came from. Nil where it says nothing.
    var file: @Sendable (_ id: String, _ mayFetch: Bool) async
        -> FileOrigin = { _, _ in (nil, nil, nil) }

    /// Enough pixels for a sign across a street and for the strip at the foot
    /// of a passport. Twice this reads little more and takes far longer.
    static let longestSide: CGFloat = 1_024
    /// So many are asked of iCloud at a time.
    static let onTheirWay = 8
}

extension PhotoLibraryAdapter {
    nonisolated var picturesToRead: PicturesToRead {
        PicturesToRead(
            photograph: { id, mayFetch in
                await self.readablePicture(
                    assetID: id, longestSide: PicturesToRead.longestSide,
                    allowNetwork: mayFetch
                )
            },
            film: { id, mayFetch in
                await self.localAVAsset(assetID: id, allowNetwork: mayFetch)
            },
            copy: { id, side in await self.localCGImage(assetID: id, longestSide: side) },
            file: { id, mayFetch in
                await self.provenanceProbe(assetID: id, mayFetch: mayFetch, isNeeded: true)
            }
        )
    }
}

/// The posts a first feed opens with are read before anybody sees it. Those whose
/// photographs are on the phone are read at once, the others have to come down first.
enum OpeningOnThePhone {
    /// So far down the feed a post is as good as those it opens with.
    static let among = DeviceFeedDefaults.openingPosts * 2

    /// The feed with the best posts that are on the phone in front, out of the first
    /// `among`. A hard day is not brought forward for being on the phone (`HardDays`).
    /// Nothing else changes its order.
    ///
    /// - Parameter isRead: what somebody has seen stands at the end, and stays there. It
    ///   does not come before what they have not seen for being on the phone.
    static func placing(
        _ queue: [PostSpec], opening count: Int = DeviceFeedDefaults.openingPosts,
        among: Int = among, isHere: (PostSpec) -> Bool,
        isRead: (PostSpec) -> Bool = { _ in false }, hardDays: HardDays
    ) -> [PostSpec] {
        let unread = queue.lastIndex { !isRead($0) }.map { $0 + 1 } ?? 0
        let among = min(among, unread)
        var opening: [PostSpec] = []
        var later: [PostSpec] = []
        for post in queue.prefix(among) {
            if opening.count < count, isHere(post) {
                opening.append(post)
            } else {
                later.append(post)
            }
        }
        return hardDays.later(opening + later + queue.dropFirst(among))
    }
}
