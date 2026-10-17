import Foundation

// THE PAGE IS NEVER PACKED — and nobody could see it, because nothing computed
// how much of a page a photograph covers.
//
// Measured on the reference feed (`Tools/loop/work/newloop/magic/report.md`):
// 663 pages for 745 frames; the median page is 61% photograph and 39% blurred
// plate of itself; a landscape photograph covers 31% of the screen; 96 of 634
// full pages are landscape bands at or below 46%. The app has exactly two page
// shapes — a full page, and a mosaic of two columns by ceil(n/2) rows — and a
// 2x2 mosaic of portrait frames fills the SAME 61% as a full page, because its
// tiles inherit the page's own proportions.
//
// Two things are wrong and both are fixed here.
//
// 1. THE MENU. Fill is a pure function of the frames' aspect and the grid, so
//    the shapes the roll needs can be READ OFF the arithmetic rather than
//    guessed. Page 221x480 (0.4604), aspect-fit, never cropped:
//
//                      full   1x2    1x3    2x2    2x3
//        portrait 3:4   61%   81%    54%    61%    92%
//        portrait 9:16  82%   61%    41%    82%    81%
//        square         46%   92%    72%    46%    69%
//        landscape 4:3  35%   69%    97%    35%    52%
//        landscape 3:2  31%   61%    92%    31%    46%
//        landscape 16:9 26%   52%    78%    26%    39%
//
//    A vertical STACK is what landscape frames want; a 2x3 GRID is what
//    portrait frames want. Neither existed.
//
// 2. THE GRANULARITY. `PostLayout.available` gates tiling on the WHOLE post:
//    one landscape frame or one clip anywhere pushes every frame of the post
//    onto its own page. 38 multi-frame posts are pushed off mosaic that way,
//    30 of them by two offending frames or fewer. The rules are right; the
//    scope is wrong. So the same rules are applied PER PAGE: a post's pages
//    may mix — a run of portrait stills becomes a tiled page, a run of
//    landscape stills a stack, a clip or a misfit keeps its own full page.
//
// WHAT DOES NOT CHANGE, and must not:
//
//   * **Photographs are never cropped.** Every shape here is aspect-fit, and
//     the shapes exist precisely so that the fit is nearly complete.
//   * **Video never tiles.** `PlaybackController` keeps two `AVPlayer`s and
//     plays one, so a tiled clip is a frozen clip. A frame with motion in it
//     gets a page to itself, always. (Amended below: a REEL of wide clips is
//     the one case where that sentence costs more than it buys. Video still
//     never enters a mosaic.)
//   * **A shape declares what it can pack honestly.** Wave 1's rule ("every
//     frame portrait, because the tile is") generalises: each shape names the
//     orientation class its cells belong to, and a frame outside that class
//     may not sit in one. `split` — two frames stacked at half height — was
//     killed for exactly this reason on a roll that is mostly portrait, and
//     the shape does not come back for portrait frames here.
//
// THE ONE THING TO BE HONEST ABOUT: on a tiled or gridded page a PORTRAIT
// photograph is drawn half as wide as it would be alone. Fill measures ink on
// the page, not the size of the picture, and for portraits the two disagree.
// For LANDSCAPE frames they do not: a landscape frame is width-limited on a
// full page and still width-limited in a `stack` or `band` cell, so it is
// drawn at exactly the same size — the stack removes blur and swipes and
// costs the photograph nothing at all. That asymmetry is why `stack`/`band`
// are landscape-only and `tiles`/`grid` are portrait-only.
//
// ---------------------------------------------------------------------------
// THE REEL (wave 8). "Video never tiles" was written for a post with a clip in
// it. It was never argued for a post that is NOTHING BUT clips, and on his own
// library that is where it lands hardest.
//
// Measured on his own 15,445-asset roll, mid-pass, against the same tree with
// both of this wave's switches ablated (132 shipped posts, 282 pages):
//
//   * 95 of 282 pages — 34% of every page in the feed — are a lone clip, and
//     31 of those are a lone WIDE clip.
//   * A 16:9 clip alone on a page covers 0.259 of it. The roll's median page
//     covers 0.614, which is exactly what one 3:4 photograph covers. A solo
//     wide-clip page is 42% of the ink the roll normally puts on a page.
//   * Post 9, "the usual spot", is FOURTEEN pages: twelve of them a lone 16:9
//     clip at 0.259, one photograph, one band, mean fill 0.325 for the whole
//     post. Fourteen swipes at 26% is not a layout anybody chose; it is the
//     ban applied twelve times.
//   * "Stanford, documented" is six pages, every one a lone 16:9 clip: mean
//     fill 0.259 for the whole post. "Keflavík happened" is five of them.
//
// And the roll's own distribution of LANDSCAPE CLIPS PER POST is bimodal with
// a hole in it: 1, 1, 1, 1, 2, 2, then 5, 6, 12. Nine posts, and nothing
// between two and five. A post on the low side is a post with a clip in it —
// what the original sentence was written about. A post on the high side is a
// REEL, and the reader is being asked to swipe a reel one clip at a time.
//
// So the amendment is narrow and the threshold is the hole: a landscape clip
// may share a `band` or a `stack` — never a `tiles` or a `grid` — but only
// inside a post carrying a stack's worth of them, three or more. Three is not
// a taste constant twice over: it is `stack.capacity`, and it sits inside the
// roll's own gap between two and five.
//
// THREE THINGS THIS COSTS, and they must be said plainly:
//
//   1. **A clip in a cell does not move.** `PostPageContent` draws every cell
//      of every non-`full` page with `allowVideo: false`, so a banded clip is
//      its poster frame with a play badge on it — the app already draws that
//      state deliberately, badge and all, it was simply unreachable because
//      the packer would never hand it a page. Motion is the price; swipes and
//      ink are what it buys. That is why the gate is three and not one: a post
//      with one or two clips keeps them whole, moving, on their own pages.
//   2. **Portrait clips are untouched.** A 9:16 clip alone covers 0.82 — more
//      than the roll's median page — so it has nothing to gain, and `band`
//      and `stack` are landscape-only regardless. The two longest video posts
//      left in the feed are portrait-clip posts, and they stay exactly as they
//      are.
//   3. **Mosaics stay banned.** `tiles` and `grid` cut the page into columns,
//      a clip in one is drawn at half width, and `PlaybackController` promotes
//      one asset per page. A stack cell is full-width, so a clip in it is
//      drawn at exactly the size it would have alone — the same arithmetic
//      that made `stack` free for photographs makes it free for clips, up to
//      the motion.
//
// WITHDRAWN AND THEN DELETED. `pack.videoSoloOnly` kept it reachable for a
// year of nights; on 0822 the owner wrote the sentence a third time — "NEVER
// VIDEOS IN A SPLIT SCREEN TEMPLETE" — and a rule the product will never take
// is not an experiment, it is a door. The switch, the reel, the page ceiling
// that was its second door, and `allowingVideo:` are all gone; what is left is
// `PageShape.admits` refusing a clip in a cell, with nothing to ask.
//
// ---------------------------------------------------------------------------
// THE REEL IS WITHDRAWN (wave 10), and the owner withdrew it in six words:
// "in split-screen templates VIDEOS DON'T MAKE SENSE".
//
// Everything the reel amendment argued is still true — a banded clip is drawn
// at exactly the size it would have alone, it costs ink nothing, it saves
// swipes — and it was answering the wrong question. It priced a clip as INK.
// A clip is not ink; it is the one thing on the page that MOVES, and the price
// the amendment actually paid is named in its own point 1: "a clip in a cell
// does not move". Twelve swipes of a lone 16:9 clip is a bad page. Six frozen
// posters of a talking head, two to a page, is not a better one — it is the
// same material with the motion taken out of it to buy back the swipes.
//
// So the sentence goes back to what it was, without the exception: A FRAME WITH
// MOTION IN IT GETS A PAGE TO ITSELF, ALWAYS. No band, no stack, no mosaic, no
// template, at any count, in any build.
//
// AND THE BILL FOR IT COMES DUE ON THE SOLO PAGE, which is where the reel
// amendment's real finding was: a 16:9 clip alone covers 0.259 of the page
// against the roll's own median 0.614. Withdrawing the band without paying
// that bill would simply ship more of the defect. `SoloClipPage` below pays
// it — not by tiling the clip, but by giving it the page.

// THE LONE WIDE CLIP (wave 10). "Stanford, no regrets" is seven landscape
// clips. Under the reel amendment it drew as two bands and three lone clips;
// with the amendment withdrawn it is seven lone clips, and every one of them
// aspect-fit into a 0.46 page is a 247pt strip floating in 709pt of blurred
// plate of itself. That is the same defect the amendment was invented to
// dodge, and it has to be answered where it lives.
//
// THE PAGE IS NOT SHORT OF PICTURE. IT IS SHORT OF CROP. A wide clip on a tall
// page is the one case in this file where the fit is not free: a landscape
// PHOTOGRAPH is left alone because he framed it and a page is not entitled to
// re-frame it, but the same argument is what says the clip may be cropped —
// nobody framed a poster, and what the reader is being shown is a MOVING
// picture whose subject is in the middle of it.
//
// TWO NUMBERS, BOTH READ OFF HIS ROLL, AND THEY TURN OUT TO BE ONE NUMBER.
//
//   * THE ROLL'S OWN PAGE. Over the 319 solo pages of his evening feed the
//     fill distribution is: min 0.149, p25 0.614, MEDIAN 0.614, p75 0.818 —
//     and 119 of the 208 solo photograph pages sit on 0.614 exactly. A page
//     covering less than that covers less than the page this roll normally
//     draws.
//   * THE ROLL'S OWN SHAPE. Over all 15,445 assets the commonest aspect is
//     0.7500, at 3,267 frames — more than twice the next (0.5625, 1,518) and
//     more than the whole screenshot pile at ~0.461 (2,207 across four
//     near-identical values).
//
// And 0.4603 / 0.75 = 0.614. The roll's median solo page IS one of the roll's
// commonest frames, which is why the bar is written as the SHAPE: a page of a
// different aspect then asks the same question rather than inheriting a fill
// constant fitted to this one.
//
// THE RULE. A clip alone on a page whose aspect-fit page falls below that bar
// is drawn through the SHALLOWEST window that reaches it — 3:4, never deeper —
// and only when `TemplateCropSolver` can place that window without cutting a
// face. Measured over the 50 wide clips his evening feed delivers: 40 take the
// window and land on 0.614; 10 refuse it and keep today's page exactly,
// because their faces are spread across the frame (four people at 0.37…0.90,
// a close-up 0.47 of the frame wide) and for those the wide frame IS the
// composition. Nothing is ever cut, and a clip that cannot reach the roll's
// own page is left honest rather than cropped for a page that would still be
// a strip.
//
// WHAT IT DOES NOT TOUCH, and this is the ablation identity that has to hold:
//
//   * PHOTOGRAPHS. Every solo photograph page in the feed — including the 19
//     landscape ones at 0.345, which are the same arithmetic and NOT the same
//     question — is byte-identical. He framed those.
//   * PORTRAIT CLIPS. A 9:16 clip covers 0.818, above the bar, so the rule
//     never looks at one. The trigger is the FILL, not the orientation, so a
//     square clip (0.460) is in and a tall clip is out without either being
//     named.
//   * PANORAMAS. Past `PageMetrics.panorama` a frame is measured on area
//     alone — "that is its shape, not a squashed picture" — and the same
//     sentence forbids cropping one into a portrait.
//   * MOTION. The clip still plays. The window is a rectangle on the page and
//     a source crop, drawn by the same arithmetic the template slots use, so
//     the poster and the player land on the same pixels.
//
// Behind `pack.wideClipSolo`.

