import Foundation

/// WHAT A PLACE IS TO THIS PERSON — with no gazetteer, no network and no name.
///
/// Half of this owner's library carries a coordinate and not one of them ever
/// reached a caption. The coordinate travelled as far as a coarse grid-cell
/// string and was then used as a key into `namedPlaces`, a dictionary that is
/// `[:]` on every real device, so ten written place templates had never once
/// fired and 81% of his subheads were bare calendar.
///
/// The reflex fix is a name — a reverse geocoder or a bundled gazetteer. Both
/// were considered and both were declined for this pass. A geocoder is a
/// network call, and `ReplayCore` makes none; it also fails silently under
/// throttling, so the same roll would caption differently on two runs. A
/// gazetteer is offline and deterministic but carries a licence question, and
/// the best word it could give him is "Reykjavík" on 336 of his 569 geotagged
/// days — true, and boring, which is the defect restated.
///
/// So this says what a place IS TO HIM instead of what it is called. Cluster
/// the roll's own coordinates once and a post knows three things it has never
/// known: how many days of his whole life happened here, whether he ever came
/// back, and whether this is the place he is at most. None of that needs a
/// name, a network, or a byte of new data, and every one of them is a better
/// caption than a proper noun would be.
///
/// THE SHAPE IS THE GENERAL CASE, NOT HIS. Measured on his roll: 78 places
/// from 569 geotagged days, one holding 336 of them (59%), a second holding
/// 84, and a long tail of 55 places he visited exactly once. One dominant
/// pole, one secondary pole and a tail of one-offs is what a camera roll IS.
/// Nothing here is a distance from a named city or a hardcoded home: home is
/// DISCOVERED as the cluster holding the most days, and every band below is a
/// count of his own visits.
///
/// Pure, deterministic, offline, and a function of the asset records alone —
/// identical on the Mac harness and on the phone.
public struct PlaceIdentity: Sendable, Equatable {
    // MARK: - The four constants, and why each is what it is

    /// How close two DAY CENTROIDS have to be to be the same place.
    ///
    /// Membership is by distance and never by the existing 0.2° grid cell
    /// (`ReplayMath.placeKey`). That grid is anisotropic at high latitude and
    /// splits this owner's metro area in two: at 0.2° his top two cells hold
    /// 355 and 106 days, and at 1.5 km leader clustering the same days resolve
    /// cleanly as 336 and 84. A grid cell is fine for lens eligibility; it
    /// cannot answer "is this the same place".
    public static let clusterRadiusKilometres = 1.5

    /// How close a single FRAME has to be to a place's centre to be counted at
    /// it. Twice the clustering radius, because the clustering radius is about
    /// a day's centroid and an individual photograph legitimately sits a
    /// radius away from the middle of its own day.
    public static let membershipRadiusKilometres = 2 * clusterRadiusKilometres

    /// Days at one place further apart than this are different VISITS.
    ///
    /// Visits and not days are what "how many times have I been here" means. A
    /// five-day trip somewhere he never returned to is ONE visit, and counting
    /// its days would have the fifth morning captioned "the fifth time here".
    public static let visitBreakDays = 3

    /// Visits that make a place one of the regular ones. Below it a place is
    /// somewhere he has been a handful of times and the copy may say so
    /// outright; at or above it the only honest register is "the usual spot".
    public static let regularPlaceVisits = 8

    /// A run of away days this long, ending on a home day, is a homecoming.
    /// Two, because one night elsewhere is not a trip to come back from.
    public static let homecomingMinimumAwayDays = 2

    /// How soon after the last away day the home day has to land for the home
    /// day to be the FIRST day back. Without it a home photograph taken a
    /// fortnight after a trip would claim a homecoming that happened while he
    /// was not photographing anything.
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
    /// What "far from home" means ON THIS ROLL: the 75th percentile of the
    /// nonzero place-to-home distances, floored at 100 km. Zero when the
    /// roll has no home or never leaves it — the far register then never
    /// speaks, which is the honest answer. A fixed number here would be a
    /// bar measured from one particular house; a commuter who crosses a
    /// border daily must not read "far from home" over breakfast.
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

