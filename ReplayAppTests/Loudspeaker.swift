#if DEBUG
import AVFAudio

/// Whether a sound starts on this machine at all. The speakers of a MacBook do not while its lid
/// is closed, and a clip or a song that waits for them never begins.
enum Loudspeaker {
    private static let trial = Task.detached { () -> Bool in
        // A tenth of a second of silence.
        func bytes(_ value: Int, _ count: Int) -> [UInt8] {
            (0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        }
        let silence = [UInt8](repeating: 0, count: 8_820)
        let form = bytes(16, 4) + bytes(1, 2) + bytes(1, 2) + bytes(44_100, 4) + bytes(88_200, 4)
            + bytes(2, 2) + bytes(16, 2)
        let file = Array("RIFF".utf8) + bytes(36 + silence.count, 4) + Array("WAVEfmt ".utf8) + form
            + Array("data".utf8) + bytes(silence.count, 4) + silence
        guard let player = try? AVAudioPlayer(data: Data(file)) else { return false }
        player.volume = 0
        defer { player.stop() }
        return player.play()
    }

    static var works: Bool { get async { await trial.value } }
}
#endif
