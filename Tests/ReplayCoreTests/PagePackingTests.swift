import Foundation
import Testing
@testable import ReplayCore

/// Which pictures of a post share a page.
@Suite("Which pictures share a page")
struct PagePackingTests {
    private func frames(_ aspects: [Double], video: Set<Int> = []) -> [FrameGeometry] {
        aspects.indices.map { FrameGeometry(aspect: aspects[$0], isVideo: video.contains($0)) }
    }

    /// The plan with every page priced as it would be drawn. Nobody looked at
    /// these pictures unless `subject` says how wide theirs is.
    private func plan(
        _ frames: [FrameGeometry?], subject: Double? = nil,
        layout: PostLayout = .carousel, archetype: PostArchetype = .montage,
        on page: PageSize = .reference, opensOnAPicture: Bool = true
    ) -> [PagePacker.Page] {
        PagePacker.plan(
            frames, layout: layout, archetype: archetype, on: page,
            opensOnAPicture: opensOnAPicture
        ) { range, shape in
            let known = frames[range].compactMap { $0 }
            guard known.count == range.count else { return nil }
            return PageComposer.compose(known.map { frame in
                subject.map {
                    .made(frame.aspect, across: (0.5 - $0 / 2)...(0.5 + $0 / 2), isVideo: frame.isVideo)
                } ?? TemplateFrame(aspect: frame.aspect, isVideo: frame.isVideo)
            }, shape: shape, on: page)?.fill
        }
    }

    /// Every picture once and in its place, whatever the pages are.
    private func checkOrder(_ pages: [PagePacker.Page], _ count: Int) {
        #expect(pages.flatMap { Array($0.frames) } == Array(0..<count))
        #expect(pages.allSatisfy { $0.frames.count == $0.shape.count })
    }

    @Test("Wide pictures share a page, where each is as large as alone", arguments: phones)
    func widePictures(phone: PageSize) {
        for subject in [nil, 0.5, 1.0] as [Double?] {
            let three = plan(frames([1.5, 1.5, 1.5]), subject: subject, on: phone)
            checkOrder(three, 3)
            let two = plan(frames([1.5, 1.5]), subject: subject, on: phone)
            checkOrder(two, 2)
            // The shortest phone has no height for three, and two of them fill it or
            // their edges would run through its words.
            if phone.height > 2 * phone.width {
                #expect(three.count == 1 && two.count == 1)
            } else if subject == 0.5 {
                #expect(three.count == 2 && two.count == 1)
            }
        }
    }

    @Test("Portraits stand alone or three to a page, never two or four")
    func portraits() {
        for count in 1...12 {
            for subject in [nil, 0.3] as [Double?] {
                let pages = plan(frames(Array(repeating: 0.75, count: count)), subject: subject)
                checkOrder(pages, count)
                #expect(pages.allSatisfy { $0.shape == .full || $0.shape == .lead })
            }
        }
    }

    @Test("A post opens on one picture or on full-width rows")
    func opening() {
        for count in 3...12 {
            let portraits = frames(Array(repeating: 0.75, count: count))
            #expect(plan(portraits)[0].shape == .full)
            #expect(plan(portraits, opensOnAPicture: false)[0].shape == .lead)
        }
        #expect(plan(frames(Array(repeating: 1.5, count: 6)))[0].shape == .stack)
    }

    @Test("A shape takes only pictures it can hold")
    func shapes() {
        func admits(_ shape: PageShape, _ aspects: [Double], on page: PageSize = .reference) -> Bool {
            shape.admits(frames(aspects), on: page)
        }
        #expect(admits(.lead, [0.75, 0.56, 1]))
        // Half a page is too little for a wide picture, wherever it stands.
        for wide in 0..<3 {
            #expect(!admits(.lead, (0..<3).map { $0 == wide ? 1.5 : 0.75 }))
        }
        #expect(admits(.stack, [1.5, 1.5, 1.5]) && !admits(.stack, [1.5, 1.5]))
        #expect(!admits(.stack, [0.75, 0.75, 0.75]) && !admits(.band, [0.75, 0.75]))
        #expect(admits(.band, [1, 1]) && admits(.band, [0.75, 1.5]))
        #expect(admits(.band, [1.5, 3.5]))
        // The same pictures are too high for a shorter phone.
        #expect(!admits(.stack, [1.5, 1.5, 1.5], on: PageSize(width: 375, height: 667)))
    }

