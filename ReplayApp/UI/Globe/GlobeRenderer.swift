import Foundation
import MetalKit
import simd
import ReplayCore

// The globe's model and renderer.
//
// The model holds what the earth shows: the land lattice (bundled, generated
// offline from public-domain Natural Earth polygons), the photographs as stars
// at their coordinates, places as glows weighted by the days spent there, and
// one camera. The renderer draws that on the main thread: 30 frames a second
// idle, 60 during a flight, none while a photograph has the stage or Reduce
// Motion asks for stillness.

/// Main-actor by declaration: MTKView's delegate methods are already
/// main-actor in the SDK, so this states what is true and lets every
/// GlobeModel access typecheck without ceremony.
@MainActor
final class GlobeRenderer: NSObject, MTKViewDelegate {
    /// Field-by-field floats so the Swift layout is byte-identical to the
    /// shader's `packed_float3`-based structs (SIMD3<Float> would pad to 16).
    private struct PointIn {
        var x: Float, y: Float, z: Float
        var size: Float
        var weight: Float
    }
    private struct GlowIn {
        var x: Float, y: Float, z: Float
        var size: Float
        var phase: Float
    }
    private struct Uniforms {
        var modelView: simd_float4x4
        var projection: simd_float4x4
        var lightDirection: SIMD3<Float>
        var pointScale: Float
        var time: Float
        var flareAmount: Float
        var flareIndex: Int32
        var globeAlpha: Float
        var motion: Float
    }

    let model: GlobeModel

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private var bodyPipeline: MTLRenderPipelineState?
    private var pointPipeline: MTLRenderPipelineState?
    private var glowPipeline: MTLRenderPipelineState?

    private var bodyVertices: MTLBuffer?
    private var bodyIndices: MTLBuffer?
    private var bodyIndexCount = 0
    private var landBuffer: MTLBuffer?
    private var landCount = 0
    private var starBuffer: MTLBuffer?
    private var starCount = 0
    private var glowBuffer: MTLBuffer?
    private var glowCount = 0
    private var builtGeneration = -1
    private var builtLandCount = -1

    private var lastDrawTime: TimeInterval = 0
    private let startTime = CACurrentMediaTime()

    // The ember palette: one warm colour for the photographs and places against
    // a cool earth.
    private let landTint = SIMD4<Float>(0.38, 0.42, 0.50, 0.92)
    private let starTint = SIMD4<Float>(1.00, 0.83, 0.62, 0.95)
    private let glowTint = SIMD4<Float>(1.00, 0.70, 0.40, 0.34)

