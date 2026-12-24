import UIKit

/// The answers that Claude writes now. They are above the ink until they are complete.
final class LiveLayer: UIView {
    private var cards: [LiveCardView] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    /// Returns the place of the last card.
    @discardableResult
    func show(_ new: [LiveCard], on size: CGSize) -> CGRect? {
        for view in cards where !new.contains(where: { $0.id == view.id }) { view.leave() }
        cards.removeAll { view in !new.contains { $0.id == view.id } }
        // Two answers for the same place are one below the other.
        var used: [Range<Int>] = []
        var last: CGRect?
        for card in new {
            let text = card.typeset(on: size)
            let count = max(1, text.rows)
            var row = card.row
            while let other = used.first(where: { $0.overlaps(row..<(row + count)) }) { row = other.upperBound }
            used.append(row..<(row + count))
            let frame = Notebook.liveFrame(text, row: row, on: size)
            last = frame
            if let view = cards.first(where: { $0.id == card.id }) {
                view.show(card, text, frame)
            } else {
                let view = LiveCardView(id: card.id)
                view.show(card, text, frame)
                addSubview(view)
                cards.append(view)
            }
        }
        return last
    }
}

private final class LiveCardView: UIView {
    let id: UUID
    private var text: Typeset?
    private var dots: [CALayer] = []

    init(id: UUID) {
        self.id = id
        super.init(frame: .zero)
        isOpaque = false
        contentMode = .redraw
        contentScaleFactor = 3
        layer.shadowColor = UIColor(red: 0.04, green: 0.25, blue: 0.21, alpha: 1).cgColor
        layer.shadowOpacity = 0.16
        layer.shadowRadius = 7
        layer.shadowOffset = CGSize(width: 0, height: 2)
        accessibilityTraits = .updatesFrequently
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func show(_ card: LiveCard, _ text: Typeset, _ frame: CGRect) {
        let waits = card.isEmpty
        self.text = waits ? nil : text
        self.frame = waits ? CGRect(x: frame.minX, y: frame.minY, width: 72, height: Rows.height) : frame
        layer.shadowPath = UIBezierPath(roundedRect: bounds.insetBy(dx: -4, dy: 0), cornerRadius: 6).cgPath
        accessibilityLabel = waits ? "The advisor thinks" : "The advisor writes: \(card.title ?? "")"
        if waits, dots.isEmpty { addDots() }
        if !waits, !dots.isEmpty {
            dots.forEach { $0.removeFromSuperlayer() }
            dots = []
        }
        setNeedsDisplay()
    }

    /// The printed answer is at the same place, so a quick fade shows no jump.
    func leave() {
        UIView.animate(withDuration: 0.18, animations: { self.alpha = 0 }) { _ in self.removeFromSuperview() }
    }

    private func addDots() {
        for i in 0..<3 {
            let dot = CALayer()
            dot.frame = CGRect(x: 18 + CGFloat(i) * 15, y: Rows.height / 2 - 4, width: 8, height: 8)
            dot.cornerRadius = 4
            dot.backgroundColor = Typeset.Ink.advisor
            layer.addSublayer(dot)
            let beat = CABasicAnimation(keyPath: "opacity")
            (beat.fromValue, beat.toValue) = (0.2, 1)
            (beat.duration, beat.autoreverses, beat.repeatCount) = (0.55, true, .infinity)
            beat.timeOffset = 1.1 - Double(i) * 0.2
            dot.add(beat, forKey: "beat")
            dots.append(dot)
        }
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        // The writing below it moves down later. Until then the answer covers it.
        UIColor.white.withAlphaComponent(0.97).setFill()
        UIBezierPath(roundedRect: bounds, cornerRadius: 6).fill()
        if let text { NoteStyle.drawText(text, in: bounds, context) }
    }
}

/// The sign of a mark at the right side of the page. A thin line shows the ink that it is about.
final class MarkView: UIView {
    static let icons: [Mark.Kind: String] = [.mistake: "exclamationmark", .idea: "lightbulb.fill", .answer: "text.bubble.fill"]
    private let onTap: (UIView) -> Void

