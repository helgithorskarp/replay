// Shapes: triangles, and the few ways of making them that the scenes need.
import Foundation
import simd

typealias V2 = SIMD2<Float>
typealias V3 = SIMD3<Float>
typealias V4 = SIMD4<Float>

/// Chance that comes out the same every time.
struct Dice {
    private var state: UInt64
    init(_ seed: Int) { state = UInt64(bitPattern: Int64(seed)) &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678_9ABC_DEF1 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func one() -> Float { Float(next() >> 40) / 16_777_216 }
    mutating func callAsFunction(_ low: Float, _ high: Float) -> Float { low + (high - low) * one() }
    mutating func bell() -> Float { one() + one() + one() + one() - 2 }
}

struct Mesh {
    var points: [V3] = []
    var normals: [V3] = []
    var places: [V2] = []
    var indices: [UInt32] = []
    var materials: [UInt16] = []

    var triangleCount: Int { indices.count / 3 }

    @discardableResult
    mutating func point(_ p: V3, _ n: V3, _ uv: V2 = .zero) -> UInt32 {
        points.append(p)
        normals.append(n)
        places.append(uv)
        return UInt32(points.count - 1)
    }
    mutating func triangle(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ material: Int) {
        indices += [a, b, c]
        materials.append(UInt16(material))
    }
    mutating func quad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32, _ material: Int) {
        triangle(a, b, c, material)
        triangle(a, c, d, material)
    }
    /// A flat piece with corners given against the clock.
    mutating func pane(_ a: V3, _ b: V3, _ c: V3, _ d: V3, _ material: Int, uv: (V2, V2) = (V2(0, 0), V2(1, 1))) {
        let n = simd_normalize(simd_cross(b - a, d - a))
        let i = point(a, n, uv.0)
        let j = point(b, n, V2(uv.1.x, uv.0.y))
        let k = point(c, n, uv.1)
        let l = point(d, n, V2(uv.0.x, uv.1.y))
        quad(i, j, k, l, material)
    }
    /// A box; its walls carry their size in metres.
    mutating func box(_ low: V3, _ high: V3, _ material: Int) {
        let a = low
        let b = high
        let w = b.x - a.x
        let h = b.y - a.y
        let d = b.z - a.z
        pane(
            V3(a.x, a.y, b.z), V3(b.x, a.y, b.z), V3(b.x, b.y, b.z), V3(a.x, b.y, b.z), material,
            uv: (.zero, V2(w, h)))
        pane(
            V3(b.x, a.y, a.z), V3(a.x, a.y, a.z), V3(a.x, b.y, a.z), V3(b.x, b.y, a.z), material,
            uv: (.zero, V2(w, h)))
        pane(
            V3(b.x, a.y, b.z), V3(b.x, a.y, a.z), V3(b.x, b.y, a.z), V3(b.x, b.y, b.z), material,
            uv: (.zero, V2(d, h)))
        pane(
            V3(a.x, a.y, a.z), V3(a.x, a.y, b.z), V3(a.x, b.y, b.z), V3(a.x, b.y, a.z), material,
            uv: (.zero, V2(d, h)))
        pane(
            V3(a.x, b.y, b.z), V3(b.x, b.y, b.z), V3(b.x, b.y, a.z), V3(a.x, b.y, a.z), material,
            uv: (.zero, V2(w, d)))
        pane(
            V3(a.x, a.y, a.z), V3(b.x, a.y, a.z), V3(b.x, a.y, b.z), V3(a.x, a.y, b.z), material,
            uv: (.zero, V2(w, d)))
    }
    /// A beam between two points, square in section.
    mutating func beam(_ from: V3, _ to: V3, _ wide: Float, _ high: Float, _ material: Int) {
        let along = simd_normalize(to - from)
        let side = simd_normalize(simd_cross(along, abs(along.y) > 0.95 ? V3(1, 0, 0) : V3(0, 1, 0))) * wide / 2
        let up = simd_normalize(simd_cross(side, along)) * high / 2
        let ring = [side + up, up - side, -side - up, side - up]
        let length = simd_distance(from, to)
        for n in 0..<4 {
            let p = ring[n]
            let q = ring[(n + 1) % 4]
            pane(from + p, from + q, to + q, to + p, material, uv: (.zero, V2(simd_distance(p, q), length)))
        }
        pane(to + ring[0], to + ring[1], to + ring[2], to + ring[3], material)
        pane(from + ring[3], from + ring[2], from + ring[1], from + ring[0], material)
    }
    /// A round thing along a line, thicker here and thinner there.
    mutating func tube(
        _ line: [V3], _ radii: [Float], _ material: Int, sides: Int = 8, closed: Bool = false,
        uv: ((Int) -> Float)? = nil
    ) {
        guard line.count > 1 else { return }
        var side = V3(1, 0, 0)
        var length: Float = 0
        let first = UInt32(points.count)
        for (n, p) in line.enumerated() {
            let way = simd_normalize(line[min(n + 1, line.count - 1)] - line[max(n - 1, 0)])
            if n == 0 { side = simd_normalize(simd_cross(way, abs(way.x) < 0.8 ? V3(1, 0, 0) : V3(0, 0, 1))) }
            side = simd_normalize(side - way * simd_dot(side, way))
            let up = simd_cross(way, side)
            if n > 0 { length += simd_distance(p, line[n - 1]) }
            for k in 0...sides {
                let a = Float(k) / Float(sides) * 2 * .pi
                let out = side * cos(a) + up * sin(a)
                point(p + out * radii[n], out, V2(uv?(n) ?? Float(k) / Float(sides), length))
            }
        }
        let row = UInt32(sides + 1)
        for n in 0..<UInt32(line.count - 1) {
            for k in 0..<UInt32(sides) {
                let a = first + n * row + k
                quad(a, a + 1, a + row + 1, a + row, material)
            }
        }
        if closed {
            for (end, sign) in [(0, Float(-1)), (line.count - 1, 1)] {
                let way = simd_normalize(line[min(end + 1, line.count - 1)] - line[max(end - 1, 0)]) * sign
                let c = point(line[end], way, V2(uv?(end) ?? 0, 0))
                for k in 0..<UInt32(sides) {
                    let a = first + UInt32(end) * row + k
                    if sign > 0 { triangle(c, a, a + 1, material) } else { triangle(c, a + 1, a, material) }
                }
            }
        }
    }
    /// Turned on a lathe around the y axis: (radius, height) from the foot up.
    mutating func turned(
        _ outline: [V2], _ material: Int, sides: Int = 64, materials: ((Int) -> Int)? = nil,
        swell: ((Float, Float) -> Float)? = nil
    ) {
        let first = UInt32(points.count)
        let rows = outline.count
        for (n, q) in outline.enumerated() {
            let a = outline[max(n - 1, 0)]
            let b = outline[min(n + 1, rows - 1)]
            let way = simd_normalize(b - a)
            for k in 0...sides {
                let turn = Float(k) / Float(sides)
                let angle = turn * 2 * .pi
                let v = Float(n) / Float(rows - 1)
                let r = q.x * (swell?(turn, v) ?? 1)
                point(
                    V3(cos(angle) * r, q.y, sin(angle) * r),
                    simd_normalize(V3(cos(angle) * way.y, -way.x, sin(angle) * way.y)), V2(turn, v))
            }
        }
        let row = UInt32(sides + 1)
        for n in 0..<UInt32(rows - 1) {
            for k in 0..<UInt32(sides) {
                let a = first + n * row + k
                quad(a, a + row, a + row + 1, a + 1, materials?(Int(n)) ?? material)
            }
        }
    }
    /// A round flat piece that looks up.
    mutating func disc(_ centre: V3, _ radius: Float, _ material: Int, sides: Int = 64) {
        let c = point(centre, V3(0, 1, 0), .zero)
        var last: UInt32 = 0
        for k in 0...sides {
            let a = -Float(k) / Float(sides) * 2 * .pi
            let p = point(centre + V3(cos(a), 0, sin(a)) * radius, V3(0, 1, 0), V2(cos(a), sin(a)))
            if k > 0 { triangle(c, last, p, material) }
            last = p
        }
    }
    mutating func ball(_ centre: V3, _ radius: V3, _ material: Int, sides: Int = 20) {
        let first = UInt32(points.count)
        let rows = sides / 2 + 1
        let row = UInt32(sides + 1)
        for j in 0...rows {
            let b = Float(j) / Float(rows) * .pi
            for i in 0...sides {
                let a = Float(i) / Float(sides) * 2 * .pi
                let n = V3(sin(b) * cos(a), -cos(b), sin(b) * sin(a))
                point(
                    centre + n * radius, simd_normalize(n / radius),
                    V2(Float(i) / Float(sides), Float(j) / Float(rows)))
            }
        }
        for j in 0..<UInt32(rows) {
            for i in 0..<UInt32(sides) {
                let a = first + j * row + i
                quad(a, a + row, a + row + 1, a + 1, material)
            }
        }
    }
    mutating func add(_ other: Mesh, _ place: simd_float4x4 = matrix_identity_float4x4) {
        let first = UInt32(points.count)
        for n in other.points.indices {
            let p = place * V4(other.points[n], 1)
            let d = place * V4(other.normals[n], 0)
            points.append(V3(p.x, p.y, p.z))
            normals.append(simd_normalize(V3(d.x, d.y, d.z)))
        }
        places += other.places
        indices += other.indices.map { $0 + first }
        materials += other.materials
    }
    /// Normals from the shape itself, for meshes that were bent after they were made.
    mutating func smooth() {
        var sums = [V3](repeating: .zero, count: points.count)
        for t in stride(from: 0, to: indices.count, by: 3) {
            let a = Int(indices[t])
            let b = Int(indices[t + 1])
            let c = Int(indices[t + 2])
            let n = simd_cross(points[b] - points[a], points[c] - points[a])
            sums[a] += n
            sums[b] += n
            sums[c] += n
        }
        for n in points.indices where simd_length(sums[n]) > 0 { normals[n] = simd_normalize(sums[n]) }
    }
}