    init?(model: GlobeModel) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue()
        else { return nil }
        self.model = model
        self.device = device
        self.queue = queue
        super.init()
        buildPipelines()
        buildBody()
    }

    func attach(to view: MTKView) {
        view.device = device
        view.delegate = self
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.preferredFramesPerSecond = 30
    }

    private func buildPipelines() {
        guard let library = try? device.makeLibrary(
            source: GlobeShader.source, options: nil
        ) else { return }
        func pipeline(vertex: String, fragment: String, additive: Bool)
            -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            guard descriptor.vertexFunction != nil,
                  descriptor.fragmentFunction != nil else { return nil }
            let attachment = descriptor.colorAttachments[0]
            attachment?.pixelFormat = .bgra8Unorm
            attachment?.isBlendingEnabled = true
            attachment?.sourceRGBBlendFactor = .one          // premultiplied
            attachment?.sourceAlphaBlendFactor = .one
            attachment?.rgbBlendOperation = .add
            attachment?.alphaBlendOperation = .add
            attachment?.destinationRGBBlendFactor =
                additive ? .one : .oneMinusSourceAlpha
            attachment?.destinationAlphaBlendFactor =
                additive ? .one : .oneMinusSourceAlpha
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        bodyPipeline = pipeline(
            vertex: "globe_body_vertex", fragment: "globe_body_fragment",
            additive: false
        )
        pointPipeline = pipeline(
            vertex: "globe_point_vertex", fragment: "globe_point_fragment",
            additive: false
        )
        glowPipeline = pipeline(
            vertex: "globe_glow_vertex", fragment: "globe_glow_fragment",
            additive: true
        )
    }

    /// A UV sphere, just dense enough that its silhouette is a circle.
    /// The dots carry the look; the body only has to be a planet.
    private func buildBody() {
        var vertices: [SIMD3<Float>] = []
        var indices: [UInt16] = []
        let rings = 22, segments = 34
        for ring in 0...rings {
            let phi = Double(ring) / Double(rings) * .pi
            for segment in 0...segments {
                let theta = Double(segment) / Double(segments) * 2 * .pi
                vertices.append(SIMD3<Float>(
                    Float(sin(phi) * sin(theta)),
                    Float(cos(phi)),
                    Float(sin(phi) * cos(theta))
                ) * 0.996)
            }
        }
        let stride = segments + 1
        for ring in 0..<rings {
            for segment in 0..<segments {
                let a = UInt16(ring * stride + segment)
                let b = UInt16((ring + 1) * stride + segment)
                indices.append(contentsOf: [a, b, a + 1, a + 1, b, b + 1])
            }
        }
        bodyVertices = device.makeBuffer(
            bytes: vertices,
            length: MemoryLayout<SIMD3<Float>>.stride * vertices.count
        )
        bodyIndices = device.makeBuffer(
            bytes: indices, length: MemoryLayout<UInt16>.stride * indices.count
        )
        bodyIndexCount = indices.count
    }

    private func rebuildDataBuffers() {
        // The land never changes after load — rebuild it only when its
        // count moves, not on every lit-bucket tick of the stars.
        if model.landDots.count != builtLandCount {
            builtLandCount = model.landDots.count
            let land = model.landDots.map {
                PointIn(x: $0.x, y: $0.y, z: $0.z, size: 2.1, weight: 1)
            }
            landCount = land.count
            landBuffer = land.isEmpty ? nil : device.makeBuffer(
                bytes: land, length: MemoryLayout<PointIn>.stride * land.count
            )
        }

        let stars = model.starPositions.enumerated().map { index, position in
            PointIn(
                x: position.x * 1.002, y: position.y * 1.002, z: position.z * 1.002,
                size: 2.9,
                weight: model.starLit[index] ? 1.0 : 0.22
            )
        }
        starCount = stars.count
        starBuffer = stars.isEmpty ? nil : device.makeBuffer(
            bytes: stars, length: MemoryLayout<PointIn>.stride * stars.count
        )

        // Drawn glows cap at the 24 heaviest places (the list is sorted by
        // days) — additive light needs a budget, flights don't. A flare
        // aimed past this prefix simply doesn't light, which is right for
        // a place that faint.
        let glows = model.clusters.prefix(24).enumerated().map { index, cluster in
            let unit = GlobeModel.unit(
                latitude: cluster.latitude, longitude: cluster.longitude
            )
            // Small and crisp: a place is a point of warmth, not a bloom.
            return GlowIn(
                x: unit.x * 1.004, y: unit.y * 1.004, z: unit.z * 1.004,
                size: Float(7 + 26 * cluster.weight),
                phase: Float(index % 16) / 16
            )
        }
        glowCount = glows.count
        glowBuffer = glows.isEmpty ? nil : device.makeBuffer(
            bytes: glows, length: MemoryLayout<GlowIn>.stride * glows.count
        )
        builtGeneration = model.generation
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = lastDrawTime == 0 ? 1.0 / 30 : min(now - lastDrawTime, 0.25)
        lastDrawTime = now
        model.advance(to: now, dt: dt)

        if model.generation != builtGeneration {
            rebuildDataBuffers()
        }

        // 60 fps is only spent while the camera is actually crossing the
        // earth; the idle spin costs half that. The renderer owns this
        // switch because it is the first to know a flight ended.
        if !view.isPaused, !view.enableSetNeedsDisplay {
            let desired = model.flying ? 60 : 30
            if view.preferredFramesPerSecond != desired {
                view.preferredFramesPerSecond = desired
            }
        }

        guard let drawable = view.currentDrawable,
              let descriptor = view.currentRenderPassDescriptor,
              let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: descriptor)
        else { return }

        let size = view.drawableSize
        let aspect = Float(size.width / max(size.height, 1))
        var uniforms = Uniforms(
            modelView: model.modelView,
            projection: model.projectionMatrix(aspect: aspect),
            lightDirection: simd_normalize(SIMD3<Float>(-0.42, 0.52, 0.74)),
            // Authored sprite sizes are in screen points at overview
            // distance; multiplying by scale × distance keeps that true
            // and lets sprites grow as the camera closes in.
            pointScale: Float(view.contentScaleFactor)
                * Float(GlobeModel.overviewDistance),
            time: Float(now - startTime),
            flareAmount: Float(model.flareAmount),
            flareIndex: Int32(model.flareIndex),
            globeAlpha: Float(model.globeAlpha),
            motion: model.still ? 0 : 1
        )

        if let bodyPipeline, let bodyVertices, let bodyIndices, bodyIndexCount > 0 {
            // Without this the far hemisphere paints over the near one and
            // the limb light goes flat — the sphere's volume lives or dies
            // on this line.
            encoder.setCullMode(.back)
            encoder.setRenderPipelineState(bodyPipeline)
            encoder.setVertexBuffer(bodyVertices, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: bodyIndexCount,
                indexType: .uint16, indexBuffer: bodyIndices, indexBufferOffset: 0
            )
        }

        if let pointPipeline {
            encoder.setRenderPipelineState(pointPipeline)
            if let landBuffer, landCount > 0 {
                encoder.setVertexBuffer(landBuffer, offset: 0, index: 0)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
                var tint = landTint
                encoder.setVertexBytes(&tint, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: landCount)
            }
            if let starBuffer, starCount > 0 {
                encoder.setVertexBuffer(starBuffer, offset: 0, index: 0)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
                var tint = starTint
                encoder.setVertexBytes(&tint, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
                encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: starCount)
            }
        }

        if let glowPipeline, let glowBuffer, glowCount > 0 {
            encoder.setRenderPipelineState(glowPipeline)
            encoder.setVertexBuffer(glowBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            var tint = glowTint
            encoder.setVertexBytes(&tint, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: glowCount)
        }

        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}

