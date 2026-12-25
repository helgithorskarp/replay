// Lights: fireworks over a bay, a town in the rain, a wheel by the water.
import Foundation
import simd

/// One shell: where it opens, how wide, what kind, how old it is, and its colours.
struct Shell {
    var at: V3
    var wide: Float
    var kind: Int
    var age: Float
    var colour: V3
    var second: V3
    var seed: Int
}

func burst(_ scene: inout Scene, _ shell: Shell, open: Float, bright: Float) {
    let fire = scene.material(Material(.streak, glow: V3(repeating: bright)))
    var d = Dice(shell.seed)
    var first = Mesh()
    var second = Mesh()
    var white = Mesh()
    let count = shell.kind == 1 ? 170 : (shell.kind == 2 ? 170 : 130)
    let drag: Float = shell.kind == 1 ? 1.15 : 2.0
    let speed = shell.wide * drag
    for k in 0..<count {
        // Evenly over a ball, with the small faults of a shell packed by hand.
        let y = 1 - 2 * (Float(k) + 0.5) / Float(count)
        let a = Float(k) * 2.399963 + d.bell() * 0.12
        let r = (1 - y * y).squareRoot()
        var way =
            simd_normalize(V3(r * cos(a), y, r * sin(a)) + V3(d.bell(), d.bell(), d.bell()) * 0.05)
            * (1 + 0.05 * d.bell())
        if shell.kind == 3 { way = simd_normalize(V3(cos(a), 0.18 * d.bell(), sin(a))) }
        let from = max(0, shell.age - open * (shell.kind == 1 ? 2.0 : 1))
        let to = shell.age * d(0.94, 1.0)
        let steps = 22
        func at(_ t: Float) -> V3 {
            let gone = (1 - exp(-drag * t)) / drag
            return shell.at + way * speed * gone - V3(0, 9.8 * (t - gone) / drag, 0) + V3(1.5, 0, 0) * t
        }
        let life: Float = shell.kind == 1 ? 3.6 : 2.4
        let line = (0...steps).map { at(from + (to - from) * Float($0) / Float(steps)) }
        let glow = (0...steps).map { n -> Float in
            let share = Float(n) / Float(steps)
            let t = from + (to - from) * share
            let fade = max(0, 1 - pow(t / life, 3))
            let slow = 1 / (0.25 + exp(-drag * t))
            let twinkle: Float = shell.kind == 1 ? (0.35 + 0.65 * d.one()) : (0.85 + 0.15 * d.one())
            return fade * twinkle * (shell.kind == 1 ? 0.05 + 0.95 * pow(share, 3) : 0.22 + 0.78 * share * share)
                * slow * 0.5
        }
        let thick = shell.wide * 0.0021
        let radii = (0...steps).map { thick * (0.55 + 0.6 * Float($0) / Float(steps)) }
        if shell.kind == 2 && k % 3 == 0 {
            second.tube(line, radii, fire, sides: 5) { glow[$0] }
        } else {
            first.tube(line, radii, fire, sides: 5) { glow[$0] }
        }
        if d.one() < 0.5 {
            white.ball(line.last!, V3(repeating: thick * 1.25), fire, sides: 6)
            for n in (white.places.count - 35)..<white.places.count where n >= 0 {
                white.places[n].x = glow.last! * 1.2
            }
        }
    }
    scene.put(first, tint: V4(shell.colour, 1), casts: false)
    scene.put(second, tint: V4(shell.second, 1), casts: false)
    scene.put(white, tint: V4(simd_mix(shell.colour, V3(1, 0.9, 0.75), V3(repeating: 0.5)), 1), casts: false)
    let fade = max(0.05, 1 - shell.age / 3.2)
    scene.lamps.append(
        Lamp(
            ball: shell.at - V3(0, shell.wide * 0.1, 0), shell.wide * 0.25,
            shell.colour * bright * shell.wide * shell.wide * 0.008 * fade))
}

