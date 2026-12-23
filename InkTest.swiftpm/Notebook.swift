import PDFKit
import PencilKit

/// Owns the documents, saves them, and sends them to the PC.
@MainActor
final class Notebook: NSObject, ObservableObject {
    let view = PagesView()
    @Published var library = Library()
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

    /// The view of each open notebook window, by the id of its document.
    private(set) var windowViews: [UUID: PagesView] = [:]
    /// The last one is in front of the others.
    @Published private var windowOrder: [UUID] = []
    /// The view that the user wrote in last. Undo and Paste work there.
    private weak var activeView: PagesView?
    private var views: [PagesView] { [view] + windowViews.values }

    @Published var pencil = Notebook.savedPencil() {
        didSet {
            views.forEach { $0.tool = pencil.tool }
            view.selectsText = pencil.mode == .selectText
            UserDefaults.standard.set(pencil.color.rawValue, forKey: "pencil-color")
            cancelPicking()
        }
    }
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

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

    func pageChanged(_ id: UUID) {
        backupQueue.pageChanged(id)
        backupSoon()
    }

    func documentChanged(_ id: UUID) {
        documentQueue.pageChanged(id)
        backupSoon()
    }

    private let folder = URL.documentsDirectory
    private var libraryURL: URL { folder.appending(path: "library.json") }
    /// The page list of version 0.7 and older. The app only reads it, so it stays as a copy.
    private var oldPagesURL: URL { folder.appending(path: "notebook.json") }
    private var openPDFs: [UUID: PDFDocument] = [:]
    private var pendingSave: Task<Void, Never>?
    /// Pages with ink that is not in a file yet.
    private var unsaved: Set<UUID> = []

    override init() {
        super.init()
        loadLibrary()
        connect(view)
        showDocument()
        #if targetEnvironment(simulator)
        runTestArguments()
        #endif
    }

