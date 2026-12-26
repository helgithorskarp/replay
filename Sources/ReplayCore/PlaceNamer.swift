import Foundation

/// Where a post says it was.
///
/// One question, `name(for:)`, answered from a post's frames and nothing
/// every pass that changes which frames the post holds, because a name is a
/// claim about those frames: a post cut in two must not keep the other half's
/// stadium.
///
/// What it may say, in order:
///
///   * **a named ground**, when most of the post stood on it and something
///     besides the distance says so (`isWitnessed`);
///   * **the town**, when at least half of the whole post was in it, it beat
///     every other town in the post, and it is not home;
///     and either only when it is true of every picture it is read under
///     (`isTrue`);
///   * **nothing**, and the caption is then the date. A wrong place is worse
///     than none.
///
/// Built once per run over the whole roll, because three of its answers are
/// about the roll: where home is, which coordinates are only labels, and which
/// town the neighbouring days were in. Deterministic and offline, so the Mac
/// harness and the phone give one answer.
public final class PlaceNamer: @unchecked Sendable {
    public struct Name: Equatable, Sendable {
        public var venue: String?
        public var town: String?

        public init(venue: String? = nil, town: String? = nil) {
            self.venue = venue
            self.town = town
        }
    }

    private struct Fix {
        var assetID: String
        var coordinate: Coordinate
        var date: Date
        var day: Int
        /// The picture's two sides in pixels, the shorter one first.
        var shape: [Int]
    }

    /// One frame on one ground.
    private struct Standing {
        var frame: AssetRecord
        var venue: PlaceNameResolver.Venue
    }

    private struct SpotOnADay: Hashable {
        var coordinate: Coordinate
        var day: Int
    }

    private struct SpotAndTown: Hashable {
        var coordinate: Coordinate
        var town: String
        var isCover: Bool
    }

    private let resolver: PlaceNameResolver
    private let signals: [String: VisionSignals]
    private let placeIdentity: PlaceIdentity
    private let pinnedNames: Set<String>
    private let deviceTimeZone: TimeZone
    private let fixesOfDay: [Int: [Fix]]
    /// The same fixes, oldest first.
    private let fixes: [Fix]
    /// Coordinates this roll holds, to the last digit, on two or more days.
    /// No receiver gives one answer twice: these are photographs somebody (or
    /// some app) filed under a city, and they stand on the city's one point,
    /// which may well be a square or an aquarium.
    private let filedCoordinates: Set<Coordinate>

    private let lock = NSLock()
    private var townOfSpot: [Coordinate: PlaceNameResolver.TownAnswer] = [:]
    private var venuesOfSpot: [Coordinate: [PlaceNameResolver.Venue]] = [:]
    private var settledTowns: [SpotOnADay: String?] = [:]
    private var townReachesSpot: [SpotAndTown: Bool] = [:]

    /// `assets` is the whole eligible roll, never one post's frames.
    /// `pinnedNames` are the owner's own words for places; a re-ask leaves
    /// them alone.
    public init(
        resolver: PlaceNameResolver,
        assets: [AssetRecord],
        signals: [String: VisionSignals],
        placeIdentity: PlaceIdentity,
        pinnedNames: Set<String> = [],
        deviceTimeZone: TimeZone
    ) {
        self.resolver = resolver
        self.signals = signals
        self.placeIdentity = placeIdentity
        self.pinnedNames = pinnedNames
        self.deviceTimeZone = deviceTimeZone
        var fixesOfDay: [Int: [Fix]] = [:]
        var firstDay: [Coordinate: Int] = [:]
        var filed: Set<Coordinate> = []
        for asset in assets {
            guard let coordinate = Self.position(of: asset),
                  let day = PlaceIdentity.localDayIndex(
                      for: asset, deviceTimeZone: deviceTimeZone
                  )
            else { continue }
            fixesOfDay[day, default: []].append(
                Fix(
                    assetID: asset.stableID, coordinate: coordinate,
                    date: asset.creationDate, day: day, shape: Self.shape(of: asset)
                )
            )
            if let first = firstDay[coordinate] {
                if first != day { filed.insert(coordinate) }
            } else {
                firstDay[coordinate] = day
            }
        }
        self.fixesOfDay = fixesOfDay
        fixes = fixesOfDay.values.joined().sorted {
            $0.date == $1.date ? $0.assetID < $1.assetID : $0.date < $1.date
        }
        filedCoordinates = filed
    }

