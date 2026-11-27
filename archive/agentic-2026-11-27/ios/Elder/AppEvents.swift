import AppIntents
import Foundation
import UserNotifications

/// Things that happen outside a conversation and should start one: a reminder ringing, an iPhone automation
/// (for example a morning check-in), or Siri. The conversation picks up `pending` and starts with it as an event.
@MainActor
@Observable
final class AppEvents {
    static let shared = AppEvents()
    var pending: String?

    /// companion://talk?event=morning%20check-in starts a conversation with "[morning check-in]".
    func handle(_ url: URL) -> Bool {
        guard url.scheme == "companion", url.host == "talk" else { return false }
        let event = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "event" }?.value
        pending = "[\(event ?? "opened the app")]"
        return true
    }
}

/// Shows reminders even while the app is open, and starts a conversation when one rings or is touched.
final class NotificationHandler: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationHandler()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        await start(from: notification)
        return [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await start(from: response.notification)
    }

    @MainActor
    private func start(from notification: UNNotification) {
        guard let text = notification.request.content.userInfo["reminder"] as? String else { return }
        AppEvents.shared.pending = "[a reminder you set is ringing now: \(text)]"
    }
}

/// For iPhone automations: "Tell Companion" opens the app and starts a conversation about what happened,
/// for example "morning check-in" or "battery is low".
struct TellCompanionIntent: AppIntent {
    static let title: LocalizedStringResource = "Tell Companion"
    static let description = IntentDescription("Opens Companion and starts a conversation about something that just happened.")
    static let openAppWhenRun = true

    @Parameter(title: "What happened")
    var event: String

    @MainActor
    func perform() async throws -> some IntentResult {
        AppEvents.shared.pending = "[\(event)]"
        return .result()
    }
}

struct CompanionShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TalkIntent(), phrases: ["Talk to \(.applicationName)", "Open \(.applicationName)"],
                    shortTitle: "Talk", systemImageName: "bubble.left.and.bubble.right.fill")
        AppShortcut(intent: TellCompanionIntent(), phrases: ["Tell \(.applicationName)"],
                    shortTitle: "Tell Companion", systemImageName: "bell.fill")
    }
}