    /// One pass over the roll. O(days × places) haversine — 569 × 78 on this
    /// owner's library, which is nothing beside the per-asset work the same
    /// context already does.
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

        // A DAY is the unit, not a frame. Forty photographs of one afternoon
        // would otherwise elect the afternoon as home.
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

        // HOME IS DISCOVERED, NEVER TYPED IN. Most days wins; the earliest
        // first day and then the coordinate itself break ties, so two rolls
        // with the same shape elect the same home.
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
                    // An errand to a place he goes to constantly is not a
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
            // A percentile of one is not a standard: with fewer than five
            // away-places the "usual radius" is whatever the roll happens to
            // hold, and a student's single university town 150 km out read
            // as "nowhere near home" forty times. No distribution, no far
            // register — silence is the honest answer on a two-place roll.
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

    // MARK: - Asking

    /// What this post's frames say about where they were, or nil when the
    /// post may not make a place claim at all.
    ///
    /// Three refusals, and each one is a wrong caption that would otherwise
    /// have shipped:
    ///
    /// * no frame carries a coordinate — the roll simply does not know;
    /// * fewer than half the frames carry one — "one geotagged member does not
    ///   put the whole month there", which is the rule `placeName` already
    ///   obeys at the merge;
    /// * the frames disagree — a post spanning two places is about neither.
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

        // The day the post ANCHORS on, read off its earliest geotagged frame
        // so the ordinal below is asked about a day the place actually holds.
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

    /// THE CLAIM MUST BE TRUE AT THE SCALE OF THE NAME IT SHIPS UNDER.
    ///
    /// Visits are counted per 1.5 km cluster, and the subhead prints a
    /// gazetteer locality — two different scales, and the gap between them
    /// shipped three contradictions in one feed: "the only visit, ever ·
    /// Hafnarfjörður" while two other Hafnarfjörður posts sat in the same
    /// scroll (a lakeside walk, a night drive and a furniture showroom are
    /// three honest clusters, each visited once), and "first time at this
    /// one · Manchester City Centre" dated three days AFTER another post
    /// wearing the same name. Every cluster-scale count was true; every
    /// printed sentence was false, because the reader reads the claim at the
    /// scale of the word beside it.
    ///
    /// So when a post ships under a locality name, the visit facts are
    /// re-derived over the UNION of every place that resolves to that name:
    /// merged days, visit breaks recut over the merged run, ordinal re-asked.
    /// This is not merely a suppression — at the merged scale the registers
    /// come back TRUE: the 2020 Hafnarfjörður morning is genuinely "the
    /// first time here", and "we came back after this" is now a fact.
    ///
    /// Geometry stays cluster-scale (home, kilometres, far): those are facts
    /// about coordinates, not about the printed word.
    public func nameScaleFacts(
        replacing facts: PlaceFacts,
        for members: [AssetRecord],
        named name: String,
        localities: [String?],
        deviceTimeZone: TimeZone
    ) -> PlaceFacts {
        // The post's own cluster is always in the union, even when its
        // centre falls just outside the named polygon — the post IS the
        // evidence that the name covers it.
        guard let coordinate = members.compactMap(\.coordinate).first,
              let own = nearestPlace(to: coordinate)
        else { return facts }
        var dayIndices: Set<Int> = Set(places[own].dayIndices)
        for index in places.indices where index != own {
            guard localities[index] == name else { continue }
            dayIndices.formUnion(places[index].dayIndices)
        }
        let merged = dayIndices.sorted()
        guard merged.count > places[own].dayIndices.count else { return facts }
        // Visit breaks recut over the merged days, exactly as the builder
        // cuts them per cluster: a gap wider than `visitBreakDays` starts a
        // new visit.
        var visitStarts: [Int] = []
        var previous: Int?
        for day in merged {
            if let previous, day - previous <= Self.visitBreakDays {
                // same visit
            } else {
                visitStarts.append(day)
            }
            previous = day
        }
        let anchorDay = members
            .filter { $0.coordinate.map(ReplayGeography.isValid) == true }
            .compactMap {
                Self.localDayIndex(for: $0, deviceTimeZone: deviceTimeZone)
            }.min()
        var ordinal: Int?
        if let anchorDay, dayIndices.contains(anchorDay) {
            for (offset, start) in visitStarts.enumerated()
            where start <= anchorDay {
                ordinal = offset + 1
            }
        }
        var honest = facts
        honest.visitDays = merged.count
        honest.visitCount = visitStarts.count
        honest.visitOrdinal = ordinal
        honest.firstVisit = ordinal == 1
        honest.everReturned = visitStarts.count > 1
        return honest
    }

