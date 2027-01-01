import Foundation
import Testing
@testable import ReplayCore

/// A print that was scanned with the white paper around it: the picture inside is the picture.
@Suite("A scanned print is shown without its paper")
struct PrintRimTests {
    private static let rim = 0.03
    /// Three in a hundred of the width, and as many pixels at the top and the foot.
    private static func inside(_ aspect: Double) -> NormalizedRect {
        box(rim, rim * aspect, 1 - 2 * rim, 1 - 2 * rim * aspect)
    }

    /// Where a part of the picture inside lies in the whole scan.
    private static func out(_ part: NormalizedRect, _ inside: NormalizedRect) -> NormalizedRect {
        box(inside.x + part.x * inside.width, inside.y + part.y * inside.height,
            part.width * inside.width, part.height * inside.height)
    }

    /// The same photograph twice: scanned with its paper, and without.
    private static func scan(
        _ aspect: Double, face: NormalizedRect, isFull: Bool = false
    ) -> (paper: TemplateFrame, bare: TemplateFrame) {
        let inside = inside(aspect), mean = [0.1, 0.2, 0.3]
        let cells = [UInt8](repeating: 60, count: PhotoFraming.lightColumns * PhotoFraming.lightRows)
        // What draws the eye lies everywhere, or nobody knows of anything.
        let pull = isFull ? [UInt8](repeating: 255, count: PhotoFraming.bins) : []
        let paper = TemplateFrame(
            aspect: aspect, faces: [out(face, inside)], meanLinearRGB: [0.3, 0.3, 0.3],
            framing: PhotoFraming(
                faces: [out(face, inside)], attentionColumns: pull, attentionRows: pull,
                objectColumns: pull, objectRows: pull, light: cells,
                inside: .init(rect: inside, meanLinearRGB: mean)
            ), pixelWidth: 3000, looks: 0.5
        )
        let bare = TemplateFrame(
            aspect: aspect * inside.width / inside.height, faces: [face], meanLinearRGB: mean,
            framing: PhotoFraming(
                faces: [face], attentionColumns: pull, attentionRows: pull, objectColumns: pull,
                objectRows: pull, light: cells
            ),
            pixelWidth: Int(3000 * inside.width), looks: 0.5
        )
        return (paper, bare)
    }

    private func pages(_ frames: [TemplateFrame], on page: PageSize) -> [PlannedPage] {
        let ids = frames.indices.map { "p\($0)" }
        let assets = Dictionary(uniqueKeysWithValues: zip(ids, frames).map { id, frame in
            (id, AssetRecord(
                stableID: id, creationDate: Date(timeIntervalSince1970: 0), mediaType: .photo,
                pixelWidth: Int(1000 * frame.aspect), pixelHeight: 1000
            ))
        })
        let post = PostSpec(
            id: "p", archetype: .montage, orderedAssetIDs: ids, cropRects: [:], videoTrims: [:],
            headline: "h", subhead: "s", trackID: "t", seed: 1,
            provenance: PostProvenance(lens: .day, clusterID: "c", candidateID: "x"),
            cohesionScore: 1
        )
        let known = Dictionary(uniqueKeysWithValues: zip(ids, frames))
        return FeedPagePlanner.pages(of: post, on: page, assetsByID: assets) { known[$0] }
    }

    private func near(_ a: NormalizedRect, _ b: NormalizedRect) -> Bool {
        abs(a.x - b.x) < 1e-6 && abs(a.y - b.y) < 1e-6 && abs(a.width - b.width) < 1e-6
            && abs(a.height - b.height) < 1e-6
    }

    private func holds(_ outer: NormalizedRect, _ part: NormalizedRect) -> Bool {
        part.x >= outer.x - 1e-9 && part.y >= outer.y - 1e-9
            && part.x + part.width <= outer.x + outer.width + 1e-9
            && part.y + part.height <= outer.y + outer.height + 1e-9
    }

