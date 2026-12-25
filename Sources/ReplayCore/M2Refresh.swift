import Foundation

public struct RefreshNovelty: Codable, Hashable, Sendable {
    public var differentOpening: Bool
    /// REPORTED, NOT REQUIRED — and the change of standing is the 0821
    /// ruling's, not a refactor's.
    ///
    /// A caption is now a place and a date derived from the occasion's facts
    /// (`TimePlaceCaption`). Two tellings of one afternoon at one place say
    /// the same true thing, and no seed, rotation or re-word can move them
    /// apart — the six-offset re-wording ladder that used to rescue a
    /// collision here died with the writer it asked. So demanding a different
    /// headline of a re-telling is demanding the app lie about where and when
    /// the frames were taken, and it deadlocks refresh on exactly the posts a
    /// person most wants re-told: the places they go back to.
    ///
    /// The field stays because it is worth SEEING in a trial report; nothing
    /// gates on it.
    public var differentHeadline: Bool
    public var differentMediaFraction: Double
    public var usedDedupedSibling: Bool

    /// A re-telling is novel when it opens on a different photograph and
    /// enough of its frames are new.
    ///
    /// Both halves are load-bearing and neither is about words: the opening
    /// frame is what the reader meets, and the media fraction is what makes
    /// the second telling a different account of the night rather than the
    /// same one shuffled. The `>= 0.75` shortcut that used to bypass the
    /// headline term is gone with the term itself — it said "almost entirely
    /// new media is novel however the date reads", which is now simply what
    /// the rule says.
    public var isNovel: Bool {
        differentOpening
            && (differentMediaFraction >= 0.40 || usedDedupedSibling)
    }

    public init(
        differentOpening: Bool,
        differentHeadline: Bool,
        differentMediaFraction: Double,
        usedDedupedSibling: Bool
    ) {
        self.differentOpening = differentOpening
        self.differentHeadline = differentHeadline
        self.differentMediaFraction = differentMediaFraction
        self.usedDedupedSibling = usedDedupedSibling
    }
}

public struct RefreshContext: Sendable {
    public var assets: [AssetRecord]
    public var signals: [String: VisionSignals]
    public var musicTracks: [MusicTrack]
    public var state: FeedState
    public var siblingsByKeptID: [String: [String]]
    public var namedPlaces: [String: String]
    /// See `ReplayPipelineInput.ownerNames`. Carried so a refreshed post can
    /// still recognise the certificate its first telling recognised.
    public var ownerNames: [String]
    public var referenceDate: Date
    public var deviceTimeZone: TimeZone
    public var configuration: TuningConfiguration
    public var seed: UInt64
    /// The ROLL's places, not this cluster's. `assets` here is one cluster
    /// plus its siblings, so a `PlaceIdentity` rebuilt from it would elect
    /// whatever the post is about as home and caption a trip "the usual
    /// spot". `nil` means the caller has none to lend and the refreshed post
    /// makes no place claim, which is the safe answer.
    public var placeIdentity: PlaceIdentity?
    /// Lent by the pipeline the same way placeIdentity is: the
    /// download-session survivors (see `DedupeResult`), so a remixed telling
    /// holds the same structural walls the first telling did.
    public var downloadSessionAssetIDs: Set<String>
    /// The roll's namer, lent exactly like `placeIdentity` — a refreshed
    /// telling must be able to re-earn the place name its first telling
    /// carried.
    public var placeNamer: PlaceNamer?
    /// Lent as well, plates and all, so a new telling holds no shot twice.
    public var sameShot: SameShot.Context?