    /// Closure form, kept for callers that hold no per-pass locality table.
    public func nameScaleFacts(
        replacing facts: PlaceFacts,
        for members: [AssetRecord],
        named name: String,
        localityOf: (Coordinate) -> String?,
        deviceTimeZone: TimeZone
    ) -> PlaceFacts {
        nameScaleFacts(
            replacing: facts, for: members, named: name,
            localities: places.map { localityOf($0.centre) },
            deviceTimeZone: deviceTimeZone
        )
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

    /// Days since 1970-01-01 of the frame's own LOCAL date.
    ///
    /// The asset's capture zone with the device as fallback — the same
    /// convention day clustering and `labelDayCounts` use, so a place counting
    /// days counts the days the feed itself groups by. Every geotagged frame
    /// carries a coordinate-derived zone on both the phone and the harness, so
    /// this answer does not move when the Mac's clock is in a different
    /// hemisphere from his.
    ///
    /// A day INDEX and not a `yyyymmdd` key, because every question below is
    /// arithmetic on distances between days.
    static func localDayIndex(
        for asset: AssetRecord,
        deviceTimeZone: TimeZone
    ) -> Int? {
        let zone = ReplayMath.timeZone(for: asset, fallback: deviceTimeZone)
        let parts = ReplayMath.localComponents(
            asset.creationDate,
            timeZone: zone,
            components: [.year, .month, .day]
        )
        guard let year = parts.year,
              let month = parts.month,
              let day = parts.day
        else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        guard let date = calendar.date(
            from: DateComponents(year: year, month: month, day: day)
        ) else { return nil }
        return Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
    }
}

public extension CaptionInputs {
    /// ONE PLACE FOR ONE FACT. Every pass that re-cuts a post has to be able
    /// to set or drop the whole relation in one move, and a relation half
    /// applied is how "the fourth of july, documented" reached a photograph
    /// taken on the nineteenth of August.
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

    // `adoptPlaceRelation(from:)` lived here and retired 0821 with its only
    // caller. It existed so the App could re-caption a queued post from the
    // freshest CANDIDATE sheet while taking the place relation off the
    // SHIPPED one — the candidates describe the cut that went into ranking,
    // and a relation ranking has since re-derived or refused is still
    // standing on that copy. The App no longer re-captions anything: a
    // caption is decided at the mint from the post's own sheet, so there are
    // no two sheets left to reconcile.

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

    /// Whether a place claim is available at all. `placeVisitCount` is the
    /// field every branch reads first, so it is the one that answers.
    var hasPlaceRelation: Bool { placeVisitCount != nil }

    /// The whole relation as one comparable value, so a merge can ask whether
    /// its contributors were all saying the same thing in one line.
    var placeRelationKey: String {
        guard let placeVisitCount else { return "" }
        return [
            String(placeVisitDays ?? -1),
            String(placeVisitCount),
            String(placeVisitOrdinal ?? -1),
            placeIsHome ? "home" : "away",
            String(placeHomecomingAfterDays ?? -1)
        ].joined(separator: "/")
    }
}

/// The place relation a single post is entitled to speak about.
public struct PlaceFacts: Sendable, Equatable {
    /// Distinct days of the WHOLE roll spent at this place.
    public var visitDays: Int
    /// Distinct visits — runs of days close enough together to be one going.
    public var visitCount: Int
    /// Which visit this post sits in, 1-based. `nil` when the post's anchor
    /// day is not one the place holds.
    public var visitOrdinal: Int?
    /// This is the place he is at most.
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
