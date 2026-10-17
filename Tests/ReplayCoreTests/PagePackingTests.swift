import Foundation
import Testing
@testable import ReplayCore

// The per-page packer. The rules under test are the standing product rules,
// moved from the post to the page: photographs are never cropped, video never
// tiles, and a shape only takes the class of frame its cells belong to. The
// numbers are the fill table from Tools/loop/work/newloop/magic/report.md,
// which is what said the two missing shapes were a stack and a 2x3 grid.

private let page = PageShape.referencePageAspect

private func geometry(_ aspects: [Double], video: Set<Int> = []) -> (String) -> FrameGeometry? {
    { id in
        guard let index = Int(id) else { return nil }
        return FrameGeometry(aspect: aspects[index], isVideo: video.contains(index))
    }
}

private func ids(_ count: Int) -> [String] { (0..<count).map(String.init) }

private func plan(
    _ aspects: [Double],
    video: Set<Int> = [],
    rules: PagePacker.PackRules,
    layout: PostLayout = .carousel,
    archetype: PostArchetype = .montage
) -> [PlannedPage] {
    PagePacker.plan(
        assetIDs: ids(aspects.count),
        layout: layout,
        archetype: archetype,
        geometry: geometry(aspects, video: video),
        rules: rules
    )
}

private func plan(
    _ aspects: [Double],
    video: Set<Int> = [],
    layout: PostLayout = .carousel,
    archetype: PostArchetype = .montage
) -> [PlannedPage] {
    PagePacker.plan(
        assetIDs: ids(aspects.count),
        layout: layout,
        archetype: archetype,
        geometry: geometry(aspects, video: video)
    )
}

@Test
func threeLandscapeFramesBecomeOneStackAtNinetyPercentFill() {
    // 31% each on three pages -> 92% on one, and the report's whole point.
    let pages = plan([1.5, 1.5, 1.5])
    #expect(pages.count == 1)
    #expect(pages[0].shape == .stack)
    #expect(abs(pages[0].fill - 0.92) < 0.01)
}

@Test
func aStackDrawsAWidePhotographAtExactlyItsFullPageSize() {
    // The reason `stack` and `band` are free: a landscape frame is
    // width-limited on a full page and still width-limited in a full-width
    // cell, so the picture does not shrink — only the blurred plate goes.
    for aspect in [1.4, 1.5, 16.0 / 9.0, 3.0] {
        let cell = PageShape.stack.cells(count: 3)[0]
        #expect(cell.width > 0.999)
        #expect(aspect >= cell.aspect(pageAspect: page),
                "a \(aspect) frame is not width-limited in a stack cell")
    }
}

@Test
func sixPortraitFramesBecomeAQuadAndTwoHeldLooksAndNeverAContactSheet() {
    // THE 2x3 FIELD IS RETIRED. Six portraits at 92% of the page was the best
    // page any of the three vocabularies could measure, and the owner opened it
    // and called the result cramped: six photographs on one phone screen are
    // six thumbnails. The menu's biggest page is four.
    let pages = plan(Array(repeating: 0.75, count: 6))
    #expect(pages.count == 3)
    #expect(pages.map(\.assetIDs.count) == [4, 1, 1])
    #expect(pages[0].shape == .tiles)
    #expect(pages[0].assetIDs == ["0", "1", "2", "3"])
    #expect(PageShape.grid.capacity.isEmpty)
    #expect(!PageShape.grid.admits(
        Array(repeating: FrameGeometry(aspect: 0.75, isVideo: false), count: 6)
    ))
}

@Test
func videoNeverTiles() {
    // Five portrait stills with a clip third: the clip takes a whole page and
    // nothing around it is allowed to swallow it.
    let pages = plan(Array(repeating: 0.75, count: 5), video: [2])
    for page in pages where page.assetIDs.contains("2") {
        #expect(page.shape == .full)
        #expect(page.assetIDs == ["2"])
    }
    #expect(!PageShape.grid.admits(
        Array(repeating: FrameGeometry(aspect: 0.75, isVideo: false), count: 5)
            + [FrameGeometry(aspect: 0.75, isVideo: true)]
    ))
}

@Test
func aShapeOnlyTakesFramesItCanHonestlyHold() {
    // THE COLLAGE IS PORTRAIT-ONLY AND ITS COUNTS ARE TWO AND FOUR. The
    // STANDARD names no orientation at all: what decides is whether the frames
    // STACK inside the page at full width, which is arithmetic about the
    // photographs rather than a class they belong to.
    let portraits = Array(repeating: FrameGeometry(aspect: 0.75, isVideo: false), count: 4)
    let landscapes = Array(repeating: FrameGeometry(aspect: 1.5, isVideo: false), count: 3)
    let squares = Array(repeating: FrameGeometry(aspect: 1.0, isVideo: false), count: 2)
    #expect(PageShape.tiles.admits(portraits))
    #expect(!PageShape.tiles.admits(Array(portraits.prefix(3))))
    #expect(!PageShape.tiles.admits(landscapes))
    #expect(!PageShape.tiles.admits(squares))
    #expect(PageShape.stack.admits(landscapes))
    // Three 3:4 portraits full width are 1,761pt of a 956pt page.
    #expect(!PageShape.stack.admits(Array(portraits.prefix(3))))
    // Three 4:3 frames are 1,026pt and do not stack either; two are 678 and do.
    let wideStills = Array(repeating: FrameGeometry(aspect: 4.0 / 3, isVideo: false), count: 3)
    #expect(!PageShape.stack.admits(wideStills))
    #expect(PageShape.band.admits(Array(wideStills.prefix(2))))
    // A square is no longer homeless: two of them are 898pt and stack.
    #expect(PageShape.band.admits(squares))
    let pages = plan(Array(repeating: 1.0, count: 4))
    #expect(pages.count == 2)
    #expect(pages.allSatisfy { $0.shape == .band })
}

