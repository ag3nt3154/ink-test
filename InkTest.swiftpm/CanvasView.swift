import PencilKit
import SwiftUI

/// One page of paper: the ink, the AI notes above it, and the area picker above both.
final class InkCanvasView: PKCanvasView {
    let notesLayer = NotesLayer(frame: PageGeometry.rect)
    private let areaPicker = AreaPicker(frame: PageGeometry.rect)
    private let toolPicker = PKToolPicker()
    private var fittedWidth: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .light
        backgroundColor = .white
        contentInset.bottom = 120 // Lets the end of the page move above the tool picker.
        for (index, view) in [notesLayer, areaPicker].enumerated() {
            view.layer.anchorPoint = .zero
            view.layer.position = .zero
            view.layer.zPosition = CGFloat(10 + index)
            addSubview(view)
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
            notesLayer.transform = zoom
            areaPicker.transform = zoom
        }
    }

    func pickArea(_ done: @escaping (CGRect) -> Void) {
        setPicking(true)
        areaPicker.onDone = { [weak self] area in
            self?.setPicking(false)
            done(area)
        }
    }

    func cancelPicking() {
        setPicking(false)
    }

    private func setPicking(_ picking: Bool) {
        areaPicker.reset()
        areaPicker.isHidden = !picking
        drawingGestureRecognizer.isEnabled = !picking
        isScrollEnabled = !picking
    }
}

/// The user draws a circle around the ink to ask about.
final class AreaPicker: UIView {
    var onDone: ((CGRect) -> Void)?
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
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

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
        onDone?(area)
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
