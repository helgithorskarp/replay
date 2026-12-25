import Foundation
import QuartzCore
import ReplayCore
import simd

/// Everything the earth shows, and the one camera that looks at it.
///
/// The camera looks at a place, and that place is always in the middle of the
/// stage. Every move starts from how fast the camera is going already, so it can
/// be sent somewhere else at any moment without a jerk. Main thread only: the
/// view draws there and moves the camera once a frame.
@MainActor
final class GlobeModel {
    struct Cluster: Sendable {
        let latitude: Double
        let longitude: Double
        let weight: Double      // 0..1, days here against days at home
        var isHome = false
    }

    /// The clock the screen is drawn by. A test brings its own.
    var clock: () -> TimeInterval = CACurrentMediaTime

    // MARK: What is on it

    private(set) var landDots: [SIMD3<Float>] = []
    /// Where photographs were taken, the oldest first.
    private(set) var starPositions: [SIMD3<Float>] = []
    private(set) var clusters: [Cluster] = []
    /// How many of the photographs' lights are on, counted from the oldest.
    var starsShown = Int.max
    /// Goes up when any of it changed; the renderer compares.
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
    /// Reduce Motion: nothing moves by itself.
    var still = false

    func loadLandDots() {
        guard landDots.isEmpty,
              let url = Bundle.main.url(forResource: "GlobeDots", withExtension: "bin"),
              let data = try? Data(contentsOf: url),
              data.count % 8 == 0
        else { return }
        var dots: [SIMD3<Float>] = []
        dots.reserveCapacity(data.count / 8)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for offset in stride(from: 0, to: raw.count, by: 8) {
                let latitude = raw.loadUnaligned(fromByteOffset: offset, as: Float32.self)
                let longitude = raw.loadUnaligned(fromByteOffset: offset + 4, as: Float32.self)
                dots.append(Self.unit(
                    latitude: Double(latitude), longitude: Double(longitude)
                ))
            }
        }
        landDots = dots
        generation += 1
    }

    func show(_ survey: LibrarySurvey) {
        starPositions = survey.lights
        clusters = survey.places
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
        func seen(from middle: SIMD3<Float>) -> Float {
            lights.reduce(0) { $0 + $1.weight * max(0, simd_dot(middle, $1.at)) }
        }
        guard let best = lights.max(by: { seen(from: $0.at) < seen(from: $1.at) })?.at
        else { return nil }
        let sum = lights.reduce(SIMD3<Float>.zero) {
            simd_dot(best, $1.at) > 0.34 ? $0 + $1.at * $1.weight : $0
        }
        let middle = simd_length(sum) > 1e-4 ? simd_normalize(sum) : best
        return (
            // Nearer the equator than they are, or the earth is seen from its top.
            latitude: min(42, max(-38, Double(asin(middle.y)) * 180 / .pi * 0.6)),
            longitude: Double(atan2(middle.x, middle.z)) * 180 / .pi
        )
    }

    // MARK: Flights

    /// Flies straight to a place and holds still there.
    func fly(toLatitude latitude: Double, longitude: Double, duration: TimeInterval) {
        begin(
            to: SIMD4(latitude, longitude, Self.flightDistance, Self.flightLean),
            duration: duration, landsOnStation: true
        )
    }

    /// Straight back out, without turning. An earth that does not swing by itself
    /// is left with its lit side in front.
    func flyToOverview(duration: TimeInterval) {
        begin(
            to: SIMD4(
                side?.latitude ?? viewLatitude * 0.6,
                still ? side?.longitude ?? spinLongitude : spinLongitude,
                Self.overviewDistance, 0
            ),
            duration: duration, landsOnStation: false
        )
    }

    private func begin(
        to: SIMD4<Double>, duration: TimeInterval, landsOnStation: Bool
    ) {
        letGoAt = nil
        spinLongitude = Self.near(spinLongitude, to: to[Camera.longitude])
        let away = simd_length(SIMD2(
            to[Camera.latitude] - viewLatitude, to[Camera.longitude] - spinLongitude
        ))
        flight = Flight(
            from: camera, to: to, start: clock(),
            duration: max(duration, 0.01),
            lift: landsOnStation ? min(1.6, max(0, away - 45) / 60) : 0,
            landsOnStation: landsOnStation
        )
        phase = .flying
    }

    /// The same longitude, written so that the way to `other` is the short one.
    private static func near(_ longitude: Double, to other: Double) -> Double {
        other + (longitude - other).remainder(dividingBy: 360)
    }

    // MARK: A finger on it

    /// Not on the last flight, which ends in the first post.
    var isFree = true
    private(set) var isHeld = false
    private var letGoAt: TimeInterval?
    /// The tour waits this long after the last touch.
    static let patience: TimeInterval = 2
    /// Whether a finger is on the earth, or has only just let go of it.
    var isTurned: Bool {
        isHeld || letGoAt.map { clock() - $0 < Self.patience } ?? false
    }

    /// The ground follows the finger. `points` is how far it moved, on a stage
    /// this high.
    func turn(by points: CGSize, stageHeight: CGFloat) {
        guard isFree else { return }
        isHeld = true
        flight = nil
        phase = .touring
        letGoAt = nil
        camera.speed = .zero
        let degrees = degreesPerPoint(stageHeight: stageHeight)
        spinLongitude -= points.width * degrees / max(0.35, cos(viewLatitude * .pi / 180))
        viewLatitude = min(80, max(-80, viewLatitude + points.height * degrees))
    }

    /// It runs on a little from how fast it was going, in points a second.
    func letGo(at speed: CGSize, stageHeight: CGFloat) {
        guard isHeld else { return }
        isHeld = false
        letGoAt = clock()
        guard !still else { return }
        let degrees = degreesPerPoint(stageHeight: stageHeight)
        camera.speed[Camera.longitude] = min(220, max(-220,
            -speed.width * degrees / max(0.35, cos(viewLatitude * .pi / 180))
        ))
        camera.speed[Camera.latitude] = min(120, max(-120, speed.height * degrees))
    }

    private func degreesPerPoint(stageHeight: CGFloat) -> Double {
        let points = Double(stageHeight) / 2 / tan(Self.fieldOfView / 2) / max(0.4, distance - 1)
        return 180 / .pi / max(points, 1)
    }

    // MARK: A light that swells

    /// The light a photograph is about to open out of. Moved on by `advance`,
    /// so a stage at rest does not save it up.
    private(set) var flareIndex: Int = -1
    private(set) var flareAmount: Double = 0
    private var flareGrows = false

    func flare(nearLatitude latitude: Double, longitude: Double) {
        guard let index = clusterIndex(near: latitude, longitude: longitude) else { return }
        if flareIndex != index { flareAmount = 0 }
        flareIndex = index
        flareGrows = true
    }

    func extinguishFlare() { flareGrows = false }

    /// The place a photograph belongs to: a day out from the city is still that
    /// place from up here.
    func clusterIndex(near latitude: Double, longitude: Double) -> Int? {
        let here = Coordinate(latitude: latitude, longitude: longitude)
        let near = clusters.indices.map { index in
            (index, ReplayGeography.distanceKilometers(
                from: Coordinate(
                    latitude: clusters[index].latitude,
                    longitude: clusters[index].longitude
                ),
                to: here
            ))
        }.min { $0.1 < $1.1 }
        guard let near, near.1 <= 60 else { return nil }
        return near.0
    }

    // MARK: Two halves that become one

    private var joinsAt: TimeInterval?
    static let halvesHold = 0.25
    static let halvesClose = 0.65

    /// The earth as the icon, and then whole.
    func joinHalves() {
        halves = 1
        joinsAt = clock() + Self.halvesHold
    }

    // MARK: A frame

    /// The renderer calls this once for each frame it draws.
    func advance(to now: TimeInterval, dt: TimeInterval) {
        if let joinsAt {
            let t = max(0, now - joinsAt) * 2 * .pi / Self.halvesClose
            halves = (1 + t) * exp(-t)
            if halves < 0.001 { halves = 0; self.joinsAt = nil }
        }
        if flareIndex >= 0 {
            flareAmount = min(1, max(0, flareAmount + (flareGrows ? dt / 0.2 : -dt / 0.5)))
            if !flareGrows, flareAmount <= 0 { flareIndex = -1 }
        }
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
    }

    private func advanceFlight(to now: TimeInterval) {
        guard let flight else { return phase = .touring }
        let s = min((now - flight.start) / flight.duration, 1)
        guard s < 1 else {
            camera = Camera(at: flight.to)
            self.flight = nil
            phase = flight.landsOnStation ? .onStation : .touring
            return
        }
        // The smoothest way from one place, at the speed it is going, to a stop
        // at the other.
        let way = flight.to - flight.from.at, push = flight.from.speed * flight.duration
        let s2 = s * s, s3 = s2 * s, s4 = s3 * s
        let third = way * 10 - push * 6
        let fourth = push * 8 - way * 15
        let fifth = way * 6 - push * 3
        var at = push * s + third * s3
        at += fourth * s4 + fifth * (s4 * s)
        camera.at = flight.from.at + at
        var speed = push + third * (3 * s2)
        speed += fourth * (4 * s3) + fifth * (5 * s4)
        camera.speed = speed / flight.duration
        let wave = sin(.pi * s)
        camera.at[Camera.distance] += flight.lift * wave * wave
    }

    private func tour(dt: TimeInterval) {
        guard !still, !isHeld else { return }
        if isTurned {
            // Running on after a finger.
            camera.at += camera.speed * dt
            viewLatitude = min(80, max(-80, viewLatitude))
            camera.speed *= exp(-dt / 0.4)
            return
        }
        letGoAt = nil
        var to = SIMD4(viewLatitude, spinLongitude, Self.overviewDistance, 0)
        if let side {
            swung += dt
            to[Camera.latitude] = side.latitude
            to[Camera.longitude] = side.longitude
                + Self.swing * sin(swung * 2 * .pi / Self.swingSeconds)
        }
        // Drawn after it, never pulled past it.
        let pace = 1.3
        let off = camera.at - to
        let push = camera.speed + pace * off
        let left = exp(-pace * dt)
        camera.at = to + (off + push * dt) * left
        camera.speed = (push - pace * (off + push * dt)) * left
        if side == nil {
            camera.speed[Camera.longitude] = idleSpinDegreesPerSecond
            spinLongitude += idleSpinDegreesPerSecond * dt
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

    private static let fieldOfView = 32.0 * .pi / 180

    var modelView: simd_float4x4 {
        let spin = simd_float4x4(rotationY: Float(-spinLongitude * .pi / 180))
        let tilt = simd_float4x4(rotationX: Float((viewLatitude - lean) * .pi / 180))
        let dolly = simd_float4x4(translation: SIMD3<Float>(0, 0, Float(-distance)))
        return dolly * tilt * spin
    }

    /// Leaning back puts the place above the middle of the earth. The lens is
    /// moved up by as much, and the place stays in the middle of the picture.
    func projectionMatrix(aspect: Float) -> simd_float4x4 {
        var lens = simd_float4x4(
            perspectiveFovY: Float(Self.fieldOfView), aspect: aspect, near: 0.05, far: 40
        )
        let lean = lean * .pi / 180
        lens[2][1] = lens[1][1] * Float(sin(lean) / (distance - cos(lean)))
        return lens
    }
}
