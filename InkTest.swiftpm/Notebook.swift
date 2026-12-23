import PencilKit

/// Owns the pages, saves them, and sends them to the PC.
@MainActor
final class Notebook: NSObject, ObservableObject, PKCanvasViewDelegate {
    let canvas = InkCanvasView()
    @Published private(set) var pages: [Page] = []
    @Published private(set) var index = 0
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

    private static func savedQueue() -> BackupQueue {
        UserDefaults.standard.data(forKey: "backup-queue")
            .flatMap { try? JSONDecoder().decode(BackupQueue.self, from: $0) } ?? BackupQueue()
    }

    private func pageChanged(_ id: UUID) {
        backupQueue.pageChanged(id)
        backupSoon()
    }

    private let folder = URL.documentsDirectory
    private var indexURL: URL { folder.appending(path: "notebook.json") }
    private var pendingSave: Task<Void, Never>?

    override init() {
        super.init()
        loadPages()
        showPage(0)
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

    func showPage(_ newIndex: Int) {
        guard pages.indices.contains(newIndex) else { return }
        saveNow()
        cancelPicking()
        index = newIndex
        canvas.drawing = loadInk(pages[index].id)
        // Undo must not bring ink from a different page onto this one.
        canvas.undoManager?.removeAllActions()
        canvas.notesLayer.show(pages[index].notes)
    }

    func addPage() {
        let page = Page()
        pages.insert(page, at: index + 1)
        savePages()
        pageChanged(page.id)
        showPage(index + 1)
    }

    func deletePage() {
        pendingSave?.cancel()
        pendingSave = nil
        let old = pages[index]
        var rest = pages
        rest.remove(at: index)
        if rest.isEmpty { rest = [Page()] }
        index = min(index, rest.count - 1)
        pages = rest
        savePages()
        try? FileManager.default.removeItem(at: inkURL(old.id))
        backupQueue.pageDeleted(old.id)
        backupSoon()
        showPage(index)
    }

    func addRestored(_ restored: [Page]) {
        saveNow()
        // A new install has one page with nothing on it.
        let blank = pages.count == 1 && pages[0].notes.isEmpty && canvas.drawing.strokes.isEmpty
        if blank {
            backupQueue.pageDeleted(pages[0].id)
            try? FileManager.default.removeItem(at: inkURL(pages[0].id))
            pages = restored
        } else {
            pages += restored
        }
        savePages()
        showPage(blank ? 0 : index)
        backupSoon()
    }

    // MARK: Notes

    func changeNote(_ id: UUID, _ change: (inout AINote) -> Void) {
        guard let i = pages[index].notes.firstIndex(where: { $0.id == id }) else { return }
        change(&pages[index].notes[i])
        notesChanged()
    }

    func deleteNote(_ id: UUID) {
        pages[index].notes.removeAll { $0.id == id }
        notesChanged()
    }

    private func notesChanged() {
        pageChanged(pages[index].id)
        savePages()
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
        guard canvas.drawing.strokes.contains(where: { $0.renderBounds.intersects(area) }) else {
            message = "There is no ink here. Write something first."
            return
        }
        let scale = PictureScale.best(for: area.size)
        func picture(_ area: CGRect, _ scale: Double) -> Data {
            PageRenderer.png(drawing: canvas.drawing, notes: page.notes, area: area, scale: scale)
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
                if mode == .continue, let i = pages.firstIndex(where: { $0.id == page.id }) {
                    pages[i].answered = sent
                }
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
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        let ink = i == index ? canvas.drawing : loadInk(id)
        var obstacles = ink.strokes.map(\.renderBounds) + pages[i].notes.map(\.frame)
        for answer in answers where !answer.text.isEmpty {
            let anchor = PictureScale.pageRect(box: answer.box, area: area, scale: scale) ?? area
            let point = NotePlacer.place(
                size: NoteStyle.size(of: answer.text), near: anchor, avoiding: obstacles
            )
            let note = AINote(text: answer.text, x: point.x, y: point.y)
            pages[i].notes.append(note)
            obstacles.append(note.frame)
        }
        pageChanged(id)
        savePages()
        if i == index { canvas.notesLayer.show(pages[i].notes) }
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
                "public.png": PageRenderer.png(drawing: ink, notes: notes, area: bounds, scale: 2)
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
        pages[index].notes.removeAll { note in removing.contains { $0.id == note.id } }
        pages[index].notes += adding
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
        let url = FileManager.default.temporaryDirectory.appending(path: "Notebook.pdf")
        do {
            try PageRenderer.pdf(pages: pages.map { (loadInk($0.id), $0.notes) }, to: url)
            return url
        } catch {
            message = "The PDF export failed: \(error.localizedDescription)"
            return nil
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
        let data = canvas.drawing.dataRepresentation()
        // Opening a page can also cause a save. Do not back up a page that did not change.
        if data != (try? Data(contentsOf: inkURL(id))) { pageChanged(id) }
        write(data, to: inkURL(id))
    }

    private func savePages() {
        do {
            write(try JSONEncoder().encode(pages), to: indexURL)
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

    private func loadPages() {
        if FileManager.default.fileExists(atPath: indexURL.path) {
            do {
                pages = try JSONDecoder().decode([Page].self, from: Data(contentsOf: indexURL))
            } catch {
                keepBadFile(indexURL)
                pages = pagesFromInkFiles()
            }
        }
        if pages.isEmpty {
            pages = [Page()]
            savePages()
        }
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

    private func waitForAnswer() async {
        while asking { try? await Task.sleep(for: .milliseconds(200)) }
    }
}
#endif
