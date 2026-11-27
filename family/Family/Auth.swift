import Foundation
import Security

/// Signs the family member in anonymously with Supabase. The invite code is what ties this
/// anonymous user to an elder; losing the phone means being invited again.
actor Auth {
    static let shared = Auth()

    private struct Session: Codable {
        let accessToken: String
        let refreshToken: String
        let expiresAt: Date
        let userID: String
    }

    private var session: Session? = Keychain.load(Session.self, key: "supabase.session")

    /// Returns a valid user access token, signing up or refreshing as needed.
    func accessToken() async throws -> String {
        if let session, session.expiresAt > Date().addingTimeInterval(60) { return session.accessToken }
        if let session {
            return try await store(call("token?grant_type=refresh_token", body: ["refresh_token": session.refreshToken]))
        }
        return try await store(call("signup", body: [:]))
    }

    func userID() async throws -> String {
        _ = try await accessToken()
        return session!.userID
    }

    /// Forgets this anonymous user, so the next call starts fresh. Used after unlinking.
    func signOut() {
        session = nil
        Keychain.delete(key: "supabase.session")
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
        try Backend.check(response, data)
        struct Reply: Decodable {
            struct User: Decodable { let id: String }
            let access_token: String; let refresh_token: String; let expires_in: Double; let user: User
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        return Session(accessToken: reply.access_token, refreshToken: reply.refresh_token,
                       expiresAt: Date().addingTimeInterval(reply.expires_in), userID: reply.user.id)
    }
}

/// Minimal Keychain storage for small Codable values.
enum Keychain {
    static func save<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        delete(key: key)
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        SecItemAdd(item as CFDictionary, nil)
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

    static func delete(key: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
        SecItemDelete(query as CFDictionary)
    }
}
