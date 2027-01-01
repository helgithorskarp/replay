import Foundation

/// What should be audible now, and nothing else.
///
/// Every reason to make or stop a sound arrives here as a plain call: a page
/// turned, the speaker tapped, a call, headphones pulled out. It answers with
/// one level per source and the audio session those need. It plays nothing and
/// knows no clock; `PlaybackController` calls `advance` and copies the levels
/// onto the players, so fades and quick page turns are ordinary unit tests
/// (`SoundDeskTests`).
struct SoundDesk {
    /// The audio session, from quietest neighbour to loudest.
    enum Session: Equatable, Sendable {
        /// Nothing held. Whatever else is playing plays on.
        case none
        /// The feed's own music: the side switch silences it.
        case ambient
        /// The reader asked to hear a clip while another app plays: that one is
        /// turned down for as long as the clip can be heard, and comes back.
        case overOthers
        /// The reader asked for sound: heard even on silent.
        case playback
    }

    enum Source: Hashable, Sendable {
        case song(URL)
        case clip(String)
    }

    /// One thing that is audible, or on its way in or out.
    struct Voice: Equatable {
        let source: Source
        /// How far along its fade, 0...1. Loudness is the square of this, so a
        /// rise starts quietly and a fall gets out of the way at once, and a
        /// fade that turns round halfway never jumps.
        var level: Float = 0
        /// A song has to be opened from disk before it can start rising.
        var isReady: Bool
        /// A song on the way into its first notes, which are what people know it by.
        var isOpening = false
    }

    enum Presence {
        case here
        /// Control Centre, a banner, the app switcher.
        case glancing
        /// Really in the background.
        case gone
    }

    enum SessionStep: Equatable {
        case take(Session)
        case release
    }

    /// Seconds.
    enum Timing {
        /// How long a page rests before its music changes.
        static let pageRest: Float = 0.25
        /// A song that goes on where it had to stop, and the first one after the wait.
        static let musicIn: Float = 1.4
        /// A song that starts at its beginning is there at once: a rise and no click.
        static let musicOpens: Float = 0.25
        /// Short, so that it is gone before the next one is up.
        static let musicOut: Float = 0.35
        static let clipIn: Float = 0.4
        static let clipOut: Float = 0.4
        /// A clip the reader has already swiped past, and everything when the
        /// app is covered.
        static let leaving: Float = 0.2
        /// A choice to be loud outlives a call or a look at a message. It does
        /// not outlive the evening: the phone may be in a meeting next time.
        static let loudnessSurvives: Float = 300
        /// After handing the audio back to an app that was interrupted, long enough
        /// for it to start again and say so before our music does.
        static let handover: Float = 1
    }

    /// What the reader last decided, kept together so that a tap on a clip can
    /// be taken back whole.
    private struct Choices {
        var isMuted = false
        /// Sound was turned on by hand, so it is heard over the side switch.
        var isLoud = false
        /// It was the speaker that was tapped: Replay plays instead of the other
        /// app. A tap on a clip asks for that clip only.
        var takesOver = false
        /// Headphones came out. Nothing plays aloud until a tap says so.
        var waitsForTap = false
        /// Another app has played. When it stops, nobody has asked for a song of ours.
        var songsWait = false
    }

    // MARK: State

    private var choices = Choices()
    /// While a tapped clip is on screen: what its tap found, for when it is left.
    private var beforeClipTap: Choices?
    private(set) var wantsClipSound = false
    /// Music began while this clip was heard. The ones after it are silent until a tap.
    private var isLastOfItsTap = false
    /// Sound has come out since launch, so the headphones have been in use.
    private var hasSounded = false
    /// This feed has had a song.
    private var hasHadSong = false
    /// Tapped before it was known to have sound. The answer comes when it loads.
    private var tapWaitsForClip = false

    private var presence = Presence.here
    private var isInterrupted = false
    private(set) var isAnotherAppPlaying = false
    /// What the system last granted, as reported by the controller.
    private(set) var held = Session.none
    /// Another app was playing when the reader asked for sound, and has not been
    /// given the audio back yet.
    private var hasInterrupted = false
    /// Since the speaker was tapped it has been heard. What was playing then is taken over,
    /// and what begins from now on is not.
    private var hasTakenOver = false
    /// It has been given back, and going on again it is not an app that begins.
    private var isGivenBack = false
    private var handoverLeft: Float = 0

