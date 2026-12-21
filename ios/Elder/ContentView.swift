import SwiftUI

/// The whole app is one window: setup the first time only, then the home screen, with guided mode on top
/// when the person agrees to share their screen.
struct ContentView: View {
    /// Set once setup finishes, so setup never runs again.
    @AppStorage("onboarded") private var onboarded = false
    @State private var guiding = false
    @State private var guideTask: String?

    var body: some View {
        let _ = Log.event("screen shown, onboarded = \(onboarded)")
        Group {
            if guiding {
                GuideView(task: guideTask) {
                    guideTask = nil
                    guiding = false
                }
            } else if onboarded {
                HomeView { task in
                    guideTask = task
                    guiding = true
                }
            } else {
                OnboardingView { onboarded = true }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
#if DEBUG
        // Launch with -designPreview talking (or listening, idle, wordmark) to look at one state without a conversation.
        .overlay {
            if let preview = UserDefaults.standard.string(forKey: "designPreview") { DesignPreview(state: preview) }
        }
#endif
    }
}

/// The main screen. The app opens on "Hello" and only listens once the person touches "Let's chat".
struct HomeView: View {
    /// Starts guided mode, with what the person wants to do if the chat already found out.
    let onShareScreen: (String?) -> Void
    @AppStorage("elderName") private var name = ""
    @State private var conversation = Conversation()
    @State private var showingCamera = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // The conversation lives here, above both screens, so it keeps running between them.
        Group {
            if showingCamera {
                CameraScreen(conversation: conversation) { showingCamera = false }
            } else {
                home
            }
        }
        .onAppear {
            conversation.onShareScreen = { onShareScreen($0) }
            Hearing.prepare()
            conversation.prepareOpening(opening)
            conversation.prepareOpening(CameraScreen.question)
            conversation.prepareOpening(DailyChat.opening)
        }
        .onChange(of: conversation.phase) { _, phase in
            if phase == .idle {
                DailyChat.session = nil // the daily chat ends with the conversation
                conversation.prepareOpening(opening)
                conversation.prepareOpening(CameraScreen.question)
            }
        }
        .onChange(of: ReminderInbox.shared.due, initial: true) { _, due in
            // A reminder went off: Ahly says it out loud, even in the middle of a conversation.
            guard let due else { return }
            ReminderInbox.shared.due = nil
            conversation.restart(opening: due, event: "[a reminder went off: \(due)]")
        }
        .onChange(of: ReminderInbox.shared.dailyChatDue, initial: true) { _, due in
            guard due else { return }
            ReminderInbox.shared.dailyChatDue = false
            DailyChat.session = UUID().uuidString
            conversation.restart(opening: DailyChat.opening, event: DailyChat.event)
        }
        .onDisappear { conversation.stop() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { Backend.warmUp() }
            if phase == .background { conversation.stop() }
        }
    }

    private var home: some View {
        let chatting = conversation.phase != .idle
        return AhlyScreen(title: conversation.phase.title(idle: greeting), talking: conversation.phase == .speaking) {
            TileRow {
                Tile.help { onShareScreen(nil) }
                Tile.showMe { showingCamera = true }
            }
            Tile.chat(active: chatting) {
                chatting ? conversation.stop() : conversation.start(opening: opening)
            }
        }
    }

    /// What Ahly says when "Let's chat" is touched. It is fixed, so its voice can be ready before the touch.
    private var opening: String {
        let hello = name.isEmpty ? "Hello!" : "Hello, \(name)!"
        return "\(hello) Do you want some help, or should we chat about your day?"
    }

    private var greeting: String {
        if conversation.lastError != nil { return "Let's try again" }
        return name.isEmpty ? "Hello!" : "Hello, \(name)!"
    }
}

#if DEBUG
private struct DesignPreview: View {
    let state: String

    var body: some View {
        if state == "wordmark" {
            Wordmark()
        } else {
            let phase: Conversation.Phase = state == "talking" ? .speaking : state == "listening" ? .listening : .idle
            AhlyScreen(title: phase.title(idle: "Hello, Teta!"), talking: phase == .speaking) {
                TileRow {
                    Tile.help {}
                    Tile.showMe {}
                }
                Tile.chat(active: phase != .idle) {}
            }
        }
    }
}
#endif
