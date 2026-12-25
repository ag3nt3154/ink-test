import PDFKit
import PencilKit

/// All that is on one page.
struct PageContent {
    let ink: PKDrawing
    let notes: [AINote]
    /// The page of the imported PDF below the ink.
    let sheet: PDFSheet?
    var size = PageGeometry.size
    /// The notebook windows on this page.
    var dots: [PageDot] = []
    var marks: [Mark] = []
    var paper = Paper.ruled
    var pictures: [Photo] = []

    struct Photo {
        let id: UUID
        let frame: CGRect
        let image: UIImage
    }

    var rect: CGRect { CGRect(origin: .zero, size: size) }
}

/// Shows where a notebook window belongs on a PDF page. A tap opens or closes the window.
struct PageDot: Equatable {
    let id: UUID
    let center: CGPoint
    let open: Bool
    let title: String
}

@MainActor
enum PageRenderer {
    /// A picture of one area of a page, with one page point equal to `scale` pixels.
    static func png(_ page: PageContent, area: CGRect, scale: Double) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: area.size, format: format).pngData { context in
            context.cgContext.translateBy(x: -area.minX, y: -area.minY)
            // No lines here: they make handwriting harder for Claude to read.
            UIColor.white.setFill()
            UIRectFill(area)
            page.sheet?.draw(in: context.cgContext)
            draw(page, area: area, scale: scale)
        }
    }

    /// Some pages of a window in one picture, one below the other, so that Claude sees the
    /// conversation before the question.
    static func strip(_ pages: [PageContent], scale: Double) -> Data {
        let size = pages.first?.size ?? PageGeometry.smallSize
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let all = CGSize(width: size.width, height: size.height * CGFloat(pages.count))
        return UIGraphicsImageRenderer(size: all, format: format).pngData { context in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: all))
            for page in pages {
                draw(page, area: page.rect, scale: scale)
                context.cgContext.translateBy(x: 0, y: size.height)
            }
        }
    }

    static func pdf(_ page: PageContent, scale: Double = 2) -> Data {
        UIGraphicsPDFRenderer(bounds: page.rect).pdfData { context in
            context.beginPage()
            UIColor.white.setFill()
            UIRectFill(page.rect)
            drawPaper(page)
            page.sheet?.draw(in: context.cgContext)
            draw(page, area: page.rect, scale: scale)
            for dot in page.dots { NoteStyle.drawDot(at: dot.center) }
        }
    }

    private static func drawPaper(_ page: PageContent) {
        drawLines(page)
        guard page.paper != .blank, let x = RuledPaper.margin(page.size, below: page.sheet?.rect) else { return }
        PaperView.marginColor.setFill()
        UIRectFill(CGRect(x: x, y: 0, width: 1.5, height: page.size.height))
    }

    private static func drawLines(_ page: PageContent) {
        PaperView.lineColor.setFill()
        let lines = RuledPaper.lines(page.size, below: page.sheet?.rect)
        switch page.paper {
        case .blank: break
        case .ruled, .grid:
            for y in lines { UIRectFill(CGRect(x: 0, y: y, width: page.size.width, height: 1)) }
            guard page.paper == .grid, let top = lines.first, let bottom = lines.last else { return }
            for x in RuledPaper.columns(page.size) { UIRectFill(CGRect(x: x, y: top, width: 1, height: bottom - top)) }
        case .dots:
            for y in lines {
                for x in RuledPaper.columns(page.size) { UIBezierPath(ovalIn: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4)).fill() }
            }
        }
    }

    /// A small picture of a page, for the lists.
    static func thumbnail(_ page: PageContent, width: CGFloat) -> UIImage {
        let scale = width / page.size.width
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: page.size.height * scale), format: format).image { context in
            context.cgContext.scaleBy(x: scale, y: scale)
            UIColor.white.setFill()
            UIRectFill(page.rect)
            drawPaper(page)
            page.sheet?.draw(in: context.cgContext)
            draw(page, area: page.rect, scale: max(0.5, 2 * scale))
        }
    }

    /// Puts pages together. `content` returns nil for a PDF page that the user did not change:
    /// such a page is copied from the source, so that a long textbook is fast and keeps its text.
    static func write(_ pages: [Page], source: URL, to url: URL, content: (Page) -> PageContent?) -> Bool {
        let result = PDFDocument()
        // A page loses its content if the document that it came from is gone, so keep them all.
        // A new copy of the source is necessary, because the screen still uses the other one.
        let source = PDFDocument(url: source)
        var parts: [PDFDocument] = []
        for page in pages {
            if let content = content(page) {
                guard let part = PDFDocument(data: pdf(content, scale: 3)), let new = part.page(at: 0) else { return false }
                parts.append(part)
                result.insert(new, at: result.pageCount)
            } else if let old = page.pdfPage.flatMap({ source?.page(at: $0) }) {
                result.insert(old, at: result.pageCount)
            }
        }
        return withExtendedLifetime((source, parts)) {
            result.pageCount == pages.count && result.write(to: url)
        }
    }

    private static func draw(_ page: PageContent, area: CGRect, scale: Double) {
        // In dark mode PencilKit changes black ink to white, which is not visible on white paper.
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            for picture in page.pictures { picture.image.draw(in: picture.frame) }
            for note in page.notes where note.printed != nil { NoteStyle.draw(note, in: note.frame) }
            if !page.ink.strokes.isEmpty { page.ink.image(from: area, scale: scale).draw(in: area) }
            for note in page.notes where note.printed == nil { NoteStyle.draw(note, in: note.frame) }
        }
    }
}
