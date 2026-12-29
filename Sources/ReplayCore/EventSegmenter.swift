import Foundation

/// Stage B½ — the v4 atom builder.
///
/// Sessions answer "when was the camera out"; capture events answer "what
/// occasion was this". The segmenter refines each session bottom-up using the
/// user's own shooting rhythm (adaptive gap), place-cell changes, and visual
/// discontinuity on feature vectors. Every included asset lands in exactly one
/// event; junk never reaches this stage because segmentation runs on
/// prefiltered assets only.
///
/// Determinism: identical inputs yield identical events with stable IDs, so
/// event-derived cluster and post identities survive re-runs and checkpoints.
public enum EventSegmenter {
    public static func segment(
        assets: [AssetRecord],
        sessions: [Session],
        signals: [String: VisionSignals],
        configuration: TuningConfiguration,
        deviceTimeZone: TimeZone,
        prints: Set<String> = [],
        adaptiveGap: TimeInterval? = nil
    ) -> [CaptureEvent] {
        guard !assets.isEmpty else { return [] }
        let assetsByID = Dictionary(
            uniqueKeysWithValues: assets.map { ($0.stableID, $0) }
        )
        let adaptiveGap = adaptiveGap ?? adaptiveEventGap(
            sessions: sessions,
            assetsByID: assetsByID,
            configuration: configuration,
            deviceTimeZone: deviceTimeZone
        )
        // Old prints and what a camera saw while they were scanned are never one occasion.
        guard prints.isEmpty else {
            func half(_ isOfPrints: Bool) -> [CaptureEvent] {
                segment(
                    assets: assets.filter { prints.contains($0.stableID) == isOfPrints },
                    sessions: sessions, signals: signals, configuration: configuration,
                    deviceTimeZone: deviceTimeZone, adaptiveGap: adaptiveGap
                )
            }
            var scanned = half(true)
            for index in scanned.indices {
                scanned[index].id += SavingSession.mark
                scanned[index].localDayKey += SavingSession.mark
            }
            return (half(false) + scanned).sorted {
                $0.startDate == $1.startDate ? $0.id < $1.id : $0.startDate < $1.startDate
            }
        }

        let sessions = sessions.contains { $0.isOfTheOtherPhone }
            ? withTheirOwnKind(sessions, assetsByID: assetsByID, signals: signals, configuration: configuration)
            : sessions
        var events: [String: [CaptureEvent]] = [:]
        for session in sessions.sorted(by: {
            $0.startDate == $1.startDate ? $0.id < $1.id : $0.startDate < $1.startDate
        }) {
            let members = session.assetIDs.compactMap { assetsByID[$0] }
            guard !members.isEmpty else { continue }
            let segments = split(
                members,
                adaptiveGap: adaptiveGap,
                signals: signals,
                configuration: configuration,
                deviceTimeZone: deviceTimeZone
            )
            events[session.mark, default: []] += segments.map {
                makeEvent(from: $0, signals: signals, deviceTimeZone: deviceTimeZone)
            }
        }
        // Each phone goes through its day as if the other were not there.
        let coalesced = ["", SessionClusterer.otherPhoneMark, nobodysMark].flatMap { mark in
            coalesceOccasions(
                events[mark, default: []].sorted {
                    $0.startDate == $1.startDate ? $0.id < $1.id : $0.startDate < $1.startDate
                },
                assetsByID: assetsByID,
                signals: signals,
                configuration: configuration,
                deviceTimeZone: deviceTimeZone
            ).map {
                var event = $0
                event.id += mark
                event.localDayKey += mark
                return event
            }
        }
        // Anchor IDs can collide when two short events share a half-hour
        // median bucket; suffix later twins chronologically so identity
        // stays deterministic and unique.
        var seenIDs: [String: Int] = [:]
        return coalesced.sorted {
            $0.startDate == $1.startDate ? $0.id < $1.id : $0.startDate < $1.startDate
        }.map { event in
            let count = seenIDs[event.id, default: 0] + 1
            seenIDs[event.id] = count
            guard count > 1 else { return event }
            var renamed = event
            renamed.id = "\(event.id)-\(count)"
            return renamed
        }
    }

    /// Stands behind what may be of either phone, wherever days are told apart.
    static let nobodysMark = "-somewhere"