    private(set) var clipID: String?
    /// Clips that have loaded, and whether they were recorded with sound. One
    /// without has nothing to turn on and nothing to offer, and one still
    /// loading leaves the music alone until it can be heard.
    private var clipSoundtracks: [String: Bool] = [:]
    /// The clip stands still: the earth is in front of it, or everything was
    /// paused.
    private var isClipCovered = false
    private var isClipPaused = false
    /// It moved without a sound when the headphones came out. The next tap on it is
    /// heard only where the side switch allows it.
    private var isClipTapQuiet = false
    /// Off when the reader has told the iPhone not to play videos unasked.
    var clipsStartByThemselves = true {
        didSet { if clipsStartByThemselves { isClipWaiting = false } }
    }
    /// The clip on screen has not been asked to play yet.
    private(set) var isClipWaiting = false

    /// The loved posts are open over the feed. On their wall nothing plays.
    var lovedIsOpen = false

    private(set) var wantedSong: URL?
    private var playingSong: URL?
    private var restLeft: Float?
    private(set) var unplayableSongs: Set<URL> = []

    private(set) var voices: [Voice] = []

    // MARK: Answers

    var isMuted: Bool { choices.isMuted }

    /// The reader's lasting choice. Listening to one clip does not change it.
    var staysMuted: Bool { beforeClipTap?.isMuted ?? isMuted }

    /// The header's speaker. Off whenever the feed is being kept quiet, by the
    /// reader or by the world, so that one tap always means "let me hear it".
    var isSpeakerOff: Bool {
        isMuted || choices.waitsForTap || isInterrupted
            || (givesWay && !isClipHeard)
    }

    private var givesWay: Bool {
        !choices.takesOver && (isAnotherAppPlaying || choices.songsWait)
    }

    private var mayPlay: Bool {
        presence == .here && !isMuted && !choices.waitsForTap && !isInterrupted
    }

    /// The clip on screen has its sound on and it is reaching the reader.
    var isClipHeard: Bool { mayPlay && isClipSoundOn }

    /// It is heard as soon as anything may be.
    private var isClipSoundOn: Bool {
        wantsClipSound && clipHasSound && !isClipWaiting
    }

    /// A clip that is heard because an earlier one was tapped is heard as that one was,
    /// and leaves the songs around it to the side switch.
    private var isHeardOverTheSwitch: Bool {
        choices.isLoud || (isClipSoundOn && beforeClipTap == nil)
    }

    /// Asked for on this page, or already heard on it. A clip that is on only because an
    /// earlier one was tapped is neither until the session it needs is held.
    private var isClipUnderWay: Bool {
        isClipSoundOn && (beforeClipTap != nil || choices.takesOver || isClipPaused
            || held == .playback || held == .overOthers)
    }

    var clipHasSound: Bool {
        clipID.flatMap { clipSoundtracks[$0] } ?? false
    }

    private var song: URL? {
        playingSong.flatMap { unplayableSongs.contains($0) ? nil : $0 }
    }

    /// The song that is reaching the reader. Not one that is still being opened,
    /// and not one on its way out.
    var songHeard: URL? {
        guard isMusicWanted, let song else { return nil }
        return voices.contains { $0.source == .song(song) && $0.isReady } ? song : nil
    }

    private var isMusicWanted: Bool {
        mayPlay && !isClipHeard && song != nil && !givesWay
    }

    private var isClipStill: Bool { isClipCovered || isClipPaused || isClipWaiting }

    /// A clip on its way out keeps moving until its sound has gone.
    func shouldMove(_ id: String) -> Bool {
        if id == clipID, isClipStill { return false }
        return (id == clipID && presence == .here)
            || voices.contains { $0.source == .clip(id) }
    }

    /// The session today's sound needs.
    ///
    /// While another app is playing the ambient session is still wanted, with
    /// nothing in it: it disturbs nobody, and without one the system does not
    /// say when the other app stops.
    var wantedSession: Session {
        switch presence {
        case .gone: return .none
        case .glancing: return held
        case .here: break
        }
        guard mayPlay, isClipHeard || song != nil else { return keepsWhatItTook ? held : .none }
        if givesWay, isAnotherAppPlaying || !isClipHeard {
            return isClipHeard ? .overOthers : .ambient
        }
        return isHeardOverTheSwitch ? .playback : .ambient
    }

    /// The speaker took the sound from another app. On the silent wall of loved posts it is
    /// not handed back, or every post opened there would stop that app again.
    private var keepsWhatItTook: Bool {
        mayPlay && choices.takesOver && hasInterrupted && held == .playback
            && (lovedIsOpen || restLeft != nil && wantedSong != nil)
    }

