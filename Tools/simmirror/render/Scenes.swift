// The places. Each is built once and can be photographed from anywhere in it.
import Foundation
import simd

func makeScene(_ name: String, _ s: Settings, cache: URL) throws -> Scene {
    switch name {
    case "mountains": mountains(s, cache)
    case "balloons": balloons(s, cache)
    case "dunes": dunes(s, cache)
    case "north": north(s, cache)
    case "boats": boats(s)
    case "shore": shore(s)
    case "pool": pool(s)
    case "pier": pier(s, cache)
    case "fireworks": fireworks(s, cache)
    case "skyline": skyline(s)
    case "rain": rain(s)
    case "wheel": wheel(s)
    case "cake": cake(s)
    case "sparkler": sparkler(s)
    case "coffee": coffee(s)
    case "forest": forest(s)
    case "lake": lake(s, cache)
    default: throw Failure("no scene called \(name)")
    }
}

func movingWaves(_ name: String, _ s: Settings, at second: Float) -> Waves? {
    switch name {
    case "pool":
        Waves(
            size: 7, wind: 2.0, towards: 0.8, height: s.number("ripples", 0.020), depth: 1.5, shortest: 0.05,
            time: second, seed: 15, spreadOut: 0.4)
    case "north":
        Waves(size: 34, wind: 3.0, towards: 0.9, height: s.number("ripples", 0.030), time: second, seed: 6)
    default: nil
    }
}

/// High mountains: `width` metres across, `top` metres from the valley to the highest point.
func highland(
    _ name: String, seed: Int, width: Float, top: Float, steep: Float, cut: Float, fine: Int, cache: URL,
    shape: @escaping (Float, Float) -> Float
) -> Land {
    Land.kept("\(name)-\(seed)-\(Int(width))-\(Int(top))-\(Int(steep * 100))-\(Int(cut * 1e6))-\(fine)", in: cache)
    {
        func rise(_ x: Float, _ z: Float) -> Float { max(0.02, shape(x / width, z / width)) * top / 60 }
        var land = Land(n: 257, size: width) { x, z in
            top * 0.30 * max(0, 0.5 + Noise.layers(x / width * 5, z / width * 5, 6, seed))
                * simd_smoothstep(-0.5, -0.4, -max(abs(x), abs(z)) / width)
        }
        land.weather(steps: 220, cut: cut, steepest: steep, seed: seed, rise: rise)
        var n = 513
        var steps = 60
        var rough: Float = 40
        while n <= fine {
            let k = n
            let old = land
            let bend = width * 0.022 * 256 / Float(k)
            let wave = bend * 5
            // Rivers on a grid run straight; bending the whole land takes that out of them.
            land = Land(n: n, size: width) { x, z in
                old.smoothAt(
                    x + bend * Noise.layers(x / wave, z / wave, 3, seed + k + 1),
                    z + bend * Noise.layers(x / wave, z / wave, 3, seed + k + 2))
                    + rough * Noise.layers(x / (width / Float(k) * 5), z / (width / Float(k) * 5), 3, seed + k)
            }
            land.weather(steps: steps, cut: cut, steepest: steep, seed: seed) { x, z in rise(x, z) * 0.6 }
            n = (n - 1) * 2 + 1
            steps = max(8, steps / 3)
            rough *= 0.5
        }
        return land
    }
}

/// A finer piece of ground around the camera, laid over the land and sunk into it at the rim.
func foreground(_ land: inout Land, at centre: V2, size: Float, cells: Int, _ more: (Float, Float) -> Float) -> Land
{
    let old = land
    let near = Land(n: cells, size: size) { x, z in
        let far = max(abs(x), abs(z)) / (size / 2)
        let sink = simd_smoothstep(0.90, 1.0, far)
        return old.smoothAt(x + centre.x, z + centre.y) + more(x + centre.x, z + centre.y) * (1 - sink) - sink
            * (land.step * 0.8 + 0.5)
    }
    // The coarse land gives way below it.
    for j in 0..<land.n {
        for i in 0..<land.n {
            let x = Float(i) * land.step - land.size / 2 - centre.x
            let z = Float(j) * land.step - land.size / 2 - centre.y
            let d = max(abs(x), abs(z)) / (size / 2 - land.step * 1.5)
            if d < 1 { land.h[j * land.n + i] -= land.step * 1.5 * min(1, (1 - d) * 6) + 0.4 }
        }
    }
    return near
}

