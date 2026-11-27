import SwiftUI
import UserNotifications

@main
struct ElderApp: App {
    init() {
        UNUserNotificationCenter.current().delegate = NotificationHandler.shared
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(\.layoutDirection, .rightToLeft)
                .onOpenURL { url in
                    if !AppEvents.shared.handle(url) { ShortcutRunner.shared.handle(url) }
                }
        }
    }
}
