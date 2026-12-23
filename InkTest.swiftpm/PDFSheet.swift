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

/// Shows a PDF page. The system asks only for the parts that are on the screen, at the
/// present zoom, so the text stays sharp and a large page needs little memory.
final class PDFTiles: CATiledLayer {
    private var sheet: PDFSheet?

    convenience init(sheet: PDFSheet) {
        self.init()
        self.sheet = sheet
        frame = sheet.rect
        tileSize = CGSize(width: 1024, height: 1024)
        levelsOfDetail = 5
        levelsOfDetailBias = 3 // Eight times larger is still sharp.
    }

    override class func fadeDuration() -> CFTimeInterval { 0 }

    override func draw(in context: CGContext) {
        guard let sheet else { return }
        context.translateBy(x: -sheet.rect.minX, y: -sheet.rect.minY)
        sheet.draw(in: context)
    }
}

enum PDFImport {
    struct Problem: LocalizedError {
        let errorDescription: String?
    }

    /// Copies a PDF into the app and returns its number of pages. A file in Google Drive is
    /// downloaded first, so this can take some time and must not run on the main thread.
    static func copy(_ url: URL, to target: URL) throws -> Int {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var refused: NSError?
        var result: Result<Void, Error> = .success(())
        NSFileCoordinator().coordinate(readingItemAt: url, error: &refused) { file in
            result = Result { try FileManager.default.copyItem(at: file, to: target) }
        }
        if let refused { throw refused }
        try result.get()
        do {
            return try pageCount(target)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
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
