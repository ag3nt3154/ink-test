import PencilKit

/// Prints the answers on the lines of a notebook page, below the question.
extension Notebook {
    /// The space at the left of an answer.
    private static func left(_ size: CGSize) -> Double { size.width < PageGeometry.size.width ? 10 : 40 }

    /// Each answer goes to the next line below its question. All of it is one undo step.
    func printAnswers(_ answers: [PCClient.Answer], on page: Page, area: CGRect, scale: Double, picked: Bool) {
        let ink = self.ink(of: page.id).strokes.map(\.renderBounds)
        let rows = Rows(page.size)
        var groups: [Int: [(title: String?, text: String)]] = [:]
        for answer in answers {
            // The question is what the user circled, or else the ink that Claude names.
            let anchor = picked ? area : PictureScale.pageRect(box: answer.box, area: area, scale: scale) ?? area
            let question = ink.filter { Selection.includes($0, in: anchor) }.map(\.maxY).max()
            groups[after(page.notes, rows.next(below: question ?? anchor.maxY), rows), default: []]
                .append((answer.title, answer.text))
        }
        var states: [UUID: PageState] = [:]
        // From the bottom to the top, so that an answer does not move the place of the next one.
        for (row, group) in groups.sorted(by: { $0.key > $1.key }) {
            insert(group, on: page.id, row: row, &states)
        }
        apply(states)
    }

    func printAnswers(_ answers: [(title: String?, text: String)], on id: UUID, row: Int) {
        guard !answers.isEmpty else { return }
        var states: [UUID: PageState] = [:]
        insert(answers, on: id, row: row, &states)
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

    private func state(_ id: UUID, _ states: [UUID: PageState]) -> PageState {
        PageState(ink: states[id]?.ink ?? ink(of: id), notes: states[id]?.notes ?? library[page: id]?.notes ?? [])
    }

    private func insert(
        _ answers: [(title: String?, text: String)], on id: UUID, row: Int, _ states: inout [UUID: PageState]
    ) {
        guard let page = library[page: id] else { return }
        let left = Self.left(page.size)
        let width = Double(page.size.width) - left - (left < 40 ? 10 : 40)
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
        let items = strokes.map(\.renderBounds) + old.notes.map { $0.block.insetBy(dx: 0, dy: 1) }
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
            states[id] = PageState(ink: changed ? PKDrawing(strokes: ink[i]) : nil, notes: new[i].notes)
        }
    }

    /// The next page if it is empty, or else a new page.
    private func nextPage(after id: UUID, _ states: [UUID: PageState]) -> UUID {
        guard let document = library.document(ofPage: id),
              let i = document.pages.firstIndex(where: { $0.id == id }) else { return id }
        if document.pages.indices.contains(i + 1) {
            let next = document.pages[i + 1]
            let state = self.state(next.id, states)
            if next.pdfPage == nil, state.notes.isEmpty, state.ink?.strokes.isEmpty != false { return next.id }
        }
        let page = Page(small: document.pages[i].small)
        library.change(document.id) {
            $0.pages.insert(page, at: i + 1)
            if $0.index > i { $0.index += 1 }
        }
        documentChanged(document.id)
        pageChanged(page.id)
        let ids = library[document: document.id]?.pages.map(\.id) ?? []
        if document.id == library.current { view.update(ids) } else { windowViews[document.id]?.update(ids) }
        return page.id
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
            var notes = states[part.page]?.notes ?? library[page: part.page]?.notes ?? []
            guard let i = notes.firstIndex(where: { $0.id == part.note.id }), var printed = notes[i].printed else { continue }
            change(&printed)
            notes[i].printed = printed
            states[part.page] = PageState(notes: notes)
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
                states[id] = PageState(ink: states[id]?.ink, notes: new.notes)
                continue
            }
            let end = note.block.maxY
            let strokes = (new.ink?.strokes ?? []).map { stroke -> PKStroke in
                guard stroke.renderBounds.midY > end else { return stroke }
                var stroke = stroke
                stroke.transform = stroke.transform.concatenating(.init(translationX: 0, y: -pushed))
                return stroke
            }
            for i in new.notes.indices where new.notes[i].block.midY > end { new.notes[i].y -= Double(pushed) }
            states[id] = PageState(ink: PKDrawing(strokes: strokes), notes: new.notes)
        }
    }
}
