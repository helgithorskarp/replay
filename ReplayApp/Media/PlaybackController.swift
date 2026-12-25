@preconcurrency import AVFoundation
import Foundation
import Observation
import ReplayCore

/// Every player in the app, and the one task that sets how loud they are.
///
/// What should be audible is decided by `SoundDesk`, which is pure. This class
/// tells it what happened, moves it forward while anything is changing, and
/// copies its answer onto the players and the audio session. Nothing else in
/// the app writes a volume or touches the session.
@MainActor
@Observable
final class PlaybackController {
    private(set) var videoRevision = 0
    /// The clip on the page in front of the reader.
    private(set) var activeVideoAssetID: String?

    /// The reader's lasting choice, as stored.
    private(set) var isMuted = false
    /// What the header's speaker shows: also off while another app plays,
    /// during a call, and after headphones were pulled out.
    private(set) var isSpeakerOff = false
    /// The clip on screen is audible, not merely asked to be.
    private(set) var isClipHeard = false
    private(set) var clipHasSound = false
    private(set) var areSamplesHeard = false

    /// Told whenever `isMuted` changes, whatever changed it, so the choice can
    /// be stored.
    @ObservationIgnored var muteDidChange: ((Bool) -> Void)?

    @ObservationIgnored private var desk = SoundDesk()
    @ObservationIgnored private var mixer: Task<Void, Never>?
    @ObservationIgnored private let session: any AudioSessionHolding
    @ObservationIgnored private let openSong: SongOpener
    @ObservationIgnored private let observers = ObservationTokens()
    @ObservationIgnored private var leftAt: ContinuousClock.Instant?
    @ObservationIgnored private var visit = 0

    @ObservationIgnored private var songs: [URL: any SongPlaying] = [:]
    @ObservationIgnored private var songsOpening: Set<URL> = []
    /// Where each song was when it left, so going back picks it up there.
    @ObservationIgnored private var songPositions: [URL: TimeInterval] = [:]

    @ObservationIgnored private let photoLibrary: PhotoLibraryAdapter
    @ObservationIgnored private var clips: [String: ClipSoundtrack] = [:]
    /// The clips the current page asked for. Any other goes once it is silent.
    @ObservationIgnored private var keptClipIDs: Set<String> = []
    @ObservationIgnored private var videoEndObserverTokens: [String: NSObjectProtocol] = [:]
    /// Clips that belong to the intro rather than to the photo library. Its
    /// view makes the players; what is heard of them is still decided here.
    @ObservationIgnored private var samples: Set<String> = []
    @ObservationIgnored private var videoPreparationTask: Task<Void, Never>?

    typealias SongOpener = @MainActor (URL, TimeInterval) async -> (any SongPlaying)?

    init(
        photoLibrary: PhotoLibraryAdapter,
        session: any AudioSessionHolding = SystemAudioSession(),
        openSong: @escaping SongOpener = { await SongFile.open($0, at: $1) }
    ) {
        self.photoLibrary = photoLibrary
        self.session = session
        self.openSong = openSong
        // Away until `enter`: the system can launch the app unseen.
        desk.leave()
        listenToTheSystem()
    }

    // MARK: - The reader

    /// The choice stored by the last visit. Not a tap, so not a reason to be
    /// heard over the side switch.
    func restore(isMuted: Bool) {
        change { $0.restore(isMuted: isMuted) }
    }

    func setMuted(_ muted: Bool) {
        change { muted ? $0.mute() : $0.turnOn() }
    }

    func toggleSpeaker() {
        setMuted(!desk.isSpeakerOff)
    }

    /// A tap on the clip itself.
    func toggleClipSound() {
        change { $0.tapClip() }
    }

    /// A finger resting on the clip stops it; lifting the finger lets it go on.
    func holdClip(_ isHeld: Bool) {
        change { $0.holdClip(isHeld) }
    }

    /// The intro's speaker and its clips are one switch.
    func toggleSampleSound() {
        change { $0.toggleSamples() }
    }

    // MARK: - The page

    /// The page has turned. Its song starts once the page has rested.
    func transitionMusic(to url: URL?) {
        change { $0.showSong(url) }
    }

