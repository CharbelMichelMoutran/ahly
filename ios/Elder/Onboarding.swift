import AVFoundation
import Contacts
import MessageUI
import Observation

/// First-launch setup, spoken by Ahly. It runs once: the app remembers it finished and never repeats it.
/// The app owns the step order and the iOS permission prompts; Claude explains each prompt before it
/// appears and reads the person's answers.
@MainActor
@Observable
final class Onboarding {
    enum Stage { case hello, talking, finished }

    struct Invite: Identifiable {
        let id = UUID()
        let phone: String
        let body: String
    }

    private(set) var stage: Stage = .hello
    private(set) var phase: Conversation.Phase = .idle
    private(set) var caption = ""
    var invite: Invite?

    @ObservationIgnored private let recorder = Recorder()
    @ObservationIgnored private let speaker = Speaker()
    @ObservationIgnored private var transcript: [ChatMessage] = []
    @ObservationIgnored private var inviteDismissed: CheckedContinuation<Void, Never>?
    @ObservationIgnored private let phoneLanguage = Locale.preferredLanguages.first ?? "en"

    func run() async {
        try? await Task.sleep(for: .seconds(4.5)) // let the "ahly" wordmark write itself
        stage = .talking
        try? AudioSession.activate()

        await step("welcome", listen: false)
        _ = await AVAudioApplication.requestRecordPermission()
        if let name = (await step("name"))?.name {
            UserDefaults.standard.set(name, forKey: "elderName")
        }

        let family = await step("family")
        let contact = await findContact(named: (family?.familyNameSpellings ?? []) + [family?.familyName].compactMap { $0 })
        var context = ["contact_found": contact == nil ? "no" : "yes"]
        if let contact {
            context["contact_name"] = contact.name
            context["contact_phone"] = contact.phone
        }
        let confirmation = await step("family_confirm", context: context)

        if let contact, confirmation?.familyConfirmed == true, MFMessageComposeViewController.canSendText() {
            await step("invite", listen: false, context: ["family_name": contact.name])
            await presentInvite(to: contact.phone)
        }
        await step("done", listen: false)
        stage = .finished
    }

    func inviteFinished() {
        invite = nil
        inviteDismissed?.resume()
        inviteDismissed = nil
    }

    /// Runs one step: Claude speaks, the app listens, until Claude marks the step complete.
    /// After a few unclear answers the step moves on, so onboarding never traps the person.
    @discardableResult
    private func step(_ name: String, listen: Bool = true, context: [String: String] = [:]) async -> Backend.OnboardingReply? {
        var heard: String?
        var context = context
        context["phone_language"] = phoneLanguage

        for _ in 0..<4 {
            phase = .thinking
            let reply: Backend.OnboardingReply
            do {
                reply = try await Backend.onboard(.init(step: name, heard: heard, context: context, transcript: transcript))
            } catch {
                print("Onboarding step \(name) failed:", error)
                return nil
            }
            transcript.append(ChatMessage(role: "assistant", content: reply.say))
            await say(reply.say)
            if reply.complete || !listen { return reply }

            phase = .listening
            let utterance = try? await recorder.recordUtterance()
            phase = .thinking
            heard = ""
            if let utterance, let text = try? await Backend.transcribe(fileURL: utterance) {
                Log.event("onboarding heard: \(text)")
                heard = text
                caption = text
                transcript.append(ChatMessage(role: "user", content: text))
            }
        }
        return nil
    }

    private func say(_ text: String) async {
        caption = text
        guard let audio = try? await Backend.speech(for: text) else { return }
        phase = .speaking
        await speaker.play(audio)
    }

    /// Looks the family member up under each likely spelling, for example "سامي" and "Sami".
    private func findContact(named names: [String]) async -> (name: String, phone: String)? {
        let store = CNContactStore()
        guard (try? await store.requestAccess(for: .contacts)) == true else { return nil }
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactPhoneNumbersKey] as [CNKeyDescriptor]
        for name in names where !name.isEmpty {
            let predicate = CNContact.predicateForContacts(matchingName: name)
            let matches = (try? store.unifiedContacts(matching: predicate, keysToFetch: keys)) ?? []
            if let match = matches.first(where: { !$0.phoneNumbers.isEmpty }) {
                let fullName = "\(match.givenName) \(match.familyName)".trimmingCharacters(in: .whitespaces)
                return (fullName, match.phoneNumbers[0].value.stringValue)
            }
        }
        return nil
    }

    private func presentInvite(to phone: String) async {
        let link = await inviteCode().map { "\(Config.familyInviteURL)\($0)\nCode: \($0)" } ?? ""
        let body = "Hi! I have Ahly on my phone now, an AI companion that keeps me company. Get the family app to stay close to me: \(link)"
        await withCheckedContinuation { continuation in
            inviteDismissed = continuation
            invite = Invite(phone: phone, body: body)
        }
    }

    /// Asks the server for a one-time 6-digit code that links the family app to this elder.
    private func inviteCode() async -> String? {
        var request = URLRequest(url: Config.projectURL.appendingPathComponent("rest/v1/rpc/create_invite"))
        request.httpMethod = "POST"
        request.setValue(Config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(await Auth.shared.accessToken())", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{}".utf8)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(String.self, from: data)
    }
}
