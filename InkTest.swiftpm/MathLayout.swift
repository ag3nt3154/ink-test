import CoreText
import Foundation

/// A part of a formula with its size. The zero point is on the base line at the left, and y goes up.
struct MathBox {
    enum Mark {
        case glyph(CGGlyph, CTFont, CGPoint)
        case text(CTLine, CGPoint)
        case rule(CGRect)
        case line(CGPoint, CGPoint, CGFloat)
        case frame(CGRect, CGFloat)
    }

    var width: CGFloat = 0
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    /// How much the top leans to the right, for a power.
    var lean: CGFloat = 0
    var marks: [Mark] = []

    var height: CGFloat { ascent + descent }

    mutating func add(_ box: MathBox, x: CGFloat, y: CGFloat = 0) {
        for mark in box.marks {
            switch mark {
            case .glyph(let glyph, let font, let p): marks.append(.glyph(glyph, font, CGPoint(x: p.x + x, y: p.y + y)))
            case .text(let line, let p): marks.append(.text(line, CGPoint(x: p.x + x, y: p.y + y)))
            case .rule(let rect): marks.append(.rule(rect.offsetBy(dx: x, dy: y)))
            case .line(let a, let b, let w):
                marks.append(.line(CGPoint(x: a.x + x, y: a.y + y), CGPoint(x: b.x + x, y: b.y + y), w))
            case .frame(let rect, let w): marks.append(.frame(rect.offsetBy(dx: x, dy: y), w))
            }
        }
        ascent = max(ascent, box.ascent + y)
        descent = max(descent, box.descent - y)
        width = max(width, x + box.width)
    }

    /// Draws with y up. The color of the context counts.
    func draw(in context: CGContext, at origin: CGPoint) {
        for mark in marks {
            switch mark {
            case .glyph(var glyph, let font, let p):
                var place = CGPoint(x: origin.x + p.x, y: origin.y + p.y)
                context.textMatrix = .identity
                CTFontDrawGlyphs(font, &glyph, &place, 1, context)
            case .text(let line, let p):
                context.textMatrix = .identity
                context.textPosition = CGPoint(x: origin.x + p.x, y: origin.y + p.y)
                CTLineDraw(line, context)
            case .rule(let rect): context.fill(rect.offsetBy(dx: origin.x, dy: origin.y))
            case .line(let a, let b, let width):
                context.setLineWidth(width)
                context.move(to: CGPoint(x: origin.x + a.x, y: origin.y + a.y))
                context.addLine(to: CGPoint(x: origin.x + b.x, y: origin.y + b.y))
                context.strokePath()
            case .frame(let rect, let width): context.stroke(rect.offsetBy(dx: origin.x, dy: origin.y), width: width)
            }
        }
    }
}

/// Sets a formula by the rules of TeX. The numbers come from the MATH table of Latin Modern.
struct MathLayout {
    enum Style: Int {
        case display, text, script, tiny

        var smaller: Style { Style(rawValue: max(2, rawValue + 1)) ?? .tiny }
        /// The style of the two parts of a fraction.
        var part: Style { Style(rawValue: rawValue + 1) ?? .tiny }
        var scale: CGFloat { [1, 1, 0.72, 0.55][rawValue] }
    }

    let size: CGFloat
    /// The color of words inside a formula. The other marks use the color of the context.
    let color: CGColor

    private static let axis: CGFloat = 0.25
    private static let rule: CGFloat = 0.045

    static func box(_ source: String, size: CGFloat, color: CGColor, display: Bool) -> MathBox {
        MathLayout(size: size, color: color).box(MathParser.parse(source), display ? .display : .text)
    }

    /// The pieces of a formula in a line of text. A line can end after a relation or an operator.
    static func pieces(_ source: String, size: CGFloat, color: CGColor, display: Bool = false) -> [MathBox] {
        let style = display ? Style.display : .text
        let layout = MathLayout(size: size, color: color)
        let node = MathParser.parse(source)
        guard case .row(let nodes) = node else { return [layout.box(node, style)] }
        return layout.row(nodes, style, breaks: true)
    }

