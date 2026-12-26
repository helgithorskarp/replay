import simd

/// The layout the shader reads, field by field: a `SIMD3` would be padded.
struct GlobeLight: Equatable {
    var x: Float, y: Float, z: Float
    /// 0...1, the logarithm of how many photographs were taken here.
    var weight: Float
    /// 0...1, while it comes on.
    var on: Float
    /// How far the nearest heavier light is, in radii. 2 when none is near.
    var apart: Float

    var place: SIMD3<Float> { SIMD3(x, y, z) }
}

/// The places photographs were taken, as lights that come on one by one.
///
/// Photographs within half an hour's drive of each other are one light, which is
/// about as fine as the earth can show from close by. A light stands in the
/// middle of its photographs and its glow grows with the logarithm of how many
/// there are, so one street does not outshine a country.
struct GlobeLights: Sendable {
    /// In radii of the earth: about 35 kilometres.
    private static let reach: Float = 0.0055
    /// Lights further apart than this never touch, however far away the camera is.
    private static let neighbourhood: Float = 0.035
    /// How long a new one takes to come on, in seconds.
    private static let arrival: Float = 0.3

    private(set) var drawn: [GlobeLight] = []
    /// The light each photograph belongs to, in the order they were taken.
    private var lightOf: [Int32] = []
    private var counts: [Int] = []
    private var heaviest: Float = 1
    private var shown = 0

    init() {}

    /// `before` is what the earth shows already: a place that is lit stays lit.
    init(_ photographs: [SIMD3<Float>], after before: GlobeLights = .init()) {
        var sums: [SIMD3<Float>] = [], totals: [Int] = []
        var firsts = Places(reach: Self.reach)
        lightOf.reserveCapacity(photographs.count)
        for photograph in photographs {
            let light = firsts.nearest(to: photograph)?.index ?? {
                firsts.add(photograph)
                sums.append(.zero)
                totals.append(0)
                return sums.count - 1
            }()
            sums[light] += photograph
            totals[light] += 1
            lightOf.append(Int32(light))
        }

        var lit = Places(reach: Self.reach)
        for light in before.drawn where light.on > 0 { lit.add(light.place) }
        let wasLit = before.drawn.filter { $0.on > 0 }

        // Heaviest first, so whoever is already there is the heavier one.
        var heavier = Places(reach: Self.neighbourhood)
        drawn = sums.map {
            let place = simd_normalize($0)
            var light = GlobeLight(
                x: place.x, y: place.y, z: place.z, weight: 0, on: 0, apart: 2
            )
            if let known = lit.nearest(to: place) {
                light.on = wasLit[known.index].on
                light.weight = wasLit[known.index].weight
            }
            return light
        }
        for light in drawn.indices.sorted(by: { (totals[$1], $0) < (totals[$0], $1) }) {
            drawn[light].apart = heavier.nearest(to: drawn[light].place)?.distance ?? 2
            heavier.add(drawn[light].place)
        }
        // A handful of photographs do not make a place shine like a hundred.
        heaviest = Self.logarithm(max(totals.max() ?? 0, 32))
        counts = Array(repeating: 0, count: drawn.count)
    }

    /// The light one of the photographs belongs to, and all that belong to it.
    func light(ofPhotograph index: Int) -> (place: SIMD3<Float>, photographs: [Int]) {
        let light = lightOf[index]
        return (drawn[Int(light)].place, lightOf.indices.filter { lightOf[$0] == light })
    }

    private static func logarithm(_ count: Int) -> Float { log2(1 + Float(count)) }

    /// Lights the first `count` photographs and moves every light on by `dt`
    /// seconds. True while something is still changing.
    mutating func show(_ count: Int, dt: Float) -> Bool {
        let count = min(max(count, 0), lightOf.count)
        for photograph in min(shown, count)..<max(shown, count) {
            counts[Int(lightOf[photograph])] += count > shown ? 1 : -1
        }
        shown = count

        var changes = false
        let step = dt / Self.arrival, ease = 1 - exp(-dt / 0.12)
        for light in drawn.indices {
            let target: Float = counts[light] > 0 ? 1 : 0
            let on = drawn[light].on
            if on != target {
                drawn[light].on = on < target ? min(on + step, 1) : max(on - step, 0)
                changes = true
            }
            let to = min(1, Self.logarithm(counts[light]) / heaviest)
            let from = drawn[light].weight
            if from != to {
                drawn[light].weight = abs(to - from) < 0.004 ? to : from + (to - from) * ease
                changes = true
            }
        }
        return changes
    }

    /// All of them at once, for a picture.
    mutating func showAll() {
        while show(.max, dt: 60) {}
    }

    /// The light at a place swells until a photograph opens out of it: the same
    /// light, only larger. A place without one gets one for as long. The others go
    /// down to `others` of their strength meanwhile.
    static func swell(
        _ lights: inout [GlobeLight], by amount: Float, at place: SIMD3<Float>, others: Float = 1
    ) {
        guard amount > 0 else { return }
        let eased = amount * amount * (3 - 2 * amount)
        let nearest = lights.indices.min {
            simd_distance(lights[$0].place, place) < simd_distance(lights[$1].place, place)
        }
        if others < 1 {
            for light in lights.indices where light != nearest {
                lights[light].on *= 1 - (1 - others) * eased
            }
        }
        if let nearest, simd_distance(lights[nearest].place, place) < 0.01 {
            lights[nearest].weight += (2.4 - lights[nearest].weight) * eased
            lights[nearest].on = max(lights[nearest].on, eased)
            lights[nearest].apart = 2
        } else {
            lights.append(GlobeLight(
                x: place.x, y: place.y, z: place.z, weight: 2.4 * eased, on: eased, apart: 2
            ))
        }
    }
}

/// Places on the ball, found again by where they are.
private struct Places {
    private struct Cell: Hashable { let x, y, z: Int32 }

    private let reach: Float
    private var all: [SIMD3<Float>] = []
    private var cells: [Cell: [Int]] = [:]

    init(reach: Float) { self.reach = reach }

    private func cell(_ place: SIMD3<Float>, _ x: Int32 = 0, _ y: Int32 = 0, _ z: Int32 = 0) -> Cell {
        let at = (place / reach).rounded(.down)
        return Cell(x: Int32(at.x) + x, y: Int32(at.y) + y, z: Int32(at.z) + z)
    }

    mutating func add(_ place: SIMD3<Float>) {
        cells[cell(place), default: []].append(all.count)
        all.append(place)
    }

    /// The closest one no further away than the reach.
    func nearest(to place: SIMD3<Float>) -> (index: Int, distance: Float)? {
        guard !all.isEmpty else { return nil }
        var best: (index: Int, distance: Float)?
        for x in Int32(-1)...1 { for y in Int32(-1)...1 { for z in Int32(-1)...1 {
            for index in cells[cell(place, x, y, z)] ?? [] {
                let distance = simd_distance(all[index], place)
                if distance <= min(reach, best?.distance ?? reach) {
                    best = (index, distance)
                }
            }
        } } }
        return best
    }
}