    private func connect(_ view: PagesView) {
        view.tool = pencil.tool
        view.load = { [weak self] in self?.content(ofPage: $0) }
        view.onInkChange = { [weak self] in self?.inkChanged($0) }
        view.onLeave = { [weak self] in self?.save($0) ?? true }
        view.onCurrent = { [weak self] in self?.pageIsCurrent($0) }
        view.onActive = { [weak self, weak view] in
            self?.activeView = view
            self?.undoChanged()
        }
        view.onSettled = { [weak self] in self?.saveLibrary() }
        view.onMoveNote = { [weak self] id, point in
            self?.moveNote(id, to: point)
        }
        view.onTapNote = { [weak self] in self?.editNote($0) }
        view.onTapDot = { [weak self] in self?.toggleWindow($0) }
        view.onOpenPrint = { [weak self] in self?.changeAnswer($0) { $0.closed = false } }
        view.printActions = { [weak self] id in
            func action(_ title: String, _ icon: String, _ look: UIMenuElement.Attributes = [], _ run: @escaping () -> Void) -> UIAction {
                UIAction(title: title, image: UIImage(systemName: icon), attributes: look) { _ in run() }
            }
            return [
                action("Close", "circle.fill") { self?.changeAnswer(id) { $0.closed = true } },
                action("Highlight", "highlighter") { self?.changeAnswer(id) { $0.highlighted.toggle() } },
                action("Copy", "doc.on.doc") { UIPasteboard.general.string = self?.note(id)?.fullText },
                action("Edit", "pencil") { self?.editNote(id) },
                action("Delete", "trash", .destructive) { self?.deleteNote(id) }
            ]
        }
        view.onUndoCleared = { [weak self] in self?.undoChanged() }
        view.onPencilTap = { [weak self] in
            guard let self else { return }
            pencil.mode = pencil.mode == .write ? .erase : .write
        }
        view.textActions = { [weak self] page in
            [
                .init(title: "Copy", icon: "doc.on.doc") { UIPasteboard.general.string = $0.string },
                .init(title: "Explain", icon: "lightbulb") {
                    self?.ask(.explain, on: page, area: $0.bounds, text: $0.string)
                },
                .init(title: "Notebook", icon: "square.and.pencil") { self?.addWindow(on: page, area: $0.bounds) }
            ]
        }
        view.onNoText = { [weak self] in
            self?.message = "This page has no text to select. A scanned page is only a picture. "
                + "Use the circle tool for it."
        }
        for name in [
            Notification.Name.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange
        ] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(undoChanged), name: name, object: view.undoManager
            )
        }
    }

    private static func savedPencil() -> Pencil {
        let color = UserDefaults.standard.string(forKey: "pencil-color").flatMap(Pencil.Color.init(rawValue:))
        return Pencil(color: color ?? .black)
    }

    // MARK: Undo

    private var activeUndo: UndoManager? { (activeView ?? view).undoManager }

    func undo() { activeUndo?.undo() }
    func redo() { activeUndo?.redo() }

    @objc private func undoChanged() {
        // The undo manager is not ready with its own work at this moment.
        Task { updateUndo() }
    }

    private func updateUndo() {
        let (undo, redo) = (activeUndo?.canUndo == true, activeUndo?.canRedo == true)
        if canUndo != undo { canUndo = undo }
        if canRedo != redo { canRedo = redo }
    }

    // MARK: Pages

    var pages: [Page] { library.document.pages }
    var index: Int { library.document.index }

    private func content(of page: Page) -> PageContent {
        PageContent(
            ink: ink(of: page.id), notes: page.notes, sheet: sheet(for: page), size: page.size, dots: dots(on: page)
        )
    }

    /// The ink on the screen can be newer than the file.
    func ink(of id: UUID) -> PKDrawing { screenInk(of: id) ?? loadInk(id) }
    private func screenInk(of id: UUID) -> PKDrawing? { views.lazy.compactMap { $0.ink(of: id) }.first }

    private func setInk(_ ink: PKDrawing, of id: UUID) {
        if views.contains(where: { $0.setInk(ink, of: id) }) {
            inkChanged(id)
        } else {
            write(ink.dataRepresentation(), to: inkURL(id))
            pageChanged(id)
        }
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
        cancelPicking()
        library.document.index = newIndex
        saveLibrary()
        view.scroll(to: newIndex)
    }

    /// The user scrolled to a page or wrote on it.
    private func pageIsCurrent(_ id: UUID) {
        guard id != pages[index].id, let document = library.document(ofPage: id),
              let i = document.pages.firstIndex(where: { $0.id == id }) else { return }
        if document.window != nil, windowOrder.last != document.id { bringToFront(document.id) }
        if document.index != i { library.change(document.id) { $0.index = i } }
    }

    private func leaveDocument() {
        saveNow()
        cancelPicking()
    }

    private func showDocument() {
        // A notebook has no printed text.
        if !library.document.isPDF, pencil.mode == .selectText { pencil.mode = .write }
        view.show(pages.map(\.id), index: index, size: pages[0].size)
        activeView = view
        showWindows()
        updateUndo()
        if library.document.isPDF, pdf(of: library.current) == nil {
            message = "The app cannot read the PDF file of this document."
        }
    }

    func addPage() {
        let page = Page(small: pages[index].small)
        library.document.pages.insert(page, at: index + 1)
        documentChanged(library.current)
        pageChanged(page.id)
        cancelPicking()
        library.document.index += 1
        saveLibrary()
        showDocument()
    }

    /// The user can remove pages with lines, but not the pages of a PDF.
    var canDeletePage: Bool { pages[index].pdfPage == nil }

    func deletePage() {
        guard canDeletePage else { return }
        cancelPicking()
        let old = pages[index]
        library.document.pages.remove(at: index)
        documentChanged(library.current)
        unsaved.remove(old.id) // Or the page would write its file again when it goes away.
        showDocument()
        forget([old])
        saveLibrary()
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
        leaveDocument()
        library.open(id)
        saveLibrary()
        showDocument()
    }

    func closeTab(_ id: UUID) {
        let isOpen = id == library.current
        if isOpen { leaveDocument() }
        library.close(id)
        openPDFs[id] = nil
        saveLibrary()
        if isOpen { showDocument() }
    }

    func addNotebook() {
        let count = library.listed.filter { !$0.isPDF }.count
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
        guard let document = library[document: id] else { return }
        let isOpen = id == library.current
        cancelPicking()
        // The notebook windows of a PDF go with it.
        let gone = [document] + library.windows(of: document)
        let written = gone.flatMap(pagesWithContent)
        unsaved.subtract(gone.flatMap(\.pages).map(\.id))
        library.delete(id)
        if isOpen { showDocument() } else { showWindows() }
        if let page = document.window?.page { showDots(on: page) }
        openPDFs[id] = nil
        forget(written)
        try? FileManager.default.removeItem(at: pdfURL(id))
        for document in gone { documentQueue.pageDeleted(document.id) }
        saveLibrary()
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
            && pages[0].notes.isEmpty && ink(of: pages[0].id).strokes.isEmpty
        for document in restored { library.add(document) }
        if blank, let first = restored.first(where: { $0.window == nil }) {
            openDocument(first.id)
            deleteDocument(only.id)
        }
        showWindows()
        for id in view.livePages { showDots(on: id) }
        saveLibrary()
        backupSoon()
    }

    // MARK: Notebook windows

    /// The windows on the screen. The last one is in front.
    var openWindows: [Document] {
        let order = Dictionary(uniqueKeysWithValues: windowOrder.enumerated().map { ($1, $0) })
        return library.windows(of: library.document).filter { $0.window?.open == true && windowViews[$0.id] != nil }
            .sorted { order[$0.id, default: -1] < order[$1.id, default: -1] }
    }

    /// Makes the views of the open windows, and removes the others.
    private func showWindows() {
        let open = library.windows(of: library.document).filter { $0.window?.open == true }
        for (id, old) in windowViews where !open.contains(where: { $0.id == id }) {
            old.close() // Saves the ink, so the view must still be in the list.
            windowViews[id] = nil
            if activeView === old || activeView == nil { activeView = view }
        }
        for document in open where windowViews[document.id] == nil {
            let new = PagesView(isWindow: true)
            connect(new)
            windowViews[document.id] = new
            new.show(document.pages.map(\.id), index: document.index, size: document.pages[0].size)
        }
        windowOrder = windowOrder.filter { windowViews[$0] != nil }
        updateUndo()
    }

    func bringToFront(_ id: UUID) {
        windowOrder.removeAll { $0 == id }
        windowOrder.append(id)
    }

    func toggleWindow(_ id: UUID) {
        cancelPicking()
        library.change(id) { $0.window?.open.toggle() }
        showWindows()
        bringToFront(id)
        if let page = library[document: id]?.window?.page { showDots(on: page) }
        saveLibrary()
    }

    func moveWindow(_ id: UUID, to frame: CGRect) {
        library.change(id) { $0.window?.frame = frame }
        saveLibrary()
    }

    func addPage(toWindow id: UUID) {
        guard let document = library[document: id] else { return }
        cancelPicking()
        let page = Page(small: document.pages[document.index].small)
        library.change(id) {
            $0.pages.insert(page, at: $0.index + 1)
            $0.index += 1
        }
        documentChanged(id)
        pageChanged(page.id)
        saveLibrary()
        windowViews[id]?.update(library[document: id]?.pages.map(\.id) ?? [])
        windowViews[id]?.scroll(to: document.index + 1)
    }

    /// Opens a new notebook window for a part of a PDF page, with answers or empty.
    func addWindow(on id: UUID, area: CGRect, answers: [(title: String?, text: String)] = []) {
        guard let book = library.document(ofPage: id), let number = book.pages.firstIndex(where: { $0.id == id }) else { return }
        let title = answers.first?.title ?? "Notes"
        let document = Document(
            name: "\(book.name), page \(number + 1), \(title)", pages: [Page(small: true)],
            window: WindowPlace(page: id, area: area, frame: book.id == library.current ? firstFrame(on: id, area: area) : nil)
        )
        library.add(document)
        documentChanged(document.id)
        pageChanged(document.pages[0].id)
        printAnswers(answers, on: document.pages[0].id, row: 0)
        bringToFront(document.id)
        showWindows()
        showDots(on: id)
        saveLibrary()
    }

    /// A window starts at the left side, at the height of the selected part.
    private func firstFrame(on id: UUID, area: CGRect) -> CGRect? {
        guard view.bounds.width > 0, let top = view.onScreen(area.origin, of: id)?.y else { return nil }
        let width = min(PageGeometry.smallSize.width, view.bounds.width - 24)
        let height = min(width * 1.2, view.bounds.height * 0.6)
        return CGRect(x: 12, y: min(max(12, top), max(12, view.bounds.height - height - 12)), width: width, height: height)
    }

    private func dots(on page: Page) -> [PageDot] {
        guard page.pdfPage != nil else { return [] }
        var used: [CGPoint] = []
        return library.windows(onPage: page.id).compactMap { document in
            guard let window = document.window else { return nil }
            var point = CGPoint(x: max(14, window.area.minX - 14), y: min(max(14, window.area.minY + 14), page.size.height - 14))
            // Two windows for the same text must not have the same dot.
            while used.contains(where: { hypot($0.x - point.x, $0.y - point.y) < 20 }) { point.x += 24 }
            used.append(point)
            return PageDot(id: document.id, center: point, open: window.open, title: document.name)
        }
    }

    private func showDots(on id: UUID) {
        if let page = library[page: id] { view.showDots(dots(on: page), of: id) }
    }

    // MARK: Notes

    func note(_ id: UUID) -> AINote? { library.page(ofNote: id)?.notes.first { $0.id == id } }

    func editNote(_ id: UUID) { editing = note(id) }

    // A note can be on each page that is on the screen, not only on the open page.
    private func changeNote(_ id: UUID, _ change: (inout AINote) -> Void) {
        guard var page = library.page(ofNote: id),
              let i = page.notes.firstIndex(where: { $0.id == id }) else { return }
        change(&page.notes[i])
        apply([page.id: PageState(notes: page.notes)])
    }

    private func moveNote(_ id: UUID, to point: CGPoint) {
        changeNote(id) { ($0.x, $0.y) = (point.x, point.y) }
    }

    func saveNote(_ note: AINote, title: String, text: String) {
        let title = title.isEmpty ? nil : title
        guard (title, text) != (note.title, note.text) else { return }
        guard note.printed != nil else {
            return changeNote(note.id) { ($0.title, $0.text) = (title, text) }
        }
        replaceAnswer(note.id, title: title, text: text)
    }

    func deleteNote(_ id: UUID) {
        guard let note = note(id), let page = library.page(ofNote: id) else { return }
        guard note.printed == nil else { return deleteAnswer(id) }
        apply([page.id: PageState(notes: page.notes.filter { $0.id != id })])
    }

    /// What is on a page. Nil is ink that does not change.
    struct PageState {
        var ink: PKDrawing?
        var notes: [AINote]
    }

    /// Changes some pages in one step that the user can undo and redo.
    func apply(_ states: [UUID: PageState]) {
        var old: [UUID: PageState] = [:]
        for (id, state) in states {
            guard let page = library[page: id] else { continue }
            old[id] = PageState(ink: state.ink == nil ? nil : ink(of: id), notes: page.notes)
        }
        // When a page with new ink goes away, all undo steps go too. A window that is not on the
        // screen has no undo steps.
        let owner = states.keys.compactMap { library.document(ofPage: $0) }.first
        let target = owner?.window == nil ? view : owner.flatMap { windowViews[$0.id] }
        target?.undoManager?.registerUndo(withTarget: self) { $0.apply(old) }
        for (id, state) in states {
            if let ink = state.ink { setInk(ink, of: id) }
            guard var page = library[page: id], page.notes != state.notes else { continue }
            page.notes = state.notes
            library[page: id] = page
            pageChanged(id)
            views.forEach { $0.showNotes(state.notes, of: id) }
        }
        saveLibrary()
    }

    /// Draws the notes again, for example after the user selected a different size.
    func showAllNotes() {
        for view in views {
            for id in view.livePages { view.showNotes(library[page: id]?.notes ?? [], of: id) }
        }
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

    /// The user circles an area in the open document, or in a notebook window.
    func pickArea(in window: UUID? = nil) {
        cancelPicking()
        let view = window.flatMap { windowViews[$0] } ?? self.view
        picking = true
        view.pickArea { [weak self] page in
            var actions: [AreaPicker.Action] = [
                .init(title: "Copy", icon: "doc.on.doc") { self?.copy($0, on: page) },
                .init(title: "Cut", icon: "scissors") { self?.cut($0, on: page) },
                .init(title: "Ask", icon: "sparkles") { self?.ask(.ask, on: page, area: $0) },
                .init(title: "Explain", icon: "lightbulb") { self?.ask(.explain, on: page, area: $0) },
                .init(title: "Delete", icon: "trash", destructive: true) { self?.erase($0, on: page) }
            ]
            if self?.library[page: page]?.pdfPage != nil {
                actions.insert(.init(title: "Notebook", icon: "square.and.pencil") { self?.addWindow(on: page, area: $0) }, at: 4)
            }
            return actions
        } ended: { [weak self] in
            self?.picking = false
        }
    }

    func cancelPicking() {
        if picking { picking = false }
        views.forEach { $0.cancelPicking() }
    }

    /// The page is the memory of the AI, so each request also shows the full page.
    func ask(_ mode: PCClient.Mode, on id: UUID? = nil, area: CGRect? = nil, text: String? = nil) {
        guard ready() else { return }
        let page = id.flatMap { library[page: $0] } ?? pages[index]
        let picked = area != nil
        let area = (area ?? page.rect).insetBy(dx: -12, dy: -12).intersection(page.rect).integral
        let content = readable(page)
        // The user can also ask about the text of a PDF, but only new ink can continue.
        let hasText = mode != .continue && (content.sheet?.rect.intersects(area) == true
            || picked && content.notes.contains { $0.printed != nil && $0.frame.intersects(area) })
        guard hasText || content.ink.strokes.contains(where: { $0.renderBounds.intersects(area) }) else {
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
        question.text = text.map { String($0.prefix(PCClient.maxText)) }
        let document = library.document(ofPage: page.id)
        if let document, let window = document.window {
            // A window has small pages, so Claude also sees the two pages before this one.
            let before = document.pages.prefix(while: { $0.id != page.id }).suffix(2).map(readable)
            if picked || !before.isEmpty {
                let height = page.size.height * CGFloat(before.count)
                let pageScale = PictureScale.best(for: CGSize(width: page.size.width, height: height + page.size.height))
                question.page = PageRenderer.strip(before + [content], scale: pageScale)
                question.area = box(area.offsetBy(dx: 0, dy: height), pageScale)
            }
            if let book = library[page: window.page] {
                let bookScale = PictureScale.best(for: book.size)
                question.book = PageRenderer.png(readable(book), area: book.rect, scale: bookScale)
                question.bookArea = box(window.area, bookScale)
            }
        } else if area != page.rect {
            let pageScale = PictureScale.best(for: page.size)
            question.page = picture(page.rect, pageScale)
            question.area = box(area, pageScale)
        }
        if mode == .continue, let answered = page.answered {
            let new = content.ink.strokes.filter { $0.path.creationDate > answered }.map(\.renderBounds)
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
                await add(reply.notes, to: page.id, area: area, scale: scale, picked: picked)
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func ready() -> Bool {
        if !connection.isComplete { needsConnection = true }
        return connection.isComplete && !asking
    }

    /// The page for Claude, with the text of answers that the user closed.
    private func readable(_ page: Page) -> PageContent {
        var page = page
        page.notes = page.notes.map(\.isOpen)
        return content(of: page)
    }

    /// The user can write or change the page while the PC works, so this reads the page again.
    private func add(_ answers: [PCClient.Answer], to id: UUID, area: CGRect, scale: Double, picked: Bool) async {
        // New ink on a page would stop the line that the user draws at this moment.
        while views.contains(where: \.isWriting) { try? await Task.sleep(for: .milliseconds(200)) }
        let answers = answers.filter { !$0.text.isEmpty }
        guard let page = library[page: id], !answers.isEmpty else { return }
        if page.pdfPage != nil {
            addWindow(on: id, area: area, answers: answers.map { ($0.title, $0.text) })
        } else {
            printAnswers(answers, on: page, area: area, scale: scale, picked: picked)
        }
    }

    // MARK: Copy and paste

    private static let inkType = "com.apple.drawing"

    /// Copies ink and a picture of it. If the area has only AI notes, it copies their text.
    /// The result is false if there was nothing to copy.
    @discardableResult
    func copy(_ area: CGRect, on id: UUID) -> Bool {
        let strokes = ink(of: id).strokes.filter { Selection.includes($0.renderBounds, in: area) }
        let notes = (library[page: id]?.notes ?? []).filter { Selection.includes($0.frame, in: area) }
        if !strokes.isEmpty {
            let ink = PKDrawing(strokes: strokes)
            let bounds = notes.reduce(ink.bounds) { $0.union($1.frame) }.insetBy(dx: -12, dy: -12)
            UIPasteboard.general.setItems([[
                Self.inkType: ink.dataRepresentation(),
                "public.png": PageRenderer.png(
                    PageContent(ink: ink, notes: notes.map(\.isOpen), sheet: nil), area: bounds, scale: 2
                )
            ]])
        } else if !notes.isEmpty {
            UIPasteboard.general.string = notes.map(\.fullText).joined(separator: "\n\n")
        } else {
            message = "There is nothing to copy here."
            return false
        }
        return true
    }

    func cut(_ area: CGRect, on id: UUID) {
        if copy(area, on: id) { erase(area, on: id) }
    }

    /// Removes the ink and the AI notes in the area.
    func erase(_ area: CGRect, on id: UUID) {
        let all = ink(of: id).strokes
        let strokes = all.filter { !Selection.includes($0.renderBounds, in: area) }
        let notes = (library[page: id]?.notes ?? []).filter { Selection.includes($0.frame, in: area) }
        guard strokes.count < all.count || !notes.isEmpty else {
            message = "There is nothing to delete here."
            return
        }
        let gone = Set(notes.map(\.id))
        apply([id: PageState(
            ink: PKDrawing(strokes: strokes), notes: (library[page: id]?.notes ?? []).filter { !gone.contains($0.id) }
        )])
    }

    func paste() {
        guard let data = UIPasteboard.general.data(forPasteboardType: Self.inkType),
              let ink = try? PKDrawing(data: data), !ink.strokes.isEmpty else {
            message = "There is no copied ink. Circle some ink and tap Copy first."
            return
        }
        let view = activeView ?? self.view
        let window = windowViews.first { $0.value === view }.flatMap { library[document: $0.key] }
        let document = window ?? library.document
        let page = document.pages[document.index]
        let move = Selection.offset(of: ink.bounds, toCenter: view.visibleCenter(on: page.id), on: page.size)
        let moved = ink.transformed(using: CGAffineTransform(translationX: move.dx, y: move.dy))
        apply([page.id: PageState(ink: self.ink(of: page.id).appending(moved), notes: page.notes)])
    }

    // MARK: Files

    func exportPDF() -> URL? {
        saveNow()
        let document = library.document
        let url = FileManager.default.temporaryDirectory.appending(path: "\(document.fileName).pdf")
        // The pages of a notebook window follow the PDF page that they belong to.
        let pages = document.pages.flatMap { page in [page] + library.windows(onPage: page.id).flatMap(\.pages) }
        let written = Set(pagesWithContent(document).map(\.id)).union(library.windows(of: document).flatMap(\.pages).map(\.id))
        let done = PageRenderer.write(pages, source: pdfURL(document.id), to: url) { page in
            written.contains(page.id) ? content(of: page) : nil
        }
        if !done { message = "The PDF export failed." }
        return done ? url : nil
    }

    /// All pages with lines, but only the PDF pages that the user wrote on.
    func pagesWithContent(_ document: Document) -> [Page] {
        let marked = Set(library.documents.compactMap(\.window?.page))
        return document.pages.filter { page in
            page.pdfPage == nil || !page.notes.isEmpty || marked.contains(page.id) || backupQueue.changed[page.id] != nil
                || FileManager.default.fileExists(atPath: inkURL(page.id).path)
        }
    }

    private func inkChanged(_ id: UUID) {
        unsaved.insert(id)
        pendingSave?.cancel()
        status = "Not saved"
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        for id in unsaved { save(id) }
    }

    /// Returns false if the ink is only on the screen.
    @discardableResult
    private func save(_ id: UUID) -> Bool {
        guard unsaved.contains(id), let ink = screenInk(of: id) else { return true }
        // A page that has no ink and never had ink needs no file.
        if !ink.strokes.isEmpty || FileManager.default.fileExists(atPath: inkURL(id).path) {
            let data = ink.dataRepresentation()
            // Opening a page can also cause a save. Do not back up a page that did not change.
            if data != (try? Data(contentsOf: inkURL(id))) {
                guard write(data, to: inkURL(id)) else { return false }
                pageChanged(id)
            }
        }
        unsaved.remove(id)
        if unsaved.isEmpty { status = "Saved" }
        return true
    }

    func saveLibrary() {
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
        if ProcessInfo.processInfo.arguments.contains("--sample-text") { sampleText() }
        if ProcessInfo.processInfo.arguments.contains("--sample-print") { samplePrint() }
        if ProcessInfo.processInfo.arguments.contains("--sample-window") { sampleWindow() }
        guard ProcessInfo.processInfo.arguments.contains("--sample-ask") else { return }
        let strokes = [150.0, 400.0, 1000.0].map(sampleStroke)
        setInk(PKDrawing(strokes: strokes), of: pages[index].id)
        // Immediately, so that the app does not have the list of models yet.
        ask(.continue)
    }

    private var openInk: PKDrawing { ink(of: pages[index].id) }

    private func sampleStroke(top: Double) -> PKStroke {
        let points = (0..<120).map { i in
            PKStrokePoint(
                location: CGPoint(x: 100 + Double(i) * 4, y: top + 30 * sin(Double(i) / 4)),
                timeOffset: Double(i) / 120, size: CGSize(width: 5, height: 5),
                opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2
            )
        }
        return PKStroke(
            ink: PKInk(Pencil.ink, color: .black),
            path: PKStrokePath(controlPoints: points, creationDate: Date())
        )
    }

    /// Shows the menu for a screenshot, then copies, pastes and undoes, and writes the results.
    private func sampleSelect() {
        let area = CGRect(x: 80, y: 100, width: 520, height: 110)
        Task {
            try? await Task.sleep(for: .seconds(2))
            let page = pages[index].id
            pickArea()
            view.circleForTest(area, on: page)
            try? await Task.sleep(for: .seconds(10))
            cancelPicking()
            var counts = [openInk.strokes.count]
            copy(area, on: page)
            paste()
            counts.append(openInk.strokes.count)
            try? await Task.sleep(for: .seconds(5))
            undo()
            counts.append(openInk.strokes.count)
            let picture = UIPasteboard.general.data(forPasteboardType: "public.png")?.count ?? 0
            // Cut the first line and its note, then undo, redo and undo. Each result is ink/notes.
            var steps: [String] = []
            let actions: [() -> Void] = [
                { self.cut(CGRect(x: 80, y: 100, width: 520, height: 180), on: page) },
                { self.undo() },
                { self.redo() },
                { self.undo() }
            ]
            for action in actions {
                action()
                steps.append("\(openInk.strokes.count)/\(pages[index].notes.count)")
                // Undo joins changes that occur at the same moment.
                try? await Task.sleep(for: .seconds(1))
            }
            let result = counts.map(String.init).joined(separator: " ") + (picture > 1000 ? " picture" : "")
                + " cut " + steps.joined(separator: " ")
                + " \(NoteStyle.font.fontName)"
                + (view.menuIsOpen ? " menu still open" : "")
            write(Data(result.utf8), to: .documentsDirectory.appending(path: "select-test.txt"))

            // Explain an area, continue with no new ink, then continue with one new line.
            ask(.explain, area: area)
            await waitForAnswer()
            ask(.continue)
            await waitForAnswer()
            setInk(openInk.appending(PKDrawing(strokes: [sampleStroke(top: 1200)])), of: page)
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
            results.append("windows \(openWindows.count) with \(openWindows.first?.pages[0].notes.count ?? 0) answers")
            results.append("\(pages[0].notes.count) cards")
            setInk(PKDrawing(strokes: [sampleStroke(top: 1000)]), of: pages[0].id)
            try? await Task.sleep(for: .seconds(10)) // Screenshot of page 1.
            showPage(2)
            try? await Task.sleep(for: .seconds(8)) // Screenshot of the turned page.
            showPage(1)
            // The app must save this ink when the tab changes immediately after it.
            setInk(PKDrawing(strokes: [sampleStroke(top: 900)]), of: pages[1].id)
            let (book, other) = (library.current, library.tabs[0])
            openDocument(other)
            results.append("notebook page \(index + 1)")
            openDocument(book)
            results.append("book page \(index + 1)")
            results.append("strokes \(openInk.strokes.count)")
            let files = pages.map { FileManager.default.fileExists(atPath: inkURL($0.id).path) ? "1" : "0" }
            results.append("ink files \(files.joined())")
            let export = exportPDF().flatMap { PDFDocument(url: $0) }
            results.append("export \(export?.pageCount ?? 0)")
            // The page of the window is after the page that it belongs to.
            for (i, text) in ["Derivatives", "Demo note", "Slide", "Turned"].enumerated() {
                results.append(export?.page(at: i)?.string?.contains(text) == true ? "with text" : "no text")
            }
            write(Data(results.joined(separator: ", ").utf8), to: .documentsDirectory.appending(path: "pdf-test.txt"))
            try? await Task.sleep(for: .seconds(6)) // Screenshot of the slide.
            let down = view.scrollForTest(pages: 1).map { "\($0 + 1)" } ?? "none"
            let up = view.scrollForTest(pages: -2).map { "\($0 + 1)" } ?? "none"
            let scroll = "scroll to \(down), \(up), open page \(index + 1), \(view.zoomOutForTest()) pages on the screen"
            let widths = "\(Pencil.width > Pencil.ink.defaultWidth ? "wider" : "not wider"): "
                + "\(Pencil.width), normal \(Pencil.ink.defaultWidth), range \(Pencil.ink.validWidthRange)"
            write(Data(widths.utf8), to: .documentsDirectory.appending(path: "pencil-test.txt"))
            write(Data(scroll.utf8), to: .documentsDirectory.appending(path: "scroll-test.txt"))
        }
    }

    /// Selects three lines of the imported PDF, shows the menu, and explains them.
    private func sampleText() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard let book = library.documents.first(where: \.isPDF) else { return }
            openDocument(book.id)
            showPage(0)
            pencil.mode = .selectText
            // Each line on a normal, a wide and a turned page must be at the place of its own touch.
            var (found, all) = (0, 0)
            for page in pages {
                guard let sheet = sheet(for: page) else { continue }
                for line in sheet.textLines {
                    all += 1
                    let hit = sheet.line(at: CGPoint(x: line.midX, y: line.midY))?.bounds ?? .zero
                    if hit.insetBy(dx: -2, dy: -2).contains(line), line.insetBy(dx: -2, dy: -2).contains(hit) { found += 1 }
                }
            }
            let text = view.selectTextForTest(
                from: CGPoint(x: 118, y: 165), to: CGPoint(x: 900, y: 239), on: pages[0].id
            )
            let string = (text?.string ?? "nothing").split(separator: "\n").joined(separator: "|")
            let result = "\(found) of \(all) lines, \(text?.lines.count ?? 0) selected: \(string)"
            write(Data(result.utf8), to: .documentsDirectory.appending(path: "text-test.txt"))
            try? await Task.sleep(for: .seconds(8)) // Screenshot.
            if let text { ask(.explain, on: pages[0].id, area: text.bounds, text: text.string) }
        }
    }

    /// Where the ink and the answers are on all pages, in rows.
    private func rowsForTest() -> String {
        pages.map { page in
            let rows = Rows(page.size)
            let strokes = self.ink(of: page.id).strokes.map { "\(rows.row(at: $0.renderBounds.midY))" }
            let answers = page.notes.map { "a\(rows.row(at: $0.y + 1))+\($0.printed?.rows ?? 0)" }
            return (strokes + answers).joined(separator: " ")
        }.joined(separator: " / ")
    }

    private func step(_ action: () -> Void) async -> String {
        action()
        // Undo joins changes that occur at the same moment.
        try? await Task.sleep(for: .seconds(1))
        return rowsForTest()
    }

    private func sampleAnswer(_ lines: Int) -> PCClient.Answer {
        let text = (1...lines).map { "Line \($0) of the answer: x² + y₁ = α" }.joined(separator: "\n")
        return PCClient.Answer(title: "The answer", text: text, box: [])
    }

    /// A power must be above the line of the text, and an index must be below it.
    private func powersForTest() -> String {
        guard let x = NoteStyle.inkForTest("x"), let power = NoteStyle.inkForTest("x²"),
              let index = NoteStyle.inkForTest("x₂") else { return "no ink" }
        func place(_ ink: (top: Double, bottom: Double)) -> String {
            [ink.top < x.top - 1 ? "above" : nil, ink.bottom > x.bottom + 1 ? "below" : nil]
                .compactMap { $0 }.joined(separator: "+")
        }
        return "power \(place(power)), index \(place(index))"
    }

    /// Prints answers in a new notebook until the writing needs a second page, then changes them.
    private func samplePrint() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            write(Data(powersForTest().utf8), to: .documentsDirectory.appending(path: "power-test.txt"))
            addNotebook()
            let id = pages[0].id
            setInk(PKDrawing(strokes: [165.0, 252.0, 1306.0].map(sampleStroke)), of: id)
            let first = CGRect(x: 80, y: 100, width: 520, height: 100)
            var results = [rowsForTest()]
            for lines in [3, 7] {
                results.append(await step {
                    self.printAnswers([self.sampleAnswer(lines)], on: self.pages[0], area: first, scale: 1, picked: true)
                })
            }
            guard let note = pages[0].notes.first?.id else { return }
            results.append(await step { self.deleteNote(note) })
            results.append(await step { self.undo() })
            results.append(await step { self.undo() })
            results.append(await step { self.redo() })
            write(Data(results.joined(separator: "\n").utf8), to: .documentsDirectory.appending(path: "print-test.txt"))
            changeAnswer(note) { $0.highlighted = true }
            try? await Task.sleep(for: .seconds(6)) // Screenshot.
            changeAnswer(note) { $0.closed = true }
            if let last = pages[0].notes.last { view.selectPrintForTest(last, on: id) }
        }
    }

    /// Writes a question in the window of the PDF, asks, and closes the window to a dot.
    private func sampleWindow() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard let book = library.listed.first(where: \.isPDF) else { return }
            openDocument(book.id)
            showPage(0)
            guard let window = openWindows.first else { return }
            var results = ["windows \(openWindows.count)"]
            let page = window.pages[0].id
            setInk(PKDrawing(strokes: [sampleStroke(top: 560)]).transformed(using: .init(scaleX: 0.7, y: 1)), of: page)
            ask(.ask, on: page, area: CGRect(x: 40, y: 510, width: 440, height: 90))
            await waitForAnswer()
            addWindow(on: pages[0].id, area: CGRect(x: 100, y: 900, width: 300, height: 60))
            results.append("windows \(openWindows.count)")
            let answers = library[document: window.id]?.pages.map { "\($0.notes.count)" } ?? []
            results.append("answers \(answers.joined(separator: "+"))")
            try? await Task.sleep(for: .seconds(8)) // Screenshot of two windows.
            toggleWindow(window.id)
            results.append("windows \(openWindows.count)")
            results.append("ink \(loadInk(page).strokes.count)")
            results.append("dots \(dots(on: pages[0]).count)")
            write(Data(results.joined(separator: ", ").utf8), to: .documentsDirectory.appending(path: "window-test.txt"))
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
