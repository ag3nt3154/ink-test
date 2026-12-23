import SwiftUI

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
        .background(Color(white: 0.95))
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
        .foregroundStyle(isOpen ? Color.primary : Color.secondary)
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 3)
        .background(isOpen ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 9))
    }
}

/// The list of all documents, where the user makes, imports, renames and deletes them.
struct LibraryView: View {
    @ObservedObject var notebook: Notebook
    @State private var importing = false
    @State private var renaming: Document?
    @State private var newName = ""
    @State private var deleting: Document?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(notebook.library.documents) { document in
                row(document)
            }
            .navigationTitle("Documents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button("New notebook") {
                        notebook.addNotebook()
                        dismiss()
                    }
                    Button("Import PDF") { importing = true }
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
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let url):
                Task { if await notebook.importPDF(url) { dismiss() } }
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

    private func row(_ document: Document) -> some View {
        Button {
            notebook.openDocument(document.id)
            dismiss()
        } label: {
            HStack {
                Label(document.name, systemImage: document.icon)
                Spacer()
                Text(document.pages.count == 1 ? "1 page" : "\(document.pages.count) pages")
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.primary)
        .swipeActions { actions(document) }
        .contextMenu { actions(document) }
    }

    @ViewBuilder
    private func actions(_ document: Document) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = document }
        Button("Rename", systemImage: "pencil") {
            newName = document.name
            renaming = document
        }
    }
}

extension Document {
    var icon: String { isPDF ? "book.closed" : "square.and.pencil" }
}

/// True while there is a value. False removes the value.
func isSet<T>(_ value: Binding<T?>) -> Binding<Bool> {
    Binding { value.wrappedValue != nil } set: { if !$0 { value.wrappedValue = nil } }
}
