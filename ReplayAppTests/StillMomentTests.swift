#if DEBUG
import ReplayCore
import SwiftUI
import UIKit
import XCTest
@testable import Replay

/// One photograph that has its page to itself, in the real feed: what two fingers get to
/// see of it, and how it comes to rest.
@MainActor
final class StillMomentTests: XCTestCase {
    private var model: AppModel!
    private var window: UIWindow!
    /// How many pixels wide a photograph was asked for while two fingers had it open.
    private var asked: [CGFloat] = []

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        model?.playback.stop()
        model?.pendingSaveTask?.cancel()
        model?.refillTask?.cancel()
        model = nil
        PhoneState.tell()
    }

    // MARK: The feed

    private struct Photograph {
        var id: String
        var kind = MediaType.photo
        var pixels = CGSize(width: 4_032, height: 3_024)
        var framing: PhotoFraming?
    }

    /// One post for each of them, green on the left and blue on the right.
    private func open(_ photographs: [Photograph], startsByItself: Bool = true) async throws {
        UserDefaults.standard.removeObject(forKey: "replay.resumePostID")
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        self.model = model
        asked = []
        let scene = try XCTUnwrap(PageSnapshot.scene)
        window = UIWindow(windowScene: scene)
        model.pageMeasured(window.bounds.size, pixels: UITraitCollection.current.displayScale)
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        state.feedState.queue = photographs.map {
            PostSpec(
                id: $0.id, archetype: .photoDump, orderedAssetIDs: [$0.id], cropRects: [:],
                headline: "Harbour", subhead: "14 November 2023", trackID: "track", seed: 1,
                provenance: PostProvenance(lens: .hero, clusterID: $0.id, candidateID: $0.id),
                cohesionScore: 1
            )
        }
        state.assets = photographs.map {
            AssetRecord(
                stableID: $0.id, creationDate: Date(timeIntervalSince1970: 1_700_000_000),
                coordinate: Coordinate(latitude: 44.0, longitude: -30.0), mediaType: $0.kind,
                pixelWidth: Int($0.pixels.width), pixelHeight: Int($0.pixels.height)
            )
        }
        for photograph in photographs {
            state.signals[photograph.id] = VisionSignals(
                assetID: photograph.id, aestheticScore: 0.5, textReadLongestSide: 1_024
            )
            state.signals[photograph.id]?.framing = photograph.framing
        }
        model.replacePersistedStateForTesting(state)
        model.phase = .ready
        model.playback.setMuted(true)
        stage.startsByItself = { startsByItself }
        stage.fetch = { _, _ in nil }
        stage.closer = { [weak self] _, _, size in
            self?.asked.append(size.width)
            return UIGraphicsImageRenderer(size: size, format: .init(for: .init(displayScale: 1)))
                .image { UIColor.red.setFill(); $0.fill(CGRect(origin: .zero, size: size)) }
        }
        for (photograph, post) in zip(photographs, state.feedState.queue) {
            for picture in model.plannedPages(for: post).flatMap({
                $0.pictures(on: PageSize(window.bounds.size))
            }) {
                PageSnapshot.store(
                    .green, as: picture.assetID, page: window.bounds.size,
                    pixels: CGSize(
                        width: 900, height: 900 * photograph.pixels.height / photograph.pixels.width
                    ),
                    at: picture, rightHalf: .blue
                )
            }
        }
        window.rootViewController = UIHostingController(rootView: FeedView().environment(model))
        window.isHidden = false
        let isThere = try await until { self.model.picturesInFront == [photographs[0].id] }
        XCTAssertTrue(isThere)
    }

    private func all<View: UIView>(_ kind: View.Type, in view: UIView) -> [View] {
        (view as? View).map { [$0] } ?? view.subviews.flatMap { all(kind, in: $0) }
    }
    private var pager: PagerCollectionView? {
        window.flatMap { all(PagerCollectionView.self, in: $0).first }
    }
    private var stage: LiveStage { model.photoLibrary.liveStage }

    /// The page is turned, and the pager says that it has landed.
    private func turn(to page: Int) throws {
        let pager = try XCTUnwrap(pager)
        pager.contentOffset.y = CGFloat(page) * pager.bounds.height
        pager.layoutIfNeeded()
        pager.delegate?.scrollViewDidEndDecelerating?(pager)
    }

    private func until(_ seconds: Double = 10, _ isTrue: () -> Bool) async throws -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while !isTrue(), .now < end { try await Task.sleep(for: .milliseconds(20)) }
        return isTrue()
    }

    private func look() throws -> FeedLook {
        func part(_ name: String, of whole: Any) -> Any? {
            Mirror(reflecting: whole).children.first { $0.label == name }?.value
        }
        let delegate = try XCTUnwrap(pager?.delegate)
        return try XCTUnwrap(part("parent", of: delegate) as? FeedPagerView).look
    }

    /// Whether the middle of the glass is red: the picture with more pixels.
    private var showsMorePixels: Bool {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.translateBy(x: -window.bounds.midX + 20, y: -window.bounds.midY)
        UIGraphicsPushContext(context)
        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        UIGraphicsPopContext()
        return bytes[0] > 100 && bytes[1] < 80 && bytes[2] < 80
    }

    // MARK: A closer look

    /// As many pixels as the zoom needs, out of the file, and let go of afterwards.
    func testTwoFingersSeeMoreOfThePhotographAndNothingOfItStays() async throws {
        try await open([Photograph(id: "sign"), Photograph(id: "next")])
        let look = try look(), scale = UITraitCollection.current.displayScale
        XCTAssertFalse(showsMorePixels)
        XCTAssertEqual(PinchZoom.closeness(at: 1.2), 1)
        look.closeness = PinchZoom.closeness(at: 1.4)
        let comes = try await until { self.showsMorePixels }
        XCTAssertTrue(comes, "more of the photograph")
        XCTAssertEqual(asked, [2 * window.bounds.width * scale], "of the page in front alone")
        look.closeness = PinchZoom.closeness(at: 3.2)
        let more = try await until { self.asked.count == 2 }
        XCTAssertTrue(more)
        XCTAssertEqual(try XCTUnwrap(asked.last), min(4_032, 4 * window.bounds.width * scale))
        look.closeness = 1
        let goes = try await until(3) { !self.showsMorePixels }
        XCTAssertTrue(goes, "it is let go of when the page is at rest")
    }

    /// Never more than twenty-four million, and a small file is not asked twice for what is
    /// there already.
    func testACloserLookAsksForNoMoreThanThereIs() async throws {
        try await open([
            Photograph(id: "huge", pixels: CGSize(width: 8_064, height: 6_048)),
            Photograph(id: "small", pixels: CGSize(width: 900, height: 675)),
            Photograph(id: "clip", kind: .video),
        ])
        let look = try look()
        look.closeness = 4
        let comes = try await until { !self.asked.isEmpty }
        XCTAssertTrue(comes)
        XCTAssertLessThanOrEqual(asked[0] * asked[0] * 3 / 4, 24_000_001)
        look.closeness = 1
        asked = []
        for page in [1, 2] {
            try turn(to: page)
            try await Task.sleep(for: .milliseconds(300))
            look.closeness = 4
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(asked, [], "page \(page)")
            look.closeness = 1
        }
    }
}
#endif
