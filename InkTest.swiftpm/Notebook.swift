import PDFKit
import PencilKit

/// Owns the documents, saves them, and sends them to the PC.
@MainActor
final class Notebook: NSObject, ObservableObject {
    let view = PagesView()
    @Published var library = Library()
    @Published private(set) var importing = false
    /// The advisor writes on a page now.
    @Published var asking = false
    @Published private(set) var picking = false
    @Published private(set) var status = "Saved"
    @Published var message: String?
    @Published var editing: AINote?
    @Published var needsConnection = false
    @Published private(set) var options = Notebook.savedOptions()
    @Published var lastModel: String?
    @Published var model = UserDefaults.standard.string(forKey: "ai-model") {
        didSet { UserDefaults.standard.set(model, forKey: "ai-model") }
    }
    @Published var effort = UserDefaults.standard.string(forKey: "ai-effort") {
        didSet { UserDefaults.standard.set(effort, forKey: "ai-effort") }
    }
    // Used by NotebookAsk.swift and NotebookStudy.swift.
    var askTask: Task<Void, Never>?
    /// The answers that the advisor writes now, by their page.
    var live: [UUID: [LiveCard]] = [:]
    var liveTimer: Task<Void, Never>?
    let draft = ChatDraft()
    @Published var chatting = false
    var chatTask: Task<Void, Never>?
    /// The part of a page that the next message is about.
    @Published var chatTopic: ChatTopic?
    @Published var panelOpen = false
    @Published var watching = UserDefaults.standard.bool(forKey: "advisor-watches") {
        didSet {
            UserDefaults.standard.set(watching, forKey: "advisor-watches")
            if watching { watchSoon(focusPage) } else { watchTask?.cancel() }
        }
    }
    /// The advisor looks at the page now, without a question.
    @Published var looking = false
    var watchTask: Task<Void, Never>?
    var lastLook = Date.distantPast
    var readTask: Task<Void, Never>?
    var reading = false
    @Published var learner = Learner.load() { didSet { learner.save() } }
    /// What the app does now, for example "Reading page 3 of 12".
    @Published var progress: String?
    /// The place of all pages and panels on the screen.
    var workspace = CGRect.zero

    var connection = Connection.load() {
        didSet {
            loadOptions()
            backupSoon(after: 1)
        }
    }

    /// The view of each open notebook window, by the id of its document.
    /// The document beside the open one is also here.
    private(set) var windowViews: [UUID: PagesView] = [:]
    /// The last one is in front of the others.
    @Published private var windowOrder: [UUID] = []
    /// The view that the user wrote in last. Undo and Paste work there.
    private weak var activeView: PagesView?
    var views: [PagesView] { [view] + windowViews.values }

