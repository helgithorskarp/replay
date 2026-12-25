import ReplayCore
import SwiftUI

/// The two things to do with a story: keep it, send it. No captions under
/// them; the words were costing the photograph a strip down its right edge.
struct FeedActionRail: View {
    @Environment(AppModel.self) private var model
    let post: PostSpec
    /// The page on screen, which is what "Share" means.
    let page: Int

    var body: some View {
        GlassEffectContainer(spacing: ReplayStyle.buttonSpacing) {
            VStack(spacing: ReplayStyle.buttonSpacing) {
                FeedActionButton(
                    label: model.isLiked(post) ? "Remove from Loved" : "Love",
                    systemImage: model.isLiked(post) ? "heart.fill" : "heart",
                    tint: model.isLiked(post) ? ReplayStyle.liked : ReplayStyle.ink
                ) {
                    model.toggleLike(post)
                }

                ShareButton(post: post, page: page)
            }
        }
    }
}

struct FeedActionButton: View {
    let label: String
    let systemImage: String
    var tint: Color = .white
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bounce = 0

    var body: some View {
        Button {
            if !reduceMotion { bounce += 1 }
            action()
        } label: {
            FeedActionGlyph(systemImage: systemImage, tint: tint)
                .symbolEffect(.bounce, value: bounce)
        }
        .buttonStyle(.plain)
        .controlGlass(in: .circle)
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer {
            Label(label, systemImage: systemImage)
        }
    }
}

private struct FeedActionGlyph: View {
    let systemImage: String
    var tint: Color = .white

    var body: some View {
        Image(systemName: systemImage)
            .font(ReplayStyle.actionGlyph)
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(tint)
            .frame(width: ReplayStyle.button, height: ReplayStyle.button)
            .contentShape(Circle())
    }
}

/// Sends the page on screen. A story of several pages asks which: this one, or
/// everything in it. While the files are fetched the button is the way out.
private struct ShareButton: View {
    @Environment(AppModel.self) private var model
    let post: PostSpec
    let page: Int

    static let glyph = "square.and.arrow.up"

    var body: some View {
        let pages = model.plannedPages(for: post)
        Group {
            if let share = model.sharing, share.postID == post.id,
               share.showsProgress {
                Button { model.cancelShare() } label: {
                    ShareProgressRing(progress: share.progress)
                }
                .accessibilityLabel("Cancel sharing")
                .accessibilityValue(
                    share.progress.formatted(.percent.precision(.fractionLength(0)))
                )
            } else if pages.count > 1, pages.indices.contains(page) {
                ShareMenu(
                    postID: post.id, page: page,
                    kind: model.sharePageKind(of: pages[page]),
                    assetIDs: pages.flatMap(\.assetIDs)
                ) { model.share(post, page: page, scope: $0) }
                    .equatable()
            } else {
                Button { model.share(post, page: page, scope: .page) } label: {
                    FeedActionGlyph(systemImage: Self.glyph)
                }
                .accessibilityLabel("Share")
            }
        }
        .buttonStyle(.plain)
        .controlGlass(in: .circle)
        .accessibilityShowsLargeContentViewer {
            Label("Share", systemImage: Self.glyph)
        }
    }
}

/// Compared by what it says and sends, because the feed redraws whenever the
/// library behind it moves on, and a menu rebuilt under a finger loses the tap.
private struct ShareMenu: View, Equatable {
    let postID: String
    let page: Int
    let kind: AppModel.SharePageKind
    let assetIDs: [String]
    let share: (AppModel.ShareScope) -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.postID == b.postID && a.page == b.page && a.kind == b.kind
            && a.assetIDs == b.assetIDs
    }

    var body: some View {
        let (title, symbol) = switch kind {
        case .photo: ("This photo", "photo")
        case .clip: ("This clip", "video")
        case .page: ("This page", "rectangle.split.1x2")
        }
        Menu {
            Button(title, systemImage: symbol) { share(.page) }
            Button("All \(assetIDs.count)", systemImage: "square.stack") { share(.all) }
        } label: {
            FeedActionGlyph(systemImage: ShareButton.glyph)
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
                .stroke(.white.opacity(0.25), lineWidth: 2.5)
            Circle()
                // Never empty, so it reads as a ring that has begun.
                .trim(from: 0, to: max(0.06, min(1, progress)))
                .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: progress)
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(.white)
                .frame(width: 9, height: 9)
        }
        .frame(width: 24, height: 24)
        .frame(width: ReplayStyle.button, height: ReplayStyle.button)
        .contentShape(Circle())
    }
}
