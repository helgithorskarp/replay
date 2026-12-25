import SwiftUI

/// The page behind the last post while there are more on the way.
///
/// The one arriving takes this page's place where the reader is standing
/// (see the pager), so there is nothing to tap.
struct LoadingMorePageView: View {
    let safeAreaInsets: EdgeInsets

    var body: some View {
        MessageScreen(
            title: "More stories on the way",
            detail: "Replay is still looking through your photos. The next story appears here by itself.",
            safeAreaInsets: safeAreaInsets
        )
    }
}

/// The page behind the last post of a finished feed.
struct FinPageView: View {
    @Environment(AppModel.self) private var model
    let safeAreaInsets: EdgeInsets

    var body: some View {
        let backToTop = MessageScreen.Action("Back to the top") {
            model.requestBackToTop()
        }
        if model.photoAuthorization == .limited, model.isLookingAtPhotos {
            // They have just picked some, and are standing here to see them.
            LookingScreen(others: [backToTop], safeAreaInsets: safeAreaInsets)
        } else if model.photoAuthorization == .limited {
            MessageScreen(
                title: "That's everything you picked",
                detail: "Add more photos and Replay will build more posts.",
                action: .init("Add more photos") {
                    model.presentLimitedLibraryPicker()
                },
                others: [backToTop],
                safeAreaInsets: safeAreaInsets
            )
        } else {
            MessageScreen(
                title: "You're all caught up",
                detail: "New photos appear here on their own.",
                action: backToTop,
                safeAreaInsets: safeAreaInsets
            )
        }
    }
}

/// A few photographs were just picked, and it is not known yet whether they
/// make a story.
private struct LookingScreen: View {
    var others: [MessageScreen.Action] = []
    let safeAreaInsets: EdgeInsets

    var body: some View {
        MessageScreen(
            title: "Looking through your photos",
            detail: "This takes a moment.",
            others: others,
            safeAreaInsets: safeAreaInsets
        )
    }
}

/// Why there is no feed, and what can be done about it.
struct EmptyFeedView: View {
    @Environment(AppModel.self) private var model
    let safeAreaInsets: EdgeInsets
    let showSettings: () -> Void
    /// Nil until the first answer, so neither version of the iCloud screen
    /// shows for a moment and is taken back.
    @State private var hasWiFi: Bool?

    var body: some View {
        let settings = MessageScreen.Action("Settings") { showSettings() }
        let choose = MessageScreen.Action("Choose photos") {
            model.presentLimitedLibraryPicker()
        }
        Group {
            switch model.emptyFeed {
            case .looking:
                LookingScreen(safeAreaInsets: safeAreaInsets)
            case .nothingChosen:
                MessageScreen(
                    title: "No photos chosen yet",
                    detail: "Pick some and Replay makes a feed from them.",
                    action: choose, others: [settings],
                    safeAreaInsets: safeAreaInsets
                )
            case let .tooFewChosen(count):
                MessageScreen(
                    title: "Not enough for a story yet",
                    detail: "Replay found no story in the \(Self.items(count)) you picked. Add more photos from the same day or trip.",
                    action: .init("Add more photos") {
                        model.presentLimitedLibraryPicker()
                    },
                    others: [settings],
                    safeAreaInsets: safeAreaInsets
                )
            case .noPhotos:
                MessageScreen(
                    title: "Nothing here yet",
                    detail: "Take some photos and come back.",
                    others: [settings],
                    safeAreaInsets: safeAreaInsets
                )
            case .allHidden:
                MessageScreen(
                    title: "Every story is hidden",
                    detail: "You can show them again in Settings, under Hidden photos and stories.",
                    action: settings,
                    safeAreaInsets: safeAreaInsets
                )
            case let .nothingUsable(count):
                MessageScreen(
                    title: "Nothing to show yet",
                    detail: "Replay looked through \(Self.items(count)) and found no story. It leaves out screenshots, saved pictures and papers. Take some photos and come back.",
                    others: [settings],
                    safeAreaInsets: safeAreaInsets
                )
            case let .inICloud(most):
                if let hasWiFi {
                    let found = most
                        ? "They aren't on this iPhone."
                        : "Replay found no story in the ones on this iPhone."
                    let them = most ? "them" : "the rest"
                    MessageScreen(
                        title: most
                            ? "Your photos are in iCloud"
                            : "Some of your photos are in iCloud",
                        detail: hasWiFi
                            ? "\(found) Replay can fetch \(them) over Wi‑Fi to build your feed. This can take a while."
                            : "\(found) Connect to Wi‑Fi and Replay can fetch \(them) to build your feed.",
                        action: hasWiFi ? .init("Fetch over Wi‑Fi") {
                            Task { await model.fetchWaitingPhotos() }
                        } : nil,
                        others: [settings],
                        safeAreaInsets: safeAreaInsets
                    )
                } else {
                    Color.black
                }
            }
        }
        // There is no header here, and the name of the app stays where it is
        // on every other screen.
        .overlay(alignment: .topLeading) { Wordmark() }
        .task(id: model.emptyFeed) { await followWiFi() }
    }

    private func followWiFi() async {
        guard case .inICloud = model.emptyFeed else { return }
        while !Task.isCancelled {
            let now = await DeferredFetchGate.shared.reading().hasUnmeteredNetwork
            if now != hasWiFi { hasWiFi = now }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    static func items(_ count: Int) -> String {
        count == 1 ? "1 item" : "\(count.formatted()) items"
    }
}
