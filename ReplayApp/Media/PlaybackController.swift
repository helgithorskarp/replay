@preconcurrency import AVFoundation
import Foundation
import Observation
import ReplayCore

@MainActor
@Observable
final class PlaybackController {
    private(set) var activeVideoAssetID: String?
    private(set) var videoRevision = 0
    private(set) var isMuted = false
    /// Whether the active video's own soundtrack is audible. Videos autoplay
    /// silent under the music — landing on one changes nothing sonically —
    /// and a tap eases the clip's audio in (device feedback: the hard switch
    /// was too much). The choice then survives paging as a session mode.
    private(set) var videoAudioEnabled = false

    private let photoLibrary: PhotoLibraryAdapter
    private var audioPlayers: [AVAudioPlayer?] = [nil, nil]
    private var activeAudioDeck = 0
    private var crossfadeTask: Task<Void, Never>?
    private var videoPlayers: [String: AVPlayer] = [:]
    private var videoTrims: [String: VideoTrim] = [:]
    private var videoEndObserverTokens: [String: NSObjectProtocol] = [:]
    private var videoPreparationTask: Task<Void, Never>?
    private var volumeRampTask: Task<Void, Never>?
    /// When a clip's own audio is on, the music goes fully silent. It first
    /// shipped ducked to 0.18 on the theory that a bed under the clip kept the
    /// feed cohesive; in practice any music under someone talking reads as two
    /// soundtracks fighting (device feedback).
    private let musicDuckVolume: Float = 0
    /// Music rising is the jump-scare direction — coming back from a silenced
    /// clip to a still, the track returning too fast reads as a fright, not a
    /// transition. Falls can be quick; rises must be gentle.
    private let musicRiseDuration: Duration = .milliseconds(1_200)
    private let musicFallDuration: Duration = .milliseconds(400)
    private let videoRampDuration: Duration = .milliseconds(420)

    init(photoLibrary: PhotoLibraryAdapter) {
        self.photoLibrary = photoLibrary
        configureAudioSession()
    }

    func setMuted(_ muted: Bool) {
        isMuted = muted
        volumeRampTask?.cancel()
        if muted {
            // Muting is a demand for silence and lands instantly; only the
            // way back up is eased.
            audioPlayers.compactMap(\.self).forEach { $0.volume = 0 }
            videoPlayers.values.forEach { $0.volume = 0 }
        } else {
            rampVolumes()
        }
    }

    func toggleMuted() {
        setMuted(!isMuted)
    }

    /// Tap-on-video control: smoothly fades the clip's own audio in or out and
    /// counter-fades the music, instead of a hard cut.
    func toggleVideoAudio() {
        setVideoAudio(!videoAudioEnabled)
    }

    func setVideoAudio(_ enabled: Bool) {
        guard videoAudioEnabled != enabled else { return }
        videoAudioEnabled = enabled
        guard !isMuted else { return }
        rampVolumes()
    }

    /// The volume the active video should sit at once ramps settle.
    private var videoTargetVolume: Float {
        (isMuted || !videoAudioEnabled) ? 0 : 1
    }

    /// The volume the music should sit at once ramps settle: full over stills,
    /// ducked under an audible video, restored when the clip is silenced.
    private var musicTargetVolume: Float {
        if isMuted { return 0 }
        guard activeVideoAssetID != nil else { return 1 }
        return videoAudioEnabled ? musicDuckVolume : 1
    }

    private func rampVolumes() {
        volumeRampTask?.cancel()
        let video = activeVideoAssetID.flatMap { videoPlayers[$0] }
        let music = audioPlayers[activeAudioDeck]
        let videoTarget = videoTargetVolume
        let musicTarget = musicTargetVolume
        let videoStart = video?.volume ?? 0
        let musicStart = music?.volume ?? 0
        // The two streams ramp over different lengths in one task: the clip's
        // audio answers the tap promptly while the music, when it is coming
        // back up, takes its time. Each stream tracks its own progress against
        // the shared clock and holds its target once it arrives.
        let musicDuration = musicTarget > musicStart
            ? musicRiseDuration : musicFallDuration
        let total = max(videoRampDuration, musicDuration)
        let tick = Duration.milliseconds(20)
        let steps = max(1, Int(total / tick))
        volumeRampTask = Task {
            for step in 1...steps {
                guard !Task.isCancelled else { return }
                let elapsed = tick * step
                func eased(_ duration: Duration) -> Float {
                    let fraction = min(1, Float(elapsed / duration))
                    // Ease-out keeps the start of the fade audible instead of
                    // spending most of the time near silence.
                    return 1 - (1 - fraction) * (1 - fraction)
                }
                video?.volume = videoStart
                    + (videoTarget - videoStart) * eased(videoRampDuration)
                music?.volume = musicStart
                    + (musicTarget - musicStart) * eased(musicDuration)
                try? await Task.sleep(for: tick)
            }
            video?.volume = videoTarget
            music?.volume = musicTarget
        }
    }

