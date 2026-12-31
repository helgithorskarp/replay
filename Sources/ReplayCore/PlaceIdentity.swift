import Foundation

/// What a place is to this person, with no gazetteer, no network and no name.
///
/// A geocoder is a network call, which `ReplayCore` never makes, and it can
/// fail under throttling so the same roll captions differently on two runs. A
/// gazetteer carries a licence question. So the library's own coordinates are
/// clustered, and a post knows how many days happened at its place, whether
/// the reader ever came back, and whether it is the place they are at most.
///
/// Home is discovered as the cluster holding the most days, and every band
/// below is a count of visits. Pure, deterministic and offline, a function of
/// the asset records alone, so the Mac and the phone agree.
public struct PlaceIdentity: Sendable, Equatable {
    // MARK: - The four constants, and why each is what it is

    /// How close two day centroids have to be to be the same place.
    ///
    /// Distance, not the coarse grid cell of `ReplayMath.placeKey`: that grid is
    /// anisotropic at high latitude and can split one town in two.
    public static let clusterRadiusKilometres = 1.5

    /// How close a single frame has to be to a place's centre to be counted at
    /// it. Twice the clustering radius, because an individual photograph can sit
    /// a radius away from the middle of its own day.
    public static let membershipRadiusKilometres = 2 * clusterRadiusKilometres

    /// Days at one place further apart than this are different visits.
    ///
    /// "How many times have I been here" counts visits: a five-day trip is one.
    public static let visitBreakDays = 3

    /// Visits that make a place one of the regular ones.
    public static let regularPlaceVisits = 8

    /// A run of away days this long, ending on a home day, is a homecoming.
    /// Two, because one night elsewhere is not a trip to come back from.
    public static let homecomingMinimumAwayDays = 2

    /// How soon after the last away day the home day has to land to count as the
    /// first day back. A home photograph taken much later is not a homecoming.
    public static let homecomingMaximumGapDays = 2

    // MARK: - The model

    public struct Place: Sendable, Equatable {
        /// The spherical centroid of every day-centre that joined this place.
        public var centre: Coordinate
        /// Local day indices (days since 1970-01-01 in the frame's own
        /// capture zone), ascending and distinct.
        public var dayIndices: [Int]
        /// The first day index of each visit, ascending.
        public var visitStarts: [Int]

        public var dayCount: Int { dayIndices.count }
        public var visitCount: Int { visitStarts.count }
        public var isRegular: Bool {
            visitCount >= PlaceIdentity.regularPlaceVisits
        }

        public init(centre: Coordinate, dayIndices: [Int], visitStarts: [Int]) {
            self.centre = centre
            self.dayIndices = dayIndices
            self.visitStarts = visitStarts
        }
    }

    public var places: [Place]
    /// The place holding the most days of the roll. `nil` only when the roll
    /// carries no coordinate at all.
    public var homeIndex: Int?
    /// Home days that end a run of away days, and how long that run was.
    public var homecomings: [Int: Int]
    /// What "far from home" means on this roll: the 75th percentile of the
    /// nonzero place-to-home distances, floored at 100 km. Zero when the roll
    /// has no home or never leaves it, and the far wording is then never used.
    public var farKilometresBar: Double

    public static let empty = PlaceIdentity(
        places: [], homeIndex: nil, homecomings: [:]
    )

    public var isEmpty: Bool { places.isEmpty }

    public init(
        places: [Place],
        homeIndex: Int?,
        homecomings: [Int: Int],
        farKilometresBar: Double = 0
    ) {
        self.places = places
        self.homeIndex = homeIndex
        self.homecomings = homecomings
        self.farKilometresBar = farKilometresBar
    }

    // MARK: - Building

