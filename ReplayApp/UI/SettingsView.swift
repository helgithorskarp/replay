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
                PhotosSection { dismiss() }
                SoundSection()
                HiddenSection()
                if let store = model.purchases { PurchaseSection(store: store) }
                PapersSection()
                StartOverSection { dismiss() }
            }
            .listSectionSpacing(20)
            // The line under the title would run through it.
            .scrollEdgeEffectStyle(.hard, for: .top)
            .contentMargins(.top, 0, for: .scrollContent)
            .navigationTitle("Settings")
            // The other one stops growing, and its line would be larger than it.
            .toolbarTitleDisplayMode(textSize.isAccessibilitySize ? .large : .inlineLarge)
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
            Text(model.feedSummary)
                .font(ReplayStyle.body)
                .foregroundStyle(ReplayStyle.secondInk)
                .monospacedDigit()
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
            Text("Storage is almost full. Manstu can’t save its progress until you free up some space.")
            Button {
                isTrying = true
                Task {
                    await model.checkpointNow()
                    isTrying = false
                    hasTried = true
                    if model.storageIsFull { Listener.say(StorageNotice.stillFull) }
                }
            } label: {
                HStack {
                    Text("Try again").frame(maxWidth: .infinity, alignment: .leading)
                    if isTrying { ProgressView() }
                }
            }
            .disabled(isTrying)
        } footer: {
            if hasTried { Text(StorageNotice.stillFull).quietOnGlass() }
        }
        .rowOnGlass()
    }
}

// MARK: - Photos

/// Which photographs the feed is made of. Each row only for a reader it can mean something
/// to: photographs of several years, some of them picked, some kept in iCloud.
private struct PhotosSection: View {
    @Environment(AppModel.self) private var model
    let done: () -> Void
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
        let years = model.yearsToBeginWith
        if !years.isEmpty || isLimited || hasWaiting {
            Section {
                if !years.isEmpty { yearRow(years) }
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

    /// The feed is made anew at once, and stands behind this sheet.
    ///
    /// A picker by itself writes the choice on one line, and cuts it at the largest text.
    private func yearRow(_ years: [Date]) -> some View {
        Menu {
            Picker("Photos since", selection: Binding(
                get: { model.firstYear },
                set: { year in
                    guard year != model.firstYear else { return }
                    done()
                    model.begin(with: year)
                }
            )) {
                Text("The beginning").tag(Date?.none)
                ForEach(years, id: \.self) { year in
                    Text(year, format: .dateTime.year()).tag(Date?.some(year))
                }
            }
        } label: {
            LabeledContent("Photos since") {
                HStack(spacing: 4) {
                    Text(model.firstYear?.formatted(.dateTime.year()) ?? "The beginning")
                    Image(systemName: "chevron.up.chevron.down")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                }
                .quietOnGlass()
            }
            // The words of a menu are centred otherwise.
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .foregroundStyle(ReplayStyle.ink)
    }

    @ViewBuilder private var fetchRow: some View {
        if isFetching {
            LabeledContent("Waiting for iCloud") { ProgressView() }
        } else {
            Button("Fetch over Wi‑Fi") {
                Task {
                    let answer = await model.fetchWaitingPhotos()
                    needsWiFi = answer == .needsWiFi
                    fetchWasAsked = answer == .started
                    if needsWiFi { Listener.say(sentence) }
                }
            }
        }
    }

    private var sentence: String {
        if needsWiFi { return "Connect to Wi‑Fi, not to a hotspot, with Low Data Mode off. Then try again." }
        return model.whenTheRestJoins
    }
}

// MARK: - Sound

private struct SoundSection: View {
    @Environment(AppModel.self) private var model
    @State private var ownSongs = 0

    var body: some View {
        Section {
            Toggle("Sound", isOn: Binding(
                // A clip that somebody tapped is heard in a muted feed too.
                get: { !model.isMuted || model.playback.isClipHeard },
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
                Link(destination: contact) { OutwardLabel("Contact", to: AppLinks.contactPlace) }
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
    @Environment(\.dynamicTypeSize) private var typeSize
    let words: String
    let place: String?

    init(_ words: String, to place: String? = nil) {
        self.words = words
        self.place = place
    }

    var body: some View {
        HStack(spacing: 8) {
            // Two words of this size do not stand side by side.
            let row = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 8))
            row {
                Text(words).frame(maxWidth: .infinity, alignment: .leading)
                if let place { Text(place).quietOnGlass().minimumScaleFactor(0.5).lineLimit(1) }
            }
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