func place(_ at: V3, turn: Float = 0, size: V3 = V3(repeating: 1), lean: Float = 0, leanTo: Float = 0)
    -> simd_float4x4
{
    let around = simd_quatf(angle: turn, axis: V3(0, 1, 0))
    let tip = simd_quatf(angle: lean, axis: V3(cos(leanTo), 0, sin(leanTo)))
    var m = simd_float4x4(tip * around)
    m.columns.0 *= size.x
    m.columns.1 *= size.y
    m.columns.2 *= size.z
    m.columns.3 = V4(at, 1)
    return m
}

// MARK: Shapes given as a distance

enum Shape {
    static func ball(_ p: V3, _ r: Float) -> Float { simd_length(p) - r }
    static func pill(_ p: V3, _ a: V3, _ b: V3, _ ra: Float, _ rb: Float) -> Float {
        let ab = b - a
        let t = simd_clamp(simd_dot(p - a, ab) / simd_dot(ab, ab), 0, 1)
        return simd_length(p - a - ab * t) - (ra + (rb - ra) * t)
    }
    static func box(_ p: V3, _ half: V3, _ round: Float) -> Float {
        let q = simd_abs(p) - half + round
        return simd_length(simd_max(q, .zero)) + min(q.max(), 0) - round
    }
    static func join(_ a: Float, _ b: Float, _ soft: Float) -> Float {
        let h = max(soft - abs(a - b), 0) / soft
        return min(a, b) - h * h * soft / 4
    }
}

