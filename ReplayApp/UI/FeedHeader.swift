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
    @State private var rows = FeedMenu.Rows()

    struct StoryActions {
        /// Nil where there is no other song.
        let anotherSong: (() -> Void)?
        let neverShowTitle: String
        let hide: () -> Void
        let neverShow: () -> Void
    }

    var body: some View {
        let _ = rows.lead = (showLoved, showSettings, story)
        TopLine(title: Wordmark.name, backToTop: backToTop) {
            ControlCapsule {
                SpeakerButton(isMuted: isMuted, song: song, toggle: toggleMuted)
                FeedMenu(
                    neverShowTitle: story?.neverShowTitle,
                    song: story?.anotherSong == nil ? nil : song?.title, rows: rows
                )
                .equatable()
            }
        }
    }
}

/// Compared by what it says, because the feed redraws whenever the library behind it moves
/// on, and a menu rebuilt under a finger loses the tap.
private struct FeedMenu: View, Equatable {
    /// Where the rows lead now. The menu asks when one is tapped, so that it never acts on
    /// the post it was opened over when another one stands there.
    @MainActor
    final class Rows {
        var lead: (loved: () -> Void, settings: () -> Void, story: FeedHeader.StoryActions?)?
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    /// Nil on the card at the end.
    let neverShowTitle: String?
    /// Nil where there is no other.
    let song: String?
    let rows: Rows

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.neverShowTitle == b.neverShowTitle && a.song == b.song && a.rows === b.rows
    }

    var body: some View {
        Menu {
            Button("Loved", systemImage: "heart") { rows.lead?.loved() }
            Button("Settings", systemImage: "gearshape") { rows.lead?.settings() }
            if let neverShowTitle {
                Divider()
                Button("Hide this post", systemImage: "eye.slash") { rows.lead?.story?.hide() }
                // Nothing is lost, and it asks first, so it is not red.
                Button(neverShowTitle, systemImage: "nosign") { rows.lead?.story?.neverShow() }
                if let song {
                    Divider()
                    Button { rows.lead?.story?.anotherSong?() } label: {
                        Text("Another song")
                        // The largest words have no room for a second line each.
                        if !typeSize.isAccessibilitySize { Text(song) }
                        Image(systemName: "music.note")
                    }
                }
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

/// How far a page has gone up off the glass, in points.
@Observable @MainActor
final class PageDeparture {
    private(set) var gone: CGFloat = 0

    func follow(_ gone: CGFloat) {
        if self.gone != gone { self.gone = gone }
    }
}

/// The words of a post that goes up are gone before they come to the name of the
/// app and the buttons beside it. Only this and the words are drawn again for it,
/// not the page.
struct WordsLeaveBeforeTheTop: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    let departure: PageDeparture
    private let growth = CaptionGrowth()

    func body(content: Content) -> some View {
        let glass = ReplayStyle.glass
        // At the accessibility sizes they can stand on the picture, over its lower
        // edge, and that is up to as far again.
        let reach = (glass.height - glass.captionTop + growth.points(on: glass.width))
            * (typeSize.isAccessibilitySize ? 2 : 1)
        let left = glass.height - reach - departure.gone - ReplayStyle.headerFloor
        content.opacity(min(1, max(0, left / 80)))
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

private struct SpeakerButton: View {
    let isMuted: Bool
    var song: FeedSong?
    let toggle: () -> Void

    var body: some View {
        let label = isMuted ? "Unmute \(Wordmark.name)" : "Mute \(Wordmark.name)"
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