// THE PAGE CEILING. A fourteen-page post is a decision nobody made, and the
// packer had no opinion about the LENGTH of what it produced — only about the
// cost of each page in isolation.
//
// Read off the roll rather than chosen. Two facts, both from the same control:
//
//   * pages per post: 1:68  2:34  3:13  4:6  5:3  6:2  7:2  8:1  9:1  11:1  14:1.
//     126 of 132 posts — 95% — fit in six pages or fewer. The tail past six is
//     six posts.
//   * pages per FRAME, over the 90 multi-frame posts: median 0.50. The roll's
//     median multi-frame post draws TWO FRAMES TO A PAGE. Its 75th percentile
//     and above is 1.00, which is not a density at all — it is the packer
//     finding no shape and falling back to a page each.
//
// So a post is over budget when it exceeds BOTH: more pages than six, and more
// pages than the roll's own two-frames-to-a-page density would give it. Either
// term alone misfires — six pages is normal for a twenty-frame post, and
// half-the-frames is normal for a post of two portraits, which have no shape.
//
// Being over budget does not delete anything and cannot: every frame the
// ranker put in the post is drawn. It opens the clip relaxation above to posts
// below its three-clip gate, and the shorter plan is kept. On his library this
// fires on nothing at all — the posts over the ceiling carry either no clips
// or portrait ones — so it ships as a guard for a roll unlike his, tested on
// synthetic posts and behind `pack.pageBudget`.

/// Which class of frame a page cell can hold without lying about it.
public enum FrameOrientation: String, Codable, Sendable {
    case portrait
    case landscape
    /// Square frames belong to neither class and only ever get a whole page.
    case square

    public init(width: Int, height: Int) {
        if height > width { self = .portrait } else if width > height {
            self = .landscape
        } else {
            self = .square
        }
    }
}

/// A frame as the packer sees it: its shape, whether it moves, and — when the
/// caller can say — which moment it belongs to.
public struct FrameGeometry: Codable, Hashable, Sendable {
    /// width / height of the file, before any fitting.
    public var aspect: Double
    public var isVideo: Bool
    /// WHICH MOMENT THIS FRAME IS OF. Frames sharing a key are the same
    /// second of the same afternoon; `nil` means the caller could not say,
    /// and a plan built from `nil` keys is exactly the plan wave 6 built.
    ///
    /// Measured: 168 of 745 shipped frames are a second frame of a cluster
    /// already inside the same post, 43% of frames sit within 120 s of the
    /// previous frame in their post, and the mega-posts spend 53% of their
    /// pages on such repeats. The DP packs by orientation runs and is blind to
    /// all of it, so it will happily put two frames of one second on two
    /// consecutive pages — which is what "swipe and nothing changes" is.
    /// A moment that fits on one page should cost a TILE, not a SWIPE.
    public var momentKey: String?
    /// WHICH CONTINUOUS TAKE THIS FRAME IS OF — and the whole of "a page never
    /// shows one picture twice".
    ///
    /// `momentKey` above is a CLOCK run and it exists to pull a moment onto ONE
    /// page: the reader should not swipe to see the same afternoon again. This
    /// is the opposite question about the same material — *given two frames are
    /// on one page, are they two pictures at all?* — and the clock cannot
    /// answer it, because two clips filmed 26 s apart are either two different
    /// things or two halves of one sentence and only the pixels know which.
    ///
    /// Frames sharing a key are near-identical repeats and a page may hold at
    /// most one of them. `nil` — the state every caller without an embedding
    /// gets — means "no opinion", and a plan built from `nil` keys is exactly
    /// the plan this file built before the field existed.
    ///
    /// WHO GETS ONE, and why it is not everybody. `FrameGeometryBuilder`
    /// computes this for CLIPS only. A clip in a cell is a FROZEN POSTER — an
    /// arbitrary still sampled out of a motion nobody framed — so two posters
    /// of one continuous take are one picture drawn twice with two play
    /// badges, and there is nothing for the reader to compare. Two
    /// near-identical PHOTOGRAPHS are two photographs somebody chose to take,
    /// and the page showing them side by side is the comparison: "took it
    /// twice, kept both" and "the second one is barely different" are shipped
    /// posts whose entire subject is that pair. Measured on his evening feed,
    /// the retake posts' own pairs sit at 0.484…0.763 while every same-take
    /// clip pair sits at or below 0.467 — so the bar separates them, but the
    /// argument for leaving photographs alone is the poster, not the number.
    public var repeatKey: String?
    // MEASURED DEAD, do not re-buy: a `copyGroup` field here, with the packer
    // FORBIDDING two files of one picture on one page. It does what it says —
    // pages showing one photograph twice went 2 to 0 — and it makes the feed
    // worse, because the pair simply moves onto two consecutive pages: the
    // same defect wearing a swipe. Measured on the reference roll,
    // consecutive-page copies went 1 to 3 and the scroll grew from 380 pages
    // to 382. A copy has to be REMOVED, not rearranged; see
    // `AssetCopies.dispositions` for the removal and `WHAT-LANDED.md` for the two
    // survivors, which ranking's fold assembles after generation is done.

    public init(
        aspect: Double,
        isVideo: Bool,
        momentKey: String? = nil,
        repeatKey: String? = nil
    ) {
        self.aspect = aspect
        self.isVideo = isVideo
        self.momentKey = momentKey
        self.repeatKey = repeatKey
    }

    public init(
        width: Int,
        height: Int,
        isVideo: Bool,
        momentKey: String? = nil,
        repeatKey: String? = nil
    ) {
        self.init(
            aspect: Double(max(1, width)) / Double(max(1, height)),
            isVideo: isVideo,
            momentKey: momentKey,
            repeatKey: repeatKey
        )
    }

    public var orientation: FrameOrientation {
        if aspect < 1 { return .portrait }
        if aspect > 1 { return .landscape }
        return .square
    }
}

/// One cell of a page, in fractions of the page.
public struct PageCell: Hashable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var areaFraction: Double { width * height }

    /// The cell's own aspect on a page of the given aspect.
    public func aspect(pageAspect: Double) -> Double {
        (width / max(.leastNonzeroMagnitude, height)) * pageAspect
    }
}

/// The shape of ONE page. This is the vocabulary the packer chooses from and
/// the renderer draws; `PostLayout` remains the shape of the POST.
/// THE SCROLL-FIRST VOCABULARY (0822). Full-width frames stacked is the
/// STANDARD — the one look the owner praised out of the whole 0821 feed ("the
/// Stanford post: full-width images stacked") — and a collage is the exception
/// that has to earn its page.
public enum PageShape: String, Codable, CaseIterable, Sendable {
    /// One frame, the whole page's width, at its own aspect. The held look,
    /// and the only shape a clip, a square frame or an unmeasurable frame may
    /// ever wear.
    case full
    /// THE COLLAGE, and there are exactly two of it: two portrait frames side
    /// by side, or four in a 2x2. Nothing else survived 0822 — no offset rows,
    /// no 2x3, no hero mosaics — because the owner met them and wrote
    /// "templates overused and mostly ugly… offset rows with dead side-space,
    /// cramped grids". A collage draws through the template library, which
    /// fills every cell by its crop and refuses the page outright when the
    /// cells would not come out equal.
    case tiles
    /// RETIRED 0822 — the 2x3 field. Six portraits at 92% of the page was the
    /// best page the library could measure and the owner called the result
    /// cramped; six pictures on one phone screen are six thumbnails. Kept as a
    /// case because it is persisted: an index written before tonight decodes
    /// into it and must not throw. Its capacity is empty, so nothing plans one.
    case grid
    /// Three frames, each the page's full width at its own aspect, stacked
    /// with one seam between them. The standard's three-up.
    case stack
    /// Two frames, each the page's full width at its own aspect. The
    /// standard's two-up.
    case band

    /// The reference page: 440x956 points, the iPhone 16 Pro Max this feed was
    /// pulled from, which is also `ReplayFeedRender`'s default. Shape choice
    /// only moves with page aspect through the fill comparison, and no
    /// comparison on this menu is close enough for a phone-sized change of
    /// aspect to flip it.
    public static let referencePageAspect: Double = 440.0 / 956.0

    /// HOW FAR A PAGE'S PROPORTIONS MAY DRIFT FROM THE REFERENCE before the
    /// compositions solved there have to be re-fitted to it.
    ///
    /// Not a taste number and not a tolerance on a measurement: it is the
    /// smallest difference this file is willing to call "the same page". A
    /// 16 Pro (402x874, 0.45995) is 0.07% off the 16 Pro Max the library was
    /// solved on and an SE (375x667, 0.5622) is 22% off, and 22% is the
    /// anisotropic stretch every composed page wore on that phone until the
    /// re-fit existed. Anything past this bar is re-fitted exactly, so the
    /// residual distortion at ANY page aspect is zero rather than small.
    public static let pageAspectEpsilon: Double = 1e-4

    /// Frames this shape holds. `grid`'s is EMPTY: a retired shape is one
    /// nothing can plan, and deleting the case would break a persisted index.
    public var capacity: [Int] {
        switch self {
        case .full: return [1]
        // THE FULLER PAGE FIRST. The dynamic program keeps the first plan of a
        // given cost, and a quad and a pair cost exactly the same over four
        // frames plus two — same ink, same two swipes. The packer's one line
        // of intent is "cover the most page per swipe", so the tie goes to the
        // page that covers more of itself.
        case .tiles: return [4, 2]
        case .grid: return []
        case .stack: return [3]
        case .band: return [2]
        }
    }

    /// The class of frame this shape may hold. `nil` = anything.
    ///
    /// THE STANDARD NO LONGER NAMES AN ORIENTATION, and that is the change.
    /// `band` and `stack` were landscape-only because a full-width row was
    /// assumed to be a landscape's shape; what actually decides is whether the
    /// frames STACK inside the page at full width, which is arithmetic about
    /// the photographs rather than a class they belong to. Two 4:3 frames
    /// stack; two 3:4 frames do not; a portrait and a wide clip do. The test
    /// is `stacksWithinThePage` and it needs no orientation at all.
    public var admits: FrameOrientation? {
        switch self {
        case .full, .stack, .band: return nil
        case .tiles, .grid: return .portrait
        }
    }

    /// Whether this shape's rows are the page's full width — which is what
    /// makes it the STANDARD rather than a collage.
    public var isFullWidth: Bool {
        switch self {
        case .full, .band, .stack: return true
        case .tiles, .grid: return false
        }
    }