/// A square of the same ground in finer squares, to take the place of the coarse ones: it ends where they do,
/// so nothing shows at the seam. `inside` says which are to be left out.
func inlay(_ land: Land, around at: V2, tiles many: Int, finer: Int) -> (
    part: Land, centre: V2, inside: (Float, Float) -> Bool
) {
    let tile = land.step * 64
    let half = land.size / 2
    let last = Float((land.n - 1) / 64 - many)
    func corner(_ x: Float) -> Float {
        simd_clamp(((x + half) / tile - Float(many) / 2).rounded(), 0, last) * tile - half
    }
    let low = V2(corner(at.x), corner(at.y))
    let wide = Float(many) * tile
    let centre = low + wide / 2
    return (
        Land(n: many * 64 * finer + 1, size: wide) { land.smoothAt($0 + centre.x, $1 + centre.y) }, centre,
        { $0 > low.x && $0 < low.x + wide && $1 > low.y && $1 < low.y + wide }
    )
}

/// One footstep: where, which way, how deep the foot went in.
struct Step { var at: V2, way: V2, deep: Float }

/// The steps of somebody who walked from point to point, none quite like the last.
func steps(along path: [V2], pace: Float = 0.68, seed: Int = 3) -> [Step] {
    var d = Dice(seed)
    var all: [Step] = []
    var side: Float = 1
    for (a, b) in zip(path, path.dropFirst()) {
        let long = simd_distance(a, b)
        let way = (b - a) / long
        var t: Float = 0
        while t < long {
            let turn = 0.10 * side + 0.09 * d.bell()
            let toe = V2(way.x * cos(turn) - way.y * sin(turn), way.x * sin(turn) + way.y * cos(turn))
            let sway = 0.16 * Noise.one(t * 0.35, Float(all.count) * 0.01, seed)
            let off = V2(-way.y, way.x) * (0.105 * side + 0.035 * d.bell() + sway)
            all.append(Step(at: a + way * t + off, way: toe, deep: d(0.75, 1.15)))
            t += pace * d(0.86, 1.12)
            side = -side
        }
    }
    return all
}

/// How far the ground gives way below a foot, and how it swells around it.
func pressed(_ x: Float, _ z: Float, _ step: Step, long: Float, wide: Float) -> Float {
    let r = V2(x, z) - step.at
    let u = simd_dot(r, step.way) / long
    let v = (r.x * -step.way.y + r.y * step.way.x) / (wide * (1 + 0.22 * u))
    let edge = 0.13 * Noise.layers(x * 9, z * 9, 2, 17)
    let d = simd_length(V2(u, v)) + edge
    guard d < 3 else { return 0 }
    let hole = 1 / (1 + exp((d - 1) * 5)) * (1 + 0.22 * u)
    return step.deep * (0.24 * exp(-pow((d - 1.55) / 0.36, 2)) - hole)
}

/// Leaves footprints in a piece of ground around `centre`.
func tread(_ land: inout Land, around centre: V2, _ all: [Step], deep: Float, long: Float = 0.16, wide: Float = 0.075) {
    let cell = land.step
    let r = Int(long * 3 / cell) + 1
    for step in all {
        let i = Int((step.at.x - centre.x + land.size / 2) / cell)
        let j = Int((step.at.y - centre.y + land.size / 2) / cell)
        guard i > r, j > r, i < land.n - r - 1, j < land.n - r - 1 else { continue }
        for b in (j - r)...(j + r) {
            for a in (i - r)...(i + r) {
                let x = Float(a) * cell - land.size / 2 + centre.x
                let z = Float(b) * cell - land.size / 2 + centre.y
                land.h[b * land.n + a] += deep * pressed(x, z, step, long: long, wide: wide)
            }
        }
    }
}

func points(_ list: Any?) -> [V2] {
    (list as? [[NSNumber]] ?? []).map { V2($0[0].floatValue, $0[1].floatValue) }
}

