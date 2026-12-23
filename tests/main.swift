// Runs on the GitHub Mac with PageGeometry.swift, AIOptions.swift and others. See build.yml.
import CoreGraphics
import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "ok    \(name)" : "FAIL  \(name)")
    if !ok { failures += 1 }
}

let size = CGSize(width: 200, height: 60)
func placed(_ anchor: CGRect, _ obstacles: [CGRect]) -> CGRect {
    CGRect(origin: NotePlacer.place(size: size, near: anchor, avoiding: obstacles), size: size)
}

// Model and effort choices
let options = try JSONDecoder().decode(AIOptions.self, from: Data("""
{"ok": true, "model": "opus", "effort": "medium",
 "models": [{"id": "opus", "name": "Opus"}, {"id": "haiku", "name": "Haiku"}],
 "efforts": [{"id": "low", "name": "Low"}, {"id": "medium", "name": "Medium"}]}
""".utf8))
check(options.model(for: "haiku").name == "Haiku", "the saved model is used")
check(options.model(for: nil).id == "opus", "no saved model gives the PC default")
check(options.effort(for: "gone").id == "medium", "an effort that the PC does not offer gives the default")

// Backup queue
let (one, two, three) = (UUID(), UUID(), UUID())
var queue = BackupQueue()
check(queue.uploads(local: [one, two], known: [one]) == [two], "a page that the PC does not know is sent")
queue.pageChanged(one)
check(queue.uploads(local: [one, two], known: [one, two]) == [one], "a changed page is sent")
let revision = queue.changed[one]
queue.pageChanged(one)
queue.uploaded(one, revision: revision)
check(queue.changed[one] != nil, "a page that changed during the upload is sent again")
queue.uploaded(one, revision: queue.changed[one])
check(queue.isEmpty, "an uploaded page leaves the queue")
queue.pageChanged(three)
queue.pageDeleted(three)
check(queue.changed[three] == nil && queue.deleted == [three], "a deleted page is not sent")
let saved = try JSONDecoder().decode(BackupQueue.self, from: JSONEncoder().encode(queue))
check(saved == queue, "the queue is the same after a restart")
queue.sentDeleted([three])
check(queue.isEmpty, "a sent deletion leaves the queue")

// Documents and tabs
let oldFile = Data("""
[{"notes":[{"id":"46CED232-B793-4640-A3F7-4CD83D5C82F5","text":"x = 6","x":104,"y":200}],"answered":819698603.2,
"id":"9D42B19C-D4F0-4A0D-80EE-ACB43966D2EF","created":819698599.3},
{"notes":[],"id":"9D42B19C-D4F0-4A0D-80EE-ACB43966D2E0","created":819698599.3}]
""".utf8)
let migrated = try Library(data: oldFile)
check(migrated.documents.count == 1 && migrated.document.pages.count == 2, "old pages become the first notebook")
check(migrated.document.pages[0].id.uuidString == "9D42B19C-D4F0-4A0D-80EE-ACB43966D2EF"
      && migrated.document.pages[0].notes.first?.text == "x = 6"
      && migrated.document.pages[0].answered != nil, "an old page keeps its id and its notes")
let oldNote = migrated.document.pages[0].notes[0]
check(oldNote.title == nil && oldNote.fullText == "x = 6", "an old note has no title")
check(migrated.page(ofNote: oldNote.id)?.id == migrated.document.pages[0].id, "the page of a note is found")
check(AINote(title: "Answer", text: "x = 6", x: 0, y: 0).fullText == "Answer\nx = 6", "a copied note has its title")
check(!migrated.document.isPDF && migrated.tabs == [migrated.current], "the first notebook is open")
check((try? Library(data: Data("{broken".utf8))) == nil, "a damaged file is an error")
check(try Library(data: Data("[]".utf8)).document.pages.count == 1, "an empty old file gives one page")

