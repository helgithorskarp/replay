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
///   * for a finished post that has neither, **the way, the city or the land** it
///     was taken in (`withItsJourney`);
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

    private struct SpotInAYear: Hashable {
        var coordinate: Coordinate
        var year: Int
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
    private var venuesOfSpot: [SpotInAYear: [PlaceNameResolver.Venue]] = [:]
    private var settledTowns: [SpotOnADay: String?] = [:]
    private var townReachesSpot: [SpotAndTown: Bool] = [:]
    private var daysOfLand: [String: (there: [Int], elsewhere: [Int])] = [:]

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
                    date: asset.creationDate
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
        name(for: members, votedBy: members)
    }

    /// The voters choose a name, and it has to be true of every member.
    private func name(
        for members: [AssetRecord], votedBy voters: [AssetRecord]
    ) -> Name {
        let located = voters.filter { Self.position(of: $0) != nil }
        guard !located.isEmpty else { return Name() }
        let venue = venue(of: members, located: located, voters: voters.count)?.name
        let town = town(of: members, located: located, voters: voters.count)
        if venue == nil, let town, isFarFrom(
            town, atAParkOneGoesToOften: located, isOutdoors: isMostlyOutdoors(members)
        ) {
            return Name()
        }
        return Name(venue: venue, town: town)
    }

    /// At a park one goes to all the time that does not give the post its name, a city beyond
    /// whose suburbs all of it was taken does not either. Indoors only a park a state has named
    /// is asked: beside a green the same house says its town a street further on.
    private func isFarFrom(
        _ town: String, atAParkOneGoesToOften located: [AssetRecord], isOutdoors: Bool
    ) -> Bool {
        let spots = located.compactMap(Self.position)
        let beside = located.filter { frame in
            venues(at: frame, in: .max).contains {
                $0.kind == .park && (isOutdoors || $0.isDesignated)
                    && placeIdentity.isRegularGround($0.centre)
            }
        }
        return beside.count * 2 > located.count
            && !spots.contains {
                resolver.town(town, hasInItsSuburbs: $0, ofAHouse: !isOutdoors)
            }
    }

    /// The large ground where these were taken, such as a zoo. One goes there on purpose and
    /// stays for hours, whatever a picture shows of it.
    func dayOut(_ members: [AssetRecord]) -> String? {
        let located = members.filter { Self.position(of: $0) != nil }
        guard !located.isEmpty,
              let ground = venue(of: members, located: located, voters: members.count),
              ground.kind.coreKilometres != nil
        else { return nil }
        return ground.name
    }

    /// The same question, for a post whose frames have just changed.
    ///
    /// The owner's pin and a sign read off the pixels outrank a gazetteer, and
    /// neither is this type's to re-derive: the caller settles those first.
    ///
    /// `founders` are the frames a grown post was named by. Pictures that joined them
    /// and do not know where they were take the majority away, but not the name.
    func rename(
        _ inputs: inout CaptionInputs, for members: [AssetRecord],
        founders: [AssetRecord] = []
    ) {
        guard !RuleSwitches.isDisabled("caption.placeFollowsTheCut") else {
            return
        }
        var answer = name(for: members)
        if !founders.isEmpty, answer.venue == nil || answer.town == nil {
            let before = name(for: members, votedBy: founders)
            answer.venue = answer.venue ?? before.venue
            answer.town = answer.town ?? before.town
        }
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
    /// be placed one way or the other. With `everyOne` each of them has, the cover
    /// asked like any other: if by nothing that near then by the days on both
    /// sides of it.
    private func isTrue(
        of members: [AssetRecord], coverAsks limit: TimeInterval = speaksForCover,
        everyOne: Bool = false,
        _ holds: (Coordinate, Bool) -> Bool
    ) -> Bool {
        members.enumerated().allSatisfy { offset, frame in
            let isCover = offset == 0
            if let position = Self.position(of: frame) {
                return holds(position, isCover)
            }
            guard let witness = nearestFix(
                to: frame.creationDate,
                within: isCover && !everyOne ? limit : Self.speaksFor
            ) else { return everyOne ? wasThere(frame) { holds($0, isCover) } : !isCover }
            return holds(witness, isCover)
        }
    }

    /// Whether the last fix before this frame and the first one after it are both there, each at
    /// most two days away. If only one of the two is, they came later or had gone already.
    private func wasThere(_ frame: AssetRecord, _ holds: (Coordinate) -> Bool) -> Bool {
        let around = fixes(around: frame.creationDate).filter {
            abs($0.date.timeIntervalSince(frame.creationDate)) <= 2 * 86_400
        }
        return around.count == 2 && around.allSatisfy { holds($0.coordinate) }
    }

    /// Where the photograph taken nearest to this moment stood.
    private func nearestFix(
        to moment: Date, within limit: TimeInterval
    ) -> Coordinate? {
        func gap(_ fix: Fix) -> TimeInterval {
            abs(fix.date.timeIntervalSince(moment))
        }
        return fixes(around: moment)
            .filter { gap($0) <= limit }
            .min { gap($0) < gap($1) }?.coordinate
    }

    /// The last fix before this moment and the first one that is not, where there are such.
    private func fixes(around moment: Date) -> [Fix] {
        var low = 0
        var high = fixes.count
        while low < high {
            let middle = (low + high) / 2
            if fixes[middle].date < moment { low = middle + 1 } else { high = middle }
        }
        return [low - 1, low].filter(fixes.indices.contains).map { fixes[$0] }
    }

    // MARK: - The ground

    /// Most of the frames that know where they were stood on it, and at least
    /// half of the whole post did.
    ///
    /// Grounds you spend a day inside are asked first, and each frame stands on
    /// the nearest one: the museum inside a theme park does not split the
    /// park's vote. Where nothing speaks for the nearest, a park people name the
    /// day after is asked, if they stood inside it. Landmarks crowd together, a
    /// column in a square in front of a gallery, so every one in reach is a
    /// candidate and the witness picks.
    ///
    /// Grounds get new names, and a post says the one of its newest picture's year.
    private func venue(
        of members: [AssetRecord], located: [AssetRecord], voters: Int
    ) -> PlaceNameResolver.Venue? {
        let year = members.max { $0.creationDate < $1.creationDate }.flatMap {
            ReplayMath.localComponents(
                $0.creationDate,
                timeZone: ReplayMath.timeZone(for: $0, fallback: deviceTimeZone),
                components: [.year]
            ).year
        } ?? .max
        let questions: [([PlaceNameResolver.Venue]) -> [PlaceNameResolver.Venue]] = [
            { self.ground(among: $0.filter { $0.kind.coreKilometres != nil }) },
            Self.wellKnown,
            { $0.filter { $0.kind.coreKilometres == nil } },
        ]
        for underfoot in questions {
            var standing: [String: [Standing]] = [:]
            for frame in located {
                for venue in underfoot(venues(at: frame, in: year)) {
                    standing[venue.name, default: []].append(
                        Standing(frame: frame, venue: venue)
                    )
                }
            }
            let candidates = standing
                .filter {
                    $0.value.count * 2 > located.count
                        && $0.value.count * 2 >= voters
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
                isWitnessed(
                    name, standing: standing, members: members,
                    located: located, voters: voters
                )
                    && isGroundOfAll(standing, members: members)
            }) {
                return named.value.first?.venue
            }
        }
        return nil
    }

    /// The nearest one. An aquarium inside a park people name the day after gives way
    /// to the park, unless it is such a place itself and they stood in it.
    private func ground(
        among here: [PlaceNameResolver.Venue]
    ) -> [PlaceNameResolver.Venue] {
        guard let nearest = here.first else { return [] }
        guard nearest.kind != .stadium else { return [nearest] }
        return [here.first(where: \.holdsTheSpot) ?? nearest]
    }

    /// Those they stood inside. The file has some of them twice, and a picture in both
    /// is one picture: the nearer row speaks for the name.
    private static func wellKnown(
        among here: [PlaceNameResolver.Venue]
    ) -> [PlaceNameResolver.Venue] {
        var names: Set<String> = []
        return here.filter { $0.holdsTheSpot && names.insert($0.name).inserted }
    }

    /// How far from the one point the map gives a park its paths still are it,
    /// where there is no town that could be meant instead.
    private static let parkPaths = 1.0

    /// So long after a picture on a ground it is still the day spent there, the drive home at
    /// night included.
    private static let dayOut: TimeInterval = 12 * 3_600

    /// Under the name of a ground a post says that each of its days was spent there. A street
    /// beside it is no day there, so of a post of several days each has to have a picture from
    /// the middle of it.
    private func isGroundOfEachDay(_ standing: [Standing], members: [AssetRecord]) -> Bool {
        let dates = members.map(\.creationDate)
        guard let first = dates.min(), let last = dates.max(),
              last.timeIntervalSince(first) > Self.dayOut else { return true }
        let there = standing.filter { frame in
            let ground = frame.venue
            return ground.holdsTheSpot || ground.kilometres <= ground.kind.coreKilometres ?? .infinity
        }.map(\.frame.creationDate)
        return dates.allSatisfy { date in
            there.contains { abs($0.timeIntervalSince(date)) <= Self.dayOut }
        }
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
        guard let ground = standing.first?.venue, isGroundOfEachDay(standing, members: members)
        else { return false }
        return isTrue(of: members, coverAsks: Self.speaksFor) { spot, isCover in
            let kilometres = ReplayGeography.distanceKilometers(
                from: spot, to: ground.centre
            )
            guard isCover else { return kilometres <= PlaceNameResolver.smallestReach }
            return kilometres <= 3 * ground.kind.claimKilometres
                || ground.kind == .park && kilometres <= Self.parkPaths
                && !town(at: spot).isInATown
        }
    }

    /// Nearness alone is not presence: lunch a hundred metres from a lighthouse is
    /// not at the lighthouse. So a name needs a second witness. Without one the
    /// post says the town, or only its date where the town is not to be said:
    ///
    ///   * a frame says the name, on a sign or a ticket or a wall;
    ///   * or, for a stadium, zoo, theme park or airport, something seen beside it
    ///     that day looks like one;
    ///   * or most of the post stood inside a ground the file knows people name a day
    ///     after, wherever that lies;
    ///   * or the post, or that day, stood in the middle of a ground one enters on
    ///     purpose, a stadium out of a crowded town centre, a zoo or a theme park out
    ///     of town altogether;
    ///   * or it is a park in open country, or on the outskirts of one's own town and
    ///     well away from the house;
    ///   * or it is one a state has named, anywhere off a town's own ground.
    ///
    /// The last four not where somebody in the library lives next door. At a place they go
    /// to all the time a park keeps its name when most of the post was taken out of doors,
    /// and otherwise only in open country where the post can say no town.
    private func isWitnessed(
        _ name: String,
        standing: [Standing],
        members: [AssetRecord],
        located: [AssetRecord],
        voters: Int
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
            let isOutdoors = isMostlyOutdoors(members)
            let outThere = fixes.filter { standing in
                guard let spot = Self.position(of: standing.frame) else { return false }
                // A house one often visits, like a parent's, stands beside a park as well.
                let isHouse = !isOutdoors && placeIdentity.isRegularGround(spot)
                if isInOpenCountry(spot, asAHouse: isHouse) { return true }
                return !isHouse && (standing.venue.isDesignated && !town(at: spot).isInATown
                    || isOutsideOnesOwnTown(standing.frame))
            }
            return outThere.count * 2 > voters
                && !isHome(ground.centre, within: PlaceIdentity.membershipRadiusKilometres)
                && (isOutdoors || !placeIdentity.isRegularGround(ground.centre)
                    || town(of: members, located: located, voters: voters) == nil)
        }
        let days = Set(members.compactMap(day(of:)))
        let isNextDoor = placeIdentity.isRegularGround(ground.centre)
        let inside = fixes.count(where: \.venue.holdsTheSpot)
        if !isNextDoor, inside * 2 > located.count, inside * 2 >= voters { return true }
        let around = town(at: ground.centre)
        let isStreet = around.isDowntown
            || isHome(ground.centre, within: PlaceIdentity.membershipRadiusKilometres)
        if looksLikeOne(ground, on: days, heardInTheStreet: isStreet) { return true }
        guard let core = ground.kind.coreKilometres else { return false }
        // The map files a wax museum and a hotel's garden as what a theme park is. In a
        // town the middle of such a one is the street outside. The price is accepted: the
        // two in five zoos and theme parks that stand in one are told by the town on a day
        // without a sign or a telling label, and people there nearly always bring one home.
        guard ground.kind == .stadium ? !around.isDowntown : !around.isInATown
        else { return false }
        return [
            fixes.map(\.venue.kilometres),
            distances(from: ground, on: days),
        ].contains {
            !$0.isEmpty && $0.sorted()[$0.count / 2] <= core
        }
            && !isNextDoor
    }

    /// Most of the post was plainly taken out of doors. Vision says so of anything with land
    /// or sky in it, but of water and snow only what they are. Of a room it mostly names the
    /// people, so silence is no walk.
    private func isMostlyOutdoors(_ members: [AssetRecord]) -> Bool {
        members.count { frame in
            let seen = Set((signals[frame.stableID]?.sceneLabels ?? [])
                .filter { $0.confidence >= 0.5 }.map(\.label))
            return seen.contains("outdoor")
                || !seen.isDisjoint(with: Self.waterAndSnow) && seen.isDisjoint(with: Self.rooms)
        } * 2 > members.count
    }
    private static let waterAndSnow: Set<String> = [
        "ocean", "lake", "river", "waterfall", "water_body", "beach", "shore", "snow",
    ]
    private static let rooms: Set<String> = [
        "interior_room", "interior_shop", "pool", "aquarium", "fishtank",
    ]

    /// Off every town's own ground, and out of the suburbs of the one this would be.
    /// Where two towns could be it, the suburbs of either count: a green between them is
    /// far more often a green than a day out, and a wrong name is worse than a date.
    private func isInOpenCountry(_ spot: Coordinate, asAHouse: Bool) -> Bool {
        let answer = town(at: spot)
        return !answer.isInATown
            && !([answer.name].compactMap(\.self) + answer.rivals).contains {
                resolver.town($0, hasInItsSuburbs: spot, ofAHouse: asAHouse)
            }
    }

    /// Off its ground, in the suburbs of the town one lives in, and not among the streets
    /// around the house. That town is never said, so a park there takes nothing from it.
    private func isOutsideOnesOwnTown(_ frame: AssetRecord) -> Bool {
        guard let spot = Self.position(of: frame), let home = homeTown else { return false }
        return !town(at: spot).isInATown
            && settledTown(of: frame) == home
            && !isHome(spot, within: PlaceNameResolver.nextDoor)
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
    ///
    /// A crowd or a concert is one only in the middle of the ground, and not even there
    /// where it is `heardInTheStreet`: downtown, or next door to somebody's house.
    private func looksLikeOne(
        _ ground: PlaceNameResolver.Venue, on days: Set<Int>, heardInTheStreet: Bool
    ) -> Bool {
        guard !ground.kind.witnessLabels.isEmpty else { return false }
        return days.contains { day in
            (fixesOfDay[day] ?? []).contains { fix in
                let kilometres = ReplayGeography.distanceKilometers(
                    from: fix.coordinate, to: ground.centre
                )
                guard kilometres <= 0.4 else { return false }
                let isInside = ground.kind.coreKilometres.map { kilometres <= $0 } == true
                let evidence = isInside && !heardInTheStreet
                    ? ground.kind.witnessLabels.union(ground.kind.streetLabels)
                    : ground.kind.witnessLabels
                return (signals[fix.assetID]?.sceneLabels ?? []).contains {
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
        of members: [AssetRecord], located: [AssetRecord], voters: Int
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
            guard best.value * 2 >= voters,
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
        guard let position = Self.position(of: frame) else { return nil }
        let answer = town(at: position)
        guard !answer.rivals.isEmpty, let day = day(of: frame) else {
            return answer.name
        }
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
        guard placeIdentity.livedInHome != nil else { return false }
        let near = located.filter { frame in
            Self.position(of: frame).map {
                isHome($0, within: PlaceIdentity.membershipRadiusKilometres)
            } == true
        }
        return near.count * 2 >= located.count
    }

    private func isHome(_ spot: Coordinate, within kilometres: Double) -> Bool {
        placeIdentity.livedInHome.map {
            ReplayGeography.distanceKilometers(from: spot, to: $0.centre) <= kilometres
        } == true
    }

    /// A front door between two towns still belongs to the one with the
    /// stronger claim on it.
    private var homeTown: String? {
        placeIdentity.livedInHome.flatMap { townName(at: $0.centre) }
    }

    private func townName(at spot: Coordinate) -> String? {
        let answer = town(at: spot)
        return answer.name ?? answer.rivals.first
    }

    /// A finished post without the town where somebody with few pictures lives. It stood
    /// over nearly every post of theirs. Which posts there are and in which order was
    /// worked out with it, and stays so.
    func withoutHome(_ post: PostSpec, of members: [AssetRecord]) -> PostSpec {
        guard !RuleSwitches.isDisabled("caption.smallHome"),
              let home = placeIdentity.homeOfASmallLibrary?.centre else { return post }
        // Once a picture is deleted, the posts it was made of say what the rest is called.
        var post = post
        post.madeOf = post.madeOf?.map { part in
            withoutHome(part, of: members.filter { part.orderedAssetIDs.contains($0.stableID) })
        }
        guard var inputs = post.captionInputs, !inputs.placeWasRead,
              let said = inputs.placeName, !pinnedNames.contains(said)
        else { return post }
        let spots = members.compactMap(Self.position)
        let near = spots.count {
            ReplayGeography.distanceKilometers(from: $0, to: home)
                <= PlaceIdentity.membershipRadiusKilometres
        }
        guard said == townName(at: home) || near > 0 && near * 2 >= spots.count else { return post }
        inputs.placeName = nil
        return post.saying(inputs)
    }

    /// So far apart are the ends of a journey, and not two quarters of a city.
    private static let farApart = 40.0

    /// What a finished post that would say only its date can still say: from where to where, or
    /// the city, or the land it was taken in. As above, nothing was worked out with it.
    ///
    /// Two days in one state are no stay in one place, so what joins posts asks without them.
    func withItsJourney(
        _ post: PostSpec, of members: [AssetRecord], sayingStates: Bool = true
    ) -> PostSpec {
        let post = onItsWay(withoutItsLand(post, of: members), of: members)
        guard var inputs = post.captionInputs, inputs.savedIn == nil,
              TimePlaceCaption.heading(inputs: inputs) == nil else { return post }
        // Lone pictures that make a month, a series of one thing, what a season left over, or
        // a then and now can each be from anywhere, and so can those of many days, whatever
        // holds them together. Else, with a post of two or three among them, it is what a
        // journey or one place left over.
        let cluster = post.provenance.clusterID
        let dates = members.map(\.creationDate)
        let areLone = cluster.hasPrefix(FeedRanker.gathered)
            ? (post.madeOf ?? []).allSatisfy { $0.orderedAssetIDs.count == 1 }
            : post.archetype == .thenAndNow
                || ["subject:", "month:", "quarter:", "season:"].contains(where: cluster.contains)
        let days = dates.min().flatMap { first in dates.max().map { $0.timeIntervalSince(first) / 86_400 } }
        let areFarApart = days ?? 0 >= Double(TimePlaceCaption.dayRangeLongest)
        if let city = cityOfTheQuarters(of: members, everyOne: areLone || areFarApart) {
            inputs.placeName = city
        } else if let land = land(
            of: members, everyOne: areLone || areFarApart, sayingStates: sayingStates
        ) {
            // As wide a name as a ground's, and no town.
            inputs.venueName = land
        } else {
            return post
        }
        var told = post.saying(inputs)
        // This is asked where posts are put in order, and there neither has a say.
        told.captionNamesNothing = post.captionNamesNothing
        return told
    }

    /// A post that has grown since it was given the name of a land is asked again. A ground
    /// of the same name has a picture taken on it.
    private func withoutItsLand(_ post: PostSpec, of members: [AssetRecord]) -> PostSpec {
        guard var inputs = post.captionInputs, inputs.placeName == nil,
              let said = inputs.venueName, resolver.lands?.all.contains(where: { $0.name == said }) == true,
              !members.contains(where: { venues(at: $0, in: .max).contains { $0.name == said } })
        else { return post }
        inputs.venueName = nil
        return post.saying(inputs)
    }

    /// The city, where no town has most of the pictures because they were taken in two of its
    /// quarters, or in one and in the middle.
    private func cityOfTheQuarters(of members: [AssetRecord], everyOne: Bool) -> String? {
        let located = members.filter { Self.position(of: $0) != nil }
        var (spots, votes) = ([String: Coordinate](), 0)
        for frame in located {
            guard let town = settledTown(of: frame) else { continue }
            votes += 1
            spots[town] = spots[town] ?? Self.position(of: frame)
        }
        guard spots.count > 1, votes * 2 >= members.count, !isAroundHome(located),
              // Else a town has them, and is not said for a reason.
              town(of: members, located: located, voters: members.count) == nil
        else { return nil }
        return spots.keys.sorted().first { city in
            city != home.flatMap(townName(at:))
                && spots.allSatisfy {
                    $0.key == city || resolver.town(city, swallows: $0.key, around: $0.value)
                }
                && isTrue(of: members, everyOne: everyOne) { reaches(city, from: $0, isCover: $1) }
        }
    }

    /// The smallest land that every picture was taken in.
    ///
    /// Nobody wants the name of the island they live on over every picnic, nor that of a park
    /// 15 km from their house. The larger a state, the farther inside of its border it is drawn,
    /// and the farther from it somebody who lives there may be. In any land more than 25 km
    /// across somebody may live too, for a season or as long as nobody knows where their home
    /// is, so its name is only for a stay: 30 days in the year around the post.
    private func land(of members: [AssetRecord], everyOne: Bool, sayingStates: Bool) -> String? {
        let located = members.filter { Self.position(of: $0) != nil }
        guard located.count * 2 >= members.count, let first = located.first.flatMap(Self.position),
              !isAroundHome(located),
              let land = resolver.lands?.all.first(where: { land in
                  land.holds(first) && (sayingStates || !isAState(land.name))
                      && isTrue(of: members, everyOne: everyOne) { spot, _ in land.holds(spot) }
              }),
              !placeIdentity.places.contains(where: { $0.isRegular && land.holds($0.centre) })
        else { return nil }
        let isState = isAState(land.name)
        if let home, land.reaches(home, within: isState ? min(40, max(15, land.kilometres / 5)) : 15) {
            return nil
        }
        guard ["island", "region", "coast"].contains(land.kind), 2 * land.kilometres > 25
        else { return land.name }
        if isState, !isAVisit(to: land, on: Set(members.compactMap(day(of:)))) { return nil }
        let isAStay = Set(members.compactMap(day(of:))).allSatisfy { day in
            fixesOfDay.count { other, fixes in
                abs(other - day) <= 182 && fixes.contains { land.holds($0.coordinate) }
            } <= 30
        }
        return isAStay ? land.name : nil
    }

    /// The lands of the list that people live in without being in any one place of it often, and
    /// that are as large as a state. An island or a coast that people travel to is none of them,
    /// however large it is.
    static let states = Set("""
        Abruzzo, Alabama, Alaska, Alberta, Alentejo, Alsace, Andalusia, Aosta Valley, Arizona, \
        Arkansas, Asturias, Baden-Württemberg, Baja California, Baja California Sur, \
        Basque Country, Bavaria, Borneo, British Columbia, Brittany, Burgundy, Calabria, \
        California, Campania, Cantabria, Carinthia, Catalonia, Chiapas, Colorado, Connecticut, \
        Cuba, Cyprus, Delaware, Dordogne, Emilia-Romagna, England, Florida, Galicia, Georgia, \
        Graubünden, Hawaii, Himachal Pradesh, Hokkaido, Iceland, Idaho, Illinois, Indiana, Iowa, \
        Ireland, Java, Kansas, Kentucky, Kerala, KwaZulu-Natal, Kyushu, Labrador, Liguria, \
        Lombardy, Long Island, Louisiana, Luzon, Madagascar, Maine, Manitoba, Marche, Maryland, \
        Massachusetts, Michigan, Mindanao, Minnesota, Mississippi, Missouri, Montana, Navarre, \
        Nebraska, Nevada, New Brunswick, New Caledonia, New Guinea, New Hampshire, New Jersey, \
        New Mexico, New South Wales, New York, Normandy, North Carolina, North Dakota, \
        North Island, Northern Ireland, Northern Territory, Nova Scotia, Oaxaca, Ohio, Oklahoma, \
        Ontario, Oregon, Patagonia, Peloponnese, Pennsylvania, Piedmont, Provence, Puglia, \
        Quebec, Queensland, Quintana Roo, Rajasthan, Rhode Island, Saskatchewan, Saxony, \
        Scotland, Shikoku, Sikkim, Skåne, South Australia, South Carolina, South Dakota, \
        South Island, South Tyrol, Sri Lanka, Styria, Sulawesi, Sumatra, Sumba, Sumbawa, Taiwan, \
        Tasmania, Tennessee, Texas, Transylvania, Tuscany, Tyrol, Umbria, Utah, Uttarakhand, \
        Veneto, Vermont, Victoria, Virginia, Wales, Washington, West Virginia, Western Australia, \
        Western Cape, Wisconsin, Wyoming, Yucatán, Yunnan
        """.components(separatedBy: ", "))

    func isAState(_ name: String?) -> Bool { name.map(Self.states.contains) ?? false }

    /// Whether they came to this state from elsewhere and left again, as far as the pictures
    /// tell.
    ///
    /// Thirty days with pictures are no life, but who takes few has no more of their own state,
    /// and who moved there last month has none of it from before. So no visit is longer than
    /// 30 days from its first to its last, there are at most three in the year around the post,
    /// and one that nobody has come home from yet is no longer than two weeks. A trip to
    /// somewhere else of less than two weeks does not end one. While nobody knows where their
    /// home is it may be here, unless they came from elsewhere, were here once, and most of
    /// their days are elsewhere.
    private func isAVisit(to land: Land, on days: Set<Int>) -> Bool {
        let (there, elsewhere) = daysIn(land)
        let isHomeKnown = home != nil
        guard isHomeKnown || there.count <= Set(elsewhere).subtracting(there).count else { return false }
        var visits: [ClosedRange<Int>] = []
        for day in there where !isHomeKnown || days.contains(where: { abs($0 - day) <= 182 }) {
            if let visit = visits.last, day - visit.upperBound <= 14
                || !elsewhere.contains(where: (visit.upperBound...day).contains) {
                visits[visits.count - 1] = visit.lowerBound...day
            } else {
                visits.append(day...day)
            }
        }
        return visits.count <= (isHomeKnown ? 3 : 1) && visits.allSatisfy { visit in
            guard isHomeKnown || elsewhere.contains(where: { $0 < visit.lowerBound }) else { return false }
            return visit.count <= 14 || visit.count <= 30
                && (elsewhere.contains { $0 > visit.upperBound + 14 } || wereHome(since: visit.upperBound))
        }
    }

    private func wereHome(since first: Int) -> Bool {
        guard let home else { return false }
        return fixesOfDay.contains { day, fixes in
            day >= first && fixes.contains {
                ReplayGeography.distanceKilometers(from: $0.coordinate, to: home) <= 15
            }
        }
    }

    /// The days with a picture taken in this state, and those with one taken elsewhere, in order.
    /// Its outline stops inside of its border, so what is just outside of that is no elsewhere.
    private func daysIn(_ land: Land) -> (there: [Int], elsewhere: [Int]) {
        if let known = lock.withLock({ daysOfLand[land.name] }) { return known }
        var days = (there: [Int](), elsewhere: [Int]())
        for (day, fixes) in fixesOfDay.sorted(by: { $0.key < $1.key }) {
            let count = fixes.count { land.reaches($0.coordinate, within: 15) }
            if count > 0 { days.there.append(day) }
            if count < fixes.count { days.elsewhere.append(day) }
        }
        lock.withLock { daysOfLand[land.name] = days }
        return days
    }

    /// Where somebody lives, also when they have few pictures.
    private var home: Coordinate? {
        (placeIdentity.livedInHome ?? placeIdentity.homeOfASmallLibrary)?.centre
    }

    private func isAroundHome(_ located: [AssetRecord]) -> Bool {
        guard let home else { return false }
        return 2 * located.compactMap(Self.position).count {
            ReplayGeography.distanceKilometers(from: $0, to: home) <= PlaceIdentity.membershipRadiusKilometres
        } >= located.count
    }

    /// A post of a few days that got no name, because half of it was in one town and half in
    /// another: from the one to the other, or the city if one is a part of it.
    private func onItsWay(_ post: PostSpec, of members: [AssetRecord]) -> PostSpec {
        guard !RuleSwitches.isDisabled("caption.journey"), var inputs = post.captionInputs,
              inputs.placeName == nil, inputs.venueName == nil, inputs.savedIn == nil
        else { return post }
        let stops = members.filter { Self.position(of: $0) != nil }.sorted {
            ($0.creationDate, $0.stableID) < ($1.creationDate, $1.stableID)
        }
        guard stops.count * 2 > members.count, let first = stops.first, let last = stops.last,
              last.creationDate.timeIntervalSince(first.creationDate)
                  < Double(TimePlaceCaption.dayRangeLongest) * 86_400,
              let from = Self.position(of: first), let to = Self.position(of: last),
              // What a post of that one picture would say.
              let start = name(for: [first]).town, let end = name(for: [last]).town, start != end,
              !Set([start, end]).contains(
                  placeIdentity.homeOfASmallLibrary.flatMap { townName(at: $0.centre) } ?? ""
              )
        else { return post }
        if ReplayGeography.distanceKilometers(from: from, to: to) >= Self.farApart {
            inputs.route = [start, end]
        } else if let city = [(start, end, to), (end, start, from)].first(where: { city, part, spot in
            resolver.town(city, swallows: part, around: spot)
                && isTrue(of: members, { reaches(city, from: $0, isCover: $1) })
        })?.0 {
            inputs.placeName = city
        } else {
            return post
        }
        return post.saying(inputs)
    }

    /// What a post of this one picture would name, and never the town somebody lives in. One
    /// without a position goes by the picture taken nearest to it.
    func town(ofOne picture: AssetRecord) -> PictureTown? {
        let spot = Self.position(of: picture)
        var placed = picture
        placed.coordinate = spot ?? nearestFix(to: picture.creationDate, within: Self.speaksFor)
        guard let town = name(for: [placed]).town, !isAroundHome([placed]),
              town != home.flatMap(townName(at:)) else { return nil }
        return PictureTown(name: town, at: spot)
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

    private func venues(
        at frame: AssetRecord, in year: Int
    ) -> [PlaceNameResolver.Venue] {
        guard let spot = Self.position(of: frame) else { return [] }
        let key = SpotInAYear(coordinate: spot, year: year)
        if let known = lock.withLock({ venuesOfSpot[key] }) { return known }
        let answer = resolver.venues(at: spot, in: year)
        lock.withLock { venuesOfSpot[key] = answer }
        return answer
    }

    private func day(of asset: AssetRecord) -> Int? {
        PlaceIdentity.localDayIndex(for: asset, deviceTimeZone: deviceTimeZone)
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
