// Small things close by: a cake with candles, a sparkler, coffee by a window.
import Foundation
import simd

func cup(_ scene: inout Scene, at p: V3, turn: Float, tone: V3, latte: Bool, saucer: Bool = false) {
    let glaze = scene.material(Material(.plain, tone, rough: 0.16, shine: 0.045))
    let drink = scene.material(
        latte ? Material(.coffee) : Material(.plain, V3(0.035, 0.012, 0.005), rough: 0.06, shine: 0.03))
    var m = Mesh()
    // Out along the foot, up the wall, over the lip and down inside.
    let line: [V2] = [
        V2(0.001, 0.004), V2(0.022, 0.003), V2(0.024, 0.0), V2(0.027, 0.0), V2(0.0285, 0.004), V2(0.034, 0.012),
        V2(0.039, 0.024), V2(0.0425, 0.040), V2(0.0445, 0.056), V2(0.0455, 0.066),
        V2(0.0455, 0.0675), V2(0.0447, 0.0683), V2(0.0437, 0.0675), V2(0.0430, 0.064), V2(0.0415, 0.050),
        V2(0.0375, 0.030), V2(0.030, 0.014), V2(0.018, 0.0085), V2(0.001, 0.008),
    ]
    m.turned(rounded(line), glaze, sides: 96)
    let level: Float = 0.058
    m.disc(V3(0, level, 0), 0.0424, drink, sides: 96)
    let handle = (0...24).map { n -> V3 in
        let a = -Float.pi * 0.5 + Float(n) / 24 * .pi * 1.0
        return V3(0.0405 + 0.0235 * cos(a) + 0.002 * sin(a), 0.037 + 0.0185 * sin(a), 0)
    }
    m.tube(handle, handle.indices.map { 0.0042 + 0.0012 * abs(Float($0) / 12 - 1) }, glaze, sides: 14)
    var place_ = place(p + V3(0, saucer ? 0.0075 : 0, 0), turn: turn)
    scene.put(m, place_)
    if saucer {
        var q = Mesh()
        let plate: [V2] = [
            V2(0.001, 0.004), V2(0.030, 0.003), V2(0.033, 0.0), V2(0.038, 0.0), V2(0.050, 0.006), V2(0.066, 0.0125),
            V2(0.0745, 0.0165), V2(0.0755, 0.0175), V2(0.0748, 0.0185), V2(0.066, 0.0150), V2(0.050, 0.0092),
            V2(0.034, 0.0070), V2(0.0325, 0.0085), V2(0.030, 0.0072), V2(0.001, 0.0070),
        ]
        q.turned(rounded(plate), glaze, sides: 96)
        let steel = scene.material(Material(.plain, V3(0.75, 0.73, 0.70), rough: 0.16, shine: 0.5, extra: 1))
        q.add(
            solid(from: V3(0.010, -0.01, -0.02), to: V3(0.12, 0.02, 0.02), cell: 0.0012, material: { _ in steel }) {
                v in
                Shape.box(
                    v - V3(0.064, 0.0042 + 0.05 * pow(max(0, v.x - 0.02), 1.5), 0),
                    V3(0.046, 0.0009, 0.0020 + 0.03 * max(0, v.x - 0.05)), 0.0009)
            }, place(V3(-0.012, 0.0192, 0.055), turn: 0.35, lean: 0.03, leanTo: 1))
        var bowl = Mesh()
        bowl.turned(
            rounded([
                V2(0.0001, -0.0045), V2(0.0090, -0.0036), V2(0.0165, 0.0005), V2(0.0198, 0.0050), V2(0.0200, 0.0056),
                V2(0.0193, 0.0055), V2(0.0155, 0.0014), V2(0.0085, -0.0026), V2(0.0001, -0.0035),
            ]), steel, sides: 72)
        q.add(bowl, place(V3(-0.012, 0.0190, 0.055), turn: 0.35, size: V3(1, 1, 0.68), lean: 0.03, leanTo: 1))
        place_ = place(p, turn: turn + 0.5)
        scene.put(q, place_)
    }
}

/// More points along a line, with its corners taken off.
func rounded(_ line: [V2]) -> [V2] {
    var now = line
    for _ in 0..<2 {
        var next = [now[0]]
        for n in 0..<(now.count - 1) {
            next.append(simd_mix(now[n], now[n + 1], V2(repeating: 0.25)))
            next.append(simd_mix(now[n], now[n + 1], V2(repeating: 0.75)))
        }
        next.append(now.last!)
        now = next
    }
    return now
}

