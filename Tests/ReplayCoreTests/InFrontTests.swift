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

    /// A clip shows them as it shows a dog: they widen the window that holds everybody and
    /// never narrow the page to the people alone.
    @Test("A horse in a wide clip does not shrink it to a strip", arguments: phones)
    func clip(phone: PageSize) throws {
        for (aspect, horse, person) in [
            (16.0 / 9, box(0.05, 0.1, 0.6, 0.85), box(0.8, 0.2, 0.12, 0.7)),
            (4.0 / 3, box(0.05, 0.1, 0.7, 0.85), box(0.85, 0.2, 0.12, 0.7)),
        ] {
            func seen(
                _ people: [NormalizedRect], inFront: [NormalizedRect]? = nil, dogs: [NormalizedRect] = []
            ) throws -> PageComposition {
                try #require(PageComposer.compose([.made(
                    aspect, across: 0.05...0.9, people: people, inFilm: people,
                    animals: dogs, inFront: inFront, isVideo: true
                )], shape: .full, on: phone))
            }
            let page = try seen([person], inFront: [horse])
            #expect(page == (try seen([person], dogs: [horse])))
            #expect(try page.rects[0].width > 0.99 && page.fill >= seen([person]).fill - 1e-9)
            // Two people at the two sides of it: whoever stands beyond them is held as well.
            let two = [box(0.3, 0.2, 0.1, 0.7), person]
            let both = try seen(two, inFront: [box(0.05, 0.3, 0.2, 0.6)]).crops[0]
            #expect(both.x <= 0.05 && both.x + both.width >= person.x + person.width - 1e-9)
        }
    }

    @Test("An animal far from somebody in a wide clip does not drop out of it", arguments: phones)
    func apart(phone: PageSize) throws {
        let person = box(0.86, 0.2, 0.12, 0.7)
        for (aspect, animal, least) in [
            (16.0 / 9, box(0.3, 0.3, 0.25, 0.6), 0.8), (16.0 / 9, box(0.25, 0.2, 0.35, 0.7), 0.8),
            (4.0 / 3, box(0.2, 0.2, 0.4, 0.7), 0.8),
        ] {
            func page(_ inFront: [NormalizedRect]?, _ dogs: [NormalizedRect] = []) throws -> PageComposition {
                try #require(PageComposer.compose([.made(
                    aspect, across: 0.25...0.95, people: [person], inFilm: [person],
                    animals: dogs, inFront: inFront, isVideo: true
                )], shape: .full, on: phone))
            }
            for page in [try page([animal]), try page(nil, [animal])] {
                let shown = page.crops[0]
                let left = max(0, animal.x + animal.width - max(animal.x, shown.x)) / animal.width
                #expect(left >= least, "\(aspect) \(animal.x) \(page.name)")
                #expect(shown.x <= person.x && shown.x + shown.width >= person.x + person.width - 0.03)
            }
        }
    }

    @Test("The picture that is sent leaves a horse its head, as the page does")
    func sent() throws {
        // Its head is at the top. An eighth of an animal may go, as on the page.
        let horse = box(0.2, 0.01, 0.6, 0.5)
        func top(_ inFront: [NormalizedRect]?) throws -> Double {
            try #require(CropWindow.lower(
                .made(0.75, across: 0.3...0.7, down: 0.2...0.8, inFront: inFront),
                in: .full, to: 0.8
            ).first).rect.y
        }
        #expect(try top(nil) > 0.09)
        #expect(try top([horse]) <= 0.01 + 0.13 * 0.5 + 1e-9)
    }

    @Test("Between bands no edge goes through what people look at")
    func edges() throws {
        func seen(_ frame: TemplateFrame, _ shape: Double) -> CropWindow.Solved? {
            CropWindow.solve(frame, aspect: shape, keeping: 0.8, betweenBands: true)
        }
        // Looked at almost from edge to edge: a page this narrow costs somebody.
        let friends = TemplateFrame.made(0.75, across: 0.02...0.98)
        for shape in [0.6, 0.62] { #expect(seen(friends, shape) == nil) }
        let clip = TemplateFrame.made(0.75, across: 0.02...0.98, isVideo: true)
        #expect(seen(clip, 0.6) != nil, "a clip stays as it was")
        // A page that fills the glass of an iPhone goes on as before.
        #expect(CropWindow.solve(friends, aspect: 0.5, keeping: 0.5, betweenBands: true) != nil)
        // Where nobody looks at the sides they may go.
        #expect(seen(.made(0.75, across: 0.3...0.6), 0.6) != nil)
    }

    @Test("Two pictures that fill the phone together go on filling it", arguments: phones)
    func rows(phone: PageSize) throws {
        func page(_ aspect: Double) throws -> PageComposition {
            let one = TemplateFrame.made(aspect, across: 0.02...0.98)
            return try #require(PageComposer.compose([one, one], shape: .full, on: phone))
        }
        // Each gives up a sixth of its width.
        let filled = try page(2 * phone.aspect * 1.2)
        #expect(filled.name == "rows" && filled.fill > 0.99)
        // Too wide for that, they stand between bands and keep their sides.
        let between = try page(2 * phone.aspect * 1.6)
        #expect(between.fill < 0.9 && between.crops.allSatisfy { $0.width > 0.85 })
    }

    @Test("A small tile has no bands: it is cut as it was")
    func tileWithoutBands() {
        // What people look at reaches from side to side, and nobody was found.
        let frame = TemplateFrame.made(4.0 / 3, across: 0.02...0.98)
        #expect(TileWindow(of: frame, aspect: shape).keepsEverybody)
    }
}
