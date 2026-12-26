// Trees: a beech wood in October fog, and a lake with firs around it.
import Foundation
import simd

/// A broad tree: a smooth trunk, boughs that fork, and leaves in sprays at their ends.
func beech(_ seed: Int, _ bark: Int, _ leaf: Int, high: Float, leaves: Int) -> Mesh {
    var m = Mesh()
    var d = Dice(seed)
    var tips: [(V3, V3)] = []
    func grow(_ from: V3, _ way: V3, _ long: Float, _ thick: Float, _ depth: Int) {
        var p = from
        var w = way
        var line = [from]
        let steps = depth == 0 ? 16 : 6
        var radii = [thick * (depth == 0 ? 1.35 : 1)]
        for n in 1...steps {
            w = simd_normalize(
                w + V3(d.bell(), d.bell() * 0.4, d.bell()) * (depth == 0 ? 0.035 : 0.15)
                    + V3(0, depth == 0 ? 0.03 : 0.05, 0))
            p += w * long / Float(steps)
            line.append(p)
            let t = Float(n) / Float(steps)
            radii.append(thick * (1 - (depth == 0 ? 0.55 : 0.62) * t) * (depth == 0 && n < 2 ? 1.10 : 1))
            if depth == 0 && t > 0.42 || depth > 0 && depth < 3 && t > 0.30 {
                for _ in 0..<(depth == 0 ? 2 : (d.one() < 0.75 ? 1 : 2)) {
                    let a = d(0, 6.283)
                    let side = around(w, a)
                    let out = simd_normalize(w * d(0.35, 0.75) + side)
                    grow(
                        p, out, long * (depth == 0 ? d(0.20, 0.36) * (1.35 - t * 0.6) : d(0.35, 0.6)),
                        radii[n] * d(0.32, 0.52), depth + 1)
                }
            }
            if depth >= 2 || (depth == 1 && t > 0.6) { tips.append((p, w)) }
        }
        m.tube(line, radii, bark, sides: depth == 0 ? 20 : (depth == 1 ? 8 : 5))
    }
    func around(_ w: V3, _ a: Float) -> V3 {
        let x = simd_normalize(simd_cross(w, abs(w.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0)))
        let z = simd_cross(w, x)
        return x * cos(a) + z * sin(a)
    }
    grow(V3(0, -0.4, 0), V3(0, 1, 0), high, high * 0.0135, 0)
    for _ in 0..<leaves {
        let (p, w) = tips[Int(d.one() * Float(tips.count - 1))]
        let c = p + V3(d.bell(), d.bell() * 0.45, d.bell()) * 0.62
        let long = d(0.07, 0.125)
        let u = simd_normalize(w * 0.4 + V3(d.bell(), d.bell() * 0.4 - 0.15, d.bell())) * long
        let n = simd_normalize(V3(d.bell() * 0.7, 1, d.bell() * 0.7))
        let v = simd_normalize(simd_cross(u, n)) * long * 0.52
        let i = m.point(c - u, n)
        let j = m.point(c - v, n)
        let k = m.point(c + u, n)
        let e = m.point(c + v, n)
        m.quad(i, j, k, e, leaf)
    }
    return m
}

