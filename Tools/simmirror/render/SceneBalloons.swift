// Pale stone valleys before breakfast, and forty balloons above them.
import Foundation
import simd

func balloon(_ cloth: Int, _ wicker: Int, _ rope: Int, _ flame: Int, _ dark: Int) -> Mesh {
    let knots = [
        V2(1.5, 0), V2(2.3, 1.1), V2(4.9, 4.9), V2(7.4, 9.2), V2(8.9, 13.4), V2(9.1, 16.6), V2(7.9, 20.0),
        V2(5.2, 22.4), V2(2.2, 23.5), V2(0.02, 23.8),
    ]
    var line: [V2] = []
    for n in 0..<(knots.count - 1) {
        let a = knots[max(n - 1, 0)]
        let b = knots[n]
        let c = knots[n + 1]
        let d = knots[min(n + 2, knots.count - 1)]
        for k in 0..<8 {
            let t = Float(k) / 8
            let t2 = t * t
            let t3 = t2 * t
            let square: V2 = 2 * a - 5 * b + 4 * c - d
            let cube: V2 = 3 * b - a - 3 * c + d
            line.append(0.5 * (2 * b + (c - a) * t + square * t2 + cube * t3))
        }
    }
    line.append(knots.last!)
    var m = Mesh()
    m.turned(
        line, cloth, sides: 24 * 8,
        swell: { turn, v in 1 + 0.030 * abs(sin(24 * .pi * turn)) * sin(.pi * min(1, v * 1.05)) })
    m.smooth()
    // The seam where the round closes keeps its two rows of points; make them agree.
    let row = 24 * 8 + 1
    for n in line.indices {
        let a = n * row
        let b = a + row - 1
        let s = simd_normalize(m.normals[a] + m.normals[b])
        m.normals[a] = s
        m.normals[b] = s
    }
    let floor: Float = -4.6
    m.box(V3(-0.85, floor, -0.6), V3(0.85, floor + 1.05, 0.6), wicker)
    m.box(V3(-0.90, floor + 1.02, -0.65), V3(0.90, floor + 1.10, 0.65), dark)
    for (x, z) in [(-0.8, -0.55), (0.8, -0.55), (-0.8, 0.55), (0.8, 0.55)] as [(Float, Float)] {
        m.tube([V3(x, floor + 1.05, z), V3(x * 0.7, floor + 3.0, z * 0.7)], [0.03, 0.03], dark, sides: 5)
        m.tube([V3(x * 0.7, floor + 3.0, z * 0.7), V3(x * 1.75, 0.05, z * 2.1)], [0.012, 0.012], rope, sides: 4)
    }
    m.box(V3(-0.35, floor + 2.95, -0.25), V3(0.35, floor + 3.15, 0.25), dark)
    // Heads and shoulders above the rim.
    for (n, x) in ([-0.55, -0.15, 0.3, 0.62] as [Float]).enumerated() {
        let z: Float = n % 2 == 0 ? 0.25 : -0.2
        m.ball(V3(x, floor + 1.18, z), V3(0.19, 0.26, 0.15), dark, sides: 10)
        m.ball(V3(x, floor + 1.55, z), V3(0.09, 0.12, 0.10), dark, sides: 10)
    }
    return m
}

