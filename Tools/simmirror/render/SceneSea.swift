// Warm shallow water, mostly from straight above; a pool; a pier into the evening.
import Foundation
import simd

/// A narrow boat with a float on either side.
func outrigger(_ scene: inout Scene, at p: V3, turn: Float, paint: V3, roof: V3) {
    let hull = scene.material(Material(.plain, paint, rough: 0.35, shine: 0.04, bumps: 0.4, bump: 0.02))
    let inside = scene.material(Material(.plain, V3(0.50, 0.36, 0.20), bumps: 0.15, bump: 0.2))
    let bamboo = scene.material(
        Material(.plain, V3(0.55, 0.44, 0.24), rough: 0.45, shine: 0.03, bumps: 0.5, bump: 0.02))
    let cloth = scene.material(Material(.plain, roof, through: 0.25, bumps: 0.6, bump: 0.08))
    let stripe = scene.material(Material(.plain, roof * V3(0.55, 0.72, 0.86), through: 0.25, bumps: 0.6, bump: 0.05))
    let trim = scene.material(Material(.plain, V3(0.03, 0.14, 0.32), rough: 0.4, shine: 0.04))
    let net = scene.material(Material(.plain, V3(0.10, 0.26, 0.20), bumps: 0.012, bump: 1.4))
    let shirt = scene.material(Material(.plain, V3(0.62, 0.16, 0.09), bumps: 0.1, bump: 0.3))
    let straw = scene.material(Material(.plain, V3(0.60, 0.46, 0.25), bumps: 0.02, bump: 0.3))
    let skin = scene.material(Material(.plain, V3(0.24, 0.13, 0.08)))
    let rope = scene.material(Material(.plain, V3(0.45, 0.42, 0.34)))
    var m = Mesh()
    let long: Float = 5.2
    let rows = 60
    func half(_ t: Float) -> Float { 0.56 * pow(max(0, 1 - pow(abs(t), 2.6)), 0.8) + 0.015 }
    func rim(_ t: Float) -> Float { 0.42 + 0.55 * pow(abs(t), 4) }
    var rings: [[UInt32]] = []
    for n in 0...rows {
        let t = Float(n) / Float(rows) * 2 - 1
        let z = t * long
        let w = half(t)
        let y = rim(t)
        let section: [V3] = [
            V3(-w, y, z), V3(-w * 0.92, y * 0.3, z), V3(-w * 0.55, -0.28, z), V3(0, -0.36, z),
            V3(w * 0.55, -0.28, z), V3(w * 0.92, y * 0.3, z), V3(w, y, z),
        ]
        rings.append(section.map { m.point($0, .zero) })
    }
    for n in 0..<rows {
        for k in 0..<6 { m.quad(rings[n][k], rings[n][k + 1], rings[n + 1][k + 1], rings[n + 1][k], hull) }
    }
    m.smooth()
    for n in 0..<rows {  // rim and floor
        let a = Float(n) / Float(rows) * 2 - 1
        let b = Float(n + 1) / Float(rows) * 2 - 1
        for s in [Float(1), -1] {
            m.beam(V3(s * half(a), rim(a), a * long), V3(s * half(b), rim(b), b * long), 0.07, 0.05, trim)
        }
        let y: Float = 0.02
        m.pane(
            V3(-half(a) * 0.86, y, a * long), V3(-half(b) * 0.86, y, b * long), V3(half(b) * 0.86, y, b * long),
            V3(half(a) * 0.86, y, a * long), inside)
        if abs(a) > 0.74 {
            let q = rim(a) - 0.04
            let r = rim(b) - 0.04
            m.pane(
                V3(-half(a), q, a * long), V3(-half(b), r, b * long), V3(half(b), r, b * long),
                V3(half(a), q, a * long), hull)
        }
    }
    for z in [-2.9, -1.4, 2.2, 3.0] as [Float] { m.box(V3(-0.5, 0.26, z - 0.13), V3(0.5, 0.31, z + 0.13), inside) }
    for z in [-2.3, -0.2, 1.9] as [Float] {
        let line = (0...16).map { n -> V3 in
            let x = (Float(n) / 8 - 1) * 2.75
            return V3(x, 0.50 - 0.42 * pow(abs(x) / 2.75, 2.2), z + 0.05 * sin(x))
        }
        m.tube(line, line.map { _ in 0.045 }, bamboo, sides: 7)
    }
    for x in [-2.75, 2.75] as [Float] {
        for o in [-0.07, 0.07] as [Float] {
            m.tube(
                [V3(x + o, 0.13, -3.7), V3(x + o, 0.03, -3.0), V3(x + o, 0.02, 2.6), V3(x + o, 0.11, 3.4)],
                [0.05, 0.06, 0.06, 0.05], bamboo, sides: 7, closed: true)
        }
    }
    // A sheet of canvas against the sun.
    var ids: [[UInt32]] = []
    let (across, along) = (32, 56)
    for j in 0...along {
        var line: [UInt32] = []
        for i in 0...across {
            let u = Float(i) / Float(across) * 2 - 1
            let v = Float(j) / Float(along) * 2 - 1
            // Over a ridge pole, sagging between its supports, with folds that run down to the corners.
            let ridge = 1.66 - 0.30 * pow(abs(u), 1.25) - 0.05 * (1 - v * v) * (1 - 0.6 * abs(u))
            let folds =
                0.022 * sin(v * 17 + 2.6 * abs(u) + 3 * Noise.one(u * 2, v * 3, 7)) * abs(u) + 0.045
                * Noise.layers(u * 1.4, v * 2.3, 3, 8)
            let wide = 0.86 - 0.055 * (1 - pow(abs(v), 3)) + 0.012 * sin(v * 23)
            line.append(m.point(V3(u * wide, ridge + folds, 0.35 + v * (1.50 - 0.05 * (1 - u * u))), .zero))
        }
        ids.append(line)
    }
    let from = m.points.count - (along + 1) * (across + 1)
    for j in 0..<along {
        let kind = [cloth, cloth, stripe][(j / 4) % 3]
        for i in 0..<across { m.quad(ids[j][i], ids[j + 1][i], ids[j + 1][i + 1], ids[j][i + 1], kind) }
    }
    var top = Mesh()
    top.points = Array(m.points[from...])
    top.normals = Array(m.normals[from...])
    top.places = Array(m.places[from...])
    top.indices = m.indices.suffix(along * across * 6).map { $0 - UInt32(from) }
    top.materials = m.materials.suffix(along * across * 2)
    top.smooth()
    for n in top.normals.indices { m.normals[from + n] = top.normals[n] }
    for (x, z) in [(-0.7, -1.0), (0.7, -1.0), (-0.7, 1.7), (0.7, 1.7)] as [(Float, Float)] {
        m.tube([V3(x * 0.75, 0.3, z), V3(x, 1.46, z)], [0.025, 0.025], bamboo, sides: 6)
    }
    // The line to the anchor.
    m.tube(
        [V3(0, 0.95, -5.1), V3(0.4, 0.3, -7), V3(1.0, -0.6, -9.5), V3(1.6, -1.6, -12)],
        [0.015, 0.015, 0.015, 0.015], rope, sides: 5)
    m.ball(V3(0.12, 0.42, 2.45), V3(0.21, 0.16, 0.30), trim, sides: 14)
    // A net thrown together in the bow, a coil of rope, a towel over a bench, and somebody at the stern.
    m.add(
        solid(from: V3(-0.5, 0, -0.6), to: V3(0.5, 0.5, 0.6), cell: 0.03, material: { _ in net }) { p in
            let q = p / V3(0.36, 0.26, 0.48)
            return (simd_length(q) - 1 + 0.35 * Noise.layers(p.x * 5, p.z * 5 + p.y * 3, 4, 12)) * 0.25
        }, place(V3(0, 0.03, -2.15)))
    for k in 0..<4 {
        let r = 0.13 + 0.032 * Float(k)
        let ring = (0...20).map { n -> V3 in
            let a = Float(n) / 20 * 2 * .pi
            return V3(cos(a) * r, 0.05 + 0.02 * Float(k % 2), 3.6 + sin(a) * r * 0.95)
        }
        m.tube(ring, ring.map { _ in 0.018 }, rope, sides: 6)
    }
    m.box(V3(-0.30, 0.312, 2.02), V3(0.22, 0.330, 2.42), stripe)
    m.add(
        person(
            height: 1.66, stride: 0.12, arms: 0.35, coat: false, pose: .stands, coatMaterial: shirt, legMaterial: skin,
            skinMaterial: skin),
        place(V3(0.02, 0.04, -3.45), turn: 0.35))
    var hat = Mesh()
    hat.turned([V2(0.25, 0), V2(0.21, 0.035), V2(0.11, 0.075), V2(0.095, 0.14), V2(0.0001, 0.155)], straw, sides: 40)
    m.add(hat, place(V3(0.02, 1.60, -3.45), lean: 0.08))
    scene.put(m, place(p, turn: turn, lean: 0.02))
}