/// A flame in still air is a drop; `draught` bends it, and every one flickers in its own way.
func flame(_ kind: Int, high: Float = 0.030, wide: Float = 0.0062, seed: Int = 0, draught: V2 = .zero) -> Mesh {
    var m = Mesh()
    var d = Dice(seed)
    let bend = draught + V2(d.bell(), d.bell()) * 0.0026
    let swerve = V2(d.bell(), d.bell()) * 0.0011
    let line = (0...20).map { n -> V2 in
        let t = Float(n) / 20
        return V2(wide * pow(sin(.pi * pow(t, 0.62)), 0.85) * (1 - 0.35 * t) + 0.0002, high * t)
    }
    m.turned(line, kind, sides: 20)
    for n in m.points.indices {
        let t = m.points[n].y / high
        m.points[n].x += bend.x * t * t + swerve.x * sin(t * 5)
        m.points[n].z += bend.y * t * t + swerve.y * sin(t * 5)
    }
    return m
}

/// Blurred lights at the far end of a dark room.
func fairyLights(
    _ scene: inout Scene, from a: V3, to b: V3, count: Int, sag: Float, size: Float, glow: Float, colours: [V3],
    seed: Int
) {
    var d = Dice(seed)
    let kinds = colours.map { c -> Int in
        let mat = scene.material(Material(.plain, V3(0, 0, 0), glow: c * glow))
        var m = Mesh()
        m.ball(.zero, V3(repeating: 1), mat, sides: 8)
        return scene.mesh(m)
    }
    let swags = 3
    for n in 0..<count {
        let t = (Float(n) + 0.5 + 0.18 * d.bell()) / Float(count)
        // The wire hangs from hook to hook, each at its own height.
        let k = min(Int(t * Float(swags)), swags - 1)
        let u = t * Float(swags) - Float(k)
        func hook(_ k: Int) -> Float { 0.09 * Noise.one(Float(k) * 1.7, Float(seed), 3) }
        let y = hook(k) * (1 - u) + hook(k + 1) * u - sag * (0.85 + 0.3 * Float((k + seed) % 2)) * 4 * u * (1 - u)
        let p = simd_mix(a, b, V3(repeating: t)) + V3(0, y + 0.006 * d.bell(), 0)
        scene.put(
            kinds[Int(d(0, Float(colours.count) - 0.01))], place(p, size: V3(repeating: size * d(0.8, 1.2))),
            casts: false)
    }
}

/// A leaf of mint: notched at the rim, sunk along its veins, bent over at the tip.
func mint(_ kind: Int, curl: Float) -> Mesh {
    var m = Mesh()
    let long: Float = 0.030
    let across = 24
    let along = 48
    let ids = (0...along).map { j in
        (0...across).map { i -> UInt32 in
            let t = Float(j) / Float(along)
            let u = Float(i) / Float(across) * 2 - 1
            let notch = 1 - 0.09 * abs(sin(t * .pi * 9)) * abs(u)
            let wide = 0.0105 * pow(sin(.pi * pow(t, 0.75)), 0.7) * notch + 0.0004
            let vein = abs(sin((t * 7 - abs(u) * 0.9) * .pi))
            let middle = min(1, abs(u) * 5)
            let up = 0.0011 * vein * middle * (1 - abs(u) * 0.5) + 0.0030 * abs(u) * (1 - t) - 0.010 * curl * t * t
            return m.point(V3(u * wide, up, (t - 0.5) * long), .zero, V2(u, t))
        }
    }
    for j in 0..<along {
        for i in 0..<across { m.quad(ids[j][i], ids[j + 1][i], ids[j + 1][i + 1], ids[j][i + 1], kind) }
    }
    m.smooth()
    return m
}

