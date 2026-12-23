import PencilKit
import SwiftUI

/// White paper with lines or a PDF page. It is below the ink and is not part of the drawing.
final class PaperView: UIView {
    static let lineColor = UIColor(red: 0.78, green: 0.85, blue: 0.93, alpha: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .white
        isUserInteractionEnabled = false
        show(nil)
    }

    func show(_ sheet: PDFSheet?) {
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        // One plain layer for each line stays sharp at each zoom and needs almost no memory.
        for y in RuledPaper.lines(below: sheet?.rect) {
            let line = CALayer()
            line.frame = CGRect(x: 0, y: y, width: PageGeometry.size.width, height: 1)
            line.backgroundColor = Self.lineColor.cgColor
            layer.addSublayer(line)
        }
        if let sheet {
            let tiles = PDFTiles(sheet: sheet)
            layer.addSublayer(tiles)
            tiles.setNeedsDisplay()
        }
    }

    required init?(coder: NSCoder) { fatalError("Not used") }
}

/// One page of paper: the lines, the ink, the AI notes above it, and the area picker above all.
final class InkCanvasView: PKCanvasView {
    let notesLayer = NotesLayer(frame: PageGeometry.rect)
    let paper = PaperView(frame: PageGeometry.rect)
    private let areaPicker = AreaPicker(frame: PageGeometry.rect)
    private let toolPicker = PKToolPicker()
    private var fittedWidth: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .light
        backgroundColor = .clear // Shows the paper below the ink.
        isOpaque = false
        contentInset.bottom = 120 // Lets the end of the page move above the tool picker.
        insertSubview(paper, at: 0)
        addSubview(notesLayer)
        addSubview(areaPicker)
        let layers: [(UIView, CGFloat)] = [(paper, -10), (notesLayer, 10), (areaPicker, 11)]
        for (view, height) in layers {
            view.layer.anchorPoint = .zero
            view.layer.position = .zero
            view.layer.zPosition = height
        }
        areaPicker.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        toolPicker.setVisible(true, forFirstResponder: self)
        toolPicker.addObserver(self)
        becomeFirstResponder()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 0, bounds.width != fittedWidth {
            fittedWidth = bounds.width
            let fit = bounds.width / PageGeometry.size.width
            minimumZoomScale = fit
            maximumZoomScale = fit * 3
            zoomScale = fit
            contentSize = CGSize(width: bounds.width, height: PageGeometry.size.height * fit)
        }
        // Layout runs on each zoom step, so the notes follow the ink.
        let zoom = CGAffineTransform(scaleX: zoomScale, y: zoomScale)
        if notesLayer.transform != zoom {
            paper.transform = zoom
            notesLayer.transform = zoom
            areaPicker.transform = zoom
        }
    }

    /// The user circles an area and then selects one of the actions.
    func pickArea(_ actions: [AreaPicker.Action], ended: @escaping () -> Void) {
        setPicking(true)
        areaPicker.actions = actions
        areaPicker.onEnd = { [weak self] in
            self?.setPicking(false)
            ended()
        }
    }

    /// The center of the part of the page that is on the screen.
    var visibleCenter: CGPoint {
        CGPoint(x: bounds.midX / zoomScale, y: bounds.midY / zoomScale)
    }

    #if targetEnvironment(simulator)
    func circleForTest(_ area: CGRect) { areaPicker.finish(area) }
    var menuIsOpen: Bool { areaPicker.menuIsOpen }
    #endif

    func cancelPicking() {
        setPicking(false)
    }

    private func setPicking(_ picking: Bool) {
        if !picking { areaPicker.closeMenu() }
        areaPicker.reset()
        areaPicker.isHidden = !picking
        drawingGestureRecognizer.isEnabled = !picking
        isScrollEnabled = !picking
    }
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
        backgroundColor = UIColor.systemBlue.withAlphaComponent(0.05)
        line.strokeColor = UIColor.systemBlue.cgColor
        line.fillColor = UIColor.systemBlue.withAlphaComponent(0.1).cgColor
        line.lineWidth = 3
        line.lineDashPattern = [10, 6]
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

/// Shows the AI notes. Touches between the notes go through to the ink.
final class NotesLayer: UIView {
    var onMove: ((UUID, CGPoint) -> Void)?
    var onTap: ((UUID) -> Void)?

    func show(_ notes: [AINote]) {
        subviews.forEach { $0.removeFromSuperview() }
        for note in notes {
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
    private let text: String

    init(note: AINote) {
        text = note.text
        super.init(frame: note.frame)
        isOpaque = false
        layer.shadowColor = UIColor(red: 0.12, green: 0.16, blue: 0.27, alpha: 1).cgColor
        layer.shadowOpacity = 0.16
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: 3)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: NoteStyle.cornerRadius).cgPath
        contentScaleFactor = 6 // Keeps the text sharp when the user zooms in.
        isAccessibilityElement = true
        accessibilityLabel = "AI note: \(note.text)"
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
        NoteStyle.draw(text, in: bounds)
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

struct CanvasView: UIViewRepresentable {
    let canvas: InkCanvasView
    let fingerDraws: Bool

    func makeUIView(context: Context) -> InkCanvasView { canvas }

    func updateUIView(_ view: InkCanvasView, context: Context) {
        view.drawingPolicy = fingerDraws ? .anyInput : .pencilOnly
    }
}
