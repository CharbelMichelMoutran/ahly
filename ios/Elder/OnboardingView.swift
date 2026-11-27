import MessageUI
import SwiftUI

struct OnboardingView: View {
    let onFinish: () -> Void
    @State private var onboarding = Onboarding()

    var body: some View {
        Group {
            switch onboarding.stage {
            case .hello:
                Wordmark()
            case .talking, .finished:
                AhlyScreen(title: onboarding.phase.title(idle: "Hello!"), talking: onboarding.phase == .speaking) {}
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.8), value: onboarding.stage == .hello)
        .task {
            await onboarding.run()
            onFinish()
        }
        .sheet(item: $onboarding.invite, onDismiss: onboarding.inviteFinished) { invite in
            MessageComposer(phone: invite.phone, body: invite.body) { _ in onboarding.inviteFinished() }
                .ignoresSafeArea()
        }
    }
}

/// Wraps the system SMS sheet. The person only has to touch Send. Reports whether the message was sent.
struct MessageComposer: UIViewControllerRepresentable {
    let phone: String
    let body: String
    let onFinish: (Bool) -> Void

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let composer = MFMessageComposeViewController()
        composer.recipients = [phone]
        composer.body = body
        composer.messageComposeDelegate = context.coordinator
        return composer
    }

    func updateUIViewController(_ controller: MFMessageComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let onFinish: (Bool) -> Void
        init(onFinish: @escaping (Bool) -> Void) { self.onFinish = onFinish }

        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            onFinish(result == .sent)
        }
    }
}