func boats(_ s: Settings) -> Scene {
    var scene = Scene()
    let deep = s.number("deep", 2.6)
    let seed = s.whole("seed", 3)
    func height(_ x: Float, _ z: Float) -> Float {
        -deep - s.number("uneven", 1.3) * Noise.layers(x / 26, z / 26, 3, seed) - 0.02 * z * s.number("slope", 0) - 0.12
            * Noise.layers(x / 3, z / 3, 4, seed + 1)
            + 0.9 * max(0, Noise.layers(x / 17, z / 17, 5, seed + 2) - 0.12)
    }
    let bed = Land(n: 1025, size: 240, height)
    let sand = scene.material(Material(.seabed, V3(0.72, 0.64, 0.50), bumps: s.number("weed", 0.30)))
    scene.put(bed.tiles(material: sand))
    let sea = scene.material(Material(.water))
    var m = Mesh()
    m.pane(V3(-2000, 0, 2000), V3(2000, 0, 2000), V3(2000, 0, -2000), V3(-2000, 0, -2000), sea)
    scene.put(m, casts: false)
    scene.waves = Waves(
        size: 22, wind: 3.4, towards: 0.7, height: s.number("ripples", 0.045), depth: deep, shortest: 0.05, seed: 8)
    let paints = [V3(0.80, 0.80, 0.76), V3(0.05, 0.28, 0.45), V3(0.75, 0.45, 0.06)]
    let roofs = [V3(0.78, 0.76, 0.70), V3(0.10, 0.30, 0.50), V3(0.75, 0.20, 0.10)]
    for (n, one) in (s.values["boats"] as? [[NSNumber]] ?? [[0, 0, 0.5]]).enumerated() {
        let q = one.map(\.floatValue)
        outrigger(
            &scene, at: V3(q[0], 0.10, q[1]), turn: q[2], paint: paints[n % 3],
            roof: roofs[(n + (q.count > 3 ? Int(q[3]) : 0)) % 3])
    }
    return scene
}