@Test
func tilesStopAtFourBecauseTheFifthCellIsALandscapeBox() {
    // The `split` failure must not come back as a bottom row: a five-up tiles
    // page spans its last cell across a 221x160 box, and a portrait
    // photograph in that is a small picture floating in blurred bands.
    let five = Array(repeating: FrameGeometry(aspect: 0.75, isVideo: false), count: 5)
    #expect(!PageShape.tiles.admits(five))
    let spanning = PageShape.tiles.cells(count: 5).last!
    #expect(spanning.aspect(pageAspect: page) > 1)
    // At four it is still a portrait box, which is why four survives.
    #expect(PageShape.tiles.cells(count: 4).allSatisfy {
        $0.aspect(pageAspect: page) < 1
    })
}

@Test
func portraitPairsStayTwoPagesBecauseTheDiptychIsShortOfPicture() {
    // TWO PORTRAITS DO NOT STACK — 1,174pt of a 956pt page — so the only page
    // they could share is a side-by-side pair, and the pair is REFUSED by
    // arithmetic rather than by taste: two 3:4 frames side by side cover 0.328
    // of the page against the 0.614 one of them covers alone. A collage that
    // divides the page into columns and comes out short of the roll's own page
    // is the picture getting smaller to buy a swipe, which this packer refuses
    // everywhere else.
    let pages = plan([0.75, 0.75])
    #expect(pages.count == 2)
    #expect(pages.allSatisfy { $0.shape == .full })
    #expect(!PageShape.tiles.admits(
        Array(repeating: FrameGeometry(aspect: 0.75, isVideo: false), count: 2)
    ))
    #expect(PageTemplateLibrary.candidates([
        TemplateFrame(aspect: 0.75), TemplateFrame(aspect: 0.75),
    ]).isEmpty)
    #expect(!PageShape.band.admits(
        Array(repeating: FrameGeometry(aspect: 0.75, isVideo: false), count: 2)
    ))
    #expect(PageShape.band.admits(
        Array(repeating: FrameGeometry(aspect: 1.5, isVideo: false), count: 2)
    ))
    // AND THE QUAD PASSES THE SAME BAR, which is what makes this a measurement
    // and not a deletion: four of the same photographs cover 0.656.
    let quad = PageTemplateLibrary.candidates(
        Array(repeating: TemplateFrame(aspect: 0.75), count: 4)
    )
    #expect(quad.count == 1)
    #expect((quad.first?.fill ?? 0) >= SoloClipPage.fillFloor() - 1e-6)
    // Four LANDSCAPES in a quad cover 0.369 and are refused too — they stack.
    #expect(PageTemplateLibrary.candidates(
        Array(repeating: TemplateFrame(aspect: 4.0 / 3), count: 4)
    ).isEmpty)
}

@Test
func everyFrameAppearsExactlyOnceAndInOrder() {
    // A layout may re-group a post, never hide part of it or shuffle it.
    let aspects: [Double] = [
        1.5, 1.5, 1.5, 0.75, 0.75, 0.75, 0.75, 0.75, 0.75, 1.0, 0.5625, 1.33,
    ]
    let pages = plan(aspects, video: [4])
    #expect(pages.flatMap(\.assetIDs) == ids(aspects.count))
    var running = 0
    for page in pages {
        #expect(page.firstFrameIndex == running)
        running += page.assetIDs.count
    }
}

@Test
func aHeroDrawsOneFrameAndThenAndNowKeepsItsTwoPages() {
    let hero = plan(
        Array(repeating: 0.75, count: 6), layout: .single, archetype: .heroShot
    )
    #expect(hero.count == 1)
    #expect(hero[0].assetIDs == ["0"])
    // THEN on page 0 and NOW on page 1: one page erases the whole post.
    let comparison = plan([0.75, 0.75, 0.75], archetype: .thenAndNow)
    #expect(comparison.count == 3)
    #expect(comparison.allSatisfy { $0.shape == .full })
}

@Test
func anUnmeasurableFrameIsNeverTiled() {
    // A post the ranker grew after generation measured it, or any caller
    // without an asset store: unknown geometry gets a whole page, never a cell.
    let pages = PagePacker.plan(
        assetIDs: ids(6),
        layout: .carousel,
        archetype: .montage,
        geometry: { id in
            id == "3" ? nil : FrameGeometry(aspect: 0.75, isVideo: false)
        }
    )
    #expect(pages.flatMap(\.assetIDs) == ids(6))
    for page in pages where page.assetIDs.contains("3") {
        #expect(page.shape == .full)
        #expect(page.assetIDs == ["3"])
    }
}

