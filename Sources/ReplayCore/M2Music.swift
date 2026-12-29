import Foundation

public enum MusicManifestError: Error, Codable, Hashable, Sendable, CustomStringConvertible {
    case emptyManifest
    case duplicateTrackID(String)
    case missingField(trackID: String, field: String)
    case invalidRange(trackID: String, field: String)
    case invalidLicense(trackID: String, license: String)

    public var description: String {
        switch self {
        case .emptyManifest:
            return "The music manifest contains no tracks."
        case let .duplicateTrackID(id):
            return "The music manifest repeats track id '\(id)'."
        case let .missingField(id, field):
            return "Track '\(id)' is missing required field '\(field)'."
        case let .invalidRange(id, field):
            return "Track '\(id)' has an invalid \(field) value."
        case let .invalidLicense(id, license):
            return "Track '\(id)' has unsupported license '\(license)'."
        }
    }
}

public struct MusicManifest: Codable, Hashable, Sendable {
    public var tracks: [MusicTrack]

    public init(tracks: [MusicTrack]) throws {
        self.tracks = tracks
        try validate()
    }

    init(validated tracks: [MusicTrack]) { self.tracks = tracks }

    public init(from decoder: any Decoder) throws {
        if let array = try? decoder.singleValueContainer().decode([MusicTrack].self) {
            tracks = array
        } else {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            tracks = try container.decode([MusicTrack].self, forKey: .tracks)
        }
        try validate()
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tracks, forKey: .tracks)
    }

    public static func decode(_ data: Data) throws -> MusicManifest {
        try JSONDecoder().decode(MusicManifest.self, from: data)
    }

    public func validate() throws {
        guard !tracks.isEmpty else { throw MusicManifestError.emptyManifest }
        var ids: Set<String> = []
        for track in tracks {
            let id = track.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else {
                throw MusicManifestError.missingField(trackID: "<unknown>", field: "id")
            }
            guard ids.insert(id).inserted else {
                throw MusicManifestError.duplicateTrackID(id)
            }
            guard !track.filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw MusicManifestError.missingField(trackID: id, field: "filename")
            }
            guard track.bpm >= 20, track.bpm <= 300 else {
                throw MusicManifestError.invalidRange(trackID: id, field: "bpm")
            }
            guard track.energy.isFinite, (0...1).contains(track.energy) else {
                throw MusicManifestError.invalidRange(trackID: id, field: "energy")
            }
            guard track.valence.isFinite, (0...1).contains(track.valence) else {
                throw MusicManifestError.invalidRange(trackID: id, field: "valence")
            }
            guard (0...1).contains(track.warmth ?? 0) else {
                throw MusicManifestError.invalidRange(trackID: id, field: "warmth")
            }
            guard (0...1).contains(track.night ?? 0) else {
                throw MusicManifestError.invalidRange(trackID: id, field: "night")
            }
            let license = track.license.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !license.isEmpty else {
                throw MusicManifestError.missingField(trackID: id, field: "license")
            }
            guard MusicLicensePolicy.isAllowed(license) else {
                throw MusicManifestError.invalidLicense(trackID: id, license: license)
            }
            // A CC-BY track shipped without a credit is a licence violation, so
            // treat a missing attribution as an invalid licence rather than a
            // cosmetic omission.
            guard !MusicLicensePolicy.requiresAttribution(license)
                || !(track.attribution ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .isEmpty else {
                throw MusicManifestError.invalidLicense(trackID: id, license: license)
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case tracks
    }
}

public enum MusicLicensePolicy {
    /// Ambiguous marketing terms such as "royalty free" are rejected. A
    /// purchased replacement must explicitly assert redistribution rights and
    /// include a human-auditable contract/evidence reference after the colon.
    public static func isAllowed(_ license: String) -> Bool {
        let normalized = license
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let purchasedPrefix = "purchased-for-redistribution:"
        let purchasedEvidence = normalized.hasPrefix(purchasedPrefix)
            && !String(normalized.dropFirst(purchasedPrefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty
        // CC-BY grants exactly the two rights an export needs — redistribution
        // and synchronization — provided attribution is given, which the
        // manifest validator enforces separately. Without it most
        // well-produced freely licensed music is ruled out. NC and ND are unusable: NC
        // bars commercial distribution, and trimming a track and syncing it to
        // video is precisely the derivative ND forbids.
        let attributionRequired = normalized.hasPrefix("cc-by-")
            || normalized.hasPrefix("cc by ")
            || normalized.hasPrefix("cc-by ")
        let excluded = normalized.contains("-nc") || normalized.contains("-nd")
            || normalized.contains(" nc") || normalized.contains(" nd")
            || normalized.contains("noncommercial")
            || normalized.contains("noderiv")
        return normalized == "cc0"
            || normalized.hasPrefix("cc0-")
            || normalized.hasPrefix("cc0 ")
            || normalized == "generated"
            || normalized.hasPrefix("generated:")
            || normalized.hasPrefix("generated by")
            || (attributionRequired && !excluded)
            || purchasedEvidence
    }

    /// True when the licence obliges the bundle to credit the author, so the
    /// manifest can refuse a track that fails to carry an attribution string.
    public static func requiresAttribution(_ license: String) -> Bool {
        let normalized = license
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return normalized.hasPrefix("cc-by")
            || normalized.hasPrefix("cc by")
    }
}

public struct MusicMatchScore: Codable, Hashable, Sendable {
    public var trackID: String
    public var distance: Double

    public init(trackID: String, distance: Double) {
        self.trackID = trackID
        self.distance = distance
    }
}

public struct MusicMatch: Codable, Hashable, Sendable {
    public var track: MusicTrack
    public var distance: Double
    public var topMatches: [MusicMatchScore]

    public init(track: MusicTrack, distance: Double, topMatches: [MusicMatchScore]) {
        self.track = track
        self.distance = distance
        self.topMatches = topMatches
    }
}

public enum MusicMatcher {
    /// Pure vector matching. Seed jitter is limited to the closest few licensed
    /// tracks, giving Refresh variety without choosing a musically remote track.
    ///
    /// The pool scales with the catalogue. A fixed three was the entire variety
    /// budget when the bundle held nine tracks; on a catalogue several times
    /// that size it would have kept Refresh circling the same trio no matter
    /// how much music was added.
    public static func match(
        target: MusicMoodVector,
        tracks: [MusicTrack],
        seed: UInt64
    ) throws -> MusicMatch {
        let ranked = try rankedTracks(target: target, tracks: tracks)
        let top = Array(ranked.prefix(min(ranked.count, max(3, ranked.count / 8))))
        var generator = ReplaySeededGenerator(seed: seed)
        let selected = top[generator.index(upperBound: top.count)]
        return MusicMatch(
            track: selected.track,
            distance: selected.distance,
            topMatches: top.map {
                MusicMatchScore(trackID: $0.track.id, distance: $0.distance)
            }
        )
    }

    static func rankedTracks(
        target: MusicMoodVector,
        tracks: [MusicTrack]
    ) throws -> [(track: MusicTrack, distance: Double)] {
        guard !tracks.isEmpty else { throw MusicManifestError.emptyManifest }
        let manifest = MusicManifest(validated: tracks)
        var scoredTracks: [(track: MusicTrack, distance: Double)] = []
        scoredTracks.reserveCapacity(manifest.tracks.count)
        for track in manifest.tracks {
            let warmth = warmth(of: track)
            let night = night(of: track)
            let expectedBPM = 65 + ReplayMath.clamp01(target.energy) * 95
            let bpmDistance = min(1, abs(Double(track.bpm) - expectedBPM) / 100)
            let energyPart = squared(track.energy - ReplayMath.clamp01(target.energy)) * 0.34
            let valencePart = squared(track.valence - ReplayMath.clamp01(target.valence)) * 0.25
            let warmthPart = squared(warmth - ReplayMath.clamp01(target.warmth)) * 0.16
            let nightPart = squared(night - ReplayMath.clamp01(target.night)) * 0.16
            let bpmPart = squared(bpmDistance) * 0.06
            let loopPart = track.loopable ? 0.0 : 0.03
            let distance = energyPart + valencePart + warmthPart + nightPart + bpmPart + loopPart
            scoredTracks.append((track: track, distance: distance))
        }
        return scoredTracks.sorted {
            $0.distance == $1.distance
                ? $0.track.id < $1.track.id
                : $0.distance < $1.distance
        }
    }

    static func warmth(of track: MusicTrack) -> Double {
        if let warmth = track.warmth { return warmth }
        let tags = Set(track.moodTags.map { $0.lowercased() })
        if !tags.isDisjoint(with: ["warm", "sunny", "summer", "organic", "acoustic"]) {
            return 0.9
        }
        if !tags.isDisjoint(with: ["cold", "icy", "winter", "minimal"]) {
            return 0.2
        }
        return 0.52
    }

    static func night(of track: MusicTrack) -> Double {
        if let night = track.night { return night }
        let tags = Set(track.moodTags.map { $0.lowercased() })
        if !tags.isDisjoint(with: ["night", "club", "neon", "late"]) {
            return 0.95
        }
        if !tags.isDisjoint(with: ["daylight", "morning", "sunny"]) {
            return 0.08
        }
        return 0.42
    }

    private static func squared(_ value: Double) -> Double {
        value * value
    }
}

/// Where a post or a song stands among its own kind in each of the four moods, 0 to 1.
///
/// Compared as they are, the moods of a feed bunch together: most days are bright, few
/// are lively, and nearly every post would ask for the same handful of songs. By
/// standing, the liveliest post asks for the liveliest song, whatever either measures.
struct MusicStanding: Equatable, Sendable {
    var energy: Double
    var valence: Double
    var warmth: Double
    var night: Double

    static func of(_ moods: [MusicMoodVector]) -> [MusicStanding] {
        let energy = standings(moods.map(\.energy))
        let valence = standings(moods.map(\.valence))
        let warmth = standings(moods.map(\.warmth))
        let night = standings(moods.map(\.night))
        return moods.indices.map {
            MusicStanding(
                energy: energy[$0], valence: valence[$0],
                warmth: warmth[$0], night: night[$0]
            )
        }
    }

    static func of(_ tracks: [MusicTrack]) -> [MusicStanding] {
        of(tracks.map {
            MusicMoodVector(
                energy: $0.energy, valence: $0.valence,
                warmth: MusicMatcher.warmth(of: $0), night: MusicMatcher.night(of: $0)
            )
        })
    }

    /// The share of the others below each value; equal ones share their middle. Ten
    /// even marks are counted in, so a value on its own stands where it is, and a
    /// whole feed of them spreads over the whole range.
    static func standings(_ values: [Double]) -> [Double] {
        let sorted = (values + (0..<10).map { (Double($0) + 0.5) / 10 }).sorted()
        return values.map { value in
            let below = sorted.partitioningIndex { $0 >= value }
            let upTo = sorted.partitioningIndex { $0 > value }
            return Double(below + upTo) / 2 / Double(sorted.count)
        }
    }

    func distance(to other: MusicStanding) -> Double {
        func squared(_ value: Double) -> Double { value * value }
        return squared(energy - other.energy) * 0.38
            + squared(valence - other.valence) * 0.26
            + squared(warmth - other.warmth) * 0.18
            + squared(night - other.night) * 0.18
    }
}

extension Array {
    /// The first index whose element fulfils the condition, in an array where none
    /// before it does and all after it do.
    func partitioningIndex(where isBeyond: (Element) -> Bool) -> Int {
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if isBeyond(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

public enum MusicSequencePlanner {
    /// Reassigns music after feed ranking, when final adjacency is known.
    ///
    /// The closest tracks form a musical neighborhood. Within it, the recently
    /// played tracks are blocked, tracks by a recently heard artist are nudged
    /// down, and underused tracks receive a small balancing advantage. This
    /// prevents adjacent repeats without sending a quiet memory to a musically
    /// remote action bed.
    ///
    /// Both windows scale with the catalogue, and that is the fix for a feed
    /// that felt repetitive however much music was added. The neighborhood used
    /// to be a fixed five tracks and the cooldown a fixed three, so a catalogue
    /// five times larger still rotated five songs on a three-post gap.
    ///
    /// `songs` are those some of the posts have to keep, by post. The others are dealt
    /// around them.
    public static func assign(
        posts: [PostSpec],
        moodsByCandidateID: [String: MusicMoodVector],
        tracks: [MusicTrack],
        priorTrackIDs: [String] = [],
        keeping songs: [String: String] = [:]
    ) throws -> [PostSpec] {
        let manifest = try MusicManifest(tracks: tracks)
        let catalogue = manifest.tracks.count
        let trackIDs = Set(manifest.tracks.map(\.id))
        let artistsByTrackID = manifest.tracks.reduce(into: [String: String]()) {
            guard let artist = $1.artist?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased(), !artist.isEmpty else { return }
            $0[$1.id] = artist
        }
        let effectiveCooldown = min(
            max(3, catalogue / 3),
            max(0, catalogue - 1)
        )
        // Two spare slots beyond the cooldown is the floor that keeps a choice
        // available at all; the proportional term is what actually spends a
        // larger catalogue instead of banking it.
        let minimumPoolSize = min(
            catalogue,
            max(
                effectiveCooldown + 2,
                Int((Double(catalogue) * 0.4).rounded(.up))
            )
        )
        let artistWindow = max(2, effectiveCooldown / 2)
        var history = priorTrackIDs.filter(trackIDs.contains)
        var usageCounts = history.reduce(into: [String: Int]()) {
            $0[$1, default: 0] += 1
        }

        let moods = posts.map { moodsByCandidateID[$0.provenance.candidateID] }
        var wanted = MusicStanding.of(moods.compactMap { $0 })[...]
        let offered = Array(zip(manifest.tracks, MusicStanding.of(manifest.tracks)))
        let kept = posts.map { songs[$0.id].flatMap { trackIDs.contains($0) ? $0 : nil } }

        return posts.indices.map { place in
            let (post, mood) = (posts[place], moods[place])
            let target = mood == nil ? nil : wanted.popFirst()
            if let song = kept[place] {
                history.append(song)
                usageCounts[song, default: 0] += 1
                var staying = post
                staying.trackID = song
                return staying
            }
            guard let target else {
                history.append(post.trackID)
                usageCounts[post.trackID, default: 0] += 1
                return post
            }

            var ranked: [(track: MusicTrack, distance: Double)] = []
            for (track, standing) in offered {
                let penalty: Double = track.loopable ? 0 : 0.03
                ranked.append((track, target.distance(to: standing) + penalty))
            }
            ranked.sort { one, other in
                one.distance == other.distance
                    ? one.track.id < other.track.id
                    : one.distance < other.distance
            }
            let bestDistance = ranked[0].distance
            let neighborhood = ranked.enumerated().filter { index, item in
                index < minimumPoolSize || item.distance <= bestDistance + 0.08
            }.map(\.element)
            let blocked = Set(history.suffix(effectiveCooldown))
                .union(kept[place...].prefix(effectiveCooldown + 1).compactMap(\.self))
            var eligible = neighborhood.filter { !blocked.contains($0.track.id) }
            if eligible.isEmpty {
                eligible = ranked.filter { !blocked.contains($0.track.id) }
            }
            if eligible.isEmpty {
                eligible = ranked
            }
            // A nudge, not a ban: one artist can legitimately supply most of
            // the catalogue, so a hard artist block would starve the pool.
            let recentArtists = Set(
                history.suffix(artistWindow).compactMap { artistsByTrackID[$0] }
            )

            let selected = eligible.min { lhs, rhs in
                let lhsScore = adjustedScore(
                    lhs,
                    post: post,
                    usageCount: usageCounts[lhs.track.id, default: 0],
                    repeatsArtist: artistsByTrackID[lhs.track.id]
                        .map(recentArtists.contains) ?? false
                )
                let rhsScore = adjustedScore(
                    rhs,
                    post: post,
                    usageCount: usageCounts[rhs.track.id, default: 0],
                    repeatsArtist: artistsByTrackID[rhs.track.id]
                        .map(recentArtists.contains) ?? false
                )
                return lhsScore == rhsScore
                    ? lhs.track.id < rhs.track.id
                    : lhsScore < rhsScore
            } ?? ranked[0]

            var assigned = post
            assigned.trackID = selected.track.id
            history.append(selected.track.id)
            usageCounts[selected.track.id, default: 0] += 1
            return assigned
        }
    }

    /// The song closest to this one that is not among `avoided`, for a reader who
    /// asks for another. One by somebody else comes first.
    public static func another(
        than trackID: String,
        among tracks: [MusicTrack],
        avoiding avoided: Set<String>
    ) -> MusicTrack? {
        let standings = MusicStanding.of(tracks)
        let index = tracks.firstIndex { $0.id == trackID }
        let here = index.map { standings[$0] }
            ?? MusicStanding(energy: 0.5, valence: 0.5, warmth: 0.5, night: 0.5)
        let artist = index.flatMap { tracks[$0].artist }
        func score(_ index: Int) -> Double {
            let isSameArtist = artist != nil && tracks[index].artist == artist
            return here.distance(to: standings[index]) + (isSameArtist ? 0.03 : 0)
        }
        let candidates = tracks.indices.filter {
            tracks[$0].id != trackID && !avoided.contains(tracks[$0].id)
        }
        // Of two that are equally close, always the same one.
        let nearest = candidates.min { one, other in
            let (near, far) = (score(one), score(other))
            return near == far ? tracks[one].id < tracks[other].id : near < far
        }
        return nearest.map { tracks[$0] }
    }

    /// The reader's own songs, one for every post in the order of the feed. Nobody
    /// knows how they sound, but a song that comes again at once is noticed, and so is
    /// one that never comes. None is heard twice within half as many posts as there are
    /// songs. Each post leans towards the same songs whatever stands beside it, so a
    /// post that slips in changes few of the others.
    public static func deal(
        _ songs: [String],
        over posts: [String],
        keeping dealt: [String: String] = [:]
    ) -> [String: String] {
        let known = Set(songs)
        let apart = songs.count / 2
        var given = posts.map { post in
            dealt[post].flatMap { known.contains($0) ? $0 : nil }
        }
        func heard(within reach: Int, of place: Int) -> Set<String> {
            let around = max(0, place - reach)..<min(posts.count, place + reach + 1)
            return Set(given[around].compactMap(\.self))
        }
        for place in posts.indices where given[place] == nil {
            let liked = songs
                .map { (seed: ReplayMath.stableSeed(posts[place], $0), song: $0) }
                .sorted { ($0.seed, $0.song) < ($1.seed, $1.song) }
                .map(\.song)
            let near = heard(within: apart, of: place)
            let beside = heard(within: 1, of: place)
            given[place] = liked.first { !near.contains($0) }
                ?? liked.first { !beside.contains($0) }
                ?? liked.first
        }
        var result = dealt.filter { known.contains($0.value) }
        for (post, song) in zip(posts, given) { result[post] = song }
        return result
    }

    private static func adjustedScore(
        _ item: (track: MusicTrack, distance: Double),
        post: PostSpec,
        usageCount: Int,
        repeatsArtist: Bool
    ) -> Double {
        let jitterSeed = ReplayMath.stableSeed(
            post.id,
            String(post.seed),
            item.track.id
        )
        let jitter = Double(jitterSeed % 10_000) / 10_000 * 0.008
        // These stay small on purpose. Neighborhood distances are a few
        // hundredths apart, so the penalties break ties inside the musically
        // correct set rather than overriding the match.
        return item.distance
            + Double(usageCount) * 0.035
            + (repeatsArtist ? 0.02 : 0)
            + jitter
    }
}
