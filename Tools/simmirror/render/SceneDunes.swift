// A sea of sand.
import Foundation
import simd

func dunes(_ s: Settings, _ cache: URL) -> Scene {
    var scene = Scene()
    let width: Float = 4000
    let seed = s.whole("seed", 21)
    /// The wind blows along +x: a long back, a sharp crest, and a steep face behind it.
    func wave(_ t: Float, _ sharp: Float) -> Float {
        let f = t - t.rounded(.down)
        return f < sharp ? pow(f / sharp, 1.35) : max(0, 1 - (f - sharp) / (1 - sharp))
    }
    func height(_ x: Float, _ z: Float) -> Float {
        let bx = 150 * Noise.layers(x / 700, z / 700, 3, seed) + 40 * Noise.one(x / 170, z / 170, seed + 1)
        let along = (x + bx * 1.6) / 430 + 0.30 * Noise.one(z / 520, 3, seed + 2)
        let strong = simd_clamp(0.55 + 0.75 * Noise.layers(x / 800, z / 620, 2, seed + 3), 0.05, 1.2)
        var h = 78 * strong * wave(along, 0.70)
        let small = (x * 0.93 + z * 0.36 + 0.5 * bx) / 120 + 0.45 * Noise.one(x / 130, z / 130, seed + 5)
        h += 13 * wave(small, 0.72) * simd_clamp(0.6 + 0.8 * Noise.one(x / 240, z / 240, seed + 6), 0, 1)
        return h + 6 * Noise.layers(x / 260, z / 260, 2, seed + 8)
    }
    let land = Land.kept("dunes-\(seed)-e", in: cache) {
        var land = Land(n: 2049, size: width, height)
        land.slide(0.64, rounds: 150)
        land.soften(6)  // no stairs along the crests
        return land
    }
    let colour = s.three("colour", V3(0.60, 0.335, 0.165))
    let sand = scene.material(Material(.sand, colour, bumps: 1, bump: 1))
    var coarse = land
    var ground: (Float, Float) -> Float = { land.at($0, $1) }
    if let q = s.list("near") {  // x, z, size
        // Steps of somebody who walked along the crest.
        var steps: [V2] = []
        if let path = s.values["path"] as? [[NSNumber]] {
            for n in 0..<(path.count - 1) {
                let a = V2(path[n][0].floatValue, path[n][1].floatValue)
                let b = V2(path[n + 1][0].floatValue, path[n + 1][1].floatValue)
                let long = simd_distance(a, b)
                let way = (b - a) / long
                let side = V2(-way.y, way.x)
                var t: Float = 0
                var left: Float = 1
                while t < long {
                    steps.append(a + way * t + side * (0.13 * left + 0.05 * Noise.one(t, 1, 3)))
                    t += 0.68
                    left = -left
                }
            }
        }
        let cells = s.whole("cells", 1537)
        let size = q[2]
        let uneven = s.number("uneven", 0.10)
        var near = foreground(&coarse, at: V2(q[0], q[1]), size: size, cells: cells) { x, z in
            uneven * Noise.layers(x / 6, z / 6, 3, 9) + 0.12
        }
        let cell = near.step
        for p in steps {
            let i = Int((p.x - q[0] + size / 2) / cell)
            let j = Int((p.y - q[1] + size / 2) / cell)
            let r = Int(0.45 / cell) + 1
            guard i > r, j > r, i < cells - r - 1, j < cells - r - 1 else { continue }
            for b in -r...r {
                for a in -r...r {
                    let d = simd_length(V2(Float(a), Float(b)) * cell)
                    near.h[(j + b) * cells + i + a] +=
                        -0.085 * exp(-pow(d / 0.13, 2)) + 0.028 * exp(-pow((d - 0.24) / 0.08, 2))
                }
            }
        }
        scene.put(near.tiles(material: sand, at: V3(q[0], 0, q[1])))
        ground = { x, z in
            max(abs(x - q[0]), abs(z - q[1])) < size * 0.44 ? near.at(x - q[0], z - q[1]) : land.at(x, z)
        }
    }
    scene.put(coarse.tiles(material: sand))
    scene.ground = ground
    let dark = scene.material(Material(.plain, V3(0.03, 0.03, 0.04)))
    let cloth = scene.material(Material(.plain, s.three("coat", V3(0.10, 0.12, 0.22))))
    let skin = scene.material(Material(.plain, V3(0.12, 0.07, 0.05)))
    for (n, one) in (s.values["people"] as? [[NSNumber]] ?? []).enumerated() {
        let q = one.map(\.floatValue)
        scene.put(
            person(
                height: q[3], stride: 0.30, arms: 0.22, pack: n == 0, hood: n == 1, coatMaterial: cloth,
                legMaterial: dark, skinMaterial: skin),
            place(V3(q[0], ground(q[0], q[1]) - 0.05, q[1]), turn: q[2]))
    }
    for q in (s.values["tents"] as? [[NSNumber]] ?? []).map({ $0.map(\.floatValue) }) {
        camp(&scene, at: V3(q[0], ground(q[0], q[1]) - 0.1, q[1]), turn: q[2], glow: q[3])
    }
    return scene
}

