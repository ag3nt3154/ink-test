import CoreText
import Foundation

/// An AI note as strips, from the top to the bottom. A strip is as high as some full rows, so that
/// text stands on the lines of the page. A strip is never divided between two pages.
struct Typeset {
    struct Look: Hashable {
        /// The size of the letters, the width of the text and the height of a row.
        var size: CGFloat
        var width: CGFloat
        var row: CGFloat
        /// Space between two paragraphs. A page has none, because all text must be on the lines.
        var gap: CGFloat = 0
        /// Claude still writes the text.
        var live = false
        /// A text from a file. Green is only for the advisor.
        var isBook = false
    }

    struct Strip {
        var rows: Int
        /// Free space above the strip.
        var gap: CGFloat = 0
        var width: CGFloat
        /// A heading must not be alone at the end of a page.
        var holdsNext = false
        /// Draws with y down, from the top left corner of the strip.
        let draw: (CGContext, CGPoint) -> Void
    }

    enum Ink {
        static let text = SketchColor.color(0x22262E)
        /// Only the advisor writes in green.
        static let advisor = SketchColor.color(0x0B6E5F)
        static let book = SketchColor.color(0x1F3A6E)
        static let quiet = SketchColor.color(0x6B7280)
        static let panel = SketchColor.color(0xF3F5F4)
        static let line = SketchColor.color(0xD5DAD8)
    }

    private(set) var strips: [Strip] = []
    let look: Look

    var rows: Int { strips.reduce(0) { $0 + $1.rows } }
    var width: CGFloat { strips.map(\.width).max() ?? 0 }
    var height: CGFloat { strips.reduce(0) { $0 + CGFloat($1.rows) * look.row + $1.gap } }

    /// The heights of the parts that must be on one page, in rows.
    var blocks: [Int] {
        var result: [Int] = []
        var held = false
        for strip in strips {
            if held { result[result.count - 1] += strip.rows } else { result.append(strip.rows) }
            held = strip.holdsNext
        }
        return result
    }

    /// Draws all strips, or only those between two rows.
    func draw(in context: CGContext, at origin: CGPoint, from: Int = 0, rows: Int = .max) {
        var (row, y) = (0, origin.y)
        for strip in strips {
            defer { row += strip.rows }
            guard row >= from else { continue }
            if row - from >= rows { return }
            y += strip.gap
            context.saveGState()
            strip.draw(context, CGPoint(x: origin.x, y: y))
            context.restoreGState()
            y += CGFloat(strip.rows) * look.row
        }
    }

    // MARK: Cache

    private struct Key: Hashable {
        let title: String?
        let text: String
        let look: Look
    }

    private final class Entry {
        let value: Typeset
        init(_ value: Typeset) { self.value = value }
    }

