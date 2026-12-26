// The machine: puts a scene on the graphics chip and follows its light in many
// short pieces of work, so that somebody can use the Mac meanwhile.
import AVFoundation
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers
import simd

struct Frame {
    var eye = V4(), right = V4(), up = V4(), forward = V4()
    var sun = V4(0, 1, 0, 0.0047), sunlight = V4(10, 0, 0, 0), air = V4(1, 1, 0, 0.6), mist = V4(0, 0.01, 0, 0)
    var mistColour = V4(1, 1, 1, 1), cloud = V4(), cloudShape = V4(3000, 0, 0, 0), cirrus = V4()
    var ambient = V4(), water = V4(0, 60, 1, 0.02), waterSwallows = V4(0.35, 0.06, 0.03, 0.2),
        waterColour = V4(0.01, 0.05, 0.08, 0)
    var extra = (V4(), V4(), V4(), V4())
    var size = SIMD4<UInt32>(), counts = SIMD4<UInt32>()
}
struct Look {
    var light = V4(1, 0, 0, 1.06), curve = V4(1.1, 0.15, 1, 0.55), lens = V4(0.05, 0.35, 0.022, 0.5),
        more = V4(0.04, 1, 0.0012, 0)
}
enum Flag {
    static let cloud: UInt32 = 1, stars: UInt32 = 2, veil: UInt32 = 4, mist: UInt32 = 8, air: UInt32 = 16
    static let caustics: UInt32 = 32, noSun: UInt32 = 128, blackSky: UInt32 = 256
}
enum Kind: UInt32 {
    case plain = 0
    case mountain, snow, sand, water, leaf, bark, plank, fabric, facade, asphalt, seabed, tiles, glass, wood, litter
    case tuff, flame, streak, pane, foamShore, cream, grass, skin, coffee, candle, wet, paving, smoke
}
struct Material {
    var colour: V4, more: V4, glow: V4, kind: SIMD4<UInt32>
    init(
        _ kind: Kind = .plain, _ colour: V3 = V3(repeating: 0.5), rough: Float = 0.9, shine: Float = 0,
        through: Float = 0,
        bumps: Float = 1, bump: Float = 0, glow: V3 = .zero, extra: Float = 0, lamp: Bool = false
    ) {
        self.colour = V4(colour, rough)
        more = V4(shine, through, bumps, bump)
        self.glow = V4(glow, extra)
        self.kind = SIMD4(kind.rawValue, lamp ? 1 : 0, 0, 0)
    }
}
struct Lamp {
    var at: V4, colour: V4, across = V4(), along = V4()
    init(ball at: V3, _ radius: Float, _ colour: V3) {
        self.at = V4(at, radius)
        self.colour = V4(colour, 0)
    }
    init(pane at: V3, _ across: V3, _ along: V3, _ colour: V3) {
        self.at = V4(at, -1)
        self.colour = V4(colour, 0)
        self.across = V4(across, 0)
        self.along = V4(along, 0)
    }
}

/// Everything there is to photograph.
struct Scene {
    struct Thing {
        var mesh: Int
        var place: simd_float4x4
        var tint: V4
        var seed: UInt32
        var mask: UInt32
    }
    var meshes: [Mesh] = []
    var things: [Thing] = []
    var materials: [Material] = []
    var lamps: [Lamp] = []
    var waves: Waves?
    /// Things that move in a clip: which, and where they are at a second.
    var moving: [(thing: Int, at: (Float) -> simd_float4x4)] = []
    /// Heights to stand on.
    var ground: ((Float, Float) -> Float)?

    mutating func material(_ m: Material) -> Int {
        materials.append(m)
        return materials.count - 1
    }
    @discardableResult
    mutating func mesh(_ m: Mesh) -> Int {
        meshes.append(m)
        return meshes.count - 1
    }
    mutating func put(
        _ mesh: Int, _ at: simd_float4x4 = matrix_identity_float4x4, tint: V4 = V4(1, 1, 1, 1), seed: Int = 0,
        seen: Bool = true, casts: Bool = true
    ) {
        things.append(
            Thing(
                mesh: mesh, place: at, tint: tint, seed: UInt32(truncatingIfNeeded: seed),
                mask: (seen ? 1 : 0) | (casts ? 2 : 0)))
    }
    mutating func put(
        _ m: Mesh, _ at: simd_float4x4 = matrix_identity_float4x4, tint: V4 = V4(1, 1, 1, 1), seed: Int = 0,
        casts: Bool = true
    ) {
        put(mesh(m), at, tint: tint, seed: seed, casts: casts)
    }
    mutating func put(_ tiles: [Mesh], casts: Bool = true) { for t in tiles { put(t, casts: casts) } }
}

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

