import Foundation

/// WHAT GOES INTO ONE POST — the rule, as a relation over frames.
///
/// The owner's complaint, verbatim: *"Some posts had weird grouping ... but I
/// liked how it often massed frames together — photos of my dog — but
/// sometimes overdid it with trips or something. I think there is a
/// distinction there that can be generalized."*
///
/// There is, and it is not span. His favourite posts span the MOST: a
/// twenty-three frame collection over fifteen capture days and four hundred
/// and twenty-five days of calendar, and another of thirty-two frames over
/// three hundred and ninety-nine. What separates those from the bags he calls
/// weird is whether the frames are ATTACHED to each other at all:
///
/// ```
/// ATTACH(i,j) := sameLocalCaptureDay(i,j)
///              ∨ |t_i − t_j| ≤ G           (default 8h)
///              ∨ ‖v_i − v_j‖ ≤ R           (measured, see attachDistanceBar)
///              ∨ agree(s_i, s_j) ≥ A       (measured, see attachAgreementBar)
/// ```
///
/// THE FOURTH CLAUSE IS WHAT THE VISION MODEL SAYS. A 4B describer writes one
/// sentence per frame at index time, and until now every one of those
/// sentences was spent on the caption — read after the feed's shape was
/// already decided. `agree` is the same sentences asked the question this
/// relation exists to answer. It is a UNION member like the other three: it
/// can attach frames nothing else could, and it can never detach a pair the
/// other clauses joined, so a roll with no descriptions runs the relation it
/// ran before this clause existed, bit for bit.
///
/// What it buys, measured on the owner's richest container (55 readable
/// descriptions in 15,445 assets — 0.36% coverage): fifteen cross-day links
/// at the library's own 1% rarity, of which thirteen are his white dog on a
/// couch across ten months and two are places nothing else in the pipeline
/// can name — Old Trafford three days apart, Keflavík five months apart, on a
/// device where geocoding is off and the gazetteer resolves nothing. Those
/// are the two things the sentence knows and the embedding does not: WHAT the
/// photograph is of, and WHERE it was, in words.
///
/// Take the connected components of that relation over a post's frames. A post
/// that is ONE component is a thing. A post whose largest component holds less
/// than `T` (default 70%) of its frames is a union of strangers wearing one
/// headline — a concert and a dog, a group photograph and an avocado.
///
/// Nothing here is named. There is no subject, no place, no year, no label
/// vocabulary and no post id in the rule, which is why it transfers: measured
/// on the owner's phone feed it caught 19 of 19 eye-verified defects, flagged
/// none of the 8 aggregates that were actually fine and none of 43 loved
/// posts; held out unchanged on a stranger's roll from a different decade it
/// flagged 7 posts, every one a calendar bucket, and passed that roll's
/// recurring-child collections *for the right reason* — the subject recurs —
/// without ever knowing the word "child".
///
/// The relation is deliberately a UNION of a temporal clause and a visual one,
/// not an intersection: an occasion is a thing whether or not it looks alike,
/// and a subject is a thing whether or not it happened at once. Requiring both
/// re-splits every collection he loves; requiring neither is what ships today.
public enum PostCoherence {
    /// One frame, reduced to what the relation reads.
    public struct Frame: Sendable {
        /// Local capture day, in the frame's OWN zone — a roll crosses time
        /// zones and a UTC day boundary cuts an evening in half.
        public var dayKey: String
        public var date: Date
        /// The full embedding when one is resolved, empty when the frame has
        /// no vector. An absent vector means the subject clause simply does
        /// not fire for that pair; it never fabricates an attachment.
        public var vector: [Double]
        /// Which asset this is, so the description clause can look its
        /// sentence up. Empty — the default — means "not carried", and the
        /// description clause then never fires for this frame, which is what
        /// every caller written before that clause existed wants.
        public var assetID: String
        /// WHICH CAPTURE EVENT THIS FRAME IS IN — the segmenter's own answer
        /// to "one occasion". Empty means the caller carries no event map and
        /// the clock clauses fall back to the calendar, exactly as they read
        /// before this field existed.
        public var eventKey: String

        public init(
            dayKey: String,
            date: Date,
            vector: [Double],
            assetID: String = "",
            eventKey: String = ""
        ) {
            self.dayKey = dayKey
            self.date = date
            self.vector = vector
            self.assetID = assetID
            self.eventKey = eventKey
        }
    }

