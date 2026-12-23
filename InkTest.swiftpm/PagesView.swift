import PencilKit

/// One page of paper: the lines or the PDF, the ink, the AI notes above it, and the area picker.
final class PageView: UIView, PKCanvasViewDelegate {
    let id: UUID
    let canvas = PKCanvasView()
    let notesLayer = NotesLayer(frame: PageGeometry.rect)
    let areaPicker = AreaPicker(frame: PageGeometry.rect)
    let selector: TextSelector
    private let paper = PaperView(frame: PageGeometry.rect)
    /// The user changed the ink here, so there are undo steps for this page.
    var edited = false
    var onInkChange: (() -> Void)?
    var onToolStart: (() -> Void)?

    init(id: UUID, content: PageContent) {
        self.id = id
        selector = TextSelector(sheet: content.sheet)
        super.init(frame: PageGeometry.rect)
        overrideUserInterfaceStyle = .light
        paper.show(content.sheet)
        canvas.backgroundColor = .clear // Shows the paper below the ink.
        canvas.isOpaque = false
        canvas.isScrollEnabled = false // PagesView scrolls all pages together.
        canvas.contentInsetAdjustmentBehavior = .never
        if !content.ink.strokes.isEmpty { canvas.drawing = content.ink }
        canvas.delegate = self
        notesLayer.show(content.notes)
        // The selector is below the notes, so that the user can still tap a note.
        for view in [paper, canvas, selector, notesLayer, areaPicker] { addSubview(view) }
        for view in [paper, selector, notesLayer, areaPicker] {
            view.layer.anchorPoint = .zero
            view.layer.position = .zero
        }
        areaPicker.isHidden = true
        selector.isHidden = true
        selector.onStart = { [weak self] in self?.onToolStart?() }
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    /// `window` is the part of the page that has a canvas. A canvas for a full page would need
    /// too much memory at a large zoom, so it is only as large as the screen and moves.
    func layout(zoom: CGFloat, window: CGRect) {
        let scale = CGAffineTransform(scaleX: zoom, y: zoom)
        if paper.transform != scale {
            for view in [paper, selector, notesLayer, areaPicker] { view.transform = scale }
            paper.zoomChanged(to: zoom)
        }
        if canvas.frame != window { canvas.frame = window }
        if canvas.zoomScale != zoom {
            canvas.minimumZoomScale = min(zoom, canvas.minimumZoomScale)
            canvas.maximumZoomScale = max(zoom, canvas.maximumZoomScale)
            canvas.zoomScale = zoom
            canvas.minimumZoomScale = zoom
            canvas.maximumZoomScale = zoom
        }
        let size = CGSize(width: PageGeometry.size.width * zoom, height: PageGeometry.size.height * zoom)
        if canvas.contentSize != size { canvas.contentSize = size }
        if canvas.contentOffset != window.origin { canvas.contentOffset = window.origin }
    }

    func setPicking(_ picking: Bool) {
        if !picking { areaPicker.closeMenu() }
        areaPicker.reset()
        areaPicker.isHidden = !picking
        canvas.drawingGestureRecognizer.isEnabled = !picking
    }

    func setSelecting(_ selecting: Bool) {
        if !selecting { selector.clear() }
        selector.isHidden = !selecting
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { onInkChange?() }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        edited = true
        onToolStart?()
    }
}

/// All pages of the open document, one below the other. Only pages near the screen exist.
final class PagesView: UIScrollView, UIScrollViewDelegate, UIPencilInteractionDelegate {
    var load: ((UUID) -> PageContent?)?
    var onInkChange: ((UUID) -> Void)?
    /// Runs before a page goes away. False means that its ink could not be saved.
    var onLeave: ((UUID) -> Bool)?
    /// The user moved to a different page.
    var onCurrent: ((UUID) -> Void)?
    var onSettled: (() -> Void)?
    var onMoveNote: ((UUID, CGPoint) -> Void)?
    var onTapNote: ((UUID) -> Void)?
    var onUndoCleared: (() -> Void)?
    var onPencilTap: (() -> Void)?

    var tool: PKTool = PKInkingTool(.pencil) {
        didSet { live.values.forEach { $0.canvas.tool = tool } }
    }
    /// The Pencil selects the text of a PDF and does not write.
    var selectsText = false {
        didSet { if selectsText != oldValue { live.values.forEach { $0.setSelecting(selectsText) } } }
    }
    var textActions: ((UUID) -> [TextSelector.Action])?
    var onNoText: (() -> Void)?
    var fingerDraws = false {
        didSet {
            live.values.forEach {
                $0.canvas.drawingPolicy = policy
                $0.selector.fingerSelects = fingerDraws
            }
            panGestureRecognizer.minimumNumberOfTouches = fingerDraws ? 2 : 1
        }
    }

