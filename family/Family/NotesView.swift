import SwiftUI

/// Notes for Claude. With "Tell her" on, Claude passes the note on next time the elder opens the app;
/// otherwise Claude only keeps it in mind.
struct NotesView: View {
    @Environment(Store.self) private var store
    @State private var composing = false

    var body: some View {
        NavigationStack {
            List {
                Section {} header: { ScreenTitle("Notes") }
                if store.notes.isEmpty {
                    ContentUnavailableView {
                        Label("No notes yet", systemImage: "note.text")
                    } description: {
                        Text("Tell the companion something useful, like \"She's allergic to penicillin\" or \"Remind her I'll call Sunday\".")
                    } actions: {
                        Button("Write a note") { composing = true }
                    }
                } else {
                    ForEach(store.notes) { NoteRow(note: $0, mine: $0.authorId == store.myID) }
                        .onDelete { offsets in
                            for note in offsets.map({ store.notes[$0] }) where note.authorId == store.myID {
                                Task { await store.deleteNote(note) }
                            }
                        }
                }
            }
            .ahlyScreen("Notes")
            .toolbar {
                Button("Write a note", systemImage: "square.and.pencil") { composing = true }
            }
            .refreshable { await store.refresh() }
            .sheet(isPresented: $composing) { ComposeNote() }
        }
    }
}

private struct NoteRow: View {
    let note: FamilyNote
    let mine: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(note.content)
            HStack(spacing: 8) {
                Text(mine ? "You" : "Family")
                Text(note.createdAt, format: .relative(presentation: .named))
                if note.tellHer {
                    Spacer()
                    if note.deliveredAt != nil {
                        Label("Told her", systemImage: "checkmark.circle.fill").foregroundStyle(Color.terracotta)
                    } else {
                        Label("Will tell her", systemImage: "clock")
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

private struct ComposeNote: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var tellHer = false
    @State private var saving = false
    @FocusState private var focused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Note", text: $text, axis: .vertical)
                        .lineLimit(4...10)
                        .focused($focused)
                } header: {
                    SectionTitle("Note for the companion")
                }
                Section {
                    Toggle("Tell \(store.elderName)", isOn: $tellHer)
                } footer: {
                    Text(tellHer
                         ? "The companion will pass this on the next time \(store.elderName) opens the app."
                         : "The companion keeps this in mind but won't bring it up on its own.")
                }
            }
            .navigationTitle("New note")
            .ahlyBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save note") {
                        Task { saving = true; await store.addNote(trimmed, tellHer: tellHer); dismiss() }
                    }
                    .disabled(trimmed.isEmpty || saving)
                }
            }
            .onAppear { focused = true }
        }
    }
}
