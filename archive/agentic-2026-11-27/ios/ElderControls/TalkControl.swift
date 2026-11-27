import AppIntents
import SwiftUI
import WidgetKit

/// A Lock Screen and Control Center button that opens Companion. iOS asks for Face ID or the passcode first.
@main
struct ElderControls: WidgetBundle {
    var body: some Widget {
        TalkControl()
    }
}

struct TalkControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.charbelmoutran.elder.talk") {
            ControlWidgetButton(action: TalkIntent()) {
                Label("Talk to me", systemImage: "bubble.left.and.bubble.right.fill")
            }
        }
        .displayName("Talk to Companion")
    }
}