/// A beach from above. The ground falls to +x; the last wave has just run up it.
func shore(_ s: Settings) -> Scene {
    var scene = Scene()
    /// How far out from the edge of the water, and how high the swell stands there.
    func off(_ x: Float, _ z: Float) -> Float {
        x + 5 * Noise.one(z / 40, 1, 61) + 1.6 * Noise.layers(z / 9, 3, 2, 62)
    }
    func swelling(_ x: Float, _ z: Float) -> Float {
        pow(0.5 + 0.5 * sin((x + 3.0 * Noise.one(z / 34, 4, 64)) / 13 * 2 * .pi), 3)
    }
    let bed = Land(n: 1025, size: 200) { x, z in
        let line = off(x, z)
        let dry = 0.06 * Noise.layers(x / 1.7, z / 1.7, 5, 63, weaker: 0.6) * simd_smoothstep(2, 9, -line)
        return -line * (line > 0 ? 0.055 : 0.09) - 0.0009 * max(0, line) * max(0, line) + dry
    }
    let sand = scene.material(Material(.foamShore, V3(0.76, 0.64, 0.47), bumps: s.number("weed", 0.45)))
    var close = inlay(bed, around: V2(-4, 0), tiles: 4, finer: 6)
    for way in s.values["walks"] as? [[[NSNumber]]] ?? [] {
        let path = way.map { V2($0[0].floatValue, $0[1].floatValue) }
        tread(
            &close.part, around: close.centre, steps(along: path, seed: path.count + Int(path[0].y)), deep: 0.05,
            long: 0.27, wide: 0.13)
    }
    scene.put(bed.tiles(material: sand, mark: { V2(off($0, $1), 0) }, wanted: { !close.inside($0, $1) }))
    scene.put(
        close.part.tiles(material: sand, at: V3(close.centre.x, 0, close.centre.y)) {
            V2(off($0 + close.centre.x, $1 + close.centre.y), 0)
        })
    let sea = scene.material(Material(.water))
    let swell = Land(n: 1025, size: 200) { x, z in
        // Two or three low swells that steepen as they come in.
        let line = x + 5 * Noise.one(z / 40, 1, 61)
        let near = exp(-max(0, line - 4) / 28)
        return 0.17 * near * swelling(x, z) * simd_smoothstep(0, 9, line)
    }
    scene.put(swell.tiles(material: sea) { V2(off($0, $1), swelling($0, $1)) }, casts: false)
    scene.waves = Waves(
        size: 20, wind: 3.6, towards: .pi, height: s.number("ripples", 0.04), depth: 1.6, shortest: 0.05, seed: 12)
    scene.ground = { bed.at($0, $1) }
    let canvas = [V3(0.80, 0.78, 0.72), V3(0.70, 0.10, 0.07), V3(0.06, 0.25, 0.42), V3(0.80, 0.52, 0.08)].map {
        scene.material(Material(.plain, $0, through: 0.30, bumps: 0.5, bump: 0.05))
    }
    let pole = scene.material(Material(.plain, V3(0.6, 0.6, 0.58)))
    let skin = scene.material(Material(.plain, V3(0.42, 0.24, 0.15)))
    let hair = scene.material(Material(.plain, V3(0.04, 0.025, 0.02)))
    for q in (s.values["umbrellas"] as? [[NSNumber]] ?? []).map({ $0.map(\.floatValue) }) {  // x, z, colour
        var u = Mesh()
        let sides = 8
        let r: Float = 1.15
        let h: Float = 2.05
        let tip = V3(0, h + 0.42, 0)
        for k in 0..<sides {
            let a = Float(k) / Float(sides) * 2 * .pi
            let b = Float(k + 1) / Float(sides) * 2 * .pi
            let c = (a + b) / 2
            let mat = k % 2 == 0 ? canvas[Int(q[2])] : canvas[0]
            var last: [V3] = []
            for j in 0...6 {
                let t = Float(j) / 6
                let y = h + 0.42 - 0.42 * t * t - 0.02 * t
                let out = r * t
                let row = [
                    V3(cos(a) * out, y, sin(a) * out),
                    V3(cos(c) * out * 0.955, y - 0.035 * t, sin(c) * out * 0.955),
                    V3(cos(b) * out, y, sin(b) * out),
                ]
                if j > 0 { for e in 0..<2 { u.pane(last[e], last[e + 1], row[e + 1], row[e], mat) } }
                last = row
            }
        }
        u.tube([V3(0, 0, 0), tip], [0.02, 0.02], pole, sides: 6)
        u.ball(tip, V3(0.04, 0.06, 0.04), pole, sides: 8)
        scene.put(u, place(V3(q[0], bed.at(q[0], q[1]) - 0.1, q[1]), turn: q[0], lean: 0.16, leanTo: q[1]))
        var towel = Mesh()
        for (n, o) in [V2(1.0, 0.9), V2(1.1, -0.55)].enumerated() where n == 0 || q[2] > 1 {
            var ids: [[UInt32]] = []
            for j in 0...12 {
                var line: [UInt32] = []
                for i in 0...6 {
                    let x = q[0] + o.x + (Float(j) / 12 - 0.5) * 1.75
                    let z = q[1] + o.y + (Float(i) / 6 - 0.5) * 0.85 + 0.08 * Float(j) / 12
                    line.append(
                        towel.point(V3(x, bed.at(x, z) + 0.035 + 0.02 * Noise.one(x * 4, z * 4, 5), z), V3(0, 1, 0))
                    )
                }
                ids.append(line)
            }
            for j in 0..<12 {
                for i in 0..<6 {
                    towel.quad(
                        ids[j][i], ids[j][i + 1], ids[j + 1][i + 1], ids[j + 1][i],
                        canvas[(Int(q[2]) + n + (j % 4 == 0 ? 0 : 1)) % 4])
                }
            }
        }
        towel.smooth()
        for n in towel.normals.indices where towel.normals[n].y < 0 { towel.normals[n] = -towel.normals[n] }
        scene.put(towel)
    }
    for (n, one) in (s.values["people"] as? [[NSNumber]] ?? []).enumerated() {
        let q = one.map(\.floatValue)
        scene.put(
            person(
                height: q[3], stride: 0.28, arms: 0.25, coat: false,
                coatMaterial: n % 2 == 0 ? canvas[2] : canvas[1], legMaterial: skin, skinMaterial: hair),
            place(V3(q[0], bed.at(q[0], q[1]) - 0.03, q[1]), turn: q[2]))
    }
    return scene
}

