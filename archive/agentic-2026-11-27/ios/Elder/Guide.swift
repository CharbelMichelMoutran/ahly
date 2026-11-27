import AVFoundation
import Observation

struct GuideRequest: Encodable {
    struct Screen: Encodable {
        let jpeg: String
        let text: [ScreenText.Line]
    }
    let task: String?
    let heard: String?
    let event: String?
    let history: [ChatMessage]
    let failedAttempts: Int
    let phoneLanguage: String
    let screen: Screen?
}

struct GuideReply: Decodable {
    let say: String
    let stage: String
    let task: String?
    let progress: String
    let restart: Bool
    let action: String
    let openApp: String?

    enum CodingKeys: String, CodingKey {
        case say, stage, task, progress, restart, action
        case openApp = "open_app"
    }
}

/// Guided mode: the person shares their screen once, then Claude watches it and says one step at a time.
/// The voice keeps going while the person is in other apps, because the app keeps playing audio in the background.
@MainActor
@Observable
final class Guide {
    enum Stage: String { case askTask = "ask_task", startSharing = "start_sharing", guiding, watching, done }

    private(set) var stage: Stage = .askTask
    private(set) var phase: Conversation.Phase = .idle
    private(set) var caption = ""
    private(set) var sharing = false
    private(set) var lastError: String?

    @ObservationIgnored var onFinish: (() -> Void)?
    @ObservationIgnored private var task: String?
    @ObservationIgnored private var history: [ChatMessage] = []
    @ObservationIgnored private var failedAttempts = 0
    @ObservationIgnored private var frame: Data?
    @ObservationIgnored private var frameIsNew = false
    @ObservationIgnored private var sharingJustStarted = false
    @ObservationIgnored private let server = FrameServer()
    @ObservationIgnored private let recorder = Recorder()
    @ObservationIgnored private let speaker = Speaker()
    @ObservationIgnored private let keepAwake = BackgroundAudio()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var claudesTurn = false
    @ObservationIgnored private var interrupted = false

    @ObservationIgnored private var lastLook = Date.distantPast
    /// While keeping company in a game the screen changes all the time, so Claude looks at most this often.
    private let watchInterval: TimeInterval = 8

    /// A new screen is worth sending to Claude now.
    private var frameIsReady: Bool {
        frameIsNew && (stage != .watching || Date().timeIntervalSince(lastLook) >= watchInterval)
    }

    /// Each quiet round is one listening wait of about 8 seconds.
    private let roundsBeforeNudge = 3
    private let roundsBeforeGivingUp = 15

    /// `task` is set when the conversation already knows what the person wants to do.
    func start(task: String? = nil) {
        guard loop == nil else { return }
        self.task = task
        loop = Task { await run() }
    }

    func stop() {
        loop?.cancel()
        speaker.stop()
    }