    /// Going up is done before a sound starts, going down only once everything
    /// is silent: a session taken away under a playing song is a click.
    var sessionStep: SessionStep? {
        let wanted = wantedSession
        guard wanted != held else { return nil }
        switch (held, wanted) {
        case (.ambient, .playback) where !choices.isLoud:
            // Nobody has asked for the song that is still on its way out.
            return voices.isEmpty ? .take(wanted) : nil
        case (.ambient, .overOthers), (.ambient, .playback), (.overOthers, .playback):
            return .take(wanted)
        default: break
        }
        if held == .none {
            return wanted == .ambient && handoverLeft > 0 ? nil : .take(wanted)
        }
        return voices.isEmpty ? .release : nil
    }

    private func target(_ source: Source) -> Float {
        guard held == wantedSession else { return 0 }
        switch source {
        case .song(let url): return isMusicWanted && url == song ? 1 : 0
        case .clip(let id): return isClipHeard && id == clipID ? 1 : 0
        }
    }

    func gain(of source: Source) -> Float {
        guard let voice = voices.first(where: { $0.source == source }) else { return 0 }
        return voice.level * voice.level
    }

    /// Nothing will change until somebody does something.
    var isSettled: Bool {
        guard restLeft == nil, sessionStep == nil, missingVoice == nil,
              held == wantedSession
        else { return false }
        return voices.allSatisfy {
            let goal = target($0.source)
            return $0.level == goal ? goal > 0 : goal > 0 && !$0.isReady
        }
    }

    /// A source that should be heard and has no voice yet.
    private var missingVoice: Source? {
        guard held == wantedSession else { return nil }
        let wanted: Source?
        if isClipHeard {
            wanted = isClipStill ? nil : clipID.map(Source.clip)
        } else {
            // While the page is still settling, the song it left behind may
            // play on but does not start.
            wanted = isMusicWanted && restLeft == nil ? song.map(Source.song) : nil
        }
        return wanted.flatMap { source in
            voices.contains { $0.source == source } ? nil : source
        }
    }

    // MARK: Time

    mutating func advance(_ seconds: Float) {
        if let left = restLeft {
            restLeft = left > seconds ? left - seconds : nil
            if restLeft == nil { playingSong = wantedSong }
        }
        handoverLeft = max(0, handoverLeft - seconds)
        if let source = missingVoice {
            var isReady = true
            if case .song = source { isReady = false }
            voices.append(Voice(source: source, isReady: isReady))
        }
        for index in voices.indices {
            let voice = voices[index]
            let goal = target(voice.source)
            if goal > voice.level, voice.isReady {
                voices[index].level = min(1, voice.level + seconds / rise(voice))
            } else if goal < voice.level {
                // Turned round on its way out, it goes on and does not open again.
                voices[index].isOpening = false
                voices[index].level = max(0, voice.level - seconds / fall(voice.source))
            }
            if voices[index].level > 0 { hasSounded = true }
        }
        voices = voices.filter { $0.level > 0 || target($0.source) > 0 }
    }

    private func rise(_ voice: Voice) -> Float {
        guard case .song = voice.source else { return Timing.clipIn }
        return voice.isOpening ? Timing.musicOpens : Timing.musicIn
    }

    private func fall(_ source: Source) -> Float {
        if presence != .here { return Timing.leaving }
        switch source {
        case .song: return Timing.musicOut
        case .clip(let id): return id == clipID ? Timing.clipOut : Timing.leaving
        }
    }

    // MARK: The page

    /// A song that is already playing carries on, however many pages went by
    /// before the reader came to rest.
    mutating func showSong(_ url: URL?) {
        wantedSong = url
        restLeft = url == playingSong ? nil : Timing.pageRest
    }

    /// A tap asked for the clip that is left here. In a muted feed that was all; in
    /// any other the clips after it are heard too, and the songs between them go by the
    /// side switch again.
    mutating func showClip(_ id: String?) {
        guard id != clipID else { return }
        clipID = id
        takeBackClipTap()
        endTapUnderMusic()
        tapWaitsForClip = false
        // What stopped the last clip does not freeze this one.
        isClipPaused = false
        isClipTapQuiet = false
        isClipCovered = false
        isClipWaiting = id != nil && !clipsStartByThemselves
    }

    mutating func clipLoaded(_ id: String, hasSound: Bool) {
        clipSoundtracks[id] = hasSound
        guard id == clipID, tapWaitsForClip else { return }
        tapWaitsForClip = false
        tapClip()
    }

    mutating func clipUnloaded(_ id: String) {
        clipSoundtracks.removeValue(forKey: id)
        voices.removeAll { $0.source == .clip(id) }
    }

    mutating func songIsReady(_ url: URL, fromItsStart: Bool) {
        guard let index = voices.firstIndex(where: { $0.source == .song(url) }) else { return }
        voices[index].isReady = true
        voices[index].isOpening = fromItsStart && hasHadSong
        hasHadSong = true
    }

