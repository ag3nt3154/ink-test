import CoreText
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A small drawing of the advisor. It is a safe part of SVG: only shapes and words, no links, no
/// scripts, no files.
struct Sketch {
    struct Look {
        var stroke: CGColor?
        var fill: CGColor? = CGColor(gray: 0, alpha: 1)
        var width: CGFloat = 1
        var dash: [CGFloat] = []
        var opacity: CGFloat = 1
        var font: CGFloat = 13
        var anchor = "start"
        var bold = false
        var italic = false
        var startArrow = false
        var endArrow = false
        var move = CGAffineTransform.identity
    }

    enum Item {
        case path(CGPath, Look, ends: [(CGPoint, CGPoint)])
        case text(String, CGPoint, Look)
    }

    private(set) var frame = CGRect.zero
    private(set) var items: [Item] = []

    var size: CGSize { frame.size }

    /// Nil if the text is not a drawing.
    init?(_ source: String) {
        guard source.count < 200_000 else { return nil }
        let reader = Reader()
        let parser = XMLParser(data: Data(source.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        // After a mistake in the text, the shapes before the mistake are still useful.
        parser.parse()
        guard !reader.items.isEmpty else { return nil }
        items = reader.items
        frame = reader.frame ?? items.reduce(CGRect.null) { all, item in
            switch item {
            case .path(let path, let look, _): all.union(path.boundingBoxOfPath.applying(look.move))
            case .text(let text, let p, let look): all.union(CGRect(x: p.x, y: p.y - look.font, width: CGFloat(text.count) * look.font * 0.5, height: look.font))
            }
        }.insetBy(dx: -8, dy: -8)
        guard frame.width.isFinite, frame.height.isFinite, frame.width > 1, frame.height > 1 else { return nil }
    }

    /// Draws with y down. The zero point is the top left corner of the sketch.
    func draw(in context: CGContext, scale: CGFloat) {
        context.saveGState()
        defer { context.restoreGState() }
        context.scaleBy(x: scale, y: scale)
        context.clip(to: CGRect(origin: .zero, size: size).insetBy(dx: -2, dy: -2))
        context.translateBy(x: -frame.minX, y: -frame.minY)
        for item in items {
            context.saveGState()
            switch item {
            case .path(let path, let look, let ends):
                context.concatenate(look.move)
                context.setAlpha(look.opacity)
                if let fill = look.fill {
                    context.setFillColor(fill)
                    context.addPath(path)
                    context.fillPath()
                }
                if let stroke = look.stroke, look.width > 0 {
                    context.setStrokeColor(stroke)
                    context.setLineWidth(look.width)
                    context.setLineCap(look.dash.isEmpty ? .round : .butt)
                    context.setLineJoin(.round)
                    context.setLineDash(phase: 0, lengths: look.dash)
                    context.addPath(path)
                    context.strokePath()
                    context.setLineDash(phase: 0, lengths: [])
                    context.setFillColor(stroke)
                    for (tip, from) in ends { Self.arrow(to: tip, from: from, width: look.width, in: context) }
                }
            case .text(let text, let point, let look):
                context.concatenate(look.move)
                context.setAlpha(look.opacity)
                let color = look.fill ?? look.stroke ?? CGColor(gray: 0, alpha: 1)
                let line = CTLineCreateWithAttributedString(NSAttributedString(
                    string: text, attributes: TextLook.attributes(size: look.font * 1.08, color: color, bold: look.bold, italic: look.italic)
                ))
                let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                let back = look.anchor == "middle" ? width / 2 : look.anchor == "end" ? width : 0
                context.translateBy(x: point.x - back, y: point.y)
                context.scaleBy(x: 1, y: -1)
                context.textMatrix = .identity
                context.textPosition = .zero
                CTLineDraw(line, context)
            }
            context.restoreGState()
        }
    }

    private static func arrow(to tip: CGPoint, from: CGPoint, width: CGFloat, in context: CGContext) {
        let length = hypot(tip.x - from.x, tip.y - from.y)
        guard length > 0 else { return }
        let (x, y) = ((tip.x - from.x) / length, (tip.y - from.y) / length)
        let long = 5 + 2.2 * width
        let half = long * 0.42
        let back = CGPoint(x: tip.x - x * long, y: tip.y - y * long)
        context.move(to: CGPoint(x: tip.x + x * width * 0.5, y: tip.y + y * width * 0.5))
        context.addLine(to: CGPoint(x: back.x - y * half, y: back.y + x * half))
        context.addLine(to: CGPoint(x: back.x + y * half, y: back.y - x * half))
        context.closePath()
        context.fillPath()
    }

    // MARK: Read

    private final class Reader: NSObject, XMLParserDelegate {
        var items: [Item] = []
        var frame: CGRect?
        private var looks = [Look()]
        private var text: (String, CGPoint, Look)?
        private static let most = 3000

        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]
        ) {
            let look = read(a, looks[looks.count - 1])
            looks.append(look)
            guard items.count < Self.most else { return parser.abortParsing() }
            func n(_ key: String) -> CGFloat { a[key].flatMap(Self.number) ?? 0 }
            func add(_ path: CGPath, _ ends: [(CGPoint, CGPoint)] = []) {
                let box = path.boundingBoxOfPath
                guard !path.isEmpty, box.minX.isFinite, box.maxX.isFinite, box.minY.isFinite, box.maxY.isFinite else { return }
                items.append(.path(path, look, ends: ends))
            }
            /// The ends of a line that have an arrow head.
            func heads(_ points: [CGPoint]) -> [(CGPoint, CGPoint)] {
                guard points.count > 1 else { return [] }
                var result: [(CGPoint, CGPoint)] = []
                if look.endArrow, let from = points.dropLast().last(where: { $0 != points[points.count - 1] }) { result.append((points[points.count - 1], from)) }
                if look.startArrow, let from = points.dropFirst().first(where: { $0 != points[0] }) { result.append((points[0], from)) }
                return result
            }
            switch name.lowercased() {
            case "svg":
                let box = Self.numbers(a["viewBox"] ?? "")
                if box.count == 4, box[2] > 0, box[3] > 0 {
                    frame = CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
                } else if n("width") > 0, n("height") > 0 {
                    frame = CGRect(x: 0, y: 0, width: n("width"), height: n("height"))
                }
            case "line":
                let points = [CGPoint(x: n("x1"), y: n("y1")), CGPoint(x: n("x2"), y: n("y2"))]
                let path = CGMutablePath()
                path.addLines(between: points)
                add(path, heads(points))
            case "polyline", "polygon":
                let all = Self.numbers(a["points"] ?? "")
                let points = stride(from: 0, to: all.count - 1, by: 2).map { CGPoint(x: all[$0], y: all[$0 + 1]) }
                guard points.count > 1 else { return }
                let path = CGMutablePath()
                path.addLines(between: points)
                if name == "polygon" { path.closeSubpath() }
                add(path, name == "polygon" ? [] : heads(points))
            case "rect":
                let rect = CGRect(x: n("x"), y: n("y"), width: max(0, n("width")), height: max(0, n("height")))
                let radius = min(max(n("rx"), n("ry")), rect.width / 2, rect.height / 2)
                add(radius > 0 ? CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil) : CGPath(rect: rect, transform: nil))
            case "circle", "ellipse":
                let (rx, ry) = name == "circle" ? (n("r"), n("r")) : (n("rx"), n("ry"))
                add(CGPath(ellipseIn: CGRect(x: n("cx") - rx, y: n("cy") - ry, width: 2 * rx, height: 2 * ry), transform: nil))
            case "path":
                let (path, ends) = SVGPath.read(a["d"] ?? "")
                var arrows: [(CGPoint, CGPoint)] = []
                if look.endArrow, let end = ends.end { arrows.append(end) }
                if look.startArrow, let start = ends.start { arrows.append(start) }
                add(path, arrows)
            case "text":
                text = ("", CGPoint(x: n("x") + n("dx"), y: n("y") + n("dy") + (a["dominant-baseline"] == "middle" ? look.font * 0.33 : 0)), look)
            case "tspan":
                // A new line of the same text.
                if let old = text, a["x"] != nil || a["dy"] != nil {
                    if !old.0.trimmingCharacters(in: .whitespaces).isEmpty { finishText() }
                    text = ("", CGPoint(x: a["x"] == nil ? old.1.x : n("x"), y: a["y"] == nil ? old.1.y + n("dy") : n("y")), look)
                }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text?.0 += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if looks.count > 1 { looks.removeLast() }
            if name.lowercased() == "text" {
                finishText()
                text = nil
            }
        }

        private func finishText() {
            guard let (string, point, look) = text else { return }
            let words = string.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !words.isEmpty, words.count < 500, point.x.isFinite, point.y.isFinite { items.append(.text(words, point, look)) }
        }

        private func read(_ a: [String: String], _ old: Look) -> Look {
            var a = a
            // Some drawings put all in one "style".
            for part in (a["style"] ?? "").split(separator: ";") {
                let pair = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if pair.count == 2 { a[pair[0]] = pair[1] }
            }
            var look = old
            if let value = a["stroke"] { look.stroke = SketchColor.read(value) }
            if let value = a["fill"] { look.fill = SketchColor.read(value) }
            if let value = a["stroke-width"].flatMap(Self.number) { look.width = min(max(0, value), 40) }
            if let value = a["stroke-dasharray"] { look.dash = Self.numbers(value).filter { $0 >= 0 }.map { max(0.1, $0) } }
            if let value = a["opacity"].flatMap(Self.number) { look.opacity = min(max(0, value * old.opacity), 1) }
            if let value = a["fill-opacity"].flatMap(Self.number) { look.fill = look.fill?.copy(alpha: min(max(0, value), 1)) }
            if let value = a["stroke-opacity"].flatMap(Self.number) { look.stroke = look.stroke?.copy(alpha: min(max(0, value), 1)) }
            if let value = a["font-size"].flatMap(Self.number) { look.font = min(max(4, value), 80) }
            if let value = a["text-anchor"] { look.anchor = value }
            if let value = a["font-weight"] { look.bold = value == "bold" || (Int(value) ?? 0) >= 600 }
            if let value = a["font-style"] { look.italic = value == "italic" }
            look.endArrow = a["marker-end"].map { $0 != "none" } ?? old.endArrow
            look.startArrow = a["marker-start"].map { $0 != "none" } ?? old.startArrow
            if let value = a["transform"] { look.move = Self.transform(value).concatenating(old.move) }
            return look
        }

        static func number(_ text: String) -> CGFloat? {
            let text = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "px", with: "")
            return Double(text).flatMap { $0.isFinite && abs($0) < 1e6 ? CGFloat($0) : nil }
        }

