import CoreGraphics
import Metal
import MetalKit
import simd
import SwiftUI
import Testing
@testable import Replay

/// The earth, drawn into a picture and measured there. The shaders are compiled
/// on the phone, so nothing else would notice a mistake in them until somebody
/// was looking at an empty screen.
@Suite("The earth")
struct GlobeShaderTests {
    /// A stage of a large phone at two pixels a point.
    private static let size = CGSize(width: 880, height: 1376)
    private static let scale: CGFloat = 2

    private func moment(
        distance: Float = 6.6, halves: Float = 0, lights: [GlobeLight] = []
    ) -> GlobeMoment {
        GlobeMoment(
            modelView: simd_float4x4(translation: SIMD3(0, 0, -distance)),
            projection: simd_float4x4(
                perspectiveFovY: 32 * .pi / 180,
                aspect: Float(Self.size.width / Self.size.height), near: 0.05, far: 40
            ),
            distance: distance, halves: halves, lights: lights
        )
    }

    /// Red, green and blue of every pixel, 0...1.
    private struct Pixels {
        let width: Int, height: Int
        private var bytes: [UInt8]

        init(_ image: CGImage) throws {
            width = image.width
            height = image.height
            bytes = [UInt8](repeating: 0, count: width * height * 4)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let canvas = CGContext(
                data: &bytes, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
            let context = try #require(canvas)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        subscript(x: Int, y: Int) -> SIMD3<Double> {
            let at = (y * width + x) * 4
            return SIMD3(Double(bytes[at]), Double(bytes[at + 1]), Double(bytes[at + 2])) / 255
        }

        func light(_ x: Int, _ y: Int) -> Double { self[x, y].sum() / 3 }

        /// The mean over a small square.
        func light(around x: Int, _ y: Int, reach: Int = 6) -> Double {
            var sum = 0.0, count = 0.0
            for i in x - reach...x + reach { for j in y - reach...y + reach {
                guard i >= 0, j >= 0, i < width, j < height else { continue }
                sum += light(i, j); count += 1
            } }
            return sum / count
        }
    }

    private func draw(_ moment: GlobeMoment) throws -> Pixels {
        let painter = try #require(GlobePainter.shared)
        let picture = painter.picture(of: moment, size: Self.size, scale: Self.scale)
        return try Pixels(#require(picture))
    }

    /// Where the outline of the whole earth is, in pixels from its middle.
    private static let radius = Double(size.height) / 2 / tan(16 * .pi / 180)
        * tan(asin(1 / 6.6))

    @Test("The stage ends in black on all sides that can be seen")
    func noEdges() throws {
        for distance: Float in [6.6, 3, 2.2] {
            let picture = try draw(moment(distance: distance))
            for x in stride(from: 0, to: picture.width, by: 7) {
                #expect(picture.light(x, 0) == 0)
                #expect(picture.light(x, picture.height - 1) == 0)
            }
        }
    }

    @Test("The outline is a circle, brightest on the upper left")
    func outline() throws {
        let picture = try draw(moment())
        let middle = SIMD2(Double(picture.width), Double(picture.height)) / 2
        func rim(_ degrees: Double, _ from: Double) -> Double {
            let a = degrees * .pi / 180
            return picture.light(
                Int(middle.x + cos(a) * (Self.radius + from)),
                Int(middle.y - sin(a) * (Self.radius + from))
            )
        }
        // The hairline of light stands on the circle all along that side, to
        // the pixel. A ball made of flat pieces cuts its corners by eight.
        for degrees in stride(from: 100.0, through: 165, by: 5) {
            let on = [-3.0, -2, -1].map { rim(degrees, $0) }.max() ?? 0
            #expect(on > rim(degrees, 4), "\(degrees)")
            #expect(on > rim(degrees, -14), "\(degrees)")
        }
        #expect(rim(130, -2) > 4 * rim(-50, -2))
        // The night in the middle is darker than the side the light comes from.
        #expect(picture.light(around: Int(middle.x), Int(middle.y)) < rim(130, -4))
    }

    @Test("Apart it is the icon: cream, a sixth of the width down, a sixth up")
    func halves() throws {
        let apart = try draw(moment(halves: 1))
        let step = Int((Self.radius / 3).rounded()), radius = Int(Self.radius)
        let middle = (x: apart.width / 2, y: apart.height / 2)
        for (side, shift) in [(-40, step), (40, -step)] {
            let x = middle.x + side, y = middle.y + shift
            let top = apart[x, y - radius + 12], foot = apart[x, y + radius - 12]
            #expect(top.x > 0.98 && top.y > 0.96 && top.z > 0.9)
            #expect(foot.x > 0.98 && foot.y > 0.84 && foot.y < 0.9 && foot.z < 0.75)
            // It ends where the icon does, and nothing is around it.
            #expect(apart.light(x, y - radius - 8) == 0)
            #expect(apart.light(x, y + radius + 8) == 0)
        }
    }

    @Test("The plain halves stand exactly where the drawn ones take over")
    @MainActor
    func plainHalves() throws {
        let drawn = try draw(moment(halves: 1))
        let stage = CGSize(
            width: Self.size.width / Self.scale, height: Self.size.height / Self.scale
        )
        let renderer = ImageRenderer(
            content: ZStack { Color.black; EarthAsTheIcon() }
                .frame(width: stage.width, height: stage.height)
        )
        renderer.scale = Self.scale
        renderer.isOpaque = true
        let plain = try Pixels(#require(renderer.cgImage))
        #expect(plain.width == drawn.width && plain.height == drawn.height)

        var seen = 0, inside = 0
        for y in stride(from: 0, to: drawn.height, by: 3) {
            for x in stride(from: 0, to: drawn.width, by: 3) {
                if drawn.light(x, y) > 0.5 { inside += 1 }
                if abs(plain.light(x, y) - drawn.light(x, y)) > 0.03 { seen += 1 }
            }
        }
        // Along the rim a pixel may be a little more or less covered, and no more.
        #expect(inside > 10_000)
        #expect(Double(seen) < Double(inside) * 0.01, "\(seen) of \(inside)")
    }

    @Test("While the halves close night falls, and the upper left is the last to go")
    func dusk() throws {
        let night = try draw(moment()), evening = try draw(moment(halves: 0.04))
        let far = Int(Self.radius * 0.6), middle = (x: night.width / 2, y: night.height / 2)
        let last = evening[middle.x - far, middle.y - far]
        #expect(last.x > 0.5 && last.x > last.z * 1.3)
        #expect(abs(
            evening.light(around: middle.x + far, middle.y + far)
                - night.light(around: middle.x + far, middle.y + far)
        ) < 0.02)
    }