func pool(_ s: Settings) -> Scene {
    var scene = Scene()
    let tile = scene.material(Material(.tiles, V3(0.20, 0.52, 0.60), rough: 0.24, shine: 0.04, bumps: 0.20))
    let sea = scene.material(Material(.water))
    let w: Float = 3.4
    let l: Float = 7.0
    let d: Float = 1.5
    let stone = scene.material(Material(.paving, V3(0.66, 0.565, 0.44), bumps: 0.92, bump: 0.60, glow: V3(w, l, 0)))
    let edge = scene.material(Material(.paving, V3(0.70, 0.62, 0.50), bumps: 0.60, bump: 0.60, glow: V3(w, l, 0)))
    let wet = scene.material(Material(.paving, V3(0.66, 0.565, 0.44), bumps: 0.92, bump: 0.60, glow: V3(w, l, 1)))
    var m = Mesh()
    m.pane(V3(-w, -d, l), V3(w, -d, l), V3(w, -d, -l), V3(-w, -d, -l), tile, uv: (.zero, V2(w * 2, l * 2)))
    m.pane(V3(-w, -d, l), V3(-w, -d, -l), V3(-w, 0.1, -l), V3(-w, 0.1, l), tile, uv: (.zero, V2(l * 2, d + 0.1)))
    m.pane(V3(w, -d, -l), V3(w, -d, l), V3(w, 0.1, l), V3(w, 0.1, -l), tile, uv: (.zero, V2(l * 2, d + 0.1)))
    m.pane(V3(w, -d, l), V3(-w, -d, l), V3(-w, 0.1, l), V3(w, 0.1, l), tile, uv: (.zero, V2(w * 2, d + 0.1)))
    m.pane(V3(-w, -d, -l), V3(w, -d, -l), V3(w, 0.1, -l), V3(-w, 0.1, -l), tile, uv: (.zero, V2(w * 2, d + 0.1)))
    for n in 0..<4 {
        let k = Float(n)
        m.box(V3(w - 1.7, -d, l - 1.5 + 0.37 * k), V3(w, -d + 0.34 * (k + 1), l), tile)
    }
    let o: Float = 14
    let y: Float = 0.12
    m.pane(V3(-o, y, o), V3(-w, y, o), V3(-w, y, -o), V3(-o, y, -o), stone, uv: (.zero, V2(o - w, o * 2)))
    m.pane(V3(w, y, o), V3(o, y, o), V3(o, y, -o), V3(w, y, -o), stone, uv: (.zero, V2(o - w, o * 2)))
    m.pane(V3(-w, y, o), V3(w, y, o), V3(w, y, l), V3(-w, y, l), stone, uv: (.zero, V2(w * 2, o - l)))
    m.pane(V3(-w, y, -l), V3(w, y, -l), V3(w, y, -o), V3(-w, y, -o), stone, uv: (.zero, V2(w * 2, o - l)))
    for s in [Float(1), -1] {
        m.box(V3(s * w - 0.16, 0.08, -l - 0.16), V3(s * w + 0.16, 0.127, l + 0.16), edge)
        m.box(V3(-w, 0.08, s * l - 0.16), V3(w, 0.127, s * l + 0.16), edge)
    }
    scene.put(m)
    var top = Mesh()
    top.pane(V3(-w, 0, l), V3(w, 0, l), V3(w, 0, -l), V3(-w, 0, -l), sea)
    scene.put(top, casts: false)
    scene.waves = movingWaves("pool", s, at: 0)
    // A ring to float in, with a seam, a valve and drops of water on it.
    let white = scene.material(Material(.plain, V3(0.85, 0.83, 0.80), rough: 0.25, shine: 0.04, through: 0.25))
    let red = scene.material(Material(.plain, V3(0.85, 0.24, 0.20), rough: 0.25, shine: 0.04, through: 0.25))
    let drop = scene.material(Material(.plain, V3(0.62, 0.42, 0.40), rough: 0.04, shine: 0.05))
    var ring = solid(
        from: V3(-0.62, -0.13, -0.62), to: V3(0.62, 0.25, 0.62), cell: 0.0105,
        material: { Int((atan2($0.z, $0.x) / (.pi / 4) + 8).rounded(.down)) % 2 == 0 ? white : red }
    ) { p in
        let a = atan2(p.z, p.x)
        let r = simd_length(V2(p.x, p.z))
        // The skin is pulled in at the seams, and creased where it is bent the most.
        let crease = 0.0040 * sin(a * 58 + 3 * Noise.one(a * 5, 2, 8)) * simd_smoothstep(0.40, 0.28, r)
        let seam = 0.0045 * exp(-pow((r - 0.42) / 0.006, 2)) + 0.0035 * exp(-pow((r - 0.268) / 0.010, 2))
        return simd_length(V2(r - 0.42, p.y - 0.06)) - 0.155 + crease + seam
    }
    var valve = Mesh()
    valve.turned([V2(0.013, 0), V2(0.013, 0.016), V2(0.010, 0.020), V2(0.0001, 0.020)], white, sides: 20)
    ring.add(valve, place(V3(0.35, 0.200, 0.20)))
    var dice = Dice(4)
    for _ in 0..<130 {
        let a = dice(0, 2 * .pi)
        let up = dice(0.15, .pi - 0.15)
        let size = 0.0022 + 0.0050 * pow(dice.one(), 3)
        let out = 0.42 + cos(up) * 0.1555
        ring.ball(V3(cos(a) * out, 0.06 + sin(up) * 0.1555, sin(a) * out), V3(size, size * 0.8, size), drop, sides: 10)
    }
    for q in (s.values["rings"] as? [[NSNumber]] ?? [[-0.6, 1.2]]).map({ $0.map(\.floatValue) }) {
        // It drifts, turns and rocks a little.
        func afloat(_ t: Float) -> simd_float4x4 {
            place(
                V3(q[0] + 0.055 * t, 0.012 * sin(t * 1.7), q[1] - 0.075 * t), turn: 0.4 + 0.11 * t,
                lean: 0.022 + 0.014 * sin(t * 1.3), leanTo: t * 0.5)
        }
        scene.put(ring, afloat(0))
        scene.moving.append((scene.things.count - 1, afloat))
    }
    // Left on the stones: sandals, a towel, and the marks of wet feet from the water to the towel.
    if let q = s.list("sandals") {
        let sole = scene.material(Material(.plain, V3(0.34, 0.20, 0.10), rough: 0.8, bumps: 0.004, bump: 0.3))
        let rim = scene.material(Material(.plain, V3(0.055, 0.045, 0.04), rough: 0.7))
        for side in [Float(-1), 1] {
            var one = solid(
                from: V3(-0.08, -0.005, -0.17), to: V3(0.08, 0.04, 0.17), cell: 0.0035,
                material: { $0.y > 0.021 ? sole : rim }
            ) { p in
                let edge = footprint(V2(p.x * side, p.z), long: 0.27, wide: 0.100)
                return max(edge * 0.8, abs(p.y - 0.012 - 0.006 * p.z / 0.13) - 0.012)
            }
            let toe = V3(0.012 * side, 0.024, -0.082)
            for x in [Float(-0.043), 0.043] {
                let line = (0...10).map { n -> V3 in
                    let t = Float(n) / 10
                    return toe + (V3(x, 0.022, 0.035) - toe) * t + V3(0, 0.034 * sin(.pi * pow(t, 0.75)), 0)
                }
                one.tube(line, line.map { _ in 0.0055 }, rim, sides: 10)
            }
            scene.put(one, place(V3(q[0] + side * 0.075, 0.12, q[1] + side * 0.035), turn: q[2] + side * 0.13))
        }
    }
    if let q = s.list("towel") {
        let cloth = scene.material(Material(.plain, V3(0.80, 0.77, 0.70), rough: 0.95, bumps: 0.006, bump: 0.5))
        let band = scene.material(Material(.plain, V3(0.09, 0.22, 0.34), rough: 0.95, bumps: 0.006, bump: 0.5))
        // Stripes of sixteen cells, so that they change from one row of the mesh to the next.
        let cell: Float = 0.0075
        scene.put(
            solid(
                from: V3(-0.51, -0.02, -0.93), to: V3(0.51, 0.10, 0.93), cell: cell,
                material: { fmod($0.z + 0.93, 32 * cell) < 16 * cell ? band : cloth }
            ) { p in
                let fold = 0.050 * max(0, Noise.layers(p.x * 2.9 + 1.1 * p.z, p.z * 1.3, 3, 9)) + 0.004
                let bend = V2(p.x + 0.045 * Noise.one(p.z * 2.3, 1, 3), p.z + 0.05 * Noise.one(p.x * 2.6, 5, 4))
                let e = max(abs(bend.x) - 0.42, abs(bend.y) - 0.82)
                return max(e * 0.8, abs(p.y - fold) - 0.009) * 0.8
            }, place(V3(q[0], 0.128, q[1]), turn: q[2]))
    }
    let way = (s.values["wetFeet"] as? [[NSNumber]] ?? []).map { V2($0[0].floatValue, $0[1].floatValue) }
    for (n, step) in (way.count > 1 ? steps(along: way, pace: 0.62, seed: 5) : []).enumerated() {
        let turn = atan2(-step.way.x, -step.way.y)
        let mark = place(V3(step.at.x, 0.1225, step.at.y), turn: turn, size: V3(n % 2 == 0 ? 1 : -1, 1, 1))
        scene.put(sole(wet), mark, casts: false)
    }
    return scene
}

