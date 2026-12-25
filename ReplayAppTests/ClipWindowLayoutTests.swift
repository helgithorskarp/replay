#if DEBUG
import AVFoundation
import XCTest
import UIKit
@testable import Replay
import ReplayCore

/// THE FREEZE OF 0815, WRITTEN DOWN AS AN INVARIANT.
///
/// `pack.wideClipSolo` gave a lone wide clip a window to be drawn through, and
/// `PlayerLayerView` implemented that window as a LAYOUT: the picture laid out
/// at `bounds / window` and slid so the window's corner lands on the view's.
/// The arithmetic was right. Where it was written was fatal.
///
/// The first version wrote that rectangle onto `playerLayer`, and
/// `playerLayer` IS the view's own backing layer (`layerClass` returns
/// `AVPlayerLayer`). So `layoutSubviews` set the view's OWN frame, from inside
/// the layout pass, to something `1 / window.width` times wider than the bounds
/// it had just read. `CALayer.setBounds` marks the layer as needing layout when
/// the size changes, so the pass ran again on the bigger bounds and grew it
/// again — a geometric series with ratio `1 / window.width` (2.37 for a 16:9
/// clip in the roll's own 3:4 page) that never converges. The main thread never
/// came back: music kept playing on its own thread, the last committed frame
/// stayed on screen, and no touch was ever delivered.
///
/// THE INVARIANT THAT MAKES IT IMPOSSIBLE: laying out this view must not change
/// this view's own geometry. The window is applied to a SUBLAYER now, so a
/// layout pass reads `bounds` and writes something that is not `bounds` — and
/// `layoutSubviews` is therefore a pure function of its inputs and idempotent,
/// which is what the repetition tests below assert.
final class ClipWindowLayoutTests: XCTestCase {
    /// A 16:9 clip cropped into the roll's own 3:4 page: the exact shape of the
    /// page the owner's feed opened on. `width` is `0.75 / (16/9)`.
    private var wideClipWindow: NormalizedRect {
        NormalizedRect(x: 0.29, y: 0, width: 0.421875, height: 1)
    }

    private let page = CGSize(width: 393, height: 590)

