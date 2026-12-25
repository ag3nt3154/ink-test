import CoreGraphics

/// The rows between the lines of a page. Text in a row stands on the line below it.
struct Rows {
    static let height = RuledPaper.spacing

    let count: Int
    private let start: CGFloat

    init(_ size: CGSize) {
        let lines = RuledPaper.lines(size)
        count = lines.count
        start = (lines.first ?? Self.height) - Self.height
    }

    func top(_ row: Int) -> CGFloat { start + CGFloat(row) * Self.height }
    func row(at y: CGFloat) -> Int { Int(((y - start) / Self.height).rounded(.down)) }

    /// The first row below some writing. The tail of a letter such as "g" can be below the line.
    func next(below y: CGFloat) -> Int {
        max(0, Int(((y - start) / Self.height - 0.35).rounded(.up)))
    }
}

/// Makes space for an answer: the writing below it moves down by full rows, if necessary to
/// the next page. It knows only rectangles, so the ink and the notes use the same rules.
struct PrintFlow: Equatable {
    /// Rows of the answer that are together on one page. Page 0 is the page of the question.
    struct Piece: Equatable {
        var page: Int
        var row: Int
        var count: Int
    }

    struct Move: Equatable {
        var page: Int
        var dy: CGFloat
    }

    private(set) var pieces: [Piece] = []
    /// The items that move. An item that is not here stays.
    private(set) var moves: [Int: Move] = [:]
    /// How many rows the writing on page 0 moved down.
    private(set) var pushed = 0

    /// `blocks` are the heights of the parts of the answer, in rows. A formula or a sketch is one
    /// part, and it is never on two pages.
    init(blocks: [Int], at row: Int, on size: CGSize, items: [CGRect]) {
        let rows = Rows(size)
        let below = items.indices.filter { items[$0].midY > rows.top(row) }

        var (page, next) = (0, row)
        // A part that is higher than a page is divided, because there is no better place.
        var parts: [Int] = []
        for block in blocks {
            var left = block
            while left > rows.count {
                parts.append(rows.count)
                left -= rows.count
            }
            if left > 0 { parts.append(left) }
        }
        for block in parts {
            if next + block > rows.count { (page, next) = (page + 1, 0) }
            if let last = pieces.last, last.page == page, last.row + last.count == next {
                pieces[pieces.count - 1].count += block
            } else {
                pieces.append(Piece(page: page, row: next, count: block))
            }
            next += block
        }

        // Free rows below the question are used first.
        guard let from = below.map({ Self.row(of: items[$0], rows) }).min() else { return }
        if page == 0, next <= from { return }
        if page == 0 { pushed = next - from }
        let dy = rows.top(next) - rows.top(from)
        let over = dy <= 0 ? [] : below.filter {
            items[$0].maxY + dy > size.height || items[$0].midY + dy > rows.top(rows.count)
        }
        // All of a line of writing goes to the next page together.
        let cut = over.map { Self.row(of: items[$0], rows) }.min()
        for i in below {
            if let cut, items[i].midY >= rows.top(cut) || over.contains(i) {
                moves[i] = Move(page: page + 1, dy: rows.top(0) - rows.top(cut))
            } else {
                moves[i] = Move(page: page, dy: dy)
            }
        }
    }

    /// The row where an item starts. A letter belongs to the row of its center, because a tall
    /// letter starts in the row above. A drawing belongs to the row of its top.
    private static func row(of item: CGRect, _ rows: Rows) -> Int {
        rows.row(at: item.height > 2 * Rows.height ? item.minY : item.midY)
    }
}
