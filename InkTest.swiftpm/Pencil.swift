import PencilKit

/// What the Pencil does now, and the tool that it writes with.
struct Pencil: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case pen, pencil, highlighter }
    enum Width: String, Codable, CaseIterable { case thin, medium, wide }
    enum Mode: String, Codable { case write, erase, selectText, move }

    // There is no green ink, because green is the pen of the advisor.
    enum Color: String, Codable, CaseIterable {
        case black, blue, red, orange, purple

        var value: UIColor {
            switch self {
            case .black: .black
            case .blue: UIColor(red: 0.03, green: 0.18, blue: 0.62, alpha: 1)
            case .red: UIColor(red: 0.70, green: 0.04, blue: 0.07, alpha: 1)
            case .orange: UIColor(red: 0.82, green: 0.38, blue: 0.02, alpha: 1)
            case .purple: UIColor(red: 0.42, green: 0.13, blue: 0.58, alpha: 1)
            }
        }

        /// The highlighter has light colors at the same places.
        var light: UIColor {
            switch self {
            case .black: UIColor(red: 1, green: 0.88, blue: 0.20, alpha: 1)
            case .blue: UIColor(red: 0.45, green: 0.78, blue: 1, alpha: 1)
            case .red: UIColor(red: 1, green: 0.55, blue: 0.62, alpha: 1)
            case .orange: UIColor(red: 1, green: 0.70, blue: 0.35, alpha: 1)
            case .purple: UIColor(red: 0.80, green: 0.66, blue: 1, alpha: 1)
            }
        }
    }

    static let ink = PKInkingTool.InkType.pencil

    /// The normal width of Apple was too thin and light for the user. A wider pencil also puts
    /// more grains on the paper, so it looks darker.
    static let normalWidth = points(of: .pencil, .medium)

    var kind = Kind.pencil
    var color = Color.black
    var highlight = Color.black
    var widths: [Kind: Width] = [:]
    var mode = Mode.write
    /// The eraser removes full strokes, or only what it touches.
    var erasesPixels = false

    var width: Width { widths[kind] ?? .medium }
    var shownColor: Color { kind == .highlighter ? highlight : color }

    func value(_ color: Color) -> UIColor { kind == .highlighter ? color.light : color.value }

    mutating func select(_ kind: Kind) { (self.kind, mode) = (kind, .write) }

    mutating func select(_ new: Color) {
        if kind == .highlighter { highlight = new } else { color = new }
        mode = .write
    }

    mutating func toggleEraser() { mode = mode == .erase ? .write : .erase }

    private static func inkType(_ kind: Kind) -> PKInkingTool.InkType {
        switch kind {
        case .pen: .pen
        case .pencil: ink
        case .highlighter: .marker
        }
    }

    static func points(of kind: Kind, _ width: Width) -> CGFloat {
        let type = inkType(kind)
        let base: CGFloat = switch kind {
        case .pen: 3.4
        case .pencil: type.defaultWidth * 1.5
        case .highlighter: 19
        }
        let factor: CGFloat = switch width {
        case .thin: 0.6
        case .medium: 1
        case .wide: 1.8
        }
        return min(max(base * factor, type.validWidthRange.lowerBound), type.validWidthRange.upperBound)
    }

    var tool: PKTool {
        switch mode {
        case .erase: erasesPixels ? PKEraserTool(.bitmap) : PKEraserTool(.vector)
        case .move: PKLassoTool()
        case .write, .selectText: PKInkingTool(Self.inkType(kind), color: value(shownColor), width: Self.points(of: kind, width))
        }
    }

    private static let key = "pencil"

    static func load() -> Pencil {
        var result = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Pencil.self, from: $0) } ?? Pencil()
        // The app always starts with a tool that writes.
        result.mode = .write
        return result
    }

    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}