    mutating func songCannotPlay(_ url: URL) {
        unplayableSongs.insert(url)
        voices.removeAll { $0.source == .song(url) }
    }

    /// Its file is back, or another one has its name.
    mutating func songIsThereAgain(_ url: URL) { unplayableSongs.remove(url) }

    /// The player accepted the file but would not start: the system said no,
    /// and the song is not to blame. Quiet until a tap, but a silent clip needs
    /// nobody's permission and moves on.
    mutating func songWasRefused() {
        isInterrupted = true
        voices.removeAll()
    }

    /// Opening a song wakes the session. One that opened too late to be wanted
    /// leaves a session behind, and it is let go like any other.
    mutating func songOpenedTooLate() {
        guard held == .none, wantedSession == .none, !isInterrupted else { return }
        held = .ambient
    }

    /// A clip whose page closes into the earth stops at once, and eases back in
    /// when the page opens. One that is only held goes on.
    mutating func coverClip(_ isCovered: Bool) {
        isClipCovered = isCovered
        guard isCovered, let clipID else { return }
        voices.removeAll { $0.source == .clip(clipID) }
    }

    // MARK: The reader

    /// Silence is immediate. There is no fade to lose a race with.
    mutating func mute() {
        choices.isMuted = true
        beforeClipTap = nil
        tapWaitsForClip = false
        voices.removeAll()
    }

    /// The speaker was tapped, or the switch in Settings was turned: play, and
    /// be heard.
    mutating func turnOn() {
        turnOn(takingOver: true)
        hasTakenOver = false
    }

    private mutating func turnOn(takingOver: Bool) {
        choices = Choices(isLoud: true, takesOver: takingOver)
        beforeClipTap = nil
        isInterrupted = false
        isClipPaused = false
        isClipTapQuiet = false
        isLastOfItsTap = false
    }

    /// What the last visit left behind. Not a request to be loud.
    mutating func restore(isMuted: Bool) {
        choices = Choices(isMuted: isMuted)
        beforeClipTap = nil
        wantsClipSound = false
        if isMuted { voices.removeAll() }
    }

    /// The clip was asked for and nothing else, so what its tap found is put back.
    private mutating func takeBackClipTap() {
        guard let before = beforeClipTap else { return }
        beforeClipTap = nil
        choices = before
        if before.isMuted { wantsClipSound = false }
    }

    private mutating func endTapUnderMusic() {
        if isLastOfItsTap { wantsClipSound = false }
        isLastOfItsTap = false
    }

    /// A second tap on the same clip puts back whatever the first one found,
    /// so listening to one clip in a muted feed does not unmute the feed. A tap
    /// on a clip that has not started starts it, with its sound.
    mutating func tapClip() {
        let starts = isClipWaiting
        isClipWaiting = false
        guard let clipID, let hasSound = clipSoundtracks[clipID] else {
            isClipPaused = false
            if clipID != nil { tapWaitsForClip.toggle() }
            return
        }
        guard hasSound else {
            isClipPaused = false
            return
        }
        guard isClipHeard, !starts else {
            // Whatever took the sound meanwhile is not what the speaker was tapped over.
            if isInterrupted {
                choices.takesOver = false
                beforeClipTap?.takesOver = false
            }
            let found = beforeClipTap ?? choices
            let isQuiet = isClipTapQuiet
            turnOn(takingOver: found.takesOver)
            choices.isLoud = !isQuiet
            wantsClipSound = true
            beforeClipTap = found
            return
        }
        takeBackClipTap()
        wantsClipSound = false
    }

    /// Turned up by hand: "let me hear it". Nothing says whether the phone is on
    /// silent, but where it is not, this changes nothing that can be heard. What is
    /// turned up while another app plays, during a call or in a muted feed is not this.
    mutating func volumeWentUp() {
        guard presence != .gone, !isMuted, !choices.waitsForTap, !isInterrupted,
              !isAnotherAppPlaying, !isHeardOverTheSwitch, isMusicWanted || isClipHeard
        else { return }
        choices.isLoud = true
    }

    // MARK: The world

    mutating func sessionBecame(_ session: Session) {
        if hasInterrupted, held == .playback || held == .overOthers, session == .none {
            hasInterrupted = false
            isGivenBack = true
            handoverLeft = Timing.handover
        }
        if session != .none { isGivenBack = false }
        if session == .playback, choices.takesOver { hasTakenOver = true }
        held = session
    }

    /// The system said no, which it does during a call. Asking again on every
    /// tick would not change its mind.
    mutating func sessionWasRefused() {
        held = .none
        songWasRefused()
    }

