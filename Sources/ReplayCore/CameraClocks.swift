import Foundation

/// One occasion, two cameras, and one of them set to another time zone.
///
/// A borrowed or hired camera writes the hour its owner last set, and it has no
/// GPS to be corrected by. The feed then tells one shoot twice, on two days,
/// and every rule about repeats that reads a clock is blind to it.
///
/// Whole hours are the tell: a wrong zone is off by exactly one to fourteen of
/// them, and two real sittings are not. So a set of files moves only when all
/// of this holds:
///
/// * a photo of three people or more in one set, and the same people in much
///   the same picture in the other, a whole number of hours apart to within
///   one sitting;
/// * the two sets share no camera. The same phone in both was there twice;
/// * they do not both hold a file with a location. Two phones agree on the time.
enum CameraClocks {
    /// The widest offset between two time zones people live in, near enough.
    private static let mostHours = 14
    /// Three faces are a cast. Two are any couple on any two afternoons.
    private static let cast = 3
    /// Looser than any "same shot": two photographers stand in two places.
    private static let distance = 0.55
    /// A pause this long ends the set of files one camera brought.
    private static let pause: TimeInterval = 30 * 60

    /// The same records, with the camera that was wrong on the other's time.
    static func corrected(
        _ assets: [AssetRecord], signals: [String: VisionSignals]
    ) -> [AssetRecord] {
        let assets = ReplayGeography.withoutNowhere(assets)
        guard !RuleSwitches.isDisabled("shot.twoCameraClocks") else { return assets }
        let shifts = shifts(for: assets, signals: signals)
        guard !shifts.isEmpty else { return assets }
        return assets.map { asset in
            guard let shift = shifts[asset.stableID] else { return asset }
            var moved = asset
            moved.creationDate += shift
            return moved
        }
    }

    static func shifts(
        for assets: [AssetRecord], signals: [String: VisionSignals]
    ) -> [String: TimeInterval] {
        let roll = assets
            .filter { !$0.isScreenshot && signals[$0.stableID]?.isUtility != true }
            .sorted {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID : $0.creationDate < $1.creationDate
            }
        let groups = roll.indices.filter { at in
            guard roll[at].coordinate == nil, roll[at].mediaType != .video,
                  let signal = signals[roll[at].stableID]
            else { return false }
            return signal.faceCount >= cast && signal.featureVector.count >= 16
        }
        let slack = PostCandidateGenerator.sittingChainGap
        var shifts: [String: TimeInterval] = [:]
        for (place, early) in groups.enumerated() {
            for late in groups[(place + 1)...] {
                let gap = roll[late].creationDate
                    .timeIntervalSince(roll[early].creationDate)
                guard gap <= Double(mostHours) * 3_600 + slack else { break }
                let hours = (gap / 3_600).rounded()
                guard hours >= 1, abs(gap - hours * 3_600) <= slack,
                      shifts[roll[early].stableID] == nil,
                      shifts[roll[late].stableID] == nil,
                      let one = signals[roll[early].stableID],
                      let two = signals[roll[late].stableID],
                      !SameShot.isNewCast(one.faceCount, two.faceCount),
                      let apart = ReplayMath.vectorDistance(
                          one.featureVector, two.featureVector
                      ), apart <= distance
                else { continue }
                let first = set(around: early, in: roll)
                let second = set(around: late, in: roll)
                guard !first.overlaps(second),
                      shapes(roll[first]).isDisjoint(with: shapes(roll[second]))
                else { continue }
                let located = (
                    roll[first].contains { $0.coordinate != nil },
                    roll[second].contains { $0.coordinate != nil }
                )
                guard !(located.0 && located.1) else { continue }
                // The clock that agrees with a phone is right. With no phone in
                // either set the camera that took more is taken at its word,
                // and between equals the earlier one.
                let laterIsRight = located.0 == located.1
                    ? second.count > first.count : located.1
                for asset in roll[laterIsRight ? first : second] {
                    shifts[asset.stableID] = (laterIsRight ? hours : -hours) * 3_600
                }
            }
        }
        return shifts
    }

    private static func set(around at: Int, in roll: [AssetRecord]) -> Range<Int> {
        var low = at, high = at
        while low > 0, roll[low].creationDate
            .timeIntervalSince(roll[low - 1].creationDate) <= pause { low -= 1 }
        while high + 1 < roll.count, roll[high + 1].creationDate
            .timeIntervalSince(roll[high].creationDate) <= pause { high += 1 }
        return low..<(high + 1)
    }

    private static func shapes(_ files: ArraySlice<AssetRecord>) -> Set<[Int]> {
        Set(files.map { [$0.pixelWidth, $0.pixelHeight].sorted() })
    }
}