    /// The lines of a formula that is much too wide for one line.
    static func lines(_ source: String, size: CGFloat, color: CGColor, most: CGFloat) -> [MathBox] {
        var lines: [MathBox] = []
        for piece in pieces(source, size: size, color: color, display: true) {
            if let last = lines.last, last.width + piece.width <= most {
                let x = last.width
                lines[lines.count - 1].add(piece, x: x)
                lines[lines.count - 1].width = x + piece.width
            } else {
                lines.append(piece)
            }
        }
        return lines
    }

    private func points(_ style: Style) -> CGFloat { size * style.scale }

    func box(_ node: MathNode, _ style: Style) -> MathBox {
        let em = points(style)
        switch node {
        case .symbol(let text, _): return glyphs(text, em)
        case .big(let sign, _): return big(sign, style)
        case .name(let name, _): return words(name, em, bold: false, italic: false)
        case .text(let text, let bold, let italic): return words(text, em, bold: bold, italic: italic)
        case .row(let nodes): return row(nodes, style, breaks: false).first ?? MathBox()
        case .fraction(let top, let bottom, let line, let display):
            let small: Style = style == .display ? .text : style
            return fraction(top, bottom, line, display == nil ? style : display == true ? .display : small)
        case .root(let inside, let degree): return root(inside, degree, style)
        case .scripts(let base, let sup, let sub): return scripts(base, sup, sub, style)
        case .fence(let left, let right, let inside): return fence(left, right, inside, style)
        case .bracket(let sign, let factor, _):
            return factor == 0 ? tall(sign, em, height: em * 1.1) : tall(sign, em, height: em * factor)
        case .grid(let rows, let align, let tight): return grid(rows, align, tight, style)
        case .accent(let sign, let inside): return accent(sign, inside, style)
        case .bar(let inside, let above):
            var result = box(inside, style)
            let thick = max(0.6, em * Self.rule)
            let y = above ? result.ascent + em * 0.1 : -result.descent - em * 0.1 - thick
            result.marks.append(.rule(CGRect(x: 0, y: y, width: result.width, height: thick)))
            if above { result.ascent = y + thick } else { result.descent = -y }
            return result
        case .brace(let inside, let above): return brace(inside, above, style)
        case .stack(let base, let above, let below):
            var middle = box(base, style)
            let (top, bottom) = (above.map { box($0, style.smaller) }, below.map { box($0, style.smaller) })
            // An arrow grows with the text above it.
            if case .symbol(let arrow, _) = base, ["⟶", "⟵"].contains(arrow) {
                middle = self.arrow(right: arrow == "⟶", max(top?.width ?? 0, bottom?.width ?? 0) + em, em)
            }
            return stacked(middle, top, bottom, em)
        case .box(let inside):
            let part = box(inside, style)
            let gap = em * 0.3
            var result = MathBox()
            result.add(part, x: gap)
            result.width = part.width + 2 * gap
            result.ascent = part.ascent + gap
            result.descent = part.descent + gap
            result.marks.append(.frame(CGRect(x: 0.5, y: -result.descent, width: result.width - 1, height: result.height), max(0.8, em * 0.05)))
            return result
        case .strike(let inside):
            var result = box(inside, style)
            let more = em * 0.12
            result.marks.append(.line(CGPoint(x: -more, y: -result.descent - more), CGPoint(x: result.width + more, y: result.ascent + more), max(0.6, em * 0.035)))
            return result
        case .space(let width): return MathBox(width: width * em)
        }
    }

    // MARK: Glyphs

    private func find(_ text: String, _ font: CTFont) -> CGGlyph? {
        let units = Array(text.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        guard CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count) else { return nil }
        // Two units can be one letter. Then the second glyph is zero.
        return glyphs.filter { $0 != 0 }.count == 1 ? glyphs[0] : nil
    }

