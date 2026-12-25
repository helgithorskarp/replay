// Land: mountains that rise while rivers cut into them, and sand that slides.
import Foundation
import simd

/// Smooth noise from -1 to 1.
enum Noise {
    private static func hash(_ x: Int32, _ y: Int32, _ s: Int32) -> Float {
        var h =
            UInt32(bitPattern: x) &* 0x8DA6_B343 ^ UInt32(bitPattern: y) &* 0xD816_3841 ^ UInt32(bitPattern: s)
            &* 0xCB1A_B31F
        h = (h ^ (h >> 15)) &* 0x2C1B_3C6D
        h = (h ^ (h >> 12)) &* 0x297A_2D39
        h ^= h >> 15
        return Float(h >> 8) / 8_388_608 - 1
    }
    static func one(_ x: Float, _ y: Float, _ seed: Int = 0) -> Float {
        let fx = x.rounded(.down)
        let fy = y.rounded(.down)
        let s = Int32(truncatingIfNeeded: seed)
        let ix = Int32(fx)
        let iy = Int32(fy)
        let wx = x - fx
        let wy = y - fy
        let u = wx * wx * wx * (wx * (wx * 6 - 15) + 10)
        let v = wy * wy * wy * (wy * (wy * 6 - 15) + 10)
        let a = hash(ix, iy, s)
        let b = hash(ix + 1, iy, s)
        let c = hash(ix, iy + 1, s)
        let d = hash(ix + 1, iy + 1, s)
        return (a + (b - a) * u) * (1 - v) + (c + (d - c) * u) * v
    }
    static func layers(_ x: Float, _ y: Float, _ count: Int, _ seed: Int = 0, weaker: Float = 0.5) -> Float {
        var sum: Float = 0
        var height: Float = 1
        var total: Float = 0
        var px = x
        var py = y
        for n in 0..<count {
            sum += height * one(px, py, seed + n * 17)
            total += height
            height *= weaker
            (px, py) = ((px * 0.8 - py * 0.6) * 2.03 + 11.3, (px * 0.6 + py * 0.8) * 2.03 - 4.7)
        }
        return sum / total
    }
}

/// Heights on a square grid, its middle at the origin.
struct Land {
    var n: Int
    var size: Float
    var h: [Float]
    var step: Float { size / Float(n - 1) }

    init(n: Int, size: Float, _ height: (Float, Float) -> Float = { _, _ in 0 }) {
        self.n = n
        self.size = size
        h = [Float](repeating: 0, count: n * n)
        let step = size / Float(n - 1)
        for j in 0..<n {
            for i in 0..<n { h[j * n + i] = height(Float(i) * step - size / 2, Float(j) * step - size / 2) }
        }
    }
    func at(_ x: Float, _ z: Float) -> Float {
        let fx = simd_clamp((x + size / 2) / step, 0, Float(n) - 1.001)
        let fz = simd_clamp((z + size / 2) / step, 0, Float(n) - 1.001)
        let i = Int(fx)
        let j = Int(fz)
        let u = fx - Float(i)
        let v = fz - Float(j)
        let a = h[j * n + i]
        let b = h[j * n + i + 1]
        let c = h[(j + 1) * n + i]
        let d = h[(j + 1) * n + i + 1]
        return (a + (b - a) * u) * (1 - v) + (c + (d - c) * u) * v
    }
    /// The same land with a rounder line through its points.
    func smoothAt(_ x: Float, _ z: Float) -> Float {
        let fx = simd_clamp((x + size / 2) / step, 1, Float(n) - 3.001)
        let fz = simd_clamp((z + size / 2) / step, 1, Float(n) - 3.001)
        let i = Int(fx)
        let j = Int(fz)
        func w(_ t: Float) -> V4 {
            V4(
                (1 - t) * (1 - t) * (1 - t), 3 * t * t * t - 6 * t * t + 4, -3 * t * t * t + 3 * t * t + 3 * t + 1,
                t * t * t) / 6
        }
        let a = w(fx - Float(i))
        let b = w(fz - Float(j))
        var sum: Float = 0
        for q in 0..<4 {
            let r = (j + q - 1) * n + i - 1
            sum += b[q] * simd_dot(a, V4(h[r], h[r + 1], h[r + 2], h[r + 3]))
        }
        return sum
    }
    func normal(_ x: Float, _ z: Float) -> V3 {
        let e = step
        return simd_normalize(V3(at(x - e, z) - at(x + e, z), 2 * e, at(x, z - e) - at(x, z + e)))
    }
    func finer(_ m: Int, _ extra: (Float, Float) -> Float) -> Land {
        Land(n: m, size: size) { x, z in smoothAt(x, z) + extra(x, z) }
    }

