import Foundation

enum Config {
    static let projectURL = URL(string: "https://uugmynzffcmunlkumcrr.supabase.co")!
    static let functionsURL = projectURL.appendingPathComponent("functions/v1")
    /// Opens the family app's pairing screen; the invite code is appended. `family://` is taken by iOS.
    static let familyInviteURL = "companionfamily://join?code="
    /// iCloud link to the "Companion Tools" shortcut (ios/Shortcuts), shared once by the owner. Opening it shows one Add Shortcut button.
    /// Empty until the owner shares the shortcut.
    static let messagesShortcutLink = ""
    /// Public anon key. It is safe to ship in the app; the real API keys stay in Supabase function secrets.
    static let anonKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InV1Z215bnpmZmNtdW5sa3VtY3JyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTU2NTkwMzYsImV4cCI6MjExMTIzNTAzNn0.NvUWCXhPNHId2ypatDxjCkWIw6VWu9-Cdw0IthoBK8w"
}
