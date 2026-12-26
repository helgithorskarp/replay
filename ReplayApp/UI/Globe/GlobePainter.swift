import CoreGraphics
import Foundation
import Metal
import simd

/// One look at the earth: where the camera stands and what is lit.
struct GlobeMoment {
    var modelView: simd_float4x4
    var projection: simd_float4x4
    /// Of the camera from the earth's middle, in radii.
    var distance: Float
    var alpha: Float = 1
    /// 0 is whole, 1 is the icon. See `GlobeModel.halves`.
    var halves: Float = 0
    var lights: [GlobeLight] = []
}

/// Draws the earth into whatever it is given: a view, or a picture to send.
///
/// There is one for the whole app. Making it compiles the shaders, which takes
/// longer than a frame, so whoever is about to need it asks for it from
/// another thread first.
final class GlobePainter: Sendable {
    static let shared = GlobePainter()

    static let pixelFormat = MTLPixelFormat.bgra8Unorm

    let device: any MTLDevice
    let queue: any MTLCommandQueue
    private let ground: any MTLRenderPipelineState
    private let land: any MTLRenderPipelineState
    private let glow: any MTLRenderPipelineState
    private let core: any MTLRenderPipelineState
    /// Written once, before anybody can see it.
    nonisolated(unsafe) private let dots: any MTLBuffer
    private let dotCount: Int

    /// The shader's own layout.
    private struct Frame {
        var modelView: simd_float4x4
        var projection: simd_float4x4
        var stage: SIMD2<Float>
        var shift: Float
        var distance: Float
        var alpha: Float
        var halo: Float
        var dotSize: Float
        var core: Float
        var coreGrowth: Float
        var glow: Float
        var glowGrowth: Float
        var apart: Float
        var point: Float
        var icon: Float
    }

