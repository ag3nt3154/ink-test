import UIKit

/// Selects the printed text of a PDF page. The Pencil pulls over the text, and a tap selects one
/// line. A finger still scrolls the page.
final class TextSelector: UIView, UIEditMenuInteractionDelegate {
    struct Action {
        let title: String
        let icon: String
        let run: (PDFSheet.Text) -> Void
    }

    var actions: [Action] = []
    var fingerSelects = false
    var onStart: (() -> Void)?
    /// The user tried to select, but this page has no text at all.
    var onNoText: (() -> Void)?
    private(set) var isSelecting = false
    private(set) var selected: PDFSheet.Text?
    private let sheet: PDFSheet?
    private var start = CGPoint.zero
    private var moved = false
    private let marks = CAShapeLayer()
    private lazy var menu = UIEditMenuInteraction(delegate: self)

    init(sheet: PDFSheet?) {
        self.sheet = sheet
        super.init(frame: PageGeometry.rect)
        marks.fillColor = UIColor.systemBlue.withAlphaComponent(0.28).cgColor
        layer.addSublayer(marks)
        addInteraction(menu)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func clear() {
        menu.dismissMenu()
        isSelecting = false
        show(nil)
    }

    /// Selects the text between two points, in reading order.
    func select(from start: CGPoint, to end: CGPoint) { show(sheet?.text(from: start, to: end)) }

    private func show(_ text: PDFSheet.Text?) {
        selected = text
        let path = CGMutablePath()
        for line in text?.lines ?? [] { path.addRect(line.insetBy(dx: -1, dy: -1)) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marks.path = path
        CATransaction.commit()
    }

    func showMenu() {
        guard let selected else { return }
        menu.presentEditMenu(with: UIEditMenuConfiguration(
            identifier: nil, sourcePoint: CGPoint(x: selected.bounds.midX, y: selected.bounds.minY)
        ))
    }

    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        guard let selected else { return nil }
        return UIMenu(children: actions.map { action in
            UIAction(title: action.title, image: UIImage(systemName: action.icon)) { _ in action.run(selected) }
        })
    }

    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration
    ) -> CGRect {
        selected?.bounds ?? .zero
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, touch.type == .pencil || fingerSelects else { return }
        isSelecting = true
        moved = false
        start = touch.location(in: self)
        onStart?()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isSelecting, let point = touches.first?.location(in: self) else { return }
        moved = moved || hypot(point.x - start.x, point.y - start.y) > 6
        if moved { select(from: start, to: point) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isSelecting else { return }
        isSelecting = false
        if !moved {
            // A tap on the selected text opens the menu again. A tap on other text selects its line.
            let again = selected?.lines.contains { $0.insetBy(dx: -4, dy: -4).contains(start) } == true
            if !again { show(sheet?.line(at: start)) }
        }
        if selected != nil {
            showMenu()
        } else if sheet?.textLines.isEmpty != false {
            onNoText?()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if isSelecting { clear() }
    }
}
