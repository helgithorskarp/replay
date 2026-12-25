import SwiftUI

/// The wordmark and the two controls that belong to the whole feed. Pinned above
/// the pager, so a swipe moves the photograph and nothing else.
struct FeedHeader: View {
    let isMuted: Bool
    let toggleMuted: () -> Void
    /// Nil where there is nothing to go back up to, and then "Replay" is only a
    /// name.
    var backToTop: (() -> Void)?
    /// The intro has nothing to put in the menu.
    var showsMenu = true
    var showLoved: () -> Void = {}
    var showSettings: () -> Void = {}
    /// Nil on the card at the end, where there is no story to put away.
    var story: StoryActions?

    struct StoryActions {
        let neverShowTitle: String
        let hide: () -> Void
        let neverShow: () -> Void
    }

    var body: some View {
        HStack(spacing: ReplayStyle.buttonSpacing) {
            HeaderTitle(text: "Replay", backToTop: backToTop)
            Spacer()
            GlassEffectContainer(spacing: ReplayStyle.buttonSpacing) {
                HStack(spacing: ReplayStyle.buttonSpacing) {
                    HeaderSpeaker(isMuted: isMuted, toggle: toggleMuted)
                    if showsMenu { menu }
                }
            }
        }
    }

    private var menu: some View {
        Menu {
            Button("Loved", systemImage: "heart", action: showLoved)
            Button("Settings", systemImage: "gearshape", action: showSettings)
            if let story {
                Divider()
                Button("Hide this story", systemImage: "eye.slash", action: story.hide)
                Button(
                    story.neverShowTitle,
                    systemImage: "hand.raised",
                    role: .destructive,
                    action: story.neverShow
                )
            }
        } label: {
            HeaderGlyph(systemImage: "ellipsis")
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .controlGlass(in: .circle)
        .accessibilityLabel("Menu")
        .accessibilityShowsLargeContentViewer {
            Label("Menu", systemImage: "ellipsis")
        }
    }
}

/// The same header over the loved posts: their name, and the way out.
struct LovedHeader: View {
    let isMuted: Bool
    let toggleMuted: () -> Void
    let backToTop: (() -> Void)?
    let close: () -> Void

    var body: some View {
        HStack(spacing: ReplayStyle.buttonSpacing) {
            HeaderTitle(text: "Loved", backToTop: backToTop)
            Spacer()
            GlassEffectContainer(spacing: ReplayStyle.buttonSpacing) {
                HStack(spacing: ReplayStyle.buttonSpacing) {
                    HeaderSpeaker(isMuted: isMuted, toggle: toggleMuted)
                    Button(action: close) { HeaderGlyph(systemImage: "xmark") }
                        .buttonStyle(.plain)
                        .controlGlass(in: .circle)
                        .accessibilityLabel("Close")
                        .accessibilityShowsLargeContentViewer {
                            Label("Close", systemImage: "xmark")
                        }
                }
            }
        }
    }
}

extension View {
    /// Where the header stands, everywhere it stands.
    func pinnedAsHeader(topInset: CGFloat) -> some View {
        padding(.horizontal, ReplayStyle.margin)
            .padding(
                .top,
                ReplayStyle.headerFloor(safeArea: topInset) - ReplayStyle.button
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .foregroundStyle(ReplayStyle.ink)
    }
}

private struct HeaderTitle: View {
    let text: String
    let backToTop: (() -> Void)?

    var body: some View {
        if let backToTop {
            Button(action: backToTop) { mark }
                .buttonStyle(.plain)
                .accessibilityLabel("\(text), back to the top")
                .accessibilityAddTraits(.isHeader)
        } else {
            mark.accessibilityAddTraits(.isHeader)
        }
    }

    /// Two shadows: a tight one that survives a white photograph, and a soft
    /// one for depth. Either alone disappears.
    private var mark: some View {
        Text(text)
            .font(ReplayStyle.wordmark)
            .tracking(ReplayStyle.wordmarkTracking)
            .foregroundStyle(ReplayStyle.ink)
            .shadow(color: .black.opacity(0.55), radius: 1.5)
            .shadow(color: .black.opacity(0.45), radius: 7, y: 2)
            .frame(height: ReplayStyle.button)
            // Wider than the word, without moving it off the margin.
            .padding(.trailing, ReplayStyle.margin)
            .contentShape(.rect)
            .accessibilityShowsLargeContentViewer { Text(text) }
    }
}

private struct HeaderSpeaker: View {
    let isMuted: Bool
    let toggle: () -> Void

    var body: some View {
        let label = isMuted ? "Turn sound on" : "Turn sound off"
        let symbol = isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        Button(action: toggle) { HeaderGlyph(systemImage: symbol) }
            .buttonStyle(.plain)
            .controlGlass(in: .circle)
            .accessibilityLabel(label)
            .accessibilityShowsLargeContentViewer {
                Label(label, systemImage: symbol)
            }
    }
}

private struct HeaderGlyph: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(ReplayStyle.headerGlyph)
            .foregroundStyle(ReplayStyle.ink)
            .frame(width: ReplayStyle.button, height: ReplayStyle.button)
            .contentShape(.circle)
    }
}
