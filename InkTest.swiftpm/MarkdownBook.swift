import CoreText
import Foundation
import PDFKit

/// Makes a PDF from a Markdown file. After the import it is a textbook like all others: the user
/// writes on it, selects its text, and the advisor reads it.
enum MarkdownBook {
    /// The text from one heading to the next. Level 0 is the text before the first heading.
    struct Section: Equatable {
        var level: Int
        var title: String
        var text: String
    }

    static func text(of data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

    // MARK: Reading

    /// The lines, with no properties at the top, and the title in these properties.
    private static func body(of text: String) -> (lines: [String], title: String?) {
        let all = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = all.components(separatedBy: "\n")
        guard lines[0].trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { ["---", "..."].contains($0.trimmingCharacters(in: .whitespaces)) }) else {
            return (lines, nil)
        }
        var title: String?
        for line in lines[1..<end] where line.lowercased().hasPrefix("title:") {
            title = line.dropFirst(6).trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
        }
        return (Array(lines[(end + 1)...]), title?.isEmpty == true ? nil : title)
    }

    static func title(of text: String) -> String? { body(of: text).title }

    /// Markdown in files has more forms than the advisor writes. This changes them to the simple forms.
    static func sections(of text: String) -> [Section] {
        var sections = [Section(level: 0, title: "", text: "")]
        var out: [String] = []
        /// The letters that end a block of code.
        var fence: String?
        var comment = false
        var picture = false
        var formula = false
        var table = false
        /// A long line of text can continue in the next line of the file.
        var length = 0

        func close() {
            sections[sections.count - 1].text = out.joined(separator: "\n").trimmingCharacters(in: .newlines)
            out = []
            length = 0
        }
        func heading(_ level: Int, _ title: String) {
            close()
            sections.append(Section(level: level, title: title, text: ""))
        }

        let lines = body(of: text).lines
        for (i, raw) in lines.enumerated() {
            var line = raw
            var trimmed = line.trimmingCharacters(in: .whitespaces)
            if let end = fence {
                let isEnd = trimmed.hasPrefix(end) && trimmed.allSatisfy { $0 == end.first }
                out.append(isEnd ? "```" : line)
                if isEnd { fence = nil }
                continue
            }
            if picture {
                out.append(line)
                if line.contains("</svg>") {
                    out.append("```")
                    picture = false
                }
                continue
            }
            if !formula {
                line = withoutComments(line, &comment)
                trimmed = line.trimmingCharacters(in: .whitespaces)
            }
            if trimmed.isEmpty {
                // An empty line in a formula says nothing.
                if !formula { out.append("") }
                (length, table) = (0, false)
                continue
            }
            if formula || trimmed.hasPrefix("$$") {
                out.append(line)
                if (trimmed.components(separatedBy: "$$").count - 1) % 2 == 1 { formula.toggle() }
                length = 0
                continue
            }
            let marks = trimmed.prefix { $0 == trimmed.first }
            if marks.count >= 3, marks.first == "`" || marks.first == "~", !trimmed.dropFirst(marks.count).contains("`") {
                fence = String(marks)
                let language = trimmed.dropFirst(marks.count).split(separator: " ").first.map(String.init) ?? ""
                let indent = String(line.prefix { $0 == " " })
                out.append("\(indent)```\(language)")
                length = 0
                continue
            }
            if trimmed.hasPrefix("<svg") {
                out.append("```sketch")
                out.append(trimmed)
                if trimmed.contains("</svg>") { out.append("```") } else { picture = true }
                length = 0
                continue
            }
            if marks.first == "#", marks.count <= 6, trimmed.dropFirst(marks.count).first == " " {
                let title = trimmed.dropFirst(marks.count).trimmingCharacters(in: CharacterSet(charactersIn: " #"))
                heading(marks.count, simple(title))
                continue
            }
            if marks.first == "=", marks.count >= 3, marks.count == trimmed.count, length > 0, let last = out.popLast() {
                heading(1, last)
                continue
            }

            let next = i + 1 < lines.count ? lines[i + 1].trimmingCharacters(in: .whitespaces) : ""
            if !table, trimmed.contains("|"), next.contains("|"), next.contains("-"), next.allSatisfy({ "|-: \t".contains($0) }) { table = true }
            if table, trimmed.contains("|") {
                let row = trimmed.allSatisfy { "|-: \t".contains($0) } ? trimmed : simple(trimmed)
                out.append(row.hasPrefix("|") ? row : "| " + row)
                length = 0
                continue
            }
            table = false

            let isQuote = trimmed.hasPrefix(">")
            let isItem = trimmed.range(of: #"^([-*+•]|\d{1,3}[.)])\s"#, options: .regularExpression) != nil
            let isRule = trimmed.count >= 3 && Set(trimmed.filter { $0 != " " }).count == 1 && "-*_".contains(trimmed.first ?? " ")
            let afterQuote = out.last?.hasPrefix(">") == true
            // Many files have a fixed width of about 80 letters. Then the lines are one paragraph.
            if length >= 60, !isItem, !isRule, isQuote == afterQuote, let last = out.last {
                let more = isQuote ? trimmed.dropFirst().trimmingCharacters(in: .whitespaces) : trimmed
                if !more.isEmpty, !more.hasPrefix("[!") {
                    out[out.count - 1] = last + " " + simple(more)
                    length = raw.hasSuffix("  ") || raw.hasSuffix("\\") ? 0 : trimmed.count
                    continue
                }
            }
            if isRule {
                out.append("---")
                length = 0
            } else {
                let indent = String(line.prefix { $0 == " " || $0 == "\t" })
                out.append(indent + simple(isQuote ? callout(trimmed) : trimmed))
                length = raw.hasSuffix("  ") || raw.hasSuffix("\\") ? 0 : trimmed.count
            }
        }
        if fence != nil || picture { out.append("```") }
        close()
        return sections.filter { $0.level > 0 || !$0.text.isEmpty }
    }

    private static func withoutComments(_ line: String, _ inside: inout Bool) -> String {
        guard inside || line.contains("<!--") else { return line }
        var result = ""
        var rest = Substring(line)
        while !rest.isEmpty {
            guard let mark = rest.range(of: inside ? "-->" : "<!--") else {
                if !inside { result += rest }
                break
            }
            if !inside { result += rest[..<mark.lowerBound] }
            inside.toggle()
            rest = rest[mark.upperBound...]
        }
        return result
    }

    /// A colored box of Obsidian becomes a quote with a title.
    private static func callout(_ line: String) -> String {
        guard let mark = line.range(of: #"^>\s*\[!\w+\][+-]?"#, options: .regularExpression) else { return line }
        let name = line[mark].filter(\.isLetter).capitalized
        let title = line[mark.upperBound...].trimmingCharacters(in: .whitespaces)
        return "> **\(title.isEmpty ? name : title)**"
    }

    private static let changes: [(String, String)] = [
        (#"!\[\[([^\]|]+)[^\]]*\]\]"#, "*Picture: $1*"),
        (#"!\[([^\]]*)\]\([^)]*\)"#, "*Picture: $1*"),
        (#"\[\[[^\]|]+\|([^\]]+)\]\]"#, "$1"),
        (#"\[\[([^\]]+)\]\]"#, "$1"),
        (#"==([^=]+)=="#, "**$1**"),
        (#"<br\s*/?>"#, " "),
        (#"</?(b|i|u|em|strong|sub|sup|span|div|p|center|details|summary|kbd|small|mark)(\s[^>]*)?>"#, "")
    ]

    /// Links, pictures and simple HTML in a line. Code stays as it is.
    private static func simple(_ line: String) -> String {
        guard line.contains(where: { "[=<".contains($0) }) else { return line }
        var parts = line.components(separatedBy: "`")
        for i in parts.indices where i % 2 == 0 {
            for (old, new) in changes { parts[i] = parts[i].replacingOccurrences(of: old, with: new, options: .regularExpression) }
        }
        return parts.joined(separator: "`")
    }

    // MARK: Pages

    private struct Item {
        let strip: Typeset.Strip
        let height: CGFloat
        var chapter: Int?
    }

    private static let top: CGFloat = 96
    private static let left: CGFloat = 100
    private static let bottom: CGFloat = PageGeometry.size.height - 100
    private static let look = Typeset.Look(size: 21, width: PageGeometry.size.width - 200, row: 30, gap: 13, isBook: true)

    /// The PDF with its contents list, or nil if the file has no text.
    static func pdf(_ text: String) -> Data? {
        let (_, name) = body(of: text)
        var sections = Self.sections(of: text)
        // The properties have a title that is not in the text.
        if let name, !sections.contains(where: { $0.level == 1 }) { sections.insert(Section(level: 1, title: name, text: ""), at: 0) }
        var items: [Item] = []
        for (i, section) in sections.enumerated() {
            if section.level > 0 {
                let scale: CGFloat = [1.75, 1.4, 1.2][min(section.level, 3) - 1]
                let large = Typeset.Look(size: look.size * scale, width: look.width, row: look.size * scale * 1.35, gap: 26, isBook: true)
                let title = Typeset(heading: section.title, look: large)
                for (n, strip) in title.strips.enumerated() {
                    var strip = strip
                    strip.gap = n == 0 ? large.gap : 0
                    items.append(Item(strip: strip, height: CGFloat(strip.rows) * large.row, chapter: n == 0 ? i : nil))
                }
            }
            for (n, strip) in Typeset(title: nil, text: section.text, look: look).strips.enumerated() {
                var strip = strip
                if n == 0 { strip.gap = look.gap }
                items.append(Item(strip: strip, height: CGFloat(strip.rows) * look.row))
            }
        }
        guard !items.isEmpty else { return nil }

        var pages: [[(item: Item, y: CGFloat)]] = [[]]
        var chapters: [(section: Int, page: Int)] = []
        var y = top
        for (i, item) in items.enumerated() {
            // A heading stays with the first line of its text.
            var need: CGFloat = item.strip.gap + item.height
            var j = i
            while items[j].strip.holdsNext, j + 1 < items.count {
                j += 1
                need += items[j].strip.gap + items[j].height
            }
            if need > bottom - top { need = item.strip.gap + item.height }
            if y > top, y + need > bottom {
                pages.append([])
                y = top
            }
            if y > top { y += item.strip.gap }
            if let chapter = item.chapter { chapters.append((chapter, pages.count - 1)) }
            pages[pages.count - 1].append((item, y))
            y += item.height
        }
        guard let data = draw(pages) else { return nil }
        return withContents(data, chapters.map { (section: sections[$0.section], page: $0.page) })
    }

    private static func draw(_ pages: [[(item: Item, y: CGFloat)]]) -> Data? {
        // The size of A4 paper, in the units of a PDF.
        let scale: CGFloat = 595.2 / PageGeometry.size.width
        var box = CGRect(x: 0, y: 0, width: 595.2, height: PageGeometry.size.height * scale)
        let data = NSMutableData()
        guard let target = CGDataConsumer(data: data), let context = CGContext(consumer: target, mediaBox: &box, nil) else { return nil }
        let small = Typeset.Look(size: 15, width: 100, row: 22, isBook: true)
        for (number, page) in pages.enumerated() {
            context.beginPDFPage(nil)
            context.translateBy(x: 0, y: box.height)
            context.scaleBy(x: scale, y: -scale)
            for (item, y) in page {
                context.saveGState()
                item.strip.draw(context, CGPoint(x: left, y: y))
                context.restoreGState()
            }
            let sign = Typeset(plain: "\(number + 1)", look: small)
            sign.draw(in: context, at: CGPoint(x: (PageGeometry.size.width - sign.width) / 2, y: PageGeometry.size.height - 64))
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// The headings are the contents list, as in a textbook.
    private static func withContents(_ data: Data, _ chapters: [(section: Section, page: Int)]) -> Data? {
        guard let pdf = PDFDocument(data: data) else { return nil }
        let root = PDFOutline()
        var open: [(level: Int, item: PDFOutline)] = [(0, root)]
        for (section, number) in chapters {
            guard let page = pdf.page(at: number) else { continue }
            let item = PDFOutline()
            item.label = Markdown.plain(Markdown.inlines(section.title))
            item.destination = PDFDestination(page: page, at: CGPoint(x: 0, y: page.bounds(for: .mediaBox).maxY))
            while open.count > 1, let last = open.last, last.level >= section.level { open.removeLast() }
            let parent = open[open.count - 1].item
            parent.insertChild(item, at: parent.numberOfChildren)
            open.append((section.level, item))
        }
        if root.numberOfChildren > 0 { pdf.outlineRoot = root }
        return pdf.dataRepresentation()
    }
}