    public init(
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        musicTracks: [MusicTrack],
        state: FeedState,
        siblingsByKeptID: [String: [String]] = [:],
        namedPlaces: [String: String] = [:],
        ownerNames: [String] = [],
        referenceDate: Date = Date(),
        deviceTimeZone: TimeZone = .current,
        configuration: TuningConfiguration = .default,
        seed: UInt64,
        placeIdentity: PlaceIdentity? = nil,
        downloadSessionAssetIDs: Set<String> = [],
        placeNamer: PlaceNamer? = nil,
        sameShot: SameShot.Context? = nil
    ) {
        self.sameShot = sameShot
        self.placeNamer = placeNamer
        self.downloadSessionAssetIDs = downloadSessionAssetIDs
        self.assets = assets
        self.signals = signals
        self.musicTracks = musicTracks
        self.state = state
        self.siblingsByKeptID = siblingsByKeptID
        self.namedPlaces = namedPlaces
        self.ownerNames = ownerNames
        self.referenceDate = referenceDate
        self.deviceTimeZone = deviceTimeZone
        self.configuration = configuration
        self.seed = seed
        self.placeIdentity = placeIdentity
    }
}

public struct RefreshResult: Codable, Hashable, Sendable {
    public var post: PostSpec
    public var prepared: PreparedPost
    public var state: FeedState
    public var novelty: RefreshNovelty
    public var attempts: Int

    public init(
        post: PostSpec,
        prepared: PreparedPost,
        state: FeedState,
        novelty: RefreshNovelty,
        attempts: Int
    ) {
        self.post = post
        self.prepared = prepared
        self.state = state
        self.novelty = novelty
        self.attempts = attempts
    }
}

public enum RefreshEngine {
    /// A telling's identity: the pair the history has always deduped on.
    private struct TellingKey: Hashable {
        var seed: UInt64
        var openingAssetID: String
    }

    /// Banks `post` as a telling of its occasion.
    ///
    /// `wasSeen` is the caller's answer to one question: has the reader
    /// actually reached this post? Ranking says no — a streamed pass ranks
    /// and discards most of what it builds. A page turn and a refresh both
    /// say yes.
    public static func record(
        _ post: PostSpec,
        in state: FeedState,
        wasSeen: Bool,
        seenAt: Date? = nil
    ) -> FeedState {
        var state = state
        guard let opening = post.orderedAssetIDs.first else { return state }
        let key = RankingPolicy.occasionHistoryKey(post.provenance.clusterID)
        var records = state.tellingHistory[key, default: []]
        if let index = records.firstIndex(where: {
            $0.seed == post.seed && $0.openingAssetID == opening
        }) {
            // Re-recording a telling already banked can only add information:
            // the reader reaching a post that ranking banked earlier is
            // precisely the upgrade the flag exists to carry.
            if wasSeen {
                records[index].wasSeen = true
                records[index].seenAt = seenAt ?? records[index].seenAt
            }
        } else {
            records.append(TellingRecord(
                seed: post.seed,
                openingAssetID: opening,
                headline: post.headline,
                assetIDs: Set(post.orderedAssetIDs),
                wasSeen: wasSeen,
                seenAt: seenAt
            ))
        }
        state.tellingHistory[key] = records
        return state
    }

    /// The banked tellings that actually count as told: one whose post the
    /// queue still carries, or one the reader reached.
    ///
    /// This is the whole content-loss fix in one predicate. The raw history
    /// is append-only and never forgets, so a post that was ranked into an
    /// early assembly and dropped by the next one left its occasion looking
    /// permanently spent — sorted last by `prioritizedGenerationClusters`,
    /// past the generation cap, and never rebuildable. Nothing was told. The
    /// frames just stopped being reachable.
    ///
    /// Both consumers ask this same question, and the queue clause is why one
    /// predicate serves both: refresh needs the cuts the reader could have
    /// seen (the post in front of them and its predecessors, all of which are
    /// or were queued and marked on the way through), and generation needs
    /// the occasions the feed has actually spent.
    public static func deliveredHistory(
        in state: FeedState
    ) -> [String: [TellingRecord]] {
        var queued: Set<TellingKey> = []
        queued.reserveCapacity(state.queue.count)
        for post in state.queue {
            guard let opening = post.orderedAssetIDs.first else { continue }
            queued.insert(TellingKey(seed: post.seed, openingAssetID: opening))
        }
        var result: [String: [TellingRecord]] = [:]
        result.reserveCapacity(state.tellingHistory.count)
        for (key, records) in state.tellingHistory {
            let delivered = records.filter {
                $0.wasSeen || queued.contains(
                    TellingKey(seed: $0.seed, openingAssetID: $0.openingAssetID)
                )
            }
            if !delivered.isEmpty { result[key] = delivered }
        }
        return result
    }