    /// These sittings, and what has no place is with the phone whose pictures it looks like.
    /// The clock put it with the nearest in time, which says little while both take pictures.
    /// Where it looks like neither it is told by itself, under no town.
    private static func withTheirOwnKind(
        _ sessions: [Session],
        assetsByID: [String: AssetRecord],
        signals: [String: VisionSignals],
        configuration: TuningConfiguration
    ) -> [Session] {
        func looks(_ session: Session) -> [[Double]] {
            session.assetIDs.compactMap { assetsByID[$0] }
                .filter { validCoordinate($0) != nil }
                .flatMap { collectVector($0, signals: signals) }
        }
        func isNear(_ asset: AssetRecord, _ session: Session) -> Bool {
            let pause = configuration.occasionMergeMaximumGap
            return asset.creationDate >= session.startDate - pause
                && asset.creationDate <= session.endDate + pause
        }
        var sessions = sessions
        let before = sessions
        let others = before.indices.filter { before[$0].isOfTheOtherPhone }
        var meanwhile: [Int: [Int]] = [:]
        for at in before.indices where !others.contains(at) {
            for other in others where before[at].startDate <= before[other].endDate
                && before[other].startDate <= before[at].endDate {
                meanwhile[at, default: []].append(other)
                meanwhile[other, default: []].append(at)
            }
        }
        for (at, session) in before.enumerated() {
            guard let beside = meanwhile[at] else { continue }
            let own = looks(session), others = beside.map { ($0, looks(before[$0])) }
            var nobodys = session
            nobodys.id += nobodysMark
            nobodys.assetIDs = []
            for id in session.assetIDs {
                guard let asset = assetsByID[id], validCoordinate(asset) == nil,
                      let look = collectVector(asset, signals: signals).first else { continue }
                func away(_ looks: [[Double]]) -> Double {
                    looks.compactMap { ReplayMath.vectorDistance(look, $0) }.min() ?? .infinity
                }
                guard let (nearest, distance) = others.map({ ($0.0, away($0.1)) }).min(by: { $0.1 < $1.1 })
                else { continue }
                let mine = away(own)
                if min(mine, distance) > configuration.eventEmbeddingSplitDistance {
                    // Long after the other phone rested the clock does say whose it is.
                    guard beside.contains(where: { isNear(asset, before[$0]) }) else { continue }
                    nobodys.assetIDs.append(id)
                } else if distance < mine {
                    sessions[nearest].assetIDs.append(id)
                } else {
                    continue
                }
                sessions[at].assetIDs.removeAll { $0 == id }
            }
            if !nobodys.assetIDs.isEmpty { sessions.append(nobodys) }
        }
        return sessions
    }

    /// One evening is one occasion. Segmentation cuts aggressively (adaptive gap,
    /// place jumps, visual discontinuity) and this repairs it: consecutive events
    /// on the same local day re-join when the pause is short, neither side places
    /// them apart, and their visual centroids agree. Agreement is required as
    /// positive evidence, because a concert and an afterparty minutes apart are
    /// two stories and only content says so; events without vectors never merge.
    /// Runs passes to a fixpoint, since a fragment may be close to the whole
    /// event though far from its first part.
    static func coalesceOccasions(
        _ events: [CaptureEvent],
        assetsByID: [String: AssetRecord],
        signals: [String: VisionSignals],
        configuration: TuningConfiguration,
        deviceTimeZone: TimeZone
    ) -> [CaptureEvent] {
        var current = events
        for _ in 0..<4 {
            let next = coalesceOnePass(
                current,
                assetsByID: assetsByID,
                signals: signals,
                configuration: configuration,
                deviceTimeZone: deviceTimeZone
            )
            if next.count == current.count { break }
            current = next
        }
        return current
    }