/// A fir: whorls of boughs that hang under their own needles.
func fir(_ seed: Int, _ bark: Int, _ needle: Int, high: Float, fine: Int, snow: Int? = nil) -> Mesh {
    var m = Mesh()
    var d = Dice(seed)
    m.tube(
        (0...8).map { V3(0, high * Float($0) / 8, 0) }, (0...8).map { high * 0.0115 * (1.05 - Float($0) / 8) },
        bark, sides: 8)
    let wide = high * d(0.15, 0.20)
    var y = high * 0.10
    while y < high * 0.985 {
        let t = y / high
        let reach = wide * pow(1 - t, 0.80) * d(0.82, 1.12) + 0.12
        let count = 5 + Int(d(0, 2.9))
        let turn = d(0, 6.28)
        for k in 0..<count {
            let a = turn + Float(k) / Float(count) * 2 * .pi + d.bell() * 0.12
            let side = V3(cos(a), 0, sin(a))
            let long = reach * d(0.75, 1.12)
            let droop = 0.16 + 0.42 * (1 - t)
            func at(_ u: Float) -> V3 {
                V3(0, y, 0) + side * long * u + V3(0, long * (0.20 * u - droop * u * u + 0.13 * u * u * u), 0)
            }
            let across = V3(-side.z, 0, side.x)
            let sprays = max(3, Int(Float(fine) * long / wide))
            for n in 1...sprays {
                let u = Float(n) / Float(sprays)
                let p = at(u)
                let way = simd_normalize(at(min(1, u + 0.05)) - at(u - 0.05))
                let out = (0.30 * long * (1 - 0.72 * u) + 0.06) * d(0.7, 1.2)
                for s in [Float(1), -1] {
                    let tip = p + across * s * out + way * out * 0.65 - V3(0, out * d(0.10, 0.34), 0)
                    let mid = simd_mix(p, tip, V3(repeating: 0.5)) + V3(0, out * 0.05, 0)
                    let w = way * out * 0.17 + V3(0, 0.012, 0)
                    let normal = simd_normalize(V3(0, 1, 0) + across * s * 0.35 + side * 0.35)
                    let i = m.point(p - w * 0.5, normal)
                    let j = m.point(mid - w, normal)
                    let c = m.point(tip, normal)
                    let e = m.point(mid + w, normal)
                    m.triangle(i, j, e, needle)
                    m.triangle(j, c, e, needle)
                    let hang = V3(0, -out * 0.22, 0)  // needles under the spray
                    let f = m.point(p, across)
                    let g = m.point(tip, across)
                    let h = m.point(mid + hang, across)
                    m.triangle(f, g, h, needle)
                    if let snow, d.one() < 0.75 {
                        let q = V3(0, 0.02, 0)
                        let a1 = m.point(p - w * 0.42 + q, normal)
                        let a2 = m.point(mid - w * 0.75 + q, normal)
                        let a3 = m.point(simd_mix(mid, tip, V3(repeating: 0.7)) + q, normal)
                        let a4 = m.point(mid + w * 0.75 + q, normal)
                        m.triangle(a1, a2, a4, snow)
                        m.triangle(a2, a3, a4, snow)
                    }
                }
            }
        }
        y += high * 0.017 * (1.25 - 0.55 * t) * d(0.8, 1.2)
    }
    return m
}

