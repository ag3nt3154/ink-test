import PencilKit

/// One page of paper: the lines or the PDF, the ink, the AI notes above it, and the area picker.
final class PageView: UIView, PKCanvasViewDelegate, UIGestureRecognizerDelegate, UIEditMenuInteractionDelegate {
    let id: UUID
    let canvas = PKCanvasView()
    let printLayer: PrintLayer
    let notesLayer: NotesLayer
    let liveLayer: LiveLayer
    private let pictureLayer: PictureLayer
    private var editor: PictureEditor?
    var onChangePicture: ((UUID, CGRect?) -> Void)?
    let areaPicker: AreaPicker
    let selector: TextSelector
    private let paper: PaperView
    private var shownPaper = Paper.ruled
    private var place = (visible: CGRect.zero, zoom: CGFloat(1))
    /// All parts that keep the coordinates of the page. The canvas has its own zoom.
    private var scaled: [UIView] { [paper, pictureLayer, printLayer, selector, notesLayer, liveLayer, areaPicker] }
    private let size: CGSize
    /// The user changed the ink here, so there are undo steps for this page.
    var edited = false
    var onInkChange: (() -> Void)?
    var onToolStart: (() -> Void)?
    /// What the user can do with a printed answer after a tap on it.
    var printActions: ((UUID) -> [UIAction])?
    var onOpenPrint: ((UUID) -> Void)?
    private var tapped: AINote?
    private let tap = UITapGestureRecognizer()
    private lazy var menu = UIEditMenuInteraction(delegate: self)

    init(id: UUID, content: PageContent) {
        self.id = id
        size = content.size
        selector = TextSelector(sheet: content.sheet)
        paper = PaperView(frame: content.rect)
        printLayer = PrintLayer(frame: content.rect)
        notesLayer = NotesLayer(frame: content.rect)
        liveLayer = LiveLayer(frame: content.rect)
        pictureLayer = PictureLayer(frame: content.rect)
        areaPicker = AreaPicker(frame: content.rect)
        super.init(frame: content.rect)
        overrideUserInterfaceStyle = .light
        paper.show(content.sheet, content.paper)
        shownPaper = content.paper
        pictureLayer.show(content.pictures)
        layer.shadowColor = UIColor(red: 0.12, green: 0.16, blue: 0.27, alpha: 1).cgColor
        layer.shadowOpacity = 0.10
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 1)
        canvas.backgroundColor = .clear // Shows the paper below the ink.
        canvas.isOpaque = false
        canvas.isScrollEnabled = false // PagesView scrolls all pages together.
        canvas.contentInsetAdjustmentBehavior = .never
        if !content.ink.strokes.isEmpty { canvas.drawing = content.ink }
        canvas.delegate = self
        showNotes(content.notes)
        notesLayer.showDots(content.dots)
        notesLayer.showMarks(content.marks)
        // The selector is below the notes, so that the user can still tap a note.
        for view in [paper, pictureLayer, printLayer, canvas, selector, notesLayer, liveLayer, areaPicker] { addSubview(view) }
        for view in scaled {
            view.layer.anchorPoint = .zero
            view.layer.position = .zero
        }
        areaPicker.isHidden = true
        selector.isHidden = true
        selector.onStart = { [weak self] in self?.onToolStart?() }
        // The answers are below the canvas, so the page looks for a tap of a finger on them.
        tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        tap.delegate = self
        tap.cancelsTouchesInView = false
        tap.addTarget(self, action: #selector(tappedPrint))
        addGestureRecognizer(tap)
        addInteraction(menu)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    /// `window` is the part of the page that has a canvas. A canvas for a full page would need
    /// too much memory at a large zoom, so it is only as large as the screen and moves.
    func layout(zoom: CGFloat, window: CGRect) {
        let scale = CGAffineTransform(scaleX: zoom, y: zoom)
        if paper.transform != scale {
            for view in scaled { view.transform = scale }
            paper.zoomChanged(to: zoom)
            printLayer.zoomChanged(to: zoom)
        }
        if canvas.frame != window { canvas.frame = window }
        place = (CGRect(x: window.minX / zoom, y: window.minY / zoom, width: window.width / zoom, height: window.height / zoom), zoom)
        paper.look(at: place.visible, zoom: zoom)
        if canvas.zoomScale != zoom {
            canvas.minimumZoomScale = min(zoom, canvas.minimumZoomScale)
            canvas.maximumZoomScale = max(zoom, canvas.maximumZoomScale)
            canvas.zoomScale = zoom
            canvas.minimumZoomScale = zoom
            canvas.maximumZoomScale = zoom
        }
        let edge = CGRect(x: 0, y: 0, width: size.width * zoom, height: size.height * zoom)
        if layer.shadowPath?.boundingBox != edge { layer.shadowPath = CGPath(rect: edge, transform: nil) }
        let full = CGSize(width: size.width * zoom, height: size.height * zoom)
        if canvas.contentSize != full { canvas.contentSize = full }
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

    func showNotes(_ notes: [AINote]) {
        printLayer.show(notes)
        notesLayer.show(notes)
    }

    /// Everything except the ink, which the canvas owns.
    func show(_ content: PageContent) {
        showNotes(content.notes)
        notesLayer.showDots(content.dots)
        notesLayer.showMarks(content.marks)
        if content.paper != shownPaper {
            shownPaper = content.paper
            paper.show(content.sheet, content.paper)
            paper.look(at: place.visible, zoom: place.zoom)
        }
        let old = editor?.id
        pictureLayer.show(content.pictures)
        if let old { selectPicture(old) }
    }

    @discardableResult
    func showLive(_ cards: [LiveCard]) -> CGRect? {
        // A long answer continues above the next page until it is printed.
        layer.zPosition = cards.isEmpty ? 0 : 1
        return liveLayer.show(cards, on: size)
    }

    // MARK: Pictures

    func selectPicture(_ id: UUID?) {
        editor?.removeFromSuperview()
        editor = nil
        guard let id, let picture = pictureLayer.pictures.first(where: { $0.id == id }) else { return }
        let new = PictureEditor(id: id, frame: picture.frame, limits: CGRect(origin: .zero, size: size))
        new.onMove = { [weak self] in self?.pictureLayer.move(id, to: $0) }
        new.onEnd = { [weak self] in self?.onChangePicture?(id, $0) }
        notesLayer.addSubview(new)
        editor = new
    }

    // MARK: Menu of a printed answer

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === tap else { return super.gestureRecognizerShouldBegin(gesture) }
        guard areaPicker.isHidden else { return false }
        let point = tap.location(in: printLayer)
        if let editor { return !editor.point(inside: tap.location(in: editor), with: nil) }
        return printLayer.note(at: point) != nil || pictureLayer.picture(at: point) != nil
    }

    func gestureRecognizer(
        _ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        gesture === tap
    }

    @objc private func tappedPrint() {
        let point = tap.location(in: printLayer)
        if editor != nil {
            selectPicture(nil)
        } else if let note = printLayer.note(at: point) {
            select(note)
        } else {
            selectPicture(pictureLayer.picture(at: point)?.id)
        }
    }

    func select(_ note: AINote) {
        if note.printed?.closed == true {
            onOpenPrint?(note.id)
            return
        }
        tapped = note
        let frame = printLayer.convert(note.frame, to: self)
        menu.presentEditMenu(with: UIEditMenuConfiguration(
            identifier: nil, sourcePoint: CGPoint(x: frame.midX, y: frame.minY)
        ))
    }

    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
        suggestedActions: [UIMenuElement]
    ) -> UIMenu? {
        tapped.map { UIMenu(children: printActions?($0.id) ?? []) }
    }

