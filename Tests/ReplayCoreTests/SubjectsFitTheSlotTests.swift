import Foundation
import Testing
@testable import ReplayCore

/// A slot that cannot show a photograph's subjects is refused, for everything a frame
/// offers as a subject and not only faces.
///
/// A row of people under the face floor is evidenced only by the attention box over it.
/// So `TemplateFrame.subjectRects` is the faces where there are faces, the salient boxes
/// where there are none, and the frame itself where nothing was measured
/// (`template.subjectsFitTheSlot`). Scenery is the exception: an attention box spanning
/// nearly the whole frame is a landscape and may lose what the crop cap allows
/// (`template.sceneryMaySpanTheSlot`).
@Suite("Subjects fit the slot")
struct SubjectsFitTheSlotTests {

    private func asset(
        _ id: String, _ width: Int, _ height: Int, second: Double,
        video: Bool = false
    ) -> AssetRecord {
        AssetRecord(
            stableID: id,
            creationDate: Date(timeIntervalSince1970: 1_700_000_000 + second),
            mediaType: video ? .video : .photo,
            pixelWidth: width, pixelHeight: height
        )
    }

    private func plan(
        _ assets: [AssetRecord],
        frame: @escaping (AssetRecord) -> TemplateFrame,
        archetype: PostArchetype = .montage
    ) -> [PlannedPage] {
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.stableID, $0) })
        let spec = PostSpec(
            id: "p", archetype: archetype,
            orderedAssetIDs: assets.map(\.stableID),
            cropRects: [:], videoTrims: [:],
            headline: "h", subhead: "s", trackID: "t", seed: 1,
            provenance: PostProvenance(
                lens: .outing, clusterID: "c", candidateID: "cand"
            ),
            cohesionScore: 1
        )
        return FeedPagePlanner.plan(
            posts: [spec], assetsByID: byID,
            templateFrame: { id in byID[id].map(frame) }
        )[0]
    }

    // -----------------------------------------------------------------------
    // The crop solver's half: the band is the faces where there are faces, and
    // the salient boxes where there are none.

    @Test("a salient band wider than the window refuses the slot")
    func salientBandRefusesAWindowItCannotFit() {
        // A row of people at the back of a stand, seen only by the attention box.
        let spread = TemplateFrame(
            aspect: 3.0 / 2.0,
            hint: TemplateCropHint(
                salientRects: [NormalizedRect(
                    x: 0.01, y: 0.30, width: 0.97, height: 0.34
                )]
            )
        )
        // A 3:4 slot keeps half the width of a 3:2 frame; the band needs 0.97.
        #expect(TemplateCropSolver.window(
            frame: spread, slotAspect: 0.75, minimumKeep: 0, subjectBand: true
        ) == nil)
        // Ablated, the band is the faces alone, and this frame has none.
        #expect(TemplateCropSolver.window(
            frame: spread, slotAspect: 0.75, minimumKeep: 0, subjectBand: false
        ) != nil)
        // A slot at the frame's own shape keeps all of it.
        let whole = TemplateCropSolver.window(
            frame: spread, slotAspect: 1.5, minimumKeep: 0, subjectBand: true
        )
        #expect(whole?.rect.width == 1)

        // A concentrated band is not refused: the rule is about spread.
        let tight = TemplateFrame(
            aspect: 3.0 / 2.0,
            hint: TemplateCropHint(
                salientRects: [NormalizedRect(
                    x: 0.40, y: 0.35, width: 0.20, height: 0.30
                )]
            )
        )
        #expect(TemplateCropSolver.window(
            frame: tight, slotAspect: 0.75, minimumKeep: 0, subjectBand: true
        ) != nil)
    }

    /// 4:3 in a square-ish slot, inside the crop cap, with one box over `rect`.
    private func windowInsideTheCap(
        salient: NormalizedRect? = nil, face: NormalizedRect? = nil
    ) -> TemplateCropSolver.Window? {
        let frame = TemplateFrame(
            aspect: 3.0 / 4.0,
            hint: TemplateCropHint(
                faceRects: face.map { [$0] } ?? [],
                salientRects: salient.map { [$0] } ?? []
            )
        )
        return TemplateCropSolver.window(
            frame: frame, slotAspect: 0.75 / 0.88, subjectBand: true
        )
    }

    @Test("scenery that fills the frame may lose what the crop cap allows")
    func sceneryIsNotRefused() throws {
        let vista = NormalizedRect(x: 0.02, y: 0.02, width: 0.96, height: 0.93)
        let window = try #require(windowInsideTheCap(salient: vista))
        #expect(window.keep >= PageMetrics.cropCap)
        // It still says where to look: high in the frame here.
        #expect(window.rect.y < 0.06)
        // The same box over a face is a face's business, and a face refuses.
        #expect(windowInsideTheCap(face: vista) == nil)
    }

    @Test("a subject the window can hold is held whole")
    func aSubjectInsideTheCapIsNeverCut() throws {
        // Hard against the foot of the frame, so a centred window would cut it.
        let low = NormalizedRect(x: 0.2, y: 0.40, width: 0.5, height: 0.60)
        let window = try #require(windowInsideTheCap(salient: low))
        #expect(window.rect.y <= low.y)
        #expect(window.rect.y + window.rect.height >= low.y + low.height - 1e-6)
    }

    @Test("where nothing was measured the band is the frame and nothing moves")
    func noGeometryIsNoNewRefusal() {
        // With no salient boxes nothing changes: the crop cap already says the frame's shape
        // fits the slot.
        for aspect in [0.5625, 0.75, 1.0, 1.3333, 1.5, 1.7778] {
            let bare = TemplateFrame(aspect: aspect)
            for slot in [0.5, 0.75, 1.0, 1.5, 2.0] {
                let window = TemplateCropSolver.window(
                    frame: bare, slotAspect: slot, subjectBand: true
                )
                let keep = aspect > slot ? slot / aspect : aspect / slot
                #expect((window != nil) == (keep >= PageMetrics.cropCap - 1e-9))
            }
        }
    }

    @Test("a face still wins the band, and is still never cut")
    func facesOutrankSalientBoxes() {
        // `subjectRects` is faces or salient, never their union, so a box over a body cannot
        // drag the window off a head.
        let portrait = TemplateFrame(
            aspect: 3.0 / 4.0,
            hint: TemplateCropHint(
                faceRects: [NormalizedRect(
                    x: 0.40, y: 0.10, width: 0.20, height: 0.15
                )],
                salientRects: [NormalizedRect(
                    x: 0.02, y: 0.05, width: 0.96, height: 0.90
                )]
            )
        )
        let window = TemplateCropSolver.window(
            frame: portrait, slotAspect: 0.75 / 0.86, subjectBand: true
        )
        #expect(window != nil)
        // The face is whole inside it, which the 0.96-wide body box would have
        // refused had it joined.
        if let rect = window?.rect {
            #expect(rect.x <= 0.40 + 1e-6)
            #expect(rect.x + rect.width >= 0.60 - 1e-6)
        }
    }

    // -----------------------------------------------------------------------
    // What a refusal costs, and what it must never cost.

    /// Two 2304x1536 group shots, nine faces each, spanning 0.997 and 0.841 of the width.
    /// Padded, neither fits the 0.860 a stack-of-two slot keeps of a 3:2 frame.
    private var levisPair: [TemplateFrame] {
        [
            TemplateFrame(
                aspect: 2304.0 / 1536.0,
                hint: TemplateCropHint(faceRects: [
                    NormalizedRect(x: 0.008, y: 0.152, width: 0.06, height: 0.09),
                    NormalizedRect(x: 0.945, y: 0.300, width: 0.06, height: 0.09),
                ])
            ),
            TemplateFrame(
                aspect: 2304.0 / 1536.0,
                hint: TemplateCropHint(faceRects: [
                    NormalizedRect(x: 0.017, y: 0.078, width: 0.06, height: 0.09),
                    NormalizedRect(x: 0.798, y: 0.500, width: 0.06, height: 0.09),
                ])
            ),
        ]
    }

    @Test("a split that makes no photograph bigger is not taken")
    func aSplitHasToEarnItsSwipe() {
        // Both frames are refused by every two-frame template. A `band` cell is the full page
        // width, so splitting draws each at the same size and only costs a swipe. A split must
        // make at least one photograph bigger.
        let assets = [
            asset("a0", 2304, 1536, second: 0),
            asset("a1", 2304, 1536, second: 26),
        ]
        let pair = levisPair
        #expect(PageTemplateLibrary.candidates(pair).isEmpty)
        let pages = plan(assets, frame: {
            $0.stableID == "a0" ? pair[0] : pair[1]
        })
        #expect(pages.count == 1)
        #expect(pages[0].assetIDs.count == 2)
        #expect(pages[0].composition == nil)
        // The page keeps the packer's own fill: two 3:2 frames aspect-fit cover 0.614.
        #expect(abs(pages[0].fill - 0.614) < 0.01)
    }

    @Test("a split that does make a photograph bigger is still taken")
    func aSplitThatEarnsItsSwipeSurvives() {
        // The same pair cut from a different page:
        //
        //   band: one column, each photograph is 440x293 either way, so no swipe is spent.
        //   tiles: two columns, a photograph is drawn 211x141; alone it is 440x293, so the
        //   split earns its swipe.
        let pair = levisPair
        let geometry: (String) -> FrameGeometry? = { _ in
            FrameGeometry(aspect: 2304.0 / 1536.0, isVideo: false)
        }
        let parts = [
            FeedPageComposer.ComposedPart(count: 1, composition: nil),
            FeedPageComposer.ComposedPart(count: 1, composition: nil),
        ]
        func page(_ shape: PageShape) -> PlannedPage {
            PlannedPage(
                shape: shape, assetIDs: ["a0", "a1"], firstFrameIndex: 0,
                fill: 0, composition: nil
            )
        }
        #expect(!FeedPagePlanner.splitEarnsItsSwipe(
            page: page(.band), frames: pair, parts: parts,
            geometry: geometry, pageAspect: PageShape.referencePageAspect
        ))
        #expect(FeedPagePlanner.splitEarnsItsSwipe(
            page: page(.tiles), frames: pair, parts: parts,
            geometry: geometry, pageAspect: PageShape.referencePageAspect
        ))
    }

    @Test("a refusal cuts a page and never a post")
    func refusalsChangeNoMembership() {
        // A refusal costs a swipe, never a photograph: the same five in the same order.
        let assets = (0..<5).map {
            asset("a\($0)", 2304, 1536, second: Double($0) * 20)
        }
        let pair = levisPair
        let frame: (AssetRecord) -> TemplateFrame = {
            $0.stableID.hasSuffix("1") || $0.stableID.hasSuffix("3")
                ? pair[1] : pair[0]
        }
        let pages = plan(assets, frame: frame)
        #expect(pages.flatMap(\.assetIDs) == assets.map(\.stableID))
        // Every page is drawn through the packer's cells, since no template holds these frames.
        #expect(pages.allSatisfy { $0.composition == nil })
    }
}
