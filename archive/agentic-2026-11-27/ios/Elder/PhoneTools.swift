import AVFoundation
import CoreLocation
import EventKit
import UIKit
import UserNotifications

/// Carries out Claude's tools that run on the phone and return a result for Claude to say.
/// Each result is an event in square brackets that goes back to Claude as the next message.
@MainActor
enum PhoneTools {
    /// Runs one tool, or returns nil when the tool is not one of these.
    static func run(_ action: Backend.Action, contacts: [ContactBook.Entry]) async -> String? {
        switch action.name {
        case "facetime":
            guard let contact = ContactBook.find(action["name"], in: contacts) else { return "[could not find that contact]" }
            let opened = await open("facetime://" + contact.phone.filter { $0.isNumber || $0 == "+" })
            return opened ? "[FaceTime is asking them to touch Call]" : "[FaceTime could not be opened]"
        case "send_latest_photo":
            guard let contact = ContactBook.find(action["name"], in: contacts) else { return "[could not find that contact]" }
            return await companionShortcut("send_latest_photo", value: "", phone: contact.phone)
        case "set_reminder":
            return await Reminders.set(text: action["text"], at: action["time"], repeat: action["repeat"])
        case "list_reminders":
            return await Reminders.list()
        case "cancel_reminder":
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [action["id"]])
            return "[reminder cancelled]"
        case "set_alarm":
            return await companionShortcut("alarm", value: action["time"], label: action["label"])
        case "start_timer":
            return await companionShortcut("timer", value: action["minutes"])
        case "read_calendar":
            return await CalendarEvents.read(from: action["from"], to: action["to"])
        case "add_calendar_event":
            return await CalendarEvents.add(title: action["title"], start: action["start"], minutes: Int(action["minutes"]) ?? 60, place: action["place"])
        case "add_to_list":
            return await Lists.add(action.list("items"), to: action["list"])
        case "read_list":
            return await Lists.read(action["list"])
        case "where_am_i":
            guard let place = await Place.current() else { return "[the location could not be found: permission may be missing]" }
            return "[they are at: \(place.address)]"
        case "phone_status":
            UIDevice.current.isBatteryMonitoringEnabled = true
            let level = Int((UIDevice.current.batteryLevel * 100).rounded())
            let charging = [.charging, .full].contains(UIDevice.current.batteryState)
            return level < 0 ? "[the battery level is unknown]" : "[battery \(level)%, \(charging ? "charging" : "not charging")]"
        case "change_setting":
            return await changeSetting(action["setting"], to: action["value"])
        case "home":
            return await companionShortcut("home", value: action["scene"])
        case "play_music":
            return await playMusic(action["search"], source: action["source"])
        default:
            return nil
        }
    }

    private static func open(_ link: String) async -> Bool {
        guard let url = URL(string: link) else { return false }
        return await UIApplication.shared.open(url)
    }

    // MARK: - Settings and the Companion shortcut

    /// Brightness and the flashlight work from the app itself; the rest goes through the Companion shortcut.
    private static func changeSetting(_ setting: String, to value: String) async -> String {
        let on = ["on", "true", "1", "yes"].contains(value.lowercased())
        switch setting {
        case "brightness":
            guard let percent = Double(value) else { return "[brightness needs a number]" }
            UIScreen.main.brightness = max(0.05, min(1, percent / 100))
            return "[brightness set to \(Int(percent))%]"
        case "flashlight":
            guard let torch = AVCaptureDevice.default(for: .video), torch.hasTorch, (try? torch.lockForConfiguration()) != nil else {
                return "[the flashlight could not be switched]"
            }
            torch.torchMode = on ? .on : .off
            torch.unlockForConfiguration()
            return "[flashlight \(on ? "on" : "off"); it stays on while this app is open]"
        case "volume":
            // The shortcut's Set Volume action takes a number from 0 to 1.
            guard let percent = Double(value) else { return "[volume needs a number]" }
            return await companionShortcut("volume", value: String(max(0, min(1, percent / 100))))
        default:
            // Each switch is its own command, such as wifi_on, so every branch in the shortcut has one action.
            return await companionShortcut("\(setting)_\(on ? "on" : "off")", value: "")
        }
    }

    /// Runs the person's "Companion" shortcut with one command. It must have been added once (see the setup steps).
    static func companionShortcut(_ command: String, value: String, label: String = "", phone: String = "") async -> String {
        let runner = ShortcutRunner.shared
        guard runner.isSetUp(ShortcutRunner.companionShortcut) else {
            return "[this needs the Companion shortcut, which is not on this phone yet; offer to guide them in Settings instead]"
        }
        let input = ["command": command, "value": value, "label": label, "phone": phone]
        let json = (try? String(data: JSONEncoder().encode(input), encoding: .utf8)) ?? ""
        let done = await runner.run(ShortcutRunner.companionShortcut, input: json)
        if !done { runner.setUp(ShortcutRunner.companionShortcut, false) }
        return done ? "[done: \(command) \(value)]" : "[the Companion shortcut did not run]"
    }

    // MARK: - Music

    private static func playMusic(_ search: String, source: String) async -> String {
        var query = URLComponents()
        query.queryItems = [URLQueryItem(name: source == "apple_music" ? "term" : "search_query", value: search)]
        let encoded = query.percentEncodedQuery ?? ""
        let links = source == "apple_music"
            ? ["https://music.apple.com/search?\(encoded)"]
            : ["youtube://results?\(encoded)", "https://www.youtube.com/results?\(encoded)"]
        for link in links where await open(link) {
            return "[\(source == "apple_music" ? "Apple Music" : "YouTube") is open on the search for \(search); they touch the first result to play]"
        }
        return "[music could not be opened]"
    }
}

