import PencilKit
import SwiftUI

/// White paper with lines or a PDF page. It is below the ink and is not part of the drawing.
final class PaperView: UIView {
    static let lineColor = UIColor(red: 0.78, green: 0.85, blue: 0.93, alpha: 1)
    static let marginColor = UIColor(red: 0.93, green: 0.66, blue: 0.68, alpha: 1)

    private var lines: [CALayer] = []
    private var picture: PDFPicture?

    /// `visible` is the part of the page on the screen.
    func look(at visible: CGRect, zoom: CGFloat) {
        picture?.show(visible, scale: zoom * max(1, traitCollection.displayScale))
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .white
        isUserInteractionEnabled = false
    }

    func show(_ sheet: PDFSheet?, _ paper: Paper = .ruled) {
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        lines = []
        picture = nil
        // One plain layer for each line stays sharp at each zoom and needs almost no memory.
        let rows = RuledPaper.lines(bounds.size, below: sheet?.rect)
        func add(_ frame: CGRect) -> CALayer {
            let line = CALayer()
            line.frame = frame
            line.backgroundColor = Self.lineColor.cgColor
            layer.addSublayer(line)
            return line
        }
        if paper == .ruled || paper == .grid {
            lines = rows.map { add(CGRect(x: 0, y: $0, width: bounds.width, height: 1)) }
        }
        if let top = rows.first, let bottom = rows.last {
            let columns = RuledPaper.columns(bounds.size)
            if paper == .grid { for x in columns { _ = add(CGRect(x: x, y: top, width: 1, height: bottom - top)) } }
            if paper == .dots { layer.addSublayer(dots(rows, columns)) }
        }
        if paper != .blank, let x = RuledPaper.margin(bounds.size, below: sheet?.rect) {
            add(CGRect(x: x, y: 0, width: 1.5, height: bounds.height)).backgroundColor = Self.marginColor.cgColor
        }
        if let sheet {
            let new = PDFPicture(sheet: sheet)
            layer.addSublayer(new)
            picture = new
        }
    }

    /// The system copies one dot to all places.
    private func dots(_ rows: [CGFloat], _ columns: [CGFloat]) -> CALayer {
        let dot = CALayer()
        dot.frame = CGRect(x: columns[0] - 1.3, y: rows[0] - 1.3, width: 2.6, height: 2.6)
        dot.cornerRadius = 1.3
        dot.backgroundColor = UIColor(red: 0.62, green: 0.70, blue: 0.80, alpha: 1).cgColor
        func copies(_ layer: CALayer, _ count: Int, _ x: CGFloat, _ y: CGFloat) -> CALayer {
            let all = CAReplicatorLayer()
            all.frame = bounds
            all.instanceCount = count
            all.instanceTransform = CATransform3DMakeTranslation(x, y, 0)
            all.addSublayer(layer)
            return all
        }
        return copies(copies(dot, columns.count, RuledPaper.spacing, 0), rows.count, 0, RuledPaper.spacing)
    }

    func zoomChanged(to zoom: CGFloat) {
        let height = RuledPaper.thickness(zoom: zoom, pixelsPerPoint: max(1, traitCollection.displayScale))
        guard let first = lines.first, first.frame.height != height else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for line in lines { line.frame.size.height = height }
        CATransaction.commit()
    }

    required init?(coder: NSCoder) { fatalError("Not used") }
}

/// The user draws a circle around an area, and then a menu shows what to do with it.
final class AreaPicker: UIView, UIEditMenuInteractionDelegate {
    struct Action {
        let title: String
        let icon: String
        var destructive = false
        let run: (CGRect) -> Void
    }

