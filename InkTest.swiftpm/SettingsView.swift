import SwiftUI

struct SettingsView: View {
    @ObservedObject var notebook: Notebook
    @AppStorage("finger-draws") private var fingerDraws = false
    @AppStorage(NoteStyle.sizeKey) private var noteSize = Int(NoteStyle.fontSize)
    @State private var connecting = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LearnerFields(notebook: notebook)
                } header: {
                    Text("You")
                } footer: {
                    Text("\"Guide me\" gives questions and small hints. \"Tell me\" gives the full solution.")
                }

                Section {
                    Toggle("Watch while I write", isOn: $notebook.watching)
                    Toggle("Read my handwriting in the background", isOn: $notebook.learner.reads)
                    if let options = notebook.options {
                        LabeledContent("Model for answers") { ModelMenu(notebook: notebook, options: options) }
                    }
                    if let model = notebook.lastModel { LabeledContent("Last answer", value: model) }
                } header: {
                    Text("Advisor")
                } footer: {
                    Text("Watch: after a pause, the advisor looks at your new ink. It shows a small green sign beside the line only if "
                        + "something is wrong or important. Reading makes your handwriting ready for the search, for Summarize and "
                        + "as context. Both use your Claude plan.")
                }

                if !notebook.learner.facts.isEmpty {
                    Section {
                        ForEach(notebook.learner.facts, id: \.self) { Text($0).font(.callout) }
                            .onDelete { notebook.learner.facts.remove(atOffsets: $0) }
                    } header: {
                        Text("The advisor remembers")
                    } footer: {
                        Text("Swipe to the left to delete.")
                    }
                }

                Section("Writing") {
                    Toggle("Finger draws", isOn: $fingerDraws)
                    Picker("Size of the AI notes", selection: $noteSize) {
                        ForEach(NoteStyle.sizes, id: \.self) { Text("\($0) points").tag($0) }
                    }
                }

                Section("PC and backup") {
                    Button("PC connection") { connecting = true }
                    LabeledContent("Backup", value: notebook.backupStatus)
                    Button("Restore pages from the PC") {
                        dismiss()
                        Task { await notebook.restore() }
                    }
                    .disabled(notebook.restoring)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Look.ink)
        .onChange(of: noteSize) { notebook.showAllNotes() }
        .sheet(isPresented: $connecting) {
            ConnectionView(connection: notebook.connection) { notebook.connection = $0 }
        }
    }
}

/// What the advisor must know about the user.
struct LearnerFields: View {
    @ObservedObject var notebook: Notebook

    var body: some View {
        TextField(
            "What do you study, and why? What do you know already?", text: $notebook.learner.about, axis: .vertical
        )
        .lineLimit(2...6)
        Picker("How the advisor helps", selection: $notebook.learner.style) {
            ForEach(Learner.Style.allCases, id: \.self) { Text($0.name).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

/// The first start.
struct WelcomeView: View {
    @ObservedObject var notebook: Notebook
    @State private var connecting = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your notebook, with an advisor beside you")
                        .font(.system(.largeTitle, design: .serif, weight: .semibold))
                        .foregroundStyle(Look.ink)
                    Text("You write with the Pencil. The advisor writes in green.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                row("lasso.and.sparkles", "Circle and ask", "Draw a circle around your work or a paragraph. Send it to the AI, or let it explain. The answer appears below it, on the lines.")
                row("sparkles", "Send the page", "Tap the stars. The advisor sees what you need: an answer, a check of your work, or a hint. You can also write what you want.")
                row("list.bullet.clipboard", "Summarize", "Make a clean copy of all your notes in this document. It keeps your content and the correct answers, and adds nothing. It goes into the wiki on your PC too. Your own notes stay as they are.")
                row("bubble.left.and.text.bubble.right", "Discuss", "Open the conversation at the side, and talk about the page in front of you.")

                VStack(alignment: .leading, spacing: 12) {
                    LearnerFields(notebook: notebook)
                    Toggle(isOn: $notebook.watching) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Watch while I write")
                            Text("After a pause, the advisor looks at your new ink. A small green sign shows a mistake or an idea. This uses more of your Claude plan.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(16)
                .background(Look.bar, in: RoundedRectangle(cornerRadius: 14))
            }
            .padding(32)
        }
        // Always visible, also on a small sheet.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Button(notebook.connection.isComplete ? "PC connection is set" : "Connect to the PC", systemImage: "desktopcomputer") { connecting = true }
                Spacer()
                Button { dismiss() } label: { Text("Start").fontWeight(.semibold).padding(.horizontal, 22).padding(.vertical, 4) }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 16)
            .background(Color.white)
            .overlay(alignment: .top) { Divider() }
        }
        .tint(Look.ink)
        .background(Color.white)
        .sheet(isPresented: $connecting) {
            ConnectionView(connection: notebook.connection) { notebook.connection = $0 }
        }
    }

    private func row(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon).font(.title2).foregroundStyle(Look.advisor).frame(width: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary)
            }
        }
    }
}
