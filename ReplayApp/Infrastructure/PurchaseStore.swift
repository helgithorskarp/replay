import Foundation
import Observation
import ReplayCore
import StoreKit

/// Whether Replay sells anything. Off means no page, no row in Settings, and no
/// contact with the App Store. Turning it on is this one word, plus the product
/// in App Store Connect (docs/app-store.md).
enum UnlockSwitch {
    static let isBuiltOn = false

    static var isOn: Bool {
        #if DEBUG
        if debugValue != nil { return true }
        #endif
        return isBuiltOn
    }

    /// Nil while Replay sells nothing: then no store exists at all.
    @MainActor
    static func makeStore() -> PurchaseStore? {
        guard isOn else { return nil }
        #if DEBUG
        if debugValue == "pretend" || debugValue == "offline" {
            return PurchaseStore(shop: PretendShop(isOffline: debugValue == "offline"))
        }
        #endif
        return PurchaseStore()
    }

    #if DEBUG
    /// "1" asks the App Store, or Xcode's local one. "pretend" and "offline" ask nobody.
    private static let debugValue = ProcessInfo.processInfo.environment["REPLAY_UNLOCK"]
    #endif
}

/// What `PurchaseStore` needs from the App Store, so its promises can be tested
/// without one.
@MainActor
protocol Shop {
    /// The price in the reader's currency, or nil when nothing is on sale.
    func price() async throws -> String?
    func buy() async throws -> ShopAnswer
    /// Asks the App Store to look up this Apple Account's purchases.
    func sync() async throws
    /// What the records on this phone say. Needs no network.
    func evidence() async -> UnlockPolicy.Evidence
    /// Purchases made elsewhere, approvals and refunds, as they arrive.
    func changes() -> AsyncStream<UnlockPolicy.Evidence>
}

enum ShopAnswer { case bought, waitingForApproval, cancelled, unverified }
enum ShopError: Error { case unreachable, cancelled }

/// The one purchase, as the app sees it.
///
/// The answer is remembered on the phone, so somebody who paid is never asked
/// again because the network is gone. `UnlockPolicy` decides what may change
/// that answer: only a refund.
@Observable @MainActor
final class PurchaseStore {
    static let ownedDefaultsKey = "replay.unlock.owned"

    enum Offer: Equatable {
        case loading
        case ready(price: String)
        case unreachable
    }

    enum Activity: Equatable {
        case none
        case buying
        case restoring
        /// A parent, or the bank, still has to say yes.
        case waitingForApproval
        case nothingToRestore
        case failed
    }

    private(set) var isOwned: Bool
    private(set) var offer: Offer = .loading
    private(set) var activity: Activity = .none

    var isBusy: Bool { activity == .buying || activity == .restoring }

    @ObservationIgnored private let shop: any Shop
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let patience: Duration
    @ObservationIgnored private var listening: Task<Void, Never>?

    init(
        shop: any Shop = AppStoreShop(),
        defaults: UserDefaults = .standard,
        patience: Duration = .seconds(12)
    ) {
        self.shop = shop
        self.defaults = defaults
        self.patience = patience
        isOwned = defaults.bool(forKey: Self.ownedDefaultsKey)
    }

    func start() async {
        if listening == nil {
            let changes = shop.changes()
            listening = Task { [weak self] in
                for await evidence in changes {
                    guard let self else { return }
                    self.settle(evidence)
                }
            }
        }
        settle(await shop.evidence())
    }

    func loadOffer() async {
        guard !isOwned else { return }
        // Coming back to the page keeps the price it had until a new answer is in.
        if case .ready = offer {} else { offer = .loading }
        // The App Store can take a minute to admit that it is unreachable.
        let deadline = Task { [weak self, patience] in
            try? await Task.sleep(for: patience)
            guard !Task.isCancelled, let self, self.offer == .loading else { return }
            self.offer = .unreachable
        }
        defer { deadline.cancel() }
        if let price = try? await shop.price() {
            offer = .ready(price: price)
        } else {
            offer = .unreachable
        }
    }

    func buy() async {
        guard !isBusy, !isOwned else { return }
        activity = .buying
        do {
            switch try await shop.buy() {
            case .bought: settle(.bought)
            case .waitingForApproval: activity = .waitingForApproval
            case .cancelled: activity = .none
            case .unverified: activity = .failed
            }
        } catch ShopError.unreachable {
            activity = .none
            offer = .unreachable
        } catch {
            activity = .failed
        }
    }

    func restore() async {
        guard !isBusy else { return }
        activity = .restoring
        var problem: Activity = .nothingToRestore
        do {
            try await shop.sync()
        } catch ShopError.cancelled {
            problem = .none
        } catch {
            problem = .failed
        }
        // Whatever happened, the records on the phone may hold the answer.
        settle(await shop.evidence())
        activity = isOwned ? .none : problem
    }

    /// Writes the answer again after Start over has emptied the settings: a
    /// purchase is not one of them.
    func remember() {
        defaults.set(isOwned, forKey: Self.ownedDefaultsKey)
    }

    private func settle(_ evidence: UnlockPolicy.Evidence) {
        let owned = UnlockPolicy.isOwned(remembered: isOwned, evidence: evidence)
        if owned != isOwned { isOwned = owned }
        if owned, activity != .none { activity = .none }
        remember()
    }
}

/// The real App Store. Nothing else in the app talks to it.
@MainActor
final class AppStoreShop: Shop {
    static let productID = "is.replay.app.unlock"

    private var product: Product?

    func price() async throws -> String? {
        product = try await Product.products(for: [Self.productID]).first
        return product?.displayPrice
    }

    func buy() async throws -> ShopAnswer {
        do {
            guard let product else { throw ShopError.unreachable }
            switch try await product.purchase() {
            case let .success(.verified(transaction)):
                await transaction.finish()
                return .bought
            case .success(.unverified):
                return .unverified
            case .pending:
                return .waitingForApproval
            case .userCancelled:
                return .cancelled
            @unknown default:
                return .cancelled
            }
        } catch StoreKitError.networkError {
            throw ShopError.unreachable
        }
    }

    func sync() async throws {
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            throw ShopError.cancelled
        }
    }

    func evidence() async -> UnlockPolicy.Evidence {
        guard case let .verified(transaction)? =
            await Transaction.latest(for: Self.productID) else { return .none }
        return transaction.revocationDate == nil ? .bought : .takenBack
    }

    func changes() -> AsyncStream<UnlockPolicy.Evidence> {
        AsyncStream { continuation in
            let task = Task {
                for await update in Transaction.updates {
                    guard case let .verified(transaction) = update,
                          transaction.productID == Self.productID else { continue }
                    continuation.yield(
                        transaction.revocationDate == nil ? .bought : .takenBack
                    )
                    await transaction.finish()
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
