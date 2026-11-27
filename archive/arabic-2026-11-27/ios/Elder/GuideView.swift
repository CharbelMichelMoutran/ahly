import ReplayKit
import SwiftUI

/// The guided mode screen. Claude asks what the person wants to do, then asks them to share their screen.
struct GuideView: View {
    var task: String?
    let onClose: () -> Void
    @State private var guide = Guide()

    var body: some View {
        VStack(spacing: 32) {
            Spacer()
            Orb(phase: guide.phase)
            Caption(text: guide.caption)
            Spacer()
            if guide.stage == .startSharing && !guide.sharing {
                ShareScreenButton()
                    .padding(.horizontal, 24)
            }
            Button {
                guide.stop()
            } label: {
                Text("خلص، شكراً")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 72)
                    .background(Theme.accent.opacity(0.12), in: .rect(cornerRadius: 24))
            }
            .padding(.horizontal, 24)
            .accessibilityLabel("Stop helping")
            if let error = guide.lastError {
                Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal)
            }
        }
        .padding(.bottom, 32)
        .onAppear {
            guide.onFinish = onClose
            guide.start(task: task)
        }
    }
}

/// A big button that opens the system "Start Broadcast" sheet with our extension already chosen.
/// iOS only offers that sheet through its own small picker button, so the big button presses it.
struct ShareScreenButton: View {
    @State private var picker: RPSystemBroadcastPickerView = {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.preferredExtension = GuideLink.extensionBundleID
        picker.showsMicrophoneButton = false
        return picker
    }()

    var body: some View {
        Button {
            picker.subviews.compactMap { $0 as? UIButton }.first?.sendActions(for: .touchUpInside)
        } label: {
            Text("فرجيني شاشتك")
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 96)
                .background(Theme.accent, in: .rect(cornerRadius: 28))
        }
        .background(PickerHost(picker: picker).frame(width: 1, height: 1).opacity(0.01))
        .accessibilityLabel("Share my screen")
    }
}

private struct PickerHost: UIViewRepresentable {
    let picker: RPSystemBroadcastPickerView
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView { picker }
    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
