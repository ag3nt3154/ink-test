import CoreText
import UIKit

extension AINote {
    var frame: CGRect {
        if let printed {
            return CGRect(x: x, y: y, width: NoteStyle.width(of: self, printed), height: height(printed))
        }
        // A new font can make an old note larger, but it must stay on the page.
        let size = NoteStyle.size(of: self)
        let page = PageGeometry.rect
        return CGRect(
            x: min(x, max(0, page.maxX - size.width)), y: min(y, max(0, page.maxY - size.height)),
            width: size.width, height: size.height
        )
    }

    /// A closed answer shows only a dot.
    private func height(_ printed: Printed) -> CGFloat {
        CGFloat(printed.closed ? 1 : printed.rows) * Rows.height
    }

    /// All rows that a printed answer keeps, or the frame of a card.
    var block: CGRect {
        guard let printed else { return frame }
        return CGRect(x: x, y: y, width: printed.width, height: CGFloat(printed.rows) * Rows.height)
    }

    var isOpen: AINote {
        var copy = self
        copy.printed?.closed = false
        return copy
    }
}

/// One drawing method for the screen, the PDF and the picture for Claude.
enum NoteStyle {
    static let sizes = [14, 16, 18, 20]
    static let sizeKey = "note-size"

    /// The user can change the size of the letters.
    static var fontSize: Double {
        let saved = UserDefaults.standard.integer(forKey: sizeKey)
        return Double(sizes.contains(saved) ? saved : 16)
    }

    /// About the same number of letters in a line at each size.
    private static var maxTextWidth: Double { 17 * fontSize }
    private static let padding = UIEdgeInsets(top: 13, left: 25, bottom: 14, right: 16)
    static let cornerRadius = 12.0
    private static let text = UIColor(red: 0.13, green: 0.14, blue: 0.18, alpha: 1)
    private static let card = UIColor(red: 1, green: 0.992, blue: 0.973, alpha: 1)
    private static let border = UIColor(red: 0.90, green: 0.88, blue: 0.82, alpha: 1)
    private static let bar = UIColor(red: 0.29, green: 0.39, blue: 0.79, alpha: 1)

    /// The LaTeX font. Math symbols that it does not have come from its partner font.
    static var font: UIFont { font(fontSize) }

    private static func font(_ size: Double) -> UIFont {
        guard hasFonts, let serif = UIFont(name: "CMUSerif-Roman", size: size) else {
            // The serif font of Apple, "New York".
            let system = UIFont.systemFont(ofSize: size * 0.9).fontDescriptor
            return UIFont(descriptor: system.withDesign(.serif) ?? system, size: size * 0.9)
        }
        let math = UIFontDescriptor(name: "LatinModernMath-Regular", size: size)
        return UIFont(descriptor: serif.fontDescriptor.addingAttributes([.cascadeList: [math]]), size: size)
    }

