import SwiftUI

/// Your name, inviting another family member, and unlinking.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @State private var name = ""
    @State private var invite: String?
    @State private var creatingInvite = false
    @State private var confirmUnlink = false

    var body: some View {
        NavigationStack {
            Form {
                Section {} header: { ScreenTitle("Settings") }
                Section {
                    TextField("Your name", text: $name)
                        .textContentType(.givenName)
                        .onSubmit { Task { await store.rename(name.trimmingCharacters(in: .whitespaces)) } }
                } header: {
                    SectionTitle("Your name")
                } footer: {
                    Text("The companion uses this name when it passes on your notes.")
                }

                Section {
                    if let invite {
                        LabeledContent("Code", value: invite).font(.title3.monospacedDigit())
                        ShareLink("Send invite", item: Config.inviteURL(code: invite),
                                  message: Text("Join me on the Ahly Family app to follow \(store.elderName)'s updates. Code: \(invite)"))
                    } else {
                        Button {
                            Task { creatingInvite = true; invite = await store.createInvite(); creatingInvite = false }
                        } label: {
                            HStack {
                                Text("Invite another family member")
                                if creatingInvite { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(creatingInvite)
                    }
                } header: {
                    SectionTitle("Family")
                } footer: {
                    Text("The code works once and lasts 7 days. \(store.elderName) will be told when someone new joins.")
                }

                if let error = store.error {
                    Section { Text(error).foregroundStyle(Color.deepRed) }
                }

                Section {
                    Button("Unlink from \(store.elderName)", role: .destructive) { confirmUnlink = true }
                        .foregroundStyle(Color.deepRed)
                } footer: {
                    Text("You'll need a new invite code to link again.")
                }
            }
            .ahlyScreen("Settings")
            .onAppear { name = store.link?.name ?? "" }
            .confirmationDialog("Unlink from \(store.elderName)?", isPresented: $confirmUnlink, titleVisibility: .visible) {
                Button("Unlink from \(store.elderName)", role: .destructive) { Task { await store.unlink() } }
            } message: {
                Text("You'll stop receiving updates. To link again, you'll need a new invite code.")
            }
        }
    }
}
