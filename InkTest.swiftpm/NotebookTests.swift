import PDFKit
import PencilKit

#if targetEnvironment(simulator)
extension Notebook {
    /// The GitHub Mac has no Pencil, so the automatic test adds ink and asks from here.
    func runTestArguments() {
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
        if ProcessInfo.processInfo.arguments.contains("--landscape") { turn() }
        if ProcessInfo.processInfo.arguments.contains("--sample-live") { sampleLive() }
        if ProcessInfo.processInfo.arguments.contains("--sample-marks") { sampleMarks() }
        if ProcessInfo.processInfo.arguments.contains("--sample-panel") { samplePanel() }
        if ProcessInfo.processInfo.arguments.contains("--sample-split") { sampleSplit() }
        if ProcessInfo.processInfo.arguments.contains("--sample-guide") { sampleGuide() }
        if ProcessInfo.processInfo.arguments.contains("--sample-paper") { samplePaper() }
        if ProcessInfo.processInfo.arguments.contains("--sample-markdown") { sampleMarkdown() }
        guard ProcessInfo.processInfo.arguments.contains("--sample-ask") else { return }
        let strokes = [150.0, 400.0, 1000.0].map(sampleStroke)
        setInk(PKDrawing(strokes: strokes), of: pages[index].id)
        // Immediately, so that the app does not have the list of models yet.
        ask(.ask)
    }

    private var openInk: PKDrawing { ink(of: pages[index].id) }

