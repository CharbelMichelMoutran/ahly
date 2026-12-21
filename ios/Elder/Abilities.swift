import AVFoundation
import Contacts
import CoreLocation
import MapKit
import MessageUI
import UIKit
import UserNotifications

/// Runs the abilities Claude asks for at the end of a reply. Returns a result line in square brackets for
/// Claude to talk about, or nil when the ability took over the phone (a call, WhatsApp, Maps) and the
/// conversation should end.
enum Abilities {
    static let names: Set<String> = [
        "send_email", "check_email", "send_whatsapp", "call_person", "send_text",
        "set_reminder", "list_reminders", "cancel_reminder", "find_places", "directions", "daily_chat",
    ]

    @MainActor
    static func run(_ name: String, _ input: [String: String]) async -> String? {
        switch name {
        case "send_email", "check_email": await EmailTools.run(name, input)
        case "send_whatsapp": await WhatsApp.open(to: input["to"] ?? "", message: input["message"] ?? "", country: input["country"])
        case "call_person": await Phone.call(input["to"] ?? "", country: input["country"], video: input["video"] == "yes")
        case "send_text": await Texts.send(to: input["to"] ?? "", message: input["message"] ?? "", country: input["country"])
        case "set_reminder": await Reminders.set(input["message"] ?? "", at: input["time"] ?? "", repeating: input["repeat"] ?? "none")
        case "list_reminders": await Reminders.list()
        case "cancel_reminder": await Reminders.cancel(input["which"] ?? "")
        case "find_places": await Places.find(input["query"] ?? "")
        case "directions": await Places.directions(to: input["place"] ?? "")
        case "daily_chat": await DailyChat.update(input["answer"] ?? "no", time: input["time"])
        default: "[\(name) is not available in this version of the app, so nothing was done]"
        }
    }
}

/// Finds people's phone numbers in the contacts and writes them in international form.
enum PhoneBook {
    enum Lookup {
        case number(String)
        case problem(String)
    }

    /// `country` is Claude's guess of where the person's phone is from, when it knows (a daughter in Dubai).
    static func number(for wanted: String, country: String?, ability: String) async -> Lookup {
        guard let raw = await contactNumber(wanted) else {
            return .problem("[\(ability): no phone number found for \"\(wanted)\" in the contacts, so nothing was done. Ask them for the number.]")
        }
        guard let number = international(raw, country: country) else {
            return .problem("[\(ability): the number for \"\(wanted)\" has no country code and does not look like a number from \(country ?? Locale.current.region?.identifier ?? "here"), so nothing was done. Ask which country their phone is from.]")
        }
        return .number(number)
    }

    /// Calling codes for the countries this app is most likely to meet. Others need a + in the contact.
    private static let callingCodes: [String: String] = [
        "US": "1", "CA": "1", "MX": "52", "BR": "55", "AR": "54", "CO": "57", "GB": "44", "IE": "353", "FR": "33",
        "DE": "49", "IT": "39", "ES": "34", "PT": "351", "NL": "31", "BE": "32", "CH": "41", "AT": "43", "SE": "46",
        "NO": "47", "DK": "45", "GR": "30", "PL": "48", "RU": "7", "UA": "380", "TR": "90", "IL": "972", "LB": "961",
        "SY": "963", "JO": "962", "IQ": "964", "SA": "966", "AE": "971", "QA": "974", "KW": "965", "EG": "20",
        "MA": "212", "IN": "91", "PK": "92", "PH": "63", "CN": "86", "JP": "81", "KR": "82", "VN": "84", "AU": "61",
        "NZ": "64", "NG": "234", "ZA": "27", "KE": "254", "ET": "251",
    ]

    /// Digits in international form, without the +. A + or 00 already says the country. Otherwise
    /// the number is read as one from `country`, else from the phone's own region, and nil means it
    /// cannot be told apart.
    static func international(_ raw: String, country: String?) -> String? {
        var digits = raw.filter(\.isNumber)
        if raw.trimmingCharacters(in: .whitespaces).hasPrefix("+") { return digits }
        if digits.hasPrefix("00") { return String(digits.dropFirst(2)) }
        if digits.hasPrefix("011"), digits.count > 10 { return String(digits.dropFirst(3)) } // dialed from the US
        let region = (country ?? Locale.current.region?.identifier ?? "US").uppercased()
        guard let code = callingCodes[region] else { return nil }
        if code == "1" {
            // North American numbers: ten digits, area code never starting with 0 or 1.
            if digits.count == 11, digits.hasPrefix("1") { digits.removeFirst() }
            guard digits.count == 10, let first = digits.first, first != "0", first != "1" else {
                // Someone abroad saved without a +, such as "00961..." typed as "961...".
                return callingCodes.values.contains(where: { $0 != "1" && digits.hasPrefix($0) && digits.count >= $0.count + 7 }) ? digits : nil
            }
            return "1" + digits
        }
        // Already starts with the country's code, such as "9613123456".
        if digits.hasPrefix(code), digits.count >= code.count + 7 { return digits }
        // Most countries dial a leading 0 at home that drops after the country code (Lebanon's "03 ...").
        if digits.hasPrefix("0") { digits.removeFirst() }
        return (6...12).contains(digits.count) ? code + digits : nil
    }

