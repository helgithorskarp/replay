@preconcurrency import AVFoundation
import Foundation

/// The system's side of the sound: the shared audio session, and the players.
/// Behind protocols so the tests can run the real `PlaybackController` without
/// a loudspeaker.
protocol AudioSessionHolding: Sendable {
    /// False when the system refuses, as it may during a call.
    func take(_ session: SoundDesk.Session) async -> Bool
    func release() async
    /// A call or another app has it now.
    func wasTakenAway() async
    /// Another app is playing something of its own, such as a podcast.
    func isAnotherAppPlaying() async -> Bool
    func volume() async -> OutputVolume
    /// Called before a silent clip plays with no session held.
    func prepareForSilentPlayback() async
}

/// How loud the iPhone is set, and for which loudspeaker or headphones.
struct OutputVolume: Equatable, Sendable {
    var level: Float
    var output: [String]
}

/// An actor because activating a session blocks its thread, sometimes for
/// longer than a frame.
actor SystemAudioSession: AudioSessionHolding {
    private var isHeld = false

    func take(_ session: SoundDesk.Session) async -> Bool {
        let shared = AVAudioSession.sharedInstance()
        do {
            switch session {
            case .none:
                return true
            case .ambient:
                try shared.setCategory(.ambient, mode: .default)
            case .overOthers:
                // The other app is turned down when a session begins, not when
                // one that is running changes its mind.
                if isHeld { try? shared.setActive(false) }
                try shared.setCategory(.playback, mode: .default, options: .duckOthers)
            case .playback:
                try shared.setCategory(.playback, mode: .default)
            }
            try shared.setActive(true)
            isHeld = true
            return true
        } catch {
            isHeld = false
            return false
        }
    }

    func release() async {
        let shared = AVAudioSession.sharedInstance()
        try? shared.setActive(false, options: .notifyOthersOnDeactivation)
        isHeld = false
        await prepareForSilentPlayback()
    }

    func wasTakenAway() async { isHeld = false }

    func isAnotherAppPlaying() async -> Bool {
        AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
    }

    func volume() async -> OutputVolume {
        let shared = AVAudioSession.sharedInstance()
        return OutputVolume(
            level: shared.outputVolume, output: shared.currentRoute.outputs.map(\.uid)
        )
    }

    /// The category an app starts in stops other apps' audio as soon as a
    /// player opens a file with a soundtrack, silent or not. This one does not.
    /// Naming it activates nothing. A session in use is left alone: a clip on
    /// the next page must not hand the reader's sound back to the side switch.
    func prepareForSilentPlayback() async {
        let shared = AVAudioSession.sharedInstance()
        guard !isHeld, shared.category != .ambient else { return }
        try? shared.setCategory(.ambient, mode: .default)
    }
}

@MainActor
protocol SongPlaying: AnyObject {
    var volume: Float { get set }
    var currentTime: TimeInterval { get }
    @discardableResult func play() -> Bool
    func stop()
}

extension AVAudioPlayer: SongPlaying {}

/// Opens a song away from the main thread, wound to where it was left, silent.
enum SongFile {
    static func open(_ url: URL, at time: TimeInterval) async -> (any SongPlaying)? {
        let opened = await Task.detached(priority: .userInitiated) {
            () -> Opened? in
            guard let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
            player.numberOfLoops = -1
            player.volume = 0
            player.currentTime = time
            player.prepareToPlay()
            return Opened(player: player)
        }.value
        return opened?.player
    }

    /// Handed over once, before anyone has used it.
    private struct Opened: @unchecked Sendable {
        let player: AVAudioPlayer
    }
}

/// Something that shows a clip. Setting the player it already has does nothing.
@MainActor
protocol ClipScreen: AnyObject {
    var clipID: String? { get set }
    var player: AVPlayer? { get set }
}

/// The soundtrack of a silent clip is switched off, not turned down. A player
/// at volume zero still decodes and still counts as this app playing audio, so
/// a muted feed would keep the session it promises to give up. The tracks
/// appear only once an item has loaded, and a looping player swaps its item
/// each time round, so this watches for them.
@MainActor
final class ClipSoundtrack {
    let player: AVPlayer
    private var observation: NSKeyValueObservation?

    init(player: AVPlayer) {
        self.player = player
        player.volume = 0
        observation = player.observe(\.currentItem?.tracks, options: [.initial]) {
            [weak self] _, _ in
            Task { @MainActor in self?.apply() }
        }
    }

    var gain: Float = 0 {
        didSet {
            guard gain != oldValue else { return }
            player.volume = gain
            if (gain > 0) != (oldValue > 0) { apply() }
        }
    }

    private func apply() {
        for track in player.currentItem?.tracks ?? []
        where track.assetTrack?.mediaType == .audio {
            let isWanted = gain > 0
            if track.isEnabled != isWanted { track.isEnabled = isWanted }
        }
    }
}

/// Notification tokens that go when their owner goes.
final class ObservationTokens {
    private var tokens: [NSObjectProtocol] = []

    func add(
        _ name: Notification.Name,
        _ handler: @escaping @MainActor @Sendable (Notification) -> Void
    ) {
        tokens.append(NotificationCenter.default.addObserver(
            forName: name, object: nil, queue: .main
        ) { note in
            nonisolated(unsafe) let note = note
            MainActor.assumeIsolated { handler(note) }
        })
    }

    deinit {
        tokens.forEach(NotificationCenter.default.removeObserver)
    }
}