func cake(_ s: Settings) -> Scene {
    var scene = Scene()
    var d = Dice(111)
    let cream = scene.material(
        Material(
            .cream, s.three("cream", V3(0.88, 0.83, 0.75)), rough: 0.45, shine: 0.03, through: 0.35, bumps: 0.03,
            bump: 0.035))
    let china = scene.material(Material(.plain, V3(0.75, 0.74, 0.72), rough: 0.12, shine: 0.045))
    let table = scene.material(Material(.wood, V3(0.20, 0.105, 0.05), rough: 0.36, shine: 0.045, bumps: 1))
    let berry = scene.material(
        Material(.plain, V3(0.42, 0.012, 0.018), rough: 0.18, shine: 0.045, through: 0.1, bumps: 0.004, bump: 0.12))
    let seed = scene.material(Material(.plain, V3(0.55, 0.36, 0.10), rough: 0.4, shine: 0.03))
    let blue = scene.material(
        Material(.plain, V3(0.022, 0.026, 0.075), rough: 0.5, shine: 0.04, bumps: 0.003, bump: 0.1))
    let leaf = scene.material(Material(.plain, V3(0.06, 0.16, 0.03), rough: 0.45, shine: 0.03, through: 0.3))
    let r: Float = 0.115
    let h: Float = 0.095
    let y: Float = 0.022
    // The cake: cream pulled round with a knife, a wave around the rim.
    var top = Mesh()
    top.add(
        solid(
            from: V3(-0.14, y - 0.01, -0.14), to: V3(0.14, y + h + 0.03, 0.14), cell: 0.0026,
            material: { _ in cream }
        ) { p in
            let a = atan2(p.z, p.x)
            let q = simd_length(V2(p.x, p.z))
            let v = (p.y - y) / h
            let knife =
                0.0009 * sin(v * 21 + a * 0.8 + 2 * Noise.one(a * 2, v * 3, 5)) + 0.0008
                * Noise.layers(a * 3, v * 4, 2, 6)
            let side = q - (r + knife)
            let up = p.y - (y + h + 0.0018 * sin(q * 210 + a * 2) * simd_smoothstep(0.0, 0.05, q))
            let body =
                simd_length(V2(max(side + 0.012, 0), max(up + 0.012, 0))) + min(max(side, up) + 0.012, 0) - 0.012
            return max(body, y - p.y) * 0.8
        })
    scene.put(top)
    // Piped stars around the edge.
    var star = Mesh()
    star.turned(
        (0...18).map { n -> V2 in
            let t = Float(n) / 18
            return V2(0.0128 * pow(1 - t, 0.72) * (1 + 0.025 * sin(t * 15)) + 0.0002, 0.018 * t)
        }, cream, sides: 60, swell: { turn, v in 1 + 0.105 * cos((turn + v * 0.16) * 2 * .pi * 7) })
    star.smooth()
    let one = scene.mesh(star)
    let stars = 22
    for k in 0..<stars {
        let a = Float(k) / Float(stars) * 2 * .pi
        scene.put(
            one,
            place(
                V3(cos(a) * (r - 0.014), y + h - 0.0015, sin(a) * (r - 0.014)), turn: d(0, 6),
                size: V3(repeating: d(0.94, 1.06))))
    }
    // Fruit in the middle.
    func strawberry(_ p: V3, _ size: Float, _ turn: Float, _ lean: Float) {
        var b = Mesh()
        b.turned(
            (0...16).map { n -> V2 in
                let t = Float(n) / 16
                return V2(0.0135 * pow(sin(.pi * pow(t, 0.60)), 0.7) + 0.0001, 0.030 * t)
            }, berry, sides: 32)
        b.smooth()
        for n in 0..<64 {  // its seeds, each in a small dent
            let t = 0.07 + 0.86 * Float(n) / 64
            let round = 0.0135 * pow(sin(.pi * pow(t, 0.60)), 0.7)
            let a = Float(n) * 2.39996
            b.ball(V3(cos(a) * round, 0.030 * t, sin(a) * round), V3(0.00042, 0.00072, 0.00042), seed, sides: 6)
        }
        scene.put(b, place(p, turn: turn, size: V3(repeating: size), lean: lean, leanTo: turn))
    }
    for k in 0..<9 {
        let a = Float(k) * 2.4
        let q = 0.012 + 0.0125 * Float(k).squareRoot() * 1.15
        strawberry(V3(cos(a) * q, y + h + 0.004, sin(a) * q), d(0.85, 1.1), a, d(0.5, 1.25))
    }
    for _ in 0..<26 {
        let a = d(0, 6.28)
        let q = d(0.02, 0.066)
        var b = Mesh()
        b.ball(.zero, V3(repeating: 0.0062 * d(0.85, 1.15)), blue, sides: 14)
        scene.put(b, place(V3(cos(a) * q, y + h + 0.006 + (q < 0.045 ? 0.010 : 0), sin(a) * q)))
    }
    for _ in 0..<7 {
        let a = d(0, 6.28)
        let q = d(0.03, 0.06)
        scene.put(
            mint(leaf, curl: d(0.2, 1)),
            place(
                V3(cos(a) * q, y + h + 0.0135, sin(a) * q), turn: d(0, 6), size: V3(repeating: d(0.8, 1.15)),
                lean: 0.25))
    }
    // Candles between the stars.
    let count = s.whole("candles", 9)
    let lit = s.whole("lit", 1) > 0
    let wax = [V3(0.85, 0.80, 0.70), V3(0.80, 0.42, 0.40), V3(0.42, 0.60, 0.72), V3(0.85, 0.70, 0.35)].map {
        scene.material(
            Material(
                .candle, $0, rough: 0.4, shine: 0.04, bumps: 0.75, glow: V3(1, 0.42, 0.12) * (lit ? 2.6 : 0),
                extra: 4.2))
    }
    let wick = scene.material(Material(.plain, V3(0.02, 0.015, 0.01)))
    let ember = scene.material(Material(.plain, V3(0.02, 0.01, 0.01), glow: V3(1, 0.20, 0.03) * (lit ? 6 : 14)))
    let fire = scene.material(Material(.flame, glow: V3(repeating: s.number("flame", 9))))
    for k in 0..<count {
        let a = Float(k) / Float(count) * 2 * .pi + 0.2
        let q: Float = k % 2 == 0 || count < 8 ? 0.075 : 0.071
        let tall = d(0.058, 0.066)
        let p = V3(cos(a) * q, y + h - 0.004, sin(a) * q)
        var c = Mesh()
        let lean = V3(d.bell(), 0, d.bell()) * 0.0022
        c.turned(
            [
                V2(0.0031, 0), V2(0.0031, tall * 0.33), V2(0.0031, tall * 0.66), V2(0.0031, tall * 0.96),
                V2(0.0026, tall), V2(0.0012, tall - 0.0008), V2(0.0001, tall - 0.0010),
            ], wax[k % 4], sides: 20)
        for n in c.points.indices { c.points[n] += lean * (c.points[n].y / tall) }
        let tip = V3(lean.x, tall, lean.z)
        c.tube(
            [tip, tip + V3(0.0002, 0.0035, 0), tip + V3(0.0012, 0.0062, 0.0004)], [0.0005, 0.0005, 0.0004], wick,
            sides: 6)
        c.ball(tip + V3(0.0012, 0.0064, 0.0004), V3(repeating: 0.0006), ember, sides: 6)
        scene.put(c, place(p))
        if lit {
            let high = d(0.021, 0.036)
            scene.put(
                flame(fire, high: high, wide: d(0.0046, 0.0058), seed: k + 40, draught: V2(0.0035, 0.0012)),
                place(p + tip + V3(0.0003, 0.0022, 0)),
                casts: false)
            scene.lamps.append(Lamp(ball: p + tip + V3(0, 0.013, 0), 0.0045, V3(1, 0.50, 0.17) * 0.0085))
        }
    }
    var plate = Mesh()
    plate.turned(
        rounded([
            V2(0.001, 0.010), V2(0.055, 0.010), V2(0.06, 0.0), V2(0.07, 0.0), V2(0.08, 0.010), V2(0.150, 0.016),
            V2(0.162, 0.021), V2(0.163, 0.0225), V2(0.161, 0.0235), V2(0.148, 0.0205), V2(0.10, 0.0205),
            V2(0.001, 0.0205),
        ]), china, sides: 128)
    scene.put(plate)
    var t = Mesh()
    t.pane(V3(-1.1, 0, 0.8), V3(1.1, 0, 0.8), V3(1.1, 0, -0.9), V3(-1.1, 0, -0.9), table)
    scene.put(t)
    // Glasses, a pile of plates, and the lights at the end of the room.
    let glass = scene.material(Material(.glass, V3(0.97, 0.98, 0.98), rough: 0, shine: 1.5))
    for q in [V3(-0.30, 0, -0.26), V3(0.33, 0, -0.34), V3(0.20, 0, -0.48)] {
        var g = Mesh()
        g.turned(
            rounded([
                V2(0.001, 0.003), V2(0.030, 0.002), V2(0.034, 0.001), V2(0.034, 0.003), V2(0.006, 0.008),
                V2(0.0036, 0.02), V2(0.0036, 0.075), V2(0.008, 0.083), V2(0.022, 0.10), V2(0.027, 0.13),
                V2(0.024, 0.19), V2(0.0230, 0.19), V2(0.0257, 0.13), V2(0.0205, 0.101), V2(0.006, 0.0865),
                V2(0.0003, 0.086),
            ]), glass, sides: 64)
        scene.put(g, place(q), casts: false)
    }
    fairyLights(
        &scene, from: V3(-1.7, 1.25, -2.6), to: V3(1.7, 1.2, -2.8), count: 44, sag: 0.32, size: 0.012,
        glow: s.number("fairy", 26), colours: [V3(1, 0.60, 0.26), V3(1, 0.66, 0.34)], seed: 4)
    fairyLights(
        &scene, from: V3(-1.9, 0.70, -3.0), to: V3(1.8, 0.8, -3.1), count: 26, sag: 0.25, size: 0.010,
        glow: s.number("fairy", 26), colours: [V3(1, 0.60, 0.26), V3(1, 0.40, 0.18)], seed: 5)
    let wall = scene.material(Material(.plain, V3(0.16, 0.13, 0.115), bumps: 0.8, bump: 0.02))
    var w = Mesh()
    w.pane(V3(-4, -1, -3.3), V3(4, -1, -3.3), V3(4, 3, -3.3), V3(-4, 3, -3.3), wall)
    w.pane(V3(4, -1, 2), V3(4, -1, -3.3), V3(4, 3, -3.3), V3(4, 3, 2), wall)
    w.pane(V3(-4, -1, -3.3), V3(-4, -1, 2), V3(-4, 3, 2), V3(-4, 3, -3.3), wall)
    w.pane(V3(-4, 3, -3.3), V3(4, 3, -3.3), V3(4, 3, 2), V3(-4, 3, 2), wall)
    scene.put(w)
    scene.lamps.append(Lamp(ball: V3(-1.3, 1.1, 0.9), 0.35, V3(1, 0.72, 0.45) * s.number("room", 0.7)))
    return scene
}

