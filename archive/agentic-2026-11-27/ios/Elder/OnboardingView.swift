import SwiftUI

struct OnboardingView: View {
    let onFinish: () -> Void
    @State private var onboarding = Onboarding()

    var body: some View {
        Group {
            switch onboarding.stage {
            case .hello:
                HelloView()
            case .talking, .finished:
                VStack(spacing: 40) {
                    Spacer()
                    Orb(phase: onboarding.phase)
                    Caption(text: onboarding.caption)
                    Spacer()
                }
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

/// The first thing the person ever sees: "hello" written in from left to right, like a new Mac saying hello.
private struct HelloView: View {
    @State private var reveal: CGFloat = 0
    @State private var settled = false

    var body: some View {
        Text("hello")
            .font(.custom("SnellRoundhand-Bold", size: 120, relativeTo: .largeTitle))
            .foregroundStyle(
                LinearGradient(colors: [Theme.accent, Theme.warm], startPoint: .leading, endPoint: .trailing)
            )
            .mask(alignment: .leading) {
                GeometryReader { geometry in
                    Rectangle()
                        .frame(width: geometry.size.width * reveal)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .scaleEffect(settled ? 1 : 0.92)
            .shadow(color: Theme.accent.opacity(settled ? 0.35 : 0), radius: 24)
            .environment(\.layoutDirection, .leftToRight) // keeps "leading" meaning the left edge
            .onAppear {
                withAnimation(.easeInOut(duration: 2.4)) { reveal = 1 }
                withAnimation(.easeOut(duration: 3).delay(0.6)) { settled = true }
            }
            .accessibilityLabel("hello")
    }
}
