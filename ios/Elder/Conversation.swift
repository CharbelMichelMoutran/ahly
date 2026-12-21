import AVFoundation
import UIKit
import Observation

/// The voice loop: listen, transcribe, ask Claude, speak the reply sentence by sentence, listen again.
@MainActor
@Observable
final class Conversation {
    enum Phase { case idle, listening, thinking, speaking }

    private(set) var phase: Phase = .idle
    private(set) var caption = ""
    private(set) var lastError: String?
    /// Called when the person agrees to share their screen, with what they want to do.
    @ObservationIgnored var onShareScreen: ((String) -> Void)?
    /// Where replies come from: the chat by default, the camera while the camera screen is open.
    @ObservationIgnored var replySource = Conversation.chatReplies
    static let chatReplies: @MainActor ([ChatMessage]) -> AsyncThrowingStream<Backend.ReplyEvent, Error> = {
        let speech = DailyChat.pendingSpeech
        DailyChat.pendingSpeech = nil
        return Backend.streamReply(messages: $0, gmail: Gmail.shared.address, checkin: DailyChat.session, speech: speech)
    }
    @ObservationIgnored private var history: [ChatMessage] = []
    @ObservationIgnored private let recorder = Recorder()
    @ObservationIgnored private let speaker = Speaker()
    @ObservationIgnored private var loop: Task<Void, Never>?
    /// Counts started loops, so a loop that was replaced does not mark the new one as finished.
    @ObservationIgnored private var runs = 0
    @ObservationIgnored private var claudesTurn = false
    @ObservationIgnored private var interrupted = false

    /// A reply prepared early, at a short pause, while the app waits to be sure the person has finished.
    private struct Guess {
        let segments: Int
        let historyCount: Int
        let task: Task<Prepared?, Never>

        func cancel() {
            task.cancel()
            Task { await task.value?.cancel() }
        }
    }
    private struct Prepared {
        let text: String
        let reply: AsyncThrowingStream<Backend.ReplyEvent, Error>

        /// Ends the request, so the server neither finishes the reply nor saves memories from it.
        func cancel() {
            let reading = Task { for try await _ in reply {} }
            reading.cancel()
        }
    }
    @ObservationIgnored private var guess: Guess?
    /// Voice clips downloaded ahead of time, by sentence.
    @ObservationIgnored private var clipCache: [String: Task<Data?, Never>] = [:]
    /// Each recorded segment is transcribed once, even when a guess and the final turn both need it.
    @ObservationIgnored private var transcripts: [URL: Task<String, Error>] = [:]

    /// Opening the app is the button press: the conversation starts right away.
    /// With no event, Claude stays quiet and the app goes straight to listening.
    /// Starts a conversation with a fixed opening line instead of asking Claude, so Ahly answers the touch at once.
    /// Call `prepareOpening` beforehand so its voice is already downloaded.
    func start(opening line: String, event: String = "[pressed the talk button]") {
        guard loop == nil else { return }
        Log.event("conversation starts with: \(line)")
        begin { await self.run(firstEvent: event, opening: line) }
    }

    /// Stops whatever is being said or heard and starts again with a fixed line, keeping the history.
    func restart(opening line: String, event: String) {
        stop()
        Log.event("conversation restarts with: \(line)")
        begin { await self.run(firstEvent: event, opening: line) }
    }

    private func begin(_ body: @escaping @MainActor () async -> Void) {
        let previous = loop
        runs += 1
        let id = runs
        loop = Task {
            await previous?.value
            await body()
            if runs == id {
                phase = .idle
                loop = nil
            }
        }
    }

    /// Downloads the voice for the opening line ahead of time, cut into the same pieces the reply path speaks.
    func prepareOpening(_ line: String) {
        var pending = line
        var first = true
        var pieces: [String] = []
        while let end = Self.sentenceEnd(in: pending, eager: first) {
            pieces.append(String(pending[...end]))
            pending = String(pending[pending.index(after: end)...])
            first = false
        }
        pieces.append(pending)
        for piece in pieces.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !piece.isEmpty && clipCache[piece] == nil {
            clipCache[piece] = Task { try? await Backend.speech(for: piece) }
        }
    }

    func start(event: String? = "[opened the app]") {
        guard loop == nil else { return }
        Log.event("conversation starts: \(event ?? "listening")")
        begin { await self.run(firstEvent: event) }
    }