// MARK: - Reminders that ring and open a conversation

@MainActor
enum Reminders {
    static func set(text: String, at time: String, repeat repetition: String) async -> String {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true else {
            return "[notifications are not allowed, so the reminder cannot ring]"
        }
        guard let date = LocalTime.parse(time) else { return "[the time was not understood]" }
        let calendar = Calendar.current
        let parts: Set<Calendar.Component> = switch repetition {
        case "daily": [.hour, .minute]
        case "weekly": [.weekday, .hour, .minute]
        default: [.year, .month, .day, .hour, .minute]
        }
        let trigger = UNCalendarNotificationTrigger(dateMatching: calendar.dateComponents(parts, from: date),
                                                    repeats: repetition == "daily" || repetition == "weekly")
        let content = UNMutableNotificationContent()
        content.title = text
        content.body = "Touch to talk"
        content.sound = .defaultCritical
        content.userInfo = ["reminder": text]
        let id = UUID().uuidString
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        return "[reminder set: \(text) at \(time), repeat \(repetition), id \(id)]"
    }

    static func list() async -> String {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        guard !pending.isEmpty else { return "[no reminders are set]" }
        let lines = pending.map { request -> String in
            let next = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate().map(LocalTime.format) ?? "?"
            let repeats = request.trigger?.repeats == true ? "repeats" : "once"
            return "\(request.content.title) next at \(next), \(repeats), id \(request.identifier)"
        }
        return "[reminders: " + lines.joined(separator: "; ") + "]"
    }
}

// MARK: - Calendar and lists

@MainActor
enum CalendarEvents {
    static let store = EKEventStore()

    static func read(from: String, to: String) async -> String {
        guard (try? await store.requestFullAccessToEvents()) == true else { return "[calendar access was not allowed]" }
        guard let start = LocalTime.parse(from), let end = LocalTime.parse(to) else { return "[the times were not understood]" }
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
        guard !events.isEmpty else { return "[nothing in the calendar then]" }
        let lines = events.map { event in
            let place = event.location.map { " at \($0)" } ?? ""
            return "\(event.title ?? "event") \(event.isAllDay ? "all day" : LocalTime.format(event.startDate))\(place)"
        }
        return "[calendar: " + lines.joined(separator: "; ") + "]"
    }

