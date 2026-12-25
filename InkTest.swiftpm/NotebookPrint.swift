import PencilKit

/// Prints the answers on the lines of a notebook page, below the question.
extension Notebook {
    /// The space at the left of an answer.
    static func left(_ size: CGSize) -> Double { Double(RuledPaper.textStart(size)) }

    /// The width that an answer has on a page of this size.
    static func answerWidth(_ size: CGSize) -> Double {
        let start = Self.left(size)
        return Double(size.width) - start - (RuledPaper.margin(size) == nil ? 10 : 40)
    }

    /// The place of an answer: the next line below its question.
    func row(for box: [Double]?, on page: Page, area: CGRect, scale: Double, picked: Bool) -> Int {
        let ink = self.ink(of: page.id).strokes.map(\.renderBounds)
        let rows = Rows(page.size)
        // The question is what the user circled, or else the ink that Claude names.
        let anchor = picked ? area : box.flatMap { PictureScale.pageRect(box: $0, area: area, scale: scale) } ?? area
        let question = ink.filter { Selection.includes($0, in: anchor) }.map(\.maxY).max()
        // Without a place, the answer goes below all writing.
        let last = ink.map(\.maxY).max()
        let bottom = question ?? (anchor == page.rect ? last ?? 0 : anchor.maxY)
        return after(page.notes, rows.next(below: bottom), rows)
    }

    /// The first free row after everything on the page.
    func rowAtEnd(of page: Page) -> Int {
        let rows = Rows(page.size)
        let ink = self.ink(of: page.id).strokes.map(\.renderBounds.maxY).max() ?? 0
        let last = max(ink, page.pictures?.map(\.frame.maxY).max() ?? 0)
        return max(last > 0 ? rows.next(below: last) : 0, page.notes.map { rows.row(at: $0.block.maxY - 1) + 1 }.max() ?? 0)
    }

    /// The place of the live answer. It is the same as the place where the answer is printed.
    static func liveFrame(_ text: Typeset, row: Int, on size: CGSize) -> CGRect {
        CGRect(
            x: Self.left(size), y: Rows(size).top(row), width: max(120, text.width + NoteStyle.printLeft + 6),
            height: CGFloat(max(1, text.rows)) * Rows.height
        )
    }

    /// All answers are one undo step.
    func printAnswers(_ answers: [(row: Int, title: String?, text: String)], on id: UUID) {
        guard !answers.isEmpty else { return }
        let groups = Dictionary(grouping: answers, by: { $0.row })
        var states: [UUID: PageState] = [:]
        // From the bottom to the top, so that an answer does not move the place of the next one.
        for (row, group) in groups.sorted(by: { $0.key > $1.key }) {
            insert(group.map { ($0.title, $0.text) }, on: id, row: row, &states)
        }
        apply(states)
    }

    /// A new answer must not split an older one, and it goes below an older answer to the same question.
    private func after(_ notes: [AINote], _ row: Int, _ rows: Rows) -> Int {
        var row = row
        let old = notes.compactMap { note -> Range<Int>? in
            guard let printed = note.printed else { return nil }
            let first = rows.row(at: note.y + 1)
            return first..<(first + printed.rows)
        }
        while let block = old.first(where: { $0.contains(row) }) { row = block.upperBound }
        return row
    }

    /// The present content of a page, always with its ink.
    private func state(_ id: UUID, _ states: [UUID: PageState]) -> PageState {
        var state = states[id] ?? PageState(library[page: id] ?? Page())
        if state.ink == nil { state.ink = ink(of: id) }
        return state
    }

