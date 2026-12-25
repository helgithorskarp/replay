import AVFoundation
import Foundation
import ReplayCore
import UniformTypeIdentifiers

private struct BundledMusicManifest: Codable, Sendable {
    var tracks: [ReplayCore.MusicTrack]
}

enum MusicLibraryError: Error {
    case missingManifest
    case invalidLicense(trackID: String)
    case missingAudio(trackID: String)
}

/// A song the reader added in Settings, or put into Replay's Documents/Music
/// folder with the Files app or the Finder. Personal tracks are a playback-only concern: Core keeps matching
/// and persisting licensed bundled tracks, and exports never embed these files,
/// so the redistribution/sync licensing firewall stays intact.
struct PersonalMusicTrack: Sendable, Identifiable {
    let id: String
    let url: URL
    let displayName: String
}

/// A song by the name it goes by.
struct FeedSong: Equatable, Sendable {
    let id: String
    let title: String
    /// Nobody can tell who plays a file the reader brought.
    let artist: String?
    let url: URL

    var line: String { [title, artist].compactMap(\.self).joined(separator: " · ") }
}

struct MusicLibrary: Sendable {
    let tracks: [ReplayCore.MusicTrack]
    var personalTracks: [PersonalMusicTrack]
    private let filesByTrackID: [String: URL]

    private static let personalAudioExtensions: Set<String> = [
        "m4a", "mp3", "aac", "wav", "aif", "aiff", "caf", "flac"
    ]
    /// The same, for the system's file picker, which greys out the rest.
    static let personalAudioTypes = personalAudioExtensions
        .compactMap { UTType(filenameExtension: $0) }

