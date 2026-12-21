import Foundation

enum Config {
    static let projectURL = URL(string: "https://uugmynzffcmunlkumcrr.supabase.co")!
    static let functionsURL = projectURL.appendingPathComponent("functions/v1")
    /// Opens the family app's pairing screen; the invite code is appended. `family://` is taken by iOS.
    static let familyInviteURL = "companionfamily://join?code="
    /// Google OAuth client of type iOS (bundle id com.charbelmoutran.elder), for reading and sending the elder's
    /// Gmail. Empty until it is created in Google Cloud; the email abilities then say email is not set up.
    /// Apple's on-phone speech recognition first, ElevenLabs as the fallback. False sends every utterance to ElevenLabs.
    static let transcribeOnPhone = true
    static let googleClientID = "620680289-1mje62j0m8irihutihocibt5h7ndbk7k.apps.googleusercontent.com"
    /// Public anon key. It is safe to ship in the app; the real API keys stay in Supabase function secrets.
    static let anonKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InV1Z215bnpmZmNtdW5sa3VtY3JyIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTU2NTkwMzYsImV4cCI6MjExMTIzNTAzNn0.NvUWCXhPNHId2ypatDxjCkWIw6VWu9-Cdw0IthoBK8w"
}
