import MessageUI
import UIKit
import AVFoundation
import Observation

/// The voice loop: listen, transcribe, ask Claude, speak the reply sentence by sentence, listen again.
@MainActor
@Observable
final class Conversation {
    enum Phase { case idle, listening, thinking, speaking }

    private(set) var phase: Phase = .idle
    private(set) var caption = ""
    private(set) var lastError: String?
    /// A message Claude wrote, shown in the SMS sheet until the person sends or closes it.
    var draft: MessageDraft?
    @ObservationIgnored private var draftClosed: CheckedContinuation<Bool, Never>?
    /// Set while the camera screen is open for Claude to look at something.
    var camera: CameraRequest?
    @ObservationIgnored private var photoTaken: CheckedContinuation<Data?, Never>?
    /// Called when Claude switches to guided mode, with what the person wants to do.
    @ObservationIgnored var onStartGuide: ((String) -> Void)?

    @ObservationIgnored private var history: [ChatMessage] = []
    @ObservationIgnored private let recorder = Recorder()
    @ObservationIgnored private let speaker = Speaker()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var claudesTurn = false
    @ObservationIgnored private var queuedEvent: String?
    @ObservationIgnored private var interrupted = false

    /// Opening the app is the button press: the conversation starts right away.
    /// With no event, Claude stays quiet and the app goes straight to listening.
    func start(event: String? = "[opened the app]") {
        guard loop == nil else { return }
        loop = Task { await run(firstEvent: event) }
    }

    /// Starts a conversation about something that just happened, ending the current one first.
    func begin(with event: String) {
        guard loop != nil else { return start(event: event) }
        queuedEvent = event
        stop()
    }

    func stop() {
        loop?.cancel()
        speaker.stop()
    }

