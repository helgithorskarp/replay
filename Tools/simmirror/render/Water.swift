// The sea: thousands of waves of every length, each at the speed its length
// gives it, and the light that they gather on the bottom.
import Foundation
import simd

struct Waves {
    let n: Int
    /// Height, slope along x, slope along z, foam.
    var surface: [V4]
    /// How much brighter than even the light on the bottom is.
    var caustics: [Float]

    /// `size` is the width of a tile in metres, `wind` in metres a second.
    init(
        n: Int = 512, size: Float, wind: Float, towards: Float, height: Float, depth: Float = 3,
        shortest: Float = 0.02,
        time: Float = 0, seed: Int = 1, spreadOut: Float = 2, foamAt: Float = 0.6
    ) {
        self.n = n
        var dice = Dice(seed)
        var up = [SIMD2<Float>](repeating: .zero, count: n * n)
        var slopeX = up
        var slopeZ = up
        var moveX = up
        var moveZ = up
        let g: Float = 9.81
        let longest = wind * wind / g
        let blow = V2(cos(towards), sin(towards))
        var first = up
        for j in 0..<n {
            for i in 0..<n {
                let kx = Float(i <= n / 2 ? i : i - n) * 2 * .pi / size
                let kz = Float(j <= n / 2 ? j : j - n) * 2 * .pi / size
                let k = (kx * kx + kz * kz).squareRoot()
                let a = dice.bell()
                let b = dice.bell()
                guard k > 1e-5, i != n / 2, j != n / 2 else { continue }
                let along = (kx * blow.x + kz * blow.y) / k
                var power = exp(-1 / (k * k * longest * longest)) / pow(k, 4) * pow(abs(along), spreadOut)
                if along < 0 { power *= 0.12 }
                power *= exp(-k * k * shortest * shortest)
                first[j * n + i] = V2(a, b) * power.squareRoot()
            }
        }
        var sum: Float = 0
        for v in first { sum += simd_length_squared(v) }
        let scale = height / max((2 * sum).squareRoot(), 1e-9)
        for j in 0..<n {
            for i in 0..<n {
                let at = j * n + i
                let other = ((n - j) % n) * n + (n - i) % n
                let kx = Float(i <= n / 2 ? i : i - n) * 2 * .pi / size
                let kz = Float(j <= n / 2 ? j : j - n) * 2 * .pi / size
                let k = (kx * kx + kz * kz).squareRoot()
                guard k > 1e-5 else { continue }
                let speed = (g * k * (1 + k * k * 7.4e-5)).squareRoot() * time
                let c = cos(speed)
                let s = sin(speed)
                let p = first[at] * scale
                let q = first[other] * scale
                let h = V2(p.x * c - p.y * s, p.x * s + p.y * c) + V2(q.x * c - q.y * s, -(q.x * s + q.y * c))
                up[at] = h
                slopeX[at] = V2(-h.y, h.x) * kx
                slopeZ[at] = V2(-h.y, h.x) * kz
                moveX[at] = V2(h.y, -h.x) * kx / k
                moveZ[at] = V2(h.y, -h.x) * kz / k
            }
        }
        for k in 0..<5 {
            switch k {
            case 0: Waves.turn(&up, n)
            case 1: Waves.turn(&slopeX, n)
            case 2: Waves.turn(&slopeZ, n)
            case 3: Waves.turn(&moveX, n)
            default: Waves.turn(&moveZ, n)
            }
        }
        surface = [V4](repeating: .zero, count: n * n)
        let cell = size / Float(n)
        for j in 0..<n {
            for i in 0..<n {
                let at = j * n + i
                let r = j * n + (i + 1) % n
                let l = j * n + (i + n - 1) % n
                let f = ((j + 1) % n) * n + i
                let b = ((j + n - 1) % n) * n + i
                let xx = (moveX[r].x - moveX[l].x) / (2 * cell)
                let zz = (moveZ[f].x - moveZ[b].x) / (2 * cell)
                let fold = 1 + 1.2 * (xx + zz)
                surface[at] = V4(up[at].x, slopeX[at].x, slopeZ[at].x, simd_clamp((foamAt - fold) * 3, 0, 1))
            }
        }
        // Every square of the surface sends its light to a patch below; where patches pile up it is bright.
        let fine = 2
        let m = n
        var light = [Float](repeating: 0, count: m * m)
        for j in 0..<(n * fine) {
            for i in 0..<(n * fine) {
                let x = (Float(i) + 0.5) / Float(fine)
                let z = (Float(j) + 0.5) / Float(fine)
                let s = Waves.read(surface, n, x - 0.5, z - 0.5)
                let bend = 0.25 * depth / cell
                let px = x - s.y * bend
                let pz = z - s.z * bend
                let ix = Int(px.rounded(.down))
                let iz = Int(pz.rounded(.down))
                let u = px - Float(ix)
                let v = pz - Float(iz)
                func put(_ a: Int, _ b: Int, _ w: Float) { light[((b % m + m) % m) * m + (a % m + m) % m] += w }
                put(ix, iz, (1 - u) * (1 - v))
                put(ix + 1, iz, u * (1 - v))
                put(ix, iz + 1, (1 - u) * v)
                put(ix + 1, iz + 1, u * v)
            }
        }
        caustics = light.map { $0 / Float(fine * fine) }
    }

    static func read(_ a: [V4], _ n: Int, _ x: Float, _ z: Float) -> V4 {
        let ix = Int(x.rounded(.down))
        let iz = Int(z.rounded(.down))
        let u = x - Float(ix)
        let v = z - Float(iz)
        func at(_ i: Int, _ j: Int) -> V4 { a[((j % n + n) % n) * n + (i % n + n) % n] }
        return simd_mix(
            simd_mix(at(ix, iz), at(ix + 1, iz), V4(repeating: u)),
            simd_mix(at(ix, iz + 1), at(ix + 1, iz + 1), V4(repeating: u)), V4(repeating: v))
    }
    func height(_ x: Float, _ z: Float, size: Float) -> Float {
        Waves.read(surface, n, x / size * Float(n), z / size * Float(n)).x
    }

    /// From waves by length to waves by place, rows first and then columns.
    static func turn(_ a: inout [SIMD2<Float>], _ n: Int) {
        a.withUnsafeMutableBufferPointer { a in
            var line = [SIMD2<Float>](repeating: .zero, count: n)
            for j in 0..<n {
                for i in 0..<n { line[i] = a[j * n + i] }
                fourier(&line)
                for i in 0..<n { a[j * n + i] = line[i] }
            }
            for i in 0..<n {
                for j in 0..<n { line[j] = a[j * n + i] }
                fourier(&line)
                for j in 0..<n { a[j * n + i] = line[j] }
            }
        }
    }
    private static func fourier(_ a: inout [SIMD2<Float>]) {
        let n = a.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 {
                j ^= bit
                bit >>= 1
            }
            j ^= bit
            if i < j { a.swapAt(i, j) }
        }
        var length = 2
        while length <= n {
            let angle = 2 * Float.pi / Float(length)
            for k in 0..<(length / 2) {
                let w = V2(cos(angle * Float(k)), sin(angle * Float(k)))
                for i in stride(from: k, to: n, by: length) {
                    let u = a[i]
                    let q = a[i + length / 2]
                    let v = V2(q.x * w.x - q.y * w.y, q.x * w.y + q.y * w.x)
                    a[i] = u + v
                    a[i + length / 2] = u - v
                }
            }
            length *= 2
        }
    }
}