    init?(dotsAt url: URL? = Bundle.main.url(forResource: "GlobeDots", withExtension: "bin")) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: GlobeShader.source, options: nil),
              let url, let dots = Self.dots(at: url), !dots.isEmpty,
              let buffer = device.makeBuffer(
                bytes: dots, length: dots.count * MemoryLayout<Float>.stride
              )
        else { return nil }

        enum Blend { case none, over, add }
        func pipeline(_ name: String, _ blend: Blend) -> (any MTLRenderPipelineState)? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "globe_\(name)_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "globe_\(name)_fragment")
            guard descriptor.vertexFunction != nil, descriptor.fragmentFunction != nil,
                  let attachment = descriptor.colorAttachments[0]
            else { return nil }
            attachment.pixelFormat = Self.pixelFormat
            if blend != .none {
                attachment.isBlendingEnabled = true
                attachment.sourceRGBBlendFactor = .one
                attachment.sourceAlphaBlendFactor = .one
                // Glows add up and never burn out: the brighter it is already,
                // the less another one brings.
                attachment.destinationRGBBlendFactor =
                    blend == .add ? .oneMinusSourceColor : .oneMinusSourceAlpha
                attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        guard let ground = pipeline("ground", .none), let land = pipeline("land", .over),
              let glow = pipeline("glow", .add), let core = pipeline("core", .over)
        else { return nil }

        self.device = device
        self.queue = queue
        self.ground = ground
        self.land = land
        self.glow = glow
        self.core = core
        self.dots = buffer
        dotCount = dots.count / 3
    }

    /// The land, as places on a ball of radius one: pairs of latitude and
    /// longitude, written by `Tools/globe`.
    private static func dots(at url: URL) -> [Float]? {
        guard let data = try? Data(contentsOf: url), data.count % 8 == 0 else { return nil }
        var places: [Float] = []
        places.reserveCapacity(data.count / 8 * 3)
        data.withUnsafeBytes { raw in
            for offset in stride(from: 0, to: raw.count, by: 8) {
                let latitude = raw.loadUnaligned(fromByteOffset: offset, as: Float32.self)
                let longitude = raw.loadUnaligned(fromByteOffset: offset + 4, as: Float32.self)
                let place = place(latitude: Double(latitude), longitude: Double(longitude))
                places.append(contentsOf: [place.x, place.y, place.z])
            }
        }
        return places
    }

    static func place(latitude: Double, longitude: Double) -> SIMD3<Float> {
        let la = latitude * .pi / 180
        let lo = longitude * .pi / 180
        return SIMD3<Float>(
            Float(cos(la) * sin(lo)), Float(sin(la)), Float(cos(la) * cos(lo))
        )
    }

    // MARK: Drawing

    /// `scale` is how many pixels a point has.
    func draw(
        _ moment: GlobeMoment, into buffer: any MTLCommandBuffer,
        pass: MTLRenderPassDescriptor, size: CGSize, scale: CGFloat
    ) {
        let width = Int(size.width), height = Int(size.height)
        guard width > 1, height > 1,
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        defer { encoder.endEncoding() }

        var frame = frame(for: moment, size: size, scale: Float(scale))
        let lights = moment.lights.isEmpty ? nil : device.makeBuffer(
            bytes: moment.lights,
            length: moment.lights.count * MemoryLayout<GlobeLight>.stride
        )
        guard moment.halves > 0.0005 else {
            paint(&frame, lights: lights, count: moment.lights.count, with: encoder)
            return
        }
        // Cut down the middle, and each half drawn where it stands.
        let radius = Float(height) / 2 * moment.projection[1][1]
            * tan(asin(1 / moment.distance))
        let step = (radius / 3 * moment.halves)
        frame.halo = 1 - simd_smoothstep(0, 0.12, moment.halves)
        for (half, shift) in [(0, step), (1, -step)] {
            frame.shift = shift
            encoder.setScissorRect(MTLScissorRect(
                x: half * (width / 2), y: 0,
                width: half == 0 ? width / 2 : width - width / 2, height: height
            ))
            encoder.setViewport(MTLViewport(
                originX: 0, originY: Double(shift),
                width: Double(width), height: Double(height), znear: 0, zfar: 1
            ))
            paint(&frame, lights: lights, count: moment.lights.count, with: encoder)
        }
    }

    private func frame(for moment: GlobeMoment, size: CGSize, scale: Float) -> Frame {
        /// Pixels for one radius of ground right in front of the camera.
        let near = Float(size.height) / 2 * moment.projection[1][1] / (moment.distance - 1)
        let far = Float(size.height) / 2 * moment.projection[1][1]
            / (Float(Self.overviewDistance) - 1)
        /// How much closer than for the whole earth.
        let closer = max(near / far, 0.1)
        return Frame(
            modelView: moment.modelView, projection: moment.projection,
            stage: SIMD2(Float(size.width), Float(size.height)), shift: 0,
            distance: moment.distance, alpha: moment.alpha, halo: 1,
            // Six tenths of the way to the next dot, and finer from close by.
            dotSize: far * .pi / 180 * 0.60 * pow(closer, 0.55),
            core: 3.4 * scale * pow(closer, 0.15), coreGrowth: 1.8 * scale,
            glow: 16 * scale * pow(closer, 0.4), glowGrowth: 20 * scale * pow(closer, 0.4),
            // It is dark before the halves have quite met.
            apart: near, point: scale, icon: moment.halves.squareRoot()
        )
    }

    /// Where the whole earth is looked at from, in radii: every size is for there.
    static let overviewDistance = 6.6

    private func paint(
        _ frame: inout Frame, lights: (any MTLBuffer)?, count: Int,
        with encoder: any MTLRenderCommandEncoder
    ) {
        let length = MemoryLayout<Frame>.stride
        encoder.setVertexBytes(&frame, length: length, index: 0)
        encoder.setFragmentBytes(&frame, length: length, index: 0)
        encoder.setRenderPipelineState(ground)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.setRenderPipelineState(land)
        encoder.setVertexBuffer(dots, offset: 0, index: 1)
        encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: dotCount)
        guard let lights else { return }
        encoder.setVertexBuffer(lights, offset: 0, index: 1)
        encoder.setRenderPipelineState(glow)
        encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
        encoder.setRenderPipelineState(core)
        encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
    }

    /// The same drawing as a picture. Waits for the graphics chip, so never on
    /// the main thread while something moves.
    func picture(of moment: GlobeMoment, size: CGSize, scale: CGFloat) -> CGImage? {
        let width = Int(size.width), height = Int(size.height)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: false
        )
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        let pass = MTLRenderPassDescriptor()
        guard let texture = device.makeTexture(descriptor: descriptor),
              let buffer = queue.makeCommandBuffer()
        else { return nil }
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        draw(moment, into: buffer, pass: pass, size: size, scale: scale)
        buffer.commit()
        buffer.waitUntilCompleted()

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(
            &bytes, bytesPerRow: width * 4,
            from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0
        )
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData)
        else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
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