func sparkler(_ s: Settings) -> Scene {
    var scene = Scene()
    var d = Dice(s.whole("seed", 121))
    let age = s.number("second", 0)
    if age > 0 { d = Dice(121 + Int(age * 30)) }
    let fire = scene.material(Material(.streak, glow: V3(repeating: s.number("bright", 60))))
    let core = scene.material(Material(.plain, V3(0, 0, 0), glow: V3(1, 0.80, 0.52) * s.number("bright", 60) * 9))
    let wire = scene.material(
        Material(.plain, V3(0.10, 0.09, 0.08), rough: 0.5, shine: 0.04, bumps: 0.003, bump: 0.3))
    let ash = scene.material(Material(.plain, V3(0.15, 0.14, 0.13), bumps: 0.002, bump: 0.6))
    let tip = V3(0, 0, 0)
    var hot = Mesh()
    var warm = Mesh()
    for _ in 0..<s.whole("sparks", 420) {
        let y = d(-1, 1)
        let a = d(0, 6.283)
        let r = (1 - y * y).squareRoot()
        let way = V3(r * cos(a), y, r * sin(a))
        let speed = d(0.35, 1.0)
        let from = d(0.0, 0.7) * d.one()
        let long = d(0.04, 0.30)
        func at(_ t: Float) -> V3 { tip + way * speed * 0.20 * (1 - exp(-3 * t)) - V3(0, 0.055 * t * t, 0) }
        let line = (0...8).map { at(from + long * Float($0) / 8) }
        let thin = d(0.00016, 0.00036)
        if d.one() < 0.6 {
            hot.tube(line, line.indices.map { thin * (0.4 + 0.6 * sin(.pi * Float($0) / 8)) }, fire, sides: 4) {
                0.25 + 0.75 * Float($0) / 8
            }
        } else {
            warm.tube(line, line.indices.map { thin * (0.4 + 0.6 * sin(.pi * Float($0) / 8)) }, fire, sides: 4) {
                0.2 + 0.6 * Float($0) / 8
            }
        }
        if d.one() < 0.16 {  // where a spark bursts again
            let c = line.last!
            for _ in 0..<Int(d(2, 7)) {
                let v = simd_normalize(V3(d.bell(), d.bell(), d.bell())) * d(0.003, 0.017) * d(0.4, 1)
                hot.tube([c, c + v * 0.5, c + v - V3(0, 0.001, 0)], [0.00012, 0.00018, 0.00006], fire, sides: 4) {
                    _ in 0.8
                }
            }
        }
    }
    scene.put(hot, tint: V4(1, 0.80, 0.50, 1), casts: false)
    scene.put(warm, tint: V4(1, 0.52, 0.20, 1), casts: false)
    var m = Mesh()
    m.ball(tip, V3(0.0030, 0.0046, 0.0030), core, sides: 12)
    let foot = V3(0.045, -0.26, 0.02)
    m.tube([tip, simd_mix(tip, foot, V3(repeating: 0.5)), foot], [0.0011, 0.0011, 0.0011], wire, sides: 8)
    m.tube([tip + (foot - tip) * 0.012, tip + (foot - tip) * 0.28], [0.0024, 0.0021], ash, sides: 10)
    scene.put(m, casts: false)
    // What has burnt still glows, less and less with the distance from the sparks.
    for k in 0..<14 {
        let near = Float(k) / 14
        let hot = scene.material(
            Material(
                .plain, V3(0.05, 0.03, 0.02),
                glow: V3(1, 0.30 - 0.18 * near, 0.06 * (1 - near)) * s.number("bright", 60) * 0.6 * exp(-4.5 * near)))
        var bit = Mesh()
        bit.tube(
            [tip + (foot - tip) * (0.010 + 0.19 * near), tip + (foot - tip) * (0.010 + 0.19 * (near + 0.075))],
            [0.0025, 0.0025], hot, sides: 10)
        scene.put(bit, casts: false)
    }
    scene.lamps.append(Lamp(ball: tip, 0.006, V3(1, 0.72, 0.42) * s.number("light", 0.05)))
    fairyLights(
        &scene, from: V3(-2.2, 0.75, -4.0), to: V3(2.4, 0.95, -4.6), count: 46, sag: 0.35, size: 0.016,
        glow: s.number("fairy", 12), colours: [V3(1, 0.60, 0.26), V3(1, 0.68, 0.38)], seed: 7)
    fairyLights(
        &scene, from: V3(-2.6, -0.3, -5.2), to: V3(2.6, 0.1, -5.6), count: 40, sag: 0.5, size: 0.02,
        glow: s.number("fairy", 12),
        colours: [V3(1, 0.55, 0.22), V3(1, 0.2, 0.08), V3(0.4, 0.7, 1), V3(1, 0.8, 0.5)], seed: 8)
    let snow = scene.material(Material(.plain, V3(0.05, 0.055, 0.075)))
    var g = Mesh()
    g.pane(V3(-20, -1.3, 4), V3(20, -1.3, 4), V3(20, -1.3, -30), V3(-20, -1.3, -30), snow)
    scene.put(g)
    return scene
}

