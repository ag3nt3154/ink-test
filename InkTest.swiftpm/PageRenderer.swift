import PencilKit

@MainActor
enum PageRenderer {
    /// A picture of one area of a page, with one page point equal to `scale` pixels.
    static func png(drawing: PKDrawing, notes: [AINote], area: CGRect, scale: Double) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: area.size, format: format).pngData { context in
            context.cgContext.translateBy(x: -area.minX, y: -area.minY)
            // No lines here: they make handwriting harder for Claude to read.
            UIColor.white.setFill()
            UIRectFill(area)
            draw(drawing, notes, area: area, scale: scale)
        }
    }

    static func pdf(pages: [(drawing: PKDrawing, notes: [AINote])], to url: URL) throws {
        try UIGraphicsPDFRenderer(bounds: PageGeometry.rect).writePDF(to: url) { context in
            for page in pages {
                context.beginPage()
                drawPaper()
                draw(page.drawing, page.notes, area: PageGeometry.rect, scale: 3)
            }
        }
    }

    static func pdf(drawing: PKDrawing, notes: [AINote]) -> Data {
        UIGraphicsPDFRenderer(bounds: PageGeometry.rect).pdfData { context in
            context.beginPage()
            drawPaper()
            draw(drawing, notes, area: PageGeometry.rect, scale: 2)
        }
    }

    private static func drawPaper() {
        UIColor.white.setFill()
        UIRectFill(PageGeometry.rect)
        PaperView.lineColor.setFill()
        for y in RuledPaper.lines {
            UIRectFill(CGRect(x: 0, y: y, width: PageGeometry.size.width, height: 1))
        }
    }

    private static func draw(_ drawing: PKDrawing, _ notes: [AINote], area: CGRect, scale: Double) {
        // In dark mode PencilKit changes black ink to white, which is not visible on white paper.
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            drawing.image(from: area, scale: scale).draw(in: area)
            for note in notes { NoteStyle.draw(note.text, in: note.frame) }
        }
    }
}
