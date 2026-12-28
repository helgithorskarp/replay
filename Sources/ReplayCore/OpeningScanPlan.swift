import Foundation

/// Which photographs a first open looks at, and in what order.
///
/// Looking at a photograph costs tens of milliseconds and a library can hold
/// tens of thousands, so the first feed is built from a few hundred, chosen
/// from metadata alone (when, where, kind, size, favourite), never pixels.
///
/// The unit is the occasion, because a post needs its neighbours: the plan
/// takes occasions whole, best first, a couple of dozen frames of each.
public enum OpeningScanPlan {
    /// A longer pause than this starts a new occasion.
    static let occasionPause: TimeInterval = 4 * 3_600
    /// So does turning up this far away, once the camera has rested a while.
    static let occasionJumpKilometers = 30.0
    static let occasionJumpPause: TimeInterval = 20 * 60
    /// Frames closer together than this are one shot taken several times.
    static let burstPause: TimeInterval = 8
    /// Enough frames for a story and its alternates. The rest of a big day is
    /// looked at after the feed has opened.
    public static let framesPerOccasion = 24
    /// Enough to tell a good day from a dull one, and for a post of it. While
    /// somebody waits, twice as many days are worth more than twice as much of
    /// each.
    public static let framesAtFirst = 12

    /// The first `limit` photographs worth looking at, as whole occasions, so
    /// the result may run over by part of one occasion. A roll no larger than
    /// `limit` comes back complete.
    public static func order(
        assets: [AssetRecord],
        limit: Int,
        framesPerOccasion: Int = OpeningScanPlan.framesPerOccasion
    ) -> [String] {
        guard limit > 0, framesPerOccasion > 0, !assets.isEmpty else { return [] }
        let roll = Roll(assets)
        var ranked: [Ranked] = []
        for (offset, occasion) in roll.occasions.enumerated() {
            ranked.append(Ranked(offset: offset, score: roll.score(occasion), assets: occasion))
        }
        ranked.sort {
            $0.score == $1.score ? $0.offset < $1.offset : $0.score > $1.score
        }

        var ids: [String] = []
        var held: [[AssetRecord]] = []
        var takenByHalfYear: [Int: Int] = [:]
        func hasRoom() -> Bool { ids.count < limit }
        func take(_ assets: [AssetRecord]) { ids += assets.map(\.stableID) }
        while hasRoom(), !ranked.isEmpty {
            // Each occasion already taken from the same half-year makes the next from it
            // worth less, so the posts span years. The window keeps this linear.
            var best = 0
            var bestValue = -1.0
            for index in 0..<min(ranked.count, 400) {
                let taken = takenByHalfYear[halfYear(ranked[index].assets[0]), default: 0]
                let value = ranked[index].score * pow(0.85, Double(taken))
                if value > bestValue {
                    best = index
                    bestValue = value
                }
            }
            let occasion = ranked.remove(at: best).assets
            takenByHalfYear[halfYear(occasion[0]), default: 0] += 1
            let chosen = spread(occasion, count: framesPerOccasion)
            take(chosen)
            let chosenIDs = Set(chosen.map(\.stableID))
            held.append(occasion.filter { !chosenIDs.contains($0.stableID) })
        }
        // Every occasion has been opened and there is still room, which is
        // what a small roll looks like: finish the days that were cut short,
        // then whatever did not look like it came from a camera.
        for rest in held where hasRoom() { take(rest) }
        if hasRoom() { take(roll.doubtful) }
        return ids
    }

    /// What was not looked at yet of the days that `ids` were taken on, up to
    /// `framesPerOccasion` of each.
    ///
    /// The first arrangement knows which days the feed is going to open with,
    /// and a better take of the same moment may be among what was left out.
    public static func rest(
        ofDaysWith ids: [String],
        assets: [AssetRecord],
        looked: Set<String>,
        framesPerOccasion: Int = OpeningScanPlan.framesPerOccasion
    ) -> [String] {
        guard !ids.isEmpty else { return [] }
        let roll = Roll(assets)
        var dayOf: [String: Int] = [:]
        for (day, occasion) in roll.occasions.enumerated() {
            for asset in occasion { dayOf[asset.stableID] = day }
        }
        var asked: Set<Int> = []
        return ids.compactMap { dayOf[$0] }.filter { asked.insert($0).inserted }
            .flatMap { day -> [String] in
                let occasion = roll.occasions[day]
                let known = occasion.count { looked.contains($0.stableID) }
                return spread(
                    occasion.filter { !looked.contains($0.stableID) },
                    count: max(0, framesPerOccasion - known)
                ).map(\.stableID)
            }
    }

