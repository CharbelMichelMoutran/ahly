import Foundation
import Observation
import UserNotifications

/// App state: whether this phone is linked to an elder, and the latest feed and notes.
@MainActor @Observable
final class Store {
    enum Phase { case loading, unlinked, linked }

    var phase: Phase = .loading
    var feed: Feed?
    var link: Link?
    var notes: [FamilyNote] = []
    var myID: String?
    var error: String?
    /// Code from a `companionfamily://join?code=` link, shown prefilled on the pairing screen.
    var pendingCode = ""

    var elderName: String { feed?.elder?.name ?? "your family member" }

    func refresh() async {
        do {
            let feed = try await Backend.feed()
            self.feed = feed
            guard feed.linked, let elderID = feed.elder?.id else { phase = .unlinked; return }
            async let link = Backend.myLink()
            async let notes = Backend.notes(elderID: elderID)
            async let myID = Auth.shared.userID()
            (self.link, self.notes, self.myID) = try await (link, notes, myID)
            phase = .linked
            error = nil
            Notifier.markSeen(feed)
        } catch {
            self.error = error.localizedDescription
            if phase == .loading { phase = .unlinked }
        }
    }

    func join(code: String, name: String) async {
        do {
            try await Backend.join(code: code, name: name)
            await linked()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func joinDemo(name: String) async {
        do {
            try await Backend.joinDemo(name: name)
            await linked()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func linked() async {
        pendingCode = ""
        error = nil
        await refresh()
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        Refresh.schedule()
    }

    func addNote(_ content: String, tellHer: Bool) async {
        guard let elderID = feed?.elder?.id else { return }
        do {
            try await Backend.addNote(content, tellHer: tellHer, elderID: elderID)
            notes = try await Backend.notes(elderID: elderID)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func deleteNote(_ note: FamilyNote) async {
        do {
            try await Backend.deleteNote(id: note.id)
            notes.removeAll { $0.id == note.id }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func rename(_ name: String) async {
        guard let elderID = feed?.elder?.id else { return }
        do {
            try await Backend.rename(name, elderID: elderID)
            link = try await Backend.myLink()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func createInvite() async -> String? {
        guard let elderID = feed?.elder?.id else { return nil }
        do {
            return try await Backend.createInvite(elderID: elderID)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func unlink() async {
        guard let elderID = feed?.elder?.id else { return }
        do {
            try await Backend.unlink(elderID: elderID)
            await Auth.shared.signOut()
            feed = nil; link = nil; notes = []
            Notifier.reset()
            phase = .unlinked
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Reads the code out of `companionfamily://join?code=123456`.
    func open(_ url: URL) {
        guard url.scheme == "companionfamily", url.host == "join",
              let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                  .queryItems?.first(where: { $0.name == "code" })?.value else { return }
        pendingCode = String(code.filter(\.isNumber).prefix(6))
    }
}