func forest(_ s: Settings) -> Scene {
    var scene = Scene()
    var d = Dice(s.whole("seed", 141))
    let bark = scene.material(Material(.bark, V3(0.20, 0.185, 0.165), bumps: 1.2, bump: 0.35))
    let soil = scene.material(Material(.litter, V3(1, 1, 1)))
    let gold = scene.material(Material(.leaf, V3(0.74, 0.44, 0.06), rough: 0.5, shine: 0.03, through: 0.62))
    func bend(_ z: Float) -> Float { 3.2 * sin(z / 21) + 1.4 * sin(z / 8.5 + 1) }  // the path
    func height(_ x: Float, _ z: Float) -> Float {
        let off = abs(x - bend(z))
        let path = 1 - simd_smoothstep(0.8, 2.0, off)
        return 2.6 * Noise.layers(x / 38, z / 38, 3, 142) + 0.32 * Noise.layers(x / 5, z / 5, 4, 143)
            * (1 - path * 0.8) - 0.16 * path + 0.0015 * off * off
    }
    let ground = Land(n: 1025, size: 220, height)
    scene.put(ground.tiles(material: soil))
    scene.ground = { ground.at($0, $1) }
    let leaves = s.whole("leaves", 42_000)
    let kinds = (0..<6).map { scene.mesh(beech(150 + $0, bark, gold, high: 21 + Float($0) * 1.6, leaves: leaves)) }
    var trunks: [V2] = []
    var tries = 0
    while trunks.count < s.whole("trees", 420), tries < 20_000 {
        tries += 1
        let x = d(-100, 100)
        let z = d(-105, 100)
        if abs(x - bend(z)) < 2.1 || trunks.contains(where: { simd_distance($0, V2(x, z)) < 3.0 }) { continue }
        if let q = s.list("clear"), simd_distance(V2(x, z), V2(q[0], q[1])) < q[2] { continue }
        trunks.append(V2(x, z))
        let k = d(0.70, 1.2)
        let warm = d.one()
        scene.put(
            kinds[Int(d(0, 5.99))],
            place(
                V3(x, ground.at(x, z) - 0.15, z), turn: d(0, 6.28), size: V3(k, k * d(0.9, 1.1), k),
                lean: d(0, 0.06), leanTo: d(0, 6)),
            tint: V4(simd_mix(V3(0.75, 0.95, 0.75), V3(1.25, 0.82, 0.45), V3(repeating: warm)), 1),
            seed: trunks.count)
    }
    // Leaves that lie on top, by the armful: curled, on their sides, one over the other.
    let dead = scene.material(Material(.leaf, V3(0.47, 0.275, 0.105), rough: 0.95, through: 0.25))
    func leaf(_ m: inout Mesh, _ at: V3, _ kind: Int, long: Float, turn: Float, lean: Float, curl: Float) {
        let t = place(at, turn: turn, lean: lean, leanTo: turn * 3)
        let up = V3(0, 1, 0)
        func p(_ x: Float, _ y: Float, _ z: Float) -> UInt32 {
            let q = t * V4(x * long, y * long, z * long, 1)
            return m.point(V3(q.x, q.y, q.z), up)
        }
        let tip = p(1, 0.25 * curl, 0)
        let foot = p(-1, 0.10 * curl, 0)
        for s in [Float(1), -1] {
            let a = p(-0.45, 0.16 + 0.35 * curl, 0.42 * s)
            let b = p(0.40, 0.14 + 0.45 * curl, 0.40 * s)
            let c = p(0, 0, 0)
            for (i, j, k) in [(foot, a, c), (a, b, c), (b, tip, c)] {
                if s > 0 { m.triangle(i, j, k, kind) } else { m.triangle(i, k, j, kind) }
            }
        }
    }
    let heaps = (0..<6).map { _ -> Int in
        var m = Mesh()
        for _ in 0..<130 {
            let a = d(0, 6.28)
            let r = 0.75 * d.one().squareRoot()
            leaf(
                &m, V3(cos(a) * r, d(0.004, 0.035), sin(a) * r), dead, long: d(0.028, 0.055), turn: d(0, 6.28),
                lean: d(0, 0.7), curl: d(-0.3, 1))
        }
        m.smooth()
        return scene.mesh(m)
    }
    let middle = s.list("heaps") ?? [0, 0]
    for _ in 0..<5200 {
        let x = middle[0] + d(-22, 22)
        let z = middle[1] + d(-34, 34)
        let n = ground.normal(x, z)
        scene.put(
            heaps[Int(d(0, 5.99))],
            place(
                V3(x, ground.at(x, z), z), turn: d(0, 6.28), lean: acos(min(1, n.y)), leanTo: atan2(n.x, n.z)),
            tint: V4(simd_mix(V3(1.5, 1.05, 0.6), V3(0.55, 0.42, 0.34), V3(repeating: d.one())), 1),
            seed: Int(d(0, 999)), casts: false)
    }
    var one = Mesh()
    leaf(&one, .zero, dead, long: 0.05, turn: 0, lean: 0, curl: 0.6)
    one.smooth()
    let fallen = scene.mesh(one)
    for _ in 0..<s.whole("falling", 40) {
        let x = d(-5, 5)
        let z = d(-22, 8)
        scene.put(
            fallen,
            place(
                V3(x, ground.at(x, z) + d(0.5, 6), z), turn: d(0, 6.28), size: V3(repeating: 0.8), lean: d(0, 3),
                leanTo: d(0, 6)), tint: V4(1.1, 0.85, 0.5, 1))
    }
    let coat = [V3(0.42, 0.045, 0.03), V3(0.05, 0.07, 0.10), V3(0.40, 0.27, 0.05)].map {
        scene.material(Material(.plain, $0, rough: 0.8, bumps: 0.1, bump: 0.15))
    }
    let dark = scene.material(Material(.plain, V3(0.03, 0.032, 0.04), bumps: 0.1, bump: 0.1))
    let hair = scene.material(Material(.plain, V3(0.05, 0.03, 0.02)))
    for q in (s.values["people"] as? [[NSNumber]] ?? []).map({ $0.map(\.floatValue) }) {  // z, turn, height, coat, off the path
        let x = bend(q[0]) + q[4]
        scene.put(
            person(
                height: q[2], stride: 0.24, arms: 0.16, hood: q[3] == 2, coatMaterial: coat[Int(q[3])],
                legMaterial: dark, skinMaterial: hair), place(V3(x, ground.at(x, q[0]) - 0.02, q[0]), turn: q[1]))
    }
    return scene
}

