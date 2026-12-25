import Foundation
import QuartzCore
import simd
import ReplayCore

/// Everything the earth shows. Plain class, main-thread only — the
/// MTKView draws on the main run loop, so there is no second thread to
/// defend against.
@MainActor
final class GlobeModel {
    struct Cluster: Sendable {
        let latitude: Double
        let longitude: Double
        let weight: Double      // 0..1, days here against days at home
        var isHome = false
    }

    // MARK: The data on the sphere

    private(set) var landDots: [SIMD3<Float>] = []
    private(set) var starPositions: [SIMD3<Float>] = []
    private(set) var starIDs: [String] = []
    private(set) var starLit: [Bool] = []
    private(set) var clusters: [Cluster] = []

    /// Bumped whenever a buffer needs rebuilding; the renderer compares.
    private(set) var generation = 0

    // MARK: The camera

    /// The camera is always in exactly one of three states, and the state alone
    /// decides what may move. The idle spin must stop for the whole time the camera
    /// holds a place, or the place slides out from under its flare.
    enum Phase {
        /// Overview. The earth turns; nothing is selected.
        case touring
        /// En route, in or out. The tween owns the camera; no spin.
        case flying
        /// Held still on a place: nothing moves the camera until it departs.
        case onStation
    }
    private(set) var phase: Phase = .touring

    /// Where the camera is looking, in degrees, and how far out it sits
    /// in globe radii.
    var viewLatitude: Double = 24
    var spinLongitude: Double = -30
    var distance: Double = 6.6
    /// A full turn takes a minute and a half.
    var idleSpinDegreesPerSecond: Double = 4
    var still = false

    /// The place the camera is holding while on station.
    private(set) var stationLatitude: Double = 0
    private(set) var stationLongitude: Double = 0

    /// Flights: eased tweens the renderer advances each frame.
    private struct Flight {
        let fromLat, fromLon, fromDist: Double
        let toLat, toLon, toDist: Double
        let start: TimeInterval
        let duration: TimeInterval
        let landsOnStation: Bool
    }
    private var flight: Flight?
    var flying: Bool { phase == .flying }

    /// The flare on the place a story was just found at. Advanced by dt in
    /// `advance`, never by wall clock — a paused view must freeze it, not
    /// bank it up to release as a snap when the photograph clears.
    private(set) var flareIndex: Int = -1
    private(set) var flareAmount: Double = 0
    private var flareDirectionUp = true

    /// Whole-globe fade for the cold open.
    var globeAlpha: Double = 0
    /// How far the two halves of the earth stand apart: 0 is whole, 1 is the
    /// icon, the left half a sixth of the width too low and the right one a
    /// sixth too high.
    var halves: Double = 0
    /// How many of the photographs' lights are on, counted from the oldest.
    var starsShown = Int.max

    // MARK: Loading the earth

    static let overviewDistance = 6.6
    static let flightDistance = 2.2

