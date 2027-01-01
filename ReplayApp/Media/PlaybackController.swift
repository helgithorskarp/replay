@preconcurrency import AVFoundation
import Foundation
import Observation
import ReplayCore
import UIKit

/// Every player in the app, and the one task that sets how loud they are.
///
/// What should be audible is decided by `SoundDesk`, which is pure. This class
/// tells it what happened, moves it forward while anything is changing, and
/// copies its answer onto the players and the audio session. Nothing else in
/// the app writes a volume or touches the session.
@MainActor
@Observable
final class PlaybackController {
    /// The clip on the page in front of the reader.
    private(set) var activeVideoAssetID: String?

    /// The reader's lasting choice, as stored. Listening to one clip leaves it.
    private(set) var isMuted = false
    /// What the header's speaker shows: also off while another app plays,
    /// during a call, and after headphones were pulled out.
    private(set) var isSpeakerOff = false
    /// The clip on screen is audible, not merely asked to be.
    private(set) var isClipHeard = false
    private(set) var clipHasSound = false
    /// The clip on screen stands still until it is tapped.
    private(set) var isClipWaiting = false
    /// The song that is playing, for the feed to name.
    private(set) var songHeard: URL?

    /// Told whenever `isMuted` changes, whatever changed it, so the choice can
    /// be stored.
    @ObservationIgnored var muteDidChange: ((Bool) -> Void)?

    @ObservationIgnored private var desk = SoundDesk()
    @ObservationIgnored private var mixer: Task<Void, Never>?
    @ObservationIgnored private let session: any AudioSessionHolding
    @ObservationIgnored private let openSong: SongOpener
    @ObservationIgnored private let outputs: OutputReader
    @ObservationIgnored private let observers = ObservationTokens()
    @ObservationIgnored private var leftAt: ContinuousClock.Instant?
    @ObservationIgnored private var visit = 0
    /// The sound went to one person when the app was left. The system need not tell an
    /// app that sleeps when that has ended.
    @ObservationIgnored private var leftWithHeadphones = false
    /// Seconds, the last time the app was left.
    @ObservationIgnored private var lastBreak: Float = 0
    /// Tests let an hour pass.
    @ObservationIgnored var now: () -> ContinuousClock.Instant = { .now }
    @ObservationIgnored private var volumeWatch: NSKeyValueObservation?
    /// Where the volume stood last, while the session was this app's.
    @ObservationIgnored private var volume: OutputVolume?

    @ObservationIgnored private var songs: [URL: any SongPlaying] = [:]
    @ObservationIgnored private var songsOpening: Set<URL> = []
    /// Where the song of this page was when it had to stop: for a clip, a call, the
    /// speaker. It goes on from there.
    @ObservationIgnored private var songPositions: [URL: TimeInterval] = [:]

    @ObservationIgnored private let photoLibrary: PhotoLibraryAdapter
    /// The system has taken a session that was loud. Until its category is a quiet one
    /// again, a clip that starts would stop whatever took it.
    @ObservationIgnored private var isPuttingSessionDown = false
    @ObservationIgnored private var clips: [String: ClipSoundtrack] = [:] {
        didSet {
            for case let screen as any ClipScreen in screens.allObjects { refresh(screen) }
        }
    }
    /// The layers in the feed that show a clip. They are handed their player from
    /// here and not by a redraw: a page off screen can miss one, and would come
    /// back showing a discarded player's last frame under the new player's sound.
    @ObservationIgnored private let screens = NSHashTable<AnyObject>.weakObjects()
    /// The clips the current page asked for. Any other goes once it is silent.
    @ObservationIgnored private var keptClipIDs: Set<String> = []
    @ObservationIgnored private var videoEndObserverTokens: [String: NSObjectProtocol] = [:]
    @ObservationIgnored private var videoPreparationTask: Task<Void, Never>?

    /// The song the page in front should play as things are now. Asked again when one
    /// would not open and when the reader's own songs are others.
    @ObservationIgnored var songOfThePage: (() -> URL?)?
    /// The post that asked for a song last, and what it was given.
    @ObservationIgnored var songAskedFor: (post: String, song: FeedSong)?
    /// Which page plays what. The app asks it, and the player says which page is in front.
    @ObservationIgnored var ledger = SongLedger()

    typealias SongOpener = @MainActor (URL, TimeInterval) async -> (any SongPlaying)?
    typealias OutputReader = @MainActor () -> [AVAudioSession.Port]