    @Published var pencil = Pencil.load() {
        didSet {
            views.forEach { $0.tool = pencil.tool }
            showSelecting()
            pencil.save()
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
        fitOldAnswers()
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
        view.onTapMark = { [weak self] in self?.showMark($0, on: $1, from: $2) }
        view.onChangePicture = { [weak self] in self?.changePicture($0, on: $1, frame: $2) }
        view.liveCards = { [weak self] in self?.live[$0] ?? [] }
        view.printActions = { [weak self] id in
            @MainActor func action(_ title: String, _ icon: String, _ look: UIMenuElement.Attributes = [], _ run: @escaping () -> Void) -> UIAction {
                UIAction(title: title, image: UIImage(systemName: icon), attributes: look) { _ in run() }
            }
            // A page of the textbook that the answer names.
            let links = Markdown.pages(in: self?.note(id)?.text ?? "").prefix(3).map { number in
                action("p. \(number)", "book") { self?.showBookPage(number) }
            }
            return links + [
                action("Close", "circle.fill") { self?.changeAnswer(id) { $0.closed = true } },
                action("Highlight", "highlighter") { self?.changeAnswer(id) { $0.highlighted.toggle() } },
                action("Discuss", "bubble.left.and.text.bubble.right") { self?.discuss(note: id) },
                action("Copy", "doc.on.doc") { UIPasteboard.general.string = self?.note(id)?.fullText },
                action("Edit", "pencil") { self?.editNote(id) },
                action("Delete", "trash", .destructive) { self?.deleteNote(id) }
            ]
        }
        view.onUndoCleared = { [weak self] in self?.undoChanged() }
        view.onPencilTap = { [weak self] in self?.pencil.toggleEraser() }
        view.onPencilSqueeze = { [weak self] in
            guard let self else { return }
            if picking { cancelPicking() } else { pickArea() }
        }
        view.onFingerTaps = { [weak self] fingers in
            if fingers == 2 { self?.undo() } else { self?.redo() }
        }
        view.textActions = { [weak self] page in
            [
                .init(title: "Copy", icon: "doc.on.doc") { UIPasteboard.general.string = $0.string },
                .init(title: "Explain", icon: "lightbulb") {
                    self?.ask(.explain, on: page, area: $0.bounds, text: $0.string)
                },
                .init(title: "Discuss", icon: "bubble.left.and.text.bubble.right") { self?.discuss($0.bounds, on: page) },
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

    func content(of page: Page) -> PageContent {
        PageContent(
            ink: ink(of: page.id), notes: page.notes, sheet: sheet(for: page), size: page.size, dots: dots(on: page),
            marks: page.marks ?? [], paper: paper(of: page),
            pictures: (page.pictures ?? []).compactMap { picture in
                self.picture(picture.id).map { PageContent.Photo(id: picture.id, frame: picture.frame, image: $0) }
            }
        )
    }

    func paper(of page: Page) -> Paper { page.paper ?? library.document(ofPage: page.id)?.paper ?? .ruled }

    private static let thumbnails = NSCache<NSString, UIImage>()

    /// A small picture of a page. The key changes when the page changes.
    func thumbnail(_ page: Page, width: CGFloat) async -> UIImage? {
        var parts = [page.id.uuidString, "\(width)", "\(page.written?.timeIntervalSince1970 ?? 0)", paper(of: page).rawValue]
        parts += page.notes.map { "\($0.y) \($0.text.count) \($0.printed?.closed == true)" }
        parts += (page.pictures ?? []).map { "\($0.frame)" }
        let key = parts.joined(separator: "|") as NSString
        if let image = Self.thumbnails.object(forKey: key) { return image }
        // The user possibly scrolls quickly past this page.
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled else { return nil }
        let image = PageRenderer.thumbnail(content(of: page), width: width)
        Self.thumbnails.setObject(image, forKey: key)
        return image
    }

    private static let pictures = NSCache<NSUUID, UIImage>()

    private func picture(_ id: UUID) -> UIImage? {
        if let image = Self.pictures.object(forKey: id as NSUUID) { return image }
        guard let image = UIImage(contentsOfFile: pictureURL(id).path) else { return nil }
        Self.pictures.setObject(image, forKey: id as NSUUID)
        return image
    }

    func pictureURL(_ id: UUID) -> URL { folder.appending(path: "picture-\(id.uuidString).jpg") }

    /// The ink on the screen can be newer than the file.
    func ink(of id: UUID) -> PKDrawing { screenInk(of: id) ?? loadInk(id) }
    func screenInk(of id: UUID) -> PKDrawing? { views.lazy.compactMap { $0.ink(of: id) }.first }

    func setInk(_ ink: PKDrawing, of id: UUID) {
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

    func sheet(for page: Page) -> PDFSheet? {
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

    func view(of document: UUID) -> PagesView? { document == library.current ? view : windowViews[document] }

    /// The document and the page that the user wrote on last. The buttons at the top work with it.
    var focus: Document {
        windowViews.first { $0.value === activeView }.flatMap { library[document: $0.key] } ?? library.document
    }
    var focusPage: Page { focus.pages[focus.index] }

    /// Opens a page of any document that has a tab.
    func showPage(_ id: UUID) {
        guard let document = library.document(ofPage: id), let i = document.pages.firstIndex(where: { $0.id == id }) else { return }
        if let place = document.window {
            if !place.open { toggleWindow(document.id) }
            showPage(place.page)
        } else if document.id == library.companion {
            library.change(document.id) { $0.index = i }
            windowViews[document.id]?.scroll(to: i)
            saveLibrary()
        } else {
            openDocument(document.id)
            showPage(i)
        }
    }

    /// The textbook that the user reads now.
    var openBook: Document? {
        if library.document.isPDF { return library.document }
        return library.companion.flatMap { library[document: $0] }.flatMap { $0.isPDF ? $0 : nil }
    }

    func showBookPage(_ number: Int) {
        guard let book = openBook, let page = book.pages.first(where: { $0.pdfPage == number - 1 }) else { return }
        showPage(page.id)
    }

    /// Changes something of a page that is not its ink, and draws it again.
    func changePage(_ id: UUID, _ change: (inout Page) -> Void) {
        guard var page = library[page: id] else { return }
        change(&page)
        library[page: id] = page
        pageChanged(id)
        saveLibrary()
    }

    func reload(_ id: UUID) {
        if let content = self.content(ofPage: id) { views.forEach { $0.show(content, of: id) } }
    }

    func setPaper(_ paper: Paper) {
        let document = focus
        library.change(document.id) {
            $0.paper = paper
            for i in $0.pages.indices { $0.pages[i].paper = nil }
        }
        documentChanged(document.id)
        saveLibrary()
        for id in view(of: document.id)?.livePages ?? [] { reload(id) }
    }

    func toggleBookmark(_ id: UUID) {
        changePage(id) { $0.bookmarked = $0.bookmarked == true ? nil : true }
    }

    /// The user scrolled to a page or wrote on it.
    private func pageIsCurrent(_ id: UUID) {
        guard let document = library.document(ofPage: id),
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
        if !showsPDF, pencil.mode == .selectText { pencil.mode = .write }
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

    func deletePage(_ id: UUID? = nil) {
        guard let old = library[page: id ?? pages[index].id], old.pdfPage == nil, let document = library.document(ofPage: old.id) else { return }
        cancelPicking()
        library.change(document.id) { document in
            guard let i = document.pages.firstIndex(where: { $0.id == old.id }) else { return }
            document.pages.remove(at: i)
            if document.index > i { document.index -= 1 }
        }
        documentChanged(document.id)
        unsaved.remove(old.id) // Or the page would write its file again when it goes away.
        showAgain(document.id)
        forget([old])
        saveLibrary()
    }

    func duplicatePage(_ id: UUID) {
        saveNow()
        let ink = self.ink(of: id)
        guard let (copy, files) = library.duplicate(id), let document = library.document(ofPage: copy.id) else { return }
        for (old, new) in files { try? FileManager.default.copyItem(at: pictureURL(old), to: pictureURL(new)) }
        if !ink.strokes.isEmpty { write(ink.dataRepresentation(), to: inkURL(copy.id)) }
        documentChanged(document.id)
        pageChanged(copy.id)
        view(of: document.id)?.update(library[document: document.id]?.pages.map(\.id) ?? [])
        saveLibrary()
    }

    func movePage(_ id: UUID, to target: UUID) {
        library.move(id, to: target)
        guard let document = library.document(ofPage: id) else { return }
        documentChanged(document.id)
        view(of: document.id)?.update(document.pages.map(\.id))
        saveLibrary()
    }

    /// After the list of the pages changed.
    private func showAgain(_ id: UUID) {
        if id == library.current { return showDocument() }
        guard let document = library[document: id] else { return }
        windowViews[id]?.show(document.pages.map(\.id), index: document.index, size: document.pages[0].size)
    }

    private func forget(_ pages: [Page]) {
        // Each change of the queue is saved, so change it only once.
        var queue = backupQueue
        for page in pages {
            try? FileManager.default.removeItem(at: inkURL(page.id))
            for picture in page.pictures ?? [] { try? FileManager.default.removeItem(at: pictureURL(picture.id)) }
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
        if library.companion != id { openPDFs[id] = nil }
        saveLibrary()
        if isOpen { showDocument() }
    }

    func addNotebook() {
        let names = Set(library.listed.map(\.name))
        let number = (1...).first { !names.contains("Notebook \($0)") } ?? 1
        add(Document(name: "Notebook \(number)", paper: library.document.isPDF ? nil : library.document.paper))
    }

    /// Shows a document beside the open one, or closes it.
    func setCompanion(_ id: UUID?) {
        saveNow()
        library.companion = id == library.current ? nil : id
        // The second document needs the space, so the small notebooks become dots.
        if library.companion != nil {
            for window in visibleWindows { library.change(window.id) { $0.window?.open = false } }
        }
        cancelPicking()
        showWindows()
        saveLibrary()
        for page in view.livePages { showDots(on: page) }
    }

    /// The two documents change their places.
    func swapCompanion() {
        if let id = library.companion { openDocument(id) }
    }

    func add(_ document: Document) {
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
        Task { await BookText.shared.forget(id) }
        forget(written)
        try? FileManager.default.removeItem(at: pdfURL(id))
        for document in gone { documentQueue.pageDeleted(document.id) }
        saveLibrary()
    }

    /// Returns false if the import failed. Then there is a message for the user.
    func importPDF(_ url: URL) async -> Bool {
        guard !importing else { return false }
        cancelPicking()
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
        return visibleWindows.filter { windowViews[$0.id] != nil }
            .sorted { order[$0.id, default: -1] < order[$1.id, default: -1] }
    }

    private var visibleWindows: [Document] {
        let shown = [library.document] + (library.companion.flatMap { library[document: $0] }.map { [$0] } ?? [])
        return shown.flatMap(library.windows).filter { $0.window?.open == true }
    }

    /// A PDF is on one side of the screen.
    var showsPDF: Bool { library.document.isPDF || library.companion.flatMap { library[document: $0] }?.isPDF == true }

    /// Only a PDF has printed text to select. In a notebook the Pencil writes.
    private func showSelecting() {
        let on = pencil.mode == .selectText
        view.selectsText = on && library.document.isPDF
        for (id, view) in windowViews { view.selectsText = on && library[document: id]?.isPDF == true }
    }

    /// Makes the views of the open windows and of the document at the side, and removes the others.
    private func showWindows() {
        let open = visibleWindows + (library.companion.flatMap { library[document: $0] }.map { [$0] } ?? [])
        for (id, old) in windowViews where !open.contains(where: { $0.id == id }) {
            old.close() // Saves the ink, so the view must still be in the list.
            windowViews[id] = nil
            if activeView === old || activeView == nil { activeView = view }
        }
        for document in open where windowViews[document.id] == nil {
            let new = PagesView(isWindow: document.window != nil, isMain: false)
            connect(new)
            windowViews[document.id] = new
            new.show(document.pages.map(\.id), index: document.index, size: document.pages[0].size)
        }
        windowOrder = windowOrder.filter { windowViews[$0] != nil }
        showSelecting()
        updateUndo()
    }

    /// For the tests: the views of the windows that really are on the screen with their pages.
    var filledWindows: Int { windowViews.values.filter { $0.window != nil && !$0.livePages.isEmpty }.count }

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

    /// The window gets the title of its first answer.
    func nameWindow(_ id: UUID, _ title: String) {
        guard let window = library[document: id], let page = window.window?.page,
              let number = library.document(ofPage: page)?.pages.firstIndex(where: { $0.id == page }) else { return }
        rename(id, to: "p. \(number + 1) · \(Markdown.plain(title))")
        showDots(on: page)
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
    @discardableResult
    func addWindow(on id: UUID, area: CGRect, title: String = "Notes", answer: String? = nil) -> UUID? {
        guard let book = library.document(ofPage: id), let number = book.pages.firstIndex(where: { $0.id == id }) else { return nil }
        let document = Document(
            name: "p. \(number + 1) · \(title)", pages: [Page(small: true)],
            window: WindowPlace(page: id, area: area, frame: firstFrame(on: id, area: area))
        )
        library.add(document)
        documentChanged(document.id)
        pageChanged(document.pages[0].id)
        if let answer { printAnswers([(0, title, answer)], on: document.pages[0].id) }
        bringToFront(document.id)
        showWindows()
        showDots(on: id)
        saveLibrary()
        return document.id
    }

    /// A new window stands beside the selected part, so that the user can still read it.
    private func firstFrame(on id: UUID, area: CGRect) -> CGRect? {
        guard let book = library.document(ofPage: id), let view = self.view(of: book.id), view.window != nil, workspace.width > 0,
              let a = view.onScreen(area.origin, of: id),
              let b = view.onScreen(CGPoint(x: area.maxX, y: area.maxY), of: id) else { return nil }
        let place = view.convert(CGRect(origin: view.bounds.origin, size: view.bounds.size), to: nil).offsetBy(dx: -workspace.minX, dy: -workspace.minY)
        let part = CGRect(x: a.x + place.minX, y: a.y + place.minY, width: b.x - a.x, height: b.y - a.y)
        return WindowRoom.frame(beside: part, in: place)
    }

    func dots(on page: Page) -> [PageDot] {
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
        if let page = library[page: id] { views.forEach { $0.showDots(dots(on: page), of: id) } }
    }

    // MARK: Notes

    func note(_ id: UUID) -> AINote? { library.page(ofNote: id)?.notes.first { $0.id == id } }

    func editNote(_ id: UUID) { editing = note(id) }

    // A note can be on each page that is on the screen, not only on the open page.
    private func changeNote(_ id: UUID, _ change: (inout AINote) -> Void) {
        guard var page = library.page(ofNote: id),
              let i = page.notes.firstIndex(where: { $0.id == id }) else { return }
        change(&page.notes[i])
        apply([page.id: PageState(page)])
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
        guard let note = self.note(id), var page = library.page(ofNote: id) else { return }
        guard note.printed == nil else { return deleteAnswer(id) }
        page.notes.removeAll { $0.id == id }
        apply([page.id: PageState(page)])
    }

    /// What is on a page. Nil is ink that does not change.
    struct PageState {
        var ink: PKDrawing?
        var notes: [AINote]
        var marks: [Mark]
        var pictures: [Picture]

        init(_ page: Page, ink: PKDrawing? = nil) {
            self.ink = ink
            (notes, marks, pictures) = (page.notes, page.marks ?? [], page.pictures ?? [])
        }

        func differs(from other: PageState) -> Bool {
            (notes, marks) != (other.notes, other.marks) || pictures != other.pictures
        }
    }

    /// Changes some pages in one step that the user can undo and redo.
    func apply(_ states: [UUID: PageState]) {
        var old: [UUID: PageState] = [:]
        for (id, state) in states {
            guard let page = library[page: id] else { continue }
            old[id] = PageState(page, ink: state.ink == nil ? nil : ink(of: id))
        }
        // When a page with new ink goes away, all undo steps go too. A window that is not on the
        // screen has no undo steps.
        let owner = states.keys.compactMap { library.document(ofPage: $0) }.first
        let target = owner.flatMap { self.view(of: $0.id) }
        target?.undoManager?.registerUndo(withTarget: self) { $0.apply(old) }
        for (id, state) in states {
            if let ink = state.ink { setInk(ink, of: id) }
            guard var page = library[page: id], PageState(page).differs(from: state) else { continue }
            page.notes = state.notes
            page.marks = state.marks.isEmpty ? nil : state.marks
            page.pictures = state.pictures.isEmpty ? nil : state.pictures
            library[page: id] = page
            pageChanged(id)
            reload(id)
        }
        saveLibrary()
    }

    /// Draws the notes again, for example after the user selected a different size.
    func showAllNotes() {
        for view in views {
            for id in view.livePages { view.showNotes(library[page: id]?.notes ?? [], of: id) }
        }
    }

    // MARK: Models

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

    /// The user circles an area on any page on the screen.
    func pickArea() {
        cancelPicking()
        picking = true
        for view in views {
            view.pickArea { [weak self] page in self?.areaActions(page) ?? [] } ended: { [weak self] in self?.cancelPicking() }
        }
    }

    private func areaActions(_ page: UUID) -> [AreaPicker.Action] {
        var actions: [AreaPicker.Action] = [
            .init(title: "Ask", icon: "sparkles") { [weak self] in self?.ask(.ask, on: page, area: $0) },
            .init(title: "Hint", icon: "lightbulb") { [weak self] in self?.ask(.hint, on: page, area: $0) },
            .init(title: "Explain", icon: "text.magnifyingglass") { [weak self] in self?.ask(.explain, on: page, area: $0) },
            .init(title: "Check", icon: "checkmark.circle") { [weak self] in self?.ask(.check, on: page, area: $0) },
            .init(title: "Discuss", icon: "bubble.left.and.text.bubble.right") { [weak self] in self?.discuss($0, on: page) },
            .init(title: "Copy", icon: "doc.on.doc") { [weak self] in self?.copy($0, on: page) },
            .init(title: "Cut", icon: "scissors") { [weak self] in self?.cut($0, on: page) },
            .init(title: "Delete", icon: "trash", destructive: true) { [weak self] in self?.erase($0, on: page) }
        ]
        if library[page: page]?.pdfPage != nil {
            actions.insert(.init(title: "Notebook", icon: "square.and.pencil") { [weak self] in self?.addWindow(on: page, area: $0) }, at: 5)
        }
        return actions
    }

    func cancelPicking() {
        if picking { picking = false }
        views.forEach { $0.cancelPicking() }
    }

    // MARK: Copy and paste

    private static let inkType = "com.apple.drawing"

    /// Copies ink and a picture of it. If the area has only AI notes, it copies their text,
    /// and if it has only a photo, it copies the photo.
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
        } else if let picture = library[page: id]?.pictures?.last(where: { Selection.includes($0.frame, in: area) }),
                  let image = UIImage(contentsOfFile: pictureURL(picture.id).path) {
            UIPasteboard.general.image = image
        } else {
            message = "There is nothing to copy here."
            return false
        }
        return true
    }

    func cut(_ area: CGRect, on id: UUID) {
        guard let page = library[page: id], copy(area, on: id) else { return }
        // Copy takes the ink or one photo. The other photos stay on the page, so that nothing is lost.
        let onlyPicture = !page.notes.contains { Selection.includes($0.frame, in: area) }
            && !ink(of: id).strokes.contains { Selection.includes($0.renderBounds, in: area) }
        let photo = onlyPicture ? page.pictures?.last { Selection.includes($0.frame, in: area) }?.id : nil
        erase(area, on: id) { $0 == photo }
    }

    /// Removes the ink, the AI notes and the pictures in the area.
    func erase(_ area: CGRect, on id: UUID, picture isIncluded: (UUID) -> Bool = { _ in true }) {
        let all = ink(of: id).strokes
        let strokes = all.filter { !Selection.includes($0.renderBounds, in: area) }
        let notes = (library[page: id]?.notes ?? []).filter { Selection.includes($0.frame, in: area) }
        let pictures = library[page: id]?.pictures?.contains { isIncluded($0.id) && Selection.includes($0.frame, in: area) } == true
        guard strokes.count < all.count || !notes.isEmpty || pictures else {
            message = "There is nothing to delete here."
            return
        }
        guard let page = library[page: id] else { return }
        let gone = Set(notes.map(\.id))
        var state = PageState(page, ink: PKDrawing(strokes: strokes))
        state.notes.removeAll { gone.contains($0.id) }
        state.marks.removeAll { Selection.includes($0.area, in: area) }
        state.pictures.removeAll { isIncluded($0.id) && Selection.includes($0.frame, in: area) }
        apply([id: state])
    }

    func paste() {
        guard let data = UIPasteboard.general.data(forPasteboardType: Self.inkType),
              let ink = try? PKDrawing(data: data), !ink.strokes.isEmpty else {
            if let image = UIPasteboard.general.image { return addPicture(image) }
            message = "There is nothing to paste. Copy some ink or a picture first."
            return
        }
        let page = focusPage
        let view = self.view(of: focus.id) ?? self.view
        let move = Selection.offset(of: ink.bounds, toCenter: view.visibleCenter(on: page.id), on: page.size)
        let moved = ink.transformed(using: CGAffineTransform(translationX: move.dx, y: move.dy))
        apply([page.id: PageState(page, ink: self.ink(of: page.id).appending(moved))])
    }

    // MARK: Pictures

    /// Puts a photo or a scan on the page that the user looks at.
    func addPicture(_ image: UIImage) {
        let page = focusPage
        let view = self.view(of: focus.id) ?? self.view
        guard image.size.width > 0, image.size.height > 0 else { return }
        // A photo of a phone has many more points than a page can show.
        let most = min(1, 2400 / max(image.size.width * image.scale, image.size.height * image.scale))
        let size = CGSize(width: image.size.width * image.scale * most, height: image.size.height * image.scale * most)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        let id = UUID()
        guard let data = small.jpegData(compressionQuality: 0.82), write(data, to: pictureURL(id)) else { return }
        let scale = min(page.size.width * 0.7 / size.width, page.size.height * 0.5 / size.height)
        let frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        let move = Selection.offset(of: frame, toCenter: view.visibleCenter(on: page.id), on: page.size)
        var state = PageState(page)
        state.pictures.append(Picture(id: id, frame: frame.offsetBy(dx: move.dx, dy: move.dy)))
        apply([page.id: state])
        view.selectPicture(id, on: page.id)
    }

    /// A new place or size. No frame removes the picture. The file stays, so that Undo can bring it back.
    private func changePicture(_ id: UUID, on page: UUID, frame: CGRect?) {
        guard let old = library[page: page] else { return }
        var state = PageState(old)
        guard let i = state.pictures.firstIndex(where: { $0.id == id }) else { return }
        if let frame { state.pictures[i].frame = frame } else { state.pictures.remove(at: i) }
        apply([page: state])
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
            page.pdfPage == nil || !page.notes.isEmpty || page.pictures != nil || page.bookmarked == true || marked.contains(page.id) || backupQueue.changed[page.id] != nil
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
                inkSaved(id, ink)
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

    /// New ink: old marks about erased ink go away, and the advisor can look at the page.
    private func inkSaved(_ id: UUID, _ ink: PKDrawing) {
        guard var page = library[page: id] else { return }
        page.written = Date()
        let marks = page.marks?.filter { mark in ink.strokes.contains { $0.renderBounds.intersects(mark.area) } } ?? []
        let changed = marks.count != page.marks?.count ?? 0
        page.marks = marks.isEmpty ? nil : marks
        library[page: id] = page
        if changed { views.forEach { $0.showMarks(marks, of: id) } }
        saveLibrary()
        watchSoon(page)
        readSoon()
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
