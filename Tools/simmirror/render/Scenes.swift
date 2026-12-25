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
    case "street": street(s)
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
    case "pool": Waves(size: 7, wind: 2.0, towards: 0.8, height: s.number("ripples", 0.020), depth: 1.5, shortest: 0.05, time: second, seed: 15, spreadOut: 0.4)
    case "north": Waves(size: 34, wind: 3.0, towards: 0.9, height: s.number("ripples", 0.030), time: second, seed: 6)
    default: nil
    }
}

/// High mountains: `width` metres across, `top` metres from the valley to the highest point.
func highland(_ name: String, seed: Int, width: Float, top: Float, steep: Float, cut: Float, fine: Int, cache: URL,
              shape: @escaping (Float, Float) -> Float) -> Land {
    Land.kept("\(name)-\(seed)-\(Int(width))-\(Int(top))-\(Int(steep * 100))-\(Int(cut * 1e6))-\(fine)", in: cache) {
        func rise(_ x: Float, _ z: Float) -> Float { max(0.02, shape(x / width, z / width)) * top / 60 }
        var land = Land(n: 257, size: width) { x, z in
            top * 0.30 * max(0, 0.5 + Noise.layers(x / width * 5, z / width * 5, 6, seed)) * simd_smoothstep(-0.5, -0.4, -max(abs(x), abs(z)) / width)
        }
        land.weather(steps: 220, cut: cut, steepest: steep, seed: seed, rise: rise)
        var n = 513, steps = 60, rough: Float = 40
        while n <= fine {
            let k = n
            let old = land, bend = width * 0.022 * 256 / Float(k), wave = bend * 5
            // Rivers on a grid run straight; bending the whole land takes that out of them.
            land = Land(n: n, size: width) { x, z in
                old.smoothAt(x + bend * Noise.layers(x / wave, z / wave, 3, seed + k + 1), z + bend * Noise.layers(x / wave, z / wave, 3, seed + k + 2))
                    + rough * Noise.layers(x / (width / Float(k) * 5), z / (width / Float(k) * 5), 3, seed + k)
            }
            land.weather(steps: steps, cut: cut, steepest: steep, seed: seed) { x, z in rise(x, z) * 0.6 }
            n = (n - 1) * 2 + 1; steps = max(8, steps / 3); rough *= 0.5
        }
        return land
    }
}

/// A finer piece of ground around the camera, laid over the land and sunk into it at the rim.
func foreground(_ land: inout Land, at centre: V2, size: Float, cells: Int, _ more: (Float, Float) -> Float) -> Land {
    let old = land
    var near = Land(n: cells, size: size) { x, z in
        let far = max(abs(x), abs(z)) / (size / 2), sink = simd_smoothstep(0.90, 1.0, far)
        return old.smoothAt(x + centre.x, z + centre.y) + more(x + centre.x, z + centre.y) * (1 - sink) - sink * (land.step * 0.8 + 0.5)
    }
    // The coarse land gives way below it.
    for j in 0..<land.n { for i in 0..<land.n {
        let x = Float(i) * land.step - land.size / 2 - centre.x, z = Float(j) * land.step - land.size / 2 - centre.y
        let d = max(abs(x), abs(z)) / (size / 2 - land.step * 1.5)
        if d < 1 { land.h[j * land.n + i] -= land.step * 1.5 * min(1, (1 - d) * 6) + 0.4 }
    } }
    return near
}

/// A small tent with a lamp inside.
func tent(_ scene: inout Scene, at p: V3, turn: Float, colour: V3, glow: Float) {
    let cloth = scene.material(Material(.plain, colour, rough: 0.7, through: 0.45, bumps: 0.5, bump: 0.05, glow: colour * colour * glow))
    let half: Float = 1.15, high: Float = 1.25
    var m = Mesh()
    let rows = 20, sides = 40
    var ids: [[UInt32]] = []
    for j in 0...rows {
        var line: [UInt32] = []
        for i in 0...sides {
            let a = Float(i) / Float(sides) * 2 * .pi, b = Float(j) / Float(rows) * .pi / 2
            // A dome drawn over two crossed poles: tight between them, proud along them.
            let pole = pow(abs(cos(2 * (a - .pi / 4))), 6) * 0.10 * sin(b * 2) + 0.95
            let square = 1 / pow(pow(abs(cos(a)), 3.4) + pow(abs(sin(a)), 3.4), 1 / 3.4)
            let r = half * cos(b) * pole * (1 + (square - 1) * cos(b))
            line.append(m.point(V3(cos(a) * r * 1.15, high * sin(b), sin(a) * r), .zero, V2(Float(i) / Float(sides), Float(j) / Float(rows))))
        }
        ids.append(line)
    }
    for j in 0..<rows { for i in 0..<sides { m.quad(ids[j][i], ids[j + 1][i], ids[j + 1][i + 1], ids[j][i + 1], cloth) } }
    m.smooth()
    scene.put(m, place(p, turn: turn))
    if glow > 0 { scene.lamps.append(Lamp(ball: p + V3(0, 0.75, 0), 0.12, V3(1, 0.72, 0.42) * glow * 1.4)) }
}

