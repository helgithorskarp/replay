import SwiftUI
import UIKit

/// Shows the edge of the next page for a moment and lets this one settle again.
/// The scroll view really goes there, a little further on every frame, so what
/// is seen is the next page itself, and a finger can take over at any point.
@MainActor
final class PageNudge: NSObject {
    private static let out = Spring(duration: 0.5, bounce: 0)
    private static let back = Spring(duration: 0.6, bounce: 0)
    private static let turn = 0.65, end = 1.5

    private weak var scrollView: UIScrollView?
    private var link: CADisplayLink?
    private var home = CGPoint.zero
    private var reach = CGPoint.zero
    private var began: CFTimeInterval?
    private var done: ((Bool) -> Void)?

    /// False when a finger ended it.
    func run(on scrollView: UIScrollView, by reach: CGPoint) async -> Bool {
        stop()
        return await withCheckedContinuation { continuation in
            self.scrollView = scrollView
            self.reach = reach
            home = scrollView.contentOffset
            began = nil
            done = { continuation.resume(returning: $0) }
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    /// How much of the way it has gone after this many seconds.
    static func progress(at time: Double) -> Double {
        time < turn
            ? out.value(target: 1, time: time)
            : 1 - back.value(target: 1, time: time - turn)
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let scrollView else { return finish(true) }
        let start = began ?? link.timestamp
        began = start
        let time = link.targetTimestamp - start
        guard time < Self.end else {
            scrollView.contentOffset = home
            return finish(true)
        }
        let part = Self.progress(at: time)
        scrollView.contentOffset = CGPoint(
            x: home.x + reach.x * part, y: home.y + reach.y * part
        )
    }

    /// A finger is on the glass. It holds the page where it was caught; if it
    /// does not drag it anywhere, the page goes home.
    func stop() {
        guard link != nil else { return }
        finish(false)
        Task { [weak scrollView, home] in
            repeat {
                try? await Task.sleep(for: .milliseconds(60))
            } while scrollView?.isTracking == true
            guard let scrollView, !scrollView.isDragging, !scrollView.isDecelerating
            else { return }
            scrollView.setContentOffset(home, animated: true)
        }
    }

    private func finish(_ isWhole: Bool) {
        link?.invalidate()
        link = nil
        let done = done
        self.done = nil
        done?(isWhole)
    }
}