    private func sampleStroke(top: Double) -> PKStroke {
        let points = (0..<120).map { i -> PKStrokePoint in
            let n: Double = Double(i)
            let y: Double = top + 30 * sin(n / 4)
            return PKStrokePoint(
                location: CGPoint(x: 100 + n * 4, y: y),
                timeOffset: n / 120, size: CGSize(width: 5, height: 5),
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
                { self.cut(CGRect(x: 30, y: 100, width: 980, height: (self.pages[self.index].notes.map(\.frame.maxY).min() ?? 0) - 98), on: page) },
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
                + (TypeFonts.loaded ? " fonts" : " no fonts")
                + (view.menuIsOpen ? " menu still open" : "")
            write(Data(result.utf8), to: .documentsDirectory.appending(path: "select-test.txt"))

            // Explain an area, send the page with no new ink, then with one new line.
            ask(.explain, area: area)
            await waitForAnswer()
            ask(.ask)
            await waitForAnswer()
            setInk(openInk.appending(PKDrawing(strokes: [sampleStroke(top: 1200)])), of: page)
            ask(.ask)
            await waitForAnswer()
        }
    }

    /// Imports a PDF, asks about a paragraph, changes tabs and pages, and exports the document.
    private func samplePDF() {
        let source = FileManager.default.temporaryDirectory.appending(path: "Sample book.pdf")
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard makeSamplePDF(source), await importFile(source) else { return }
            var results = ["pages \(pages.count)", "tabs \(library.tabs.count)"]
            ask(.explain, area: CGRect(x: 100, y: 130, width: 824, height: 200))
            await waitForAnswer()
            results.append("windows \(openWindows.count) with \(openWindows.first?.pages.flatMap(\.notes).count ?? 0) answers")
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
            let extra = openWindows.first?.pages.count ?? 0
            results.append("export \((export?.pageCount ?? 0) - extra)")
            // The pages of the window are after the page that it belongs to.
            for (i, text) in [(0, "Derivatives"), (1, "slope of a secant"), (1 + extra, "Slide"), (2 + extra, "Turned")] {
                results.append(export?.page(at: i)?.string?.contains(text) == true ? "with text" : "no text")
            }
            write(Data(results.joined(separator: ", ").utf8), to: .documentsDirectory.appending(path: "pdf-test.txt"))
            try? await Task.sleep(for: .seconds(6)) // Screenshot of the slide.
            let down = view.scrollForTest(pages: 1).map { "\($0 + 1)" } ?? "none"
            let up = view.scrollForTest(pages: -2).map { "\($0 + 1)" } ?? "none"
            let scroll = "windows \(filledWindows), scroll to \(down), \(up), open page \(index + 1), \(view.zoomOutForTest()) pages on the screen"
            let widths = "\(Pencil.normalWidth > Pencil.ink.defaultWidth ? "wider" : "not wider"): "
                + "\(Pencil.normalWidth), normal \(Pencil.ink.defaultWidth), range \(Pencil.ink.validWidthRange)"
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
                guard let sheet = self.sheet(for: page) else { continue }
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

    private func sampleAnswer(_ lines: Int) -> String {
        (1...lines).map { "Line \($0) of the answer: x² + y₁ = α" }.joined(separator: "\n\n")
    }

    /// Prints answers in a new notebook until the writing needs a second page, then changes them.
    private func samplePrint() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            addNotebook()
            let id = pages[0].id
            setInk(PKDrawing(strokes: [165.0, 252.0, 1306.0].map(sampleStroke)), of: id)
            let first = CGRect(x: 80, y: 100, width: 520, height: 100)
            var results = [rowsForTest()]
            for lines in [3, 7] {
                results.append(await step {
                    let row = self.row(for: nil, on: self.pages[0], area: first, scale: 1, picked: true)
                    self.printAnswers([(row, "The answer", self.sampleAnswer(lines))], on: id)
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

    private func result(_ text: String, _ name: String) {
        write(Data(text.utf8), to: .documentsDirectory.appending(path: "\(name)-test.txt"))
    }

    private func turn() {
        Task {
            try? await Task.sleep(for: .seconds(1))
            // The simulator does not turn on request, so only the window turns. The screenshot is on its side.
            let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
            guard let window = scene?.windows.first else { return }
            let size = window.bounds.size
            window.transform = CGAffineTransform(rotationAngle: .pi / 2)
            window.bounds = CGRect(x: 0, y: 0, width: size.height, height: size.width)
            window.center = CGPoint(x: size.width / 2, y: size.height / 2)
        }
    }

    /// Writing that looks like some words on the lines.
    private func scribble(_ rows: [(row: Int, words: Int)]) -> PKDrawing {
        PKDrawing(strokes: rows.flatMap { line -> [PKStroke] in
            let base = Rows(PageGeometry.size).top(line.row + 1) - 6
            return (0..<line.words).map { word in
                let points = (0..<60).map { i -> PKStrokePoint in
                    let t: Double = Double(i) / 60
                    let seed: Double = Double(word * 7 + line.row * 13)
                    let x: Double = 132 + Double(word) * 92 + t * 74
                    let small: Double = 6 * sin(t * 31 + seed)
                    let large: Double = 5 * abs(sin(t * 9 + seed * 2))
                    let y: Double = Double(base) - 7 - small - large
                    return PKStrokePoint(location: CGPoint(x: x, y: y), timeOffset: t, size: CGSize(width: 2.6, height: 2.6),
                                         opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
                }
                return PKStroke(ink: PKInk(.pen, color: Pencil.Color.blue.value), path: PKStrokePath(controlPoints: points, creationDate: Date()))
            }
        })
    }

    /// An answer that arrives slowly, for a screenshot. Then the user stops it.
    private func sampleLive() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            addNotebook()
            let id = pages[0].id
            setInk(scribble([(1, 6), (2, 4), (4, 7), (12, 5), (13, 6)]), of: id)
            ask(.ask, on: id, area: CGRect(x: 40, y: 170, width: 800, height: 70))
            let waits = live[id]?.first?.isEmpty == true
            while live[id]?.last?.text.count ?? 0 < 420, asking { try? await Task.sleep(for: .milliseconds(100)) }
            let shown = live[id]?.count ?? 0
            result("waits", "live-shown")
            try? await Task.sleep(for: .seconds(4)) // Screenshot.
            stopAsking()
            await waitForAnswer()
            let moved = ink(of: id).strokes.last.map { Rows(PageGeometry.size).row(at: $0.renderBounds.midY) } ?? 0
            result("waits \(waits), cards \(shown), notes \(pages[0].notes.count), moved \(moved > 13), left \(live.count)", "live")
        }
    }

    /// The advisor looks at the page without a question.
    private func sampleMarks() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            addNotebook()
            let id = pages[0].id
            watching = true
            setInk(scribble([(1, 6), (3, 7), (4, 5), (9, 8), (12, 7), (14, 6), (15, 3)]), of: id)
            for _ in 0..<150 where library[page: id]?.marks == nil { try? await Task.sleep(for: .milliseconds(200)) }
            let marks = library[page: id]?.marks ?? []
            for _ in 0..<150 where library[page: id]?.transcript == nil { try? await Task.sleep(for: .milliseconds(200)) }
            view.tapMarkForTest(on: id)
            result("marks \(marks.count), \(marks.first?.kind.rawValue ?? ""), notes \(pages[0].notes.count), "
                + "read \(library[page: id]?.transcript?.contains("derivative") == true)", "marks")
            watching = false
        }
    }

    /// The conversation about a part of a textbook page.
    private func samplePanel() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard let book = library.listed.first(where: \.isPDF) else { return }
            openDocument(book.id)
            showPage(0)
            discuss(CGRect(x: 100, y: 130, width: 824, height: 120), on: pages[0].id)
            say("Why is the slope of the tangent the limit of these slopes?")
            let sent = chat.count
            while chatting { try? await Task.sleep(for: .milliseconds(200)) }
            result("turns \(sent)+\(chat.count - sent), facts \(learner.facts.count), page links \(Markdown.pages(in: chat.last?.text ?? ""))", "panel")
        }
    }