    private static func coalesceOnePass(
        _ events: [CaptureEvent],
        assetsByID: [String: AssetRecord],
        signals: [String: VisionSignals],
        configuration: TuningConfiguration,
        deviceTimeZone: TimeZone
    ) -> [CaptureEvent] {
        let maximumGap = configuration.occasionMergeMaximumGap
        guard maximumGap > 0, events.count > 1 else { return events }
        var merged: [[CaptureEvent]] = []
        var current: [CaptureEvent] = []
        for event in events {
            guard let previous = current.last else {
                current = [event]
                continue
            }
            // No same-day requirement: a party crosses local midnight, and a GPS-less
            // indoor fragment falls back to the device's time zone, which can date it to
            // the next day. The bounded gap guards against sleeping through. Negative gaps
            // (overlap) are the strongest same-occasion evidence.
            let gap = event.startDate.timeIntervalSince(previous.endDate)
            let placeCompatible: Bool
            if let lhs = previous.representativeCoordinate,
               let rhs = event.representativeCoordinate {
                placeCompatible = ReplayMath.haversineKilometers(lhs, rhs)
                    <= configuration.occasionMergeMaximumKilometers
            } else {
                // A missing coordinate is exactly the failure being repaired:
                // indoor pre-show photos carry no GPS and must not be exiled
                // from the night they belong to.
                placeCompatible = true
            }
            if gap <= maximumGap, placeCompatible,
               visuallyCompatible(
                   previous, event,
                   signals: signals,
                   configuration: configuration
               ) {
                current.append(event)
            } else {
                merged.append(current)
                current = [event]
            }
        }
        if !current.isEmpty { merged.append(current) }
        return merged.map { group in
            guard group.count > 1 else { return group[0] }
            let members = group
                .flatMap(\.assetIDs)
                .compactMap { assetsByID[$0] }
            return makeEvent(
                from: members,
                signals: signals,
                deviceTimeZone: deviceTimeZone
            )
        }
    }

    /// Whole-event centroid comparison, capped at 24 vectors per side.
    /// Whole-event (not boundary frames) is deliberate: segmentation cut at
    /// the exact point of maximum visual discontinuity, so boundary frames
    /// always look different — the question is whether the two milieus as a
    /// whole are one occasion. Same-occasion fragments measure ≤ 0.8 on the
    /// unit-vector scale; unrelated content ≈ 1.1.
    private static func visuallyCompatible(
        _ lhs: CaptureEvent,
        _ rhs: CaptureEvent,
        signals: [String: VisionSignals],
        configuration: TuningConfiguration
    ) -> Bool {
        // Real Vision feature prints only (dim ≥ 16): synthetic/degenerate
        // vectors are not evidence, and without evidence there is no merge.
        func centroid(_ event: CaptureEvent) -> [Double]? {
            var vectors: [[Double]] = []
            for assetID in event.assetIDs {
                guard let vector = signals[assetID]?.featureVector,
                      vector.count >= 16,
                      vectors.first.map({ $0.count == vector.count }) ?? true
                else { continue }
                vectors.append(vector)
                if vectors.count >= 24 { break }
            }
            guard !vectors.isEmpty else { return nil }
            return ReplayMath.centroid(vectors)
        }
        guard let left = centroid(lhs), let right = centroid(rhs),
              let distance = ReplayMath.vectorDistance(left, right) else {
            return false
        }
        return distance <= configuration.occasionMergeMaximumCentroidDistance
    }

    /// The gap that ends an event, learned from the library itself: a dense
    /// shooter's sessions split into distinct occasions at minutes-scale
    /// pauses, while a sparse shooter's few frames per outing stay together.
    /// Clamped to [eventMinimumGap, sessionTimeGap]; with too few observations
    /// the session boundary is the only temporal cut.
    static func adaptiveEventGap(
        sessions: [Session],
        assetsByID: [String: AssetRecord],
        configuration: TuningConfiguration,
        deviceTimeZone: TimeZone
    ) -> TimeInterval {
        var gaps: [Double] = []
        for session in sessions {
            let ordered = session.assetIDs
                .compactMap { assetsByID[$0] }
                .map {
                    ReplayLocalCalendar.wallClockDate(
                        for: $0,
                        fallbackTimeZone: deviceTimeZone
                    )
                }
                .sorted()
            guard ordered.count > 1 else { continue }
            for index in 1..<ordered.count {
                let gap = ordered[index].timeIntervalSince(ordered[index - 1])
                if gap >= 1 { gaps.append(gap) }
            }
        }
        let ceiling = max(configuration.eventMinimumGap, configuration.sessionTimeGap)
        guard gaps.count >= 24 else { return ceiling }
        let seed = ReplayMath.percentile(
            gaps,
            ReplayMath.clamp01(configuration.eventGapPercentile)
        )
        let scaled = seed * max(1, configuration.eventGapMultiplier)
        return min(ceiling, max(configuration.eventMinimumGap, scaled))
    }