    @Test("A light is a warm point of a few points, from far and from close by")
    func lights() throws {
        let light = GlobeLight(x: 0, y: 0, z: 1, weight: 1, on: 1, apart: 2)
        for distance: Float in [6.6, 3] {
            let dark = try draw(moment(distance: distance))
            let lit = try draw(moment(distance: distance, lights: [light]))
            let middle = (x: lit.width / 2, y: lit.height / 2)
            let core = lit[middle.x, middle.y]
            #expect(core.x > 0.98 && core.y > 0.88 && core.z > 0.75)
            func isCore(_ x: Int) -> Bool { lit[middle.x + x, middle.y].z > 0.7 }
            let across = Double((-40...40).filter(isCore).count) / Self.scale
            #expect(across >= 2 && across <= 10, "\(across) points at \(distance)")
            // The glow reaches well past the core, and is over before long.
            #expect(lit.light(middle.x + 16, middle.y) > dark.light(middle.x + 16, middle.y))
            #expect(lit.light(middle.x + 90, middle.y) == dark.light(middle.x + 90, middle.y))
        }
    }
}

/// Which lights there are, and how they come on.
@Suite("The lights of the earth")
struct GlobeLightsTests {
    private func place(_ latitude: Double, _ longitude: Double) -> SIMD3<Float> {
        GlobePainter.place(latitude: latitude, longitude: longitude)
    }

    @Test("Photographs of one city are one light, and two cities are two")
    func merging() {
        // Lisbon and Paris.
        let lisbon = (0..<200).map { place(38.72 + Double($0 % 10) * 0.004, -9.14) }
        let paris = (0..<20).map { place(48.85, 2.35 + Double($0) * 0.002) }
        var lights = GlobeLights(lisbon + paris)
        #expect(lights.drawn.count == 2)
        #expect(lights.drawn.allSatisfy { $0.on == 0 })
        lights.showAll()
        #expect(lights.drawn.allSatisfy { $0.on == 1 })
        #expect(lights.drawn[0].weight == 1)
        // A tenth of the photographs, and still far more than a tenth of the glow.
        #expect(lights.drawn[1].weight > 0.5 && lights.drawn[1].weight < 0.7)
    }

