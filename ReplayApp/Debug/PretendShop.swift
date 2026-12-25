#if DEBUG
import ReplayCore

/// Stands in for the App Store when `REPLAY_UNLOCK` is "pretend", "slow" (eight
/// seconds to every answer) or "offline", so the page can be watched on a
/// simulator that has no local App Store. Nothing is charged and nothing is
/// asked of Apple.
@MainActor
final class PretendShop: Shop {
    private let isOffline: Bool
    private let isSlow: Bool
    private var records: UnlockPolicy.Evidence = .none

    init?(_ kind: String) {
        guard ["pretend", "slow", "offline"].contains(kind) else { return nil }
        isOffline = kind == "offline"
        isSlow = kind == "slow"
    }

    func price() async throws -> String? {
        if isOffline { throw ShopError.unreachable }
        if isSlow { try await Task.sleep(for: .seconds(8)) }
        return "$4.99"
    }
    func buy() async throws -> ShopAnswer {
        if isOffline { throw ShopError.unreachable }
        if isSlow { try await Task.sleep(for: .seconds(8)) }
        records = .bought
        return .bought
    }
    func sync() async throws {
        if isOffline { throw ShopError.unreachable }
    }
    func evidence() async -> UnlockPolicy.Evidence { records }
    func changes() -> AsyncStream<UnlockPolicy.Evidence> { AsyncStream { $0.finish() } }
}
#endif
