import CoreText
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
        guard let serif = UIFont(name: "CMUSerif-Roman", size: 20) else { return .systemFont(ofSize: 18) }
        let math = UIFontDescriptor(name: "LatinModernMath-Regular", size: 20)
        return UIFont(descriptor: serif.fontDescriptor.addingAttributes([.cascadeList: [math]]), size: 20)
    }()

    private static func styled(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: ink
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
