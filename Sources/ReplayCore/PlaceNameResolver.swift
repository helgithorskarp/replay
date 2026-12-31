import Foundation

/// Which town a spot is in, and whose ground it stands on, answered offline
/// from a bundled gazetteer (GeoNames extract, CC BY 4.0 — the attribution
/// ships in the app). The same file loads on the Mac harness and the phone:
/// parity is the point, and there is no network path.
///
/// Geography only. Whether a post may say any of it — the vote, the witness,
/// home — is `PlaceNamer`'s question.
public final class PlaceNameResolver: @unchecked Sendable {
    /// Kind ids are part of the file format (gazetteer-build.py) — append only.
    public enum VenueKind: UInt8, Sendable {
        case stadium = 1, zoo = 2, museum = 3, theatre = 4, opera = 5
        case castle = 6, palace = 7, monument = 8, square = 9, garden = 10
        case marina = 11, pier = 12, quay = 13, viewpoint = 14, observatory = 15
        case lighthouse = 16, resort = 17, ruins = 18, pyramid = 19
        case touristSite = 20, airport = 21, amusementPark = 22, park = 23

        /// How far from its point a thing of this kind may still be the thing
        /// underfoot. A theme park runs most of a kilometre from gate to
        /// gate; a museum is one building and may not claim the street.
        var claimKilometres: Double {
            switch self {
            case .zoo, .amusementPark: 0.8
            case .stadium, .resort, .airport, .ruins: 0.4
            case .park: 0.18
            default: 0.12
            }
        }

        /// The middle of a ground you buy a ticket to. Standing here is being
        /// there, whatever the frames happen to show. Nil for everything a
        /// person can walk past on the way to somewhere else, and not to be
        /// trusted downtown, where a few hundred metres is another street.
        var coreKilometres: Double? {
            switch self {
            case .stadium: 0.2
            case .zoo, .amusementPark: 0.3
            default: nil
            }
        }

        /// The classifier's words that only a place of this kind explains.
        ///
        /// Whole words, and only for kinds a label can tell apart: "arena"
        /// beside a stadium is that stadium, but "painting" beside a museum
        /// is any wall, and which of five museums it was is something only a
        /// sign can say. Animals people keep are left out — a
        /// dog is not a zoo.
        var witnessLabels: Set<String> {
            switch self {
            case .stadium:
                ["stadium", "arena", "bleachers",
                 "scoreboard", "soccer", "football", "rugby", "baseball",
                 "basketball", "hockey", "athletics", "cricket"]
            case .zoo:
                ["zoo", "aquarium", "penguin", "tiger", "lion", "leopard",
                 "cheetah", "elephant", "giraffe", "zebra", "rhinoceros",
                 "hippopotamus", "kangaroo", "koala", "lemur", "panda",
                 "flamingo", "sealion", "reptile"]
            case .amusementPark:
                ["amusement", "rollercoaster", "carnival", "carousel",
                 "fairground", "ferris", "castle"]
            case .airport:
                ["airport", "airplane", "aircraft"]
            default:
                []
            }
        }

        /// Words that fit any street as well, and mean this place only in its middle.
        var streetLabels: Set<String> {
            self == .stadium ? ["crowd", "concert", "sport"] : []
        }
    }

    /// A named place whose ground reaches the spot that was asked about.
    public struct Venue: Equatable, Sendable {
        public var name: String
        public var kind: VenueKind
        public var centre: Coordinate
        public var kilometres: Double
        /// For a ground people name a day after: this near to its middle a photograph
        /// is on it, whatever it shows. Nil for every other place.
        public var size: Double? = nil

        var holdsTheSpot: Bool { size.map { kilometres <= $0 } == true }

        /// A park a state has named, by the words it carries. Those are a day out; most of
        /// the others are greens.
        var isDesignated: Bool {
            guard kind == .park else { return false }
            let words = name
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .split { !$0.isLetter && !$0.isNumber }
            let said = " \(words.joined(separator: " ")) "
            return !said.contains(" municipal ")
                && PlaceNameResolver.designations.contains { said.contains(" \($0) ") }
        }
    }