@Test
func fillIsTheReportsTableAndNeverAssumesACrop() {
    func fill(_ shape: PageShape, _ aspect: Double, _ count: Int) -> Double {
        shape.fill(
            Array(repeating: FrameGeometry(aspect: aspect, isVideo: false), count: count)
        )
    }
    #expect(abs(fill(.full, 0.75, 1) - 0.61) < 0.01)     // portrait 3:4
    #expect(abs(fill(.full, 1.5, 1) - 0.31) < 0.01)      // landscape 3:2
    #expect(abs(fill(.full, 16.0 / 9, 1) - 0.26) < 0.01) // a 16:9 clip
    // The standard's rows are the page's full WIDTH at their own aspect, so a
    // stack of three 3:2 frames covers three times what one of them does, less
    // the two seams. It is not the 0.92 of the equal-share cell it replaces:
    // that number came of shrinking a frame to fit a third of the page's
    // HEIGHT, which is the dead side-space the standard exists to have none of.
    #expect(abs(fill(.stack, 1.5, 3) - 3 * fill(.full, 1.5, 1)) < 0.01)
    #expect(abs(fill(.band, 1.5, 2) - 2 * fill(.full, 1.5, 1)) < 0.01)
    #expect(abs(fill(.tiles, 0.75, 4) - 0.56) < 0.01)
    // Fill can never exceed the page: it is coverage, not a crop.
    for shape in PageShape.allCases {
        for aspect in [0.4, 0.5625, 0.75, 1.0, 1.33, 1.5, 3.5] {
            guard let count = shape.capacity.first else { continue }
            #expect(fill(shape, aspect, count) <= 1.0 + 1e-9)
        }
    }
}

// MARK: - The dead band

// A cell taller than its photograph carries half its blurred plate above the
// picture and half below, so on a tiled page the lower half of row r and the
// upper half of row r+1 MEET and add up to one full-width strip of blurred
// nothing across the middle of the screen. Measured on the pulled device feed
// before the fix: 82 of 362 pages carried an interior strip wider than 5% of
// the screen and 58 wider than 15%, touching 59 of 135 posts.
//
// `photoPlacements` moves the PHOTOGRAPHS, never the cells, so the slack
// collects at the page's top and bottom edges instead — where the status bar
// and the caption scrim already sit, and where a `full` page has always put it.

private let pagePoints = (width: 440.0, height: 956.0)

/// The tallest strip of the page that no photograph covers and that is not an
/// edge — the detector, in the same terms the off-device one uses.
private func interiorDeadBand(
    _ placements: [PagePhotoPlacement],
    moved: Bool
) -> Double {
    let bands = placements.map { placement -> (Double, Double) in
        let top = placement.cellY + (placement.cellHeight - placement.drawnHeight) / 2
            + (moved ? placement.photoOffsetY : 0)
        return (top, top + placement.drawnHeight)
    }.sorted { $0.0 < $1.0 }
    guard !bands.isEmpty else { return 0 }
    var merged: [(Double, Double)] = [bands[0]]
    for band in bands.dropFirst() {
        if band.0 <= merged[merged.count - 1].1 + 1e-9 {
            merged[merged.count - 1].1 = max(merged[merged.count - 1].1, band.1)
        } else {
            merged.append(band)
        }
    }
    var worst = 0.0
    for (a, b) in zip(merged, merged.dropFirst()) { worst = max(worst, b.0 - a.1) }
    return worst / pagePoints.height
}

private func placements(
    _ shape: PageShape,
    _ aspects: [Double]
) -> [PagePhotoPlacement] {
    shape.photoPlacements(
        aspects.map { FrameGeometry(aspect: $0, isVideo: false) },
        pageWidth: pagePoints.width,
        pageHeight: pagePoints.height
    )
}

/// Every frame set the menu admits, swept across the aspect ratios a camera
/// roll actually contains — never a named one, because a fix that only works on
/// one roll's proportions is geometry that learned that roll.
private func admissibleCases() -> [(PageShape, [Double])] {
    let portrait = [9.0 / 16, 0.6, 0.75, 0.8, 0.95]
    let landscape = [16.0 / 9, 1.5, 4.0 / 3, 1.1, 3.0]
    var out: [(PageShape, [Double])] = []
    for shape in PageShape.allCases {
        let pool = shape.admits == .landscape ? landscape : portrait
        for count in shape.capacity {
            // Uniform sets, and mixed ones — a page's rows do not all hold the
            // same proportion, and `tiles`/3's spanning bottom cell never does.
            for aspect in pool {
                out.append((shape, Array(repeating: aspect, count: count)))
            }
            out.append((shape, (0..<count).map { pool[$0 % pool.count] }))
            out.append((shape, (0..<count).map { pool[pool.count - 1 - $0 % pool.count] }))
        }
    }
    return out.filter { shape, aspects in
        shape.admits(aspects.map { FrameGeometry(aspect: $0, isVideo: false) })
    }
}

@Test
func everyAdmissibleShapeLosesItsInteriorDeadBand() {
    var carriedTheDefect = 0
    for (shape, aspects) in admissibleCases() {
        let placed = placements(shape, aspects)
        let before = interiorDeadBand(placed, moved: false)
        let after = interiorDeadBand(placed, moved: true)
        // The gutter is the only interior gap left, and it is 2 points.
        #expect(after <= PageShape.cellGutter / pagePoints.height + 1e-9,
                "\(shape)/\(aspects.count) still carries \(after * 100)% of dead band")
        #expect(after <= before + 1e-9)
        if before > 0.001 { carriedTheDefect += 1 }
    }
    // The sweep has to actually contain the defect, or it proves nothing.
    #expect(carriedTheDefect > 0)
}

