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
    static let sizes = [14, 15, 16, 17, 18, 20]
    static let sizeKey = "note-size"

    /// The user can change the size of the letters.
    static var fontSize: Double {
        let saved = UserDefaults.standard.integer(forKey: sizeKey)
        return Double(sizes.contains(saved) ? saved : 16)
    }

    private static let bar = UIColor(cgColor: Typeset.Ink.advisor)
    private static let marker = UIColor(red: 1, green: 0.94, blue: 0.62, alpha: 1)

    // MARK: Cards, from version 0.9 and older

    static let cornerRadius = 12.0
    private static let padding = UIEdgeInsets(top: 12, left: 24, bottom: 12, right: 16)
    private static let card = UIColor(red: 0.985, green: 0.995, blue: 0.99, alpha: 1)
    private static let border = UIColor(red: 0.80, green: 0.87, blue: 0.85, alpha: 1)

    private static func cardText(_ note: AINote) -> Typeset {
        let size = CGFloat(fontSize)
        return .note(title: note.title, text: note.text, look: .init(size: size, width: 19 * size, row: size * 1.4, gap: size * 0.3))
    }

    static func size(of note: AINote) -> CGSize {
        let text = cardText(note)
        return CGSize(
            width: max(40, text.width.rounded(.up)) + padding.left + padding.right,
            height: max(20, text.height.rounded(.up)) + padding.top + padding.bottom
        )
    }

    // MARK: Printed answers

    static let printLeft = 14.0 // The space for the bar.

    static func typeset(title: String?, text: String, size: Double, width: Double, live: Bool = false) -> Typeset {
        .note(title: title, text: text, look: .init(size: size, width: width - printLeft, row: Rows.height, live: live))
    }

    private static func typeset(_ note: AINote, _ printed: AINote.Printed) -> Typeset {
        typeset(title: note.title, text: note.text, size: printed.size, width: printed.width)
    }

    static func width(of note: AINote, _ printed: AINote.Printed) -> CGFloat {
        if printed.closed { return Rows.height }
        return min(printed.width, typeset(note, printed).width + printLeft + 6)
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
        drawText(typeset(note, printed), from: printed.from, rows: printed.rows, in: rect, context)
    }

    /// The live answer uses the same drawing, so the text does not jump when it is printed.
    static func drawText(_ text: Typeset, from: Int = 0, rows: Int = .max, in rect: CGRect, _ context: CGContext) {
        bar.setFill()
        let line = CGRect(x: rect.minX + 3, y: rect.minY + 5, width: 2.5, height: rect.height - 8)
        UIBezierPath(roundedRect: line, cornerRadius: 1.25).fill()
        text.draw(in: context, at: CGPoint(x: rect.minX + printLeft, y: rect.minY), from: from, rows: rows)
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
        guard let context = UIGraphicsGetCurrentContext() else { return }
        cardText(note).draw(in: context, at: CGPoint(x: rect.minX + padding.left, y: rect.minY + padding.top))
    }
}