    func transitionMusic(to url: URL?) {
        crossfadeTask?.cancel()
        guard let url else {
            crossfadeTask = Task { [weak self] in await self?.fadeOutAll() }
            return
        }

        crossfadeTask = Task { [weak self] in
            guard let self else { return }
            let nextDeck = 1 - activeAudioDeck
            do {
                let next = try AVAudioPlayer(contentsOf: url)
                next.numberOfLoops = -1
                next.volume = 0
                next.prepareToPlay()
                next.play()
                audioPlayers[nextDeck]?.stop()
                audioPlayers[nextDeck] = next

                let previous = audioPlayers[activeAudioDeck]
                // The outgoing track fades from wherever it actually IS. It
                // used to fade from full — but with a clip's audio on the old
                // track sits at zero, and `1 - fraction` slammed it to near
                // full volume on the first step: a literal jump-scare on every
                // page turn away from an audible video.
                let previousStart = previous?.volume ?? 0
                let steps = 35
                let target = musicTargetVolume
                for step in 1...steps {
                    try Task.checkCancellation()
                    let fraction = Float(step) / Float(steps)
                    // The new track eases IN slowly (quadratic ease-in: quiet
                    // start, late arrival) while the old one gets out of the
                    // way early. A 250ms linear swap read as the music
                    // "jumping at" the listener.
                    next.volume = target * fraction * fraction
                    previous?.volume = isMuted
                        ? 0
                        : previousStart * (1 - fraction) * (1 - fraction)
                    try await Task.sleep(for: .milliseconds(700 / steps))
                }
                next.volume = target
                previous?.stop()
                audioPlayers[activeAudioDeck] = nil
                activeAudioDeck = nextDeck
            } catch {
                nextAudioDeckCleanup()
            }
        }
    }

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
    /// silences the music the moment clip audio is on — ramps that invisible
    /// clip's own soundtrack up on a tap meant for the page in front of the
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
        let doomed = videoPlayers.keys.filter(posterOnlyVideoIDs.contains)
        for id in doomed {
            removeVideoPlayer(for: id)
        }
        if !doomed.isEmpty {
            // A page already showing one of these has to drop the layer it is
            // holding; `FeedMedia` re-reads the revision.
            videoRevision &+= 1
        }
        guard let active = activeVideoAssetID,
              posterOnlyVideoIDs.contains(active)
        else { return }
        activeVideoAssetID = nil
        // The music was ducked under a clip that turns out never to play.
        rampVolumes()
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
        for player in videoPlayers.values {
            player.pause()
            player.volume = 0
        }
        activeVideoAssetID = nil
        // The music was ducked under a clip that is no longer on screen; this
        // eases it back up over `musicRiseDuration` rather than snapping.
        rampVolumes()
    }

    /// Only current and next are retained. Old AVPlayers are paused and dropped
    /// so fast paging cannot accumulate decoders.
    func prepareVideos(
        currentAssetID: String?,
        nextAssetID: String?,
        trims: [String: VideoTrim] = [:]
    ) {
        videoPreparationTask?.cancel()
        // THE GATE. A clip the drawn page plan put in a cell is a poster and a
        // badge, so it is neither promoted nor prepared — no player is made for
        // a layer that will never exist. With no cell-bound clips in the feed
        // this is the identity and every post behaves exactly as it did.
        let promoted = currentAssetID.flatMap { isPosterOnly($0) ? nil : $0 }
        let prefetched = nextAssetID.flatMap { isPosterOnly($0) ? nil : $0 }
        let desired = Set([promoted, prefetched].compactMap(\.self))
        let staleIDs = videoPlayers.keys.filter {
            !desired.contains($0) || videoTrims[$0] != trims[$0]
        }
        for id in staleIDs {
            removeVideoPlayer(for: id)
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

        activeVideoAssetID = promoted
        videoPreparationTask = Task { [weak self] in
            guard let self else { return }
            for id in [promoted, prefetched].compactMap(\.self) {
                if Task.isCancelled { return }
                // Re-checked inside the loop: a declaration can land while this
                // task is awaiting PhotoKit, and the demotion above cannot
                // remove a player that does not exist yet.
                if isPosterOnly(id) { continue }
                guard videoPlayers[id] == nil,
                      let asset = await photoLibrary.localAVAsset(assetID: id)
                else { continue }
                // CANCELLATION IS COOPERATIVE, AND THIS TASK AWAITS TWICE.
                //
                // `prepareVideos` cancels the previous preparation on the way
                // in, but a task already suspended inside PhotoKit does not
                // stop there — it resumes, builds a player, and installs it
                // over whatever the run that replaced it installed. Two page
                // turns in quick succession is all it takes, and it is a real
                // leak rather than a wasted allocation: the overwritten player
                // keeps decoding and its end-of-item observer keeps firing
                // `play()` at a clip nothing is drawing, for the life of the
                // process. Checked after every await, and again before the
                // install below.
                if Task.isCancelled { return }
                let item = AVPlayerItem(asset: asset)
                // Feed playback runs the whole clip — the user recorded
                // it; cutting it to a highlight window made clips feel
                // shorter than memory. The trim survives only as the
                // export window, where a tight cut belongs.
                let trim = trims[id]
                let startTime = CMTime.zero
                let player = AVPlayer(playerItem: item)
                // Every player starts silent; only the promotion below
                // ramps the active one up. A prepared next-page clip must
                // never be audible before its page is on screen.
                player.volume = 0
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
                if videoPlayers[id] != nil {
                    removeVideoPlayer(for: id)
                }
                videoPlayers[id] = player
                videoTrims[id] = trim
                videoRevision &+= 1
                let token = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime,
                    object: item,
                    queue: .main
                ) { [weak player] _ in
                    Task { @MainActor in
                        await player?.seek(
                            to: startTime,
                            toleranceBefore: .zero,
                            toleranceAfter: .zero
                        )
                        player?.play()
                    }
                }
                videoEndObserverTokens[id] = token
            }
            for (id, player) in videoPlayers where id != promoted {
                player.pause()
                player.volume = 0
            }
            if let promoted {
                videoPlayers[promoted]?.play()
            }
            // The active clip's sound eases in while the music ducks under
            // it — and the reverse on returning to stills — as one motion.
            rampVolumes()
        }
    }

    func player(for assetID: String) -> AVPlayer? {
        videoPlayers[assetID]
    }

    func pause() {
        audioPlayers.compactMap(\.self).forEach { $0.pause() }
        videoPlayers.values.forEach { $0.pause() }
    }

    func resume() {
        audioPlayers[activeAudioDeck]?.play()
        if let activeVideoAssetID {
            videoPlayers[activeVideoAssetID]?.play()
        }
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            // `.playback` intentionally ignores the hardware silent switch;
            // Replay provides an explicit persistent mute control.
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            #if DEBUG
            print("Replay audio session configuration failed: \(error)")
            #endif
        }
    }

    private func fadeOutAll() async {
        // Scale each deck down from where it currently sits. Setting absolute
        // `fraction` volumes had the transitionMusic bug in miniature: a deck
        // resting at zero briefly came back up before dying.
        let decks = audioPlayers.compactMap(\.self)
        let starts = decks.map(\.volume)
        let steps = 20
        for step in 1...steps {
            guard !Task.isCancelled else { return }
            let fraction = 1 - Float(step) / Float(steps)
            for (deck, start) in zip(decks, starts) {
                deck.volume = isMuted ? 0 : start * fraction
            }
            try? await Task.sleep(for: .milliseconds(500 / steps))
        }
        decks.forEach { $0.stop() }
        audioPlayers = [nil, nil]
    }

    private func nextAudioDeckCleanup() {
        let nextDeck = 1 - activeAudioDeck
        audioPlayers[nextDeck]?.stop()
        audioPlayers[nextDeck] = nil
        // Cancellation during a rapid page reversal may have partially faded
        // the still-active deck. Restore it so repeated flings cannot ratchet
        // music volume downward.
        audioPlayers[activeAudioDeck]?.volume = musicTargetVolume
    }

    private func removeVideoPlayer(for id: String) {
        videoPlayers[id]?.pause()
        videoPlayers.removeValue(forKey: id)
        videoTrims.removeValue(forKey: id)
        if let token = videoEndObserverTokens.removeValue(forKey: id) {
            NotificationCenter.default.removeObserver(token)
        }
    }
}
