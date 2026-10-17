import Photos
import ReplayCore
import SwiftUI

/// Settings holds exactly what a reader can act on, and nothing that only
/// promises. The name register, the export toggles, the date-range vault
/// and the vision-model download branches all lived here once — removed
/// whole, not disabled: the weights ship in the bundle so the download UI
/// was unreachable, and the rest were features that looked like more than
/// they did. The model-side machinery survives; a future section can
/// restore any of them the day one earns its keep.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var startOverConfirmationPresented = false

    var body: some View {
        @Bindable var model = model

        NavigationStack {
            Form {
                if model.photoAuthorization == .limited {
                    Section {
                        Button("Manage selected photos") {
                            model.presentLimitedLibraryPicker()
                        }
                    } footer: {
                        Text("Replay builds from whatever you choose and won’t ask for broader access.")
                    }
                }

                Section {
                    Button {
                        dismiss()
                        model.rebuildFeedNow()
                    } label: {
                        Label("Rebuild my feed", systemImage: "arrow.clockwise")
                    }
                } header: {
                    Text("Stories")
                } footer: {
                    Text(
                        model.hasPendingLibraryChanges
                            ? "New photos are waiting. Your feed stays exactly as it is until you rebuild it or relaunch Replay."
                            : "Your feed never changes while you scroll. Rebuild to fold in new photos."
                    )
                }

                Section {
                    Toggle("Mute music", isOn: $model.isMuted)
                        .onChange(of: model.isMuted) { _, value in
                            model.setMuted(value)
                        }
                    if model.personalMusicCount > 0 {
                        Label(
                            "\(model.personalMusicCount) of your songs in rotation",
                            systemImage: "music.note.list"
                        )
                    } else {
                        Label(
                            "Using the \(model.bundledMusicCount) built-in tracks",
                            systemImage: "music.note"
                        )
                    }
                } header: {
                    Text("Playback")
                } footer: {
                    Text("Your own songs: Files app → On My iPhone → Replay → Music, and copy in any .m4a, .mp3, .wav or .aiff. Restart Replay and the feed plays them instead of the built-in tracks. Exports always keep the licensed built-in tracks, so nothing you add can end up in a shared video.")
                }

                // Settings is where the nuance belongs: the intro screen makes
                // the directional promise, and this says plainly that nothing
                // crosses the network at all.
                Section {
                    Label("Your photos stay on this iPhone", systemImage: "iphone.and.arrow.forward")
                    Label("Photo requests never download from iCloud", systemImage: "icloud.slash")
                    Label("No account, analytics, or uploads", systemImage: "network.slash")
                    Label(
                        "Captions are written on this iPhone, by a model that ships inside the app",
                        systemImage: "eye"
                    )
                } header: {
                    Text("Privacy")
                } footer: {
                    // Required by the data licence: the bundled offline place
                    // index is a GeoNames extract. Naming happens on-device;
                    // nothing is looked up over the network.
                    Text("Place names come from a bundled offline index based on GeoNames.org data, licensed CC BY 4.0.")
                }

                Section {
                    Button("Start over from scratch", role: .destructive) {
                        startOverConfirmationPresented = true
                    }
                } footer: {
                    Text(
                        "Deletes the feed, the index, and every setting, and "
                            + "returns to the intro screen — exactly like a "
                            + "fresh install. Photos themselves are untouched."
                    )
                }

                Section {
                    Button {
                        model.versionTapped()
                    } label: {
                        HStack {
                            Text("Version")
                            Spacer()
                            Text(model.versionDescription)
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Five taps opens the debug inspector")
                }
            }
            .navigationTitle("Replay")
            .confirmationDialog(
                "Start over from scratch?",
                isPresented: $startOverConfirmationPresented,
                titleVisibility: .visible
            ) {
                Button("Delete everything and start over", role: .destructive) {
                    Task {
                        await model.startOverFromScratch()
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "The feed, the index, and all settings are deleted. "
                        + "The next pass rebuilds everything from your photos."
                )
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