func fireworks(_ s: Settings, _ cache: URL) -> Scene {
    var scene = Scene()
    // A bay with a town on the hills around it.
    let hills = highland("bay", seed: 61, width: 9000, top: 520, steep: 0.55, cut: 0.05, fine: 1025, cache: cache) {
        x, z in
        let back = simd_smoothstep(0.10, 0.24, -z + 0.10 * Noise.layers(x * 5, 3, 3, 62))
        let side = simd_smoothstep(0.20, 0.36, abs(x) + 0.05 * Noise.one(z * 7, 2, 63))
        return max(back, side) * (0.7 + 0.6 * Noise.layers(x * 7, z * 7, 3, 64))
            * simd_smoothstep(-0.5, -0.45, -abs(x)) * simd_smoothstep(-0.5, -0.45, -abs(z))
    }
    let earth = scene.material(Material(.plain, V3(0.05, 0.05, 0.045), bumps: 30, bump: 0.6))
    let sink: Float = 100  // the sea covers the flat middle
    scene.put(
        hills.tiles(
            material: earth, at: V3(0, -sink, 0),
            wanted: { x, z in
                max(hills.at(x, z), hills.at(x + 280, z), hills.at(x - 280, z), hills.at(x, z - 280)) > sink * 0.8
            }))
    let sea = scene.material(Material(.water))
    var m = Mesh()
    m.pane(V3(-20_000, 0, 20_000), V3(20_000, 0, 20_000), V3(20_000, 0, -20_000), V3(-20_000, 0, -20_000), sea)
    scene.put(m, casts: false)
    scene.waves = Waves(size: 60, wind: 4, towards: 1.2, height: s.number("ripples", 0.07), seed: 9)
    // Houses climbing the hills, street lamps between them.
    var d = Dice(65)
    var houses: [Int] = []
    let walls = scene.material(
        Material(.facade, bumps: 3.2, bump: 3.0, glow: V3(repeating: s.number("windows", 1.1))))
    let roof = scene.material(Material(.plain, V3(0.10, 0.07, 0.06)))
    for k in 0..<6 {
        var b = Mesh()
        let w = 7 + Float(k % 3) * 4
        let h = 6 + Float(k * k) * 1.6
        let l = 8 + Float(k % 2) * 5
        b.box(V3(-w / 2, -6, -l / 2), V3(w / 2, h, l / 2), walls)
        b.pane(
            V3(-w / 2, h + 0.1, l / 2), V3(w / 2, h + 0.1, l / 2), V3(w / 2, h + 0.1, -l / 2),
            V3(-w / 2, h + 0.1, -l / 2), roof)
        houses.append(scene.mesh(b))
    }
    let lampColours = [V3(1, 0.52, 0.18), V3(1, 0.62, 0.28), V3(1, 0.80, 0.55), V3(0.85, 0.92, 1)]
    let lampKinds = lampColours.map { c -> Int in
        let mat = scene.material(Material(.plain, V3(0, 0, 0), glow: c * s.number("streets", 26)))
        var b = Mesh()
        b.ball(.zero, V3(repeating: 0.85), mat, sides: 6)
        return scene.mesh(b)
    }
    for _ in 0..<15_000 {
        let x = d(-3600, 3600)
        let z = d(-4000, 1500)
        let y = hills.at(x, z) - sink
        let density = 1.1 - y / 170
        guard y > 2.5, d.one() < density, hills.normal(x, z).y > 0.80 else { continue }
        if d.one() < 0.72 {
            scene.put(
                houses[min(5, Int(d(0, 4.6) * (y < 25 ? 1.4 : 1)))], place(V3(x, y, z), turn: d(0, 6)),
                tint: V4(V3(0.30, 0.27, 0.24) * d(0.6, 1.4), 0.42), seed: Int(d(0, 9999)), casts: false)
        }
        if d.one() < 0.62 {
            scene.put(
                lampKinds[d.one() < 0.8 ? Int(d(0, 2.99)) : 3],
                place(V3(x + 7, y + 5.5, z + 6), size: V3(repeating: d(0.7, 1.3))), casts: false)
        }
    }
    // A road along the water.
    for k in stride(from: -3400, to: 3400, by: 26) as StrideTo<Float> {
        var z: Float = 1500
        while z > -4200, hills.at(k, z) - sink < 3.5 { z -= 12 }
        if z > -4100 { scene.put(lampKinds[1], place(V3(k, 9, z), size: V3(repeating: 1.25)), casts: false) }
    }
    let open = s.number("open", 0.9)
    let bright = s.number("bright", 60)
    for q in (s.values["shells"] as? [[NSNumber]] ?? []).map({ $0.map(\.floatValue) }) {  // x, y, z, width, kind, age, colour r g b
        burst(
            &scene,
            Shell(
                at: V3(q[0], q[1], q[2]), wide: q[3], kind: Int(q[4]), age: q[5], colour: V3(q[6], q[7], q[8]),
                second: q.count > 11 ? V3(q[9], q[10], q[11]) : V3(1, 0.8, 0.5), seed: Int(q[0] * 3 + q[1])),
            open: open, bright: bright)
        // The way up.
        if q[4] < 5, q[5] < 1.4 {
            let fire = scene.material(Material(.streak, glow: V3(repeating: bright * 0.10)))
            var t = Mesh()
            var e = Dice(Int(q[1]))
            let line = (0...20).map { n -> V3 in
                let u = Float(n) / 20
                return V3(q[0] - 14 * (1 - u) + e.bell() * 0.5, q[1] * (0.45 + 0.55 * u), q[2])
            }
            t.tube(line, line.map { _ in 0.35 }, fire, sides: 5) { pow(Float($0) / 20, 2) * 0.6 }
            scene.put(t, tint: V4(1, 0.65, 0.3, 1), casts: false)
        }
    }
    // The edge of the water where people stand, and the rail they lean on.
    let dark = scene.material(Material(.plain, V3(0.03, 0.03, 0.035), rough: 0.7, shine: 0.03))
    let stone = scene.material(Material(.plain, V3(0.16, 0.15, 0.14), bumps: 0.4, bump: 0.2))
    if let q = s.list("quay") {  // z, height
        var b = Mesh()
        b.box(V3(-60, -4, q[0]), V3(60, q[1], q[0] + 40), stone)
        for x in stride(from: -30, through: 30, by: 1.5) as StrideThrough<Float> {
            b.tube([V3(x, q[1], q[0] + 0.25), V3(x, q[1] + 1.05, q[0] + 0.25)], [0.022, 0.022], dark, sides: 6)
        }
        for y in [0.35, 0.70, 1.06] as [Float] {
            b.tube(
                [V3(-30, q[1] + y, q[0] + 0.25), V3(30, q[1] + y, q[0] + 0.25)],
                [y > 1 ? 0.03 : 0.014, y > 1 ? 0.03 : 0.014], dark, sides: 6)
        }
        scene.put(b)
        for (n, one) in (s.values["people"] as? [[NSNumber]] ?? []).enumerated() {
            let p = one.map(\.floatValue)
            scene.put(
                person(
                    height: p[3], stride: 0.04, arms: 0.03, coat: n % 3 != 1, hood: n % 4 == 3, coatMaterial: dark,
                    legMaterial: dark, skinMaterial: dark), place(V3(p[0], q[1] - 0.02, p[1]), turn: p[2]))
        }
    }
    return scene
}

