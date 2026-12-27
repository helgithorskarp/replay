import SwiftUI

/// The page behind the last post while there are more on the way.
///
/// The one arriving takes this page's place where the reader is standing
/// (see the pager), so there is nothing to tap.
struct LoadingMorePageView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        MessageScreen(
            title: "More posts on the way",
            detail: (model.libraryRead.map { "\($0) read.\n" } ?? "")
                + "The next post appears here by itself.",
            earth: .feed
        )
    }
}

/// The page behind the last post of a finished feed. It answers the first
/// screen of the app: the same earth, and now every place of this feed is lit.
struct FinPageView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        MessageScreen(words, earth: .feed)
    }

    private var words: MessageScreen.Words {
        let backToTop = MessageScreen.Action("Back to the top") { model.requestBackToTop() }
        guard model.photoAuthorization == .limited else {
            return .init(
                title: "Your life, so far",
                detail: "\(model.feedSummary).\n\(model.whatIsStillToCome)",
                other: backToTop,
                share: { model.shareTheEarth() }
            )
        }
        // They may have just picked some, and be standing here to see them.
        guard !model.isLookingAtPhotos else { return .looking(other: backToTop) }
        return .init(
            title: "That’s everything you picked",
            detail: "Add more photos and Manstu will build more posts.",
            action: .init("Add more photos") { model.presentLimitedLibraryPicker() },
            other: backToTop
        )
    }
}

private extension MessageScreen.Words {
    /// A few photographs were just picked, and it is not known yet whether they
    /// make a post.
    static func looking(other: MessageScreen.Action? = nil) -> Self {
        .init(title: "Looking through your photos", detail: "This takes a moment.", other: other)
    }
}

/// Why there is no feed, and what can be done about it.
struct EmptyFeedView: View {
    @Environment(AppModel.self) private var model
    let showSettings: () -> Void
    /// Nil until the first answer, so neither version of the iCloud page
    /// shows for a moment and is taken back.
    @State private var hasWiFi: Bool?

    var body: some View {
        MessageScreen(words)
            // There is no header here, and the name of the app stays where it is
            // on every other screen.
            .overlay(alignment: .topLeading) { Wordmark() }
            .task(id: model.emptyFeed) { await followWiFi() }
    }

    /// The post that was just hidden was the only one. Its message would stand on
    /// the button of this page, so the way back is the second choice under it.
    private var undo: MessageScreen.Action? {
        model.justHidden == nil ? nil : .init("Undo") { model.undoHide() }
    }

    private var words: MessageScreen.Words? {
        let settings = MessageScreen.Action("Settings") { showSettings() }
        switch model.emptyFeed {
        case .looking:
            return .looking(other: undo)
        case .nothingChosen:
            return .init(
                title: "No photos picked yet",
                detail: "Pick some, and Manstu will make a feed from them.",
                action: .init("Pick photos") { model.presentLimitedLibraryPicker() },
                other: settings
            )
        case let .tooFewChosen(count):
            return .init(
                title: "Nothing to show yet",
                // One photograph is enough for a post, so it is not how many.
                detail: "Manstu couldn’t make a post from the \(model.librarySays(count)) you picked. It leaves out screenshots, saved pictures and photos of documents.",
                action: .init("Add more photos") { model.presentLimitedLibraryPicker() },
                other: settings
            )
        case .noPhotos:
            return .init(
                title: "Nothing here yet",
                detail: "Take some photos and come back.",
                other: settings
            )
        case .allHidden:
            return .init(
                title: "Every post is hidden",
                detail: "You can unhide them in Settings, under Hidden photos and posts.",
                action: settings,
                other: undo
            )
        case let .nothingUsable(count):
            return .init(
                title: "Nothing to show yet",
                detail: "Manstu looked through \(model.librarySays(count)) and couldn’t make a post from \(count == 1 ? "it" : "them"). It leaves out screenshots, saved pictures, photos of documents, and anything without a date.",
                other: settings
            )
        case .nothingSince:
            return .init(
                title: "No posts since \(model.firstYear?.formatted(.dateTime.year()) ?? "then")",
                detail: "Manstu couldn’t make a post from what you took since then.",
                action: .init("Go back to the beginning") { model.begin(with: nil) },
                other: undo ?? settings
            )
        case let .inICloud(most):
            guard let hasWiFi else { return nil }
            let found = most ? "" : "Manstu couldn’t make a post from the ones on this iPhone. "
            let them = most ? "them" : "the rest"
            return .init(
                title: most ? "Your photos are in iCloud" : "Some of your photos are in iCloud",
                detail: found + (hasWiFi
                    ? "Manstu can fetch \(them) over Wi‑Fi to build your feed. This can take a while."
                    : "Connect to Wi‑Fi and Manstu \(model.joinByThemselves ? "will" : "can") fetch \(them) to build your feed."),
                action: hasWiFi
                    ? .init("Fetch over Wi‑Fi") { Task { await model.fetchWaitingPhotos() } }
                    : nil,
                other: settings
            )
        }
    }

    private func followWiFi() async {
        guard case .inICloud = model.emptyFeed else { return }
        while !Task.isCancelled {
            let now = await DeferredFetchGate.shared.reading().hasUnmeteredNetwork
            if now != hasWiFi { hasWiFi = now }
            try? await Task.sleep(for: .seconds(2))
        }
    }
}
