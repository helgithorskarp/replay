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
    /// The page that shows, and the ground above its first picture.
    private var coming: () -> Coming? = { nil }
    private weak var raised: UIView?

    struct Coming {
        let page: UIView
        let ground: CGFloat
    }
    private var done: ((Bool) -> Void)?

    /// False when a finger ended it. A page that begins with bare ground is
    /// raised by that much while it peeps out, because what is promised is
    /// another photograph.
    func run(
        on scrollView: UIScrollView, by reach: CGPoint,
        coming: @escaping () -> Coming? = { nil }
    ) async -> Bool {
        stop()
        self.coming = coming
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
            // Out of sight again.
            settle(in: 0)
            return finish(true)
        }
        let part = Self.progress(at: time)
        scrollView.contentOffset = CGPoint(
            x: home.x + reach.x * part, y: home.y + reach.y * part
        )
        raise()
    }

    /// The page exists only from the first step on, when less than a point of it
    /// is in sight.
    private func raise() {
        guard raised == nil, let coming = coming(), coming.ground > 0 else { return }
        raised = coming.page
        coming.page.clipsToBounds = true
        coming.page.layer.sublayerTransform = CATransform3DMakeTranslation(0, -coming.ground, 0)
    }

    private func settle(in seconds: TimeInterval) {
        guard let raised else { return }
        self.raised = nil
        let layer = raised.layer
        if seconds > 0 {
            let ease = CABasicAnimation(keyPath: "sublayerTransform")
            ease.fromValue = layer.sublayerTransform
            ease.duration = seconds
            ease.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(ease, forKey: "settle")
        }
        layer.sublayerTransform = CATransform3DIdentity
    }

    /// A finger is on the glass. It holds the page where it was caught; if it
    /// does not drag it anywhere, the page goes home.
    func stop() {
        guard link != nil else { return }
        finish(false)
        settle(in: 0.2)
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
        coming = { nil }
        let done = done
        self.done = nil
        done?(isWhole)
    }
}
