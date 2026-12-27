import Foundation

/// How far each of the app's songs is turned down, so that the next page is not
/// suddenly louder. The recordings differ by three and a half decibels and stay as
/// they are; the manifest says by how much each one is lowered, never raised.
enum SongLoudness {
    private struct Manifest: Decodable {
        struct Track: Decodable {
            let filename: String
            let gainDB: Float?
        }
        let tracks: [Track]
    }

    /// 1 for a song the reader brought: nobody has measured it.
    static func gain(of song: URL) -> Float { gains[song.path] ?? 1 }

    /// By path, because a song of the reader's may carry the same name.
    private static let gains: [String: Float] = {
        guard let place = Bundle.main.url(
            forResource: "manifest", withExtension: "json", subdirectory: "Music"
        ) ?? Bundle.main.url(forResource: "manifest", withExtension: "json"),
            let data = try? Data(contentsOf: place),
            let manifest = try? JSONDecoder().decode(Manifest.self, from: data)
        else { return [:] }
        let folder = place.deletingLastPathComponent()
        return Dictionary(
            manifest.tracks.map {
                (folder.appending(path: $0.filename).path, min(1, pow(10, ($0.gainDB ?? 0) / 20)))
            },
            uniquingKeysWith: { first, _ in first }
        )
    }()
}
