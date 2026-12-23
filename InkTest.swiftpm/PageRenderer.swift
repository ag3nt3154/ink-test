import PDFKit
import PencilKit

/// All that is on one page.
struct PageContent {
    let ink: PKDrawing
    let notes: [AINote]
    /// The page of the imported PDF below the ink.
    let sheet: PDFSheet?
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

    static func pdf(_ page: PageContent, scale: Double = 2) -> Data {
        UIGraphicsPDFRenderer(bounds: PageGeometry.rect).pdfData { context in
            context.beginPage()
            UIColor.white.setFill()
            UIRectFill(PageGeometry.rect)
            PaperView.lineColor.setFill()
            for y in RuledPaper.lines(below: page.sheet?.rect) {
                UIRectFill(CGRect(x: 0, y: y, width: PageGeometry.size.width, height: 1))
            }
            page.sheet?.draw(in: context.cgContext)
            draw(page, area: PageGeometry.rect, scale: scale)
        }
    }

    /// Puts pages together. `content` returns nil for a PDF page that the user did not change:
    /// such a page is copied from the source, so that a long textbook is fast and keeps its text.
    static func write(_ document: Document, source: URL, to url: URL, content: (Page) -> PageContent?) -> Bool {
        let result = PDFDocument()
        // A page loses its content if the document that it came from is gone, so keep them all.
        // A new copy of the source is necessary, because the screen still uses the other one.
        let source = PDFDocument(url: source)
        var parts: [PDFDocument] = []
        for page in document.pages {
            if let content = content(page) {
                guard let part = PDFDocument(data: pdf(content, scale: 3)), let new = part.page(at: 0) else { return false }
                parts.append(part)
                result.insert(new, at: result.pageCount)
            } else if let old = page.pdfPage.flatMap({ source?.page(at: $0) }) {
                result.insert(old, at: result.pageCount)
            }
        }
        return withExtendedLifetime((source, parts)) {
            result.pageCount == document.pages.count && result.write(to: url)
        }
    }

    private static func draw(_ page: PageContent, area: CGRect, scale: Double) {
        // In dark mode PencilKit changes black ink to white, which is not visible on white paper.
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            if !page.ink.strokes.isEmpty { page.ink.image(from: area, scale: scale).draw(in: area) }
            for note in page.notes { NoteStyle.draw(note.text, in: note.frame) }
        }
    }
}
