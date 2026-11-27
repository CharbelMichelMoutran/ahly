import SwiftUI

/// Placeholder interface for v1: one face, large captions, one button when the conversation has ended.
/// The real UI is designed after the first prototype talks.
struct ContentView: View {
    @AppStorage("onboarded") private var onboarded = false
    @State private var justOnboarded = false
    @State private var guiding = false
    @State private var guideTask: String?
    @State private var afterGuide = false

    var body: some View {
        let _ = Log.event("screen shown, onboarded = \(onboarded)")
        ZStack {
            Theme.background.ignoresSafeArea()
            if guiding {
                GuideView(task: guideTask) {
                    afterGuide = true
                    guideTask = nil
                    guiding = false
                }
            } else if onboarded {
                // Right after onboarding or guided mode Claude has just spoken, so the conversation starts by listening.
                ConversationView(openingEvent: justOnboarded || afterGuide ? nil : "[opened the app]") { task in
                    guideTask = task
                    guiding = true
                }
            } else {
                OnboardingView {
                    justOnboarded = true
                    onboarded = true
                }
            }
        }
    }
}

struct ConversationView: View {
    let openingEvent: String?
    /// Opens guided mode, with the task when Claude already knows it.
    let onAskForPhoneHelp: (String?) -> Void
    @State private var conversation = Conversation()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 40) {
            Spacer()
            Orb(phase: conversation.phase)
            Caption(text: conversation.caption)
            Spacer()
            if conversation.phase == .idle {
                Button {
                    conversation.start(event: "[pressed the talk button]")
                } label: {
                    Text("Talk to me")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 96)
                        .background(Theme.accent, in: .rect(cornerRadius: 28))
                }
                .padding(.horizontal, 24)
                .accessibilityLabel("Talk to me")
            }
            Button { onAskForPhoneHelp(nil) } label: {
                Text("Help with my phone")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .background(Theme.accent.opacity(0.12), in: .rect(cornerRadius: 24))
            }
            .padding(.horizontal, 24)
            .accessibilityLabel("Help me with my phone")
            if let error = conversation.lastError {
                Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal)
            }
        }
        .padding(.bottom, 32)
        .onAppear { conversation.onStartGuide = { onAskForPhoneHelp($0) } }
        .onChange(of: AppEvents.shared.pending, initial: true) { _, event in
            guard let event else { return }
            AppEvents.shared.pending = nil
            conversation.begin(with: event)
        }
        .fullScreenCover(item: $conversation.camera, onDismiss: { conversation.photoFinished(nil) }) { _ in
            CameraView { conversation.photoFinished($0) }
        }
        .sheet(item: $conversation.draft, onDismiss: { conversation.draftFinished(sent: false) }) { draft in
            MessageComposer(phone: draft.phone, body: draft.body) { conversation.draftFinished(sent: $0) }
                .ignoresSafeArea()
        }
        .onDisappear { conversation.stop() }
        .onChange(of: scenePhase, initial: true) { _, newPhase in
            if newPhase == .active { conversation.start(event: openingEvent) }
        }
    }
}

enum Theme {
    static let background = Color(red: 0.98, green: 0.95, blue: 0.90)
    static let accent = Color(red: 0.80, green: 0.45, blue: 0.30)
    static let warm = Color(red: 0.85, green: 0.65, blue: 0.35)
}

struct Caption: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 30, weight: .medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(.black.opacity(0.8))
            .padding(.horizontal, 24)
            .frame(minHeight: 160)
    }
}

/// A soft circle that breathes while listening and pulses while speaking.
struct Orb: View {
    let phase: Conversation.Phase
    @State private var animate = false

    var body: some View {
        Circle()
            .fill(color.gradient)
            .frame(width: 200, height: 200)
            .scaleEffect(animate ? scale : 1)
            .animation(.easeInOut(duration: duration).repeatForever(autoreverses: true), value: animate)
            .onAppear { animate = true }
            .accessibilityHidden(true)
    }

    private var color: Color {
        switch phase {
        case .idle: Color(red: 0.75, green: 0.70, blue: 0.65)
        case .listening: Color(red: 0.35, green: 0.60, blue: 0.55)
        case .thinking: Theme.warm
        case .speaking: Theme.accent
        }
    }
    private var scale: CGFloat { phase == .idle ? 1 : (phase == .speaking ? 1.12 : 1.06) }
    private var duration: Double { phase == .speaking ? 0.5 : 1.4 }
}