    /// One pass over the roll, O(days × places) in haversine distances.
    public static func build(
        assets: [AssetRecord],
        deviceTimeZone: TimeZone
    ) -> PlaceIdentity {
        guard !RuleSwitches.isDisabled("caption.placeRelation") else {
            return .empty
        }
        var coordinatesByDay: [Int: [Coordinate]] = [:]
        for asset in assets {
            guard let coordinate = asset.coordinate,
                  ReplayGeography.isValid(coordinate),
                  let day = localDayIndex(
                      for: asset, deviceTimeZone: deviceTimeZone
                  )
            else { continue }
            coordinatesByDay[day, default: []].append(coordinate)
        }
        guard !coordinatesByDay.isEmpty else { return .empty }

        // A day is the unit, not a frame, so one busy afternoon does not elect
        // itself as home.
        var dayCentres: [(day: Int, centre: Coordinate)] = []
        dayCentres.reserveCapacity(coordinatesByDay.count)
        for day in coordinatesByDay.keys.sorted() {
            guard let centre = ReplayGeography.centroid(
                of: coordinatesByDay[day] ?? []
            ) else { continue }
            dayCentres.append((day, centre))
        }

        // Greedy leader clustering, walked in chronological order so the
        // result is a pure function of the records. The leader's centre is
        // re-averaged as days join, which keeps a busy place centred on
        // itself rather than on whichever day happened to open it.
        var centres: [Coordinate] = []
        var joined: [[Coordinate]] = []
        var dayLists: [[Int]] = []
        for entry in dayCentres {
            var best: Int?
            var bestDistance = Double.infinity
            for index in centres.indices {
                let distance = ReplayGeography.distanceKilometers(
                    from: centres[index], to: entry.centre
                )
                if distance < bestDistance {
                    bestDistance = distance
                    best = index
                }
            }
            if let best, bestDistance <= clusterRadiusKilometres {
                joined[best].append(entry.centre)
                dayLists[best].append(entry.day)
                centres[best] = ReplayGeography.centroid(of: joined[best])
                    ?? centres[best]
            } else {
                centres.append(entry.centre)
                joined.append([entry.centre])
                dayLists.append([entry.day])
            }
        }

        var places: [Place] = []
        places.reserveCapacity(centres.count)
        for index in centres.indices {
            let days = dayLists[index].sorted()
            var visitStarts: [Int] = []
            var previous: Int?
            for day in days {
                if let previous, day - previous <= visitBreakDays {
                    // Same visit.
                } else {
                    visitStarts.append(day)
                }
                previous = day
            }
            places.append(
                Place(
                    centre: centres[index],
                    dayIndices: days,
                    visitStarts: visitStarts
                )
            )
        }

        // Home is discovered: most days wins, and the earliest first day and then
        // the coordinate break ties, so the choice is deterministic.
        var homeIndex: Int?
        for index in places.indices {
            guard let current = homeIndex else { homeIndex = index; continue }
            let candidate = places[index]
            let incumbent = places[current]
            if candidate.dayCount != incumbent.dayCount {
                if candidate.dayCount > incumbent.dayCount { homeIndex = index }
                continue
            }
            let candidateFirst = candidate.dayIndices.first ?? .max
            let incumbentFirst = incumbent.dayIndices.first ?? .max
            if candidateFirst != incumbentFirst {
                if candidateFirst < incumbentFirst { homeIndex = index }
                continue
            }
            if candidate.centre.latitude != incumbent.centre.latitude {
                if candidate.centre.latitude < incumbent.centre.latitude {
                    homeIndex = index
                }
                continue
            }
            if candidate.centre.longitude < incumbent.centre.longitude {
                homeIndex = index
            }
        }

        if let most = homeIndex {
            homeIndex = homeAround(most, in: places) ?? most
        }

        var homecomings: [Int: Int] = [:]
        if let homeIndex {
            var placeOfDay: [Int: Int] = [:]
            for index in places.indices {
                for day in places[index].dayIndices { placeOfDay[day] = index }
            }
            var awayRun = 0
            var lastAwayDay: Int?
            for day in placeOfDay.keys.sorted() {
                guard let place = placeOfDay[day] else { continue }
                if place == homeIndex {
                    if awayRun >= homecomingMinimumAwayDays,
                       let lastAwayDay,
                       day - lastAwayDay <= homecomingMaximumGapDays {
                        homecomings[day] = awayRun
                    }
                    awayRun = 0
                } else if places[place].isRegular {
                    // An errand to a place visited constantly is not a
                    // trip, and coming back from one is not a homecoming.
                    awayRun = 0
                } else {
                    awayRun += 1
                    lastAwayDay = day
                }
            }
        }

        var farBar = 0.0
        if let homeIndex {
            let home = places[homeIndex].centre
            let distances = places.indices
                .filter { $0 != homeIndex }
                .map { ReplayGeography.distanceKilometers(from: home, to: places[$0].centre) }
                .filter { $0.isFinite && $0 > 0 }
                .sorted()
            // A percentile needs a distribution. With fewer than five away places
            // there is no far wording.
            if distances.count >= 5 {
                let p75 = distances[min(distances.count - 1, (distances.count * 3) / 4)]
                farBar = max(100, p75)
            }
        }

        return PlaceIdentity(
            places: places,
            homeIndex: homeIndex,
            homecomings: homecomings,
            farKilometresBar: farBar
        )
    }