    private static func split(
        _ members: [AssetRecord],
        adaptiveGap: TimeInterval,
        signals: [String: VisionSignals],
        configuration: TuningConfiguration,
        deviceTimeZone: TimeZone
    ) -> [[AssetRecord]] {
        let ordered = members.sorted {
            let lhs = ReplayLocalCalendar.wallClockDate(for: $0, fallbackTimeZone: deviceTimeZone)
            let rhs = ReplayLocalCalendar.wallClockDate(for: $1, fallbackTimeZone: deviceTimeZone)
            if lhs != rhs { return lhs < rhs }
            if $0.creationDate != $1.creationDate { return $0.creationDate < $1.creationDate }
            return $0.stableID < $1.stableID
        }
        guard ordered.count > 1 else { return [ordered] }

        var segments: [[AssetRecord]] = []
        var current: [AssetRecord] = [ordered[0]]
        // The rolling visual centroid uses the last few *scored* members so a
        // single odd frame cannot flip the theme, and unscored assets simply
        // carry no opinion.
        var recentVectors: [[Double]] = collectVector(ordered[0], signals: signals)

        for asset in ordered.dropFirst() {
            let previous = current[current.count - 1]
            let gap = ReplayLocalCalendar.wallClockDate(
                for: asset, fallbackTimeZone: deviceTimeZone
            ).timeIntervalSince(
                ReplayLocalCalendar.wallClockDate(
                    for: previous, fallbackTimeZone: deviceTimeZone
                )
            )

            var shouldSplit = false
            if gap > adaptiveGap {
                shouldSplit = true
            }
            // Within-session place jumps below the session distance gap (a
            // drive across town mid-afternoon) still separate occasions.
            if !shouldSplit,
               gap > configuration.eventMinimumGap / 3,
               let previousCoordinate = validCoordinate(previous),
               let coordinate = validCoordinate(asset),
               ReplayMath.haversineKilometers(previousCoordinate, coordinate) > 2.5 {
                shouldSplit = true
            }
            // Visual discontinuity: far from the event's rolling centroid AND
            // separated by a real pause. Distance alone must not split — the
            // camera pans, subjects change mid-party.
            if !shouldSplit,
               gap > configuration.eventEmbeddingMinimumGap,
               !recentVectors.isEmpty,
               let vector = collectVector(asset, signals: signals).first {
                let centroid = ReplayMath.centroid(recentVectors)
                if let distance = ReplayMath.vectorDistance(vector, centroid),
                   distance > configuration.eventEmbeddingSplitDistance {
                    shouldSplit = true
                }
            }

            if shouldSplit {
                segments.append(current)
                current = [asset]
                recentVectors = collectVector(asset, signals: signals)
            } else {
                current.append(asset)
                if let vector = collectVector(asset, signals: signals).first {
                    recentVectors.append(vector)
                    if recentVectors.count > 4 {
                        recentVectors.removeFirst()
                    }
                }
            }
        }
        segments.append(current)
        return segments
    }

    private static func validCoordinate(_ asset: AssetRecord) -> Coordinate? {
        asset.coordinate.flatMap { ReplayGeography.isValid($0) ? $0 : nil }
    }

    private static func collectVector(
        _ asset: AssetRecord,
        signals: [String: VisionSignals]
    ) -> [[Double]] {
        guard let vector = signals[asset.stableID]?.featureVector,
              !vector.isEmpty else { return [] }
        return [vector]
    }

    private static func makeEvent(
        from members: [AssetRecord],
        signals: [String: VisionSignals],
        deviceTimeZone: TimeZone
    ) -> CaptureEvent {
        let ordered = members.sorted {
            $0.creationDate == $1.creationDate
                ? $0.stableID < $1.stableID
                : $0.creationDate < $1.creationDate
        }
        let startDate = ordered.first?.creationDate ?? .distantPast
        let endDate = ordered.last?.creationDate ?? startDate
        let coordinate = ReplayGeography.centroid(
            of: ordered.compactMap(validCoordinate)
        )

        var timeZoneCounts: [String: Int] = [:]
        for asset in ordered {
            let zone = ReplayMath.timeZone(for: asset, fallback: deviceTimeZone)
            timeZoneCounts[zone.identifier, default: 0] += 1
        }
        let zoneIdentifier = timeZoneCounts.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }.first?.key
        let zone = zoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? deviceTimeZone
        let parts = ReplayMath.localComponents(
            startDate,
            timeZone: zone,
            components: [.year, .month, .day]
        )
        let dayKey = String(
            format: "%04d-%02d-%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0
        )

