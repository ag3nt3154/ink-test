import PDFKit
import PencilKit

/// Owns the documents, saves them, and sends them to the PC.
@MainActor
final class Notebook: NSObject, ObservableObject, PKCanvasViewDelegate {
    let canvas = InkCanvasView()
    @Published private(set) var library = Library()
    @Published private(set) var importing = false
    @Published private(set) var asking = false
    @Published private(set) var picking = false
    @Published private(set) var status = "Saved"
    @Published var message: String?
    @Published var editing: AINote?
    @Published var needsConnection = false
    @Published private(set) var options = Notebook.savedOptions()
    @Published private(set) var lastModel: String?
    @Published var model = UserDefaults.standard.string(forKey: "ai-model") {
        didSet { UserDefaults.standard.set(model, forKey: "ai-model") }
    }
    @Published var effort = UserDefaults.standard.string(forKey: "ai-effort") {
        didSet { UserDefaults.standard.set(effort, forKey: "ai-effort") }
    }
    var connection = Connection.load() {
        didSet {
            loadOptions()
            backupSoon(after: 1)
        }
    }

    // Used by NotebookBackup.swift.
    @Published var backupStatus = "No backup yet"
    @Published var restoring = false
    var backingUp = false
    var backupTimer: Task<Void, Never>?
    var backgroundTask = UIBackgroundTaskIdentifier.invalid
    var backupQueue = Notebook.savedQueue() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(backupQueue), forKey: "backup-queue") }
    }

    var documentQueue = Notebook.savedQueue("document-queue") {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(documentQueue), forKey: "document-queue") }
    }

    private static func savedQueue(_ key: String = "backup-queue") -> BackupQueue {
        UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(BackupQueue.self, from: $0) } ?? BackupQueue()
    }

    private func pageChanged(_ id: UUID) {
        backupQueue.pageChanged(id)
        backupSoon()
    }

    private func documentChanged(_ id: UUID) {
        documentQueue.pageChanged(id)
        backupSoon()
    }

    private let folder = URL.documentsDirectory
    private var libraryURL: URL { folder.appending(path: "library.json") }
    /// The page list of version 0.7 and older. The app only reads it, so it stays as a copy.
    private var oldPagesURL: URL { folder.appending(path: "notebook.json") }
    private var openPDFs: [UUID: PDFDocument] = [:]
    private var pendingSave: Task<Void, Never>?

    override init() {
        super.init()
        loadLibrary()
        showCurrentPage()
        canvas.delegate = self
        canvas.notesLayer.onMove = { [weak self] id, point in
            self?.changeNote(id) { $0.x = point.x; $0.y = point.y }
        }
        canvas.notesLayer.onTap = { [weak self] id in
            guard let self else { return }
            editing = pages[index].notes.first { $0.id == id }
        }
        #if targetEnvironment(simulator)
        runTestArguments()
        #endif
    }

    // MARK: Pages

    var pages: [Page] { library.document.pages }
    var index: Int { library.document.index }

    private func content(of page: Page) -> PageContent {
        let isOpen = page.id == pages[index].id
        return PageContent(
            ink: isOpen ? canvas.drawing : loadInk(page.id), notes: page.notes, sheet: sheet(for: page)
        )
    }

    func content(ofPage id: UUID) -> PageContent? {
        library[page: id].map { content(of: $0) }
    }

    private func sheet(for page: Page) -> PDFSheet? {
        guard let number = page.pdfPage, let document = library.document(ofPage: page.id) else { return nil }
        return pdf(of: document.id)?.page(at: number).map(PDFSheet.init)
    }

    private func pdf(of id: UUID) -> PDFDocument? {
        if let pdf = openPDFs[id] { return pdf }
        openPDFs[id] = PDFDocument(url: pdfURL(id))
        return openPDFs[id]
    }

    func showPage(_ newIndex: Int) {
        guard pages.indices.contains(newIndex) else { return }
        leavePage()
        library.document.index = newIndex
        saveLibrary()
        showCurrentPage()
    }

    /// The canvas has the ink of the open page, so save it before a different page opens.
    private func leavePage() {
        saveNow()
        cancelPicking()
    }

    private func showCurrentPage() {
        let page = pages[index]
        let sheet = self.sheet(for: page)
        if page.pdfPage != nil, sheet == nil { message = "The app cannot read the PDF file of this document." }
        canvas.paper.show(sheet)
        canvas.drawing = loadInk(page.id)
        // Undo must not bring ink from a different page onto this one.
        canvas.undoManager?.removeAllActions()
        canvas.notesLayer.show(page.notes)
    }

    func addPage() {
        let page = Page()
        library.document.pages.insert(page, at: index + 1)
        documentChanged(library.current)
        pageChanged(page.id)
        showPage(index + 1)
    }

    /// The user can remove pages with lines, but not the pages of a PDF.
    var canDeletePage: Bool { pages[index].pdfPage == nil }

    func deletePage() {
        guard canDeletePage else { return }
        dropPendingSave()
        let old = pages[index]
        library.document.pages.remove(at: index)
        documentChanged(library.current)
        forget([old])
        saveLibrary()
        showCurrentPage()
    }

    private func dropPendingSave() {
        pendingSave?.cancel()
        pendingSave = nil
    }

    private func forget(_ pages: [Page]) {
        // Each change of the queue is saved, so change it only once.
        var queue = backupQueue
        for page in pages {
            try? FileManager.default.removeItem(at: inkURL(page.id))
            queue.pageDeleted(page.id)
        }
        backupQueue = queue
        backupSoon()
    }

    // MARK: Documents and tabs

    func openDocument(_ id: UUID) {
        guard id != library.current else { return }
        leavePage()
        library.open(id)
        saveLibrary()
        showCurrentPage()
    }

    func closeTab(_ id: UUID) {
        let isOpen = id == library.current
        if isOpen { leavePage() }
        library.close(id)
        openPDFs[id] = nil
        saveLibrary()
        if isOpen { showCurrentPage() }
    }

    func addNotebook() {
        let count = library.documents.filter { !$0.isPDF }.count
        add(Document(name: "Notebook \(count + 1)"))
    }

    private func add(_ document: Document) {
        library.add(document)
        documentChanged(document.id)
        openDocument(document.id)
    }

    func rename(_ id: UUID, to name: String) {
        library.rename(id, to: name)
        documentChanged(id)
        saveLibrary()
    }

    func deleteDocument(_ id: UUID) {
        guard let document = library.documents.first(where: { $0.id == id }) else { return }
        let isOpen = id == library.current
        if isOpen {
            cancelPicking()
            dropPendingSave()
        }
        let written = pagesWithContent(document)
        library.delete(id)
        openPDFs[id] = nil
        forget(written)
        try? FileManager.default.removeItem(at: pdfURL(id))
        documentQueue.pageDeleted(id)
        saveLibrary()
        if isOpen { showCurrentPage() }
    }

    /// Returns false if the import failed. Then there is a message for the user.
    func importPDF(_ url: URL) async -> Bool {
        guard !importing else { return false }
        importing = true
        defer { importing = false }
        let id = UUID()
        let target = pdfURL(id)
        do {
            let count = try await Task.detached { try PDFImport.copy(url, to: target) }.value
            let name = url.deletingPathExtension().lastPathComponent
            add(Document(id: id, name: name, isPDF: true, pages: (0..<count).map { Page(pdfPage: $0) }))
            return true
        } catch {
            message = "The import failed: \(error.localizedDescription)"
            return false
        }
    }

    func addRestored(_ restored: [Document]) {
        saveNow()
        // A new install has one notebook with one page and nothing on it.
        let only = library.documents[0]
        let blank = library.documents.count == 1 && !only.isPDF && pages.count == 1
            && pages[0].notes.isEmpty && canvas.drawing.strokes.isEmpty
        for document in restored { library.add(document) }
        if blank, let first = restored.first {
            openDocument(first.id)
            deleteDocument(only.id)
        }
        saveLibrary()
        backupSoon()
    }

    // MARK: Notes

    func changeNote(_ id: UUID, _ change: (inout AINote) -> Void) {
        guard let i = pages[index].notes.firstIndex(where: { $0.id == id }) else { return }
        change(&library.document.pages[index].notes[i])
        notesChanged()
    }

    func deleteNote(_ id: UUID) {
        library.document.pages[index].notes.removeAll { $0.id == id }
        notesChanged()
    }

    private func notesChanged() {
        pageChanged(pages[index].id)
        saveLibrary()
        canvas.notesLayer.show(pages[index].notes)
    }

    // MARK: Ask

    private static func savedOptions() -> AIOptions? {
        UserDefaults.standard.data(forKey: "ai-options")
            .flatMap { try? JSONDecoder().decode(AIOptions.self, from: $0) }
    }

    /// Gets the models and efforts from the PC. If the PC is off, the last list stays.
    func loadOptions() {
        guard connection.isComplete else { return }
        let client = connection.client
        Task {
            guard let new = try? await client.check(), new != options else { return }
            options = new
            UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: "ai-options")
        }
    }

    func pickArea() {
        picking = true
        canvas.pickArea([
            .init(title: "Copy", icon: "doc.on.doc") { [weak self] in self?.copy($0) },
            .init(title: "Cut", icon: "scissors") { [weak self] in self?.cut($0) },
            .init(title: "Ask", icon: "sparkles") { [weak self] in self?.ask(.ask, area: $0) },
            .init(title: "Explain", icon: "lightbulb") { [weak self] in self?.ask(.explain, area: $0) },
            .init(title: "Delete", icon: "trash", destructive: true) { [weak self] in self?.erase($0) }
        ]) { [weak self] in
            self?.picking = false
        }
    }

    func cancelPicking() {
        picking = false
        canvas.cancelPicking()
    }

    /// The page is the memory of the AI, so each request also shows the full page.
    func ask(_ mode: PCClient.Mode, area: CGRect? = nil) {
        guard ready() else { return }
        let page = pages[index]
        let area = (area ?? PageGeometry.rect).insetBy(dx: -12, dy: -12)
            .intersection(PageGeometry.rect).integral
        let content = self.content(of: page)
        // The user can also ask about the text of a PDF, but only new ink can continue.
        let hasText = mode != .continue && content.sheet?.rect.intersects(area) == true
        guard hasText || canvas.drawing.strokes.contains(where: { $0.renderBounds.intersects(area) }) else {
            message = "There is no ink here. Write something first."
            return
        }
        let scale = PictureScale.best(for: area.size)
        func picture(_ area: CGRect, _ scale: Double) -> Data {
            PageRenderer.png(content, area: area, scale: scale)
        }
        func box(_ rect: CGRect, _ scale: Double) -> [Double] {
            [rect.minX, rect.minY, rect.maxX, rect.maxY].map { $0 * scale }
        }
        var question = PCClient.Question(mode: mode, image: picture(area, scale))
        if area != PageGeometry.rect {
            let pageScale = PictureScale.best(for: PageGeometry.size)
            question.page = picture(PageGeometry.rect, pageScale)
            question.area = box(area, pageScale)
        }
        if mode == .continue, let answered = page.answered {
            let new = canvas.drawing.strokes.filter { $0.path.creationDate > answered }.map(\.renderBounds)
            let boxes = InkGroups.boxes(of: new)
            let all = new.reduce(CGRect.null) { $0.union($1) }
            question.newInk = (boxes.count > 100 ? [all] : boxes).map { box($0, scale) }
        }
        let sent = Date()
        let client = connection.client
        let (model, effort, saved) = (model, effort, options)
        asking = true
        Task { [question] in
            defer { asking = false }
            do {
                // At the first use the list can still be on its way. The user's choice must count.
                var options = saved
                if options == nil { options = try await client.check() }
                var question = question
                question.model = options?.model(for: model).id
                question.effort = options?.effort(for: effort).id
                let reply = try await client.ask(question)
                // Explain or Ask looks at one area only, so other new ink still waits for Continue.
                if mode == .continue { library[page: page.id]?.answered = sent }
                lastModel = reply.model
                add(reply.notes, to: page.id, area: area, scale: scale)
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func ready() -> Bool {
        if !connection.isComplete { needsConnection = true }
        return connection.isComplete && !asking
    }

    /// The user can write or change the page while the PC works, so this reads the page again.
    private func add(_ answers: [PCClient.Answer], to id: UUID, area: CGRect, scale: Double) {
        guard var page = library[page: id] else { return }
        let content = self.content(of: page)
        var obstacles = content.ink.strokes.map(\.renderBounds) + page.notes.map(\.frame)
        let printed = content.sheet?.textLines ?? []
        for answer in answers where !answer.text.isEmpty {
            let anchor = PictureScale.pageRect(box: answer.box, area: area, scale: scale) ?? area
            let point = NotePlacer.place(
                size: NoteStyle.size(of: answer.text), near: anchor, avoiding: obstacles, andText: printed
            )
            let note = AINote(text: answer.text, x: point.x, y: point.y)
            page.notes.append(note)
            obstacles.append(note.frame)
        }
        library[page: id] = page
        pageChanged(id)
        saveLibrary()
        if id == pages[index].id { canvas.notesLayer.show(page.notes) }
    }

    // MARK: Copy and paste

    private static let inkType = "com.apple.drawing"

    /// Copies ink and a picture of it. If the area has only AI notes, it copies their text.
    /// The result is false if there was nothing to copy.
    @discardableResult
    func copy(_ area: CGRect) -> Bool {
        let strokes = canvas.drawing.strokes.filter { Selection.includes($0.renderBounds, in: area) }
        let notes = pages[index].notes.filter { Selection.includes($0.frame, in: area) }
        if !strokes.isEmpty {
            let ink = PKDrawing(strokes: strokes)
            let bounds = notes.reduce(ink.bounds) { $0.union($1.frame) }.insetBy(dx: -12, dy: -12)
            UIPasteboard.general.setItems([[
                Self.inkType: ink.dataRepresentation(),
                "public.png": PageRenderer.png(
                    PageContent(ink: ink, notes: notes, sheet: nil), area: bounds, scale: 2
                )
            ]])
        } else if !notes.isEmpty {
            UIPasteboard.general.string = notes.map(\.text).joined(separator: "\n\n")
        } else {
            message = "There is nothing to copy here."
            return false
        }
        return true
    }

    func cut(_ area: CGRect) {
        if copy(area) { erase(area) }
    }

    /// Removes the ink and the AI notes in the area.
    func erase(_ area: CGRect) {
        let strokes = canvas.drawing.strokes.filter { !Selection.includes($0.renderBounds, in: area) }
        let notes = pages[index].notes.filter { Selection.includes($0.frame, in: area) }
        guard strokes.count < canvas.drawing.strokes.count || !notes.isEmpty else {
            message = "There is nothing to delete here."
            return
        }
        change(ink: PKDrawing(strokes: strokes), removing: notes)
    }

    /// Changes the ink and the notes in one step that the user can undo and redo.
    private func change(ink: PKDrawing, removing: [AINote] = [], adding: [AINote] = []) {
        let old = canvas.drawing
        // Opening another page removes all undo steps, so an undo is always for this page.
        canvas.undoManager?.registerUndo(withTarget: self) {
            $0.change(ink: old, removing: adding, adding: removing)
        }
        canvas.drawing = ink
        canvasViewDrawingDidChange(canvas)
        guard !removing.isEmpty || !adding.isEmpty else { return }
        library.document.pages[index].notes.removeAll { note in removing.contains { $0.id == note.id } }
        library.document.pages[index].notes += adding
        notesChanged()
    }

    func paste() {
        guard let data = UIPasteboard.general.data(forPasteboardType: Self.inkType),
              let ink = try? PKDrawing(data: data), !ink.strokes.isEmpty else {
            message = "There is no copied ink. Circle some ink and tap Copy first."
            return
        }
        let move = Selection.offset(of: ink.bounds, toCenter: canvas.visibleCenter)
        let moved = ink.transformed(using: CGAffineTransform(translationX: move.dx, y: move.dy))
        change(ink: canvas.drawing.appending(moved))
    }

    // MARK: Files

    func exportPDF() -> URL? {
        saveNow()
        let document = library.document
        let url = FileManager.default.temporaryDirectory.appending(path: "\(document.fileName).pdf")
        let written = Set(pagesWithContent(document).map(\.id))
        let done = PageRenderer.write(document, source: pdfURL(document.id), to: url) { page in
            written.contains(page.id) ? content(of: page) : nil
        }
        if !done { message = "The PDF export failed." }
        return done ? url : nil
    }

    /// All pages with lines, but only the PDF pages that the user wrote on.
    func pagesWithContent(_ document: Document) -> [Page] {
        document.pages.filter { page in
            page.pdfPage == nil || !page.notes.isEmpty || backupQueue.changed[page.id] != nil
                || FileManager.default.fileExists(atPath: inkURL(page.id).path)
        }
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        pendingSave?.cancel()
        status = "Not saved"
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        // No pending save means that the file already matches the canvas.
        guard pendingSave != nil else { return }
        pendingSave?.cancel()
        pendingSave = nil
        let id = pages[index].id
        // A page that has no ink and never had ink needs no file.
        if canvas.drawing.strokes.isEmpty, !FileManager.default.fileExists(atPath: inkURL(id).path) {
            status = "Saved"
            return
        }
        let data = canvas.drawing.dataRepresentation()
        // Opening a page can also cause a save. Do not back up a page that did not change.
        if data != (try? Data(contentsOf: inkURL(id))) { pageChanged(id) }
        write(data, to: inkURL(id))
    }

    private func saveLibrary() {
        do {
            write(try JSONEncoder().encode(library), to: libraryURL)
        } catch {
            message = "The app could not save: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func write(_ data: Data, to url: URL) -> Bool {
        do {
            try data.write(to: url, options: .atomic)
            status = "Saved"
            return true
        } catch {
            status = "Not saved"
            message = "The app could not save: \(error.localizedDescription)"
            return false
        }
    }

    func inkURL(_ id: UUID) -> URL {
        folder.appending(path: "ink-\(id.uuidString).pkdrawing")
    }

    func pdfURL(_ id: UUID) -> URL {
        folder.appending(path: "document-\(id.uuidString).pdf")
    }

    private func loadLibrary() {
        let files = [libraryURL, oldPagesURL].filter { FileManager.default.fileExists(atPath: $0.path) }
        if let file = files.first {
            do {
                library = try Library(data: Data(contentsOf: file))
            } catch {
                keepBadFile(file)
                let pages = pagesFromInkFiles()
                library = Library(pages.isEmpty ? [] : [Document(name: "Recovered pages", pages: pages)])
            }
        }
        saveLibrary()
    }

    /// If the page list is damaged, the ink files can still give the pages back.
    private func pagesFromInkFiles() -> [Page] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "pkdrawing" }.compactMap { file in
            UUID(uuidString: String(file.deletingPathExtension().lastPathComponent.dropFirst(4)))
        }.map { Page(id: $0) }
    }

    func loadInk(_ id: UUID) -> PKDrawing {
        let url = inkURL(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return PKDrawing() }
        do {
            return try PKDrawing(data: Data(contentsOf: url))
        } catch {
            keepBadFile(url)
            return PKDrawing()
        }
    }

    /// Moves an unreadable file away, so that the next save does not destroy it.
    private func keepBadFile(_ url: URL) {
        let backup = url.appendingPathExtension("bad-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.moveItem(at: url, to: backup)
        message = "The app could not read \(url.lastPathComponent). It kept a copy of the file."
    }
}

#if targetEnvironment(simulator)
extension Notebook {
    /// The GitHub Mac has no Pencil, so the automatic test adds ink and asks from here.
    private func runTestArguments() {
        if ProcessInfo.processInfo.arguments.contains("--sample-restore") {
            Task {
                try? await Task.sleep(for: .seconds(2))
                await restore()
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--sample-select") { sampleSelect() }
        if ProcessInfo.processInfo.arguments.contains("--sample-pdf") { samplePDF() }
        guard ProcessInfo.processInfo.arguments.contains("--sample-ask") else { return }
        let strokes = [150.0, 400.0, 1000.0].map(sampleStroke)
        canvas.drawing = PKDrawing(strokes: strokes)
        canvasViewDrawingDidChange(canvas)
        // Immediately, so that the app does not have the list of models yet.
        ask(.continue)
    }

    private func sampleStroke(top: Double) -> PKStroke {
        let points = (0..<120).map { i in
            PKStrokePoint(
                location: CGPoint(x: 100 + Double(i) * 4, y: top + 30 * sin(Double(i) / 4)),
                timeOffset: Double(i) / 120, size: CGSize(width: 5, height: 5),
                opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2
            )
        }
        return PKStroke(
            ink: PKInk(.pen, color: .black),
            path: PKStrokePath(controlPoints: points, creationDate: Date())
        )
    }

    /// Shows the menu for a screenshot, then copies, pastes and undoes, and writes the results.
    private func sampleSelect() {
        let area = CGRect(x: 80, y: 100, width: 520, height: 110)
        Task {
            try? await Task.sleep(for: .seconds(2))
            pickArea()
            canvas.circleForTest(area)
            try? await Task.sleep(for: .seconds(10))
            cancelPicking()
            var counts = [canvas.drawing.strokes.count]
            copy(area)
            paste()
            counts.append(canvas.drawing.strokes.count)
            try? await Task.sleep(for: .seconds(5))
            canvas.undoManager?.undo()
            counts.append(canvas.drawing.strokes.count)
            let picture = UIPasteboard.general.data(forPasteboardType: "public.png")?.count ?? 0
            // Cut the first line and its note, then undo, redo and undo. Each result is ink/notes.
            var steps: [String] = []
            let actions: [() -> Void] = [
                { self.cut(CGRect(x: 80, y: 100, width: 520, height: 180)) },
                { self.canvas.undoManager?.undo() },
                { self.canvas.undoManager?.redo() },
                { self.canvas.undoManager?.undo() }
            ]
            for action in actions {
                action()
                steps.append("\(canvas.drawing.strokes.count)/\(pages[index].notes.count)")
                // Undo joins changes that occur at the same moment.
                try? await Task.sleep(for: .seconds(1))
            }
            let result = counts.map(String.init).joined(separator: " ") + (picture > 1000 ? " picture" : "")
                + " cut " + steps.joined(separator: " ")
                + " \(NoteStyle.font.fontName)"
                + (canvas.menuIsOpen ? " menu still open" : "")
            write(Data(result.utf8), to: .documentsDirectory.appending(path: "select-test.txt"))

            // Explain an area, continue with no new ink, then continue with one new line.
            ask(.explain, area: area)
            await waitForAnswer()
            ask(.continue)
            await waitForAnswer()
            canvas.drawing.strokes.append(sampleStroke(top: 1200))
            ask(.continue)
            await waitForAnswer()
        }
    }

    /// Imports a PDF, asks about a paragraph, changes tabs and pages, and exports the document.
    private func samplePDF() {
        let source = FileManager.default.temporaryDirectory.appending(path: "Sample book.pdf")
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard makeSamplePDF(source), await importPDF(source) else { return }
            var results = ["pages \(pages.count)", "tabs \(library.tabs.count)"]
            ask(.explain, area: CGRect(x: 100, y: 130, width: 824, height: 200))
            await waitForAnswer()
            results.append("notes \(pages[0].notes.count)")
            let text = sheet(for: pages[0])?.textLines ?? []
            let covered = pages[0].notes.contains { note in text.contains { $0.intersects(note.frame) } }
            results.append(covered ? "a note covers text" : "\(text.count) lines free")
            canvas.drawing = PKDrawing(strokes: [sampleStroke(top: 1000)])
            canvasViewDrawingDidChange(canvas)
            try? await Task.sleep(for: .seconds(10)) // Screenshot of page 1.
            showPage(2)
            try? await Task.sleep(for: .seconds(8)) // Screenshot of the turned page.
            showPage(1)
            let (book, other) = (library.current, library.tabs[0])
            openDocument(other)
            results.append("notebook page \(index + 1)")
            openDocument(book)
            results.append("book page \(index + 1)")
            let files = pages.map { FileManager.default.fileExists(atPath: inkURL($0.id).path) ? "1" : "0" }
            results.append("ink files \(files.joined())")
            let export = exportPDF().flatMap { PDFDocument(url: $0) }
            results.append("export \(export?.pageCount ?? 0)")
            for (i, text) in ["Derivatives", "Slide", "Turned"].enumerated() {
                results.append(export?.page(at: i)?.string?.contains(text) == true ? "with text" : "no text")
            }
            results.append(export?.page(at: 0)?.string?.contains("Demo note") == true ? "with note" : "no note")
            write(Data(results.joined(separator: ", ").utf8), to: .documentsDirectory.appending(path: "pdf-test.txt"))
        }
    }

    /// A page of text, a wide slide, and a page that is turned by 90 degrees.
    private func makeSamplePDF(_ url: URL) -> Bool {
        let sizes = [CGSize(width: 612, height: 792), CGSize(width: 960, height: 540), CGSize(width: 792, height: 612)]
        let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: sizes[0])).pdfData { context in
            for (i, size) in sizes.enumerated() {
                context.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:])
                let title = ["1 Derivatives", "Slide: the chain rule", "Turned page"][i]
                title.draw(at: CGPoint(x: 72, y: 48), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 24)])
                for line in 0..<(i == 1 ? 4 : 9) {
                    "The derivative of f at x is the slope of the tangent line. Line \(line + 1)".draw(
                        at: CGPoint(x: 72, y: 90 + Double(line) * 22), withAttributes: [.font: UIFont.systemFont(ofSize: 14)]
                    )
                }
            }
        }
        guard let result = PDFDocument(data: data) else { return false }
        result.page(at: 2)?.rotation = 90
        return result.write(to: url)
    }

    private func waitForAnswer() async {
        while asking { try? await Task.sleep(for: .milliseconds(200)) }
    }
}
#endif
