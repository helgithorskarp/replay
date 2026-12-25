import Foundation

/// Everything in the app that somebody else made. The songs are read from the
/// manifest the player itself loads, so a song cannot ship without its credit.
struct Credits {
    struct Song: Decodable, Identifiable, Equatable {
        let id: String
        let title: String
        let artist: String
        /// `CODE: source page`, as `MusicLicensePolicy` checks it.
        let license: String

        var licence: Licence? {
            Licence(rawValue: license.split(separator: ":").first.map(String.init) ?? "")
        }

        var source: String {
            license.split(separator: ":", maxSplits: 1).last
                .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        }
    }

    enum Licence: String, CaseIterable, Identifiable {
        case attribution4 = "CC-BY-4.0"
        case attribution3 = "CC-BY-3.0"
        case zero = "CC0-1.0"

        var id: String { rawValue }

        var name: String {
            switch self {
            case .attribution4: "CC BY 4.0"
            case .attribution3: "CC BY 3.0"
            case .zero: "CC0 1.0"
            }
        }

        var address: String {
            switch self {
            case .attribution4: "https://creativecommons.org/licenses/by/4.0/"
            case .attribution3: "https://creativecommons.org/licenses/by/3.0/"
            case .zero: "https://creativecommons.org/publicdomain/zero/1.0/"
            }
        }
    }

    struct Notice: Decodable, Identifiable, Equatable {
        let title: String
        /// The bundled files this notice covers.
        let files: [String]
        let text: String
        let licence: String
        let links: [String]

        var id: String { title }
    }

    let songs: [Song]
    let notices: [Notice]

    static func load(from bundle: Bundle = .main) throws -> Credits {
        struct Manifest: Decodable { let tracks: [Song] }
        return Credits(
            songs: try decode(Manifest.self, "manifest", bundle).tracks,
            notices: try decode([Notice].self, "Notices", bundle)
        )
    }

    func songs(under licence: Licence) -> [Song] {
        songs.filter { $0.licence == licence }
            .sorted { ($0.artist, $0.title) < ($1.artist, $1.title) }
    }

    private static func decode<Value: Decodable>(
        _ type: Value.Type, _ name: String, _ bundle: Bundle
    ) throws -> Value {
        guard let url = bundle.url(forResource: name, withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }
}
