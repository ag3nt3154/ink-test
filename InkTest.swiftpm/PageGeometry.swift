import CoreGraphics

/// Page coordinates never change with the screen size. The canvas only zooms the page.
enum PageGeometry {
    static let size = CGSize(width: 1024, height: 1448)
    static let rect = CGRect(origin: .zero, size: size)
    /// A6, for a notebook window on a PDF page. It is half as wide as A4.
    static let smallSize = CGSize(width: 512, height: 724)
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

/// Paper with lines, 6 mm apart.
enum RuledPaper {
    static let spacing = 6 * PageGeometry.size.width / 210

    static func lines(_ size: CGSize = PageGeometry.size) -> [CGFloat] {
        // A small page has a small space at the top.
        let first: CGFloat = size.width < PageGeometry.size.width ? 2 : 3
        return Array(stride(from: first * spacing, through: size.height - spacing, by: spacing))
    }

    /// The line at the left of a full notebook page, 24 mm from the edge and on a line of the squares.
    /// A small page and a PDF page need all of their width.
    static func margin(_ size: CGSize = PageGeometry.size, below pdf: CGRect? = nil) -> CGFloat? {
        size.width < PageGeometry.size.width || pdf != nil ? nil : 4 * spacing
    }

    /// Where an answer starts: at the right of the margin.
    static func textStart(_ size: CGSize = PageGeometry.size) -> CGFloat { margin(size).map { $0 + 8 } ?? 10 }

    /// The lines from the top to the bottom on paper with squares.
    static func columns(_ size: CGSize = PageGeometry.size) -> [CGFloat] {
        // The same space at the left and at the right.
        let first = (size.width.truncatingRemainder(dividingBy: spacing)) / 2
        return Array(stride(from: first, through: size.width, by: spacing))
    }

    /// The height of a line on the page. If it is less than one pixel, some lines are not drawn.
    static func thickness(zoom: CGFloat, pixelsPerPoint: CGFloat) -> CGFloat {
        max(1, 1.01 / (zoom * pixelsPerPoint))
    }

    /// The lines in the space below a PDF page. A normal page has all lines.
    static func lines(_ size: CGSize, below pdf: CGRect?) -> [CGFloat] {
        guard let pdf else { return lines(size) }
        return lines(size).filter { $0 >= pdf.maxY + spacing }
    }
}

/// The places of all pages of a document, one below the other, at the present zoom.
struct PageStack {
    static let gap: CGFloat = 16

    var page = PageGeometry.size
    var count = 1
    var zoom: CGFloat = 1
    private(set) var viewport = CGSize.zero

    private var step: CGFloat { (page.height + Self.gap) * zoom }
    private var pageSize: CGSize {
        CGSize(width: page.width * zoom, height: page.height * zoom)
    }

    /// A page that is smaller than the screen is in the center.
    private var left: CGFloat { max(0, (viewport.width - pageSize.width) / 2) }

    var contentSize: CGSize {
        CGSize(width: max(viewport.width, pageSize.width), height: CGFloat(count) * step - Self.gap * zoom)
    }

    /// The zoom at which a page is as wide as the screen.
    private var fit: CGFloat { viewport.width / page.width }
    var maximumZoom: CGFloat { fit * 3 }
    /// A third of the zoom that shows one full page, so about three pages are on the screen.
    var minimumZoom: CGFloat { min(fit, viewport.height / page.height) / 3 }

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
        let frame = self.frame(i)
        let size = CGSize(width: min(viewport.width, frame.width), height: min(viewport.height, frame.height))
        return CGRect(
            x: min(max(0, visible.minX - frame.minX), frame.width - size.width),
            y: min(max(0, visible.minY - frame.minY), frame.height - size.height),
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
    static func offset(of item: CGRect, toCenter center: CGPoint, on size: CGSize = PageGeometry.size) -> CGVector {
        let page = CGRect(origin: .zero, size: size)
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

enum WindowRoom {
    /// The place for a new window beside a part of a page, so that the user can still read this part.
    static func frame(beside part: CGRect, in place: CGRect) -> CGRect {
        let space: CGFloat = 12
        let part = part.intersection(place)
        let width = min(460, max(300, place.width * 0.48), place.width - 2 * space)
        let height = min(620, max(260, place.height * 0.6), place.height - 2 * space)
        func inside(_ x: CGFloat, _ y: CGFloat, _ height: CGFloat = height) -> CGRect {
            CGRect(
                x: min(max(place.minX + space, x), place.maxX - space - width),
                y: min(max(place.minY + space, y), place.maxY - space - height), width: width, height: height
            )
        }
        guard !part.isNull else { return inside(place.maxX, place.minY) }
        if place.maxX - part.maxX >= width + 2 * space { return inside(part.maxX + space, part.minY) }
        if part.minX - place.minX >= width + 2 * space { return inside(part.minX - space - width, part.minY) }
        let below = place.maxY - part.maxY - 2 * space
        let above = part.minY - place.minY - 2 * space
        if max(below, above) >= 230 {
            let high = min(height, max(below, above))
            return below >= above || below >= height ? inside(part.midX - width / 2, part.maxY + space, high)
                : inside(part.midX - width / 2, part.minY - space - high, high)
        }
        // A large part leaves no free place. The lower right corner covers the least.
        return inside(place.maxX, place.maxY)
    }
}

/// A picture of a part of a page: its place, and its pixels for each point.
struct PicturePlan: Equatable {
    /// About 36 MB. A page that fills the screen of a large iPad needs less.
    static let mostPixels: CGFloat = 9_000_000

    let area: CGRect
    let scale: CGFloat
    var width: Int { max(1, Int((area.width * scale).rounded())) }
    var height: Int { max(1, Int((area.height * scale).rounded())) }

    /// The full page, as sharp as the memory permits.
    static func whole(_ rect: CGRect, scale: CGFloat) -> PicturePlan {
        let most = (mostPixels / max(1, rect.width * rect.height)).squareRoot()
        // A very large zoom has a sharp part above it, so half of the size is sufficient.
        return PicturePlan(area: rect, scale: scale <= most ? scale : most / 2)
    }

    /// The visible part and some space around it. The edges are at full pixels.
    static func part(_ rect: CGRect, visible: CGRect, scale: CGFloat) -> PicturePlan? {
        let seen = visible.intersection(rect)
        guard !seen.isNull, seen.width > 0, seen.height > 0 else { return nil }
        let seenPixels: CGFloat = seen.width * seen.height * scale * scale
        var more: CGFloat = 0.25
        while more > 0.01 {
            let wider: CGFloat = 1 + 2 * more
            if seenPixels * wider * wider <= mostPixels { break }
            more /= 2
        }
        let area = seen.insetBy(dx: -seen.width * more, dy: -seen.height * more).intersection(rect)
        let pixels = CGRect(x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale).integral
        return PicturePlan(
            area: CGRect(x: pixels.minX / scale, y: pixels.minY / scale, width: pixels.width / scale, height: pixels.height / scale), scale: scale
        )
    }

    /// An old picture of the full page can stay if it is almost as sharp, or sharper but not much larger.
    func isGood(for new: PicturePlan) -> Bool { area == new.area && scale >= new.scale * 0.99 && scale <= new.scale * 2.1 }
}