    func stop() {
        loop?.cancel()
        speaker.stop()
        guess?.cancel()
        guess = nil
    }

    private func run(firstEvent: String?, opening: String? = nil) async {
        guard await prepareAudio() else { return }

        // Each reply is spoken while the app already listens, so the person can cut in at any time.
        var utterance: [URL]?
        if let firstEvent, let opening {
            // The fixed line goes through the normal reply path, so the person can still cut in.
            let (line, feed) = AsyncThrowingStream.makeStream(of: Backend.ReplyEvent.self)
            feed.yield(.text(opening))
            feed.finish()
            utterance = await respond(to: firstEvent, prepared: line)
        } else if let firstEvent {
            utterance = await respond(to: firstEvent)
        } else {
            utterance = await listen()
        }
        while !Task.isCancelled {
            // Silence ends the conversation; the mic closes until the person starts it again.
            guard let segments = utterance else { return }
            phase = .thinking
            do {
                // Use the early reply if nothing was said after the pause it was prepared at.
                var prepared: Prepared?
                if let guess, guess.segments == segments.count, guess.historyCount == history.count {
                    prepared = await guess.task.value
                    if prepared != nil { Log.event("using the reply prepared early") }
                } else {
                    guess?.cancel()
                }
                guess = nil
                let text: String
                if let prepared { text = prepared.text } else { text = try await transcript(of: segments) }
                transcripts = [:]
                Log.event("heard: \(text)")
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    utterance = await listen()
                    continue
                }
                caption = text
                if prepared == nil, DailyChat.session != nil { DailyChat.pendingSpeech = DailyChat.measure(segments, text: text) }
                utterance = await respond(to: text, prepared: prepared?.reply)
            } catch {
                report(error)
                utterance = await listen()
            }
        }
    }

    private func listen() async -> [URL]? {
        phase = .listening
        return try? await record()
    }

    /// Records the person's turn, preparing a reply early at each short pause.
    private func record(whileSpeaking: (() -> Bool)? = nil, onInterrupt: (() -> Void)? = nil) async throws -> [URL]? {
        try await recorder.recordTurn(whileSpeaking: whileSpeaking, onInterrupt: onInterrupt) { [weak self] segments in
            self?.prepareEarly(segments)
        }
    }

    private func prepareEarly(_ segments: [URL]) {
        guess?.cancel()
        let base = history
        guess = Guess(segments: segments.count, historyCount: base.count, task: Task {
            guard let text = try? await self.transcript(of: segments),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !Task.isCancelled else { return nil }
            if DailyChat.session != nil { DailyChat.pendingSpeech = DailyChat.measure(segments, text: text) }
            return Prepared(text: text, reply: self.replySource(base + [ChatMessage(role: "user", content: text)]))
        })
    }

    private func transcript(of segments: [URL]) async throws -> String {
        var parts: [String] = []
        for url in segments {
            let task = transcripts[url] ?? Task { try await Hearing.transcribe(url) }
            transcripts[url] = task
            parts.append(try await task.value)
        }
        return parts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Says Claude's reply while listening for the person. If they start talking, Claude stops at once.
    /// Returns what the person says next. `prepared` is a reply already requested for this text.
    private func respond(to userText: String, prepared: AsyncThrowingStream<Backend.ReplyEvent, Error>? = nil) async -> [URL]? {
        history.append(ChatMessage(role: "user", content: userText))
        phase = .thinking
        interrupted = false
        claudesTurn = true
        let listening = Task {
            try await self.record(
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
            clipQueue.yield(clipCache.removeValue(forKey: sentence) ?? Task { try? await Backend.speech(for: sentence) })
        }

        var reply = ""
        var pending = ""
        var shareTask: String?
        var callRedCross = false
        var tool: (name: String, input: [String: String])?
        var done: [String] = [] // abilities used, noted in the history so Claude does not offer them again
        do {
            Log.event("asking Claude")
            for try await event in prepared ?? replySource(history) {
                if interrupted { break }
                guard case .text(let chunk) = event else {
                    switch event {
                    case .shareScreen(let task): shareTask = task
                    case .callRedCross:
                        callRedCross = true
                        done.append("[used call_red_cross: the phone is offering to call 140, and the family was alerted]")
                    case .toldFamily: done.append("[used tell_family: the family was sent an urgent alert]")
                    case .tool(let name, let input):
                        tool = (name, input)
                        done.append("[used \(name): \(input.map { "\($0.key): \($0.value)" }.sorted().joined(separator: "; "))]")
                    case .text: break
                    }
                    continue
                }
                if reply.isEmpty { Log.event("Claude's first words") }
                reply += chunk
                pending += chunk
                caption = reply
                // The first piece is cut at a comma when it can be, so the voice starts sooner.
                while let end = Self.sentenceEnd(in: pending, eager: reply == pending) {
                    speak(String(pending[...end]))
                    pending = String(pending[pending.index(after: end)...])
                }
            }
            speak(pending)
            if reply.isEmpty, done.contains(where: { $0.contains("tell_family") }) {
                // Claude should say this itself; if it stayed silent, the person still hears that help is on the way.
                reply = "I've let your family know."
                speak(reply)
            }
            // Claude knows when it was cut off, so it does not repeat itself or carry on as if it was heard.
            var said = interrupted ? reply + " [the person interrupted you here]" : reply
            if !done.isEmpty { said += " " + done.joined(separator: " ") }
            history.append(ChatMessage(role: "assistant", content: said.trimmingCharacters(in: .whitespaces)))
        } catch {
            history.removeLast()
            report(error)
        }
        clipQueue.finish()
        await playback.value
        if callRedCross, !interrupted, let url = URL(string: "tel://140") {
            // iOS asks the person to tap Call. The call takes over the phone's audio, so the conversation ends here.
            Log.event("calling the Red Cross")
            listening.cancel()
            await UIApplication.shared.open(url)
            return nil
        }
        if let tool, !interrupted {
            // The phone runs the ability, then Claude hears the result and says what happened.
            listening.cancel()
            phase = .thinking
            Log.event("running \(tool.name)")
            // A call, WhatsApp or Maps takes over the phone, so the conversation ends there.
            guard let result = await Abilities.run(tool.name, tool.input) else { return nil }
            Log.event("\(tool.name) result: \(result.prefix(120))")
            return await respond(to: result)
        }
        if let shareTask, !interrupted {
            // Guided mode takes over the mic and the voice, so this conversation ends here.
            listening.cancel()
            onShareScreen?(shareTask)
            return nil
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

    /// Finds where the first complete sentence ends, so speech can start before the reply is done.
    /// With `eager`, used for the first piece of a reply, a comma after a few words also counts.
    private static func sentenceEnd(in text: String, eager: Bool = false) -> String.Index? {
        let enders: Set<Character> = [".", "!", "?", "؟", "…"]
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(after: index)
            if text[index] == "\n" { return index }
            // A full stop only ends a sentence once a space follows it, so "0.4 miles", "sami@gmail.com" and
            // "Dr. Lee" are never cut in two and read as separate pieces.
            if enders.contains(text[index]) {
                guard next < text.endIndex else { return nil } // wait for the next chunk to see what follows
                if text[next].isWhitespace, !isAbbreviation(text[..<index]) { return index }
            }
            index = next
        }
        let isComma: (Character) -> Bool = { $0 == "،" || $0 == "," }
        if eager, let comma = text.firstIndex(where: isComma), text.distance(from: text.startIndex, to: comma) >= 20 { return comma }
        // Long clauses are cut at a comma so the first sound arrives sooner.
        if text.count > 80, let comma = text.lastIndex(where: isComma) { return comma }
        return nil
    }

    private static let abbreviations: Set<String> = [
        "dr", "mr", "mrs", "ms", "st", "ave", "rd", "blvd", "jr", "sr", "vs", "etc", "mt", "ft", "apt", "no",
        "a.m", "p.m", "e.g", "i.e", "u.s", "inc", "co",
    ]

    /// Whether the word just before a full stop is a short form like "Dr" or a single initial like "J".
    private static func isAbbreviation(_ before: Substring) -> Bool {
        let word = before.split(whereSeparator: \.isWhitespace).last.map { $0.trimmingCharacters(in: .punctuationCharacters.subtracting(["."])) } ?? ""
        return abbreviations.contains(word.lowercased()) || (word.count == 1 && word.first?.isUppercase == true)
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
