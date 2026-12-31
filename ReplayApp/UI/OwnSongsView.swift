import SwiftUI

/// The reader's own songs, and the way to add one without the Files app.
struct OwnSongsView: View {
    @Environment(AppModel.self) private var model
    @State private var songs: [PersonalMusicTrack] = []
    @State private var isPicking = false
    @State private var adding = SongsBeingAdded.shared

    var body: some View {
        List {
            Section {
                Button { isPicking = true } label: {
                    HStack {
                        Text("Add songs").frame(maxWidth: .infinity, alignment: .leading)
                        if adding.isAdding { ProgressView() }
                    }
                }
                .disabled(adding.isAdding)
            } footer: {
                Text("Manstu plays these instead of its own. They never go into anything you share.")
                    .quietOnGlass()
            }
            .rowOnGlass()
            if !songs.isEmpty {
                Section {
                    ForEach(songs) { song in
                        Text(song.displayName)
                            // Two steps, because it cannot be undone.
                            .swipeActions(allowsFullSwipe: false) {
                                Button("Delete", role: .destructive) { remove(song) }
                                    .tint(.red)
                            }
                    }
                }
                .rowOnGlass()
            }
        }
        .contentMargins(.top, 12, for: .scrollContent)
        .scrollEdgeEffectStyle(.hard, for: .top)
        .navigationTitle("Your own songs")
        .navigationBarTitleDisplayMode(.inline)
        .floatsOverThePhotograph()
        .onAppear { songs = model.refreshPersonalSongs() }
        .onChange(of: adding.isAdding) { _, isAdding in
            if !isAdding { withAnimation { songs = model.refreshPersonalSongs() } }
        }
        .onChange(of: adding.changesInFiles) {
            withAnimation { songs = model.musicLibrary?.personalTracks ?? [] }
        }
        .fileImporter(
            isPresented: $isPicking,
            allowedContentTypes: MusicLibrary.personalAudioTypes,
            allowsMultipleSelection: true
        ) { picked in
            guard let files = try? picked.get(), !files.isEmpty else { return }
            Task { await model.addPersonalSongs(files) }
        }
        .alert(
            adding.trouble?.words.title ?? "",
            isPresented: Binding(
                get: { adding.trouble != nil }, set: { if !$0 { adding.trouble = nil } }
            ),
            presenting: adding.trouble
        ) { _ in
            Button("OK") {}
        } message: { trouble in
            Text(trouble.words.message)
        }
    }

    private func remove(_ song: PersonalMusicTrack) {
        model.removePersonalSong(song)
        withAnimation { songs.removeAll { $0.id == song.id } }
    }
}
