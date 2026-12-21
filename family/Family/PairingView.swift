import SwiftUI

/// First screen: enter the 6-digit code from the invite SMS, or try the labeled demo.
struct PairingView: View {
    @Environment(Store.self) private var store
    @State private var code = ""
    @State private var name = ""
    @State private var busy = false
    @FocusState private var focused: Field?

    private enum Field { case code, name }

    private var canJoin: Bool { code.count == 6 && !name.trimmingCharacters(in: .whitespaces).isEmpty && !busy }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                } header: {
                    Wordmark().padding(.top, 8)
                }
                Section {} header: { ScreenTitle("Join your family") }
                Section {
                    LabeledContent("Code") {
                        TextField("6 digits", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                            .multilineTextAlignment(.trailing)
                            .font(.title3.monospacedDigit())
                            .focused($focused, equals: .code)
                            .onChange(of: code) { _, new in code = String(new.filter(\.isNumber).prefix(6)) }
                    }
                    LabeledContent("Your name") {
                        TextField("For example Rima", text: $name)
                            .textContentType(.givenName)
                            .multilineTextAlignment(.trailing)
                            .focused($focused, equals: .name)
                    }
                } header: {
                    SectionTitle("Enter the code from the SMS")
                } footer: {
                    Text("Your family member's companion sent you this code. It works once and lasts 7 days. They will be told that you joined.")
                }

                if let error = store.error {
                    Section { Text(error).foregroundStyle(Color.deepRed) }
                }

                Section {
                    Button {
                        Task { busy = true; await store.join(code: code, name: name.trimmingCharacters(in: .whitespaces)); busy = false }
                    } label: {
                        HStack {
                            Text("Join")
                            if busy { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(!canJoin)
                }

                Section {
                    Button("Try the demo") {
                        Task { busy = true; await store.joinDemo(name: name.trimmingCharacters(in: .whitespaces)); busy = false }
                    }
                    .disabled(busy)
                } footer: {
                    Text("Shows Hoda, a demo elder with 30 days of simulated updates. No real person.")
                }
            }
            .ahlyScreen("Join your family")
            .onAppear { code = store.pendingCode; focused = code.isEmpty ? .code : .name }
            .onChange(of: store.pendingCode) { _, new in if !new.isEmpty { code = new; focused = .name } }
        }
    }
}
