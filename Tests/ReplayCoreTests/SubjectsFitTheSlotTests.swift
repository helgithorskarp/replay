import Foundation
import Testing
@testable import ReplayCore

/// A SLOT THAT CANNOT SHOW A PHOTOGRAPH'S SUBJECTS IS REFUSED — said about the
/// whole of what a frame offers as a subject rather than about faces alone.
///
/// The owner judged two pages of his Levi's Stadium night — a wide group shot
/// each, people cut at both edges — and said "both are cutting a lot of people
/// away… it's mostly a miss and awkward". THAT CROP NEVER EXISTED: the audit
/// sheet cover-cropped a page the pipeline draws aspect-fit, whole (see
/// `Tools/loop/render-pages.py`, which replaced it the same night). The composed
/// path could not have drawn it either — those frames carry nine to eleven
/// faces across 0.84…0.997 of the width and every template refused them.
///
/// What the refusal cannot see is a row of people UNDER the face floor, and
/// the only evidence they are there is the attention box over them. So the
/// band is `TemplateFrame.subjectRects`: the faces where there are faces, the
/// salient boxes where there are none, and the frame itself — which is the
/// crop cap, unchanged — where nothing was ever measured. Behind
/// `template.subjectsFitTheSlot`.
///
/// The one exception is scenery. An attention box that spans nearly the whole
/// frame is a landscape, not a person at its edge, and it may lose what the
/// crop cap allows. Behind `template.sceneryMaySpanTheSlot`.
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
    // THE CROP SOLVER'S HALF: the band is the faces where there are faces, and
    // the salient boxes where there are none.

    @Test("a salient band wider than the window refuses the slot")
    func salientBandRefusesAWindowItCannotFit() {
        // A row of people at the back of a stand is under Vision's face floor,
        // and the only evidence they are there is the attention box over them.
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
        // Ablated, the band is the faces alone — this frame has none — and the
        // window is the one the tree drew before tonight.
        #expect(TemplateCropSolver.window(
            frame: spread, slotAspect: 0.75, minimumKeep: 0, subjectBand: false
        ) != nil)
        // A slot at the frame's own shape keeps all of it and is legal.
        let whole = TemplateCropSolver.window(
            frame: spread, slotAspect: 1.5, minimumKeep: 0, subjectBand: true
        )
        #expect(whole?.rect.width == 1)

        // A CONCENTRATED band is not refused anything: the law is about the
        // spread of the subject, never about having one.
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
        // The whole of the law's cost on a roll whose signals predate salient
        // boxes: the crop cap already says the frame's own shape fits the slot.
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
        // `subjectRects` is faces-or-salient, never their union, so a salient
        // box over somebody's body cannot drag the window off their head.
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
    // WHAT A REFUSAL COSTS, and what it must never cost.

    /// THE OWNER'S OWN TWO FRAMES, by their real geometry: 2304x1536 group
    /// shots taken 26 s apart, nine detected faces each, spanning 0.997 and
    /// 0.841 of the width. Padded, neither band fits the 0.860 a STACK-2 slot
    /// keeps of a 3:2 frame, so every two-frame template refuses them.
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
        // THE 0821 DEBT, PAID. Both of these frames are refused by every
        // two-frame template — nine faces across 0.84…0.997 of the width — and
        // until tonight that refusal spent a swipe for nothing: a `band` cell
        // is the full width of the page, so each 3:2 photograph is drawn at
        // exactly the size it would have on a page of its own. Two pages, the
        // same two pictures, the same two sizes, and one more swipe.
        //
        // The rule is arithmetic with no constant in it: a split happens when
        // it makes at least one photograph BIGGER. Here it makes none.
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
        // And the page keeps the packer's own fill for the shape it kept —
        // a band of two 3:2 frames, aspect-fit, covers 0.614 of the page.
        #expect(abs(pages[0].fill - 0.614) < 0.01)
    }

    @Test("a split that does make a photograph bigger is still taken")
    func aSplitThatEarnsItsSwipeSurvives() {
        // The other side of the same rule, and the reason it is a comparison
        // rather than a ban. The two frames are the same refused pair; only
        // the page they are cut out of differs.
        //
        //   BAND — one column, so a cell is already the full width of the
        //   page. Each 3:2 photograph is drawn 440x293 whether it shares the
        //   page or owns it. Nothing to gain, so no swipe is spent.
        //   TILES — two columns, so a cell is 211pt wide and a photograph in
        //   it is drawn 211x141. A page of its own draws it 440x293, four
        //   times the picture. That split earns its swipe.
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
        // Placement only: a refusal costs a swipe, never a photograph — and
        // now that a swipe has to be earned, it costs fewer swipes too. The
        // membership half of the contract is what this pins: the same five
        // photographs, in the same order, however the pages fall.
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
        // Every page is drawn through the packer's own cells: no template can
        // hold these frames at any arity, which is the refusal working.
        #expect(pages.allSatisfy { $0.composition == nil })
    }
}
