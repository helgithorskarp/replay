import SwiftUI

/// Everything the feed ever says, in the order of its importance. It stands in
/// the caption's place for a few seconds and gives it back, and there is never
/// more than one. The last one is about the caption and only takes its date's.
/// The first one is said in Loved, where the others would keep it waiting unseen.
enum FeedMessage: Int, Comparable {
    case unloved, hidden, wentUp, almostFull, kept, song, sound, hold, swipe, top, place

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var words: String {
        switch self {
        case .hidden: "Post hidden"
        case .unloved: "Heart removed"
        case .wentUp: "Back at the top"
        case .almostFull: "Storage almost full"
        case .kept: "Kept in Loved"
        // Its own name takes the place of this.
        case .song: ""
        case .sound: "Tap for sound"
        case .hold: "Hold to see all of it"
        case .swipe: "Swipe up"
        case .top: "Tap for sound and menu"
        case .place: "Tap to see where"
        }
    }

    /// The way back or the way on. A hint has none: what it asks for is done to
    /// the photograph, and the capsule lets the finger through to it.
    var action: String? {
        switch self {
        case .hidden, .unloved, .wentUp: "Undo"
        case .almostFull: "Details"
        case .kept: "Show"
        case .song, .sound, .hold, .swipe, .top, .place: nil
        }
    }

    var sign: String? {
        switch self {
        case .song: "music.note"
        case .sound: "speaker.slash.fill"
        case .swipe: "chevron.up"
        case .hidden, .unloved, .wentUp, .almostFull, .kept, .hold, .top, .place: nil
        }
    }

    /// Nil for the one that stands for as long as there is something to undo, and for a
    /// button that somebody has yet to come to.
    @MainActor var life: Duration? {
        switch self {
        case .hidden: nil
        case .unloved where Listener.isSlow, .wentUp where Listener.isSlow: .seconds(30)
        case .unloved, .wentUp: .seconds(5)
        case .almostFull where Listener.isSlow, .kept where Listener.isSlow: nil
        case .almostFull, .kept, .swipe: .seconds(5)
        case .sound: .seconds(2)
        case .song, .hold: .seconds(3)
        case .top, .place: .seconds(4)
        }
    }
}

/// Whose turn it is. The most important one speaks and the others wait, until
/// they are heard or nobody needs them any more.
@Observable @MainActor
final class FeedMessages {
    private(set) var current: FeedMessage?
    /// The message whose button was pressed, for the feed to act on.
    var answered: FeedMessage?
    /// The song that `.song` names.
    private(set) var song: FeedSong?
    /// Somebody asked to hear something and has not been told yet what it is.
    private var songIsAwaited = false
    /// What played when they asked for another.
    @ObservationIgnored private var songBefore: FeedSong?
    @ObservationIgnored private var waiting: Set<FeedMessage> = []
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var since = ContinuousClock.now
    /// How fast the last change goes: words about a post leave with it.
    @ObservationIgnored private(set) var pace = ReplayStyle.appearing

    func say(_ message: FeedMessage) {
        pace = ReplayStyle.appearing
        // It would come back when Undo has gone, and stay.
        if message == .hidden, Listener.isSlow { waiting.remove(.kept) }
        waiting.insert(message)
        // Its button is about what was done just now, and stands its whole time again.
        if message == current, message.action != nil { runClock(for: message) }
        next()
    }

    /// What a tap has done, also aloud: whoever listens would never look for its Undo.
    func sayWithUndo(_ message: FeedMessage) {
        say(message)
        Listener.say("\(message.words). Undo is on the screen.", first: true)
    }

    /// Also aloud: it would be gone before somebody who listens had come to it.
    func sayAlmostFull() {
        say(.almostFull)
        AccessibilityNotification.Announcement(FeedMessage.almostFull.words).post()
    }

    func withdraw(_ message: FeedMessage) {
        waiting.remove(message)
        next()
    }