    /// A number as said, else the best match in the contacts, preferring mobile numbers. Returned as written.
    private static func contactNumber(_ wanted: String) async -> String? {
        let wanted = wanted.trimmingCharacters(in: .whitespaces)
        if wanted.filter(\.isNumber).count >= 7 { return wanted }
        guard !wanted.isEmpty, (try? await CNContactStore().requestAccess(for: .contacts)) == true else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey, CNContactPhoneNumbersKey] as [CNKeyDescriptor]
            // "my daughter Rima" still finds Rima: every word of the request is tried as a name.
            let words = Set(wanted.lowercased().split(separator: " ").map(String.init))
            let whole = wanted.lowercased()
            var exact: String?
            var loose: String?
            try? CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, stop in
                let phones = contact.phoneNumbers
                guard let phone = (phones.first { $0.label == CNLabelPhoneNumberMobile || $0.label == CNLabelPhoneNumberiPhone } ?? phones.first)?
                    .value.stringValue else { return }
                let full = "\(contact.givenName) \(contact.familyName)".trimmingCharacters(in: .whitespaces).lowercased()
                let names = [full, contact.givenName.lowercased(), contact.nickname.lowercased()].filter { !$0.isEmpty }
                if names.contains(whole) {
                    exact = phone
                    stop.pointee = true
                } else if loose == nil, names.contains(where: { words.contains($0) || whole.contains($0) }) {
                    loose = phone
                }
            }
            return exact ?? loose
        }.value
    }
}

/// WhatsApp has no API for sending as the person, so Ahly writes the message and opens WhatsApp's own
/// click-to-chat link with it filled in. The person taps Send themselves.
enum WhatsApp {
    @MainActor
    static func open(to wanted: String, message: String, country: String?) async -> String? {
        let number: String
        switch await PhoneBook.number(for: wanted, country: country, ability: "send_whatsapp") {
        case .number(let found): number = found
        case .problem(let line): return line
        }
        var link = URLComponents(string: "https://wa.me/\(number)")!
        link.queryItems = [URLQueryItem(name: "text", value: message)]
        guard let url = link.url, await UIApplication.shared.open(url) else {
            return "[send_whatsapp: WhatsApp could not be opened on this phone, so nothing was sent]"
        }
        return nil
    }
}

/// Phone and FaceTime calls. iOS shows its own box and the person taps Call once.
enum Phone {
    @MainActor
    static func call(_ wanted: String, country: String?, video: Bool) async -> String? {
        let number: String
        switch await PhoneBook.number(for: wanted, country: country, ability: "call_person") {
        case .number(let found): number = found
        case .problem(let line): return line
        }
        guard let url = URL(string: "\(video ? "facetime" : "tel")://+\(number)"), await UIApplication.shared.open(url) else {
            return "[call_person: the phone could not start the call, so nothing was done]"
        }
        return nil
    }
}

/// Text messages through Apple's own Messages box, shown inside Ahly. The person taps Send, and the
/// conversation carries on afterwards.
@MainActor
final class Texts: NSObject, MFMessageComposeViewControllerDelegate {
    private static let shared = Texts()
    private var finished: CheckedContinuation<MessageComposeResult, Never>?

    static func send(to wanted: String, message: String, country: String?) async -> String? {
        guard MFMessageComposeViewController.canSendText() else {
            return "[send_text: this phone cannot send text messages, so nothing was sent]"
        }
        let number: String
        switch await PhoneBook.number(for: wanted, country: country, ability: "send_text") {
        case .number(let found): number = "+" + found
        case .problem(let line): return line
        }
        guard let top = topController() else { return "[send_text: the Messages box could not be shown, so nothing was sent]" }
        let composer = MFMessageComposeViewController()
        composer.recipients = [number]
        composer.body = message
        composer.messageComposeDelegate = shared
        let result = await withCheckedContinuation { continuation in
            shared.finished = continuation
            top.present(composer, animated: true)
        }
        switch result {
        case .sent: return "[send_text: they tapped Send, and the message went to \(wanted)]"
        case .cancelled: return "[send_text: they closed the Messages box without sending, so nothing was sent]"
        default: return "[send_text: the message could not be sent this time]"
        }
    }

