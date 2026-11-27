import BackgroundTasks
import Foundation
import UserNotifications

/// Background refresh without push: a free Apple ID cannot use APNs, so iOS wakes the app
/// when it chooses (often every few hours) and the app posts local notifications for anything new.
enum Refresh {
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: Config.refreshTaskID)
        request.earliestBeginDate = Date().addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Runs in the background: fetch the feed and notify about anything not seen yet.
    static func run() async {
        schedule()
        guard let feed = try? await Backend.feed(), feed.linked else { return }
        await Notifier.notifyNew(feed)
    }
}

/// Remembers what the family member has already been told about, so each alert and each day's
/// first summary notifies once.
enum Notifier {
    private static let defaults = UserDefaults.standard

    static func notifyNew(_ feed: Feed) async {
        let name = feed.elder?.name ?? "Your family member"
        let lastAlert = defaults.integer(forKey: "lastAlertID")
        for alert in (feed.alerts ?? []).filter({ $0.id > lastAlert }).reversed() {
            await post(title: name, body: alert.content, id: "alert-\(alert.id)")
        }
        if let today = feed.days?.first, today.day == Day.today, defaults.string(forKey: "lastSummaryDay") != today.day {
            await post(title: "Today's update from \(name)", body: today.summary, id: "summary-\(today.day)")
        }
        markSeen(feed)
    }

    static func markSeen(_ feed: Feed) {
        if let newest = feed.alerts?.map(\.id).max() { defaults.set(newest, forKey: "lastAlertID") }
        if let today = feed.days?.first, today.day == Day.today { defaults.set(today.day, forKey: "lastSummaryDay") }
    }

    static func reset() {
        defaults.removeObject(forKey: "lastAlertID")
        defaults.removeObject(forKey: "lastSummaryDay")
    }

    private static func post(title: String, body: String, id: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}

/// Day strings from the server ("2026-11-27") are dates in Lebanon.
enum Day {
    static let timeZone = TimeZone(identifier: "Asia/Beirut")!

    private static let parser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static var today: String { parser.string(from: Date()) }

    /// "Today", "Yesterday", or "Tuesday, Nov 24".
    static func label(_ day: String) -> String {
        guard let date = parser.date(from: day) else { return day }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        var style = Date.FormatStyle.dateTime.weekday(.wide).month(.abbreviated).day()
        style.timeZone = timeZone
        return date.formatted(style)
    }
}