    /// The cells this shape divides the page into, top row first.
    public func cells(count: Int) -> [PageCell] {
        switch self {
        case .full:
            return [PageCell(x: 0, y: 0, width: 1, height: 1)]
        case .grid:
            return PageShape.uniform(columns: 2, rows: 3)
        case .stack:
            return PageShape.uniform(columns: 1, rows: 3)
        case .band:
            return PageShape.uniform(columns: 1, rows: 2)
        case .tiles:
            // Two to a row; a lone trailing tile spans its row, because a page
            // that ends in half a screen of black reads as a bug.
            let n = max(1, count)
            let rows = (n + 1) / 2
            let rowHeight = 1.0 / Double(rows)
            var out: [PageCell] = []
            for row in 0..<rows {
                let inRow = min(2, n - row * 2)
                let cellWidth = 1.0 / Double(inRow)
                for column in 0..<inRow {
                    out.append(PageCell(
                        x: Double(column) * cellWidth,
                        y: Double(row) * rowHeight,
                        width: cellWidth,
                        height: rowHeight
                    ))
                }
            }
            return out
        }
    }

    private static func uniform(columns: Int, rows: Int) -> [PageCell] {
        var out: [PageCell] = []
        for row in 0..<rows {
            for column in 0..<columns {
                out.append(PageCell(
                    x: Double(column) / Double(columns),
                    y: Double(row) / Double(rows),
                    width: 1.0 / Double(columns),
                    height: 1.0 / Double(rows)
                ))
            }
        }
        return out
    }

    /// Whether these frames may honestly wear this shape.
    ///
    /// Four rules, all of them the standing ones applied to a page instead of
    /// to a post: the cell count has to match, nothing that moves may be
    /// tiled, every frame belongs to the class the shape declares, and the
    /// cells themselves keep the promise that class makes.
    ///
    /// * A **portrait** shape's cells must be portrait boxes. This is wave 1's
    ///   sentence — "the tile is a portrait box, so the only frame that fills
    ///   one is a portrait frame" — read the other way round, and it is why
    ///   `tiles` stops at four. A five-up tiles page is three rows with a lone
    ///   trailing tile spanning the last one, and that cell is 221x160: a
    ///   LANDSCAPE box, where a portrait photograph becomes "a small picture
    ///   floating in blurred bands". That render is what killed the `split`
    ///   shape, and it does not come back through the side door as a bottom
    ///   row. At four the spanning cell is 221x240 and still portrait; at six
    ///   there is no spanning cell at all, which is what `grid` is.
    /// * A **landscape** shape's cells must span the page's full WIDTH. A wide
    ///   photograph is width-limited on a full page, so a full-width cell
    ///   draws it at exactly the size it would have alone: the shape removes
    ///   blurred plate and swipes and costs the picture nothing. Narrow the
    ///   cell and that stops being true, and then it is `split` again.
    ///
    /// A FRAME WITH MOTION IN IT GETS A PAGE TO ITSELF, ALWAYS — no parameter,
    /// no switch, no exception. The owner's own sentence, 0822: "NEVER VIDEOS
    /// IN A SPLIT SCREEN TEMPLETE." `allowingVideo:` and the reel it unlocked
    /// are gone from the signature so that no caller can ask the question.
    public func admits(
        _ frames: [FrameGeometry],
        pageAspect: Double = PageShape.referencePageAspect
    ) -> Bool {
        guard !frames.isEmpty else { return false }
        if self == .full { return frames.count == 1 }
        guard capacity.contains(frames.count) else { return false }
        guard !frames.contains(where: \.isVideo) else { return false }
        if isFullWidth {
            return PageShape.stacksWithinThePage(frames, pageAspect: pageAspect)
        }
        guard let admits else { return true }
        guard frames.allSatisfy({ $0.orientation == admits }) else { return false }
        guard cells(count: frames.count).allSatisfy({ cell in
            switch admits {
            case .portrait: return cell.aspect(pageAspect: pageAspect) < 1
            case .landscape: return cell.width > 0.999
            case .square: return false
            }
        }) else { return false }
        // AND THE COLLAGE HAS TO GENUINELY COMPOSE ON THESE PHOTOGRAPHS —
        // equal cells, and a page that is not short of picture. Asked of the
        // library, which is where the arithmetic lives, so the packer never
        // plans a collage page the composer will refuse and leave as a grid of
        // letterboxed thumbnails.
        return PageTemplateLibrary.collageComposes(
            aspects: frames.map(\.aspect)
        )
    }

    /// DO THESE PHOTOGRAPHS STACK INSIDE THE PAGE, each drawn the page's full
    /// width at its own aspect, with one seam between them?
    ///
    /// The whole admission test for the standard, and there is no constant in
    /// it that is not already the page's: the width, the seam, and the height
    /// floor that says a picture is a picture and not a strip. It replaces
    /// "every frame is landscape", which was a proxy for this and got it wrong
    /// in both directions — it refused a portrait beside a wide clip, which
    /// fits, and it accepted three 4:3 frames, which do not (1,026pt of a
    /// 956pt page) and were therefore shrunk off the page's width into a strip
    /// with plate down both sides.
    static func stacksWithinThePage(
        _ frames: [FrameGeometry],
        pageAspect: Double = PageShape.referencePageAspect
    ) -> Bool {
        guard !frames.isEmpty else { return false }
        let pageWidth = PageMetrics.width
        let pageHeight = pageWidth / max(1e-9, pageAspect)
        var total = cellGutter * Double(frames.count - 1)
        for frame in frames {
            let height = pageWidth / max(1e-9, frame.aspect)
            // A frame wider than `panorama` is measured on area alone — its
            // shape IS the picture — and the sentence that exempts it from the
            // height floor is this file's own.
            if frame.aspect < PageMetrics.panorama,
               height < PageMetrics.minimumCellHeight - 1e-6 { return false }
            total += height
        }
        return total <= pageHeight + 1e-6
    }

    /// FILL: the share of the page the photographs actually cover, at the size
    /// the page draws them. Asked of `photoPlacements` — the one function that
    /// says where a photograph goes — rather than re-derived from the cells,
    /// because the standard's rows are as tall as their own pictures and a
    /// cell-based answer stopped being the page.
    public func fill(
        _ frames: [FrameGeometry],
        pageAspect: Double = PageShape.referencePageAspect
    ) -> Double {
        let pageWidth = PageMetrics.width
        let pageHeight = pageWidth / max(1e-9, pageAspect)
        let placements = photoPlacements(
            frames, pageWidth: pageWidth, pageHeight: pageHeight
        )
        guard !placements.isEmpty else { return 0 }
        let ink = placements.reduce(0) { $0 + $1.drawnWidth * $1.drawnHeight }
        return ink / max(1e-9, pageWidth * pageHeight)
    }
}

/// Where ONE photograph is drawn on a page: the cell it belongs to, which never
/// moves, and how far the photograph itself has to move inside it.
public struct PagePhotoPlacement: Hashable, Sendable {
    /// This cell's index on the page — into `cells(count:)` and into the page's
    /// frames, which are the same order.
    public let index: Int
    /// Which row of the page the cell sits in, top row 0.
    public let row: Int
    /// The cell's box in points, origin at the page's TOP-LEFT. This is the box
    /// the stacks lay out and it is exactly what it was before: the ambience
    /// fills it, and it is why the page is still covered edge to edge.
    public let cellX: Double
    public let cellY: Double
    public let cellWidth: Double
    public let cellHeight: Double
    /// The photograph at the size aspect-fit draws it inside that box. Never a
    /// crop and never a resize — the same pixels at the same scale as before.
    public let drawnWidth: Double
    public let drawnHeight: Double
    /// How far DOWN the photograph moves from the middle of its cell, in points.
    /// Negative is up. This is the whole change.
    public let photoOffsetY: Double
    /// Which order the ROWS must be drawn in, lowest first.
    ///
    /// A photograph that has moved can extend past its own cell's edge into the
    /// neighbouring cell — never over another photograph, they are laid out
    /// touching, but over that cell's blurred plate, which would cut the
    /// picture off with a hard edge. So a row that reaches into another row's
    /// cell is drawn after it. Same value for every cell of a row.
    public let drawOrder: Int

    public init(
        index: Int,
        row: Int,
        cellX: Double,
        cellY: Double,
        cellWidth: Double,
        cellHeight: Double,
        drawnWidth: Double,
        drawnHeight: Double,
        photoOffsetY: Double,
        drawOrder: Int
    ) {
        self.index = index
        self.row = row
        self.cellX = cellX
        self.cellY = cellY
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        self.drawnWidth = drawnWidth
        self.drawnHeight = drawnHeight
        self.photoOffsetY = photoOffsetY
        self.drawOrder = drawOrder
    }
}

public extension PageShape {
    // THE DEAD BAND, and why a placement is not the same thing as a cell.
    //
    // Every cell aspect-fits its photograph and CENTRES it, so a cell taller
    // than its photograph carries half its blurred plate above the picture and
    // half below. On a `full` page both halves land at the page EDGES, under
    // the status bar and under the caption scrim — the look that ships. On a
    // TILED page the lower half of row r and the upper half of row r+1 MEET,
    // and the two half-plates add up to one contiguous full-width strip of
    // blurred nothing straight across the middle of the screen.
    //
    // Measured on the owner's own screenshot of a `tiles`/4 page: 562 px,
    // 19.6% of the screen, full width, no photograph — and predicted from this
    // geometry alone at 19.6% before that screenshot was opened. Over the 362
    // pages of the pulled device feed, 82 carried an interior band wider than
    // 5% of the screen and 58 wider than 15%, touching 59 of 135 posts.
    // `tiles`/4 (19.6%) and `band`/2 (15.6%) are the worst shapes; `grid`/6,
    // whose cells are nearly the proportions of a 3:4 photograph, is 2.9%.
    //
    // THE FIX: THE CELL NEVER MOVES, THE PHOTOGRAPH DOES. Every shape keeps
    // its cells exactly as they are, so the ambience still fills the page edge
    // to edge; each photograph is offset inside its cell so the rows'
    // photographs sit shoulder to shoulder and all of the slack collects at the
    // page's top and bottom edges — which is pixel for pixel the letterbox
    // profile of a `full` page. Nothing is cropped, nothing is resized, the
    // page plan is untouched and `fill` is the same number it was: this moves
    // ink on the page, it does not add or remove any.

    /// The gap between cells, in points. `PostPageContent` stacks its rows with
    /// `VStack(spacing:)` and its cells with `HStack(spacing:)` and the
    /// off-device renderer draws the same number; it is a constant here so the
    /// phone and the sheets cannot drift apart.
    ///
    /// AND IT IS THE SEAM, since 0821 — the SAME number a composed page puts
    /// between its photographs and rounds its corners by. Two gutters (2pt
    /// here, 18pt there) meant a feed whose pages were spaced two different
    /// ways depending on which path drew them, which is a difference the reader
    /// sees and nobody chose. One value everywhere on a page, and now one value
    /// everywhere in the feed.
    static var cellGutter: Double { PageMetrics.seam }