// MARK: The town

func tower(_ k: Int, _ walls: Int, _ roof: Int, _ red: Int) -> Mesh {
    var b = Mesh()
    var d = Dice(300 + k)
    let w = d(16, 34)
    let l = d(16, 34)
    let h = d(28, 85) * (k % 5 == 0 ? 2.1 : 1)
    b.box(V3(-w / 2, 0, -l / 2), V3(w / 2, h, l / 2), walls)
    if k % 3 == 0 { b.box(V3(-w * 0.36, h, -l * 0.36), V3(w * 0.36, h * 1.22, l * 0.36), walls) }
    if k % 4 == 1 { b.box(V3(-w * 0.75, 0, -l * 0.6), V3(w * 0.75, h * 0.35, l * 0.6), walls) }
    let top = k % 3 == 0 ? h * 1.22 : h
    let i = k % 3 == 0 ? Float(0.36) : 0.5
    b.pane(
        V3(-w * i, top + 0.05, l * i), V3(w * i, top + 0.05, l * i), V3(w * i, top + 0.05, -l * i),
        V3(-w * i, top + 0.05, -l * i), roof)
    for _ in 0..<5 {
        let x = d(-0.3, 0.3) * w * 0.8
        let z = d(-0.3, 0.3) * l * 0.8
        let a = d(1, 3)
        b.box(V3(x - a, top, z - a), V3(x + a, top + d(1.5, 4), z + a), roof)
    }
    if h > 75 {
        b.tube([V3(0, top, 0), V3(0, top + h * 0.18, 0)], [0.35, 0.12], roof, sides: 6)
        b.ball(V3(0, top + h * 0.18, 0), V3(repeating: 0.7), red, sides: 8)
    }
    return b
}