    /// The textbook and a notebook side by side.
    private func sampleSplit() {
        Task {
            try? await Task.sleep(for: .seconds(3))
            guard let book = library.listed.first(where: \.isPDF) else { return }
            openDocument(book.id)
            addNotebook()
            let notes = library.current
            setInk(scribble([(0, 6), (1, 7), (3, 5)]), of: pages[0].id)
            openDocument(book.id)
            setCompanion(notes)
            try? await Task.sleep(for: .seconds(2))
            // The second document must also come back with its page when both change in one moment.
            swapCompanion()
            swapCompanion()
            try? await Task.sleep(for: .seconds(2))
            guard let page = library[document: notes]?.pages[0].id else { return }
            ask(.explain, on: page, area: CGRect(x: 40, y: 50, width: 860, height: 70))
            await waitForAnswer()
            let found = await find("tangent")
            result("companion \(library.companion == notes), strokes \(ink(of: page).strokes.count), notes \(library[page: page]?.notes.count ?? 0), "
                + "side \(filledWindows), found \(found.count > 2 && found.contains { $0.snippet.contains("tangent") })", "split")
        }
    }

    /// A Markdown file is a textbook after the import.
    private func sampleMarkdown() {
        Task {
            try? await Task.sleep(for: .seconds(1))
            let file = FileManager.default.temporaryDirectory.appending(path: "derivatives.md")
            let long = (1...30).map { "Line \($0) of a long part about the tangent and the secant." }.joined(separator: "\n\n")
            let text = """
            ---
            title: Notes on derivatives
            tags: [calculus]
            ---
            # Derivatives

            The **derivative** of $f$ is the limit of the slope of a [[Secant line|secant]], see [the book](https://example.com):

            $$f'(x) = \\lim_{h \\to 0} \\frac{f(x+h) - f(x)}{h}$$

            - It is a number at each point.
            - [ ] Do the example with `sin(x)`.

            > [!note] Remember
            > The secant turns into the tangent.

            ## In code

            ```python
            def slope(f, x, h=1e-6):
                return (f(x + h) - f(x)) / h
            ```

            Rule | Formula
            --- | ---
            Product | $f'g + fg'$
            Chain | $f'(g)\\,g'$

            ## A long part

            \(long)
            """
            guard write(Data(text.utf8), to: file), await importFile(file) else { return result("import failed", "markdown") }
            let document = library.document
            let book = await BookText.shared.book(document.id, file: pdfURL(document.id))
            let chapters = book?.chapters.map { "\($0.title) \($0.level) \($0.page + 1)" }.joined(separator: "; ") ?? ""
            let sheet = self.sheet(for: pages[0])
            result("\(document.name), pdf \(document.isPDF), pages \(pages.count > 1), \(chapters), "
                + "text \(sheet?.textLines.isEmpty == false)", "markdown")
        }
    }

    private func sampleGuide() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard let source = library.listed.first(where: { !$0.isPDF }) else { return }
            openDocument(source.id)
            makeStudyGuide()
            await waitForAnswer()
            showPage(0)
            result("\(notice ?? message ?? "no wiki"), \(library.document.name), \(pages.flatMap(\.notes).filter { $0.printed?.from == 0 }.count) sections", "guide")
        }
    }

    /// Squares, a photo and the three writing tools.
    private func samplePaper() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            addNotebook()
            let id = pages[0].id
            setPaper(.grid)
            let image = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 600)).image { context in
                UIColor(red: 0.95, green: 0.86, blue: 0.72, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
                UIColor(red: 0.75, green: 0.35, blue: 0.2, alpha: 1).setFill()
                context.cgContext.fillEllipse(in: CGRect(x: 250, y: 120, width: 380, height: 380))
            }
            addPicture(image)
            var strokes: [PKStroke] = []
            for (i, kind) in Pencil.Kind.allCases.enumerated() {
                for (j, width) in Pencil.Width.allCases.enumerated() {
                    var pencil = Pencil(kind: kind, color: Pencil.Color.allCases[i + j], highlight: Pencil.Color.allCases[i + j])
                    pencil.widths[kind] = width
                    guard let tool = pencil.tool as? PKInkingTool else { continue }
                    let points = (0..<40).map { n -> PKStrokePoint in
                        let x: Double = 80 + Double(n) * 6 + Double(j) * 300
                        let y: Double = 130 + Double(i) * 60 + 8 * sin(Double(n) / 3)
                        return PKStrokePoint(location: CGPoint(x: x, y: y), timeOffset: Double(n) / 40,
                                             size: CGSize(width: tool.width, height: tool.width),
                                             opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
                    }
                    strokes.append(PKStroke(ink: tool.ink, path: PKStrokePath(controlPoints: points, creationDate: Date())))
                }
            }
            setInk(PKDrawing(strokes: strokes), of: id)
            let shown = pages[0].pictures?.count ?? 0
            try? await Task.sleep(for: .seconds(1))
            undo() // The ink came from the test, so the picture is the last step.
            let undone = pages[0].pictures?.count ?? 0
            try? await Task.sleep(for: .seconds(1))
            redo()
            try? await Task.sleep(for: .seconds(1))
            result("pictures \(shown) \(undone) \(pages[0].pictures?.count ?? 0), \(paper(of: pages[0]).rawValue)", "paper")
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
