import Foundation
import Security

/// Signs the elder in anonymously with Supabase, so their profile and memories belong to this phone only.
/// No email, password, or account screen: the session is created silently on first launch.
actor Auth {
    static let shared = Auth()

    private struct Session: Codable {
        let accessToken: String
        let refreshToken: String
        let expiresAt: Date
    }

    private var session: Session? = Keychain.load(Session.self, key: "supabase.session")

    /// Returns a valid user access token, signing up or refreshing as needed.
    /// Falls back to the public anon key if auth is unreachable, so the conversation still works without memory.
    func accessToken() async -> String {
        do {
            if let session, session.expiresAt > Date().addingTimeInterval(60) { return session.accessToken }
            if let session {
                return try await store(call("token?grant_type=refresh_token", body: ["refresh_token": session.refreshToken]))
            }
            return try await store(call("signup", body: [:]))
        } catch {
            print("Auth failed, continuing without a user session:", error)
            return Config.anonKey
        }
    }

    private func store(_ session: Session) -> String {
        self.session = session
        Keychain.save(session, key: "supabase.session")
        return session.accessToken
    }

    private func call(_ path: String, body: [String: String]) async throws -> Session {
        var request = URLRequest(url: URL(string: "\(Config.projectURL.absoluteString)/auth/v1/\(path)")!)
        request.httpMethod = "POST"
        request.setValue(Config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw BackendError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        struct Reply: Decodable { let access_token: String; let refresh_token: String; let expires_in: Double }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        return Session(accessToken: reply.access_token, refreshToken: reply.refresh_token,
                       expiresAt: Date().addingTimeInterval(reply.expires_in))
    }
}

/// Minimal Keychain storage for small Codable values.
enum Keychain {
    static func save<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }

    static func delete(key: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key] as CFDictionary)
    }

    static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
