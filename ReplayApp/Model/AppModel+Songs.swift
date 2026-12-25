import Foundation

/// The reader's own songs: the audio files in Replay's Music folder, which can
/// be put there from Settings or with the Files app.
extension AppModel {
    /// Looks in the folder again, so that a song which has just been added
    /// plays without closing the app.
    @discardableResult
    func refreshPersonalSongs() -> [PersonalMusicTrack] {
        musicLibrary?.personalTracks = MusicLibrary.loadPersonalTracks()
        return musicLibrary?.personalTracks ?? []
    }

    /// Copies what was picked. Returns what could not be added, or nil.
    func addPersonalSongs(_ files: [URL]) async -> SongTrouble? {
        let trouble = await MusicLibrary.addPersonalTracks(files)
        refreshPersonalSongs()
        return trouble
    }

    func removePersonalSong(_ song: PersonalMusicTrack) {
        try? FileManager.default.removeItem(at: song.url)
        refreshPersonalSongs()
    }
}

/// Why some of the picked files are not among the songs now.
enum SongTrouble: Equatable {
    /// Protected against copying, damaged, or gone meanwhile.
    case unplayable(count: Int)
    case noRoom

    var words: (title: String, message: String) {
        switch self {
        case let .unplayable(count):
            (
                count == 1 ? "Couldn’t add this song" : "Couldn’t add \(count.formatted()) songs",
                "\(count == 1 ? "The file" : "The files") may be protected against copying, or damaged."
            )
        case .noRoom:
            ("Couldn’t add every song", "Your iPhone is almost full. Free up some space, then try again.")
        }
    }
}