    /// Where a heart goes is said at the first one, and at the next two to
    /// somebody who went on before it could be read.
    func sayKept() -> Bool {
        let store = UserDefaults.standard, said = store.integer(forKey: Self.timesKeptKey)
        guard !store.bool(forKey: Self.hasReadKeptKey), said < 3 else { return false }
        store.set(said + 1, forKey: Self.timesKeptKey)
        say(.kept)
        return true
    }

    static let hasReadKeptKey = "replay.hasLoved"
    static let timesKeptKey = "replay.timesKeptWasSaid"
    static let reading = Duration.seconds(1.5)

    /// The post is leaving, and whatever was said about it would stand on the
    /// next one. A post that can come back and a full phone are about neither.
    func leavePost() {
        pace = ReplayStyle.chrome
        waiting.remove(.kept)
        // Without a clock nothing else would end it.
        if current == .almostFull, Listener.isSlow { waiting.remove(.almostFull) }
        dropHints()
    }

    /// The page is turning, and no hint on it is needed any more.
    func dropHints() {
        waiting = waiting.filter { $0.action != nil }
        songIsAwaited = false
        next()
    }

    /// The speaker was switched on by hand, or another song was asked for. A song
    /// that begins by itself, with a post, never says its name.
    func awaitSong(insteadOf playing: FeedSong?) {
        songIsAwaited = true
        songBefore = playing
    }

    /// Whatever is reaching the reader now.
    func hears(_ playing: FeedSong?) {
        guard let playing else { return withdraw(.song) }
        guard songIsAwaited, playing != songBefore else { return }
        songIsAwaited = false
        song = playing
        say(.song)
    }

    private func next() {
        let first = waiting.min()
        guard first != current else { return }
        if current == .kept, since.duration(to: .now) >= Self.reading {
            UserDefaults.standard.set(true, forKey: Self.hasReadKeptKey)
        }
        current = first
        since = .now
        runClock(for: first)
    }

    private func runClock(for message: FeedMessage?) {
        clock?.cancel()
        guard let message, let life = message.life else { return }
        clock = Task { [weak self] in
            guard (try? await Task.sleep(for: life)) != nil else { return }
            self?.withdraw(message)
        }
    }
}

/// One message on its glass.
struct FeedMessageCapsule: View {
    let message: FeedMessage
    var song: FeedSong?
    var act: () -> Void = {}

    var body: some View {
        Group {
            if let action = message.action {
                // Side by side while there is room, one above the other at the
                // largest text sizes.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        words.padding(.leading, 18)
                        button(action)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        words.padding([.top, .horizontal], 18)
                        button(action)
                    }
                }
            } else {
                HStack(spacing: 7) {
                    if let sign = message.sign {
                        Image(systemName: sign).fontWeight(.semibold).imageScale(.small)
                    }
                    words
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .frame(minHeight: ReplayStyle.button)
            }
        }
        .font(ReplayStyle.body)
        .foregroundStyle(ReplayStyle.ink)
        .controlGlass(in: .rect(cornerRadius: ReplayStyle.button / 2, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var words: some View {
        if message == .song, let song {
            // One line of text and not two views: whichever is too long, the end
            // of it goes and nothing in front.
            Text("\(Text(song.title).fontWeight(.semibold))\(Text(verbatim: " ").kerning(4))\(Text(song.artist ?? ""))")
                .lineLimit(1)
        } else {
            Text(message.words)
        }
    }

    private var hint: String {
        switch message {
        case .hidden: "Puts the post back in its place"
        case .unloved: "Gives the heart back"
        case .wentUp: "Goes back to the post you were at"
        default: ""
        }
    }

    private func button(_ title: String) -> some View {
        Button(action: act) {
            Text(title)
                .wordsAsButton()
                .fontWeight(.semibold)
                .padding(.leading, 14)
                .padding(.trailing, 18)
                .frame(minHeight: ReplayStyle.button)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(hint)
    }
}