    /// Where every photograph of one page is drawn, and how far it moves.
    ///
    /// Pure, and it lives here for the same reason `FrameGeometryBuilder` does:
    /// the phone lays these cells out with stacks and the off-device renderer
    /// draws them with rectangles, and two hand-written answers to "where does
    /// this photograph go" is two different pages under one screenshot.
    ///
    /// The cells are divided the way a `VStack`/`HStack` divides them — equal
    /// shares of what the gutters leave — because that is what the phone does,
    /// and the renderer is made to match rather than the other way round.
    ///
    /// Frames beyond the shape's cells are ignored, and a page of one frame is
    /// returned unmoved: a full page's slack is already at the page's edges,
    /// which is the profile every other shape is being brought into line with.
    func photoPlacements(
        _ frames: [FrameGeometry],
        pageWidth: Double,
        pageHeight: Double,
        gutter: Double = PageShape.cellGutter
    ) -> [PagePhotoPlacement] {
        guard !frames.isEmpty, pageWidth > 0, pageHeight > 0 else { return [] }
        guard frames.count > 1 else {
            // ONE PHOTOGRAPH IS A BLOCK OF ONE ROW, and it obeys the position
            // law like any other: centred on the STAGE, which is not the same
            // line as centred on the PAGE. The difference is ten points of the
            // caption band's weight, and it is what stops a lone portrait
            // sitting a caption's worth too high.
            //
            // ANCHORED IS WHAT THIS REPLACES, and it lasted one night: hung
            // from y=160 a 3:4 portrait left 209pt of blurred plate under it
            // and nothing above, which is the "solo stuck at top with a void
            // below" the owner opened the feed and found.
            let drawn = PageShape.fitted(frames[0].aspect, pageWidth, pageHeight)
            let centred = (pageHeight - drawn.height) / 2
            let staged = PageMetrics.blockTop(
                blockHeight: drawn.height, pageHeight: pageHeight
            )
            return [PagePhotoPlacement(
                index: 0, row: 0,
                cellX: 0, cellY: 0, cellWidth: pageWidth, cellHeight: pageHeight,
                drawnWidth: drawn.width, drawnHeight: drawn.height,
                photoOffsetY: staged - centred, drawOrder: 0
            )]
        }

        // ROWS, read straight off the shape's own cells so nothing here
        // re-invents a grid. `cells` is in reading order, so a change of `y`
        // starts a row.
        let cells = cells(count: frames.count)
        var rows: [[Int]] = []
        var currentY = 0.0
        for index in cells.indices where index < frames.count {
            if rows.isEmpty || abs(cells[index].y - currentY) > 1e-9 {
                rows.append([])
                currentY = cells[index].y
            }
            rows[rows.count - 1].append(index)
        }
        guard !rows.isEmpty else { return [] }

        let rowCount = rows.count
        let rowHeight = max(
            0, (pageHeight - gutter * Double(rowCount - 1)) / Double(rowCount)
        )
        struct Box {
            let index: Int
            let row: Int
            let x: Double
            let y: Double
            let width: Double
            let height: Double
            let drawnWidth: Double
            let drawnHeight: Double
        }
        var boxes: [Box] = []
        // How tall the tallest photograph of each row is drawn. A row is as
        // tall as its own picture, not as tall as its cell.
        var rowPhotoHeights: [Double] = []
        // THE STANDARD TAKES THE WHOLE WIDTH. A row of ONE photograph is drawn
        // the page's full width at its own aspect — that is the look the owner
        // praised and the thing "full-width images stacked" means — and it is
        // NOT what fitting into an equal share of the page produces: three
        // rows of a 956pt page are 306pt tall and a 4:3 frame at full width is
        // 330, so the fit quietly shrank it to 409pt wide and put 15pt of
        // plate down each side. Dead side-space, from the one shape that was
        // supposed to have none.
        //
        // A row of SEVERAL is a collage's row and keeps the equal-share cell:
        // its point is that the cells match, and the template library draws it
        // anyway.
        let fullWidthRows = rows.allSatisfy { $0.count == 1 }
        for (row, indices) in rows.enumerated() {
            let columns = indices.count
            let cellWidth = max(
                0, (pageWidth - gutter * Double(columns - 1)) / Double(columns)
            )
            let cellY = Double(row) * (rowHeight + gutter)
            var tallest = 0.0
            for (column, index) in indices.enumerated() {
                let drawn = fullWidthRows
                    ? (width: pageWidth,
                       height: pageWidth
                           / max(.leastNonzeroMagnitude, frames[index].aspect))
                    : PageShape.fitted(
                        frames[index].aspect, cellWidth, rowHeight
                    )
                tallest = max(tallest, drawn.height)
                boxes.append(Box(
                    index: index, row: row,
                    x: Double(column) * (cellWidth + gutter), y: cellY,
                    width: cellWidth, height: rowHeight,
                    drawnWidth: drawn.width, drawnHeight: drawn.height
                ))
            }
            rowPhotoHeights.append(tallest)
        }
        // A BLOCK TALLER THAN THE PAGE SCALES DOWN, UNIFORMLY. Only a
        // full-width row can produce one — a very tall frame, or a stack the
        // packer never planned — and shrinking every photograph by one factor
        // is the aspect-fit this project performs everywhere else, arrived at
        // from the other side.
        let natural = rowPhotoHeights.reduce(0, +)
            + gutter * Double(rowCount - 1)
        if natural > pageHeight + 1e-6, natural > 0 {
            let scale = pageHeight / natural
            rowPhotoHeights = rowPhotoHeights.map { $0 * scale }
            boxes = boxes.map {
                Box(index: $0.index, row: $0.row, x: $0.x, y: $0.y,
                    width: $0.width, height: $0.height,
                    drawnWidth: $0.drawnWidth * scale,
                    drawnHeight: $0.drawnHeight * scale)
            }
        }

        // THE ONE LINE OF INTENT: the rows' photographs sit shoulder to
        // shoulder, and the block they form is CENTRED ON THE STAGE — the same
        // line every composed page's block is centred on — so that a page the
        // template library refused and a page it composed are not two
        // different designs.
        //
        // Two positions preceded it and both are named in the owner's verdict.
        // Centring on the PAGE (0820) put a page of four landscapes and a page
        // of six portraits 130pt apart, because the page's centre is not the
        // reader's centre while a caption sits under it. Hanging from a single
        // top ANCHOR (0821) gave every page one top edge and threw all of the
        // slack to whichever end was left over — "the Stanford stack pulled
        // down with a void above", said in this path's own accent.
        let block = rowPhotoHeights.reduce(0, +) + gutter * Double(rowCount - 1)
        var top = PageMetrics.blockTop(
            blockHeight: block, pageHeight: pageHeight
        )
        var rowTops: [Double] = []
        for height in rowPhotoHeights {
            rowTops.append(top)
            top += height + gutter
        }

        // Which rows reach into which other rows' cells, and therefore which
        // has to be drawn last. Longest path over a handful of rows: a row is
        // drawn after every row whose cell its photographs overlap. The
        // relation cannot cycle — photographs are laid out touching and never
        // overlap each other, so two rows cannot each reach past the other —
        // and the loop is bounded by the row count either way.
        var overlaps = [[Bool]](
            repeating: [Bool](repeating: false, count: rowCount), count: rowCount
        )
        for r in 0..<rowCount {
            let bandTop = rowTops[r]
            let bandBottom = bandTop + rowPhotoHeights[r]
            for s in 0..<rowCount where s != r {
                let cellTop = Double(s) * (rowHeight + gutter)
                let cellBottom = cellTop + rowHeight
                if bandTop < cellBottom - 1e-9, bandBottom > cellTop + 1e-9 {
                    overlaps[r][s] = true
                }
            }
        }
        var drawOrder = [Int](repeating: 0, count: rowCount)
        for _ in 0..<rowCount {
            for r in 0..<rowCount {
                for s in 0..<rowCount where overlaps[r][s] {
                    drawOrder[r] = max(drawOrder[r], drawOrder[s] + 1)
                }
            }
        }

        return boxes.map { box in
            let wanted = rowTops[box.row]
                + (rowPhotoHeights[box.row] - box.drawnHeight) / 2
            let centred = box.y + (box.height - box.drawnHeight) / 2
            return PagePhotoPlacement(
                index: box.index, row: box.row,
                cellX: box.x, cellY: box.y,
                cellWidth: box.width, cellHeight: box.height,
                drawnWidth: box.drawnWidth, drawnHeight: box.drawnHeight,
                photoOffsetY: wanted - centred,
                drawOrder: drawOrder[box.row]
            )
        }
    }

    /// Aspect-fit, the one operation every drawing path in this project performs
    /// on a photograph: the largest box of the frame's own proportions that fits
    /// inside the given one. Nothing is ever cropped to fill.
    internal static func fitted(
        _ aspect: Double,
        _ width: Double,
        _ height: Double
    ) -> (width: Double, height: Double) {
        let aspect = max(.leastNonzeroMagnitude, aspect)
        let scale = min(width / aspect, height)
        return (aspect * scale, scale)
    }
}

/// WHERE A LONE CLIP IS DRAWN, when the page it gets is worth more than the
/// letterbox it would otherwise wear. `nil` — every page in the feed until
/// `pack.wideClipSolo` — is the aspect-fit page the app has always drawn.
public struct SoloClipWindow: Codable, Hashable, Sendable {
    /// The box on the page the moving picture is drawn in, as a fraction of
    /// the page, origin top-left. Full width by construction: a wide clip is
    /// width-limited, and narrowing the box would shrink the picture, which is
    /// the opposite of the point.
    public let rect: NormalizedRect
    /// The window of the clip drawn there, origin top-left. Full height and
    /// centred horizontally — see `SoloClipPage`.
    public let crop: NormalizedRect
    /// The share of the page the moving picture covers.
    public let fill: Double

    public init(rect: NormalizedRect, crop: NormalizedRect, fill: Double) {
        self.rect = rect
        self.crop = crop
        self.fill = fill
    }
}

/// THE PAGE A LONE CLIP GETS, when the fit would give it a strip.
///
/// Pure, and deliberately outside `PagePacker`: this changes how ONE frame is
/// drawn on a page it already has, never which frames share a page, so it can
/// no more move ranking than a template can. See the argument at the top of the
/// file for where its one number comes from.
public enum SoloClipPage {
    /// THE ROLL'S OWN FRAME, and therefore the roll's own page.
    ///
    /// 3,267 of his 15,445 assets are 0.7500 — the commonest aspect on the roll
    /// by more than a factor of two — and on the reference page one of them
    /// covers 0.614, which is the median of all 319 solo pages in his evening
    /// feed and the exact value 119 of the 208 solo photograph pages sit on.
    /// One number, two readings, both measured; written as the SHAPE so that a
    /// page of another aspect asks the same question instead of inheriting a
    /// fill fitted to this one.
    public static let rollSoloShape: Double = 0.75

    /// What a page of this roll covers. Below this a page is short of picture.
    public static func fillFloor(
        pageAspect: Double = PageShape.referencePageAspect
    ) -> Double {
        pageAspect / rollSoloShape
    }