    private var ids: [UUID] = []
    private var live: [UUID: PageView] = [:]
    private var stack = PageStack()
    private var target: Int?
    private var pickActions: ((UUID) -> [AreaPicker.Action])?
    private var pickEnded: (() -> Void)?
    private let undo = UndoManager()
    private let pinch = UIPinchGestureRecognizer()
    private var pinchStart = (zoom: CGFloat(1), point: CGPoint.zero)

    /// The pages find it through the responder chain, so all of them share the undo steps.
    override var undoManager: UndoManager? { undo }
    override var canBecomeFirstResponder: Bool { true }

    private var policy: PKCanvasViewDrawingPolicy { fingerDraws ? .anyInput : .pencilOnly }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .systemGray5
        overrideUserInterfaceStyle = .light
        contentInsetAdjustmentBehavior = .never
        contentInset.bottom = 80 // Lets the end of the last page move above the pencil bar.
        alwaysBounceVertical = true
        delaysContentTouches = false
        delegate = self
        // The Pencil writes. It must never scroll.
        let fingers = [UITouch.TouchType.direct, .indirectPointer].map { NSNumber(value: $0.rawValue) }
        panGestureRecognizer.allowedTouchTypes = fingers + [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        pinch.allowedTouchTypes = fingers
        pinch.addTarget(self, action: #selector(pinched))
        addGestureRecognizer(pinch)
        let pencil = UIPencilInteraction()
        pencil.delegate = self
        addInteraction(pencil)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { becomeFirstResponder() }
    }

    // MARK: Pages

    /// Shows a list of pages. Pages that were there before stay as they are.
    func show(_ ids: [UUID], index: Int) {
        self.ids = ids
        stack.count = ids.count
        let known = Set(ids)
        for id in live.keys where !known.contains(id) { remove(id) }
        contentSize = stack.contentSize
        scroll(to: index)
    }

    func scroll(to index: Int) {
        target = index
        setNeedsLayout()
        layoutIfNeeded()
    }

    func ink(of id: UUID) -> PKDrawing? { live[id]?.canvas.drawing }

    /// Returns false if the page is not near the screen.
    @discardableResult
    func setInk(_ ink: PKDrawing, of id: UUID) -> Bool {
        guard let page = live[id] else { return false }
        page.edited = true
        page.canvas.drawing = ink
        return true
    }

    func showNotes(_ notes: [AINote], of id: UUID) { live[id]?.notesLayer.show(notes) }

    var livePages: [UUID] { Array(live.keys) }

    /// The center of the screen, in the coordinates of a page.
    func visibleCenter(on id: UUID) -> CGPoint {
        guard let i = ids.firstIndex(of: id) else { return .zero }
        let frame = stack.frame(i)
        return CGPoint(x: (bounds.midX - frame.minX) / stack.zoom, y: (bounds.midY - frame.minY) / stack.zoom)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, !ids.isEmpty else { return }
        if stack.viewport != bounds.size {
            let top = contentOffset.y / stack.zoom
            stack.resize(to: bounds.size)
            contentSize = stack.contentSize
            contentOffset = limited(CGPoint(x: contentOffset.x, y: top * stack.zoom))
        }
        if let index = target {
            target = nil
            contentOffset = limited(CGPoint(x: contentOffset.x, y: stack.frame(index).minY))
        }
        arrange()
    }

    private func arrange() {
        let near = stack.pages(in: bounds, more: 1)
        // Keep a page a little longer than necessary, so that small moves do not load it again.
        let keep = Set(ids[stack.pages(in: bounds, more: 2)])
        for id in live.keys where !keep.contains(id) {
            if onLeave?(id) != false { remove(id, saved: true) }
        }
        for i in near where live[ids[i]] == nil { add(ids[i]) }
        for (i, id) in ids.enumerated() where live[id] != nil {
            let frame = stack.frame(i)
            if live[id]?.frame != frame { live[id]?.frame = frame }
            live[id]?.layout(zoom: stack.zoom, window: stack.window(i, in: bounds))
        }
    }

    private func add(_ id: UUID) {
        guard let content = load?(id) else { return }
        let page = PageView(id: id, content: content)
        page.canvas.tool = tool
        page.canvas.drawingPolicy = policy
        page.onInkChange = { [weak self] in self?.onInkChange?(id) }
        page.onToolStart = { [weak self] in
            guard let self else { return }
            // Only one page at a time has selected text.
            for other in live.values where other.id != id && other.selector.selected != nil { other.selector.clear() }
            // A resting hand must not move the page while the Pencil writes.
            for gesture in [panGestureRecognizer, pinch] {
                gesture.isEnabled = false
                gesture.isEnabled = true
            }
            onCurrent?(id)
        }
        page.notesLayer.onMove = { [weak self] in self?.onMoveNote?($0, $1) }
        page.notesLayer.onTap = { [weak self] in self?.onTapNote?($0) }
        page.selector.fingerSelects = fingerDraws
        page.selector.actions = textActions?(id) ?? []
        page.selector.onNoText = { [weak self] in self?.onNoText?() }
        page.setSelecting(selectsText)
        live[id] = page
        insertSubview(page, at: 0)
        if pickActions != nil { startPicking(page) }
    }

    private func remove(_ id: UUID, saved: Bool = false) {
        if !saved { _ = onLeave?(id) }
        guard let page = live.removeValue(forKey: id) else { return }
        page.canvas.delegate = nil
        // Undo must not change a page that is not there.
        if page.edited {
            undo.removeAllActions()
            onUndoCleared?()
        }
        page.removeFromSuperview()
    }

    private func limited(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(0, point.x), max(0, contentSize.width - bounds.width)),
            y: min(max(0, point.y), max(0, contentSize.height + contentInset.bottom - bounds.height))
        )
    }

