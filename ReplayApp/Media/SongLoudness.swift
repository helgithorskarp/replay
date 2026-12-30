import Foundation

/// How far each of the app's songs is turned down, so that the next page is not
/// suddenly louder. The recordings differ by three and a half decibels and stay as
/// they are; the manifest says by how much each one is lowered, never raised. A song
/// the reader brought is measured here (`OwnSongNumbers`) and lowered to the same.
@MainActor
enum SongLoudness {
    private struct Manifest: Decodable {
        struct Track: Decodable {
            let filename: String
            let gainDB: Float?
        }
        let tracks: [Track]
    }

    /// What this player began with, for as long as it plays: a number that arrives
    /// meanwhile must not be heard as a step.
    static func gain(of song: URL, in player: AnyObject) -> Float {
        if let begun = begun.object(forKey: player) { return begun.floatValue }
        let gain = gains[song.path] ?? ownGain(of: song)
        begun.setObject(NSNumber(value: gain), forKey: player)
        return gain
    }

    private static let begun = NSMapTable<AnyObject, NSNumber>.weakToStrongObjects()

    /// How loud the reader's songs are, as far as they have been measured.
    fileprivate(set) static var own: [String: Float] = [:]

    private static func ownGain(of song: URL) -> Float {
        let loudness = OwnSongNumbers.name(of: song).flatMap { own[$0] } ?? OwnSongNumbers.unknown
        return min(1, pow(10, (Float(SongRuler.wanted) - loudness) / 20))
    }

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

/// The loudness of every song the reader brought, measured once and kept in a small
/// file of the app's own. Nothing is ever written into a song.
actor OwnSongNumbers {
    static let shared = OwnSongNumbers(
        file: URL.applicationSupportDirectory
            .appending(path: "Replay", directoryHint: .isDirectory)
            .appending(path: "song-loudness-v1.bin")
    )
    /// A song without a number, or one that cannot be read, plays at -6 dB.
    static let unknown = Float(SongRuler.wanted + 6)

    private var file: SidecarFile
    private let ruler: @Sendable (URL) -> Double?
    /// Nil until the file has been read.
    private var numbers: [String: Float]?
    private var isMeasuring = false

    init(file: URL, ruler: @escaping @Sendable (URL) -> Double? = { SongRuler.loudness(of: $0) }) {
        self.file = SidecarFile(url: file, unit: MemoryLayout<Float>.size)
        self.ruler = ruler
    }

    /// A file that was replaced under its name goes by another here.
    static func name(of song: URL) -> String? {
        guard let file = try? FileManager.default.attributesOfItem(atPath: song.path),
              let size = file[.size] as? Int, let changed = file[.modificationDate] as? Date
        else { return nil }
        return "\(song.lastPathComponent)|\(size)|\(changed.timeIntervalSinceReferenceDate)"
    }

    func recall() async {
        guard numbers == nil, let kept = file.load() else { return }
        numbers = kept.compactMapValues { number in
            number.count == 4 ? number.withUnsafeBytes { $0.loadUnaligned(as: Float.self) } : nil
        }
        await tell()
    }

    /// Measures those that have no number, one after the other, and forgets those that
    /// are gone. A phone that is hot or saves power does it another time.
    func measure(_ songs: [URL]) async {
        guard !isMeasuring else { return }
        isMeasuring = true
        defer { isMeasuring = false }
        await recall()
        let named = songs.compactMap { song in Self.name(of: song).map { (name: $0, song: song) } }
        let here = Set(named.map(\.name))
        guard let known = numbers else { return }
        if !here.isSuperset(of: known.keys) {
            numbers = known.filter { here.contains($0.key) }
            try? file.keepOnly(here, unless: { false })
            await tell()
        }
        for (name, song) in named where numbers?[name] == nil {
            if PhoneState.isHot || PhoneState.isSavingPower { return }
            let loudness = ruler(song).map(Float.init) ?? Self.unknown
            // Still being copied, or replaced while it was read.
            guard Self.name(of: song) == name else { continue }
            numbers?[name] = loudness
            try? file.append(id: name, payload: withUnsafeBytes(of: loudness) { Data($0) })
            try? file.flush()
            await tell()
        }
    }

    private func tell() async {
        let own = numbers ?? [:]
        await MainActor.run { SongLoudness.own = own }
    }
}