    /// The window a lone clip is drawn through, or `nil` for the aspect-fit
    /// page the app has always drawn — which is the answer for a photograph, a
    /// clip already at or above the roll's own page, a panorama, and any clip
    /// whose faces the window cannot hold.
    ///
    /// `isVideo` is a parameter rather than a field of `TemplateFrame` because
    /// the template solver has never needed to know and must not start caring:
    /// a composed page draws a clip's poster exactly as it draws a photograph.
    public static func window(
        frame: TemplateFrame,
        isVideo: Bool,
        pageAspect: Double = PageShape.referencePageAspect
    ) -> SoloClipWindow? {
        // HOTFIX 0815 09:50, LIFTED 0815 — the freeze was never here. This
        // function is pure arithmetic on a struct; what froze the phone was
        // `PlayerLayerView` DRAWING the window it returns, by writing the
        // rectangle onto the view's own backing layer from inside
        // `layoutSubviews` and so resizing the view mid-layout, forever. The
        // window is now drawn onto a sublayer, `ClipWindowLayoutTests` holds
        // the invariant, and this returns what it was written to return.
        guard isVideo else { return nil }
        // A frame wider than `panorama` is measured on area alone — its shape
        // IS the picture — and the sentence that exempts it from the height
        // floor is the sentence that forbids cropping it into a portrait.
        guard frame.aspect < PageMetrics.panorama else { return nil }
        let floor = fillFloor(pageAspect: pageAspect)
        // THE TRIGGER IS THE FILL, never the orientation: a 9:16 clip covers
        // 0.818 and is never looked at, a square one covers 0.460 and is, and
        // neither had to be named.
        let fit = min(1, pageAspect / frame.aspect)
        guard fit < floor - 1e-9, floor <= 1 + 1e-9 else { return nil }
        // THE SHALLOWEST WINDOW THAT REACHES THE ROLL'S OWN PAGE, and never a
        // pixel deeper. The cap is the same solver every composed slot uses and
        // the same refusal: a window that would cut a face comes back `nil` and
        // the clip keeps the page it has today.
        guard let solved = TemplateCropSolver.window(
            frame: frame, slotAspect: rollSoloShape, minimumKeep: 0
        ) else { return nil }
        // Full page width — a wide clip is width-limited, so narrowing the box
        // would shrink the picture, which is the opposite of the point — and
        // CENTRED ON THE STAGE, which is the one answer every other block in
        // the feed gives to "where does the picture begin". It was the page's
        // own centre once and an anchor at y=160 after that; both were a
        // separate answer for the one page shape that has no cells.
        let height = min(1, floor)
        // The stage is a POINT stage on whatever page this clip is drawn on —
        // the scrims it lives between are drawn in points on every phone — so
        // the law is asked in points and the answer divided by THIS page's
        // height, which is what `pageAspect` says.
        let pageHeight = PageMetrics.width / max(1e-9, pageAspect)
        let top = PageMetrics.blockTop(
            blockHeight: height * pageHeight, pageHeight: pageHeight
        ) / pageHeight
        return SoloClipWindow(
            rect: NormalizedRect(x: 0, y: top, width: 1, height: height),
            crop: solved.rect,
            fill: height
        )
    }
}

/// The pages of one post, each with its shape and its fill.
public struct PlannedPage: Hashable, Sendable {
    public let shape: PageShape
    public let assetIDs: [String]
    /// Index of this page's first frame in the post's frame list. A running
    /// total, never `pageIndex * framesPerPage` — pages have different sizes.
    public let firstFrameIndex: Int
    public let fill: Double
    /// WHICH TEMPLATE THIS PAGE IS DRAWN AS, and the rectangles that follow
    /// from it. Filled by `FeedPagePlanner`, which walks the whole feed in
    /// order because the anti-repetition ledger crosses post boundaries.
    ///
    /// `nil` from `PagePacker.plan` itself, and `nil` for any page no template
    /// can hold — those keep the geometry the app drew before. Deliberately
    /// NOT part of packing: `PagePacker.plan` is called by the RANKER, several
    /// times per candidate, and a feed-order-dependent choice inside it would
    /// make ranking depend on the order it is trying to decide.
    public var composition: PageComposition?
    /// THE WINDOW A LONE CLIP IS DRAWN THROUGH. Filled by `FeedPagePlanner`
    /// for the same reason `composition` is — it needs the frame's crop hints,
    /// which the packer does not carry — and `nil` everywhere else, which is
    /// the aspect-fit page this file has always planned.
    public var soloWindow: SoloClipWindow?

    public init(
        shape: PageShape,
        assetIDs: [String],
        firstFrameIndex: Int,
        fill: Double,
        composition: PageComposition? = nil,
        soloWindow: SoloClipWindow? = nil
    ) {
        self.shape = shape
        self.assetIDs = assetIDs
        self.firstFrameIndex = firstFrameIndex
        self.fill = fill
        self.composition = composition
        self.soloWindow = soloWindow
    }
}

/// Gives every page of a whole feed its template, in feed order.
///
/// THE LEDGER CROSSES POST BOUNDARIES, and that is the point — both previous
/// rounds of this design scoped anti-repetition to one post, so every post
/// opened its multi-frame run with the same template and scrolling the feed you
/// met the same figure over and over. So this cannot be a per-post function
/// called by a view: it takes the queue.
///
/// Page MEMBERSHIP is `PagePacker`'s, untouched. This only decides how the
/// frames already on a page are arranged, which is why a template change cannot
/// move coverage, post membership or the number of swipes.
public enum FeedPagePlanner {
    /// One entry per post, in the order they were given.
    public static func plan(
        posts: [PostSpec],
        assetsByID: [String: AssetRecord],
        templateFrame: (String) -> TemplateFrame?,
        pageAspect: Double = PageShape.referencePageAspect,
        vector: (String) -> [Double]? = { _ in nil }
    ) -> [[PlannedPage]] {
        var composer = FeedPageComposer()
        return plan(
            posts: posts, assetsByID: assetsByID,
            templateFrame: templateFrame, pageAspect: pageAspect,
            composer: &composer, vector: vector
        )
    }

    /// The same, with the ledger handed in, for a caller that plans the feed a
    /// post at a time and has to keep the ledger between calls.
    public static func plan(
        posts: [PostSpec],
        assetsByID: [String: AssetRecord],
        templateFrame: (String) -> TemplateFrame?,
        pageAspect: Double = PageShape.referencePageAspect,
        composer: inout FeedPageComposer,
        vector: (String) -> [Double]? = { _ in nil }
    ) -> [[PlannedPage]] {
        // NO COMPOSED PAGE EVER HOLDS A CLIP, and `template.videoSlots` — the
        // switch that used to let one — retired with the reel on 0822. The
        // packer cannot plan such a page any more (`PageShape.admits` refuses
        // a clip in a cell), so the guard below is the second lock rather than
        // the first: a page arriving from a persisted index or from the
        // unpacked layout path is refused composition on the same sentence,
        // and a clip keeps the whole page it is entitled to.
        let wideClipSolo = !RuleSwitches.isDisabled("pack.wideClipSolo")
        /// THE LONE CLIP'S WINDOW, asked once and applied wherever a page comes
        /// out holding a single frame — including the parts a page SPLIT
        /// produces, which is the path a caller reaches with the video rule
        /// ablated and the reel back.
        func windowed(_ page: PlannedPage) -> PlannedPage {
            guard wideClipSolo, page.assetIDs.count == 1,
                  let id = page.assetIDs.first,
                  assetsByID[id]?.mediaType == .video,
                  let frame = templateFrame(id) else { return page }
            var page = page
            page.soloWindow = SoloClipPage.window(
                frame: frame, isVideo: true, pageAspect: pageAspect
            )
            return page
        }
        var out: [[PlannedPage]] = []
        out.reserveCapacity(posts.count)
        for post in posts {
            composer.beginPost()
            let geometry = FrameGeometryBuilder.geometry(
                assetIDs: post.orderedAssetIDs, assetsByID: assetsByID,
                vector: vector
            )
            let pages = post.pagePlan(
                geometry: geometry, pageAspect: pageAspect
            )
            var composed: [PlannedPage] = []
            composed.reserveCapacity(pages.count)
            for page in pages {
                let frames = page.assetIDs.compactMap(templateFrame)
                // ONLY A COLLAGE PAGE IS COMPOSED, and this line is the whole
                // scroll-first law arriving where it is enforced.
                //
                // The composer used to be offered EVERY multi-frame page, and
                // a page's shape said nothing about whether the library should
                // have it. Measured on his 0821 window the first night the two
                // collages shipped: a `band` of two 4:3 photographs — 678pt of
                // full-width picture, the look he praised — was handed to the
                // library, which is obliged to return the only two-frame
                // template it has, and the page came back as two 211x184
                // stamps side by side covering 0.185 of the screen. The
                // standard was being overwritten by the exception.
                //
                // So the packer decides the KIND of page and the library only
                // ever draws the kind that asked for it. `full`, `band` and
                // `stack` are full-width rows and they draw through
                // `photoPlacements`; `tiles` is the collage and it draws
                // through `PAIR-2`/`QUAD-4`.
                guard page.shape == .tiles,
                      page.assetIDs.count > 1,
                      frames.count == page.assetIDs.count,
                      !page.assetIDs.contains(where: {
                          assetsByID[$0]?.mediaType == .video
                      })
                else {
                    composed.append(windowed(page))
                    continue
                }
                /// THE PAGE THIS PHONE DRAWS, not the page the library solved.
                /// The library solves on the reference page and reports
                /// fractions; a slot's own proportions move with the page's, so
                /// on a differently-shaped phone the composition has to be
                /// re-fitted or the photograph in it is stretched. At the
                /// reference aspect this is the identity.
                func onThisPage(
                    _ composition: PageComposition?, _ frames: [TemplateFrame]
                ) -> PageComposition? {
                    composition?.fitted(toPageAspect: pageAspect, frames: frames)
                }
                // THE ONE THING THE SLOT CHOOSER MAY NOT SHUFFLE. Frames of
                // one moment are a continuous stretch of one afternoon and
                // their order is the telling; frames of different moments
                // sharing a page are a page, not a story, and their slots are
                // the composition's to give. `nil` is its own moment.
                let groups = page.assetIDs.map { geometry($0)?.momentKey }
                let parts = composer.plan(frames, groups: groups)
                if parts.count == 1 {
                    var page = page
                    page.composition = onThisPage(parts[0].composition, frames)
                    composed.append(page)
                    continue
                }
                // THE PAGE SPLIT. Nothing composed, so the photographs become
                // two or three pages — which costs a swipe, and is why the
                // library treats it as a last resort rather than an outcome.
                // Page MEMBERSHIP of the POST is untouched: the same frames in
                // the same order, cut differently.
                //
                // AND A SPLIT NOW HAS TO EARN THE SWIPE IT SPENDS. The split's
                // argument is that a photograph no template can compose is
                // better off with more of the page — true of a MOSAIC, where a
                // tile is half the page wide and a page of its own doubles the
                // picture, and FALSE of `band` and `stack`, whose cells already
                // span the page: a landscape in one is drawn at exactly the
                // width it would have alone, so cutting the page in two leaves
                // every photograph the same size, spends a swipe and doubles
                // the blurred plate.
                //
                // FIVE OF THE OWNER'S LEVI'S STADIUM GROUP SHOTS WERE DRAWN
                // THAT WAY, and what dismantled the packed `band` and the
                // packed `stack` holding them was the FACE LAW ITSELF: a STACK-2
                // slot keeps 0.860 of a 3:2 frame and those frames carry nine
                // to eleven faces spread across 0.84…0.997 of the width, so
                // every two- and three-frame template refused them rather than
                // cut somebody — correctly. The refusal is right; its only
                // consequence was wrong.
                //
                // THE RULE, and it has no constant in it: a split happens when
                // it makes at least one photograph BIGGER on the page. Both
                // sides are measured in drawn area — the packer's own
                // `photoPlacements` for the page as it stands, the composed
                // slot or the whole aspect-fit page for each part — so the
                // comparison is the picture the reader gets and not a proxy for
                // it.
                //
                // WHAT IT COSTS, and it is why this was deferred once: `PageLaw`
                // is "the one page, asked once and answered everywhere" and
                // RANKING reads its page count, so a rule that removes a swipe
                // re-prices every post that owns one. Measured before this wave
                // at REPLAY_REF_DATE=1786220982: lib2run identical post for post
                // and page for page; lib300run same posts, order moved; his
                // window 259 -> 254 pages with the asset set identical, 137 of
                // 138 posts identical and one exchanged; library-bloom 610 ->
                // 607 pages, 297 -> 294 posts, 12 assets out and 9 in. It ships
                // with the redesign because the redesign re-prices those pages
                // anyway, and one re-pricing is cheaper to judge than two.
                if !splitEarnsItsSwipe(
                    page: page, frames: frames, parts: parts,
                    geometry: geometry, pageAspect: pageAspect
                ) {
                    var page = page
                    page.composition = nil
                    composed.append(windowed(page))
                    continue
                }
                var offset = 0
                for part in parts {
                    let upper = min(page.assetIDs.count, offset + part.count)
                    let ids = Array(page.assetIDs[offset..<upper])
                    let partFrames = Array(frames[offset..<upper])
                    let composition = onThisPage(part.composition, partFrames)
                    // THE PART'S OWN FILL, and it never was. Every part of a
                    // split that no template held inherited the WHOLE page's
                    // fill — so a lone 3:2 photograph cut out of a `band`
                    // reported 0.614 and out of a `stack` 0.921, against the
                    // 0.307 it actually covers. Nothing on the phone reads this
                    // number, but every audit sheet and every census does, and
                    // the two pages the owner judged carried a band's fill in
                    // their labels.
                    let shape: PageShape = ids.count > 1 ? .tiles : .full
                    composed.append(windowed(PlannedPage(
                        // `tiles` divides any count into rows of two, so a part
                        // that somehow reaches the fallback path still draws.
                        shape: shape,
                        assetIDs: ids,
                        firstFrameIndex: page.firstFrameIndex + offset,
                        fill: composition?.fill ?? shape.fill(
                            ids.compactMap(geometry), pageAspect: pageAspect
                        ),
                        composition: composition
                    )))
                    offset += part.count
                }
            }
            out.append(composed)
        }
        return out
    }