    /// Marks the tellings of the first `depth` posts as reached.
    ///
    /// Sticky by design: once the reader has seen a telling it stays told
    /// even after its post leaves the queue, because that is the one case
    /// where re-telling the occasion really would be a repeat.
    public static func markSeen(throughDepth depth: Int, in state: FeedState) -> FeedState {
        guard depth > 0 else { return state }
        var state = state
        for post in state.queue.prefix(depth) {
            state = record(post, in: state, wasSeen: true)
        }
        return state
    }

    /// Marks exactly these posts as read, at this moment.
    ///
    /// Not the prefix above them. The feed is arranged again on every visit,
    /// and a page somebody jumped past is a page they have not read.
    public static func markSeen(
        postIDs: Set<String>, at date: Date, in state: FeedState
    ) -> FeedState {
        state.queue.filter { postIDs.contains($0.id) }.reduce(state) {
            record($1, in: $0, wasSeen: true, seenAt: date)
        }
    }

    /// Regenerates E-G with new deterministic seeds. The candidate must be novel
    /// against every recorded telling; sibling substitution is the explicit
    /// escape hatch for small near-duplicate bursts.
    public static func refresh(
        previous: PostSpec,
        cluster: ClusterCandidate,
        context: RefreshContext
    ) throws -> RefreshResult? {
        // Refresh only ever happens on a post the reader is looking at, so
        // this telling and every earlier cut of it that reached the queue are
        // seen by construction — the novelty test must dodge all of them.
        var baseState = record(previous, in: context.state, wasSeen: true)
        let history = deliveredHistory(in: baseState)[
            RankingPolicy.occasionHistoryKey(cluster.id), default: []
        ]
        for attempt in 0..<24 {
            let attemptSeed = context.seed &+ UInt64(attempt)
            let generationContext = PostGenerationContext(
                assets: context.assets,
                signals: context.signals,
                referenceDate: context.referenceDate,
                deviceTimeZone: context.deviceTimeZone,
                namedPlaces: context.namedPlaces,
                ownerNames: context.ownerNames,
                configuration: context.configuration,
                baseSeed: attemptSeed,
                // Lent, never rebuilt: see `RefreshContext.placeIdentity`.
                placeIdentity: context.placeIdentity ?? .empty,
                downloadSessionAssetIDs: context.downloadSessionAssetIDs,
                placeNamer: context.placeNamer,
                sameShot: context.sameShot
            )
            let candidates = PostCandidateGenerator.generate(
                cluster: cluster,
                archetype: previous.archetype,
                context: generationContext
            )

            for rawCandidate in candidates {
                let candidate = maximizeMediaNovelty(
                    rawCandidate,
                    cluster: cluster,
                    history: history,
                    context: context
                )
                // Chasing novelty can hand back a second take of a shot the
                // cut already holds.
                guard SameShot.leaving(
                    [SameShot.Telling(frames: candidate.orderedAssetIDs)],
                    in: generationContext.sameShot
                )[0].isEmpty else { continue }
                // THE RE-WORDING LADDER IS GONE (0821). A re-cut that
                // collided only on wording used to be handed a seed offset
                // and asked for a different sentence, up to six times. A
                // caption is now a place and a date, so a second telling of
                // one afternoon at one place SAYS THE SAME TRUE THING and no
                // offset can move it. Nothing is lost: `isNovel`'s first arm
                // was written for precisely this case — a telling whose media
                // is almost entirely new is novel even when the date-derived
                // headline repeats — and it is now the arm that carries every
                // re-telling of a place the owner returns to.
                let prepared = try PostMaterializer.prepare(
                    candidate: candidate,
                    tracks: context.musicTracks
                )
                let comparisons = history.map {
                    novelty(
                        of: prepared.spec,
                        versus: $0,
                        siblingsByKeptID: context.siblingsByKeptID
                    )
                }
                guard comparisons.allSatisfy(\.isNovel) else { continue }
                // The summary mirrors the per-record rule. `differentHeadline`
                // is carried for the report only; see `RefreshNovelty`.
                let summary = RefreshNovelty(
                    differentOpening: comparisons.allSatisfy(\.differentOpening),
                    differentHeadline: comparisons.allSatisfy(\.differentHeadline),
                    differentMediaFraction: comparisons.map(\.differentMediaFraction).min() ?? 1,
                    usedDedupedSibling: comparisons.contains(where: \.usedDedupedSibling)
                )
                baseState = replacing(previous, with: prepared.spec, in: baseState)
                // Goes straight into the queue in front of the reader.
                baseState = record(prepared.spec, in: baseState, wasSeen: true)
                return RefreshResult(
                    post: prepared.spec,
                    prepared: prepared,
                    state: baseState,
                    novelty: summary,
                    attempts: attempt + 1
                )
            }
        }
        return nil
    }