func skyline(_ s: Settings) -> Scene {
    var scene = Scene()
    var d = Dice(s.whole("seed", 71))
    let walls = scene.material(
        Material(.facade, shine: 0.04, bumps: 3.4, bump: 3.3, glow: V3(repeating: s.number("windows", 1))))
    let roof = scene.material(Material(.plain, V3(0.09, 0.09, 0.10)))
    let red = scene.material(Material(.plain, V3(0, 0, 0), glow: V3(1, 0.05, 0.03) * 30))
    let street = scene.material(Material(.asphalt, V3(0.05, 0.05, 0.055), rough: 0.5, bumps: 0.4))
    let sea = scene.material(Material(.water))
    let kinds = (0..<18).map { scene.mesh(tower($0, walls, roof, red)) }
    let paints = [
        V3(0.16, 0.15, 0.15), V3(0.24, 0.21, 0.18), V3(0.09, 0.10, 0.13), V3(0.20, 0.13, 0.10),
        V3(0.30, 0.29, 0.27),
    ]
    let river = s.number("river", 0)  // half its width; the town stands on both banks
    var m = Mesh()
    let far: Float = 9000
    m.pane(V3(-far, 0, far), V3(far, 0, far), V3(far, 0, river), V3(-far, 0, river), street)
    m.pane(V3(-far, 0, -river), V3(far, 0, -river), V3(far, 0, -far), V3(-far, 0, -far), street)
    if river > 0 { m.pane(V3(-far, -3, river), V3(far, -3, river), V3(far, -3, -river), V3(-far, -3, -river), sea) }
    scene.put(m)
    scene.waves = Waves(size: 40, wind: 3, towards: 0.3, height: s.number("ripples", 0.05), seed: 19)
    let block: Float = 62
    let bulbs = [V3(1, 0.58, 0.24), V3(1, 0.70, 0.40), V3(0.9, 0.95, 1), V3(1, 0.12, 0.05)].map { c -> Int in
        let mat = scene.material(Material(.plain, V3(0, 0, 0), glow: c * s.number("streets", 20)))
        var b = Mesh()
        b.ball(.zero, V3(repeating: 0.5), mat, sides: 6)
        return scene.mesh(b)
    }
    for j in -60...10 {
        for i in -45...45 {
            let x = (Float(i) + 0.5) * block
            let z = (Float(j) + 0.5) * block
            if abs(z) < river + 26 { continue }
            if let q = s.list("clear"), simd_distance(V2(x, z), V2(q[0], q[1])) < q[2] { continue }
            let centre = exp(-pow(simd_length(V2(x - 250, z + 1500)) / 1300, 2))
            let low = 0.35 + 1.15 * centre + 0.35 * Noise.layers(x / 500, z / 500, 2, 72)
            if d.one() < 0.93 {
                scene.put(
                    kinds[Int(d(0, 17.99))],
                    place(
                        V3(x + d(-5, 5), 0, z + d(-5, 5)), turn: Float(Int(d(0, 4))) * .pi / 2,
                        size: V3(1, simd_clamp(low * d(0.6, 1.3), 0.18, 2.1), 1)),
                    tint: V4(paints[Int(d(0, 4.99))] * d(0.7, 1.2), s.number("lit", 0.5) * d(0.5, 1.3)),
                    seed: Int(d(0, 9999)))
            }
            for _ in 0..<5 {  // lamps and cars along the streets
                let along = d(-0.5, 0.5) * block
                let which = d.one()
                scene.put(
                    bulbs[which < 0.45 ? 0 : (which < 0.7 ? 1 : (which < 0.86 ? 2 : 3))],
                    place(
                        V3(x + block / 2 + d(-4, 4), which < 0.7 ? 7 : 0.9, z + along),
                        size: V3(repeating: which < 0.7 ? 1 : 0.6)), casts: false)
                scene.put(
                    bulbs[d.one() < 0.6 ? 0 : 3],
                    place(
                        V3(x + along, d.one() < 0.6 ? 7 : 0.9, z + block / 2 + d(-4, 4)), size: V3(repeating: 0.8)),
                    casts: false)
            }
        }
    }
    if river > 0 {
        for side in [Float(1), -1] {
            for x in stride(from: -2500, to: 2500, by: 28) as StrideTo<Float> {
                scene.put(bulbs[0], place(V3(x, 5, side * (river + 6)), size: V3(repeating: 1.1)), casts: false)
            }
        }
    }
    return scene
}

