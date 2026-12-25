import SwiftUI

/// Everything the feed ever says, in the order of its importance. It stands in
/// the caption's place for a few seconds and gives it back, and there is never
/// more than one.
enum FeedMessage: Int, Comparable {
    case hidden, almostFull, kept, sound, hold, swipe

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var words: String {
        switch self {
        case .hidden: "Post hidden"
        case .almostFull: "iPhone almost full"
        case .kept: "Kept in Loved"
        case .sound: "Tap for sound"
        case .hold: "Hold to see all of it"
        case .swipe: "Swipe up"
        }
    }

    /// The way back or the way on. A hint has none: what it asks for is done to
    /// the photograph, and the capsule lets the finger through to it.
    var action: String? {
        switch self {
        case .hidden: "Undo"
        case .almostFull: "Details"
        case .kept: "Show"
        case .sound, .hold, .swipe: nil
        }
    }

    var sign: String? {
        switch self {
        case .sound: "speaker.slash.fill"
        case .swipe: "chevron.up"
        case .hidden, .almostFull, .kept, .hold: nil
        }
    }

    /// Nil for the one that stands for as long as there is something to undo.
    var life: Duration? {
        switch self {
        case .hidden: nil
        case .almostFull, .kept, .swipe: .seconds(5)
        case .sound: .seconds(2)
        case .hold: .seconds(3)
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
    @ObservationIgnored private var waiting: Set<FeedMessage> = []
    @ObservationIgnored private var clock: Task<Void, Never>?

    func say(_ message: FeedMessage) {
        waiting.insert(message)
        next()
    }

    func withdraw(_ message: FeedMessage) {
        waiting.remove(message)
        next()
    }

    /// The page is turning, and no hint on it is needed any more.
    func dropHints() {
        waiting = waiting.filter { $0.action != nil }
        next()
    }

    private func next() {
        let first = waiting.min()
        guard first != current else { return }
        current = first
        clock?.cancel()
        guard let first, let life = first.life else { return }
        clock = Task { [weak self] in
            guard (try? await Task.sleep(for: life)) != nil else { return }
            self?.withdraw(first)
        }
    }
}

/// One message on its glass.
struct FeedMessageCapsule: View {
    let message: FeedMessage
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

    private var words: some View {
        Text(message.words)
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
        .accessibilityHint(message == .hidden ? "Puts the post back in its place" : "")
    }
}
