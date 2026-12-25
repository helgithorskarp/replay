import Photos
import SwiftUI

/// Settings holds what a reader can act on and what they may want to check.
/// Every sentence in here is checked against the code it names.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if model.storageIsFull {
                    Section { StorageNotice() }
                }
                PhotosSection()
                SoundSection()
                HiddenSection()
                if let store = model.purchases { PurchaseSection(store: store) }
                PrivacySection()
                AboutSection()
                StartOverSection { dismiss() }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .keepsItsColours()
    }
}

// MARK: - Photos

private struct PhotosSection: View {
    @Environment(AppModel.self) private var model
    @State private var fetchWasAsked = false
    @State private var needsWiFi = false

    private var waiting: Int { model.deferredAssetCount }
    /// Also true for a fetch that was asked for before Settings was last closed.
    private var isFetching: Bool {
        model.isIndexing && (fetchWasAsked || model.indexingAllowsNetworkFetch)
    }

    var body: some View {
        Section {
            Text(model.feedSummary)
            if model.photoAuthorization == .limited {
                Button("Manage selected photos") {
                    model.presentLimitedLibraryPicker()
                }
            }
        } header: {
            Text("Photos")
        } footer: {
            if model.photoAuthorization == .limited {
                Text("Replay only sees the photos you picked.")
            }
        }
        // While the first pass runs these are not waiting for anything yet.
        if waiting > 0, model.firstPassComplete {
            Section {
                if isFetching {
                    LabeledContent("Fetching from iCloud") { ProgressView() }
                } else {
                    Button("Fetch over Wi‑Fi") {
                        Task {
                            let answer = await model.fetchWaitingPhotos()
                            needsWiFi = answer == .needsWiFi
                            fetchWasAsked = answer == .started
                        }
                    }
                }
            } footer: {
                Text(Self.waitingSentence(
                    model.waitingInICloud, count: waiting, needsWiFi: needsWiFi
                ))
            }
        }
    }

    private static func waitingSentence(
        _ photos: String, count: Int, needsWiFi: Bool
    ) -> String {
        needsWiFi
            ? "Connect to Wi‑Fi with Low Data Mode off, then try again. \(photos) \(count == 1 ? "is" : "are") still only in iCloud."
            : "\(photos) \(count == 1 ? "is" : "are") only in iCloud. Replay adds \(count == 1 ? "it" : "them") on Wi‑Fi while your iPhone charges, or when you ask."
    }
}

// MARK: - Sound

private struct SoundSection: View {
    @Environment(AppModel.self) private var model
    @State private var ownSongs = 0

    var body: some View {
        Section {
            Toggle("Mute all sound", isOn: Binding(
                get: { model.isMuted },
                set: { model.setMuted($0) }
            ))
            // A white knob needs something other than the white accent under it.
            .tint(.green)
            if ownSongs > 0 {
                LabeledContent("Your songs", value: ownSongs.formatted())
            }
        } header: {
            Text("Sound")
        } footer: {
            Text("To hear your own songs, open the Files app, go to On My iPhone, Replay, Music, and put them there. Replay then plays those instead of its own. They never go into anything you share.")
        }
        .task { ownSongs = model.refreshPersonalSongs() }
    }
}

// MARK: - Hidden

private struct HiddenSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = model.hiddenItems
        if !items.isEmpty {
            Section {
                NavigationLink {
                    HiddenListView()
                } label: {
                    LabeledContent(
                        "Hidden photos and posts", value: items.count.formatted()
                    )
                }
            } header: {
                Text("Hidden")
            }
        }
    }
}