/// The surface of a shape as triangles, by one point in every cell it passes through.
func solid(from low: V3, to high: V3, cell: Float, material: (V3) -> Int, _ shape: (V3) -> Float) -> Mesh {
    let nx = Int((high.x - low.x) / cell) + 2
    let ny = Int((high.y - low.y) / cell) + 2
    let nz = Int((high.z - low.z) / cell) + 2
    var field = [Float](repeating: 0, count: nx * ny * nz)
    func at(_ x: Int, _ y: Int, _ z: Int) -> Int { (z * ny + y) * nx + x }
    for z in 0..<nz {
        for y in 0..<ny {
            for x in 0..<nx {
                field[at(x, y, z)] = shape(low + V3(Float(x), Float(y), Float(z)) * cell)
            }
        }
    }
    var mesh = Mesh()
    var name = [Int32](repeating: -1, count: nx * ny * nz)
    let e = cell * 0.5
    for z in 0..<(nz - 1) {
        for y in 0..<(ny - 1) {
            for x in 0..<(nx - 1) {
                var sum = V3.zero
                var count: Float = 0
                func edge(_ ax: Int, _ ay: Int, _ az: Int, _ bx: Int, _ by: Int, _ bz: Int) {
                    let a = field[at(x + ax, y + ay, z + az)]
                    let b = field[at(x + bx, y + by, z + bz)]
                    guard (a < 0) != (b < 0) else { return }
                    let t = a / (a - b)
                    sum += simd_mix(
                        V3(Float(ax), Float(ay), Float(az)), V3(Float(bx), Float(by), Float(bz)), V3(repeating: t))
                    count += 1
                }
                for (a, b) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                    edge(0, a, b, 1, a, b)
                    edge(a, 0, b, a, 1, b)
                    edge(a, b, 0, a, b, 1)
                }
                guard count > 0 else { continue }
                let p = low + (V3(Float(x), Float(y), Float(z)) + sum / count) * cell
                let n = V3(
                    shape(p + V3(e, 0, 0)) - shape(p - V3(e, 0, 0)),
                    shape(p + V3(0, e, 0)) - shape(p - V3(0, e, 0)),
                    shape(p + V3(0, 0, e)) - shape(p - V3(0, 0, e)))
                name[at(x, y, z)] = Int32(mesh.point(p, simd_length(n) > 0 ? simd_normalize(n) : V3(0, 1, 0)))
            }
        }
    }
    for z in 1..<(nz - 1) {
        for y in 1..<(ny - 1) {
            for x in 1..<(nx - 1) {
                let here = field[at(x, y, z)] < 0
                func face(_ other: Bool, _ a: Int, _ b: Int, _ c: Int, _ d: Int) {
                    guard here != other else { return }
                    let q = [a, b, c, d].map { UInt32(name[$0]) }
                    let m = material(mesh.points[Int(q[0])])
                    if here { mesh.quad(q[0], q[1], q[2], q[3], m) } else { mesh.quad(q[3], q[2], q[1], q[0], m) }
                }
                face(field[at(x + 1, y, z)] < 0, at(x, y - 1, z - 1), at(x, y, z - 1), at(x, y, z), at(x, y - 1, z))
                face(field[at(x, y + 1, z)] < 0, at(x - 1, y, z - 1), at(x - 1, y, z), at(x, y, z), at(x, y, z - 1))
                face(field[at(x, y, z + 1)] < 0, at(x - 1, y - 1, z), at(x, y - 1, z), at(x, y, z), at(x - 1, y, z))
            }
        }
    }
    return mesh
}