var library = Library()
check(library.documents.count == 1 && library.document.pages.count == 1, "a new library has one notebook")
let first = library.current
let book = Document(name: "Book", isPDF: true, pages: (0..<3).map { Page(pdfPage: $0) })
library.add(book)
check(library.current == first && library.tabs == [first], "a new document does not open")
library.open(book.id)
library.document.index = 2
library.open(first)
library.open(book.id)
check(library.document.index == 2 && library.tabs == [first, book.id], "each tab remembers its page")
check(try Library(data: JSONEncoder().encode(library)) == library, "the library is the same after a restart")
let bookPage = book.pages[1].id
library.open(first)
library[page: bookPage]?.notes.append(AINote(text: "late answer", x: 0, y: 0))
check(library[page: bookPage]?.notes.count == 1 && library.document(ofPage: bookPage)?.id == book.id,
      "a note goes to a page in a different tab")
check(library.documents[1].outline.pages.map(\.pdfPage) == [0, 1, 2]
      && library.documents[1].outline.pages.allSatisfy { $0.notes.isEmpty }, "an outline has pages but no notes")
library.document.index = 99
check(library.document.index == 0, "a page number that does not exist is corrected")
library.rename(book.id, to: "  ")
check(library.documents[1].name == "Book", "an empty name is refused")
library.close(first)
check(library.current == book.id && library.documents.count == 2, "a closed document is not deleted")
library.close(book.id)
check(library.tabs == [book.id], "the last tab stays open")
library.delete(book.id)
check(library.current == first && library.tabs == [first], "after a delete a different document opens")
library.delete(first)
check(library.documents.count == 1 && library.current == library.documents[0].id, "there is always a document")
check(Document(name: "a/b: c\n").fileName == "a-b- c-" && Document(name: "..").fileName == "Notebook", "safe file names")

// PDF pages
let letter = PDFPlacement.rect(for: CGSize(width: 612, height: 792))
check(letter.width == 1024 && letter.minY == 0 && PageGeometry.rect.contains(letter), "a Letter page has the full width")
let slide = PDFPlacement.rect(for: CGSize(width: 960, height: 540))
check(slide == CGRect(x: 0, y: 0, width: 1024, height: 576), "a slide is at the top")
check(RuledPaper.lines(below: slide).count > 15 && RuledPaper.lines(below: slide).allSatisfy { $0 > 576 },
      "there are lines below a slide")
let tall = PDFPlacement.rect(for: CGSize(width: 100, height: 1000))
check(tall.height == 1448 && abs(tall.midX - 512) < 0.01, "a tall page is in the center")
check(PDFPlacement.rect(for: .zero) == PageGeometry.rect, "an empty page size is accepted")

// Scroll and zoom through all pages
var stack = PageStack()
stack.count = 5
stack.resize(to: CGSize(width: 1024, height: 1200))
func screen(_ y: CGFloat, x: CGFloat = 0) -> CGRect { CGRect(origin: CGPoint(x: x, y: y), size: stack.viewport) }
check(stack.zoom == 1 && stack.frame(1).minY == 1464, "a page is as wide as the screen at first")
check(stack.contentSize == CGSize(width: 1024, height: 5 * 1448 + 4 * 16), "all pages are in the scroll area")
check(stack.pages(in: screen(0)) == 0...0 && stack.pages(in: screen(1000)) == 0...1, "the pages on the screen")
check(stack.pages(in: screen(0), more: 1) == 0...1 && stack.pages(in: screen(7000), more: 2) == 2...4,
      "pages near the screen are ready")
