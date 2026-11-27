import AppIntents

/// Opens Companion and starts talking. Used by Siri ("Talk to Companion"), the Action button,
/// and the Lock Screen control.
struct TalkIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to Companion"
    static let description = IntentDescription("Opens Companion and starts a conversation.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult { .result() }
}
