import Foundation

/// What goes into one post, as a relation over frames.
///
/// A collection can span many days and still be one thing; what makes a post
/// odd is frames that are not attached to each other:
///
/// ```
/// ATTACH(i,j) := sameLocalCaptureDay(i,j)   (or the same capture event)
///              ∨ |t_i − t_j| ≤ G
///              ∨ ‖v_i − v_j‖ ≤ R            (see attachDistanceBar)
/// ```
///
/// A post that is one connected component is coherent. A post whose largest
/// component holds less than `dominantShare` of its frames is a union of
/// unrelated things under one headline. No subject, place or label is named.
/// The relation is a union of a temporal and a visual clause: an occasion need
/// not look alike, and a subject need not happen at once.
public enum PostCoherence {
    /// One frame, reduced to what the relation reads.
    public struct Frame: Sendable {
        /// Local capture day, in the frame's own zone — a roll crosses time
        /// zones and a UTC day boundary cuts an evening in half.
        public var dayKey: String
        public var date: Date
        /// The full embedding when one is resolved, empty when the frame has
        /// no vector. An absent vector means the subject clause simply does
        /// not fire for that pair; it never fabricates an attachment.
        public var vector: [Double] { look.values }
        var look: Look
        /// The capture event this frame is in, as the segmenter decided. Empty means
        /// the caller has no event map and the clock clauses use the calendar.
        public var eventKey: String
        /// Where it was taken, asked only of two pictures on either side of midnight.
        var place: Coordinate?

        public init(
            dayKey: String,
            date: Date,
            vector: [Double],
            eventKey: String = "",
            place: Coordinate? = nil
        ) {
            self.init(
                dayKey: dayKey, date: date, look: .short(vector), eventKey: eventKey
            )
            self.place = place
        }

        init(dayKey: String, date: Date, look: Look, eventKey: String) {
            self.dayKey = dayKey
            self.date = date
            self.look = look
            self.eventKey = eventKey
        }
    }

    /// A day ends when people go to bed, not at midnight: what lies this close together, on
    /// one spot, is one evening whatever date it has.
    static let nightPause: TimeInterval = 3_600
    static let nightKilometers = 3.0

    /// Whether the clock and the ground let these two be one evening. Where only one of
    /// them knows its place, the other may have been sent by somebody who was elsewhere.
    static func isOneEvening(
        _ date: Date, _ place: Coordinate?, _ other: Date, _ otherPlace: Coordinate?
    ) -> Bool {
        guard abs(date.timeIntervalSince(other)) <= nightPause else { return false }
        guard let place, let otherPlace else { return place == nil && otherPlace == nil }
        return ReplayMath.haversineKilometers(place, otherPlace) <= nightKilometers
    }

    /// The day each frame is told with: what goes on from an evening past midnight has that
    /// evening's date, so that the next afternoon shares no day with it.
    static func eveningDays(_ frames: [Frame]) -> [String] {
        var days = frames.map(\.dayKey)
        guard !RuleSwitches.isDisabled("days.endInTheNight") else { return days }
        let ordered = frames.indices.sorted {
            frames[$0].date == frames[$1].date ? $0 < $1 : frames[$0].date < frames[$1].date
        }
        for (at, late) in ordered.enumerated() where !days[late].isEmpty {
            let evening = ordered[..<at].last {
                !days[$0].isEmpty && days[$0] < days[late] && isOneEvening(
                    frames[$0].date, frames[$0].place, frames[late].date, frames[late].place
                )
            }
            if let evening { days[late] = days[evening] }
        }
        return days
    }

    /// Connected components of ATTACH, largest first.
    ///
    /// Deterministic: ordered by size then smallest member, members in input
    /// order. Feeds are compared between runs.
    public static func attachComponents(
        frames: [Frame],
        attachHours: Double,
        attachDistance: Double
    ) -> [[Int]] {
        let count = frames.count
        guard count > 1 else { return count == 1 ? [[0]] : [] }
        var parent = Array(0..<count)
        func find(_ value: Int) -> Int {
            var value = value
            while parent[value] != value {
                parent[value] = parent[parent[value]]
                value = parent[value]
            }
            return value
        }
        func union(_ lhs: Int, _ rhs: Int) {
            let (a, b) = (find(lhs), find(rhs))
            guard a != b else { return }
            parent[max(a, b)] = min(a, b)
        }
        let window = max(0, attachHours) * 3600
        for a in 0..<count {
            for b in (a + 1)..<count {
                // Already attached transitively — the pair costs nothing to
                // skip and a 768-d distance is the expensive clause.
                if find(a) == find(b) { continue }
                let lhs = frames[a]
                let rhs = frames[b]
                // The clock clause. When both frames carry an event key it replaces the
                // calendar: the segmenter also saw the place jump and the visual break, and a
                // shared date must not weld an afternoon to an unrelated evening. An evening
                // crossing midnight can be two events, and stays one all the same. Without
                // the keys the calendar applies.
                let occasionsKnown = !lhs.eventKey.isEmpty
                    && !rhs.eventKey.isEmpty
                    && !RuleSwitches.isDisabled("rank.coherenceClockIsTheOccasion")
                if occasionsKnown {
                    if lhs.eventKey == rhs.eventKey
                        || lhs.dayKey != rhs.dayKey
                        && isOneEvening(lhs.date, lhs.place, rhs.date, rhs.place)
                        && !RuleSwitches.isDisabled("days.endInTheNight") {
                        union(a, b)
                        continue
                    }
                } else {
                    if lhs.dayKey == rhs.dayKey, !lhs.dayKey.isEmpty {
                        union(a, b)
                        continue
                    }
                    if window > 0,
                       abs(lhs.date.timeIntervalSince(rhs.date)) <= window {
                        union(a, b)
                        continue
                    }
                }
                if attachDistance > 0, !lhs.vector.isEmpty, !rhs.vector.isEmpty,
                   let distance = ReplayMath.vectorDistance(lhs.vector, rhs.vector),
                   distance <= attachDistance {
                    union(a, b)
                    continue
                }
            }
        }
        var groups: [Int: [Int]] = [:]
        for index in 0..<count { groups[find(index), default: []].append(index) }
        return groups.values.sorted {
            $0.count == $1.count
                ? ($0.first ?? 0) < ($1.first ?? 0)
                : $0.count > $1.count
        }
    }

