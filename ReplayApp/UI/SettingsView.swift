import SwiftUI

/// Settings holds what a reader can act on and what they may want to check.
/// Nothing in here explains what the row beside it already says.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    /// Elsewhere the photograph stays in sight above the sheet. A phone with a
    /// home button, whose foot is lower, is too short for that.
    private var needsTheWholeHeight: Bool {
        textSize.isAccessibilitySize || ReplayStyle.footCentre < 60
    }

    var body: some View {
        NavigationStack {
            List {
                SummarySection()
                if model.storageIsFull { StorageSection() }
                PhotosSection()
                SoundSection()
                HiddenSection()
                if let store = model.purchases { PurchaseSection(store: store) }
                PapersSection()
                StartOverSection { dismiss() }
            }
            .listSectionSpacing(20)
            .contentMargins(.top, 0, for: .scrollContent)
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
            .floatsOverThePhotograph()
        }
        .presentationDetents(needsTheWholeHeight ? [.large] : [.fraction(0.62), .large])
        .preferredColorScheme(.dark)
        .keepsItsColours()
    }
}

extension View {
    /// Lets the sheet's own glass show through a list or a page of text.
    func floatsOverThePhotograph() -> some View {
        scrollContentBackground(.hidden)
            .containerBackground(.clear, for: .navigation)
    }

    /// The rows of a list on that glass.
    func rowOnGlass() -> some View {
        listRowBackground(Color(.tertiarySystemFill))
    }

    /// Second words there. The system's own grey is too faint where the
    /// photograph behind the sheet is white.
    func quietOnGlass() -> some View {
        foregroundStyle(ReplayStyle.quietInk)
    }
}

// MARK: - What there is

/// "52 posts from 1,850 photos and videos", plain under the title.
private struct SummarySection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // A header and not a row: a row is clipped to the corners of a card
        // that is not there.
        Section {} header: {
            VStack(alignment: .leading, spacing: 10) {
                Text(model.feedSummary)
                    .font(ReplayStyle.body)
                    .foregroundStyle(ReplayStyle.secondInk)
                if let share = model.lookedThrough {
                    // The line of the wait, still filling.
                    ProgressView(value: share)
                        .tint(ReplayStyle.ink)
                        .frame(width: 128)
                }
            }
            // Read as one: the line alone is too thin for a finger to find.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.feedSummary)
            .accessibilityValue(model.lookedThrough.map {
                "Still looking through your library, \($0.formatted(.percent.precision(.fractionLength(0))))"
            } ?? "")
            .listRowInsets(EdgeInsets())
        }
    }
}

/// Said for as long as nothing can be saved.
private struct StorageSection: View {
    @Environment(AppModel.self) private var model
    @State private var isTrying = false
    @State private var hasTried = false

    var body: some View {
        Section {
            Text("Your iPhone is almost full. Replay can’t save until you free up some space.")
            Button {
                isTrying = true
                Task {
                    await model.checkpointNow()
                    isTrying = false
                    hasTried = true
                }
            } label: {
                HStack {
                    Text("Try again").frame(maxWidth: .infinity, alignment: .leading)
                    if isTrying { ProgressView() }
                }
            }
            .disabled(isTrying)
        } footer: {
            if hasTried { Text("There still isn’t enough space.").quietOnGlass() }
        }
        .rowOnGlass()
    }
}

// MARK: - Photos

/// Only for a reader who picked some of their photos, or keeps some in iCloud.
private struct PhotosSection: View {
    @Environment(AppModel.self) private var model
    @State private var fetchWasAsked = false
    @State private var needsWiFi = false

    private var waiting: Int { model.deferredAssetCount }
    /// While the first pass runs these are not waiting for anything yet.
    private var hasWaiting: Bool { waiting > 0 && model.firstPassComplete }
    private var isLimited: Bool { model.photoAuthorization == .limited }
    /// Also true for a fetch that was asked for before Settings was last closed.
    private var isFetching: Bool {
        model.isIndexing && (fetchWasAsked || model.indexingAllowsNetworkFetch)
    }

