import ReplayCore
import SwiftUI

/// The one page that asks for money, after the tenth post. It shows what waits,
/// clear and undimmed, because it is the reader's own, and says the price under
/// it. It moves like any other page and nothing opens by itself.
struct UnlockPageView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let store: PurchaseStore
    let waiting: [PostSpec]
    let feedComplete: Bool
    @State private var document: LegalDocument?

    var body: some View {
        ZStack {
            PageGround(color: .neutral)
            if typeSize.isAccessibilitySize { scrollingPage } else { page }
        }
        .task { await store.loadOffer() }
        .onChange(of: store.activity) { _, activity in
            guard let note = activity.note else { return }
            AccessibilityNotification.Announcement(note).post()
        }
        .sheet(item: $document) { document in
            NavigationStack {
                LegalTextView(document: document)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { self.document = nil }
                        }
                    }
            }
            .keepsItsColours()
        }
    }

    private var page: some View {
        VStack(spacing: 0) {
            GeometryReader { room in
                WaitingWall(posts: waiting, room: room.size)
            }
            words
                .padding(.vertical, ReplayStyle.pageWordsGap)
                .padding(.horizontal, ReplayStyle.margin)
            button
                .padding(.horizontal, ReplayStyle.margin)
            links
        }
        .padding(.bottom, ReplayStyle.pageButtonFloor - ReplayStyle.button)
    }

    /// At the largest text sizes the words are longer than the phone. They
    /// scroll with one row of the wall, out of sight below the name of the app,
    /// and the button stays.
    private var scrollingPage: some View {
        GeometryReader { room in
            let side = PictureWall.side(across: 2, in: room.size.width)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        WaitingWall(
                            posts: waiting,
                            room: CGSize(width: room.size.width, height: side * 4 / 3),
                            mostAcross: 2
                        )
                        Group {
                            words.padding(.top, ReplayStyle.pageWordsGap)
                            links.padding(.top, 14)
                        }
                        .padding(.horizontal, ReplayStyle.margin)
                    }
                    .padding(.vertical, Self.dusk)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: Self.dusk)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: Self.dusk)
                    }
                }
                button
                    .padding(.horizontal, ReplayStyle.margin)
            }
            .padding(.top, ReplayStyle.headerFloor)
            .padding(.bottom, ReplayStyle.pageButtonFloor - ReplayStyle.button)
        }
    }

    /// How far the edge of what scrolls takes to go out.
    private static let dusk: CGFloat = 24

    // MARK: Words

    private var words: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(ReplayStyle.title)
                .tracking(ReplayStyle.titleTracking)
                .foregroundStyle(ReplayStyle.ink)
                .accessibilityAddTraits(.isHeader)
            // What the App Store has to say takes the sentence's place. The
            // room never shrinks, so nothing above it moves.
            ZStack(alignment: .topLeading) {
                Text(Self.promise).hidden().accessibilityHidden(true)
                Text(store.activity.note ?? (isUnreachable ? Self.unreachable : Self.promise))
            }
            .font(ReplayStyle.body)
            .foregroundStyle(ReplayStyle.secondInk)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static let promise = "One payment, not a subscription. The first ten stay yours."
    private static let unreachable = "The App Store can’t be reached right now."

    private var title: String {
        let count = waiting.count
        let posts = count == 1 ? "1 more post" : "\(count.formatted()) more posts"
        guard feedComplete else { return "\(posts) so far, and more on the way" }
        return count == 1 ? "\(posts) is waiting" : "\(posts) are waiting"
    }

    // MARK: The button

    private var isUnreachable: Bool { store.offer == .unreachable }

    /// One button in one place. It waits as itself, so the page never changes
    /// its shape while the price is on its way.
    private var button: some View {
        Button {
            Task { isUnreachable ? await store.loadOffer() : await store.buy() }
        } label: {
            if let label {
                Text(label)
            } else {
                ProgressView()
                    .tint(.black)
                    .accessibilityLabel(
                        store.activity == .buying
                            ? "One moment" : "Asking the App Store for the price"
                    )
            }
        }
        .buttonStyle(PageButton())
        .disabled(label == nil || store.isBusy || store.activity == .waitingForApproval)
        .opacity(store.activity == .waitingForApproval ? 0.5 : 1)
    }

    /// Nil while there is nothing to say yet.
    private var label: String? {
        switch store.offer {
        case .loading: nil
        case .unreachable: "Try again"
        case let .ready(price):
            store.activity == .buying ? nil : "Open everything for \(price)"
        }
    }

    // MARK: Under it

    private var links: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 24))
        return layout {
            Button { Task { await store.restore() } } label: { link("Restore purchase") }
                .disabled(store.isBusy)
            Button { document = .terms } label: { link("Terms") }
            Button { document = .privacy } label: { link("Privacy") }
        }
        .font(ReplayStyle.small)
        .buttonStyle(.plain)
        .foregroundStyle(ReplayStyle.secondInk)
    }

    private func link(_ title: String) -> some View {
        Text(title)
            .wordsAsButton()
            .frame(minHeight: ReplayStyle.button)
            .contentShape(Rectangle())
    }
}

/// The first pictures of the posts behind the page. They fill their room to the
/// last point and are only there to be seen.
private struct WaitingWall: View {
    let posts: [PostSpec]
    let room: CGSize
    var mostAcross = 4

    var body: some View {
        let filling = PictureWall.Filling(
            room: room, posts: posts.count, mostAcross: mostAcross
        )
        VStack(spacing: PictureWall.line) {
            ForEach(0..<filling.rows, id: \.self) { row in
                HStack(spacing: PictureWall.line) {
                    ForEach(
                        posts.dropFirst(row * filling.across).prefix(filling.across)
                    ) { post in
                        WallTile(post: post, size: filling.tile)
                    }
                }
            }
        }
        .frame(width: room.width, height: room.height, alignment: .top)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The white button of a page of words.
private struct PageButton: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ReplayStyle.buttonLabel)
            .foregroundStyle(.black)
            .multilineTextAlignment(.center)
            .padding(.vertical, 6)
            .padding(.horizontal, ReplayStyle.margin)
            .frame(maxWidth: .infinity, minHeight: ReplayStyle.pageButton)
            .background(.white.opacity(configuration.isPressed ? 0.88 : 1), in: .capsule)
            .contentShape(.capsule)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension PurchaseStore.Activity {
    /// What the reader should know about the last thing they asked for.
    var note: String? {
        switch self {
        case .none, .buying: nil
        case .restoring: "Looking for your purchase."
        case .waitingForApproval: "Waiting for approval. Your feed opens by itself once it is given."
        case .nothingToRestore: "No purchase was found for this Apple Account."
        case .failed: "That did not go through. You can try again."
        }
    }
}