@Test
func thePhotographMovesAndNothingElseDoes() {
    for (shape, aspects) in admissibleCases() {
        let frames = aspects.map { FrameGeometry(aspect: $0, isVideo: false) }
        let placed = shape.photoPlacements(
            frames, pageWidth: pagePoints.width, pageHeight: pagePoints.height
        )
        #expect(placed.count == frames.count)
        var drawnArea = 0.0
        for placement in placed {
            let aspect = aspects[placement.index]
            // Aspect-fit, unchanged: the drawn box is the largest box of the
            // frame's own proportions that fits the cell. No crop, no resize.
            let scale = min(placement.cellWidth / aspect, placement.cellHeight)
            #expect(abs(placement.drawnHeight - scale) < 1e-9)
            #expect(abs(placement.drawnWidth - scale * aspect) < 1e-9)
            // And it never leaves the page.
            let top = placement.cellY
                + (placement.cellHeight - placement.drawnHeight) / 2
                + placement.photoOffsetY
            #expect(top > -1e-6)
            #expect(top + placement.drawnHeight < pagePoints.height + 1e-6)
            drawnArea += placement.drawnWidth * placement.drawnHeight
        }
        // Ink on the page is conserved TO THE GUTTERS, and since 0821 the
        // gutter is the seam — one value everywhere in the feed instead of
        // 2pt here and 18pt on a composed page. `PageShape.fill` measures
        // gutterless cells, so it now reads slightly high on a tiled page; the
        // bound is the gutters' own share of the page, doubled because a cell
        // that loses a fraction of each axis loses about twice that fraction
        // of its area. `fill` is deliberately NOT re-derived from the gutter:
        // ranking reads it, and a wave about the look may not re-price a feed.
        let fill = drawnArea / (pagePoints.width * pagePoints.height)
        let cellArea = placed.reduce(0) { $0 + $1.cellWidth * $1.cellHeight }
        let gutters = 1 - cellArea / (pagePoints.width * pagePoints.height)
        #expect(fill <= shape.fill(frames) + 1e-9)
        #expect(fill >= shape.fill(frames) * (1 - 2 * gutters) - 1e-9)
    }
}

@Test
func aFullPageIsCentredOnTheStageLikeEveryOtherBlock() {
    // TWO POSITIONS PRECEDED THIS AND THE OWNER MET BOTH. Centring on the PAGE
    // put a 3:4 frame's top edge at y=185 and a 4:3 one's at y=313 — the page's
    // centre is not the reader's while a caption sits under it. Hanging from a
    // single top ANCHOR gave every page one top edge and threw all the slack to
    // the other end: "the solo is stuck at the top with a void below".
    //
    // The law is the stage's centre, and the FORM the audit reads is that the
    // gap above the block inside the stage equals the gap below it.
    for aspect in [9.0 / 16, 0.75, 1.0, 1.5, 3.0] {
        let placed = placements(.full, [aspect])
        #expect(placed.count == 1)
        #expect(placed[0].drawOrder == 0)
        let drawn = placed[0].drawnHeight
        let top = (pagePoints.height - drawn) / 2 + placed[0].photoOffsetY
        #expect(abs(top - PageMetrics.blockTop(
            blockHeight: drawn, pageHeight: pagePoints.height
        )) < 1e-9)
        #expect(top >= -1e-9)
        #expect(top + drawn <= pagePoints.height + 1e-9)
        // Equal gaps, unless the page itself clamped the block — which only a
        // block at least as tall as the page can be, and such a block covers
        // the page rather than leaving a void anywhere.
        let above = top - PageMetrics.stageTop
        let below = PageMetrics.stageBottom - (top + drawn)
        if drawn < pagePoints.height - 1e-6 {
            #expect(abs(above - below) < 1e-6)
        }
    }
}

@Test
func aRowThatReachesIntoAnotherCellIsDrawnAfterIt() {
    // A photograph that has moved towards the middle of the page can extend
    // past its own cell's edge — never over another photograph, they are laid
    // out touching, but over that cell's blurred plate, which would cut the
    // picture off with a hard edge. `drawOrder` is what stops that, and it has
    // to be right for every admissible page, not only the symmetric ones.
    for (shape, aspects) in admissibleCases() {
        let placed = placements(shape, aspects)
        for photo in placed {
            let top = photo.cellY + (photo.cellHeight - photo.drawnHeight) / 2
                + photo.photoOffsetY
            for cell in placed where cell.row != photo.row {
                let overlaps = top < cell.cellY + cell.cellHeight - 1e-6
                    && top + photo.drawnHeight > cell.cellY + 1e-6
                if overlaps {
                    let complaint = "\(shape)/\(aspects.count): row \(photo.row) reaches"
                        + " into row \(cell.row)'s cell but is drawn before it"
                    #expect(photo.drawOrder > cell.drawOrder, "\(complaint)")
                }
            }
        }
    }
}

// MARK: - A frame with motion in it gets a page to itself

// THE REEL IS GONE, AND SO IS THE SWITCH THAT REACHED IT (0822).
//
// The amendment let a wide clip share a full-width row inside a post carrying a
// stack's worth of them, and the page ceiling was a second door into the same
// relaxation for a post running long. The owner withdrew the first in six words
// on 0814 ("in split-screen templates VIDEOS DON'T MAKE SENSE") and it survived
// as `pack.videoSoloOnly`, ablatable, so its numbers stayed measurable. On 0822
// he wrote it a third time, in capitals, about a Keflavik page where two clips
// shared a split and only one of them played: "NEVER VIDEOS IN A SPLIT SCREEN
// TEMPLETE."
//
// A rule the product will never take is not an experiment, it is a door. So the
// switch, the reel, the ceiling and `allowingVideo:` are all deleted, and what
// is left is one sentence with no parameter to ask it differently: A FRAME WITH
// MOTION IN IT GETS A PAGE TO ITSELF, ALWAYS. These tests are what remains of
// that whole section, and they assert the LAW rather than a configuration.

