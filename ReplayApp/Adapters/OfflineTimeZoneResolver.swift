import Foundation
import ReplayCore

/// The zone table itself moved into `ReplayCore.CoreTimeZoneResolver` so the
/// offline ingester assigns the same local capture day the phone does. This
/// forwards, keeping the App-side call sites unchanged.
enum OfflineTimeZoneResolver {
    static func identifier(for coordinate: Coordinate) -> String {
        CoreTimeZoneResolver.identifier(for: coordinate)
    }

    #if DEBUG
    static func assertFallbackContract() {
        CoreTimeZoneResolver.assertFallbackContract()
    }
    #endif
}
