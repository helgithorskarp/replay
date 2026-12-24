import Foundation
import MetalKit
import simd
import ReplayCore

// =====================================================================
// THE GLOBE — model and renderer.
//
// The model is the single source of truth for what the earth is showing:
// the land lattice (bundled, generated offline from public-domain Natural
// Earth polygons), his photographs as stars at their true coordinates,
// his places as glows sized by the days of his life spent there, and one
// camera. The renderer draws exactly that, on the main thread, at a frame
// rate the loading screen is allowed to spend: 30 idle, 60 only while a
// flight is on, 0 while a photograph has the stage or Reduce Motion asks
// for stillness.
// =====================================================================

/// Everything the earth shows. Plain class, main-thread only — the
/// MTKView draws on the main run loop, so there is no second thread to
/// defend against.
@MainActor
final class GlobeModel {
    struct Cluster {
        let latitude: Double
        let longitude: Double
        let weight: Double      // 0..1, days here against days at home
        let isHome: Bool
    }

    // MARK: The data on the sphere

    private(set) var landDots: [SIMD3<Float>] = []
    private(set) var starPositions: [SIMD3<Float>] = []
    private(set) var starIDs: [String] = []
    private(set) var starLit: [Bool] = []
    private(set) var clusters: [Cluster] = []

    /// Bumped whenever a buffer needs rebuilding; the renderer compares.
    private(set) var generation = 0

    // MARK: The camera

    /// The camera is always in exactly one of three states, and the state
    /// — not a collection of inferred flags — decides what may move. This
    /// exists because its absence shipped: the spin used to be a global
    /// clock that only paused during the flight tween, so the moment a
    /// flight landed the place began sliding out from under its own flare,
    /// the "hold still" before the pull-out was never still, and a chained
    /// turn flared over whichever land had rotated underneath.
    enum Phase {
        /// Overview. The earth turns; nothing is selected.
        case touring
        /// En route, in or out. The tween owns the camera; no spin.
        case flying
        /// Locked dead-still on a place. NOTHING moves the camera until
        /// it departs — the dot stays exactly where the flare says it is.
        case onStation
    }
    private(set) var phase: Phase = .touring

    /// Where the camera is looking, in degrees, and how far out it sits
    /// in globe radii.
    var viewLatitude: Double = 24
    var spinLongitude: Double = -30
    var distance: Double = 6.6
    /// A full turn every ~26 seconds — his call after living with the slow
    /// one: the earth should feel like it is going somewhere.
    var idleSpinDegreesPerSecond: Double = 14
    var still = false

    /// The place the camera is holding while on station.
    private(set) var stationLatitude: Double = 0
    private(set) var stationLongitude: Double = 0

    /// Flights: eased tweens the renderer advances each frame.
    private struct Flight {
        let fromLat, fromLon, fromDist: Double
        let toLat, toLon, toDist: Double
        let start: TimeInterval
        let duration: TimeInterval
        let landsOnStation: Bool
    }
    private var flight: Flight?
    var flying: Bool { phase == .flying }

    /// The flare on the place a story was just found at. Advanced by dt in
    /// `advance`, never by wall clock — a paused view must freeze it, not
    /// bank it up to release as a snap when the photograph clears.
    private(set) var flareIndex: Int = -1
    private(set) var flareAmount: Double = 0
    private var flareDirectionUp = true

    /// Whole-globe fade for the cold open.
    var globeAlpha: Double = 0

    // MARK: Loading the earth

    static let overviewDistance = 6.6
    static let flightDistance = 2.2