/// Somebody, seen from far away or against the light.
enum Pose: Int {
    case walks = 0
    case stands, takesPicture, leans
}

func person(
    height: Float = 1.74, stride: Float = 0.25, arms: Float = 0.2, pack: Bool = false, coat: Bool = true,
    hood: Bool = false, pose: Pose = .walks, longHair: Bool = false, coatMaterial: Int, legMaterial: Int,
    skinMaterial: Int
) -> Mesh {
    let s = height / 1.75
    let hip = V3(0, 0.92, 0)
    let neck = V3(0, 1.45, 0.02)
    // Whoever stands puts the weight on one leg.
    let still = pose != .walks
    let feet =
        still ? [V3(0.11, 0.05, 0.10), V3(-0.075, 0.05, -0.03)] : [V3(0.09, 0.05, stride), V3(-0.09, 0.05, -stride)]
    return solid(
        from: V3(-0.60, -0.05, -0.75) * s, to: V3(0.60, 1.90, 0.75) * s, cell: 0.015 * s,
        material: { p in
            let q = p / s
            if q.y > 1.50 && !(pose == .takesPicture && q.z > 0.16) {
                return hood || q.y > 1.675 ? coatMaterial : skinMaterial
            }
            return q.y > (coat ? 0.78 : 0.95) || (abs(q.x) > 0.17 && q.y > 0.6) ? coatMaterial : legMaterial
        }
    ) { point in
        var p = point / s
        if longHair { p.x *= 1.10 }
        if still {
            p.x += 0.045 * exp(-pow((p.y - 0.98) / 0.30, 2)) - 0.020 * simd_smoothstep(1.35, 1.7, p.y)
            p.y += 0.10 * p.x * exp(-pow((p.y - 1.36) / 0.12, 2))
        }
        p.z -= 0.035 * simd_smoothstep(1.1, 1.6, p.y) + (pose == .leans ? 0.20 * simd_smoothstep(0.9, 1.6, p.y) : 0)
        let waist = 0.125 + 0.018 * simd_smoothstep(0.95, 1.35, p.y)
        var d = Shape.pill(p, hip + V3(0, 0.04, 0), neck - V3(0, 0.17, 0), waist, 0.150)
        d = Shape.join(d, Shape.pill(p, V3(-0.120, 1.372, 0), V3(0.120, 1.372, 0), 0.062, 0.062), 0.11)
        d = Shape.join(d, Shape.pill(p, neck - V3(0, 0.05, 0), neck + V3(0, 0.1, 0.01), 0.062, 0.048), 0.05)
        let head = p - V3(0, 1.625, 0.04)
        d = Shape.join(d, simd_length(head / V3(0.080, 0.108, 0.096)) * 0.085 - 0.085, hood ? 0.07 : 0.015)
        if hood {
            d = Shape.join(d, Shape.pill(p, V3(0, 1.645, 0.02), V3(0, 1.53, -0.03), 0.098, 0.080), 0.06)
        } else {  // a woollen hat, or hair
            d = Shape.join(
                d, max(simd_length((p - V3(0, 1.675, 0.03)) / V3(0.092, 0.088, 0.104)) - 1, (1.655 - p.y) * 8) * 0.09,
                0.015)
            if longHair {
                d = Shape.join(d, Shape.pill(p, V3(0, 1.63, -0.02), V3(0, 1.40, -0.075), 0.085, 0.060), 0.03)
            }
        }
        if coat {
            d = Shape.join(
                d,
                max(Shape.pill(p, V3(0, 0.74, 0), V3(0, 1.1, 0), 0.178, 0.150), 0.775 + 0.010 * sin(p.x * 30) - p.y),
                0.05)
        }
        for (n, foot) in feet.enumerated() {
            let side: Float = n == 0 ? 1 : -1
            let knee = V3((still ? 0.085 : 0.09) * side, 0.50, foot.z * 0.55 + (still && n == 1 ? 0.0 : 0.05))
            d = Shape.join(d, Shape.pill(p, V3(0.075 * side, 0.88, 0), knee, 0.092, 0.070), 0.05)
            d = Shape.join(d, Shape.pill(p, knee, foot + V3(0, 0.07, -0.02), 0.069, 0.060), 0.02)
            d = Shape.join(d, Shape.pill(p, foot, foot + V3(0.02 * side, -0.008, 0.16), 0.056, 0.047), 0.03)
            let shoulder = V3(0.165 * side, 1.355, 0)
            let swing = -side * arms
            var elbow = shoulder + V3(0.045 * side, -0.27, swing * 0.35 - 0.05)
            var hand = elbow + V3(-0.01 * side, -0.23, swing * 0.5 + 0.07)
            switch pose {
            case .stands:  // hands in the pockets
                elbow = shoulder + V3(0.070 * side, -0.27, -0.05)
                hand = elbow + V3(-0.075 * side, -0.17, 0.12)
            case .takesPicture:
                elbow = shoulder + V3(0.055 * side, -0.17, 0.17)
                hand = V3(0.055 * side, 1.545, 0.36)
            case .leans:
                elbow = shoulder + V3(0.06 * side, -0.20, 0.16)
                hand = V3(0.05 * side, 1.10, 0.40)
            case .walks: break
            }
            d = Shape.join(d, Shape.pill(p, shoulder, elbow, 0.060, 0.054), 0.05)
            d = Shape.join(d, Shape.pill(p, elbow, hand, 0.052, 0.040), 0.03)
        }
        if pose == .takesPicture { d = min(d, Shape.box(p - V3(0, 1.575, 0.385), V3(0.078, 0.040, 0.006), 0.004)) }
        if pack { d = Shape.join(d, Shape.box(p - V3(0, 1.17, -0.235), V3(0.140, 0.23, 0.085), 0.06), 0.03) }
        // Cloth hangs in folds.
        if p.y < 1.48 { d += 0.006 * Noise.layers(p.x * 9 + p.y * 4, p.z * 9 - p.y * 3, 3, 77) }
        return d * 0.85 * s
    }
}