    // MARK: - The question

    public func name(for members: [AssetRecord]) -> Name {
        let located = members.filter { Self.position(of: $0) != nil }
        let placed = members.map(placedByItsNeighbours)
        return Name(
            venue: venue(of: members, located: located),
            town: town(
                of: placed, located: placed.filter { Self.position(of: $0) != nil }
            )
        )
    }

    /// A picture that does not know where it was, taken between two that do, by the
    /// same camera, on one day and in one town, was taken in that town.
    ///
    /// Asked of pictures whose position was hidden first, neighbours of the same camera
    /// were never wrong, and neighbours of another one time in ten: a picture somebody
    /// sent was taken where they were. One that came without its camera's facts has the
    /// date of the day it was saved, and is not asked at all.
    ///
    /// The town only. Whether it stood on the same ground, nobody knows.
    private func placedByItsNeighbours(_ frame: AssetRecord) -> AssetRecord {
        guard Self.position(of: frame) == nil, !frame.provenance.headerProvenAbsent,
              !RuleSwitches.isDisabled("caption.townBetweenTwo")
        else { return frame }
        let next = place(of: frame.creationDate)
        guard fixes.indices.contains(next - 1), fixes.indices.contains(next)
        else { return frame }
        let (before, after) = (fixes[next - 1], fixes[next])
        let shape = Self.shape(of: frame)
        guard before.day == after.day, before.shape == shape || after.shape == shape,
              let town = settledTown(at: before.coordinate, on: before.day),
              town == settledTown(at: after.coordinate, on: after.day)
        else { return frame }
        var placed = frame
        placed.coordinate = frame.creationDate.timeIntervalSince(before.date)
            <= after.date.timeIntervalSince(frame.creationDate)
            ? before.coordinate : after.coordinate
        return placed
    }

    /// The same question, for a post whose frames have just changed.
    ///
    /// The owner's pin and a sign read off the pixels outrank a gazetteer, and
    /// neither is this type's to re-derive: the caller settles those first.
    func rename(_ inputs: inout CaptionInputs, for members: [AssetRecord]) {
        guard !RuleSwitches.isDisabled("caption.placeFollowsTheCut") else {
            return
        }
        let answer = name(for: members)
        inputs.venueName = answer.venue
        if inputs.placeWasRead { return }
        if let present = inputs.placeName, pinnedNames.contains(present) { return }
        inputs.placeName = answer.town
    }

    // MARK: - True of every picture

    /// How close in time a photograph that knows where it was speaks for one
    /// that does not: long enough for a lunch, too short to forget a drive.
    private static let speaksFor: TimeInterval = 90 * 60
    /// The cover carries the words, so it needs a witness, and may look
    /// further for one.
    private static let speaksForCover: TimeInterval = 6 * 3_600

    /// Whether a name holds for the post. `holds` answers for one spot, and is
    /// told whether the cover stood there.
    ///
    /// Most of the frames choose a name, but it is read under each of them. A
    /// frame that stood elsewhere refutes it. A frame without a position goes
    /// by the photograph taken nearest to it in time, whichever post that one
    /// is in, and refutes the name when that was elsewhere. The cover has to
    /// be placed one way or the other.
    private func isTrue(
        of members: [AssetRecord], coverAsks limit: TimeInterval = speaksForCover,
        _ holds: (Coordinate, Bool) -> Bool
    ) -> Bool {
        members.enumerated().allSatisfy { offset, frame in
            let isCover = offset == 0
            if let position = Self.position(of: frame) {
                return holds(position, isCover)
            }
            guard let witness = nearestFix(
                to: frame.creationDate,
                within: isCover ? limit : Self.speaksFor
            ) else { return !isCover }
            return holds(witness, isCover)
        }
    }

    /// Where the photograph taken nearest to this moment stood.
    private func nearestFix(
        to moment: Date, within limit: TimeInterval
    ) -> Coordinate? {
        func gap(_ fix: Fix) -> TimeInterval {
            abs(fix.date.timeIntervalSince(moment))
        }
        let next = place(of: moment)
        return [next - 1, next]
            .filter(fixes.indices.contains)
            .map { fixes[$0] }
            .filter { gap($0) <= limit }
            .min { gap($0) < gap($1) }?.coordinate
    }