    public struct TownAnswer: Equatable, Sendable {
        /// The town a person would say they were in. Nil in open country, and
        /// nil where two towns have as good a claim as each other.
        public var name: String?
        /// Those towns, strongest first. Empty unless it is too close to call.
        public var rivals: [String] = []
        /// The spot stands on some town's own ground, whichever town that is.
        public var isInATown = false
        /// …and in its crowded middle.
        public var isDowntown = false
    }

    // MARK: - The town rule's numbers

    /// People to a square kilometre of ordinary built-up ground. It turns the
    /// one size the file knows into a radius: 1 km for a town of thirteen
    /// thousand, 8 km for eight hundred thousand, 26 km for New York.
    private static let townDensity = 4_000.0

    /// The densest city centres crowd twenty-five thousand into the same
    /// square kilometre, and the radius that implies is this share of the
    /// ordinary one. A place filed inside it is a quarter of the city, not
    /// its neighbour.
    private static let denseShare = 0.4

    /// How much bigger a town has to be to swallow another. Two of a size
    /// that share a valley are two towns.
    private static let muchLarger = 3.0

    /// A village may name the country road beside it and not the next valley;
    /// a town may name three times its own radius.
    static let smallestReach = 6.0

    /// And a hamlet no more than ten times its own: a thousand people do not
    /// name a road an hour's walk away.
    private static let hamletRadii = 10.0

    /// A place of fewer people is a village.
    private static let villagers = 2_500.0

    /// Claims within a quarter of each other are too close to call.
    private static let tooClose = 1.25

    /// The file knows middles and not borders, and a town is no circle. A
    /// middle this near may be the one whose streets these are, and a
    /// photograph this near may say which.
    static let nextDoor = 5.0

    /// Past this nobody names a spot, however big the city.
    static let ringKilometres = 30.0

    /// A town the file marks as a quarter of the city around it (gazetteer-marks.py).
    private static let quarterKind: UInt8 = 1

    /// The words a state puts into the name of a park, counted in the file, thirty of each
    /// looked at. Left out is what greens are called too ("nature park", "forest park",
    /// "historic site" alone) and what is only for hunters.
    private static let designations: Set<String> = {
        let pairs: KeyValuePairs = [
            "national": """
                park parks monument memorial historic historical seashore lakeshore \
                recreation recreational battlefield military preserve reserve forest marine \
                scenic river wildlife estuarine natural conservation wild volcanic and
                """,
            "state": """
                park beach historic historical recreation recreational reserve natural \
                nature forest marine memorial monument preserve conservation
                """,
            "provincial": "park", "regional": "park", "territorial": "park",
            "country": "park", "conservation": "park", "natural": "park", "nature": "reserve",
        ]
        let english = pairs.flatMap { first, second in
            second.split(separator: " ").map { "\(first) \($0)" }
        }
        return Set(english + [
            "nationalpark", "naturpark", "naturschutzpark", "nationaal park", "nasjonalpark",
            "kansallispuisto", "parc national", "parc naturel", "parc regional",
            "parque nacional", "parque natural", "parque estadual", "parque regional",
            "reserva nacional", "reserva natural", "monumento natural", "parco nazionale",
            "parco naturale", "parco regionale", "riserva naturale", "park narodowy",
            "nacionalni park", "nacionalen park", "nacionalais", "natsional nyy park",
            "natsionalnyi park", "nemzeti park", "milli parkı", "taman nasional",
            "taman negara", "vuon quoc gia", "utthayan haeng chat", "gan le ummi",
            "guojia gongyuan", "guojia senlin", "kokuritsu koen", "kokutei koen",
        ])
    }()

    /// Five cells to a degree.
    private static let cellDegrees = 0.2

