#if DEBUG
import CryptoKit
import Foundation
import ReplayCore

/// The index with everything identifying hashed or blurred, for export from a
/// debug build.
extension AppModel {
    func anonymizedSnapshot() -> IndexSnapshot {
        let hashedAssets = persisted.assets.map { asset -> AssetRecord in
            var value = asset
            value.stableID = hashIdentifier(asset.stableID)
            value.burstID = asset.burstID.map(hashIdentifier)
            if let coordinate = asset.coordinate {
                let grid = 0.2
                value.coordinate = Coordinate(
                    latitude: (coordinate.latitude / grid).rounded() * grid,
                    longitude: (coordinate.longitude / grid).rounded() * grid
                )
            }
            return value
        }
        let hashedSignals = Dictionary(uniqueKeysWithValues: persisted.signals.values.map { signal in
            var value = signal
            value.assetID = hashIdentifier(signal.assetID)
            return (value.assetID, value)
        })
        let hashedDecisions = persisted.decisions.map { decision -> AssetDecision in
            let id = hashIdentifier(decision.assetID)
            let disposition: AssetDisposition
            switch decision.disposition {
            case .pendingVision:
                disposition = .pendingVision
            case .available:
                disposition = .available
            case let .junk(reason):
                disposition = .junk(reason: reason)
            case let .deduped(keptSiblingID):
                disposition = .deduped(keptSiblingID: hashIdentifier(keptSiblingID))
            case let .cohesionDemoted(clusterID, featureDistance, labelOverlap):
                disposition = .cohesionDemoted(
                    clusterID: hashIdentifier(clusterID),
                    featureDistance: featureDistance,
                    labelOverlap: labelOverlap
                )
            case let .excluded(rule):
                disposition = .excluded(rule: rule)
            }
            return AssetDecision(assetID: id, disposition: disposition)
        }
        return IndexSnapshot(
            assets: hashedAssets,
            signals: hashedSignals,
            decisions: hashedDecisions
        )
    }

    func hashIdentifier(_ value: String) -> String {
        SHA256.hash(data: Data(("Replay.snapshot.v1|" + value).utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
#endif