    /// How many of the fixes were taken before this moment.
    private func place(of moment: Date) -> Int {
        var low = 0
        var high = fixes.count
        while low < high {
            let middle = (low + high) / 2
            if fixes[middle].date < moment { low = middle + 1 } else { high = middle }
        }
        return low
    }

    // MARK: - The ground

    /// Most of the frames that know where they were stood on it, and at least
    /// half of the whole post did.
    ///
    /// Grounds you spend a day inside are asked first, and each frame stands on
    /// the nearest one: the museum inside a theme park does not split the
    /// park's vote. Landmarks crowd together, a column in a square in front of
    /// a gallery, so every one in reach is a candidate and the witness picks.
    private func venue(
        of members: [AssetRecord], located: [AssetRecord]
    ) -> String? {
        for isGround in [true, false] {
            var standing: [String: [Standing]] = [:]
            for frame in located {
                let here = venues(at: frame).filter {
                    ($0.kind.coreKilometres != nil) == isGround
                }
                for venue in isGround ? Array(here.prefix(1)) : here {
                    standing[venue.name, default: []].append(
                        Standing(frame: frame, venue: venue)
                    )
                }
            }
            let candidates = standing
                .filter {
                    $0.value.count * 2 > located.count
                        && $0.value.count * 2 >= members.count
                }
                .sorted {
                    let (lhs, rhs) = ($0.value, $1.value)
                    if lhs.count != rhs.count { return lhs.count > rhs.count }
                    let (near, far) = (
                        lhs.map(\.venue.kilometres).min() ?? 0,
                        rhs.map(\.venue.kilometres).min() ?? 0
                    )
                    return near == far ? $0.key < $1.key : near < far
                }
            if let named = candidates.first(where: { name, standing in
                isWitnessed(name, standing: standing, members: members)
                    && isGroundOfAll(standing, members: members)
            }) {
                return named.key
            }
        }
        return nil
    }

    /// The cover was on the ground, its car park and its paths included: three
    /// times as far out as it may claim, as for a town. The rest of the day may
    /// have strayed as far as a village names its country roads. A town is still
    /// the same town hours later and a ground is not, so nobody that far off
    /// speaks for the cover.
    private func isGroundOfAll(
        _ standing: [Standing], members: [AssetRecord]
    ) -> Bool {
        if RuleSwitches.isDisabled("caption.placeNameNeedsMemberMajority") {
            return true
        }
        guard let ground = standing.first?.venue else { return false }
        return isTrue(of: members, coverAsks: Self.speaksFor) { spot, isCover in
            ReplayGeography.distanceKilometers(from: spot, to: ground.centre)
                <= (isCover
                    ? 3 * ground.kind.claimKilometres
                    : PlaceNameResolver.smallestReach)
        }
    }

    /// Nearness alone is not presence: lunch a hundred metres from a lighthouse is
    /// not at the lighthouse. So a name needs a second witness, with the town to
    /// fall back on:
    ///
    ///   * a frame says the name, on a sign or a ticket or a wall;
    ///   * or, for a stadium, zoo, theme park or airport, something seen beside it
    ///     that day looks like one;
    ///   * or the post, or that day, stood in the middle of a ground one enters on
    ///     purpose, out of a crowded town centre, and nobody in the library lives
    ///     next door;
    ///   * or it is a park in open country, where there is no town to name.
    private func isWitnessed(
        _ name: String,
        standing: [Standing],
        members: [AssetRecord]
    ) -> Bool {
        if RuleSwitches.isDisabled("gen.landmarkNeedsEvidence") { return true }
        if members.contains(where: { says(name, $0) }) { return true }
        // From here on the camera's position is the evidence, so a frame that
        // carries only its city's point is none.
        let fixes = standing.filter {
            guard let position = Self.position(of: $0.frame) else { return false }
            return !filedCoordinates.contains(position)
        }
        guard let ground = fixes.min(by: {
            $0.venue.kilometres < $1.venue.kilometres
        })?.venue else { return false }

        if ground.kind == .park {
            let inOpenCountry = fixes.filter {
                Self.position(of: $0.frame).map { !town(at: $0).isInATown } == true
            }
            return inOpenCountry.count * 2 > members.count
        }
        let days = Set(members.compactMap(day(of:)))
        if looksLikeOne(ground, on: days) { return true }
        guard let core = ground.kind.coreKilometres else { return false }
        return [
            fixes.map(\.venue.kilometres),
            distances(from: ground, on: days),
        ].contains {
            !$0.isEmpty && $0.sorted()[$0.count / 2] <= core
        }
            && !town(at: ground.centre).isDowntown
            && !placeIdentity.isRegularGround(ground.centre)
    }