    var actions: [Action] = []
    var onEnd: (() -> Void)?
    private(set) var menuIsOpen = false
    private var area = CGRect.zero
    private lazy var menu = UIEditMenuInteraction(delegate: self)
    private let path = UIBezierPath()
    private let line = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let green = UIColor(cgColor: Typeset.Ink.advisor)
        backgroundColor = green.withAlphaComponent(0.035)
        line.strokeColor = green.cgColor
        line.fillColor = green.withAlphaComponent(0.09).cgColor
        line.lineWidth = 3
        line.lineCap = .round
        line.lineJoin = .round
        line.lineDashPattern = [8, 7]
        layer.addSublayer(line)
        addInteraction(menu)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func finish(_ area: CGRect) {
        self.area = area
        menuIsOpen = true
        menu.presentEditMenu(with: UIEditMenuConfiguration(
            identifier: nil, sourcePoint: CGPoint(x: area.midX, y: area.minY)
        ))
    }

    func closeMenu() {
        if menuIsOpen { menu.dismissMenu() }
    }

    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        let area = area
        return UIMenu(children: actions.map { action in
            UIAction(
                title: action.title, image: UIImage(systemName: action.icon),
                attributes: action.destructive ? .destructive : []
            ) { _ in action.run(area) }
        })
    }

    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration
    ) -> CGRect {
        area
    }

    /// This runs after a choice, and also if the user taps somewhere else.
    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction, willDismissMenuFor configuration: UIEditMenuConfiguration,
        animator: any UIEditMenuInteractionAnimating
    ) {
        menuIsOpen = false
        animator.addCompletion { [weak self] in self?.onEnd?() }
    }

    func reset() {
        path.removeAllPoints()
        line.path = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        reset()
        path.move(to: touch.location(in: self))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, !path.isEmpty else { return }
        path.addLine(to: touch.location(in: self))
        line.path = path.cgPath
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let area = path.isEmpty ? .zero : path.bounds
        // A tap is not a circle. Let the user try again.
        guard area.width > 20, area.height > 20 else { return reset() }
        path.close()
        line.path = path.cgPath
        finish(area)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        reset()
    }
}

/// Shows the printed answers. It is below the ink, so the Pencil can write on an answer.
final class PrintLayer: UIView {
    private(set) var notes: [AINote] = []
    private var sharpness: CGFloat = 2

    func show(_ notes: [AINote]) {
        let notes = notes.filter { $0.printed != nil }
        guard notes != self.notes else { return }
        self.notes = notes
        subviews.forEach { $0.removeFromSuperview() }
        for note in notes {
            let view = PrintView(note: note)
            view.contentScaleFactor = sharpness
            addSubview(view)
        }
    }

    /// A wide answer at the largest zoom needs much memory, so draw it only as sharp as necessary.
    func zoomChanged(to zoom: CGFloat) {
        let pixels = zoom * max(1, traitCollection.displayScale)
        let new = [2, 3, 4, 6].first { $0 >= pixels } ?? 6
        guard new != sharpness else { return }
        sharpness = new
        for view in subviews {
            view.contentScaleFactor = new
            view.setNeedsDisplay()
        }
    }

    func note(at point: CGPoint) -> AINote? {
        notes.first { $0.frame.insetBy(dx: -8, dy: 0).contains(point) }
    }
}

private final class PrintView: UIView {
    private let note: AINote

    init(note: AINote) {
        self.note = note
        super.init(frame: note.frame)
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = "AI answer: \(note.fullText)"
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func draw(_ rect: CGRect) { NoteStyle.draw(note, in: bounds) }
}

/// The dot of a notebook window.
private final class DotView: UIView {
    private let open: Bool
    private let onTap: () -> Void

    init(_ dot: PageDot, onTap: @escaping () -> Void) {
        open = dot.open
        self.onTap = onTap
        super.init(frame: CGRect(x: dot.center.x - 18, y: dot.center.y - 18, width: 36, height: 36))
        isOpaque = false
        contentScaleFactor = 6
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "Notebook window: \(dot.title)"
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func draw(_ rect: CGRect) { NoteStyle.drawDot(at: CGPoint(x: bounds.midX, y: bounds.midY), open: open) }

    @objc private func tap() { onTap() }
}

/// Shows the note cards and the dots of the windows. Touches between them go through to the ink.
final class NotesLayer: UIView {
    var onMove: ((UUID, CGPoint) -> Void)?
    var onTap: ((UUID) -> Void)?
    var onTapDot: ((UUID) -> Void)?
    var onTapMark: ((UUID, UIView) -> Void)?
    private var lines: [CALayer] = []

