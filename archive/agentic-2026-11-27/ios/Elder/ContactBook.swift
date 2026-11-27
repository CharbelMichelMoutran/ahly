import Contacts

/// Reads the phone's contacts so Claude can find people itself, for example the contact saved as "Mama".
/// Only names go to Claude; phone numbers stay on the phone.
enum ContactBook {
    struct Entry: Sendable {
        let name: String
        let phone: String
    }

    static func all() async -> [Entry] {
        guard (try? await CNContactStore().requestAccess(for: .contacts)) == true else { return [] }
        return await Task.detached(priority: .userInitiated) {
            let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey,
                        CNContactOrganizationNameKey, CNContactPhoneNumbersKey] as [CNKeyDescriptor]
            var entries: [Entry] = []
            try? CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
                guard let phone = contact.phoneNumbers.first?.value.stringValue else { return }
                var name = "\(contact.givenName) \(contact.familyName)".trimmingCharacters(in: .whitespaces)
                if name.isEmpty { name = contact.organizationName }
                if !contact.nickname.isEmpty { name += " (\(contact.nickname))" }
                if !name.isEmpty { entries.append(Entry(name: name, phone: phone)) }
            }
            return entries
        }.value
    }

    /// The event sent back to Claude after it asks to look up contacts.
    static func event(_ entries: [Entry]) -> String {
        guard !entries.isEmpty else { return "[the contacts could not be read: there are none, or permission was not given]" }
        return "[names saved in the phone's contacts: " + entries.prefix(1000).map(\.name).joined(separator: "; ") + "]"
    }

    /// Finds the contact Claude named, by exact name first, then by a looser match.
    static func find(_ name: String, in entries: [Entry]) -> Entry? {
        let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { return nil }
        return entries.first { $0.name.lowercased() == wanted }
            ?? entries.first { $0.name.lowercased().contains(wanted) || wanted.contains($0.name.lowercased()) }
    }
}
