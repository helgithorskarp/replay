import ReplayCore
import StoreKit
import StoreKitTest
import XCTest
@testable import Replay

@MainActor
private final class FakeShop: Shop {
    var priceTag: String? = "$4.99"
    var isOffline = false
    var isSlow = false
    var answer: ShopAnswer = .bought
    var records: UnlockPolicy.Evidence = .none
    /// What the App Store knows and this phone does not yet.
    var account: UnlockPolicy.Evidence = .none
    var syncError: ShopError?
    private var continuation: AsyncStream<UnlockPolicy.Evidence>.Continuation?

    func price() async throws -> String? {
        if isSlow { try await Task.sleep(for: .seconds(5)) }
        if isOffline { throw ShopError.unreachable }
        return priceTag
    }
    func buy() async throws -> ShopAnswer {
        if isOffline { throw ShopError.unreachable }
        return answer
    }
    func sync() async throws {
        if let syncError { throw syncError }
        records = account
    }
    func evidence() async -> UnlockPolicy.Evidence { records }
    func changes() -> AsyncStream<UnlockPolicy.Evidence> {
        let (stream, continuation) = AsyncStream<UnlockPolicy.Evidence>.makeStream()
        self.continuation = continuation
        return stream
    }
    func send(_ evidence: UnlockPolicy.Evidence) { continuation?.yield(evidence) }
}

@MainActor
final class PurchaseStoreTests: XCTestCase {
    private let suite = "replay.purchase.tests"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    override func setUp() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func store(_ shop: any Shop, patience: Duration = .seconds(12)) -> PurchaseStore {
        PurchaseStore(shop: shop, defaults: defaults, patience: patience)
    }

    private func eventually(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<100 where !condition() {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(condition(), what)
    }

    func testBuyingOpensTheFeedAndIsRememberedOffline() async {
        let shop = FakeShop()
        let first = store(shop)
        await first.start()
        await first.loadOffer()
        XCTAssertEqual(first.offer, .ready(price: "$4.99"))
        XCTAssertFalse(first.isOwned)
        await first.buy()
        XCTAssertTrue(first.isOwned)

        // The next launch knows before it has asked anybody, and goes on
        // knowing when the phone has neither a network nor a record.
        shop.isOffline = true
        shop.records = .none
        let next = store(shop)
        XCTAssertTrue(next.isOwned)
        await next.start()
        XCTAssertTrue(next.isOwned)
    }

    func testARefundClosesTheFeedAndStaysThatWay() async {
        let shop = FakeShop()
        let bought = store(shop)
        await bought.start()
        await bought.buy()
        shop.send(.takenBack)
        await eventually("the refund arrives") { !bought.isOwned }
        XCTAssertFalse(store(shop).isOwned)
    }

    func testCancellingAndFailingLeaveNothingBought() async {
        let shop = FakeShop()
        let store = store(shop)
        shop.answer = .cancelled
        await store.buy()
        XCTAssertEqual(store.activity, .none)
        shop.answer = .unverified
        await store.buy()
        XCTAssertEqual(store.activity, .failed)
        XCTAssertFalse(store.isOwned)
    }

    func testWaitingForApprovalOpensWhenItIsGiven() async {
        let shop = FakeShop()
        shop.answer = .waitingForApproval
        let store = store(shop)
        await store.start()
        await store.buy()
        XCTAssertEqual(store.activity, .waitingForApproval)
        XCTAssertFalse(store.isOwned)
        shop.send(.bought)
        await eventually("the approval arrives") { store.isOwned }
        XCTAssertEqual(store.activity, .none)
    }

    func testAnUnreachableStoreIsSaidOutLoud() async {
        let shop = FakeShop()
        shop.isOffline = true
        let store = store(shop)
        await store.loadOffer()
        XCTAssertEqual(store.offer, .unreachable)
        // Nothing on sale is no better than nobody there.
        shop.isOffline = false
        shop.priceTag = nil
        await store.loadOffer()
        XCTAssertEqual(store.offer, .unreachable)
        shop.priceTag = "4,99 €"
        await store.loadOffer()
        XCTAssertEqual(store.offer, .ready(price: "4,99 €"))
        shop.isOffline = true
        await store.buy()
        XCTAssertEqual(store.offer, .unreachable)
        XCTAssertEqual(store.activity, .none)
    }

    func testASilentStoreDoesNotLeaveTheReaderWaiting() async {
        let shop = FakeShop()
        shop.isSlow = true
        let store = store(shop, patience: .milliseconds(50))
        let loading = Task { await store.loadOffer() }
        await eventually("it gives up") { store.offer == .unreachable }
        loading.cancel()
    }

    func testRestoring() async {
        let shop = FakeShop()
        let store = store(shop)
        await store.restore()
        XCTAssertEqual(store.activity, .nothingToRestore)
        shop.syncError = .unreachable
        await store.restore()
        XCTAssertEqual(store.activity, .failed)
        shop.syncError = .cancelled
        await store.restore()
        XCTAssertEqual(store.activity, .none)
        XCTAssertFalse(store.isOwned)
        shop.syncError = nil
        shop.account = .bought
        await store.restore()
        XCTAssertTrue(store.isOwned)
        XCTAssertEqual(store.activity, .none)
    }

    func testStartOverKeepsThePurchase() async {
        let store = store(FakeShop())
        await store.buy()
        defaults.removePersistentDomain(forName: suite)
        store.remember()
        XCTAssertTrue(self.store(FakeShop()).isOwned)
    }

    /// The real calls against `Replay.storekit`. Some simulators refuse a
    /// local App Store to a test started outside Xcode; there it is skipped.
    func testTheRealStoreKitSellsTheProduct() async throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "Replay.storekit")
        let session = try SKTestSession(contentsOf: file)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        defer { session.clearTransactions() }

        let shop = AppStoreShop()
        // Without a local App Store the question can go unanswered for minutes.
        let asking = store(shop, patience: .seconds(20))
        Task { await asking.loadOffer() }
        while asking.offer == .loading { try await Task.sleep(for: .milliseconds(100)) }
        guard asking.offer != .unreachable else {
            throw XCTSkip("this simulator has no local App Store")
        }
        XCTAssertEqual(asking.offer, .ready(price: "$4.99"))
        let answer = try await shop.buy()
        XCTAssertEqual(answer, .bought)
        let evidence = await shop.evidence()
        XCTAssertEqual(evidence, .bought)
        let bought = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: UInt(bought.identifier))
        let after = await shop.evidence()
        XCTAssertEqual(after, .takenBack)
    }
}