    init(
        photoLibrary: PhotoLibraryAdapter,
        session: any AudioSessionHolding = SystemAudioSession(),
        openSong: @escaping SongOpener = { await SongFile.open($0, at: $1) },
        outputs: @escaping OutputReader = {
            AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
        }
    ) {
        self.photoLibrary = photoLibrary
        self.session = session
        self.openSong = openSong
        self.outputs = outputs
        // Away until `enter`: the system can launch the app unseen.
        desk.leave()
        desk.clipsStartByThemselves = UIAccessibility.isVideoAutoplayEnabled
        listenToTheSystem()
    }

    // MARK: - The reader

    /// The choice stored by the last visit. Not a tap, so not a reason to be
    /// heard over the side switch.
    func restore(isMuted: Bool) {
        change { $0.restore(isMuted: isMuted) }
    }

    func setMuted(_ muted: Bool) {
        leftWithHeadphones = false
        change { muted ? $0.mute() : $0.turnOn() }
    }

    func toggleSpeaker() {
        setMuted(!desk.isSpeakerOff)
    }

    /// A tap on the clip itself.
    func toggleClipSound() {
        leftWithHeadphones = false
        change { $0.tapClip() }
    }

    /// The earth in front of a clip stops it. It goes on when the page opens again.
    func coverClip(_ isCovered: Bool) {
        change { $0.coverClip(isCovered) }
    }

    /// The loved posts are open over the feed, or closed again.
    func lovedIsOpen(_ isOpen: Bool) {
        change { $0.lovedIsOpen = isOpen }
    }

    // MARK: - The page

    /// The song the page on screen asked for, whether or not it can be heard now.
    var songWanted: URL? { desk.wantedSong }

    /// The page has turned. Its song starts once the page has rested, and from its
    /// beginning, also when it was heard before: that is the part people know.
    func transitionMusic(to url: URL?) {
        if url != desk.wantedSong { songPositions.removeAll() }
        let page = songAskedFor?.song.url == url ? songAskedFor : nil
        ledger.turn(to: page?.post, playing: page?.song.id)
        change { $0.showSong(url) }
    }

    /// Songs whose file would not open. Each is tried again when the app has come back.
    var unplayableSongs: Set<URL> { desk.unplayableSongs }

    /// The reader's own songs are others now. The page in front may be left with its song.
    func songsHaveChanged(new: [URL], asksAgain: Bool = true) {
        new.forEach { songPositions[$0] = nil }
        change { desk in new.forEach { desk.songIsThereAgain($0) } }
        if asksAgain { askForTheSongAgain() }
    }

    /// A file may be back. Until it opens nobody is offered its song.
    private func tryBrokenSongsAgain() async {
        for url in desk.unplayableSongs.sorted(by: { $0.path < $1.path }) {
            guard await openSong(url, 0) != nil else { continue }
            change {
                $0.songIsThereAgain(url)
                $0.songOpenedTooLate()
            }
            askForTheSongAgain()
        }
    }

    private func askForTheSongAgain() {
        guard let wanted = desk.wantedSong, let song = songOfThePage?(), song != wanted
        else { return }
        transitionMusic(to: song)
    }

    /// Everything stops and nothing is waiting to start.
    func stop() {
        videoPreparationTask?.cancel()
        songPositions.removeAll()
        songOfThePage = nil
        songAskedFor = nil
        ledger = SongLedger()
        activeVideoAssetID = nil
        keptClipIDs = []
        change { $0.clear() }
    }

    // MARK: - The app coming and going

    /// Control Centre, a banner, the app switcher: a short fade, then pause.
    func glance() {
        // A return still being worked out is not one after all.
        visit += 1
        change { $0.glance() }
    }

    func leave() {
        visit += 1
        if leftAt == nil {
            leftAt = now()
            leftWithHeadphones = !outputs().isEmpty && !isOnTheLoudspeaker
        }
        change { $0.leave() }
    }

    func enter() {
        visit += 1
        guard let leftAt else {
            change { $0.enter(awayFor: 0, anotherAppIsPlaying: false) }
            return
        }
        // Asked before anything starts: coming back to Replay must not stop
        // what the reader put on while they were away.
        let current = visit
        Task {
            let busy = await session.isAnotherAppPlaying()
            guard current == visit else { return }
            self.leftAt = nil
            lastBreak = Float(leftAt.duration(to: now()) / .seconds(1))
            change { $0.enter(awayFor: lastBreak, anotherAppIsPlaying: busy) }
            await tryBrokenSongsAgain()
        }
    }

