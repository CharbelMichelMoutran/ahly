import Foundation

enum Config {
    static let projectURL = URL(string: "https://uugmynzffcmunlkumcrr.supabase.co")!
    static let functionsURL = projectURL.appendingPathComponent("functions/v1")
    static let restURL = projectURL.appendingPathComponent("rest/v1")
    /// Link sent with invites. The elder app's onboarding SMS uses the same format.
    static func inviteURL(code: String) -> URL { URL(string: "companionfamily://join?code=\(code)")! }
    /// Background refresh task, also listed in Info.plist.
    static let refreshTaskID = "com.charbelmoutran.family.refresh"
    /// Public anon key. It is safe to ship in the app; the real API keys stay in Supabase function secrets.
    static let anonKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InV1Z215bnpmZmNtdW5sa3VtY3JyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTU2NTkwMzYsImV4cCI6MjExMTIzNTAzNn0.NvUWCXhPNHId2ypatDxjCkWIw6VWu9-Cdw0IthoBK8w"
}