        static func numbers(_ text: String) -> [CGFloat] {
            var scanner = SVGPath.Scan(text)
            var result: [CGFloat] = []
            while let number = scanner.number(), result.count < 20_000 { result.append(number) }
            return result
        }

        static func transform(_ text: String) -> CGAffineTransform {
            var result = CGAffineTransform.identity
            for part in text.components(separatedBy: ")") {
                let pair = part.components(separatedBy: "(")
                guard pair.count == 2 else { continue }
                let v = numbers(pair[1])
                let step: CGAffineTransform
                switch (pair[0].trimmingCharacters(in: CharacterSet(charactersIn: " ,\n\t")), v.count) {
                case ("translate", 1...): step = .init(translationX: v[0], y: v.count > 1 ? v[1] : 0)
                case ("scale", 1...): step = .init(scaleX: v[0], y: v.count > 1 ? v[1] : v[0])
                case ("rotate", 1...):
                    let turn = CGAffineTransform(rotationAngle: v[0] * .pi / 180)
                    step = v.count < 3 ? turn : CGAffineTransform(translationX: -v[1], y: -v[2]).concatenating(turn).concatenating(.init(translationX: v[1], y: v[2]))
                case ("matrix", 6): step = .init(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
                default: continue
                }
                result = step.concatenating(result)
            }
            return result
        }
    }
}