    /// Music that begins after a clip was tapped goes before the clips that follow. The
    /// one that is being heard goes on. Without a session nobody says that it began, and
    /// this is called when the next clip asks for one. What is found out when a tapped
    /// clip asks was playing before the tap. It goes before a speaker that was tapped
    /// earlier, too.
    mutating func anotherApp(isPlaying: Bool) {
        if isPlaying, !isAnotherAppPlaying, !isGivenBack, hasTakenOver { endTakingOver() }
        if isPlaying, !choices.takesOver { songsGiveWay() }
        if !isPlaying {
            isLastOfItsTap = false
        } else if !isAnotherAppPlaying, !isGivenBack {
            if !isClipUnderWay {
                wantsClipSound = false
            } else if held != .none || isClipPaused {
                isLastOfItsTap = !choices.takesOver
            }
        }
        let played = isAnotherAppPlaying || isPlaying
        isAnotherAppPlaying = isPlaying
        // It may stop for this app before the session has even been granted.
        if played, wantedSession == .playback || wantedSession == .overOthers {
            hasInterrupted = true
        }
    }

    private mutating func endTakingOver() {
        hasTakenOver = false
        choices.takesOver = false
        // A clip that was tapped is heard over the side switch all the same.
        if beforeClipTap == nil { choices.isLoud = false }
        beforeClipTap?.takesOver = false
        beforeClipTap?.isLoud = false
    }

    private mutating func songsGiveWay() {
        choices.songsWait = true
        beforeClipTap?.songsWait = true
    }

    /// The system has already stopped the sound and taken the session. A clip that
    /// a muted reader listened to is over with it. One that was not heard moves on.
    mutating func interrupt() {
        if isClipSoundOn, !isMuted, !choices.waitsForTap, !isInterrupted { isClipPaused = true }
        if staysMuted { takeBackClipTap() }
        isInterrupted = true
        held = .none
        voices.removeAll()
    }

    mutating func interruptionEnded(mayResume: Bool) {
        guard isInterrupted else { return }
        isInterrupted = false
        isClipPaused = isClipPaused && choices.waitsForTap && isClipSoundOn
        // Whatever took over is still going, and the reader chose it.
        if !mayResume {
            quieten()
            songsGiveWay()
        }
    }

    /// Also during a call or while away: what would come back through the
    /// headphones must not come back through the loudspeaker. Nor what comes after
    /// the wall of loved posts, where nothing plays. A muted Replay, or one that has
    /// had nothing to play, has nothing to stop. A clip that was not heard goes on.
    ///
    /// - Parameter seconds: how long the app was away, when they came out meanwhile. After
    ///   a long break a tap on the clip that is still there is like any other.
    mutating func headphonesRemoved(whileAwayFor seconds: Float = 0) {
        guard !isMuted, hasSounded || song != nil || wantedSong != nil || wantsClipSound
        else { return }
        choices.waitsForTap = true
        beforeClipTap?.waitsForTap = true
        if isClipSoundOn {
            isClipPaused = true
        } else {
            isClipTapQuiet = clipID != nil && seconds <= Timing.loudnessSurvives
        }
        voices.removeAll()
    }

    mutating func glance() {
        guard presence == .here else { return }
        presence = .glancing
    }

    mutating func leave() {
        presence = .gone
        voices.removeAll()
    }

    /// Back on screen. An interruption is not guaranteed an end, so coming
    /// back from the background counts as one.
    mutating func enter(awayFor seconds: Float, anotherAppIsPlaying: Bool) {
        let wasGone = presence == .gone
        presence = .here
        guard wasGone else { return }
        isAnotherAppPlaying = anotherAppIsPlaying
        isInterrupted = false
        if seconds > Timing.loudnessSurvives {
            quieten()
            choices.waitsForTap = false
            choices.songsWait = false
            isClipTapQuiet = false
        } else if anotherAppIsPlaying {
            quieten()
        }
        if anotherAppIsPlaying { songsGiveWay() }
        isClipPaused = isClipPaused && choices.waitsForTap && isClipSoundOn
    }

    private mutating func quieten() {
        takeBackClipTap()
        choices.isLoud = false
        choices.takesOver = false
        wantsClipSound = false
        isLastOfItsTap = false
    }

    /// The feed is gone: nothing on screen, nothing to play.
    mutating func clear() {
        voices.removeAll()
        clipID = nil
        wantedSong = nil
        playingSong = nil
        restLeft = nil
        beforeClipTap = nil
        endTapUnderMusic()
        tapWaitsForClip = false
        hasHadSong = false
    }
}