    var body: some View {
        if isLimited || hasWaiting {
            Section {
                if isLimited {
                    Button("Manage selected photos") {
                        model.presentLimitedLibraryPicker()
                    }
                }
                if hasWaiting { fetchRow }
            } footer: {
                if hasWaiting { Text(sentence).quietOnGlass() }
            }
            .rowOnGlass()
        }
    }

    @ViewBuilder private var fetchRow: some View {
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
    }

    private var sentence: String {
        if needsWiFi { return "Connect to Wi‑Fi with Low Data Mode off, then try again." }
        let isOne = waiting == 1
        return "\(model.waitingInICloud) \(isOne ? "is" : "are") only in iCloud. \(isOne ? "It joins" : "They join") your feed on Wi‑Fi while your iPhone charges, or when you ask."
    }
}

// MARK: - Sound

private struct SoundSection: View {
    @Environment(AppModel.self) private var model
    @State private var ownSongs = 0

    var body: some View {
        Section {
            Toggle("Sound", isOn: Binding(
                get: { !model.isMuted },
                set: { model.setMuted(!$0) }
            ))
            // A white knob needs something other than the white accent under it.
            .tint(.green)
            NavigationLink {
                OwnSongsView()
            } label: {
                LabeledContent("Your own songs") {
                    if ownSongs > 0 { Text(ownSongs.formatted()).quietOnGlass() }
                }
                // Without a number beside it the row would have no name at all.
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Your own songs")
                .accessibilityValue(ownSongs > 0 ? ownSongs.formatted() : "")
            }
        }
        .rowOnGlass()
        .onAppear { ownSongs = model.refreshPersonalSongs().count }
    }
}

// MARK: - Hidden

private struct HiddenSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let count = model.hiddenItems.count
        if count > 0 {
            Section {
                NavigationLink {
                    HiddenListView()
                } label: {
                    LabeledContent("Hidden photos and posts") {
                        Text(count.formatted()).quietOnGlass()
                    }
                }
            }
            .rowOnGlass()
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
        } footer: {
            if !store.isOwned, let note = store.activity.note {
                Text(note).quietOnGlass()
            }
        }
        .rowOnGlass()
    }
}

// MARK: - The papers

private struct PapersSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            NavigationLink("Privacy policy") { LegalTextView(document: .privacy) }
            NavigationLink("Credits and licences") { CreditsView() }
            if let contact = AppLinks.contact {
                Link(destination: contact) { OutwardLabel("Contact") }
            }
            #if DEBUG
            // Five taps open the inspector. A release build has neither.
            Button(action: model.versionTapped) { version }
                .buttonStyle(.plain)
                .accessibilityHint("Five taps open the inspector")
            #else
            version
            #endif
        } footer: {
            // `Tools/audit-offline.sh` holds this to the source.
            Text("Everything happens on this iPhone.\nNo account, no tracking, no uploads.")
                .quietOnGlass()
        }
        .rowOnGlass()
    }

    private var version: some View {
        let number = Self.info("CFBundleShortVersionString")
        return LabeledContent("Version") { Text(number).quietOnGlass() }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Version")
            .accessibilityValue("\(number), build \(Self.info("CFBundleVersion"))")
    }

    private static func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
    }
}

/// The words of a row that leaves the app.
struct OutwardLabel: View {
    let words: String

    init(_ words: String) { self.words = words }

    var body: some View {
        HStack(spacing: 8) {
            Text(words).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.up.right")
                .font(ReplayStyle.smallStrong)
                .quietOnGlass()
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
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
            // Work that is under way has to stop first, which can take a moment.
            if isClearing {
                LabeledContent("Starting over") { ProgressView() }
            } else {
                Button("Start over", role: .destructive) { isAsking = true }
            }
        } footer: {
            Text(
                model.purchases?.isOwned == true
                    ? "Your photos, your own songs and your purchase stay."
                    : "Your photos and your own songs stay."
            )
            .quietOnGlass()
        }
        .rowOnGlass()
        .alert("Start over?", isPresented: $isAsking) {
            Button("Cancel", role: .cancel) {}
            Button("Start over", role: .destructive) {
                isClearing = true
                Task {
                    await model.startOverFromScratch()
                    done()
                }
            }
        } message: {
            Text("This clears your feed, what you loved and hid, and your settings. It can’t be undone.")
        }
    }
}