final class Renderer {
    let device: MTLDevice, queue: MTLCommandQueue, library: MTLLibrary
    private var pipelines: [String: MTLComputePipelineState] = [:]
    private let billows: MTLTexture
    /// Milliseconds one piece of work may take.
    var patience = 11.0
    var busy = 0.0

    init(shaders folder: URL) throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing,
            let queue = device.makeCommandQueue()
        else { throw Failure("this Mac has no graphics chip that can follow rays") }
        self.device = device
        self.queue = queue
        let files = ["Common", "Sky", "Surfaces", "Trace", "Develop"]
        let source = try files.map {
            try String(contentsOf: folder.appendingPathComponent($0 + ".metal"), encoding: .utf8)
        }.joined(separator: "\n")
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        library = try device.makeLibrary(source: source, options: options)
        let d = MTLTextureDescriptor()
        d.textureType = .type3D
        d.pixelFormat = .rgba16Float
        d.width = 128
        d.height = 128
        d.depth = 128
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        billows = device.makeTexture(descriptor: d)!
        for z in stride(from: 0, to: 128, by: 4) {
            try run("billows", [billows], size: MTLSize(width: 128, height: 128, depth: 4)) { e in
                var slab = SIMD4<UInt32>(UInt32(z), 0, 0, 0)
                e.setBytes(&slab, length: 16, index: 0)
            }
        }
    }

    private func pipeline(_ name: String) throws -> MTLComputePipelineState {
        if let known = pipelines[name] { return known }
        guard let function = library.makeFunction(name: name) else { throw Failure("no shader called \(name)") }
        let made = try device.makeComputePipelineState(function: function)
        pipelines[name] = made
        return made
    }
    private func run(
        _ name: String, _ textures: [MTLTexture], size: MTLSize,
        _ more: (MTLComputeCommandEncoder) -> Void = { _ in }
    ) throws {
        let state = try pipeline(name)
        let work = queue.makeCommandBuffer()!
        let e = work.makeComputeCommandEncoder()!
        e.setComputePipelineState(state)
        for (n, t) in textures.enumerated() { e.setTexture(t, index: n) }
        more(e)
        let w = state.threadExecutionWidth
        e.dispatchThreads(
            size,
            threadsPerThreadgroup: size.depth > 1
                ? MTLSize(width: 8, height: 8, depth: 1)
                : MTLSize(width: w, height: state.maxTotalThreadsPerThreadgroup / w, depth: 1))
        e.endEncoding()
        work.commit()
        work.waitUntilCompleted()
        if let error = work.error { throw error }
        busy += work.gpuEndTime - work.gpuStartTime
    }
    private func texture(_ w: Int, _ h: Int, _ format: MTLPixelFormat = .rgba16Float, shared: Bool = false)
        -> MTLTexture
    {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = shared ? .shared : .private
        return device.makeTexture(descriptor: d)!
    }

    // MARK: The sky

    struct Sky { var table: MTLTexture, veil: MTLTexture, sunAt: MTLBuffer, mean: V3 }

    func sky(_ frame: inout Frame) throws -> Sky {
        let through = texture(256, 64, .rgba32Float)
        let again = texture(32, 32, .rgba32Float)
        let table = texture(1024, 512, .rgba32Float, shared: true)
        let sunAt = device.makeBuffer(length: 64 * 16, options: .storageModeShared)!
        var f = frame
        func set(_ e: MTLComputeCommandEncoder) { e.setBytes(&f, length: MemoryLayout<Frame>.stride, index: 0) }
        try run("throughTable", [through], size: MTLSize(width: 256, height: 64, depth: 1), set)
        try run("againTable", [again, through], size: MTLSize(width: 32, height: 32, depth: 1), set)
        try run("skyTable", [table, through, again], size: MTLSize(width: 1024, height: 512, depth: 1), set)
        try run("sunTable", [through, through], size: MTLSize(width: 64, height: 1, depth: 1)) {
            set($0)
            $0.setBuffer(sunAt, offset: 0, index: 1)
        }
        let hasVeil = f.counts.z & Flag.veil != 0
        let veil = texture(hasVeil ? 2048 : 4, hasVeil ? 1024 : 4, .rgba16Float, shared: true)
        if hasVeil {
            // In four parts, since its folds take a while.
            try run("curtains", [veil], size: MTLSize(width: 2048, height: 1024, depth: 1), set)
        }
        // The mean over the upper half, for mist and shade.
        var rows = [V4](repeating: .zero, count: 1024 * 512)
        table.getBytes(&rows, bytesPerRow: 1024 * 16, from: MTLRegionMake2D(0, 0, 1024, 512), mipmapLevel: 0)
        var sum = V3.zero
        var weight: Float = 0
        for j in stride(from: 256, to: 512, by: 4) {
            let s = (Float(j) + 0.5) / 512 * 2 - 1
            let up = s * s * .pi / 2
            let w = cos(up) * s
            for i in stride(from: 0, to: 1024, by: 8) {
                let c = rows[j * 1024 + i]
                sum += V3(c.x, c.y, c.z) * w
                weight += w
            }
        }
        frame.ambient = V4(sum / weight * 0.62, 0)
        return Sky(table: table, veil: veil, sunAt: sunAt, mean: sum / weight)
    }

    // MARK: The scene

    final class Stage {
        var tree: MTLAccelerationStructure!, instances: MTLBuffer!, positions: MTLBuffer!, normals: MTLBuffer!,
            places: MTLBuffer!
        var indices: MTLBuffer!, materialOf: MTLBuffer!, materials: MTLBuffer!, lamps: MTLBuffer!
        var waves: MTLTexture!, caustics: MTLTexture!
        var residents: MTLResidencySet!
        var lampCount = 0
        fileprivate var trees: [MTLAccelerationStructure] = [], firstPoint: [Int] = [], firstIndex: [Int] = []
    }

    func stage(_ scene: Scene) throws -> Stage {
        let s = Stage()
        let meshes = scene.meshes
        var firstPoint: [Int] = []
        var firstIndex: [Int] = []
        var points = 0
        var indices = 0
        for m in meshes {
            firstPoint.append(points)
            firstIndex.append(indices)
            points += m.points.count
            indices += m.indices.count
        }
        func buffer(_ length: Int) -> MTLBuffer {
            device.makeBuffer(length: max(length, 256), options: .storageModeShared)!
        }
        s.positions = buffer(points * 12)
        s.normals = buffer(points * 12)
        s.places = buffer(points * 8)
        s.indices = buffer(indices * 4)
        s.materialOf = buffer(indices / 3 * 2)
        let p = s.positions.contents().bindMemory(to: Float.self, capacity: points * 3)
        let q = s.normals.contents().bindMemory(to: Float.self, capacity: points * 3)
        let uv = s.places.contents().bindMemory(to: V2.self, capacity: points)
        for (k, m) in meshes.enumerated() {
            var at = firstPoint[k] * 3
            for n in m.points.indices {
                p[at] = m.points[n].x
                p[at + 1] = m.points[n].y
                p[at + 2] = m.points[n].z
                q[at] = m.normals[n].x
                q[at + 1] = m.normals[n].y
                q[at + 2] = m.normals[n].z
                at += 3
            }
            m.places.withUnsafeBufferPointer {
                if $0.count > 0 { uv.advanced(by: firstPoint[k]).update(from: $0.baseAddress!, count: $0.count) }
            }
            m.indices.withUnsafeBytes {
                if $0.count > 0 {
                    s.indices.contents().advanced(by: firstIndex[k] * 4).copyMemory(
                        from: $0.baseAddress!, byteCount: $0.count)
                }
            }
            m.materials.withUnsafeBytes {
                if $0.count > 0 {
                    s.materialOf.contents().advanced(by: firstIndex[k] / 3 * 2).copyMemory(
                        from: $0.baseAddress!, byteCount: $0.count)
                }
            }
        }
        let residency = MTLResidencySetDescriptor()
        s.residents = try device.makeResidencySet(descriptor: residency)
        var trees: [MTLAccelerationStructure] = []
        var work: MTLCommandBuffer?
        var encoder: MTLAccelerationStructureCommandEncoder?
        var load = 0
        func flush() {
            encoder?.endEncoding()
            work?.commit()
            work?.waitUntilCompleted()
            work = nil
            encoder = nil
            load = 0
        }
        for (k, m) in meshes.enumerated() {
            let g = MTLAccelerationStructureTriangleGeometryDescriptor()
            g.vertexBuffer = s.positions
            g.vertexBufferOffset = firstPoint[k] * 12
            g.vertexStride = 12
            g.vertexFormat = .float3
            g.indexBuffer = s.indices
            g.indexBufferOffset = firstIndex[k] * 4
            g.indexType = .uint32
            g.triangleCount = m.triangleCount
            g.opaque = true
            let d = MTLPrimitiveAccelerationStructureDescriptor()
            d.geometryDescriptors = [g]
            let sizes = device.accelerationStructureSizes(descriptor: d)
            let made = device.makeAccelerationStructure(size: sizes.accelerationStructureSize)!
            if work == nil {
                work = queue.makeCommandBuffer()
                encoder = work!.makeAccelerationStructureCommandEncoder()
            }
            encoder!.build(
                accelerationStructure: made, descriptor: d,
                scratchBuffer: device.makeBuffer(
                    length: max(sizes.buildScratchBufferSize, 16), options: .storageModePrivate)!,
                scratchBufferOffset: 0)
            trees.append(made)
            s.residents.addAllocation(made)
            load += m.triangleCount
            if load > 90_000 { flush() }
        }
        flush()
        (s.trees, s.firstPoint, s.firstIndex) = (trees, firstPoint, firstIndex)
        try arrange(scene.things, on: s)
        s.materials = buffer(scene.materials.count * MemoryLayout<Material>.stride)
        scene.materials.withUnsafeBytes {
            s.materials.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count)
        }
        s.lamps = buffer(scene.lamps.count * MemoryLayout<Lamp>.stride)
        s.lampCount = scene.lamps.count
        scene.lamps.withUnsafeBytes {
            if $0.count > 0 { s.lamps.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        }
        try pour(scene.waves, into: s)
        return s
    }

    /// Every thing in its place: what the tree needs, and what the shaders need.
    func arrange(_ things: [Scene.Thing], on s: Stage) throws {
        let list = device.makeBuffer(
            length: max(things.count, 1) * MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride,
            options: .storageModeShared)!
        let d = list.contents().bindMemory(
            to: MTLAccelerationStructureInstanceDescriptor.self, capacity: things.count)
        struct Mine {
            var x, y, z, at, tint: V4
            var first: SIMD4<UInt32>
        }
        s.instances = device.makeBuffer(
            length: max(things.count, 1) * MemoryLayout<Mine>.stride, options: .storageModeShared)!
        let mine = s.instances.contents().bindMemory(to: Mine.self, capacity: things.count)
        for (n, t) in things.enumerated() {
            let c = t.place.columns
            var one = MTLAccelerationStructureInstanceDescriptor()
            one.accelerationStructureIndex = UInt32(t.mesh)
            one.mask = t.mask
            one.options = .opaque
            one.transformationMatrix = MTLPackedFloat4x3(
                columns: (
                    MTLPackedFloat3Make(c.0.x, c.0.y, c.0.z), MTLPackedFloat3Make(c.1.x, c.1.y, c.1.z),
                    MTLPackedFloat3Make(c.2.x, c.2.y, c.2.z), MTLPackedFloat3Make(c.3.x, c.3.y, c.3.z)
                ))
            d[n] = one
            mine[n] = Mine(
                x: c.0, y: c.1, z: c.2, at: c.3, tint: t.tint,
                first: SIMD4(
                    UInt32(s.firstIndex[t.mesh]), UInt32(s.firstPoint[t.mesh]), UInt32(s.firstIndex[t.mesh] / 3),
                    t.seed))
        }
        let top = MTLInstanceAccelerationStructureDescriptor()
        top.instancedAccelerationStructures = s.trees
        top.instanceCount = things.count
        top.instanceDescriptorBuffer = list
        let sizes = device.accelerationStructureSizes(descriptor: top)
        if s.tree == nil {
            s.tree = device.makeAccelerationStructure(size: sizes.accelerationStructureSize)!
            s.residents.addAllocation(s.tree)
            s.residents.commit()
        }
        let work = queue.makeCommandBuffer()!
        let e = work.makeAccelerationStructureCommandEncoder()!
        work.useResidencySet(s.residents)
        e.build(
            accelerationStructure: s.tree, descriptor: top,
            scratchBuffer: device.makeBuffer(
                length: max(sizes.buildScratchBufferSize, 16), options: .storageModePrivate)!,
            scratchBufferOffset: 0)
        e.endEncoding()
        work.commit()
        work.waitUntilCompleted()
        if let error = work.error { throw error }
    }

    func pour(_ waves: Waves?, into s: Stage) throws {
        let n = waves?.n ?? 4
        s.waves = texture(n, n, .rgba32Float, shared: true)
        s.caustics = texture(n, n, .r32Float, shared: true)
        let flat = waves?.surface ?? [V4](repeating: .zero, count: 16)
        let even = waves?.caustics ?? [Float](repeating: 1, count: 16)
        s.waves.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: flat, bytesPerRow: n * 16)
        s.caustics.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: even, bytesPerRow: n * 4)
    }

    // MARK: The picture

    /// The light on the film, summed over `samples`, in tiles that each take a few milliseconds.
    func expose(_ frame: Frame, _ s: Stage, _ sky: Sky, samples: Int, on film: MTLBuffer) throws {
        let state = try pipeline("trace")
        let w = Int(frame.size.x)
        let h = Int(frame.size.y)
        let side = 64
        let across = (w + side - 1) / side
        let down = (h + side - 1) / side
        let count = across * down
        var cost = [Double](repeating: 0.4, count: count)
        var known = false
        let inFlight = DispatchSemaphore(value: 2)
        let lock = NSLock()
        nonisolated(unsafe) var trouble: Error?
        for sample in 0..<samples {
            var n = 0
            while n < count {
                var taken = 0
                var total = 0.0
                lock.lock()
                while n + taken < count, taken < (known ? 600 : 24), total < patience {
                    total += cost[n + taken]
                    taken += 1
                }
                lock.unlock()
                let many = taken
                var origins = (n..<(n + many)).map {
                    SIMD2<UInt32>(UInt32($0 % across * side), UInt32($0 / across * side))
                }
                var f = frame
                f.size.z = UInt32(sample)
                inFlight.wait()
                let work = queue.makeCommandBuffer()!
                work.useResidencySet(s.residents)
                let e = work.makeComputeCommandEncoder()!
                e.setComputePipelineState(state)
                e.setBytes(&f, length: MemoryLayout<Frame>.stride, index: 0)
                if origins.count * 8 <= 4096 {
                    e.setBytes(&origins, length: origins.count * 8, index: 1)
                } else {
                    e.setBuffer(
                        device.makeBuffer(bytes: origins, length: origins.count * 8, options: .storageModeShared),
                        offset: 0, index: 1)
                }
                e.setAccelerationStructure(s.tree, bufferIndex: 2)
                for (k, b) in [
                    s.instances, s.positions, s.normals, s.places, s.indices, s.materialOf, s.materials, s.lamps,
                    sky.sunAt, film,
                ].enumerated() {
                    e.setBuffer(b, offset: 0, index: 3 + k)
                }
                for (k, t) in [sky.table, sky.veil, billows, s.waves!, s.caustics!].enumerated() {
                    e.setTexture(t, index: k)
                }
                e.dispatchThreads(
                    MTLSize(width: side, height: side, depth: many),
                    threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
                e.endEncoding()
                let from = n
                let share = total
                work.addCompletedHandler { work in
                    let took = (work.gpuEndTime - work.gpuStartTime) * 1000
                    lock.lock()
                    if let error = work.error { trouble = error }
                    self.busy += took / 1000
                    for k in from..<(from + many) {
                        cost[k] = max(0.002, cost[k] * 0.3 + 0.7 * cost[k] * took / max(share, 0.001))
                    }
                    lock.unlock()
                    inFlight.signal()
                }
                work.commit()
                n += many
            }
            known = true
            if trouble != nil { break }
        }
        inFlight.wait()
        inFlight.wait()
        inFlight.signal()
        inFlight.signal()
        if let trouble { throw trouble }
    }

    /// How bright the picture should be, as a phone decides it: the middle of its
    /// tones becomes grey, unless that would burn too much of it.
    func meter(_ film: MTLBuffer, _ w: Int, _ h: Int) -> Float {
        let c = film.contents().bindMemory(to: V4.self, capacity: w * h)
        var logs: [Float] = []
        var sum: Float = 0
        var weight: Float = 0
        let step = max(1, w / 240)
        for y in stride(from: 0, to: h, by: step) {
            for x in stride(from: 0, to: w, by: step) {
                let p = c[y * w + x] / max(c[y * w + x].w, 1)
                let l = log2(max(0.2126 * p.x + 0.7152 * p.y + 0.0722 * p.z, 1e-7))
                let u = Float(x) / Float(w) - 0.5
                let v = Float(y) / Float(h) - 0.5
                let k = exp(-3 * (u * u + v * v))
                logs.append(l)
                sum += l * k
                weight += k
            }
        }
        logs.sort()
        let middle = sum / weight
        let bright = logs[Int(Float(logs.count) * 0.97)]
        return min(exp2(-middle) * 0.17, exp2(-bright) * 1.1)
    }

    /// The picture, which may be larger than what was drawn.
    func develop(_ film: MTLBuffer, _ w: Int, _ h: Int, _ look: Look, to print: (Int, Int)? = nil) throws
        -> MTLTexture
    {
        var full = texture(w, h)
        var size = SIMD2<UInt32>(UInt32(w), UInt32(h))
        try run("unfold", [full], size: MTLSize(width: w, height: h, depth: 1)) { e in
            e.setBuffer(film, offset: 0, index: 0)
            e.setBytes(&size, length: 8, index: 1)
        }
        if look.more.w > 0 {
            var calm = V2(look.more.w, look.light.x)
            let quiet = texture(w, h)
            try run("quieten", [full, quiet], size: MTLSize(width: w, height: h, depth: 1)) {
                $0.setBytes(&calm, length: MemoryLayout<V2>.stride, index: 0)
            }
            full = quiet
        }
        // Halves down to a few pixels and back up again: the lens spreads light that far.
        var steps = [full]
        while min(steps.last!.width, steps.last!.height) > 12 {
            let next = texture(max(1, steps.last!.width / 2), max(1, steps.last!.height / 2))
            try run("shrink", [steps.last!, next], size: MTLSize(width: next.width, height: next.height, depth: 1))
            steps.append(next)
        }
        func back(to level: Int, _ keep: Float) throws -> MTLTexture {
            var now = steps.last!
            for n in stride(from: steps.count - 2, through: level, by: -1) {
                let next = texture(steps[n].width, steps[n].height)
                var k = keep
                try run(
                    "grow", [now, steps[n], next], size: MTLSize(width: next.width, height: next.height, depth: 1)
                ) { $0.setBytes(&k, length: 4, index: 0) }
                now = next
            }
            return now
        }
        let wide = try back(to: 2, 0.80)
        let close = try back(to: 1, 0.45)
        let (across, down) = print ?? (w, h)
        let out = texture(across, down, .bgra8Unorm, shared: true)
        var l = look
        try run("develop", [full, wide, close, out], size: MTLSize(width: across, height: down, depth: 1)) {
            $0.setBytes(&l, length: MemoryLayout<Look>.stride, index: 0)
        }
        return out
    }

    static func write(_ picture: MTLTexture, to url: URL, quality: Double) throws {
        let w = picture.width
        let h = picture.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        picture.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                bitmapInfo: info),
            let image = context.makeImage(),
            let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure("cannot write \(url.path)") }
        CGImageDestinationAddImage(
            file, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(file) else { throw Failure("cannot write \(url.path)") }
    }
}

/// A clip, picture by picture.
final class Reel {
    private let writer: AVAssetWriter, input: AVAssetWriterInput, pool: AVAssetWriterInputPixelBufferAdaptor
    private var count = 0
    private let rate: Int32

    init(_ url: URL, _ w: Int, _ h: Int, rate: Int32 = 30) throws {
        try? FileManager.default.removeItem(at: url)
        self.rate = rate
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 14_000_000,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
            ])
        input.expectsMediaDataInRealTime = false
        pool = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
            ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure("cannot write \(url.path)") }
        writer.startSession(atSourceTime: .zero)
    }
    func add(_ picture: MTLTexture) throws {
        while !input.isReadyForMoreMediaData { usleep(2000) }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool.pixelBufferPool!, &made)
        guard let buffer = made else { throw Failure("no room for a picture of the clip") }
        CVPixelBufferLockBaseAddress(buffer, [])
        picture.getBytes(
            CVPixelBufferGetBaseAddress(buffer)!, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            from: MTLRegionMake2D(0, 0, picture.width, picture.height), mipmapLevel: 0)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        pool.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(count), timescale: rate))
        count += 1
    }
    func finish() throws {
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status != .completed { throw writer.error ?? Failure("the clip was not finished") }
    }
}