/// A small tent with a lamp inside: cloth in panels over two crossed poles. It leans with the ground.
func tent(_ scene: inout Scene, x: Float, z: Float, turn: Float, colour: V3, glow: Float) {
    let ground = scene.ground!
    let slopeX = (ground(x + 1.3, z) - ground(x - 1.3, z)) / 2.6
    let slopeZ = (ground(x, z + 1.3) - ground(x, z - 1.3)) / 2.6
    let standing = place(
        V3(x, ground(x, z) - 0.08, z), turn: turn, lean: atan(simd_length(V2(slopeX, slopeZ))),
        leanTo: atan2(slopeX, -slopeZ))
    let cloth = [colour, colour * V3(0.80, 0.62, 0.55)].map {
        scene.material(Material(.plain, $0, rough: 0.7, through: 0.5, bumps: 0.35, bump: 0.10))
    }
    let skirt = scene.material(Material(.plain, V3(0.11, 0.11, 0.12), rough: 0.8, bumps: 0.3, bump: 0.12))
    let pole = scene.material(Material(.plain, V3(0.05, 0.05, 0.06), rough: 0.4, shine: 0.04))
    let half: Float = 1.2
    let high: Float = 1.15
    let rows = 28
    let sides = 64
    func at(_ i: Int, _ j: Int) -> V3 {
        let a = Float(i) / Float(sides) * 2 * .pi
        let v = Float(j) / Float(rows)
        let b = v * .pi / 2
        // Tight between the poles, proud along them.
        let square = 1 / pow(pow(abs(cos(a)), 5) + pow(abs(sin(a)), 5), 1 / 5)
        let pull = 1 - 0.13 * pow(abs(cos(2 * a)), 0.8) * sin(b * 2)
        let r = half * pow(cos(b), 0.80) * (1 + (square - 1) * pow(cos(b), 0.5)) * pull
        // The skirt is dug in.
        return V3(cos(a) * r * 1.2, j == 0 ? -0.2 : high * pow(sin(b), 0.92), sin(a) * r)
    }
    var m = Mesh()
    let ids = (0...rows).map { j in
        (0...sides).map { i in m.point(at(i, j), .zero, V2(Float(i) / Float(sides), Float(j) / Float(rows))) }
    }
    for j in 0..<rows {
        for i in 0..<sides {
            let panel = ((i + sides / 8) / (sides / 4)) % 2
            m.quad(ids[j][i], ids[j + 1][i], ids[j + 1][i + 1], ids[j][i + 1], j < 2 ? skirt : cloth[panel])
        }
    }
    m.smooth()
    for k in 0..<4 {
        let i = sides / 8 + k * sides / 4
        let line = (0...rows).map { at(i, $0) * 1.012 }
        m.tube(line, line.map { _ in 0.011 }, pole, sides: 6)
    }
    for k in 0..<8 {  // guy lines
        let foot = at(k * 8 + 4, 0) * 1.55
        let up = at(k * 8 + 4, 9)
        m.tube([up, V3(foot.x, -0.1, foot.z)], [0.004, 0.004], pole, sides: 4)
    }
    scene.put(m, standing)
    if glow > 0 {
        let lamp = standing * V4(0.15, 0.5, 0.1, 1)
        scene.lamps.append(Lamp(ball: V3(lamp.x, lamp.y, lamp.z), 0.07, V3(1, 0.70, 0.38) * glow))
        // The lit cloth shines on the snow around it.
        for a in stride(from: Float(0), to: 6.2, by: 1.57) {
            let out = standing * V4(cos(a) * 1.75, 0.55, sin(a) * 1.5, 1)
            scene.lamps.append(Lamp(ball: V3(out.x, out.y, out.z), 0.35, V3(1, 0.42, 0.10) * glow * 0.05))
        }
        // A rucksack and a bundle inside, as shadows on the cloth.
        let things = scene.material(Material(.plain, V3(0.02, 0.02, 0.02)))
        var gear = Mesh()
        gear.ball(V3(-0.45, 0.28, 0.62), V3(0.19, 0.30, 0.13), things, sides: 14)
        gear.ball(V3(0.70, 0.12, 0.55), V3(0.30, 0.14, 0.14), things, sides: 14)
        scene.put(gear, standing)
        // A lantern left outside the door.
        let door = V3(x + 1.15, ground(x + 1.15, z + 1.75) + 0.13, z + 1.75)
        scene.lamps.append(Lamp(ball: door, 0.06, V3(1, 0.58, 0.26) * glow * 0.045))
        let flame = scene.material(Material(.plain, .zero, glow: V3(1, 0.58, 0.26) * glow * 3))
        let iron = scene.material(Material(.plain, V3(0.03, 0.03, 0.03)))
        var lantern = Mesh()
        lantern.ball(.zero, V3(0.045, 0.07, 0.045), flame, sides: 12)
        lantern.tube([V3(0, 0.07, 0), V3(0, 0.12, 0)], [0.05, 0.02], iron, sides: 10)
        lantern.tube([V3(0, -0.13, 0), V3(0, -0.07, 0)], [0.055, 0.05], iron, sides: 10)
        scene.put(lantern, place(door), casts: false)
    }
}