    @Test("A clip has a page of its own, in any company", arguments: phones)
    func clips(phone: PageSize) {
        let posts: [[Double]] = [
            Array(repeating: 16.0 / 9, count: 9), Array(repeating: 0.75, count: 8),
            Array(repeating: 9.0 / 16, count: 8), [1, 1], [1.5, 1.5, 0.75, 16.0 / 9],
            [9.0 / 16, 16.0 / 9, 0.75, 1.33, 16.0 / 9, 1.5, 1.5],
        ]
        for aspects in posts {
            for first in 0..<aspects.count {
                let clips = Set(first..<min(aspects.count, first + 2))
                let pages = plan(frames(aspects, video: clips), subject: 0.4, on: phone)
                checkOrder(pages, aspects.count)
                for clip in clips {
                    #expect(pages.first { $0.frames.contains(clip) }?.shape == .full)
                }
            }
        }
        for shape in PageShape.allCases where shape != .full {
            for clip in 0..<shape.count {
                for aspect in [0.75, 1, 1.5] {
                    #expect(!shape.admits(
                        frames(Array(repeating: aspect, count: shape.count), video: [clip]), on: phone
                    ))
                }
            }
        }
        #expect(PageShape.full.admits(frames([16.0 / 9], video: [0]), on: phone))
    }

    @Test("One picture for a hero, and a page each for then and now")
    func fixedForms() {
        let hero = plan(
            frames(Array(repeating: 0.75, count: 6)), layout: .single, archetype: .heroShot
        )
        #expect(hero == [PagePacker.Page(shape: .full, frames: 0..<1)])
        let comparison = plan(frames([1.5, 1.5, 1.5]), archetype: .thenAndNow)
        #expect(comparison.map(\.shape) == [.full, .full, .full])
        checkOrder(comparison, 3)
    }

    @Test("A picture that is not in the library has a page of its own")
    func unknownPictures() {
        var six: [FrameGeometry?] = frames(Array(repeating: 1.5, count: 6))
        six[3] = nil
        let pages = plan(six)
        checkOrder(pages, 6)
        #expect(pages.first { $0.frames.contains(3) }?.shape == .full)
        #expect(pages.contains { $0.shape == .stack })
    }

    @Test("A moment stays on one page where that costs no swipe")
    func moments() {
        func pages(_ keys: [String?]) -> [Range<Int>] {
            plan(keys.map { FrameGeometry(aspect: 1.5, isVideo: false, momentKey: $0) }).map(\.frames)
        }
        #expect(pages(["a", "a", "b", "b", "b"]) == [0..<2, 2..<5])
        #expect(pages(["a", "a", "a", "b", "b"]) == [0..<3, 3..<5])
        // It never buys a page of its own.
        #expect(pages(["a", "b", "b"]) == [0..<3])
        #expect(pages([nil, nil, nil]) == [0..<3])
    }

    @Test("Of two plans that cover the same but for a few points, the fuller page comes first")
    func tiedPlans() {
        /// Two pictures and one, or one and two, which cover this much more.
        func opening(oneAndTwo more: Double) -> Int? {
            PagePacker.plan(
                frames([1, 1, 1]), layout: .carousel, archetype: .montage, on: .reference
            ) { range, shape in
                switch shape {
                case .full: 0.45
                case .band: range.lowerBound == 0 ? 1 : 1 + more
                case .stack, .lead: nil
                }
            }.first?.frames.count
        }
        #expect(opening(oneAndTwo: 0) == 2)
        #expect(opening(oneAndTwo: 0.002) == 2)
        #expect(opening(oneAndTwo: 0.02) == 1)
    }

    @Test("Frames two minutes apart are two moments")
    func momentsByTheClock() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let assets = Dictionary(uniqueKeysWithValues: [0.0, 60, 175, 400].enumerated().map {
            ("\($0)", AssetRecord(
                stableID: "\($0)", creationDate: start + $1, pixelWidth: 4032, pixelHeight: 3024
            ))
        })
        let known = FrameGeometry.of(["0", "1", "2", "3", "gone"], in: assets)
        #expect(known.map { $0?.momentKey } == ["m0", "m0", "m0", "m1", nil])
    }
}