    @MainActor
    private func makeView(window: NormalizedRect?) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.sourceWindow = window
        view.frame = CGRect(origin: .zero, size: page)
        return view
    }

    /// THE REGRESSION. One layout pass, and the view is the size it was.
    ///
    /// Before the fix this assertion reads 931.6 against 393: the pass had
    /// resized the view it was laying out, which is the first turn of the loop
    /// that froze the phone.
    @MainActor
    func testLayingOutACroppedClipDoesNotResizeTheViewItself() {
        let view = makeView(window: wideClipWindow)
        let before = view.bounds.size

        view.layoutSubviews()

        XCTAssertEqual(view.bounds.size.width, before.width, accuracy: 0.0001)
        XCTAssertEqual(view.bounds.size.height, before.height, accuracy: 0.0001)
    }

    /// THE LOOP ITSELF, RUN BOUNDED SO THE TEST CANNOT HANG.
    ///
    /// Eight passes is what UIKit would do in the first fraction of a second.
    /// Before the fix the width is 2.37^8 = 985x the page by the eighth; after
    /// it, every pass reads and writes the same numbers.
    @MainActor
    func testRepeatedLayoutPassesAreIdempotent() {
        let view = makeView(window: wideClipWindow)
        view.layoutSubviews()
        let settled = view.clipLayerFrameForTesting
        let bounds = view.bounds.size

        for pass in 1...8 {
            view.layoutSubviews()
            XCTAssertEqual(
                view.bounds.size.width, bounds.width, accuracy: 0.0001,
                "pass \(pass) resized the view"
            )
            XCTAssertEqual(
                view.clipLayerFrameForTesting, settled,
                "pass \(pass) moved the picture"
            )
        }
    }

    /// The window arithmetic itself, unchanged by the move to a sublayer: the
    /// whole clip drawn at the size that makes the window fill the view, slid so
    /// the window's corner lands on the view's own.
    @MainActor
    func testTheWindowFillsTheViewWithTheRightPartOfTheClip() {
        let view = makeView(window: wideClipWindow)
        view.layoutSubviews()

        let drawn = view.clipLayerFrameForTesting
        XCTAssertEqual(drawn.width, page.width / 0.421875, accuracy: 0.01)
        XCTAssertEqual(drawn.height, page.height, accuracy: 0.01)
        XCTAssertEqual(drawn.minX, -0.29 * drawn.width, accuracy: 0.01)
        XCTAssertEqual(drawn.minY, 0, accuracy: 0.01)
        // The window covers the view exactly — no letterbox, no overhang.
        XCTAssertLessThanOrEqual(drawn.minX, 0.01)
        XCTAssertGreaterThanOrEqual(drawn.maxX, page.width - 0.01)
    }

    /// EVERY OTHER CLIP IN THE FEED, which is most of them: no window, and the
    /// picture fills the view's bounds and aspect-fits inside it exactly as it
    /// has since long before `pack.wideClipSolo`.
    @MainActor
    func testAClipWithNoWindowFillsItsBounds() {
        let view = makeView(window: nil)
        let before = view.bounds.size

        view.layoutSubviews()

        XCTAssertEqual(view.bounds.size.width, before.width, accuracy: 0.0001)
        XCTAssertEqual(view.bounds.size.height, before.height, accuracy: 0.0001)
        XCTAssertEqual(view.clipLayerFrameForTesting, CGRect(origin: .zero, size: page))
    }

    /// A DEGENERATE WINDOW MUST NOT DIVIDE BY ZERO. `SoloClipPage` cannot
    /// produce one, but the view takes the rect from a persisted plan and a
    /// zero-width window would put an infinity into CoreAnimation's geometry.
    @MainActor
    func testADegenerateWindowFallsBackToTheWholeView() {
        let view = makeView(window: NormalizedRect(x: 0, y: 0, width: 0, height: 1))

        view.layoutSubviews()

        XCTAssertEqual(view.clipLayerFrameForTesting, CGRect(origin: .zero, size: page))
    }

    /// THE FULL LAYOUT PASS, driven by UIKit rather than by hand.
    ///
    /// `layoutIfNeeded` is what the buggy version could never return from, so
    /// this is the test that would have hung. It runs the real invalidation
    /// path — the one that turned a resize inside `layoutSubviews` into an
    /// endless pass — and asserts the view comes out the size it went in.
    @MainActor
    func testUIKitLayoutPassSettlesOnACroppedClipPage() {
        let host = UIView(frame: CGRect(origin: .zero, size: page))
        let view = makeView(window: wideClipWindow)
        host.addSubview(view)

        host.setNeedsLayout()
        host.layoutIfNeeded()

        XCTAssertEqual(view.bounds.size.width, page.width, accuracy: 0.0001)
        XCTAssertEqual(view.bounds.size.height, page.height, accuracy: 0.0001)
        XCTAssertEqual(
            view.clipLayerFrameForTesting.width,
            page.width / 0.421875, accuracy: 0.01
        )
    }

    /// THE PLAN THE VIEW IS DRAWN FROM. `SoloClipPage` must still hand a wide
    /// clip a window at all — the hotfix that unbuilt this was a `return nil` at
    /// the top of it, and a green layout test over a window nothing produces
    /// would be a green test over a dead path.
    func testSoloClipPageStillWindowsAWideClip() throws {
        let frame = TemplateFrame(aspect: 16.0 / 9.0)
        let solved = try XCTUnwrap(SoloClipPage.window(frame: frame, isVideo: true))

        XCTAssertEqual(solved.crop.width, 0.421875, accuracy: 0.0001)
        XCTAssertEqual(solved.crop.height, 1, accuracy: 0.0001)
        XCTAssertEqual(solved.rect.width, 1, accuracy: 0.0001)
        // The window is narrower than the clip, which is exactly the number
        // the old layout divided the view's own width by, every pass.
        XCTAssertLessThan(solved.crop.width, 1)
    }

    /// And the same frame as a PHOTOGRAPH is untouched, which is the sentence
    /// that keeps every photo page in the feed byte-identical.
    func testSoloClipPageLeavesAPhotographAlone() {
        let frame = TemplateFrame(aspect: 16.0 / 9.0)
        XCTAssertNil(SoloClipPage.window(frame: frame, isVideo: false))
    }

    /// THE STRUCTURAL CLAIM, asserted rather than trusted: the layer the layout
    /// writes to is not the layer the view's own geometry lives in. As long as
    /// this holds, `layoutSubviews` cannot dirty the layout that called it.
    @MainActor
    func testThePlayerLayerIsNotTheViewsBackingLayer() {
        let view = makeView(window: wideClipWindow)
        XCTAssertTrue(view.clipLayerIsNotTheBackingLayerForTesting)
    }

    /// The clip stays out of the way of its poster until it has a frame to
    /// show, and showing it moves nothing.
    @MainActor
    func testTheClipAppearsWithItsFirstFrameAndMovesNothing() async throws {
        let url = try XCTUnwrap(
            Bundle.main.url(forResource: "IntroLoop", withExtension: "m4v")
        )
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.first as? UIWindowScene
        )
        let window = UIWindow(windowScene: scene)
        let view = makeView(window: wideClipWindow)
        window.addSubview(view)
        window.isHidden = false
        view.layoutIfNeeded()
        let frames = (view.frame, view.clipLayerFrameForTesting)

        let player = AVPlayer(url: url)
        view.player = player
        XCTAssertFalse(view.isRevealed)
        for _ in 0..<200 where !view.isRevealed {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(view.isRevealed)
        XCTAssertEqual(view.frame, frames.0)
        XCTAssertEqual(view.clipLayerFrameForTesting, frames.1)

        view.player = player
        XCTAssertTrue(view.isRevealed, "the same clip again is not a new clip")
        view.player = AVPlayer(url: url)
        for _ in 0..<200 where !view.isRevealed {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(view.isRevealed, "a clip that replaces another appears too")
        view.player = nil
        XCTAssertFalse(view.isRevealed)
    }
}
#endif