enum SketchColor {
    private static let names: [String: UInt32] = [
        "black": 0, "white": 0xFFFFFF, "red": 0xD62728, "blue": 0x1F5FBF, "green": 0x2A8A3C, "orange": 0xE07B00, "purple": 0x7B3FA0, "gray": 0x808080,
        "grey": 0x808080, "lightgray": 0xD3D3D3, "lightgrey": 0xD3D3D3, "darkgray": 0x666666, "silver": 0xC0C0C0, "brown": 0x8B5A2B, "teal": 0x008080, "navy": 0x000080,
        "yellow": 0xF2C500, "gold": 0xD4A000, "pink": 0xF4A6B8, "crimson": 0xDC143C, "steelblue": 0x4682B4, "lightblue": 0xADD8E6,
        "lightgreen": 0x90EE90, "lightyellow": 0xFFFFE0, "darkblue": 0x00008B, "darkgreen": 0x006400, "darkred": 0x8B0000, "cyan": 0x00A5B5, "magenta": 0xC2338F,
        "tomato": 0xFF6347, "indigo": 0x4B0082, "currentcolor": 0
    ]

    /// Nil is no color.
    static func read(_ text: String) -> CGColor? {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        if text == "none" || text == "transparent" { return nil }
        if text.hasPrefix("rgb") {
            let v = text.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init)
            guard v.count >= 3 else { return color(0) }
            return CGColor(srgbRed: v[0] / 255, green: v[1] / 255, blue: v[2] / 255, alpha: v.count > 3 ? min(1, v[3]) : 1)
        }
        guard text.hasPrefix("#") else { return color(names[text] ?? 0) }
        var hex = String(text.dropFirst())
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        return color(UInt32(hex.prefix(6), radix: 16) ?? 0)
    }

    static func color(_ value: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }
}

