import AVFoundation

/// Records one utterance and stops by itself when the person goes quiet.
/// It can start while Claude is still speaking, so the person can cut in.
@MainActor
final class Recorder {
    // Loudness thresholds in decibels (0 is the loudest). Tuned for a phone held at normal distance.
    private let speechLevel: Float = -35
    private let silenceLevel: Float = -42
    // While Claude speaks, only louder, sustained sound counts, so the echo of Claude's own voice does not.
    private let interruptLevel: Float = -28
    private let interruptLength = 3 // samples of 100 ms
    private let silenceToStop: Duration = .milliseconds(1200)
    /// After this much quiet the reply can be prepared early, while the app keeps listening in case the person goes on.
    private let pauseToGuess: Duration = .milliseconds(500)
    private let waitForSpeech: Duration = .seconds(8)
    private let maxLength: Duration = .seconds(30)

    /// Test hook: set ELDER_TEST_AUDIO to comma-separated audio file paths and utterances come from those
    /// files in order instead of the microphone. Once they run out, the person counts as silent.
    private var testAudio = ProcessInfo.processInfo.environment["ELDER_TEST_AUDIO"]?
        .split(separator: ",").map { URL(fileURLWithPath: String($0)) }

    /// Returns the recorded file, or nil if the person said nothing before the wait ran out.
    /// - `whileSpeaking`: true while Claude is talking. The wait for speech only starts once it turns false.
    /// - `onInterrupt`: called once if the person starts talking while Claude is still talking.
    /// - `stopEarly`: checked while nobody is speaking and Claude is quiet; returning true gives up the wait at once.
    func recordUtterance(
        whileSpeaking: (() -> Bool)? = nil,
        onInterrupt: (() -> Void)? = nil,
        stopEarly: (() -> Bool)? = nil
    ) async throws -> URL? {
        try await recordTurn(whileSpeaking: whileSpeaking, onInterrupt: onInterrupt, stopEarly: stopEarly)?.first
    }

    /// Like `recordUtterance`, but at each short pause the recording so far is closed as a segment and passed to
    /// `onPause`, so the reply can be prepared while the app waits to be sure the person has finished.
    /// Recording carries on in a new file. Returns every segment that holds speech, in order.
    func recordTurn(
        whileSpeaking: (() -> Bool)? = nil,
        onInterrupt: (() -> Void)? = nil,
        stopEarly: (() -> Bool)? = nil,
        onPause: (([URL]) -> Void)? = nil
    ) async throws -> [URL]? {
        if testAudio != nil {
            while whileSpeaking?() == true, !Task.isCancelled { try await Task.sleep(for: .milliseconds(100)) }
            return testAudio!.isEmpty ? nil : [testAudio!.removeFirst()]
        }

        var url = Self.newFile()
        var recorder = try Self.startRecorder(at: url)
        defer { recorder.stop() }
        var segments: [URL] = []
        var segmentHasSpeech = false
        var guessedThisPause = false

        let clock = ContinuousClock()
        var started = clock.now
        var heardSpeech = false
        var wasSpeaking = false
        var loudSamples = 0
        var speechStart: TimeInterval = 0
        var quietSince: ContinuousClock.Instant?
        var peakWhileSpeaking: Float = -160
        var lastPeakLog = clock.now

        while !Task.isCancelled {
            try await Task.sleep(for: .milliseconds(100))
            recorder.updateMeters()
            let level = recorder.averagePower(forChannel: 0)
            let now = clock.now
            let speaking = whileSpeaking?() == true

            if speaking { peakWhileSpeaking = max(peakWhileSpeaking, level) }
            if speaking, now - lastPeakLog >= .seconds(1) {
                Log.event("mic while Claude speaks: peak \(Int(peakWhileSpeaking)) dB (interrupt above \(Int(interruptLevel)))")
                peakWhileSpeaking = -160
                lastPeakLog = now
            }
            if !heardSpeech && speaking {
                // Claude is talking: listen only for the person cutting in.
                wasSpeaking = true
                loudSamples = level > interruptLevel ? loudSamples + 1 : 0
                if loudSamples >= interruptLength {
                    heardSpeech = true
                    speechStart = max(0, recorder.currentTime - 0.6)
                    Log.event("interrupted by the person")
                    onInterrupt?()
                }
                started = now
                continue
            }
            if wasSpeaking && !heardSpeech {
                // Claude just finished without being interrupted. Start a clean file so its voice is not transcribed.
                wasSpeaking = false
                recorder.stop()
                recorder.deleteRecording()
                recorder.record()
                started = now
                continue
            }

            if level > speechLevel {
                if !heardSpeech { Log.event("speech started") }
                heardSpeech = true
                segmentHasSpeech = true
                quietSince = nil
                guessedThisPause = false
            } else if heardSpeech, level < silenceLevel {
                quietSince = quietSince ?? now
                if now - quietSince! >= silenceToStop {
                    Log.event("speech ended")
                    recorder.stop()
                    if segmentHasSpeech { segments.append(await closeSegment(url, first: segments.isEmpty, speechStart)) }
                    else { recorder.deleteRecording() }
                    return segments
                }
                if let onPause, !guessedThisPause, segmentHasSpeech, now - quietSince! >= pauseToGuess {
                    // Close what was said so far and keep listening in a fresh file.
                    guessedThisPause = true
                    recorder.stop()
                    segments.append(await closeSegment(url, first: segments.isEmpty, speechStart))
                    url = Self.newFile()
                    recorder = try Self.startRecorder(at: url)
                    segmentHasSpeech = false
                    Log.event("pause: preparing a reply early")
                    onPause(segments)
                }
            }

            if !heardSpeech, now - started >= waitForSpeech || stopEarly?() == true { return nil }
            if now - started >= maxLength {
                recorder.stop()
                if segmentHasSpeech { segments.append(await closeSegment(url, first: segments.isEmpty, speechStart)) }
                return segments
            }
        }
        return nil
    }

    private static func newFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("utterance-\(UUID().uuidString).m4a")
    }

    private static func startRecorder(at url: URL) throws -> AVAudioRecorder {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.isMeteringEnabled = true
        recorder.record()
        return recorder
    }

    /// Only the first segment can start while Claude was talking, so only it needs trimming.
    private func closeSegment(_ url: URL, first: Bool, _ speechStart: TimeInterval) async -> URL {
        first ? await trimmed(url, from: speechStart) : url
    }

    /// Cuts off the start of a recording that began while Claude was talking, so only the person's words remain.
    private func trimmed(_ url: URL, from start: TimeInterval) async -> URL {
        guard start > 0.3 else { return url }
        let asset = AVURLAsset(url: url)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return url }
        let output = url.deletingPathExtension().appendingPathExtension("trimmed.m4a")
        export.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: .positiveInfinity)
        do {
            try await export.export(to: output, as: .m4a)
            return output
        } catch {
            return url
        }
    }
}
