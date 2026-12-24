import PencilKit

/// An answer that Claude writes at this moment.
struct LiveCard: Identifiable, Equatable {
    let id = UUID()
    var title: String?
    var text = ""
    var box: [Double]?
    /// The first row on the page.
    var row: Int

    /// Claude thinks, and there is no word yet.
    var isEmpty: Bool { text.isEmpty && title == nil }

    @MainActor
    func typeset(on size: CGSize) -> Typeset {
        NoteStyle.typeset(title: title, text: text, size: NoteStyle.fontSize, width: Notebook.answerWidth(size), live: true)
    }
}

/// Questions about a page, and the answers that appear on it word by word.
extension Notebook {
    /// The page is the memory of the AI, so each request also shows the full page.
    func ask(_ mode: PCClient.Mode, on id: UUID? = nil, area: CGRect? = nil, text: String? = nil) {
        guard ready(), let page = library[page: id ?? focusPage.id] else { return }
        saveNow()
        let picked = area != nil
        let area = (area ?? page.rect).insetBy(dx: -12, dy: -12).intersection(page.rect).integral
        guard !area.isNull, area.width > 0, area.height > 0 else { return }
        let content = readable(page)
        // The user can also ask about the text of a PDF, but only new ink can continue.
        let hasText = mode != .continue && (content.sheet?.rect.intersects(area) == true
            || content.pictures.contains { $0.frame.intersects(area) }
            || content.notes.contains { $0.printed != nil && $0.frame.intersects(area) })
        guard hasText || content.ink.strokes.contains(where: { $0.renderBounds.intersects(area) }) else {
            message = "There is no ink here. Write something first."
            return
        }
        let scale = PictureScale.best(for: area.size)
        var question = self.question(mode, page: page, content: content, area: area, scale: scale, picked: picked)
        question.text = text.map { String($0.prefix(PCClient.maxText)) }

        // An answer about a PDF page is in a small notebook beside the text.
        var target = page.id
        var window: UUID?
        if page.pdfPage != nil {
            let titles: [PCClient.Mode: String] = [.explain: "Explanation", .hint: "Hint", .check: "Check", .quiz: "Question"]
            guard let new = addWindow(on: page.id, area: area, title: titles[mode] ?? "Answer"),
                  let first = library[document: new]?.pages.first else { return }
            (window, target) = (new, first.id)
        }
        let start = window != nil ? 0 : picked ? row(for: nil, on: page, area: area, scale: scale, picked: true) : rowAtEnd(of: page)
        showLive([LiveCard(row: start)], on: target, follow: true)

        asking = true
        let sent = Date()
        let words = text ?? page.transcript
        let (model, effort) = (self.model, self.effort)
        let work = Task { [question] () -> Error? in
            do {
                var question = question
                await self.addContext(to: &question, page: page, words: words)
                try await self.choose(&question, model: model, effort: effort)
                for try await event in connection.client.ask(question) {
                    self.receive(event, on: target) { box in
                        guard window == nil, let page = self.library[page: target] else { return 0 }
                        return self.row(for: box, on: page, area: area, scale: scale, picked: picked)
                    }
                }
                return nil
            } catch {
                return error
            }
        }
        askTask = Task {
            let problem = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            let stopped = work.isCancelled
            // A new task, because a stopped one cannot wait.
            Task {
                // New ink on a page would stop the line that the user draws at this moment.
                while views.contains(where: \.isWriting) { try? await Task.sleep(for: .milliseconds(200)) }
                let cards = (live[target] ?? []).filter { !$0.text.isEmpty }
                showLive([], on: target)
                asking = false
                askTask = nil
                // Explain or Ask looks at one area only, so other new ink still waits for Continue.
                if mode == .continue, problem == nil, !stopped { library[page: page.id]?.answered = sent }
                if let now = library[page: target], !cards.isEmpty {
                    printAnswers(cards.map { card -> (row: Int, title: String?, text: String) in
                        // The user can write or change the page while the PC works, so look at it again.
                        let row = window != nil ? 0 : self.row(for: card.box, on: now, area: area, scale: scale, picked: picked)
                        return (row, card.title, card.text)
                    }, on: target)
                    if let window, let title = cards[0].title { nameWindow(window, title) }
                } else if let window, isEmpty(window) {
                    // The user can already have written in the new notebook. Then it stays.
                    deleteDocument(window)
                }
                if let problem, !stopped, !(problem is CancellationError) { message = problem.localizedDescription }
                saveLibrary()
            }
        }
    }