    public static func novelty(
        of post: PostSpec,
        versus record: TellingRecord,
        siblingsByKeptID: [String: [String]] = [:]
    ) -> RefreshNovelty {
        let opening = post.orderedAssetIDs.first ?? ""
        let newAssets = Set(post.orderedAssetIDs)
        let denominator = max(1, max(newAssets.count, record.assetIDs.count))
        let difference = 1 - Double(newAssets.intersection(record.assetIDs).count)
            / Double(denominator)
        let siblingUsed = usesSibling(
            newAssets: newAssets,
            oldAssets: record.assetIDs,
            siblingsByKeptID: siblingsByKeptID
        )
        return RefreshNovelty(
            differentOpening: opening != record.openingAssetID,
            differentHeadline: post.headline.caseInsensitiveCompare(record.headline) != .orderedSame,
            differentMediaFraction: difference,
            usedDedupedSibling: siblingUsed
        )
    }

    private static func maximizeMediaNovelty(
        _ candidate: PostCandidate,
        cluster: ClusterCandidate,
        history: [TellingRecord],
        context: RefreshContext
    ) -> PostCandidate {
        guard !history.isEmpty else { return candidate }
        let demoted = Set(cluster.assetCohesion.filter(\.isDemoted).map(\.assetID))
        let candidateSet = Set(candidate.orderedAssetIDs)
        let historyFrequency = history.reduce(into: [String: Int]()) { result, record in
            for id in record.assetIDs { result[id, default: 0] += 1 }
        }
        let assetsByID = Dictionary(uniqueKeysWithValues: context.assets.map { ($0.stableID, $0) })
        let candidateMediaByID = Dictionary(
            uniqueKeysWithValues: candidate.orderedAssetIDs.compactMap { id in
                assetsByID[id].map { (id, $0.mediaType) }
            }
        )
        let fresh = cluster.assetIDs
            .filter {
                !candidateSet.contains($0)
                    && !demoted.contains($0)
                    && assetsByID[$0] != nil
                    && context.signals[$0] != nil
                    && context.signals[$0]?.isUtility == false
                    && (
                        candidate.archetype != .photoDump
                            || assetsByID[$0]?.mediaType != .video
                    )
            }
            .sorted { lhs, rhs in
                let lhsFrequency = historyFrequency[lhs, default: 0]
                let rhsFrequency = historyFrequency[rhs, default: 0]
                if lhsFrequency != rhsFrequency { return lhsFrequency < rhsFrequency }
                let lhsQuality = context.signals[lhs]?.aestheticScore ?? 0.5
                let rhsQuality = context.signals[rhs]?.aestheticScore ?? 0.5
                return lhsQuality == rhsQuality ? lhs < rhs : lhsQuality > rhsQuality
            }
        var result = candidate
        var replacements = fresh.makeIterator()
        let replaceable = result.orderedAssetIDs.indices.sorted { lhs, rhs in
            let lhsID = result.orderedAssetIDs[lhs]
            let rhsID = result.orderedAssetIDs[rhs]
            let lhsOpeningPenalty = history.contains { $0.openingAssetID == lhsID } ? 1 : 0
            let rhsOpeningPenalty = history.contains { $0.openingAssetID == rhsID } ? 1 : 0
            if lhsOpeningPenalty != rhsOpeningPenalty {
                return lhsOpeningPenalty > rhsOpeningPenalty
            }
            let lhsFrequency = historyFrequency[lhsID, default: 0]
            let rhsFrequency = historyFrequency[rhsID, default: 0]
            return lhsFrequency == rhsFrequency ? lhs < rhs : lhsFrequency > rhsFrequency
        }
        for index in replaceable {
            if history.allSatisfy({
                mediaDifference(Set(result.orderedAssetIDs), $0.assetIDs) >= 0.40
                    && result.orderedAssetIDs.first != $0.openingAssetID
            }) {
                break
            }
            guard let replacement = replacements.next(),
                  let asset = assetsByID[replacement] else { break }
            let oldID = result.orderedAssetIDs[index]
            if candidate.archetype == .thenAndNow,
               let oldAsset = assetsByID[oldID],
               localYear(oldAsset, timeZone: context.deviceTimeZone)
                    != localYear(asset, timeZone: context.deviceTimeZone) {
                continue
            }
            if candidate.archetype == .photoDump,
               candidateMediaByID[oldID] == .video {
                continue
            }
            result.orderedAssetIDs[index] = replacement
            let frame = result.cropHints[oldID]?.frame ?? .fullBleed9x16
            result.cropHints.removeValue(forKey: oldID)
            result.cropHints[replacement] = CropPlanner.hint(
                for: asset,
                signal: context.signals[replacement],
                frame: frame
            )
            result.videoTrims.removeValue(forKey: oldID)
            if asset.mediaType == .video {
                result.videoTrims[replacement] = PostCandidateGenerator.bestVideoTrim(
                    for: asset,
                    signal: context.signals[replacement]
                )
            }
        }

        // If normal alternatives are exhausted, introduce one recorded sibling.
        if !history.allSatisfy({
            mediaDifference(Set(result.orderedAssetIDs), $0.assetIDs) >= 0.40
        }) {
            for index in result.orderedAssetIDs.indices {
                let keeper = result.orderedAssetIDs[index]
                guard let sibling = context.siblingsByKeptID[keeper]?.first,
                      let asset = assetsByID[sibling],
                      let siblingSignal = context.signals[sibling],
                      !siblingSignal.isUtility,
                      candidate.archetype != .photoDump || asset.mediaType != .video,
                      candidate.archetype != .thenAndNow
                        || assetsByID[keeper].map({
                            localYear($0, timeZone: context.deviceTimeZone)
                                == localYear(asset, timeZone: context.deviceTimeZone)
                        }) == true else { continue }
                result.orderedAssetIDs[index] = sibling
                let frame = result.cropHints[keeper]?.frame ?? .fullBleed9x16
                result.cropHints.removeValue(forKey: keeper)
                result.cropHints[sibling] = CropPlanner.hint(
                    for: asset,
                    signal: context.signals[sibling],
                    frame: frame
                )
                result.videoTrims.removeValue(forKey: keeper)
                if asset.mediaType == .video {
                    result.videoTrims[sibling] = PostCandidateGenerator.bestVideoTrim(
                        for: asset,
                        signal: context.signals[sibling]
                    )
                }
                break
            }
        }
        refreshDerivedValues(
            &result,
            cluster: cluster,
            assetsByID: assetsByID,
            context: context
        )
        return result
    }

