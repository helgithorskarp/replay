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
    /// Somewhere the reader has photographs from, about the size of a city.
    struct Cluster: Sendable {
        let latitude: Double
        let longitude: Double
        let weight: Double      // 0..1, days here against days at home
    }

    /// The clock the screen is drawn by. A test brings its own.
    var clock: () -> TimeInterval = CACurrentMediaTime

    // MARK: What is on it

    /// Where photographs were taken, the oldest first.
    private(set) var starPositions: [SIMD3<Float>] = []
    private(set) var clusters: [Cluster] = []
    /// How many of the photographs' lights are on, counted from the oldest.
    var starsShown = Int.max
    /// Goes up when any of it changed; the renderer compares.
    private(set) var generation = 0

    /// The whole earth's own fade.
    var globeAlpha: Double = 0
    /// How far the two halves of the earth stand apart: 0 is whole, 1 is the
    /// icon, the left half a sixth of the width too low and the right one a
    /// sixth too high.
    var halves: Double = 0
    /// The lights have been drawn, and whatever covers the earth may leave.
    var isLit = false
    /// Reduce Motion: nothing moves by itself.
    var still = false

    /// The lights of these photographs, if somebody has sorted them already.
    private(set) var sorted: GlobeLights?

    func show(_ survey: LibrarySurvey, sorted: GlobeLights? = nil) {
        self.sorted = sorted
        starPositions = survey.lights
        clusters = survey.places
        generation += 1
    }

    /// Dark, still and free to turn, as before anybody's photographs stood on it.
    func beginAgain() {
        starsShown = 0
        isFree = true
        flareIndex = -1
        flareAmount = 0
        flareGrows = false
    }

    // MARK: The camera

    enum Phase {
        /// The whole earth, turning slowly or swinging over its lit side.
        case touring
        /// On the way to a place, or back out.
        case flying
        /// Held still over a place, whose light is in the middle.
        case onStation
    }
    private(set) var phase: Phase = .touring

    /// What the camera looks at, in degrees, from how far away, in radii of the
    /// earth, and by how many degrees it leans back from straight above. Leaning
    /// puts the curve of the earth into the picture behind the place.
    private struct Camera {
        static let latitude = 0, longitude = 1, distance = 2, lean = 3
        var at: SIMD4<Double>
        /// The same per second.
        var speed = SIMD4<Double>.zero
    }
    private var camera = Camera(at: SIMD4(20, 0, overviewDistance, 0))

    static let overviewDistance = 6.6
    static let flightDistance = 3.1
    static let flightLean = 24.0

    var viewLatitude: Double {
        get { camera.at[Camera.latitude] }
        set { camera.at[Camera.latitude] = newValue }
    }
    var spinLongitude: Double {
        get { camera.at[Camera.longitude] }
        set { camera.at[Camera.longitude] = newValue }
    }
    var distance: Double {
        get { camera.at[Camera.distance] }
        set { camera.at[Camera.distance] = newValue }
    }
    var lean: Double { camera.at[Camera.lean] }

    /// A full turn takes a minute and a half.
    var idleSpinDegreesPerSecond: Double = 4
    /// Where the lights are, once that is known: the camera then swings over
    /// that side and never shows the other.
    private(set) var side: (latitude: Double, longitude: Double)?
    private var swung = 0.0
    private static let swing = 30.0
    /// Seconds for there and back.
    private static let swingSeconds = 18.0

    private struct Flight {
        let from: Camera
        let to: SIMD4<Double>
        let start: TimeInterval
        let duration: TimeInterval
        /// How far it backs off on the way, in radii. Only for the longest.
        let lift: Double
        let landsOnStation: Bool
    }
    private var flight: Flight?
    /// Whether every frame of the screen is worth drawing.
    var flying: Bool { phase == .flying || isTurned }

    /// The reader's own part of the world, which needs no permission: the phone
    /// knows its time zone, and summer time says which half of the year it is.
    func faceTheReader(zone: TimeZone = .current, now: Date = .now) {
        let isSummerTime = zone.isDaylightSavingTime(for: now)
        let standard = Double(zone.secondsFromGMT(for: now))
            - (isSummerTime ? zone.daylightSavingTimeOffset(for: now) : 0)
        let january = DateComponents(
            calendar: Calendar(identifier: .gregorian), timeZone: zone,
            year: 2025, month: 1, day: 15
        ).date ?? now
        let isSouthern = zone.isDaylightSavingTime(for: january)
        camera = Camera(at: SIMD4(
            isSouthern ? -20 : 20, standard / 240, Self.overviewDistance, 0
        ))
        side = nil
        phase = .touring
        flight = nil
    }

    /// Swings over the side of the earth the photographs are on.
    func faceTheLights(atOnce: Bool = false) {
        guard let middle = Self.litSide(of: clusters) else { return }
        side = middle
        swung = 0
        spinLongitude = Self.near(spinLongitude, to: middle.longitude)
        if atOnce {
            camera = Camera(at: SIMD4(
                middle.latitude, middle.longitude, Self.overviewDistance, 0
            ))
            phase = .touring
            flight = nil
        }
    }

    /// Whether it is about one photograph: the earth stays where a finger has left
    /// it, and the other lights step back.
    private(set) var stays = false

    /// Out from over a photograph, while a finger turns the earth.
    private var isDrawingBack: Bool { stays && flight?.landsOnStation == false }

    /// The earth close by behind one photograph, this place in the middle. It moves
    /// when it is told to or turned, and never by itself.
    func stand(overLatitude latitude: Double, longitude: Double) {
        side = (latitude, longitude)
        stays = true
        camera = Camera(at: SIMD4(
            latitude, longitude, Self.flightDistance, Self.flightLean
        ))
        phase = .onStation
        flight = nil
    }

    /// The middle of the places on the half of the earth where most of the days
    /// were spent. Somebody with two lives on two sides sees one of them, and
    /// never the sea between.
    static func litSide(of places: [Cluster]) -> (latitude: Double, longitude: Double)? {
        let lights = places.prefix(200).map {
            (at: GlobePainter.place(latitude: $0.latitude, longitude: $0.longitude), weight: Float($0.weight))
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

    /// Out to the whole earth, turned no further than it takes to have no light in
    /// the middle, and still: a photograph without a place opens there.
    ///
    /// - Returns: how long it takes, which is a moment when it stands there already.
    func flyToTheDark(duration: TimeInterval) -> TimeInterval {
        let spot = darkSpot()
        let isThere = distance > Self.overviewDistance - 0.5
            && abs(spot.latitude - viewLatitude) < 1 && abs(spot.longitude - spinLongitude) < 1
        let seconds = isThere ? min(0.3, duration) : duration
        begin(
            to: SIMD4(spot.latitude, spot.longitude, Self.overviewDistance, 0),
            duration: seconds, landsOnStation: true, backsOff: false
        )
        return seconds
    }

    /// The nearest place to look at that is well away from every light, or the
    /// darkest there is.
    private func darkSpot() -> (latitude: Double, longitude: Double) {
        let lights = clusters.map {
            GlobePainter.place(latitude: $0.latitude, longitude: $0.longitude)
        }
        let latitude = min(40, max(-40, viewLatitude))
        var darkest = (latitude: latitude, longitude: spinLongitude), least = Float(2)
        for turn in stride(from: 0.0, through: 180, by: 4) {
            for longitude in [spinLongitude - turn, spinLongitude + turn] {
                for latitude in [latitude, latitude - 20, latitude + 20] where abs(latitude) <= 40 {
                    let here = GlobePainter.place(latitude: latitude, longitude: longitude)
                    let near = lights.map { simd_dot($0, here) }.max() ?? -1
                    if near < Self.dark { return (latitude, longitude) }
                    if near < least { (darkest, least) = ((latitude, longitude), near) }
                }
            }
        }
        return darkest
    }
    /// Sixteen degrees from the next light, as a cosine.
    private static let dark = Float(cos(16 * Double.pi / 180))

    private func begin(
        to: SIMD4<Double>, duration: TimeInterval, landsOnStation: Bool, backsOff: Bool = true
    ) {
        letGoAt = nil
        spinLongitude = Self.near(spinLongitude, to: to[Camera.longitude])
        let away = simd_length(SIMD2(
            to[Camera.latitude] - viewLatitude, to[Camera.longitude] - spinLongitude
        ))
        flight = Flight(
            from: camera, to: to, start: clock(),
            duration: max(duration, 0.01),
            lift: landsOnStation && backsOff ? min(1.6, max(0, away - 45) / 60) : 0,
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
    private static let drawingBack = 1.0
    /// Whether a finger is on the earth, or has only just let go of it.
    var isTurned: Bool {
        isHeld || letGoAt.map { clock() - $0 < Self.patience } ?? false
    }

    /// The ground follows the finger. `points` is how far it moved, on a stage
    /// this high.
    func turn(by points: CGSize, stageHeight: CGFloat) {
        guard isFree else { return }
        // Whoever turns the earth from close by gets to see all of it.
        if stays, phase == .onStation, !still { flyToOverview(duration: Self.drawingBack) }
        isHeld = true
        if !isDrawingBack {
            flight = nil
            phase = .touring
        }
        letGoAt = nil
        camera.speed = .zero
        let degrees = degreesPerPoint(stageHeight: stageHeight)
        spinLongitude -= points.width * degrees / max(0.35, cos(viewLatitude * .pi / 180))
        tilt(to: viewLatitude + points.height * degrees)
    }

    /// The poles are not turned over. An earth that stands beyond the limit
    /// already, over a photograph from up there, does not jump back to it.
    private func tilt(to latitude: Double) {
        let limit = max(80, abs(viewLatitude))
        viewLatitude = min(limit, max(-limit, latitude))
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
    /// How long the icon stands before it closes.
    static let halvesHold = 0.45
    static let halvesClose = 0.65

    /// The earth as the icon, and then whole.
    func joinHalves(after hold: TimeInterval = halvesHold) {
        halves = 1
        joinsAt = clock() + hold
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
            let hand = isDrawingBack && isTurned ? camera : nil
            advanceFlight(to: now)
            guard let hand else { return }
            for angle in [Camera.latitude, Camera.longitude] {
                camera.at[angle] = hand.at[angle]
                camera.speed[angle] = hand.speed[angle]
            }
            if !isHeld { glide(dt: dt) }
        case .touring: tour(dt: dt)
        case .onStation: break
        }
    }

    private func advanceFlight(to now: TimeInterval) {
        guard let flight else { return phase = .touring }
        let s = min((now - flight.start) / flight.duration, 1)
        guard s < 1 else {
            camera = Camera(at: flight.to)
            self.flight = nil
            phase = flight.landsOnStation ? .onStation : .touring
            if phase == .touring { swingOn() }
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

    /// The swing goes on from where the camera has come back to, across the middle
    /// first. Wherever it had been before, it could be about to turn, and there it
    /// stands still for seconds.
    private func swingOn() {
        guard let side else { return }
        let off = (spinLongitude - side.longitude).remainder(dividingBy: 360)
        let angle = asin(min(1, max(-1, off / Self.swing)))
        swung = (off > 0 ? .pi - angle : angle) * Self.swingSeconds / (2 * .pi)
    }

    /// Running on after a finger.
    private func glide(dt: TimeInterval) {
        tilt(to: viewLatitude + camera.speed[Camera.latitude] * dt)
        spinLongitude += camera.speed[Camera.longitude] * dt
        camera.speed *= exp(-dt / 0.4)
    }

    private func tour(dt: TimeInterval) {
        guard !still, !isHeld else { return }
        if isTurned { return glide(dt: dt) }
        letGoAt = nil
        var to = SIMD4(viewLatitude, spinLongitude, Self.overviewDistance, 0)
        if let side, !stays {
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

    private static let fieldOfView = 32.0 * .pi / 180

    /// Of the whole earth, on a stage this high.
    static func radius(onStage height: CGFloat) -> CGFloat {
        height / 2 / tan(fieldOfView / 2) * tan(asin(1 / overviewDistance))
    }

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