    private final class CacheKey: NSObject {
        let key: Key
        init(_ key: Key) { self.key = key }
        override var hash: Int { key.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? CacheKey)?.key == key }
    }

    private static let cache: NSCache<CacheKey, Entry> = {
        let cache = NSCache<CacheKey, Entry>()
        cache.countLimit = 400
        return cache
    }()

    /// The page asks for the same note many times.
    static func note(title: String?, text: String, look: Look) -> Typeset {
        let key = CacheKey(Key(title: title, text: text, look: look))
        if let entry = cache.object(forKey: key) { return entry.value }
        let result = Typeset(title: title, text: text, look: look)
        if !look.live { cache.setObject(Entry(result), forKey: key) }
        return result
    }

    // MARK: Layout

    init(title: String?, text: String, look: Look) {
        self.look = look
        if let title, !title.isEmpty {
            paragraph(Markdown.inlines(title), color: Ink.advisor, bold: true, holdsNext: true)
        }
        for block in Markdown.blocks(of: text, complete: !look.live) { add(block) }
    }

    /// A heading of a file.
    init(heading: String, look: Look) {
        self.look = look
        paragraph(Markdown.inlines(heading), color: Ink.book, bold: true, holdsNext: true)
    }

    /// A text of the user, for example in the conversation.
    init(plain text: String, look: Look) {
        self.look = look
        for line in text.split(separator: "\n") { paragraph([.text(String(line), bold: false, italic: false)]) }
    }

    private var size: CGFloat { look.size }

    private var gap: CGFloat { strips.isEmpty ? 0 : look.gap }

    private mutating func add(_ block: Markdown.Block) {
        switch block {
        case .heading(let line): paragraph(line, bold: true, scale: 1.08, holdsNext: true)
        case .paragraph(let line): paragraph(line)
        case .item(let sign, let level, let line):
            let left = size * (0.35 + 1.35 * CGFloat(level))
            paragraph(line, left: left + size * (sign.count > 2 ? 1.75 : 1.35), sign: (sign, left), tight: true)
        case .quote(let line):
            let first = strips.count
            paragraph(line, left: size * 0.9, color: Ink.quiet)
            for i in first..<strips.count {
                let (old, height, x) = (strips[i], CGFloat(strips[i].rows) * look.row, size * 0.25)
                strips[i] = Strip(rows: old.rows, gap: old.gap, width: old.width) { context, p in
                    context.setFillColor(Ink.line)
                    context.fill(CGRect(x: p.x + x, y: p.y + 2, width: 2.5, height: height - 4))
                    old.draw(context, p)
                }
            }
        case .math(let source): formula(source)
        case .code(let text, let language):
            if ["sketch", "svg"].contains(language), let sketch = Sketch(text) { drawing(sketch) } else { code(text, language) }
        case .table(let rows): table(rows)
        case .rule:
            strips.append(Strip(rows: 1, gap: gap, width: look.width) { [look] context, p in
                context.setFillColor(Ink.line)
                context.fill(CGRect(x: p.x, y: p.y + look.row / 2, width: look.width, height: 1))
            })
        case .waiting(let text): paragraph([.text(text, bold: false, italic: true)], color: Ink.quiet)
        }
    }

    // MARK: Text

    /// The letters of a line, with a free place for each formula.
    private static func styled(
        _ line: [Markdown.Inline], size: CGFloat, color: CGColor, bold: Bool, most: CGFloat
    ) -> (NSAttributedString, [MathBox]) {
        let result = NSMutableAttributedString()
        var boxes: [MathBox] = []
        func add(_ text: String, _ look: [NSAttributedString.Key: Any]) { result.append(NSAttributedString(string: text, attributes: look)) }
        for part in line {
            switch part {
            case .text(let text, let strong, let italic):
                let look = TextLook.attributes(size: size, color: color, bold: bold || strong, italic: italic)
                for piece in MathText.pieces(of: text) {
                    var look = look
                    switch piece.style {
                    case .normal: break
                    case .math: look[TextLook.key(kCTFontAttributeName)] = TypeFonts.math(size)
                    case .raised, .lowered:
                        look[TextLook.key(kCTFontAttributeName)] = TypeFonts.serif(size * 0.7)
                        look[TextLook.key(kCTBaselineOffsetAttributeName)] = size * (piece.style == .raised ? 0.36 : -0.15)
                    }
                    add(piece.text, look)
                }
            case .code(let text):
                var look = TextLook.attributes(size: size, color: color, code: true)
                look[TextLook.key(kCTBackgroundColorAttributeName)] = Ink.panel
                add(text, look)
            case .page(_, let text): add(text, TextLook.attributes(size: size, color: Ink.advisor, bold: bold))
            case .math(let source):
                var pieces = MathLayout.pieces(source, size: size, color: color)
                // A piece that is wider than the line cannot be divided, so all of it becomes smaller.
                if let widest = pieces.map(\.width).max(), widest > most {
                    pieces = MathLayout.pieces(source, size: max(size * 0.5, size * most / widest * 0.98), color: color)
                }
                for (i, box) in pieces.enumerated() {
                    // A line can end at this mark, which has no width.
                    if i > 0 { add("\u{200B}", TextLook.attributes(size: size, color: color)) }
                    var look = TextLook.attributes(size: size, color: color)
                    look[TextLook.key(kCTRunDelegateAttributeName)] = place(for: box)
                    look[mathKey] = boxes.count
                    boxes.append(box)
                    add("\u{FFFC}", look)
                }
            }
        }
        return (result, boxes)
    }

    private static let mathKey = NSAttributedString.Key("advisor-math")

    /// Core Text asks this object for the size of the free place.
    private static func place(for box: MathBox) -> CTRunDelegate? {
        final class Size {
            let box: MathBox
            init(_ box: MathBox) { self.box = box }
        }
        var calls = CTRunDelegateCallbacks(
            version: kCTRunDelegateVersion1,
            dealloc: { Unmanaged<Size>.fromOpaque($0).release() },
            getAscent: { Unmanaged<Size>.fromOpaque($0).takeUnretainedValue().box.ascent },
            getDescent: { max(0, Unmanaged<Size>.fromOpaque($0).takeUnretainedValue().box.descent) },
            getWidth: { Unmanaged<Size>.fromOpaque($0).takeUnretainedValue().box.width }
        )
        return CTRunDelegateCreate(&calls, Unmanaged.passRetained(Size(box)).toOpaque())
    }

    private struct Line {
        let line: CTLine
        let boxes: [MathBox]
        let color: CGColor
        var width: CGFloat = 0
        var ascent: CGFloat = 0
        var descent: CGFloat = 0

        init(_ line: CTLine, _ boxes: [MathBox], _ color: CGColor) {
            (self.line, self.boxes, self.color) = (line, boxes, color)
            let full = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            width = CGFloat(full - CTLineGetTrailingWhitespaceWidth(line))
        }

        /// Draws with y up. The zero point is the start of the base line.
        func draw(in context: CGContext) {
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(line, context)
            guard !boxes.isEmpty else { return }
            context.setFillColor(color)
            context.setStrokeColor(color)
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let look = CTRunGetAttributes(run) as? [NSAttributedString.Key: Any] ?? [:]
                guard let i = look[Typeset.mathKey] as? Int else { continue }
                var p = CGPoint.zero
                CTRunGetPositions(run, CFRange(location: 0, length: 1), &p)
                boxes[i].draw(in: context, at: CGPoint(x: p.x, y: 0))
            }
        }
    }

    private static func lines(
        _ inlines: [Markdown.Inline], size: CGFloat, width: CGFloat, color: CGColor, bold: Bool = false
    ) -> [Line] {
        let (string, boxes) = styled(inlines, size: size, color: color, bold: bold, most: width)
        guard string.length > 0 else { return [] }
        let setter = CTTypesetterCreateWithAttributedString(string)
        var result: [Line] = []
        var start = 0
        while start < string.length {
            let count = max(1, CTTypesetterSuggestLineBreak(setter, start, Double(max(20, width))))
            result.append(Line(CTTypesetterCreateLine(setter, CFRange(location: start, length: count)), boxes, color))
            start += count
        }
        return result
    }

    /// How many rows a line needs, and how far its base line is from the top.
    private static func rows(ascent: CGFloat, descent: CGFloat, row: CGFloat) -> (rows: Int, base: CGFloat) {
        // The base line is always on a line of the page. A tall formula gets more rows.
        let slack: CGFloat = 4
        let above = max(0, Int(((ascent - base * row - slack) / row).rounded(.up)))
        let below = max(0, Int(((descent - (1 - base) * row - slack) / row).rounded(.up)))
        return (1 + above + below, (CGFloat(above) + base) * row)
    }

    private static let base: CGFloat = 0.76

    private static func flipped(_ context: CGContext, at point: CGPoint, _ work: () -> Void) {
        // Core Text draws upward, and the page goes downward. Turn the axes and not only the
        // text matrix: the text matrix turns the letters, but not the offset of powers and indexes.
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.scaleBy(x: 1, y: -1)
        work()
        context.restoreGState()
    }

    private mutating func paragraph(
        _ inlines: [Markdown.Inline], left: CGFloat = 0, sign: (text: String, x: CGFloat)? = nil, color: CGColor = Ink.text,
        bold: Bool = false, scale: CGFloat = 1, tight: Bool = false, holdsNext: Bool = false
    ) {
        let lines = Self.lines(inlines, size: size * scale, width: look.width - left, color: color, bold: bold)
        for (i, line) in lines.enumerated() {
            let (rows, base) = Self.rows(ascent: line.ascent, descent: line.descent, row: look.row)
            var mark: CTLine?
            if i == 0, let sign {
                let look = TextLook.attributes(size: size, color: self.look.isBook ? Ink.book : Ink.advisor)
                mark = CTLineCreateWithAttributedString(NSAttributedString(string: sign.text, attributes: look))
            }
            let x = sign?.x ?? 0
            let gap = i > 0 ? 0 : tight ? self.gap * 0.4 : self.gap
            strips.append(Strip(rows: rows, gap: gap, width: left + line.width, holdsNext: holdsNext) { context, p in
                if let mark {
                    Self.flipped(context, at: CGPoint(x: p.x + x, y: p.y + base)) {
                        context.textMatrix = .identity
                        context.textPosition = .zero
                        CTLineDraw(mark, context)
                    }
                }
                Self.flipped(context, at: CGPoint(x: p.x + left, y: p.y + base)) { line.draw(in: context) }
            })
        }
    }

    // MARK: Formula and sketch

    private mutating func formula(_ source: String) {
        let left = size * 1.2
        let most = look.width - left
        func boxes(_ size: CGFloat) -> [MathBox] {
            let box = MathLayout.box(source, size: size, color: Ink.text, display: true)
            // Small letters are difficult to read, so a very wide formula gets more lines.
            return box.width * 0.75 <= most ? [box] : MathLayout.lines(source, size: size, color: Ink.text, most: most)
        }
        var lines = boxes(size * 1.05)
        if let widest = lines.map(\.width).max(), widest > most {
            let smaller = max(size * 0.3, size * 1.05 * most / widest * 0.99)
            lines = lines.count == 1 ? [MathLayout.box(source, size: smaller, color: Ink.text, display: true)]
                : MathLayout.lines(source, size: smaller, color: Ink.text, most: most)
        }
        for (i, box) in lines.enumerated() { formula(box, left: left, gap: i == 0 ? gap : 0) }
    }

    private mutating func formula(_ box: MathBox, left: CGFloat, gap: CGFloat) {
        guard box.height > 0 else { return }
        let row = look.row
        let rows = max(1, Int(((box.height + (look.gap > 0 ? 4 : 8)) / row).rounded(.up)))
        // One line stands on the line of the page. A taller formula is in the center of its rows.
        let base = rows == 1 && box.descent < row * 0.24 + 3 && box.ascent < row * 0.76 + 3
            ? Self.base * row : (CGFloat(rows) * row - box.height) / 2 + box.ascent
        strips.append(Strip(rows: rows, gap: gap, width: left + box.width) { context, p in
            Self.flipped(context, at: CGPoint(x: p.x + left, y: p.y + base)) {
                context.setFillColor(Ink.text)
                context.setStrokeColor(Ink.text)
                box.draw(in: context, at: .zero)
            }
        })
    }

    private mutating func drawing(_ sketch: Sketch) {
        // The letters in a sketch have about the size of the text.
        let scale = min(look.width / sketch.size.width, max(0.8, size / 14.5), 14 * look.row / sketch.size.height)
        let height = sketch.size.height * scale
        let rows = max(1, Int(((height + 6) / look.row).rounded(.up)))
        let top = (CGFloat(rows) * look.row - height) / 2
        strips.append(Strip(rows: rows, gap: gap, width: sketch.size.width * scale) { context, p in
            context.translateBy(x: p.x, y: p.y + top)
            sketch.draw(in: context, scale: scale)
        })
    }

    // MARK: Code

    private mutating func code(_ text: String, _ language: String) {
        let small = size * 0.92
        let step = small * 1.4
        let inside: CGFloat = 9
        let letter = small * 0.84 * 0.6021 // All letters of Menlo have this width.
        let most = max(8, Int((look.width - 2 * inside) / letter))
        var lines: [NSAttributedString] = []
        var source = text.components(separatedBy: "\n")
        while source.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { source.removeLast() }
        for line in source {
            let line = CodeLook.styled(line.replacingOccurrences(of: "\t", with: "    "), size: small, language: language)
            for part in CodeLook.parts(line.string, most: most) { lines.append(line.attributedSubstring(from: part)) }
        }
        guard !lines.isEmpty else { return }
        // Two or three rows together, so that the lines of the code are near each other.
        let set = lines.map { CTLineCreateWithAttributedString($0) }
        let longest = set.map { CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil)) }.max() ?? 0
        let width = min(look.width, longest + 2 * inside)
        let row = look.row
        var next = 0
        while next < set.count {
            let first = next == 0
            var rows = 0
            var fits = 0
            // A short code stays together. A long one can be divided.
            repeat {
                rows += 1
                fits = Int((CGFloat(rows) * row - (first ? 5 : 0)) / step)
            } while next + fits < set.count && rows < 3 || fits < 1
            let part = Array(set[next..<min(set.count, next + fits)])
            next += part.count
            let last = next >= set.count
            if last, CGFloat(rows) * row - (first ? 5 : 0) - CGFloat(part.count) * step < 4 { rows += 1 }
            let height = CGFloat(rows) * row
            // The lines use the full height, so that there is no larger space between two parts.
            let step = last ? step : max(step, (height - (first ? 5 : 0)) / CGFloat(part.count))
            strips.append(Strip(rows: rows, gap: first ? gap : 0, width: width) { context, p in
                var panel = CGRect(x: p.x, y: p.y, width: width, height: height)
                if first { panel = CGRect(x: p.x, y: p.y + 3, width: width, height: height - 3) }
                if last { panel.size.height -= 3 }
                context.setFillColor(Ink.panel)
                context.fill(panel)
                context.setFillColor(Ink.line)
                context.fill(CGRect(x: p.x, y: panel.minY, width: 2, height: panel.height))
                for (i, line) in part.enumerated() {
                    let y = p.y + (first ? 6 : 1) + (CGFloat(i) + 0.74) * step
                    Self.flipped(context, at: CGPoint(x: p.x + inside, y: y)) {
                        context.textMatrix = .identity
                        context.textPosition = .zero
                        CTLineDraw(line, context)
                    }
                }
            })
        }
    }

    // MARK: Table

    private mutating func table(_ rows: [[[Markdown.Inline]]]) {
        let columns = rows.map(\.count).max() ?? 0
        guard columns > 0 else { return }
        let space = size * 1.1
        let small = size * 0.95
        func lines(_ cell: [Markdown.Inline], _ width: CGFloat, _ head: Bool) -> [Line] {
            Self.lines(cell, size: small, width: width, color: Ink.text, bold: head)
        }
        let natural = (0..<columns).map { c in
            rows.enumerated().compactMap { r, row in c < row.count ? lines(row[c], 10_000, r == 0).first?.width : nil }.max() ?? 0
        }
        let free = look.width - space * CGFloat(columns)
        var widths = natural.map { $0 + 1 }
        if widths.reduce(0, +) > free {
            // Narrow columns keep their width. The others share what is left.
            var open = Set(0..<columns)
            var left = free
            while true {
                let share = left / CGFloat(max(1, open.count))
                guard let c = open.first(where: { natural[$0] + 1 <= share }) else {
                    for c in open { widths[c] = max(size * 2, share) }
                    break
                }
                open.remove(c)
                left -= natural[c] + 1
            }
        }
        let full = min(look.width, widths.reduce(0, +) + space * CGFloat(columns))
        let accent = look.isBook ? Ink.book : Ink.advisor
        for (r, row) in rows.enumerated() {
            let cells = row.enumerated().map { lines($1, widths[$0], r == 0) }
            var height = 0
            let placed = cells.map { cell -> [(Line, CGFloat)] in
                var used = 0
                let result = cell.map { line -> (Line, CGFloat) in
                    let need = Self.rows(ascent: line.ascent, descent: line.descent, row: look.row)
                    defer { used += need.rows }
                    return (line, CGFloat(used) * look.row + need.base)
                }
                height = max(height, used)
                return result
            }
            let rowHeight = CGFloat(max(1, height)) * look.row
            strips.append(Strip(rows: max(1, height), gap: r == 0 ? gap : 0, width: full, holdsNext: r == 0) { context, p in
                context.setFillColor(r == 0 ? accent : Ink.line)
                context.fill(CGRect(x: p.x, y: p.y + rowHeight - (r == 0 ? 1.2 : 0.8), width: full, height: r == 0 ? 1.2 : 0.8))
                var x = p.x + space / 2
                for (c, cell) in placed.enumerated() {
                    for (line, y) in cell { Self.flipped(context, at: CGPoint(x: x, y: p.y + y)) { line.draw(in: context) } }
                    x += widths[c] + space
                }
            })
        }
    }
}

