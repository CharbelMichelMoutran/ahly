import Foundation

enum BackendError: LocalizedError {
    case http(Int, String)
    case wrongCode

    var errorDescription: String? {
        switch self {
        case .http(_, let body) where body.contains("too many attempts"):
            "Too many tries. Please wait an hour, or ask for a new code."
        case .http(let status, _): "Something went wrong on our side (error \(status)). Please try again."
        case .wrongCode: "That code didn't work. It may have expired or been used already. Ask for a new one."
        }
    }
}

struct Feed: Decodable {
    struct Elder: Decodable { let id: String; let name: String? }
    struct Alert: Decodable, Identifiable { let id: Int; let kind: String; let content: String; let createdAt: Date }
    struct Day: Decodable, Identifiable { let day: String; let summary: String; var id: String { day } }
    /// The weekly "changes noticed" card from the daily memory chats. Status is off, baseline, waiting, steady, or changes.
    struct Memory: Decodable { let status: String; let done: Int; let needed: Int; let lines: [String]; let doctor: Bool }

    let linked: Bool
    let demo: Bool?
    let elder: Elder?
    let alerts: [Alert]?
    let days: [Day]?
    let memory: Memory?
}

struct FamilyNote: Decodable, Identifiable {
    let id: Int
    let authorId: String
    let content: String
    let tellHer: Bool
    let deliveredAt: Date?
    let createdAt: Date
}

struct Link: Decodable {
    let elderId: String
    let name: String
}

/// Calls Supabase as the signed-in family member. Row-level security decides what they can see:
/// alerts, summaries, and notes for their elder, never raw memories.
enum Backend {
    static func feed() async throws -> Feed {
        try await decode(function("family-feed", body: [String: String]()))
    }

    /// Links this family member to the elder behind the code.
    static func join(code: String, name: String) async throws {
        let data = try await rest("rpc/join_family", method: "POST", body: ["invite_code": code, "member_name": name])
        if String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "null" {
            throw BackendError.wrongCode
        }
    }

    static func joinDemo(name: String) async throws {
        _ = try await function("family-demo", body: ["name": name])
    }

    static func myLink() async throws -> Link? {
        let links: [Link] = try await decode(rest("family_links?select=elder_id,name&family_id=eq.\(Auth.shared.userID())"))
        return links.first
    }

    static func rename(_ name: String, elderID: String) async throws {
        _ = try await rest("family_links?elder_id=eq.\(elderID)&family_id=eq.\(Auth.shared.userID())", method: "PATCH", body: ["name": name])
    }

    static func unlink(elderID: String) async throws {
        _ = try await rest("family_links?elder_id=eq.\(elderID)&family_id=eq.\(Auth.shared.userID())", method: "DELETE")
    }

    /// Creates a one-time code another family member can use within 7 days.
    static func createInvite(elderID: String) async throws -> String {
        try await decode(rest("rpc/create_invite", method: "POST", body: ["elder": elderID]))
    }

    static func notes(elderID: String) async throws -> [FamilyNote] {
        try await decode(rest("family_notes?select=*&elder_id=eq.\(elderID)&order=created_at.desc"))
    }

    static func addNote(_ content: String, tellHer: Bool, elderID: String) async throws {
        struct NewNote: Encodable { let elder_id: String; let content: String; let tell_her: Bool }
        _ = try await rest("family_notes", method: "POST", body: NewNote(elder_id: elderID, content: content, tell_her: tellHer))
    }

    static func deleteNote(id: Int) async throws {
        _ = try await rest("family_notes?id=eq.\(id)", method: "DELETE")
    }

    // MARK: - Plumbing

    private static func function(_ name: String, body: some Encodable) async throws -> Data {
        var request = URLRequest(url: Config.functionsURL.appendingPathComponent(name))
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(body)
        return try await send(request)
    }

    private static func rest(_ path: String, method: String = "GET", body: (some Encodable)? = String?.none) async throws -> Data {
        var request = URLRequest(url: URL(string: "\(Config.restURL.absoluteString)/\(path)")!)
        request.httpMethod = method
        if let body { request.httpBody = try JSONEncoder().encode(body) }
        return try await send(request)
    }

    private static func send(_ request: URLRequest) async throws -> Data {
        var request = request
        request.setValue(Config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(try await Auth.shared.accessToken())", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response, data)
        return data
    }

    static func check(_ response: URLResponse, _ data: Data) throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return }
        throw BackendError.http(http.statusCode, String(decoding: data, as: UTF8.self))
    }

    private static func decode<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: text) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            if let date = formatter.date(from: text) { return date }
            throw DecodingError.dataCorruptedError(in: try decoder.singleValueContainer(), debugDescription: "Bad date \(text)")
        }
        return try decoder.decode(T.self, from: data)
    }
}