private let wide = 16.0 / 9

@Test("a clip never shares a page, at any count, in any shape")
func aClipNeverSharesAPage() {
    let pools: [[Double]] = [
        Array(repeating: wide, count: 12),          // the reel that was
        Array(repeating: 0.75, count: 8),           // portraits
        Array(repeating: 9.0 / 16, count: 8),       // portrait clips
        [1.0, 1.0], [1.5, 1.5, 0.75, wide],
        [9.0 / 16, wide, 0.75, 1.33, wide, wide, wide],
        Array(repeating: 1.0, count: 8) + [wide, wide],  // the old ceiling case
    ]
    for aspects in pools {
        for videoCount in 0...aspects.count {
            let clips = Set(0..<videoCount)
            let packed = plan(aspects, video: clips)
            // Every frame, once, in order — a plan is still a plan.
            #expect(packed.flatMap(\.assetIDs) == ids(aspects.count))
            for index in clips {
                let holder = packed.first { $0.assetIDs.contains(String(index)) }
                #expect(holder?.assetIDs.count == 1,
                        "a clip shared a page in \(aspects.count) frames")
                #expect(holder?.shape == .full)
            }
        }
    }
}

@Test("no shape admits a clip beside anything, and none can be asked to")
func noShapeAdmitsAClipBesideAnything() {
    let still = FrameGeometry(aspect: 0.75, isVideo: false)
    let clip = FrameGeometry(aspect: 0.75, isVideo: true)
    let wideStill = FrameGeometry(aspect: wide, isVideo: false)
    let wideClip = FrameGeometry(aspect: wide, isVideo: true)
    for shape in PageShape.allCases where shape != .full {
        for count in shape.capacity {
            #expect(!shape.admits(
                Array(repeating: still, count: count - 1) + [clip]
            ))
            #expect(!shape.admits(
                Array(repeating: wideStill, count: count - 1) + [wideClip]
            ))
            #expect(!shape.admits(Array(repeating: wideClip, count: count)))
        }
    }
    // And a clip alone is still a page.
    #expect(PageShape.full.admits([wideClip]))
}

@Test("the two post shapes the packer may not touch are still out of reach")
func aHeroAndAThenAndNowAreStillOutOfReach() {
    let clips = Array(repeating: wide, count: 6)
    let hero = plan(clips, video: Set(0..<6), layout: .single, archetype: .heroShot)
    #expect(hero.count == 1)
    #expect(hero[0].assetIDs == ["0"])
    let comparison = plan(
        Array(repeating: wide, count: 4), video: Set(0..<4),
        archetype: .thenAndNow
    )
    #expect(comparison.count == 4)
    #expect(comparison.allSatisfy { $0.shape == .full })
}

@Test("an unpacked layout still refuses to group a clip")
func anUnpackedLayoutStillRefusesToGroupAClip() {
    // `PostLayout.available` never offers a mosaic to a post with motion in it,
    // so this cannot happen on a feed this tree generated — but a persisted
    // post whose shape was chosen before its media types were known reaches the
    // unpacked path, and the law has no exceptions to spend on it.
    let aspects = Array(repeating: 0.75, count: 6)
    let packed = PagePacker.plan(
        assetIDs: ids(6), layout: .mosaic, archetype: .photoDump,
        geometry: geometry(aspects, video: [2])
    )
    #expect(packed.flatMap(\.assetIDs) == ids(6))
    let holder = packed.first { $0.assetIDs.contains("2") }
    #expect(holder?.assetIDs.count == 1)
    #expect(holder?.shape == .full)
}


// ---------------------------------------------------------------------------
// A PAGE NEVER SHOWS ONE PICTURE TWICE (0814, `pack.oneTakePerPage`).
//
// His fixture: "Stanford, no regrets" shipped a three-cell stack of three
// poster frames of ONE talking-head scene. In the device's own 768-d space its
// pairs sit at 0.364, 0.449 and 0.467, and every clip pair in his evening feed
// that is inside the packer's 120 s moment window sorts as
//
//     0.319 0.364 0.421 0.437 0.442 0.445 0.449 0.449 0.467 | 0.542 0.544 …
//
// — nine, then the widest hole in the whole lower half of the distribution.

private func repeatGeometry(
    _ aspects: [Double], video: Set<Int>, takes: [Int: String]
) -> (String) -> FrameGeometry? {
    { id in
        guard let index = Int(id) else { return nil }
        return FrameGeometry(
            aspect: aspects[index],
            isVideo: video.contains(index),
            repeatKey: takes[index]
        )
    }
}

private func repeatPlan(
    _ aspects: [Double], video: Set<Int>, takes: [Int: String],
    rules: PagePacker.PackRules
) -> [PlannedPage] {
    PagePacker.plan(
        assetIDs: ids(aspects.count),
        layout: .carousel,
        archetype: .montage,
        geometry: repeatGeometry(aspects, video: video, takes: takes),
        rules: rules
    )
}

