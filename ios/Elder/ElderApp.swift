import SwiftUI
import UserNotifications

@main
struct ElderApp: App {
    init() {
        // Set before launch finishes, so a reminder tapped while the app was closed still reaches Ahly.
        UNUserNotificationCenter.current().delegate = ReminderInbox.shared
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