func mountains(_ s: Settings, _ cache: URL) -> Scene {
    var scene = Scene()
    let seed = s.whole("seed", 5)
    let width = s.number("width", 26_000)
    let top = s.number("top", 3400)
    var land = highland(
        "range", seed: seed, width: width, top: top, steep: s.number("steep", 1.1), cut: s.number("cut", 0.09),
        fine: s.whole("fine", 2049), cache: cache
    ) { x, z in
        // One great chain across the picture, lower hills before it.
        let bend = 0.10 * Noise.layers(x * 3, z * 3, 3, seed + 60)
        let chain = exp(-pow((z + 0.16 + bend) / 0.13, 2))
        let hills = 0.34 + 0.25 * Noise.layers(x * 4, z * 4, 3, seed + 61)
        return max(chain * (0.85 + 0.35 * Noise.layers(x * 5, z * 2, 2, seed + 62)), hills)
            * simd_smoothstep(-0.5, -0.42, -abs(x)) * simd_smoothstep(-0.5, -0.40, -abs(z))
    }
    let line = s.number("snow", 1300)
    let rock = scene.material(
        Material(
            .mountain, s.three("rock", V3(0.17, 0.155, 0.145)), bumps: s.number("detail", 1), bump: 1.0,
            glow: V3(line, s.number("snowSpan", 1500), s.number("snowSteep", 0.66)), extra: s.number("trees", 900)))
    // The rivers leave a saw along every ridge, one tooth a square. It is taken off, and wherever the camera
    // looks closely the ground is made again in smaller squares, broken as rock breaks.
    land.soften(2)
    for q in (s.values["fine"] as? [[NSNumber]] ?? []).map({ $0.map(\.floatValue) }) {  // x, z, size, squares
        let part = foreground(&land, at: V2(q[0], q[1]), size: q[2], cells: Int(q[3]) + 1) { x, z in
            let crag = Noise.layers(x / 130, z / 130, 6, 75, weaker: 0.52)
            return 9 * crag + 14 * pow(max(0, 0.5 - abs(Noise.layers(x / 75, z / 75, 4, 76))), 2) - 4
        }
        scene.put(part.tiles(material: rock, at: V3(q[0], 0, q[1])))
    }
    var heights = land
    if let p = s.list("near") {  // x, z, size, roughness: ground to stand on
        var near = foreground(&land, at: V2(p[0], p[1]), size: p[2], cells: p.count > 4 ? Int(p[4]) : 769) { x, z in
            p[3] * (0.8 + Noise.layers(x / 14, z / 14, 6, 71, weaker: 0.45)) + p[3] * 0.4
                * max(0, Noise.layers(x / 3, z / 3, 4, 72))
        }
        let close = scene.material(
            Material(
                .mountain, s.three("rock", V3(0.17, 0.155, 0.145)), bumps: 0.03, bump: 0.8,
                glow: V3(s.number("nearSnow", line), 1500, s.number("nearSteep", 0.80)), extra: 0))
        tread(
            &near, around: V2(p[0], p[1]), steps(along: points(s.values["path"]), pace: 0.6), deep: 0.13, long: 0.18,
            wide: 0.10)
        scene.put(near.tiles(material: close, at: V3(p[0], 0, p[1])))
        let old = heights
        heights = land
        scene.ground = { x, z in
            max(abs(x - p[0]), abs(z - p[1])) < p[2] * 0.44 ? near.at(x - p[0], z - p[1]) : old.at(x, z)
        }
    } else {
        scene.ground = { heights.at($0, $1) }
    }
    scene.put(land.tiles(material: rock))
    if let water = s.values["lake"] as? NSNumber {
        let lake = scene.material(Material(.water))
        var m = Mesh()
        let w = width / 2
        let y = water.floatValue
        m.pane(V3(-w, y, w), V3(w, y, w), V3(w, y, -w), V3(-w, y, -w), lake)
        scene.put(m, casts: false)
        scene.waves = Waves(size: 24, wind: 2.2, towards: 0.6, height: s.number("ripples", 0.012), seed: 4)
    }
    // Hikers in dark clothes: x, z, turn, height.
    let coat = [V3(0.05, 0.07, 0.12), V3(0.22, 0.03, 0.02), V3(0.03, 0.03, 0.03)].map {
        scene.material(Material(.plain, $0))
    }
    let legs = scene.material(Material(.plain, V3(0.03, 0.03, 0.035)))
    let skin = scene.material(Material(.plain, V3(0.09, 0.06, 0.045)))
    for (n, one) in (s.values["people"] as? [[NSNumber]] ?? []).enumerated() {
        let q = one.map(\.floatValue)
        let y = scene.ground!(q[0], q[1])
        let m = person(
            height: q[3], stride: n % 2 == 0 ? 0.12 : 0.22, arms: 0.08, pack: n % 3 != 1, hood: n % 2 == 1,
            coatMaterial: coat[n % 3], legMaterial: legs, skinMaterial: skin)
        scene.put(m, place(V3(q[0], y - 0.03, q[1]), turn: q[2]))
    }
    if let q = s.list("tent") {
        tent(&scene, x: q[0], z: q[1], turn: q[2], colour: V3(0.85, 0.42, 0.10), glow: q[3])
    }
    return scene
}
