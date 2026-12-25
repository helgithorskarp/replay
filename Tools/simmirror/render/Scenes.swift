// The places. Each is built once and can be photographed from anywhere in it.
import Foundation
import simd

func makeScene(_ name: String, _ s: Settings, cache: URL) throws -> Scene {
    switch name {
    case "mountains": mountains(s, cache)
    default: throw Failure("no scene called \(name)")
    }
}

func movingWaves(_ name: String, _ s: Settings, at second: Float) -> Waves? { nil }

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

func mountains(_ s: Settings, _ cache: URL) -> Scene {
    var scene = Scene()
    let seed = s.whole("seed", 3), width = s.number("width", 26_000), top = s.number("top", 3400)
    let land = highland("range", seed: seed, width: width, top: top, steep: s.number("steep", 1.25), cut: s.number("cut", 0.0009),
                        fine: s.whole("fine", 1025), cache: cache) { x, z in
        // One great chain across the picture, lower hills before it.
        let bend = 0.10 * Noise.layers(x * 3, z * 3, 3, seed + 60)
        let chain = exp(-pow((z + 0.16 + bend) / 0.13, 2)), hills = 0.34 + 0.25 * Noise.layers(x * 4, z * 4, 3, seed + 61)
        return max(chain * (0.85 + 0.35 * Noise.layers(x * 5, z * 2, 2, seed + 62)), hills) * simd_smoothstep(-0.5, -0.42, -abs(x)) * simd_smoothstep(-0.5, -0.40, -abs(z))
    }
    let line = s.number("snow", 1300)
    let rock = scene.material(Material(.mountain, s.three("rock", V3(0.17, 0.155, 0.145)), bumps: s.number("detail", 1), bump: 1.0,
                                       glow: V3(line, s.number("snowSpan", 1500), s.number("snowSteep", 0.66)), extra: s.number("trees", 900)))
    scene.put(land.tiles(material: rock))
    scene.ground = { land.at($0, $1) }
    var high: Float = 0, where_ = V2.zero
    for j in stride(from: 0, to: land.n, by: 4) { for i in stride(from: 0, to: land.n, by: 4) where land.h[j * land.n + i] > high {
        high = land.h[j * land.n + i]; where_ = V2(Float(i), Float(j)) * land.step - land.size / 2
    } }
    print("highest \(high) at \(where_)")
    return scene
}