/// How far a point is outside the outline of a foot that is `long` and `wide`, toes towards -y.
func footprint(_ p: V2, long: Float, wide: Float) -> Float {
    let heel = simd_length(p - V2(-0.004, long * 0.30)) - wide * 0.34
    let ball = simd_length((p - V2(0.004, -long * 0.22)) / V2(1, 1.25)) - wide * 0.47
    let waist = Shape.box(V3(p.x - 0.008, p.y - long * 0.05, 0), V3(wide * 0.33, long * 0.26, 1), 0.02)
    return Shape.join(Shape.join(heel, waist, 0.018), ball, 0.022)
}

/// The mark of a wet, bare foot: heel, outer edge, ball and five toes.
func sole(_ material: Int) -> Mesh {
    var m = Mesh()
    func spot(_ x: Float, _ z: Float, _ wide: Float, _ long: Float, _ turn: Float = 0) {
        let line = (0..<28).map { n -> V3 in
            let a = Float(n) / 28 * 2 * .pi
            let r = 1 + 0.07 * Noise.one(a * 1.3, x * 40, 3)
            let q = V2(cos(a) * wide * r, sin(a) * long * r)
            return V3(x + q.x * cos(turn) - q.y * sin(turn), 0, z + q.x * sin(turn) + q.y * cos(turn))
        }
        let middle = m.point(V3(x, 0, z), V3(0, 1, 0))
        let rim = line.map { m.point($0, V3(0, 1, 0)) }
        for n in 0..<28 { m.triangle(middle, rim[(n + 1) % 28], rim[n], material) }
    }
    spot(0, 0.092, 0.029, 0.034)
    spot(0.013, 0.030, 0.020, 0.062, 0.08)
    spot(0.002, -0.052, 0.042, 0.034, -0.15)
    for (x, z, r) in [
        (-0.030, -0.108, 0.013), (-0.006, -0.112, 0.0085), (0.012, -0.106, 0.008), (0.027, -0.096, 0.0075),
        (0.040, -0.083, 0.007),
    ] as [(Float, Float, Float)] {
        spot(x, z, r, r * 1.15)
    }
    return m
}

