import AVFoundation
import Speech

/// Turns a recorded utterance into text. Apple's speech recognition runs on the phone, so nothing is
/// uploaded and the words are ready about 0.8 s sooner than with ElevenLabs. ElevenLabs is the fallback
/// when Apple's recognizer is unavailable or hears nothing, and the only path when
/// `Config.transcribeOnPhone` is false.
enum Hearing {
    private static let locale = Locale(identifier: "en-US")

    static func transcribe(_ url: URL) async throws -> String {
        if Config.transcribeOnPhone {
            let started = ContinuousClock.now
            if let text = try? await onPhone(url), !text.isEmpty {
                Log.event("heard on the phone in \(ContinuousClock.now - started): \(text)")
                return text
            }
            Log.event("the phone heard nothing; asking ElevenLabs")
        }
        return try await Backend.transcribe(fileURL: url)
    }

    /// Asks for speech recognition permission and, on iOS 26, downloads the English model ahead of the
    /// first conversation.
    static func prepare() {
        guard Config.transcribeOnPhone else { return }
        Task {
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { _ in done.resume() } }
            }
            if #available(iOS 26, *) { _ = try? await modernTranscriber() }
        }
    }

    private static func onPhone(_ url: URL) async throws -> String {
        if #available(iOS 26, *), SpeechTranscriber.isAvailable {
            return try await modern(url)
        }
        return try await classic(url)
    }

    /// iOS 26 and later: SpeechAnalyzer, Apple's newer and much more accurate on-device model.
    @available(iOS 26, *)
    private static func modern(_ url: URL) async throws -> String {
        let transcriber = try await modernTranscriber()
        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        async let words = transcriber.results.reduce(into: "") { text, result in text += String(result.text.characters) }
        try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
        return try await words.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @available(iOS 26, *)
    private static func modernTranscriber() async throws -> SpeechTranscriber {
        let transcriber = SpeechTranscriber(locale: await SpeechTranscriber.supportedLocale(equivalentTo: locale) ?? locale, preset: .transcription)
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await download.downloadAndInstall()
        }
        return transcriber
    }

    /// iOS 18: SFSpeechRecognizer, kept on the phone whenever the phone supports it.
    private static func classic(_ url: URL) async throws -> String {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else { return "" }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        let once = Once()
        return try await withCheckedThrowingContinuation { continuation in
            once.task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    once.finish { continuation.resume(returning: result.bestTranscription.formattedString) }
                } else if error != nil {
                    // "No speech detected" arrives as an error; it simply means nothing was heard.
                    once.finish { continuation.resume(returning: "") }
                }
            }
        }
    }

    /// Makes sure the recognizer's callback answers only once, whichever queue it arrives on.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        var task: SFSpeechRecognitionTask?

        func finish(_ body: () -> Void) {
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            done = true
            body()
        }
    }
}
