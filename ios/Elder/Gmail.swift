import AuthenticationServices
import Contacts
import CryptoKit
import UIKit

enum GmailError: LocalizedError {
    case notSetUp, cancelled, needsSignIn, http(Int, String)

    var errorDescription: String? {
        switch self {
        case .notSetUp: "Google sign-in is not set up in this build"
        case .cancelled: "Google sign-in was not finished"
        case .needsSignIn: "Google sign-in has expired"
        case .http(let status, let body): "Gmail HTTP \(status): \(body)"
        }
    }
}

/// The elder's own Gmail, so Ahly can read and send email for them. They sign in with Google once, on the phone.
/// The tokens stay in this phone's Keychain and never reach our server; the phone calls the Gmail API itself.
@MainActor
final class Gmail: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = Gmail()

    struct Mail {
        let from: String
        let to: String
        let subject: String
        let date: String
        let text: String
    }

    private struct Tokens: Codable {
        var access: String
        var refresh: String
        var expiresAt: Date
        var email: String
    }

    private var tokens: Tokens? = Keychain.load(Tokens.self, key: "google.tokens")
    /// Kept alive while the sign-in page is open; iOS closes it if nothing holds on to it.
    private var signInSession: ASWebAuthenticationSession?

    /// The signed-in address, or nil before the first sign-in.
    var address: String? { tokens?.email }

    private static let scopes = "https://www.googleapis.com/auth/gmail.send https://www.googleapis.com/auth/gmail.readonly"
    /// Google's redirect for iOS clients is the client ID reversed, for example com.googleusercontent.apps.123-abc.
    private static var scheme: String {
        "com.googleusercontent.apps." + Config.googleClientID.replacingOccurrences(of: ".apps.googleusercontent.com", with: "")
    }
    private static var redirect: String { "\(scheme):/oauth2redirect" }

    // MARK: Sign-in

    /// Opens Google's sign-in page in a sheet. Uses PKCE, since an app cannot keep a client secret.
    func signIn() async throws {
        guard !Config.googleClientID.isEmpty else { throw GmailError.notSetUp }
        let verifier = Self.randomVerifier()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        var page = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        page.queryItems = [
            URLQueryItem(name: "client_id", value: Config.googleClientID),
            URLQueryItem(name: "redirect_uri", value: Self.redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: page.url!, callbackURLScheme: Self.scheme) { url, error in
                if let url { continuation.resume(returning: url) } else { continuation.resume(throwing: GmailError.cancelled) }
            }
            session.presentationContextProvider = self
            signInSession = session
            session.start()
        }
        signInSession = nil
        guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "code" })?.value else { throw GmailError.cancelled }

        let reply = try await tokenRequest([
            "grant_type": "authorization_code", "code": code, "code_verifier": verifier,
            "redirect_uri": Self.redirect, "client_id": Config.googleClientID,
        ])
        guard let refresh = reply.refresh_token else { throw GmailError.cancelled }
        tokens = Tokens(access: reply.access_token, refresh: refresh, expiresAt: Date().addingTimeInterval(reply.expires_in), email: "")
        struct Profile: Decodable { let emailAddress: String }
        let profile = try JSONDecoder().decode(Profile.self, from: try await api("profile"))
        tokens?.email = profile.emailAddress
        save()
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
        }
    }

    private struct TokenReply: Decodable {
        let access_token: String
        let refresh_token: String?
        let expires_in: Double
    }

    private func tokenRequest(_ fields: [String: String]) async throws -> TokenReply {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw GmailError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        return try JSONDecoder().decode(TokenReply.self, from: data)
    }

    /// A fresh access token. While the Google app is in testing, a refresh token lasts 7 days; after that the
    /// elder signs in again, so an expired one is dropped.
    private func accessToken() async throws -> String {
        guard var tokens else { throw GmailError.needsSignIn }
        if tokens.expiresAt > Date().addingTimeInterval(60) { return tokens.access }
        do {
            let reply = try await tokenRequest(["grant_type": "refresh_token", "refresh_token": tokens.refresh, "client_id": Config.googleClientID])
            tokens.access = reply.access_token
            tokens.expiresAt = Date().addingTimeInterval(reply.expires_in)
            self.tokens = tokens
            save()
            return tokens.access
        } catch GmailError.http(400, _) {
            self.tokens = nil
            save()
            throw GmailError.needsSignIn
        }
    }

    private func save() {
        if let tokens { Keychain.save(tokens, key: "google.tokens") } else { Keychain.delete(key: "google.tokens") }
    }

    // MARK: Gmail API

    private func api(_ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        var url = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/\(path)")!
        if !query.isEmpty { url.queryItems = query }
        var request = URLRequest(url: url.url!)
        request.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw GmailError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        return data
    }

    func send(to: String, subject: String, body: String) async throws {
        let subjectLine = "=?UTF-8?B?\(Data(subject.utf8).base64EncodedString())?="
        let message = "To: \(to)\r\nSubject: \(subjectLine)\r\nMIME-Version: 1.0\r\nContent-Type: text/plain; charset=UTF-8\r\n\r\n\(body)"
        _ = try await api("messages/send", body: try JSONEncoder().encode(["raw": Data(message.utf8).base64URL]))
    }

    /// Finds emails with a Gmail search such as "is:unread" or "from:bank newer_than:7d", newest first.
    func search(_ query: String, max: Int = 5) async throws -> [Mail] {
        struct List: Decodable { struct Ref: Decodable { let id: String }; let messages: [Ref]? }
        let list = try JSONDecoder().decode(List.self, from: try await api("messages", query: [
            URLQueryItem(name: "q", value: query), URLQueryItem(name: "maxResults", value: String(max)),
        ]))
        var mails: [Mail] = []
        for ref in list.messages ?? [] {
            let message = try JSONDecoder().decode(Message.self, from: try await api("messages/\(ref.id)", query: [URLQueryItem(name: "format", value: "full")]))
            let header = { (name: String) in message.payload.headers?.first { $0.name.lowercased() == name }?.value ?? "" }
            let text = message.payload.plainText() ?? message.snippet
            mails.append(Mail(from: header("from"), to: header("to"), subject: header("subject"), date: header("date"),
                              text: String(text.prefix(1200))))
        }
        return mails
    }

    private struct Message: Decodable {
        let snippet: String
        let payload: Part
    }

    private struct Part: Decodable {
        struct Header: Decodable { let name: String; let value: String }
        struct Body: Decodable { let data: String? }
        let mimeType: String?
        let headers: [Header]?
        let body: Body?
        let parts: [Part]?

        /// The first plain-text part, decoded.
        func plainText() -> String? {
            if mimeType == "text/plain", let data = body?.data, let decoded = Data(base64URL: data) {
                return String(decoding: decoded, as: UTF8.self)
            }
            return parts?.lazy.compactMap { $0.plainText() }.first
        }
    }

    private static func randomVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URL
    }
}

