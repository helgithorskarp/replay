import Foundation
import Testing
@testable import ReplayCore

/// A photograph alone on its page starts a little larger and comes to rest.
@Suite("A photograph settles")
struct StillMotionTests {
    private static func columns(at place: Double) -> [UInt8] {
        (0..<PhotoFraming.bins).map {
            UInt8(255 * exp(-pow(((Double($0) + 0.5) / 32 - place) * 6, 2)))
        }
    }

    private static func frame(
        _ aspect: Double, faces: [NormalizedRect] = [], people: [NormalizedRect] = [],
        animals: [NormalizedRect] = [], words: [NormalizedRect] = [],
        looked: (x: Double, y: Double) = (0.5, 0.5), isVideo: Bool = false
    ) -> TemplateFrame {
        TemplateFrame(
            aspect: aspect, framing: PhotoFraming(
                faces: faces, people: people, animals: animals, inFront: [], words: words,
                attentionColumns: columns(at: looked.x), attentionRows: columns(at: looked.y),
                objectColumns: columns(at: looked.x), objectRows: columns(at: looked.y)
            ), isVideo: isVideo, pixelWidth: 4_032
        )
    }

    /// What is seen of the photograph at the start: the window it rests in, smaller.
    private static func seen(
        _ motion: StillMotion, in shown: NormalizedRect
    ) -> NormalizedRect {
        let start = motion.stands[0]
        func part(_ from: Double, _ length: Double, _ slide: Double) -> (Double, Double) {
            ((from - 0.5 - slide) / start.scale + 0.5, length / start.scale)
        }
        let x = part(shown.x, shown.width, start.x), y = part(shown.y, shown.height, start.y)
        return NormalizedRect(x: x.0, y: y.0, width: x.1, height: y.1)
    }

    @Test("It ends exactly where the page was composed, after some seconds")
    func rests() throws {
        let motion = try #require(StillMotion.settling(Self.frame(1.5), in: .full))
        #expect(motion.stands.last == .atRest)
        #expect(motion.stands[0].scale == 1.05)
        #expect((5...9).contains(motion.seconds))
    }

    @Test("Never an edge, wherever people look", arguments: [0.05, 0.3, 0.5, 0.81, 0.97])
    func covers(place: Double) throws {
        for shown in [NormalizedRect.full, NormalizedRect(x: 0.2, y: 0, width: 0.6, height: 1)] {
            let frame = Self.frame(1.5, looked: (place, 1 - place))
            let motion = try #require(StillMotion.settling(frame, in: shown))
            let seen = Self.seen(motion, in: shown)
            #expect(seen.x >= shown.x - 1e-9 && seen.y >= shown.y - 1e-9)
            #expect(seen.x + seen.width <= shown.x + shown.width + 1e-9)
            #expect(seen.y + seen.height <= shown.y + shown.height + 1e-9)
        }
    }

    @Test("Around the people, else the animals, else where people look")
    func around() throws {
        func place(_ frame: TemplateFrame) throws -> Double {
            let start = try #require(StillMotion.settling(frame, in: .full)).stands[0]
            return start.x / (1 - start.scale) + 0.5
        }
        let left = NormalizedRect(x: 0.2, y: 0.3, width: 0.2, height: 0.4)
        let right = NormalizedRect(x: 0.6, y: 0.3, width: 0.2, height: 0.4)
        #expect(abs(try place(Self.frame(1.5, people: [left], animals: [right])) - 0.3) < 1e-9)
        #expect(abs(try place(Self.frame(1.5, animals: [right])) - 0.7) < 1e-9)
        #expect(abs(try place(Self.frame(1.5, looked: (0.75, 0.5))) - 0.75) < 0.04)
    }

    /// Whatever a crop may not lose is seen from the beginning, with its air.
    @Test("What a crop has to keep is never outside, wherever it stands")
    func keeps() {
        var moved = 0
        for step in 0...20 {
            let x = Double(step) * 0.04
            let person = NormalizedRect(x: x, y: 0.25, width: 0.2, height: 0.6)
            let face = NormalizedRect(x: x + 0.06, y: 0.27, width: 0.08, height: 0.14)
            for shown in [NormalizedRect.full, NormalizedRect(x: 0.02, y: 0, width: 0.96, height: 1)] {
                guard let motion = StillMotion.settling(
                    Self.frame(1.4, faces: [face], people: [person]), in: shown
                ) else { continue }
                moved += 1
                let seen = Self.seen(motion, in: shown)
                // Hair and chin belong to a face; `CropWindow` gives it a fifth on each side.
                #expect(seen.x <= max(shown.x, face.x - 0.2 * face.width) + 0.002)
                #expect(seen.x + seen.width
                    >= min(shown.x + shown.width, face.x + 1.2 * face.width) - 0.002)
                #expect(motion.stands[0].scale >= 1.02)
            }
        }
        #expect(moved > 10)
    }

    @Test("A group from edge to edge, a sign at the edge, a clip and a picture nobody measured stand still")
    func stands() {
        let group = [0.0, 0.25, 0.5, 0.8].map { NormalizedRect(x: $0, y: 0.2, width: 0.2, height: 0.7) }
        let faces = group.map { NormalizedRect(x: $0.x + 0.005, y: 0.2, width: 0.19, height: 0.2) }
        #expect(StillMotion.settling(Self.frame(1.5, faces: faces, people: group), in: .full) == nil)
        let sign = NormalizedRect(x: 0.003, y: 0.5, width: 0.4, height: 0.06)
        #expect(StillMotion.settling(Self.frame(1.5, words: [sign]), in: .full) == nil)
        #expect(StillMotion.settling(Self.frame(1.5, isVideo: true), in: .full) == nil)
        #expect(StillMotion.settling(TemplateFrame(aspect: 1.5), in: .full) == nil)
    }
}
