import ReplayKit
import SwiftUI

/// The guided mode screen. Ahly asks for permission to see the screen each time, then guides step by step.
struct GuideView: View {
    var task: String?
    let onClose: () -> Void
    @State private var guide = Guide()

    var body: some View {
        AhlyScreen(title: title, talking: guide.phase == .speaking) {
            if guide.stage == .startSharing && !guide.sharing {
                TileRow {
                    ShareScreenTile()
                    stopTile
                }
            } else {
                stopTile
            }
        }
        .onAppear {
            guide.onFinish = onClose
            guide.start(task: task)
        }
    }

    private var stopTile: Tile {
        Tile(label: "Stop\nhelping", icon: "stop.fill", fill: Theme.deepRed, textColor: .white,
             iconCircle: .white.opacity(0.22), iconColor: .white, wide: !(guide.stage == .startSharing && !guide.sharing)) {
            guide.stop()
        }
    }

    private var title: String {
        if guide.lastError != nil { return "Let's try again" }
        return guide.phase.title(idle: "Let's look together")
    }
}

/// A big button that opens the system "Start Broadcast" sheet with our extension already chosen.
/// iOS only offers that sheet through its own small picker button, so the big button presses it.
struct ShareScreenTile: View {
    @State private var picker: RPSystemBroadcastPickerView = {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.preferredExtension = GuideLink.extensionBundleID
        picker.showsMicrophoneButton = false
        return picker
    }()

    var body: some View {
        Tile(label: "Share my\nscreen", icon: "iphone", fill: Theme.terracotta, textColor: .white,
             iconCircle: .white.opacity(0.22), iconColor: .white) {
            picker.subviews.compactMap { $0 as? UIButton }.first?.sendActions(for: .touchUpInside)
        }
        .background(PickerHost(picker: picker).frame(width: 1, height: 1).opacity(0.01))
    }
}

private struct PickerHost: UIViewRepresentable {
    let picker: RPSystemBroadcastPickerView
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView { picker }
    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