    private let latitudes: [Int32]
    private let longitudes: [Int32]
    private let kinds: [UInt8]
    private let populations: [UInt32]
    /// The two letters of a town's country, 0 where the file does not say.
    private let countries: [UInt16]
    private let borders: [Border]
    private let nameRanges: [Range<Int>]
    private let nameBytes: [UInt8]
    private let townCells: [Int64: [Int32]]
    private let venueCells: [Int64: [Int32]]
    /// What the file does not know: islands, parks, lakes. Read beside it.
    public let lands: Lands?

    public init(contentsOf url: URL, lands beside: Lands? = nil) throws {
        lands = beside
        let data = try Data(contentsOf: url)
        var offset = 0
        func read<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
            guard offset + MemoryLayout<T>.size <= data.count else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var value = T.zero
            withUnsafeMutableBytes(of: &value) {
                $0.copyBytes(from: data[offset..<offset + MemoryLayout<T>.size])
            }
            offset += MemoryLayout<T>.size
            return T(littleEndian: value)
        }
        guard data.count >= 12,
              data[0] == UInt8(ascii: "R"), data[1] == UInt8(ascii: "G"),
              data[2] == UInt8(ascii: "A"), data[3] == UInt8(ascii: "Z")
        else { throw CocoaError(.fileReadCorruptFile) }
        offset = 4
        let version = try read(UInt32.self)
        // The first format is the second without countries and quarters.
        guard version == 1 || version == 2 else { throw CocoaError(.fileReadCorruptFile) }
        let count = Int(try read(UInt32.self))