/// Simple colors for code. It knows words, texts, numbers and remarks, but no real grammar.
enum CodeLook {
    private static let words: Set = [
        "and", "as", "async", "await", "break", "case", "catch", "class", "const", "continue", "def", "default", "del", "do", "double", "elif", "else", "enum",
        "except", "export", "extends", "false", "False", "final", "finally", "float", "fn", "for", "from", "func", "function", "guard", "if", "impl", "import",
        "in", "int", "interface", "is", "lambda", "let", "long", "match", "mut", "new", "nil", "None", "not", "null", "or", "pass", "private", "public", "raise",
        "return", "self", "static", "struct", "switch", "this", "throw", "true", "True", "try", "type", "use", "using", "var", "void", "while", "with", "yield",
        "bool", "char", "string", "select", "where", "SELECT", "FROM", "WHERE", "JOIN", "GROUP", "BY", "ORDER"
    ]
    private static let word = SketchColor.color(0x7A2E8E)
    private static let string = SketchColor.color(0x9A4A00)
    private static let number = SketchColor.color(0x1B4FA8)

    /// Divides a line that is too long, if possible between two words.
    static func parts(_ line: String, most: Int) -> [NSRange] {
        let text = line as NSString
        var parts: [NSRange] = []
        var start = 0
        while text.length - start > most {
            let space = text.range(of: " ", options: .backwards, range: NSRange(location: start, length: most))
            // Not in the spaces at the start of the line.
            let words = text.substring(with: NSRange(location: start, length: space.location == NSNotFound ? 0 : space.location - start))
            let count = words.trimmingCharacters(in: .whitespaces).isEmpty ? most : words.utf16.count + 1
            parts.append(NSRange(location: start, length: count))
            start += count
        }
        return parts + [NSRange(location: start, length: text.length - start)]
    }