func pier(_ s: Settings, _ cache: URL) -> Scene {
    var scene = Scene()
    let sea = scene.material(Material(.water))
    let board = scene.material(
        Material(.wood, V3(0.21, 0.165, 0.125), rough: 0.62, shine: 0.03, bumps: 0.150 / 0.14))
    let post = scene.material(Material(.plain, V3(0.10, 0.075, 0.055), bumps: 0.12, bump: 0.5))
    let size: Float = 60
    let waves = Waves(
        size: size, wind: s.number("wind", 5), towards: 1.9, height: s.number("ripples", 0.16), seed: 14)
    scene.waves = waves
    // Waves with a shape around the camera, painted ones beyond.
    let near = Land(n: 1537, size: 300) { x, z in
        let far = max(abs(x), abs(z)) / 150
        return waves.height(x, z, size: size) * (1 - simd_smoothstep(0.35, 1, far))
    }
    let middle = V3(0, 0, s.number("middle", -100))
    // Right before the camera the squares are small enough not to be seen.
    let around = s.list("near") ?? [0, 0]
    let close = inlay(near, around: V2(around[0], around[1] - middle.z), tiles: 4, finer: 5)
    scene.put(near.tiles(material: sea, at: middle, wanted: { !close.inside($0, $1) }), casts: false)
    scene.put(close.part.tiles(material: sea, at: middle + V3(close.centre.x, 0, close.centre.y)), casts: false)
    var m = Mesh()
    let f: Float = 60_000
    let a = middle.z - 149.9
    let b = middle.z + 149.9
    m.pane(V3(-f, 0, a), V3(f, 0, a), V3(f, 0, -f), V3(-f, 0, -f), sea)
    m.pane(V3(-f, 0, f), V3(f, 0, f), V3(f, 0, b), V3(-f, 0, b), sea)
    m.pane(V3(-f, 0, b), V3(-149.9, 0, b), V3(-149.9, 0, a), V3(-f, 0, a), sea)
    m.pane(V3(149.9, 0, b), V3(f, 0, b), V3(f, 0, a), V3(149.9, 0, a), sea)
    scene.put(m, casts: false)
    if s.whole("pier", 1) > 0 {
        var p = Mesh()
        var d = Dice(5)
        let long = s.number("long", 46)
        let y: Float = 1.7
        let half: Float = 1.25
        var z: Float = 6
        while z > -long {
            let tilt = d.bell() * 0.006
            p.box(V3(-half + d.bell() * 0.03, y - 0.05, z - 0.135), V3(half + d.bell() * 0.03, y + tilt, z), board)
            z -= 0.150
        }
        for x in [-half + 0.25, half - 0.25] {
            p.beam(V3(x, y - 0.17, 6), V3(x, y - 0.17, -long), 0.14, 0.22, post)
        }
        var k: Float = 4
        while k > -long {
            for x in [-half - 0.02, half + 0.02] {
                let high = y + 0.95 + d.bell() * 0.05
                p.tube(
                    [V3(x, -4, k), V3(x + d.bell() * 0.03, high, k + d.bell() * 0.03)], [0.13, 0.115], post,
                    sides: 12, closed: true)
            }
            p.beam(V3(-half, y - 0.35, k), V3(half, y - 0.35, k), 0.12, 0.2, post)
            k -= 3.6
        }
        for x in [-half - 0.02, half + 0.02] {
            var q: Float = 4
            while q > -long + 3.7 {  // rope between the posts
                let line = (0...12).map { n -> V3 in
                    let t = Float(n) / 12
                    return V3(x, y + 0.82 - 0.24 * sin(.pi * t), q - 3.6 * t)
                }
                p.tube(line, line.map { _ in 0.018 }, post, sides: 6)
                q -= 3.6
            }
        }
        // A lamp at the end.
        let glass = scene.material(
            Material(.plain, V3(0, 0, 0), glow: V3(1, 0.66, 0.34) * s.number("lamp", 0), lamp: true))
        p.tube(
            [V3(half - 0.2, y, -long + 0.6), V3(half - 0.2, y + 2.7, -long + 0.6)], [0.05, 0.04], post, sides: 8)
        p.ball(V3(half - 0.2, y + 2.82, -long + 0.6), V3(0.13, 0.15, 0.13), glass, sides: 14)
        p.box(V3(half - 0.4, y + 2.96, -long + 0.4), V3(half, y + 3.0, -long + 0.8), post)
        if s.number("lamp", 0) > 0 {
            scene.lamps.append(
                Lamp(ball: V3(half - 0.2, y + 2.82, -long + 0.6), 0.14, V3(1, 0.66, 0.34) * s.number("lamp") * 0.06)
            )
        }
        scene.put(p)
        scene.ground = { _, _ in y }
    }
    if let q = s.list("lighthouse") {  // x, z, height
        let rock = highland(
            "skerry", seed: 51, width: 900, top: 60, steep: 1.3, cut: 0.30, fine: 1025, cache: cache
        ) { x, z in max(0, 1 - 2.6 * simd_length(V2(x, z * 1.3))) + 0.02 }
        var land = rock
        land.soften(1)
        let top = land.h.max()!
        let foot = land.h.min()! + 9
        for j in 0..<land.n {
            for i in 0..<land.n {  // only the middle stands out of the sea
                let r = simd_length(V2(Float(i), Float(j)) / Float(land.n - 1) - 0.5)
                land.h[j * land.n + i] =
                    (land.h[j * land.n + i] - foot) / (top - foot) * 27 - 5 - 60 * simd_smoothstep(0.26, 0.40, r)
            }
        }
        let stone = scene.material(
            Material(.mountain, V3(0.26, 0.225, 0.19), bumps: 0.035, bump: 1, glow: V3(9000, 100, 5)))
        scene.put(land.tiles(material: stone, at: V3(q[0], 0, q[1])))
        let y = land.at(0, 0) - 1
        let h = q[2]
        let white = scene.material(Material(.plain, V3(0.74, 0.72, 0.68), rough: 0.7, bumps: 1.2, bump: 0.03))
        let red = scene.material(Material(.plain, V3(0.45, 0.04, 0.03), rough: 0.6))
        let iron = scene.material(Material(.plain, V3(0.05, 0.05, 0.05)))
        let fire = scene.material(
            Material(.plain, V3(0, 0, 0), glow: V3(1, 0.80, 0.50) * s.number("beam", 60), lamp: true))
        var t = Mesh()
        let r: Float = h * 0.115
        t.turned(
            (0...24).map { n -> V2 in
                let v = Float(n) / 24
                return V2(r * (1 - 0.36 * v) + 0.12 * r * exp(-v * 14), h * 0.80 * v)
            }, white, sides: 48
        ) { $0 >= 9 && $0 < 15 ? red : white }
        let g = h * 0.80
        t.turned([V2(0.05, g), V2(r * 0.95, g), V2(r * 0.95, g + 0.25), V2(0.05, g + 0.25)], iron, sides: 40)
        for k in 0..<20 {
            let a = Float(k) / 20 * 2 * .pi
            t.tube(
                [V3(cos(a) * r * 0.9, g + 0.2, sin(a) * r * 0.9), V3(cos(a) * r * 0.9, g + 1.3, sin(a) * r * 0.9)],
                [0.03, 0.03], iron, sides: 5)
        }
        t.turned([V2(r * 0.9, g + 1.26), V2(r * 0.93, g + 1.32)], iron, sides: 40)
        for k in 0..<10 {
            let a = Float(k) / 10 * 2 * .pi
            t.tube(
                [V3(cos(a) * r * 0.5, g + 0.2, sin(a) * r * 0.5), V3(cos(a) * r * 0.5, g + 2.7, sin(a) * r * 0.5)],
                [0.05, 0.05], iron, sides: 5)
        }
        t.turned(
            [V2(r * 0.62, g + 2.65), V2(r * 0.56, g + 3.1), V2(r * 0.25, g + 3.9), V2(0.02, g + 4.3)], red,
            sides: 40)
        t.ball(V3(0, g + 1.6, 0), V3(0.5, 0.75, 0.5), fire, sides: 16)
        scene.put(t, place(V3(q[0], y, q[1])))
        scene.lamps.append(Lamp(ball: V3(q[0], y + g + 1.6, q[1]), 0.8, V3(1, 0.80, 0.50) * s.number("beam", 60)))
        cabin(
            &scene, at: V3(q[0] + 13, land.at(13, 5) - 0.6, q[1] + 5), turn: 1.2, size: V3(5.5, 2.7, 8.5),
            glow: s.number("home", 1.2), paint: V3(0.70, 0.68, 0.63), snowy: false)
    }
    let dark = scene.material(Material(.plain, V3(0.025, 0.025, 0.03)))
    for (n, one) in (s.values["people"] as? [[NSNumber]] ?? []).enumerated() {
        let q = one.map(\.floatValue)
        scene.put(
            person(
                height: q[3], stride: 0.2, arms: 0.12, pose: q.count > 4 ? Pose(rawValue: Int(q[4]))! : .stands,
                longHair: n % 2 == 1, coatMaterial: dark, legMaterial: dark, skinMaterial: dark),
            place(V3(q[0], 1.7, q[1]), turn: q[2]))
    }
    return scene
}