/// Still water before anybody is up: a jetty, a rowing boat, firs in the mist.
func lake(_ s: Settings, _ cache: URL) -> Scene {
    var scene = Scene()
    var d = Dice(s.whole("seed", 161))
    let bark = scene.material(Material(.bark, V3(0.12, 0.09, 0.07), bumps: 3))
    let needle = scene.material(Material(.leaf, V3(0.026, 0.046, 0.022), rough: 0.6, shine: 0.03, through: 0.18))
    let sea = scene.material(Material(.water))
    let meadow = scene.material(
        Material(.mountain, V3(0.13, 0.12, 0.115), bumps: 0.3, bump: 0.8, glow: V3(9000, 500, 5), extra: 9000))
    let hills = highland("lake", seed: 162, width: 8000, top: 900, steep: 0.75, cut: 0.09, fine: 1025, cache: cache)
    { x, z in
        let hole = simd_length(
            V2(x * 1.5, z + 0.02) + 0.03
                * V2(Noise.layers(x * 9, z * 9, 3, 163), Noise.layers(x * 9, z * 9, 3, 164)))
        return simd_smoothstep(0.10, 0.34, hole) * (0.6 + 0.7 * Noise.layers(x * 6, z * 6, 3, 165))
            * simd_smoothstep(-0.5, -0.45, -abs(x)) * simd_smoothstep(-0.5, -0.45, -abs(z))
    }
    let sink: Float = s.number("sink", 85)
    scene.put(hills.tiles(material: meadow, at: V3(0, -sink, 0)))
    // The far bank, near enough for single trees to stand out of the mist.
    func bank(_ x: Float, _ z: Float) -> Float {
        let r = simd_length(V2(x * 0.72, z + 40))
        let edge = 92 + 400 * simd_smoothstep(-10, 60, z) + 34 * Noise.layers(x / 90, z / 90, 3, 167)
        return simd_clamp((r - edge) * 0.10, -3, 9) + 0.6 * Noise.layers(x / 14, z / 14, 3, 168)
    }
    let shore = Land(n: 513, size: 700, bank)
    scene.put(shore.tiles(material: meadow, at: V3(0, 0, -40), wanted: { x, z in simd_length(V2(x, z)) > 40 }))
    var m = Mesh()
    m.pane(V3(-4000, 0, 4000), V3(4000, 0, 4000), V3(4000, 0, -4000), V3(-4000, 0, -4000), sea)
    scene.put(m, casts: false)
    scene.waves = Waves(size: 14, wind: 1.2, towards: 0.5, height: s.number("ripples", 0.0035), seed: 31)
    let kinds = (0..<5).map { scene.mesh(fir(170 + $0, bark, needle, high: 20, fine: 11)) }
    var count = 0
    var tries = 0
    for _ in 0..<5200 {
        let x = d(-340, 340)
        let z = d(-340, 60)
        let y = shore.at(x, z)
        guard y > 0.5, z < 10 || abs(x) > 60, Noise.layers(x / 60, z / 60, 2, 169) > -0.35 else { continue }
        let k = d(0.45, 1.25) * (y < 1.4 ? 0.7 : 1)
        scene.put(
            kinds[Int(d(0, 4.99))],
            place(
                V3(x, y - 0.3, z - 40), turn: d(0, 6.28), size: V3(k * d(0.85, 1.15), k, k * d(0.85, 1.15)),
                lean: d(0, 0.03), leanTo: d(0, 6)), tint: V4(V3(1, 1, 1) * d(0.7, 1.3), 1), seed: tries)
    }
    while count < s.whole("trees", 9000), tries < 200_000 {
        tries += 1
        let a = d(0, 6.283)
        let r = 260 + 2600 * pow(d.one(), 1.6)
        let x = cos(a) * r
        let z = sin(a) * r
        let y = hills.at(x, z) - sink
        guard y > 0.8, y < 520 + 90 * d.bell(), hills.normal(x, z).y > 0.6 else { continue }
        if Noise.layers(x / 130, z / 130, 3, 166) < -0.12 { continue }
        count += 1
        let k = d(0.55, 1.35)
        scene.put(
            kinds[Int(d(0, 4.99))],
            place(V3(x, y - 0.4, z), turn: d(0, 6.28), size: V3(k * d(0.85, 1.15), k, k * d(0.85, 1.15))),
            tint: V4(V3(1, 1, 1) * d(0.7, 1.3), 1), seed: count)
    }
    let q = s.list("jetty") ?? [0, 12, 17]
    let board = scene.material(
        Material(.plain, V3(0.17, 0.145, 0.12), rough: 0.75, shine: 0.03, bumps: 0.08, bump: 0.35))
    let post = scene.material(Material(.plain, V3(0.085, 0.07, 0.055), bumps: 0.12, bump: 0.4))
    var j = Mesh()
    var z = q[1]
    while z > q[1] - q[2] {
        j.box(
            V3(q[0] - 0.8 + d.bell() * 0.02, 0.42, z - 0.135),
            V3(q[0] + 0.8 + d.bell() * 0.02, 0.465 + d.bell() * 0.004, z), board)
        z -= 0.148
    }
    for x in [q[0] - 0.66, q[0] + 0.66] {
        j.beam(V3(x, 0.34, q[1]), V3(x, 0.34, q[1] - q[2]), 0.09, 0.15, post)
        var k = q[1] - 0.6
        while k > q[1] - q[2] {
            j.tube(
                [
                    V3(x + (x > q[0] ? 0.16 : -0.16), -2, k),
                    V3(x + (x > q[0] ? 0.16 : -0.16), 0.82 + d.bell() * 0.05, k),
                ], [0.075, 0.07], post, sides: 10, closed: true)
            k -= 2.9
        }
    }
    scene.put(j)
    if let b = s.list("boat") {  // x, z, turn
        let hull = scene.material(
            Material(.plain, V3(0.24, 0.10, 0.055), rough: 0.4, shine: 0.04, bumps: 0.09, bump: 0.12))
        let inside = scene.material(Material(.plain, V3(0.30, 0.20, 0.11), rough: 0.7, bumps: 0.08, bump: 0.2))
        var o = Mesh()
        let rows = 40
        var rings: [[UInt32]] = []
        var inner = rings
        func half(_ t: Float) -> Float {
            0.62 * pow(max(0, 1 - pow(max(0, t + 0.15) / 1.15, 2.4)), 0.75)
                * (t < -0.15 ? 1 - 0.18 * pow((-t - 0.15) / 0.85, 2) : 1) + 0.012
        }
        for n in 0...rows {
            let t = Float(n) / Float(rows) * 2 - 1
            let w = half(t)
            let up = 0.40 + 0.14 * t * t + (t > 0 ? 0.20 * t * t * t : 0)
            let rake = 0.62 * pow(max(0, t), 3)  // the bow leans out over the water
            let z = t * 1.95
            rings.append(
                [
                    V3(-w, up, z), V3(-w * 0.94, up * 0.45, z), V3(-w * 0.62, 0.0, z), V3(0, -0.06, z),
                    V3(w * 0.62, 0.0, z), V3(w * 0.94, up * 0.45, z), V3(w, up, z),
                ].map { o.point($0 + V3(0, 0, rake * $0.y), .zero) })
            inner.append(
                [
                    V3(-w * 0.93, up, z), V3(-w * 0.87, up * 0.45, z), V3(-w * 0.55, 0.05, z), V3(0, 0.02, z),
                    V3(w * 0.55, 0.05, z), V3(w * 0.87, up * 0.45, z), V3(w * 0.93, up, z),
                ].map { o.point($0 + V3(0, 0, rake * $0.y), .zero) })
        }
        for n in 0..<rows {
            for k in 0..<6 {
                o.quad(rings[n][k], rings[n][k + 1], rings[n + 1][k + 1], rings[n + 1][k], hull)
                o.quad(inner[n][k], inner[n + 1][k], inner[n + 1][k + 1], inner[n][k + 1], inside)
            }
            for k in [0, 6] { o.quad(rings[n][k], rings[n + 1][k], inner[n + 1][k], inner[n][k], inside) }
        }
        for k in 0..<6 { o.quad(rings[0][k], inner[0][k], inner[0][k + 1], rings[0][k + 1], hull) }
        o.smooth()
        o.pane(
            V3(-half(-1), -0.02, -1.95), V3(-half(-1), 0.58, -1.95), V3(half(-1), 0.58, -1.95),
            V3(half(-1), -0.02, -1.95), hull)
        o.tube([V3(0, -0.08, 1.88), V3(0, 0.35, 2.16), V3(0, 0.80, 2.44)], [0.028, 0.026, 0.024], hull, sides: 8)  // the stem
        for z in [-1.35, -0.25, 0.85] as [Float] {
            o.box(V3(-half(z / 1.95) * 0.92, 0.27, z - 0.12), V3(half(z / 1.95) * 0.92, 0.30, z + 0.12), inside)
        }
        for x in [Float(-0.12), 0.14] {
            o.tube([V3(x, 0.33, -1.5), V3(x * 0.6, 0.36, 1.2)], [0.02, 0.02], board, sides: 8)
            o.box(V3(x * 0.6 - 0.055, 0.35, 1.15), V3(x * 0.6 + 0.055, 0.368, 1.68), board)
        }
        scene.put(o, place(V3(b[0], -0.07, b[1]), turn: b[2], lean: 0.02))
        let rope = scene.material(Material(.plain, V3(0.35, 0.30, 0.22)))
        var r = Mesh()
        let turned = simd_quatf(angle: b[2], axis: V3(0, 1, 0))
        let bow = V3(b[0], 0.60, b[1]) + turned.act(V3(0, 0, 2.36))
        let to = V3(q[0] + (b[0] > q[0] ? 0.82 : -0.82), 0.70, s.number("moor", q[1] - 9))
        let line = (0...14).map { n -> V3 in
            let t = Float(n) / 14
            return simd_mix(bow, to, V3(repeating: t)) - V3(0, 0.30 * sin(.pi * t), 0)
        }
        r.tube(line, line.map { _ in 0.011 }, rope, sides: 6)
        scene.put(r)
    }
    let coat = scene.material(Material(.plain, V3(0.36, 0.20, 0.03), bumps: 0.1, bump: 0.1))
    let dark = scene.material(Material(.plain, V3(0.03, 0.03, 0.04)))
    let hair = scene.material(Material(.plain, V3(0.05, 0.03, 0.02)))
    for p in (s.values["people"] as? [[NSNumber]] ?? []).map({ $0.map(\.floatValue) }) {
        scene.put(
            person(
                height: p[3], stride: 0.05, arms: 0.02, hood: true, coatMaterial: coat, legMaterial: dark,
                skinMaterial: hair), place(V3(p[0], 0.45, p[1]), turn: p[2]))
    }
    return scene
}
