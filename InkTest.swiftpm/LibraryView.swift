import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The open documents. It is visible only if there is more than one, to save space.
struct TabStrip: View {
    @ObservedObject var notebook: Notebook

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(notebook.library.openDocuments) { tab($0).id($0.id) }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
            }
            .onAppear { scroll.scrollTo(notebook.library.current) }
            .onChange(of: notebook.library.current) { _, id in withAnimation { scroll.scrollTo(id) } }
        }
        .background(Look.bar)
    }

    private func tab(_ document: Document) -> some View {
        let isOpen = document.id == notebook.library.current
        return HStack(spacing: 4) {
            Button { notebook.openDocument(document.id) } label: {
                Label(document.name, systemImage: document.icon)
                    .lineLimit(1)
                    .frame(maxWidth: 220)
                    .fontWeight(isOpen ? .semibold : .regular)
            }
            Button("Close \(document.name)", systemImage: "xmark") { notebook.closeTab(document.id) }
                .labelStyle(.iconOnly)
                .imageScale(.small)
                .padding(6)
        }
        .font(.subheadline)
        .foregroundStyle(isOpen ? Look.ink : Color.secondary)
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 3)
        .background(isOpen ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 9))
        .contextMenu {
            if !isOpen {
                Button("Show beside the open document", systemImage: "rectangle.split.2x1") { notebook.setCompanion(document.id) }
            }
            Button("Close", systemImage: "xmark") { notebook.closeTab(document.id) }
        }
    }
}

/// All documents with their first pages, and the search in everything.
struct LibraryView: View {
    @ObservedObject var notebook: Notebook
    @State private var importing = false
    @State private var renaming: Document?
    @State private var newName = ""
    @State private var deleting: Document?
    @State private var words: String
    @State private var found: [Notebook.Found]?
    @Environment(\.dismiss) private var dismiss

    init(notebook: Notebook, words: String = "") {
        self.notebook = notebook
        _words = State(initialValue: words)
    }

    private var documents: [Document] {
        notebook.library.listed.sorted { ($0.opened ?? $0.created) > ($1.opened ?? $1.created) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if words.count > 1 { results } else { covers }
            }
            .background(Look.desk)
            .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search names, textbooks, handwriting and AI notes")
            .task(id: words) {
                found = nil
                guard words.count > 1 else { return }
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                let new = await notebook.find(words)
                if !Task.isCancelled { found = new }
            }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button("New notebook", systemImage: "square.and.pencil") {
                        notebook.addNotebook()
                        dismiss()
                    }
                    Button("Import a PDF or Markdown file", systemImage: "square.and.arrow.down") { importing = true }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .disabled(notebook.importing)
            .overlay {
                if notebook.importing {
                    ProgressView("Importing…")
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .tint(Look.ink)
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.fileTypes) { result in
            switch result {
            case .success(let url):
                Task { if await notebook.importFile(url) { dismiss() } }
            case .failure(let error):
                notebook.message = error.localizedDescription
            }
        }
        .alert("Rename", isPresented: isSet($renaming), presenting: renaming) { document in
            TextField("Name", text: $newName)
            Button("Save") { notebook.rename(document.id, to: newName) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete this document?", isPresented: isSet($deleting), presenting: deleting) { document in
            Button("Delete", role: .destructive) { notebook.deleteDocument(document.id) }
            Button("Cancel", role: .cancel) {}
        } message: { document in
            Text("\"\(document.name)\" and all your notes in it. You cannot undo this.")
        }
        .alert("Ink", isPresented: isSet($notebook.message)) {
            Button("OK") {}
        } message: {
            Text(notebook.message ?? "")
        }
    }

    /// Google Drive and other places in Files do not always know the type of a Markdown file.
    private static let fileTypes: [UTType] = {
        let markdown: [UTType] = ["md", "markdown"].compactMap { UTType(filenameExtension: $0) }
        return [UTType.pdf, .text, .plainText] + markdown
    }()

    // MARK: Covers

    private var covers: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 24, alignment: .bottom)], spacing: 28) {
            ForEach(documents) { cover($0) }
        }
        .padding(24)
    }

    private func cover(_ document: Document) -> some View {
        Button {
            notebook.openDocument(document.id)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                PagePicture(notebook: notebook, page: document.pages[0], width: 200)
                    .overlay(alignment: .leading) {
                        // The back of a notebook. A PDF is only paper.
                        if !document.isPDF { Look.ink.frame(width: 9).clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3)) }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Look.line))
                    .shadow(color: .black.opacity(0.14), radius: 6, y: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(document.name).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 4) {
                        Image(systemName: document.icon)
                        Text(document.pages.count == 1 ? "1 page" : "\(document.pages.count) pages")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if document.id != notebook.library.current {
                Button("Show beside the open document", systemImage: "rectangle.split.2x1") {
                    notebook.setCompanion(document.id)
                    dismiss()
                }
            }
            Button("Rename", systemImage: "pencil") {
                newName = document.name
                renaming = document
            }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = document }
        }
    }

    // MARK: Search

    @ViewBuilder private var results: some View {
        if let found {
            if found.isEmpty {
                ContentUnavailableView.search(text: words).padding(.top, 60)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(found) { hit in
                        Button {
                            if let page = hit.page { notebook.showPage(page) } else { notebook.openDocument(hit.document.id) }
                            dismiss()
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Image(systemName: hit.document.icon).foregroundStyle(Look.ink)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(hit.document.name).fontWeight(.semibold)
                                        if hit.number > 0 { Text("Page \(hit.number)").foregroundStyle(.secondary) }
                                    }
                                    Text(marked(hit.snippet)).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
                .padding(.horizontal, 20)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                .padding(20)
            }
        } else {
            ProgressView().padding(.top, 80)
        }
    }

    /// The found words are bold.
    private func marked(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        if let range = result.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) {
            result[range].font = .callout.bold()
            result[range].foregroundColor = Look.ink
        }
        return result
    }
}

extension Document {
    var icon: String { isPDF ? "book.closed" : "square.and.pencil" }
}

/// True while there is a value. False removes the value.
func isSet<T>(_ value: Binding<T?>) -> Binding<Bool> {
    Binding { value.wrappedValue != nil } set: { if !$0 { value.wrappedValue = nil } }
}
