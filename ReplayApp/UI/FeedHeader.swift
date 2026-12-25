import SwiftUI

/// The app itself, at the top of the feed: its name, its sound and its menu.
/// Pinned above the pager, and gone while somebody reads; see `FeedLook`.
struct FeedHeader: View {
    let isMuted: Bool
    let toggleMuted: () -> Void
    /// The song that is playing, if one is.
    var song: FeedSong?
    /// Nil where there is nothing to go back up to, and then "Replay" is only a
    /// name.
    var backToTop: (() -> Void)?
    var showLoved: () -> Void = {}
    var showSettings: () -> Void = {}
    /// Nil on the card at the end, where there is no post to put away.
    var story: StoryActions?

    struct StoryActions {
        let anotherSong: () -> Void
        /// The full name of the photographs, for VoiceOver.
        let neverShowTitle: String
        let hide: () -> Void
        let neverShow: () -> Void
    }

    var body: some View {
        TopLine(title: "Replay", backToTop: backToTop) {
            ControlCapsule {
                SongName(song: song)
                SpeakerButton(isMuted: isMuted, song: song, toggle: toggleMuted)
                menu
            }
        }
    }

    private var menu: some View {
        Menu {
            Button("Loved", systemImage: "heart", action: showLoved)
            Button("Settings", systemImage: "gearshape", action: showSettings)
            if let story {
                Divider()
                if let song {
                    Button(action: story.anotherSong) {
                        Text("Another song")
                        Text(song.line)
                        Image(systemName: "music.note")
                    }
                }
                Button("Hide this post", systemImage: "eye.slash", action: story.hide)
                // Nothing is lost, and it asks first, so it is not red.
                Button("Never show again", systemImage: "nosign", action: story.neverShow)
                    .accessibilityLabel(story.neverShowTitle)
            }
        } label: {
            ControlSign(systemImage: "ellipsis")
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Menu")
        .accessibilityShowsLargeContentViewer {
            Label("Menu", systemImage: "ellipsis")
        }
    }
}

/// The same line over the loved posts: their name, and the way out.
struct LovedHeader: View {
    let isMuted: Bool
    let toggleMuted: () -> Void
    var song: FeedSong?
    let backToTop: (() -> Void)?
    let close: () -> Void

    var body: some View {
        TopLine(title: "Loved", backToTop: backToTop) {
            ControlCapsule {
                SongName(song: song)
                SpeakerButton(isMuted: isMuted, song: song, toggle: toggleMuted)
                Button(action: close) { ControlSign(systemImage: "xmark") }
                    .accessibilityLabel("Close")
                    .accessibilityShowsLargeContentViewer {
                        Label("Close", systemImage: "xmark")
                    }
            }
        }
    }
}

extension View {
    /// Where the header stands, everywhere it stands.
    func pinnedAsHeader() -> some View {
        padding(.horizontal, ReplayStyle.margin)
            .padding(.top, ReplayStyle.headerTop)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .foregroundStyle(ReplayStyle.ink)
    }
}

/// A name on the left and glass on the right. The name fades and the glass
/// materialises, both by the same clock.
private struct TopLine<Controls: View>: View {
    @Environment(FeedLook.self) private var look: FeedLook?
    let title: String
    let backToTop: (() -> Void)?
    @ViewBuilder let controls: Controls

    var body: some View {
        let isShown = look?.showsTop ?? true
        HStack(spacing: 0) {
            // Taken out and not only made invisible, like the glass beside it.
            // What had been transparent once let every tap through afterwards.
            if isShown { name.transition(.opacity) }
            Spacer()
            GlassEffectContainer {
                if isShown { controls }
            }
        }
        .frame(height: ReplayStyle.button)
        .animation(look?.pace ?? ReplayStyle.appearing, value: isShown)
        // A finger up here means to stay a moment, and a menu that is open
        // must not lose the button it grew out of.
        .simultaneousGesture(
            DragGesture(minimumDistance: 0).onChanged { _ in look?.keepTop() }
        )
    }

    @ViewBuilder
    private var name: some View {
        if let backToTop {
            Button(action: backToTop) { mark }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title), back to the top")
                .accessibilityAddTraits(.isHeader)
        } else {
            mark.accessibilityAddTraits(.isHeader)
        }
    }

    private var mark: some View {
        Text(title)
            .font(ReplayStyle.wordmark)
            .tracking(ReplayStyle.wordmarkTracking)
            .foregroundStyle(ReplayStyle.ink)
            .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
            .frame(height: ReplayStyle.button)
            // Wider than the word, without moving it off the margin.
            .padding(.trailing, ReplayStyle.margin)
            .contentShape(.rect)
            .accessibilityShowsLargeContentViewer { Text(title) }
    }
}

/// The song, beside the speaker for a few seconds whenever one begins or the top
/// comes back. The glass opens to make room and closes again. Nobody's face is
/// written over: there the name waits for the next page.
private struct SongName: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(FeedLook.self) private var look: FeedLook?
    let song: FeedSong?
    @State private var named: FeedSong?
    /// The last one that stood its whole time.
    @State private var told: FeedSong?

    private var due: FeedSong? {
        // The largest words would fill the line. The menu says it there.
        if typeSize.isAccessibilitySize { return nil }
        if let look, look.faceIsUnderSong, !look.isOnTail { return nil }
        return song
    }

    var body: some View {
        ZStack(alignment: .leading) {
            if let named {
                VStack(alignment: .leading, spacing: 0) {
                    Text(named.title).font(ReplayStyle.smallStrong)
                    if let artist = named.artist { Text(artist).font(ReplayStyle.label) }
                }
                .foregroundStyle(ReplayStyle.ink)
                .lineLimit(1)
                .frame(maxWidth: Self.room, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.leading, 14)
                .transition(.opacity)
                .id(named.id)
            }
        }
        // It goes behind the speaker while the glass closes, never across it.
        .clipped()
        // The speaker says it to a reader who listens.
        .accessibilityHidden(true)
        .task(id: due) {
            let shown = due == told ? nil : due
            withAnimation(ReplayStyle.appearing) { named = shown }
            guard shown != nil, (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            told = shown
            withAnimation(ReplayStyle.appearing) { named = nil }
        }
    }

    /// Between the name of the app and the speaker, with some air.
    private static var room: CGFloat {
        ReplayStyle.glass.width - 2 * ReplayStyle.margin - ReplayStyle.capsule.width - 72 - 30
    }
}

private struct SpeakerButton: View {
    let isMuted: Bool
    var song: FeedSong?
    let toggle: () -> Void

    var body: some View {
        let label = isMuted ? "Unmute Replay" : "Mute Replay"
        let symbol = isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        Button(action: toggle) {
            ControlSign(systemImage: symbol)
                .contentTransition(.symbolEffect(.replace))
                .animation(.snappy(duration: 0.2), value: isMuted)
        }
        .accessibilityLabel(label)
        .accessibilityValue(song.map { [$0.title, $0.artist].compactMap(\.self).joined(separator: ", ") } ?? "")
        .accessibilityShowsLargeContentViewer {
            Label(label, systemImage: symbol)
        }
    }
}
