// Runs on the GitHub Mac with PageGeometry.swift, AIOptions.swift and others. See build.yml.
import CoreGraphics
import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "ok    \(name)" : "FAIL  \(name)")
    if !ok { failures += 1 }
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
check(RuledPaper.lines(PageGeometry.size, below: slide).count > 15 && RuledPaper.lines(PageGeometry.size, below: slide).allSatisfy { $0 > 576 },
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
check(RuledPaper.lines().allSatisfy { $0 > 0 && $0 < PageGeometry.size.height }, "all lines are on the page")
check(RuledPaper.lines().count > 30, "the page is full of lines")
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

// Answers on the lines
let a4 = Rows(PageGeometry.size)
let a6 = Rows(PageGeometry.smallSize)
check(a4.count == RuledPaper.lines().count && abs(a4.top(1) - RuledPaper.lines()[0]) < 0.001, "a row ends at its line")
check((18...24).contains(a6.count) && a6.top(a6.count) <= 724, "a small page has about 20 rows")
/// A word that stands on the line of a row.
func word(_ row: Int, x: CGFloat = 100) -> CGRect { CGRect(x: x, y: a4.top(row) + 8, width: 80, height: 20) }
/// A word with a tail below the line, such as "g".
func tail(_ row: Int) -> CGRect { CGRect(x: 200, y: a4.top(row) + 14, width: 20, height: 24) }
check(a4.next(below: word(4).maxY) == 5 && a4.next(below: tail(4).maxY) == 5, "the next line, also below a tail")
check(a4.next(below: 0) == 0, "the first line of an empty page")
func flow(_ rows: Int, _ row: Int, _ items: [CGRect]) -> PrintFlow {
    // The title holds the first line of the text.
    let blocks = [min(rows, 2)] + Array(repeating: 1, count: max(0, rows - 2))
    return PrintFlow(blocks: blocks, at: row, on: PageGeometry.size, items: items)
}
let calm = flow(3, 5, [word(4), word(8), word(9)])
check(calm.pieces == [.init(page: 0, row: 5, count: 3)] && calm.moves.isEmpty && calm.pushed == 0,
      "free lines are used first")
let push = flow(4, 5, [word(4), tail(4), word(6), word(9)])
check(push.moves[0] == nil && push.moves[1] == nil, "the question stays")
check(push.pushed == 3 && push.moves[2]?.page == 0 && push.moves.count == 2
      && abs((push.moves[2]?.dy ?? 0) - 3 * Rows.height) < 0.001, "the writing below moves by full lines")
let end = a4.count - 1
let spill = flow(4, 5, [word(4), word(5), word(end - 2), word(end, x: 300), tail(end)])
check(spill.moves[1]?.page == 0 && spill.moves[2]?.page == 1 && spill.moves[3]?.page == 1 && spill.moves[4]?.page == 1,
      "lines that do not fit go to the next page")
check(abs(word(end - 2).minY + (spill.moves[2]?.dy ?? 0) - word(0).minY) < 0.001, "they start on its first line")
let drawing = CGRect(x: 100, y: a4.top(end - 9), width: 300, height: 9 * Rows.height)
let label = word(end - 7, x: 500)
let art = flow(4, 5, [word(5), drawing, label])
check(art.moves[1]?.page == 1 && art.moves[2] == .init(page: 1, dy: art.moves[1]?.dy ?? 0),
      "a drawing and its label move together")
let long = flow(10, end - 3, [word(end - 4), word(end - 3)])
check(long.pieces == [.init(page: 0, row: end - 3, count: 4), .init(page: 1, row: 0, count: 6)],
      "a long answer continues on the next page")
check(long.moves[1]?.page == 1 && abs(word(end - 3).minY + (long.moves[1]?.dy ?? 0) - word(6).minY) < 0.001,
      "the writing below it follows")
check(flow(3, end, [word(end - 1)]).pieces == [.init(page: 1, row: 0, count: 3)], "a title is not alone at the page end")
check(flow(3, end + 1, []).pieces == [.init(page: 1, row: 0, count: 3)], "an answer after the last line")
check(flow(2 * a4.count, 0, []).pieces.count == 2, "a very long answer fills pages")
let picture = PrintFlow(blocks: [2, 1, 6, 1], at: end - 4, on: PageGeometry.size, items: [])
check(picture.pieces == [.init(page: 0, row: end - 4, count: 3), .init(page: 1, row: 0, count: 7)], "a sketch is not divided")
var stays = true
for rows in 1...60 {
    for row in 0...a4.count {
        let items = (0..<a4.count).map { word($0) } + [drawing, label]
        let result = flow(rows, row, items)
        stays = stays && result.pieces.reduce(0) { $0 + $1.count } == rows
            && result.moves.allSatisfy { PageGeometry.rect.contains(items[$0.key].offsetBy(dx: 0, dy: $0.value.dy)) }
    }
}
check(stays, "nothing leaves the page, and no line of an answer is lost")

// Notebook windows
var shelf = Library()
let atlas = Document(name: "Atlas", isPDF: true, pages: [Page(pdfPage: 0), Page(pdfPage: 1)])
shelf.add(atlas)
let window = Document(name: "Window", pages: [Page(small: true)],
                      window: WindowPlace(page: atlas.pages[1].id, area: .zero))
shelf.add(window)
check(shelf.listed.count == 2 && shelf.windows(of: atlas).map(\.id) == [window.id], "a window is not in the document list")
check(shelf.windows(onPage: atlas.pages[0].id).isEmpty && shelf.windows(onPage: atlas.pages[1].id).count == 1,
      "a window belongs to its page")
shelf.open(window.id)
check(!shelf.tabs.contains(window.id), "a window gets no tab")
check(window.outline.window == window.window && window.outline.pages[0].small == true, "the backup knows the window")
check(try Library(data: JSONEncoder().encode(shelf)) == shelf, "windows are the same after a restart")
shelf.delete(atlas.id)
check(shelf.documents.count == 1, "the windows of a deleted PDF are deleted too")
check(Page().size == PageGeometry.size && Page(small: true).size.width == 512, "a window has small pages")
let savedNote = try JSONDecoder().decode(AINote.self, from: Data("""
{"id": "9D42B19C-D4F0-4A0D-80EE-ACB43966D2EF", "text": "old", "x": 1, "y": 2}
""".utf8))
check(savedNote.printed == nil, "an old note stays a card")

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

// Pages, marks and two documents side by side
var desk = Library([Document(name: "Notes", pages: [Page(), Page(), Page()])])
let ids = desk.document.pages.map(\.id)
desk.document.index = 1
desk.move(ids[0], to: ids[2])
check(desk.document.pages.map(\.id) == [ids[1], ids[2], ids[0]] && desk.document.index == 0, "a moved page, and the open page stays open")
desk.move(ids[0], to: ids[1])
check(desk.document.pages.map(\.id) == ids && desk.document.index == 1, "a page moves back")
desk[page: ids[0]]?.notes = [AINote(text: "one", x: 0, y: 0)]
desk[page: ids[0]]?.pictures = [Picture(frame: CGRect(x: 1, y: 2, width: 3, height: 4))]
desk[page: ids[0]]?.marks = [Mark(kind: .mistake, title: "Sign", text: "Look", area: .zero)]
desk[page: ids[0]]?.notes[0].printed = .init(rows: 2, size: 16, width: 900)
let double = desk.duplicate(ids[0])
check(desk.document.pages[1].notes[0].printed?.answer != desk.document.pages[0].notes[0].printed?.answer
      && desk.document.pages[1].marks?[0].id != desk.document.pages[0].marks?[0].id, "a copied answer is independent of the first one")
check(desk.document.pages.count == 4 && desk.document.pages[1].id == double?.copy.id && double?.pictures.count == 1
      && desk.document.pages[1].notes[0].id != desk.document.pages[0].notes[0].id
      && desk.document.pages[1].pictures?[0].id != desk.document.pages[0].pictures?[0].id, "a copy of a page has its own ids")
let beside = Document(name: "Beside")
desk.add(beside)
let main = desk.current
desk.companion = beside.id
desk.open(beside.id)
check(desk.current == beside.id && desk.companion == main, "two documents change their places")
check(try Library(data: JSONEncoder().encode(desk)) == desk, "marks, pictures and the second document are the same after a restart")
desk.delete(main)
check(desk.companion == nil, "a deleted document is not at the side")
var page = Page()
check(!page.needsReading, "an empty page needs no reading")
page.written = Date()
check(page.needsReading, "new ink needs reading")
page.transcribed = page.written
page.transcript = "the chain rule"
check(!page.needsReading && page.words == "the chain rule", "the words of a page")
check(page.namedWords(handwriting: true) == "Handwriting of the person:\nthe chain rule", "the clean copy knows who wrote the ink")
check(page.namedWords(handwriting: false) == "", "a picture shows the ink, so its text is not necessary")

// Search
let shelfText = [
    "The derivative of a function is the slope of the tangent.", "Integrals add small areas. The area below a curve.",
    "The chain rule gives derivatives of nested functions.", "", "Matrices and vectors."
]
let index = TextIndex(shelfText)
check(index.best(for: "Why is the slope a tangent?", count: 2).first == 0, "the best page for a question")
check(Set(index.best(for: "derivative", count: 5)) == [0, 2], "one and many are the same word")
check(index.best(for: "why is this", count: 5).isEmpty && TextIndex([]).best(for: "slope", count: 3).isEmpty, "no useful word finds nothing")
let hits = TextIndex.find("chain RULE", in: shelfText)
check(hits.map(\.page) == [2] && hits[0].snippet.contains("chain rule"), "the search finds exact words")
check(TextIndex.find("x", in: shelfText).isEmpty, "one letter is not a search")

// What the advisor remembers
var learner = Learner()
learner.remember(" Mixes up sine and cosine. ")
learner.remember("mixes up sine and cosine.")
learner.remember("  ")
check(learner.facts == ["Mixes up sine and cosine."], "a fact is remembered one time")
for i in 0..<60 { learner.remember("Fact \(i)") }
check(learner.facts.count == Learner.mostFacts && learner.facts.last == "Fact 59", "the oldest facts go away")

// The place of a new window
let room = CGRect(x: 0, y: 0, width: 1024, height: 1200)
for part in [
    CGRect(x: 60, y: 200, width: 400, height: 80), CGRect(x: 560, y: 200, width: 400, height: 80), CGRect(x: 60, y: 200, width: 900, height: 80),
    CGRect(x: 60, y: 1000, width: 900, height: 150)
] {
    let frame = WindowRoom.frame(beside: part, in: room)
    check(!frame.intersects(part) && room.contains(frame), "a new window does not cover the part \(part)")
}
for size in [CGSize(width: 320, height: 400), CGSize(width: 700, height: 500)] {
    let place = CGRect(origin: CGPoint(x: 300, y: 40), size: size)
    check(place.contains(WindowRoom.frame(beside: place.insetBy(dx: 5, dy: 5), in: place)), "a window stays on a screen of \(size)")
}
check(RuledPaper.columns().first ?? -1 >= 0 && RuledPaper.columns().last ?? 9999 <= 1024 && RuledPaper.columns().count == 36, "squares on the paper")

// The margin
check(RuledPaper.margin().map { x in RuledPaper.columns().contains { abs($0 - x) < 0.01 } } == true, "the margin is on a line of the squares")
check(RuledPaper.margin(PageGeometry.smallSize) == nil && RuledPaper.margin(below: CGRect(x: 0, y: 0, width: 1024, height: 700)) == nil, "no margin on a small page and on a PDF page")
check(RuledPaper.textStart() > RuledPaper.margin() ?? 9999 && RuledPaper.textStart(PageGeometry.smallSize) == 10, "an answer starts at the right of the margin")

// Code
func codeParts(_ line: String, _ most: Int) -> [String] { CodeLook.parts(line, most: most).map { (line as NSString).substring(with: $0) } }
check(codeParts("while a:  # the range", 16) == ["while a:  # the ", "range"], "code breaks between words")
check(codeParts("    abcdefghijkl", 8) == ["    abcd", "efghijkl"], "a long word in code breaks at the edge")
check(codeParts("", 8) == [""] && codeParts("short", 8) == ["short"], "short code stays in one line")
func codeColors(_ line: String, _ language: String) -> Int {
    var count = 0
    let text = CodeLook.styled(line, size: 12, language: language)
    text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { _, _, _ in count += 1 }
    return count
}
check(codeColors("a // b", "python") == 1 && codeColors("a // b", "swift") == 2, "in Python // is not a remark")

// Pictures of a PDF page
let sheetRect = CGRect(x: 0, y: 0, width: 1024, height: 1448)
check(PicturePlan.whole(sheetRect, scale: 2).scale == 2, "a page that fills the screen is sharp in one picture")
for scale in [3.0, 8, 16] {
    let full = PicturePlan.whole(sheetRect, scale: scale)
    let seen = CGRect(x: 900, y: 1300, width: 2064 / scale, height: 2752 / scale)
    let part = PicturePlan.part(sheetRect, visible: seen, scale: scale)
    check(full.scale < scale && CGFloat(full.width * full.height) <= PicturePlan.mostPixels, "a large zoom does not need much memory: \(scale)")
    check(part.map { $0.scale == scale && $0.area.insetBy(dx: -0.01, dy: -0.01).contains(seen.intersection(sheetRect)) && CGFloat($0.width * $0.height) < 20_000_000 } == true, "the visible part is sharp at \(scale)")
}
check(PicturePlan.part(sheetRect, visible: CGRect(x: 0, y: 2000, width: 10, height: 10), scale: 4) == nil, "nothing to draw outside the page")

try typesetTests(CommandLine.arguments)

exit(failures == 0 ? 0 : 1)
