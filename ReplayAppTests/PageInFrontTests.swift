#if DEBUG
import ReplayCore
import SwiftUI
import UIKit
import XCTest
@testable import Replay

/// What the buttons and the words at the foot are about is what is in front of
/// the reader.
@MainActor
final class PageInFrontTests: XCTestCase {
    private func model(_ posts: [PostSpec]) -> AppModel {
        let model = AppModel(photoLibrary: PhotoLibraryAdapter())
        var state = PersistedReplayState()
        state.checkpoint.lastCompletedAt = .now
        state.feedState.queue = posts
        state.assets = Set(posts.flatMap(\.orderedAssetIDs)).sorted().map {
            AssetRecord(
                stableID: $0, creationDate: Date(timeIntervalSince1970: 1_700_000_000),
                coordinate: Coordinate(latitude: 12, longitude: -38), mediaType: .photo
            )
        }
        // The feed shows only what has been read for words.
        for asset in state.assets {
            state.signals[asset.stableID] = VisionSignals(
                assetID: asset.stableID, aestheticScore: 0.5, textReadLongestSide: 1_024
            )
        }
        model.replacePersistedStateForTesting(state)
        model.phase = .ready
        addTeardownBlock { @MainActor in
            model.pendingSaveTask?.cancel()
            model.refillTask?.cancel()
        }
        return model
    }

    private func post(_ id: String, photographs: Int, place: String = "Harbour") -> PostSpec {
        PostSpec(
            id: id, archetype: .photoDump,
            orderedAssetIDs: (0..<photographs).map { "\(id)-\($0)" },
            cropRects: [:], headline: place, subhead: "14 November 2023",
            trackID: "track", seed: 1,
            provenance: PostProvenance(lens: .hero, clusterID: id, candidateID: id),
            cohesionScore: 1
        )
    }

    private func open(
        _ model: AppModel, at text: UIContentSizeCategory = .large
    ) throws -> UIWindow {
        let scene = try XCTUnwrap(PageSnapshot.scene)
        let window = UIWindow(windowScene: scene)
        window.traitOverrides.preferredContentSizeCategory = text
        window.rootViewController = UIHostingController(rootView: FeedView().environment(model))
        window.isHidden = false
        addTeardownBlock { @MainActor in
            window.isHidden = true
            model.playback.stop()
        }
        return window
    }

    private func until(_ isTrue: () -> Bool) async throws -> Bool {
        for _ in 0..<200 where !isTrue() { try await Task.sleep(for: .milliseconds(50)) }
        return isTrue()
    }

    private func pagers(in view: UIView) -> [PagerCollectionView] {
        (view as? PagerCollectionView).map { [$0] } ?? view.subviews.flatMap(pagers)
    }

    /// The pages of a post, which lie side by side.
    private func carousel(in view: UIView) -> UIScrollView? {
        if let found = view as? UIScrollView, !(found is UICollectionView),
           found.contentSize.width > found.bounds.width + 1 { return found }
        return view.subviews.lazy.compactMap { self.carousel(in: $0) }.first
    }

    private func page(of carousel: UIScrollView) -> Int {
        Int((carousel.contentOffset.x / max(1, carousel.bounds.width)).rounded())
    }

    /// Somebody turns the pages of a post in Loved and closes it. The feed still
    /// shows the page they left there, and that is the one share sends.
    func testAfterLovedShareIsAboutThePageTheFeedShows() async throws {
        for left in [0, 1] {
            let story = post("story\(left)", photographs: 7)
            let model = model([story, post("other", photographs: 1)])
            XCTAssertGreaterThan(model.plannedPages(for: story).count, 2)
            model.recordCarouselPage(left, for: story.id)
            let window = try open(model)
            func pages(of pager: Int) -> UIScrollView? {
                let pagers = pagers(in: window)
                return pagers.indices.contains(pager) ? carousel(in: pagers[pager]) : nil
            }
            let isThere = try await until { pages(of: 0).map(page) == left }
            XCTAssertTrue(isThere, "the feed on page \(left)")

            model.lovedShelf = [story]
            let isOpen = try await until { pages(of: 1).map(page) == left }
            XCTAssertTrue(isOpen, "Loved opens on the same page")
            // What every turned page of a post does.
            model.recordCarouselPage(2, for: story.id)

            model.lovedShelf = nil
            let isClosed = try await until { pagers(in: window).count == 1 }
            XCTAssertTrue(isClosed)
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(pages(of: 0).map(page), left, "the feed stays where it was")
            XCTAssertEqual(model.carouselPage(for: story.id), left, "and share is about that")
        }
    }

