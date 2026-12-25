import Foundation

/// The small part of Markdown that the advisor writes. A text that is not complete, because Claude
/// still writes it, is also accepted.
enum Markdown {
    enum Inline: Equatable {
        case text(String, bold: Bool, italic: Bool)
        case code(String)
        case math(String)
        /// A page of the textbook, such as [p. 12].
        case page(Int, String)
    }

    enum Block: Equatable {
        case heading([Inline])
        case paragraph([Inline])
        /// The sign is a point or a number. The level is how far it is from the left.
        case item(sign: String, level: Int, [Inline])
        case quote([Inline])
        case math(String)
        case code(String, language: String)
        case table([[[Inline]]])
        case rule
        /// Claude still writes this formula or sketch.
        case waiting(String)
    }

    static func blocks(of text: String, complete: Bool = true) -> [Block] {
        var result: [Block] = []
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            i += 1
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("```") {
                let language = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
                let indent = line.prefix { $0 == " " }.count
                var body: [String] = []
                var closed = false
                while i < lines.count {
                    let next = lines[i]
                    i += 1
                    if next.trimmingCharacters(in: .whitespaces) == "```" { closed = true; break }
                    body.append(String(next.dropFirst(min(indent, next.prefix { $0 == " " }.count))))
                }
                if !closed, !complete, ["sketch", "svg"].contains(language) {
                    result.append(.waiting("Drawing a sketch…"))
                } else {
                    result.append(.code(body.joined(separator: "\n"), language: language))
                }
                continue
            }

            if let end = [("$$", "$$"), ("\\[", "\\]")].first(where: { trimmed.hasPrefix($0.0) })?.1 {
                var body = String(trimmed.dropFirst(2))
                var after: String?
                while true {
                    if let close = body.range(of: end) {
                        after = String(body[close.upperBound...])
                        body = String(body[..<close.lowerBound])
                        break
                    }
                    guard i < lines.count else { break }
                    body += "\n" + lines[i]
                    i += 1
                }
                if after != nil || complete {
                    result.append(.math(body.trimmingCharacters(in: .whitespacesAndNewlines)))
                } else {
                    result.append(.waiting("…"))
                }
                // For example a point after the formula.
                if let after = after?.trimmingCharacters(in: .whitespaces), after.count > 1 { result.append(.paragraph(inlines(after, complete: complete))) }
                continue
            }

            if isTableRow(trimmed), i < lines.count, isTableLine(lines[i]) {
                var rows = [cells(trimmed)]
                i += 1
                while i < lines.count, isTableRow(lines[i].trimmingCharacters(in: .whitespaces)) {
                    rows.append(cells(lines[i].trimmingCharacters(in: .whitespaces)))
                    i += 1
                }
                let columns = rows[0].count
                result.append(.table(rows.map { row in
                    (0..<columns).map { $0 < row.count ? inlines(row[$0], complete: complete) : [] }
                }))
                continue
            }

            let marks = trimmed.prefix { $0 == "#" }.count
            if (1...6).contains(marks), trimmed.dropFirst(marks).first == " " {
                result.append(.heading(inlines(trimmed.dropFirst(marks).trimmingCharacters(in: .whitespaces), complete: complete)))
                continue
            }
            if trimmed.count >= 3, ["---", "***", "___"].contains(String(trimmed.prefix(3))), Set(trimmed).count == 1 {
                result.append(.rule)
                continue
            }
            if trimmed.hasPrefix(">") {
                result.append(.quote(inlines(trimmed.dropFirst().trimmingCharacters(in: .whitespaces), complete: complete)))
                continue
            }
            if let (sign, rest) = item(trimmed) {
                let level = min(3, Self.indent(line) / 2)
                result.append(.item(sign: sign, level: level, inlines(rest, complete: complete)))
                continue
            }
            // A formula in the middle of a line can be in double dollars. It gets its own line.
            if let open = trimmed.range(of: "$$"), let close = trimmed.range(of: "$$", range: open.upperBound..<trimmed.endIndex) {
                let before = trimmed[..<open.lowerBound].trimmingCharacters(in: .whitespaces)
                let after = trimmed[close.upperBound...].trimmingCharacters(in: .whitespaces)
                if !before.isEmpty { result.append(.paragraph(inlines(before, complete: complete))) }
                result.append(.math(String(trimmed[open.upperBound..<close.lowerBound])))
                if after.count > 1 { result.append(.paragraph(inlines(after, complete: complete))) }
                continue
            }
            result.append(.paragraph(inlines(trimmed, complete: complete)))
        }
        return result
    }

    /// The spaces at the start of a line. A tab is four spaces.
    private static func indent(_ line: String) -> Int {
        var count = 0
        for letter in line {
            if letter == " " { count += 1 } else if letter == "\t" { count += 4 } else { break }
        }
        return count
    }

    private static func item(_ line: String) -> (String, String)? {
        for sign in ["- ", "* ", "+ ", "• "] where line.hasPrefix(sign) {
            let rest = String(line.dropFirst(2))
            for (box, look) in [("[ ] ", "☐"), ("[x] ", "☑")] where rest.hasPrefix(box) { return (look, String(rest.dropFirst(4))) }
            return ("•", rest)
        }
        let number = line.prefix { $0.isASCII && $0.isNumber }
        guard (1...3).contains(number.count) else { return nil }
        let rest = line.dropFirst(number.count)
        guard let sign = rest.first, sign == "." || sign == ")", rest.dropFirst().first == " " else { return nil }
        return ("\(number)\(sign)", rest.dropFirst(2).trimmingCharacters(in: .whitespaces))
    }

    private static func isTableRow(_ line: String) -> Bool { line.hasPrefix("|") && line.count > 1 }

    private static func isTableLine(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespaces)
        return line.contains("-") && line.hasPrefix("|") && line.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        var result = [""]
        var math = false
        var last: Character = " "
        for c in line.dropFirst() {
            if c == "$", last != "\\" { math.toggle() }
            // A bar in a formula, such as |x|, does not divide the row.
            if c == "|", !math, last != "\\" { result.append("") } else { result[result.count - 1].append(c) }
            last = c
        }
        if result.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { result.removeLast() }
        return result.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "|") }
    }

    // MARK: Inside a line

    static func inlines(_ text: String, complete: Bool = true) -> [Inline] {
        var result: [Inline] = []
        let c = Array(text)
        var word = ""
        var (bold, italic) = (false, false)
        func flush() {
            if !word.isEmpty { result.append(.text(word, bold: bold, italic: italic)) }
            word = ""
        }
        func find(_ end: [Character], from: Int) -> Int? {
            var j = from
            while j + end.count <= c.count {
                if c[j] == "\\", end[0] != "\\" { j += 2; continue }
                if Array(c[j..<(j + end.count)]) == end { return j }
                j += 1
            }
            return nil
        }
        func isSpace(_ j: Int) -> Bool { j < 0 || j >= c.count || c[j].isWhitespace }
        func isWord(_ j: Int) -> Bool { j >= 0 && j < c.count && (c[j].isLetter || c[j].isNumber) }

        var i = 0
        while i < c.count {
            switch c[i] {
            case "\\" where i + 1 < c.count && c[i + 1] == "(":
                if let end = find(["\\", ")"], from: i + 2) {
                    flush()
                    result.append(.math(String(c[(i + 2)..<end])))
                    i = end + 2
                    continue
                }
                if !complete { flush(); return result }
            case "\\" where i + 1 < c.count && "\\`*_{}[]()#+-.!|$~>".contains(c[i + 1]):
                word.append(c[i + 1])
                i += 2
                continue
            case "`":
                if let end = find(["`"], from: i + 1), end > i + 1 {
                    flush()
                    result.append(.code(String(c[(i + 1)..<end])))
                    i = end + 1
                    continue
                }
            case "$" where !isSpace(i + 1):
                // A price such as $5 is not a formula.
                var end = find(["$"], from: i + 1)
                while let e = end, isSpace(e - 1) || (e + 1 < c.count && c[e + 1].isNumber) { end = find(["$"], from: e + 1) }
                if let end, end > i + 1 {
                    flush()
                    result.append(.math(String(c[(i + 1)..<end])))
                    i = end + 1
                    continue
                }
                if !complete { flush(); return result }
            case "*" where i + 1 < c.count && c[i + 1] == "*":
                if bold ? !isSpace(i - 1) : !isSpace(i + 2) && (find(["*", "*"], from: i + 2) != nil || !complete) {
                    flush()
                    bold.toggle()
                    i += 2
                    continue
                }
                word += "**"
                i += 2
                continue
            case "*", "_":
                let mark = c[i]
                let ends = italic && !isSpace(i - 1) && !(mark == "_" && isWord(i + 1))
                let starts = !italic && !isSpace(i + 1) && !(mark == "_" && isWord(i - 1)) && (find([mark], from: i + 1) != nil || !complete)
                if ends || starts {
                    flush()
                    italic.toggle()
                    i += 1
                    continue
                }
            case "[":
                if let end = find(["]"], from: i + 1), end - i < 80 {
                    let inside = String(c[(i + 1)..<end])
                    if let number = page(inside) {
                        flush()
                        result.append(.page(number, inside))
                        i = end + 1
                        continue
                    }
                    // Only the words of a link. The advisor cannot know if an address is good.
                    if end + 1 < c.count, c[end + 1] == "(", let close = find([")"], from: end + 2) {
                        word += inside
                        i = close + 1
                        continue
                    }
                }
            default: break
            }
            word.append(c[i])
            i += 1
        }
        flush()
        return result
    }

    /// The number in "p. 12", "page 12" or "pp. 12-14".
    static func page(_ text: String) -> Int? {
        let text = text.lowercased()
        for start in ["pages ", "page ", "pp. ", "pp.", "p. ", "p."] where text.hasPrefix(start) {
            return Int(text.dropFirst(start.count).prefix { $0.isASCII && $0.isNumber })
        }
        return nil
    }

    static func pages(in text: String) -> [Int] {
        var result: [Int] = []
        for part in text.components(separatedBy: "[").dropFirst() {
            if let end = part.firstIndex(of: "]"), let number = page(String(part[..<end])), !result.contains(number) { result.append(number) }
        }
        return result
    }

    /// The words only, for a title in a list and for the search.
    static func plain(_ text: String) -> String {
        blocks(of: text).compactMap { block -> String? in
            switch block {
            case .heading(let line), .paragraph(let line), .quote(let line), .item(_, _, let line): plain(line)
            case .math(let formula): formula
            case .code(let code, let language): ["sketch", "svg"].contains(language) ? nil : code
            case .table(let rows): rows.map { $0.map(plain).joined(separator: "  ") }.joined(separator: "\n")
            case .rule, .waiting: nil
            }
        }.joined(separator: "\n")
    }

    static func plain(_ line: [Inline]) -> String {
        line.map { part in
            switch part {
            case .text(let text, _, _), .code(let text), .math(let text), .page(_, let text): text
            }
        }.joined()
    }
}
