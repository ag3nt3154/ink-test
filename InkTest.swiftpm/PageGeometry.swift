import CoreGraphics

/// Page coordinates never change with the screen size. The canvas only zooms the page.
enum PageGeometry {
    static let size = CGSize(width: 1024, height: 1448)
    static let rect = CGRect(origin: .zero, size: size)
}

enum PDFPlacement {
    /// A PDF page is as large as possible at the top of our page. A wide slide leaves space below it.
    static func rect(for size: CGSize) -> CGRect {
        let page = PageGeometry.size
        guard size.width > 0, size.height > 0 else { return PageGeometry.rect }
        let scale = min(page.width / size.width, page.height / size.height)
        let width = size.width * scale
        return CGRect(x: (page.width - width) / 2, y: 0, width: width, height: size.height * scale)
    }
}

/// A4 paper with lines, 6 mm apart.
enum RuledPaper {
    static let spacing = 6 * PageGeometry.size.width / 210
    static let lines: [CGFloat] = Array(
        stride(from: 3 * spacing, through: PageGeometry.size.height - spacing, by: spacing)
    )

    /// The height of a line on the page. If it is less than one pixel, some lines are not drawn.
    static func thickness(zoom: CGFloat, pixelsPerPoint: CGFloat) -> CGFloat {
        max(1, 1.01 / (zoom * pixelsPerPoint))
    }

    /// The lines in the space below a PDF page. A normal page has all lines.
    static func lines(below pdf: CGRect?) -> [CGFloat] {
        guard let pdf else { return lines }
        return lines.filter { $0 >= pdf.maxY + spacing }
    }
}

/// The places of all pages of a document, one below the other, at the present zoom.
struct PageStack {
    static let gap: CGFloat = 16

    var count = 1
    var zoom: CGFloat = 1
    private(set) var viewport = CGSize.zero

    private var step: CGFloat { (PageGeometry.size.height + Self.gap) * zoom }
    private var pageSize: CGSize {
        CGSize(width: PageGeometry.size.width * zoom, height: PageGeometry.size.height * zoom)
    }

    /// A page that is smaller than the screen is in the center.
    private var left: CGFloat { max(0, (viewport.width - pageSize.width) / 2) }

    var contentSize: CGSize {
        CGSize(width: max(viewport.width, pageSize.width), height: CGFloat(count) * step - Self.gap * zoom)
    }

    /// The zoom at which a page is as wide as the screen.
    private var fit: CGFloat { viewport.width / PageGeometry.size.width }
    var maximumZoom: CGFloat { fit * 3 }
    /// A third of the zoom that shows one full page, so about three pages are on the screen.
    var minimumZoom: CGFloat { min(fit, viewport.height / PageGeometry.size.height) / 3 }

    func limited(_ zoom: CGFloat) -> CGFloat { min(max(zoom, minimumZoom), maximumZoom) }

    /// The first size gives pages as wide as the screen. After a turn of the iPad, a page fills
    /// the same part of the width as before.
    mutating func resize(to size: CGSize) {
        let old = viewport.width > 0 ? zoom / fit : 1
        viewport = size
        zoom = limited(old * fit)
    }

    func frame(_ i: Int) -> CGRect {
        CGRect(origin: CGPoint(x: left, y: CGFloat(i) * step), size: pageSize)
    }

    /// The pages on the screen, and some more on each side.
    func pages(in visible: CGRect, more: Int = 0) -> ClosedRange<Int> {
        let last = count - 1
        let from = min(max(0, Int((visible.minY / step).rounded(.down)) - more), last)
        let to = min(max(from, Int((visible.maxY / step).rounded(.down)) + more), last)
        return from...to
    }

    /// The page that the user looks at. Nil if all pages are on the screen, because then the
    /// position says nothing.
    func current(in visible: CGRect) -> Int? {
        guard contentSize.height > viewport.height else { return nil }
        if visible.minY <= 0 { return 0 }
        if visible.maxY >= contentSize.height { return count - 1 }
        return min(max(0, Int(visible.midY / step)), count - 1)
    }

    /// The part of a page that needs a canvas. It has a constant size, is never larger than
    /// the screen, and covers all of the page that is visible.
    func window(_ i: Int, in visible: CGRect) -> CGRect {
        let page = frame(i)
        let size = CGSize(width: min(viewport.width, page.width), height: min(viewport.height, page.height))
        return CGRect(
            x: min(max(0, visible.minX - page.minX), page.width - size.width),
            y: min(max(0, visible.minY - page.minY), page.height - size.height),
            width: size.width, height: size.height
        )
    }

    /// Positions that do not change with the zoom, to keep a point below the fingers.
    func point(at place: CGPoint) -> CGPoint { CGPoint(x: (place.x - left) / zoom, y: place.y / zoom) }
    func place(of point: CGPoint) -> CGPoint { CGPoint(x: point.x * zoom + left, y: point.y * zoom) }
}

enum Selection {
    /// A circle is never exact, so a stroke counts if at least half of it is in the area.
    static func includes(_ item: CGRect, in area: CGRect) -> Bool {
        let common = item.intersection(area)
        guard !common.isNull, item.width > 0, item.height > 0 else { return false }
        return common.width * common.height >= 0.5 * item.width * item.height
    }