    /// Loads the font files one time.
    private static let hasFonts: Bool = {
        // An app playground has no Bundle.module. Its files are in the main bundle or in one inside it.
        let inner = Bundle.main.urls(forResourcesWithExtension: "bundle", subdirectory: nil) ?? []
        let bundles = [Bundle.main] + inner.compactMap { Bundle(url: $0) }
        for name in ["cmunrm", "latinmodern-math"] {
            let urls = bundles.compactMap { $0.url(forResource: name, withExtension: "otf") }
            if let url = urls.first {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        return UIFont(name: "CMUSerif-Roman", size: 16) != nil
    }()

    /// The title is in the color of the bar, above the text.
    private static func styled(_ note: AINote) -> NSAttributedString {
        let result = NSMutableAttributedString()
        if let title = note.title, !title.isEmpty { result.append(styled(title + "\n", color: bar)) }
        result.append(styled(note.text, color: text))
        return result
    }

    private static func styled(
        _ string: String, color: UIColor, size: Double = NoteStyle.fontSize, print: Bool = false
    ) -> NSAttributedString {
        let font = Self.font(size)
        let lines = NSMutableParagraphStyle()
        lines.lineSpacing = 2
        let size = Double(font.pointSize)
        let small = font.withSize(size * 0.7)
        let math = UIFont(name: "LatinModernMath-Regular", size: size) ?? font
        let result = NSMutableAttributedString()
        for piece in MathText.pieces(of: string) {
            var look: [NSAttributedString.Key: Any] = [.foregroundColor: color, .paragraphStyle: lines]
            // Core Text draws the printed answers, and it has its own names for the color and the offset.
            if print { look[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = color.cgColor }
            let offset = print ? NSAttributedString.Key(kCTBaselineOffsetAttributeName as String) : .baselineOffset
            switch piece.style {
            case .normal: look[.font] = font
            case .math: look[.font] = math
            case .raised:
                look[.font] = small
                look[offset] = size * 0.36
            case .lowered:
                look[.font] = small
                look[offset] = -size * 0.15
            }
            result.append(NSAttributedString(string: piece.text, attributes: look))
        }
        return result
    }

    static func size(of note: AINote) -> CGSize {
        let bounds = styled(note).boundingRect(
            with: CGSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
        )
        return CGSize(
            width: max(40, bounds.width.rounded(.up)) + padding.left + padding.right,
            height: max(20, bounds.height.rounded(.up)) + padding.top + padding.bottom
        )
    }

    // MARK: Printed answers

    private static let printLeft = 14.0 // The space for the bar.
    private static let marker = UIColor(red: 1, green: 0.94, blue: 0.62, alpha: 1)

    /// The text as one line for each row of the page.
    static func rows(title: String?, text: String, size: Double, width: Double) -> [CTLine] {
        var result: [CTLine] = []
        func add(_ string: String, _ color: UIColor) {
            for paragraph in string.split(whereSeparator: \.isNewline) {
                let string = styled(String(paragraph), color: color, size: size, print: true)
                let setter = CTTypesetterCreateWithAttributedString(string)
                var start = 0
                while start < string.length {
                    let count = max(1, CTTypesetterSuggestLineBreak(setter, start, width - printLeft))
                    result.append(CTTypesetterCreateLine(setter, CFRange(location: start, length: count)))
                    start += count
                }
            }
        }
        if let title { add(title, bar) }
        add(text, Self.text)
        return result
    }

    private static func rows(of note: AINote, _ printed: AINote.Printed) -> ArraySlice<CTLine> {
        rows(title: note.title, text: note.text, size: printed.size, width: printed.width)
            .dropFirst(printed.from).prefix(printed.rows)
    }

    static func width(of note: AINote, _ printed: AINote.Printed) -> CGFloat {
        if printed.closed { return Rows.height }
        let widths = rows(of: note, printed).map { CTLineGetTypographicBounds($0, nil, nil, nil) }
        return min(printed.width, (widths.max() ?? 0) + printLeft + 6)
    }

    static func drawPrinted(_ note: AINote, _ printed: AINote.Printed, in rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        if printed.closed {
            drawDot(at: CGPoint(x: rect.minX + Rows.height / 2, y: rect.minY + Rows.height / 2))
            return
        }
        if printed.highlighted {
            marker.setFill()
            UIBezierPath(roundedRect: rect.insetBy(dx: 0, dy: 2), cornerRadius: 4).fill()
        }
        bar.setFill()
        let line = CGRect(x: rect.minX + 3, y: rect.minY + 5, width: 2.5, height: rect.height - 8)
        UIBezierPath(roundedRect: line, cornerRadius: 1.25).fill()
        // Core Text draws upward, and the page goes downward. Turn the axes and not only the
        // text matrix: the text matrix turns the letters, but not the offset of powers and indexes.
        for (i, row) in rows(of: note, printed).enumerated() {
            context.saveGState()
            context.translateBy(x: rect.minX + printLeft, y: rect.minY + (CGFloat(i) + 0.76) * Rows.height)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(row, context)
            context.restoreGState()
        }
    }

    /// The highest and the lowest place that the letters of a printed answer touch.
    static func inkForTest(_ text: String) -> (top: Double, bottom: Double)? {
        let note = AINote(text: text, x: 0, y: 0, printed: .init(rows: 1, size: 16, width: 200))
        let scale = 4.0
        let (width, height) = (Int(200 * scale), Int(Rows.height * scale))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // The same axes as a page: downward from the top left corner.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        UIGraphicsPushContext(context)
        drawPrinted(note, note.printed!, in: note.frame)
        UIGraphicsPopContext()
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // The bar at the left is not a letter.
        let left = Int((printLeft - 2) * scale)
        let dark = (0..<height).filter { y in (left..<width).contains { bytes[y * width + $0] < 128 } }
        guard let first = dark.first, let last = dark.last else { return nil }
        return (Double(first) / scale, Double(last) / scale)
    }

    static func drawDot(at center: CGPoint, open: Bool = false) {
        let circle = UIBezierPath(arcCenter: center, radius: 8, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
        (open ? card : bar).setFill()
        circle.fill()
        bar.setStroke()
        circle.lineWidth = 2
        circle.stroke()
    }

    static func draw(_ note: AINote, in rect: CGRect) {
        if let printed = note.printed { return drawPrinted(note, printed, in: rect) }
        let box = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: cornerRadius)
        card.setFill()
        box.fill()
        border.setStroke()
        box.stroke()
        let line = CGRect(x: rect.minX + 10, y: rect.minY + 13, width: 3, height: rect.height - 26)
        bar.setFill()
        UIBezierPath(roundedRect: line, cornerRadius: 1.5).fill()
        styled(note).draw(
            with: rect.inset(by: padding),
            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
        )
    }
}