/// A morning at a small table: light from a tall window on the left.
func coffee(_ s: Settings) -> Scene {
    var scene = Scene()
    let table = scene.material(Material(.wood, V3(0.34, 0.205, 0.115), rough: 0.42, shine: 0.045, bumps: 1.15))
    let wall = scene.material(Material(.plain, V3(0.52, 0.49, 0.44), bumps: 0.5, bump: 0.03))
    let frame = scene.material(Material(.plain, V3(0.62, 0.60, 0.56), rough: 0.5, shine: 0.03))
    var t = Mesh()
    t.pane(V3(-0.42, 0, 0.55), V3(0.75, 0, 0.55), V3(0.75, 0, -0.45), V3(-0.42, 0, -0.45), table)
    t.pane(V3(-0.42, -0.03, 0.55), V3(-0.42, -0.03, -0.45), V3(-0.42, 0, -0.45), V3(-0.42, 0, 0.55), table)
    t.pane(V3(-0.42, 0, -0.45), V3(0.75, 0, -0.45), V3(0.75, -0.03, -0.45), V3(-0.42, -0.03, -0.45), table)
    scene.put(t)
    var room = Mesh()
    // The wall with the window: x = -0.62, open from z -0.9 to 0.35, y 0.10 to 1.7.
    let x: Float = -0.62
    let a: Float = -0.95
    let b: Float = 0.40
    let lo: Float = 0.06
    let hi: Float = 1.75
    for (z0, z1, y0, y1) in [(-3, a, -1, 3), (b, 3, -1, 3), (a, b, -1, lo), (a, b, hi, 3)]
        as [(Float, Float, Float, Float)]
    { room.box(V3(x - 0.16, y0, z0), V3(x, y1, z1), wall) }
    for z in [a, (a + b) / 2, b] { room.box(V3(x - 0.10, lo, z - 0.028), V3(x - 0.05, hi, z + 0.028), frame) }
    for y in [lo, lo + 0.62, hi] { room.box(V3(x - 0.10, y - 0.022, a), V3(x - 0.05, y + 0.022, b), frame) }
    room.box(V3(x - 0.16, lo - 0.03, a - 0.03), V3(x + 0.05, lo, b + 0.03), frame)
    room.pane(V3(3, -1, -2.2), V3(3, 3, -2.2), V3(-2, 3, -2.2), V3(-2, -1, -2.2), wall)
    room.pane(V3(3, -1, 3), V3(3, 3, 3), V3(3, 3, -3), V3(3, -1, -3), wall)
    room.pane(V3(-1, 2.7, 3), V3(-1, 2.7, -3), V3(3, 2.7, -3), V3(3, 2.7, 3), wall)
    room.pane(V3(-1, -0.75, 3), V3(3, -0.75, 3), V3(3, -0.75, -3), V3(-1, -0.75, -3), table)
    room.pane(V3(-1, -1, 3), V3(-1, 3, 3), V3(3, 3, 3), V3(3, -1, 3), wall)
    scene.put(room)
    // What is outside, out of focus: a bright street, a tree, a roof line.
    let far = scene.material(Material(.plain, V3(0.40, 0.36, 0.30), bumps: 2.0, bump: 0.3))
    let tree = scene.material(Material(.leaf, V3(0.13, 0.22, 0.05), through: 0.4))
    let dark = scene.material(Material(.plain, V3(0.06, 0.06, 0.07)))
    var out = Mesh()
    out.box(V3(-16, -4, -14), V3(-11, 5.5, 9), far)
    for k in 0..<8 {
        for j in 0..<3 {
            let z = Float(k) * 2.6 - 12
            let y = Float(j) * 2.9 - 2.6
            out.box(V3(-11.02, y, z), V3(-10.9, y + 1.6, z + 1.0), dark)
        }
    }
    scene.put(out)
    var crown = Mesh()
    var d = Dice(131)
    for _ in 0..<5200 {
        let c = V3(-6.0, 1.5, -3.4) + simd_normalize(V3(d.bell(), d.bell(), d.bell())) * d(0.8, 2.0)
        let u = simd_normalize(V3(d.bell(), d.bell(), d.bell())) * 0.09
        let v = simd_normalize(simd_cross(u, V3(d.bell(), d.bell(), d.bell()))) * 0.055
        let n = simd_normalize(simd_cross(u, v))
        let i = crown.point(c - u, n)
        let j = crown.point(c + v, n)
        let k = crown.point(c + u, n)
        let e = crown.point(c - v, n)
        crown.quad(i, j, k, e, tree)
    }
    scene.put(crown)
    if s.whole("one", 1) > 0 {
        cup(
            &scene, at: V3(0, 0, 0), turn: s.number("handle", -0.6), tone: s.three("tone", V3(0.72, 0.70, 0.66)),
            latte: true, saucer: true)
    }
    if s.whole("two", 0) > 0 {
        cup(&scene, at: V3(0.15, 0, -0.19), turn: 2.3, tone: V3(0.72, 0.70, 0.66), latte: true, saucer: true)
    }
    // A book left open face down, and a small vase.
    let cover = scene.material(
        Material(.plain, V3(0.10, 0.18, 0.20), rough: 0.6, shine: 0.03, bumps: 0.01, bump: 0.05))
    let paper = scene.material(Material(.plain, V3(0.74, 0.70, 0.60), rough: 0.9, bumps: 0.004, bump: 0.12))
    var book = Mesh()
    let bw: Float = 0.135
    let bl: Float = 0.205
    for s in [Float(1), -1] {
        for n in 0..<14 {
            let u0 = Float(n) / 14
            let u1 = Float(n + 1) / 14
            func y(_ u: Float) -> Float { 0.024 * exp(-pow(u * 3.2, 2)) + 0.0135 * (1 - u) + 0.0012 }
            let p = V3(s * u0 * bw, y(u0), 0)
            let q = V3(s * u1 * bw, y(u1), 0)
            let l = V3(0, 0, bl / 2)
            if s > 0 {
                book.pane(p + l, q + l, q - l, p - l, cover)
                book.pane(
                    V3(p.x, 0.001, l.z - 0.003), V3(q.x, 0.001, l.z - 0.003), q + l - V3(0, 0.0008, 0.003),
                    p + l - V3(0, 0.0008, 0.003), paper)
            } else {
                book.pane(q + l, p + l, p - l, q - l, cover)
                book.pane(
                    V3(q.x, 0.001, l.z - 0.003), V3(p.x, 0.001, l.z - 0.003), p + l - V3(0, 0.0008, 0.003),
                    q + l - V3(0, 0.0008, 0.003), paper)
            }
        }
    }
    scene.put(book, place(s.three("book", V3(0.21, 0, 0.05)), turn: s.number("bookTurn", 0.5)))
    let clay = scene.material(
        Material(.plain, V3(0.34, 0.36, 0.34), rough: 0.55, shine: 0.03, bumps: 0.02, bump: 0.08))
    let stem = scene.material(Material(.plain, V3(0.10, 0.15, 0.05), rough: 0.6))
    let petal = scene.material(Material(.plain, V3(0.82, 0.78, 0.68), rough: 0.7, through: 0.4))
    let heart = scene.material(Material(.plain, V3(0.70, 0.42, 0.05)))
    var vase = Mesh()
    vase.turned(
        rounded([
            V2(0.001, 0.002), V2(0.026, 0.0), V2(0.036, 0.018), V2(0.038, 0.040), V2(0.028, 0.068),
            V2(0.0145, 0.090), V2(0.0135, 0.104), V2(0.0165, 0.112), V2(0.0145, 0.112), V2(0.0115, 0.104),
            V2(0.0120, 0.09), V2(0.001, 0.06),
        ]), clay, sides: 72)
    for k in 0..<7 {
        let a = Float(k) * 2.4
        let tall = d(0.09, 0.17)
        let o = V3(cos(a), 0, sin(a)) * d(0.02, 0.065)
        let head = V3(o.x, 0.11 + tall, o.z)
        vase.tube(
            [V3(0, 0.07, 0), V3(o.x * 0.15, 0.13, o.z * 0.15), V3(o.x * 0.6, 0.11 + tall * 0.6, o.z * 0.6), head],
            [0.0011, 0.0011, 0.0010, 0.0009], stem, sides: 6)
        let up = simd_normalize(V3(o.x * 6, 1, o.z * 6) + V3(d.bell(), 0, d.bell()) * 0.4)
        let x = simd_normalize(simd_cross(up, V3(0.3, 0.1, 1)))
        let z = simd_cross(x, up)
        vase.ball(head, V3(0.0048, 0.0036, 0.0048), heart, sides: 10)
        for n in 0..<15 {
            let b = Float(n) / 15 * 2 * .pi + d.bell() * 0.06
            let w = x * cos(b) + z * sin(b)
            let side = simd_cross(up, w) * 0.0030
            let long = d(0.0135, 0.0165)
            let lift = up * d(-0.001, 0.004)
            let i = vase.point(head + w * 0.003 - side * 0.5, up)
            let j = vase.point(head + w * long * 0.7 - side + lift, up)
            let c = vase.point(head + w * long + lift, up)
            let e = vase.point(head + w * long * 0.7 + side + lift, up)
            let f = vase.point(head + w * 0.003 + side * 0.5, up)
            vase.triangle(i, j, c, petal)
            vase.triangle(i, c, e, petal)
            vase.triangle(i, e, f, petal)
        }
    }
    scene.put(vase, place(s.three("vase", V3(-0.17, 0, -0.20))))
    // Light through the open window: the sky itself, asked for directly.
    let sky = s.number("sky", 3.0)
    if sky > 0 {
        scene.lamps.append(
            Lamp(
                pane: V3(x - 0.2, (lo + hi) / 2, (a + b) / 2), V3(0, 0, (b - a) / 2), V3(0, (hi - lo) / 2, 0),
                V3(0.80, 0.92, 1.05) * sky))
    }
    return scene
}