    @Test("They come on in the order of the photographs, each over a moment")
    func order() {
        var lights = GlobeLights([place(38.72, -9.14), place(48.85, 2.35), place(35, 135.77)])
        let begins = lights.show(1, dt: 0.1)
        #expect(begins)
        #expect(lights.drawn[0].on > 0.3 && lights.drawn[0].on < 0.4)
        #expect(lights.drawn[1].on == 0)
        for _ in 0..<20 { _ = lights.show(1, dt: 0.1) }
        let goesOn = lights.show(1, dt: 0.1)
        #expect(!goesOn, "nothing changes any more")
        #expect(lights.drawn.map(\.on) == [1, 0, 0])
        for _ in 0..<20 { _ = lights.show(3, dt: 0.1) }
        #expect(lights.drawn.map(\.on) == [1, 1, 1])
        for _ in 0..<20 { _ = lights.show(0, dt: 0.1) }
        #expect(lights.drawn.map(\.on) == [0, 0, 0])
    }

    @Test("The heavier of two neighbours keeps its place")
    func neighbours() {
        // Lisbon ten times, and one photograph 80 kilometres up the coast.
        let lights = GlobeLights(
            Array(repeating: place(38.72, -9.14), count: 10) + [place(39.45, -9.2)]
        )
        #expect(lights.drawn.count == 2)
        #expect(lights.drawn[0].apart == 2)
        #expect(lights.drawn[1].apart > 0.011 && lights.drawn[1].apart < 0.015)
    }

    @Test("When more photographs come, what is lit stays lit")
    func more() {
        var lights = GlobeLights([place(38.72, -9.14)])
        lights.showAll()
        let more = GlobeLights([place(48.85, 2.35), place(38.72, -9.14)], after: lights)
        #expect(more.drawn.map(\.on) == [0, 1])
    }

    @Test("A library as large as the earth can hold is sorted in no time")
    func large() {
        let everywhere = (0..<3_600).map {
            place(-60 + Double($0 % 60) * 2, -180 + Double($0 / 60) * 6)
        }
        let clock = ContinuousClock()
        var lights = GlobeLights()
        let took = clock.measure { lights = GlobeLights(everywhere) }
        #expect(lights.drawn.count == 3_600)
        #expect(took < .seconds(4), "\(took), and this build is not optimised")
    }
}

/// What a turning earth costs.
@Suite("Frames of the earth")
@MainActor
struct GlobeFramesTests {
    private func drawn(
        still: Bool = false, for ticks: Int, withLightsAt lit: Int? = nil,
        prepare: (UIView) -> Void = { _ in }
    ) async throws -> Int {
        let model = GlobeModel()
        model.globeAlpha = 1
        model.still = still
        let renderer = GlobeRenderer(model: model)
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 200, height: 300))
        view.isPaused = true
        renderer.attach(to: view)
        let page = UIView(frame: view.frame)
        page.addSubview(view)
        let window = UIWindow(windowScene: try #require(PageSnapshot.scene))
        window.frame = page.frame
        window.addSubview(page)
        window.isHidden = false
        defer { window.isHidden = true }
        prepare(page)
        for _ in 0..<200 where view.device == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(view.device != nil)
        for tick in 0..<ticks {
            if tick == lit {
                #expect(!model.isLit)
                var sorted = GlobeLights([GlobePainter.place(latitude: 38.7, longitude: -9.1)])
                sorted.showAll()
                model.show(LibrarySurvey(), sorted: sorted)
            }
            renderer.draw(in: view)
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.isLit == (lit != nil))
        return renderer.framesDrawn
    }

    @Test("An earth that stands still is drawn once, and one that turns every time")
    func frames() async throws {
        #expect(try await drawn(still: true, for: 10) == 1)
        #expect(try await drawn(for: 10) >= 8)
    }

    @Test("A page nobody sees has its first picture and spends nothing after it")
    func unseen() async throws {
        #expect(try await drawn(for: 10) { $0.isHidden = true } == 1)
        #expect(try await drawn(for: 10) { $0.frame.origin.y = 300 } == 1)
        #expect(try await drawn(for: 10) { $0.frame.origin.y = 299 } >= 8, "a sliver of it shows")
    }

    @Test("Behind a photograph it has its lights as soon as they are known, and spends nothing after it")
    func behind() async throws {
        #expect(try await drawn(for: 10, withLightsAt: 5) { $0.isHidden = true } == 2)
        #expect(try await drawn(for: 10, withLightsAt: 0) { $0.isHidden = true } == 1)
    }
}