/// Drops on a pane of glass, and a town that is out of focus behind it.
func rain(_ s: Settings) -> Scene {
    var scene = Scene()
    var d = Dice(s.whole("seed", 81))
    let drop = scene.material(Material(.glass, V3(1, 1, 1), rough: 0, shine: 1.33))
    // Caps of water, a few different outlines, all sitting on the glass at z = 0.
    let caps = (0..<10).map { k -> Int in
        var m = Mesh()
        let rows = 9
        let sides = 28
        let tall: Float = k < 6 ? 0.42 : 0.36
        func radius(_ a: Float) -> Float {
            1 + 0.10 * sin(a * 2 + Float(k)) + 0.07 * sin(a * 3 + Float(k) * 2.1)
                + (k > 6 ? 0.45 * pow(max(0, sin(a)), 3) : 0)
        }
        var ids: [[UInt32]] = []
        for j in 0...rows {
            var line: [UInt32] = []
            for i in 0...sides {
                let a = Float(i % sides) / Float(sides) * 2 * .pi
                let b = Float(j) / Float(rows) * .pi / 2
                let r = radius(a) * cos(b)
                line.append(
                    m.point(V3(cos(a) * r, sin(a) * r - 0.10 * sin(b), tall * sin(b) * (1 - 0.12 * sin(a))), .zero))
            }
            ids.append(line)
        }
        for j in 0..<rows {
            for i in 0..<sides { m.quad(ids[j][i], ids[j][i + 1], ids[j + 1][i + 1], ids[j + 1][i], drop) }
        }
        m.smooth()
        for j in 0...rows {
            let a = Int(ids[j][0])
            let b = Int(ids[j][sides])
            let n = simd_normalize(m.normals[a] + m.normals[b])
            m.normals[a] = n
            m.normals[b] = n
        }
        let c = m.point(.zero, V3(0, 0, -1))
        var ring: [UInt32] = []
        for i in 0...sides {
            let a = Float(i % sides) / Float(sides) * 2 * .pi
            ring.append(m.point(V3(cos(a), sin(a), 0) * radius(a), V3(0, 0, -1)))
        }
        for i in 0..<sides { m.triangle(c, ring[i + 1], ring[i], drop) }
        return scene.mesh(m)
    }
    // The outside is where z is negative, so the caps point that way.
    var taken: [V3] = []
    let wide = s.number("wide", 0.30)
    let high = s.number("high", 0.38)
    func put(_ x: Float, _ y: Float, _ r: Float, _ k: Int, _ long: Float = 1) {
        var m = matrix_identity_float4x4
        m.columns.0.x = r
        m.columns.1.y = r * long
        m.columns.2.z = -r
        m.columns.3 = V4(x, y, 0, 1)
        m.columns.0.x = -r
        scene.put(caps[k], m)
        taken.append(V3(x, y, r * max(1, long * 0.8)))
    }
    // A few that run down and leave small ones behind.
    for _ in 0..<s.whole("runs", 9) {
        var x = d(-wide, wide)
        var y = d(-high * 0.2, high)
        let r = d(0.0028, 0.0046)
        put(x, y, r, 7 + Int(d(0, 2.99)), 1.25)
        while y < high + 0.02 {
            y += d(0.006, 0.016)
            x += d.bell() * 0.0008
            put(x, y, r * d(0.12, 0.42), Int(d(0, 5.99)), d(1, 1.8))
        }
    }
    for (count, low, top) in [(260, 0.0022, 0.0042), (1200, 0.0010, 0.0022), (6500, 0.00035, 0.0009)]
        as [(Int, Float, Float)]
    {
        for _ in 0..<count {
            let x = d(-wide, wide)
            let y = d(-high, high)
            let r = low + (top - low) * d.one() * d.one()
            if taken.suffix(1800).contains(where: {
                let u = V2($0.x - x, $0.y - y)
                return simd_length_squared(u) < pow($0.z + r, 2)
            }) {
                continue
            }
            put(x, y, r, Int(d(0, 6.99)), d(0.95, 1.2))
        }
    }
    // The town: lamps and signs of every colour, near and far.
    let colours = [
        V3(1, 0.50, 0.16), V3(1, 0.62, 0.30), V3(1, 0.78, 0.52), V3(1, 0.07, 0.04), V3(0.10, 0.75, 1),
        V3(0.95, 0.10, 0.55), V3(0.15, 1, 0.45), V3(0.95, 0.96, 1),
    ]
    let lights = colours.map { c -> Int in
        let mat = scene.material(Material(.plain, V3(0, 0, 0), glow: c * s.number("bright", 20)))
        var b = Mesh()
        b.ball(.zero, V3(repeating: 1), mat, sides: 8)
        return scene.mesh(b)
    }
    for n in 0..<s.whole("lights", 260) {
        let z = -d(28, 230)
        let x = d(-0.75, 0.75) * -z
        let y = n % 3 == 0 ? -14 + d(0, 2) : -14 + 46 * pow(d.one(), 1.7) * (-z / 120)
        let pick = d.one()
        let k = n % 3 == 0 ? (d.one() < 0.55 ? 3 : 7) : (pick < 0.62 ? Int(d(0, 2.99)) : Int(d(3, 7.99)))
        scene.put(
            lights[k], place(V3(x, y, z), size: V3(repeating: d(0.16, 0.38) * (-z / 90 + 0.35))), casts: false)
    }
    let walls = scene.material(
        Material(.facade, bumps: 3.4, bump: 3.3, glow: V3(repeating: s.number("windows", 0.5))))
    let roof = scene.material(Material(.plain, V3(0.05, 0.05, 0.06)))
    let wet = scene.material(Material(.asphalt, V3(0.04, 0.04, 0.045), rough: 0.25, bumps: -0.2))
    for n in 0..<46 {
        let z = -d(60, 420)
        let x = d(-0.9, 0.9) * -z
        scene.put(
            tower(n % 18, walls, roof, wet), place(V3(x, -16, z), size: V3(0.7, d(0.4, 0.9), 0.7)),
            tint: V4(V3(0.14, 0.13, 0.14), 0.45), seed: n * 7)
    }
    var m = Mesh()
    m.pane(V3(-900, -16, 0), V3(900, -16, 0), V3(900, -16, -900), V3(-900, -16, -900), wet)
    scene.put(m)
    if s.whole("sill", 0) > 0 {  // a cup on the sill
        let wood_ = scene.material(Material(.wood, V3(0.24, 0.14, 0.075), rough: 0.4, shine: 0.04, bumps: 1))
        var b = Mesh()
        b.box(V3(-0.6, -0.24, 0.012), V3(0.6, -0.20, 0.34), wood_)
        scene.put(b)
        cup(
            &scene, at: V3(s.number("cup", -0.06), -0.20, 0.10), turn: 2.4, tone: V3(0.62, 0.60, 0.56), latte: false
        )
        scene.lamps.append(Lamp(ball: V3(0.5, 0.6, 0.9), 0.12, V3(1, 0.62, 0.32) * s.number("room", 0.10)))
    }
    return scene
}