    /// Where somebody lives who has more days with pictures of a stay than of home.
    ///
    /// Four months abroad can fill more days of a camera roll than the years around them.
    /// Taken for home, that town stood over none of its pictures, and the real home over every
    /// ordinary day. A stay is shorter than a year, far away, and over: they lived somewhere
    /// else before it and have done so again since. Nil where it is none.
    ///
    /// Asked of whole towns. Whoever changes flats has two places in one, and neither the first
    /// flat nor the second is a stay. A weekend there a year later does not make a stay longer:
    /// nine in ten of its days lie within a year.
    private static func homeAround(_ most: Int, in places: [Place]) -> Int? {
        func areFar(_ one: Int, _ other: Int) -> Bool {
            ReplayGeography.distanceKilometers(from: places[one].centre, to: places[other].centre) >= 40
        }
        func daysInTown(of index: Int) -> [Int] {
            Set(places.indices.filter { !areFar($0, index) }.flatMap { places[$0].dayIndices }).sorted()
        }
        let there = daysInTown(of: most)
        var stay = there[..<0], end = 0
        for start in there.indices {
            while end < there.count, there[end] < there[start] + 365 { end += 1 }
            if end - start > stay.count { stay = there[start..<end] }
        }
        guard let first = stay.first, let last = stay.last,
              stay.count * 10 >= there.count * 9 else { return nil }
        func isLived(_ days: [Int]) -> Bool {
            days.count >= 10 && (days.last ?? 0) - (days.first ?? 0) >= 60
        }
        let backThere = there.count { $0 > last }
        return places.indices.filter { index in
            guard places[index].dayCount >= 10, areFar(index, most) else { return false }
            let days = daysInTown(of: index), since = days.filter { $0 > last }
            return days.count >= 30 && isLived(days.filter { $0 < first }) && isLived(since)
                && since.count >= 3 * backThere
        }.max { (places[$0].dayCount, $1) < (places[$1].dayCount, $0) }
    }

    // MARK: - Asking

    /// What this post's frames say about where they were, or nil when the post
    /// may not make a place claim: no frame carries a coordinate, fewer than
    /// half do, or they disagree about the place.
    public func facts(
        for members: [AssetRecord],
        deviceTimeZone: TimeZone
    ) -> PlaceFacts? {
        guard !places.isEmpty, !members.isEmpty else { return nil }
        let located = members.filter {
            $0.coordinate.map(ReplayGeography.isValid) == true
        }
        guard !located.isEmpty, located.count * 2 >= members.count else {
            return nil
        }
        var chosen: Int?
        for asset in located {
            guard let coordinate = asset.coordinate,
                  let index = nearestPlace(to: coordinate)
            else { return nil }
            if let chosen, chosen != index { return nil }
            chosen = index
        }
        guard let index = chosen else { return nil }
        let place = places[index]

        // The post's anchor day is its earliest geotagged frame's, so the visit
        // ordinal is asked about a day the place holds.
        let anchorDay = located.compactMap {
            Self.localDayIndex(for: $0, deviceTimeZone: deviceTimeZone)
        }.min()

        var ordinal: Int?
        if let anchorDay, place.dayIndices.contains(anchorDay) {
            for (offset, start) in place.visitStarts.enumerated()
            where start <= anchorDay {
                ordinal = offset + 1
            }
        }

        let isHome = homeIndex == index
        let kilometresFromHome = homeIndex.map {
            ReplayGeography.distanceKilometers(
                from: places[$0].centre, to: place.centre
            )
        }
        let cleanKilometres = kilometresFromHome?.isFinite == true
            ? kilometresFromHome
            : nil
        return PlaceFacts(
            visitDays: place.dayCount,
            visitCount: place.visitCount,
            visitOrdinal: ordinal,
            isHome: isHome,
            kilometresFromHome: cleanKilometres,
            isFar: !isHome && cleanKilometres.map { distance in
                farKilometresBar > 0 && distance >= farKilometresBar
            } == true,
            firstVisit: ordinal == 1,
            everReturned: place.visitCount > 1,
            homecomingAfterDays: isHome
                ? anchorDay.flatMap { homecomings[$0] }
                : nil
        )
    }

    /// Home, when somebody plainly lives there.
    ///
    /// `homeIndex` is most-days-wins, so a short fixture or a single trip also
    /// has one. Requiring 30 days and a quarter of all days keeps rules that
    /// silence home from silencing those.
    public var livedInHome: Place? {
        guard let homeIndex, places.indices.contains(homeIndex) else {
            return nil
        }
        let home = places[homeIndex]
        let locatedDays = places.reduce(0) { $0 + $1.dayCount }
        return home.dayCount >= 30 && home.dayCount * 4 >= locatedDays
            ? home : nil
    }

