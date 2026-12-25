import Foundation
import Testing
@testable import ReplayCore

/// The template library's contracts as tests.
///
/// The library was designed in Python
/// (`Tools/loop/work/run-0806/recon/templates/FINAL/`), which `replay-pagelab`
/// checks the port against. These are the invariants a rendered sheet cannot
/// show: a crop cap that holds by construction, a face that is never cut, a
/// page that is not dimmed to make room for the wordmark, and a ledger that
/// gives the same feed the same pages every time.
@Suite("Page templates")
struct PageTemplateTests {

    private func portraits(_ count: Int) -> [TemplateFrame] {
        (0..<count).map { _ in TemplateFrame(aspect: 3.0 / 4.0) }
    }

    private func landscapes(_ count: Int) -> [TemplateFrame] {
        (0..<count).map { _ in TemplateFrame(aspect: 4.0 / 3.0) }
    }

    @Test("the vocabulary is two collages and neither can be ragged")
    func libraryIsDistinct() {
        // Two: the full-width stack belongs to the packer, not the library.
        #expect(PageTemplateLibrary.all.count == 2)
        #expect(Set(PageTemplateLibrary.all.map(\.name))
            == ["PAIR-2", "QUAD-4"])
        // No ragged page: solve every template over frames of one aspect, which
        // leaves only the page's structure, and count the column widths.
        for aspect in [0.75, 1.0, 4.0 / 3] {
            for template in PageTemplateLibrary.all {
                let frames = Array(
                    repeating: TemplateFrame(aspect: aspect),
                    count: template.frameCount
                )
                guard let solved = TemplateSolver.evaluate(template, frames: frames)
                else { continue }
                var widths: [Double] = []
                for width in solved.rects.map(\.width).sorted()
                where widths.last.map({ abs(width - $0) > 1 }) ?? true {
                    widths.append(width)
                }
                // One width: every row is `1|1`, so there is no hero band.
                #expect(
                    widths.count == 1,
                    "\(template.name) draws \(widths.count) tile widths at \(aspect)"
                )
            }
        }
        // The quad covers enough of the page and crops no more than it must:
        // four 3:4 portraits come to 630pt and keep 92%, since a taller block
        // is a deeper crop that the face solver would refuse more often.
        let quad = TemplateSolver.evaluate(
            PageTemplateLibrary.all.first { $0.name == "QUAD-4" }!,
            frames: portraits(4)
        )
        #expect((quad?.keep ?? 0) > PageMetrics.cropCap + 0.04)
        #expect(abs((quad?.fill ?? 0) - SoloClipPage.fillFloor()) < 1e-3)
        let block = (quad?.rects.map { $0.y + $0.height }.max() ?? 0)
            - (quad?.rects.map(\.y).min() ?? 0)
        // Against the page the cards have: as much smaller as their margin.
        let share = 1 - 2 * (quad?.template.margin ?? 0) / PageMetrics.width
        #expect(block > PageMetrics.stageHeight * 0.85 * share)
        #expect(block <= PageMetrics.stageHeight + 1e-6)
    }

    @Test("photographs side by side stand inside the margin, evenly")
    func cardsKeepTheMargin() throws {
        let margin = RuleSwitches.isDisabled("template.cardsKeepTheMargin")
            ? 0 : PageMetrics.seam
        for template in PageTemplateLibrary.all {
            let solved = try #require(TemplateSolver.evaluate(
                template, frames: portraits(template.frameCount)
            ))
            let left = solved.rects.map(\.x).min() ?? -1
            let right = solved.rects.map { $0.x + $0.width }.max() ?? 0
            #expect(abs(left - margin) < 1e-6)
            #expect(abs(PageMetrics.width - right - margin) < 1e-6)
            // As much between two cards as around them.
            let first = solved.rects[0], second = solved.rects[1]
            #expect(
                abs(second.x - first.x - first.width - PageMetrics.seam) < 1e-6
            )
            // Nothing touches the glass, so nothing has a square corner left.
            if margin > 0, !RuleSwitches.isDisabled("template.roundedSlots") {
                for rect in solved.rects {
                    let corners = SlotCorners.of(rect)
                    #expect(corners.topLeading > 0 && corners.topTrailing > 0)
                    #expect(corners.bottomLeading > 0 && corners.bottomTrailing > 0)
                }
            }
        }
        // A photograph the whole width of the page has no margin at all.
        #expect(PageTemplate("STACK-2", "1 / 1").margin == 0)
    }

    @Test("every page is centred on the stage, and there is no second state")
    func everyPageIsCentredOnTheStage() {
        // The block's centre is the stage's centre on every page and arity:
        // the gap above the block inside the stage equals the gap below it.
        var pages = 0
        for count in 2...12 {
            for aspects in [[0.75], [4.0 / 3], [1.0], [0.75, 4.0 / 3]] {
                let frames = (0..<count).map {
                    TemplateFrame(aspect: aspects[$0 % aspects.count])
                }
                for template in PageTemplateLibrary.all
                where template.frameCount == count {
                    guard let solved = TemplateSolver.evaluate(
                        template, frames: frames
                    ) else { continue }
                    let top = solved.rects.map(\.y).min() ?? -1
                    let bottom = solved.rects.map { $0.y + $0.height }.max() ?? 0
                    #expect(
                        abs(top - PageMetrics.blockTop(
                            blockHeight: bottom - top,
                            pageHeight: PageMetrics.height
                        )) < 1e-6,
                        "\(template.name) starts at \(top)"
                    )
                    #expect(
                        abs((top - PageMetrics.stageTop)
                            - (PageMetrics.stageBottom - bottom)) < 1e-6,
                        "\(template.name) is off centre"
                    )
                    // A collage is capped at the stage, so it never bleeds and
                    // never reaches the caption.
                    #expect(top >= PageMetrics.stageTop - 1e-6)
                    #expect(bottom <= PageMetrics.stageBottom + 1e-6)
                    pages += 1
                }
            }
        }
        #expect(pages > 0)
    }

    @Test("every solved page keeps at least 86% of both axes, on every frame")
    func cropCapHoldsByConstruction() {
        for template in PageTemplateLibrary.all {
            // Both collages are portrait shapes; a landscape in one is refused
            // by the cell test rather than cropped into a portrait.
            let frames = portraits(template.frameCount)
            guard let evaluation = TemplateSolver.evaluate(
                template, frames: frames
            ) else { continue }
            #expect(evaluation.keep >= PageMetrics.cropCap - 1e-9)
            for crop in evaluation.crops {
                #expect(min(crop.width, crop.height) >= PageMetrics.cropCap - 1e-9)
            }
        }
    }

    @Test("no composition is ever drawn through a face")
    func facesAreNeverIntersected() {
        // A face low and left in the frame, in Vision's own space.
        let hint = TemplateCropHint(CropHint(
            frame: .fullBleed9x16,
            faceRects: [NormalizedRect(x: 0.05, y: 0.1, width: 0.3, height: 0.22)]
        ))
        let frames = (0..<4).map { _ in
            TemplateFrame(aspect: 3.0 / 4.0, hint: hint)
        }
        var seen = 0
        for template in PageTemplateLibrary.all where template.frameCount == 4 {
            guard let evaluation = TemplateSolver.evaluate(
                template, frames: frames
            ) else { continue }
            seen += 1
            for crop in evaluation.crops {
                for face in hint.faceRects {
                    #expect(face.x >= crop.x - 1e-6)
                    #expect(face.y >= crop.y - 1e-6)
                    #expect(face.x + face.width <= crop.x + crop.width + 1e-6)
                    #expect(face.y + face.height <= crop.y + crop.height + 1e-6)
                }
            }
        }
        #expect(seen > 0)
    }

    @Test("no photograph is dimmed by more than 0.185 of the top scrim")
    func theShadeCeilingIsEnforced() {
        for template in PageTemplateLibrary.all {
            guard let evaluation = TemplateSolver.evaluate(
                template, frames: portraits(template.frameCount)
            ) else { continue }
            for rect in evaluation.rects {
                #expect(
                    PageMetrics.topShade(y: rect.y, height: rect.height)
                        <= PageMetrics.shadeCeiling + 1e-9
                )
            }
        }
    }

    @Test("a page's rectangles tile the block with 7pt seams and no overlap")
    func rectanglesNeverOverlap() {
        for template in PageTemplateLibrary.all {
            guard let evaluation = TemplateSolver.evaluate(
                template, frames: portraits(template.frameCount)
            ) else { continue }
            let rects = evaluation.rects
            for i in rects.indices {
                #expect(rects[i].width >= PageMetrics.minimumCellWidth - 1e-6)
                #expect(rects[i].area >= PageMetrics.minimumCellArea - 1e-6)
                #expect(rects[i].x >= -1e-6)
                #expect(rects[i].x + rects[i].width <= PageMetrics.width + 1e-6)
                #expect(rects[i].y >= evaluation.head - 1e-6)
                #expect(
                    rects[i].y + rects[i].height
                        <= PageMetrics.height - evaluation.foot + 1e-6
                )
                for j in rects.indices where j > i {
                    let overlapX = min(rects[i].x + rects[i].width,
                                       rects[j].x + rects[j].width)
                        - max(rects[i].x, rects[j].x)
                    let overlapY = min(rects[i].y + rects[i].height,
                                       rects[j].y + rects[j].height)
                        - max(rects[i].y, rects[j].y)
                    #expect(min(overlapX, overlapY) <= 1e-6)
                }
            }
        }
    }

    @Test(
        "the mount is one flat colour under the scrims, on every phone",
        arguments: [(956.0, 0.0), (844.0, 0.0), (667.0, 0.0), (956.0, 120.0)]
    )
    func theMountCompositesFlat(pageHeight: Double, captionGrowth: Double) {
        // A warm room.
        let mount = PlateColor.derived(from: [[0.20, 0.16, 0.12]])
        // The scrims fade away while the reader holds the page.
        for strength in [1, 0.5, 0] {
            for y in stride(from: 0.0, through: pageHeight, by: 7) {
                let painted = mount.painted(
                    at: y, pageHeight: pageHeight, captionGrowth: captionGrowth,
                    scrimStrength: strength
                )
                let clear = 1 - strength * PageMetrics.scrimAlpha(
                    at: y, pageHeight: pageHeight, captionGrowth: captionGrowth
                )
                #expect(abs(painted.red * clear - mount.red) < 0.005)
                #expect(abs(painted.green * clear - mount.green) < 0.005)
                #expect(abs(painted.blue * clear - mount.blue) < 0.005)
            }
        }
        // The room's hue, with its brightness thrown away.
        #expect(mount.red > mount.blue)
        // And an unknown colour is a neutral mount, never a black one.
        #expect(PlateColor.neutral.red > 0.15)
    }

    @Test("no photograph gives a loud mount", arguments: [
        [0.3, 0.0, 0.0], [0.0, 0.0, 0.3], [0.2, 0.0, 0.3], [0.4, 0.15, 0.0],
        [0.0, 0.3, 0.0], [0.3, 0.3, 0.3],
    ])
    func theMountIsAlwaysDark(mean: [Double]) {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let mount = PlateColor.derived(from: [mean])
        let light = [mount.red, mount.green, mount.blue].map(linear)
        #expect(light.max()! <= PageMetrics.plateLevel * PageMetrics.plateChannelCap + 1e-6)
        // Every mount is as dark as every other one.
        let luminance = 0.2126 * light[0] + 0.7152 * light[1] + 0.0722 * light[2]
        #expect(abs(luminance - PageMetrics.plateLevel) < 1e-6)
        // And the strongest channel is still the photograph's own.
        #expect(light[mean.firstIndex(of: mean.max()!)!] == light.max()!)
    }

    @Test("white type reads at 4.5 to 1 over a white photograph", arguments: [0.0, 90.0])
    func theCaptionReadsOverWhite(captionGrowth: Double) {
        for y in stride(
            from: PageMetrics.captionTop - captionGrowth,
            through: PageMetrics.copyBottom, by: 1
        ) {
            let grey = 1 - PageMetrics.scrimAlpha(at: y, captionGrowth: captionGrowth)
            let light = grey <= 0.04045
                ? grey / 12.92 : pow((grey + 0.055) / 1.055, 2.4)
            #expect(1.05 / (light + 0.05) >= 4.5, "\(y)")
        }
    }

    @Test("every planned page has a mount in its own photographs' hue")
    func everyPageHasAMount() {
        let ids = ["a", "b", "c"]
        let assets = Dictionary(uniqueKeysWithValues: ids.enumerated().map {
            ($1, AssetRecord(
                stableID: $1,
                creationDate: Date(timeIntervalSince1970: Double($0) * 60),
                mediaType: .photo, pixelWidth: 3000, pixelHeight: 4000
            ))
        })
        func post(_ id: String) -> PostSpec {
            PostSpec(
                id: id, archetype: .heroShot, orderedAssetIDs: [id],
                cropRects: [:], videoTrims: [:], headline: "h", subhead: "s",
                trackID: "t", seed: 1,
                provenance: PostProvenance(
                    lens: .outing, clusterID: "c", candidateID: id
                ),
                cohesionScore: 1
            )
        }
        let means = ["a": [0.3, 0.1, 0.05], "b": [0.05, 0.1, 0.3]]
        let pages = FeedPagePlanner.plan(
            posts: ids.map(post), assetsByID: assets,
            templateFrame: {
                TemplateFrame(aspect: 0.75, hint: nil, meanLinearRGB: means[$0])
            }
        ).flatMap { $0 }
        #expect(pages.count == 3)
        #expect(pages[0].mount.red > pages[0].mount.blue)
        #expect(pages[1].mount.blue > pages[1].mount.red)
        #expect(pages[2].mount == .neutral)
    }

    @Test("the same feed always gets the same pages")
    func theLedgerIsDeterministic() {
        func walk() -> [String] {
            var composer = FeedPageComposer()
            var out: [String] = []
            for _ in 0..<8 {
                composer.beginPost()
                for _ in 0..<2 {
                    if let composition = composer.compose(portraits(4)) {
                        out.append(composition.templateName)
                    }
                }
            }
            return out
        }
        let first = walk()
        #expect(first.count == 16)
        #expect(first == walk())
        // The same photographs get the same page wherever they are in the feed.
        #expect(Set(first) == ["QUAD-4"])
        // The penalty for repeating the previous template only orders
        // candidates; it must never leave a page without one.
        for count in 2...12 {
            for frames in [portraits(count), landscapes(count)] {
                let free = PageTemplateLibrary.choose(
                    frames: frames, previousTemplate: nil
                )
                guard let free else { continue }
                let charged = PageTemplateLibrary.choose(
                    frames: frames, previousTemplate: free.template.name
                )
                #expect(charged != nil)
            }
        }
    }

    @Test("a solo page is never composed and never changes")
    func soloPagesAreUntouched() {
        var composer = FeedPageComposer()
        composer.beginPost()
        #expect(composer.compose(portraits(1)) == nil)
        #expect(composer.plan(portraits(1)).first?.composition == nil)
    }

    @Test("a page nothing can hold is cut into pages the library can hold")
    func refusalSplitsRatherThanGuesses() {
        // A face wider than its photograph (a bad measurement that does occur)
        // cannot be kept whole, so every page holding the frame is refused.
        let impossible = TemplateFrame(
            aspect: 1911.0 / 4032.0,
            hint: TemplateCropHint(CropHint(
                frame: .fullBleed9x16,
                faceRects: [NormalizedRect(
                    x: -0.1306, y: 0.3417, width: 1.1606, height: 0.5486
                )]
            ))
        )
        var frames = portraits(5)
        frames.append(impossible)
        #expect(PageTemplateLibrary.candidates(frames).isEmpty)
        let sizes = PageTemplateLibrary.split(frames)
        #expect(sizes.reduce(0, +) == frames.count)
        #expect(sizes.last == 1)
        var composer = FeedPageComposer()
        composer.beginPost()
        let parts = composer.plan(frames)
        #expect(parts.count > 1)
        #expect(parts.map(\.count).reduce(0, +) == frames.count)
    }

    @Test("packing decides membership and templates never move it")
    func templatesDoNotMovePageMembership() {
        let assets = (0..<8).map { index in
            AssetRecord(
                stableID: "a\(index)",
                creationDate: Date(timeIntervalSince1970: 1_700_000_000
                    + Double(index) * 30),
                pixelWidth: 3024, pixelHeight: 4032
            )
        }
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        let spec = PostSpec(
            id: "p", archetype: .photoDump,
            orderedAssetIDs: assets.map(\.stableID),
            cropRects: [:], videoTrims: [:],
            headline: "h", subhead: "s", trackID: "t", seed: 1,
            provenance: PostProvenance(
                lens: .day, clusterID: "c", candidateID: "cand"
            ),
            cohesionScore: 1
        )
        let packed = spec.pagePlan(
            geometry: FrameGeometryBuilder.geometry(
                assetIDs: spec.orderedAssetIDs, assetsByID: byID
            )
        )
        let planned = FeedPagePlanner.plan(
            posts: [spec], assetsByID: byID,
            templateFrame: { id in
                byID[id].map {
                    TemplateFrame(
                        aspect: Double($0.pixelWidth) / Double($0.pixelHeight)
                    )
                }
            }
        )[0]
        // Every frame still appears exactly once, in the same order. Pages may
        // be CUT by a refusal, which costs a swipe and never a photograph.
        let packedIDs: [String] = packed.flatMap { $0.assetIDs }
        let plannedIDs: [String] = planned.flatMap { $0.assetIDs }
        #expect(packedIDs == plannedIDs)
        #expect(planned.count >= packed.count)
    }
    // -----------------------------------------------------------------------
    // Breathing gutters and rounded corners.

    @Test("one number sets both the gutter and the corner")
    func seamAndCornerAreOneNumber() {
        // One number for the gap and the corner, so the void between four
        // slots is a circle and not a cross of two widths.
        #expect(PageMetrics.cornerRadius(shortSide: 1_000) == PageMetrics.seam)
        // The cap cannot bind on any legal slot, whose short side is at least
        // `minimumCellWidth`.
        #expect(PageMetrics.cornerRadius(shortSide: PageMetrics.minimumCellWidth)
                == PageMetrics.seam)
        // It does bind on a slot narrower than twice the seam.
        #expect(PageMetrics.cornerRadius(shortSide: PageMetrics.seam)
                == PageMetrics.seam / 2)
    }

    @Test("every corner rounds except the page's own four")
    func onlyPageCornersStaySquare() {
        // A page corner stays square: a radius on a bleeding edge would notch
        // it and show the plate through.
        let full = PageRect(
            x: 0, y: 0, width: PageMetrics.width, height: PageMetrics.height
        )
        let corners = SlotCorners.of(full)
        #expect(corners == .square)

        // A slot in the middle of the page rounds all four.
        let middle = PageRect(x: 100, y: 300, width: 200, height: 200)
        let inner = SlotCorners.of(middle)
        #expect(inner.topLeading > 0)
        #expect(inner.topTrailing > 0)
        #expect(inner.bottomLeading > 0)
        #expect(inner.bottomTrailing > 0)

        // The top-left slot of a bleeding grid keeps one corner square.
        let topLeft = PageRect(x: 0, y: 0, width: 200, height: 200)
        let mixed = SlotCorners.of(topLeft)
        #expect(mixed.topLeading == 0)
        #expect(mixed.topTrailing > 0)
        #expect(mixed.bottomLeading > 0)
        #expect(mixed.bottomTrailing > 0)

        // The radius is a fraction of the page's width, so a phone and a sheet
        // of any size draw the same shape.
        #expect(abs(inner.topLeading * PageMetrics.width - PageMetrics.seam) < 1e-9)
    }

    @Test("a composed page carries one corner set per slot")
    func compositionCarriesCorners() {
        var composer = FeedPageComposer()
        composer.beginPost()
        let frames = portraits(4)
        guard let composition = composer.compose(frames) else {
            Issue.record("four portraits compose to nothing")
            return
        }
        #expect(composition.corners.count == composition.rects.count)
        // A page's four corners are the only square ones anywhere on it.
        let square = composition.corners.flatMap {
            [$0.topLeading, $0.topTrailing, $0.bottomLeading, $0.bottomTrailing]
        }.filter { $0 == 0 }
        #expect(square.count <= 4)
        // A composition decoded from before the field draws square, and asking
        // past the end is square rather than a crash.
        #expect(composition.corners(at: composition.rects.count) == .square)
    }

    // -----------------------------------------------------------------------
    // One page: the same page on every phone, and the same membership wherever
    // it is asked.

    /// Three real page sizes: the reference (16 Pro Max), a 16 Pro, and an SE,
    /// whose proportions are 22% off the reference.
    private static let phonePages: [(name: String, width: Double, height: Double)] = [
        ("16 Pro Max", 440, 956), ("16 Pro", 402, 874), ("SE", 375, 667)
    ]

    @Test("a composed slot is never stretched, on any phone")
    func composedSlotsAreNeverStretched() {
        // Every arity the library composes, in both orientations plus a mix,
        // which is what a real page holds and is where a re-crop is most
        // likely to refuse and fall to the aspect-fit floor.
        let sets: [[TemplateFrame]] = [
            portraits(2), portraits(4),
            [TemplateFrame(aspect: 3.0 / 4.0), TemplateFrame(aspect: 4.0 / 3.0),
             TemplateFrame(aspect: 9.0 / 16.0)],
            [TemplateFrame(aspect: 1), TemplateFrame(aspect: 3.0 / 4.0),
             TemplateFrame(aspect: 16.0 / 9.0), TemplateFrame(aspect: 3.0 / 4.0)]
        ]
        var checked = 0
        for frames in sets {
            var composer = FeedPageComposer()
            composer.beginPost()
            guard let reference = composer.compose(frames) else { continue }
            for page in Self.phonePages {
                let fitted = reference.fitted(
                    toPageAspect: page.width / page.height, frames: frames
                )
                #expect(fitted.rects.count == frames.count)
                for index in frames.indices {
                    guard let anisotropy = fitted.anisotropy(
                        at: index, frameAspect: frames[index].aspect,
                        pageWidth: page.width, pageHeight: page.height
                    ) else {
                        Issue.record("no drawn size for slot \(index)")
                        continue
                    }
                    // Zero, not small: a re-cropped slot fills its rectangle
                    // and a fitted one shrinks to its window.
                    #expect(
                        anisotropy < 1e-9,
                        "\(page.name) slot \(index) drawn \(anisotropy) off its own shape"
                    )
                    // And a slot never leaves its page.
                    let rect = fitted.rects[index]
                    #expect(rect.x >= -1e-9 && rect.y >= -1e-9)
                    #expect(rect.x + rect.width <= 1 + 1e-9)
                    #expect(rect.y + rect.height <= 1 + 1e-9)
                    checked += 1
                }
            }
        }
        #expect(checked > 0, "no composition to measure proves nothing")
        // Without the re-fit, a 3:4 photograph in a 3:4 slot drawn on an SE is
        // stretched by the ratio of the two page aspects.
        var composer = FeedPageComposer()
        composer.beginPost()
        if let reference = composer.compose(portraits(4)) {
            let stretched = reference.anisotropy(
                at: 0, frameAspect: 3.0 / 4.0, pageWidth: 375, pageHeight: 667
            ) ?? 0
            #expect(stretched > 0.2, "the SE stretch was measured at ~22%")
        }
    }

    @Test("the reference page is drawn exactly as it always was")
    func referenceAspectIsTheIdentity() {
        var composer = FeedPageComposer()
        composer.beginPost()
        guard let reference = composer.compose(portraits(4)) else {
            Issue.record("four portraits compose to nothing")
            return
        }
        let fitted = reference.fitted(
            toPageAspect: PageShape.referencePageAspect, frames: portraits(4)
        )
        #expect(fitted == reference)
    }

    @Test("page membership is the same in feed order and out of it")
    func pageMembershipIgnoresTheLedger() {
        // `PageLaw` rests on this: which template a page wears depends on the
        // feed before it, but whether it composes does not, because the ledger
        // only re-scores candidates that exist.
        let sets: [[TemplateFrame]] = [
            portraits(2), portraits(4),
            [TemplateFrame(aspect: 3.0 / 4.0), TemplateFrame(aspect: 4.0 / 3.0),
             TemplateFrame(aspect: 9.0 / 16.0)],
            [TemplateFrame(aspect: 1), TemplateFrame(aspect: 3.0 / 4.0),
             TemplateFrame(aspect: 16.0 / 9.0), TemplateFrame(aspect: 3.0 / 4.0)],
            portraits(5), portraits(7), landscapes(6)
        ]
        // A ledger with plenty of history behind it, against a fresh one.
        var warmed = FeedPageComposer()
        for frames in sets + sets {
            warmed.beginPost()
            _ = warmed.plan(frames)
        }
        for frames in sets {
            var fresh = FeedPageComposer()
            fresh.beginPost()
            warmed.beginPost()
            let a = fresh.plan(frames).map(\.count)
            let b = warmed.plan(frames).map(\.count)
            #expect(a == b, "a \(frames.count)-frame page cut differently by history")
        }
    }

    // MARK: - Which photograph gets which slot

    private func faced(
        _ aspect: Double, x: Double, y: Double, size: Double = 0.16
    ) -> TemplateFrame {
        TemplateFrame(aspect: aspect, hint: TemplateCropHint(CropHint(
            frame: .fullBleed9x16,
            faceRects: [NormalizedRect(x: x, y: y, width: size, height: size)]
        )))
    }

    private func salient(
        _ aspect: Double, x: Double, y: Double, w: Double, h: Double
    ) -> TemplateFrame {
        TemplateFrame(aspect: aspect, hint: TemplateCropHint(
            CropHint(frame: .fullBleed9x16),
            salientRects: [NormalizedRect(x: x, y: y, width: w, height: h)]
        ))
    }

    @Test("a face outranks every attention box there is, and a tight box a loose one")
    func subjectClassesDoNotOverlap() {
        // The smallest face on any roll against the tightest possible box.
        let tinyFace = faced(3.0 / 4.0, x: 0.5, y: 0.5, size: 0.01)
        let tightBox = salient(3.0 / 4.0, x: 0.4, y: 0.4, w: 0.01, h: 0.01)
        let looseBox = salient(3.0 / 4.0, x: 0.02, y: 0.02, w: 0.96, h: 0.96)
        let blind = TemplateFrame(aspect: 3.0 / 4.0)
        #expect(tinyFace.subjectValue > tightBox.subjectValue)
        #expect(tightBox.subjectValue > looseBox.subjectValue)
        #expect(looseBox.subjectValue > blind.subjectValue)
        // Vision returns an attention box on every frame, so a wide one is
        // scenery and a tight one is a thing.
        #expect(tightBox.subjectValue > 1.9)
        #expect(looseBox.subjectValue < 1.1)
    }

    @Test("the subject gets the best slot, whatever order it was taken in")
    func theSubjectGetsTheHero() {
        // A quad's cells are equal, so what separates them is the scrim: the
        // bottom row sits in the caption's ramp. The scrim is asked over the
        // subject's band, which is why the face here is low in its frame. The
        // faced portrait is taken last, the bottom-right slot by capture order.
        let frames = [
            TemplateFrame(aspect: 3.0 / 4.0),
            TemplateFrame(aspect: 3.0 / 4.0),
            TemplateFrame(aspect: 3.0 / 4.0),
            faced(3.0 / 4.0, x: 0.40, y: 0.03, size: 0.2)
        ]
        var composer = FeedPageComposer()
        composer.beginPost()
        guard let page = composer.compose(frames) else {
            Issue.record("four portraits did not compose")
            return
        }
        let face = page.rects[3]
        let others = page.rects.enumerated()
            .filter { $0.offset != 3 }.map(\.element)
        #expect(others.contains { $0.y > face.y + 1e-6 },
                "the face was left in the bottom row")
    }

    @Test("a moment run is never shuffled")
    func momentRunsKeepTheirOrder() {
        // Ask the assignment directly: with equal cells a permutation moves no
        // rectangle, so comparing rects would see nothing.
        let frames = [
            TemplateFrame(aspect: 3.0 / 4.0),
            TemplateFrame(aspect: 3.0 / 4.0),
            TemplateFrame(aspect: 3.0 / 4.0),
            faced(3.0 / 4.0, x: 0.40, y: 0.03, size: 0.2)
        ]
        guard let solved = TemplateSolver.evaluate(
            PageTemplateLibrary.all.first { $0.name == "QUAD-4" }!,
            frames: frames
        ) else {
            Issue.record("four portraits did not compose")
            return
        }
        let free = SlotAssignment.order(
            rects: solved.rects, frames: frames,
            groups: [nil, nil, nil, nil], enforceCeiling: false
        )
        // The control moves the face out of the shaded bottom row.
        #expect(free != [0, 1, 2, 3], "the control did not reorder")
        // The same four photographs as one moment: their order is kept. Asked
        // as a preference, since a run that cannot meet the scrim ceiling has
        // no legal order and returns `nil`, and `place` falls back to this.
        let locked = SlotAssignment.order(
            rects: solved.rects, frames: frames,
            groups: ["m0", "m0", "m0", "m0"], enforceCeiling: false
        )
        #expect(locked == [0, 1, 2, 3], "a moment run was reordered")
    }

    @Test("nothing moves when nothing was ever measured")
    func captureOrderSurvivesWithoutEvidence() {
        // Identical, unmeasured frames: the objective is flat, so capture order
        // stands.
        for count in [2, 3, 4, 6] {
            var composer = FeedPageComposer()
            composer.beginPost()
            guard let page = composer.compose(portraits(count)) else { continue }
            guard let direct = TemplateSolver.evaluate(
                PageTemplateLibrary.all.first {
                    $0.name == page.templateName
                }!,
                frames: portraits(count)
            ) else {
                Issue.record("the chosen template did not re-solve")
                continue
            }
            #expect(page.rects == direct.rects.map(\.normalized))
        }
    }

    @Test("a face is never left under a scrim a permutation could have lifted it out of")
    func theSubjectScrimCeilingIsEnforced() {
        // In a quad, a face low in its frame and put in a bottom slot lands
        // under the scrim, so the ceiling has to move it.
        let frames = [
            TemplateFrame(aspect: 3.0 / 4.0),
            TemplateFrame(aspect: 3.0 / 4.0),
            TemplateFrame(aspect: 3.0 / 4.0),
            faced(3.0 / 4.0, x: 0.40, y: 0.03, size: 0.2)
        ]
        var composer = FeedPageComposer()
        composer.beginPost()
        guard let page = composer.compose(frames) else {
            Issue.record("four portraits did not compose")
            return
        }
        for index in page.rects.indices {
            let faces = frames[index].hint?.faceRects ?? []
            guard !faces.isEmpty else { continue }
            let rect = page.rects[index]
            let crop = page.crops[index]
            let slot = PageRect(
                x: rect.x * PageMetrics.width, y: rect.y * PageMetrics.height,
                width: rect.width * PageMetrics.width,
                height: rect.height * PageMetrics.height
            )
            let shade = SlotAssignment.subjectShade(
                frame: frames[index], slot: slot, crop: crop
            )
            #expect(shade <= PageMetrics.subjectShadeCeiling + 1e-9,
                    "a face was left under \(shade) of scrim")
        }
    }

    @Test("the crop solver reports how much air is left around a face")
    func facesAreAFitTermAndNotOnlyARefusal() {
        let middle = faced(3.0 / 4.0, x: 0.42, y: 0.42, size: 0.16)
        let edge = faced(3.0 / 4.0, x: 0.0, y: 0.42, size: 0.16)
        guard let a = TemplateCropSolver.window(frame: middle, slotAspect: 0.75),
              let b = TemplateCropSolver.window(frame: edge, slotAspect: 0.75)
        else {
            Issue.record("a 3:4 frame in a 3:4 slot was refused")
            return
        }
        #expect(a.faceMargin > b.faceMargin)
        #expect(b.faceMargin >= 0)
        // A frame with no face has nothing near an edge.
        let blind = TemplateFrame(aspect: 3.0 / 4.0)
        #expect(TemplateCropSolver.window(
            frame: blind, slotAspect: 0.75
        )?.faceMargin == 1)
    }

    @Test("salient boxes are flipped into the draw space exactly once")
    func salientBoxesFlipWithTheFaces() {
        // Vision reports origin bottom-left; the renderer draws from top-left.
        let hint = TemplateCropHint(
            CropHint(frame: .fullBleed9x16),
            salientRects: [NormalizedRect(
                x: 0.1, y: 0.7, width: 0.2, height: 0.2
            )]
        )
        #expect(hint.salientRects.count == 1)
        #expect(abs(hint.salientRects[0].y - 0.1) < 1e-9)
        #expect(abs(hint.salientRects[0].x - 0.1) < 1e-9)
    }
}
