import SwiftUI

struct ContentView: View {
    @StateObject private var notebook = Notebook()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("finger-draws") private var fingerDraws = false
    @AppStorage(NoteStyle.sizeKey) private var noteSize = Int(NoteStyle.fontSize)
    @State private var confirmDelete = false
    @State private var showLibrary = false
    @State private var goToPage = false
    @State private var pageNumber = ""
    @State private var pdf: SharedFile?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if notebook.library.tabs.count > 1 { TabStrip(notebook: notebook) }
                CanvasView(view: notebook.view, fingerDraws: fingerDraws)
                    .overlay { WindowsView(notebook: notebook, fingerDraws: fingerDraws) }
                    .overlay { PencilBar(notebook: notebook).padding(.bottom, 12) }
            }
                .ignoresSafeArea(edges: .bottom)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    pageButtons
                    title
                    askButtons
                }
        }
        .preferredColorScheme(.light)
        .sheet(isPresented: $showLibrary) { LibraryView(notebook: notebook) }
        .sheet(isPresented: $notebook.needsConnection) {
            ConnectionView(connection: notebook.connection) { notebook.connection = $0 }
        }
        .sheet(item: $notebook.editing) { note in
            NoteEditor(note: note) { title, text in
                notebook.saveNote(note, title: title, text: text)
            } delete: {
                notebook.deleteNote(note.id)
            }
        }
        .sheet(item: $pdf) { ShareSheet(url: $0.url) }
        .alert("Go to page", isPresented: $goToPage) {
            TextField("1 to \(notebook.pages.count)", text: $pageNumber)
                .keyboardType(.numberPad)
            Button("Go") {
                if let number = Int(pageNumber) { notebook.showPage(number - 1) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete this page?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { notebook.deletePage() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You cannot undo this.")
        }
        .alert("Ink", isPresented: hasMessage) {
            Button("OK") {}
        } message: {
            Text(notebook.message ?? "")
        }
        .onChange(of: scenePhase) { _, phase in
            // The system can stop the app at any time after it leaves the screen.
            if phase != .active { notebook.saveNow() }
            if phase == .active {
                notebook.loadOptions()
                notebook.backupSoon(after: 1)
            }
            if phase == .background { notebook.backupInBackground() }
        }
        .onChange(of: noteSize) { notebook.showAllNotes() }
        .task {
            notebook.loadOptions()
            notebook.backupSoon(after: 1)
        }
    }

    private var hasMessage: Binding<Bool> {
        // The document list shows the message itself while it is open.
        Binding { notebook.message != nil && !showLibrary } set: { if !$0 { notebook.message = nil } }
    }

    private var title: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Button {
                pageNumber = ""
                goToPage = true
            } label: {
                HStack(spacing: 6) {
                    // With more than one tab, the name is on the tab.
                    if notebook.library.tabs.count == 1 {
                        Text(notebook.library.document.name).fontWeight(.semibold).lineLimit(1)
                    }
                    Text("\(notebook.index + 1) of \(notebook.pages.count)").monospacedDigit()
                }
                .frame(maxWidth: 300)
            }
            .foregroundStyle(.primary)
            .accessibilityHint("Goes to a page")
        }
    }

    private var pageButtons: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button("Documents", systemImage: "books.vertical") { showLibrary = true }
            Button("Previous page", systemImage: "chevron.left") {
                notebook.showPage(notebook.index - 1)
            }
            .disabled(notebook.index == 0)
            Button("Next page", systemImage: "chevron.right") {
                notebook.showPage(notebook.index + 1)
            }
            .disabled(notebook.index == notebook.pages.count - 1)
            Button("New page", systemImage: "plus") { notebook.addPage() }
        }
    }

    private var askButtons: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if notebook.asking {
                ProgressView()
            } else if notebook.picking {
                Button("Cancel") { notebook.cancelPicking() }
            } else {
                if let options = notebook.options { modelMenu(options) }
                Button("Select", systemImage: "lasso") { notebook.pickArea() }
                Button("Continue") { notebook.ask(.continue) }
            }
            Menu("More", systemImage: "ellipsis.circle") {
                Text(notebook.status)
                Text(notebook.backupStatus)
                if let model = notebook.lastModel { Text("Last answer: \(model)") }
                Button("Paste ink", systemImage: "doc.on.clipboard") { notebook.paste() }
                Toggle("Finger draws", isOn: $fingerDraws)
                Picker("AI note size", systemImage: "textformat.size", selection: $noteSize) {
                    ForEach(NoteStyle.sizes, id: \.self) { Text("\($0) points").tag($0) }
                }
                .pickerStyle(.menu)
                Button("Export PDF", systemImage: "square.and.arrow.up") {
                    pdf = notebook.exportPDF().map { SharedFile(url: $0) }
                }
                Button("PC connection", systemImage: "desktopcomputer") {
                    notebook.needsConnection = true
                }
                Button("Restore pages from PC", systemImage: "arrow.down.doc") {
                    Task { await notebook.restore() }
                }
                .disabled(notebook.restoring)
                Button("Delete page", systemImage: "trash", role: .destructive) {
                    confirmDelete = true
                }
                .disabled(!notebook.canDeletePage)
            }
        }
    }
}