@Suite("The pages of a post")
struct FeedPagePlannerTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func library(_ sizes: [(Int, Int)]) -> [String: AssetRecord] {
        Dictionary(uniqueKeysWithValues: sizes.enumerated().map { index, size in
            ("f\(index)", AssetRecord(
                stableID: "f\(index)", creationDate: start + Double(index) * 30,
                mediaType: .photo, pixelWidth: size.0, pixelHeight: size.1
            ))
        })
    }

    private func post(_ count: Int) -> PostSpec {
        PostSpec(
            id: "p", archetype: .montage, orderedAssetIDs: (0..<count).map { "f\($0)" },
            cropRects: [:], videoTrims: [:], headline: "h", subhead: "s", trackID: "t", seed: 1,
            provenance: PostProvenance(lens: .day, clusterID: "c", candidateID: "x"),
            cohesionScore: 1
        )
    }

    @Test("Every picture is on a page, in order, and every page says where it stands")
    func everyPicture() {
        let assets = library([
            (3024, 4032), (4032, 3024), (4032, 3024), (3024, 4032), (3024, 4032), (3024, 4032),
        ])
        for phone in phones {
            let pages = FeedPagePlanner.pages(of: post(7), on: phone, assetsByID: assets) { id in
                assets[id].map { TemplateFrame(record: $0, signals: nil) }
            }
            #expect(pages.flatMap(\.assetIDs) == post(7).orderedAssetIDs)
            var first = 0
            for page in pages {
                #expect(page.firstFrameIndex == first)
                first += page.assetIDs.count
                #expect(page.composition.rects.count == page.assetIDs.count)
                #expect(page.composition.crops.count == page.assetIDs.count)
            }
            // One that is not in the library is drawn as the page itself.
            #expect(pages.last?.composition == .unknown)
        }
    }

    @Test("A page says when the name of a song would stand on a face", arguments: phones)
    func faceUnderTheSong(phone: PageSize) {
        // A picture in the shape of the glass, which it fills.
        func hidden(_ face: NormalizedRect) -> Bool? {
            FeedPagePlanner.pages(of: post(1), on: phone, assetsByID: [:]) { _ in
                .made(phone.aspect, faces: [face])
            }.first?.hidesFaceUnderSong
        }
        let line = phone.wordmarkCentre / phone.height
        #expect(hidden(NormalizedRect(x: 0.6, y: line - 0.04, width: 0.2, height: 0.08)) == true)
        #expect(hidden(NormalizedRect(x: 0.6, y: 0.45, width: 0.2, height: 0.08)) == false)
        // The name of the app stands there whatever is under it.
        #expect(hidden(NormalizedRect(x: 0.05, y: line - 0.03, width: 0.12, height: 0.06)) == false)
    }

    @Test("The ground has the hue of the pictures that stand on it")
    func mounts() {
        let assets = library([(3024, 4032), (3024, 4032), (3024, 4032)])
        let means = ["f0": [0.3, 0.1, 0.05], "f1": [0.05, 0.1, 0.3]]
        let pages = FeedPagePlanner.pages(of: post(3), assetsByID: assets) {
            TemplateFrame(aspect: 0.75, meanLinearRGB: means[$0])
        }
        #expect(pages.count == 3)
        #expect(pages[0].mount.red > pages[0].mount.blue)
        #expect(pages[1].mount.blue > pages[1].mount.red)
        #expect(pages[2].mount == .neutral)
    }

    @Test("Two pages of three in a row are mirrored, through the whole post")
    func mirrored() {
        let assets = library(Array(repeating: (3024, 4032), count: 10))
        let pages = FeedPagePlanner.pages(of: post(10), assetsByID: assets) { id in
            assets[id].map { _ in .made(0.75, looks: id == "f1" || id == "f4" || id == "f7" ? 0.9 : 0.3) }
        }
        #expect(pages.map(\.shape) == [.full, .lead, .lead, .lead])
        #expect(pages.dropFirst().map { $0.composition.rects[0].y < 0.01 } == [true, false, true])
    }

    @Test("A frame is read off the library once, faces the right way up")
    func frames() {
        var record = AssetRecord(
            stableID: "a", creationDate: start, mediaType: .photo, pixelWidth: 3000, pixelHeight: 4000
        )
        // Vision counts from the bottom.
        var signals = VisionSignals(assetID: "a", aestheticScore: 0.7)
        signals.faceRects = [box(0.1, 0.7, 0.2, 0.2), box(.nan, 0, 0.1, 0.1)]
        let still = TemplateFrame(record: record, signals: signals)
        #expect(still.aspect == 0.75 && still.pixelWidth == 3000 && still.looks == 0.7)
        #expect(still.faces.count == 1 && abs(still.faces[0].y - 0.1) < 1e-9)
        #expect(!still.isVideo && still.framing == nil)
        record.mediaType = .video
        #expect(TemplateFrame(record: record, signals: nil).isVideo)
    }

    @Test("The ranking plans the page nobody has looked at yet")
    func theRankingIsBlind() {
        let assets = library(Array(repeating: (3024, 4032), count: 5))
        var signals: [String: VisionSignals] = [:]
        for id in assets.keys { signals[id] = VisionSignals(assetID: id, aestheticScore: 0.5) }
        let before = PageLaw(assetsByID: assets, signals: signals).pages(of: post(5))
        for id in assets.keys { signals[id]?.framing = TemplateFrame.made(0.75).framing }
        let after = PageLaw(assetsByID: assets, signals: signals).pages(of: post(5))
        #expect(before == after)
        // The reader sees another one, so the two could have differed.
        let drawn = FeedPagePlanner.pages(of: post(5), assetsByID: assets) { id in
            assets[id].map { TemplateFrame(record: $0, signals: signals[id]) }
        }
        #expect(drawn[0].composition != before[0].composition)
    }
}
