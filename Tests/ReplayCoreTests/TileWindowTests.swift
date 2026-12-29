import Testing
@testable import ReplayCore

/// A small tile is always filled, and nobody on it is cut in half.
@Suite struct TileWindowTests {
    private let threeByFour = 0.75

    private func wide(faces: [NormalizedRect] = [], animals: [NormalizedRect] = []) -> TemplateFrame {
        TemplateFrame(aspect: 1.5, framing: PhotoFraming(faces: faces, animals: animals))
    }

    private func face(at x: Double, width: Double = 0.1) -> NormalizedRect {
        NormalizedRect(x: x, y: 0.4, width: width, height: 0.2)
    }

    private func cuts(_ box: NormalizedRect, _ window: NormalizedRect) -> Bool {
        let left = max(box.x, window.x), right = min(box.x + box.width, window.x + window.width)
        return right > left && right - left < box.width - 1e-9
    }

    @Test func thePageRuleDecidesWhereverItCan() throws {
        let frame = wide(faces: [face(at: 0.75)])
        let window = TileWindow(of: frame, aspect: threeByFour)
        let page = try #require(CropWindow.solve(frame, aspect: threeByFour, keeping: 0))
        #expect(window.rect == page.rect)
        #expect(window.keepsEverybody)
    }

    /// A tile shows the still of a clip. Where somebody walks later is no reason to leave
    /// them out of it.
    @Test func aTileOfAClipAsksWhoIsOnItsStill() {
        for walk in [[0.05, 0.2, 0.45, 0.7], [0.8, 0.6, 0.4, 0.2], [0.02, 0.3, 0.45, 0.6], [0.05, 0.5, 0.6, 0.7]] {
            let people = walk.map { NormalizedRect(x: $0, y: 0.3, width: 0.12, height: 0.6) }
            func tile(_ later: [NormalizedRect]?) -> TileWindow {
                TileWindow(of: TemplateFrame(
                    aspect: 16.0 / 9,
                    framing: PhotoFraming(people: [people[0]], peopleInFilm: later), isVideo: true
                ), aspect: threeByFour)
            }
            let window = tile(Array(people.dropFirst()))
            #expect(window == tile(nil))
            #expect(window.keepsEverybody)
            let kept = min(people[0].x + 0.12, window.rect.x + window.rect.width) - max(people[0].x, window.rect.x)
            #expect(kept > 0.8 * 0.12)
        }
    }

    @Test func theWindowHasTheShapeOfTheTile() {
        for aspect in [0.4, 0.56, 0.75, 1.0, 1.5, 3.0] {
            let rect = TileWindow(of: TemplateFrame(aspect: aspect), aspect: threeByFour).rect
            #expect(abs(rect.width * aspect / rect.height - threeByFour) < 1e-9)
            #expect(rect.x >= 0 && rect.y >= 0)
            #expect(rect.x + rect.width <= 1 + 1e-9 && rect.y + rect.height <= 1 + 1e-9)
        }
    }

    @Test func aRowTooLongForTheTileLosesWholePeopleAndNeverHalfOfOne() {
        let row = stride(from: 0.02, to: 0.95, by: 0.16).map { face(at: $0) }
        let window = TileWindow(of: wide(faces: row), aspect: threeByFour)
        #expect(!window.keepsEverybody)
        #expect(!row.contains { cuts($0, window.rect) })
        #expect(row.contains { $0.x >= window.rect.x && $0.x + $0.width <= window.rect.x + window.rect.width })
    }

    @Test func somebodyWiderThanTheTileStandsInItsMiddle() {
        let dog = NormalizedRect(x: 0.3, y: 0.1, width: 0.7, height: 0.8)
        let window = TileWindow(of: wide(animals: [dog]), aspect: threeByFour)
        #expect(!window.keepsEverybody)
        #expect(abs(window.rect.x + window.rect.width / 2 - 0.65) < 0.01)
    }

    /// Posts that nobody has opened yet have not been measured.
    @Test func withoutMeasurementsTheFacesTheScanFoundAreEnough() {
        let window = TileWindow(
            of: TemplateFrame(aspect: 1.5, faces: [face(at: 0.8)]), aspect: threeByFour
        )
        #expect(window.keepsEverybody)
        #expect(window.rect.x + window.rect.width >= 0.9)
    }

    @Test func somebodyFarAwayOrOutsideTheTileIsNobodyOnIt() {
        func shows(_ frame: TemplateFrame) -> Bool {
            TileWindow(of: frame, aspect: threeByFour).showsSomebody(of: frame)
        }
        #expect(shows(wide(faces: [face(at: 0.7)])))
        #expect(shows(wide(animals: [face(at: 0.1, width: 0.3)])))
        #expect(!shows(wide(faces: [face(at: 0.7, width: 0.04)])))
        #expect(!shows(wide()))
        // The two are too far apart for one tile, and the larger one has it.
        let two = wide(faces: [face(at: 0, width: 0.06), face(at: 0.7, width: 0.25)])
        let tile = TileWindow(of: two, aspect: threeByFour)
        #expect(tile.showsSomebody(of: two))
        #expect(!tile.showsSomebody(of: wide(faces: [face(at: 0, width: 0.06)])))
    }

    @Test func aPictureNobodyKnowsAnythingAboutIsCutAroundItsMiddle() {
        let window = TileWindow(of: TemplateFrame(aspect: 1.5), aspect: threeByFour)
        #expect(abs(window.rect.x - 0.25) < 0.01)
    }
}
