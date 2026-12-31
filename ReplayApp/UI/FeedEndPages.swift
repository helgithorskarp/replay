import SwiftUI

/// The page behind the last post while there are more on the way.
///
/// The one arriving takes this page's place where the reader is standing
/// (see the pager), so there is nothing to tap.
struct LoadingMorePageView: View {
    @Environment(AppModel.self) private var model
    @State private var isStandingStill = false

    var body: some View {
        MessageScreen(
            title: "Still looking for more posts",
            detail: model.whileTheRestIsLookedAt(isStandingStill: isStandingStill),
            earth: .feed
        )
        // They come only while the phone is awake. Nobody says when the pager has come to
        // rest here, the scan has ended or the phone is too hot for it, so they are asked.
        .task {
            while !Task.isCancelled {
                UIApplication.shared.isIdleTimerDisabled = model.needsScreen
                if isStandingStill != model.isCoolingDown { isStandingStill = model.isCoolingDown }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = model.isWaiting || model.sharing != nil
                || model.isListenedTo && model.isSceneActive
        }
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
                detail: model.whatIsBehindTheFeed,
                other: backToTop,
                share: { model.shareTheEarth() }
            )
        }
        // They may have just picked some, and be standing here to see them.
        guard !model.isLookingAtPhotos else { return .looking(other: backToTop) }
        return .init(
            title: "That’s the last post",
            detail: model.whatIsBehindTheFeed,
            action: .init("Add more photos") { model.presentLimitedLibraryPicker() },
            other: backToTop
        )
    }
}

private extension MessageScreen.Words {
    /// A few photographs were just picked, and it is not known yet whether they
    /// make a post.
    static func looking(other: MessageScreen.Action? = nil) -> Self {
        .init(title: "Looking through your photos", detail: "Any new post appears here by itself.", other: other)
    }
}

/// Why there is no feed, and what can be done about it.
struct EmptyFeedView: View {
    @Environment(AppModel.self) private var model
    @Environment(FeedLook.self) private var look: FeedLook?
    let showSettings: () -> Void
    /// Nil until the first answer, so neither version of the iCloud page
    /// shows for a moment and is taken back.
    @State private var hasWiFi: Bool?

    var body: some View {
        MessageScreen(words)
            // There is no header here, and the name of the app stays where it is
            // on every other screen.
            .overlay(alignment: .topLeading) { Wordmark() }
            .overlay { if !model.lovedPosts.isEmpty { menu.pinnedAsHeader() } }
            .accessibilityHidden(model.lovedShelf != nil)
            .task(id: model.emptyFeed) { await followWiFi() }
    }

    /// The menu of the feed in its place, for as long as there is something in Loved.
    private var menu: some View {
        ControlCapsule {
            Menu {
                Button("Loved", systemImage: "heart", action: showLoved)
                Button("Settings", systemImage: "gearshape", action: showSettings)
            } label: {
                ControlSign(systemImage: "ellipsis")
            }
            .menuOrder(.fixed)
            .accessibilityLabel("Menu")
            .accessibilityShowsLargeContentViewer { Label("Menu", systemImage: "ellipsis") }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func showLoved() {
        // The way out stands up there.
        look?.showTop()
        withAnimation(ReplayStyle.reducedMotion) { model.lovedShelf = model.lovedPosts }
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
                title: "No photos picked",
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
                detail: "Manstu couldn’t make a post from the \(model.librarySays(count)) in your library. It leaves out screenshots, saved pictures, photos of documents and anything without a date.",
                other: settings
            )
        case .nothingSince:
            return .init(
                title: "Nothing to show since \(model.firstYear?.formatted(.dateTime.year()) ?? "then")",
                detail: "There is no post to show from what you took since then.",
                action: .init("Go back to the beginning") { model.begin(with: nil) },
                other: undo ?? settings
            )
        case let .inICloud(most):
            guard let hasWiFi else { return nil }
            let found = most ? "" : "There is no post to show from the ones already here. "
            // Films of more than ten minutes are not among them, so it is never all the rest.
            let them = most ? "them" : "more of them"
            return .init(
                title: most ? "Your photos are in iCloud" : "Some of your photos are in iCloud",
                detail: found + (hasWiFi
                    ? "Manstu can fetch \(them) over Wi‑Fi to build your feed. This can take a while."
                    : "Connect to Wi‑Fi and Manstu can fetch \(them) to build your feed. "
                        + "A hotspot or Low Data Mode doesn’t count."),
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