    /// Everything stops and nothing is waiting to start.
    func stop() {
        videoPreparationTask?.cancel()
        songPositions.removeAll()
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
        if leftAt == nil { leftAt = .now }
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
            let away = leftAt.duration(to: .now) / .seconds(1)
            change { $0.enter(awayFor: Float(away), anotherAppIsPlaying: busy) }
        }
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
    }

    private func interruption(_ info: [AnyHashable: Any]?) {
        switch info?[AVAudioSessionInterruptionTypeKey] as? UInt {
        case AVAudioSession.InterruptionType.began.rawValue:
            let reason = info?[AVAudioSessionInterruptionReasonKey] as? UInt
            // Reported as an interruption that never ends.
            if reason == AVAudioSession.InterruptionReason.routeDisconnected.rawValue {
                change { $0.headphonesRemoved() }
            } else {
                Task { await session.wasTakenAway() }
                change { $0.interrupt() }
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
        change {
            $0.interrupt()
            $0.interruptionEnded(mayResume: true)
        }
        for id in clips.keys where !samples.contains(id) { removeClip(id) }
        videoRevision &+= 1
        if current.map(samples.contains) != true {
            prepareVideos(currentAssetID: current, nextAssetID: next)
        }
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
            if wanted == .ambient {
                desk.anotherApp(isPlaying: await session.isAnotherAppPlaying())
                guard desk.sessionStep == step else { return }
            }
            if await session.take(wanted) {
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
        if isMuted != desk.isMuted {
            isMuted = desk.isMuted
            muteDidChange?(isMuted)
        }
        if isSpeakerOff != desk.isSpeakerOff { isSpeakerOff = desk.isSpeakerOff }
        if isClipHeard != desk.isClipHeard { isClipHeard = desk.isClipHeard }
        if clipHasSound != desk.clipHasSound { clipHasSound = desk.clipHasSound }
        if areSamplesHeard != desk.areSamplesHeard { areSamplesHeard = desk.areSamplesHeard }
    }

    private func hasVoice(_ source: SoundDesk.Source) -> Bool {
        desk.voices.contains { $0.source == source }
    }

    private func applySongs() {
        for (url, song) in songs {
            if hasVoice(.song(url)) {
                song.volume = desk.gain(of: .song(url))
            } else {
                song.volume = 0
                songPositions[url] = song.currentTime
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
            let song = await openSong(url, songPositions[url] ?? 0)
            songsOpening.remove(url)
            // The page may have turned again, or the reader muted, meanwhile.
            guard hasVoice(.song(url)) else {
                change { $0.songOpenedTooLate() }
                return
            }
            guard let song else {
                change { $0.songCannotPlay(url) }
                return
            }
            guard song.play() else {
                change { $0.songWasRefused() }
                return
            }
            songs[url] = song
            change { $0.songIsReady(url) }
        }
    }

    private func applyClips() {
        for (id, clip) in clips {
            clip.gain = desk.gain(of: .clip(id))
            if desk.shouldMove(id) {
                if clip.player.timeControlStatus == .paused { clip.player.play() }
            } else {
                if clip.player.timeControlStatus != .paused { clip.player.pause() }
                if !keptClipIDs.contains(id), !samples.contains(id) {
                    removeClip(id)
                    videoRevision &+= 1
                }
            }
        }
    }

    // MARK: - The intro's clips

    func addSample(_ player: AVPlayer, id: String, ceiling: Float) async {
        await session.prepareForSilentPlayback()
        guard !Task.isCancelled else { return }
        samples.insert(id)
        clips[id] = ClipSoundtrack(player: player, ceiling: ceiling)
        change { $0.clipLoaded(id, hasSound: true) }
    }

    func removeSample(_ id: String) {
        samples.remove(id)
        if activeVideoAssetID == id { activeVideoAssetID = nil }
        removeClip(id)
        change { if $0.clipID == id { $0.showClip(nil) } }
    }

    func showSample(_ id: String) {
        showClip(id)
    }

    /// The page turned away from this clip, unless another is already showing.
    func hideSample(_ id: String) {
        if activeVideoAssetID == id { showClip(nil) }
    }

    private func showClip(_ id: String?) {
        activeVideoAssetID = id
        change { $0.showClip(id) }
    }

    // MARK: - The feed's clips

    /// THE CLIPS THAT MAY NOT PLAY: videos the drawn page plan put in a CELL of
    /// a multi-cell page, keyed by the post that drew them.
    ///
    /// Promotion is page-blind by construction. The feed picks "the post's
    /// current clip" out of the post's FRAME order and calls `prepareVideos`,
    /// which was safe for exactly as long as a clip could only ever wear a page
    /// of its own. Since `pack.videoSharesBand` a wide clip may be one row of a
    /// band or a stack, and such a cell draws the poster frame with a play
    /// badge and mounts no `AVPlayerLayer` at all. Promoting one anyway runs a
    /// decoder for a picture nobody can see, sets `activeVideoAssetID` — which
    /// silences the music the moment clip audio is on — raises that invisible
    /// clip's own soundtrack on a tap meant for the page in front of the
    /// reader, and re-seeks and re-plays it forever on the loop observer.
    ///
    /// The view is the only thing that knows which cell a frame landed in, so
    /// it declares it, and this is the one gate every promotion passes. BOTH
    /// ORDERS ARE COVERED: a promotion arriving after the declaration is
    /// filtered in `prepareVideos`, and a declaration arriving after the
    /// promotion demotes whatever is already playing.
    private var posterOnlyVideosByPost: [String: Set<String>] = [:]
    /// The union of the above, kept as one set so the gate is a lookup.
    private var posterOnlyVideoIDs: Set<String> = []

    func setPosterOnlyVideos(_ ids: Set<String>, forPost postID: String) {
        guard (posterOnlyVideosByPost[postID] ?? []) != ids else { return }
        if ids.isEmpty {
            posterOnlyVideosByPost.removeValue(forKey: postID)
        } else {
            posterOnlyVideosByPost[postID] = ids
        }
        rebuildPosterOnlyUnion()
        demotePosterOnlyVideos()
    }

    /// A POST THAT HAS LEFT THE FEED TAKES ITS DECLARATION WITH IT.
    ///
    /// Nothing else ever retires an entry. `PostTemplate` declares while it is
    /// on screen and has no way to speak for a post a rerank dropped or a
    /// republish replaced — and because the gate is the UNION over posts, one
    /// un-retired entry keeps refusing a player to that clip for the rest of
    /// the session, even once a live post gives it a page of its own. Silent,
    /// and it would read as "this video just doesn't play any more".
    ///
    /// Pruning is safe in a way clearing on `onDisappear` is not: a post that
    /// is no longer in the queue has no view to draw it and nothing to promote
    /// it, so releasing its clips cannot re-open the window this gate closes.
    func prunePosterOnlyDeclarations(keepingPosts liveIDs: Set<String>) {
        let doomed = posterOnlyVideosByPost.keys.filter { !liveIDs.contains($0) }
        guard !doomed.isEmpty else { return }
        for postID in doomed {
            posterOnlyVideosByPost.removeValue(forKey: postID)
        }
        // No demotion follows: pruning only ever UN-gates, and un-gating alone
        // starts nothing — the next `prepareVideos` decides what plays.
        rebuildPosterOnlyUnion()
    }

    private func rebuildPosterOnlyUnion() {
        posterOnlyVideoIDs = posterOnlyVideosByPost.values
            .reduce(into: Set<String>()) { $0.formUnion($1) }
    }

    /// Whether this clip is drawn as a frozen poster in a cell, and so must
    /// never be prepared, promoted or played.
    func isPosterOnly(_ assetID: String) -> Bool {
        posterOnlyVideoIDs.contains(assetID)
    }

    /// A clip that has just been declared cell-bound stops NOW, and its player
    /// goes with it: nothing will ever draw it, so the decoder is pure cost.
    private func demotePosterOnlyVideos() {
        let doomed = clips.keys.filter(posterOnlyVideoIDs.contains)
        for id in doomed {
            removeClip(id)
        }
        if !doomed.isEmpty {
            // A page already showing one of these has to drop the layer it is
            // holding; `FeedMedia` re-reads the revision.
            videoRevision &+= 1
        }
        guard let active = activeVideoAssetID,
              posterOnlyVideoIDs.contains(active)
        else { return }
        showClip(nil)
    }

    /// THE TAIL CARD IS NOT A POST, AND IT MUST NOT KEEP TALKING.
    ///
    /// "You're all caught up" kept playing the previous post's audio (his 0822
    /// verdict, point 5), and the cause is a deliberate line in the pager: the
    /// fin card leaves `activePostID` where it was, because the MUSIC is meant
    /// to play the feed out like credits. That sentence is right about the
    /// music and wrong about the clip. Nothing else could stop the clip
    /// either: `PostTemplate` acts on becoming ACTIVE and has no handler for
    /// becoming inactive, so a post that stays active while the reader is two
    /// pages past it goes on decoding, looping and — if the reader had tapped
    /// for sound — talking over a black card.
    ///
    /// So the clip is suspended explicitly and the music is left alone. The
    /// players are kept rather than torn down: the reader is one swipe from
    /// the post they just left, and `prepareVideos` will promote the same clip
    /// again when they land back on it.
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
        // THE GATE. A clip the drawn page plan put in a cell is a poster and a
        // badge, so it is neither promoted nor prepared — no player is made for
        // a layer that will never exist. With no cell-bound clips in the feed
        // this is the identity and every post behaves exactly as it did.
        let promoted = currentAssetID.flatMap { isPosterOnly($0) ? nil : $0 }
        let prefetched = nextAssetID.flatMap { isPosterOnly($0) ? nil : $0 }
        let desired = Set([promoted, prefetched].compactMap(\.self))
        keptClipIDs = desired
        // A clip that is still audible is given its short fade first; the
        // mixer lets it go when the fade is done.
        let staleIDs = clips.keys.filter {
            !desired.contains($0) && !samples.contains($0) && !hasVoice(.clip($0))
        }
        for id in staleIDs {
            removeClip(id)
        }
        // THE LAYER IS STILL HOLDING THE PLAYER THIS JUST DISCARDED.
        //
        // `AVPlayerLayer` keeps a strong reference to whatever it was handed,
        // and dropping the dictionary entry tells nobody: the cell goes on
        // drawing a paused player's last decoded frame — a photograph that
        // will never move again, with no poster and no play badge — until
        // something else happens to redraw it. Roughly three cells are alive
        // at once, so this is the page immediately behind the reader, which is
        // the one they swipe back to. `demotePosterOnlyVideos` has bumped the
        // revision for exactly this reason since it was written; the stale
        // sweep, which runs on every single page turn, never did.
        //
        // NOT SCOPED PER ID, and honestly: `FeedMedia` reads one shared
        // revision, and Observation tracks whole stored properties, so a
        // per-asset revision map would invalidate every reader the same way a
        // counter does. Real scoping needs a per-asset observable object per
        // cell, which is a bigger change than tonight's; the bounded cost is a
        // body re-evaluation for the live cells, which reloads no pixels
        // (`AssetImageView` keeps its state) and starts no requests.
        if !staleIDs.isEmpty {
            videoRevision &+= 1
        }

        showClip(promoted)
        guard !desired.isEmpty else { return }
        videoPreparationTask = Task { [weak self] in
            guard let self else { return }
            await session.prepareForSilentPlayback()
            for id in [promoted, prefetched].compactMap(\.self) {
                if Task.isCancelled { return }
                // Re-checked inside the loop: a declaration can land while this
                // task is awaiting PhotoKit, and the demotion above cannot
                // remove a player that does not exist yet.
                if isPosterOnly(id) { continue }
                guard clips[id] == nil else { continue }
                guard let asset = await photoLibrary.localAVAsset(assetID: id) else {
                    // Only its poster is on this phone, and a poster is silent.
                    if Task.isCancelled { return }
                    change { $0.clipLoaded(id, hasSound: false) }
                    continue
                }
                // CANCELLATION IS COOPERATIVE, AND THIS TASK AWAITS TWICE.
                //
                // `prepareVideos` cancels the previous preparation on the way
                // in, but a task already suspended inside PhotoKit does not
                // stop there — it resumes, builds a player, and installs it
                // over whatever the run that replaced it installed. Two page
                // turns in quick succession is all it takes, and it is a real
                // leak rather than a wasted allocation: the overwritten player
                // keeps decoding and its end-of-item observer keeps rewinding a
                // clip nothing is drawing, for the life of the process. Checked after every await, and again before the
                // install below.
                if Task.isCancelled { return }
                let soundtracks = try? await asset.loadTracks(withMediaType: .audio)
                if Task.isCancelled { return }
                let item = AVPlayerItem(asset: asset)
                // Feed playback runs the whole clip — the user recorded
                // it; cutting it to a highlight window made clips feel
                // shorter than memory. The trim survives only as the
                // export window, where a tight cut belongs.
                let startTime = CMTime.zero
                let player = AVPlayer(playerItem: item)
                // Silent from the start, and only the mixer changes that. A
                // prepared next-page clip must never be audible before its
                // page is on screen.
                let clip = ClipSoundtrack(player: player)
                player.actionAtItemEnd = .none
                await player.seek(
                    to: startTime,
                    toleranceBefore: .zero,
                    toleranceAfter: .zero
                )
                // The same argument for the other thing that can land while
                // this task is suspended: a page declaring its clips
                // cell-bound. `demotePosterOnlyVideos` removes the players it
                // can see, and this one did not exist when it looked.
                if Task.isCancelled || isPosterOnly(id) {
                    // Never installed, so nothing else can stop it.
                    player.pause()
                    if Task.isCancelled { return }
                    continue
                }
                // A player already sitting at this id is torn down rather than
                // dropped: the dictionary holds the player, `videoEndObserverTokens`
                // holds its notification token, and overwriting the first
                // orphans the second — an observer with no owner, seeking and
                // playing a discarded decoder for ever.
                if clips[id] != nil {
                    removeClip(id)
                }
                clips[id] = clip
                videoRevision &+= 1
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

    private func removeClip(_ id: String) {
        clips.removeValue(forKey: id)?.player.pause()
        desk.clipUnloaded(id)
        if let token = videoEndObserverTokens.removeValue(forKey: id) {
            NotificationCenter.default.removeObserver(token)
        }
    }
}