/// A low tent of dark wool with lamplight coming out of its door and through its seams.
func camp(_ scene: inout Scene, at p: V3, turn: Float, glow: Float) {
    let wool = scene.material(Material(.plain, V3(0.50, 0.42, 0.32), through: 0.25, bumps: 0.4, bump: 0.10))
    let pole = scene.material(Material(.plain, V3(0.08, 0.05, 0.03)))
    let rug = scene.material(Material(.plain, V3(0.25, 0.05, 0.03)))
    var m = Mesh()
    let w: Float = 2.6
    let d: Float = 2.2
    let eave: Float = 1.7
    let top: Float = 2.9
    func sag(_ a: V3, _ b: V3, _ c: V3, _ e: V3, _ depth: Float) {
        let n = 10
        var ids: [[UInt32]] = []
        for j in 0...n {
            var line: [UInt32] = []
            for i in 0...n {
                let u = Float(i) / Float(n)
                let v = Float(j) / Float(n)
                let q = simd_mix(
                    simd_mix(a, b, V3(repeating: u)), simd_mix(e, c, V3(repeating: u)), V3(repeating: v))
                line.append(m.point(q - V3(0, depth * sin(.pi * u) * sin(.pi * v), 0), V3(0, 1, 0), V2(u, v)))
            }
            ids.append(line)
        }
        for j in 0..<n {
            for i in 0..<n { m.quad(ids[j][i], ids[j][i + 1], ids[j + 1][i + 1], ids[j + 1][i], wool) }
        }
    }
    let ridgeA = V3(-w * 0.45, top, 0)
    let ridgeB = V3(w * 0.45, top, 0)
    let c = [V3(-w, eave, d), V3(w, eave, d), V3(w, eave, -d), V3(-w, eave, -d)]
    sag(c[0], c[1], ridgeB, ridgeA, 0.18)
    sag(c[2], c[3], ridgeA, ridgeB, 0.18)
    sag(c[1], c[2], ridgeB, ridgeB, 0.10)
    sag(c[3], c[0], ridgeA, ridgeA, 0.10)
    sag(V3(w, 0, d), V3(w, 0, -d), c[2], c[1], 0)
    sag(V3(w, 0, -d), V3(-w, 0, -d), c[3], c[2], 0)
    sag(V3(-w, 0, -d), V3(-w, 0, d), c[0], c[3], 0)
    sag(V3(-w, 0, d), V3(-0.7, 0, d), V3(-0.55, eave, d), c[0], 0)
    sag(V3(0.7, 0, d), V3(w, 0, d), c[1], V3(0.55, eave, d), 0)
    m.smooth()
    for q in c { m.tube([V3(q.x, 0, q.z), V3(q.x, eave + 0.25, q.z)], [0.035, 0.03], pole, sides: 6) }
    m.box(V3(-w * 0.9, 0, -d * 0.9), V3(w * 0.9, 0.04, d * 1.6), rug)
    scene.put(m, place(p, turn: turn))
    if glow > 0 {
        let turned = simd_quatf(angle: turn, axis: V3(0, 1, 0))
        scene.lamps.append(Lamp(ball: p + turned.act(V3(0.2, 1.5, -0.2)), 0.12, V3(1, 0.62, 0.30) * glow))
        let lamp = scene.material(Material(.plain, V3(0, 0, 0), glow: V3(1, 0.62, 0.30) * glow * 14))
        scene.lamps.append(
            Lamp(ball: p + turned.act(V3(1.1, 0.25, d + 0.7)), 0.06, V3(1, 0.55, 0.22) * glow * 0.12))
        var ball = Mesh()
        ball.ball(V3(1.1, 0.25, d + 0.7), V3(0.07, 0.10, 0.07), lamp, sides: 12)
        scene.put(ball, place(p, turn: turn), casts: false)
    }
}
