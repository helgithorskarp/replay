// Red cabins by a winter fjord.
import Foundation
import simd

/// A fisherman's cabin: painted boards, white corners, lit windows, a roof under snow.
func cabin(
    _ scene: inout Scene, at p: V3, turn: Float, size: V3 = V3(5.2, 2.7, 7.4), glow: Float,
    paint: V3 = V3(0.36, 0.035, 0.025), stilts: Float = 0, snowy: Bool = true, dark unlit: Set<Int> = []
) {
    let wall = scene.material(Material(.plank, paint, bumps: 0.17))
    let white = scene.material(Material(.plain, V3(0.72, 0.72, 0.70), rough: 0.6))
    let dark = scene.material(Material(.plain, V3(0.05, 0.045, 0.04)))
    let snow = scene.material(Material(.plain, V3(0.88, 0.90, 0.94), rough: 0.7, bumps: 0.25, bump: 0.14))
    let light = V3(1.0, 0.60, 0.27) * glow
    let pane = scene.material(Material(.pane, glow: light, lamp: true))
    let black = scene.material(Material(.plain, V3(0.02, 0.022, 0.03), rough: 0.08, shine: 0.05))
    let post = scene.material(Material(.plain, V3(0.10, 0.08, 0.06), bumps: 0.1, bump: 0.4))
    var m = Mesh()
    let w = size.x / 2
    let h = size.y
    let d = size.z / 2
    let ridge = h + w * 0.80
    let turned = simd_quatf(angle: turn, axis: V3(0, 1, 0))
    m.pane(V3(-w, 0, d), V3(w, 0, d), V3(w, h, d), V3(-w, h, d), wall, uv: (.zero, V2(size.x, h)))
    m.pane(V3(w, 0, -d), V3(-w, 0, -d), V3(-w, h, -d), V3(w, h, -d), wall, uv: (.zero, V2(size.x, h)))
    m.pane(V3(w, 0, d), V3(w, 0, -d), V3(w, h, -d), V3(w, h, d), wall, uv: (.zero, V2(size.z, h)))
    m.pane(V3(-w, 0, -d), V3(-w, 0, d), V3(-w, h, d), V3(-w, h, -d), wall, uv: (.zero, V2(size.z, h)))
    for s in [Float(1), -1] {  // gables
        let n = V3(0, 0, s)
        let a = m.point(V3(-w * s, h, d * s), n, V2(0, h))
        let b = m.point(V3(w * s, h, d * s), n, V2(size.x, h))
        let c = m.point(V3(0, ridge, d * s), n, V2(w, ridge))
        m.triangle(a, b, c, wall)
    }
    for (x, z) in [(-w, d), (w, d), (-w, -d), (w, -d)] {
        m.box(V3(x - 0.08, 0, z - 0.08), V3(x + 0.08, h, z + 0.08), white)
    }
    // The roof, and as much snow as it will carry.
    let over: Float = 0.38
    let long = d + 0.42
    for s in [Float(1), -1] {
        let low = V3(s * (w + over), h - over * 0.80 + 0.05, 0)
        let top = V3(0, ridge + 0.05, 0)
        m.beam(low + V3(0, 0, -long), low + V3(0, 0, long), 0.10, 0.16, white)
        m.beam(V3(low.x, low.y, long), V3(0, top.y + 0.02, long), 0.06, 0.20, white)
        m.beam(V3(low.x, low.y, -long), V3(0, top.y + 0.02, -long), 0.06, 0.20, white)
        let a = V3(low.x, low.y, long)
        let b = V3(low.x, low.y, -long)
        let c = V3(0, top.y, -long)
        let e = V3(0, top.y, long)
        if s > 0 { m.pane(a, b, c, e, dark) } else { m.pane(b, a, e, c, dark) }
    }
    if snowy {
        let slope = atan(Float(0.80))
        m.add(
            solid(
                from: V3(-w - 0.7, h - 0.6, -long - 0.2), to: V3(w + 0.7, ridge + 0.8, long + 0.2), cell: 0.07,
                material: { _ in snow }
            ) { q in
                let thick = 0.17 + 0.035 * Noise.layers(q.x * 0.9, q.z * 0.7, 3, 5)
                func slab(_ s: Float) -> Float {
                    let mid = V3(s * (w + over) / 2, (h - over * 0.80 + ridge) / 2 + 0.22, 0)
                    let r = q - mid
                    let c = cos(slope)
                    let k = sin(slope) * s
                    let u = r.x * c - r.y * k
                    let v = r.x * k + r.y * c
                    let half = (w + over) / 2 / c + 0.02
                    return Shape.box(V3(u, v, r.z), V3(half, thick, long + 0.03), 0.13)
                }
                return Shape.join(slab(1), slab(-1), 0.16)
            })
    }
    m.box(V3(w * 0.3, ridge - 0.7, -0.35), V3(w * 0.3 + 0.55, ridge + 0.75, 0.2), dark)
    if snowy { m.ball(V3(w * 0.3 + 0.275, ridge + 0.78, -0.07), V3(0.34, 0.14, 0.34), snow, sides: 14) }
    /// A window in a wall: centre, along the wall, outwards.
    var count = 0
    func window(_ c: V3, _ along: V3, _ out: V3, _ width: Float, _ height: Float) {
        let isLit = glow > 0 && !unlit.contains(count)
        count += 1
        let a = along * width / 2
        let u = V3(0, height / 2, 0)
        let o = out * 0.03
        m.pane(c - a - u + o, c + a - u + o, c + a + u + o, c - a + u + o, isLit ? pane : black)
        let f = out * 0.055
        for s in [Float(1), -1] {
            m.beam(c + s * a - u * 1.08 + f, c + s * a + u * 1.08 + f, 0.10, 0.07, white)
            m.beam(c - a * 1.1 + s * u + f, c + a * 1.1 + s * u + f, 0.07, 0.11, white)
        }
        m.beam(c - u + f, c + u + f, 0.045, 0.05, white)
        m.beam(c - a + u * 0.28 + f, c + a + u * 0.28 + f, 0.05, 0.045, white)
        if snowy {
            m.ball(
                c - u * 1.12 + out * 0.10,
                V3(abs(a.x) + 0.05 + abs(out.x) * 0.06, 0.045, abs(a.z) + 0.05 + abs(out.z) * 0.06), snow, sides: 12
            )
        }
        guard isLit else { return }
        scene.lamps.append(Lamp(pane: p + turned.act(c + out * 0.12), turned.act(a), turned.act(u), light * 0.62))
    }
    window(V3(-w * 0.48, 1.45, d), V3(1, 0, 0), V3(0, 0, 1), 1.0, 1.15)
    window(V3(w * 0.48, 1.45, d), V3(1, 0, 0), V3(0, 0, 1), 1.0, 1.15)
    window(V3(0, h + 0.75, d), V3(1, 0, 0), V3(0, 0, 1), 0.75, 0.85)
    window(V3(w, 1.45, d * 0.45), V3(0, 0, -1), V3(1, 0, 0), 1.0, 1.15)
    window(V3(-w, 1.45, d * 0.45), V3(0, 0, 1), V3(-1, 0, 0), 1.0, 1.15)
    window(V3(-w, 1.45, -d * 0.4), V3(0, 0, 1), V3(-1, 0, 0), 1.0, 1.15)
    m.box(V3(w, 0, -d * 0.55), V3(w + 0.05, 2.05, -d * 0.55 + 0.95), white)
    if stilts > 0 {  // piles down to the rock, tied together, and a walk along the front
        let rows = stride(from: -d + 0.3, through: d + 1.05, by: (size.z + 0.7) / 3).map { $0 }
        for z in rows {
            for x in stride(from: -w + 0.15, through: w - 0.1, by: (size.x - 0.3) / 3) {
                let lean = 0.10 * Noise.one(x * 3 + p.x, z * 2, 8)
                m.tube([V3(x + lean, -stilts, z), V3(x, -0.3, z)], [0.13, 0.115], post, sides: 8)
            }
            m.beam(V3(-w - 0.5, -0.42, z), V3(w + 0.5, -0.42, z), 0.16, 0.22, post)
            m.beam(V3(-w + 0.2, -1.9, z + 0.13), V3(w - 0.2, -0.6, z + 0.13), 0.05, 0.13, post)
        }
        m.box(V3(-w - 0.55, -0.30, -d), V3(w + 0.55, -0.16, d + 1.35), post)
        for x in stride(from: -w - 0.5, through: w + 0.55, by: (size.x + 1) / 5) {
            m.beam(V3(x, -0.2, d + 1.28), V3(x, 0.85, d + 1.28), 0.07, 0.07, post)
        }
        m.beam(V3(-w - 0.55, 0.85, d + 1.28), V3(w + 0.55, 0.85, d + 1.28), 0.08, 0.06, post)
        m.beam(V3(-w - 0.55, 0.40, d + 1.28), V3(w + 0.55, 0.40, d + 1.28), 0.03, 0.09, post)
        if snowy {
            m.add(
                solid(
                    from: V3(-w - 0.7, -0.3, d - 0.1), to: V3(w + 0.7, 0.25, d + 1.4), cell: 0.05,
                    material: { _ in snow }
                ) { q in
                    Shape.box(
                        q - V3(0, -0.10, d + 0.62),
                        V3(w + 0.52, 0.10 + 0.05 * Noise.layers(q.x * 1.3, q.z * 1.3, 3, 9), 0.62), 0.05)
                })
            m.add(
                solid(
                    from: V3(-w - 0.7, 0.8, d + 1.1), to: V3(w + 0.7, 1.05, d + 1.45), cell: 0.03,
                    material: { _ in snow }
                ) { q in
                    Shape.box(
                        q - V3(0, 0.90, d + 1.28),
                        V3(w + 0.54, 0.035 + 0.02 * Noise.one(q.x * 2.1, 1, 9), 0.035), 0.03)
                })
        }
    }
    scene.put(m, place(p, turn: turn), seed: Int(p.x * 13 + p.z * 7) & 1023)
}