    nonisolated func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
        MainActor.assumeIsolated {
            controller.dismiss(animated: true)
            finished?.resume(returning: result)
            finished = nil
        }
    }

    private static func topController() -> UIViewController? {
        var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

/// Reminders are local notifications, which need no server and no paid Apple account. When one goes off
/// and the person opens it, Ahly says it out loud (see `ReminderInbox`).
enum Reminders {
    private static let center = UNUserNotificationCenter.current()

    /// `time` is the phone's local time as yyyy-MM-ddTHH:mm; `repeating` is none, daily or weekly.
    static func set(_ message: String, at time: String, repeating: String) async -> String {
        guard (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true else {
            return "[set_reminder: notifications are turned off for Ahly, so no reminder was set. Offer to look at their screen and guide them to turn them on in Settings.]"
        }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd'T'HH:mm"
        guard let date = parser.date(from: time) else { return "[set_reminder: the time \"\(time)\" was not understood, so nothing was set]" }
        let calendar = Calendar.current
        let parts: Set<Calendar.Component> = switch repeating {
        case "daily": [.hour, .minute]
        case "weekly": [.weekday, .hour, .minute]
        default: [.year, .month, .day, .hour, .minute]
        }
        if repeating == "none", date <= .now { return "[set_reminder: \(time) has already passed, so nothing was set]" }

        let content = UNMutableNotificationContent()
        content.title = "Ahly"
        content.body = message
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: calendar.dateComponents(parts, from: date), repeats: repeating != "none")
        do {
            try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: trigger))
        } catch {
            return "[set_reminder: the reminder could not be set (\(error.localizedDescription))]"
        }
        let when = date.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())
        let how = repeating == "daily" ? ", every day" : repeating == "weekly" ? ", every week" : ""
        return "[set_reminder: set for \(when)\(how): \"\(message)\"]"
    }

    static func list() async -> String {
        let pending = await center.pendingNotificationRequests().filter { $0.identifier != DailyChat.notificationID }
        guard !pending.isEmpty else { return "[list_reminders: no reminders are set]" }
        let lines = pending.compactMap { request -> (Date, String)? in
            guard let trigger = request.trigger as? UNCalendarNotificationTrigger, let next = trigger.nextTriggerDate() else { return nil }
            let how = trigger.repeats ? (trigger.dateComponents.weekday == nil ? " (every day)" : " (every week)") : ""
            return (next, "\"\(request.content.body)\" next on \(next.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))\(how)")
        }.sorted { $0.0 < $1.0 }.map(\.1)
        return "[list_reminders: " + lines.joined(separator: " | ") + "]"
    }

    /// Cancels every reminder whose text contains `which`, or all of them when it is "all".
    static func cancel(_ which: String) async -> String {
        let wanted = which.lowercased().trimmingCharacters(in: .whitespaces)
        let pending = await center.pendingNotificationRequests().filter { $0.identifier != DailyChat.notificationID }
        let matches = pending.filter { wanted == "all" || $0.content.body.lowercased().contains(wanted) }
        guard !matches.isEmpty else { return "[cancel_reminder: no reminder matches \"\(which)\", so nothing was cancelled]" }
        center.removePendingNotificationRequests(withIdentifiers: matches.map(\.identifier))
        return "[cancel_reminder: cancelled " + matches.map { "\"\($0.content.body)\"" }.joined(separator: ", ") + "]"
    }
}

/// The daily memory chat on the phone: the notification at the time she picked, the id of the chat while it
/// runs, and the speech measures sent with each of her turns (see chat/daily.ts on the server).
@MainActor
enum DailyChat {
    static let notificationID = "daily-chat"
    static let opening = "Hello! It's time for our daily chat. How are you feeling today?"
    static let event = "[opened the daily chat notification]"
    /// Set while a daily chat runs; the server groups her turns by it.
    static var session: String?
    /// Speech measured for the turn about to be sent, read once by `Backend.streamReply`.
    static var pendingSpeech: Speech?

    struct Speech: Encodable {
        let words: Int
        let seconds: Double
        let pauses: Int
    }

    /// Measures a turn. Each segment ends with at least half a second of quiet (the last with more), which is
    /// left out, so `seconds` is about the time spent talking and every segment break counts as a pause.
    static func measure(_ segments: [URL], text: String) -> Speech {
        let total = segments.reduce(0.0) { sum, url in
            guard let file = try? AVAudioFile(forReading: url) else { return sum }
            return sum + Double(file.length) / file.fileFormat.sampleRate
        }
        let words = text.split(whereSeparator: \.isWhitespace).count
        return Speech(words: words, seconds: max(0.5, total - 0.5 * Double(segments.count) - 0.7), pauses: max(0, segments.count - 1))
    }