    init(_ mark: Mark, at y: CGFloat, on size: CGSize, onTap: @escaping (UIView) -> Void) {
        self.onTap = onTap
        super.init(frame: CGRect(x: size.width - 48, y: y - 22, width: 44, height: 44))
        let sign = UIImageView(image: UIImage(
            systemName: Self.icons[mark.kind] ?? "circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        ))
        let green = UIColor(cgColor: Typeset.Ink.advisor)
        sign.contentMode = .center
        sign.frame = bounds.insetBy(dx: 8, dy: 8)
        sign.layer.cornerRadius = 14
        // A sign that the user already read is only an outline.
        sign.backgroundColor = mark.seen ? .white : green
        sign.tintColor = mark.seen ? green : .white
        sign.layer.borderColor = green.cgColor
        sign.layer.borderWidth = 1.5
        addSubview(sign)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "Mark of the advisor: \(mark.title ?? mark.text)"
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    @objc func tap() { onTap(self) }

    /// The line below the ink of a mark.
    static func line(for mark: Mark) -> CAShapeLayer {
        let line = CAShapeLayer()
        let path = UIBezierPath()
        path.move(to: CGPoint(x: mark.area.minX, y: mark.area.maxY + 3))
        path.addLine(to: CGPoint(x: mark.area.maxX, y: mark.area.maxY + 3))
        line.path = path.cgPath
        line.strokeColor = Typeset.Ink.advisor
        line.opacity = mark.seen ? 0.35 : 0.8
        line.lineWidth = 2
        line.lineCap = .round
        line.lineDashPattern = mark.kind == .mistake ? [1, 5] : nil
        return line
    }
}

/// Photos and scans, below the answers and the ink.
final class PictureLayer: UIView {
    private(set) var pictures: [PageContent.Photo] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func show(_ pictures: [PageContent.Photo]) {
        self.pictures = pictures
        subviews.forEach { $0.removeFromSuperview() }
        for picture in pictures {
            let view = UIImageView(image: picture.image)
            view.frame = picture.frame
            view.tag = picture.id.hashValue
            addSubview(view)
        }
    }

    func move(_ id: UUID, to frame: CGRect) { viewWithTag(id.hashValue)?.frame = frame }

    func picture(at point: CGPoint) -> PageContent.Photo? { pictures.last { $0.frame.contains(point) } }
}

/// The handles of the selected picture. The user moves it, pulls its corner, or deletes it.
final class PictureEditor: UIView, UIGestureRecognizerDelegate {
    let id: UUID
    var onMove: ((CGRect) -> Void)?
    /// No frame deletes the picture.
    var onEnd: ((CGRect?) -> Void)?
    private let limits: CGRect
    private let corner = UIImageView(image: UIImage(systemName: "arrow.up.left.and.arrow.down.right.circle.fill"))
    private let trash = UIButton(type: .system)

    init(id: UUID, frame: CGRect, limits: CGRect) {
        self.id = id
        self.limits = limits
        super.init(frame: frame)
        layer.borderColor = UIColor(Look.ink).cgColor
        layer.borderWidth = 2
        corner.isUserInteractionEnabled = true
        corner.tintColor = UIColor(Look.ink)
        corner.contentMode = .scaleAspectFit
        corner.backgroundColor = .white
        corner.layer.cornerRadius = 15
        trash.setImage(UIImage(systemName: "trash.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 26)), for: .normal)
        trash.tintColor = .systemRed
        trash.backgroundColor = .white
        trash.layer.cornerRadius = 15
        trash.accessibilityLabel = "Delete the picture"
        trash.addAction(UIAction { [weak self] _ in self?.onEnd?(nil) }, for: .touchUpInside)
        addSubview(corner)
        addSubview(trash)
        for (view, action) in [(self, #selector(drag)), (corner, #selector(pull))] as [(UIView, Selector)] {
            let gesture = UIPanGestureRecognizer(target: self, action: action)
            gesture.delegate = self
            view.addGestureRecognizer(gesture)
        }
        accessibilityLabel = "Selected picture"
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        corner.frame = CGRect(x: bounds.maxX - 18, y: bounds.maxY - 18, width: 30, height: 30)
        trash.frame = CGRect(x: bounds.maxX - 18, y: -12, width: 30, height: 30)
    }

    /// The page must not scroll while the user moves the picture. The corner is before the picture.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other.view === self || other.view === corner ? gesture.view === corner && other.view === self : true
    }

    /// The handles are partly outside.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.insetBy(dx: -18, dy: -18).contains(point) }

    @objc private func drag(_ gesture: UIPanGestureRecognizer) {
        let move = gesture.translation(in: superview)
        gesture.setTranslation(.zero, in: superview)
        frame.origin.x = min(max(limits.minX, frame.minX + move.x), max(limits.minX, limits.maxX - frame.width))
        frame.origin.y = min(max(limits.minY, frame.minY + move.y), max(limits.minY, limits.maxY - frame.height))
        report(gesture)
    }

    @objc private func pull(_ gesture: UIPanGestureRecognizer) {
        let move = gesture.translation(in: superview)
        gesture.setTranslation(.zero, in: superview)
        let shape = frame.height / max(1, frame.width)
        let most = min(limits.maxX - frame.minX, (limits.maxY - frame.minY) / max(0.01, shape))
        let width = min(max(60, frame.width + (move.x + move.y / max(0.2, shape)) / 2), most)
        frame.size = CGSize(width: width, height: width * shape)
        report(gesture)
    }

    private func report(_ gesture: UIGestureRecognizer) {
        onMove?(frame)
        if gesture.state == .ended || gesture.state == .cancelled { onEnd?(frame) }
    }
}
