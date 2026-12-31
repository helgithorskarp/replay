import SwiftUI

/// What the reader took out of the feed, and the way back for each of it.
struct HiddenListView: View {
    @Environment(AppModel.self) private var model
    @State private var isAsking = false

    var body: some View {
        let items = model.hiddenItems
        let offered = items.count { !$0.isFromBefore }
        List {
            Section {
                ForEach(items) { item in
                    HiddenRow(item: item) {
                        withAnimation { model.showAgain(item) }
                    }
                }
            }
            .rowOnGlass()
        }
        .contentMargins(.top, 12, for: .scrollContent)
        .scrollEdgeEffectStyle(.hard, for: .top)
        .overlay {
            if items.isEmpty {
                ContentUnavailableView("Nothing is hidden", systemImage: "eye")
            }
        }
        .navigationTitle("Hidden")
        .navigationBarTitleDisplayMode(.inline)
        .floatsOverThePhotograph()
        .toolbar {
            if offered > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Unhide all") { isAsking = true }
                }
            }
        }
        .alert("Unhide all \(offered.formatted())?", isPresented: $isAsking) {
            Button("Cancel", role: .cancel) {}
            Button("Unhide all") { showAll() }
        } message: {
            Text("They can be in your feed again.")
        }
    }

    private func showAll() {
        withAnimation { model.showAllHiddenAgain() }
    }
}

private struct HiddenRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    let item: HiddenItem
    let showAgain: () -> Void
    @State private var isLeaving = false

    var body: some View {
        // The button goes under the words when the text is large. Every row
        // decides alike, so the list stays one list on a narrow phone.
        let isLarge = textSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                HiddenThumbnail(assetID: item.assetIDs.first)
                words
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !item.isFromBefore {
                Button("Unhide", action: leave)
                    .font(ReplayStyle.body.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .fixedSize()
                    .frame(minHeight: ReplayStyle.button)
                    .accessibilityLabel("Unhide \(first)")
            }
        }
        .padding(.vertical, 2)
        .opacity(isLeaving ? 0 : 1)
        .allowsHitTesting(!isLeaving)
    }

    /// Emptied before the next row moves up over it, because the rows are glass
    /// and its words would be read through them.
    private func leave() {
        withAnimation(.easeOut(duration: 0.15)) {
            isLeaving = true
        } completion: {
            showAgain()
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(first)
            Text(item.title.isEmpty ? count : "\(item.dateText), \(count)")
                .font(ReplayStyle.body)
                .quietOnGlass()
            if item.isFromBefore, let year = model.firstYear?.formatted(.dateTime.year()) {
                Text("From before \(year)")
                    .font(ReplayStyle.body)
                    .quietOnGlass()
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The place, or the date when no place is known.
    private var first: String { item.title.isEmpty ? item.dateText : item.title }

    private var count: String {
        let videos = item.assetIDs.count { model.assetRecord(for: $0)?.mediaType == .video }
        return AppModel.counted(photos: item.assetIDs.count - videos, videos: videos)
    }
}

private struct HiddenThumbnail: View {
    @Environment(AppModel.self) private var model
    let assetID: String?
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color(.tertiarySystemFill)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(.rect(cornerRadius: 8))
        .accessibilityHidden(true)
        .task(id: assetID) {
            guard let assetID else { return }
            image = await model.photoLibrary
                .localCGImage(assetID: assetID, longestSide: 240)
        }
    }
}
