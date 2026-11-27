import MessageUI
import SwiftUI
import UIKit

/// Things Claude can do on the phone within what iOS allows: open other apps, prepare messages,
/// and run the person's Shortcuts. iOS lets no app touch buttons inside another app, so these
/// either open the right screen or hand the last touch to the person.
@MainActor
enum PhoneActions {
    /// Opens another app by its link. Only works while this app is on screen.
    static func open(app name: String, suggestedLink: String?) async -> Bool {
        var links = knownLinks[name.lowercased().trimmingCharacters(in: .whitespaces)].map { [$0] } ?? []
        if let suggestedLink, !suggestedLink.isEmpty { links.append(suggestedLink) }
        for link in links {
            if let url = URL(string: link), await UIApplication.shared.open(url) { return true }
        }
        return false
    }

    /// Links that open common apps. Claude may also suggest a link for apps not listed here.
    private static let knownLinks: [String: String] = [
        "whatsapp": "whatsapp://",
        "messages": "sms:",
        "phone": "tel:",
        "facetime": "facetime://",
        "maps": "maps://",
        "google maps": "comgooglemaps://",
        "youtube": "youtube://",
        "instagram": "instagram://",
        "facebook": "fb://",
        "messenger": "fb-messenger://",
        "photos": "photos-redirect://",
        "music": "music://",
        "calendar": "calshow://",
        "notes": "mobilenotes://",
        "mail": "message://",
        "app store": "itms-apps://",
        "shortcuts": "shortcuts://",
        "candy crush": "candycrushsaga://",
        "safari": "x-web-search://",
    ]

    /// Opens WhatsApp on the chat with this number, with the message already typed. The person touches Send.
    static func whatsApp(to phone: String, text: String) async -> Bool {
        var query = URLComponents(string: "https://wa.me/\(internationalDigits(phone))")!
        query.queryItems = [URLQueryItem(name: "text", value: text)]
        guard let url = query.url else { return false }
        return await UIApplication.shared.open(url)
    }

    /// WhatsApp needs the number with its country code and no plus sign.
    static func internationalDigits(_ phone: String) -> String {
        var digits = phone.filter(\.isNumber)
        if phone.trimmingCharacters(in: .whitespaces).hasPrefix("+") { return digits }
        if digits.hasPrefix("00") { return String(digits.dropFirst(2)) }
        let countryCodes = ["LB": "961", "US": "1", "CA": "1", "FR": "33", "GB": "44", "AE": "971"]
        if let code = countryCodes[Locale.current.region?.identifier ?? "LB"] {
            if digits.hasPrefix("0") { digits.removeFirst() }
            if !digits.hasPrefix(code) || digits.count <= 8 { digits = code + digits }
        }
        return digits
    }
}

/// Runs one of the person's Shortcuts and waits until Shortcuts comes back to this app.
/// Shortcuts can send a message without a Send button, once the person has allowed it the first time.
@MainActor
final class ShortcutRunner {
    static let shared = ShortcutRunner()
    /// Built by ios/Shortcuts/make_companion.py: settings, alarms, timers, photos and silent texts in one shortcut.
    static let companionShortcut = "Companion Tools"

    private var waiting: CheckedContinuation<Bool, Never>?

    /// Each shortcut is marked as set up once the person has added it, so later uses run it straight away.
    func isSetUp(_ name: String) -> Bool { UserDefaults.standard.bool(forKey: "shortcut.\(name)") }
    func setUp(_ name: String, _ ready: Bool) { UserDefaults.standard.set(ready, forKey: "shortcut.\(name)") }

    func run(_ name: String, input: String) async -> Bool {
        var link = URLComponents(string: "shortcuts://x-callback-url/run-shortcut")!
        link.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "input", value: "text"),
            URLQueryItem(name: "text", value: input),
            URLQueryItem(name: "x-success", value: "companion://shortcut-done"),
            URLQueryItem(name: "x-error", value: "companion://shortcut-failed"),
            URLQueryItem(name: "x-cancel", value: "companion://shortcut-failed"),
        ]
        guard let url = link.url, await UIApplication.shared.open(url) else { return false }
        return await withCheckedContinuation { waiting = $0 }
    }

    /// Called when Shortcuts opens companion://shortcut-done or companion://shortcut-failed.
    /// Opening companion://shortcut-installed once, after adding Companion Tools, switches it on.
    func handle(_ url: URL) {
        guard url.scheme == "companion" else { return }
        if url.host == "shortcut-installed" {
            let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "name" }?.value
            setUp(name ?? Self.companionShortcut, true)
            return
        }
        waiting?.resume(returning: url.host == "shortcut-done")
        waiting = nil
    }
}

/// A message Claude wrote, waiting in the system SMS sheet for the person to touch Send.
struct MessageDraft: Identifiable {
    let id = UUID()
    let phone: String
    let body: String
}

/// Wraps the system SMS sheet. The person only has to touch Send. Reports whether the message was sent.
struct MessageComposer: UIViewControllerRepresentable {
    let phone: String
    let body: String
    let onFinish: (Bool) -> Void

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let composer = MFMessageComposeViewController()
        composer.recipients = [phone]
        composer.body = body
        composer.messageComposeDelegate = context.coordinator
        return composer
    }

    func updateUIViewController(_ controller: MFMessageComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let onFinish: (Bool) -> Void
        init(onFinish: @escaping (Bool) -> Void) { self.onFinish = onFinish }

        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            onFinish(result == .sent)
        }
    }
}