        var lats = [Int32](); lats.reserveCapacity(count)
        var lons = [Int32](); lons.reserveCapacity(count)
        var lay = [UInt8](); lay.reserveCapacity(count)
        var kin = [UInt8](); kin.reserveCapacity(count)
        var pops = [UInt32](); pops.reserveCapacity(count)
        var lands = [UInt16](); lands.reserveCapacity(count)
        var ranges = [Range<Int>](); ranges.reserveCapacity(count)
        var names = [UInt8]()
        for _ in 0..<count {
            lats.append(try read(Int32.self))
            lons.append(try read(Int32.self))
            lay.append(try read(UInt8.self))
            kin.append(try read(UInt8.self))
            pops.append(try read(UInt32.self))
            lands.append(version == 2 && lay.last == 0 ? try read(UInt16.self) : 0)
            let length = Int(try read(UInt16.self))
            guard offset + length <= data.count else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let start = names.count
            names.append(contentsOf: data[offset..<offset + length])
            offset += length
            ranges.append(start..<names.count)
        }
        var outlines: [Border] = []
        for _ in 0..<(version == 2 ? try read(UInt32.self) : 0) {
            func degrees() throws -> Double { Double(try read(Int32.self)) / 1e5 }
            let south = try degrees(), north = try degrees()
            let west = try degrees(), east = try degrees()
            guard south <= north, west <= east else { throw CocoaError(.fileReadCorruptFile) }
            outlines.append(Border(
                latitudes: south...north, longitudes: west...east,
                inside: try read(UInt16.self), outside: try read(UInt16.self),
                kilometresOff: Double(try read(UInt16.self)) / 1_000,
                outline: try (0..<(try read(UInt16.self))).map { _ in
                    Coordinate(latitude: try degrees(), longitude: try degrees())
                }
            ))
        }
        var towns: [Int64: [Int32]] = [:]
        var venues: [Int64: [Int32]] = [:]
        for i in 0..<count {
            let key = Self.cell(
                latitude: Double(lats[i]) / 1e5,
                longitude: Double(lons[i]) / 1e5
            )
            if lay[i] == 1 {
                venues[key, default: []].append(Int32(i))
            } else {
                towns[key, default: []].append(Int32(i))
            }
        }
        latitudes = lats
        longitudes = lons
        kinds = kin
        populations = pops
        countries = lands
        borders = outlines
        nameRanges = ranges
        nameBytes = names
        townCells = towns
        venueCells = venues
    }

    private static func cell(latitude: Double, longitude: Double) -> Int64 {
        cell(row: Int64((latitude * 5).rounded(.down)),
             column: Int64((longitude * 5).rounded(.down)))
    }

    private static func cell(row: Int64, column: Int64) -> Int64 {
        row << 32 | (column & 0xFFFF_FFFF)
    }

    // MARK: - Asking

    /// Every venue whose ground reached this spot in that year, nearest first and
    /// under the name it had then.
    ///
    /// The file knows nobody who lives on a ground, so for one that field says how far
    /// it goes and in which years it had this name (gazetteer-marks.py).
    public func venues(at spot: Coordinate, in year: Int = .max) -> [Venue] {
        let widest = VenueKind.amusementPark.claimKilometres
        return rows(of: venueCells, around: spot, within: widest).compactMap { row in
            guard let kind = VenueKind(rawValue: kinds[Int(row.index)]),
                  row.kilometres <= kind.claimKilometres,
                  let name = spokenName(at: row.index, isTown: false),
                  !(kind == .park && Self.isPlaque(name))
            else { return nil }
            let field = kind.coreKilometres == nil ? 0 : populations[Int(row.index)]
            let metres = field & 0xFFFF
            let (first, last) = (Int(field >> 16 & 0xFF), Int(field >> 24))
            guard first == 0 || year >= 1_900 + first,
                  last == 0 || year <= 1_900 + last
            else { return nil }
            return Venue(
                name: name, kind: kind, centre: row.centre,
                kilometres: row.kilometres,
                size: metres == 0
                    ? nil : min(Double(metres) / 1_000, kind.claimKilometres)
            )
        }
    }

    /// The town that pulls hardest on this spot.
    ///
    /// Pull is distance over the square root of the population, which is distance
    /// measured in the town's own radius. A logarithm would make a capital less
    /// than twice a parish, so districts would name cities.
    ///
    /// Three refusals keep the answer to a name somebody would say: a town too far
    /// away has no claim; a place that is part of a much larger town yields to it;
    /// and where another town could as well be the one (`couldAsWellBe`), the
    /// answer is both and `PlaceNamer` asks the pictures around.
    ///
    /// The file marks few districts, so "part of" is read off the ground: the
    /// larger town's middle stands on the place's ground, or the place's middle in
    /// the larger town's dense core. A numbered name ("Sector 6") and a marked
    /// quarter yield wherever the larger town could name the ground, the quarter
    /// only as far out as the city names the spot itself.
    ///
    /// Nothing is part of a town in another country, however large, and near a
    /// border only the towns of this side are asked (`countries(at:)`). Too near for
    /// the outline to be sure, the other side is asked where this one has no town.
    public func town(at spot: Coordinate) -> TownAnswer {
        let settlements = rows(
            of: townCells, around: spot, within: Self.ringKilometres
        )
        let towns = settlements.filter { $0.population > 0 }
        let isInATown = towns.contains { $0.kilometres <= $0.radius }
        let isDowntown = towns.contains {
            $0.kilometres <= Self.denseShare * $0.radius
        }
        guard !RuleSwitches.isDisabled("caption.townByPull") else {
            // The picker this replaced, for the ablation to measure against.
            let nearest = settlements.filter { $0.kilometres <= 20 }.min {
                $0.kilometres / log(max($0.population, 10))
                    < $1.kilometres / log(max($1.population, 10))
            }
            return TownAnswer(
                name: nearest.flatMap { spokenName(at: $0.index, isTown: true) },
                isInATown: isInATown,
                isDowntown: isDowntown
            )
        }
        let claims = towns
            .filter { $0.kilometres <= $0.reach }
            .sorted { $0.pull == $1.pull ? $0.index < $1.index : $0.pull < $1.pull }
        let sides = countries(at: spot)
        let standing = sides.isEmpty
            ? self.standing(claims, among: towns)
            : sides.lazy.map { side in
                self.standing(
                    claims.filter { $0.country == side || $0.country == 0 },
                    among: towns
                )
            }.first { !$0.isEmpty } ?? []
        var names: [String] = []
        for claim in standing {
            if let name = spokenName(at: claim.index, isTown: true),
               !names.contains(name) {
                names.append(name)
            }
        }
        let isClear = names.count == 1
        return TownAnswer(
            name: isClear ? names.first : nil,
            rivals: isClear ? [] : names,
            isInATown: isInATown,
            isDowntown: isDowntown
        )
    }

    /// The countries this spot may be in, likeliest first. Empty where the file has
    /// drawn no border around.
    private func countries(at spot: Coordinate) -> [UInt16] {
        borders.first {
            $0.latitudes.contains(spot.latitude) && $0.longitudes.contains(spot.longitude)
        }?.sides(of: spot) ?? []
    }

    /// The claims that hold beside the strongest one, which comes first. Where that is a
    /// quarter that steps back, its city speaks: the largest town that reaches the spot.
    private func standing(_ claims: [Row], among towns: [Row]) -> [Row] {
        var standing: [Row] = []
        for claim in claims {
            if let best = standing.first, !couldAsWellBe(claim, ratherThan: best) {
                continue
            }
            let isQuarter = kinds[Int(claim.index)] == Self.quarterKind
            let yields = isQuarter || isNumbered(claim.index)
            let isPartOfAnother = towns.contains { larger in
                let isLarger = isQuarter
                    ? larger.population > claim.population
                        && kinds[Int(larger.index)] != Self.quarterKind
                        && larger.kilometres <= larger.reach
                    : larger.population >= Self.muchLarger * claim.population
                return isLarger && !larger.isAbroad(from: claim)
                    && ReplayGeography.distanceKilometers(
                        from: larger.centre, to: claim.centre
                    ) <= max(
                        claim.radius,
                        yields ? larger.reach : Self.denseShare * larger.radius
                    )
            }
            if !isPartOfAnother {
                standing.append(claim)
            } else if isQuarter, standing.isEmpty,
                      let city = claims
                        .filter({ kinds[Int($0.index)] != Self.quarterKind })
                        .max(by: { $0.population < $1.population }) {
                return [city]
            }
        }
        return standing
    }

    /// Whether the spot may be in this town although another has the best claim.
    ///
    /// In its crowded middle the best claim is simply right. Further out, three
    /// neighbours make it unsure:
    ///
    ///   * one that pulls as hard, once the spot is off the best one's ground;
    ///   * one whose middle is much nearer, unless it has less than a tenth of
    ///     the people and is most likely a quarter of the best one;
    ///   * one at least as large and next door, at the edge of that ground,
    ///     where the nearer of two middles says little.
    ///
    /// The last two only as far as twice the neighbour's own radius.
    private func couldAsWellBe(_ other: Row, ratherThan best: Row) -> Bool {
        let depth = best.kilometres / best.radius
        if depth > 1, other.pull <= Self.tooClose * best.pull { return true }
        guard !RuleSwitches.isDisabled("caption.townNextDoor"),
              other.kilometres <= 2 * other.radius
        else { return false }
        if depth > Self.denseShare,
           other.population >= 0.1 * best.population,
           other.kilometres <= 0.6 * best.kilometres {
            return true
        }
        return depth > 0.9
            && other.population >= best.population
            && other.kilometres <= Self.nextDoor
    }

    /// Whether a town of this name may still name this spot, whatever stands
    /// nearer to it: a quarter of the city is the city, the next valley is not.
    /// `stretch` widens its reach for a spot that is only passed on the way. No
    /// reach goes over a border.
    public func town(
        _ name: String, reaches spot: Coordinate, stretch: Double = 1
    ) -> Bool {
        let around = rows(of: townCells, around: spot, within: Self.ringKilometres)
        let sides = countries(at: spot)
        return around.contains {
            $0.population > 0 && $0.kilometres <= stretch * $0.reach
                && (sides.isEmpty || $0.country == 0 || sides.contains($0.country))
                && spokenName(at: $0.index, isTown: true) == name
        }
    }

    /// Whether this spot is in the suburbs of a town of this name, where a park is most
    /// likely a green. They go on for two thirds of its reach. For most towns that is twice
    /// the radius its people would fill in a city, because a suburb is built a quarter as
    /// densely. A village has only a road or two more than that, but a house out there is
    /// in the village: that is asked with `ofAHouse`.
    public func town(
        _ name: String, hasInItsSuburbs spot: Coordinate, ofAHouse: Bool
    ) -> Bool {
        let share = 2.0 / 3
        guard town(name, reaches: spot, stretch: share) else { return false }
        return ofAHouse
            || rows(of: townCells, around: spot, within: Self.ringKilometres).contains {
                let isVillage = (1..<Self.villagers).contains($0.population)
                return $0.kilometres <= min(
                    share * $0.reach, isVillage ? max(2 * $0.radius, 1.5) : .infinity
                ) && spokenName(at: $0.index, isTown: true) == name
            }
    }

    /// Whether one of these two towns is so much larger that it is the one
    /// people name.
    public func town(
        _ city: String, swallows town: String, around spot: Coordinate
    ) -> Bool {
        let near = rows(of: townCells, around: spot, within: Self.ringKilometres)
        func people(_ name: String) -> Double {
            near.filter { spokenName(at: $0.index, isTown: true) == name }
                .map(\.population).max() ?? 0
        }
        return people(city) >= Self.muchLarger * people(town)
    }

    // MARK: - Borders

    /// A stretch of border as the file draws it: around the land of one of the two
    /// countries, and good for every spot in the box.
    private struct Border {
        var latitudes: ClosedRange<Double>
        var longitudes: ClosedRange<Double>
        var inside: UInt16
        var outside: UInt16
        /// The outline is no survey. This near to it a spot may be on either side.
        var kilometresOff: Double
        var outline: [Coordinate]

        func sides(of spot: Coordinate) -> [UInt16] {
            // Flat ground with the spot in the middle, in kilometres.
            let up = 111.32, along = up * cos(spot.latitude * .pi / 180)
            let corners = outline.map {
                (x: ($0.longitude - spot.longitude) * along,
                 y: ($0.latitude - spot.latitude) * up)
            }
            var isInside = false
            var isNear = false
            for (a, b) in zip(corners, corners.dropFirst() + corners.prefix(1)) {
                let step = (x: b.x - a.x, y: b.y - a.y)
                if (a.y > 0) != (b.y > 0), a.x - a.y * step.x / step.y > 0 {
                    isInside.toggle()
                }
                let length = max(step.x * step.x + step.y * step.y, .ulpOfOne)
                let share = min(1, max(0, -(a.x * step.x + a.y * step.y) / length))
                if hypot(a.x + share * step.x, a.y + share * step.y) < kilometresOff {
                    isNear = true
                }
            }
            let sides = isInside ? [inside, outside] : [outside, inside]
            return isNear ? sides : [sides[0]]
        }
    }

    // MARK: - Rows

    private struct Row {
        var index: Int32
        var centre: Coordinate
        var kilometres: Double
        var population: Double
        var country: UInt16

        func isAbroad(from other: Row) -> Bool {
            country != other.country && country != 0 && other.country != 0
        }
        var radius: Double {
            (population / (.pi * PlaceNameResolver.townDensity)).squareRoot()
        }
        var pull: Double { kilometres / population.squareRoot() }
        /// How far out this town may still name a spot.
        var reach: Double {
            let smallest = RuleSwitches.isDisabled("caption.townNextDoor")
                ? PlaceNameResolver.smallestReach
                : min(
                    PlaceNameResolver.smallestReach,
                    PlaceNameResolver.hamletRadii * radius
                )
            return max(smallest, 3 * radius)
        }
    }

    private func rows(
        of cells: [Int64: [Int32]], around spot: Coordinate,
        within ring: Double
    ) -> [Row] {
        guard ReplayGeography.isValid(spot) else { return [] }
        // Cells are 0.2 degrees tall (22 km). Longitude cells shrink towards
        // the poles, so span enough columns to cover the ring at this
        // latitude.
        let kilometresPerDegree = 111.32
        let latSpan = Int(
            (ring / (kilometresPerDegree * Self.cellDegrees)).rounded(.up)
        )
        let lonSpan = Int(
            (ring / (max(1, kilometresPerDegree * cos(spot.latitude * .pi / 180))
                * Self.cellDegrees)).rounded(.up)
        )
        // Whole cells are counted. Steps with a fraction add up to one cell too few or
        // too many for a spot on the line between two.
        let middle = Self.cell(latitude: spot.latitude, longitude: spot.longitude)
        let (row, column) = (middle >> 32, Int64(Int32(truncatingIfNeeded: middle)))
        var out: [Row] = []
        for dLat in -latSpan...latSpan {
            for dLon in -lonSpan...lonSpan {
                let key = Self.cell(row: row + Int64(dLat), column: column + Int64(dLon))
                for index in cells[key] ?? [] {
                    let latitude = Double(latitudes[Int(index)]) / 1e5
                    // A degree of latitude is never shorter than this, so a
                    // row further off than that needs no trigonometry.
                    guard abs(latitude - spot.latitude) * 110 <= ring else {
                        continue
                    }
                    let centre = Coordinate(
                        latitude: latitude,
                        longitude: Double(longitudes[Int(index)]) / 1e5
                    )
                    let distance = ReplayGeography.distanceKilometers(
                        from: spot, to: centre
                    )
                    guard distance <= ring else { continue }
                    out.append(Row(
                        index: index, centre: centre, kilometres: distance,
                        population: Double(populations[Int(index)]),
                        country: countries[Int(index)]
                    ))
                }
            }
        }
        return out.sorted {
            $0.kilometres == $1.kilometres
                ? $0.index < $1.index : $0.kilometres < $1.kilometres
        }
    }

    // MARK: - Words

    /// What a qualifier or a second name begins with: a comma, a bracket or a slash.
    private static let qualifierStarts = Array(",([/".utf8)

    /// The part of a filed name a person would say, or nil for a place the
    /// file itself marks as gone.
    private func spokenName(at index: Int32, isTown: Bool) -> String? {
        let written = nameBytes[nameRanges[Int(index)]]
        let raw = String(decoding: written, as: UTF8.self)
        // Nearly every name is one without a qualifier, and that is seen at a glance.
        guard written.contains(where: { Self.qualifierStarts.contains($0) }) else { return raw }
        guard !raw.contains("(historical)") else { return nil }
        // "Universal Studios, Hollywood", "Zürich (Kreis 1) / Lindenhof",
        // "Biel/Bienne": what follows is a qualifier or a second name. A
        // venue's tight slash is part of what it is called.
        var name = raw
        for separator in [",", " (", " [", " / "] + (isTown ? ["/"] : []) {
            if let cut = name.range(of: separator), cut.lowerBound > name.startIndex {
                name = String(name[..<cut.lowerBound])
            }
        }
        return name
    }

    /// A board at the roadside. The file calls four thousand of them parks.
    private static func isPlaque(_ name: String) -> Bool {
        let name = name.lowercased()
        return name.hasSuffix("historical marker") || name.hasSuffix("historic marker")
    }

    /// "Lyon 03", "Paris 16 Passy", "Paris 12e Arrondissement". The number is
    /// last or stands before a capital, so "20 de Noviembre" and "29 Palms"
    /// are only names.
    private func isNumbered(_ index: Int32) -> Bool {
        let words = (spokenName(at: index, isTown: true) ?? "").split(separator: " ")
        return words.indices.dropFirst().contains { position in
            let digits = words[position].prefix(while: \.isNumber)
            return (1...2).contains(digits.count)
                && ["", "e", "er"].contains(words[position].dropFirst(digits.count))
                && (position == words.count - 1
                    || words[position + 1].first?.isUppercase == true)
        }
    }
}