    /// Turns the daily notification on at `time` (HH:mm, local), or off for "no" and "delete".
    static func update(_ answer: String, time: String?) async -> String {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [notificationID])
        guard answer == "yes" else {
            return answer == "delete"
                ? "[daily_chat: turned off, and everything noticed so far was deleted]"
                : "[daily_chat: turned off; no more daily chats]"
        }
        let parts = (time ?? "").split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return "[daily_chat: the time \"\(time ?? "")\" was not understood, so nothing was set. Ask for a time again.]" }
        guard (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true else {
            return "[daily_chat: saved, but notifications are turned off for Ahly, so the phone cannot ring. Offer to look at their screen and guide them to turn them on in Settings.]"
        }
        let content = UNMutableNotificationContent()
        content.title = "Ahly"
        content.body = "Time for our daily chat! Tap here to talk with me."
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: parts[0], minute: parts[1]), repeats: true)
        do {
            try await center.add(UNNotificationRequest(identifier: notificationID, content: content, trigger: trigger))
        } catch {
            return "[daily_chat: the daily notification could not be set (\(error.localizedDescription))]"
        }
        let when = Calendar.current.date(from: DateComponents(hour: parts[0], minute: parts[1]))?.formatted(date: .omitted, time: .shortened) ?? time!
        return "[daily_chat: on; the phone will ring every day at \(when) for our chat]"
    }
}

/// Hears reminders going off. A reminder the person opens, or one that fires while Ahly is on screen,
/// waits in `due` until the home screen says it out loud.
@MainActor @Observable
final class ReminderInbox: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderInbox()
    var due: String?
    /// The daily chat's notification was opened, or rang while Ahly was on screen.
    var dailyChatDue = false

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        await receive(notification.request)
        return [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await receive(response.notification.request)
    }

    private nonisolated func receive(_ request: UNNotificationRequest) async {
        let body = request.content.body
        await MainActor.run {
            if request.identifier == DailyChat.notificationID { dailyChatDue = true } else { due = body }
        }
    }
}

/// Places near the person, from Apple Maps on the phone: no key and no cost.
enum Places {
    static func find(_ query: String) async -> String {
        guard let here = await Location.current() else {
            return "[find_places: the phone's location is not available, so nothing was searched. If they turned location off for Ahly, offer to look at their screen and guide them to turn it on.]"
        }
        let items = await search(query, near: here)
        guard !items.isEmpty else { return "[find_places: nothing found for \"\(query)\" nearby]" }
        let lines = items.prefix(5).enumerated().map { index, item in
            var line = "\(index + 1). \(item.name ?? "Unnamed")"
            if let location = item.placemark.location {
                line += ", \(String(format: "%.1f", location.distance(from: here) / 1609.34)) miles away"
            }
            if let address = address(of: item) { line += ", \(address)" }
            if let phone = item.phoneNumber { line += ", phone \(phone)" }
            return line
        }
        return "[find_places for \"\(query)\", nearest first (opening hours are not included): " + lines.joined(separator: " | ") + "]"
    }

    /// Opens Apple Maps with directions from where the person is to the place.
    @MainActor
    static func directions(to place: String) async -> String? {
        let here = await Location.current()
        guard let item = await search(place, near: here).first else {
            return "[directions: \"\(place)\" was not found, so Maps was not opened]"
        }
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
        return nil
    }

    private static func search(_ query: String, near here: CLLocation?) async -> [MKMapItem] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        if let here { request.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 15_000, longitudinalMeters: 15_000) }
        let items = (try? await MKLocalSearch(request: request).start().mapItems) ?? []
        guard let here else { return items }
        return items.sorted { ($0.placemark.location?.distance(from: here) ?? .infinity) < ($1.placemark.location?.distance(from: here) ?? .infinity) }
    }

    private static func address(of item: MKMapItem) -> String? {
        let mark = item.placemark
        let street = [mark.subThoroughfare, mark.thoroughfare].compactMap { $0 }.joined(separator: " ")
        let parts = [street, mark.locality].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// One location fix, asking for permission the first time.
@MainActor
final class Location: NSObject, CLLocationManagerDelegate {
    private static let shared = Location()
    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation?, Never>] = []

    static func current() async -> CLLocation? {
        await withCheckedContinuation { continuation in
            shared.waiting.append(continuation)
            shared.manager.delegate = shared
            shared.manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            shared.ask()
        }
    }

    private func ask() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization() // the answer arrives in the delegate
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default: finish(nil)
        }
    }

    private func finish(_ location: CLLocation?) {
        let done = waiting
        waiting = []
        done.forEach { $0.resume(returning: location) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { if !waiting.isEmpty, manager.authorizationStatus != .notDetermined { ask() } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated { finish(locations.last) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finish(nil) }
    }
}
