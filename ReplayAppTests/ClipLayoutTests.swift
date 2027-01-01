#if DEBUG
import AVFoundation
import XCTest
import UIKit
@testable import Replay
import ReplayCore

/// Laying out the player view must not change the view's own geometry.
///
/// SwiftUI gives the view its size, also sixty times a second while a held page
/// eases open. A layout that wrote to the view's backing layer would resize the
/// view from inside its own layout pass, which asks for another pass, and never
/// lets go of the main thread. So the clip is a sublayer, and laying out twice is
/// the same as laying out once.
final class ClipLayoutTests: XCTestCase {
    private let page = CGSize(width: 1_049, height: 590)

    @MainActor
    private func makeView() -> PlayerLayerView {
        let view = PlayerLayerView()
        view.frame = CGRect(origin: .zero, size: page)
        return view
    }

    @MainActor
    func testTheClipFillsTheViewHoweverOftenItIsLaidOut() {
        let view = makeView()
        for pass in 1...8 {
            view.layoutSubviews()
            XCTAssertEqual(view.bounds.size, page, "pass \(pass) resized the view")
            XCTAssertEqual(
                view.clipLayerFrameForTesting, CGRect(origin: .zero, size: page),
                "pass \(pass) moved the picture"
            )
        }
    }

    /// The full layout pass, driven by UIKit rather than by hand: a resize inside
    /// `layoutSubviews` would keep `layoutIfNeeded` from returning.
    @MainActor
    func testTheClipFollowsAViewThatChangesItsSize() {
        let host = UIView(frame: CGRect(origin: .zero, size: page))
        let view = makeView()
        host.addSubview(view)
        for width in stride(from: page.width, through: 440, by: -120) {
            let size = CGSize(width: width, height: width * page.height / page.width)
            view.frame.size = size
            host.setNeedsLayout()
            host.layoutIfNeeded()
            view.layoutIfNeeded()
            XCTAssertEqual(view.clipLayerFrameForTesting, CGRect(origin: .zero, size: size))
        }
    }

    /// The layer the layout writes to is not the one holding the view's geometry,
    /// so `layoutSubviews` cannot invalidate the layout that called it.
    @MainActor
    func testThePlayerLayerIsNotTheViewsBackingLayer() {
        let view = makeView()
        XCTAssertTrue(view.clipLayerIsNotTheBackingLayerForTesting)
    }

    /// The clip stays out of the way of its poster until it has a frame to
    /// show, and showing it moves nothing.
    @MainActor
    func testTheClipAppearsWithItsFirstFrameAndMovesNothing() async throws {
        guard await Loudspeaker.works else { throw XCTSkip("no sound starts on this machine") }
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ShareExportTests.makeClip(at: url)
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.first as? UIWindowScene
        )
        let window = UIWindow(windowScene: scene)
        let view = makeView()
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
