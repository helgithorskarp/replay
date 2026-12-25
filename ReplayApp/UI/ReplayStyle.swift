import ReplayCore
import SwiftUI

/// One set of measurements for every screen.
///
/// The wordmark, the captions and the buttons stand in the same place from
/// launch to the last post because they all read these numbers. Type uses the
/// system's text styles, so it grows with the reader's own text size.
enum ReplayStyle {
    // MARK: Space

    /// Left and right margin of everything that is not a photograph.
    static let margin: CGFloat = 18
    /// Every round glass button, everywhere.
    static let button = CGFloat(PageMetrics.button)
    static let buttonSpacing: CGFloat = 10
    /// The wordmark's centre, measured down from the top of the glass.
    ///
    /// Never from the safe area: that is 59 or 62 on one phone and zero to a
    /// view that already ignores it, so the mark moved between screens. The
    /// pages are planned around the same number.
    @MainActor static var wordmarkCentre: CGFloat {
        let screen = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.screen.bounds.size }.first
        return wordmarkCentre(screen: screen ?? .zero)
    }
    /// A phone with a home button has a clock a third as tall, and a page so
    /// short that a mark standing as low as on the others covers the picture.
    static func wordmarkCentre(screen: CGSize) -> CGFloat {
        screen.height < screen.width * 2 ? 48 : CGFloat(PageMetrics.wordmarkCentre)
    }
    /// The top and the foot of the header's buttons, from the top of the glass.
    @MainActor static var headerTop: CGFloat { wordmarkCentre - button / 2 }
    @MainActor static var headerFloor: CGFloat { wordmarkCentre + button / 2 }
    /// The top of the position bar.
    @MainActor static var positionBar: CGFloat {
        headerFloor + CGFloat(PageMetrics.positionBarGap)
    }
    /// The caption's last baseline and the foot of the buttons beside it,
    /// measured up from the bottom of the screen.
    static let captionFloor: CGFloat = 60

    /// The corner the heart and share stand in, with a little room around them.
    static func actionColumn(in page: CGRect) -> CGRect {
        let width = button + margin * 2
        let height = captionFloor + button * 2 + buttonSpacing + margin
        return CGRect(
            x: page.maxX - width, y: page.maxY - height,
            width: width, height: height
        )
    }

    // MARK: The foot

    /// The line words and buttons stand on at the foot of every screen, as far
    /// up from the bottom of the glass as the wordmark is down from the top.
    @MainActor static var footCentre: CGFloat { wordmarkCentre }
    /// The middle of the marks under the words, from the bottom of the glass.
    @MainActor static var marksCentre: CGFloat { wordmarkCentre < 60 ? 16 : 40 }
    /// Two neighbouring buttons on one piece of glass.
    static let capsule = CGSize(width: 92, height: button)

    /// The button of a page of words: its height, and how far its lower edge
    /// stands above the bottom of the glass.
    static let pageButton: CGFloat = 50
    static let pageButtonFloor: CGFloat = 74
    /// The room between the words and the button they stand on.
    static let pageWordsGap: CGFloat = 28

    // MARK: Type

    /// "Replay". The one fixed size: it is a mark, not a sentence.
    static let wordmark = Font.system(size: 17, weight: .heavy)
    static let wordmarkTracking: CGFloat = -0.6
    static let title = Font.system(.title, weight: .bold)
    static let titleTracking: CGFloat = -0.5
    static let buttonLabel = Font.headline
    static let body = Font.subheadline
    static let small = Font.footnote
    static let smallStrong = Font.footnote.weight(.semibold)
    static let label = Font.caption2
    static let headerGlyph = Font.system(size: 15, weight: .semibold)
    static let actionGlyph = Font.system(size: 18, weight: .semibold)
    /// Every sign in a capsule at the top and at the foot.
    static let capsuleGlyph = Font.system(size: 17, weight: .semibold)

    // MARK: Ink, on black or on the mount

    static let ink = Color.white
    static let secondInk = Color.white.opacity(0.85)
    /// The quietest text allowed. Anything fainter is unreadable outdoors.
    static let quietInk = Color.white.opacity(0.7)
    /// Behind a control when the reader has turned transparency down.
    static let solidControl = Color(white: 0.11)
    /// A heart that has been given: the red of the icon, and the only colour
    /// the app itself ever shows.
    static let liked = Color(red: 1, green: 0.294, blue: 0.271)
    /// A light on the earth, where a photograph was taken.
    static let lightCore = Color(red: 1, green: 0.937, blue: 0.839)
    static let lightGlow = Color(red: 1, green: 0.604, blue: 0.361)

    // MARK: Movement

    /// The loading screen giving way to the first post.
    static let arrival = Animation.smooth(duration: arrivalSeconds)
    /// The same move where UIKit makes it.
    static let arrivalSeconds = 0.7
    static let reducedArrivalSeconds = 0.25
    static let chrome = Animation.easeOut(duration: 0.15)
    /// A cropped picture easing to its whole shape under a hold, and back.
    static let open = Animation.smooth(duration: 0.4)
    static let reducedMotion = Animation.easeInOut(duration: reducedArrivalSeconds)
}