    func editMenuInteraction(
        _ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration
    ) -> CGRect {
        tapped.map { printLayer.convert($0.frame, to: self) } ?? .zero
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { onInkChange?() }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        edited = true
        selectPicture(nil)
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
    var onTapDot: ((UUID) -> Void)?
    var printActions: ((UUID) -> [UIAction])?
    var onOpenPrint: ((UUID) -> Void)?
    /// The user started to write here.
    var onActive: (() -> Void)?
    var onUndoCleared: (() -> Void)?
    var onPencilTap: (() -> Void)?
    var onPencilSqueeze: (() -> Void)?
    /// A short tap with two or three fingers.
    var onFingerTaps: ((Int) -> Void)?
    private var lastStroke = Date.distantPast
    var onTapMark: ((UUID, UUID, UIView) -> Void)?
    var onChangePicture: ((UUID, UUID, CGRect?) -> Void)?
    /// The answers that Claude writes now on a page.
    var liveCards: ((UUID) -> [LiveCard])?
    /// The user moved the pages, so an answer must not move them back.
    private var userMoved = false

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

    init(isWindow: Bool = false, isMain: Bool = true) {
        super.init(frame: .zero)
        backgroundColor = UIColor(Look.desk)
        overrideUserInterfaceStyle = .light
        contentInsetAdjustmentBehavior = .never
        contentInset.bottom = isWindow ? 0 : 80 // Lets the end of the last page move above the pencil bar.
        alwaysBounceVertical = true
        delaysContentTouches = false
        delegate = self
        // The Pencil writes. It must never scroll.
        let fingers = [UITouch.TouchType.direct, .indirectPointer].map { NSNumber(value: $0.rawValue) }
        panGestureRecognizer.allowedTouchTypes = fingers + [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        pinch.allowedTouchTypes = fingers
        pinch.addTarget(self, action: #selector(pinched))
        addGestureRecognizer(pinch)
        for fingers in [2, 3] {
            let tap = UITapGestureRecognizer(target: self, action: #selector(fingersTapped))
            tap.numberOfTouchesRequired = fingers
            tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            addGestureRecognizer(tap)
        }
        // One double tap of the Pencil must not count again in each window.
        guard isMain else { return }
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
    func show(_ ids: [UUID], index: Int, size: CGSize = PageGeometry.size) {
        stack.page = size
        setIDs(ids)
        scroll(to: index)
    }

    /// Adds or removes pages, but does not move what the user looks at.
    func update(_ new: [UUID]) {
        guard new != ids, !ids.isEmpty, stack.viewport != .zero else { return setIDs(new) }
        let i = stack.pages(in: bounds).lowerBound
        let id = ids[i]
        let inside = contentOffset.y - stack.frame(i).minY
        setIDs(new)
        if let i = ids.firstIndex(of: id) {
            contentOffset = limited(CGPoint(x: contentOffset.x, y: stack.frame(i).minY + inside))
        }
        setNeedsLayout()
    }

    /// Saves and removes all pages.
    func close() { setIDs([]) }

    private func setIDs(_ ids: [UUID]) {
        self.ids = ids
        stack.count = max(1, ids.count)
        let known = Set(ids)
        for id in live.keys where !known.contains(id) { remove(id) }
        contentSize = stack.contentSize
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

    func showNotes(_ notes: [AINote], of id: UUID) { live[id]?.showNotes(notes) }
    func showDots(_ dots: [PageDot], of id: UUID) { live[id]?.notesLayer.showDots(dots) }
    func showMarks(_ marks: [Mark], of id: UUID) { live[id]?.notesLayer.showMarks(marks) }
    func show(_ content: PageContent, of id: UUID) { live[id]?.show(content) }
    func selectPicture(_ picture: UUID, on id: UUID) { live[id]?.selectPicture(picture) }

    func showLive(_ cards: [LiveCard], of id: UUID, follow: Bool) {
        if cards.count == 1, cards[0].isEmpty { userMoved = false }
        guard let page = live[id], let frame = page.showLive(cards) else { return }
        if follow, !userMoved, !isWriting, !isTracking { reveal(frame, of: id) }
    }

    /// Moves the pages only as far as necessary, and never hides the start of the answer.
    private func reveal(_ area: CGRect, of id: UUID) {
        guard let top = onScreen(area.origin, of: id)?.y,
              let bottom = onScreen(CGPoint(x: 0, y: area.maxY), of: id)?.y else { return }
        let move = min(bottom - (bounds.height - contentInset.bottom - 24), top - 70)
        guard move > 1 else { return }
        setContentOffset(limited(CGPoint(x: contentOffset.x, y: contentOffset.y + move)), animated: true)
    }

    @objc private func fingersTapped(_ tap: UITapGestureRecognizer) {
        // A resting hand can look like a tap directly after a stroke.
        if !isWriting, Date().timeIntervalSince(lastStroke) > 1 { onFingerTaps?(tap.numberOfTouchesRequired) }
    }

    /// The Pencil is on a page now.
    var isWriting: Bool {
        live.values.contains {
            [.began, .changed].contains($0.canvas.drawingGestureRecognizer.state) || $0.selector.isSelecting
        }
    }

    /// Where a point of a page is on the screen.
    func onScreen(_ point: CGPoint, of id: UUID) -> CGPoint? {
        guard let i = ids.firstIndex(of: id) else { return nil }
        let frame = stack.frame(i)
        return CGPoint(
            x: frame.minX + point.x * stack.zoom - bounds.minX, y: frame.minY + point.y * stack.zoom - bounds.minY
        )
    }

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
            lastStroke = Date()
            // Only one page at a time has selected text.
            for other in live.values where other.id != id && other.selector.selected != nil { other.selector.clear() }
            // A resting hand must not move the page while the Pencil writes.
            for gesture in [panGestureRecognizer, pinch] {
                gesture.isEnabled = false
                gesture.isEnabled = true
            }
            onActive?()
            onCurrent?(id)
        }
        page.notesLayer.onMove = { [weak self] in self?.onMoveNote?($0, $1) }
        page.notesLayer.onTap = { [weak self] in self?.onTapNote?($0) }
        page.notesLayer.onTapMark = { [weak self] in self?.onTapMark?($0, id, $1) }
        page.onChangePicture = { [weak self] in self?.onChangePicture?($0, id, $1) }
        page.notesLayer.onTapDot = { [weak self] in self?.onTapDot?($0) }
        page.printActions = { [weak self] in self?.printActions?($0) ?? [] }
        page.onOpenPrint = { [weak self] in self?.onOpenPrint?($0) }
        page.selector.fingerSelects = fingerDraws
        page.selector.actions = textActions?(id) ?? []
        page.selector.onNoText = { [weak self] in self?.onNoText?() }
        page.setSelecting(selectsText)
        live[id] = page
        insertSubview(page, at: 0)
        page.showLive(liveCards?(id) ?? [])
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
        if isWriting, gesture === panGestureRecognizer || gesture === pinch { return false }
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

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { userMoved = true }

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

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { onPencilSqueeze?() }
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

    func selectPrintForTest(_ note: AINote, on id: UUID) { live[id]?.select(note) }

    func tapMarkForTest(on id: UUID) {
        guard let layer = live[id]?.notesLayer, let sign = layer.subviews.first(where: { $0 is MarkView }) as? MarkView else { return }
        sign.tap()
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