    private static func replacing(
        _ previous: PostSpec,
        with replacement: PostSpec,
        in state: FeedState
    ) -> FeedState {
        var state = state
        if let index = state.queue.firstIndex(where: { $0.id == previous.id }) {
            state.queue[index] = replacement
        }
        if state.likedPostIDs.remove(previous.id) != nil {
            state.likedPostIDs.insert(replacement.id)
        }
        state.lastShownPositions = [:]
        for (position, post) in state.queue.enumerated() {
            for assetID in post.orderedAssetIDs {
                state.lastShownPositions[assetID] = position
            }
        }
        return state
    }

    private static func mediaDifference(_ lhs: Set<String>, _ rhs: Set<String>) -> Double {
        1 - Double(lhs.intersection(rhs).count) / Double(max(1, max(lhs.count, rhs.count)))
    }

    private static func usesSibling(
        newAssets: Set<String>,
        oldAssets: Set<String>,
        siblingsByKeptID: [String: [String]]
    ) -> Bool {
        for (keeper, siblings) in siblingsByKeptID {
            let family = Set(siblings + [keeper])
            if !newAssets.intersection(family).isEmpty,
               !oldAssets.intersection(family).isEmpty,
               newAssets.intersection(family) != oldAssets.intersection(family) {
                return true
            }
        }
        return false
    }

