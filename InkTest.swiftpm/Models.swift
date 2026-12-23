import CoreText
import UIKit

struct AINote: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var x: Double
    var y: Double

    var frame: CGRect {
        // A new font can make an old note larger, but it must stay on the page.
        let size = NoteStyle.size(of: text)
        let page = PageGeometry.rect
        return CGRect(
            x: min(x, max(0, page.maxX - size.width)), y: min(y, max(0, page.maxY - size.height)),
            width: size.width, height: size.height
        )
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
    private static let maxTextWidth = 340.0
    private static let padding = UIEdgeInsets(top: 13, left: 25, bottom: 14, right: 16)
    static let cornerRadius = 12.0
    private static let text = UIColor(red: 0.13, green: 0.14, blue: 0.18, alpha: 1)
    private static let card = UIColor(red: 1, green: 0.992, blue: 0.973, alpha: 1)
    private static let border = UIColor(red: 0.90, green: 0.88, blue: 0.82, alpha: 1)
    private static let bar = UIColor(red: 0.29, green: 0.39, blue: 0.79, alpha: 1)

    /// The LaTeX font. Math symbols that it does not have come from its partner font.
    static let font: UIFont = {
        // An app playground has no Bundle.module. Its files are in the main bundle or in one inside it.
        let inner = Bundle.main.urls(forResourcesWithExtension: "bundle", subdirectory: nil) ?? []
        let bundles = [Bundle.main] + inner.compactMap { Bundle(url: $0) }
        for name in ["cmunrm", "latinmodern-math"] {
            let urls = bundles.compactMap { $0.url(forResource: name, withExtension: "otf") }
            if let url = urls.first {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        guard let serif = UIFont(name: "CMUSerif-Roman", size: 20) else {
            // The serif font of Apple, "New York".
            let system = UIFont.systemFont(ofSize: 18).fontDescriptor
            return UIFont(descriptor: system.withDesign(.serif) ?? system, size: 18)
        }
        let math = UIFontDescriptor(name: "LatinModernMath-Regular", size: 20)
        return UIFont(descriptor: serif.fontDescriptor.addingAttributes([.cascadeList: [math]]), size: 20)
    }()

    private static func styled(_ string: String) -> NSAttributedString {
        let lines = NSMutableParagraphStyle()
        lines.lineSpacing = 2
        let size = font.pointSize
        let small = font.withSize(size * 0.7)
        let math = UIFont(name: "LatinModernMath-Regular", size: size) ?? font
        let result = NSMutableAttributedString()
        for piece in MathText.pieces(of: string) {
            var look: [NSAttributedString.Key: Any] = [.foregroundColor: text, .paragraphStyle: lines]
            switch piece.style {
            case .normal: look[.font] = font
            case .math: look[.font] = math
            case .raised:
                look[.font] = small
                look[.baselineOffset] = size * 0.36
            case .lowered:
                look[.font] = small
                look[.baselineOffset] = -size * 0.15
            }
            result.append(NSAttributedString(string: piece.text, attributes: look))
        }
        return result
    }

    static func size(of text: String) -> CGSize {
        let bounds = styled(text).boundingRect(
            with: CGSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
        )
        return CGSize(
            width: max(40, bounds.width.rounded(.up)) + padding.left + padding.right,
            height: max(20, bounds.height.rounded(.up)) + padding.top + padding.bottom
        )
    }

    static func draw(_ text: String, in rect: CGRect) {
        let box = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: cornerRadius)
        card.setFill()
        box.fill()
        border.setStroke()
        box.stroke()
        let line = CGRect(x: rect.minX + 10, y: rect.minY + 13, width: 3, height: rect.height - 26)
        bar.setFill()
        UIBezierPath(roundedRect: line, cornerRadius: 1.5).fill()
        styled(text).draw(
            with: rect.inset(by: padding),
            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
        )
    }
}
