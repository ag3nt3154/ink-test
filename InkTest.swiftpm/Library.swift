import CoreGraphics
import Foundation

struct AINote: Codable, Identifiable, Equatable {
    var id = UUID()
    /// A few words. Notes from version 0.8 and older have none.
    var title: String?
    var text: String
    var x: Double
    var y: Double

    /// The title and the text, to copy them.
    var fullText: String { [title, text].compactMap { $0 }.joined(separator: "\n") }
}

struct Page: Codable, Identifiable, Equatable {
    var id = UUID()
    var created = Date()
    var notes: [AINote] = []
    /// When the user sent the last Continue that got an answer. Newer ink is new for the next one.
    var answered: Date?
    /// The page number in the imported PDF, from 0. Nil is a page with lines.
    var pdfPage: Int?
}

/// A notebook or an imported PDF.
struct Document: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = "Notebook"
    var created = Date()
    var isPDF = false
    var pages = [Page()]
    /// The page that the user looked at last.
    var index = 0

    /// The backup of a document has only its pages and their order. Each page has its own backup.
    var outline: Document {
        var copy = self
        copy.index = 0
        copy.pages = pages.map { Page(id: $0.id, created: $0.created, pdfPage: $0.pdfPage) }
        return copy
    }

    /// The name, but with no characters that a file name cannot have.
    var fileName: String {
        let parts = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.newlines))
        let result = parts.joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return result.isEmpty ? "Notebook" : String(result.prefix(80))
    }
}

/// All documents, and the open tabs. There is always one document and one open tab.
struct Library: Codable, Equatable {
    private(set) var documents: [Document]
    private(set) var tabs: [UUID] = []
    private(set) var current: UUID

    init(_ documents: [Document] = []) {
        self.documents = documents
        current = documents.first?.id ?? UUID()
        repair()
    }

    /// Reads a saved library. Version 0.7 and older saved only a list of pages.
    init(data: Data) throws {
        if let pages = try? JSONDecoder().decode([Page].self, from: data) {
            self.init(pages.isEmpty ? [] : [Document(pages: pages)])
        } else {
            self = try JSONDecoder().decode(Library.self, from: data)
            repair()
        }
    }

    /// The document in the open tab.
    var document: Document {
        get { documents.first { $0.id == current } ?? documents[0] }
        set {
            guard let i = documents.firstIndex(where: { $0.id == newValue.id }) else { return }
            documents[i] = newValue
            repair()
        }
    }

    var openDocuments: [Document] { tabs.compactMap { id in documents.first { $0.id == id } } }

    /// The page in any document. An answer can arrive when a different tab is open.
    subscript(page id: UUID) -> Page? {
        get { documents.lazy.flatMap(\.pages).first { $0.id == id } }
        set {
            guard let newValue else { return }
            for d in documents.indices {
                if let p = documents[d].pages.firstIndex(where: { $0.id == id }) {
                    documents[d].pages[p] = newValue
                    return
                }
            }
        }
    }

    /// The page that has a note.
    func page(ofNote id: UUID) -> Page? {
        documents.lazy.flatMap(\.pages).first { $0.notes.contains { $0.id == id } }
    }

    func document(ofPage id: UUID) -> Document? {
        documents.first { $0.pages.contains { $0.id == id } }
    }

    mutating func open(_ id: UUID) {
        guard documents.contains(where: { $0.id == id }) else { return }
        if !tabs.contains(id) { tabs.append(id) }
        current = id
    }

    mutating func close(_ id: UUID) {
        guard tabs.count > 1, let i = tabs.firstIndex(of: id) else { return }
        tabs.remove(at: i)
        if current == id { current = tabs[min(i, tabs.count - 1)] }
    }

    mutating func add(_ document: Document) {
        documents.append(document)
        repair()
    }

    mutating func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[i].name = name
    }

    mutating func delete(_ id: UUID) {
        close(id)
        documents.removeAll { $0.id == id }
        repair()
    }

    private mutating func repair() {
        if documents.isEmpty { documents = [Document()] }
        for i in documents.indices {
            if documents[i].pages.isEmpty { documents[i].pages = [Page()] }
            documents[i].index = min(max(0, documents[i].index), documents[i].pages.count - 1)
        }
        tabs.removeAll { id in !documents.contains { $0.id == id } }
        if tabs.isEmpty { tabs = [documents[0].id] }
        if !tabs.contains(current) { current = tabs[0] }
    }
}
