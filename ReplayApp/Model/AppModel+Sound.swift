import Foundation

/// The reader's taps on anything that makes a sound. `PlaybackController`
/// decides what is heard and reports every change of mute, whatever caused it.
extension AppModel {
    /// Called once, when the saved state is in hand.
    func restoreSound() {
        playback.muteDidChange = { [weak self] isMuted in
            guard let self, persisted.preferences.isMuted != isMuted else { return }
            persistPreferences()
        }
        playback.restore(isMuted: persisted.preferences.isMuted)
    }

    /// The header's speaker. Whoever switches it on is told what plays, unless it
    /// is the clip in front of them: a song that comes after it was not asked for.
    func toggleMuted(naming look: FeedLook) {
        let turnsOn = playback.isSpeakerOff
        playback.toggleSpeaker()
        if turnsOn, !playback.isClipHeard { look.messages.awaitSong(insteadOf: nil) }
    }

    /// The switch in Settings.
    func setMuted(_ value: Bool) {
        guard value != playback.isMuted || value && playback.isClipHeard else { return }
        playback.setMuted(value)
    }

    /// A tap on a clip. It asks for that clip only: a second tap takes it back, and so
    /// does the next page.
    func toggleClipSound() { playback.toggleClipSound() }
}
