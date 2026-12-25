import PencilKit
import SwiftUI

/// The part of the conversation that Claude writes now. It is a separate object, because each word
/// changes it, and only one small view must draw again.
@MainActor
final class ChatDraft: ObservableObject {
    @Published var text = ""
}

/// What the user talks about in the panel: a part of a page.
struct ChatTopic {
    let page: UUID
    let area: CGRect
    let picture: UIImage
}

/// Things that the advisor does beside the direct questions: it watches, reads, talks, and writes
/// study guides.
extension Notebook {
    private static var arguments: [String] { ProcessInfo.processInfo.arguments }
    private static let pause: Double = arguments.contains("--fast") ? 1 : 3.5

    // MARK: Watch

    /// Looks at a page after a pause in the writing.
    func watchSoon(_ page: Page) {
        watchTask?.cancel()
        guard watching, connection.isComplete else { return }
        let id = page.id
        // Two looks have some seconds between them, also if the user writes quickly.
        let wait = max(Self.pause, 20 - Date().timeIntervalSince(lastLook))
        watchTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            // A new task, because new ink stops the wait but must not stop the look.
            Task { await self?.look(at: id) }
        }
    }

    private func look(at id: UUID) async {
        guard watching, !asking, !looking, let page = library[page: id] else { return }
        let content = readable(page)
        let since = [page.watched, page.answered].compactMap { $0 }.max()
        let new = content.ink.strokes.filter { stroke in since.map { stroke.path.creationDate > $0 } ?? true }
        // One dot or line is not a thought.
        guard new.reduce(CGRect.null, { $0.union($1.renderBounds) }).width > 60 else { return }
        looking = true
        defer { looking = false }
        lastLook = Date()
        let sent = Date()
        let scale = PictureScale.best(for: page.size)
        var question = self.question(.watch, page: page, content: content, area: page.rect, scale: scale, picked: false)
        if let since { question.newInk = newInk(content, since: since, scale: scale) }
        if let old = page.marks, !old.isEmpty {
            question.history = old.map { .init(role: "advisor", text: "Mark that you already made: \($0.title ?? ""): \($0.text)") }
        }
        await addContext(to: &question, page: page, words: page.transcript)
        var found: [PCClient.Answer] = []
        do {
            for try await event in connection.client.ask(question) {
                switch event {
                case .note(let answer): found.append(answer)
                case .text(let text): if !found.isEmpty { found[found.count - 1].text += text }
                case .remember(let fact): learner.remember(fact)
                case .end, .done: break
                }
            }
        } catch {
            return // The user did not ask, so an error is not important.
        }
        library[page: id]?.watched = sent
        let ink = self.ink(of: id).strokes.map(\.renderBounds)
        let marks = found.prefix(2).compactMap { answer -> Mark? in
            guard let kind = answer.kind.flatMap(Mark.Kind.init(rawValue:)), !answer.text.isEmpty,
                  let area = answer.box.flatMap({ PictureScale.pageRect(box: $0, area: page.rect, scale: scale) }),
                  // The user possibly corrected it already.
                  ink.contains(where: { $0.intersects(area) }) else { return nil }
            return Mark(kind: kind, title: answer.title, text: answer.text, area: area)
        }
        guard !marks.isEmpty else { return saveLibrary() }
        changePage(id) { $0.marks = Array((($0.marks ?? []) + marks).suffix(12)) }
        showMarks(on: id)
    }

    func showMarks(on id: UUID) {
        let marks = library[page: id]?.marks ?? []
        views.forEach { $0.showMarks(marks, of: id) }
    }

    func removeMark(_ id: UUID, on page: UUID) {
        changePage(page) { page in
            page.marks?.removeAll { $0.id == id }
            if page.marks?.isEmpty == true { page.marks = nil }
        }
        showMarks(on: page)
    }

    /// Opens a small card at the sign of a mark.
    func showMark(_ id: UUID, on page: UUID, from source: UIView) {
        guard let mark = library[page: page]?.marks?.first(where: { $0.id == id }),
              var top = source.window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let card = UIHostingController(rootView: MarkCard(mark: mark) { [weak top, weak self] action in
            top?.dismiss(animated: true)
            guard let self else { return }
            switch action {
            case .dismiss: removeMark(id, on: page)
            case .discuss: discuss(mark, on: page)
            case .put:
                guard let now = library[page: page] else { return }
                let row = self.row(for: nil, on: now, area: mark.area, scale: 1, picked: true)
                removeMark(id, on: page)
                printAnswers([(row, mark.title, mark.text)], on: page)
            }
        })
        card.modalPresentationStyle = .popover
        card.sizingOptions = .preferredContentSize
        card.popoverPresentationController?.sourceView = source
        card.popoverPresentationController?.sourceRect = source.bounds
        card.popoverPresentationController?.permittedArrowDirections = [.left, .right, .up, .down]
        top.present(card, animated: true)
        if !mark.seen {
            changePage(page) { page in
                for i in page.marks?.indices ?? 0..<0 where page.marks?[i].id == id { page.marks?[i].seen = true }
            }
        }
    }

    // MARK: Read the handwriting

    /// Reads pages with new ink when the user does not write.
    func readSoon() {
        readTask?.cancel()
        guard learner.reads, connection.isComplete else { return }
        readTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.pause * 8))
            guard !Task.isCancelled else { return }
            Task { await self?.readPages() }
        }
    }

    private func readPages() async {
        guard !reading else { return }
        reading = true
        defer { reading = false }
        // The document on the screen is first. Some pages at a time are sufficient.
        let first = [library.document] + library.windows(of: library.document)
        for page in (first + library.documents).flatMap(\.pages).filter(mustRead).prefix(12) {
            // Do not disturb an answer that the user waits for.
            guard learner.reads, !asking, let now = library[page: page.id], mustRead(now) else { continue }
            do { try await read(page.id) } catch { return }
        }
    }

    /// Pages from an older version of the app have ink, but no date of it.
    private func mustRead(_ page: Page) -> Bool {
        page.needsReading || page.written == nil && page.transcript == nil
            && FileManager.default.fileExists(atPath: inkURL(page.id).path)
    }

    /// Changes the handwriting of a page to text.
    func read(_ id: UUID) async throws {
        guard let page = library[page: id] else { return }
        let content = readable(page)
        let ink = content.ink.strokes
        guard !ink.isEmpty else {
            library[page: id]?.transcript = ""
            library[page: id]?.transcribed = page.written
            return
        }
        let question = PCClient.Question(
            mode: .transcribe, image: PageRenderer.png(content, area: page.rect, scale: PictureScale.best(for: page.size))
        )
        let text = try await connection.client.text(question)
        guard library[page: id] != nil else { return } // The user deleted the page.
        // The page can have newer ink now. Then it is read again.
        library[page: id]?.transcript = text
        library[page: id]?.transcribed = page.written
        pageChanged(id)
        saveLibrary()
    }

    // MARK: Clean copy

    /// Makes a tidy copy of all notes in the open document. It adds nothing to them.
    func makeStudyGuide() {
        guard ready() else { return }
        saveNow()
        let source = library.document
        let sheets = source.pages.flatMap { page in [page] + library.windows(onPage: page.id).flatMap(\.pages) }
        let written = sheets.filter { !ink(of: $0.id).strokes.isEmpty || !$0.notes.isEmpty }
        guard !written.isEmpty else {
            message = "There are no notes in this document. Write something first."
            return
        }
        asking = true
        let (model, effort) = (self.model, self.effort)
        askTask = Task {
            var guide: UUID?
            var card: LiveCard?
            defer {
                if let page = guide.flatMap({ library[document: $0]?.pages.last }) {
                    showLive([], on: page.id)
                    // After a stop or an error, the words that arrived stay.
                    if let card, !card.text.isEmpty { printAnswers([(card.row, card.title, card.text)], on: page.id) }
                }
                if let guide, isEmpty(guide) { deleteDocument(guide) }
                progress = nil
                asking = false
                askTask = nil
                saveLibrary()
            }
            do {
                var pages: [PCClient.Text] = []
                var room = 300_000
                var pictureRoom = PCClient.maxPictureBytes
                for (i, page) in written.enumerated() {
                    progress = "Reading page \(i + 1) of \(written.count)"
                    var image: Data?
                    if i < PCClient.maxPagePictures {
                        let edge = Double(max(page.size.width, page.size.height))
                        let scale = min(PictureScale.best(for: page.size), PCClient.maxPictureEdge / edge)
                        let picture = PageRenderer.png(readable(page), area: page.rect, scale: scale)
                        if picture.count <= pictureRoom { image = picture }
                    }
                    if let image {
                        pictureRoom -= image.count
                        await Task.yield()
                    } else if page.transcript == nil || library[page: page.id]?.needsReading == true {
                        try await read(page.id)
                    }
                    try Task.checkCancellation()
                    let words = library[page: page.id]?.namedWords(handwriting: image == nil) ?? ""
                    let text = String(words.prefix(room))
                    room -= text.count
                    guard image != nil || !text.isEmpty else { continue }
                    let place = library.document(ofPage: page.id)?.window?.page ?? page.id
                    let number = (source.pages.firstIndex { $0.id == place } ?? 0) + 1
                    pages.append(.init(name: source.name, number: number, text: text, kind: .notebook, image: image))
                }
                progress = "Writing the clean notebook"
                var question = PCClient.Question(mode: .summary)
                // What Claude knows about the learner stays out, because the copy must add nothing.
                question.document = "the \(source.isPDF ? "textbook" : "notebook") \"\(source.name)\""
                question.pages = pages
                try await choose(&question, model: model, effort: effort)

                var document = Document(name: "\(source.name) – clean")
                document.cleanOf = source.cleanOf ?? source.id
                add(document)
                guide = document.id
                @MainActor func end() -> (page: Page, row: Int)? {
                    guard let page = library[document: document.id]?.pages.last else { return nil }
                    let row = rowAtEnd(of: page)
                    return (page, row == 0 ? 0 : row + 1)
                }
                if let place = end() { showLive([LiveCard(row: place.row)], on: place.page.id) }
                var shown = Date.distantPast
                for try await event in connection.client.ask(question) {
                    guard let place = end() else { break }
                    switch event {
                    case .note(let answer): card = LiveCard(title: answer.title, row: place.row)
                    case .text(let text):
                        card?.text += text
                        // The words come faster than the screen needs them.
                        guard Date().timeIntervalSince(shown) > 0.08 else { continue }
                    case .end:
                        guard let done = card else { continue }
                        card = nil
                        showLive([], on: place.page.id)
                        printAnswers([(done.row, done.title, done.text)], on: place.page.id)
                        continue
                    case .remember(let fact): learner.remember(fact)
                    case .done(let model): lastModel = model
                    }
                    shown = Date()
                    showLive(card.map { [$0] } ?? [], on: place.page.id, follow: true)
                }
                // A stream of a stopped task ends with no error, but its text is not complete.
                try Task.checkCancellation()
                await sendToWiki(document.id)
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    /// Again, for example after the PC was off or the user added something.
    func saveInWiki() {
        guard ready() else { return }
        asking = true
        let id = library.current
        askTask = Task {
            await sendToWiki(id)
            progress = nil
            asking = false
            askTask = nil
        }
    }

    /// The text and the PDF of a clean notebook go to the wiki on the PC. It never throws, because the
    /// notebook on the iPad is complete also without the wiki.
    private func sendToWiki(_ id: UUID) async {
        progress = "Saving in the wiki"
        guard let document = library[document: id], let file = exportPDF(document), let pdf = try? Data(contentsOf: file) else { return }
        let source = document.cleanOf ?? id
        do {
            let name = library[document: source]?.name ?? document.name
            let entry = try await connection.client.saveInWiki(source, name: name, text: markdown(of: document), pdf: pdf)
            let place = entry.replacingOccurrences(of: "wiki/knowledge/", with: "").replacingOccurrences(of: ".md", with: "")
            let text = "Saved in the wiki: \(place)"
            notice = text
            Task {
                try? await Task.sleep(for: .seconds(7))
                if notice == text { notice = nil }
            }
        } catch {
            if !Task.isCancelled { message = "The clean notebook is ready, but it is not in the wiki. \(error.localizedDescription)" }
        }
    }

    // MARK: Conversation

    /// The conversation belongs to the document in the open tab.
    var chat: [ChatTurn] { library.document.chat ?? [] }

    func discuss(_ area: CGRect, on id: UUID) {
        guard let page = library[page: id] else { return }
        let area = area.insetBy(dx: -10, dy: -10).intersection(page.rect).integral
        guard !area.isNull, let picture = UIImage(data: PageRenderer.png(readable(page), area: area, scale: 2)) else { return }
        cancelPicking()
        chatTopic = ChatTopic(page: id, area: area, picture: picture)
        panelOpen = true
    }

    func discuss(note id: UUID) {
        guard let note = self.note(id), let page = library.page(ofNote: id) else { return }
        discuss(note.frame, on: page.id)
    }

    private func discuss(_ mark: Mark, on page: UUID) {
        discuss(mark.area.insetBy(dx: -20, dy: -20), on: page)
        // The user sees in the conversation what the mark said.
        addTurn(ChatTurn(byUser: false, text: [mark.title.map { "**\($0)**" }, mark.text].compactMap { $0 }.joined(separator: "\n\n"), page: page))
        removeMark(mark.id, on: page)
    }

    private func addTurn(_ turn: ChatTurn, to document: UUID? = nil) {
        let id = document ?? library.current
        guard library[document: id] != nil else { return }
        library.change(id) { $0.chat = Array((($0.chat ?? []) + [turn]).suffix(200)) }
        documentChanged(id)
        saveLibrary()
    }

    func clearChat() {
        chatTask?.cancel()
        draft.text = ""
        library.document.chat = nil
        documentChanged(library.current)
        saveLibrary()
    }

    func say(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !chatting else { return }
        guard connection.isComplete else {
            needsConnection = true
            return
        }
        saveNow()
        let topic = chatTopic
        guard let page = topic.flatMap({ library[page: $0.page] }) ?? library[page: focusPage.id] else { return }
        let document = library.current
        let history = chat.suffix(16).map { PCClient.Message(role: $0.byUser ? "user" : "advisor", text: $0.text) }
        let turn = ChatTurn(byUser: true, text: text, page: page.id)
        addTurn(turn)
        let area = topic?.area ?? page.rect
        let scale = PictureScale.best(for: area.size)
        var question = self.question(.chat, page: page, content: readable(page), area: area, scale: scale, picked: topic != nil)
        question.prompt = String(text.prefix(PCClient.maxText))
        question.history = history.isEmpty ? nil : Array(history)
        chatTopic = nil
        chatting = true
        draft.text = ""
        let (model, effort) = (self.model, self.effort)
        chatTask = Task { [question] in
            var question = question
            var answer = ""
            var shown = Date.distantPast
            var problem: Error?
            do {
                await addContext(to: &question, page: page, words: text)
                try await choose(&question, model: model, effort: effort)
                for try await event in connection.client.ask(question) {
                    switch event {
                    case .text(let part):
                        answer += part
                        if Date().timeIntervalSince(shown) > 0.06 {
                            shown = Date()
                            draft.text = answer
                        }
                    case .note(let note): if !answer.isEmpty { answer += "\n\n" + (note.title.map { "**\($0)**\n\n" } ?? "") }
                    case .remember(let fact): learner.remember(fact)
                    case .done(let model): lastModel = model
                    case .end: break
                    }
                }
            } catch {
                problem = error
            }
            // The user can delete the conversation during the answer.
            let isThere = library[document: document]?.chat?.contains { $0.id == turn.id } == true
            if !answer.isEmpty, isThere { addTurn(ChatTurn(byUser: false, text: answer, page: page.id), to: document) }
            chatting = false
            draft.text = ""
            if let problem, !Task.isCancelled { message = problem.localizedDescription }
        }
    }

    /// Prints a message of the advisor on the page that the user looks at.
    func putOnPage(_ turn: ChatTurn) {
        let page = focusPage
        if page.pdfPage != nil {
            addWindow(on: page.id, area: page.rect.insetBy(dx: 0, dy: page.rect.height * 0.4), title: "From the conversation", answer: turn.text)
        } else {
            printAnswers([(rowAtEnd(of: page), nil, turn.text)], on: page.id)
        }
    }

    // MARK: Search and export

    struct Found: Identifiable {
        let id = UUID()
        let document: Document
        let page: UUID?
        let number: Int
        let snippet: String
    }

    /// Looks in the names, the handwriting, the answers and the printed text of the PDF files.
    func find(_ words: String) async -> [Found] {
        var result: [Found] = []
        for document in library.documents where document.window == nil {
            if document.name.localizedCaseInsensitiveContains(words) {
                result.append(Found(document: document, page: nil, number: 0, snippet: "Name"))
            }
            let notes = document.pages.map { page in
                ([page.words] + library.windows(onPage: page.id).flatMap { $0.pages.map(\.words) }).joined(separator: "\n")
            }
            for hit in TextIndex.find(words, in: notes, most: 20) {
                result.append(Found(document: document, page: document.pages[hit.page].id, number: hit.page + 1, snippet: hit.snippet))
            }
            if document.isPDF, let book = await BookText.shared.book(document.id, file: pdfURL(document.id)) {
                for hit in TextIndex.find(words, in: book.index.pages, most: 30) where document.pages.indices.contains(hit.page) {
                    result.append(Found(document: document, page: document.pages.first { $0.pdfPage == hit.page }?.id, number: hit.page + 1, snippet: hit.snippet))
                }
            }
            if Task.isCancelled { return [] }
        }
        return result
    }

    /// The handwriting that the advisor read, and all answers, as one Markdown file.
    func exportMarkdown() -> URL? {
        saveNow()
        let document = library.document
        let url = FileManager.default.temporaryDirectory.appending(path: "\(document.fileName).md")
        return write(Data("# \(document.name)\n\(markdown(of: document))".utf8), to: url) ? url : nil
    }

    private func markdown(of document: Document) -> String {
        // The sections of a clean notebook are its answers, and its pages say nothing.
        if document.cleanOf != nil {
            return document.pages.flatMap { page -> [String] in
                let sections = page.notes.filter { ($0.printed?.from ?? 0) == 0 }.map { note in
                    [note.title.map { "## \($0)" }, note.text].compactMap { $0 }.joined(separator: "\n\n")
                }
                return (sections + [page.transcript ?? ""]).filter { !$0.isEmpty }
            }.joined(separator: "\n\n")
        }
        var text = ""
        for (i, page) in document.pages.enumerated() {
            let parts = ([page] + library.windows(onPage: page.id).flatMap(\.pages)).flatMap { page -> [String] in
                let answers = page.notes.filter { ($0.printed?.from ?? 0) == 0 }.map { note in
                    [note.title.map { "**\($0)**" }, note.text].compactMap { $0 }.joined(separator: "\n\n")
                }
                return ([page.transcript ?? ""] + answers).filter { !$0.isEmpty }
            }
            if !parts.isEmpty { text += "\n## Page \(i + 1)\n\n" + parts.joined(separator: "\n\n") + "\n" }
        }
        return text
    }
}
