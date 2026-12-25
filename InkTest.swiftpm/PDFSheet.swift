import PDFKit

/// One page of an imported PDF, in the coordinates of our page.
struct PDFSheet {
    let page: PDFPage
    /// The place of the PDF page on our page.
    let rect: CGRect
    private let size: CGSize
    // The screen draws tiles on more than one thread.
    private static let lock = NSLock()

    init(page: PDFPage) {
        self.page = page
        let box = page.bounds(for: .cropBox).size
        size = page.rotation % 180 == 0 ? box : CGSize(width: box.height, height: box.width)
        rect = PDFPlacement.rect(for: size)
    }

    func draw(in context: CGContext) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        context.saveGState()
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(rect)
        guard size.width > 0, size.height > 0 else { return context.restoreGState() }
        // A PDF has its zero point at the bottom left.
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: rect.width / size.width, y: -rect.height / size.height)
        context.clip(to: CGRect(origin: .zero, size: size))
        page.draw(with: .cropBox, to: context)
        context.restoreGState()
    }

    /// Some printed text, and the place of each of its lines on our page.
    struct Text {
        let string: String
        let lines: [CGRect]
        var bounds: CGRect { lines.reduce(CGRect.null) { $0.union($1) } }
    }

    /// The lines of text on our page. A scanned PDF has none.
    var textLines: [CGRect] {
        locked { page.selection(for: page.bounds(for: .cropBox)).map(lines) ?? [] }
    }

    /// The text between two points, in reading order.
    func text(from start: CGPoint, to end: CGPoint) -> Text? {
        locked { text(page.selection(from: pdfPoint(start), to: pdfPoint(end))) }
    }

    func line(at point: CGPoint) -> Text? {
        locked { text(page.selectionForLine(at: pdfPoint(point))) }
    }

    private func locked<T>(_ work: () -> T?) -> T? {
        guard size.width > 0, size.height > 0 else { return nil }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return work()
    }

    private func locked<T>(_ work: () -> [T]) -> [T] {
        guard size.width > 0, size.height > 0 else { return [] }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return work()
    }

    private func text(_ selection: PDFSelection?) -> Text? {
        guard let selection, let string = selection.string,
              !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return Text(string: string, lines: lines(selection))
    }

    private func lines(_ selection: PDFSelection) -> [CGRect] {
        let toBox = page.transform(for: .cropBox)
        let scale = rect.width / size.width
        return selection.selectionsByLine().map { line in
            let box = line.bounds(for: page).applying(toBox)
            return CGRect(
                x: rect.minX + box.minX * scale, y: rect.maxY - box.maxY * scale,
                width: box.width * scale, height: box.height * scale
            )
        }.filter { !$0.isEmpty }
    }

    /// Changes a point on our page to a point in the PDF. The PDF page can be turned.
    private func pdfPoint(_ point: CGPoint) -> CGPoint {
        let scale = rect.width / size.width
        return CGPoint(x: (point.x - rect.minX) / scale, y: (rect.maxY - point.y) / scale)
            .applying(page.transform(for: .cropBox).inverted())
    }
}

/// Shows a PDF page: a picture of the full page, and at a large zoom a sharp picture of the part
/// on the screen. A CATiledLayer does this too, but it changes the screen from its own threads, and
/// that can stop the app while a sheet opens. Here only the drawing is in the background.
final class PDFPicture: CALayer {
    private static let queue = DispatchQueue(label: "pdf-pictures", qos: .userInitiated)
    private var sheet: PDFSheet?
    private let whole = CALayer()
    private let detail = CALayer()
    private var wholePlan: PicturePlan?
    private var detailPlan: PicturePlan?
    private var drawing = false
    /// The newest request. It waits while a picture is drawn, so a pinch does not make a long queue.
    private var place: (visible: CGRect, scale: CGFloat)?

    convenience init(sheet: PDFSheet) {
        self.init()
        self.sheet = sheet
        addSublayer(whole)
        addSublayer(detail)
    }

    /// `visible` is the part of our page on the screen. `scale` is in pixels for each point.
    func show(_ visible: CGRect, scale: CGFloat) {
        place = (visible, scale)
        next()
    }

