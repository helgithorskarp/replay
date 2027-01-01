import ReplayCore
import SwiftUI

/// What stands still at the foot while the photographs move beneath it: on the
/// right the two things to do with the post in front, on the left whatever the
/// feed has to say.
struct FeedFoot: View {
    @Environment(AppModel.self) private var model
    @Environment(FeedLook.self) private var look
    let pager: PagerState

    var body: some View {
        let isBare = look.isClear || look.isAway
        let post = isBare ? nil : pager.front
        // One that is on its way to the button is given when it gets there.
        let isGiven = pager.front.map(model.isLiked) == true && !pager.heartIsFlying
        let message = isBare ? nil : pager.message(of: look)
        // Behind the last post the foot is full of buttons and the words over them. While
        // more posts are on the way there is no button.
        let isOverButtons = pager.kind == .feed && look.isOnTail
            && (model.feedIsWhole || model.isWorthAsking)
        ZStack {
            GlassEffectContainer {
                if let post {
                    ControlCapsule {
                        HeartButton(
                            postID: post.id, isGiven: isGiven, arrivals: pager.heartsLanded
                        ) {
                            // One that is flying here is given already.
                            if !pager.heartIsFlying { model.toggleLike(post) }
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
            .stands(underTheTop: isOverButtons)
        }
        .animation(look.pace, value: look.isClear)
        .animation(ReplayStyle.appearing, value: post == nil)
        .animation(look.messages.pace, value: message)
        .coordinateSpace(.named(Self.space))
        .onChange(of: Heart(postID: pager.front?.id, isGiven: isGiven)) { was, now in
            guard now.postID == was.postID else { return }
            if now.isGiven {
                look.messages.withdraw(.unloved)
                // Under Loved the same post can be in front, and Loved has answered.
                if pager.isInFront { keptAHeart() }
            } else {
                look.messages.withdraw(.kept)
                // Of these posts the feed may hold none any more, and one tap by somebody who
                // likes it too takes it away for good. In the feed the post stays.
                if pager.kind == .loved {
                    look.messages.sayWithUndo(.unloved)
                } else if pager.isInFront {
                    Listener.say("Removed from Loved", first: true)
                }
            }
        }
    }

    nonisolated private static let space = "foot"

    private struct Heart: Equatable {
        let postID: String?
        let isGiven: Bool
    }

    /// The first heart says where it went, but not on a post that is leaving.
    /// One that a full phone cannot keep says so every time. Whoever listens is answered
    /// every time.
    private func keptAHeart() {
        if model.storageIsFull {
            look.messages.sayAlmostFull()
        } else if model.lovedPosts.count <= 3, !pager.isTurning(), look.messages.sayKept() {
            Listener.say(FeedMessage.kept.words, first: true)
        } else {
            Listener.say("Loved", first: true)
        }
    }
}

private extension View {
    /// Under the name of the app is where the wait says that the phone is full.
    @ViewBuilder func stands(underTheTop: Bool) -> some View {
        if underTheTop {
            dynamicTypeSize(...CaptionPlace.largest)
                .padding(.horizontal, ReplayStyle.margin)
                .padding(.top, ReplayStyle.headerFloor + 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            standsAsCaption()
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

/// Sends the page on screen, with its words or without them, and of several pages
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
                    share.progress.saidAsPercent
                )
                .transition(.opacity)
            } else if pages.indices.contains(page) {
                ShareMenu(
                    post: post, page: page,
                    kind: model.sharePageKind(of: pages[page]), pages: pages.count,
                    everything: pages.count > 1 ? model.shareWords(for: pages) : nil
                ) { model.share(post, page: page, scope: $0) }
                    .equatable()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: share == nil)
        .accessibilityShowsLargeContentViewer {
            Label("Share", systemImage: Self.glyph)
        }
    }
}

/// Compared by what it says and sends, because the feed redraws whenever the
/// library behind it moves on, and a menu rebuilt under a finger loses the tap.
struct ShareMenu: View, Equatable {
    let post: PostSpec
    let page: Int
    let kind: AppModel.SharePageKind
    let pages: Int
    /// "5 photos and videos".
    let everything: String?
    let share: (AppModel.ShareScope) -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool {
        // Its song and its rank can change behind it, and neither is sent.
        var post = b.post
        (post.trackID, post.cohesionScore) = (a.post.trackID, a.post.cohesionScore)
        return a.post == post && a.page == b.page && a.kind == b.kind
            && a.pages == b.pages && a.everything == b.everything
    }

    var body: some View {
        let (title, symbol) = switch kind {
        case .photo: ("This photo", "photo")
        case .clip: ("This video", "video")
        case .page: ("This page", "rectangle.split.1x2")
        }
        let count = min(pages, AppModel.mostSharedPages)
        Menu {
            ForEach(AppModel.shareScopes(for: kind, pages: pages), id: \.self) { scope in
                switch scope {
                case .post:
                    Button("This post", systemImage: "text.below.photo") { share(.post) }
                        .accessibilityLabel("This post, \(count == 1 ? "one picture" : "\(count) pictures") with its words")
                case .page: Button(title, systemImage: symbol) { share(.page) }
                case .all: Button("All \(everything ?? "")", systemImage: "photo.stack") { share(.all) }
                }
            }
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
