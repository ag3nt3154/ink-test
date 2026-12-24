import PDFKit

/// The printed text and the contents list of the PDF files. A long book needs some seconds, so this
/// works beside the main thread, and only one time for each book.
actor BookText {
    static let shared = BookText()

    struct Chapter: Identifiable, Hashable {
        let id: Int
        let title: String
        let level: Int
        /// From 0.
        let page: Int
    }

    struct Book {
        let index: TextIndex
        let chapters: [Chapter]

        /// The contents list for Claude.
        var contents: String {
            var text = ""
            for chapter in chapters where text.count < 12_000 {
                text += String(repeating: "  ", count: chapter.level) + "\(chapter.title) (p. \(chapter.page + 1))\n"
            }
            return text
        }
    }

    private var books: [UUID: Task<Book?, Never>] = [:]

    func book(_ id: UUID, file: URL) async -> Book? {
        if let task = books[id] { return await task.value }
        let task = Task.detached(priority: .utility) { () -> Book? in
            // Not the document of the screen, because two threads must not use the same one.
            guard let pdf = PDFDocument(url: file) else { return nil }
            var pages: [String] = []
            for i in 0..<pdf.pageCount {
                pages.append(autoreleasepool { pdf.page(at: i)?.string ?? "" })
            }
            return Book(index: TextIndex(pages), chapters: Self.chapters(of: pdf))
        }
        books[id] = task
        let result = await task.value
        // The file can arrive later, for example from the backup.
        if result == nil { books[id] = nil }
        return result
    }

    func forget(_ id: UUID) { books[id] = nil }

    private static func chapters(of pdf: PDFDocument) -> [Chapter] {
        var result: [Chapter] = []
        func add(_ item: PDFOutline, _ level: Int) {
            for i in 0..<item.numberOfChildren where result.count < 3000 {
                guard let child = item.child(at: i) else { continue }
                if let page = child.destination?.page ?? (child.action as? PDFActionGoTo)?.destination.page,
                   let title = child.label?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
                   (0..<pdf.pageCount).contains(pdf.index(for: page)) {
                    result.append(Chapter(id: result.count, title: title, level: level, page: pdf.index(for: page)))
                }
                if level < 4 { add(child, level + 1) }
            }
        }
        if let root = pdf.outlineRoot { add(root, 0) }
        return result
    }
}