    private func single(_ glyph: CGGlyph, _ font: CTFont) -> MathBox {
        var (glyph, advance, bounds) = (glyph, CGSize.zero, CGRect.zero)
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
        CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, &bounds, 1)
        let lean = CGFloat(TypeFonts.table.lean[glyph] ?? 0) / 1000 * CTFontGetSize(font)
        return MathBox(width: advance.width, ascent: bounds.maxY, descent: -bounds.minY, lean: lean, marks: [.glyph(glyph, font, .zero)])
    }

    private func glyphs(_ text: String, _ em: CGFloat) -> MathBox {
        let font = TypeFonts.math(em)
        if text == "′" || text.allSatisfy({ $0 == "′" }), !text.isEmpty, let prime = find("′", font) {
            var result = MathBox()
            // The sign of this font is high. The place of a power raises it again, so it starts at the line here.
            let sign = single(prime, font)
            for _ in text { result.add(sign, x: result.width, y: sign.descent) }
            return result
        }
        if let glyph = find(text, font) { return single(glyph, font) }
        return words(text, em, bold: false, italic: false)
    }

    private func words(_ text: String, _ em: CGFloat, bold: Bool, italic: Bool) -> MathBox {
        guard !text.isEmpty else { return MathBox() }
        let string = NSAttributedString(string: text, attributes: TextLook.attributes(size: em, color: color, bold: bold, italic: italic))
        let line = CTLineCreateWithAttributedString(string)
        var (ascent, descent): (CGFloat, CGFloat) = (0, 0)
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        return MathBox(
            width: CGFloat(width), ascent: ink.isNull ? ascent : ink.maxY, descent: ink.isNull ? descent : max(0, -ink.minY),
            marks: [.text(line, .zero)]
        )
    }

    private func centered(_ part: MathBox, _ em: CGFloat) -> MathBox {
        var result = MathBox()
        result.add(part, x: 0, y: Self.axis * em - (part.ascent - part.descent) / 2)
        result.width = part.width
        result.lean = part.lean
        // The zero point can be outside the ink of a small sign.
        return result
    }

    private func big(_ sign: String, _ style: Style) -> MathBox {
        let em = points(style)
        let font = TypeFonts.math(em)
        guard var glyph = find(sign, font) else { return words(sign, em, bold: false, italic: false) }
        if style == .display, let sizes = TypeFonts.table.tall[glyph]?.sizes {
            glyph = sizes.first { $0.advance >= 1300 }?.glyph ?? sizes.last?.glyph ?? glyph
        }
        return centered(single(glyph, font), em)
    }

    /// A bracket that is at least as tall as `height`, around the axis of the formula.
    private func tall(_ sign: String, _ em: CGFloat, height: CGFloat) -> MathBox {
        guard !sign.isEmpty else { return MathBox(width: em * 0.12) }
        let font = TypeFonts.math(em)
        guard let glyph = find(sign, font) else { return words(sign, em, bold: false, italic: false) }
        guard let growth = TypeFonts.table.tall[glyph] else { return centered(single(glyph, font), em) }
        let needed = Int(height / em * 1000)
        if let fit = growth.sizes.first(where: { $0.advance >= needed }) { return centered(single(fit.glyph, font), em) }
        if !growth.parts.isEmpty { return centered(assembly(growth.parts, needed, font, em, upright: true), em) }
        return centered(single(growth.sizes.last?.glyph ?? glyph, font), em)
    }

    /// Puts parts together until the sign has the necessary length.
    private func assembly(_ parts: [TypeFonts.Growth.Part], _ needed: Int, _ font: CTFont, _ em: CGFloat, upright: Bool) -> MathBox {
        let overlap = 20
        var all: [TypeFonts.Growth.Part] = []
        for repeats in 1...60 {
            all = parts.flatMap { part in Array(repeating: part, count: part.repeats ? repeats : 1) }
            let length = all.reduce(0) { $0 + $1.advance } - overlap * (all.count - 1)
            if length >= needed || !parts.contains(where: \.repeats) { break }
        }
        // More overlap makes the length exact, but only as much as the parts permit.
        let length = all.reduce(0) { $0 + $1.advance } - overlap * (all.count - 1)
        let extra = all.count > 1 ? max(0, length - needed) / (all.count - 1) : 0
        var result = MathBox()
        var place = 0
        for (i, part) in all.enumerated() {
            let offset = CGFloat(place) / 1000 * em
            let one = single(part.glyph, font)
            if upright {
                result.add(one, x: 0, y: offset + one.descent)
            } else {
                result.add(one, x: offset)
                result.width = offset + CGFloat(part.advance) / 1000 * em
            }
            if i + 1 < all.count {
                let most = min(part.end, all[i + 1].start)
                place += part.advance - min(max(overlap, most), overlap + extra)
            }
        }
        return result
    }

    private func wide(_ sign: String, _ em: CGFloat, width: CGFloat) -> MathBox {
        let font = TypeFonts.math(em)
        guard let glyph = find(sign, font) else { return MathBox() }
        guard let growth = TypeFonts.table.wide[glyph] else { return single(glyph, font) }
        let needed = Int(width / em * 1000)
        // A small accent must not be wider than its letter, but a brace must cover all.
        if growth.parts.isEmpty || needed <= (growth.sizes.last?.advance ?? 0) {
            let fit = growth.parts.isEmpty ? growth.sizes.last { $0.advance <= needed } : growth.sizes.first { $0.advance >= needed }
            return single(fit?.glyph ?? glyph, font)
        }
        return assembly(growth.parts, needed, font, em, upright: false)
    }

    private func arrow(right: Bool, _ width: CGFloat, _ em: CGFloat) -> MathBox {
        let y = Self.axis * em
        let (tip, tail) = right ? (width, CGFloat(0)) : (0, width)
        let back = right ? tip - em * 0.22 : tip + em * 0.22
        let thick = max(0.7, em * 0.045)
        return MathBox(width: width, ascent: y + em * 0.16, descent: 0, marks: [
            .line(CGPoint(x: tail, y: y), CGPoint(x: tip, y: y), thick),
            .line(CGPoint(x: back, y: y + em * 0.14), CGPoint(x: tip, y: y), thick),
            .line(CGPoint(x: back, y: y - em * 0.14), CGPoint(x: tip, y: y), thick)
        ])
    }

    // MARK: Rows

    private func kind(_ node: MathNode) -> MathNode.Kind {
        switch node {
        case .symbol(_, let kind), .bracket(_, _, let kind): return kind
        case .big, .name: return .op
        case .fraction, .fence: return .inner
        case .scripts(let base, _, _), .stack(let base, _, _), .accent(_, let base):
            if case .row = base { return .ord }
            return kind(base)
        default: return .ord
        }
    }

    /// The space between two symbols, in 1/18 em. In small letters only names and signs have space.
    private func space(_ a: MathNode.Kind, _ b: MathNode.Kind, _ style: Style) -> CGFloat {
        let small = style.rawValue >= Style.script.rawValue
        if b == .close || a == .open { return 0 }
        switch (a, b) {
        case (.op, .ord), (.op, .op), (.ord, .op), (.close, .op): return 3
        case (.inner, .op): return 3
        case (.op, .inner), (.ord, .inner), (.close, .inner): return small ? 0 : 3
        case (.inner, .ord), (.inner, .open), (.inner, .inner), (.inner, .punct): return small ? 0 : 3
        case (.punct, _): return small ? 0 : 3
        case (.bin, _), (_, .bin): return small ? 0 : 4
        case (.rel, .rel): return 0
        case (.rel, _), (_, .rel): return small ? 0 : 5
        default: return 0
        }
    }

    /// One box, or more boxes if a line can end between them.
    private func row(_ nodes: [MathNode], _ style: Style, breaks: Bool) -> [MathBox] {
        var kinds = nodes.map(kind)
        // An operator with nothing before it is a sign, such as -1.
        for i in kinds.indices where kinds[i] == .bin {
            let before = nodes[..<i].lastIndex { if case .space = $0 { return false } else { return true } }
            if before == nil || [.bin, .rel, .open, .punct, .op].contains(kinds[before ?? 0]) { kinds[i] = .ord }
            if i == kinds.count - 1 { kinds[i] = .ord }
        }
        var result: [MathBox] = []
        var line = MathBox()
        var last: MathNode.Kind?
        for (i, node) in nodes.enumerated() {
            if case .space(let width) = node {
                line.width += width * points(style)
                // A wide space divides two formulas.
                if breaks, width >= 1, i + 1 < nodes.count {
                    result.append(line)
                    line = MathBox()
                    last = nil
                }
                continue
            }
            if let last { line.width += space(last, kinds[i], style) / 18 * points(style) }
            let part = box(node, style)
            let x = line.width
            line.add(part, x: x)
            line.width = x + part.width
            line.lean = part.lean
            last = kinds[i]
            if breaks, i + 1 < nodes.count, kinds[i] == .rel || kinds[i] == .bin {
                line.width += space(kinds[i], .ord, style) / 18 * points(style)
                result.append(line)
                line = MathBox()
                last = nil
            }
        }
        result.append(line)
        return result
    }

    private func isEmpty(_ node: MathNode) -> Bool { node == .row([]) }

    // MARK: Parts

    private func scripts(_ base: MathNode, _ sup: MathNode?, _ sub: MathNode?, _ style: Style) -> MathBox {
        let em = points(style)
        var core = box(base, style)
        let (top, bottom) = (sup.map { box($0, style.smaller) }, sub.map { box($0, style.smaller) })
        var signs = false
        switch base {
        case .big(_, limits: true), .name(_, limits: true):
            if style == .display { return stacked(core, top, bottom, em) }
        case .big: signs = true
        default: break
        }
        // An empty base, such as in {}^2, still has a line to stand on.
        if isEmpty(base) { core.ascent = em * 0.45 }
        // A large base pulls its powers and indexes to its corners.
        let large = core.ascent > em * 0.8 || signs
        var up = max(em * 0.38, large ? core.ascent - em * 0.28 : 0)
        var down = max(em * 0.2, large || core.descent > em * 0.3 ? core.descent + em * 0.08 : 0)
        if let top { up = max(up, top.descent + em * 0.11) }
        if let bottom { down = max(down, bottom.ascent - em * 0.36) }
        if let top, let bottom {
            let gap = (up - top.descent) - (bottom.ascent - down)
            if gap < em * 0.16 { down += em * 0.16 - gap }
        }
        var result = core
        let end = core.width
        // The top of an integral leans over, and its lower limit goes back below it.
        if let top { result.add(top, x: end + (signs ? 0 : core.lean) + em * 0.03, y: up) }
        if let bottom { result.add(bottom, x: end - (signs ? core.lean : 0) + em * 0.02, y: -down) }
        result.width += em * 0.05
        result.lean = 0
        return result
    }

    /// Something above and below, in the center.
    private func stacked(_ core: MathBox, _ top: MathBox?, _ bottom: MathBox?, _ em: CGFloat) -> MathBox {
        let width = max(core.width, top?.width ?? 0, bottom?.width ?? 0)
        var result = MathBox()
        result.add(core, x: (width - core.width) / 2)
        let lean: CGFloat = core.lean / 2
        let space: CGFloat = em * 0.16
        if let top {
            let x: CGFloat = (width - top.width) / 2 + lean
            let y: CGFloat = core.ascent + space + top.descent
            result.add(top, x: x, y: y)
        }
        if let bottom {
            let x: CGFloat = (width - bottom.width) / 2 - lean
            let y: CGFloat = core.descent + space + bottom.ascent
            result.add(bottom, x: x, y: -y)
        }
        result.width = width
        return result
    }

    private func fraction(_ top: MathNode, _ bottom: MathNode, _ line: Bool, _ style: Style) -> MathBox {
        let em = points(style)
        let (over, under) = (box(top, style.part), box(bottom, style.part))
        let wide = style == .display
        let thick = max(0.7, em * Self.rule)
        let axis = Self.axis * em
        let gap = em * (wide ? 0.14 : 0.07)
        let up = max(em * (wide ? 0.677 : 0.394), axis + thick / 2 + gap + over.descent)
        let down = max(em * (wide ? 0.686 : 0.345), under.ascent + gap + thick / 2 - axis)
        let side = em * 0.1
        let width = max(over.width, under.width)
        var result = MathBox()
        result.add(over, x: side + (width - over.width) / 2, y: up)
        result.add(under, x: side + (width - under.width) / 2, y: -down)
        if line { result.marks.append(.rule(CGRect(x: side / 2, y: axis - thick / 2, width: width + side, height: thick))) }
        result.width = width + 2 * side
        return result
    }

    private func root(_ inside: MathNode, _ degree: MathNode?, _ style: Style) -> MathBox {
        let em = points(style)
        let part = box(inside, style)
        let thick = max(0.7, em * Self.rule)
        let gap = em * (style == .display ? 0.14 : 0.08)
        // A letter with no tail, such as x, has the same line as one with a tail.
        let ascent = max(part.ascent, em * 0.45)
        let sign = tall("√", em, height: ascent + part.descent + gap + thick)
        let extra = max(0, sign.height - (ascent + part.descent + gap + thick))
        let top = ascent + gap + thick + extra / 2
        var result = MathBox()
        var start: CGFloat = 0
        if let degree {
            let small = box(degree, .tiny)
            start = max(0, small.width - em * 0.32)
            result.add(small, x: 0, y: top - sign.height * 0.45)
        }
        result.add(sign, x: start, y: top - sign.ascent)
        let left = start + sign.width
        result.add(part, x: left + em * 0.04)
        result.marks.append(.rule(CGRect(x: left - 0.4, y: top - thick, width: part.width + em * 0.1 + 0.4, height: thick)))
        result.width = left + part.width + em * 0.14
        result.ascent = max(result.ascent, top + em * 0.04)
        return result
    }

    private func fence(_ left: String, _ right: String, _ inside: MathNode, _ style: Style) -> MathBox {
        let em = points(style)
        let part = box(inside, style)
        let axis = Self.axis * em
        let half = max(part.ascent - axis, part.descent + axis)
        // The brackets can be a little shorter than what is in them.
        let height = max(em, 2 * half * 0.94)
        let (a, b) = (tall(left, em, height: height), tall(right, em, height: height))
        var result = MathBox()
        result.add(a, x: 0)
        result.add(part, x: a.width)
        result.add(b, x: a.width + part.width)
        result.width = a.width + part.width + b.width
        return result
    }

    private func grid(_ rows: [[MathNode]], _ align: [MathNode.Align], _ tight: Bool, _ style: Style) -> MathBox {
        let em = points(style)
        // The lines of a calculation have full fractions, and the cells of a matrix have small ones.
        let lines = align.count == 2 && tight
        let inner: Style = lines ? style : style == .display ? .text : style
        let cells = rows.map { $0.map { box($0, inner) } }
        let columns = cells.map(\.count).max() ?? 0
        guard columns > 0 else { return MathBox() }
        let widths = (0..<columns).map { c in cells.compactMap { c < $0.count ? $0[c].width : nil }.max() ?? 0 }
        func gap(before c: Int) -> CGFloat {
            if c == 0 { return 0 }
            if lines { return c % 2 == 1 ? em * 0.24 : em * 1.6 }
            return em * (tight ? 0.6 : 0.95)
        }
        var result = MathBox()
        var y: CGFloat = 0
        var lowest: CGFloat = 0
        for (r, row) in cells.enumerated() {
            let ascent = max(row.map(\.ascent).max() ?? 0, em * 0.7)
            let descent = max(row.map(\.descent).max() ?? 0, em * 0.25)
            if r > 0 { y -= lowest + ascent + em * (lines ? 0.4 : 0.28) }
            var x: CGFloat = 0
            for (c, cell) in row.enumerated() {
                x += gap(before: c)
                let free = widths[c] - cell.width
                let place: CGFloat = switch align[c % align.count] {
                case .left: 0
                case .center: free / 2
                case .right: free
                }
                result.add(cell, x: x + place, y: y)
                x += widths[c]
            }
            result.ascent = max(result.ascent, r == 0 ? ascent : 0)
            result.descent = max(result.descent, descent - y)
            lowest = descent
        }
        result.width = widths.reduce(0, +) + (0..<columns).reduce(0) { $0 + gap(before: $1) }
        let part = result
        var moved = centered(part, em)
        // Between brackets, a table has a small space at each side.
        moved.width = part.width
        return moved
    }

    private func accent(_ sign: String, _ inside: MathNode, _ style: Style) -> MathBox {
        let em = points(style)
        let part = box(inside, style)
        let font = TypeFonts.math(em)
        var center = part.width / 2 + part.lean / 2
        if case .symbol = inside, case .glyph(let glyph, _, _)? = part.marks.first, let place = TypeFonts.table.accent[glyph] {
            center = CGFloat(place) / 1000 * em
        }
        // A long arrow or a bar covers all letters.
        let several = part.width > em * 0.9
        if several, sign == "\u{20D7}" {
            var result = part
            let line = arrow(right: true, part.width, em)
            result.add(line, x: 0, y: part.ascent - em * 0.05)
            result.width = part.width
            return result
        }
        let mark = several ? wide(sign, em, width: part.width) : find(sign, font).map { single($0, font) } ?? MathBox()
        guard case .glyph(var glyph, let markFont, _)? = mark.marks.first else { return part }
        var bounds = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(markFont, .horizontal, &glyph, &bounds, 1)
        var result = part
        // The accents of the font are made for a letter as high as x.
        let up = max(0, part.ascent - em * 0.45)
        result.marks.append(.glyph(glyph, markFont, CGPoint(x: center - bounds.midX, y: up)))
        result.ascent = max(part.ascent, up + bounds.maxY)
        return result
    }

    private func brace(_ inside: MathNode, _ above: Bool, _ style: Style) -> MathBox {
        let em = points(style)
        var result = box(inside, style)
        let width = result.width
        let mark = wide(above ? "⏞" : "⏟", em, width: width)
        let x = (width - mark.width) / 2
        // The braces of the font stand above or below the base line. Put their ink next to the formula.
        if above {
            result.add(mark, x: x, y: result.ascent + em * 0.1 + mark.descent)
        } else {
            result.add(mark, x: x, y: -result.descent - em * 0.1 - mark.ascent)
        }
        result.width = max(width, x + mark.width)
        return result
    }
}

/// The look of words. The text font has only one weight, so bold has a thin outline and italic leans.
enum TextLook {
    static func attributes(
        size: CGFloat, color: CGColor, bold: Bool = false, italic: Bool = false, code: Bool = false
    ) -> [NSAttributedString.Key: Any] {
        var font = code ? TypeFonts.code(size * 0.84) : TypeFonts.serif(size)
        if italic {
            var lean = CGAffineTransform(a: 1, b: 0, c: 0.21, d: 1, tx: 0, ty: 0)
            font = CTFontCreateCopyWithAttributes(font, CTFontGetSize(font), &lean, nil)
        }
        var look: [NSAttributedString.Key: Any] = [key(kCTFontAttributeName): font, key(kCTForegroundColorAttributeName): color]
        if bold {
            // A negative width fills the letters and also draws their outline.
            look[key(kCTStrokeWidthAttributeName)] = -3.2
            look[key(kCTStrokeColorAttributeName)] = color
        }
        return look
    }

    static func key(_ name: CFString) -> NSAttributedString.Key { NSAttributedString.Key(name as String) }
}
