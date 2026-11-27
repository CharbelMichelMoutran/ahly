import AVFoundation

enum AudioSession {
    /// Speaker output plus microphone input. Activating it does not trigger the microphone permission prompt.
    /// Voice chat mode turns on echo cancellation, so the mic hears the person rather than Claude's own voice.
    static func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker])
        try session.setActive(true)
    }
}

/// Plays one clip at a time and lets the caller await the end of each clip.
@MainActor
final class Speaker: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var finished: CheckedContinuation<Void, Never>?

    func play(_ audio: Data) async {
        guard let player = try? AVAudioPlayer(data: audio) else { return }
        self.player = player
        player.delegate = self
        await withCheckedContinuation { continuation in
            finished = continuation
            player.play()
        }
    }

    func stop() {
        player?.stop()
        resume()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.resume() }
    }

    private func resume() {
        finished?.resume()
        finished = nil
    }
}
