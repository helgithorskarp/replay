import ReplayCore
import SwiftUI

/// What stands still at the foot while the photographs move beneath it: on the
/// right the two things to do with the post in front, on the left whatever the
/// feed has to say.
struct FeedFoot: View {
    @Environment(AppModel.self) private var model
    @Environment(FeedLook.self) private var look
    @AppStorage("replay.hasLoved") private var hasLoved = false
    let pager: PagerState

    var body: some View {
        let isBare = look.isClear || look.isAway
        let post = isBare ? nil : pager.front
        // One that is on its way to the button is given when it gets there.
        let isGiven = pager.front.map(model.isLiked) == true && !pager.heartIsFlying
        let message = isBare ? nil : pager.message(of: look)
        ZStack {
            GlassEffectContainer {
                if let post {
                    ControlCapsule {
                        HeartButton(
                            postID: post.id, isGiven: isGiven, arrivals: pager.heartsLanded
                        ) {
                            model.toggleLike(post)
                        }
                        ShareButton(post: post, page: model.carouselPage(for: post.id))
                    }
                }
            }
            .onTheFootLine(.trailing)

            GlassEffectContainer {
                if let message {
                    FeedMessageCapsule(message: message, song: look.messages.song) {
                        look.messages.answered = message
                    }
                    .onGeometryChange(for: CGRect.self) {
                        $0.frame(in: .named(Self.space))
                    } action: {
                        pager.messageFrame = $0
                    }
                }
            }
            .standsAsCaption()
        }
        .animation(look.pace, value: look.isClear)
        .animation(ReplayStyle.appearing, value: post == nil)
        .animation(ReplayStyle.appearing, value: message)
        .coordinateSpace(.named(Self.space))
        .onChange(of: Heart(postID: pager.front?.id, isGiven: isGiven)) { was, now in
            guard now.isGiven, !was.isGiven, now.postID == was.postID else { return }
            keptAHeart()
        }
    }

    nonisolated private static let space = "foot"

    private struct Heart: Equatable {
        let postID: String?
        let isGiven: Bool
    }

    /// The first heart ever says where it went, and one that a full phone
    /// cannot keep says so every time.
    private func keptAHeart() {
        if model.storageIsFull {
            look.messages.say(.almostFull)
        } else if !hasLoved {
            hasLoved = true
            guard model.lovedPosts.count == 1 else { return }
            look.messages.say(.kept)
            AccessibilityNotification.Announcement(FeedMessage.kept.words).post()
        }
    }
}

/// The heart: an outline, or the one colour the app has.
struct HeartButton: View {
    var postID: String?
    let isGiven: Bool
    /// Counts the hearts that flew here from a double tap.
    var arrivals = 0
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presses = 0

    var body: some View {
        let label = isGiven ? "Remove from Loved" : "Love"
        let symbol = isGiven ? "heart.fill" : "heart"
        Button {
            if !isGiven { presses += 1 }
            toggle()
        } label: {
            ControlSign(systemImage: symbol, tint: isGiven ? ReplayStyle.liked : ReplayStyle.ink)
                .contentTransition(.opacity)
                // Another post's heart fades in. One that was just given is
                // there at once, and bounces.
                .animation(.easeInOut(duration: 0.2), value: postID)
                .animation(reduceMotion ? .easeInOut(duration: 0.15) : nil, value: isGiven)
                .symbolEffect(.bounce, value: reduceMotion ? 0 : presses + arrivals)
        }
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer { Label(label, systemImage: symbol) }
    }
}

/// Sends the page on screen. A post of several pages asks which: this one, or
/// everything in it. While the files are fetched the button is the way out.
private struct ShareButton: View {
    @Environment(AppModel.self) private var model
    let post: PostSpec
    let page: Int

    static let glyph = "square.and.arrow.up"

    var body: some View {
        let pages = model.plannedPages(for: post)
        let page = max(0, min(page, pages.count - 1))
        let share = model.sharing.flatMap {
            $0.postID == post.id && $0.showsProgress ? $0 : nil
        }
        ZStack {
            if let share {
                Button { model.cancelShare() } label: {
                    ShareProgressRing(progress: share.progress)
                }
                .accessibilityLabel("Cancel sharing")
                .accessibilityValue(
                    share.progress.formatted(.percent.precision(.fractionLength(0)))
                )
                .transition(.opacity)
            } else if pages.count > 1 {
                ShareMenu(
                    postID: post.id, page: page,
                    kind: model.sharePageKind(of: pages[page]),
                    everything: model.shareWords(for: pages)
                ) { model.share(post, page: page, scope: $0) }
                    .equatable()
                    .transition(.opacity)
            } else {
                Button { model.share(post, page: page, scope: .page) } label: { sign }
                    .accessibilityLabel("Share")
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: share == nil)
        .accessibilityShowsLargeContentViewer {
            Label("Share", systemImage: Self.glyph)
        }
    }

    private var sign: some View { ControlSign(systemImage: Self.glyph, lift: 1) }
}

/// Compared by what it says and sends, because the feed redraws whenever the
/// library behind it moves on, and a menu rebuilt under a finger loses the tap.
private struct ShareMenu: View, Equatable {
    let postID: String
    let page: Int
    let kind: AppModel.SharePageKind
    /// "5 photos and videos".
    let everything: String
    let share: (AppModel.ShareScope) -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.postID == b.postID && a.page == b.page && a.kind == b.kind
            && a.everything == b.everything
    }

    var body: some View {
        let (title, symbol) = switch kind {
        case .photo: ("This photo", "photo")
        case .clip: ("This video", "video")
        case .page: ("This page", "rectangle.split.1x2")
        }
        Menu {
            Button(title, systemImage: symbol) { share(.page) }
            Button("All \(everything)", systemImage: "photo.stack") { share(.all) }
        } label: {
            ControlSign(systemImage: ShareButton.glyph, lift: 1)
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Share")
    }
}

private struct ShareProgressRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.25), lineWidth: 2)
            Circle()
                // Never empty, so it reads as a ring that has begun.
                .trim(from: 0, to: max(0.06, min(1, progress)))
                .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: progress)
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(.white)
                .frame(width: 8, height: 8)
        }
        .frame(width: 20, height: 20)
        .frame(width: ReplayStyle.button, height: ReplayStyle.button)
        .contentShape(.rect)
    }
}
