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

    init(rows needed: Int, at row: Int, on size: CGSize, items: [CGRect]) {
        let rows = Rows(size)
        let below = items.indices.filter { items[$0].midY > rows.top(row) }

        var (page, next, left) = (0, row, needed)
        // Do not leave a title alone at the end of a page.
        if rows.count - row < min(needed, 2) { (page, next) = (1, 0) }
        while left > 0 {
            let count = min(left, rows.count - next)
            pieces.append(Piece(page: page, row: next, count: count))
            (left, next) = (left - count, next + count)
            if left > 0 { (page, next) = (page + 1, 0) }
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
