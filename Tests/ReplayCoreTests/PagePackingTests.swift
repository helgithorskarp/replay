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
        on page: PageSize = .reference, opensOnAPicture: Bool = true, staying: [[Int]] = []
    ) -> [PagePacker.Page] {
        PagePacker.plan(
            frames, layout: layout, archetype: archetype, on: page,
            opensOnAPicture: opensOnAPicture, staying: staying
        ) { fill($0.map { frames[$0] }, $1, subject, on: page) }
    }

    private func fill(
        _ frames: [FrameGeometry?], _ shape: PageShape, _ subject: Double?, on page: PageSize
    ) -> Double? {
        let known = frames.compactMap(\.self)
        guard known.count == frames.count else { return nil }
        return PageComposer.compose(known.map { frame in
            subject.map {
                .made(frame.aspect, across: (0.5 - $0 / 2)...(0.5 + $0 / 2), isVideo: frame.isVideo)
            } ?? TemplateFrame(aspect: frame.aspect, isVideo: frame.isVideo)
        }, shape: shape, on: page)?.fill
    }

    /// Every picture once and in its place, whatever the pages are.
    private func checkOrder(_ pages: [PagePacker.Page], _ count: Int) {
        #expect(pages.flatMap(\.frames) == Array(0..<count))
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

    @Test("What would stand between two empty bands shares a page with one from further on")
    func company() {
        /// Two that need their whole width, and two wide ones that fit below them.
        let four = frames([0.75, 0.75, 1.5, 1.5])
        #expect(plan(four, subject: 1).map(\.frames) == [[0, 2], [1, 3]])
        // A cover with most of the glass to itself keeps it, whatever the rest would gain.
        #expect(plan(four, subject: 0.7).map(\.frames).first == [0])
        // Where every page is full anyway, nothing leaves its place.
        checkOrder(plan(four, subject: 0.3), 4)
        // Where it would only bare another page, nothing does either.
        checkOrder(plan(frames([0.75, 0.75, 1.5]), subject: 1), 3)
    }

    @Test("Whatever moves, every picture is up once and the story runs on", arguments: 1...60)
    func companyInAnyPost(seed: Int) {
        /// The same posts in every run.
        var state = UInt64(seed)
        func roll(_ sides: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(sides))
        }
        let shapes = [0.46, 0.5625, 0.75, 1, 1.33, 1.5, 1.78]
        let count = 1 + roll(14)
        let aspects = (0..<count).map { _ in shapes[roll(shapes.count)] }
        let clips = Set((0..<count).filter { _ in roll(5) == 0 })
        for phone in phones {
            let pages = plan(
                frames(aspects, video: clips), subject: [0.3, 0.7, 1][roll(3)], on: phone
            )
            #expect(pages.flatMap(\.frames).sorted() == Array(0..<count))
            var shown: Set<Int> = []
            for page in pages {
                #expect(page.frames.count == page.shape.count)
                #expect(page.frames.first == (0..<count).first { !shown.contains($0) })
                #expect(page.frames == page.frames.sorted())
                #expect(page.frames.allSatisfy { $0 <= page.frames[0] + PagePacker.reach })
                #expect(page.shape == .full || clips.isDisjoint(with: page.frames))
                shown.formUnion(page.frames)
            }
        }
    }

    /// One or two pictures that filled a page still do, alone, wherever what has come
    /// stands between them. The others may be laid anew.
    @Test("What filled a page before two posts were one fills it after", arguments: 1...200)
    func pagesThatStay(seed: Int) {
        var state = UInt64(seed)
        func roll(_ sides: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(sides))
        }
        let shapes = [0.5625, 0.75, 0.8, 1, 1.33, 1.5]
        let count = 2 + roll(5), guest = 1 + roll(count - 1)
        let all = frames((0..<count).map { _ in shapes[roll(shapes.count)] })
        let subject = [0.3, 0.7, 1][roll(3)]
        for phone in phones {
            let parts = [(0..<count).filter { $0 != guest }, [guest]]
            let staying = parts.flatMap { part in
                plan(part.map { all[$0] }, subject: subject, on: phone).filter {
                    $0.frames.count < 3 && !PagePacker.isBare(
                        fill($0.frames.map { all[part[$0]] }, $0.shape, subject, on: phone) ?? 1,
                        on: phone
                    )
                }.map { $0.frames.map { part[$0] } }
            }
            let pages = plan(all, subject: subject, on: phone, staying: staying).map(\.frames)
            #expect(pages.flatMap { $0 }.sorted() == Array(0..<count))
            #expect(staying.allSatisfy(pages.contains))
        }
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
        #expect(hero == [PagePacker.Page(shape: .full, frames: [0])])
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
        func pages(_ keys: [String?]) -> [[Int]] {
            plan(keys.map { FrameGeometry(aspect: 1.5, isVideo: false, momentKey: $0) }).map(\.frames)
        }
        #expect(pages(["a", "a", "b", "b", "b"]) == [[0, 1], [2, 3, 4]])
        #expect(pages(["a", "a", "a", "b", "b"]) == [[0, 1, 2], [3, 4]])
        // It never buys a page of its own.
        #expect(pages(["a", "b", "b"]) == [[0, 1, 2]])
        #expect(pages([nil, nil, nil]) == [[0, 1, 2]])
    }

    @Test("Of two plans that cover the same but for a few points, the fuller page comes first")
    func tiedPlans() {
        /// Two pictures and one, or one and two, which cover this much more.
        func opening(oneAndTwo more: Double) -> Int? {
            PagePacker.plan(
                frames([1, 1, 1]), layout: .carousel, archetype: .montage, on: .reference
            ) { places, shape in
                switch shape {
                case .full: 0.45
                case .band: places[0] == 0 ? 1 : 1 + more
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
            for page in pages {
                #expect(page.composition.rects.count == page.assetIDs.count)
                #expect(page.composition.crops.count == page.assetIDs.count)
            }
            // One that is not in the library is drawn as the page itself.
            #expect(pages.last?.composition == .unknown)
        }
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