    private func next() {
        guard !drawing, let sheet, let place else { return }
        let full = PicturePlan.whole(sheet.rect, scale: place.scale)
        if wholePlan?.isGood(for: full) != true { return draw(full, sheet, isWhole: true) }
        // The full page is as sharp as the screen.
        guard full.scale < place.scale * 0.99 else {
            detailPlan = nil
            return set(detail, nil, .zero)
        }
        guard let part = PicturePlan.part(sheet.rect, visible: place.visible, scale: place.scale) else { return }
        if let detailPlan, detailPlan.scale == part.scale,
           // Half a point more, because these numbers are not exact.
           detailPlan.area.insetBy(dx: -0.5, dy: -0.5).contains(place.visible.intersection(sheet.rect)) { return }
        draw(part, sheet, isWhole: false)
    }

    private func draw(_ plan: PicturePlan, _ sheet: PDFSheet, isWhole: Bool) {
        drawing = true
        Self.queue.async { [weak self] in
            // The user possibly scrolled away.
            guard self != nil else { return }
            let picture = Self.picture(plan, sheet)
            DispatchQueue.main.async {
                guard let self else { return }
                self.drawing = false
                if isWhole { self.wholePlan = plan } else { self.detailPlan = plan }
                self.set(isWhole ? self.whole : self.detail, picture, plan.area)
                self.next()
            }
        }
    }

    private static func picture(_ plan: PicturePlan, _ sheet: PDFSheet) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: plan.width, height: plan.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: plan.width, height: plan.height))
        // Our page has its zero point at the top left.
        context.translateBy(x: 0, y: CGFloat(plan.height))
        context.scaleBy(x: plan.scale, y: -plan.scale)
        context.translateBy(x: -plan.area.minX, y: -plan.area.minY)
        sheet.draw(in: context)
        return context.makeImage()
    }

    private func set(_ layer: CALayer, _ picture: CGImage?, _ frame: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = picture
        layer.frame = frame
        CATransaction.commit()
    }
}

enum PDFImport {
    struct Problem: LocalizedError {
        let errorDescription: String?
    }

    /// Copies a PDF into the app, or makes a PDF from a Markdown file. The name is the title in the
    /// file, if it has one. A file in Google Drive is downloaded first, so this can take some time
    /// and must not run on the main thread.
    static func copy(_ url: URL, to target: URL) throws -> (pages: Int, name: String?) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var refused: NSError?
        var result: Result<String?, Error> = .success(nil)
        NSFileCoordinator().coordinate(readingItemAt: url, error: &refused) { file in
            result = Result {
                if try isPDF(file) {
                    try FileManager.default.copyItem(at: file, to: target)
                    return nil
                }
                return try convert(file, to: target)
            }
        }
        if let refused { throw refused }
        let name = try result.get()
        do {
            return (try pageCount(target), name)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    private static func isPDF(_ file: URL) throws -> Bool {
        if file.pathExtension.lowercased() == "pdf" { return true }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        return try handle.read(upToCount: 1024)?.range(of: Data("%PDF".utf8)) != nil
    }

    private static func convert(_ file: URL, to target: URL) throws -> String? {
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size < 5_000_000 else { throw Problem(errorDescription: "This text file is too large.") }
        guard let text = MarkdownBook.text(of: try Data(contentsOf: file)) else {
            throw Problem(errorDescription: "The app can read only PDF, Markdown and text files.")
        }
        guard let pdf = MarkdownBook.pdf(text) else { throw Problem(errorDescription: "This file has no text.") }
        try pdf.write(to: target, options: .atomic)
        return MarkdownBook.title(of: text)
    }

    static func pageCount(_ file: URL) throws -> Int {
        guard let pdf = PDFDocument(url: file) else {
            throw Problem(errorDescription: "The app cannot read this PDF.")
        }
        guard !pdf.isLocked else {
            throw Problem(errorDescription: "This PDF has a password. Remove the password first.")
        }
        guard pdf.pageCount > 0 else { throw Problem(errorDescription: "This PDF has no pages.") }
        return pdf.pageCount
    }
}
