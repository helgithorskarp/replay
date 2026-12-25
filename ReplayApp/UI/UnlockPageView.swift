import SwiftUI

/// The one page that asks for money: after the tenth post, in the feed's own
/// black, and it moves like any other page. Nothing opens by itself.
struct UnlockPageView: View {
    let store: PurchaseStore
    let waiting: Int
    let feedComplete: Bool
    let safeAreaInsets: EdgeInsets
    @State private var document: LegalDocument?

    var body: some View {
        ZStack {
            Color.black
            // The largest text sizes need more than one screen.
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
                    .scrollBounceBehavior(.basedOnSize)
            }
            .padding(.top, ReplayStyle.headerFloor + 14)
            .padding(.bottom, max(safeAreaInsets.bottom, 20) + 12)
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

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(ReplayStyle.title)
                    .tracking(ReplayStyle.titleTracking)
                    .foregroundStyle(ReplayStyle.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("One payment opens your whole feed, now and later. It is not a subscription. The first ten posts stay yours to read.")
                    .font(ReplayStyle.body)
                    .foregroundStyle(ReplayStyle.secondInk)
            }
            .fixedSize(horizontal: false, vertical: true)

            offer
                .padding(.top, 28)

            // Under every offer: Restore works without a price, and has to answer.
            if let note = store.activity.note {
                Text(note)
                    .font(ReplayStyle.small)
                    .foregroundStyle(ReplayStyle.secondInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }

            links
                .padding(.top, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, ReplayStyle.margin)
    }

    private var title: String {
        let posts = waiting == 1 ? "1 more post" : "\(waiting.formatted()) more posts"
        guard feedComplete else { return "\(posts) so far, and more on the way" }
        return waiting == 1 ? "\(posts) is waiting" : "\(posts) are waiting"
    }

    @ViewBuilder
    private var offer: some View {
        switch store.offer {
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Asking the App Store for the price")
                    .foregroundStyle(ReplayStyle.secondInk)
            }
            .font(ReplayStyle.body)
            .frame(minHeight: ReplayStyle.button)
        case .unreachable:
            VStack(alignment: .leading, spacing: 14) {
                Text("The App Store can’t be reached right now.")
                    .font(ReplayStyle.body)
                    .foregroundStyle(ReplayStyle.ink)
                Button("Try again") { Task { await store.loadOffer() } }
                    .buttonStyle(.glass)
                    .controlSize(.large)
            }
        case let .ready(price):
            Button {
                Task { await store.buy() }
            } label: {
                Text(store.activity == .buying ? "One moment" : "Open everything for \(price)")
                    .font(ReplayStyle.buttonLabel)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .tint(.white)
            .disabled(store.isBusy || store.activity == .waitingForApproval)
        }
    }

    private var links: some View {
        // Side by side while they fit, under each other when the text is large.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 22) { linkButtons }
            VStack(alignment: .leading, spacing: 0) { linkButtons }
        }
        .font(ReplayStyle.small)
        .buttonStyle(.plain)
        .foregroundStyle(ReplayStyle.secondInk)
    }

    @ViewBuilder
    private var linkButtons: some View {
        Button { Task { await store.restore() } } label: { link("Restore purchase") }
            .disabled(store.isBusy)
        Button { document = .terms } label: { link("Terms") }
        Button { document = .privacy } label: { link("Privacy") }
    }

    private func link(_ title: String) -> some View {
        Text(title)
            .wordsAsButton()
            .frame(minHeight: ReplayStyle.button)
            .contentShape(Rectangle())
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