        var faceAssets = 0.0
        var aestheticSum = 0.0
        var scored = 0.0
        var videos = 0
        var labelWeights: [String: Double] = [:]
        for asset in ordered {
            if asset.mediaType == .video { videos += 1 }
            guard let signal = signals[asset.stableID] else { continue }
            scored += 1
            aestheticSum += signal.aestheticScore
            if signal.faceCount > 0 { faceAssets += 1 }
            for label in signal.sceneLabels.prefix(4) {
                labelWeights[label.label, default: 0] += label.confidence
            }
        }
        let topLabels = labelWeights.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }.prefix(6).map { SceneLabel($0.key, confidence: min(1, $0.value / max(1, scored))) }

        // Identity is anchored in time, not membership: a membership hash would rename
        // the event whenever one frame's junk result landed mid-stream, orphaning
        // telling history. The local day plus the median capture's half-hour bucket
        // names the same occasion across growth; segment() disambiguates neighbours.
        let medianDate = ordered[ordered.count / 2].creationDate
        let medianBucket = String(
            Int(medianDate.timeIntervalSince1970 / 1_800), radix: 36
        )
        return CaptureEvent(
            id: "event-\(dayKey)-\(medianBucket)",
            assetIDs: ordered.map(\.stableID),
            startDate: startDate,
            endDate: endDate,
            representativeCoordinate: coordinate,
            localTimeZoneIdentifier: zoneIdentifier,
            localDayKey: dayKey,
            faceDensity: scored > 0 ? faceAssets / scored : 0,
            meanAesthetic: scored > 0 ? aestheticSum / scored : 0,
            worthiness: EventWorthiness.score(ordered, signals: signals),
            photoCount: ordered.count - videos,
            videoCount: videos,
            topLabels: topLabels
        )
    }
}

/// The shared "does this deserve a post" formula, factored out of post
/// generation so events carry it as a first-class property computed once.
public enum EventWorthiness {
    /// Tuned to the vocabulary Vision emits on real camera rolls, not to words
    /// like "receipt" that the classifier rarely produces.
    /// "receipt" that the classifier rarely produces.
    public static let utilitySubjects: Set<String> = [
        "packaging", "box", "carton", "bottle", "label", "medicine",
        "appliance", "document", "paper", "text", "receipt", "tool",
        "cable", "hardware", "furniture", "menu", "whiteboard",
        "printed_page", "handwriting", "chart", "diagram", "screenshot",
        "machine", "consumer_electronics", "electronics", "computer",
        "laptop", "computer_monitor", "monitor", "television", "screen",
        "display", "wood_processed", "wire", "wiring", "cord",
        "circuit_board", "cabinet", "washbasin", "bathroom_faucet",
        "keypad", "passport", "id_card"
    ]

    /// Domestic still-life subjects that count only at the event level: a bowl
    /// inside a dinner party is texture, but an event of nothing but bowls,
    /// bedding and exercise machines is documentation. Never used for asset-level
    /// discards, since food photos are real memories inside real events.
    static let domesticSubjects: Set<String> = [
        "food", "cereal", "bedding", "housewares", "pillow", "treadmill",
        "tableware"
    ]

    /// Whether the curated utility or domestic vocabulary claims the frame's own
    /// top labels.
    ///
    /// `isUtilityFrame` reads `sceneLabels.first`, so labels tied at the top would
    /// make the result depend on sort order. The top set is read off the frame's
    /// own distribution instead: labels in descending confidence until half the
    /// total confidence is covered, with no threshold. A frame is claimed when any
    /// label in that set is curated utility or domestic.
    static func topLabelMassIsUtility(_ signal: VisionSignals) -> Bool {
        let ranked = signal.sceneLabels
            .filter { $0.confidence > 0 }
            .sorted {
                $0.confidence == $1.confidence
                    ? $0.label < $1.label
                    : $0.confidence > $1.confidence
            }
        guard !ranked.isEmpty else { return false }
        let total = ranked.reduce(0.0) { $0 + $1.confidence }
        var covered = 0.0
        for label in ranked {
            covered += label.confidence
            if utilitySubjects.contains(label.label)
                || domesticSubjects.contains(label.label) { return true }
            if covered * 2 >= total { break }
        }
        return false
    }