    /// DOES CUTTING THIS PAGE MAKE ANY PHOTOGRAPH BIGGER? The whole of the
    /// split rule, and there is no constant in it.
    ///
    /// Both sides are DRAWN AREA on the page the reader holds. Before: the
    /// packer's own cells, aspect-fit, through `photoPlacements` — the function
    /// the phone and the renderer both draw from. After: a composed slot is
    /// filled by its crop so the slot IS the picture; a part of one is the
    /// whole page aspect-fit, or a lone clip's window where it has one; a part
    /// nothing composed falls back to `tiles`, aspect-fit again.
    ///
    /// A composition is measured before `fitted(toPageAspect:)` has had it,
    /// which at the reference aspect is the identity and elsewhere can only
    /// give area BACK — so the test never credits a split with ink the page
    /// will not have.
    static func splitEarnsItsSwipe(
        page: PlannedPage,
        frames: [TemplateFrame],
        parts: [FeedPageComposer.ComposedPart],
        geometry: (String) -> FrameGeometry?,
        pageAspect: Double
    ) -> Bool {
        // NO SWITCH, deliberately: the rule budget is full (see
        // `RuleSwitches.knownNames`) and this is not an experiment that wants
        // ablating — it is one half of a redesign whose other half is the
        // template vocabulary, and the two are judged together or not at all.
        let pageWidth = PageMetrics.width
        let pageHeight = PageMetrics.width / max(1e-9, pageAspect)
        let geometries = page.assetIDs.compactMap(geometry)
        guard geometries.count == page.assetIDs.count,
              frames.count == page.assetIDs.count else { return true }

        var before = [Double](repeating: 0, count: frames.count)
        for placement in page.shape.photoPlacements(
            geometries, pageWidth: pageWidth, pageHeight: pageHeight
        ) where before.indices.contains(placement.index) {
            before[placement.index] = placement.drawnWidth * placement.drawnHeight
        }

        var after = [Double](repeating: 0, count: frames.count)
        var offset = 0
        for part in parts {
            let upper = min(frames.count, offset + part.count)
            let range = offset..<upper
            offset += part.count
            guard range.lowerBound < range.upperBound else { continue }
            if let composition = part.composition,
               composition.rects.count == range.count {
                for (slot, index) in range.enumerated() {
                    let rect = composition.rects[slot]
                    after[index] = rect.width * pageWidth * rect.height * pageHeight
                }
                continue
            }
            if range.count == 1, let index = range.first {
                let solo = SoloClipPage.window(
                    frame: frames[index],
                    isVideo: geometries[index].isVideo,
                    pageAspect: pageAspect
                )
                if let solo {
                    after[index] = solo.rect.width * pageWidth
                        * solo.rect.height * pageHeight
                } else {
                    let drawn = PageShape.fitted(
                        frames[index].aspect, pageWidth, pageHeight
                    )
                    after[index] = drawn.width * drawn.height
                }
                continue
            }
            let partGeometries = Array(geometries[range])
            for placement in PageShape.tiles.photoPlacements(
                partGeometries, pageWidth: pageWidth, pageHeight: pageHeight
            ) where range.lowerBound + placement.index < after.count {
                after[range.lowerBound + placement.index] =
                    placement.drawnWidth * placement.drawnHeight
            }
        }
        for index in before.indices
        where after[index] > before[index] * 1.001 { return true }
        return false
    }
}

/// THE ONE PAGE — what a post is drawn as, asked once and answered everywhere.
///
/// FOUR ANSWERS COEXISTED and none of them was the screen. `drawnLayout.pages`
/// is the grouping the app stopped drawing when packing shipped, and two
/// ranking walls graded it anyway. The ranker's own packed reading was built
/// WITHOUT moment keys and without take keys, so it planned a post the phone
/// does not plan. The phone's reading had both, plus the device's real page
/// proportions. And the template composer then split some of those pages into
/// two or three that nothing upstream ever saw. A rule keyed to "the page the
/// reader arrives on" was therefore keyed to whichever of the four its caller
/// happened to reach.
///
/// This is the one. It packs with the full geometry — moment keys, take keys —
/// at the page aspect of the device that will draw it, and then composes, so
/// the pages it reports are the pages the reader swipes.
///
/// THE COMPOSITION HERE IS LEDGER-FREE, and that is not a compromise: which
/// TEMPLATE a page wears depends on what the feed showed just before it, but
/// WHETHER a page composes at all does not — `FeedPageComposer.compose` returns
/// nil exactly when the library has no candidate for those frames, and the
/// anti-repetition ledger only ever re-scores candidates that exist. So page
/// MEMBERSHIP, which is all a ranking rule can honestly ask about a post it has
/// not yet placed, is the same number in feed order and out of it.
/// `pageMembershipIgnoresTheLedger` in `PageTemplateTests` holds that.
///
/// `templateFrame` may answer `nil` — for a caller with no crop hints, or for a
/// frame it cannot measure — and then the page is the packed one, which is a
/// strict coarsening of the composed one because composing only ever splits.
public final class PageLaw: @unchecked Sendable {
    /// The proportions of the page this feed will be drawn on. The reference
    /// page unless a device says otherwise.
    public let pageAspect: Double
    private let assetsByID: [String: AssetRecord]
    private let vector: (String) -> [Double]?
    private let templateFrame: (String) -> TemplateFrame?

    /// A post's identity for planning purposes: which post, in what order its
    /// frames stand, and which shape it is drawn in. All three, because
    /// `repickCovers` rotates a post's frames after the plan has been priced
    /// and the form pass asks what a post WOULD be drawn as in another layout —
    /// and both of those are a different page under the same post id.
    private struct Key: Hashable {
        let id: String
        let order: [String]
        let layout: PostLayout
    }
    private var cache: [Key: [PlannedPage]] = [:]
    private let lock = NSLock()

    public init(
        assetsByID: [String: AssetRecord],
        pageAspect: Double = PageShape.referencePageAspect,
        vector: @escaping (String) -> [Double]? = { _ in nil },
        templateFrame: @escaping (String) -> TemplateFrame? = { _ in nil }
    ) {
        self.assetsByID = assetsByID
        self.pageAspect = pageAspect
        self.vector = vector
        self.templateFrame = templateFrame
    }

    /// The pages of this post, in order, as the reader swipes them.
    public func pages(of spec: PostSpec) -> [PlannedPage] {
        let key = Key(
            id: spec.id, order: spec.orderedAssetIDs, layout: spec.drawnLayout
        )
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        var composer = FeedPageComposer()
        composer.beginPost()
        let planned = FeedPagePlanner.plan(
            posts: [spec],
            assetsByID: assetsByID,
            templateFrame: templateFrame,
            pageAspect: pageAspect,
            composer: &composer,
            vector: vector
        ).first ?? []
        lock.lock()
        cache[key] = planned
        lock.unlock()
        return planned
    }

    /// THE FRAMES THE READER ARRIVES ON. Not `orderedAssetIDs.first`: a
    /// composed page arrives as three or six photographs at once and the eye
    /// reads all of them.
    public func arrivingPage(of spec: PostSpec) -> [String] {
        pages(of: spec).first?.assetIDs ?? Array(spec.orderedAssetIDs.prefix(1))
    }

    /// HOW LONG THE READER SWIPES FOR — the drawn page count, splits included.
    public func pageCount(of spec: PostSpec) -> Int {
        max(1, pages(of: spec).count)
    }

    /// The same, for a shape this post is not drawn in yet. The form pass asks
    /// it of every layout the post could wear before it re-draws one, and the
    /// answer has to come from the same plan as the shipped one or the pass is
    /// comparing a drawn page with a hypothetical of another kind.
    public func pageCount(of spec: PostSpec, drawnAs layout: PostLayout) -> Int {
        var hypothetical = spec
        hypothetical.layout = layout
        return pageCount(of: hypothetical)
    }

    /// THE SHAPE OF THE PAGE HE ARRIVES ON: `solo` when every page holds one
    /// frame, else the cell count of the first page that holds more. The
    /// vocabulary is whatever the page systems produced on this roll, never a
    /// list of shapes written down here, so a roll that packs differently gets
    /// different classes rather than a mislabelled one.
    public func shapeKey(of spec: PostSpec) -> String {
        for page in pages(of: spec) where page.assetIDs.count > 1 {
            return "t\(page.assetIDs.count)"
        }
        return "solo"
    }
}

/// Decides the shape of every page of a post.
///
/// The whole algorithm is one line of intent: **choose the shapes that cover
/// the most page per swipe, subject to the hard rules.** There is no
/// aesthetics model and no taste constant — a page is worth a swipe, a swipe
/// is worth `fillWeight` of empty page, and a dynamic program over the frame
/// order picks the cheapest plan. Frame ORDER is never changed: the order is
/// chronological and its first frame is the cover the ranker chose.
public enum PagePacker {
    /// How much a page of blurred plate costs against a swipe. Measured, not
    /// tuned: on the reference feed every value from 1 to 8 produces the
    /// IDENTICAL plan, because the shapes are orientation-restricted and so a
    /// fuller page is almost never a longer one. It has to be positive and
    /// finite; 3 is the middle of the flat range.
    public static let fillWeight = 3.0

