#if DEBUG
import AVFoundation
import XCTest
import UIKit
@testable import Replay
import ReplayCore

/// Laying out the player view must not change the view's own geometry.
///
/// A lone wide clip is drawn through a window: the picture laid out at
/// `bounds / window` and slid into place. Written onto the view's backing
/// layer, that resizes the view from inside its own layout pass, which grows
/// it again on every pass and never lets go of the main thread. So the window
/// is applied to a sublayer, and `layoutSubviews` is idempotent, which the
/// repetition tests below assert.
final class ClipWindowLayoutTests: XCTestCase {
    /// A 16:9 clip cropped into a 3:4 page. `width` is `0.75 / (16/9)`.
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

    /// One layout pass, and the view is the size it was.
    @MainActor
    func testLayingOutACroppedClipDoesNotResizeTheViewItself() {
        let view = makeView(window: wideClipWindow)
        let before = view.bounds.size

        view.layoutSubviews()

        XCTAssertEqual(view.bounds.size.width, before.width, accuracy: 0.0001)
        XCTAssertEqual(view.bounds.size.height, before.height, accuracy: 0.0001)
    }

    /// Repeated layout, run a bounded number of times so the test cannot hang:
    /// every pass reads and writes the same numbers.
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

    /// The window arithmetic: the whole clip drawn at the size that makes the
    /// window fill the view, slid so the window's corner lands on the view's own.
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

    /// Most clips have no window: the picture fills the view's bounds and
    /// aspect-fits inside it.
    @MainActor
    func testAClipWithNoWindowFillsItsBounds() {
        let view = makeView(window: nil)
        let before = view.bounds.size

        view.layoutSubviews()

        XCTAssertEqual(view.bounds.size.width, before.width, accuracy: 0.0001)
        XCTAssertEqual(view.bounds.size.height, before.height, accuracy: 0.0001)
        XCTAssertEqual(view.clipLayerFrameForTesting, CGRect(origin: .zero, size: page))
    }

    /// A degenerate window must not divide by zero. `SoloClipPage` cannot produce
    /// one, but the view takes the rect from a stored plan.
    @MainActor
    func testADegenerateWindowFallsBackToTheWholeView() {
        let view = makeView(window: NormalizedRect(x: 0, y: 0, width: 0, height: 1))

        view.layoutSubviews()

        XCTAssertEqual(view.clipLayerFrameForTesting, CGRect(origin: .zero, size: page))
    }

    /// The full layout pass, driven by UIKit rather than by hand: a resize inside
    /// `layoutSubviews` would keep `layoutIfNeeded` from returning.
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

    /// `SoloClipPage` must still hand a wide clip a window, or the layout tests
    /// above would cover a path nothing uses.
    func testSoloClipPageStillWindowsAWideClip() throws {
        let frame = TemplateFrame(aspect: 16.0 / 9.0)
        let solved = try XCTUnwrap(SoloClipPage.window(frame: frame, isVideo: true))

        XCTAssertEqual(solved.crop.width, 0.421875, accuracy: 0.0001)
        XCTAssertEqual(solved.crop.height, 1, accuracy: 0.0001)
        XCTAssertEqual(solved.rect.width, 1, accuracy: 0.0001)
        // The window is narrower than the clip; the layout divides by this width.
        XCTAssertLessThan(solved.crop.width, 1)
    }

    /// The same frame as a photograph gets no window.
    func testSoloClipPageLeavesAPhotographAlone() {
        let frame = TemplateFrame(aspect: 16.0 / 9.0)
        XCTAssertNil(SoloClipPage.window(frame: frame, isVideo: false))
    }

    /// The layer the layout writes to is not the one holding the view's geometry,
    /// so `layoutSubviews` cannot invalidate the layout that called it.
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