    /// The visual bar, measured from this library instead of fixed.
    ///
    /// A distance means different things in different embedding spaces, so what is
    /// configured is a rarity: how unusual a link between two frames from different
    /// days must be before it counts. Same-day pairs attach by the clock already,
    /// so they are not the population.
    ///
    /// Returns nil, and the caller keeps the constant, when the library has too
    /// few pairs to resolve the tail (about a hundred draws are wanted in it), or
    /// when `replacing` is already at or above the median cross-day distance: the
    /// constant then does not discriminate in this space, and replacing it would be
    /// a different rule rather than a refinement.
    ///
    /// Deterministic: a fixed-seed SplitMix64 walk in the caller's order.
    public static func attachDistanceBar(
        frames: [Frame],
        rarity: Double,
        replacing constant: Double = 0,
        samplePairs: Int = 20_000
    ) -> Double? {
        guard rarity > 0, rarity < 1, samplePairs > 0 else { return nil }
        let eligible = frames.indices.filter {
            !frames[$0].look.isEmpty && !frames[$0].dayKey.isEmpty
        }
        // Two floors. The library must hold `100 / rarity` distinct pairs, since
        // sampling with replacement would otherwise return many draws from a handful
        // of pairs. Further down, enough draws must have landed cross-day.
        guard eligible.count >= 2 else { return nil }
        let availablePairs = Double(eligible.count) * Double(eligible.count - 1) / 2
        guard availablePairs * rarity >= 100 else { return nil }
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        // One of the shortest is asked for. What is longer than all that can still be the one
        // is only counted, and that takes a glance (`FeaturePrint.isClearly`). Those below the
        // constant are all kept, to see whether half of all are.
        let kept = Int((rarity * Double(samplePairs)).rounded()) + 1
        let tail = constant * constant
        var shortest: [Double] = []
        var room = 4 * kept
        var bar = Double.infinity
        var count = 0
        // Attempts are capped so a library shot almost entirely on one day cannot
        // spin here.
        var attempts = 0
        let attemptCeiling = samplePairs * 4
        // Squared distances, with one square root at the end: this loop is many
        // high-dimensional differences and runs before the feed can be ranked.
        while count < samplePairs, attempts < attemptCeiling {
            attempts += 1
            let a = eligible[Int(next() % UInt64(eligible.count))]
            let b = eligible[Int(next() % UInt64(eligible.count))]
            guard a != b, frames[a].dayKey != frames[b].dayKey else { continue }
            count += 1
            guard let square = frames[a].look.squaredDistance(to: frames[b].look, below: bar)
            else { continue }
            shortest.append(square)
            if shortest.count >= room {
                shortest.sort()
                bar = max(shortest[kept - 1], tail).nextUp
                shortest.removeSubrange(shortest.partitioningIndex { $0 >= bar }...)
                room = max(room, 2 * shortest.count)
            }
        }
        guard Double(count) * rarity >= 100 else { return nil }
        // Sorting the squares sorts the distances.
        shortest.sort()
        // The constant has to be a tail bar here before this may replace it.
        if constant > 0, shortest.partitioningIndex(where: { $0 > tail }) > count / 2 {
            return nil
        }
        // Nearest-rank quantile, clamped so rarity never selects past an end.
        let rank = min(
            count - 1,
            max(0, Int((rarity * Double(count)).rounded()) - 1)
        )
        return sqrt(shortest[rank])
    }

    /// The components that share no day with the post's dominant one.
    ///
    /// `isUnionOfStrangers` looks at proportions, so it passes nine frames of one
    /// day plus three from another. This looks at facts: a component of real size
    /// sharing no capture day with the dominant one is its own telling, whatever
    /// its share. `foldIsHonest` uses the same day-disjointness test.
    public static func dayDisjointParts(
        components: [[Int]],
        frames: [Frame],
        minimumPart: Int
    ) -> [[Int]] {
        guard components.count > 1, minimumPart >= 1 else { return [] }
        let evenings = eveningDays(frames)
        func days(_ component: [Int]) -> Set<String> {
            Set(component.compactMap {
                evenings.indices.contains($0) && !evenings[$0].isEmpty ? evenings[$0] : nil
            })
        }
        let dominantDays = days(components[0])
        // A dominant component with no readable day cannot witness anything.
        guard !dominantDays.isEmpty else { return [] }
        return components.dropFirst().filter { component in
            guard component.count >= minimumPart else { return false }
            let componentDays = days(component)
            guard !componentDays.isEmpty else { return false }
            return componentDays.isDisjoint(with: dominantDays)
        }
    }

    /// Whether this post is a union of strangers, or a thing with stranded frames.
    /// Both mean the post is not one thing.
    public static func isUnionOfStrangers(
        components: [[Int]],
        frameCount: Int,
        dominantShare: Double
    ) -> Bool {
        // One frame is always itself. Two is the smallest post that can be a
        // union, and the offline rule scores anything smaller as coherent.
        guard frameCount >= 2, let dominant = components.first else { return false }
        if Double(dominant.count) / Double(frameCount) < dominantShare { return true }
        return components.contains { $0.count == 1 }
    }
}