    private func insert(
        _ answers: [(title: String?, text: String)], on id: UUID, row: Int, _ states: inout [UUID: PageState]
    ) {
        guard let page = library[page: id] else { return }
        let left = Self.left(page.size)
        let width = Self.answerWidth(page.size)
        let size = NoteStyle.fontSize
        // The heights of the parts of all answers.
        var blocks: [Int] = []
        var waiting = answers.map { answer -> AINote in
            let title = answer.title.flatMap { $0.isEmpty ? nil : $0 }
            let layout = NoteStyle.typeset(title: title, text: answer.text, size: size, width: width)
            blocks += layout.rows == 0 ? [1] : layout.blocks
            return AINote(title: title, text: answer.text, x: left, y: 0,
                          printed: .init(rows: max(1, layout.rows), size: size, width: width))
        }
        let old = state(id, states)
        let strokes = old.ink?.strokes ?? []
        let items = strokes.map(\.renderBounds) + old.notes.map { $0.block.insetBy(dx: 0, dy: 1) } + old.pictures.map(\.frame)
        let flow = PrintFlow(blocks: blocks, at: row, on: page.size, items: items)

        // The pages that get something. More pages are added if necessary.
        var ids = [id]
        let last = max(flow.pieces.map(\.page).max() ?? 0, flow.moves.values.map(\.page).max() ?? 0)
        while ids.count <= last { ids.append(nextPage(after: ids[ids.count - 1], states)) }
        var new = ids.map { state($0, states) }

        var ink = new.map { $0.ink?.strokes ?? [] }
        if !flow.moves.isEmpty {
            ink[0] = []
            new[0].notes = []
            new[0].pictures = []
            new[0].marks = []
            for (i, var stroke) in strokes.enumerated() {
                let move = flow.moves[i]
                if let move { stroke.transform = stroke.transform.concatenating(.init(translationX: 0, y: move.dy)) }
                ink[move?.page ?? 0].append(stroke)
            }
            for (i, var note) in old.notes.enumerated() {
                let move = flow.moves[strokes.count + i]
                note.y += Double(move?.dy ?? 0)
                new[move?.page ?? 0].notes.append(note)
            }
            for (i, var picture) in old.pictures.enumerated() {
                let move = flow.moves[strokes.count + old.notes.count + i]
                picture.frame.origin.y += move?.dy ?? 0
                new[move?.page ?? 0].pictures.append(picture)
            }
            for var mark in old.marks {
                // A mark goes with the ink that it is about.
                let move = strokes.firstIndex { Selection.includes($0.renderBounds, in: mark.area) }.flatMap { flow.moves[$0] }
                mark.area.origin.y += move?.dy ?? 0
                new[move?.page ?? 0].marks.append(mark)
            }
        }

        let rows = Rows(page.size)
        var pushed = flow.pushed
        for piece in flow.pieces {
            var (row, free) = (piece.row, piece.count)
            while free > 0, var note = waiting.first, let printed = note.printed {
                let count = min(free, printed.rows)
                note.id = UUID()
                note.y = Double(rows.top(row))
                note.printed?.rows = count
                // Only one part remembers the move, so that a delete moves the writing back once.
                note.printed?.pushed = pushed
                pushed = 0
                new[piece.page].notes.append(note)
                waiting[0].printed?.from += count
                waiting[0].printed?.rows -= count
                if waiting[0].printed?.rows == 0 { waiting.removeFirst() }
                (row, free) = (row + count, free - count)
            }
        }
        for (i, id) in ids.enumerated() {
            // Ink that did not change stays as it is, and so do the undo steps of far pages.
            let changed = !flow.moves.isEmpty || states[id]?.ink != nil
            new[i].ink = changed ? PKDrawing(strokes: ink[i]) : nil
            states[id] = new[i]
        }
    }

    /// The next page if it is empty, or else a new page.
    private func nextPage(after id: UUID, _ states: [UUID: PageState]) -> UUID {
        guard let document = library.document(ofPage: id),
              let i = document.pages.firstIndex(where: { $0.id == id }) else { return id }
        if document.pages.indices.contains(i + 1) {
            let next = document.pages[i + 1]
            let state = self.state(next.id, states)
            if next.pdfPage == nil, state.notes.isEmpty, state.pictures.isEmpty, state.ink?.strokes.isEmpty != false { return next.id }
        }
        let page = Page(small: document.pages[i].small)
        library.change(document.id) {
            $0.pages.insert(page, at: i + 1)
            if $0.index > i { $0.index += 1 }
        }
        documentChanged(document.id)
        pageChanged(page.id)
        let ids = library[document: document.id]?.pages.map(\.id) ?? []
        view(of: document.id)?.update(ids)
        return page.id
    }