    private func run() async {
        defer {
            server.stop()
            keepAwake.stop()
            phase = .idle
            loop = nil
            onFinish?()
        }
        do {
            try AudioSession.activate()
            try server.start()
        } catch {
            report(error)
            return
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            lastError = "Microphone permission denied"
            return
        }
        server.onFrame = { [weak self] jpeg in
            self?.frame = jpeg
            self?.frameIsNew = true
        }
        server.onSharingChanged = { [weak self] isSharing in
            guard let self else { return }
            if isSharing && !self.sharing { self.sharingJustStarted = true }
            self.sharing = isSharing
        }
        keepAwake.start()

        // Each step is spoken while the app already listens, so the person can cut in or change their mind.
        var utterance = await step(heard: nil, event: "[asked for help with the phone]")
        var quietRounds = 0
        while !Task.isCancelled && stage != .done {
            if let recording = utterance {
                quietRounds = 0
                phase = .thinking
                guard let text = try? await Backend.transcribe(fileURL: recording),
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    utterance = await listen()
                    continue
                }
                caption = text
                Log.event("guide heard: \(text)")
                utterance = await step(heard: text, event: nil)
            } else if frameIsReady {
                quietRounds = 0
                let event = sharingJustStarted ? "[screen sharing started]" : "[the screen changed]"
                sharingJustStarted = false
                utterance = await step(heard: nil, event: event)
            } else {
                quietRounds += 1
                // Keeping company has no steps to nudge about, and lasts as long as the screen is shared.
                if stage == .watching {
                    if !sharing && quietRounds >= roundsBeforeNudge { break }
                    utterance = await listen()
                    continue
                }
                if quietRounds >= roundsBeforeGivingUp { break }
                if quietRounds % roundsBeforeNudge == 0 {
                    utterance = await step(heard: nil, event: "[the person has been quiet and the screen has not changed for \(quietRounds * 8) seconds]")
                } else {
                    utterance = await listen()
                }
            }
        }
    }

    /// Waits for the person to speak, or for the screen to change.
    private func listen() async -> URL? {
        phase = .listening
        return try? await recorder.recordUtterance { [weak self] in self?.frameIsReady ?? false }
    }

    /// Sends what was heard and the newest screen to Claude, then says the answer while listening.
    /// If the person starts talking, Claude stops at once. Returns what the person says next.
    private func step(heard: String?, event: String?) async -> URL? {
        phase = .thinking
        claudesTurn = true
        interrupted = false
        let listening = Task {
            try await self.recorder.recordUtterance(
                whileSpeaking: { [weak self] in self?.claudesTurn ?? false },
                onInterrupt: { [weak self] in self?.interrupt() },
                stopEarly: { [weak self] in self?.frameIsReady ?? false })
        }
        defer { listening.cancel() }

        var screen: GuideRequest.Screen?
        if let frame {
            frameIsNew = false
            lastLook = Date()
            screen = .init(jpeg: frame.base64EncodedString(), text: await ScreenText.read(frame))
        }
        let request = GuideRequest(
            task: task, heard: heard, event: event, history: history, failedAttempts: failedAttempts,
            phoneLanguage: Locale.preferredLanguages.first ?? "en", screen: screen)
        do {
            Log.event("asking guide")
            let reply = try await Backend.guide(request)
            Log.event("guide says: \(reply.say)")
            if reply.restart {
                failedAttempts = 0
                history = []
            }
            if let heard { history.append(ChatMessage(role: "user", content: heard)) }
            // While watching, Claude often stays quiet; silence is not part of the guidance history.
            if !reply.say.isEmpty { history.append(ChatMessage(role: "assistant", content: reply.say)) }
            if let newTask = reply.task { task = newTask }
            switch reply.progress {
            case "advanced", "done": failedAttempts = 0
            case "wrong": failedAttempts += 1
            default: break
            }
            stage = Stage(rawValue: reply.stage) ?? stage
            if reply.action == "look_up_contacts" {
                // Claude reads the names while its short "one moment" line plays, then continues.
                let names = Task { ContactBook.event(await ContactBook.all()) }
                if !interrupted {
                    caption = reply.say
                    if let audio = try? await Backend.speech(for: reply.say), !interrupted {
                        phase = .speaking
                        await speaker.play(audio)
                    }
                }
                let event = await names.value
                history.append(ChatMessage(role: "user", content: event))
                if !interrupted {
                    listening.cancel()
                    return await step(heard: nil, event: event)
                }
            }
            else if !interrupted, !reply.say.isEmpty {
                caption = reply.say
                if let audio = try? await Backend.speech(for: reply.say), !interrupted {
                    phase = .speaking
                    await speaker.play(audio)
                }
            }
            if interrupted, !reply.say.isEmpty {
                history[history.count - 1].content += " [the person interrupted you here]"
            }
            if reply.action == "open_app", let app = reply.openApp {
                let opened = await PhoneActions.open(app: app, suggestedLink: nil)
                Log.event("guide opened \(app): \(opened)")
            }
        } catch {
            report(error)
        }
        claudesTurn = false
        phase = .listening
        return try? await withTaskCancellationHandler {
            try await listening.value
        } onCancel: {
            listening.cancel()
        }
    }

    private func interrupt() {
        interrupted = true
        speaker.stop()
        phase = .listening
    }

    private func report(_ error: Error) {
        lastError = error.localizedDescription
        print("Guide error:", error)
    }
}

/// Plays silence on a loop so iOS keeps the app running, and the voice going, while the person is in another app.
@MainActor
final class BackgroundAudio {
    private var player: AVAudioPlayer?

    func start() {
        player = try? AVAudioPlayer(data: Self.silence())
        player?.numberOfLoops = -1
        player?.volume = 0
        player?.play()
    }

    func stop() {
        player?.stop()
        player = nil
    }

    /// One second of 16-bit mono silence as a WAV file.
    private static func silence() -> Data {
        let sampleRate: UInt32 = 8_000
        let dataSize = sampleRate * 2
        var wav = Data()
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + dataSize).littleEndian)
        wav.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16).littleEndian)
        append(UInt16(1).littleEndian); append(UInt16(1).littleEndian)
        append(sampleRate.littleEndian); append((sampleRate * 2).littleEndian)
        append(UInt16(2).littleEndian); append(UInt16(16).littleEndian)
        wav.append(contentsOf: Array("data".utf8)); append(dataSize.littleEndian)
        wav.append(Data(count: Int(dataSize)))
        return wav
    }
}