/// The "d" of an SVG path.
enum SVGPath {
    struct Scan {
        private let c: [Character]
        private var i = 0

        init(_ text: String) { c = Array(text) }

        private mutating func skip() { while i < c.count, c[i].isWhitespace || c[i] == "," { i += 1 } }

        mutating func letter() -> Character? {
            skip()
            guard i < c.count, c[i].isASCII, c[i].isLetter else { return nil }
            i += 1
            return c[i - 1]
        }

        mutating func number() -> CGFloat? {
            skip()
            var j = i
            var (point, digits) = (false, false)
            if j < c.count, c[j] == "-" || c[j] == "+" { j += 1 }
            while j < c.count {
                if c[j].isASCII, c[j].isNumber { digits = true } else if c[j] == ".", !point { point = true } else { break }
                j += 1
            }
            guard digits else { return nil }
            if j + 1 < c.count, c[j] == "e" || c[j] == "E", c[j + 1].isNumber || c[j + 1] == "-" {
                j += 2
                while j < c.count, c[j].isNumber { j += 1 }
            }
            guard let value = Double(String(c[i..<j])), value.isFinite, abs(value) < 1e6 else { return nil }
            i = j
            return CGFloat(value)
        }

        /// In an arc, the flags can stand with no space between them.
        mutating func flag() -> Bool? {
            skip()
            guard i < c.count, c[i] == "0" || c[i] == "1" else { return nil }
            i += 1
            return c[i - 1] == "1"
        }

        var done: Bool { mutating get { skip(); return i >= c.count } }
    }

    typealias Ends = (start: (CGPoint, CGPoint)?, end: (CGPoint, CGPoint)?)