@Test
func threeFramesOfOneTakeNeverShareAPage() {
    // ASKED OF PHOTOGRAPHS NOW, and the rule is stronger for it. The fixture
    // was three poster frames of one talking-head scene in a stack, which the
    // 0822 video law makes unbuildable — a clip has a page. The RULE is about
    // repeats and not about clips, so it is exercised on the material that can
    // still reach it: three wide frames carrying one take key.
    let frames = Array(repeating: wide, count: 3)
    let live = PagePacker.PackRules()
    let ablated = PagePacker.PackRules(
        oneTakePerPage: false, splitEarns: false
    )
    let takes = [0: "t0", 1: "t0", 2: "t0"]
    // Ablated, the three of them share one stacked page.
    let before = repeatPlan(frames, video: [], takes: takes, rules: ablated)
    #expect(before.count == 1)
    #expect(before[0].shape == .stack)
    // Live, no page holds two of them — and every frame is still drawn, in
    // order, because the packer cannot delete.
    let after = repeatPlan(frames, video: [], takes: takes, rules: live)
    #expect(after.flatMap(\.assetIDs) == ids(3))
    for page in after {
        #expect(Set(page.assetIDs).count == page.assetIDs.count)
        #expect(page.assetIDs.count == 1)
    }
}

@Test
func twoTakesOnOnePageAreStillOnePageEach() {
    // The rule refuses a page holding two frames of ONE take and nothing else:
    // six frames alternating two takes still stack, because no page has to
    // hold a repeat to do it.
    let frames = Array(repeating: wide, count: 6)
    let live = PagePacker.PackRules()
    let takes = [0: "a", 2: "a", 4: "a", 1: "b", 3: "b", 5: "b"]
    let packed = repeatPlan(frames, video: [], takes: takes, rules: live)
    for page in packed where page.assetIDs.count > 1 {
        let keys = page.assetIDs.compactMap { takes[Int($0)!] }
        #expect(Set(keys).count == keys.count)
    }
    #expect(packed.contains { $0.assetIDs.count > 1 })
    // And with no keys at all — the state every caller without an embedding is
    // in — the plan is the plan this file has always built.
    let blind = repeatPlan(frames, video: [], takes: [:], rules: live)
    #expect(blind.count == 2)
    #expect(blind.allSatisfy { $0.shape == .stack })
}

@Test
func nearIdentityIsMeasuredInBothTheClockAndThePixelsAndOnlyForClips() {
    func asset(
        _ id: String, seconds: Double, video: Bool
    ) -> AssetRecord {
        AssetRecord(
            stableID: id,
            creationDate: Date(timeIntervalSince1970: 1_700_000_000 + seconds),
            mediaType: video ? .video : .photo,
            pixelWidth: 3840, pixelHeight: 2160
        )
    }
    // Two unit vectors a chosen distance apart, so the bar is exercised rather
    // than asserted: the far one sits in the hole above his roll's take pairs.
    func point(_ offset: Double) -> [Double] { [1, offset] }
    let bar = TuningConfiguration.default.sameMomentPageDistance
    let near = bar / 2
    let far = bar * 2

    func keys(
        clips: Bool, gap: Double, offset: Double
    ) -> [String: String] {
        let records = [
            asset("a", seconds: 0, video: clips),
            asset("b", seconds: gap, video: clips),
        ]
        return FrameGeometryBuilder.repeatKeys(
            assetIDs: ["a", "b"],
            assetsByID: Dictionary(
                uniqueKeysWithValues: records.map { ($0.stableID, $0) }
            ),
            vector: { (id: String) -> [Double]? in
                id == "a" ? point(0) : point(offset)
            }
        )
    }
    // Near in BOTH: one take.
    let both = keys(clips: true, gap: 30, offset: near)
    #expect(both["a"] != nil)
    #expect(both["a"] == both["b"])
    // Near in the pixels, far on the clock: two things that look alike.
    #expect(keys(
        clips: true,
        gap: FrameGeometryBuilder.momentWindow + 1,
        offset: near
    ).isEmpty)
    // Near on the clock, far in the pixels: two things in one minute.
    #expect(keys(clips: true, gap: 30, offset: far).isEmpty)
    // PHOTOGRAPHS ARE NEVER KEYED, at any distance. "took it twice, kept both"
    // is a shipped post whose whole subject is the pair, and a photograph is a
    // frame somebody chose — a poster is not.
    #expect(keys(clips: false, gap: 30, offset: near).isEmpty)
    // A lone clip has nothing to repeat, so it gets no key at all.
    let lone = FrameGeometryBuilder.repeatKeys(
        assetIDs: ["a"],
        assetsByID: ["a": asset("a", seconds: 0, video: true)],
        vector: { (_: String) -> [Double]? in point(0) }
    )
    #expect(lone.isEmpty)
    // And a caller with no embedding has no opinion, which is the old plan.
    #expect(FrameGeometryBuilder.repeatKeys(
        assetIDs: ["a", "b"],
        assetsByID: Dictionary(uniqueKeysWithValues: [
            asset("a", seconds: 0, video: true),
            asset("b", seconds: 30, video: true),
        ].map { ($0.stableID, $0) }),
        vector: { (_: String) -> [Double]? in nil }
    ).isEmpty)
}

// ---------------------------------------------------------------------------
// A SPLIT EARNS ITS PLACE (0814, `pack.splitEarns`).