    func showMarks(_ marks: [Mark]) {
        subviews.filter { $0 is MarkView }.forEach { $0.removeFromSuperview() }
        lines.forEach { $0.removeFromSuperlayer() }
        lines = marks.map { MarkView.line(for: $0) }
        lines.forEach(layer.addSublayer)
        var last = -CGFloat.infinity
        for mark in marks.sorted(by: { $0.area.midY < $1.area.midY }) {
            // Signs for the same line are one below the other.
            let y = max(mark.area.midY, last + 34)
            last = y
            addSubview(MarkView(mark, at: min(y, bounds.height - 24), on: bounds.size) { [weak self] in self?.onTapMark?(mark.id, $0) })
        }
    }

    func showDots(_ dots: [PageDot]) {
        subviews.filter { $0 is DotView }.forEach { $0.removeFromSuperview() }
        for dot in dots { addSubview(DotView(dot) { [weak self] in self?.onTapDot?(dot.id) }) }
    }

    func show(_ notes: [AINote]) {
        subviews.filter { $0 is NoteView }.forEach { $0.removeFromSuperview() }
        for note in notes where note.printed == nil {
            let view = NoteView(note: note)
            view.onMove = { [weak self] in self?.onMove?(note.id, $0) }
            view.onTap = { [weak self] in self?.onTap?(note.id) }
            addSubview(view)
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === self ? nil : view
    }
}

private final class NoteView: UIView, UIGestureRecognizerDelegate {
    var onMove: ((CGPoint) -> Void)?
    var onTap: (() -> Void)?
    private let note: AINote

    init(note: AINote) {
        self.note = note
        super.init(frame: note.frame)
        isOpaque = false
        layer.shadowColor = UIColor(red: 0.12, green: 0.16, blue: 0.27, alpha: 1).cgColor
        layer.shadowOpacity = 0.16
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: 3)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: NoteStyle.cornerRadius).cgPath
        contentScaleFactor = 6 // Keeps the text sharp when the user zooms in.
        isAccessibilityElement = true
        accessibilityLabel = "AI note: \(note.fullText)"
        for gesture in [
            UIPanGestureRecognizer(target: self, action: #selector(drag)),
            UITapGestureRecognizer(target: self, action: #selector(tap))
        ] {
            gesture.delegate = self
            addGestureRecognizer(gesture)
        }
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func draw(_ rect: CGRect) {
        NoteStyle.draw(note, in: bounds)
    }

    @objc private func tap() { onTap?() }

    @objc private func drag(_ gesture: UIPanGestureRecognizer) {
        let move = gesture.translation(in: superview)
        gesture.setTranslation(.zero, in: superview)
        let limits = PageGeometry.rect
        frame.origin.x = min(max(0, frame.minX + move.x), max(0, limits.maxX - frame.width))
        frame.origin.y = min(max(0, frame.minY + move.y), max(0, limits.maxY - frame.height))
        if gesture.state == .ended || gesture.state == .cancelled { onMove?(frame.origin) }
    }

    /// A touch on a note must not draw ink or scroll the page.
    func gestureRecognizer(
        _ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
        other.view !== self
    }
}

/// SwiftUI does not replace `view` in a canvas that it already shows. A caller whose view can change
/// must add `.id(ObjectIdentifier(view))`, or the old and empty view stays on the screen.
struct CanvasView: UIViewRepresentable {
    let view: PagesView
    let fingerDraws: Bool

    func makeUIView(context: Context) -> PagesView { view }

    func updateUIView(_ view: PagesView, context: Context) {
        if view.fingerDraws != fingerDraws { view.fingerDraws = fingerDraws }
    }
}