    private var isOnTheLoudspeaker: Bool {
        outputs().contains { $0 == .builtInSpeaker || $0 == .builtInReceiver }
    }

    private func listenToTheSystem() {
        observers.add(AVAudioSession.interruptionNotification) { [weak self] note in
            self?.interruption(note.userInfo)
        }
        observers.add(AVAudioSession.routeChangeNotification) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            else { return }
            self?.change { $0.headphonesRemoved() }
        }
        observers.add(AVAudioSession.silenceSecondaryAudioHintNotification) { [weak self] note in
            let hint = note.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt
            let begins = hint
                == AVAudioSession.SilenceSecondaryAudioHintType.begin.rawValue
            self?.change { $0.anotherApp(isPlaying: begins) }
        }
        observers.add(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in
            self?.startAfresh()
        }
        observers.add(UIAccessibility.videoAutoplayStatusDidChangeNotification) {
            [weak self] _ in
            self?.change {
                $0.clipsStartByThemselves = UIAccessibility.isVideoAutoplayEnabled
            }
        }
        observers.add(AVPlayerItem.didPlayToEndTimeNotification) { [weak self] note in
            // Shown once in full. From here on the screen may sleep, as on a photograph.
            guard let item = note.object as? AVPlayerItem else { return }
            self?.clips.values.first { $0.player.currentItem === item }?
                .player.preventsDisplaySleepDuringVideoPlayback = false
        }
        volumeWatch = AVAudioSession.sharedInstance().observe(\.outputVolume) { [weak self] _, _ in
            Task { @MainActor in await self?.volumeChanged() }
        }
    }

    /// Every output has a volume of its own, so only a higher one on the same output
    /// was turned up, and only while a session is held does the system tell the truth.
    func volumeChanged() async {
        let now = await session.volume()
        guard desk.held != .none else { return }
        let before = volume
        volume = now
        guard let before, now.output == before.output, now.level > before.level else { return }
        change { $0.volumeWentUp() }
    }

    private func interruption(_ info: [AnyHashable: Any]?) {
        switch info?[AVAudioSessionInterruptionTypeKey] as? UInt {
        case AVAudioSession.InterruptionType.began.rawValue:
            let reason = info?[AVAudioSessionInterruptionReasonKey] as? UInt
            // Reported as an interruption that never ends.
            if reason == AVAudioSession.InterruptionReason.routeDisconnected.rawValue {
                change { $0.headphonesRemoved() }
            } else {
                isPuttingSessionDown = true
                change { $0.interrupt() }
                Task {
                    await session.wasTakenAway()
                    await session.prepareForSilentPlayback()
                    isPuttingSessionDown = false
                    apply()
                }
            }
        case AVAudioSession.InterruptionType.ended.rawValue:
            let options = AVAudioSession.InterruptionOptions(
                rawValue: info?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            )
            change { $0.interruptionEnded(mayResume: options.contains(.shouldResume)) }
        default:
            break
        }
    }

    /// The system's audio process restarted. Every player made before that is
    /// dead, and so is the session.
    private func startAfresh() {
        let current = activeVideoAssetID
        let next = keptClipIDs.first { $0 != current }
        songs.removeAll()
        Task { await session.wasTakenAway() }
        change {
            $0.interrupt()
            $0.interruptionEnded(mayResume: true)
        }
        for id in clips.keys { removeClip(id) }
        prepareVideos(currentAssetID: current, nextAssetID: next)
    }

    // MARK: - The one mixer

    private func change(_ edit: (inout SoundDesk) -> Void) {
        edit(&desk)
        apply()
        guard mixer == nil, !desk.isSettled else { return }
        mixer = Task { [weak self] in await self?.mix() }
    }

    /// Runs while something is changing and ends when nothing is.
    private func mix() async {
        var last = ContinuousClock.now
        while !Task.isCancelled {
            if let step = desk.sessionStep {
                await perform(step)
                apply()
                last = .now
                continue
            }
            let now = ContinuousClock.now
            // A stalled main thread must not turn a fade into a step.
            desk.advance(Float(min(0.1, last.duration(to: now) / .seconds(1))))
            last = now
            apply()
            if desk.isSettled { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        mixer = nil
    }

    private func perform(_ step: SoundDesk.SessionStep) async {
        switch step {
        case .release:
            await session.release()
            desk.sessionBecame(.none)
        case .take(let wanted):
            // Nobody says so to an app that holds no session.
            desk.anotherApp(isPlaying: await session.isAnotherAppPlaying())
            guard desk.sessionStep == step else { return }
            if await session.take(wanted) {
                volume = await session.volume()
                // Only who holds a session knows where the sound goes. None has come yet.
                if leftAt == nil {
                    if leftWithHeadphones, isOnTheLoudspeaker {
                        desk.headphonesRemoved(whileAwayFor: lastBreak)
                    }
                    leftWithHeadphones = false
                }
                desk.sessionBecame(wanted)
            } else {
                desk.sessionWasRefused()
            }
        }
    }

    /// Copies the desk onto the world. Safe to call at any time.
    private func apply() {
        applySongs()
        applyClips()
        // Assigned only on a change: these redraw the feed, and this runs
        // fifty times a second during a fade.
        if isMuted != desk.staysMuted {
            isMuted = desk.staysMuted
            muteDidChange?(isMuted)
        }
        if isSpeakerOff != desk.isSpeakerOff { isSpeakerOff = desk.isSpeakerOff }
        if isClipHeard != desk.isClipHeard { isClipHeard = desk.isClipHeard }
        if clipHasSound != desk.clipHasSound { clipHasSound = desk.clipHasSound }
        if isClipWaiting != desk.isClipWaiting { isClipWaiting = desk.isClipWaiting }
        if songHeard != desk.songHeard { songHeard = desk.songHeard }
    }

    private func hasVoice(_ source: SoundDesk.Source) -> Bool {
        desk.voices.contains { $0.source == source }
    }

    private func applySongs() {
        for (url, song) in songs {
            if hasVoice(.song(url)) {
                song.volume = desk.gain(of: .song(url)) * SongLoudness.gain(of: url, in: song)
            } else {
                song.volume = 0
                if url == desk.wantedSong { songPositions[url] = song.currentTime }
                song.stop()
                songs.removeValue(forKey: url)
            }
        }
        for voice in desk.voices where !voice.isReady {
            if case .song(let url) = voice.source { open(url) }
        }
    }

    private func open(_ url: URL) {
        guard songs[url] == nil, songsOpening.insert(url).inserted else { return }
        Task {
            let start = songPositions[url] ?? 0
            let song = await openSong(url, start)
            songsOpening.remove(url)
            // The page may have turned again, or the reader muted, meanwhile.
            guard hasVoice(.song(url)) else {
                change { $0.songOpenedTooLate() }
                return
            }
            guard let song else {
                change { $0.songCannotPlay(url) }
                if url == desk.wantedSong { askForTheSongAgain() }
                return
            }
            guard song.play() else {
                change { $0.songWasRefused() }
                return
            }
            songs[url] = song
            change { $0.songIsReady(url, fromItsStart: start == 0) }
        }
    }

    private func applyClips() {
        for (id, clip) in clips {
            clip.gain = desk.gain(of: .clip(id))
            if desk.shouldMove(id) {
                if clip.player.timeControlStatus == .paused, !isPuttingSessionDown {
                    clip.player.play()
                }
            } else {
                if clip.player.timeControlStatus != .paused { clip.player.pause() }
                if !keptClipIDs.contains(id) {
                    removeClip(id)
                }
            }
        }
    }

    // MARK: - The clip on screen

    #if DEBUG
    /// A clip that a test made, where one from the photo library would be.
    func putClipForTesting(_ player: AVPlayer, id: String) async {
        await session.prepareForSilentPlayback()
        keptClipIDs = [id]
        clips[id] = ClipSoundtrack(player: player)
        change { $0.clipLoaded(id, hasSound: true) }
        showClip(id)
    }

    func dropClipForTesting(_ id: String) { removeClip(id) }
    #endif

    private func showClip(_ id: String?) {
        if let id, id != activeVideoAssetID {
            clips[id]?.player.preventsDisplaySleepDuringVideoPlayback = true
        }
        activeVideoAssetID = id
        change { $0.showClip(id) }
    }

    // MARK: - The feed's clips

    /// Something that is not a post is in front: a card at the end, or Loved.
    ///
    /// Only the clip stops. The music plays the feed out like credits, and the
    /// players are kept, because the reader is one swipe from the post they
    /// left and `prepareVideos` shows the same clip again when they are back.
    func suspendVideoPlayback() {
        guard activeVideoAssetID != nil else { return }
        showClip(nil)
    }

    /// Only current and next are retained. Old AVPlayers are paused and dropped
    /// so fast paging cannot accumulate decoders.
    func prepareVideos(
        currentAssetID: String?,
        nextAssetID: String?
    ) {
        videoPreparationTask?.cancel()
        let desired = Set([currentAssetID, nextAssetID].compactMap(\.self))
        keptClipIDs = desired
        // A clip that is still audible is given its short fade first; the
        // mixer lets it go when the fade is done.
        let staleIDs = clips.keys.filter {
            !desired.contains($0) && !hasVoice(.clip($0))
        }
        for id in staleIDs {
            removeClip(id)
        }

        showClip(currentAssetID)
        guard !desired.isEmpty else { return }
        videoPreparationTask = Task { [weak self] in
            guard let self else { return }
            await session.prepareForSilentPlayback()
            let wanted = [currentAssetID, nextAssetID].compactMap(\.self)
            // A clip that is only in iCloud is its poster until the film has come, and
            // that comes over Wi-Fi only.
            let isOnWiFi = DeferredFetchGate.shared.lastKnownReading.hasUnmeteredNetwork
            let asked = wanted.map { ($0, false) } + (isOnWiFi ? wanted.map { ($0, true) } : [])
            for (id, fetches) in asked {
                if Task.isCancelled { return }
                guard clips[id] == nil else { continue }
                guard let asset = await photoLibrary.localAVAsset(
                    assetID: id, allowNetwork: fetches
                ) else {
                    // Only its poster is on this phone, and a poster is silent.
                    if Task.isCancelled { return }
                    change { $0.clipLoaded(id, hasSound: false) }
                    continue
                }
                // Cancellation is cooperative and this task awaits twice. A task suspended in
                // PhotoKit would otherwise resume and install its player over the newer one,
                // leaving a decoder and its loop observer running unseen. Checked after every
                // await, and again before the install below.
                if Task.isCancelled { return }
                let soundtracks = try? await asset.loadTracks(withMediaType: .audio)
                if Task.isCancelled { return }
                let item = AVPlayerItem(asset: asset)
                // The whole clip, as it was recorded.
                let startTime = CMTime.zero
                let player = AVPlayer(playerItem: item)
                // Silent from the start, and only the mixer changes that. A
                // prepared next-page clip must never be audible before its
                // page is on screen.
                let clip = ClipSoundtrack(player: player)
                player.actionAtItemEnd = .none
                // A clip is part of its page. Where the sound goes to a television, the
                // picture must not leave the page for it.
                player.allowsExternalPlayback = false
                await player.seek(
                    to: startTime,
                    toleranceBefore: .zero,
                    toleranceAfter: .zero
                )
                if Task.isCancelled {
                    // Never installed, so nothing else can stop it.
                    player.pause()
                    return
                }
                // A player already at this id is torn down, not overwritten: the observer
                // token is held separately and would be orphaned, looping a discarded player.
                if clips[id] != nil {
                    removeClip(id)
                }
                clips[id] = clip
                let token = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime,
                    object: item,
                    queue: .main
                ) { [weak player] _ in
                    // Nothing pauses it at the end, so the seek is the loop.
                    // It does not call `play`: the clip may have been paused
                    // while the seek was under way.
                    Task { @MainActor in
                        await player?.seek(
                            to: startTime,
                            toleranceBefore: .zero,
                            toleranceAfter: .zero
                        )
                    }
                }
                videoEndObserverTokens[id] = token
                // Plays it if it is the one on screen.
                change { $0.clipLoaded(id, hasSound: soundtracks?.isEmpty == false) }
            }
        }
    }

    func player(for assetID: String) -> AVPlayer? {
        clips[assetID]?.player
    }

    /// From now on this layer shows whatever player the clip has.
    func show(_ assetID: String, on screen: any ClipScreen) {
        screen.clipID = assetID
        screens.add(screen)
        refresh(screen)
    }

    private func refresh(_ screen: any ClipScreen) {
        screen.player = screen.clipID.flatMap { clips[$0]?.player }
    }

    private func removeClip(_ id: String) {
        clips.removeValue(forKey: id)?.player.pause()
        desk.clipUnloaded(id)
        if let token = videoEndObserverTokens.removeValue(forKey: id) {
            NotificationCenter.default.removeObserver(token)
        }
    }
}