    /// Moves an item to a center point, but keeps it on the page.
    static func offset(of item: CGRect, toCenter center: CGPoint) -> CGVector {
        let page = PageGeometry.rect
        let x = min(max(0, center.x - item.width / 2), max(0, page.maxX - item.width))
        let y = min(max(0, center.y - item.height / 2), max(0, page.maxY - item.height))
        return CGVector(dx: x - item.minX, dy: y - item.minY)
    }
}

enum InkGroups {
    /// Joins strokes that are near each other, so that a line of writing becomes one box.
    static func boxes(of strokes: [CGRect], gap: CGFloat = 30) -> [CGRect] {
        var boxes: [CGRect] = []
        for stroke in strokes {
            var box = stroke
            // The larger box can touch more boxes, so look again after each join.
            while let i = boxes.firstIndex(where: { $0.insetBy(dx: -gap, dy: -gap).intersects(box) }) {
                box = box.union(boxes.remove(at: i))
            }
            boxes.append(box)
        }
        return boxes
    }
}

enum PictureScale {
    // Limits for Claude pictures. A larger picture is made smaller before Claude sees it,
    // and then the returned positions would not match the picture that we sent.
    static let maxEdge = 2576.0
    static let maxPatches = 4784
    static let patch = 28.0

    /// The largest scale, up to 3, that stays inside the limits.
    static func best(for size: CGSize) -> Double {
        var scale = 3.0
        while scale > 0.25 && !fits(size, scale) { scale -= 0.05 }
        return scale
    }

    static func fits(_ size: CGSize, _ scale: Double) -> Bool {
        let width = (size.width * scale).rounded(.up)
        let height = (size.height * scale).rounded(.up)
        let patches = Int((width / patch).rounded(.up)) * Int((height / patch).rounded(.up))
        return max(width, height) <= maxEdge && patches <= maxPatches
    }

    /// Changes a `[x1, y1, x2, y2]` box in picture pixels to a rectangle on the page.
    static func pageRect(box: [Double], area: CGRect, scale: Double) -> CGRect? {
        guard box.count == 4, box.allSatisfy(\.isFinite), box[2] > box[0], box[3] > box[1] else { return nil }
        let rect = CGRect(
            x: area.minX + box[0] / scale, y: area.minY + box[1] / scale,
            width: (box[2] - box[0]) / scale, height: (box[3] - box[1]) / scale
        ).intersection(area)
        return rect.isNull ? nil : rect
    }
}

enum NotePlacer {
    static let step = 16.0
    static let margin = 24.0
    static let gap = 8.0

    /// The free position nearest to `anchor`. It prefers the space below or beside the ink.
    /// A note can cover the text of a PDF if there is no other space, but not the user's ink.
    static func place(
        size: CGSize, near anchor: CGRect, avoiding obstacles: [CGRect], andText text: [CGRect] = []
    ) -> CGPoint {
        let limits = PageGeometry.rect.insetBy(dx: margin, dy: margin)
        // On a full page, a note on top of ink is better than no note: the user can move it.
        return (text.isEmpty ? nil : free(size, near: anchor, avoiding: obstacles + text))
            ?? free(size, near: anchor, avoiding: obstacles)
            ?? CGPoint(
                x: min(max(anchor.minX, limits.minX), max(limits.minX, limits.maxX - size.width)),
                y: min(max(anchor.maxY + gap, limits.minY), max(limits.minY, limits.maxY - size.height))
            )
    }

    private static func free(_ size: CGSize, near anchor: CGRect, avoiding obstacles: [CGRect]) -> CGPoint? {
        let limits = PageGeometry.rect.insetBy(dx: margin, dy: margin)
        let maxX = max(limits.minX, limits.maxX - size.width)
        let maxY = max(limits.minY, limits.maxY - size.height)
        let blocked = obstacles.map { $0.insetBy(dx: -gap, dy: -gap) }

        var best: (point: CGPoint, cost: Double)?
        for y in stride(from: limits.minY, through: maxY, by: step) {
            for x in stride(from: limits.minX, through: maxX, by: step) {
                let rect = CGRect(origin: CGPoint(x: x, y: y), size: size)
                let newCost = cost(of: rect, near: anchor)
                if let best, newCost >= best.cost { continue }
                if blocked.contains(where: { $0.intersects(rect) }) { continue }
                best = (rect.origin, newCost)
            }
        }
        return best?.point
    }

    private static func cost(of rect: CGRect, near anchor: CGRect) -> Double {
        let dx = max(0, max(anchor.minX - rect.maxX, rect.minX - anchor.maxX))
        let dy = max(0, max(anchor.minY - rect.maxY, rect.minY - anchor.maxY))
        let above = rect.maxY <= anchor.minY ? 60.0 : 0
        let sideways = 0.2 * min(abs(rect.minX - anchor.minX), abs(rect.minX - anchor.maxX))
        return (dx * dx + dy * dy).squareRoot() + above + sideways
    }
}