    /// One frame's utility verdict for share computations: a utility top
    /// label, or a documentation *scene* Vision only names by co-occurrence.
    static func isUtilityFrame(_ signal: VisionSignals) -> Bool {
        if let top = signal.sceneLabels.first,
           utilitySubjects.contains(top.label)
               || domesticSubjects.contains(top.label) {
            return true
        }
        return isDocumentationScene(signal, strict: false)
    }

    /// Work-site progress shots, lecture slides, price tags: Vision names these
    /// only through label pairs (structure + wood_processed, document +
    /// screenshot), so single-label vocabularies miss them. `strict` is the
    /// asset-discard bar and guards real memories that share the vocabulary:
    /// furnished interiors, outdoor ruins, pets on blankets. The loose form only
    /// feeds event-level utility shares, where mixed events dilute it.
    static func isDocumentationScene(
        _ signal: VisionSignals,
        strict: Bool
    ) -> Bool {
        func confidence(_ name: String) -> Double {
            signal.sceneLabels.first { $0.label == name }?.confidence ?? 0
        }
        let peopleConfidence = confidence("people")

        // Documents check first, and one or two faces cannot veto them, because the
        // portraits on a passport register as faces. Three or more faces is a group,
        // and Vision can hallucinate document labels on flash-lit groups, so groups
        // are spared.
        if signal.faceCount <= 2,
           peopleConfidence < 0.85,
           confidence("document") >= (strict ? 0.20 : 0.18),
           max(
               confidence("screenshot"), confidence("printed_page"),
               confidence("handwriting")
           ) >= (strict ? 0.15 : 0.18) {
            return true
        }

        // For everything below, a face with real frame area — someone
        // actually in the room — or a people-led scene protects the photo.
        guard !signal.hasBigFace,
              peopleConfidence < 0.85
        else { return false }
        // Any animal presence, even faint: a dog on a wooden floor came back
        // structure:0.73/wood_processed:0.73 with canine trailing at 0.17 and
        // died as a bare room. Construction shots never carry pets.
        let animal = max(
            confidence("animal"), confidence("canine"), confidence("dog"),
            confidence("cat"), confidence("mammal"), confidence("pet")
        )
        let outdoorish = max(confidence("outdoor"), confidence("rocks"))
        let bar = strict ? 0.45 : 0.30

        // Bare rooms mid-build. Furnished interiors (a lodge, a kitchen you
        // cooked in) keep furniture/table labels and stay out of the strict
        // wall; the loose share still counts them so a pure-documentation
        // event cannot hide behind one armchair.
        if confidence("structure") >= bar, confidence("wood_processed") >= bar {
            if !strict { return true }
            if confidence("furniture") < 0.3, confidence("table") < 0.3,
               outdoorish < 0.25, animal < 0.15 {
                return true
            }
        }
        // Doorway/window documentation. Outdoor guards keep stone ruins and
        // arches photographed on real days out.
        if confidence("conveyance") >= bar, confidence("portal") >= bar {
            if !strict { return true }
            if outdoorish < 0.25,
               max(confidence("wood_processed"), confidence("interior_room")) >= 0.3 {
                return true
            }
        }
        if confidence("interior_room") >= 0.3,
           max(
               confidence("bathroom"), confidence("washbasin"),
               confidence("cabinet"), confidence("bathroom_faucet")
           ) >= 0.3 {
            return true
        }
        if confidence("cord") >= (strict ? 0.5 : 0.3) { return true }
        if confidence("classroom") >= (strict ? 0.6 : 0.5) { return true }
        if confidence("whiteboard") >= 0.25 || confidence("podium") >= 0.35 {
            return !strict || confidence("people") < 0.5
        }
        // Packing piles and fabric closeups; the animal guard keeps pets on
        // blankets. A high-quality frame shot ON living furniture is someone
        // photographing a moment there (a white dog lost in a white blanket
        // carries no animal label at all) — inventories are shot on floors.
        if confidence("material") >= (strict ? 0.6 : 0.45),
           confidence("textile") >= (strict ? 0.6 : 0.45),
           animal < 0.2,
           !(strict && signal.aestheticScore >= 0.7
               && max(confidence("sofa"), confidence("furniture")) >= 0.2) {
            return true
        }
        // Photographed book pages and posters read as high-confidence flat
        // art with no one in frame; gallery visits keep people or context.
        if confidence("art") >= (strict ? 0.6 : 0.55),
           confidence("illustrations") >= (strict ? 0.6 : 0.55),
           animal < 0.2 {
            return true
        }
        // A camera video pointed at a televised match: strong pitch labels
        // with nobody detectable and none of the stands vocabulary
        // (crowd/stadium/arena/structure) that every real from-the-seats
        // shot carries.
        if max(confidence("soccer"), confidence("ballgames")) >= 0.6,
           confidence("grass") >= 0.8,
           max(
               confidence("crowd"), confidence("audience"),
               confidence("stadium"), confidence("arena"),
               confidence("structure")
           ) < 0.25 {
            return true
        }
        // Murky utility closeups: Vision can barely name them (a zipper on a
        // table came back structure:0.25/cord/tool, a seatback card
        // machine:0.17/keypad), but whatever it half-sees is an object, not a
        // scene. Real low-confidence frames name places (cityscape, rocks),
        // not hardware.
        // 0.40, up from 0.28: the accidental pocket shots (denim at
        // structure:0.34) sat between the two. Verified against all 71
        // reconstructable device clusters — the raise kills exactly the
        // "textures" post and nothing else, because real scenes at 0.3-ish
        // confidence carry experience vocabulary and stay exempt below.
        if !RuleSwitches.isDisabled("gen.murkyCloseup"),
           let top = signal.sceneLabels.first, top.confidence < 0.40 {
            if signal.sceneLabels.prefix(4).contains(
                where: { utilitySubjects.contains($0.label) }
            ) {
                return true
            }
            // Breaker panels, tile corners, and cable runs come back as
            // structure:0.11/material:0.24 — nothing nameable, no one in
            // frame, and none of the vocabulary any real scene carries
            // (places, sky, people, animals, food). Empty-label frames stay
            // exempt: zero coverage is fail-open, near-zero is evidence.
            if !signal.sceneLabels.contains(where: {
                $0.confidence >= 0.15 && SceneWords.anyScene.contains($0.label)
            }) {
                return true
            }
        }
        return false
    }