func umbrella(_ cloth: Int, _ iron: Int) -> Mesh {
    var m = Mesh()
    let sides = 8
    let r: Float = 0.56
    let y: Float = 2.02
    for k in 0..<sides {
        let a = Float(k) / Float(sides) * 2 * .pi
        let b = Float(k + 1) / Float(sides) * 2 * .pi
        var ids: [[UInt32]] = []
        for j in 0...8 {
            var line: [UInt32] = []
            for i in 0...6 {
                let t = Float(j) / 8
                let u = Float(i) / 6
                let c = a + (b - a) * u
                let sag = 1 - 0.07 * sin(.pi * u) * t
                line.append(
                    m.point(
                        V3(
                            cos(c) * r * t * sag, y + 0.24 * (1 - t * t) - 0.02 * sin(.pi * u) * t,
                            sin(c) * r * t * sag), .zero))
            }
            ids.append(line)
        }
        for j in 0..<8 {
            for i in 0..<6 { m.quad(ids[j][i], ids[j][i + 1], ids[j + 1][i + 1], ids[j + 1][i], cloth) }
        }
    }
    m.smooth()
    m.tube([V3(0, 1.02, 0), V3(0, y + 0.30, 0)], [0.008, 0.008], iron, sides: 6)
    return m
}

/// A narrow street after rain, signs on both sides, somebody walking home.
func street(_ s: Settings) -> Scene {
    var scene = Scene()
    var d = Dice(s.whole("seed", 91))
    let road = scene.material(
        Material(.asphalt, V3(0.07, 0.07, 0.075), rough: 0.22, bumps: s.number("puddles", 0.08)))
    let wall = scene.material(Material(.plain, V3(0.09, 0.085, 0.08), bumps: 0.5, bump: 0.2))
    let iron = scene.material(Material(.plain, V3(0.03, 0.03, 0.03), rough: 0.4, shine: 0.04))
    var m = Mesh()
    m.pane(V3(-40, 0, 30), V3(40, 0, 30), V3(40, 0, -300), V3(-40, 0, -300), road)
    scene.put(m)
    let half: Float = 3.6
    let rooms = scene.material(
        Material(.facade, bumps: 1.7, bump: 2.9, glow: V3(repeating: s.number("windows", 0.55))))
    let colours = [
        V3(1, 0.42, 0.12), V3(1, 0.07, 0.05), V3(0.10, 0.65, 1), V3(1, 0.12, 0.50), V3(1, 0.80, 0.50),
        V3(0.12, 0.95, 0.45), V3(1, 0.92, 0.80),
    ]
    let bright = s.number("bright", 5)
    let signs = colours.map {
        scene.material(Material(.plain, V3(0.02, 0.02, 0.02), glow: $0 * bright, lamp: true))
    }
    let shop = scene.material(Material(.pane, glow: V3(1, 0.72, 0.42) * bright * 0.55, lamp: true))
    for side in [Float(-1), 1] {
        var z: Float = 18
        var n = 0
        while z > -190 {
            let w = d(4.5, 8)
            let h = d(8, 21)
            let back = half + d(0, 0.5)
            var b = Mesh()
            let x0 = side * back
            let x1 = side * (back + 9)
            b.box(V3(min(x0, x1), 0, z - w), V3(max(x0, x1), 3.1, z), wall)
            b.box(V3(min(x0, x1), 3.1, z - w), V3(max(x0, x1), h, z), rooms)
            scene.put(b, tint: V4(V3(0.12, 0.11, 0.11) * d(0.7, 1.5), 0.5), seed: n * 11 + (side > 0 ? 500 : 0))
            if d.one() < 0.8 {  // a shop window
                var p = Mesh()
                let x = x0 - side * 0.03
                let a = z - 0.6
                let c = z - w + 0.6
                if side < 0 {
                    p.pane(V3(x, 0.5, a), V3(x, 0.5, c), V3(x, 2.5, c), V3(x, 2.5, a), shop)
                } else {
                    p.pane(V3(x, 0.5, c), V3(x, 0.5, a), V3(x, 2.5, a), V3(x, 2.5, c), shop)
                }
                scene.put(p, seed: n)
                scene.lamps.append(
                    Lamp(
                        pane: V3(x - side * 0.1, 1.5, (a + c) / 2), V3(0, 0, (a - c) / 2), V3(0, 1, 0),
                        V3(1, 0.72, 0.42) * bright * 0.35))
                var aw = Mesh()
                aw.beam(V3(x0 - side * 0.5, 2.75, a + 0.2), V3(x0 - side * 0.5, 2.75, c - 0.2), 1.0, 0.06, iron)
                scene.put(aw)
            }
            for _ in 0..<Int(d(1, 3.6)) {  // signs that stand out over the street
                let k = Int(d(0, 6.99))
                let y = d(3.0, 6.8)
                let q = z - d(0.4, w - 0.4)
                let tall = d(0.6, 2.2)
                let out = d(0.45, 0.85)
                var p = Mesh()
                let a = side * (back - 0.12)
                let c = a - side * out
                p.box(V3(min(a, c), y, q - 0.08), V3(max(a, c), y + tall, q + 0.08), signs[k])
                p.box(
                    V3(min(a, c) - 0.04, y + tall, q - 0.11), V3(max(a, c) + 0.04, y + tall + 0.05, q + 0.11), iron)
                p.box(V3(min(a, c) - 0.04, y - 0.05, q - 0.11), V3(max(a, c) + 0.04, y, q + 0.11), iron)
                scene.put(p)
                scene.lamps.append(
                    Lamp(
                        pane: V3((a + c) / 2, y + tall / 2, q + 0.14), V3(out / 2, 0, 0), V3(0, tall / 2, 0),
                        colours[k] * bright))
            }
            z -= w + 0.1
            n += 1
        }
    }
    for k in 0..<7 {
        let y = d(6, 9)
        let z = -d(4, 90)
        let line = (0...16).map { n -> V3 in
            let t = Float(n) / 16
            return V3(-half + 2 * half * t, y - 0.8 * sin(.pi * t) + Float(k % 3) * 0.3, z + d.one() * 0.02)
        }
        var w = Mesh()
        w.tube(line, line.map { _ in 0.014 }, iron, sides: 5)
        scene.put(w)
    }
    let coat = scene.material(Material(.plain, V3(0.035, 0.035, 0.045), rough: 0.6, shine: 0.03))
    let cloth = [V3(0.03, 0.03, 0.035), V3(0.45, 0.45, 0.44), V3(0.35, 0.03, 0.03)].map {
        scene.material(Material(.plain, $0, rough: 0.45, shine: 0.04, through: 0.25))
    }
    for (n, one) in (s.values["people"] as? [[NSNumber]] ?? [[0.3, -4, 0, 1.70, 0]]).enumerated() {
        let q = one.map(\.floatValue)
        scene.put(
            person(
                height: q[3], stride: 0.17, arms: 0.10, hood: true, coatMaterial: coat, legMaterial: coat,
                skinMaterial: coat), place(V3(q[0], 0, q[1]), turn: .pi + q[2]))
        let k = q[3] / 1.75
        scene.put(
            umbrella(cloth[Int(q[4])], iron),
            place(
                V3(q[0] + 0.10, (q[3] - 1.75) * 0.9, q[1] - 0.02), turn: Float(n), size: V3(k, k, k), lean: 0.10,
                leanTo: Float(n) * 2))
    }
    return scene
}