check(stack.pages(in: screen(-300)) == 0...0 && stack.pages(in: screen(99999)) == 4...4, "a pull past the end is safe")
check(stack.current(in: screen(700)) == 0 && stack.current(in: screen(1000)) == 1, "the page at the center is open")
check(stack.current(in: screen(-50)) == 0 && stack.current(in: screen(7304 - 1200)) == 4, "the first and the last page")
for zoom in [0.4, 1, 2.7] as [CGFloat] {
    stack.zoom = zoom
    var covered = true, small = true
    for y in stride(from: CGFloat(0), to: stack.contentSize.height, by: 97) {
        let seen = screen(y, x: max(0, stack.contentSize.width - 1024) / 2)
        for i in stack.pages(in: seen) {
            let page = stack.frame(i)
            let window = stack.window(i, in: seen).offsetBy(dx: page.minX, dy: page.minY)
            let visible = page.intersection(seen)
            covered = covered && (visible.isNull || window.insetBy(dx: -0.01, dy: -0.01).contains(visible))
            small = small && window.width <= 1024 && window.height <= 1200
                && page.insetBy(dx: -0.01, dy: -0.01).contains(window)
        }
    }
    check(covered, "the canvas covers the visible part of each page at zoom \(zoom)")
    check(small, "the canvas is never larger than the screen at zoom \(zoom)")
}
stack.zoom = stack.limited(0)
check(stack.frame(1).maxY < 1200 && stack.frame(0).midX == 512, "two full pages fit, in the center")
check(stack.limited(99) == 3, "there is a largest zoom")
let held = stack.point(at: CGPoint(x: 600, y: 500))
stack.zoom = 2
check(abs(stack.point(at: stack.place(of: held)).y - held.y) < 0.001 && stack.place(of: held).x == held.x * 2,
      "a point stays below the fingers")
stack.resize(to: CGSize(width: 1366, height: 900))
check(abs(stack.zoom - 2 * 1366 / 1024) < 0.001, "after a turn of the iPad the page has the same part of the width")
stack.count = 1
stack.zoom = stack.limited(0)
check(stack.current(in: screen(0)) == nil, "no page change if all pages are on the screen")

// Ruled paper
check(abs(RuledPaper.spacing - 29.26) < 0.1, "lines are 6 mm apart on A4 paper")
check(RuledPaper.lines.allSatisfy { $0 > 0 && $0 < PageGeometry.size.height }, "all lines are on the page")
check(RuledPaper.lines.count > 30, "the page is full of lines")
// Regression: at a zoom of 0.29, one point was 0.57 pixels and some lines were not on the screen.
check([0.2, 0.29, 0.5, 1, 3].allSatisfy { RuledPaper.thickness(zoom: $0, pixelsPerPoint: 2) * $0 * 2 >= 1 },
      "a line is at least one pixel at each zoom")
check(RuledPaper.thickness(zoom: 1, pixelsPerPoint: 2) == 1, "a line keeps its normal height at a normal zoom")

// Selection
let circle = CGRect(x: 100, y: 100, width: 200, height: 100)
check(Selection.includes(CGRect(x: 120, y: 120, width: 50, height: 20), in: circle), "ink in the circle is selected")
check(Selection.includes(CGRect(x: 80, y: 120, width: 60, height: 20), in: circle), "ink that is mostly in the circle is selected")
check(!Selection.includes(CGRect(x: 280, y: 120, width: 60, height: 20), in: circle), "ink that is mostly outside is not selected")
check(!Selection.includes(CGRect(x: 500, y: 500, width: 60, height: 20), in: circle), "ink outside is not selected")
let copied = CGRect(x: 100, y: 100, width: 200, height: 50)
let middle = copied.offsetBy(dx: Selection.offset(of: copied, toCenter: CGPoint(x: 512, y: 700)).dx,
                             dy: Selection.offset(of: copied, toCenter: CGPoint(x: 512, y: 700)).dy)
check(middle.midX == 512 && middle.midY == 700, "pasted ink is in the center")
let corner = Selection.offset(of: copied, toCenter: CGPoint(x: 1020, y: 1445))
check(PageGeometry.rect.contains(copied.offsetBy(dx: corner.dx, dy: corner.dy)), "pasted ink stays on the page")

// New ink
let letters = (0..<5).map { CGRect(x: 100 + $0 * 40, y: 100, width: 30, height: 40) }
let far = CGRect(x: 100, y: 600, width: 30, height: 40)
check(InkGroups.boxes(of: letters + [far]) == [CGRect(x: 100, y: 100, width: 190, height: 40), far],
      "a line of letters is one box")