    /// Connected components of ATTACH, largest first.
    ///
    /// Deterministic in full: components are ordered by size and then by their
    /// smallest member, and each component's members keep their input order.
    /// The feed is compared parse-for-parse between runs, so an iteration
    /// order that depends on a hash is a bug, not a detail.
    public static func attachComponents(
        frames: [Frame],
        attachHours: Double,
        attachDistance: Double,
        evidence: DescriptionEvidence = .none,
        agreementBar: Double = 0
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
                // THE CLOCK CLAUSE IS THE OCCASION, NOT THE CALENDAR (H4).
                //
                // Both clauses below say "these happened around the same
                // time", and both say it in calendar units: one local day, or
                // a window wide enough to bridge a midnight. When the event
                // layer has already answered the question they are proxies
                // for, its answer is strictly better — it read the same clock
                // AND the place jump AND the visual discontinuity — so when
                // both frames carry an event key, the event key IS the clock
                // clause. When either does not, the calendar runs exactly as
                // it always has.
                //
                // The midnight case survives on its own merits rather than on
                // a window: an evening that crosses midnight is ONE capture
                // event by construction, because the segmenter has no same-day
                // requirement. What stops surviving is a day used as glue —
                // his mother asleep at home welded to a darts night seven
                // hours later because the two share a date.
                let occasionsKnown = !lhs.eventKey.isEmpty
                    && !rhs.eventKey.isEmpty
                    && !RuleSwitches.isDisabled("rank.coherenceClockIsTheOccasion")
                if occasionsKnown {
                    if lhs.eventKey == rhs.eventKey {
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
                // WHAT THE MODEL SAID. Last of the four because it is the
                // rarest to fire — 0.36% of the owner's roll carries a
                // sentence today — and because a pair the first three
                // already joined must not pay for a description lookup.
                if agreementBar > 0, !lhs.assetID.isEmpty, !rhs.assetID.isEmpty,
                   evidence.agreement(lhs.assetID, rhs.assetID) >= agreementBar {
                    union(a, b)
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

    /// WHAT A DISTANCE MEANS IS A PROPERTY OF THE READER'S LIBRARY, so read it
    /// there instead of typing it.
    ///
    /// The visual clause shipped as a constant — 0.90 — and a constant is a
    /// claim about embedding geometry, not about photographs. Measured on the
    /// owner's roll over 399,068 random CROSS-DAY pairs, 0.90 sits at the
    /// **1.81st percentile**: 1.8% of any two unrelated frames satisfy it. A
    /// twelve-frame post spanning two occasions makes twenty-seven cross-day
    /// pairs, so it had roughly a two-in-five chance of being welded into one
    /// component by coincidence alone — which is exactly what happened to the
    /// owner's "California's Great America day", where nine park frames and
    /// three frames of a concert five days later were joined by two links at
    /// 0.892 and 0.888. The clause was never testing "same subject". It was
    /// testing "not maximally different".
    ///
    /// So the number that enters the relation is measured every run from the
    /// library's own cross-day pair distribution, and what is stated instead is
    /// a RARITY: how surprising a visual link has to be before it counts as
    /// evidence. A rarity transfers between rolls where a distance cannot — a
    /// 2007 point-and-shoot roll and a 2026 iPhone roll have different
    /// embedding geometry and will get different distances for the same reason.
    ///
    /// CROSS-DAY, deliberately: same-day pairs already attach through the
    /// temporal clause, so they are not the population this clause is deciding
    /// over, and including them would let a roll shot in long bursts on few
    /// days set the bar for a roll shot everywhere.
    ///
    /// Returns `nil` — meaning "this library cannot say" — when too few pairs
    /// are eligible for the quantile to be worth anything; the caller then
    /// keeps the configured constant. The floor is `100 / rarity` accepted
    /// pairs so that roughly a hundred land in the tail being measured, which
    /// is a ~10% standard error on the quantile; anything thinner would make
    /// the feed's grouping depend on the sampler.
    ///
    /// AND IT REFUSES TO SPEAK IN A SPACE THE CONSTANT WAS NEVER A BAR IN.
    ///
    /// `replacing` is the constant this measurement would take over from, and
    /// the measurement is a PORT of that calibrated bar to a new geometry, not
    /// a redesign of the clause. That distinction has a measurable test: if the
    /// constant already sits at or above the library's MEDIAN cross-day
    /// distance, then more than half of all unrelated pairs already satisfy the
    /// clause, the clause is not discriminating in that space at all, and a
    /// rarity read is not a refinement of it — it is a different rule.
    ///
    /// This is not hypothetical and it is not the owner's roll. The evaluation
    /// harness's synthetic libraries carry three-dimensional stand-in vectors
    /// whose entire cross-day range tops out at 0.836, below the 0.90 constant:
    /// every pair attaches, the coherence pass has never once fired on them,
    /// and switching it on inside a rarity change would have been a silent
    /// redesign measured as a 13-point drop in first-40 gold coverage. Half is
    /// not a tuned number — it is the point at which a test stops being one.
    ///
    /// Deliberately conservative: a library in that state has a badly wrong bar
    /// and this returns `nil` rather than fixing it. Naming the case is the
    /// point; fixing it is a separate rule with its own evidence.
    ///
    /// Deterministic in full: a fixed-seed SplitMix64 walk over the frames in
    /// the order the caller supplies them. The feed is compared parse-for-parse
    /// between runs, so a sampler seeded from the clock is a bug, not a detail.
    public static func attachDistanceBar(
        frames: [Frame],
        rarity: Double,
        replacing constant: Double = 0,
        samplePairs: Int = 20_000
    ) -> Double? {
        guard rarity > 0, rarity < 1, samplePairs > 0 else { return nil }
        let eligible = frames.indices.filter {
            !frames[$0].vector.isEmpty && !frames[$0].dayKey.isEmpty
        }
        // TWO FLOORS, AND THEY ASK DIFFERENT QUESTIONS.
        //
        // The first is about the LIBRARY: sampling with replacement will
        // happily return twenty thousand draws from a roll holding fifteen
        // distinct pairs, and a quantile of that is a quantile of nothing. A
        // library has to hold `100 / rarity` pairs before it is allowed an
        // opinion about its own tail — at the 1% rarity that is 142 scored
        // frames, which a young roll reaches long before it has a feed and a
        // three-hundred-asset roll clears comfortably.
        //
        // The second, below, is about the SAMPLE: enough of the draws must
        // actually have landed cross-day to resolve the tail being read.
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
        var distances: [Double] = []
        distances.reserveCapacity(samplePairs)
        // Attempts are capped at a multiple of the request so a library shot
        // almost entirely on one day cannot spin here looking for a cross-day
        // pair that does not exist.
        var attempts = 0
        let attemptCeiling = samplePairs * 4
        // SQUARED, and the square root taken once at the end. This loop is
        // twenty thousand 768-dimensional differences on the reader's phone,
        // and it runs before the feed can be ranked — `ReplayMath.vectorDistance`
        // pays for a `zip` over two `prefix` slices and a `sqrt` per pair, which
        // is the difference between a bar that is free and a bar the reader
        // waits for.
        while distances.count < samplePairs, attempts < attemptCeiling {
            attempts += 1
            let a = eligible[Int(next() % UInt64(eligible.count))]
            let b = eligible[Int(next() % UInt64(eligible.count))]
            guard a != b, frames[a].dayKey != frames[b].dayKey else { continue }
            let lhs = frames[a].vector
            let rhs = frames[b].vector
            let shared = min(lhs.count, rhs.count)
            guard shared > 0 else { continue }
            var sum = 0.0
            lhs.withUnsafeBufferPointer { left in
                rhs.withUnsafeBufferPointer { right in
                    for index in 0..<shared {
                        let delta = left[index] - right[index]
                        sum += delta * delta
                    }
                }
            }
            distances.append(sum)
        }
        guard Double(distances.count) * rarity >= 100 else { return nil }
        // Sorting the SQUARES is sorting the distances — the square root is
        // monotone — so it is taken once, on the answer.
        distances.sort()
        // The constant has to be a tail bar here before this may replace it.
        if constant > 0 {
            let median = distances[distances.count / 2]
            guard constant * constant < median else { return nil }
        }
        // Nearest-rank quantile, clamped so rarity never selects past an end.
        let rank = min(
            distances.count - 1,
            max(0, Int((rarity * Double(distances.count)).rounded()) - 1)
        )
        return sqrt(distances[rank])
    }

    /// HOW MUCH TWO SENTENCES HAVE TO AGREE BEFORE IT COUNTS AS EVIDENCE —
    /// read off this roll's own descriptions, in the same currency as
    /// `attachDistanceBar` and for the same reason.
    ///
    /// A cosine of 0.3 means nothing on its own. It means something once the
    /// roll says how often two of ITS OWN unrelated frames reach it, and that
    /// number moves with everything: how verbose this describer build is, how
    /// repetitive the reader's life is, how many descriptions exist yet. So
    /// what is stated is the same RARITY the visual clause states, and the
    /// distance falls out of the library. Measured on the owner's richest
    /// container the 1% bar came out at 0.557; on a roll of a hundred
    /// near-identical nursery photographs it would come out far higher by
    /// itself, which is the entire point.
    ///
    /// EXHAUSTIVE, NOT SAMPLED — the one place this differs from its sibling.
    /// The distance bar samples 20,000 pairs out of the ~400,000 a roll
    /// offers and needs 100 in the tail to keep the sampler from choosing the
    /// feed's grouping. Described frames are two orders of magnitude fewer,
    /// so every cross-day pair is enumerated and the quantile is the
    /// population's own, not an estimate of it: there is no sampler to
    /// depend on. What remains is whether the population is big enough to
    /// have a tail at all, and the floor says ten pairs must land in it —
    /// 45 described frames at 1%.
    ///
    /// CROSS-DAY for the same reason as the distance clause: same-day pairs
    /// attach through the temporal clause already, so they are not the
    /// population this bar is deciding over.
    ///
    /// Returns `nil` — "this roll cannot say" — below the floor, and also
    /// whenever the quantile lands on zero. THAT SECOND GUARD IS NOT
    /// COSMETIC. Most description pairs share nothing at all, so on a young
    /// index the 1% quantile sits inside the atom at zero, and a bar of zero
    /// would attach every described frame to every other one in a single
    /// component. A clause that fires on everything is worse than a clause
    /// that never fires.
    public static func attachAgreementBar(
        frames: [Frame],
        evidence: DescriptionEvidence,
        rarity: Double
    ) -> Double? {
        guard rarity > 0, rarity < 1, !evidence.isEmpty else { return nil }
        let described = frames.indices.filter {
            !frames[$0].assetID.isEmpty && !frames[$0].dayKey.isEmpty
                && evidence.wordsByAsset[frames[$0].assetID] != nil
        }
        guard described.count >= 2 else { return nil }
        var values: [Double] = []
        for (offset, a) in described.enumerated() {
            for b in described[(offset + 1)...]
            where frames[a].dayKey != frames[b].dayKey {
                values.append(
                    evidence.agreement(frames[a].assetID, frames[b].assetID)
                )
            }
        }
        let tail = Int((rarity * Double(values.count)).rounded(.up))
        guard tail >= 10 else { return nil }
        values.sort()
        let bar = values[values.count - tail]
        return bar > 0 ? bar : nil
    }

    /// THE COMPONENT THAT SHARES NO DAY WITH THE POST IT IS IN.
    ///
    /// `isUnionOfStrangers` asks a question about PROPORTION, and proportion is
    /// blind to the case the owner actually named. Nine park frames plus three
    /// concert frames is 75% dominant with no lone frame: coherent by that
    /// predicate, and a post whose headline is about a theme park over frames
    /// of a concert five days later.
    ///
    /// So ask the other question too, and ask it with a FACT rather than a
    /// similarity: a component of real size that shares no local capture day
    /// with the post's dominant component was not there. That is the same
    /// day-disjointness test the budget wall's `foldIsHonest` already trusts to
    /// decide where frames may be moved — applied here to the post the feed
    /// ended up with rather than to the fold that made it.
    ///
    /// Size matters and share does not: a two-frame island from another day is
    /// its own telling whether the post around it holds four frames or forty.
    public static func dayDisjointParts(
        components: [[Int]],
        frames: [Frame],
        minimumPart: Int
    ) -> [[Int]] {
        guard components.count > 1, minimumPart >= 1 else { return [] }
        func days(_ component: [Int]) -> Set<String> {
            Set(component.compactMap {
                frames.indices.contains($0) && !frames[$0].dayKey.isEmpty
                    ? frames[$0].dayKey
                    : nil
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

    /// Is this post a union of strangers, or a thing with residue?
    ///
    /// Both verdicts mean the same remedy — the post is not one thing — and
    /// both are reported as `true`. The distinction the offline instrument
    /// draws (SPLIT below the dominant share, SHED at or above it with a
    /// stranded frame) is kept in the arithmetic so a Swift verdict can be
    /// compared post-for-post against the Python one that calibrated it.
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
