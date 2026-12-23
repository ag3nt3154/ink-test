import UIKit

struct AINote: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var x: Double
    var y: Double

    var frame: CGRect {
        CGRect(origin: CGPoint(x: x, y: y), size: NoteStyle.size(of: text))
    }
}

struct Page: Codable, Identifiable, Equatable {
    var id = UUID()
    var created = Date()
    var notes: [AINote] = []
    /// When the user sent the last Continue that got an answer. Newer ink is new for the next one.
    var answered: Date?
}

/// One drawing method for the screen, the PDF and the picture for Claude.
enum NoteStyle {
    private static let maxTextWidth = 300.0
    private static let padding = 10.0
    private static let ink = UIColor(red: 0.05, green: 0.25, blue: 0.70, alpha: 1)
    private static let fill = UIColor(red: 0.91, green: 0.95, blue: 1, alpha: 1)

    private static func styled(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 18), .foregroundColor: ink
        ])
    }

    static func size(of text: String) -> CGSize {
        let bounds = styled(text).boundingRect(
            with: CGSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
        )
        return CGSize(
            width: max(40, bounds.width.rounded(.up)) + 2 * padding,
            height: max(20, bounds.height.rounded(.up)) + 2 * padding
        )
    }

    static func draw(_ text: String, in rect: CGRect) {
        let box = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 8)
        fill.setFill()
        box.fill()
        ink.withAlphaComponent(0.4).setStroke()
        box.stroke()
        styled(text).draw(
            with: rect.insetBy(dx: padding, dy: padding),
            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
        )
    }
}