extension ContentView {
    private func modelMenu(_ options: AIOptions) -> some View {
        let model = options.model(for: notebook.model)
        let effort = options.effort(for: notebook.effort)
        return Menu("\(model.name) · \(effort.name)") {
            Picker("Model", selection: Binding { model.id } set: { notebook.model = $0 }) {
                ForEach(options.models) { Text($0.name).tag($0.id) }
            }
            Picker("Effort", selection: Binding { effort.id } set: { notebook.effort = $0 }) {
                ForEach(options.efforts) { Text($0.name).tag($0.id) }
            }
        }
        .pickerStyle(.inline)
    }
}

struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct NoteEditor: View {
    let save: (String, String) -> Void
    let delete: () -> Void
    @State private var title: String
    @State private var text: String
    @Environment(\.dismiss) private var dismiss

    init(note: AINote, save: @escaping (String, String) -> Void, delete: @escaping () -> Void) {
        self.save = save
        self.delete = delete
        _title = State(initialValue: note.title ?? "")
        _text = State(initialValue: note.text)
    }

    var body: some View {
        NavigationStack {
            VStack {
                TextField("Title", text: $title)
                Divider()
                TextEditor(text: $text)
            }
                .font(.system(.body, design: .serif))
                .padding()
                .navigationTitle("AI note")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        Button("Delete", role: .destructive) {
                            delete()
                            dismiss()
                        }
                        Button("Copy") { UIPasteboard.general.string = title.isEmpty ? text : "\(title)\n\(text)" }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            save(title.trimmingCharacters(in: .whitespacesAndNewlines), text)
                            dismiss()
                        }
                        .disabled(text.isEmpty)
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ConnectionView: View {
    @State var connection: Connection
    let save: (Connection) -> Void
    @State private var result = ""
    @State private var testing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Address, for example 192.168.1.20:8765", text: $connection.address)
                        .keyboardType(.numbersAndPunctuation)
                    TextField("Pairing code", text: $connection.code)
                } footer: {
                    Text("Start the ink server on the PC. It shows the address and the pairing code.")
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                Section {
                    Button("Test connection") { test() }
                        .disabled(testing || !connection.isComplete)
                    if !result.isEmpty { Text(result) }
                }
            }
            .navigationTitle("PC connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { store() }
                }
            }
        }
    }

    private func store() {
        connection.address = connection.address.trimmingCharacters(in: .whitespaces)
        connection.code = connection.code.trimmingCharacters(in: .whitespaces)
        save(connection)
        if connection.save() {
            dismiss()
        } else {
            result = "The iPad could not store the code. It works until you close the app."
        }
    }

    private func test() {
        testing = true
        result = "Testing…"
        let client = connection.client
        Task {
            defer { testing = false }
            do {
                try await client.check()
                result = "The connection works."
            } catch {
                result = error.localizedDescription
            }
        }
    }
}