    private struct Ranked {
        let offset: Int
        let score: Double
        let assets: [AssetRecord]
    }

    /// Two to a year is as fine as "spread over the years" needs to be.
    private static func halfYear(_ asset: AssetRecord) -> Int {
        Int((asset.creationDate.timeIntervalSince1970 / (365.25 * 43_200)).rounded(.down))
    }

    /// `count` frames that keep the shape of the day: one of every burst
    /// before a second of any, spaced evenly from the first shot to the last,
    /// and never dropping a favourite.
    static func spread(_ occasion: [AssetRecord], count: Int) -> [AssetRecord] {
        guard occasion.count > count else { return occasion }
        var bursts: [[AssetRecord]] = []
        for asset in occasion {
            if let last = bursts.last?.last,
               asset.creationDate.timeIntervalSince(last.creationDate) <= burstPause {
                bursts[bursts.count - 1].append(asset)
            } else {
                bursts.append([asset])
            }
        }
        // The best of a burst, as far as anything but pixels can say.
        bursts = bursts.map { burst in
            burst.enumerated().sorted { left, right in
                let (a, b) = (left.element, right.element)
                if a.isFavorite != b.isFavorite { return a.isFavorite }
                let (aIsClip, bIsClip) = (a.mediaType == .video, b.mediaType == .video)
                if aIsClip != bIsClip { return bIsClip }
                let (aSide, bSide) = (longSide(a), longSide(b))
                return aSide == bSide ? left.offset < right.offset : aSide > bSide
            }.map(\.element)
        }
        let first = bursts.map { $0[0] }
        if first.count >= count {
            var chosen = (0..<count).map { first[$0 * first.count / count] }
            let chosenIDs = Set(chosen.map(\.stableID))
            chosen += first.filter {
                $0.isFavorite && !chosenIDs.contains($0.stableID)
            }.prefix(count / 6)
            return chosen
        }
        var chosen = first
        var depth = 1
        while chosen.count < count, bursts.contains(where: { $0.count > depth }) {
            for burst in bursts where burst.count > depth && chosen.count < count {
                chosen.append(burst[depth])
            }
            depth += 1
        }
        return chosen
    }

    private static func longSide(_ asset: AssetRecord) -> Int {
        max(asset.pixelWidth, asset.pixelHeight)
    }

    /// What has to be known about the whole library before one day can be judged.
    private struct Roll {
        /// Days the library was at each place, on a grid of about a kilometre.
        private var daysAtPlace: [Place: Int] = [:]
        private var mostDaysAtOnePlace = 1
        private var cameraSizes: Set<Size> = []
        private(set) var occasions: [[AssetRecord]] = []
        /// Screenshots, recordings and saved pictures. They are looked at like
        /// everything else, only not first.
        private(set) var doubtful: [AssetRecord] = []
        /// Of a page's size and no part of an album.
        private let offAPage: Set<String>

        struct Place: Hashable { var x: Int; var y: Int }
        struct Size: Hashable { var long: Int; var short: Int }