/// A great wheel by the harbour at the end of a fair day.
func wheel(_ s: Settings) -> Scene {
    var scene = Scene()
    var d = Dice(101)
    let iron = scene.material(Material(.plain, V3(0.55, 0.55, 0.57), rough: 0.4, shine: 0.05))
    let cab = scene.material(Material(.plain, V3(0.50, 0.50, 0.52), rough: 0.3, shine: 0.05))
    let sea = scene.material(Material(.water))
    let stone = scene.material(Material(.plain, V3(0.12, 0.115, 0.11)))
    let r: Float = 27
    let hub = V3(0, 33, -10)
    let bright = s.number("bright", 14)
    let main = V3(
        s.three("colour", V3(1, 0.30, 0.10)).x, s.three("colour", V3(1, 0.30, 0.10)).y,
        s.three("colour", V3(1, 0.30, 0.10)).z)
    let bulb = scene.material(Material(.plain, V3(0, 0, 0), glow: main * bright))
    let white = scene.material(Material(.plain, V3(0, 0, 0), glow: V3(1, 0.78, 0.5) * bright))
    let glow = scene.material(Material(.plain, V3(0.1, 0.1, 0.1), glow: V3(1, 0.75, 0.45) * bright * 0.10))
    var m = Mesh()
    for side in [Float(-1.1), 1.1] {
        for (radius, thick) in [(r, 0.20), (r - 2.4, 0.13)] as [(Float, Float)] {
            let line = (0...120).map { n -> V3 in
                let a = Float(n) / 120 * 2 * .pi
                return hub + V3(cos(a) * radius, sin(a) * radius, side)
            }
            m.tube(line, line.map { _ in thick }, iron, sides: 6)
        }
        for k in 0..<72 {
            let a = Float(k) / 72 * 2 * .pi
            let b = a + .pi / 72
            m.tube(
                [hub + V3(cos(a) * r, sin(a) * r, side), hub + V3(cos(b) * (r - 2.4), sin(b) * (r - 2.4), side)],
                [0.05, 0.05], iron, sides: 4)
        }
        for k in 0..<24 {
            let a = Float(k) / 24 * 2 * .pi
            let way = V3(cos(a), sin(a), 0)
            m.tube(
                [hub + V3(0, 0, side * 1.6), hub + way * (r - 2.4) + V3(0, 0, side)], [0.05, 0.05], iron, sides: 5)
            var q: Float = 3
            while q < r - 2.6 {
                m.ball(
                    hub + way * q + V3(0, 0, side * (1.6 - 0.6 * q / r) + (side > 0 ? 0.12 : -0.12)),
                    V3(repeating: 0.115), k % 2 == 0 ? bulb : white, sides: 6)
                q += 0.85
            }
        }
        for k in 0..<240 {
            let a = Float(k) / 240 * 2 * .pi
            m.ball(
                hub + V3(cos(a) * r, sin(a) * r, side * 1.2), V3(repeating: 0.13), k % 10 < 5 ? bulb : white,
                sides: 6)
        }
        for x in [Float(-13), 13] { m.beam(V3(x, 2, hub.z + side * 5), hub + V3(0, 0, side * 2.2), 0.8, 0.8, iron) }
    }
    m.tube([hub - V3(0, 0, 3), hub + V3(0, 0, 3)], [1.1, 1.1], iron, sides: 20, closed: true)
    for k in 0..<24 {
        let a = Float(k) / 24 * 2 * .pi
        let p = hub + V3(cos(a) * r, sin(a) * r - 1.9, 0)
        m.ball(p, V3(1.05, 1.15, 0.95), cab, sides: 16)
        m.box(p + V3(-0.85, -0.15, -0.99), p + V3(0.85, 0.55, 0.99), glow)
    }
    scene.put(m)
    var g = Mesh()
    g.box(V3(-900, -3, -900), V3(900, 2, 8), stone)
    g.pane(V3(-6000, 0, 6000), V3(6000, 0, 6000), V3(6000, 0, -6000), V3(-6000, 0, -6000), sea)
    scene.put(g)
    scene.waves = Waves(size: 40, wind: 3.2, towards: 1.4, height: s.number("ripples", 0.05), seed: 23)
    // Stalls along the quay, the town behind them.
    let bulbs = [V3(1, 0.62, 0.28), V3(1, 0.30, 0.12), V3(0.3, 0.7, 1), V3(1, 0.85, 0.6), V3(1, 0.15, 0.4)].map {
        c -> Int in
        let mat = scene.material(Material(.plain, V3(0, 0, 0), glow: c * bright))
        var b = Mesh()
        b.ball(.zero, V3(repeating: 0.16), mat, sides: 6)
        return scene.mesh(b)
    }
    let tentCloth = [V3(0.62, 0.10, 0.07), V3(0.70, 0.66, 0.56), V3(0.08, 0.22, 0.40)].map {
        scene.material(Material(.plain, $0, through: 0.35, glow: $0 * V3(1, 0.7, 0.4) * bright * 0.045))
    }
    for n in 0..<34 {
        let x = Float(n - 17) * 6.4 + d(-1, 1)
        let z = d(-6, 2)
        let w = d(1.6, 2.6)
        var t = Mesh()
        let tip = V3(0, 4.4, 0)
        let mat = tentCloth[n % 3]
        for k in 0..<8 {
            let a = Float(k) / 8 * 2 * .pi
            let b = Float(k + 1) / 8 * 2 * .pi
            let p = V3(cos(a) * w, 2.5, sin(a) * w)
            let q = V3(cos(b) * w, 2.5, sin(b) * w)
            let i = t.point(p, simd_normalize(V3(cos(a), 1, sin(a))))
            let j = t.point(q, simd_normalize(V3(cos(b), 1, sin(b))))
            let c = t.point(tip, V3(0, 1, 0))
            t.triangle(i, c, j, mat)
            t.pane(p - V3(0, 0.4, 0), q - V3(0, 0.4, 0), q, p, mat)
        }
        t.box(V3(-w * 0.7, 0, -w * 0.7), V3(w * 0.7, 1.1, w * 0.7), stone)
        scene.put(t, place(V3(x, 2, z)))
        for k in 0..<7 {
            scene.put(bulbs[(n + k / 3) % 5], place(V3(x - w + Float(k) * w / 3, 4.45, z + w)), casts: false)
        }
    }
    for x in stride(from: -200, to: 200, by: 11) as StrideTo<Float> {
        scene.put(bulbs[0], place(V3(x, 7, 6.5), size: V3(repeating: 2)), casts: false)
    }
    let walls = scene.material(
        Material(.facade, bumps: 3.2, bump: 3.2, glow: V3(repeating: s.number("windows", 0.8))))
    let roof = scene.material(Material(.plain, V3(0.06, 0.06, 0.07)))
    for n in 0..<70 {
        scene.put(
            tower(n % 18, walls, roof, bulb),
            place(
                V3(d(-520, 520), 1, d(-620, -130)), turn: Float(n % 4) * .pi / 2, size: V3(0.8, d(0.22, 0.62), 0.8)),
            tint: V4(V3(0.17, 0.15, 0.14), 0.45), seed: n * 3)
    }
    let dark = scene.material(Material(.plain, V3(0.03, 0.03, 0.03)))
    for n in 0..<26 {
        scene.put(
            person(
                height: d(1.5, 1.85), stride: 0.2, arms: 0.1, coatMaterial: dark, legMaterial: dark,
                skinMaterial: dark), place(V3(Float(n - 13) * 5 + d(-2, 2), 2, d(4, 7)), turn: d(0, 6)))
    }
    return scene
}