    /// The path, and the direction at its two ends for the arrow heads.
    static func read(_ text: String) -> (CGPath, Ends) {
        let path = CGMutablePath()
        var scan = Scan(text)
        var (now, start) = (CGPoint.zero, CGPoint.zero)
        var control: CGPoint?
        var ends: Ends = (nil, nil)
        var command: Character = "M"
        var steps = 0

        func went(from: CGPoint, near first: CGPoint, near last: CGPoint, to: CGPoint) {
            if ends.start == nil { ends.start = (from, first == from ? to : first) }
            ends.end = (to, last == to ? from : last)
        }

        while !scan.done, steps < 20_000 {
            steps += 1
            if let letter = scan.letter() { command = letter } else if command == "M" { command = "L" } else if command == "m" { command = "l" }
            let relative = command.isLowercase
            let from = now
            func point() -> CGPoint? {
                guard let x = scan.number(), let y = scan.number() else { return nil }
                return relative ? CGPoint(x: from.x + x, y: from.y + y) : CGPoint(x: x, y: y)
            }
            let kind = Character(command.uppercased())
            // A path that does not start with a move starts at zero.
            if path.isEmpty, kind != "M" { path.move(to: now) }
            switch kind {
            case "M":
                guard let p = point() else { return (path, ends) }
                path.move(to: p)
                (now, start) = (p, p)
            case "L", "H", "V":
                var p = from
                if kind == "L" {
                    guard let to = point() else { return (path, ends) }
                    p = to
                } else {
                    guard let value = scan.number() else { return (path, ends) }
                    if kind == "H" { p.x = relative ? from.x + value : value } else { p.y = relative ? from.y + value : value }
                }
                path.addLine(to: p)
                went(from: from, near: p, near: from, to: p)
                now = p
            case "C", "S":
                var first = from
                if kind == "C" {
                    guard let p = point() else { return (path, ends) }
                    first = p
                } else if let control { first = CGPoint(x: 2 * from.x - control.x, y: 2 * from.y - control.y) }
                guard let second = point(), let p = point() else { return (path, ends) }
                path.addCurve(to: p, control1: first, control2: second)
                went(from: from, near: first, near: second, to: p)
                (now, control) = (p, second)
                continue
            case "Q", "T":
                var middle = from
                if kind == "Q" {
                    guard let p = point() else { return (path, ends) }
                    middle = p
                } else if let control { middle = CGPoint(x: 2 * from.x - control.x, y: 2 * from.y - control.y) }
                guard let p = point() else { return (path, ends) }
                path.addQuadCurve(to: p, control: middle)
                went(from: from, near: middle, near: middle, to: p)
                (now, control) = (p, middle)
                continue
            case "A":
                guard let rx = scan.number(), let ry = scan.number(), let turn = scan.number(),
                      let large = scan.flag(), let sweep = scan.flag(), let p = point() else { return (path, ends) }
                let points = arc(from: from, to: p, rx: abs(rx), ry: abs(ry), turn: turn * .pi / 180, large: large, sweep: sweep)
                for q in points { path.addLine(to: q) }
                if let first = points.first { went(from: from, near: first, near: points.dropLast().last ?? from, to: p) }
                now = p
            case "Z":
                path.closeSubpath()
                now = start
            default: return (path, ends)
            }
            control = nil
        }
        return (path, ends)
    }

    /// An arc as many short lines. The formulas are from the SVG standard.
    private static func arc(from a: CGPoint, to b: CGPoint, rx: CGFloat, ry: CGFloat, turn: CGFloat, large: Bool, sweep: Bool) -> [CGPoint] {
        guard rx > 0, ry > 0, a != b else { return [b] }
        let (c, s) = (cos(turn), sin(turn))
        let (dx, dy) = ((a.x - b.x) / 2, (a.y - b.y) / 2)
        // Small steps with types, because long formulas stop the compiler on the iPad.
        let x: CGFloat = c * dx + s * dy
        let y: CGFloat = c * dy - s * dx
        let (wide, high): (CGFloat, CGFloat) = (x / rx, y / ry)
        let grow: CGFloat = max(1, (wide * wide + high * high).squareRoot())
        let (rx, ry): (CGFloat, CGFloat) = (rx * grow, ry * grow)
        let (ry_x, rx_y): (CGFloat, CGFloat) = (ry * x, rx * y)
        let below: CGFloat = rx_y * rx_y + ry_x * ry_x
        let area: CGFloat = rx * ry
        let above: CGFloat = max(0, area * area - below)
        let root: CGFloat = below > 0 ? (above / below).squareRoot() : 0
        let factor: CGFloat = large == sweep ? -root : root
        let cx: CGFloat = factor * rx_y / ry
        let cy: CGFloat = -factor * ry_x / rx
        let (middleX, middleY): (CGFloat, CGFloat) = ((a.x + b.x) / 2, (a.y + b.y) / 2)
        let center = CGPoint(x: c * cx - s * cy + middleX, y: s * cx + c * cy + middleY)
        let first: CGFloat = atan2((y - cy) / ry, (x - cx) / rx)
        var angle: CGFloat = atan2((-y - cy) / ry, (-x - cx) / rx) - first
        if sweep, angle < 0 { angle += 2 * .pi }
        if !sweep, angle > 0 { angle -= 2 * .pi }
        let count = max(2, Int(abs(angle) * 12))
        return (1...count).map { i -> CGPoint in
            if i == count { return b }
            let t: CGFloat = first + angle * CGFloat(i) / CGFloat(count)
            let px: CGFloat = rx * cos(t)
            let py: CGFloat = ry * sin(t)
            return CGPoint(x: center.x + c * px - s * py, y: center.y + s * px + c * py)
        }
    }
}