    /// The document has no ink, answers or pictures.
    func isEmpty(_ id: UUID) -> Bool {
        saveNow()
        return library[document: id]?.pages.allSatisfy {
            $0.notes.isEmpty && ($0.pictures ?? []).isEmpty && ink(of: $0.id).strokes.isEmpty
        } ?? false
    }

    /// The words that arrived stay on the page.
    func stopAsking() { askTask?.cancel() }

    func ready() -> Bool {
        if !connection.isComplete {
            needsConnection = true
        } else if asking {
            message = "The advisor still writes an answer. Wait for the end, or tap Stop."
        }
        return connection.isComplete && !asking
    }

    // MARK: The live answer

    private func receive(_ event: PCClient.Event, on id: UUID, row: ([Double]?) -> Int) {
        var cards = live[id] ?? []
        switch event {
        case .note(let answer):
            var card = LiveCard(title: answer.title, box: answer.box, row: row(answer.box))
            if let last = cards.last, last.isEmpty {
                cards.removeLast()
                // Claude often gives no place. Then the first one is as good.
                if answer.box == nil { card.row = last.row }
            }
            cards.append(card)
            showLive(cards, on: id, follow: true)
        case .text(let text):
            guard !cards.isEmpty else { return }
            cards[cards.count - 1].text += text
            // The words come faster than the screen needs them.
            live[id] = cards
            if liveTimer == nil {
                liveTimer = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(60))
                    guard let self else { return }
                    liveTimer = nil
                    if let cards = live[id] { showLive(cards, on: id, follow: true) }
                }
            }
        case .end: showLive(cards, on: id, follow: true)
        case .remember(let fact): learner.remember(fact)
        case .done(let model): lastModel = model
        }
    }

    func showLive(_ cards: [LiveCard], on id: UUID, follow: Bool = false) {
        live[id] = cards.isEmpty ? nil : cards
        for view in views { view.showLive(cards, of: id, follow: follow) }
    }

    // MARK: What Claude sees

    /// The page for Claude, with the text of answers that the user closed.
    func readable(_ page: Page) -> PageContent {
        var page = page
        page.notes = page.notes.map(\.isOpen)
        return content(of: page)
    }

    static func box(_ rect: CGRect, _ scale: Double) -> [Double] {
        [rect.minX, rect.minY, rect.maxX, rect.maxY].map { $0 * scale }
    }

    func question(
        _ mode: PCClient.Mode, page: Page, content: PageContent, area: CGRect, scale: Double, picked: Bool
    ) -> PCClient.Question {
        var question = PCClient.Question(mode: mode, image: PageRenderer.png(content, area: area, scale: scale))
        let document = library.document(ofPage: page.id)
        if let document, let window = document.window {
            // A window has small pages, so Claude also sees the two pages before this one.
            let before = document.pages.prefix(while: { $0.id != page.id }).suffix(2).map(readable)
            if picked || !before.isEmpty {
                let height = page.size.height * CGFloat(before.count)
                let pageScale = PictureScale.best(for: CGSize(width: page.size.width, height: height + page.size.height))
                question.page = PageRenderer.strip(before + [content], scale: pageScale)
                question.area = Self.box(area.offsetBy(dx: 0, dy: height), pageScale)
            }
            addBook(library[page: window.page], area: window.area, to: &question)
        } else {
            if area != page.rect {
                let pageScale = PictureScale.best(for: page.size)
                question.page = PageRenderer.png(content, area: page.rect, scale: pageScale)
                question.area = Self.box(area, pageScale)
            }
            // The document beside this one is what the user reads at the same time.
            if let other = neighbor(of: document), other.isPDF { addBook(other.pages[other.index], area: nil, to: &question) }
        }
        if mode == .continue, let answered = page.answered {
            question.newInk = newInk(content, since: answered, scale: scale)
        }
        return question
    }

    private func addBook(_ page: Page?, area: CGRect?, to question: inout PCClient.Question) {
        guard let page else { return }
        let scale = PictureScale.best(for: page.size)
        question.book = PageRenderer.png(readable(page), area: page.rect, scale: scale)
        question.bookArea = area.map { Self.box($0, scale) }
    }

    func newInk(_ content: PageContent, since date: Date, scale: Double) -> [[Double]] {
        let new = content.ink.strokes.filter { $0.path.creationDate > date }.map(\.renderBounds)
        let boxes = InkGroups.boxes(of: new)
        let all = new.reduce(CGRect.null) { $0.union($1) }
        return (boxes.count > 100 ? [all] : boxes).map { Self.box($0, scale) }
    }

    /// The document on the other side of the screen.
    func neighbor(of document: Document?) -> Document? {
        guard let document, let companion = library.companion else { return nil }
        return document.id == companion ? library.document : library[document: companion]
    }

    /// The choices of the user, if the PC offers them.
    func choose(_ question: inout PCClient.Question, model: String?, effort: String?) async throws {
        // At the first use the list can still be on its way. The choice of the user must count.
        var options = self.options
        if options == nil { options = try await connection.client.check() }
        question.model = options?.model(for: model).id
        question.effort = options?.effort(for: effort).id
    }

    /// The learner, the textbook and the other pages: what an advisor who was always there knows.
    func addContext(to question: inout PCClient.Question, page: Page, words: String?) async {
        question.style = learner.style.rawValue
        question.learner = learner.about.isEmpty ? nil : String(learner.about.prefix(4000))
        question.facts = learner.facts.isEmpty ? nil : learner.facts
        guard let document = library.document(ofPage: page.id) else { return }
        // A notebook window is a part of its book.
        let parent = document.window.flatMap { library.document(ofPage: $0.page) }
        let owner = parent ?? document
        let ownPage = document.window?.page ?? page.id
        let number = owner.pages.firstIndex { $0.id == ownPage } ?? 0
        var about = "the \(owner.isPDF ? "textbook or document" : "notebook") \"\(owner.name)\", page \(number + 1) of \(owner.pages.count)"
        if parent != nil { about += ", with a small notebook window beside the text" }
        let other = neighbor(of: owner)
        if let other { about += ". Beside it is \"\(other.name)\", page \(other.index + 1) of \(other.pages.count)" }
        question.document = String(about.prefix(1500))

        var room = 60_000
        var pages: [PCClient.Text] = []
        func add(_ name: String, _ number: Int, _ text: String, _ kind: PCClient.Text.Kind) {
            let text = String(text.prefix(min(7000, room)))
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            room -= text.count
            pages.append(.init(name: name, number: number, text: text, kind: kind))
        }

        let wanted = [words, question.prompt].compactMap { $0 }.joined(separator: " ")
        if let book = owner.isPDF ? owner : other?.isPDF == true ? other : nil,
           let text = await BookText.shared.book(book.id, file: pdfURL(book.id)) {
            let here = (book.id == owner.id ? number : book.index)
            let near = [here, here - 1, here + 1].filter(text.index.pages.indices.contains)
            let query = wanted.isEmpty && near.first == here ? String(text.index.pages[here].prefix(1500)) : wanted
            let best = text.index.best(for: query, count: 5).filter { !near.contains($0) }
            for i in (near + best).sorted() { add(book.name, i + 1, text.index.pages[i], .textbook) }
            question.contents = text.contents.isEmpty ? nil : text.contents
        }
        // The user can write or open other documents during the wait, so read the library again.
        for notes in [owner, other].compactMap({ $0 }).filter({ !$0.isPDF }).compactMap({ library[document: $0.id] }) {
            let texts = notes.pages.map { $0.id == page.id ? "" : $0.words }
            let here = notes.id == owner.id ? number : notes.index
            let near = [here - 2, here - 1, here, here + 1].filter(texts.indices.contains)
            let best = TextIndex(texts).best(for: wanted, count: 4).filter { !near.contains($0) }
            for i in (near + best).sorted() { add(notes.name, i + 1, texts[i], .notebook) }
        }
        question.pages = pages.isEmpty ? nil : pages
    }
}