    private static func localYear(_ asset: AssetRecord, timeZone: TimeZone) -> Int {
        ReplayMath.localComponents(
            asset.creationDate,
            timeZone: ReplayMath.timeZone(for: asset, fallback: timeZone),
            components: [.year]
        ).year ?? 0
    }

    static func refreshDerivedValues(
        _ candidate: inout PostCandidate,
        cluster: ClusterCandidate,
        assetsByID: [String: AssetRecord],
        context: RefreshContext
    ) {
        let selected = candidate.orderedAssetIDs.compactMap { assetsByID[$0] }
        guard let earliest = selected.min(by: {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }) else { return }
        let latest = selected.max {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        } ?? earliest
        let years = selected.map { localYear($0, timeZone: context.deviceTimeZone) }
        let labels = Array(
            Set(candidate.orderedAssetIDs.flatMap {
                context.signals[$0]?.sceneLabels.prefix(4).map(\.label) ?? []
            })
        ).sorted()
        // UPDATE THE FACT SHEET; DO NOT REBUILD IT.
        //
        // This used to assign a fresh `CaptionInputs(...)` with 10 of its 30
        // parameters, so the other 20 silently took their defaults —
        // `peopleCount: 0`, `holiday: nil`, `weekday: nil`,
        // `isAfterDark: false`, `spanSeconds: 0`, `venueName: nil`,
        // `largestFaceArea: 0`, and the rest. That clobbered the full sheet
        // `makeCaptionInputs` had built moments earlier in the same refresh.
        //
        // The words for *this* refresh were already resolved, so the damage was
        // invisible here — but the gutted sheet is what persists on
        // `PostSpec.captionInputs`, and therefore what every LATER writer
        // reads: the caption re-stamp and the trim/merge re-captioners. Those
        // writers were being handed a post with nobody in it, on no weekday, at
        // no venue — which is exactly the "nothing specific to say, so print
        // the calendar" failure mode, manufactured after the fact by the
        // refresh itself.
        //
        // A provable instance: `spanSeconds` defaulted to 0 and the `twin`
        // branch tests `spanSeconds <= 90`, so any two-still post re-captioned
        // from a refreshed sheet claimed "one moment, two frames" however far
        // apart the two frames actually were.
        //
        // Only the values this function genuinely re-derives are written.
        candidate.captionInputs.startDate = earliest.creationDate
        candidate.captionInputs.endDate = latest.creationDate
        // `features.season` is a placeholder on every lens but season and
        // trip; writing it back here re-poisoned the value generation had
        // already derived from the members. Same derivation, same anchor.
        candidate.captionInputs.season = ReplayMath.season(
            for: earliest.creationDate,
            timeZone: ReplayMath.timeZone(
                for: earliest, fallback: context.deviceTimeZone
            ),
            latitude: earliest.coordinate?.latitude
        ).0
        // The clock and the calendar, off the frames the telling ends up with
        // and resolved as they were the first time. The raw zone is whichever
        // one the photograph was ingested in, and months left over from the
        // last selection date this one by frames it does not show.
        let resolvedZone = candidate.captionInputs.startTimeZoneIdentifier
            ?? candidate.captionInputs.endTimeZoneIdentifier
        let timeFacts = CaptionTimeResolver.resolve(
            members: selected,
            deviceTimeZone: context.deviceTimeZone,
            neighborZoneIdentifier: { _ in resolvedZone }
        )
        candidate.captionInputs.startTimeZoneIdentifier = timeFacts.startZoneIdentifier
        candidate.captionInputs.endTimeZoneIdentifier = timeFacts.endZoneIdentifier
        candidate.captionInputs.deviceTimeZoneIdentifier = context.deviceTimeZone.identifier
        candidate.captionInputs.memberLocalYearMonths = timeFacts.memberLocalYearMonths
        CaptionOccasionFacts.restate(&candidate.captionInputs)
        candidate.captionInputs.labels = labels
        candidate.captionInputs.assetCount = selected.count
        candidate.captionInputs.anniversaryYears = {
            guard let minimum = years.min(),
                  let maximum = years.max(),
                  maximum > minimum else { return nil }
            return maximum - minimum
        }()
        // The frames changed under the name, so the name is asked for again.
        context.placeNamer?.rename(&candidate.captionInputs, for: selected)
        // A named place is owner-supplied and outranks a name read off the
        // pixels — but ONLY when there is one. `namedPlaces` is empty on a real
        // device, so assigning the lookup unconditionally erased every place
        // OCR had legitimately recovered.
        if let named = cluster.features.placeKey.flatMap({
            context.namedPlaces[$0]
        }) {
            candidate.captionInputs.placeName = named
            candidate.captionInputs.placeWasRead = false
        }

        let histogram = cluster.features.localHourHistogram
        let total = max(1, histogram.reduce(0, +))
        let nightCount = [0, 1, 2, 3, 22, 23].reduce(0) {
            $0 + (histogram.indices.contains($1) ? histogram[$1] : 0)
        }
        let night = Double(nightCount) / Double(total)
        let outdoors: Set<String> = [
            "beach", "forest", "garden", "mountain", "nature", "ocean",
            "outdoor", "park", "sky", "snow", "street"
        ]
        let outdoor = Set(labels).isDisjoint(with: outdoors) ? 0.15 : 1.0
        let selectedVideoShare = Double(selected.filter { $0.mediaType == .video }.count)
            / Double(max(1, selected.count))
        let selectedPeople = Double(
            candidate.orderedAssetIDs.filter {
                (context.signals[$0]?.faceCount ?? 0) > 0
            }.count
        ) / Double(max(1, selected.count))
        let energy = ReplayMath.clamp01(
            0.28
                + 0.26 * min(1, cluster.features.pace / 8)
                + 0.20 * selectedVideoShare
                + 0.26 * night
        )
        // Derived just above from the members — `features.season` is a
        // placeholder on every lens but season and trip.
        let warmthBase = candidate.captionInputs.season == .winter ? 0.32 : 0.62
        candidate.musicMood = MusicMoodVector(
            energy: energy,
            valence: ReplayMath.clamp01(0.42 + 0.24 * selectedPeople + 0.18 * outdoor),
            warmth: ReplayMath.clamp01(warmthBase + outdoor * 0.18),
            night: ReplayMath.clamp01(night)
        )
    }
}
