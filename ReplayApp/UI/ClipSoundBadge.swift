import SwiftUI

/// What a clip says about itself: a speaker after a tap, showing what is really
/// heard, "Tap for sound" on a silent clip, and "Tap to play" on one that has
/// not started because the iPhone is set not to play videos unasked.
///
/// The feed and the intro both use it, so the intro teaches the feed's own
/// gesture and the three hints are three in all.
struct ClipSoundBadge: View {
    /// The clip playing in front of the reader, or `nil`.
    let clipID: String?
    let hasSound: Bool
    let isHeard: Bool
    let isWaiting: Bool
    /// Counts the reader's taps on clips. Every change shows the speaker.
    let taps: Int
    /// From the bottom of the screen to the hint, clear of the caption.
    var hintInset: CGFloat = 190

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Self.hintCountKey) private var hintsShown = 0
    @State private var badgeVisible = false
    @State private var hintVisible = false
    /// One hint per visit to a clip, whatever its sound does meanwhile.
    @State private var hintedClipID: String?

    static let hintCountKey = "replay.soundHintCount"
    static let hintLimit = 3

    private struct HintTrigger: Equatable {
        let clipID: String?
        let isWorthSaying: Bool
    }

    private var hint: HintTrigger {
        HintTrigger(clipID: clipID, isWorthSaying: hasSound && !isHeard && !isWaiting)
    }

    var body: some View {
        ZStack {
            if badgeVisible {
                Image(systemName: isHeard ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(ReplayStyle.ink)
                    .padding(22)
                    .background(.black.opacity(0.6), in: Circle())
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .scale(scale: 0.6).combined(with: .opacity)
                    )
            }

            if clipID != nil, isWaiting {
                words("Tap to play", systemImage: "play.fill")
            } else if hintVisible {
                words("Tap for sound", systemImage: "speaker.slash.fill")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .sensoryFeedback(.selection, trigger: taps)
        // Shown by the tap itself, not by a task keyed on the count: a page
        // that comes back on screen starts its tasks again, and nobody tapped.
        .onChange(of: taps) {
            withAnimation(ReplayStyle.chrome) { hintVisible = false }
            withAnimation(reduceMotion ? ReplayStyle.chrome : .spring(duration: 0.3, bounce: 0.4)) {
                badgeVisible = true
            }
        }
        .onDisappear {
            badgeVisible = false
            hintVisible = false
        }
        .task(id: badgeVisible ? taps : 0) {
            guard badgeVisible,
                  (try? await Task.sleep(for: .milliseconds(900))) != nil
            else { return }
            withAnimation(.easeOut(duration: 0.25)) { badgeVisible = false }
        }
        .onChange(of: isHeard) { _, heard in
            // Heard after a tap: the gesture is learned, and the hint is done.
            if heard, taps > 0 { hintsShown = Self.hintLimit }
        }
        .task(id: hint) {
            hintVisible = false
            guard let clipID, hint.isWorthSaying, hintedClipID != clipID,
                  hintsShown < Self.hintLimit,
                  (try? await Task.sleep(for: .milliseconds(800))) != nil
            else { return }
            hintedClipID = clipID
            hintsShown += 1
            withAnimation(.easeOut(duration: 0.3)) { hintVisible = true }
            guard (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            withAnimation(.easeOut(duration: 0.35)) { hintVisible = false }
        }
        .onChange(of: clipID) { _, id in
            if id == nil { hintedClipID = nil }
        }
    }

    private func words(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(ReplayStyle.smallStrong)
            .foregroundStyle(ReplayStyle.ink)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(.black.opacity(0.6), in: Capsule())
            .padding(.bottom, hintInset)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .transition(.opacity)
    }
}
