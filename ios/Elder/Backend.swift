import Foundation

struct ChatMessage: Codable {
    let role: String
    var content: String
}

enum BackendError: LocalizedError {
    case http(Int, String)
    case server(String)

    var errorDescription: String? {
        switch self {
        case .http(let status, let body): "HTTP \(status): \(body)"
        case .server(let message): message
        }
    }
}

/// Calls the Supabase Edge Functions. API keys for Claude and ElevenLabs live only on the server.
enum Backend {
    static func transcribe(fileURL: URL) async throws -> String {
        var request = await makeRequest("stt")
        let boundary = UUID().uuidString
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"\(fileURL.lastPathComponent)\"\r\nContent-Type: audio/mp4\r\n\r\n".utf8))
        body.append(try Data(contentsOf: fileURL))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        let (data, response) = try await URLSession.shared.upload(for: request, from: body)
        try check(response, data)
        struct Transcript: Decodable { let text: String }
        return try JSONDecoder().decode(Transcript.self, from: data).text
    }

    enum ReplyEvent {
        case text(String)
        /// The person agreed to share their screen for help with this task.
        case shareScreen(task: String)
        /// The person agreed to call the Red Cross. The server has already alerted the family.
        case callRedCross
        /// The server sent the family an urgent alert.
        case toldFamily
        /// An ability the phone runs and reports back on, such as send_email or check_email.
        case tool(name: String, input: [String: String])
    }

    /// Streams Claude's reply as text chunks, then the abilities Claude used.
    static func streamReply(messages: [ChatMessage], gmail: String?, checkin: String? = nil, speech: DailyChat.Speech? = nil) -> AsyncThrowingStream<ReplyEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = await makeRequest("chat")
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    // `gmail` is the signed-in address, so Claude knows whether email still needs a sign-in.
                    // During the daily chat, `checkin` and `speech` let the server keep her turns and speech measures.
                    struct Body: Encodable {
                        let messages: [ChatMessage]; let now: String; let today: String; let gmail: String?
                        let checkin: String?; let speech: DailyChat.Speech?
                    }
                    let today = Date.now.formatted(.iso8601.year().month().day())
                    request.httpBody = try JSONEncoder().encode(Body(
                        messages: messages, now: Self.localNow(), today: today, gmail: gmail, checkin: checkin, speech: speech))

                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    try check(response, nil)

                    struct Action: Decodable { let name: String; let input: [String: String] }
                    struct Event: Decodable { let text: String?; let action: Action?; let done: Bool?; let error: String? }
                    for try await line in bytes.lines where line.hasPrefix("data: ") {
                        let event = try JSONDecoder().decode(Event.self, from: Data(line.dropFirst(6).utf8))
                        if let error = event.error { throw BackendError.server(error) }
                        if let text = event.text { continuation.yield(.text(text)) }
                        switch event.action?.name {
                        case "share_screen": continuation.yield(.shareScreen(task: event.action?.input["task"] ?? ""))
                        case "call_red_cross": continuation.yield(.callRedCross)
                        case "tell_family": continuation.yield(.toldFamily)
                        case let name? where Abilities.names.contains(name):
                            continuation.yield(.tool(name: name, input: event.action!.input))
                        default: break
                        }
                        if event.done == true { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Asks Claude about a camera photo. `history` is what was said at the camera before this question.
    static func see(question: String, jpeg: Data, history: [ChatMessage]) async throws -> String {
        var request = await makeRequest("see")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        struct Body: Encodable { let question: String; let jpeg: String; let history: [ChatMessage] }
        request.httpBody = try JSONEncoder().encode(Body(question: question, jpeg: jpeg.base64EncodedString(), history: history))
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response, data)
        struct Answer: Decodable { let answer: String }
        return try JSONDecoder().decode(Answer.self, from: data).answer
    }

    /// Returns MP3 audio for one sentence.
    static func speech(for text: String) async throws -> Data {
        var request = await makeRequest("tts")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["text": text])
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response, data)
        return data
    }

    struct OnboardingRequest: Encodable {
        let step: String
        let heard: String?
        let context: [String: String]?
        let transcript: [ChatMessage]
    }

    struct OnboardingReply: Decodable {
        let say: String
        let complete: Bool
        let name: String?
        let familyName: String?
        let familyNameSpellings: [String]
        let familyConfirmed: Bool?
    }

    /// Asks Claude what to say next in one onboarding step, and saves what it learned to the profile.
    static func onboard(_ body: OnboardingRequest) async throws -> OnboardingReply {
        var request = await makeRequest("onboard")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response, data)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(OnboardingReply.self, from: data)
    }

    /// The phone's local date and time, so Claude knows what "tomorrow at 8" means.
    static func localNow() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEEE yyyy-MM-dd HH:mm"
        return "\(formatter.string(from: Date())) (\(TimeZone.current.identifier))"
    }

    static func guide(_ body: GuideRequest) async throws -> GuideReply {
        var request = await makeRequest("guide")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        request.httpBody = try encoder.encode(body)
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response, data)
        return try JSONDecoder().decode(GuideReply.self, from: data)
    }

    /// Wakes the server functions a conversation uses, so the first reply does not wait for them to start.
    /// Each answers a GET at once with "Method not allowed", which is enough to start it.
    static func warmUp() {
        for function in ["stt", "chat", "tts"] {
            var request = URLRequest(url: Config.functionsURL.appendingPathComponent(function))
            request.setValue("Bearer \(Config.anonKey)", forHTTPHeaderField: "Authorization")
            URLSession.shared.dataTask(with: request).resume()
        }
    }

    private static func makeRequest(_ function: String) async -> URLRequest {
        var request = URLRequest(url: Config.functionsURL.appendingPathComponent(function))
        request.httpMethod = "POST"
        request.setValue("Bearer \(await Auth.shared.accessToken())", forHTTPHeaderField: "Authorization")
        return request
    }

    private static func check(_ response: URLResponse, _ data: Data?) throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return }
        throw BackendError.http(http.statusCode, data.map { String(decoding: $0, as: UTF8.self) } ?? "")
    }
}