    func loadLandDots() {
        guard landDots.isEmpty,
              let url = Bundle.main.url(forResource: "GlobeDots", withExtension: "bin"),
              let data = try? Data(contentsOf: url),
              data.count % 8 == 0
        else { return }
        var dots: [SIMD3<Float>] = []
        dots.reserveCapacity(data.count / 8)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            // loadUnaligned: Data makes no alignment promise, and binding
            // misaligned memory is undefined behavior even when it works.
            var offset = 0
            while offset + 8 <= raw.count {
                let lat = raw.loadUnaligned(fromByteOffset: offset, as: Float32.self)
                let lon = raw.loadUnaligned(fromByteOffset: offset + 4, as: Float32.self)
                dots.append(Self.unit(latitude: Double(lat), longitude: Double(lon)))
                offset += 8
            }
        }
        landDots = dots
        generation += 1
    }

    /// His photographs and his places, from the records alone. Capped the
    /// same way the sky caps its stars: an even sample keeps the shape.
    func updateStars(records: [AssetRecord]) {
        let located = records.filter {
            $0.coordinate.map(ReplayGeography.isValid) == true
        }
        if located.isEmpty { clusters = [] }
        let step = max(1, located.count / 3600)
        var positions: [SIMD3<Float>] = []
        var ids: [String] = []
        var index = 0
        while index < located.count {
            let record = located[index]
            if let c = record.coordinate {
                positions.append(Self.unit(latitude: c.latitude, longitude: c.longitude))
                ids.append(record.stableID)
            }
            index += step
        }
        starPositions = positions
        starIDs = ids
        starLit = Array(repeating: false, count: ids.count)

        let identity = PlaceIdentity.build(assets: records, deviceTimeZone: .current)
        if identity.isEmpty {
            clusters = []
        } else {
            // PlaceIdentity's 1.5 km cells are caption-grade; at overview one
            // screen point covers ~50 km, so a city's worth of cells would
            // stack additively into a clipped white disc exactly where a
            // life actually happens. Merge to screen scale first, THEN
            // weight — the earth shows places, the captions keep cells.
            // The merged place ANCHORS on its heaviest member — the spot he
            // is actually at most — never on an averaged midpoint, which
            // for a coastal metro is a glow in the sea.
            var merged: [(lat: Double, lon: Double, days: Int,
                          anchorDays: Int, home: Bool)] = []
            for (offset, place) in identity.places.enumerated() {
                let home = identity.homeIndex == offset
                var joined = false
                for index in merged.indices {
                    let d = ReplayGeography.distanceKilometers(
                        from: Coordinate(latitude: merged[index].lat,
                                         longitude: merged[index].lon),
                        to: place.centre
                    )
                    if d <= 50 {
                        merged[index].days += place.dayCount
                        if place.dayCount > merged[index].anchorDays {
                            merged[index].lat = place.centre.latitude
                            merged[index].lon = place.centre.longitude
                            merged[index].anchorDays = place.dayCount
                        }
                        merged[index].home = merged[index].home || home
                        joined = true
                        break
                    }
                }
                if !joined {
                    merged.append((place.centre.latitude, place.centre.longitude,
                                   place.dayCount, place.dayCount, home))
                }
            }
            // EVERY place stays in the list — a story from a one-off visit
            // deserves its flight as much as home does. Only the number of
            // DRAWN glows is capped, in the renderer, to the heaviest few.
            merged.sort { $0.days > $1.days }
            let maxDays = merged.map(\.days).max() ?? 1
            clusters = merged.map { place in
                Cluster(
                    latitude: place.lat,
                    longitude: place.lon,
                    weight: pow(Double(place.days) / Double(max(maxDays, 1)), 0.45),
                    isHome: place.home
                )
            }
        }
        generation += 1
    }

    /// The same honesty as the sky: a star is bright only after Vision
    /// has actually looked at its photograph.
    func updateLit(signals: [String: VisionSignals]) {
        var changed = false
        for index in starIDs.indices {
            let lit = signals[starIDs[index]] != nil
            if starLit[index] != lit {
                starLit[index] = lit
                changed = true
            }
        }
        if changed { generation += 1 }
    }

    // MARK: Flights

    /// Fly to a PLACE and hold there. On arrival the phase is
    /// `.onStation`: the camera locks to exactly this coordinate and
    /// nothing moves it until `flyToOverview` or a new flight.
    func fly(toLatitude lat: Double, longitude lon: Double, duration: TimeInterval) {
        stationLatitude = lat
        stationLongitude = lon
        beginFlight(
            toLat: lat, toLon: lon, toDist: Self.flightDistance,
            duration: duration, landsOnStation: true
        )
    }

    /// Pull straight back out to the tour. No sideways component: the
    /// longitude target is wherever the camera already is.
    func flyToOverview(duration: TimeInterval) {
        beginFlight(
            toLat: 24, toLon: normalizedSpinLongitude(),
            toDist: Self.overviewDistance,
            duration: duration, landsOnStation: false
        )
    }

    /// Reduce Motion's cuts — same state transitions, no tween.
    func cut(toLatitude lat: Double, longitude lon: Double) {
        stationLatitude = lat
        stationLongitude = lon
        viewLatitude = lat
        spinLongitude = lon
        distance = Self.flightDistance
        flight = nil
        phase = .onStation
    }

    func cutToOverview(advancingBy degrees: Double = 0) {
        viewLatitude = 24
        spinLongitude += degrees
        distance = Self.overviewDistance
        flight = nil
        phase = .touring
    }

    private func beginFlight(
        toLat: Double, toLon: Double, toDist: Double,
        duration: TimeInterval, landsOnStation: Bool
    ) {
        let now = CACurrentMediaTime()
        // Fly the short way round: unwind the accumulated spin first.
        let from = normalizedSpinLongitude()
        var to = toLon
        if to - from > 180 { to -= 360 }
        if from - to > 180 { to += 360 }
        spinLongitude = from
        flight = Flight(
            fromLat: viewLatitude, fromLon: from, fromDist: distance,
            toLat: toLat, toLon: to, toDist: toDist,
            start: now, duration: max(duration, 0.01),
            landsOnStation: landsOnStation
        )
        phase = .flying
    }

    private func normalizedSpinLongitude() -> Double {
        var lon = spinLongitude.truncatingRemainder(dividingBy: 360)
        if lon > 180 { lon -= 360 }
        if lon < -180 { lon += 360 }
        return lon
    }

    /// Light the place nearest a coordinate. Resolved against the LIVE
    /// glow list at the moment of the flare — an index held across an
    /// `updateStars` would point at whatever now sits in that slot.
    func flare(nearLatitude lat: Double, longitude lon: Double) {
        guard let index = clusterIndex(near: lat, longitude: lon) else { return }
        if flareIndex != index { flareAmount = 0 }
        flareIndex = index
        flareDirectionUp = true
    }

    func extinguishFlare() {
        flareDirectionUp = false
    }

    /// The place nearest a coordinate, within membership range. 60 km —
    /// globe-grade, matching the merge above: a day out from the city is
    /// still that place from orbit, and a story that wandered a valley
    /// still deserves its flight.
    func clusterIndex(near latitude: Double, longitude: Double) -> Int? {
        var best: Int?
        var bestDistance = Double.infinity
        for index in clusters.indices {
            let d = ReplayGeography.distanceKilometers(
                from: Coordinate(latitude: clusters[index].latitude,
                                 longitude: clusters[index].longitude),
                to: Coordinate(latitude: latitude, longitude: longitude)
            )
            if d < bestDistance {
                bestDistance = d
                best = index
            }
        }
        guard bestDistance <= 60 else { return nil }
        return best
    }

    // MARK: Per-frame advance (renderer calls this once per draw)

    func advance(to now: TimeInterval, dt: TimeInterval) {
        switch phase {
        case .flying:
            if let f = flight {
                let t = min((now - f.start) / f.duration, 1)
                // easeInOutCubic — the flight leans out of the spin and
                // brakes into the place.
                let e = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
                viewLatitude = f.fromLat + (f.toLat - f.fromLat) * e
                spinLongitude = f.fromLon + (f.toLon - f.fromLon) * e
                distance = f.fromDist + (f.toDist - f.fromDist) * e
                if t >= 1 {
                    flight = nil
                    if f.landsOnStation {
                        // Land EXACTLY on the place, then hold. Any drift
                        // here is a flare over the wrong ground.
                        viewLatitude = f.toLat
                        spinLongitude = f.toLon
                        distance = f.toDist
                        phase = .onStation
                    } else {
                        phase = .touring
                    }
                }
            } else {
                phase = .touring
            }
        case .touring:
            if !still {
                spinLongitude += idleSpinDegreesPerSecond * dt
            }
        case .onStation:
            // Locked. The earth waits with the camera.
            break
        }

        if flareIndex >= 0 {
            let step = dt / 0.55
            if flareDirectionUp {
                flareAmount = min(flareAmount + step, 1)
            } else {
                flareAmount = max(flareAmount - step, 0)
                if flareAmount <= 0 { flareIndex = -1 }
            }
        }
    }

    // MARK: Geometry

    static func unit(latitude: Double, longitude: Double) -> SIMD3<Float> {
        let la = latitude * .pi / 180
        let lo = longitude * .pi / 180
        return SIMD3<Float>(
            Float(cos(la) * sin(lo)),
            Float(sin(la)),
            Float(cos(la) * cos(lo))
        )
    }

    var modelView: simd_float4x4 {
        let spin = simd_float4x4(rotationY: Float(-spinLongitude * .pi / 180))
        let tilt = simd_float4x4(rotationX: Float(viewLatitude * .pi / 180))
        let dolly = simd_float4x4(translation: SIMD3<Float>(0, 0, Float(-distance)))
        return dolly * tilt * spin
    }

    func projectionMatrix(aspect: Float) -> simd_float4x4 {
        simd_float4x4(perspectiveFovY: 32 * .pi / 180, aspect: aspect,
                      near: 0.05, far: 40)
    }

}

// MARK: - Renderer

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

    // The ember palette. One warm voice for his light against a cool
    // earth; swapping the direction he picks is these four lines.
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
