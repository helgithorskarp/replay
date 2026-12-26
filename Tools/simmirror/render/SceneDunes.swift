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
        let walked = steps(along: points(s.values["path"]))
        let size = q[2]
        let uneven = s.number("uneven", 0.10)
        var near = foreground(&coarse, at: V2(q[0], q[1]), size: size, cells: s.whole("cells", 1537)) { x, z in
            uneven * Noise.layers(x / 6, z / 6, 3, 9) + 0.12
        }
        let foot = (deep: Float(0.036), long: Float(0.20), wide: Float(0.115))
        let middle = V2(q[0], q[1])
        var left: (Float, Float) -> Bool = { _, _ in true }
        if let c = s.list("close") {  // the last few metres, fine enough for the edge of a footprint
            var close = inlay(near, around: V2(c[0], c[1]) - middle, tiles: Int(c[2]), finer: 3)
            let at = middle + close.centre
            tread(&close.part, around: at, walked, deep: foot.deep, long: foot.long, wide: foot.wide)
            scene.put(close.part.tiles(material: sand, at: V3(at.x, 0, at.y)))
            let inside = close.inside
            left = { !inside($0, $1) }
        }
        tread(&near, around: middle, walked, deep: foot.deep, long: foot.long, wide: foot.wide)
        let whole = near
        scene.put(near.tiles(material: sand, at: V3(q[0], 0, q[1]), wanted: left))
        ground = { x, z in
            max(abs(x - q[0]), abs(z - q[1])) < size * 0.44 ? whole.at(x - q[0], z - q[1]) : land.at(x, z)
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
    return scene
}