struct HiddenListView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = model.hiddenItems
        List {
            if items.isEmpty {
                Text("Nothing is hidden.")
                    .foregroundStyle(.secondary)
            } else {
                Section {
                    ForEach(items) { item in
                        HiddenRow(item: item) { model.showAgain(item) }
                    }
                }
                Section {
                    Button("Show all again") { model.showAllHiddenAgain() }
                }
            }
        }
        .navigationTitle("Hidden")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct HiddenRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    let item: HiddenItem
    let showAgain: () -> Void

    var body: some View {
        // The button goes under the words when the text is large. Every row
        // decides alike, so the list stays one list on a narrow phone.
        Group {
            if textSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        HiddenThumbnail(assetID: item.assetIDs.first)
                        words
                    }
                    button
                }
            } else {
                HStack(spacing: 12) {
                    HiddenThumbnail(assetID: item.assetIDs.first)
                    words.frame(maxWidth: .infinity, alignment: .leading)
                    button
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !item.title.isEmpty { Text(item.title) }
            Text(item.dateText)
                .font(.subheadline)
                .foregroundStyle(item.title.isEmpty ? .primary : .secondary)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let videos = item.assetIDs.count { model.assetRecord(for: $0)?.mediaType == .video }
        let contents = AppModel.counted(
            photos: item.assetIDs.count - videos, videos: videos
        )
        return item.isStory ? "Post, \(contents)" : contents
    }

    private var button: some View {
        Button("Show again", action: showAgain)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .fixedSize()
            .frame(minHeight: ReplayStyle.button)
            .accessibilityLabel(
                "Show again, \(item.title.isEmpty ? item.dateText : item.title)"
            )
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
        .frame(width: 48, height: 48)
        .clipShape(.rect(cornerRadius: 6))
        .accessibilityHidden(true)
        .task(id: assetID) {
            guard let assetID else { return }
            image = await model.photoLibrary
                .localCGImage(assetID: assetID, longestSide: 200)
        }
    }
}

// MARK: - Purchase

/// Only in a build that sells the full feed.
private struct PurchaseSection: View {
    let store: PurchaseStore

    var body: some View {
        Section {
            if store.isOwned {
                Text("Your whole feed is open.")
            } else {
                Button("Restore purchase") { Task { await store.restore() } }
                    .disabled(store.isBusy)
            }
        } header: {
            Text("Purchase")
        } footer: {
            if !store.isOwned, let note = store.activity.note { Text(note) }
        }
    }
}

// MARK: - Privacy

private struct PrivacySection: View {
    var body: some View {
        Section {
            // `Tools/audit-offline.sh` holds these two to the source.
            Label(
                "Everything happens on this iPhone. Your photos are never uploaded.",
                systemImage: "iphone"
            )
            Label("No account, no tracking, no analytics.", systemImage: "hand.raised")
            // `PhotoLibraryAdapter.requestCandidate` for the photo on screen,
            // its `ShareSource` half for a file somebody shares,
            // `AppModel.passMayFetch` for the rest.
            Label(
                "Photos you keep in iCloud come from there when you reach or share them, and on Wi‑Fi to join your feed.",
                systemImage: "icloud.and.arrow.down"
            )
            // `TimePlaceCaption`, with names from the bundled gazetteer.
            Label(
                "Captions are the place and the date, worked out on this iPhone.",
                systemImage: "mappin.and.ellipse"
            )
            NavigationLink("Privacy policy") { LegalTextView(document: .privacy) }
        } header: {
            Text("Privacy")
        }
        // The icons are quiet marks beside the words, not buttons.
        .listItemTint(.monochrome)
    }
}

// MARK: - About

private struct AboutSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            NavigationLink("Credits and licences") { CreditsView() }
            if let contact = AppLinks.contact {
                Link(destination: contact) {
                    LabeledContent(
                        "Contact", value: AppLinks.name(of: AppLinks.supportAddress)
                    )
                }
            }
            #if DEBUG
            // Five taps open the inspector. A release build has neither.
            Button(action: model.versionTapped) { version }
                .buttonStyle(.plain)
                .accessibilityHint("Five taps open the inspector")
            #else
            version
            #endif
        } header: {
            Text("About")
        }
    }

    private var version: some View {
        LabeledContent("Version", value: model.versionDescription)
            .contentShape(Rectangle())
    }
}

// MARK: - Start over

private struct StartOverSection: View {
    @Environment(AppModel.self) private var model
    @State private var isAsking = false
    @State private var isClearing = false
    let done: () -> Void

    var body: some View {
        Section {
            Group {
                // Work that is under way has to stop first, which can take a moment.
                if isClearing {
                    LabeledContent("Starting over") { ProgressView() }
                } else {
                    Button("Start over", role: .destructive) { isAsking = true }
                }
            }
                .confirmationDialog(
                    "Start over?", isPresented: $isAsking, titleVisibility: .visible
                ) {
                    Button("Start over", role: .destructive) {
                        isClearing = true
                        Task {
                            await model.startOverFromScratch()
                            done()
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Your feed, what you loved and hid, and your settings are cleared. This can’t be undone.")
                }
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        let kept = "Your photos and any songs you added stay"
        return "Clears your feed, everything you loved or hid, and your settings, then shows the welcome again. \(kept)\(model.purchases?.isOwned == true ? ", and so does your purchase." : ".")"
    }
}