    /// What a page pays for CUTTING A MOMENT IN HALF, and what it earns for
    /// holding one whole.
    ///
    /// Deliberately smaller than one page. The packer's job is still to cover
    /// the most page per swipe; this only breaks ties between plans of equal
    /// length, which is precisely where the defect lives — "five near-identical
    /// sparkler pages" and "the same photo on p6 and p7" are both plans that
    /// cost exactly what the better plan costs and were chosen by index order.
    /// At a full page's weight it would start buying worse shapes to keep a
    /// moment together, which is a different and unasked-for change.
    static let momentSplitCost = 0.35
    static let wholeMomentBonus = 0.15

    // THE REEL AND THE PAGE CEILING BOTH DIED 0822, and they died together
    // because they were one mechanism: a reel was a post allowed to band its
    // clips, and the ceiling was the second door into the same relaxation for
    // a post running long. Video-alone is law now — `PageShape.admits` refuses
    // a clip in a cell and has no parameter to ask otherwise — so neither had
    // a page left to move. `reelClipCount` and `rollPageTail` went with them.

    /// WHERE THIS ROLL'S POSTS STOP. Pages per post on the ablated control:
    /// 1:68 2:34 3:13 4:6 5:3 6:2 7:2 8:1 9:1 11:1 14:1 — 126 of 132, 95%, at
    /// six or fewer. Six is where the distribution ends, not a number anybody
    /// liked. The page ceiling it was measured for is gone; `M2Ranking`'s
    /// `drawnRunBand` still reads it, which is a question about the roll's own
    /// habit and not about the reel.
    static let rollPageTail = 6

    /// HOW DENSELY THIS ROLL DRAWS. Pages per frame over the 90 multi-frame
    /// posts: median 0.50 — two frames to a page. (p75 and above is 1.00, which
    /// is the packer finding no shape at all rather than a density.)
    static let rollFramesPerPage = 2

    /// HOW MUCH OF A POST ONE PAGE MAY HOLD — the split-earning bar.
    ///
    /// "Fort Lauderdale, briefly" is nine frames drawn as four pages: SIX on
    /// page one and then one, one, one. The reader meets a contact sheet and
    /// then three held looks, and the packer had no opinion about that at all —
    /// its cost model prices each page in isolation, so a six-up at 0.976 fill
    /// always beats two threes and the imbalance is free.
    ///
    /// READ OFF THE ROLL, not chosen. Over the 119 multi-page posts of his
    /// evening feed, the biggest page's share of its post is:
    ///
    ///     0.20  0.25  0.33  0.43  0.50  0.57  0.60  0.67  0.75  0.80  0.86
    ///        6     4    17      6    43     1     4     5     6     8     5
    ///
    /// 43 posts — more than any other value, and both the median and the 75th
    /// percentile — sit at exactly a HALF. That is this roll's own habit and
    /// the bar is that habit: the biggest page holds half the post. The 29
    /// posts above it are the tail, and Fort Lauderdale's 0.667 is in it.
    ///
    /// TWO GUARDS, because a bar alone misfires in both directions:
    ///
    ///  * A page holding the WHOLE post is always legal. "nothing but baby,
    ///    july" is six photographs and one page; it has no second page to be
    ///    lopsided against, and cutting it in two buys a swipe and nothing
    ///    else.
    ///  * The cap never falls below the BIGGEST page the menu offers, so the
    ///    rule can never ban a shape outright. It used to be the smallest
    ///    tiled page, which was the same number while the menu ran to six; the
    ///    0822 vocabulary tops out at four, and a floor of two would have made
    ///    the quad unreachable for every post of five to eight frames — the
    ///    rule quietly deleting a shape instead of balancing a post.
    ///
    /// MOSTLY SUBSUMED NOW, and worth saying so: with the biggest page in the
    /// vocabulary holding four frames, this bar can only bite a post of five,
    /// six or seven. "Fort Lauderdale, briefly" — nine frames, six on page one
    /// — is not reachable at all any more, because there is no six-up.
    static func splitCap(frames: Int) -> Int {
        let largest = PageShape.allCases
            .compactMap { $0.capacity.max() }.max() ?? 4
        return max(largest, max(1, frames) / 2)
    }

    /// Which of this wave's rules are live. Defaults read the ablation
    /// harness; the parameter exists because `RuleSwitches` is parsed once per
    /// process and a test cannot re-parse it.
    ///
    /// `pack.videoSoloOnly` AND `pack.pageBudget` BOTH RETIRED 0822, together,
    /// because they were one mechanism. Video-alone is now LAW rather than a
    /// rule — the owner's own sentence, "NEVER VIDEOS IN A SPLIT SCREEN
    /// TEMPLETE" — and `PageShape.admits` refuses a clip in a cell with no
    /// parameter to ask otherwise, so the reel the first switch ablated cannot
    /// be reached from anywhere. The page ceiling existed only to buy swipes
    /// back by banding clips when a post ran long (`guard !videoSoloOnly`), so
    /// with the reel unreachable it could not move a page either. A switch
    /// that cannot change a feed is a name in a registry.
    struct PackRules {
        /// A page never shows one picture twice. Defaulted so a test written
        /// about one of the older rules keeps exercising the SHIPPED packer
        /// rather than a packer that quietly lost two rules when they landed.
        var oneTakePerPage: Bool = true
        /// The biggest page of a post holds at most half of it.
        var splitEarns: Bool = true

        static var live: PackRules {
            PackRules(
                oneTakePerPage: !RuleSwitches.isDisabled("pack.oneTakePerPage"),
                splitEarns: !RuleSwitches.isDisabled("pack.splitEarns")
            )
        }
    }

    /// The pages of a post, in order.
    ///
    /// `geometry` answers for one asset id and may return `nil` — an
    /// unmeasurable frame is never tiled, it gets a whole page. That is what
    /// keeps this safe for a post the ranker grew after generation measured
    /// it, and for any caller without an asset store.
    ///
    /// Packing is off when `layout.pagePacking` is disabled, which reproduces
    /// `PostLayout.pages` exactly — the control every number here is read
    /// against.
    public static func plan(
        assetIDs: [String],
        layout: PostLayout,
        archetype: PostArchetype,
        geometry: (String) -> FrameGeometry?,
        pageAspect: Double = PageShape.referencePageAspect
    ) -> [PlannedPage] {
        plan(
            assetIDs: assetIDs, layout: layout, archetype: archetype,
            geometry: geometry, pageAspect: pageAspect, rules: .live
        )
    }

    static func plan(
        assetIDs: [String],
        layout: PostLayout,
        archetype: PostArchetype,
        geometry: (String) -> FrameGeometry?,
        pageAspect: Double = PageShape.referencePageAspect,
        rules: PackRules
    ) -> [PlannedPage] {
        guard !assetIDs.isEmpty else { return [] }
        let frames = assetIDs.map(geometry)

        func page(_ shape: PageShape, _ range: Range<Int>) -> PlannedPage {
            let ids = Array(assetIDs[range])
            let known = range.compactMap { frames[$0] }
            return PlannedPage(
                shape: shape,
                assetIDs: ids,
                firstFrameIndex: range.lowerBound,
                // A page whose frames cannot all be measured reports the fill
                // of the ones that can; it is never the basis of a choice.
                fill: known.count == ids.count
                    ? shape.fill(known, pageAspect: pageAspect) : 0
            )
        }

        // The control path, and the path any post takes whose shape is not the
        // packer's to change: a hero draws one frame, and `thenAndNow` puts
        // THEN on page 0 and NOW on page 1 — putting both on one page erases
        // the comparison that is the entire post.
        let packable = !RuleSwitches.isDisabled("layout.pagePacking")
            && layout != .single
            && archetype != .thenAndNow
        if !packable {
            var out: [PlannedPage] = []
            var start = 0
            for group in layout.pages(assetIDs) {
                let range = start..<(start + group.count)
                start += group.count
                // A GROUP WITH MOTION IN IT IS NOT A GROUP. `PostLayout` picks
                // mosaic only for a post with no clips, so this cannot fire on
                // a feed this tree generated — but a persisted post whose
                // layout was chosen before its media types were known reaches
                // here, and the video law has no exceptions to spend on it.
                if group.count > 1,
                   range.contains(where: { frames[$0]?.isVideo == true }) {
                    for index in range { out.append(page(.full, index..<(index + 1))) }
                    continue
                }
                out.append(page(group.count > 1 ? .tiles : .full, range))
            }
            return out
        }

        // THE ARRIVING PAGE is a taste call, and it is measured rather than
        // argued. Packing from frame 0 gives the fewest swipes (661 -> 375 on
        // the reference feed) and lets a post arrive on six photographs at
        // once; holding frame 0 back as a single held look costs about sixty
        // pages (375 -> 437) and keeps every cover-level instrument, the
        // caption's backdrop and the ranker's model of the arriving page
        // exactly as they were. Measured on the reference roll, the strict
        // arriving-page SAME-LOOK reading (wave6/arriving.py) is 14 packed
        // and 2 held — the extra pairs are all the tail's white maltese
        // arriving in company, which is P2's problem made more visible, not a
        // new one. `REPLAY_DISABLE=layout.packedOpener` is the whole switch.
        let start = RuleSwitches.isDisabled("layout.packedOpener") ? 1 : 0
        let opener: [PlannedPage] = start == 1 ? [page(.full, 0..<1)] : []
        if start == 1, assetIDs.count == 1 { return opener }

        let menu = PageShape.allCases
        let n = assetIDs.count
        // MOMENTS, as runs over the frame order. Order is chronological and is
        // never changed here, so a moment is a contiguous run by construction
        // and its extent can be read once instead of per candidate page.
        let momentAware = !RuleSwitches.isDisabled("layout.momentPacking")
        let moments: [String?] = frames.map { momentAware ? $0?.momentKey : nil }
        // For each index, the first and last index of its moment run.
        var runStart = [Int](repeating: 0, count: max(1, n))
        var runEnd = [Int](repeating: 0, count: max(1, n))
        if n > 0 {
            var index = 0
            while index < n {
                var last = index
                if let key = moments[index] {
                    while last + 1 < n, moments[last + 1] == key { last += 1 }
                }
                for inner in index...last {
                    runStart[inner] = index
                    runEnd[inner] = last
                }
                index = last + 1
            }
        }
        /// What this page owes the reader for the moments it cuts.
        ///
        /// A page pays once for every moment run that starts before it or ends
        /// after it — the frames on either side of the cut look the same and
        /// the swipe between them shows nothing new — and earns a small credit
        /// for every run it holds entire.
        func momentCost(_ range: Range<Int>) -> Double {
            guard range.count > 0 else { return 0 }
            var cost = 0.0
            var index = range.lowerBound
            while index < range.upperBound {
                let key = moments[index]
                let end = runEnd[index]
                let start = runStart[index]
                if key != nil {
                    let whole = start >= range.lowerBound
                        && end < range.upperBound
                    if whole {
                        cost -= wholeMomentBonus
                    } else {
                        cost += momentSplitCost
                    }
                }
                index = max(index + 1, min(end, range.upperBound - 1) + 1)
            }
            return cost
        }
        /// DOES THIS PAGE SHOW ONE PICTURE TWICE?
        ///
        /// `repeatKey` is only ever populated for frames the caller can compare
        /// in an embedding, so on a caller without one this is `false` for
        /// every window and the plan is the plan this file built before. The
        /// test is on the KEY rather than pairwise on distance because the keys
        /// are the transitive closure of the near-identity relation over one
        /// clock run: a take whose first and last frame have drifted apart is
        /// still one take, and a page holding both ends of it still shows the
        /// same scene twice.
        func repeatsWithin(_ range: Range<Int>) -> Bool {
            guard range.count > 1 else { return false }
            var seen = Set<String>()
            for index in range {
                guard let key = frames[index]?.repeatKey else { continue }
                if !seen.insert(key).inserted { return true }
            }
            return false
        }
        let splitCap = PagePacker.splitCap(frames: n)
        /// The dynamic program. It ran twice once — a second pass asked
        /// whether a post running long could buy a swipe back by banding its
        /// clips — and there is nothing left to ask: a clip has a page.
        func packed() -> [PlannedPage] {
            // best[i] = (cost of packing frames i..<n, the shape that starts it)
            var best = [(cost: Double, shape: PageShape, size: Int)](
                repeating: (0, .full, 1), count: n + 1
            )
            best[n] = (0, .full, 0)
            for i in stride(from: n - 1, through: start, by: -1) {
                var bestCost = Double.infinity
                var bestShape = PageShape.full
                var bestSize = 1
                for shape in menu {
                    for size in shape.capacity where i + size <= n {
                        let window = frames[i..<(i + size)]
                        guard window.allSatisfy({ $0 != nil }) else { continue }
                        let measured = window.map { $0! }
                        guard shape.admits(
                            measured, pageAspect: pageAspect
                        ) else { continue }
                        // A PAGE NEVER SHOWS ONE PICTURE TWICE. This is the
                        // only rule here that can refuse a page for what is IN
                        // it rather than for its shape, and it is the one the
                        // owner met as "STACK-3 of three near-identical poster
                        // frames of ONE talking-head scene".
                        if rules.oneTakePerPage, size > 1,
                           repeatsWithin(i..<(i + size)) { continue }
                        // AND A SPLIT EARNS ITS PLACE. A page may be the whole
                        // post or at most half of it; see `splitCap`.
                        if rules.splitEarns, size > 1, size < n, size > splitCap {
                            continue
                        }
                        let moment = momentCost(i..<(i + size))
                        let fill = shape.fill(measured, pageAspect: pageAspect)
                        let cost = 1.0 + fillWeight * (1.0 - fill)
                            + moment + best[i + size].cost
                        // TIES GO TO THE FULLER PAGE. Two plans of identical
                        // cost are two plans with the same ink and the same
                        // number of swipes, and the menu is walked in
                        // declaration order, so `full` won every one of them —
                        // six portraits came out as a held look, a held look
                        // and then a quad, which is the reader meeting the
                        // post's contact sheet last. The packer's own line of
                        // intent is "cover the most page per swipe", and this
                        // is that sentence deciding a tie it never reached.
                        if cost < bestCost - 1e-9
                            || (cost < bestCost + 1e-9 && size > bestSize) {
                            bestCost = cost
                            bestShape = shape
                            bestSize = size
                        }
                    }
                }
                if bestCost == .infinity {
                    // Nothing fits — an unmeasurable frame, or a clip. One page.
                    bestCost = 1.0 + fillWeight + best[i + 1].cost
                    bestShape = .full
                    bestSize = 1
                }
                best[i] = (bestCost, bestShape, bestSize)
            }

            var out = opener
            var i = start
            while i < n {
                let step = best[i]
                out.append(page(step.shape, i..<(i + step.size)))
                i += step.size
            }
            return out
        }

        return packed()
    }
}