    /// Alone and whole, two in a stack, and cropped for a tall page.
    @Test("No page shows the paper, and every page is the one of the bare picture", arguments: [
        [4.0 / 3], [4.0 / 3, 4.0 / 3], [0.75], [0.75, 0.75, 0.75],
    ])
    func noPaperOnAPage(aspects: [Double]) {
        let face = box(0.3, 0.2, 0.15, 0.2)
        let scans = aspects.map { Self.scan($0, face: face) }
        for phone in phones {
            let drawn = pages(scans.map(\.paper), on: phone), bare = pages(scans.map(\.bare), on: phone)
            #expect(drawn.map(\.assetIDs) == bare.map(\.assetIDs))
            if aspects == [0.75] { #expect(drawn[0].composition.crops[0].width < 0.85, "a tall page cuts it") }
            if aspects.count == 2 { #expect(drawn.count == 1, "they share a page") }
            for (page, other) in zip(drawn, bare) {
                #expect(page.mount == other.mount && page.shade == other.shade)
                for (index, id) in page.assetIDs.enumerated() {
                    let aspect = aspects[Int(id.dropFirst())!], inside = Self.inside(aspect)
                    let crop = page.composition.crops[index]
                    #expect(holds(inside, crop), "\(page.composition.name) shows paper")
                    #expect(holds(crop, Self.out(face, inside)), "\(page.composition.name) cuts a face")
                    #expect(near(crop, Self.out(other.composition.crops[index], inside)))
                    #expect(near(page.composition.rects[index], other.composition.rects[index]))
                }
            }
        }
    }

    @Test("Which take a post shows is asked as before the paper was known")
    func takes() {
        for aspect in shapes {
            let scan = Self.scan(aspect, face: box(0.4, 0.3, 0.2, 0.2), isFull: true).paper
            var old = scan
            old.framing?.inside = nil
            #expect(PageComposer.fillsThePhone(scan, on: .reference)
                == PageComposer.fillsThePhone(old, on: .reference))
            #expect(PageComposer.largestFace(of: scan, on: .reference)
                == PageComposer.largestFace(of: old, on: .reference))
        }
    }

    @Test("A tile on the wall of loved posts shows none either")
    func tiles() {
        for aspect in shapes {
            let scan = Self.scan(aspect, face: box(0.7, 0.3, 0.2, 0.2))
            let tile = TileWindow(of: scan.paper, aspect: 0.75), bare = TileWindow(of: scan.bare, aspect: 0.75)
            #expect(holds(Self.inside(aspect), tile.rect))
            #expect(near(tile.rect, Self.out(bare.rect, Self.inside(aspect))))
            #expect(tile.keepsEverybody == bare.keepsEverybody)
        }
    }

    @Test("A panorama in its paper stands still: both its ends are paper")
    func panorama() {
        let scan = Self.scan(3, face: box(0.45, 0.4, 0.05, 0.15), isFull: true)
        var wide = scan.paper
        wide.pixelWidth = 9000
        let page = pages([wide], on: .reference)[0]
        let picture = page.pictures(on: .reference)[0]
        #expect(picture.tall == nil && holds(Self.inside(3), picture.crop))
        // The same without paper glides, so the two could have differed.
        wide.framing?.inside = nil
        #expect(pages([wide], on: .reference)[0].composition.strip != nil)
    }

    @Test("Without the measurement, and of a clip, nothing changes")
    func nothingElse() {
        for aspect in shapes {
            var frame = Self.scan(aspect, face: box(0.3, 0.2, 0.15, 0.2)).paper
            frame.framing?.inside = nil
            let page = pages([frame], on: .reference)[0]
            #expect(page.composition == PageComposer.compose([frame], shape: .full))
            #expect(page.mount == .derived(from: [[0.3, 0.3, 0.3]]))
            frame.isVideo = true
            let clip = pages([frame], on: .reference)[0]
            frame.framing?.inside = .init(rect: Self.inside(aspect), meanLinearRGB: [1, 0, 0])
            #expect(pages([frame], on: .reference)[0] == clip)
        }
    }

    @Test("A framing of an earlier version reads as before: nobody has looked")
    func coding() throws {
        var framing = PhotoFraming(faces: [box(0.1, 0.1, 0.2, 0.2)], light: [1, 2])
        let old = try JSONEncoder().encode(framing)
        #expect(!String(decoding: old, as: UTF8.self).contains("inside"))
        #expect(try JSONDecoder().decode(PhotoFraming.self, from: old) == framing)
        framing.inside = .init(rect: Self.inside(1.5), meanLinearRGB: [0.1, 0.2, 0.3])
        #expect(try JSONDecoder().decode(PhotoFraming.self, from: JSONEncoder().encode(framing)) == framing)
    }
}
