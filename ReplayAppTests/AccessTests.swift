#if DEBUG
import ReplayCore
import XCTest
@testable import Replay

/// Somebody lets the app see a few photographs first, and later all of them.
@MainActor
final class AccessTests: XCTestCase {
    /// A run that was stopped halfway leaves its library behind.
    override func setUp() async throws { try await tearDown() }

    override func tearDown() async throws {
        DeferredFetchGate.shared.pretended = nil
        PretendPhone.removeLibraryFile()
        PretendPhone.forgetDefaults()
    }

    /// Ten days of four and more photographs, and the first of each.
    private func tenDays() async throws -> (all: Set<String>, picked: Set<String>) {
        let calendar = Calendar.current
        let photographs = await PhotoLibraryAdapter().fetchMetadata().filter {
            $0.mediaType == .photo && !$0.isScreenshot
        }
        let days = Dictionary(grouping: photographs) { calendar.startOfDay(for: $0.creationDate) }
            .filter { 4...9 ~= $0.value.count }.sorted { $0.key < $1.key }.suffix(10).map(\.value)
        try XCTSkipIf(days.count < 10, "only over a folder of photographs")
        return (
            Set(days.joined().map(\.stableID)),
            Set(days.map { $0.min { $0.stableID < $1.stableID }!.stableID })
        )
    }

    private func newPhone(with library: Set<String>, access: String) async throws -> PretendPhone {
        PretendPhone.removeLibraryFile()
        PretendPhone.forgetDefaults()
        let phone = try PretendPhone()
        phone.readsNothing = true
        phone.network(wifi: true, charging: false)
        give(library, access, to: phone)
        await phone.open()
        await rest(phone)
        return phone
    }

    private func give(_ library: Set<String>, _ access: String, to phone: PretendPhone) {
        (phone.inLibrary, phone.access) = (library, access)
        phone.writeLibrary()
    }

    private func rest(_ phone: PretendPhone, line: UInt = #line) async {
        let isResting = await phone.rest(within: 90)
        XCTAssertTrue(isResting, "it never comes to rest", line: line)
        XCTAssertNotNil(phone.model.persisted.checkpoint.lastCompletedAt, line: line)
    }

    private func feed(_ phone: PretendPhone) -> [PostSpec] { phone.model.persisted.feedState.queue }
    private func told(_ phone: PretendPhone) -> Set<Set<String>> {
        Set(feed(phone).map { Set($0.orderedAssetIDs) })
    }

    private func readAll(_ phone: PretendPhone) { while !phone.isAtTheEnd, phone.swipe(by: 1) {} }