/// Runs the email abilities Claude asks for and describes the result as an event Claude reads next.
enum EmailTools {
    @MainActor
    static func run(_ name: String, _ input: [String: String]) async -> String {
        let gmail = Gmail.shared
        do {
            if gmail.address == nil { try await gmail.signIn() }
            return try await perform(name, input, gmail)
        } catch GmailError.needsSignIn {
            do {
                try await gmail.signIn()
                return try await perform(name, input, gmail)
            } catch {
                return event(for: error)
            }
        } catch {
            return event(for: error)
        }
    }

    @MainActor
    private static func perform(_ name: String, _ input: [String: String], _ gmail: Gmail) async throws -> String {
        if name == "check_email" {
            let query = input["query"] ?? "is:unread"
            let mails = try await gmail.search(query)
            guard !mails.isEmpty else { return "[check_email found no emails for \"\(query)\"]" }
            let listed = mails.enumerated().map { index, mail in
                "\(index + 1). From \(mail.from), \(mail.date), subject \"\(mail.subject)\": \(mail.text.replacingOccurrences(of: "\n", with: " "))"
            }
            return "[check_email for \"\(query)\" found \(mails.count), newest first: " + listed.joined(separator: " | ") + "]"
        }
        let wanted = input["to"] ?? ""
        guard let address = await recipient(wanted, gmail) else {
            return "[send_email: no email address found for \"\(wanted)\" in the contacts or past emails, so nothing was sent. Ask them for the address.]"
        }
        try await gmail.send(to: address, subject: input["subject"] ?? "", body: input["body"] ?? "")
        return "[send_email: sent from \(gmail.address ?? "their Gmail") to \(address)]"
    }

    private static func event(for error: Error) -> String {
        switch error {
        case GmailError.notSetUp: "[email is not set up in this version of the app yet, so nothing was done]"
        case GmailError.cancelled: "[the Google sign-in was not finished, so nothing was done]"
        default: "[email did not work this time (\(error.localizedDescription.prefix(200))), so nothing was done]"
        }
    }

    /// Turns a name into an address: as given if it is one, else from the contacts, else from past emails.
    @MainActor
    private static func recipient(_ wanted: String, _ gmail: Gmail) async -> String? {
        let wanted = wanted.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return nil }
        if wanted.contains("@") { return wanted }
        if let fromContacts = await contactEmail(wanted) { return fromContacts }
        // Someone they have written to or heard from, such as "the pharmacy".
        let mails = (try? await gmail.search("from:(\(wanted)) OR to:(\(wanted))", max: 3)) ?? []
        for mail in mails {
            for field in [mail.from, mail.to] where field.lowercased().contains(wanted.lowercased()) {
                return field
            }
        }
        return nil
    }

    private static func contactEmail(_ name: String) async -> String? {
        guard (try? await CNContactStore().requestAccess(for: .contacts)) == true else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey, CNContactEmailAddressesKey] as [CNKeyDescriptor]
            let wanted = name.lowercased()
            var exact: String?
            var loose: String?
            try? CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, stop in
                guard let email = contact.emailAddresses.first?.value as String? else { return }
                let full = "\(contact.givenName) \(contact.familyName)".trimmingCharacters(in: .whitespaces).lowercased()
                let names = [full, contact.givenName.lowercased(), contact.nickname.lowercased()].filter { !$0.isEmpty }
                if names.contains(wanted) {
                    exact = email
                    stop.pointee = true
                } else if loose == nil, names.contains(where: { $0.contains(wanted) || wanted.contains($0) }) {
                    loose = email
                }
            }
            return exact ?? loose
        }.value
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL: String) {
        var text = base64URL.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        self.init(base64Encoded: text)
    }
}
