import Foundation
import Testing
@testable import ReplayCore

/// Whoever has four legs or wings stays whole in the picture. The finder of animals knows
/// cats and dogs only, so of all others it is known what stands in front.
@Suite struct InFrontTests {
    private let shape = 0.75

    /// A picture as wide as a camera makes them, looked at from .2 to .35.
    private func wide(
        _ inFront: [NormalizedRect]?, looked: ClosedRange<Double> = 0.2...0.35,
        faces: [NormalizedRect] = [], people: [NormalizedRect] = [], animals: [NormalizedRect] = []
    ) -> TemplateFrame {
        .made(
            4.0 / 3, across: looked, down: 0.2...0.9,
            faces: faces, people: people, animals: animals, inFront: inFront
        )
    }

    private func seen(_ frame: TemplateFrame, _ shape: Double) -> NormalizedRect? {
        CropWindow.solve(frame, aspect: shape, keeping: 0.8)?.rect
    }

    @Test("A horse is not cut in half")
    func horse() throws {
        let horse = box(0.05, 0.2, 0.75, 0.7)
        // Its head is on the left. Nobody asked: the page cuts through its back.
        let looked = 0.03...0.2
        #expect(seen(wide(nil, looked: looked), shape) != nil)
        #expect(seen(wide([horse], looked: looked), shape) == nil)
        // A page with room for it shows it, but for an eighth of its tail.
        let after = try #require(seen(wide([horse], looked: looked), 0.95))
        #expect(after.x <= 0.06)
        #expect(after.x + after.width >= 0.8 - 0.13 * 0.75 - 1e-9)
    }

    @Test("Nothing goes where people look, on either side")
    func head() throws {
        for (horse, looked) in [(box(0.05, 0.2, 0.7, 0.7), 0.03...0.2),
                                (box(0.25, 0.2, 0.7, 0.7), 0.8...0.97)] {
            for shape in [0.9, 0.95, 1, 1.1] {
                guard let rect = seen(wide([horse], looked: looked), shape) else { continue }
                if looked.lowerBound < 0.5 {
                    #expect(rect.x <= horse.x + 0.01)
                } else {
                    #expect(rect.x + rect.width >= horse.x + horse.width - 0.01)
                }
            }
            #expect(seen(wide([horse], looked: looked), 1.1) != nil)
        }
    }

    @Test("Of a flock only the near ones count, and a row of them is a view")
    func flock() {
        let near = box(0.2, 0.3, 0.3, 0.5)
        let far = [box(0.02, 0.2, 0.12, 0.12), box(0.75, 0.2, 0.12, 0.12), box(0.88, 0.2, 0.1, 0.12)]
        #expect(CropWindow.animalsInFront(in: PhotoFraming(inFront: [near] + far)) == [near])
        #expect(seen(wide([near] + far), shape) == seen(wide([near]), shape))
        #expect(seen(wide([box(0.15, 0.4, 0.83, 0.38)]), shape) == seen(wide(nil), shape))
    }

    @Test("Somebody in front is no animal, and a dog that was found is enough")
    func others() {
        let thing = box(0.05, 0.2, 0.7, 0.7), inside = box(0.3, 0.3, 0.1, 0.15)
        for framing in [
            PhotoFraming(faces: [inside], inFront: [thing]),
            PhotoFraming(people: [inside], inFront: [thing]),
            PhotoFraming(animals: [inside], inFront: [thing]), PhotoFraming(),
        ] { #expect(CropWindow.animalsInFront(in: framing).isEmpty) }
        #expect(CropWindow.animalsInFront(in: PhotoFraming(inFront: [thing])) == [thing])
    }

    @Test("It is asked once, and only where the scan saw an animal nobody found")
    func asked() {
        let lamb = [SceneLabel("grass", confidence: 0.9), SceneLabel("animal", confidence: 0.21)]
        #expect(PhotoFraming().shouldAskWhatIsInFront(lamb))
        #expect(!PhotoFraming(inFront: []).shouldAskWhatIsInFront(lamb))
        #expect(!PhotoFraming(animals: [box(0, 0, 0.5, 0.5)]).shouldAskWhatIsInFront(lamb))
        #expect(!PhotoFraming().shouldAskWhatIsInFront([SceneLabel("animal", confidence: 0.19)]))
        #expect(!PhotoFraming().shouldAskWhatIsInFront([]))
    }

    @Test("What an earlier version measured opens, and says that nobody has asked")
    func saved() throws {
        let old = try JSONEncoder().encode(PhotoFraming(animals: [box(0, 0, 0.5, 0.5)]))
        #expect(!String(decoding: old, as: UTF8.self).contains("inFront"))
        #expect(try JSONDecoder().decode(PhotoFraming.self, from: old).inFront == nil)
        let new = PhotoFraming(inFront: [box(0.1, 0.1, 0.5, 0.5)])
        #expect(try JSONDecoder().decode(PhotoFraming.self, from: JSONEncoder().encode(new)) == new)
    }

    @Test("A small tile holds the horse, and shows somebody")
    func tile() {
        let horse = box(0.6, 0.2, 0.35, 0.7)
        let frame = wide([horse])
        let tile = TileWindow(of: frame, aspect: shape)
        #expect(tile.rect.x <= 0.61 && tile.rect.x + tile.rect.width >= 0.9)
        #expect(tile.showsSomebody(of: frame))
        #expect(!TileWindow(of: wide(nil), aspect: shape).showsSomebody(of: wide(nil)))
    }

    @Test("Between bands no edge goes through what people look at")
    func edges() throws {
        // Looked at almost from edge to edge: a page this narrow costs somebody.
        let friends = TemplateFrame.made(0.75, across: 0.02...0.98)
        for shape in [0.6, 0.62] {
            #expect(CropWindow.solve(friends, aspect: shape, keeping: 0.8) == nil)
        }
        let clip = TemplateFrame.made(0.75, across: 0.02...0.98, isVideo: true)
        #expect(CropWindow.solve(clip, aspect: 0.6, keeping: 0.8) != nil, "a clip stays as it was")
        // A page that fills the glass of an iPhone goes on as before.
        #expect(CropWindow.solve(friends, aspect: 0.5, keeping: 0.5) != nil)
        // Where nobody looks at the sides they may go.
        let one = TemplateFrame.made(0.75, across: 0.3...0.6)
        #expect(CropWindow.solve(one, aspect: 0.6, keeping: 0.8) != nil)
    }
}