    private func run(firstEvent: String?) async {
        defer {
            phase = .idle
            loop = nil
            if let next = queuedEvent {
                queuedEvent = nil
                start(event: next)
            }
        }
        guard await prepareAudio() else { return }

        // Each reply is spoken while the app already listens, so the person can cut in at any time.
        var utterance = firstEvent != nil ? await respond(to: firstEvent!) : await listen()
        while !Task.isCancelled {
            // Silence ends the conversation; the mic closes until the person starts it again.
            guard let recording = utterance else { return }
            phase = .thinking
            do {
                let text = try await Backend.transcribe(fileURL: recording)
                Log.event("heard: \(text)")
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    utterance = await listen()
                    continue
                }
                caption = text
                utterance = await respond(to: text)
            } catch {
                report(error)
                utterance = await listen()
            }
        }
    }

    private func listen() async -> URL? {
        phase = .listening
        return try? await recorder.recordUtterance()
    }

    /// Says Claude's reply while listening for the person. If they start talking, Claude stops at once.
    /// Returns what the person says next.
    private func respond(to userText: String) async -> URL? {
        history.append(ChatMessage(role: "user", content: userText))
        phase = .thinking
        interrupted = false
        claudesTurn = true
        let listening = Task {
            try await self.recorder.recordUtterance(
                whileSpeaking: { [weak self] in self?.claudesTurn ?? false },
                onInterrupt: { [weak self] in self?.interrupt() })
        }
        // An unstructured task does not inherit cancellation, so stopping the loop has to stop it too.
        defer { listening.cancel() }

        // Each finished sentence starts its speech request at once; playback keeps sentence order.
        let (clips, clipQueue) = AsyncStream.makeStream(of: Task<Data?, Never>.self)
        let playback = Task {
            for await clip in clips {
                guard !interrupted, let audio = await clip.value, !interrupted else { continue }
                if phase != .speaking { Log.event("voice starts") }
                phase = .speaking
                await speaker.play(audio)
            }
        }
        func speak(_ sentence: String) {
            let sentence = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sentence.isEmpty, !interrupted else { return }
            clipQueue.yield(Task { try? await Backend.speech(for: sentence) })
        }

        var reply = ""
        var pending = ""
        var action: Backend.Action?
        do {
            Log.event("asking Claude")
            for try await event in Backend.streamReply(messages: history) {
                if interrupted { break }
                guard case .text(let chunk) = event else {
                    if case .action(let requested) = event { action = requested }
                    continue
                }
                if reply.isEmpty { Log.event("Claude's first words") }
                reply += chunk
                pending += chunk
                caption = reply
                while let end = Self.sentenceEnd(in: pending) {
                    speak(String(pending[...end]))
                    pending = String(pending[pending.index(after: end)...])
                }
            }
            speak(pending)
            // Claude knows when it was cut off, so it does not repeat itself or carry on as if it was heard.
            var said = interrupted ? reply + " [the person interrupted you here]" : reply
            if let action { said += " [used \(action.name)]" }
            history.append(ChatMessage(role: "assistant", content: said.trimmingCharacters(in: .whitespaces)))
        } catch {
            history.removeLast()
            report(error)
        }
        // Contacts are read while Claude's "one moment" line plays.
        let needsContacts = ["look_up_contacts", "call", "facetime", "send_message", "send_latest_photo", "share_location"]
            .contains(action?.name ?? "")
        let contacts = needsContacts ? Task { await ContactBook.all() } : nil
        clipQueue.finish()
        await playback.value
        if let action, !interrupted {
            listening.cancel()
            return await perform(action, contacts: await contacts?.value ?? [])
        }
        claudesTurn = false
        phase = .listening
        return try? await withTaskCancellationHandler {
            try await listening.value
        } onCancel: {
            listening.cancel()
        }
    }

    /// Carries out what Claude asked for. Returns what the person says next, or nil when the conversation ends here.
    private func perform(_ action: Backend.Action, contacts: [ContactBook.Entry]) async -> URL? {
        Log.event("action: \(action.name) \(action.input)")
        switch action.name {
        case "look_up_contacts":
            return await respond(to: ContactBook.event(contacts))
        case "call":
            guard let contact = ContactBook.find(action["name"], in: contacts),
                  let url = URL(string: "tel://" + contact.phone.filter { $0.isNumber || $0 == "+" }) else {
                return await respond(to: "[could not find that contact to call]")
            }
            // The call takes over the phone's audio, so the conversation ends here.
            await UIApplication.shared.open(url)
            return nil
        case "open_app":
            let opened = await PhoneActions.open(app: action["app"], suggestedLink: action["link"])
            // The other app is now in front; Claude stays quiet until the person comes back or talks.
            return opened ? await listen() : await respond(to: "[that app could not be opened: it may not be installed]")
        case "send_message":
            guard let contact = ContactBook.find(action["name"], in: contacts) else {
                return await respond(to: "[could not find that contact to message]")
            }
            let text = action["text"]
            return await respond(to: await send(text, to: contact, via: action["via"]))
        case "set_up_silent_messages":
            guard let url = URL(string: Config.messagesShortcutLink), await UIApplication.shared.open(url) else {
                return await respond(to: "[this is not available yet: the shortcut has not been prepared]")
            }
            // If adding it failed, the first message falls back to the Send screen and this is switched off again.
            ShortcutRunner.shared.setUp(ShortcutRunner.sendMessageShortcut, true)
            return await listen()
        case "share_location":
            guard let contact = ContactBook.find(action["name"], in: contacts) else {
                return await respond(to: "[could not find that contact]")
            }
            guard let place = await Place.current() else {
                return await respond(to: "[the location could not be found: permission may be missing]")
            }
            return await respond(to: await send("أنا هون: \(place.address)\n\(place.mapLink)", to: contact, via: "sms"))
        case "look_through_camera":
            return await respond(to: await look(for: action["question"]))
        case "start_phone_help":
            onStartGuide?(action["task"])
            return nil
        default:
            if let result = await PhoneTools.run(action, contacts: contacts) { return await respond(to: result) }
            return await listen()
        }
    }

    /// Sends the message the best way available, and returns the event that tells Claude what happened.
    private func send(_ text: String, to contact: ContactBook.Entry, via channel: String) async -> String {
        if channel == "whatsapp" {
            let opened = await PhoneActions.whatsApp(to: contact.phone, text: text)
            return opened ? "[WhatsApp is open with the message typed; the person needs to touch the green send arrow]"
                : "[WhatsApp could not be opened: it may not be installed]"
        }
        let shortcuts = ShortcutRunner.shared
        if shortcuts.isSetUp(ShortcutRunner.sendMessageShortcut) {
            let input = (try? String(data: JSONEncoder().encode(["phone": contact.phone, "message": text]), encoding: .utf8)) ?? ""
            if await shortcuts.run(ShortcutRunner.sendMessageShortcut, input: input) {
                return "[the message was sent]"
            }
            shortcuts.setUp(ShortcutRunner.sendMessageShortcut, false)
        }
        guard MFMessageComposeViewController.canSendText() else { return "[this phone cannot send text messages]" }
        let sent = await withCheckedContinuation { continuation in
            draftClosed = continuation
            draft = MessageDraft(phone: contact.phone, body: text)
        }
        return sent ? "[the message was sent]" : "[the person closed the message without sending it]"
    }

    /// Opens the camera, waits for the photo, and asks Claude what it shows.
    private func look(for question: String) async -> String {
        phase = .listening
        let photo = await withCheckedContinuation { continuation in
            photoTaken = continuation
            camera = CameraRequest(question: question)
        }
        guard let photo else { return "[the person closed the camera without taking a photo]" }
        phase = .thinking
        guard let answer = try? await Backend.see(question: question, jpeg: photo) else {
            return "[the photo could not be read; ask them to try again with more light]"
        }
        return "[what the camera shows: \(answer)]"
    }

    func photoFinished(_ photo: Data?) {
        camera = nil
        photoTaken?.resume(returning: photo)
        photoTaken = nil
    }

    func draftFinished(sent: Bool) {
        draft = nil
        draftClosed?.resume(returning: sent)
        draftClosed = nil
    }

    private func interrupt() {
        interrupted = true
        speaker.stop()
        phase = .listening
    }

    /// Finds where the first complete sentence ends, so speech can start before the reply is done.
    private static func sentenceEnd(in text: String) -> String.Index? {
        let enders: Set<Character> = [".", "!", "?", "؟", "\n", "…"]
        if let index = text.firstIndex(where: { enders.contains($0) }) { return index }
        // Long clauses are cut at a comma so the first sound arrives sooner.
        if text.count > 80, let comma = text.lastIndex(where: { $0 == "،" || $0 == "," }) { return comma }
        return nil
    }

    private func prepareAudio() async -> Bool {
        do {
            try AudioSession.activate()
        } catch {
            report(error)
            return false
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            lastError = "Microphone permission denied"
            return false
        }
        return true
    }

    private func report(_ error: Error) {
        lastError = error.localizedDescription
        print("Conversation error:", error)
    }
}
