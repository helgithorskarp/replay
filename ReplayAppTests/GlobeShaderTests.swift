import Metal
import Testing
@testable import Replay

/// The globe's shaders are compiled on the phone, so nothing else would notice
/// a typo in them until somebody was looking at an empty loading screen.
@Suite("Globe shaders")
struct GlobeShaderTests {
    @Test("The source compiles and holds every function the renderer asks for")
    func compiles() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let library = try device.makeLibrary(source: GlobeShader.source, options: nil)
        for name in [
            "globe_body_vertex", "globe_body_fragment",
            "globe_point_vertex", "globe_point_fragment",
            "globe_glow_vertex", "globe_glow_fragment"
        ] {
            #expect(library.makeFunction(name: name) != nil, "\(name) is missing")
        }
    }
}