func mountains(_ s: Settings, _ cache: URL) -> Scene {
    var scene = Scene()
    let seed = s.whole("seed", 5), width = s.number("width", 26_000), top = s.number("top", 3400)
    var land = highland("range", seed: seed, width: width, top: top, steep: s.number("steep", 1.1), cut: s.number("cut", 0.09),
                        fine: s.whole("fine", 2049), cache: cache) { x, z in
        // One great chain across the picture, lower hills before it.
        let bend = 0.10 * Noise.layers(x * 3, z * 3, 3, seed + 60)
        let chain = exp(-pow((z + 0.16 + bend) / 0.13, 2)), hills = 0.34 + 0.25 * Noise.layers(x * 4, z * 4, 3, seed + 61)
        return max(chain * (0.85 + 0.35 * Noise.layers(x * 5, z * 2, 2, seed + 62)), hills) * simd_smoothstep(-0.5, -0.42, -abs(x)) * simd_smoothstep(-0.5, -0.40, -abs(z))
    }
    let line = s.number("snow", 1300)
    let rock = scene.material(Material(.mountain, s.three("rock", V3(0.17, 0.155, 0.145)), bumps: s.number("detail", 1), bump: 1.0,
                                       glow: V3(line, s.number("snowSpan", 1500), s.number("snowSteep", 0.66)), extra: s.number("trees", 900)))
    var heights = land
    if let p = s.list("near") { // x, z, size, roughness: ground to stand on
        let near = foreground(&land, at: V2(p[0], p[1]), size: p[2], cells: 769) { x, z in
            p[3] * (0.8 + Noise.layers(x / 14, z / 14, 6, 71, weaker: 0.45)) + p[3] * 0.4 * max(0, Noise.layers(x / 3, z / 3, 4, 72)) }
        let close = scene.material(Material(.mountain, s.three("rock", V3(0.17, 0.155, 0.145)), bumps: 0.03, bump: 0.8,
                                            glow: V3(s.number("nearSnow", line), 1500, s.number("nearSteep", 0.80)), extra: 0))
        scene.put(near.tiles(material: close, at: V3(p[0], 0, p[1])))
        let old = heights
        heights = land
        scene.ground = { x, z in max(abs(x - p[0]), abs(z - p[1])) < p[2] * 0.44 ? near.at(x - p[0], z - p[1]) : old.at(x, z) }
    } else { scene.ground = { heights.at($0, $1) } }
    scene.put(land.tiles(material: rock))
    if let water = s.values["lake"] as? NSNumber {
        let lake = scene.material(Material(.water))
        var m = Mesh(); let w = width / 2, y = water.floatValue
        m.pane(V3(-w, y, w), V3(w, y, w), V3(w, y, -w), V3(-w, y, -w), lake)
        scene.put(m, casts: false)
        scene.waves = Waves(size: 24, wind: 2.2, towards: 0.6, height: s.number("ripples", 0.012), seed: 4)
    }
    // Hikers in dark clothes: x, z, turn, height.
    let coat = [V3(0.05, 0.07, 0.12), V3(0.22, 0.03, 0.02), V3(0.03, 0.03, 0.03)].map { scene.material(Material(.plain, $0)) }
    let legs = scene.material(Material(.plain, V3(0.03, 0.03, 0.035))), skin = scene.material(Material(.plain, V3(0.09, 0.06, 0.045)))
    for (n, one) in (s.values["people"] as? [[NSNumber]] ?? []).enumerated() {
        let q = one.map(\.floatValue), y = scene.ground!(q[0], q[1])
        let m = person(height: q[3], stride: n % 2 == 0 ? 0.12 : 0.22, arms: 0.08, pack: n % 3 != 1, hood: n % 2 == 1,
                       coatMaterial: coat[n % 3], legMaterial: legs, skinMaterial: skin)
        scene.put(m, place(V3(q[0], y - 0.03, q[1]), turn: q[2]))
    }
    if let q = s.list("tent") {
        tent(&scene, at: V3(q[0], scene.ground!(q[0], q[1]) - 0.05, q[1]), turn: q[2], colour: V3(0.85, 0.42, 0.10), glow: q[3])
    }
    return scene
}