    /// The land rises and water carries it away: `rise` metres a step, and a bed
    /// that a river of area A cuts down by `cut` * A^m * slope. Solved from the
    /// mouth of every river upwards (Braun and Willett 2013), so steps may be long.
    mutating func weather(
        steps: Int, cut: Float, power: Float = 0.45, steepest: Float, seed: Int, rise: (Float, Float) -> Float
    ) {
        let count = n * n
        let n = self.n
        let dx = step
        var up = [Float](repeating: 0, count: count)
        var limit = up
        for j in 0..<n {
            for i in 0..<n {
                let x = Float(i) * dx - size / 2
                let z = Float(j) * dx - size / 2
                up[j * n + i] = rise(x, z)
                limit[j * n + i] =
                    steepest * max(0.3, 1 + 0.9 * Noise.layers(x / 1100, z / 1100, 5, seed + 5, weaker: 0.7))
            }
        }
        let around = [(-1, -1), (0, -1), (1, -1), (-1, 0), (1, 0), (-1, 1), (0, 1), (1, 1)]
        let offsets = around.map { $0.1 * n + $0.0 }
        let far = around.map { dx * ($0.0 != 0 && $0.1 != 0 ? Float(2).squareRoot() : 1) }
        var to = [Int32](repeating: 0, count: count)
        var way = [Float](repeating: 0, count: count)
        var first = [Int32](repeating: 0, count: count + 1)
        var from = to
        var order = to
        var stack = to
        var area = way
        h.withUnsafeMutableBufferPointer { h in
            to.withUnsafeMutableBufferPointer { to in
                way.withUnsafeMutableBufferPointer { way in
                    first.withUnsafeMutableBufferPointer { first in
                        from.withUnsafeMutableBufferPointer { from in
                            order.withUnsafeMutableBufferPointer { order in
                                stack.withUnsafeMutableBufferPointer { stack in
                                    area.withUnsafeMutableBufferPointer { area in
                                        for round in 0..<steps {
                                            for k in 0...count { first[k] = 0 }
                                            for j in 0..<n {
                                                for i in 0..<n {
                                                    let k = j * n + i
                                                    var best: Float = 0
                                                    var down = k
                                                    var d: Float = dx
                                                    if i > 0 && j > 0 && i < n - 1 && j < n - 1 {
                                                        for q in 0..<8 {
                                                            // Never quite the steepest way, or rivers would only know eight directions.
                                                            var dice =
                                                                UInt32(truncatingIfNeeded: k &* 8 &+ q)
                                                                &* 0x9E37_79B1 ^ UInt32(truncatingIfNeeded: round)
                                                                &* 0x85EB_CA77
                                                            dice = (dice ^ (dice >> 15)) &* 0x2C1B_3C6D
                                                            let s =
                                                                (h[k] - h[k + offsets[q]]) / far[q]
                                                                * (0.55 + 0.9 * Float(dice >> 16) / 65_536)
                                                            if s > best {
                                                                best = s
                                                                down = k + offsets[q]
                                                                d = far[q]
                                                            }
                                                        }
                                                    }
                                                    to[k] = Int32(down)
                                                    way[k] = d
                                                    area[k] = dx * dx
                                                    if down != k { first[down + 1] += 1 }
                                                }
                                            }
                                            for k in 0..<count { first[k + 1] += first[k] }
                                            for k in 0..<count { stack[k] = first[k] }
                                            for k in 0..<count where Int(to[k]) != k {
                                                let r = Int(to[k])
                                                from[Int(stack[r])] = Int32(k)
                                                stack[r] += 1
                                            }
                                            var done = 0
                                            for k in 0..<count where Int(to[k]) == k {
                                                order[done] = Int32(k)
                                                done += 1
                                            }
                                            var read = 0
                                            while read < done {
                                                let k = Int(order[read])
                                                read += 1
                                                for q in Int(first[k])..<Int(first[k + 1]) {
                                                    order[done] = from[q]
                                                    done += 1
                                                }
                                            }
                                            for q in stride(from: count - 1, through: 0, by: -1) {
                                                let k = Int(order[q])
                                                let r = Int(to[k])
                                                if r != k { area[r] += area[k] }
                                            }
                                            for q in 0..<count {
                                                let k = Int(order[q])
                                                let r = Int(to[k])
                                                if r == k {
                                                    if k % n != 0 && k % n != n - 1 && k >= n && k < count - n {
                                                        h[k] += up[k]
                                                    }
                                                    continue
                                                }
                                                let f = cut * pow(area[k], power) / way[k]
                                                h[k] = min(
                                                    (h[k] + up[k] + f * h[r]) / (1 + f), h[r] + limit[k] * way[k])
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Nothing loose lies steeper than this.
    mutating func slide(_ steepest: Float, rounds: Int) {
        let n = self.n
        let most = steepest * step
        for _ in 0..<rounds {
            let old = h
            for j in 1..<(n - 1) {
                for i in 1..<(n - 1) {
                    let k = j * n + i
                    var give: Float = 0
                    for o in [-1, 1, -n, n] {
                        let d = old[k] - old[k + o]
                        if d > most { give -= (d - most) } else if d < -most { give += (-d - most) }
                    }
                    h[k] = old[k] + give * 0.22
                }
            }
        }
    }

    /// Kept on disk by name, since the rivers take their time.
    static func kept(_ name: String, in folder: URL, _ make: () -> Land) -> Land {
        let url = folder.appendingPathComponent(name + ".land")
        if let data = try? Data(contentsOf: url), data.count > 8 {
            return data.withUnsafeBytes { raw in
                let n = Int(raw.load(as: Int32.self))
                let size = raw.load(fromByteOffset: 4, as: Float.self)
                var land = Land(n: 2, size: size)
                land.n = n
                land.h = Array(UnsafeRawBufferPointer(rebasing: raw[8...]).bindMemory(to: Float.self))
                return land
            }
        }
        let land = make()
        var data = Data()
        withUnsafeBytes(of: Int32(land.n)) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: land.size) { data.append(contentsOf: $0) }
        land.h.withUnsafeBytes { data.append(contentsOf: $0) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url)
        return land
    }

    /// Every point moves towards the mean of its neighbours.
    mutating func soften(_ rounds: Int) {
        for _ in 0..<rounds {
            let old = h
            for j in 1..<(n - 1) {
                for i in 1..<(n - 1) {
                    let at = j * n + i
                    let sides = old[at - 1] + old[at + 1] + old[at - n] + old[at + n]
                    h[at] =
                        0.25 * old[at] + 0.125 * sides + 0.0625
                        * (old[at - n - 1] + old[at - n + 1] + old[at + n - 1] + old[at + n + 1])
                }
            }
        }
    }

    /// As triangles, in tiles, wherever `wanted` says yes to the middle of a tile.
    func tiles(
        material: Int, side: Int = 64, every: Int = 1, at origin: V3 = .zero, mark: ((Float, Float) -> V2)? = nil,
        wanted: (Float, Float) -> Bool = { _, _ in true }
    ) -> [Mesh] {
        var all: [Mesh] = []
        let last = (n - 1) / every
        for tj in stride(from: 0, to: last, by: side) {
            for ti in stride(from: 0, to: last, by: side) {
                let mx = Float(ti + side / 2) * Float(every) * step - size / 2
                let mz = Float(tj + side / 2) * Float(every) * step - size / 2
                guard wanted(mx, mz) else { continue }
                var mesh = Mesh()
                let w = min(side, last - ti)
                let d = min(side, last - tj)
                for j in 0...d {
                    for i in 0...w {
                        let x = (ti + i) * every
                        let z = (tj + j) * every
                        let k = z * n + x
                        let l = h[k - (x >= every ? every : 0)]
                        let r = h[k + (x + every < n ? every : 0)]
                        let b = h[k - (z >= every ? every * n : 0)]
                        let f = h[k + (z + every < n ? every * n : 0)]
                        mesh.point(
                            V3(Float(x) * step - size / 2, h[k], Float(z) * step - size / 2) + origin,
                            simd_normalize(V3(l - r, 2 * step * Float(every), b - f)),
                            mark?(Float(x) * step - size / 2, Float(z) * step - size / 2) ?? .zero)
                    }
                }
                let row = UInt32(w + 1)
                for j in 0..<UInt32(d) {
                    for i in 0..<UInt32(w) {
                        let a = j * row + i
                        mesh.quad(a, a + row, a + row + 1, a + 1, material)
                    }
                }
                all.append(mesh)
            }
        }
        return all
    }
}