/// The geometry the packer wants, built once from an asset store, with moment
/// and copy keys filled in.
///
/// It lives here rather than in each caller because there are four of them —
/// the app, the diagnostics dump, the off-device renderer and the ranker — and
/// four hand-written copies of "which frames are one moment" is four answers.
/// A caller with no asset store still gets today's behaviour: `nil` keys.
public enum FrameGeometryBuilder {

    /// Frames within this many seconds of each other, on the same day, are one
    /// moment for PACKING purposes. Deliberately generous next to
    /// `sameMomentDistance`: packing is not deletion, and the question here is
    /// "would the reader see a new photograph on the next swipe", which is a
    /// question about the clock and the subject, not about pixel identity.
    /// 120 s is the interval the magic report measured 43% of frames inside.
    public static let momentWindow: TimeInterval = 120

    /// Moment keys over a post's frames, in the post's own order.
    ///
    /// Runs, not clusters: the order is chronological and a moment is a
    /// contiguous stretch of it. A frame more than `momentWindow` after the
    /// previous one starts a new moment; so does a change of day.
    public static func momentKeys(
        assetIDs: [String],
        assetsByID: [String: AssetRecord],
        window: TimeInterval = momentWindow
    ) -> [String: String] {
        var keys: [String: String] = [:]
        var current = 0
        var previous: Date?
        for id in assetIDs {
            guard let asset = assetsByID[id] else {
                previous = nil
                continue
            }
            if let previous, asset.creationDate.timeIntervalSince(previous) > window
                || asset.creationDate < previous {
                current += 1
            }
            keys[id] = "m\(current)"
            previous = asset.creationDate
        }
        return keys
    }

    /// WHICH CLIPS ARE THE SAME TAKE, as keys over one post's frames.
    ///
    /// Both bars are the codebase's own and neither is new here.
    ///
    ///  * THE CLOCK is `momentWindow`, this file's 120 s — the interval that
    ///    already answers "would the reader see a new photograph on the next
    ///    swipe", which is exactly the question a page asks.
    ///  * THE PIXELS are `sameMomentPageDistance` (0.45), documented at its own
    ///    declaration as *the bar ONE PAGE is judged by*, fitted against his
    ///    hand clustering over 8,358 labelled same-day pairs (P(same picture)
    ///    0.87 below it, 0.49 above).
    ///
    /// AND HIS EVENING FEED CONFIRMS IT TWICE OVER. Every pair of clips inside
    /// one post and inside the window, sorted by distance in the device's own
    /// 768-d space:
    ///
    ///     0.319 0.364 0.421 0.437 0.442 0.445 0.449 0.449 0.467 | 0.542 0.544 …
    ///
    /// Nine pairs, then the widest hole anywhere in the lower half of that
    /// distribution — 0.075, against a typical neighbouring step of 0.005 —
    /// and then a continuum. Every bar in 0.45…0.54 gives the IDENTICAL feed,
    /// because the two pairs the hole's ends disagree about are already in one
    /// key through their neighbours. The second confirmation is the population
    /// this rule must not touch: the retake posts he ships on purpose ("took it
    /// twice, kept both", "two goes at the same thing") sit at 0.484…0.763,
    /// entirely above the bar.
    ///
    /// CLIPS ONLY, and `FrameGeometry.repeatKey` says why: a poster is not a
    /// photograph anybody framed.
    ///
    /// The relation is closed transitively — a take is a take even where its
    /// ends have drifted — over pairs that are near in BOTH, never in one.
    public static func repeatKeys(
        assetIDs: [String],
        assetsByID: [String: AssetRecord],
        vector: (String) -> [Double]?,
        window: TimeInterval = momentWindow,
        distance: Double = TuningConfiguration.default.sameMomentPageDistance
    ) -> [String: String] {
        // Only frames the caller can both date and compare carry an opinion.
        var clips: [(id: String, time: Date, vector: [Double])] = []
        for id in assetIDs {
            guard let asset = assetsByID[id], asset.mediaType == .video,
                  let point = vector(id), !point.isEmpty else { continue }
            clips.append((id, asset.creationDate, point))
        }
        guard clips.count > 1, distance > 0 else { return [:] }
        let barSquared = distance * distance
        var parent = Array(clips.indices)
        func find(_ index: Int) -> Int {
            var root = index
            while parent[root] != root { root = parent[root] }
            var walk = index
            while parent[walk] != root {
                let next = parent[walk]
                parent[walk] = root
                walk = next
            }
            return root
        }
        for i in 0..<(clips.count - 1) {
            for j in (i + 1)..<clips.count {
                guard abs(clips[i].time.timeIntervalSince(clips[j].time)) <= window
                else { continue }
                let a = clips[i].vector, b = clips[j].vector
                guard a.count == b.count else { continue }
                var total = 0.0
                for channel in 0..<a.count {
                    let delta = a[channel] - b[channel]
                    total += delta * delta
                    if total > barSquared { break }
                }
                guard total <= barSquared else { continue }
                let rootA = find(i), rootB = find(j)
                if rootA != rootB { parent[rootA] = rootB }
            }
        }
        // A key only for frames that actually share their take with somebody:
        // a lone clip has nothing to repeat and must not be given a key that
        // some later reader mistakes for one.
        var members: [Int: [Int]] = [:]
        for index in clips.indices { members[find(index), default: []].append(index) }
        var keys: [String: String] = [:]
        for (root, group) in members where group.count > 1 {
            for index in group { keys[clips[index].id] = "t\(root)" }
        }
        return keys
    }

    /// The geometry closure `PagePacker.plan` wants, for one post.
    ///
    /// `vector` answers with the frame's image embedding when the caller has
    /// one — the device's own 768-d print, never the 64-d compact fallback,
    /// which is a different geometry and would need a different bar. A caller
    /// with none gets exactly the behaviour this function had before the
    /// parameter existed: no repeat keys, and therefore no page refused for
    /// holding one take twice.
    ///
    /// EVERYBODY PASSES ONE NOW, and the standing debt that used to be recorded
    /// here is paid. The app, the off-device renderer and `replay-diag` always
    /// did — they are the three that decide what a reader SEES, and "what runs
    /// on the Mac is what runs on his phone" is not negotiable. The RANKER did
    /// not: it read a plan built without moment keys and without take keys,
    /// behind two half-state switches, and so priced a post the phone does not
    /// draw. It reads `PageLaw` now, which passes the device's own prints and
    /// the device's own page aspect, and the switches are retired with the
    /// fracture they described.
    public static func geometry(
        assetIDs: [String],
        assetsByID: [String: AssetRecord],
        vector: (String) -> [Double]? = { _ in nil }
    ) -> (String) -> FrameGeometry? {
        let moments = momentKeys(assetIDs: assetIDs, assetsByID: assetsByID)
        let repeats = repeatKeys(
            assetIDs: assetIDs, assetsByID: assetsByID, vector: vector
        )
        return { id in
            guard let asset = assetsByID[id] else { return nil }
            return FrameGeometry(
                width: asset.pixelWidth,
                height: asset.pixelHeight,
                isVideo: asset.mediaType == .video,
                momentKey: moments[id],
                repeatKey: repeats[id]
            )
        }
    }
}

public extension PostSpec {
    /// The pages this post is drawn as, shape by shape.
    ///
    /// Geometry is asked of the caller's asset store rather than carried on
    /// the spec. That is deliberate: a parallel array on a value the ranker
    /// shrinks, reorders and merges is a synchronisation bug waiting to
    /// happen, `PostSpec` stays byte-identical in persistence, and every
    /// consumer — the app, the diagnostics dump, the off-device renderer —
    /// runs the same pure function over the same inputs.
    func pagePlan(
        geometry: (String) -> FrameGeometry?,
        pageAspect: Double = PageShape.referencePageAspect
    ) -> [PlannedPage] {
        PagePacker.plan(
            assetIDs: orderedAssetIDs,
            layout: drawnLayout,
            archetype: archetype,
            geometry: geometry,
            pageAspect: pageAspect
        )
    }
}
