import PhotosUI
import SwiftUI

struct ContentView: View {
    @StateObject private var notebook = Notebook()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("finger-draws") private var fingerDraws = false
    @AppStorage("navigator") private var navigator = false
    @State private var confirmDelete = false
    @State private var goToPage = false
    @State private var pageNumber = ""
    @State private var shared: SharedFile?
    @State private var pickPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var width: CGFloat = 1000

    enum Sheet: String, Identifiable {
        case library, settings, welcome
        var id: String { rawValue }
    }

    @State private var sheet = Sheet.first

    // The compiler needs too much time for all of this in one expression.
    var body: some View {
        withAlerts
            .onChange(of: notebook.panelOpen) { _, open in
                // A narrow screen has space for only one of them.
                if open, width < 1000 { navigator = false }
            }
            .onChange(of: navigator) { _, open in
                if open, width < 1000 { notebook.panelOpen = false }
            }
            .onChange(of: sheet) { old, _ in
                if old == .welcome { UserDefaults.standard.set(true, forKey: "welcomed") }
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
            .task {
                notebook.loadOptions()
                notebook.backupSoon(after: 1)
            }
            .background { shortcuts }
    }

    private var screen: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if notebook.library.tabs.count > 1 { TabStrip(notebook: notebook) }
                HStack(spacing: 0) {
                    if navigator {
                        NavigatorView(notebook: notebook).frame(width: 264).transition(.move(edge: .leading))
                        Divider()
                    }
                    Workspace(notebook: notebook, fingerDraws: fingerDraws)
                        .overlay { PencilBar(notebook: notebook).padding(.bottom, 12) }
                        .overlay(alignment: .top) { status }
                    if notebook.panelOpen {
                        Divider()
                        AdvisorPanel(notebook: notebook)
                            .frame(width: min(400, max(320, width * 0.36)))
                            .transition(.move(edge: .trailing))
                    }
                }
            }
            .animation(.snappy(duration: 0.25), value: notebook.panelOpen)
            .animation(.snappy(duration: 0.25), value: navigator)
            .background {
                GeometryReader { area in
                    Color.clear
                        .onAppear { width = area.size.width }
                        .onChange(of: area.size.width) { _, new in width = new }
                }
            }
            .ignoresSafeArea(.container, edges: .bottom)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.white, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                pageButtons
                title
                askButtons
            }
        }
    }

    private var withSheets: some View {
        screen
        .tint(Look.ink)
        .preferredColorScheme(.light)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .library: LibraryView(notebook: notebook).largeSheet()
            case .settings: SettingsView(notebook: notebook)
            case .welcome: WelcomeView(notebook: notebook).largeSheet().interactiveDismissDisabled()
            }
        }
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
        .sheet(item: $shared) { ShareSheet(url: $0.url) }
        .photosPicker(isPresented: $pickPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                    notebook.message = "The app could not read this picture."
                    return
                }
                notebook.addPicture(image)
            }
        }
    }

    private var withAlerts: some View {
        withSheets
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
    }

    private var hasMessage: Binding<Bool> {
        // The library shows the message itself while it is open.
        Binding { notebook.message != nil && sheet == nil } set: { if !$0 { notebook.message = nil } }
    }

    @ViewBuilder private var status: some View {
        if let text = notebook.progress {
            HStack(spacing: 10) {
                ProgressView().tint(Look.advisor)
                Text(text).font(.subheadline)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Look.line))
            .padding(.top, 10)
        } else if notebook.picking {
            Text("Draw a circle around the part that you want to ask about")
                .font(.subheadline)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(Look.advisor, in: Capsule())
                .padding(.top, 10)
                .allowsHitTesting(false)
        }
    }

    // MARK: Toolbar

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
                    Text("\(notebook.index + 1) of \(notebook.pages.count)").monospacedDigit().foregroundStyle(.secondary)
                    if notebook.pages[notebook.index].bookmarked == true {
                        Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(.red)
                    }
                }
                .frame(maxWidth: 300)
            }
            .foregroundStyle(Look.ink)
            .accessibilityHint("Goes to a page")
        }
    }

    private var pageButtons: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button("Library", systemImage: "books.vertical") { sheet = .library }
            Button("Pages and contents", systemImage: "sidebar.left") { navigator.toggle() }
            Button("New page", systemImage: "plus") { notebook.addPage() }
        }
    }

    private var askButtons: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if notebook.asking {
                Button("Stop", systemImage: "stop.circle.fill") { notebook.stopAsking() }
                    .tint(Look.advisor)
            } else if notebook.picking {
                Button("Cancel") { notebook.cancelPicking() }
            } else {
                Button("Circle and ask", systemImage: "lasso.and.sparkles") { notebook.pickArea() }
                    .tint(Look.advisor)
                helpMenu
            }
            Button("Conversation", systemImage: notebook.panelOpen ? "bubble.left.and.text.bubble.right.fill" : "bubble.left.and.text.bubble.right") {
                notebook.panelOpen.toggle()
            }
            .tint(Look.advisor)
            moreMenu
        }
    }

    /// A tap helps with the newest work. Touch and hold shows the other kinds of help.
    private var helpMenu: some View {
        Menu {
            Button("Help me continue", systemImage: "sparkles") { notebook.ask(.continue) }
            Button("Give me a hint", systemImage: "lightbulb") { notebook.ask(.hint) }
            Button("Check my work", systemImage: "checkmark.circle") { notebook.ask(.check) }
            Button("Explain this page", systemImage: "text.magnifyingglass") { notebook.ask(.explain) }
            Button("Ask me a question", systemImage: "questionmark.bubble") { notebook.ask(.quiz) }
            Divider()
            Button("Make a study guide", systemImage: "book.pages") { notebook.makeStudyGuide() }
            Toggle("Watch while I write", systemImage: "eye", isOn: $notebook.watching)
        } label: {
            Label("Help", systemImage: "sparkles")
        } primaryAction: {
            notebook.ask(.continue)
        }
        .tint(Look.advisor)
    }

    private var moreMenu: some View {
        Menu("More", systemImage: "ellipsis.circle") {
            Section {
                Button("Insert a photo", systemImage: "photo") { pickPhoto = true }
                Button("Paste", systemImage: "doc.on.clipboard") { notebook.paste() }
                Picker("Paper", systemImage: "square.grid.3x3", selection: Binding { notebook.paper(of: notebook.focusPage) } set: { notebook.setPaper($0) }) {
                    ForEach(Paper.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.menu)
                Button("Bookmark this page", systemImage: "bookmark") { notebook.toggleBookmark(notebook.pages[notebook.index].id) }
            }
            Section {
                Menu("Show beside this", systemImage: "rectangle.split.2x1") {
                    ForEach(notebook.library.listed.filter { $0.id != notebook.library.current }) { document in
                        Button(document.name, systemImage: document.icon) { notebook.setCompanion(document.id) }
                    }
                }
                .disabled(notebook.library.listed.count < 2)
                if notebook.library.companion != nil {
                    Button("Close the second document", systemImage: "rectangle") { notebook.setCompanion(nil) }
                }
            }
            Section {
                Button("Export as PDF", systemImage: "square.and.arrow.up") { shared = notebook.exportPDF().map { SharedFile(url: $0) } }
                Button("Export as text", systemImage: "doc.plaintext") { shared = notebook.exportMarkdown().map { SharedFile(url: $0) } }
            }
            Section {
                Button("Settings", systemImage: "gearshape") { sheet = .settings }
                Button("Delete page", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    .disabled(!notebook.canDeletePage)
            } footer: {
                Text("\(notebook.status). \(notebook.backupStatus)")
            }
        }
    }

    /// For a keyboard. The buttons are not visible.
    private var shortcuts: some View {
        Group {
            Button("Next page") { notebook.showPage(notebook.index + 1) }.keyboardShortcut(.downArrow, modifiers: .command)
            Button("Previous page") { notebook.showPage(notebook.index - 1) }.keyboardShortcut(.upArrow, modifiers: .command)
            Button("Help me continue") { notebook.ask(.continue) }.keyboardShortcut("k", modifiers: .command)
            Button("Circle and ask") { notebook.pickArea() }.keyboardShortcut("l", modifiers: .command)
            Button("Conversation") { notebook.panelOpen.toggle() }.keyboardShortcut("j", modifiers: .command)
            Button("Pages and contents") { navigator.toggle() }.keyboardShortcut("b", modifiers: .command)
            Button("Library and search") { sheet = .library }.keyboardShortcut("f", modifiers: .command)
            Button("New page") { notebook.addPage() }.keyboardShortcut("n", modifiers: .command)
        }
        .opacity(0)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

extension ContentView.Sheet {
    /// The welcome is only for the first start.
    static var first: ContentView.Sheet? {
        #if targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--welcome") { return .welcome }
        if arguments.contains("--library") { return .library }
        if arguments.contains("--settings") { return .settings }
        return nil
        #else
        return UserDefaults.standard.bool(forKey: "welcomed") ? nil : .welcome
        #endif
    }
}

extension Paper {
    var name: String {
        switch self {
        case .ruled: "Lines"
        case .grid: "Squares"
        case .dots: "Dots"
        case .blank: "Blank"
        }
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