        init(_ assets: [AssetRecord]) {
            offAPage = PageSizes.doubtful(among: assets)
            var days: [Place: Set<Int>] = [:]
            var sizes: [Size: Int] = [:]
            let photographed = assets.count { $0.coordinate != nil || $0.mediaType == .livePhoto }
            // With location off, or pictures brought from another phone, little proves a
            // camera; then the sizes this library is full of are the best guide.
            let knowsItsCameras = photographed * 20 >= assets.count
            for asset in assets {
                if let coordinate = asset.coordinate {
                    days[Self.place(coordinate), default: []].insert(
                        Int((asset.creationDate.timeIntervalSince1970 / 86_400).rounded(.down))
                    )
                } else if knowsItsCameras || isFromAScreen(asset) {
                    continue
                }
                sizes[Self.size(asset), default: 0] += 1
            }
            daysAtPlace = days.mapValues(\.count)
            mostDaysAtOnePlace = daysAtPlace.values.max() ?? 1
            let repeats = max(3, Int((Double(assets.count) * 0.002).rounded(.up)))
            cameraSizes = Set(sizes.filter { $0.value >= repeats }.keys)

            var pool: [AssetRecord] = []
            for asset in assets.sorted(by: {
                $0.creationDate == $1.creationDate
                    ? $0.stableID < $1.stableID : $0.creationDate < $1.creationDate
            }) {
                if cameraLikeness(asset) > 0 { pool.append(asset) } else { doubtful.append(asset) }
            }
            var current: [AssetRecord] = []
            var lastPlace: Coordinate?
            for asset in pool {
                if let previous = current.last {
                    let pause = asset.creationDate.timeIntervalSince(previous.creationDate)
                    var jump = 0.0
                    if let lastPlace, let place = asset.coordinate {
                        jump = ReplayMath.haversineKilometers(lastPlace, place)
                    }
                    if pause > occasionPause
                        || (pause > occasionJumpPause && jump > occasionJumpKilometers) {
                        occasions.append(current)
                        current = []
                        lastPlace = nil
                    }
                }
                current.append(asset)
                lastPlace = asset.coordinate ?? lastPlace
            }
            if !current.isEmpty { occasions.append(current) }
        }

        /// How sure the metadata is that a camera in somebody's hand made
        /// this. A place or a Live Photo settles it; failing that, a size this
        /// library keeps producing with a place is probably the same phone.
        func cameraLikeness(_ asset: AssetRecord) -> Double {
            if isFromAScreen(asset) { return 0 }
            if asset.coordinate != nil || asset.mediaType == .livePhoto { return 1 }
            return cameraSizes.contains(Self.size(asset)) ? 0.7 : 0.25
        }

        private func isFromAScreen(_ asset: AssetRecord) -> Bool {
            asset.isScreenshot
                || PageSizes.isOne(asset) && offAPage.contains(asset.stableID)
                || !asset.sourceHints.isDisjoint(with: [.screenRecording, .savedFromWeb])
        }

        /// What an occasion promises: how many different things happened in
        /// it, whether they were photographed rather than saved, whether the
        /// roll is rarely there, and whether its owner marked any of it.
        func score(_ occasion: [AssetRecord]) -> Double {
            let camera = occasion.reduce(0) { $0 + cameraLikeness($1) }
            let share = camera / Double(occasion.count)
            // Too little for a story. Still worth more than nothing, so that a
            // roll made of single pictures is read in a sensible order.
            guard camera >= 3 else { return share * camera / 1_000 }
            let shots = moments(occasion, pause: 20)
            let scenes = moments(occasion, pause: 300)
            let places = occasion.compactMap(\.coordinate)
            var rarity = 0.0
            if !places.isEmpty {
                let days = places.reduce(0) { $0 + daysAtPlace[Self.place($1), default: 1] }
                rarity = 1 - log1p(Double(days) / Double(places.count))
                    / log1p(Double(mostDaysAtOnePlace))
            }
            let favourites = occasion.count(where: \.isFavorite)
            return share * (
                log1p(Double(min(shots, 40))) / log(41)
                    + 0.5 * log1p(Double(min(scenes, 12))) / log(13)
                    + 0.8 * rarity
                    + 0.4 * min(1, Double(favourites) / 2)
            )
        }

        private func moments(_ occasion: [AssetRecord], pause: TimeInterval) -> Int {
            zip(occasion, occasion.dropFirst()).reduce(1) { count, pair in
                pair.1.creationDate.timeIntervalSince(pair.0.creationDate) > pause
                    ? count + 1 : count
            }
        }

        private static func size(_ asset: AssetRecord) -> Size {
            Size(
                long: max(asset.pixelWidth, asset.pixelHeight),
                short: min(asset.pixelWidth, asset.pixelHeight)
            )
        }

        private static func place(_ coordinate: Coordinate) -> Place {
            Place(
                x: Int((coordinate.longitude * cos(coordinate.latitude * .pi / 180) * 100).rounded()),
                y: Int((coordinate.latitude * 100).rounded())
            )
        }
    }
}