    /// Version 1.0 has new letters. An answer from an older version keeps its rows, because the ink
    /// around it must not move. So its letters become smaller if the text needs more rows now.
    func fitOldAnswers() {
        guard UserDefaults.standard.integer(forKey: "letters") < 2 else { return }
        UserDefaults.standard.set(2, forKey: "letters")
        var sizes: [UUID: Double] = [:]
        let all = library.documents.flatMap(\.pages).flatMap(\.notes)
        for (answer, parts) in Dictionary(grouping: all.filter { $0.printed != nil }, by: { $0.printed?.answer }) {
            guard let answer, let note = parts.first, let printed = note.printed else { continue }
            let rows = parts.reduce(0) { $0 + ($1.printed?.rows ?? 0) }
            var size = printed.size
            while size > 8, NoteStyle.typeset(title: note.title, text: note.text, size: size, width: printed.width).rows > rows { size -= 0.5 }
            if size < printed.size { sizes[answer] = size }
        }
        guard !sizes.isEmpty else { return }
        for id in library.documents.map(\.id) {
            library.change(id) { document in
                for p in document.pages.indices {
                    for n in document.pages[p].notes.indices {
                        guard let answer = document.pages[p].notes[n].printed?.answer, let size = sizes[answer] else { continue }
                        document.pages[p].notes[n].printed?.size = size
                    }
                }
            }
        }
        saveLibrary()
    }

    // MARK: Change an answer

    /// The parts of an answer, in the order of the pages.
    private func parts(of id: UUID) -> [(page: UUID, note: AINote)] {
        guard let answer = note(id)?.printed?.answer, let page = library.page(ofNote: id),
              let document = library.document(ofPage: page.id) else { return [] }
        return document.pages.flatMap { page in
            page.notes.filter { $0.printed?.answer == answer }.map { (page.id, $0) }
        }
    }

    func changeAnswer(_ id: UUID, _ change: (inout AINote.Printed) -> Void) {
        var states: [UUID: PageState] = [:]
        for part in parts(of: id) {
            guard var state = states[part.page] ?? library[page: part.page].map({ PageState($0) }),
                  let i = state.notes.firstIndex(where: { $0.id == part.note.id }), var printed = state.notes[i].printed else { continue }
            change(&printed)
            state.notes[i].printed = printed
            states[part.page] = state
        }
        apply(states)
    }

    func deleteAnswer(_ id: UUID) {
        var states: [UUID: PageState] = [:]
        remove(parts(of: id), &states)
        apply(states)
    }

    /// Prints the new text at the same place.
    func replaceAnswer(_ id: UUID, title: String?, text: String) {
        let parts = self.parts(of: id)
        guard let first = parts.first, let page = library[page: first.page] else { return }
        var states: [UUID: PageState] = [:]
        remove(parts, &states)
        insert([(title, text)], on: page.id, row: Rows(page.size).row(at: first.note.y + 1), &states)
        apply(states)
    }

    /// The writing below an answer goes back by the number of rows that it moved before.
    private func remove(_ parts: [(page: UUID, note: AINote)], _ states: inout [UUID: PageState]) {
        for (id, note) in parts {
            var new = state(id, states)
            new.notes.removeAll { $0.id == note.id }
            let pushed = CGFloat(note.printed?.pushed ?? 0) * Rows.height
            guard pushed > 0 else {
                new.ink = states[id]?.ink // The ink does not change.
                states[id] = new
                continue
            }
            let end = note.block.maxY
            new.ink = PKDrawing(strokes: (new.ink?.strokes ?? []).map { stroke -> PKStroke in
                guard stroke.renderBounds.midY > end else { return stroke }
                var stroke = stroke
                stroke.transform = stroke.transform.concatenating(.init(translationX: 0, y: -pushed))
                return stroke
            })
            for i in new.notes.indices where new.notes[i].block.midY > end { new.notes[i].y -= Double(pushed) }
            for i in new.pictures.indices where new.pictures[i].frame.midY > end { new.pictures[i].frame.origin.y -= pushed }
            for i in new.marks.indices where new.marks[i].area.midY > end { new.marks[i].area.origin.y -= pushed }
            states[id] = new
        }
    }
}