func north(_ s: Settings, _ cache: URL) -> Scene {
    var scene = Scene()
    let seed = s.whole("seed", 31)
    let width: Float = 15_000
    // Steep islands out of the sea; the near shore is ours.
    let island = highland(
        "islands", seed: seed, width: width, top: 1500, steep: 1.55, cut: 0.10, fine: 2049, cache: cache
    ) { x, z in
        let far = exp(-pow((z + 0.24) / 0.10, 2))
        let left = exp(-pow((x + 0.30) / 0.09, 2)) * simd_smoothstep(-0.35, 0.1, -z - 0.05 + 0.2)
        let right = exp(-pow((x - 0.33) / 0.08, 2)) * 0.7
        return max(max(far, left), right) * (0.55 + 0.75 * Noise.layers(x * 6, z * 6, 3, seed + 9))
            * simd_smoothstep(-0.5, -0.44, -abs(x)) * simd_smoothstep(-0.5, -0.44, -abs(z))
    }
    let snowRock = scene.material(
        Material(.mountain, V3(0.085, 0.08, 0.08), bumps: 0.6, bump: 1.0, glow: V3(-400, 2000, 0.60)))
    let sink: Float = 165  // the sea covers everything lower
    scene.put(
        island.tiles(
            material: snowRock, at: V3(0, -sink, 0),
            wanted: { x, z in
                max(
                    island.at(x, z), island.at(x + 200, z), island.at(x - 200, z),
                    max(island.at(x, z + 200), island.at(x, z - 200))) > sink - 10
            }))
    let sea = scene.material(Material(.water))
    var m = Mesh()
    m.pane(V3(-40_000, 0, 40_000), V3(40_000, 0, 40_000), V3(40_000, 0, -40_000), V3(-40_000, 0, -40_000), sea)
    scene.put(m, casts: false)
    scene.waves = movingWaves("north", s, at: 0)
    // The shore: boulders and snow, a little bay in front.
    func height(_ x: Float, _ z: Float) -> Float {
        // Our side of the cove, and the tongue of land across it where the cabins stand.
        let ours = z - 22 - 7 * Noise.one(x / 28, 2, 41) - 2.5 * Noise.one(x / 7, 2, 42)
        let tongue =
            42 - abs(z + 50) - 0.0025 * x * x + 6 * Noise.one(x / 24, 5, 45) + 2.5 * Noise.one(x / 6, z / 6, 46)
        let line = max(ours, tongue)
        // Behind the cabins the land goes on in low white hills.
        let hills = simd_smoothstep(12, 45, tongue) * (3 + 7 * Noise.layers(x / 34, z / 40, 3, 47))
        let rise = line > 0 ? 3.0 * (1 - exp(-line / 7)) + min(line, 30) * 0.02 + max(-1, hills) : line * 0.35
        let stones = max(0, Noise.layers(x / 4.2, z / 4.2, 4, 43)) * 1.5 * exp(-pow((line - 1) / 7, 2))
        return rise + stones + 0.35 * Noise.layers(x / 9, z / 9, 4, 44)
    }
    var near = Land(n: 1025, size: 220, height)
    let whole = near
    let ground = scene.material(
        Material(.mountain, V3(0.055, 0.052, 0.05), bumps: 0.02, bump: 0.7, glow: V3(0.9, 1.6, 0.62)))
    let walked = steps(along: points(s.values["path"]), pace: 0.62)
    if let c = s.list("close") {  // deep snow where the camera stands, and somebody's way through it
        var close = foreground(&near, at: V2(c[0], c[1]), size: c[2], cells: 901) { x, z in
            0.16 + 0.10 * Noise.layers(x / 2.6, z / 2.1, 4, 48) + 0.012 * Noise.layers(x * 4, z * 4, 3, 49)
        }
        tread(&close, around: V2(c[0], c[1]), walked, deep: 0.17, long: 0.19, wide: 0.11)
        let drift = scene.material(Material(.snow, V3(0.88, 0.91, 0.95), bumps: 1, bump: 0.8))
        scene.put(close.tiles(material: drift, at: V3(c[0], 0, c[1])))
    }
    scene.put(near.tiles(material: ground))
    scene.ground = { whole.at($0, $1) }
    // Where they stand, how they are turned, their size, how high the floor is, which windows are dark, the paint.
    let red = V3(0.36, 0.035, 0.025)
    let homes: [(at: V2, turn: Float, size: V3, floor: Float, unlit: Set<Int>, paint: V3)] = [
        (V2(-15.5, -9), 0.32, V3(5.6, 2.8, 8.2), 2.1, [2, 5], red),
        (V2(-7.0, -15.5), -0.10, V3(3.4, 2.2, 4.8), 1.9, [0, 1, 2, 3, 4, 5], red * V3(0.8, 0.9, 1)),
        (V2(3.2, -10.5), -0.24, V3(4.9, 2.6, 7.0), 2.2, [1], red),
        (V2(12.5, -27), 0.45, V3(5.4, 3.0, 7.6), 4.4, [0, 2], V3(0.55, 0.53, 0.48)),
        (V2(20.5, -13), 0.12, V3(6.2, 3.1, 8.6), 2.5, [3], V3(0.42, 0.26, 0.05)),
    ]
    for home in homes {
        cabin(
            &scene, at: V3(home.at.x, max(home.floor, whole.at(home.at.x, home.at.y) + 0.5), home.at.y),
            turn: home.turn, size: home.size, glow: s.number("windows", 1), paint: home.paint,
            stilts: 5, dark: home.unlit)
    }
    if let q = s.list("jetty") {  // x, z, length
        let board = scene.material(Material(.plain, V3(0.10, 0.085, 0.07), bumps: 0.12, bump: 0.3))
        let snow = scene.material(Material(.plain, V3(0.88, 0.90, 0.94), rough: 0.7, bumps: 0.3, bump: 0.12))
        var j = Mesh()
        var z = q[1]
        while z > q[1] - q[2] {
            j.box(V3(q[0] - 1.0, 1.15, z - 0.17), V3(q[0] + 1.0, 1.21, z), board)
            for x in [q[0] - 0.85, q[0] + 0.85] where Int(z * 5.0) % 12 == 0 {
                j.tube([V3(x, -3, z), V3(x, 1.75, z)], [0.10, 0.10], board, sides: 8)
                j.ball(V3(x, 1.78, z), V3(0.13, 0.08, 0.13), snow, sides: 10)
            }
            z -= 0.2
        }
        j.add(
            solid(
                from: V3(q[0] - 1.1, 1.1, q[1] - q[2]), to: V3(q[0] + 1.1, 1.5, q[1]), cell: 0.035,
                material: { _ in snow }
            ) { p in
                let prints = walked.filter { abs($0.at.y - p.z) < 0.5 }.reduce(Float(0)) {
                    $0 + pressed(p.x, p.z, $1, long: 0.17, wide: 0.095)
                }
                return Shape.box(
                    p - V3(q[0], 1.22, q[1] - q[2] / 2),
                    V3(
                        0.92 + 0.06 * Noise.one(p.z * 1.3, 1, 3),
                        0.12 + 0.03 * Noise.layers(p.x * 2, p.z * 2, 3, 8), q[2] / 2 - 0.05), 0.07)
                    - (p.y > 1.2 ? 0.10 * prints : 0)
            })
        scene.put(j)
    }
    let dark = scene.material(Material(.plain, V3(0.02, 0.022, 0.03)))
    for (n, one) in (s.values["people"] as? [[NSNumber]] ?? []).enumerated() {
        let q = one.map(\.floatValue)
        let y = q.count > 4 ? q[4] : whole.at(q[0], q[1])
        scene.put(
            person(
                height: q[3], stride: 0.06, arms: 0.02, hood: n % 2 == 0, coatMaterial: dark, legMaterial: dark,
                skinMaterial: dark), place(V3(q[0], y - 0.02, q[1]), turn: q[2]))
    }
    return scene
}