// MARK: - Small matrix helpers

extension simd_float4x4 {
    init(rotationY angle: Float) {
        self.init(
            SIMD4<Float>(cos(angle), 0, -sin(angle), 0),
            SIMD4<Float>(0, 1, 0, 0),
            SIMD4<Float>(sin(angle), 0, cos(angle), 0),
            SIMD4<Float>(0, 0, 0, 1)
        )
    }

    init(rotationX angle: Float) {
        self.init(
            SIMD4<Float>(1, 0, 0, 0),
            SIMD4<Float>(0, cos(angle), sin(angle), 0),
            SIMD4<Float>(0, -sin(angle), cos(angle), 0),
            SIMD4<Float>(0, 0, 0, 1)
        )
    }

    init(translation t: SIMD3<Float>) {
        self.init(
            SIMD4<Float>(1, 0, 0, 0),
            SIMD4<Float>(0, 1, 0, 0),
            SIMD4<Float>(0, 0, 1, 0),
            SIMD4<Float>(t.x, t.y, t.z, 1)
        )
    }

    init(perspectiveFovY fovY: Float, aspect: Float, near: Float, far: Float) {
        let y = 1 / tan(fovY * 0.5)
        let x = y / aspect
        let z = far / (near - far)
        self.init(
            SIMD4<Float>(x, 0, 0, 0),
            SIMD4<Float>(0, y, 0, 0),
            SIMD4<Float>(0, 0, z, -1),
            SIMD4<Float>(0, 0, z * near, 0)
        )
    }
}

extension SIMD4 {
    var xyz: SIMD3<Scalar> { SIMD3(x, y, z) }
}