func balloons(_ s: Settings, _ cache: URL) -> Scene {
    var scene = Scene()
    let seed = s.whole("seed", 11)
    let width: Float = 7000
    let land = Land.kept("tuff-\(seed)-d", in: cache) {
        func rise(_ x: Float, _ z: Float) -> Float {
            let plateau = Noise.layers(x / 1500, z / 1500, 3, seed + 3)
            return max(0.02, 0.30 + 1.1 * plateau) * 4.2
        }
        var land = Land(n: 257, size: width) { x, z in 60 + 70 * Noise.layers(x / 1300, z / 1300, 6, seed) }
        land.weather(steps: 90, cut: 0.055, power: 0.42, steepest: 1.5, seed: seed, rise: rise)
        var n = 513
        var steps = 40
        var rough: Float = 8
        while n <= 2049 {
            let k = n
            let old = land
            let bend = 130 * 512 / Float(k)
            let wave = bend * 5
            land = Land(n: n, size: width) { x, z in
                old.smoothAt(
                    x + bend * Noise.layers(x / wave, z / wave, 3, seed + k + 1),
                    z + bend * Noise.layers(x / wave, z / wave, 3, seed + k + 2))
                    + rough * Noise.layers(x / 60 * Float(k) / 512, z / 60 * Float(k) / 512, 3, seed + k)
            }
            land.weather(steps: steps, cut: 0.055, power: 0.42, steepest: 1.7, seed: seed) { x, z in
                rise(x, z) * 0.7
            }
            n = (n - 1) * 2 + 1
            steps = max(8, steps / 2)
            rough *= 0.45
        }
        return land
    }
    let stone = scene.material(Material(.tuff, V3(0.60, 0.50, 0.40), through: 0.7, bump: 0.8))
    scene.put(land.tiles(material: stone))
    // The country goes on beyond what the rivers have worked on.
    var beyond = Mesh()
    beyond.pane(
        V3(-60_000, 30, 60_000), V3(60_000, 30, 60_000), V3(60_000, 30, -60_000), V3(-60_000, 30, -60_000), stone)
    scene.put(beyond)
    scene.ground = { land.at($0, $1) }
    var dice = Dice(seed)
    // Chimneys: cones that the rain left standing under a harder cap, in families along the slopes.
    let chimney = scene.material(Material(.tuff, V3(0.43, 0.34, 0.26), through: 0.0, bump: 1.0))
    let cap = scene.material(Material(.tuff, V3(0.30, 0.22, 0.17), through: 0.0, bump: 1.0))
    let shapes = (0..<7).map { k -> Int in
        var d = Dice(100 + k)
        let high = d(11, 22)
        let wide = high * d(0.17, 0.25)
        let neck = d(0.70, 0.80)
        let hat = k % 3 != 0
        return scene.mesh(
            solid(
                from: V3(-wide * 1.5, -2, -wide * 1.5), to: V3(wide * 1.5, high + 3, wide * 1.5), cell: high / 48,
                material: { hat && $0.y > high * (neck + 0.03) ? cap : chimney }
            ) { p in
                let t = simd_clamp(p.y / high, 0, 1.2)
                let bumps =
                    0.30 * Noise.layers((p.x + p.z * 0.7) * 0.45 + Float(k) * 9, p.y * 0.18 + p.z * 0.3, 4, k)
                    * wide
                let body = wide * (1 - pow(min(t, 1), 1.35) * 0.80) + bumps
                let r = simd_length(V2(p.x, p.z))
                let cone = max((r - body) * 0.8, p.y - high * (hat ? neck + 0.05 : 0.97))
                guard hat else { return cone }
                let q = V3(p.x, (p.y - high * (neck + 0.12)) * 1.35, p.z)
                return min(cone, (simd_length(q) - wide * 0.58 - bumps * 0.8) * 0.7)
            })
    }
    for _ in 0..<70 {
        let cx = dice(-1900, 500)
        let cz = dice(-1300, 1300)
        guard land.normal(cx, cz).y < 0.96 else { continue }
        for _ in 0..<Int(dice(5, 22)) {
            let x = cx + dice.bell() * 55
            let z = cz + dice.bell() * 55
            let k = dice(0.55, 1.25)
            scene.put(
                shapes[Int(dice(0, 6.99))],
                place(
                    V3(x, land.at(x, z) - 1.5, z), turn: dice(0, 6), size: V3(k, k * dice(0.85, 1.25), k),
                    lean: dice(0, 0.05), leanTo: dice(0, 6)),
                seed: Int(dice(0, 999)))
        }
    }
    // Bushes and small trees on the flat ground, thicker along the dry streams.
    let leaves = scene.material(Material(.plain, V3(0.085, 0.095, 0.040), rough: 0.9, through: 0.15, bumps: 0.5, bump: 0.9))
    let dry = scene.material(Material(.plain, V3(0.17, 0.145, 0.075), rough: 0.9, through: 0.15, bumps: 0.4, bump: 0.9))
    let shrubs = (0..<8).map { k -> Int in
        let tall: Float = k < 5 ? 0.85 : 1.45  // the last three are trees
        return scene.mesh(
            solid(
                from: V3(-1.7, -0.3, -1.7), to: V3(1.7, 1.7 * tall + 0.6, 1.7), cell: 0.115,
                material: { _ in k % 3 == 1 ? dry : leaves }
            ) { p in
                let q = p / V3(1, tall, 1)
                let crumbs = 0.42 * Noise.layers(p.x * 1.7 + p.y, p.z * 1.7 - p.y + Float(k) * 7, 4, k, weaker: 0.7)
                return (simd_length(q - V3(0, 0.55, 0)) - (k < 5 ? 0.95 : 1.05 - 0.25 * q.y) + crumbs) * 0.6
            })
    }
    let field = s.list("bushes") ?? [-1150, 0, 1100, 26_000]
    for _ in 0..<Int(field[3]) {
        let x = field[0] + dice(-1, 1) * field[2]
        let z = field[1] + dice(-1, 1) * field[2]
        let some = 0.5 + 0.9 * Noise.layers(x / 90, z / 90, 4, 33) + 0.5 * Noise.one(x / 14, z / 14, 34)
        guard dice.one() < some, land.normal(x, z).y > 0.90 else { continue }
        let k = dice(0.45, 1.25)
        scene.put(
            shrubs[dice.one() < 0.88 ? Int(dice(0, 4.99)) : 5 + Int(dice(0, 2.99))],
            place(V3(x, land.at(x, z) - 0.15, z), turn: dice(0, 6), size: V3(k, k * dice(0.8, 1.2), k)))
    }
    let cloth = scene.material(
        Material(.fabric, V3(0.95, 0.95, 0.95), glow: V3(1, 0.55, 0.22) * s.number("burn", 6)))
    let wicker = scene.material(Material(.plain, V3(0.20, 0.115, 0.05), bumps: 0.06, bump: 0.6))
    let rope = scene.material(Material(.plain, V3(0.10, 0.10, 0.10)))
    let flame = scene.material(Material(.flame, glow: V3(30, 30, 30)))
    let dark = scene.material(Material(.plain, V3(0.035, 0.03, 0.03)))
    let one = scene.mesh(balloon(cloth, wicker, rope, flame, dark))
    let colours = [
        V3(0.62, 0.035, 0.03), V3(0.80, 0.30, 0.02), V3(0.04, 0.12, 0.42), V3(0.78, 0.55, 0.06),
        V3(0.03, 0.28, 0.24), V3(0.42, 0.04, 0.20), V3(0.75, 0.70, 0.60), V3(0.07, 0.24, 0.07),
    ]
    var placed: [V3] = []
    func fly(_ at: V3, _ n: Int, burn: Float, climb: Float) {
        placed.append(at)
        // All go with the same light wind; each turns and swings a little under its own cloth.
        func now(_ t: Float) -> simd_float4x4 {
            place(
                at + V3(0.7, climb, 0.25) * t, turn: Float(n) * 1.7 + 0.012 * Float(n % 5 - 2) * t,
                lean: 0.02 * Float(n % 3) + 0.006 * sin(t * 0.9 + Float(n)), leanTo: Float(n))
        }
        scene.put(one, now(0), tint: V4(colours[n % colours.count], burn), seed: n * 5 + 1)
        scene.moving.append((scene.things.count - 1, now))
    }
    // Chosen ones first: x, height over the ground, z, name, whether its burner is on, metres it climbs a second.
    for q in s.values["chosen"] as? [[NSNumber]] ?? [] {
        let p = q.map(\.floatValue)
        fly(V3(p[0], land.at(p[0], p[2]) + p[1], p[2]), Int(p[3]), burn: p.count > 4 ? p[4] : 0,
            climb: p.count > 5 ? p[5] : 0.3)
    }
    var tries = 0
    let count = s.whole("count", 90)
    let middle = s.list("middle") ?? [-1100, 0]
    let spread = s.number("spread", 1000)
    while placed.count < count, tries < 4000 {
        tries += 1
        let x = middle[0] + dice(-1, 1) * spread
        let z = middle[1] + dice(-1, 1) * spread
        let p = V3(x, land.at(x, z) + 14 + 300 * pow(dice.one(), 1.5), z)
        if placed.contains(where: { simd_distance($0, p) < 62 }) { continue }
        if let keep = s.list("clear"), simd_distance(V2(keep[0], keep[1]), V2(x, z)) < keep[2] { continue }
        fly(p, Int(dice(0, 200)), burn: dice.one() < 0.25 ? 1 : 0, climb: 0.5 * Float(placed.count % 3) - 0.2)
    }
    if let q = s.list("watcher") {
        let coat = scene.material(Material(.plain, V3(0.10, 0.03, 0.03)))
        for k in 0..<2 {
            let x = q[0] + Float(k) * 0.62
            let z = q[1] + Float(k) * 0.1
            scene.put(
                person(
                    height: 1.78 - 0.12 * Float(k), stride: 0.05, arms: 0.03, coatMaterial: k == 0 ? dark : coat,
                    legMaterial: dark, skinMaterial: dark),
                place(V3(x, land.at(x, z) - 0.02, z), turn: .pi + 0.25 * Float(1 - 2 * k)))
        }
    }
    return scene
}