    /// They have read every post. Then they change it in Settings, and iOS ends the app.
    func testWhoeverGivesAllAfterAFewGetsTheFeedOfANewReader() async throws {
        let (all, picked) = try await tenDays()
        let fresh = try await newPhone(with: all, access: "all")
        let wanted = told(fresh)
        try await fresh.end()

        let phone = try await newPhone(with: picked, access: "limited")
        XCTAssertFalse(feed(phone).isEmpty)
        readAll(phone)
        await phone.leave()
        try await phone.end()
        give(all, "all", to: phone)
        await phone.open()
        XCTAssertEqual(phone.model.phase, .indexing, "the old feed is not shown for a moment")
        for _ in 0..<1_000 where phone.model.persisted.checkpoint.scoredAssetIDs.count <= picked.count {
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertNil(phone.model.waitResumedUntil, "nobody has waited for this feed before")
        await rest(phone)
        XCTAssertEqual(told(phone), wanted)
        let made = feed(phone)

        // Once.
        await phone.leave()
        try await phone.end()
        await phone.open()
        XCTAssertEqual(phone.model.phase, .ready)
        await rest(phone)
        XCTAssertEqual(feed(phone).map(\.id).sorted(), made.map(\.id).sorted())
        try await phone.end()
    }

    /// Photos takes its time over the list of all of them. Nobody is shown the feed of the few
    /// only to have it taken away: the page that waits is up until the list is there. Where that
    /// has nothing new, they have their feed.
    func testWhileTheListOfAllIsMissingNobodyIsShownTheOldFeed() async throws {
        for hasMore in [true, false] {
            let (all, picked) = try await tenDays()
            let phone = try await newPhone(with: picked, access: "limited")
            let had = told(phone)
            phone.model.persisted.checkpoint.lastCompletedAt = .now.addingTimeInterval(-86_400)
            await phone.leave()
            try await phone.end()
            phone.listing = 10
            // They had picked everything, and have taken one since.
            if !hasMore { phone.takenToday = [try XCTUnwrap(all.subtracting(picked).min())] }
            give(hasMore ? all : picked.union(phone.takenToday), "all", to: phone)
            let opening = Task { await phone.open() }
            try await Task.sleep(for: .seconds(5))
            XCTAssertEqual(phone.model.phase, .indexing)
            XCTAssertFalse(phone.model.showsTheFeed)
            // The page says so when Photos answers nobody.
            XCTAssertEqual(phone.model.waitLine, .reading)
            phone.model.photosIsSilent = { _ in true }
            try await Task.sleep(for: .seconds(3))
            XCTAssertEqual(phone.model.waitLine, .photosIsBusy)
            phone.model.photosIsSilent = { _ in false }
            await opening.value
            XCTAssertEqual(phone.model.phase, hasMore ? .indexing : .ready)
            if !hasMore { XCTAssertTrue(told(phone).isSuperset(of: had)) }
            phone.listing = nil
            phone.writeLibrary()
            await rest(phone)
            if hasMore {
                XCTAssertEqual(phone.model.persisted.checkpoint.scoredAssetIDs, all)
                XCTAssertNotEqual(told(phone), had)
            }
            try await phone.end()
        }
    }

    /// Somebody picks a few photographs, and Photos takes its time to say how many there are.
    /// They wait on the page that waits, and not in front of an earth without a word. Who
    /// picked none is told so.
    func testWhoPickedAFewIsNotLeftWithoutAWord() async throws {
        let (_, picked) = try await tenDays()
        PretendPhone.removeLibraryFile()
        PretendPhone.forgetDefaults()
        for hasPicked in [true, false] {
            let phone = try PretendPhone()
            (phone.naming, phone.listing) = hasPicked ? (8, 8) : (nil, nil)
            give(hasPicked ? picked : ["nobody"], "limited", to: phone)
            let model = phone.model
            model.persistence = AppPersistence(root: phone.folder)
            let asking = Task { await model.requestPhotoPermission() }
            try await Task.sleep(for: .seconds(4))
            XCTAssertEqual(model.phase, hasPicked ? .indexing : .emptyLibrary)
            await asking.value
            model.passGeneration &+= 1
            model.indexTask?.cancel()
            model.pendingSaveTask?.cancel()
            model.passWatchdogTask?.cancel()
        }
    }

    /// They left the app at a post, deleted its photographs in Photos, and iOS ended the app
    /// meanwhile. They go on at the next post, and not at the beginning of the visit.
    func testAfterAnEndTheAppGoesOnBehindAPostThatWasDeleted() async throws {
        let (all, _) = try await tenDays()
        let phone = try await newPhone(with: all, access: "all")
        XCTAssertGreaterThan(phone.posts.count, 3)
        for _ in 0..<2 { XCTAssertTrue(phone.swipe(by: 1)) }
        let (left, next) = (phone.posts[2], phone.posts[3].id)
        XCTAssertEqual(phone.page, left.id)
        await phone.leave()
        try await phone.end()
        give(all.subtracting(left.orderedAssetIDs), "all", to: phone)
        await phone.open()
        XCTAssertEqual(phone.page, next)
        XCTAssertFalse(phone.posts.contains { $0.id == left.id })
        // Ended once more before they turned a page, it is still that one.
        await phone.leave()
        try await phone.end()
        await phone.open()
        XCTAssertEqual(phone.page, next)
        try await phone.end()
    }

    /// They delete one picture of the post they are at, and the page stays as it is until they
    /// turn it. iOS ends the app before that, and the post is there without that picture.
    func testAnEndAtAPostThatLostAPictureCostsOnlyThatPicture() async throws {
        let (all, _) = try await tenDays()
        let phone = try await newPhone(with: all, access: "all")
        let at = try XCTUnwrap(phone.posts.firstIndex { $0.orderedAssetIDs.count >= 4 })
        for _ in 0..<at { XCTAssertTrue(phone.swipe(by: 1)) }
        let post = try XCTUnwrap(phone.post), gone = post.orderedAssetIDs[1]
        await phone.leave()
        give(all.subtracting([gone]), "all", to: phone)
        phone.comeBack()
        for _ in 0..<400 where phone.model.assetsByStableID[gone] != nil {
            try? await Task.sleep(for: .milliseconds(25))
            phone.look()
        }
        await rest(phone)
        XCTAssertEqual(phone.post?.orderedAssetIDs, post.orderedAssetIDs, "the page stays")
        await phone.leave()
        try await phone.end()
        await phone.open()
        XCTAssertEqual(phone.page, post.id)
        XCTAssertEqual(phone.post?.orderedAssetIDs, post.orderedAssetIDs.filter { $0 != gone })
        try await phone.end()
    }

    /// The app sleeps, and a day later a visit begins on this post.
    private func asleep() async throws -> (phone: PretendPhone, all: Set<String>, first: PostSpec) {
        let (all, _) = try await tenDays()
        let phone = try await newPhone(with: all, access: "all")
        XCTAssertTrue(phone.swipe(by: 1))
        await phone.leave()
        let state = phone.model.persisted.feedState
        let visit = VisitOrder.visit(
            queue: state.queue, assets: phone.model.assetsByStableID,
            signals: phone.model.persisted.signals, tellingHistory: state.tellingHistory,
            readThroughAt: state.readThroughAt, lastVisitAt: .now.addingTimeInterval(-86_400),
            longestPause: AppModel.pipelineConfiguration.feedResumeWindow, now: .now,
            deviceTimeZone: .current
        )
        return (phone, all, try XCTUnwrap(visit.posts.first { $0.id == visit.opensOn } ?? visit.posts.first))
    }

    /// They tidied up in Photos meanwhile, and that post has lost its first photograph. The
    /// visit begins on the next one of it.
    func testANewVisitDoesNotBeginOnAPageThatIsGone() async throws {
        let (phone, all, first) = try await asleep()
        let left = Array(first.orderedAssetIDs.dropFirst())
        XCTAssertFalse(left.isEmpty)
        give(all.subtracting(first.orderedAssetIDs.prefix(1)), "all", to: phone)
        phone.comeBack(afterHours: 24)
        XCTAssertEqual(phone.page, first.id)
        for _ in 0..<80 where phone.post?.orderedAssetIDs == first.orderedAssetIDs {
            try? await Task.sleep(for: .milliseconds(25))
            phone.look()
        }
        XCTAssertEqual(phone.page, first.id)
        XCTAssertEqual(phone.post?.orderedAssetIDs, left)
        try await phone.end()
    }

    /// Nothing is left of it, and the visit begins on the next post.
    func testANewVisitDoesNotBeginOnWhatWasDeleted() async throws {
        let (phone, all, first) = try await asleep()
        give(all.subtracting(first.orderedAssetIDs), "all", to: phone)
        phone.comeBack(afterHours: 24)
        XCTAssertEqual(phone.page, first.id)
        for _ in 0..<80 where phone.page == first.id {
            try? await Task.sleep(for: .milliseconds(25))
            phone.look()
        }
        let now = try XCTUnwrap(phone.post)
        XCTAssertNotEqual(now.id, first.id)
        XCTAssertTrue(now.orderedAssetIDs.allSatisfy { !phone.model.isGone($0) })
        XCTAssertFalse(phone.posts.contains { $0.id == first.id })
        try await phone.end()
    }

    /// Listing a large library takes a moment, and somebody is on the home screen and back in it.
    func testAGlanceAwayWhileItIsListedCostsNobodyTheirFirstFeed() async throws {
        let (all, picked) = try await tenDays()
        let phone = try await newPhone(with: picked, access: "limited")
        await phone.leave()
        try await phone.end()
        phone.listing = 0.9
        give(all, "all", to: phone)
        await phone.open(glancingAwayAfter: .milliseconds(200))
        await rest(phone)
        XCTAssertGreaterThan(phone.model.waitedForTheFirst, 0, "a first feed is waited for, and opens early")
        try await phone.end()
    }

    /// The question iOS asks inside the app changes it without ending the app, and somebody
    /// has loved a post and put another away.
    func testItIsMadeAnewUnderTheirEyesAndKeepsWhatTheyChose() async throws {
        let (all, picked) = try await tenDays()
        let phone = try await newPhone(with: picked, access: "limited")
        let old = feed(phone)
        try XCTSkipIf(old.count < 3, "too few posts here")
        let loved = old[0], hidden = old[1]
        phone.model.toggleLike(loved)
        phone.model.neverShowMedia(in: hidden)
        give(all, "all", to: phone)
        for _ in 0..<400 where phone.model.persisted.assets.count < all.count {
            try? await Task.sleep(for: .milliseconds(50))
            phone.look()
        }
        await rest(phone)
        let feed = feed(phone)
        XCTAssertTrue(feed.contains {
            Set($0.orderedAssetIDs).isSuperset(of: loved.orderedAssetIDs) && phone.model.isLiked($0)
        })
        XCTAssertEqual(phone.model.lovedPosts.count, 1)
        XCTAssertTrue(Set(feed.flatMap(\.orderedAssetIDs)).isDisjoint(with: hidden.orderedAssetIDs))
        XCTAssertFalse(Set(feed.flatMap(\.orderedAssetIDs)).isSubset(of: picked))
        try await phone.end()
    }

    /// iOS ends the app while the new feed is being made.
    func testItGoesOnWhereItWasEnded() async throws {
        let (all, picked) = try await tenDays()
        let fresh = try await newPhone(with: all, access: "all")
        let wanted = told(fresh)
        try await fresh.end()
        let phone = try await newPhone(with: picked, access: "limited")
        await phone.leave()
        try await phone.end()
        give(all, "all", to: phone)
        await phone.open()
        for _ in 0..<400 where phone.model.persisted.checkpoint.scoredAssetIDs.count < picked.count + 5 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        try await phone.end()
        await phone.open()
        await rest(phone)
        XCTAssertEqual(phone.model.persisted.checkpoint.scoredAssetIDs, all)
        XCTAssertEqual(told(phone), wanted)
        try await phone.end()
    }

    /// It does not wait for Wi-Fi.
    func testItIsMadeAnewWithoutWiFi() async throws {
        let (all, picked) = try await tenDays()
        let phone = try await newPhone(with: picked, access: "limited")
        await phone.leave()
        try await phone.end()
        phone.network(wifi: false, charging: false)
        give(all, "all", to: phone)
        await phone.open()
        await rest(phone)
        XCTAssertFalse(Set(feed(phone).flatMap(\.orderedAssetIDs)).isSubset(of: picked))
        let shown = feed(phone).flatMap(\.orderedAssetIDs)
        XCTAssertEqual(shown.count, Set(shown).count)
        try await phone.end()
    }

    /// Some more are no reason to take the feed apart, and neither is all of them where that is
    /// no more than they had picked.
    func testWhoeverPicksSomeMoreKeepsTheirFeed() async throws {
        let (all, picked) = try await tenDays()
        let phone = try await newPhone(with: picked, access: "limited")
        for (library, access) in [(picked.union(all.sorted().prefix(20)), "limited"),
                                  (picked.union(all.sorted().prefix(20)), "all")] {
            let old = feed(phone).map(\.id)
            await phone.leave()
            try await phone.end()
            give(library, access, to: phone)
            await phone.open()
            XCTAssertEqual(phone.model.phase, .ready, access)
            await rest(phone)
            XCTAssertTrue(Set(feed(phone).map(\.id)).isSuperset(of: old), access)
        }
        try await phone.end()
    }

    /// Right after a restart Photos can answer with nothing, or with a part.
    func testAnEmptyAnswerDoesNotUseItUp() async throws {
        let (all, picked) = try await tenDays()
        for answer in [[], Set(picked.sorted().dropLast(3))] {
            let phone = try await newPhone(with: picked, access: "limited")
            await phone.leave()
            try await phone.end()
            give(answer, "all", to: phone)
            await phone.open()
            _ = await phone.rest(within: 90)
            await phone.leave()
            try await phone.end()
            give(all, "all", to: phone)
            await phone.open()
            XCTAssertEqual(phone.model.phase, .indexing, "\(answer.count) before")
            await rest(phone)
            XCTAssertFalse(Set(feed(phone).flatMap(\.orderedAssetIDs)).isSubset(of: picked))
            try await phone.end()
        }
    }

    /// Nobody waits for a new feed because of the next photograph they take.
    func testWhoeverHadPickedEverythingKeepsTheirFeed() async throws {
        let (all, picked) = try await tenDays()
        let new = try XCTUnwrap(all.subtracting(picked).min())
        for isOpen in [true, false] {
            let phone = try await newPhone(with: picked, access: "limited")
            let old = feed(phone).map(\.id)
            if isOpen {
                give(picked, "all", to: phone)
                for _ in 0..<100 where phone.model.photoAuthorization != .authorized {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                await rest(phone)
            } else {
                // The library was listed yesterday, and the photograph is of today.
                phone.model.persisted.checkpoint.lastCompletedAt = .now.addingTimeInterval(-86_400)
                await phone.leave()
                try await phone.end()
            }
            phone.takenToday = [new]
            give(picked.union([new]), "all", to: phone)
            if !isOpen { await phone.open() }
            for _ in 0..<200 where phone.model.assetsByStableID[new] == nil {
                XCTAssertEqual(phone.model.phase, .ready, "open: \(isOpen)")
                try? await Task.sleep(for: .milliseconds(50))
                phone.look()
            }
            await rest(phone)
            XCTAssertNotNil(phone.model.assetsByStableID[new])
            XCTAssertTrue(Set(feed(phone).map(\.id)).isSuperset(of: old), "open: \(isOpen)")
            try await phone.end()
        }
    }

    /// The song they chose for a post goes along, also when iOS ends the app meanwhile.
    func testTheSongTheyChoseGoesAlong() async throws {
        let (all, picked) = try await tenDays()
        let fresh = try await newPhone(with: all, access: "all")
        let wanted = feed(fresh)
        try await fresh.end()
        let phone = try await newPhone(with: picked, access: "limited")
        let old = try XCTUnwrap(feed(phone).first { old in
            wanted.contains { $0.tellsAll(of: old) && $0.id != old.id }
        })
        phone.model.playAnotherSong(for: old)
        let song = try XCTUnwrap(phone.model.song(for: old)?.id)
        XCTAssertNotEqual(song, old.trackID)
        await phone.leave()
        try await phone.end()
        give(all, "all", to: phone)
        await phone.open()
        for _ in 0..<400 where phone.model.persisted.checkpoint.scoredAssetIDs.count < picked.count + 5 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        try await phone.end()
        await phone.open()
        await rest(phone)
        let new = try XCTUnwrap(feed(phone).first { $0.tellsAll(of: old) })
        XCTAssertNotEqual(new.id, old.id)
        XCTAssertEqual(phone.model.song(for: new)?.id, song)
        try await phone.end()
    }

    /// From all to a few, and back to all.
    func testAllAFewAndAllAgain() async throws {
        let (all, picked) = try await tenDays()
        let phone = try await newPhone(with: all, access: "all")
        let wanted = told(phone)
        for (library, access) in [(picked, "limited"), (all, "all")] {
            await phone.leave()
            try await phone.end()
            give(library, access, to: phone)
            await phone.open()
            await rest(phone)
        }
        XCTAssertEqual(told(phone), wanted)
        try await phone.end()
    }
}
#endif
