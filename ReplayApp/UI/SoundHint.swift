import SwiftUI

/// Decides when a silent clip says "Tap for sound": a moment after it has
/// started, three times in all, and never again once a tap was heard. The feed
/// and the intro both ask here, so the three are three in all.
struct SoundHint: ViewModifier {
    /// The clip playing in front of the reader, or `nil`.
    let clipID: String?
    let hasSound: Bool
    let isHeard: Bool
    /// The iPhone is set not to play videos unasked, and this one waits.
    let isWaiting: Bool
    /// Counts the reader's taps on clips.
    let taps: Int
    let say: (Bool) -> Void

    @AppStorage(Self.countKey) private var said = 0
    /// Once per visit to a clip, whatever its sound does meanwhile.
    @State private var lastClipID: String?

    static let countKey = "replay.soundHintCount"
    static let limit = 3

    private struct Moment: Equatable {
        let clipID: String?
        let isWorthSaying: Bool
    }

    private var moment: Moment {
        Moment(clipID: clipID, isWorthSaying: hasSound && !isHeard && !isWaiting)
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if clipID != nil, isWaiting { WaitingClip() }
            }
            .sensoryFeedback(.selection, trigger: taps)
            .onChange(of: isHeard) { _, heard in
                // Heard after a tap: the gesture is learned.
                if heard, taps > 0 { said = Self.limit }
            }
            .onChange(of: taps) { say(false) }
            .task(id: moment) {
                say(false)
                guard let clipID, moment.isWorthSaying, lastClipID != clipID,
                      said < Self.limit,
                      (try? await Task.sleep(for: .milliseconds(800))) != nil
                else { return }
                lastClipID = clipID
                said += 1
                say(true)
            }
            .onChange(of: clipID) { _, id in
                if id == nil { lastClipID = nil }
            }
    }
}

/// On a clip that waits for a tap. A sign and not words: every paused video on
/// this phone looks like this.
private struct WaitingClip: View {
    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(ReplayStyle.ink)
            // Its weight lies to the left of its middle.
            .offset(x: 2)
            .frame(width: 64, height: 64)
            .controlGlass(in: .circle)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