    /// How far from its middle the photographs of those days stood that were
    /// taken on this ground, whichever post holds them. Two pictures at the
    /// gate are a day inside when the rest of the day is.
    private func distances(
        from ground: PlaceNameResolver.Venue, on days: Set<Int>
    ) -> [Double] {
        days.flatMap { fixesOfDay[$0] ?? [] }
            .filter { !filedCoordinates.contains($0.coordinate) }
            .map {
                ReplayGeography.distanceKilometers(
                    from: $0.coordinate, to: ground.centre
                )
            }
            .filter { $0 <= ground.kind.claimKilometres }
    }

    /// Any frame of those days taken beside the ground, whether or not this
    /// post holds it: a day out is one day, however it was cut into posts.
    private func looksLikeOne(
        _ ground: PlaceNameResolver.Venue, on days: Set<Int>
    ) -> Bool {
        let evidence = ground.kind.witnessLabels
        guard !evidence.isEmpty else { return false }
        return days.contains { day in
            (fixesOfDay[day] ?? []).contains { fix in
                ReplayGeography.distanceKilometers(
                    from: fix.coordinate, to: ground.centre
                ) <= 0.4
                    && (signals[fix.assetID]?.sceneLabels ?? []).contains {
                        $0.confidence >= 0.3
                            && !evidence.isDisjoint(with: Self.words(in: $0.label))
                    }
            }
        }
    }

    /// Whether this frame says the name: every word of it, printed somewhere
    /// in one frame.
    ///
    /// A one-word name is held to more, because half the vocabulary is
    /// somebody's museum. "Pier" on a line of its own is that museum's sign;
    /// "Pier 39 parking" is a car park.
    private func says(_ name: String, _ frame: AssetRecord) -> Bool {
        func telling(_ text: String) -> Set<String> {
            Self.words(in: text).filter {
                ($0.count >= 3 || $0.allSatisfy(\.isNumber)) && $0 != "the"
            }
        }
        let wanted = telling(name)
        guard !wanted.isEmpty, let signal = signals[frame.stableID] else { return false }
        let lines = (signal.recognizedText ?? [])
            .filter { $0.confidence >= 0.5 }
            .map { telling($0.text) }
        return wanted.count == 1
            ? lines.contains(wanted)
            : lines.reduce(into: Set()) { $0.formUnion($1) }.isSuperset(of: wanted)
    }

    // MARK: - The town