    static func styled(_ line: String, size: CGFloat, language: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: line, attributes: TextLook.attributes(size: size, color: Typeset.Ink.text, code: true))
        let c = Array(line)
        // The attributes count in UTF-16 units, and a letter can have more than one.
        var places = [0]
        for letter in c { places.append(places[places.count - 1] + letter.utf16.count) }
        func color(_ from: Int, _ to: Int, _ color: CGColor) {
            result.addAttribute(TextLook.key(kCTForegroundColorAttributeName), value: color, range: NSRange(location: places[from], length: places[to] - places[from]))
        }
        let hash = ["python", "py", "bash", "sh", "r", "ruby", "yaml", "toml", "julia", ""].contains(language)
        // In Python, // is a division.
        let slashes = !hash || language.isEmpty
        var i = 0
        while i < c.count {
            let start = i
            if hash && c[i] == "#" || slashes && c[i] == "/" && i + 1 < c.count && c[i + 1] == "/" || language == "sql" && line.dropFirst(i).hasPrefix("--") {
                color(i, c.count, Typeset.Ink.quiet)
                break
            }
            if c[i] == "\"" || c[i] == "'" || c[i] == "`" {
                i += 1
                while i < c.count, c[i] != c[start] { i += c[i] == "\\" ? 2 : 1 }
                i = min(c.count, i + 1)
                color(start, i, string)
            } else if c[i].isLetter || c[i] == "_" {
                while i < c.count, c[i].isLetter || c[i].isNumber || c[i] == "_" { i += 1 }
                if words.contains(String(c[start..<i])) { color(start, i, word) }
            } else if c[i].isNumber {
                while i < c.count, c[i].isNumber || c[i].isLetter || c[i] == "." { i += 1 }
                color(start, i, number)
            } else {
                i += 1
            }
        }
        return result
    }
}
