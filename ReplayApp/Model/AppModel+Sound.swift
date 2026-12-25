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

    /// The header's speaker.
    func toggleMuted() { playback.toggleSpeaker() }

    /// The switch in Settings.
    func setMuted(_ value: Bool) {
        guard value != playback.isMuted else { return }
        playback.setMuted(value)
    }

    /// A tap on a clip. It can unmute Replay, and a second tap can put that
    /// back.
    func toggleClipSound() { playback.toggleClipSound() }

    /// The intro's speaker and its clips.
    func toggleSampleSound() { playback.toggleSampleSound() }
}