    /// A face shown *on* a screen, page, or product is content, not company.
    /// Utility-subject frames must not earn people credit from them — but
    /// three or more faces is a group photo whatever the top label claims
    /// (Vision calls flash-lit group shots document:0.8, and the veto was
    /// discarding them as products).
    static func countsPeople(_ signal: VisionSignals) -> Bool {
        guard signal.faceCount > 0 else { return false }
        if signal.faceCount >= 3,
           signal.faceRects.contains(where: { $0.width * $0.height >= 0.01 }) {
            return true
        }
        // Many small faces do not count as people: a photographed squad list is a
        // dozen card portraits. Face size stays the test, since real people are near
        // enough to see.
        if let top = signal.sceneLabels.first?.label,
           utilitySubjects.contains(top) {
            return false
        }
        return true
    }

    public static func score(
        _ assets: [AssetRecord],
        signals: [String: VisionSignals]
    ) -> Double {
        guard !assets.isEmpty else { return 0 }
        var faceAssets = 0.0
        var utilityTop = 0.0
        var experienceAny = 0.0
        var aestheticSum = 0.0
        var favorites = 0.0
        var scored = 0.0
        for asset in assets {
            if asset.isFavorite { favorites += 1 }
            guard let signal = signals[asset.stableID] else { continue }
            scored += 1
            aestheticSum += signal.aestheticScore
            if countsPeople(signal) { faceAssets += 1 }
            // Documentation scenes count as utility even when their top label
            // is a co-occurrence pattern ("people" over a dark lecture hall,
            // "structure" over a bare room) — and such a frame must never
            // also earn experience credit, which is how six projected slides
            // once scored as a worthy outing.
            if isUtilityFrame(signal) {
                utilityTop += 1
            } else {
                // Fail open on vocabulary: any scene that is not a known
                // utility subject counts as an experience.
                experienceAny += 1
            }
        }
        guard scored > 0 else { return 0.5 }
        let count = Double(assets.count)
        let people = faceAssets / scored
        let experience = experienceAny / scored
        let quality = min(1, max(0, (aestheticSum / scored - 0.35) / 0.45))
        let favorite = min(1, favorites / count * 3)
        var score = 0.34 * people
            + 0.26 * experience
            + 0.28 * quality
            + 0.12 * favorite
        let utilityShare = utilityTop / scored
        if utilityShare >= 0.5, people < 0.15 {
            score *= 0.25
        }
        return ReplayMath.clamp01(score)
    }
}