    func loadLandDots() {
        guard landDots.isEmpty,
              let url = Bundle.main.url(forResource: "GlobeDots", withExtension: "bin"),
              let data = try? Data(contentsOf: url),
              data.count % 8 == 0
        else { return }
        var dots: [SIMD3<Float>] = []
        dots.reserveCapacity(data.count / 8)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            // loadUnaligned: Data makes no alignment promise, and binding
            // misaligned memory is undefined behavior even when it works.
            var offset = 0
            while offset + 8 <= raw.count {
                let lat = raw.loadUnaligned(fromByteOffset: offset, as: Float32.self)
                let lon = raw.loadUnaligned(fromByteOffset: offset + 4, as: Float32.self)
                dots.append(Self.unit(latitude: Double(lat), longitude: Double(lon)))
                offset += 8
            }
        }
        landDots = dots
        generation += 1
    }

    /// The photographs and the places, from the records alone. Capped like the sky's
    /// stars, with an even sample that keeps the shape.
    func updateStars(records: [AssetRecord]) {
        let located = records.filter {
            $0.coordinate.map(ReplayGeography.isValid) == true
        }
        if located.isEmpty { clusters = [] }
        let step = max(1, located.count / 3600)
        var positions: [SIMD3<Float>] = []
        var ids: [String] = []
        var index = 0
        while index < located.count {
            let record = located[index]
            if let c = record.coordinate {
                positions.append(Self.unit(latitude: c.latitude, longitude: c.longitude))
                ids.append(record.stableID)
            }
            index += step
        }
        starPositions = positions
        starIDs = ids
        starLit = Array(repeating: false, count: ids.count)

        let identity = PlaceIdentity.build(assets: records, deviceTimeZone: .current)
        if identity.isEmpty {
            clusters = []
        } else {
            // `PlaceIdentity`'s 1.5 km cells are too fine for the globe: at
            // overview one screen point covers about 50 km, so a city's cells
            // would add up to a clipped white disc. Merge to screen scale first,
            // then weight. The merged place sits on its heaviest member, never an
            // averaged midpoint, which can fall in the sea.
            var merged: [(lat: Double, lon: Double, days: Int,
                          anchorDays: Int, home: Bool)] = []
            for (offset, place) in identity.places.enumerated() {
                let home = identity.homeIndex == offset
                var joined = false
                for index in merged.indices {
                    let d = ReplayGeography.distanceKilometers(
                        from: Coordinate(latitude: merged[index].lat,
                                         longitude: merged[index].lon),
                        to: place.centre
                    )
                    if d <= 50 {
                        merged[index].days += place.dayCount
                        if place.dayCount > merged[index].anchorDays {
                            merged[index].lat = place.centre.latitude
                            merged[index].lon = place.centre.longitude
                            merged[index].anchorDays = place.dayCount
                        }
                        merged[index].home = merged[index].home || home
                        joined = true
                        break
                    }
                }
                if !joined {
                    merged.append((place.centre.latitude, place.centre.longitude,
                                   place.dayCount, place.dayCount, home))
                }
            }
            // Every place stays in the list, so a story from a one-off visit still
            // gets its flight. Only the drawn glows are capped, in the renderer.
            merged.sort { $0.days > $1.days }
            let maxDays = merged.map(\.days).max() ?? 1
            clusters = merged.map { place in
                Cluster(
                    latitude: place.lat,
                    longitude: place.lon,
                    weight: pow(Double(place.days) / Double(max(maxDays, 1)), 0.45),
                    isHome: place.home
                )
            }
        }
        generation += 1
    }

    func show(_ survey: LibrarySurvey) {
        starPositions = survey.lights
        starIDs = []
        starLit = []
        clusters = survey.places
        generation += 1
    }

    /// The reader's own part of the world: the phone knows its time zone.
    func faceTheReader(zone: TimeZone = .current, now: Date = .now) {
        let summer = zone.isDaylightSavingTime(for: now) ? zone.daylightSavingTimeOffset(for: now) : 0
        viewLatitude = 24
        spinLongitude = (Double(zone.secondsFromGMT(for: now)) - summer) / 240
        side = nil
    }

    /// Where the lights are: the camera swings over that side.
    private(set) var side: (latitude: Double, longitude: Double)?
    private var swung = 0.0

    func faceTheLights(atOnce: Bool = false) {
        let sum = clusters.reduce(SIMD3<Float>.zero) {
            $0 + Self.unit(latitude: $1.latitude, longitude: $1.longitude) * Float($1.weight)
        }
        guard simd_length(sum) > 1e-4 else { return }
        let middle = simd_normalize(sum)
        side = (
            min(42, max(-38, Double(asin(middle.y)) * 180 / .pi * 0.6)),
            Double(atan2(middle.x, middle.z)) * 180 / .pi
        )
        if atOnce, let side { (viewLatitude, spinLongitude) = side }
    }

    /// As on the sky, a star is bright only after Vision has looked at its
    /// photograph.
    func updateLit(signals: [String: VisionSignals]) {
        var changed = false
        for index in starIDs.indices {
            let lit = signals[starIDs[index]] != nil
            if starLit[index] != lit {
                starLit[index] = lit
                changed = true
            }
        }
        if changed { generation += 1 }
    }

    // MARK: Flights

    /// Fly to a place and hold there. On arrival the phase is
    /// `.onStation`: the camera locks to exactly this coordinate and
    /// nothing moves it until `flyToOverview` or a new flight.
    func fly(toLatitude lat: Double, longitude lon: Double, duration: TimeInterval) {
        stationLatitude = lat
        stationLongitude = lon
        beginFlight(
            toLat: lat, toLon: lon, toDist: Self.flightDistance,
            duration: duration, landsOnStation: true
        )
    }

    /// Pull straight back out to the tour. No sideways component: the
    /// longitude target is wherever the camera already is.
    func flyToOverview(duration: TimeInterval) {
        beginFlight(
            toLat: 24, toLon: normalizedSpinLongitude(),
            toDist: Self.overviewDistance,
            duration: duration, landsOnStation: false
        )
    }

    /// Reduce Motion's cuts — same state transitions, no tween.
    func cut(toLatitude lat: Double, longitude lon: Double) {
        stationLatitude = lat
        stationLongitude = lon
        viewLatitude = lat
        spinLongitude = lon
        distance = Self.flightDistance
        flight = nil
        phase = .onStation
    }

    func cutToOverview(advancingBy degrees: Double = 0) {
        viewLatitude = 24
        spinLongitude += degrees
        distance = Self.overviewDistance
        flight = nil
        phase = .touring
    }

    private func beginFlight(
        toLat: Double, toLon: Double, toDist: Double,
        duration: TimeInterval, landsOnStation: Bool
    ) {
        let now = CACurrentMediaTime()
        // Fly the short way round: unwind the accumulated spin first.
        let from = normalizedSpinLongitude()
        var to = toLon
        if to - from > 180 { to -= 360 }
        if from - to > 180 { to += 360 }
        spinLongitude = from
        flight = Flight(
            fromLat: viewLatitude, fromLon: from, fromDist: distance,
            toLat: toLat, toLon: to, toDist: toDist,
            start: now, duration: max(duration, 0.01),
            landsOnStation: landsOnStation
        )
        phase = .flying
    }

    private func normalizedSpinLongitude() -> Double {
        var lon = spinLongitude.truncatingRemainder(dividingBy: 360)
        if lon > 180 { lon -= 360 }
        if lon < -180 { lon += 360 }
        return lon
    }

    /// Light the place nearest a coordinate. Resolved against the live
    /// glow list at the moment of the flare — an index held across an
    /// `updateStars` would point at whatever now sits in that slot.
    func flare(nearLatitude lat: Double, longitude lon: Double) {
        guard let index = clusterIndex(near: lat, longitude: lon) else { return }
        if flareIndex != index { flareAmount = 0 }
        flareIndex = index
        flareDirectionUp = true
    }

    func extinguishFlare() {
        flareDirectionUp = false
    }

    /// The place nearest a coordinate, within membership range. 60 km —
    /// globe-grade, matching the merge above: a day out from the city is
    /// still that place from orbit, and a story that wandered a valley
    /// still deserves its flight.
    func clusterIndex(near latitude: Double, longitude: Double) -> Int? {
        var best: Int?
        var bestDistance = Double.infinity
        for index in clusters.indices {
            let d = ReplayGeography.distanceKilometers(
                from: Coordinate(latitude: clusters[index].latitude,
                                 longitude: clusters[index].longitude),
                to: Coordinate(latitude: latitude, longitude: longitude)
            )
            if d < bestDistance {
                bestDistance = d
                best = index
            }
        }
        guard bestDistance <= 60 else { return nil }
        return best
    }

    // MARK: Per-frame advance (renderer calls this once per draw)

    func advance(to now: TimeInterval, dt: TimeInterval) {
        switch phase {
        case .flying:
            if let f = flight {
                let t = min((now - f.start) / f.duration, 1)
                // easeInOutCubic — the flight leans out of the spin and
                // brakes into the place.
                let e = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
                viewLatitude = f.fromLat + (f.toLat - f.fromLat) * e
                spinLongitude = f.fromLon + (f.toLon - f.fromLon) * e
                distance = f.fromDist + (f.toDist - f.fromDist) * e
                if t >= 1 {
                    flight = nil
                    if f.landsOnStation {
                        // Land exactly on the place and hold, or the flare would sit
                        // over the wrong ground.
                        viewLatitude = f.toLat
                        spinLongitude = f.toLon
                        distance = f.toDist
                        phase = .onStation
                    } else {
                        phase = .touring
                    }
                }
            } else {
                phase = .touring
            }
        case .touring:
            if !still, let side {
                swung += dt
                spinLongitude = side.longitude + 30 * sin(swung * 2 * .pi / 18)
            } else if !still {
                spinLongitude += idleSpinDegreesPerSecond * dt
            }
        case .onStation:
            // Locked. The earth waits with the camera.
            break
        }

        if flareIndex >= 0 {
            let step = dt / 0.55
            if flareDirectionUp {
                flareAmount = min(flareAmount + step, 1)
            } else {
                flareAmount = max(flareAmount - step, 0)
                if flareAmount <= 0 { flareIndex = -1 }
            }
        }
    }

    // MARK: Geometry

    nonisolated static func unit(latitude: Double, longitude: Double) -> SIMD3<Float> {
        let la = latitude * .pi / 180
        let lo = longitude * .pi / 180
        return SIMD3<Float>(
            Float(cos(la) * sin(lo)),
            Float(sin(la)),
            Float(cos(la) * cos(lo))
        )
    }

    var modelView: simd_float4x4 {
        let spin = simd_float4x4(rotationY: Float(-spinLongitude * .pi / 180))
        let tilt = simd_float4x4(rotationX: Float(viewLatitude * .pi / 180))
        let dolly = simd_float4x4(translation: SIMD3<Float>(0, 0, Float(-distance)))
        return dolly * tilt * spin
    }

    func projectionMatrix(aspect: Float) -> simd_float4x4 {
        simd_float4x4(perspectiveFovY: 32 * .pi / 180, aspect: aspect,
                      near: 0.05, far: 40)
    }

}

// MARK: - Renderer
