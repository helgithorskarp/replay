#if DEBUG
import ReplayCore
import XCTest
@testable import Replay

/// Somebody lets the app see a few photographs first, and later all of them.
@MainActor
final class AccessTests: XCTestCase {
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
