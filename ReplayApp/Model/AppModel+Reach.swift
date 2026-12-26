import Foundation
import ReplayCore

/// Photographs whose originals are only in iCloud.
///
/// On a phone that saves space that is most of a large library. What the phone keeps
/// in their place is looked for first (`PictureLadder`).
extension AppModel {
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
        guard knowsANewWayToAsk else { return 0 }
        var again = 0
        for (id, reason) in persisted.ioFailureReasons
        where reason == Self.deferredFetchReason && persisted.signals[id] == nil {
            guard persisted.checkpoint.scoredAssetIDs.remove(id) != nil else { continue }
            again += 1
            // They count as waiting until they have been found. A feed that was never
            // finished leaves out whatever has a reason, and has to forget it.
            if persisted.checkpoint.lastCompletedAt == nil {
                persisted.ioFailureReasons.removeValue(forKey: id)
            }
        }
        return again
    }

    /// Which ways brought how many pictures, and how large they were.
    func tellHowPicturesCame() async {
        guard let line = PictureWays.shared.newLine() else { return }
        await FirstOpenTrace.shared.mark("pictures.came", line)
    }
}