    /// The name must be true of the post, not only of its geotags: the denominator
    /// is every frame, located or not. Half is enough only for a town that beat
    /// the others, since a post split evenly between two was in neither.
    private func town(
        of members: [AssetRecord], located: [AssetRecord]
    ) -> String? {
        if isHome(located) { return nil }
        var votes: [String: Int] = [:]
        for frame in located {
            if let name = settledTown(of: frame) { votes[name, default: 0] += 1 }
        }
        let ranked = votes.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }
        guard let best = ranked.first else { return nil }
        if !RuleSwitches.isDisabled("caption.placeNameNeedsMemberMajority") {
            guard best.value * 2 >= members.count,
                  ranked.dropFirst().first.map({ $0.value < best.value }) != false
            else { return nil }
            if let city = cityOfTheCover(best.key, members: members) { return city }
            guard isTrue(of: members, { reaches(best.key, from: $0, isCover: $1) })
            else { return nil }
        }
        return best.key == homeTown ? nil : best.key
    }

    /// The words stand under the cover first. When it was taken in the city that
    /// swallows the town most of the post was in, and the city is true of every
    /// picture too, a person says the city: dinner in town after an afternoon at
    /// a stadium whose quarter has a name of its own.
    private func cityOfTheCover(
        _ town: String, members: [AssetRecord]
    ) -> String? {
        guard let cover = members.first, let spot = Self.position(of: cover),
              let city = settledTown(of: cover), city != town, city != homeTown,
              resolver.town(city, swallows: town, around: spot),
              isTrue(of: members, { reaches(city, from: $0, isCover: $1) })
        else { return nil }
        return city
    }

    /// The town of one frame. Where two towns could be the one, the days around
    /// it are asked: whichever rival names more frames taken within three days,
    /// next door and clear of the argument. A frame from across the city says
    /// where the trip went and not whose streets these are.
    private func settledTown(of frame: AssetRecord) -> String? {
        Self.position(of: frame).flatMap { settledTown(at: $0, on: day(of: frame)) }
    }

    private func settledTown(at position: Coordinate, on day: Int?) -> String? {
        let answer = town(at: position)
        guard !answer.rivals.isEmpty, let day else { return answer.name }
        let key = SpotOnADay(coordinate: position, day: day)
        if let known = lock.withLock({ settledTowns[key] }) { return known }
        var votes: [String: Int] = [:]
        for near in (day - 3)...(day + 3) {
            for fix in fixesOfDay[near] ?? []
            where isNextDoor(fix.coordinate, to: position) {
                if let name = town(at: fix.coordinate).name {
                    votes[name, default: 0] += 1
                }
            }
        }
        var settled: String?
        for rival in answer.rivals
        where votes[rival, default: 0] > settled.map({ votes[$0, default: 0] }) ?? 0 {
            settled = rival
        }
        lock.withLock { settledTowns[key] = .some(settled) }
        return settled
    }

    private func isNextDoor(_ other: Coordinate, to spot: Coordinate) -> Bool {
        RuleSwitches.isDisabled("caption.townNextDoor")
            || ReplayGeography.distanceKilometers(from: other, to: spot)
                <= PlaceNameResolver.nextDoor
    }

    // MARK: - Home

    /// Home is not a caption, and one home can answer to two names: where two
    /// filed towns meet, half of what is taken around the house resolves to
    /// the neighbour's. So the name is compared and the distance is asked too.
    ///
    /// Only the home this roll discovers for itself, and only when somebody
    /// plainly lives there. A second city visited often keeps its name.
    private func isHome(_ located: [AssetRecord]) -> Bool {
        guard let home = placeIdentity.livedInHome else { return false }
        let near = located.filter { frame in
            Self.position(of: frame).map {
                ReplayGeography.distanceKilometers(from: $0, to: home.centre)
                    <= PlaceIdentity.membershipRadiusKilometres
            } == true
        }
        return near.count * 2 >= located.count
    }

    /// A front door between two towns still belongs to the one with the
    /// stronger claim on it.
    private var homeTown: String? {
        placeIdentity.livedInHome.flatMap {
            let answer = town(at: $0.centre)
            return answer.name ?? answer.rivals.first
        }
    }

    // MARK: - Lookups, once per spot

    private func town(at spot: Coordinate) -> PlaceNameResolver.TownAnswer {
        if let known = lock.withLock({ townOfSpot[spot] }) { return known }
        let answer = resolver.town(at: spot)
        lock.withLock { townOfSpot[spot] = answer }
        return answer
    }

    /// The cover was in the town, as far as a town may name its surroundings.
    /// The rest of the day may have been as far out again: the next village is
    /// still that trip, the next county is not.
    private func reaches(
        _ town: String, from spot: Coordinate, isCover: Bool
    ) -> Bool {
        let key = SpotAndTown(coordinate: spot, town: town, isCover: isCover)
        if let known = lock.withLock({ townReachesSpot[key] }) { return known }
        let answer = resolver.town(town, reaches: spot, stretch: isCover ? 1 : 2)
        lock.withLock { townReachesSpot[key] = answer }
        return answer
    }

    private func venues(at frame: AssetRecord) -> [PlaceNameResolver.Venue] {
        guard let spot = Self.position(of: frame) else { return [] }
        if let known = lock.withLock({ venuesOfSpot[spot] }) { return known }
        let answer = resolver.venues(at: spot)
        lock.withLock { venuesOfSpot[spot] = answer }
        return answer
    }

    private func day(of asset: AssetRecord) -> Int? {
        PlaceIdentity.localDayIndex(for: asset, deviceTimeZone: deviceTimeZone)
    }

    private static func shape(of asset: AssetRecord) -> [Int] {
        [asset.pixelWidth, asset.pixelHeight].sorted()
    }

    private static func position(of asset: AssetRecord) -> Coordinate? {
        asset.coordinate.flatMap { ReplayGeography.isValid($0) ? $0 : nil }
    }

    /// Lowercase words with their accents off, so a sign in capitals and a
    /// filed name can be compared.
    private static func words(in text: String) -> Set<String> {
        Set(
            text.folding(
                options: [.caseInsensitive, .diacriticInsensitive], locale: nil
            )
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        )
    }
}
