import CoreGraphics
import Foundation

struct AINote: Codable, Identifiable, Equatable {
    var id = UUID()
    /// A few words. Notes from version 0.8 and older have none.
    var title: String?
    var text: String
    var x: Double
    var y: Double
    /// An answer on the lines of a page. Nil is a card, from version 0.9 and older.
    var printed: Printed?

    struct Printed: Codable, Equatable {
        /// Parts of one answer on different pages have the same id and the same text.
        var answer = UUID()
        /// The first row of the text that this part shows, and the number of its rows.
        var from = 0
        var rows: Int
        /// The size of the letters and the width of the text. A later change of the setting
        /// must not move the ink.
        var size: Double
        var width: Double
        /// How many rows the writing below it moved down.
        var pushed = 0
        /// The user closed it to a dot. It keeps its rows.
        var closed = false
        var highlighted = false
    }

    /// The title and the text, to copy them.
    var fullText: String { [title, text].compactMap { $0 }.joined(separator: "\n") }
}

/// A remark of the advisor at the side of the page. The user did not ask for it, so it is only a
/// small sign until the user taps it.
struct Mark: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case mistake, idea, answer }

    var id = UUID()
    var kind: Kind
    var title: String?
    var text: String
    /// The ink that the mark is about.
    var area: CGRect
    var seen = false
}

/// A photo or a scan below the ink. The file is `picture-<id>.jpg`.
struct Picture: Codable, Identifiable, Equatable {
    var id = UUID()
    var frame: CGRect
}

enum Paper: String, Codable, CaseIterable {
    case ruled, grid, dots, blank
}

/// One message in the conversation with the advisor.
struct ChatTurn: Codable, Identifiable, Equatable {
    var id = UUID()
    var byUser: Bool
    var text: String
    /// The page that the user looked at.
    var page: UUID?
    var date = Date()
}

struct Page: Codable, Identifiable, Equatable {
    var id = UUID()
    var created = Date()
    var notes: [AINote] = []
    /// When the user sent the last Continue that got an answer. Newer ink is new for the next one.
    var answered: Date?
    /// The page number in the imported PDF, from 0. Nil is a page with lines.
    var pdfPage: Int?
    /// A page of a notebook window. Nil is a normal page.
    var small: Bool?
    var marks: [Mark]?
    var pictures: [Picture]?
    var bookmarked: Bool?
    /// Nil is the paper of the document.
    var paper: Paper?
    /// When the ink changed last, and when the advisor looked at it without a question.
    var written: Date?
    var watched: Date?
    /// The handwriting as text, from Claude, and the state of the ink that it belongs to.
    var transcript: String?
    var transcribed: Date?

    /// The transcript does not have the newest ink.
    var needsReading: Bool { written.map { transcribed != $0 } ?? false }

    /// The text of the user and of the advisor, for the search and as context for Claude.
    var words: String {
        ([transcript] + notes.filter { ($0.printed?.from ?? 0) == 0 }.map(\.fullText)).compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The text for a clean copy. Claude must know who wrote what, because it leaves out the corrections.
    func namedWords(handwriting: Bool) -> String {
        var parts: [String] = []
        if handwriting, let transcript, !transcript.isEmpty { parts.append("Handwriting of the person:\n" + transcript) }
        for note in notes where (note.printed?.from ?? 0) == 0 {
            parts.append("Your printed answer:\n" + note.fullText)
        }
        return parts.joined(separator: "\n\n")
    }

    var size: CGSize { small == true ? PageGeometry.smallSize : PageGeometry.size }
    var rect: CGRect { CGRect(origin: .zero, size: size) }
}

/// The place of a notebook window on a PDF page.
struct WindowPlace: Codable, Equatable {
    /// The PDF page, and the part of it that the window is about.
    var page: UUID
    var area: CGRect
    var open = true
    /// The place on the screen. Nil until the app shows the window.
    var frame: CGRect?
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
    /// Nil is a normal document. A window is not in the list of documents and has no tab.
    var window: WindowPlace?
    var paper: Paper?
    var chat: [ChatTurn]?
    /// When the user looked at it last.
    var opened: Date?
    /// The document that this clean notebook was made from. In the wiki both are the same entry.
    var cleanOf: UUID?