    // MARK: Scroll and zoom

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        let writing = live.values.contains {
            [.began, .changed].contains($0.canvas.drawingGestureRecognizer.state) || $0.selector.isSelecting
        }
        if writing, gesture === panGestureRecognizer || gesture === pinch { return false }
        return super.gestureRecognizerShouldBegin(gesture)
    }

    /// The zoom of a scroll view only stretches its content until the fingers leave. This one
    /// draws each step at the correct size, so ink and text are always sharp.
    @objc private func pinched() {
        switch pinch.state {
        case .began:
            panGestureRecognizer.isEnabled = false
            pinchStart = (stack.zoom, stack.point(at: pinch.location(in: self)))
        case .changed:
            // The center jumps when one of the two fingers leaves.
            guard pinch.numberOfTouches > 1 else { return }
            let finger = pinch.location(in: self)
            let onScreen = CGPoint(x: finger.x - bounds.minX, y: finger.y - bounds.minY)
            zoom(to: pinchStart.zoom * pinch.scale, keeping: pinchStart.point, at: onScreen)
            reportCurrent()
        default:
            panGestureRecognizer.isEnabled = true
            onSettled?()
        }
    }

    private func zoom(to zoom: CGFloat, keeping point: CGPoint, at onScreen: CGPoint) {
        stack.zoom = stack.limited(zoom)
        contentSize = stack.contentSize
        let place = stack.place(of: point)
        contentOffset = limited(CGPoint(x: place.x - onScreen.x, y: place.y - onScreen.y))
        setNeedsLayout()
        layoutIfNeeded()
    }

    private func reportCurrent() {
        if let i = stack.current(in: bounds) { onCurrent?(ids[i]) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // The app also moves the pages. Only a move by the user changes the page number.
        if isTracking || isDecelerating { reportCurrent() }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) {
        if !willDecelerate { onSettled?() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { onSettled?() }

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        if UIPencilInteraction.preferredTapAction != .ignore { onPencilTap?() }
    }

    // MARK: Select an area

    /// The user circles an area on one of the pages and then selects one of the actions.
    func pickArea(_ actions: @escaping (UUID) -> [AreaPicker.Action], ended: @escaping () -> Void) {
        pickActions = actions
        pickEnded = ended
        isScrollEnabled = false
        pinch.isEnabled = false
        live.values.forEach(startPicking)
    }

    private func startPicking(_ page: PageView) {
        page.areaPicker.actions = pickActions?(page.id) ?? []
        page.areaPicker.onEnd = { [weak self] in
            let ended = self?.pickEnded
            self?.cancelPicking()
            ended?()
        }
        page.setPicking(true)
    }

    func cancelPicking() {
        guard pickActions != nil else { return }
        pickActions = nil
        pickEnded = nil
        isScrollEnabled = true
        pinch.isEnabled = true
        live.values.forEach { $0.setPicking(false) }
    }

    #if targetEnvironment(simulator)
    func circleForTest(_ area: CGRect, on id: UUID) { live[id]?.areaPicker.finish(area) }
    func selectTextForTest(from: CGPoint, to: CGPoint, on id: UUID) -> PDFSheet.Text? {
        live[id]?.selector.select(from: from, to: to)
        live[id]?.selector.showMenu()
        return live[id]?.selector.selected
    }

    var menuIsOpen: Bool { live.values.contains { $0.areaPicker.menuIsOpen } }

    /// Zooms out completely and returns the number of pages that are fully on the screen.
    func zoomOutForTest() -> Int {
        zoom(to: 0, keeping: .zero, at: .zero)
        return ids.indices.filter { bounds.contains(stack.frame($0)) }.count
    }

    /// Scrolls as a finger does and returns the page that the app then sees as the open one.
    func scrollForTest(pages: CGFloat) -> Int? {
        contentOffset = limited(CGPoint(x: 0, y: contentOffset.y + pages * stack.frame(0).height))
        layoutIfNeeded()
        reportCurrent()
        return stack.current(in: bounds)
    }
    #endif
}