@Test
func theBiggestPageOfAPostHoldsAtMostHalfOfIt() {
    // "Fort Lauderdale, briefly" is the fixture and it is no longer reachable:
    // its defect was SIX frames on page one, and the 0822 vocabulary's biggest
    // page holds four. The rule still binds where it can — a post of five to
    // seven, where a quad is more than half of it.
    let nine = Array(repeating: 0.75, count: 9)
    let live = PagePacker.PackRules()
    let after = plan(nine, video: [], rules: live)
    #expect(after.allSatisfy { $0.assetIDs.count <= PagePacker.splitCap(frames: 9) })
    #expect(after.flatMap(\.assetIDs) == ids(9))
    // Five portraits: ablated the quad takes four of the five, which is the
    // lopsided page the rule is about.
    let five = Array(repeating: 0.75, count: 5)
    let ablated = PagePacker.PackRules(oneTakePerPage: false, splitEarns: false)
    #expect(plan(five, video: [], rules: ablated).contains { $0.assetIDs.count == 4 })
    #expect(plan(five, video: [], rules: live)
        .allSatisfy { $0.assetIDs.count <= PagePacker.splitCap(frames: 5) })
}

@Test
func aPageThatIsTheWholePostIsAlwaysAllowed() {
    // A page holding the WHOLE post has no second page to be lopsided against,
    // and cutting it in two buys a swipe and nothing else. The fixture was six
    // photographs on one page; the vocabulary's biggest page is four now, so
    // the whole-post page it is asked about is a quad.
    let four = Array(repeating: 0.75, count: 4)
    let packed = plan(four, video: [], rules: PagePacker.PackRules())
    #expect(packed.count == 1)
    #expect(packed[0].assetIDs.count == 4)
}

@Test
func theCapNeverFallsBelowTheBiggestPageTheMenuOffers() {
    // The floor used to be the SMALLEST tiled page, which was the same number
    // while the menu ran to six. The 0822 vocabulary tops out at four, and a
    // floor of two would have made the quad unreachable for every post of five
    // to eight frames — the rule quietly deleting a shape rather than
    // balancing a post.
    let largest = PageShape.allCases.compactMap { $0.capacity.max() }.max()
    #expect(largest == 4)
    #expect(PagePacker.splitCap(frames: 4) == largest)
    #expect(PagePacker.splitCap(frames: 5) == largest)
    #expect(PagePacker.splitCap(frames: 12) == 6)
    let four = Array(repeating: 0.75, count: 4)
    let packed = plan(four, video: [], rules: PagePacker.PackRules())
    #expect(packed.count == 1)
    #expect(packed[0].assetIDs.count == 4)
}

// MARK: - Motion gets a page to itself, and that page gets a crop
//
// `pack.videoSoloOnly` + `pack.wideClipSolo` (0814). The owner, on the shipped
// reel: "in split-screen templates VIDEOS DON'T MAKE SENSE". So the original
// sentence comes back without its exception, and the bill it was invented to
// dodge — a 16:9 clip covers 0.259 of a 0.46 page — is paid on the solo page
// instead, by cropping the clip into the roll's own commonest frame.

private let videoSolo = PagePacker.PackRules()

@Test
func aClipNeverSharesAPageWithAnythingAtAnyCount() {
    // Every count the reel amendment reached, and one it never did. The gate
    // used to be three; there is no gate now.
    for count in 1...12 {
        let clips = Array(repeating: wide, count: count)
        let packed = plan(clips, video: Set(0..<count), rules: videoSolo)
        #expect(packed.count == count)
        #expect(packed.allSatisfy { $0.shape == .full })
        #expect(packed.flatMap(\.assetIDs) == ids(count))
    }
    // Mixed material: the photographs still pack, the clips still do not.
    let mixed: [Double] = [0.75, 0.75, 0.75, wide, wide, wide]
    let packed = plan(mixed, video: [3, 4, 5], rules: videoSolo)
    #expect(packed.filter { $0.assetIDs.count > 1 }.allSatisfy { page in
        page.assetIDs.allSatisfy { Int($0)! < 3 }
    })
    #expect(packed.filter { $0.assetIDs.count == 1 }.count >= 3)
}

@Test
func thePageCeilingCannotReachForAClipEither() {
    // The page ceiling's relaxation was the one path left that could put a
    // clip in a cell without the reel gate, and it retired with the reel on
    // 0822 — there is no configuration of this packer that bands a pair of
    // clips. Its fixture stays as the assertion: eight squares and two wide
    // clips, which the ceiling used to buy back a swipe on.
    let aspects = Array(repeating: 1.0, count: 8) + [wide, wide]
    let packed = plan(aspects, video: [8, 9], rules: videoSolo)
    // The eight squares stack in pairs — 898pt of a 956pt page — and the two
    // clips take a page each, which is the whole assertion.
    for index in [8, 9] {
        let holder = packed.first { $0.assetIDs.contains(String(index)) }
        #expect(holder?.assetIDs.count == 1)
        #expect(holder?.shape == .full)
    }
    #expect(packed.flatMap(\.assetIDs) == ids(10))
}