    /// Documents/Music is user-visible through file sharing. Creating it eagerly
    /// makes the drop target discoverable the first time Finder opens the app's
    /// container.
    static func personalMusicDirectory(
        fileManager: FileManager = .default
    ) -> URL? {
        guard let documents = fileManager.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first else { return nil }
        let directory = documents.appending(path: "Music", directoryHint: .isDirectory)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func loadPersonalTracks(
        fileManager: FileManager = .default
    ) -> [PersonalMusicTrack] {
        guard let directory = personalMusicDirectory(fileManager: fileManager),
              let contents = try? fileManager.contentsOfDirectory(
                  at: directory,
                  includingPropertiesForKeys: nil,
                  options: [.skipsHiddenFiles]
              )
        else { return [] }
        return contents
            .filter { personalAudioExtensions.contains($0.pathExtension.lowercased()) }
            .sorted {
                $0.deletingPathExtension().lastPathComponent.localizedStandardCompare(
                    $1.deletingPathExtension().lastPathComponent
                ) == .orderedAscending
            }
            .map { url in
                PersonalMusicTrack(
                    id: "personal:\(url.lastPathComponent)",
                    url: url,
                    displayName: url.deletingPathExtension().lastPathComponent
                )
            }
            // The order the Files app shows them in, and always the same one.
            .sorted {
                let order = $0.displayName.localizedStandardCompare($1.displayName)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
    }

    /// Copies files into the folder, off the main thread. A file that cannot be
    /// played is left out, and one that is there already is not copied twice.
    static func addPersonalTracks(_ files: [URL]) async -> SongTrouble? {
        guard let folder = personalMusicDirectory() else { return .noRoom }
        var unplayable = 0
        for file in files {
            let isOutside = file.startAccessingSecurityScopedResource()
            defer { if isOutside { file.stopAccessingSecurityScopedResource() } }
            guard personalAudioExtensions.contains(file.pathExtension.lowercased()),
                  (try? await AVURLAsset(url: file).load(.isPlayable)) == true
            else {
                unplayable += 1
                continue
            }
            do {
                try copy(file, into: folder)
            } catch {
                if AppModel.isOutOfRoom(error) { return .noRoom }
                unplayable += 1
            }
        }
        return unplayable == 0 ? nil : .unplayable(count: unplayable)
    }

    private static func copy(_ file: URL, into folder: URL) throws {
        let files = FileManager.default
        let name = file.deletingPathExtension().lastPathComponent
        var place = folder.appending(path: file.lastPathComponent)
        var number = 2
        while files.fileExists(atPath: place.path) {
            if files.contentsEqual(atPath: file.path, andPath: place.path) { return }
            place = folder.appending(path: "\(name) \(number).\(file.pathExtension)")
            number += 1
        }
        do {
            try files.copyItem(at: file, to: place)
        } catch {
            // Half a song is worse than none.
            try? files.removeItem(at: place)
            throw error
        }
    }

    static func load(bundle: Bundle = .main) throws -> MusicLibrary {
        guard let manifestURL = bundle.url(forResource: "manifest", withExtension: "json", subdirectory: "Music")
            ?? bundle.url(forResource: "manifest", withExtension: "json")
        else {
            throw MusicLibraryError.missingManifest
        }

        let decoder = JSONDecoder()
        let manifest = try decoder.decode(
            BundledMusicManifest.self,
            from: Data(contentsOf: manifestURL)
        )
        // Apply the same allow-list used by Core, not merely a nonempty string:
        // the app must refuse copyrighted or ambiguous declarations even if a
        // malformed bundle makes it through a local development build.
        _ = try ReplayCore.MusicManifest(tracks: manifest.tracks)
        var files: [String: URL] = [:]

        for track in manifest.tracks {
            let license = track.license.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !license.isEmpty else {
                throw MusicLibraryError.invalidLicense(trackID: track.id)
            }
            let filename = track.filename as NSString
            guard let url = bundle.url(
                forResource: filename.deletingPathExtension,
                withExtension: filename.pathExtension,
                subdirectory: "Music"
            ) ?? bundle.url(
                forResource: filename.deletingPathExtension,
                withExtension: filename.pathExtension
            ) else {
                throw MusicLibraryError.missingAudio(trackID: track.id)
            }
            files[track.id] = url
        }

        #if DEBUG
        assert(
            manifest.tracks.allSatisfy {
                ReplayCore.MusicLicensePolicy.isAllowed($0.license)
            },
            "Every Replay track must declare an allowed redistribution license."
        )
        #endif

        return MusicLibrary(
            tracks: manifest.tracks,
            personalTracks: loadPersonalTracks(),
            filesByTrackID: files
        )
    }

    /// One of the app's songs or of the reader's own. Nil once a file is gone.
    func song(id: String) -> FeedSong? {
        if let own = personalTracks.first(where: { $0.id == id }) {
            return FeedSong(id: id, title: own.displayName, artist: nil, url: own.url)
        }
        guard let url = filesByTrackID[id],
              let track = tracks.first(where: { $0.id == id }) else { return nil }
        return FeedSong(id: id, title: track.title ?? "", artist: track.artist, url: url)
    }

    func song(at url: URL) -> FeedSong? {
        let id = personalTracks.first { $0.url == url }?.id
            ?? filesByTrackID.first { $0.value == url }?.key
        return id.flatMap { song(id: $0) }
    }

    /// The nearest song that is not among `avoided`. Of the reader's own nothing is
    /// known but their order.
    func another(than id: String, avoiding avoided: Set<String>) -> FeedSong? {
        if personalTracks.isEmpty {
            return MusicSequencePlanner.another(than: id, among: tracks, avoiding: avoided)
                .flatMap { song(id: $0.id) }
        }
        let place = personalTracks.firstIndex { $0.id == id } ?? -1
        return (1...personalTracks.count).lazy
            .map { personalTracks[(place + $0) % personalTracks.count].id }
            .first { $0 != id && !avoided.contains($0) }
            .flatMap { song(id: $0) }
    }

    /// The pick from the user's own songs for a post, the same on every scroll and
    /// relaunch. It follows the bundled track the sequence planner chose, so it
    /// inherits its spacing and neighbouring posts get different songs, which a
    /// plain seed modulo would not ensure. Nothing on disk says what a dropped-in
    /// file sounds like, so there is no mood matching.
    func personalTrack(forTrackID trackID: String, seed: UInt64) -> PersonalMusicTrack? {
        guard !personalTracks.isEmpty else { return nil }
        let key = trackID.isEmpty ? "seed:\(seed)" : trackID
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return personalTracks[Int(hash % UInt64(personalTracks.count))]
    }
}