    /// The home of somebody with few pictures, who never makes those 30 days. They were
    /// there in five different months at least and in more than half of all, and no journey
    /// is like that.
    var homeOfASmallLibrary: Place? {
        guard livedInHome == nil, let homeIndex, places.indices.contains(homeIndex)
        else { return nil }
        func months(_ days: [Int]) -> Int { Set(days.map { $0 / 30 }).count }
        let there = months(places[homeIndex].dayIndices)
        return there >= 5 && there * 2 > months(places.flatMap(\.dayIndices))
            ? places[homeIndex] : nil
    }

    /// Ground this person is on all the time: home, or a regular place.
    func isRegularGround(_ coordinate: Coordinate) -> Bool {
        guard let index = nearestPlace(to: coordinate) else { return false }
        return places[index].isRegular
            || (index == homeIndex && livedInHome != nil)
    }

    private func nearestPlace(to coordinate: Coordinate) -> Int? {
        var best: Int?
        var bestDistance = Double.infinity
        for index in places.indices {
            let distance = ReplayGeography.distanceKilometers(
                from: places[index].centre, to: coordinate
            )
            if distance < bestDistance {
                bestDistance = distance
                best = index
            }
        }
        guard bestDistance <= Self.membershipRadiusKilometres else {
            return nil
        }
        return best
    }

    /// Days since 1970-01-01 of the frame's own local date, in its capture zone
    /// with the device zone as fallback. Day clustering and `labelDayCounts` use
    /// the same convention. A day index, not a `yyyymmdd` key, because callers do
    /// arithmetic on it.
    static func localDayIndex(
        for asset: AssetRecord,
        deviceTimeZone: TimeZone
    ) -> Int? {
        let zone = ReplayMath.timeZone(for: asset, fallback: deviceTimeZone)
        if let clock = LocalClock(asset.creationDate, in: zone) {
            return LocalClock.dayNumber(clock.year, clock.month, clock.day)
        }
        let parts = ReplayMath.localComponents(
            asset.creationDate,
            timeZone: zone,
            components: [.year, .month, .day]
        )
        guard let year = parts.year,
              let month = parts.month,
              let day = parts.day
        else { return nil }
        if let number = LocalClock.dayNumber(year, month, day) { return number }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        guard let date = calendar.date(
            from: DateComponents(year: year, month: month, day: day)
        ) else { return nil }
        return Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
    }
}

public extension CaptionInputs {
    /// Sets or drops the whole place relation at once, so a re-cut post never
    /// keeps half of one.
    mutating func apply(placeFacts: PlaceFacts?) {
        guard let facts = placeFacts else {
            clearPlaceRelation()
            return
        }
        placeVisitDays = facts.visitDays
        placeVisitCount = facts.visitCount
        placeVisitOrdinal = facts.visitOrdinal
        placeIsHome = facts.isHome
        kilometresFromHome = facts.kilometresFromHome
        placeIsFar = facts.isFar
        placeFirstVisit = facts.firstVisit
        placeEverReturned = facts.everReturned
        placeHomecomingAfterDays = facts.homecomingAfterDays
    }

    /// The post may no longer say where it was.
    mutating func clearPlaceRelation() {
        placeVisitDays = nil
        placeVisitCount = nil
        placeVisitOrdinal = nil
        placeIsHome = false
        kilometresFromHome = nil
        placeIsFar = false
        placeFirstVisit = false
        placeEverReturned = false
        placeHomecomingAfterDays = nil
    }
}

/// The place relation a single post is entitled to speak about.
public struct PlaceFacts: Sendable, Equatable {
    /// Distinct days of the whole library spent at this place.
    public var visitDays: Int
    /// Distinct visits — runs of days close enough together to be one going.
    public var visitCount: Int
    /// Which visit this post sits in, 1-based. `nil` when the post's anchor
    /// day is not one the place holds.
    public var visitOrdinal: Int?
    /// This is the place the reader is at most.
    public var isHome: Bool
    public var kilometresFromHome: Double?
    /// Past the 75th percentile of everywhere this roll goes (>=100 km).
    public var isFar: Bool
    public var firstVisit: Bool
    public var everReturned: Bool
    /// Away days immediately before this home day, when this home day ends a
    /// trip. `nil` on every other post.
    public var homecomingAfterDays: Int?

    public init(
        visitDays: Int,
        visitCount: Int,
        visitOrdinal: Int?,
        isHome: Bool,
        kilometresFromHome: Double?,
        isFar: Bool = false,
        firstVisit: Bool,
        everReturned: Bool,
        homecomingAfterDays: Int?
    ) {
        self.visitDays = visitDays
        self.visitCount = visitCount
        self.visitOrdinal = visitOrdinal
        self.isHome = isHome
        self.kilometresFromHome = kilometresFromHome
        self.isFar = isFar
        self.firstVisit = firstVisit
        self.everReturned = everReturned
        self.homecomingAfterDays = homecomingAfterDays
    }
}