    static func add(title: String, start: String, minutes: Int, place: String) async -> String {
        guard (try? await store.requestFullAccessToEvents()) == true else { return "[calendar access was not allowed]" }
        guard let startDate = LocalTime.parse(start) else { return "[the time was not understood]" }
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = startDate
        event.endDate = startDate.addingTimeInterval(TimeInterval(minutes * 60))
        event.location = place.isEmpty ? nil : place
        event.calendar = store.defaultCalendarForNewEvents
        event.addAlarm(EKAlarm(relativeOffset: -3600))
        do {
            try store.save(event, span: .thisEvent)
            return "[added to the calendar: \(title) at \(start), with a reminder one hour before]"
        } catch {
            return "[the event could not be saved]"
        }
    }
}

@MainActor
enum Lists {
    static func add(_ items: [String], to listName: String) async -> String {
        let store = CalendarEvents.store
        guard (try? await store.requestFullAccessToReminders()) == true else { return "[reminders access was not allowed]" }
        guard let list = find(listName) ?? store.defaultCalendarForNewReminders() else { return "[no list was found]" }
        for item in items {
            let reminder = EKReminder(eventStore: store)
            reminder.title = item
            reminder.calendar = list
            try? store.save(reminder, commit: false)
        }
        try? store.commit()
        return "[added to the list \(list.title): \(items.joined(separator: ", "))]"
    }

    static func read(_ listName: String) async -> String {
        let store = CalendarEvents.store
        guard (try? await store.requestFullAccessToReminders()) == true else { return "[reminders access was not allowed]" }
        guard let list = find(listName) ?? store.defaultCalendarForNewReminders() else { return "[no list was found]" }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: [list])
        let titles: [String] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).compactMap(\.title))
            }
        }
        return titles.isEmpty ? "[the list \(list.title) is empty]" : "[the list \(list.title): \(titles.joined(separator: ", "))]"
    }

    /// Matches "Shopping" to a list called "Shopping list" or "Courses", whichever exists.
    private static func find(_ name: String) -> EKCalendar? {
        let lists = CalendarEvents.store.calendars(for: .reminder)
        let wanted = name.lowercased()
        guard !wanted.isEmpty else { return nil }
        return lists.first { $0.title.lowercased() == wanted }
            ?? lists.first { $0.title.lowercased().contains(wanted) || wanted.contains($0.title.lowercased()) }
    }
}

// MARK: - Where the person is

@MainActor
final class Place {
    let address: String
    let mapLink: String

    private init(address: String, mapLink: String) {
        self.address = address
        self.mapLink = mapLink
    }

    static func current() async -> Place? {
        guard let location = await LocationRequest().run() else { return nil }
        let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first
        let parts = [placemark?.name, placemark?.subLocality, placemark?.locality].compactMap { $0 }
        let coordinate = location.coordinate
        return Place(address: parts.isEmpty ? "an unknown street" : parts.joined(separator: ", "),
                     mapLink: "https://maps.apple.com/?ll=\(coordinate.latitude),\(coordinate.longitude)")
    }
}

/// Asks for permission if needed, then gets one location fix.
@MainActor
private final class LocationRequest: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation?, Never>?

    func run() async -> CLLocation? {
        await withCheckedContinuation { continuation in
            waiting = continuation
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                manager.requestLocation()
            }
        }
    }

    private func finish(_ location: CLLocation?) {
        waiting?.resume(returning: location)
        waiting = nil
        manager.delegate = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
            case .denied, .restricted: finish(nil)
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated { finish(locations.last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finish(nil) }
    }
}

// MARK: - Times

/// Claude passes local times like 2026-11-27T20:00.
enum LocalTime {
    static func parse(_ text: String) -> Date? {
        for format in ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    static func format(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEEE yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