check(InkGroups.boxes(of: [letters[0], letters[4], letters[2], letters[1], letters[3]]).count == 1,
      "the order of the strokes is not important")
check(InkGroups.boxes(of: []).isEmpty, "no ink gives no boxes")

// LaTeX look
typealias Piece = MathText.Piece
check(MathText.pieces(of: "x² + y₁₂") == [
    Piece(text: "x", style: .normal), Piece(text: "2", style: .raised),
    Piece(text: " + y", style: .normal), Piece(text: "12", style: .lowered)
], "raised and lowered numbers")
check(MathText.pieces(of: "10⁻³ⁿ").last == Piece(text: "−3n", style: .raised), "a raised minus and letter")
check(MathText.pieces(of: "2α, ω") == [
    Piece(text: "2", style: .normal), Piece(text: "\u{1D6FC}", style: .math),
    Piece(text: ", ", style: .normal), Piece(text: "\u{1D714}", style: .math)
], "single Greek letters are math")
check(MathText.pieces(of: "λόγος") == [Piece(text: "λόγος", style: .normal)], "an accent does not split a Greek word")
check(MathText.pieces(of: "και") == [Piece(text: "και", style: .normal)], "a Greek word stays normal text")
check(MathText.pieces(of: "").isEmpty, "an empty note")

// Note placement
let ink = CGRect(x: 100, y: 200, width: 400, height: 80)
let near = placed(ink, [ink])
check(!near.intersects(ink), "note does not cover the ink")
check(near.insetBy(dx: -40, dy: -40).intersects(ink), "note is near the ink")
check(near.minY >= ink.minY, "note is not above the ink when there is space below")

let second = placed(ink, [ink, near])
check(!second.intersects(ink) && !second.intersects(near), "second note covers nothing")

let bottom = CGRect(x: 100, y: 1380, width: 800, height: 60)
let raised = placed(bottom, [bottom])
check(PageGeometry.rect.contains(raised) && !raised.intersects(bottom), "note at the page end stays on the page")

let full = placed(ink, [PageGeometry.rect])
check(PageGeometry.rect.contains(full), "note on a full page is still on the page")

let print1 = (0..<20).map { CGRect(x: 100, y: 100 + $0 * 40, width: 824, height: 24) }
let question = CGRect(x: 100, y: 180, width: 824, height: 24)
func onPDF(_ text: [CGRect]) -> CGRect {
    CGRect(origin: NotePlacer.place(size: size, near: question, avoiding: [ink], andText: text), size: size)
}
check(!print1.contains { $0.intersects(onPDF(print1)) }, "a note does not cover the text of a PDF")
let covered = onPDF([PageGeometry.rect])
check(!covered.intersects(ink) && PageGeometry.rect.contains(covered), "on a full PDF page a note covers text, not ink")

// Picture scale
let pageScale = PictureScale.best(for: PageGeometry.size)
check(PictureScale.fits(PageGeometry.size, pageScale) && pageScale > 1.4, "full page is sharp and inside the limits")
check(PictureScale.best(for: CGSize(width: 200, height: 100)) == 3, "small area uses the largest scale")
let wide = CGSize(width: 1024, height: 40)
check(PictureScale.fits(wide, PictureScale.best(for: wide)), "wide area is inside the limits")

// Picture pixels to page points
let area = CGRect(x: 100, y: 200, width: 300, height: 300)
let moved = PictureScale.pageRect(box: [20, 40, 220, 240], area: area, scale: 2)
check(moved == CGRect(x: 110, y: 220, width: 100, height: 100), "box moves to the page")
check(PictureScale.pageRect(box: [0, 0, 9999, 9999], area: area, scale: 2) == area, "large box is cut to the area")
let badBoxes: [[Double]] = [[1, 2, 3], [5, 5, 5, 5], [9, 9, 1, 1], [.nan, 0, 1, 1], [5000, 5000, 6000, 6000]]
for box in badBoxes {
    check(PictureScale.pageRect(box: box, area: area, scale: 2) == nil, "bad box \(box) is refused")
}

exit(failures == 0 ? 0 : 1)