    /// A long name runs over the whole width at the accessibility sizes, and the room
    /// that is measured for the words lies over the heart and share.
    func testAtLargeTextTheButtonsAreNotTheWords() async throws {
        let name = "The old lighthouse at the far end of the long harbour"
        let model = model([post("far", photographs: 1, place: name)])
        for text in [UIContentSizeCategory.large, .accessibilityMedium, .accessibilityLarge] {
            let window = try open(model, at: text)
            var press: CaptionPress?
            let glass = window.bounds
            let line = glass.height - ReplayStyle.footCentre
            let isThere = try await until {
                press = pagers(in: window).first?.gestureRecognizers?
                    .compactMap { $0 as? CaptionPress }.first
                return press.map { answers($0, at: CGPoint(x: 30, y: line)) } == true
            }
            XCTAssertTrue(isThere, "the words lead to the earth at \(text.rawValue)")
            let words = try XCTUnwrap(press)
            let share = glass.width - ReplayStyle.margin - ReplayStyle.button / 2
            for (button, x) in [("share", share), ("heart", share - ReplayStyle.button)] {
                XCTAssertFalse(
                    answers(words, at: CGPoint(x: x, y: line)), "\(button) at \(text.rawValue)"
                )
            }
            window.isHidden = true
        }
    }

    /// The heart and share are back while the photograph still opens out of its light.
    /// The words turn it round then, and the buttons at their end do not.
    func testWhileThePhotographOpensTheButtonsAreNotTheWords() async throws {
        let name = "The old lighthouse at the far end of the long harbour"
        for text in [UIContentSizeCategory.large, .accessibilityMedium, .accessibilityLarge] {
            let model = model([post("far", photographs: 1, place: name)])
            let window = try open(model, at: text)
            let glass = window.bounds
            let line = glass.height - ReplayStyle.footCentre
            let onTheWords = CGPoint(x: 30, y: line)
            var press: CaptionPress?
            let isThere = try await until {
                press = pagers(in: window).first?.gestureRecognizers?
                    .compactMap { $0 as? CaptionPress }.first
                return press.map { answers($0, at: onTheWords) } == true
            }
            XCTAssertTrue(isThere, "the words lead to the earth at \(text.rawValue)")
            let words = try XCTUnwrap(press)
            let look = try XCTUnwrap(look(of: pagers(in: window)[0]))

            words.perform(Selector(("recognised")))
            let visit = try XCTUnwrap(look.visit)
            let isAway = try await until { visit.stage == .standing }
            XCTAssertTrue(isAway, "the earth stands at \(text.rawValue)")
            visit.open()
            let isOpening = try await until { visit.stage == .opening }
            XCTAssertTrue(isOpening)
            XCTAssertNotNil(look.visit, "it still opens")
            XCTAssertFalse(look.isAway, "the heart and share are back")

            XCTAssertTrue(answers(words, at: onTheWords), "the words at \(text.rawValue)")
            let share = glass.width - ReplayStyle.margin - ReplayStyle.button / 2
            for (button, x) in [("share", share), ("heart", share - ReplayStyle.button)] {
                XCTAssertFalse(
                    answers(words, at: CGPoint(x: x, y: line)), "\(button) at \(text.rawValue)"
                )
            }
            window.isHidden = true
        }
    }

    private func look(of pager: PagerCollectionView) -> FeedLook? {
        func part(_ name: String, of whole: Any) -> Any? {
            Mirror(reflecting: whole).children.first { $0.label == name }?.value
        }
        return pager.delegate.flatMap { part("parent", of: $0) as? FeedPagerView }?.look
    }

    /// Whether a finger that lands there is on the words.
    private func answers(_ press: CaptionPress, at point: CGPoint) -> Bool {
        let finger = Finger(at: point)
        press.touchesBegan([finger], with: Landing(of: finger))
        defer { press.reset() }
        // Outside a real touch its state says nothing. The words it holds do.
        let held = Mirror(reflecting: press).children.first { $0.label == "button" }
        return held.map { !Mirror(reflecting: $0.value).children.isEmpty } ?? false
    }

    private final class Finger: UITouch {
        private let point: CGPoint
        init(at point: CGPoint) { self.point = point }
        override func location(in view: UIView?) -> CGPoint { point }
    }

    private final class Landing: UIEvent {
        private let finger: UITouch
        init(of finger: UITouch) { self.finger = finger }
        override func touches(for gesture: UIGestureRecognizer) -> Set<UITouch>? { [finger] }
    }
}
#endif