    /// The backup of a document has only its pages and their order. Each page has its own backup.
    var outline: Document {
        var copy = self
        copy.index = 0
        copy.pages = pages.map { Page(id: $0.id, created: $0.created, pdfPage: $0.pdfPage, small: $0.small) }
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
    /// The document beside the open one.
    var companion: UUID?

    init(_ documents: [Document] = []) {
        self.documents = documents
        current = documents.first { $0.window == nil }?.id ?? UUID()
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
        get { self[document: current] ?? listed[0] }
        set {
            guard let i = documents.firstIndex(where: { $0.id == newValue.id }) else { return }
            documents[i] = newValue
            repair()
        }
    }

    subscript(document id: UUID) -> Document? { documents.first { $0.id == id } }

    mutating func change(_ id: UUID, _ change: (inout Document) -> Void) {
        guard let i = documents.firstIndex(where: { $0.id == id }) else { return }
        change(&documents[i])
        repair()
    }

    /// The documents that the user sees in the list.
    var listed: [Document] { documents.filter { $0.window == nil } }

    /// The notebook windows on the pages of a document.
    func windows(of document: Document) -> [Document] {
        let pages = Set(document.pages.map(\.id))
        return documents.filter { $0.window.map { pages.contains($0.page) } == true }
    }

    func windows(onPage id: UUID) -> [Document] { documents.filter { $0.window?.page == id } }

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
        guard let document = self[document: id], document.window == nil else { return }
        if !tabs.contains(id) { tabs.append(id) }
        // A document cannot be beside itself. The two change their places.
        if companion == id { companion = current }
        current = id
        change(id) { $0.opened = Date() }
    }

    mutating func close(_ id: UUID) {
        guard tabs.count > 1, let i = tabs.firstIndex(of: id) else { return }
        tabs.remove(at: i)
        if companion == id { companion = nil }
        if current == id { current = tabs[min(i, tabs.count - 1)] }
    }

    mutating func add(_ document: Document) {
        documents.append(document)
        repair()
    }

    /// A copy of a page after it. The app copies the ink.
    mutating func duplicate(_ id: UUID) -> (copy: Page, pictures: [UUID: UUID])? {
        guard let document = self.document(ofPage: id), let i = document.pages.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = document.pages[i]
        copy.id = UUID()
        copy.created = Date()
        copy.bookmarked = nil
        // A change of one answer must not change its copy.
        var answers: [UUID: UUID] = [:]
        for n in copy.notes.indices {
            copy.notes[n].id = UUID()
            guard let old = copy.notes[n].printed?.answer else { continue }
            let new = answers[old] ?? UUID()
            answers[old] = new
            copy.notes[n].printed?.answer = new
        }
        for m in copy.marks?.indices ?? 0..<0 { copy.marks?[m].id = UUID() }
        var files: [UUID: UUID] = [:]
        for p in copy.pictures?.indices ?? 0..<0 {
            let new = UUID()
            files[document.pages[i].pictures?[p].id ?? new] = new
            copy.pictures?[p].id = new
        }
        change(document.id) { $0.pages.insert(copy, at: i + 1) }
        return (copy, files)
    }

    /// Moves a page to the place of another page of the same document. The open page stays open.
    mutating func move(_ id: UUID, to target: UUID) {
        guard id != target, let document = self.document(ofPage: id), let from = document.pages.firstIndex(where: { $0.id == id }),
              let to = document.pages.firstIndex(where: { $0.id == target }) else { return }
        let open = document.pages[document.index].id
        change(document.id) {
            $0.pages.insert($0.pages.remove(at: from), at: to)
            $0.index = $0.pages.firstIndex { $0.id == open } ?? 0
        }
    }

    mutating func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let i = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[i].name = name
    }

    /// Also deletes the notebook windows of a PDF.
    mutating func delete(_ id: UUID) {
        guard let document = self[document: id] else { return }
        close(id)
        let gone = Set([id] + windows(of: document).map(\.id))
        documents.removeAll { gone.contains($0.id) }
        repair()
    }

    private mutating func repair() {
        if listed.isEmpty { documents.insert(Document(), at: 0) }
        for i in documents.indices {
            if documents[i].pages.isEmpty { documents[i].pages = [Page(small: documents[i].window == nil ? nil : true)] }
            documents[i].index = min(max(0, documents[i].index), documents[i].pages.count - 1)
        }
        let normal = Set(listed.map(\.id))
        tabs.removeAll { !normal.contains($0) }
        if tabs.isEmpty { tabs = [listed[0].id] }
        if !tabs.contains(current) { current = tabs[0] }
        if companion == current || companion.map({ !normal.contains($0) }) == true { companion = nil }
    }
}
