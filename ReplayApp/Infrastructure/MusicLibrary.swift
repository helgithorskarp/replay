import AVFoundation
import Foundation
import ReplayCore

private struct BundledMusicManifest: Codable, Sendable {
    var tracks: [ReplayCore.MusicTrack]
}

enum MusicLibraryError: Error {
    case missingManifest
    case invalidLicense(trackID: String)
    case missingAudio(trackID: String)
}

/// A song the user dropped into Replay's Documents/Music folder (Finder or the
/// Files app). Personal tracks are a playback-only concern: Core keeps matching
/// and persisting licensed bundled tracks, and exports never embed these files,
/// so the redistribution/sync licensing firewall stays intact.
struct PersonalMusicTrack: Sendable, Identifiable {
    let id: String
    let url: URL
    let displayName: String
}

struct MusicLibrary: Sendable {
    let tracks: [ReplayCore.MusicTrack]
    let personalTracks: [PersonalMusicTrack]
    private let filesByTrackID: [String: URL]

    private static let personalAudioExtensions: Set<String> = [
        "m4a", "mp3", "aac", "wav", "aif", "aiff", "caf", "flac"
    ]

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
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                PersonalMusicTrack(
                    id: "personal:\(url.lastPathComponent)",
                    url: url,
                    displayName: url.deletingPathExtension().lastPathComponent
                )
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

    func url(for trackID: String) -> URL? {
        filesByTrackID[trackID]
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