@Test
func theWideClipWindowIsTheRollsOwnFrameAndNeverDeeper() {
    // 3,267 of his 15,445 assets are 0.7500 and the median of his 319 solo
    // pages is 0.614 — the same number twice, because 0.4603 / 0.75 = 0.614.
    #expect(abs(SoloClipPage.rollSoloShape - 0.75) < 1e-9)
    #expect(abs(SoloClipPage.fillFloor() - 0.614) < 0.001)

    let clip = TemplateFrame(aspect: 16.0 / 9)
    let window = SoloClipPage.window(frame: clip, isVideo: true)
    #expect(window != nil)
    // The page covers the roll's own page exactly — the shallowest crop that
    // reaches it, and not one pixel deeper.
    #expect(abs((window?.fill ?? 0) - SoloClipPage.fillFloor()) < 1e-9)
    // Full width, and CENTRED ON THE STAGE since 0822 — the one answer every
    // block in the feed gives to "where does the picture begin". It was the
    // page's own centre once and a top anchor after that, and both were a
    // separate answer for the one page shape that has no cells.
    #expect(abs((window?.rect.width ?? 0) - 1) < 1e-9)
    #expect(abs((window?.rect.x ?? 1)) < 1e-9)
    #expect(abs((window?.rect.y ?? 0) - PageMetrics.blockTop(
        blockHeight: (window?.rect.height ?? 0) * PageMetrics.height,
        pageHeight: PageMetrics.height
    ) / PageMetrics.height) < 1e-9)
    // The crop keeps the clip's whole HEIGHT: a wide frame is only ever cut
    // across, which is why no face can be cut vertically.
    #expect(abs((window?.crop.height ?? 0) - 1) < 1e-9)
    #expect(abs((window?.crop.width ?? 0) - (0.75 / (16.0 / 9))) < 1e-6)
}

@Test
func theWindowIsAskedByFillAndSoNeverMeetsAPhotographOrATallClip() {
    // A PHOTOGRAPH IS NEVER TOUCHED, whatever its shape. The 19 landscape
    // solo photograph pages on his roll sit at 0.345 — the same arithmetic and
    // not the same question, because he framed those.
    #expect(SoloClipPage.window(
        frame: TemplateFrame(aspect: 4.0 / 3), isVideo: false
    ) == nil)
    #expect(SoloClipPage.window(
        frame: TemplateFrame(aspect: 0.75), isVideo: false
    ) == nil)
    // A 9:16 clip covers 0.818, above the roll's own page, so the rule never
    // looks at one — and a SQUARE clip covers 0.460 and is in. Neither is
    // named anywhere: the trigger is the fill.
    #expect(SoloClipPage.window(
        frame: TemplateFrame(aspect: 9.0 / 16), isVideo: true
    ) == nil)
    #expect(SoloClipPage.window(
        frame: TemplateFrame(aspect: 1.0), isVideo: true
    ) != nil)
    // Past `panorama` a frame is measured on area alone — its shape IS the
    // picture — and the same sentence forbids cropping one into a portrait.
    #expect(SoloClipPage.window(
        frame: TemplateFrame(aspect: PageMetrics.panorama + 0.01), isVideo: true
    ) == nil)
}

@Test
func aWindowThatWouldCutAFaceIsRefusedAndTheClipKeepsTodaysPage() {
    // Measured on his evening feed: 39 of the 50 wide clips it delivers take
    // the window; 11 refuse it because their faces are spread across the frame
    // — four people at 0.37…0.90, a close-up 0.47 of the frame wide — and for
    // those the wide frame IS the composition. Vision reports bottom-left, so
    // these are built the way the device persists them.
    func clip(faces: [NormalizedRect]) -> TemplateFrame {
        TemplateFrame(
            aspect: 16.0 / 9,
            hint: TemplateCropHint(CropHint(
                frame: .fullBleed9x16, preferredRect: nil, faceRects: faces
            ))
        )
    }
    // One face in the middle: the 0.422-wide window holds it.
    #expect(SoloClipPage.window(
        frame: clip(faces: [NormalizedRect(
            x: 0.44, y: 0.35, width: 0.10, height: 0.20
        )]),
        isVideo: true
    ) != nil)
    // Two people at the edges: no 0.422-wide window holds both, so the clip
    // keeps the page it has today rather than losing one of them.
    #expect(SoloClipPage.window(
        frame: clip(faces: [
            NormalizedRect(x: 0.12, y: 0.40, width: 0.08, height: 0.16),
            NormalizedRect(x: 0.78, y: 0.40, width: 0.08, height: 0.16),
        ]),
        isVideo: true
    ) == nil)
    // A single face wider than the window is refused for the same reason.
    #expect(SoloClipPage.window(
        frame: clip(faces: [NormalizedRect(
            x: 0.28, y: 0.05, width: 0.47, height: 0.84
        )]),
        isVideo: true
    ) == nil)
    // And the window SLIDES onto an off-centre face rather than refusing it:
    // the same crop solver every composed slot uses, at a different cap.
    let offCentre = SoloClipPage.window(
        frame: clip(faces: [NormalizedRect(
            x: 0.10, y: 0.40, width: 0.08, height: 0.16
        )]),
        isVideo: true
    )
    #expect(offCentre != nil)
    #expect((offCentre?.crop.x ?? 1) < 0.10)
}

@Test
func theTemplateCropCapIsUntouchedByTheOneCallerThatLowersIt() {
    // A composed slot's cap is `PageMetrics.cropCap` and nothing here may move
    // it: the same call with no argument still refuses a crop past 0.86.
    let wideFrame = TemplateFrame(aspect: 16.0 / 9)
    #expect(TemplateCropSolver.window(
        frame: wideFrame, slotAspect: 0.75
    ) == nil)
    #expect(TemplateCropSolver.window(
        frame: wideFrame, slotAspect: 0.75, minimumKeep: 0
    ) != nil)
    #expect(TemplateCropSolver.window(
        frame: wideFrame, slotAspect: 16.0 / 9 * 0.9
    ) != nil)
}
